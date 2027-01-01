/*
 * SPDX-License-Identifier: MIT
 *
 * Copyright © 2012-2014 Intel Corporation
 *
  * Based on amdgpu_mn, which bears the following notice:
 *
 * Copyright 2014 Advanced Micro Devices, Inc.
 * All Rights Reserved.
 *
 * Permission is hereby granted, free of charge, to any person obtaining a
 * copy of this software and associated documentation files (the
 * "Software"), to deal in the Software without restriction, including
 * without limitation the rights to use, copy, modify, merge, publish,
 * distribute, sub license, and/or sell copies of the Software, and to
 * permit persons to whom the Software is furnished to do so, subject to
 * the following conditions:
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NON-INFRINGEMENT. IN NO EVENT SHALL
 * THE COPYRIGHT HOLDERS, AUTHORS AND/OR ITS SUPPLIERS BE LIABLE FOR ANY CLAIM,
 * DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
 * OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE
 * USE OR OTHER DEALINGS IN THE SOFTWARE.
 *
 * The above copyright notice and this permission notice (including the
 * next paragraph) shall be included in all copies or substantial portions
 * of the Software.
 *
 */
/*
 * Authors:
 *    Christian König <christian.koenig@amd.com>
 */

#include <linux/mmu_context.h>
#include <linux/mempolicy.h>
#include <linux/swap.h>
#include <linux/sched/mm.h>

#include "i915_drv.h"
#include "gem/i915_gem_ioctls.h"
#include "gem/i915_gem_object.h"
#include "gem/i915_gem_shrinker.h"
#include "i915_scatterlist.h"
#include "xg_vm_xnu.h"
#include "xg_pm_policy.h"
#include "xg_tlb.h"

/*
 * r115: surfaces that the GPU has not used for a while do not stay wired when macOS is short of memory.
 *
 * Linux calls the shrinker of i915 for that. XNU tells a kext nothing, so a worker looks at the pressure level, and only
 * while surfaces are wired. The shrinker could not help anyway: the pages of a bound object are pinned, and memory of a
 * program that is wired but not bound belongs to a submission that has wired it a moment ago.
 *
 * Only IOSurface memory goes back. The Metal driver keeps the surface as long as the object lives and lists it only with
 * work that uses it, so it can always be wired again. Other memory of a program is listed with every submission; if the
 * program has freed it meanwhile, the next submission would fail and take the GPU away from the program.
 */
static DEFINE_MUTEX(xg_idle_lock);	/* the list. Taken with an object locked, so who holds it may only try to lock one */
static LIST_HEAD(xg_idle_list);
static struct {
	struct drm_i915_private *i915;
	struct delayed_work work;
	unsigned int count;		/* objects in the list */
	bool on;			/* not while the Mac sleeps, not when the driver goes */
	u64 cut;			/* ns; what has been idle for longer goes back now. 0: no shortage */
	atomic64_t released;		/* pages, since the start */
} xg_idle;
/* sysctl debug.xegfx_reclaim. 0: off; 1: as macOS reports; 2, 4: as if it reported that level. Off until it has run on a Mac. */
int xg_i915_reclaim;

unsigned long long xg_i915_userptr_reclaimed_pages(void)
{
	return (unsigned long long)atomic64_read(&xg_idle.released);
}

/*
 * The next look, if there is something to look at. With the lock, so that nobody starts it after xg_i915_userptr_watch(0).
 * sooner: also if a submission has asked for a later one while the worker ran.
 */
static void xg_userptr_arm(int level, bool sooner)
{
	const unsigned long wait = msecs_to_jiffies(xg_userptr_pause_ms(level));

	mutex_lock(&xg_idle_lock);
	if (xg_idle.on && xg_idle.count) {
		if (sooner)
			mod_delayed_work(xg_idle.i915->unordered_wq, &xg_idle.work, wait);
		else
			queue_delayed_work(xg_idle.i915->unordered_wq, &xg_idle.work, wait);
	}
	mutex_unlock(&xg_idle_lock);
}

/* The object, which is locked, has been wired, or its pages are about to go. */
static void xg_userptr_list(struct drm_i915_gem_object *obj, bool wired)
{
	if (!obj->userptr.notifier.xg_surface)
		return;
	mutex_lock(&xg_idle_lock);
	if (wired) {
		obj->userptr.notifier.xg_wired_at = ktime_get_ns();
		list_add_tail(&obj->userptr.notifier.xg_idle, &xg_idle_list);
	} else {
		list_del(&obj->userptr.notifier.xg_idle);
	}
	xg_idle.count += wired ? 1 : -1;
	mutex_unlock(&xg_idle_lock);
	if (wired)
		xg_userptr_arm(1, false);
}

/*
 * For how long the GPU has been done with a locked object. 0 while it works with it, and before the first time. Not longer
 * than it has been wired: who has wired it again is about to submit, and the fences are still the old ones.
 */
static u64 xg_userptr_idle_ns(struct drm_i915_gem_object *obj, u64 now)
{
	struct dma_resv_iter cursor;
	struct dma_fence *fence;
	u64 last = 0;

	dma_resv_for_each_fence(&cursor, obj->base.resv, DMA_RESV_USAGE_BOOKKEEP, fence) {
		if (!test_bit(DMA_FENCE_FLAG_TIMESTAMP_BIT, &fence->flags))
			return 0;
		last = max_t(u64, last, ktime_to_ns(fence->timestamp));
	}
	if (last)
		last = max(last, obj->userptr.notifier.xg_wired_at);
	return last && last < now ? now - last : 0;
}

/*
 * The pages of all surfaces that have been idle for this long, and the longest time. A surface that a program and the
 * window server hold counts for each of them in part, so the sum is never more than what is wired.
 */
static unsigned long xg_userptr_look(u64 idle_ns, u64 *longest)
{
	const u64 now = ktime_get_ns();
	struct drm_i915_gem_object *obj;
	unsigned long pages = 0;

	*longest = 0;
	mutex_lock(&xg_idle_lock);
	list_for_each_entry(obj, &xg_idle_list, userptr.notifier.xg_idle) {
		struct page **pvec;
		u64 idle;

		if (!i915_gem_object_trylock(obj, NULL))
			continue;	/* in use */
		idle = xg_userptr_idle_ns(obj, now);
		*longest = max(*longest, idle);
		pvec = READ_ONCE(obj->userptr.pvec);	/* a closed object loses it without the lock, but waits for the list */
		if (pvec && idle >= idle_ns)
			pages += (obj->base.size >> PAGE_SHIFT) /
				 max(1u, VPRC_WIRE_COUNT(atomic_load_int(&pvec[0]->ref_count)));
		i915_gem_object_unlock(obj);
	}
	mutex_unlock(&xg_idle_lock);
	return pages;
}

/*
 * One step for one object that has been idle for long enough: out of the address space of the GPU, or its pages back to
 * macOS if it is out already. So one round over the list unbinds, the next one gives back, and one invalidation of the
 * TLBs does for all of them. Nothing here waits for work of the GPU or for a lock of an object or an address space: who
 * holds one of those is using it. Pages that a GT has not confirmed stay, also with a dead GT: the program still has them.
 */
static bool xg_userptr_step(struct drm_i915_gem_object *obj, u64 cut)
{
	const long long wired = xg_vm_x_userptr_pages();
	bool done = false;

	if (!i915_gem_object_trylock(obj, NULL))
		return false;
	if (xg_userptr_idle_ns(obj, ktime_get_ns()) < cut)
		goto unlock;
	if (i915_gem_object_has_pinned_pages(obj)) {
		done = i915_gem_object_unbind(obj, I915_GEM_OBJECT_UNBIND_VM_TRYLOCK) == 0 &&
		       !i915_gem_object_has_pinned_pages(obj);
	} else if (i915_gem_object_has_pages(obj) && __i915_gem_object_put_pages(obj) == 0) {
		done = true;	/* another object may still hold the pages: count what is really gone */
		atomic64_add(max_t(long long, 0, wired - xg_vm_x_userptr_pages()), &xg_idle.released);
	}
unlock:
	i915_gem_object_unlock(obj);
	return done;
}

/* Once over the list, or until the time is over; the next round goes on where this one stops. False: nothing to do. */
static bool xg_userptr_round(u64 cut, u64 end)
{
	struct drm_i915_gem_object *obj;
	bool done = false;
	unsigned int n;

	mutex_lock(&xg_idle_lock);
	for (n = xg_idle.count; n && xg_idle.on && ktime_get_ns() < end; n--) {
		obj = list_first_entry_or_null(&xg_idle_list, struct drm_i915_gem_object, userptr.notifier.xg_idle);
		if (!obj)
			break;
		list_move_tail(&obj->userptr.notifier.xg_idle, &xg_idle_list);
		if (!kref_get_unless_zero(&obj->base.refcount))
			continue;	/* closed; the worker that frees has it */
		mutex_unlock(&xg_idle_lock);
		done |= xg_userptr_step(obj, cut);
		i915_gem_object_put(obj);
		mutex_lock(&xg_idle_lock);
	}
	mutex_unlock(&xg_idle_lock);
	return done;
}

/*
 * Looks at the level. In a shortage the surfaces that have been idle longest go first: half of the longest time is the
 * limit, and each look halves it again, down to what xg_userptr_idle_ms() protects. It ends when macOS says so.
 */
static void xg_userptr_work(struct work_struct *work)
{
	const int level = READ_ONCE(xg_i915_reclaim) ? xg_vm_x_memory_level() : 0;
	const u64 least = xg_userptr_idle_ms(level) * 1000000ull;
	u64 end;

	if (level < 2) {
		xg_idle.cut = 0;
		goto again;
	}
	if (!xg_idle.cut)
		xg_userptr_look(least, &xg_idle.cut);
	xg_idle.cut = max(xg_idle.cut / 2, least);
	end = ktime_get_ns() + xg_userptr_work_ms(level) * 1000000ull;
	while (xg_userptr_round(xg_idle.cut, end))
		;
	if (ktime_get_ns() >= end)
		xg_idle.cut *= 2;	/* not through yet: the same limit next time */
again:
	xg_userptr_arm(level, true);
}

/* on: the driver has started, or the Mac is awake again. off: waits for a round that runs, one object at the most. */
void xg_i915_userptr_watch(int on)
{
	mutex_lock(&xg_idle_lock);
	xg_idle.on = on;
	mutex_unlock(&xg_idle_lock);
	if (on)
		xg_userptr_arm(1, false);
	else
		cancel_delayed_work_sync(&xg_idle.work);
}

void xg_i915_userptr_init(struct drm_i915_private *i915)
{
	xg_idle.i915 = i915;
	INIT_DELAYED_WORK(&xg_idle.work, xg_userptr_work);
	xg_i915_userptr_watch(true);
}

/* for sysctl debug.xegfx_vm, in MB: wired memory of programs, the part that a shortage would give back, what was given back; the level */
void xg_i915_userptr_diag(char *buf, unsigned long len)
{
	u64 longest;
	const unsigned long idle = xg_userptr_look(xg_userptr_idle_ms(2) * 1000000ull, &longest);

	snprintf(buf, len, " userptr_mb %lld idle_mb %lu released_mb %lld level %d", xg_vm_x_userptr_pages() >> 8, idle >> 8,
		 (long long)atomic64_read(&xg_idle.released) >> 8, xg_vm_x_memory_level());
}

#ifdef CONFIG_MMU_NOTIFIER

/**
 * i915_gem_userptr_invalidate - callback to notify about mm change
 *
 * @mni: the range (mm) is about to update
 * @range: details on the invalidation
 * @cur_seq: Value to pass to mmu_interval_set_seq()
 *
 * Block for operations on BOs to finish and mark pages as accessed and
 * potentially dirty.
 */
static bool i915_gem_userptr_invalidate(struct mmu_interval_notifier *mni,
					const struct mmu_notifier_range *range,
					unsigned long cur_seq)
{
	mmu_interval_set_seq(mni, cur_seq);
	return true;
}

static const struct mmu_interval_notifier_ops i915_gem_userptr_notifier_ops = {
	.invalidate = i915_gem_userptr_invalidate,
};

static int
i915_gem_userptr_init__mmu_notifier(struct drm_i915_gem_object *obj)
{
	return mmu_interval_notifier_insert(&obj->userptr.notifier, current->mm,
					    obj->userptr.ptr, obj->base.size,
					    &i915_gem_userptr_notifier_ops);
}

static void i915_gem_object_userptr_drop_ref(struct drm_i915_gem_object *obj)
{
	struct page **pvec = NULL;

	assert_object_held_shared(obj);

	if (!--obj->userptr.page_ref) {
		pvec = obj->userptr.pvec;
		WRITE_ONCE(obj->userptr.pvec, NULL);
		xg_userptr_list(obj, false);
	}
	GEM_BUG_ON(obj->userptr.page_ref < 0);

	if (pvec) {
		const unsigned long num_pages = obj->base.size >> PAGE_SHIFT;

		xg_vm_unpin_user_pages(pvec, num_pages);
		kvfree(pvec);
	}
}

static int i915_gem_userptr_get_pages(struct drm_i915_gem_object *obj)
{
	unsigned int max_segment = i915_sg_segment_size(obj->base.dev->dev);
	struct sg_table *st;
	struct page **pvec;
	unsigned int num_pages; /* limited by sg_alloc_table_from_pages_segment */
	int ret;

	if (overflows_type(obj->base.size >> PAGE_SHIFT, num_pages))
		return -E2BIG;

	num_pages = obj->base.size >> PAGE_SHIFT;
	st = kmalloc(sizeof(*st), GFP_KERNEL);
	if (!st)
		return -ENOMEM;

	if (!obj->userptr.page_ref) {
		ret = -EAGAIN;
		goto err_free;
	}

	obj->userptr.page_ref++;
	pvec = obj->userptr.pvec;

alloc_table:
	ret = sg_alloc_table_from_pages_segment(st, pvec, num_pages, 0,
						num_pages << PAGE_SHIFT,
						max_segment, GFP_KERNEL);
	if (ret)
		goto err;

	ret = i915_gem_gtt_prepare_pages(obj, st);
	if (ret) {
		sg_free_table(st);

		if (max_segment > PAGE_SIZE) {
			max_segment = PAGE_SIZE;
			goto alloc_table;
		}

		goto err;
	}

	WARN_ON_ONCE(!(obj->cache_coherent & I915_BO_CACHE_COHERENT_FOR_WRITE));
	if (i915_gem_object_can_bypass_llc(obj))
		obj->cache_dirty = true;

	__i915_gem_object_set_pages(obj, st);

	return 0;

err:
	i915_gem_object_userptr_drop_ref(obj);
err_free:
	kfree(st);
	return ret;
}

static void
i915_gem_userptr_put_pages(struct drm_i915_gem_object *obj,
			   struct sg_table *pages)
{
	struct sgt_iter sgt_iter;
	struct page *page;

	if (!pages)
		return;

	__i915_gem_object_release_shmem(obj, pages, true);
	i915_gem_gtt_finish_pages(obj, pages);

	/*
	 * We always mark objects as dirty when they are used by the GPU,
	 * just in case. However, if we set the vma as being read-only we know
	 * that the object will never have been written to.
	 */
	if (i915_gem_object_is_readonly(obj))
		obj->mm.dirty = false;

	for_each_sgt_page(page, sgt_iter, pages) {
		if (obj->mm.dirty && trylock_page(page)) {
			/*
			 * As this may not be anonymous memory (e.g. shmem)
			 * but exist on a real mapping, we have to lock
			 * the page in order to dirty it -- holding
			 * the page reference is not sufficient to
			 * prevent the inode from being truncated.
			 * Play safe and take the lock.
			 *
			 * However...!
			 *
			 * The mmu-notifier can be invalidated for a
			 * migrate_folio, that is alreadying holding the lock
			 * on the folio. Such a try_to_unmap() will result
			 * in us calling put_pages() and so recursively try
			 * to lock the page. We avoid that deadlock with
			 * a trylock_page() and in exchange we risk missing
			 * some page dirtying.
			 */
			set_page_dirty(page);
			unlock_page(page);
		}

		mark_page_accessed(page);
	}
	obj->mm.dirty = false;

	sg_free_table(pages);
	kfree(pages);

	i915_gem_object_userptr_drop_ref(obj);
}

static int i915_gem_object_userptr_unbind(struct drm_i915_gem_object *obj)
{
	struct sg_table *pages;
	int err;

	err = i915_gem_object_unbind(obj, I915_GEM_OBJECT_UNBIND_ACTIVE);
	if (err)
		return err;

	if (GEM_WARN_ON(i915_gem_object_has_pinned_pages(obj)))
		return -EBUSY;

	assert_object_held(obj);

	pages = __i915_gem_object_unset_pages(obj);
	if (IS_ERR(pages))
		return PTR_ERR(pages);	/* a GT may still reach them */
	if (pages)
		i915_gem_userptr_put_pages(obj, pages);

	return err;
}

int i915_gem_object_userptr_submit_init(struct drm_i915_gem_object *obj)
{
	const unsigned long num_pages = obj->base.size >> PAGE_SHIFT;
	struct page **pvec;
	unsigned int gup_flags = 0;
	unsigned long notifier_seq;
	const long long refused = xg_vm_x_userptr_refused();
	bool waited = false;
	int pinned, ret;

	if (obj->userptr.notifier.mm != current->mm)
		return -EFAULT;

	notifier_seq = mmu_interval_read_begin(&obj->userptr.notifier);

	/*
	 * r57 lock-free fast-path: on XNU mmu_interval_notifier never invalidates
	 * (invalidate_seq is permanently 2). Pair smp_load_acquire(pvec) with
	 * smp_store_release(pvec) on publish; if a shrinker concurrently unbinds
	 * pvec before eb_lock_vmas(), i915_gem_userptr_get_pages() returns -EAGAIN
	 * and eb_reinit_userptr() re-wires cleanly.
	 */
	if (likely(smp_load_acquire(&obj->userptr.pvec) != NULL &&
		   notifier_seq == READ_ONCE(obj->userptr.notifier_seq)))
		return 0;

	ret = i915_gem_object_lock_interruptible(obj, NULL);
	if (ret)
		return ret;

	if (notifier_seq == obj->userptr.notifier_seq && obj->userptr.pvec) {
		i915_gem_object_unlock(obj);
		return 0;
	}

	ret = i915_gem_object_userptr_unbind(obj);
	i915_gem_object_unlock(obj);
	if (ret)
		return ret;

	i915_gem_flush_free_objects(to_i915(obj->base.dev));	/* waits when the worker is far behind */

	pvec = kvmalloc_array(num_pages, sizeof(struct page *), GFP_KERNEL);
	if (!pvec)
		return -ENOMEM;

	if (!i915_gem_object_is_readonly(obj))
		gup_flags |= FOLL_WRITE;

	pinned = 0;
	while (pinned < num_pages) {
		ret = pin_user_pages_fast(obj->userptr.ptr + pinned * PAGE_SIZE,
					  num_pages - pinned, gup_flags,
					  &pvec[pinned]);
		if (ret < 0 && !waited && xg_vm_x_userptr_refused() != refused) {
			/* refused at the limit: once more when closed objects have given back enough */
			waited = true;
			xg_i915_gem_wait_backlog(xg_i915_gem_free_backlog() - (long long)(num_pages - pinned), 500);
			continue;
		}
		if (ret < 0)
			goto out;

		pinned += ret;
	}

	ret = i915_gem_object_lock_interruptible(obj, NULL);
	if (ret)
		goto out;

	if (mmu_interval_read_retry(&obj->userptr.notifier,
		!obj->userptr.page_ref ? notifier_seq :
		obj->userptr.notifier_seq)) {
		ret = -EAGAIN;
		goto out_unlock;
	}

	if (!obj->userptr.page_ref++) {
		WRITE_ONCE(obj->userptr.notifier_seq, notifier_seq);
		smp_store_release(&obj->userptr.pvec, pvec);
		xg_userptr_list(obj, true);
		pvec = NULL;
		ret = ____i915_gem_object_get_pages(obj);
	}

	/*
	 * r58: drop our temporary ref via drop_ref() instead of raw page_ref--
	 * so if ____i915_gem_object_get_pages() failed (leaving page_ref == 1),
	 * pvec is unpinned and freed immediately rather than leaking wired holds.
	 */
	i915_gem_object_userptr_drop_ref(obj);

out_unlock:
	i915_gem_object_unlock(obj);

out:
	if (pvec) {
		xg_vm_unpin_user_pages(pvec, pinned);
		kvfree(pvec);
	}

	return ret;
}

int i915_gem_object_userptr_submit_done(struct drm_i915_gem_object *obj)
{
	if (mmu_interval_read_retry(&obj->userptr.notifier,
				    obj->userptr.notifier_seq)) {
		/* We collided with the mmu notifier, need to retry */

		return -EAGAIN;
	}

	return 0;
}

int i915_gem_object_userptr_validate(struct drm_i915_gem_object *obj)
{
	int err;

	err = i915_gem_object_userptr_submit_init(obj);
	if (err)
		return err;

	err = i915_gem_object_lock_interruptible(obj, NULL);
	if (!err) {
		/*
		 * Since we only check validity, not use the pages,
		 * it doesn't matter if we collide with the mmu notifier,
		 * and -EAGAIN handling is not required.
		 */
		err = i915_gem_object_pin_pages(obj);
		if (!err)
			i915_gem_object_unpin_pages(obj);

		i915_gem_object_unlock(obj);
	}

	return err;
}

static void
i915_gem_userptr_release(struct drm_i915_gem_object *obj)
{
	GEM_WARN_ON(obj->userptr.page_ref);

	if (obj->userptr.pvec)
		xg_userptr_list(obj, false);	/* before the pages and the object go: the worker walks that list */
	if (!obj->userptr.page_ref && obj->userptr.pvec) {
		struct page **pvec = obj->userptr.pvec;
		const unsigned long num_pages = obj->base.size >> PAGE_SHIFT;

		WRITE_ONCE(obj->userptr.pvec, NULL);
		xg_vm_unpin_user_pages(pvec, num_pages);
		kvfree(pvec);
	}

	if (!obj->userptr.notifier.mm)
		return;

	mmu_interval_notifier_remove(&obj->userptr.notifier);
	obj->userptr.notifier.mm = NULL;
}

static int
i915_gem_userptr_dmabuf_export(struct drm_i915_gem_object *obj)
{
	drm_dbg(obj->base.dev, "Exporting userptr no longer allowed\n");

	return -EINVAL;
}

static int
i915_gem_userptr_pwrite(struct drm_i915_gem_object *obj,
			const struct drm_i915_gem_pwrite *args)
{
	drm_dbg(obj->base.dev, "pwrite to userptr no longer allowed\n");

	return -EINVAL;
}

static int
i915_gem_userptr_pread(struct drm_i915_gem_object *obj,
		       const struct drm_i915_gem_pread *args)
{
	drm_dbg(obj->base.dev, "pread from userptr no longer allowed\n");

	return -EINVAL;
}

static const struct drm_i915_gem_object_ops i915_gem_userptr_ops = {
	.name = "i915_gem_object_userptr",
	.flags = I915_GEM_OBJECT_IS_SHRINKABLE |
		 I915_GEM_OBJECT_NO_MMAP |
		 I915_GEM_OBJECT_IS_PROXY,
	.get_pages = i915_gem_userptr_get_pages,
	.put_pages = i915_gem_userptr_put_pages,
	.dmabuf_export = i915_gem_userptr_dmabuf_export,
	.pwrite = i915_gem_userptr_pwrite,
	.pread = i915_gem_userptr_pread,
	.release = i915_gem_userptr_release,
};

#endif

#ifdef __linux__
static int
probe_range(struct mm_struct *mm, unsigned long addr, unsigned long len)
{
	VMA_ITERATOR(vmi, mm, addr);
	struct vm_area_struct *vma;
	unsigned long end = addr + len;

	mmap_read_lock(mm);
	for_each_vma_range(vmi, vma, end) {
		/* Check for holes, note that we also update the addr below */
		if (vma->vm_start > addr)
			break;

		if (vma->vm_flags & (VM_PFNMAP | VM_MIXEDMAP))
			break;

		addr = vma->vm_end;
	}
	mmap_read_unlock(mm);

	if (vma || addr < end)
		return -EFAULT;
	return 0;
}
#endif

/*
 * Creates a new mm object that wraps some normal memory from the process
 * context - user memory.
 *
 * We impose several restrictions upon the memory being mapped
 * into the GPU.
 * 1. It must be page aligned (both start/end addresses, i.e ptr and size).
 * 2. It must be normal system memory, not a pointer into another map of IO
 *    space (e.g. it must not be a GTT mmapping of another object).
 * 3. We only allow a bo as large as we could in theory map into the GTT,
 *    that is we limit the size to the total size of the GTT.
 * 4. The bo is marked as being snoopable. The backing pages are left
 *    accessible directly by the CPU, but reads and writes by the GPU may
 *    incur the cost of a snoop (unless you have an LLC architecture).
 *
 * Synchronisation between multiple users and the GPU is left to userspace
 * through the normal set-domain-ioctl. The kernel will enforce that the
 * GPU relinquishes the VMA before it is returned back to the system
 * i.e. upon free(), munmap() or process termination. However, the userspace
 * malloc() library may not immediately relinquish the VMA after free() and
 * instead reuse it whilst the GPU is still reading and writing to the VMA.
 * Caveat emptor.
 *
 * Also note, that the object created here is not currently a "first class"
 * object, in that several ioctls are banned. These are the CPU access
 * ioctls: mmap(), pwrite and pread. In practice, you are expected to use
 * direct access via your pointer rather than use those ioctls. Another
 * restriction is that we do not allow userptr surfaces to be pinned to the
 * hardware and so we reject any attempt to create a framebuffer out of a
 * userptr.
 *
 * If you think this is a good interface to use to pass GPU memory between
 * drivers, please use dma-buf instead. In fact, wherever possible use
 * dma-buf instead.
 */
int
i915_gem_userptr_ioctl(struct drm_device *dev,
		       void *data,
		       struct drm_file *file)
{
	static struct lock_class_key __maybe_unused lock_class;
	struct drm_i915_private *i915 = to_i915(dev);
	struct drm_i915_gem_userptr *args = data;
	struct drm_i915_gem_object __maybe_unused *obj;
	int __maybe_unused ret;
	u32 __maybe_unused handle;

	if (!HAS_LLC(i915) && !HAS_SNOOP(i915)) {
		/* We cannot support coherent userptr objects on hw without
		 * LLC and broken snooping.
		 */
		return -ENODEV;
	}

	if (args->flags & ~(I915_USERPTR_READ_ONLY |
			    I915_USERPTR_UNSYNCHRONIZED |
			    I915_USERPTR_PROBE))
		return -EINVAL;

	if (i915_gem_object_size_2big(args->user_size))
		return -E2BIG;

	if (!args->user_size)
		return -EINVAL;

	if (offset_in_page(args->user_ptr | args->user_size))
		return -EINVAL;

	if (!access_ok((char __user *)(unsigned long)args->user_ptr, args->user_size))
		return -EFAULT;

	if (args->flags & I915_USERPTR_UNSYNCHRONIZED)
		return -ENODEV;

	if (args->flags & I915_USERPTR_READ_ONLY) {
		/*
		 * On almost all of the older hw, we cannot tell the GPU that
		 * a page is readonly.
		 */
		if (!to_gt(i915)->vm->has_read_only)
			return -ENODEV;
	}

#ifdef __linux__
	if (args->flags & I915_USERPTR_PROBE) {
		/*
		 * Check that the range pointed to represents real struct
		 * pages and not iomappings (at this moment in time!)
		 */
		ret = probe_range(current->mm, args->user_ptr, args->user_size);
		if (ret)
			return ret;
	}
#endif

#ifdef CONFIG_MMU_NOTIFIER
	obj = i915_gem_object_alloc();
	if (obj == NULL)
		return -ENOMEM;

	drm_gem_private_object_init(dev, &obj->base, args->user_size);
	i915_gem_object_init(obj, &i915_gem_userptr_ops, &lock_class,
			     I915_BO_ALLOC_USER);
	obj->mem_flags = I915_BO_FLAG_STRUCT_PAGE;
	obj->read_domains = I915_GEM_DOMAIN_CPU;
	obj->write_domain = I915_GEM_DOMAIN_CPU;
	i915_gem_object_set_cache_coherency(obj, I915_CACHE_LLC);

	obj->userptr.ptr = args->user_ptr;
	obj->userptr.notifier_seq = ULONG_MAX;
	obj->userptr.notifier.xg_surface = xg_vm_x_is_surface(args->user_ptr, args->user_size);
	if (args->flags & I915_USERPTR_READ_ONLY)
		i915_gem_object_set_readonly(obj);

	/* And keep a pointer to the current->mm for resolving the user pages
	 * at binding. This means that we need to hook into the mmu_notifier
	 * in order to detect if the mmu is destroyed.
	 */
	ret = i915_gem_userptr_init__mmu_notifier(obj);
	if (ret == 0)
		ret = drm_gem_handle_create(file, &obj->base, &handle);

	/* drop reference from allocate - handle holds it now */
	i915_gem_object_put(obj);
	if (ret)
		return ret;

	args->handle = handle;
	return 0;
#else
	return -ENODEV;
#endif
}


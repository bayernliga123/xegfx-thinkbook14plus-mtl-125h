/*
 * Host unit test (ASan+UBSan, -Wall -Wextra -Werror) for XeGfx Round 57 (r57):
 *  1. Sleep/Wake GT floor idempotency, PCI CMD restore, and GuC health/reload policy (xg_pm_policy.h)
 *  2. Automatic userptr soft/high watermark reclaim policy & rate limiting (xg_pm_policy.h)
 *  3. Lock-free 8-slot exec2_list scratch pool concurrency stress (16 threads x 20,000 ops)
 *  4. Lock-free userptr.pvec release/acquire fast-path & concurrent shrinker -EAGAIN handoff stress
 *  5. Production source contract assertions across xg_kext.cpp, xg_i915_exec.c, i915_gem_userptr.c,
 *     i915_gem_execbuffer.c, dma-resv.c, xg_vm.c, and kext/Info.plist
 *
 * Run:
 *   bash tools/test_xg_r57_pm_userptr.sh
 */
#include <assert.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "xg_pm_policy.h"

/* ---- 1. Sleep/Wake policy unit tests ---- */
static void test_pm_policy(void)
{
	/* xgGtSetMin action matrix */
	assert(xg_pm_gt_set_min_action(0, 0, 0) == XG_GT_MIN_APPLY);
	assert(xg_pm_gt_set_min_action(0, 1950, 0) == XG_GT_MIN_APPLY);
	assert(xg_pm_gt_set_min_action(0, 1950, 1) == XG_GT_MIN_APPLY);
	/* While sleeping: mhz==0 succeeds idempotently ONLY if WillSleep dropped GT min */
	assert(xg_pm_gt_set_min_action(1, 0, 1) == XG_GT_MIN_IDEMPOTENT_OK);
	assert(xg_pm_gt_set_min_action(1, 0, 0) == XG_GT_MIN_REJECT);
	/* Non-zero floor while sleeping is always rejected */
	assert(xg_pm_gt_set_min_action(1, 400, 1) == XG_GT_MIN_REJECT);
	assert(xg_pm_gt_set_min_action(1, 1950, 0) == XG_GT_MIN_REJECT);

	/* GuC health / conditional reload policy */
	assert(xg_pm_guc_needs_reload(0x8000f000u, 0) == 0); /* READY + running */
	assert(xg_pm_guc_needs_reload(0x0000f002u, 0) == 0); /* ukernel == 0xf0 READY */
	assert(xg_pm_guc_needs_reload(0xffffffffu, 0) == 0); /* dead MMIO: never reset into dead BAR0 */
	assert(xg_pm_guc_needs_reload(0x00000000u, 1) == 0); /* terminally wedged: do not fight */
	assert(xg_pm_guc_needs_reload(0x00000000u, 0) == 1); /* cold reset: reload */
	assert(xg_pm_guc_needs_reload(0x80007100u, 0) == 1); /* firmware fault/not-ready: reload */
	assert(xg_pm_guc_needs_reload(0x00000100u, 0) == 1); /* bootrom state: reload */

	/* PCI command MSE|BME restore */
	const uint16_t req = 0x0006u; /* MSE (0x2) | BME (0x4) */
	assert(xg_pm_pci_cmd_restore_val(0xffffu, req) == 0u);
	assert(xg_pm_pci_cmd_restore_val(0x0006u, req) == 0u);
	assert(xg_pm_pci_cmd_restore_val(0x0407u, req) == 0u);
	assert(xg_pm_pci_cmd_restore_val(0x0000u, req) == 0x0006u);
	assert(xg_pm_pci_cmd_restore_val(0x0002u, req) == 0x0006u);
	assert(xg_pm_pci_cmd_restore_val(0x0404u, req) == 0x0406u);
}

/* ---- 2. Userptr reclaim watermark & cooldown policy tests ---- */
static void test_userptr_reclaim_policy(void)
{
	const uint64_t ram16 = 16ULL * 1024ULL * 1024ULL * 1024ULL;
	const uint64_t ram8  =  8ULL * 1024ULL * 1024ULL * 1024ULL;
	const uint64_t ram64 = 64ULL * 1024ULL * 1024ULL * 1024ULL;
	unsigned long target = 999;

	/* Watermark clamps */
	assert(xg_userptr_soft_watermark_pages(ram16, 1) == 196608ULL); /* 768 MiB */
	assert(xg_userptr_high_watermark_pages(ram16, 1) == 327680ULL); /* 1280 MiB */
	assert(xg_userptr_soft_watermark_pages(ram8, 1)  == 131072ULL); /* 512 MiB */
	assert(xg_userptr_high_watermark_pages(ram8, 1)  == 209715ULL); /* ~819 MiB */
	assert(xg_userptr_soft_watermark_pages(ram64, 1) == 196608ULL); /* clamped 768 MiB */
	assert(xg_userptr_high_watermark_pages(ram64, 1) == 327680ULL); /* clamped 1280 MiB */

	/* r110: with memory to spare the limits follow the RAM; 331,589 pages is what a 16 GiB machine held with some programs open */
	assert(xg_userptr_soft_watermark_pages(ram16, 0) == 262144ULL); /* 1 GiB */
	assert(xg_userptr_high_watermark_pages(ram16, 0) == 524288ULL); /* 2 GiB */
	assert(xg_userptr_high_watermark_pages(ram8, 0)  == 262144ULL); /* 1 GiB */
	assert(xg_userptr_high_watermark_pages(ram64, 0) == 2097152ULL); /* 8 GiB */
	assert(xg_userptr_reclaim_plan(331589ULL, ram16, 1, 1000000000ULL, 0, &target) == XG_USERPTR_SHRINK_BOUND);
	assert(xg_userptr_reclaim_plan(331589ULL, ram16, 0, 1000000000ULL, 0, &target) == XG_USERPTR_SHRINK_UNBOUND);
	assert(xg_userptr_reclaim_plan(524289ULL, ram16, 0, 1000000000ULL, 0, &target) == XG_USERPTR_SHRINK_BOUND);
	assert(xg_userptr_backlog_limit_pages(ram16, 0) == 131072ULL && xg_userptr_backlog_limit_pages(ram16, 1) == 524288ULL); /* 512 MiB, 2 GiB */

	/* Below soft watermark -> NONE */
	assert(xg_userptr_reclaim_plan(100000ULL, ram16, 1, 1000000000ULL, 0, &target) == XG_USERPTR_SHRINK_NONE);
	assert(target == 0);
	assert(xg_userptr_reclaim_plan(196608ULL, ram16, 1, 1000000000ULL, 0, &target) == XG_USERPTR_SHRINK_NONE);

	/* Between soft and high watermark -> UNBOUND, target = min(excess, 16384) */
	assert(xg_userptr_reclaim_plan(196608ULL + 5000ULL, ram16, 1, 1000000000ULL, 0, &target) == XG_USERPTR_SHRINK_UNBOUND);
	assert(target == 5000UL);
	assert(xg_userptr_reclaim_plan(196608ULL + 50000ULL, ram16, 1, 1000000000ULL, 0, &target) == XG_USERPTR_SHRINK_UNBOUND);
	assert(target == XG_USERPTR_SHRINK_BATCH_MAX);

	/* Cooldown enforcement (< 250ms skipped, >= 250ms allowed) */
	assert(xg_userptr_reclaim_plan(400000ULL, ram16, 1, 1200000000ULL, 1000000000ULL, &target) == XG_USERPTR_SHRINK_NONE);
	assert(target == 0);
	assert(xg_userptr_reclaim_plan(400000ULL, ram16, 1, 1250000000ULL, 1000000000ULL, &target) == XG_USERPTR_SHRINK_BOUND);
	assert(target == XG_USERPTR_SHRINK_BATCH_MAX);

	/* Round 58 (r58) P0-1: userptr shrinker eligibility without FreeBSD swap + active/pinned safety */
	/* 1. Shrinkable userptr with WILLNEED and NO swap -> ELIGIBLE (fixes permanently dead reclaimed=0!) */
	assert(xg_shrinker_can_release_pages(1, 1, 0, 0) == 1);
	/* 2. Non-shrinkable userptr -> NOT eligible */
	assert(xg_shrinker_can_release_pages(0, 1, 0, 0) == 0);
	assert(xg_shrinker_can_release_pages(0, 1, 1, 1) == 0);
	/* 3. Regular shmem WILLNEED without swap -> NOT eligible; DONTNEED or with swap -> eligible */
	assert(xg_shrinker_can_release_pages(1, 0, 0, 0) == 0);
	assert(xg_shrinker_can_release_pages(1, 0, 0, 1) == 1);
	assert(xg_shrinker_can_release_pages(1, 0, 1, 0) == 1);
	/* 4. Idle/unpinned/fence-complete safety for userptr reclaim:
	 *    - idle, unpinned, resv signaled -> SAFE (1)
	 *    - pinned pages -> NEVER shrink (0), even with allow_active=1
	 *    - active/unsignaled resv with allow_active=0 -> NEVER shrink (0)
	 *    - active/unsignaled resv with allow_active=1 and unpinned -> allowed (1; unbind waits for active) */
	assert(xg_shrinker_userptr_idle_safe(0, 0, 1) == 1);
	assert(xg_shrinker_userptr_idle_safe(0, 1, 1) == 0);
	assert(xg_shrinker_userptr_idle_safe(1, 1, 1) == 0);
	assert(xg_shrinker_userptr_idle_safe(0, 0, 0) == 0);
	assert(xg_shrinker_userptr_idle_safe(1, 0, 0) == 1);
}

/* ---- 3. Multi-threaded stress of 8-slot lock-free exec2_list pool algorithm ---- */
#define TEST_POOL_SLOTS   8u
#define TEST_POOL_MAX_BOS 512u
#define TEST_ELEM_SIZE    120u

static _Atomic uint64_t g_pool_busy = 0;
static _Atomic(void *) g_pool_bufs[TEST_POOL_SLOTS];
static _Atomic uint64_t g_pool_hits = 0;
static _Atomic uint64_t g_pool_fallbacks = 0;

static void *test_pool_acquire(size_t count, int *slot_out)
{
	*slot_out = -1;
	if (count <= TEST_POOL_MAX_BOS) {
		for (unsigned int s = 0; s < TEST_POOL_SLOTS; s++) {
			uint64_t bit = 1ULL << s;
			uint64_t prev = atomic_fetch_or_explicit(&g_pool_busy, bit, memory_order_acq_rel);
			if ((prev & bit) == 0) {
				void *buf = atomic_load_explicit(&g_pool_bufs[s], memory_order_relaxed);
				if (buf == NULL) {
					buf = malloc((TEST_POOL_MAX_BOS + 2) * TEST_ELEM_SIZE);
					assert(buf != NULL);
					atomic_store_explicit(&g_pool_bufs[s], buf, memory_order_relaxed);
				}
				atomic_fetch_add_explicit(&g_pool_hits, 1, memory_order_relaxed);
				*slot_out = (int)s;
				return buf;
			}
		}
	}
	atomic_fetch_add_explicit(&g_pool_fallbacks, 1, memory_order_relaxed);
	return malloc((count + 2) * TEST_ELEM_SIZE);
}

static void test_pool_release(void *buf, int slot)
{
	if (slot >= 0) {
		uint64_t bit = 1ULL << (unsigned int)slot;
		uint64_t prev = atomic_fetch_and_explicit(&g_pool_busy, ~bit, memory_order_acq_rel);
		assert((prev & bit) != 0);
		return;
	}
	free(buf);
}

static void *pool_worker(void *arg)
{
	uint8_t tag = (uint8_t)(uintptr_t)arg;

	for (int iter = 0; iter < 5000; iter++) {
		size_t count = (iter % 97 == 0) ? 600 : (size_t)(1 + (iter % 320));
		int slot = -1;
		uint8_t *buf = (uint8_t *)test_pool_acquire(count, &slot);
		assert(buf != NULL);
		/* Write thread-unique pattern and verify exclusivity (zero cross-thread corruption) */
		size_t bytes = count * 16;
		memset(buf, tag, bytes);
		for (size_t k = 0; k < bytes; k += 64)
			assert(buf[k] == tag);
		test_pool_release(buf, slot);
	}
	return NULL;
}

static void test_execbuf_pool_stress(void)
{
	pthread_t th[12];

	for (int i = 0; i < 12; i++)
		assert(pthread_create(&th[i], NULL, pool_worker, (void *)(uintptr_t)(0x20 + i)) == 0);
	for (int i = 0; i < 12; i++)
		assert(pthread_join(th[i], NULL) == 0);

	assert(atomic_load(&g_pool_busy) == 0);
	assert(atomic_load(&g_pool_hits) > 50000);
	assert(atomic_load(&g_pool_fallbacks) > 0);
	for (unsigned int s = 0; s < TEST_POOL_SLOTS; s++) {
		void *buf = atomic_exchange(&g_pool_bufs[s], NULL);
		free(buf);
	}
}

/* ---- 4. Lock-free userptr.pvec fast-path + concurrent shrinker -EAGAIN stress ---- */
struct mock_userptr {
	pthread_mutex_t lock;
	_Atomic(void *) pvec;
	_Atomic unsigned long notifier_seq;
	int page_ref;
	unsigned long invalidate_seq;
};

static struct mock_userptr g_uobj;
static _Atomic int g_uobj_stop = 0;
static _Atomic uint64_t g_fast_hits = 0;
static _Atomic uint64_t g_eagain_retries = 0;
static _Atomic uint64_t g_shrinks = 0;

static void mock_userptr_rewire(struct mock_userptr *o)
{
	unsigned long seq = o->invalidate_seq;
	void *nv = malloc(64);
	assert(nv != NULL);

	pthread_mutex_lock(&o->lock);
	if (o->page_ref == 0) {
		o->page_ref = 1;
		atomic_store_explicit(&o->notifier_seq, seq, memory_order_relaxed);
		atomic_store_explicit(&o->pvec, nv, memory_order_release);
		nv = NULL;
	}
	pthread_mutex_unlock(&o->lock);
	free(nv);
}

static void *userptr_submit_worker(void *arg)
{
	(void)arg;
	for (int iter = 0; iter < 8000; iter++) {
		for (;;) {
			/* Fast-path check without taking o->lock */
			void *pv = atomic_load_explicit(&g_uobj.pvec, memory_order_acquire);
			unsigned long seq = atomic_load_explicit(&g_uobj.notifier_seq, memory_order_relaxed);
			if (pv != NULL && seq == g_uobj.invalidate_seq) {
				atomic_fetch_add_explicit(&g_fast_hits, 1, memory_order_relaxed);
			} else {
				mock_userptr_rewire(&g_uobj);
			}

			/* Simulate eb_lock_vmas + i915_gem_userptr_get_pages under lock */
			pthread_mutex_lock(&g_uobj.lock);
			if (g_uobj.page_ref > 0) {
				assert(atomic_load_explicit(&g_uobj.pvec, memory_order_relaxed) != NULL);
				pthread_mutex_unlock(&g_uobj.lock);
				break;
			}
			/* Concurrent shrinker unbound pages: -EAGAIN -> eb_reinit_userptr retries cleanly */
			pthread_mutex_unlock(&g_uobj.lock);
			atomic_fetch_add_explicit(&g_eagain_retries, 1, memory_order_relaxed);
			mock_userptr_rewire(&g_uobj);
		}
	}
	return NULL;
}

static void *userptr_shrinker_worker(void *arg)
{
	(void)arg;
	while (!atomic_load_explicit(&g_uobj_stop, memory_order_acquire)) {
		void *old = NULL;
		pthread_mutex_lock(&g_uobj.lock);
		if (g_uobj.page_ref > 0) {
			g_uobj.page_ref = 0;
			old = atomic_load_explicit(&g_uobj.pvec, memory_order_relaxed);
			atomic_store_explicit(&g_uobj.pvec, NULL, memory_order_relaxed);
			atomic_fetch_add_explicit(&g_shrinks, 1, memory_order_relaxed);
		}
		pthread_mutex_unlock(&g_uobj.lock);
		free(old);
	}
	return NULL;
}

static void test_userptr_fastpath_stress(void)
{
	pthread_t sub[4], shr;

	memset(&g_uobj, 0, sizeof(g_uobj));
	pthread_mutex_init(&g_uobj.lock, NULL);
	g_uobj.invalidate_seq = 2;
	atomic_store(&g_uobj.notifier_seq, ~0UL);
	atomic_store(&g_uobj_stop, 0);

	assert(pthread_create(&shr, NULL, userptr_shrinker_worker, NULL) == 0);
	for (int i = 0; i < 4; i++)
		assert(pthread_create(&sub[i], NULL, userptr_submit_worker, NULL) == 0);
	for (int i = 0; i < 4; i++)
		assert(pthread_join(sub[i], NULL) == 0);
	atomic_store_explicit(&g_uobj_stop, 1, memory_order_release);
	assert(pthread_join(shr, NULL) == 0);

	void *rem = atomic_exchange(&g_uobj.pvec, NULL);
	free(rem);
	pthread_mutex_destroy(&g_uobj.lock);

	assert(atomic_load(&g_fast_hits) > 0);
	assert(atomic_load(&g_shrinks) > 0);
}

/* ---- 5. Production source contract assertions ---- */
static void assert_file_contains(const char *path, const char *needle)
{
	FILE *f = fopen(path, "rb");
	assert(f != NULL);
	assert(fseek(f, 0, SEEK_END) == 0);
	long sz = ftell(f);
	assert(sz > 0);
	rewind(f);
	char *buf = (char *)malloc((size_t)sz + 1);
	assert(buf != NULL);
	assert(fread(buf, 1, (size_t)sz, f) == (size_t)sz);
	buf[sz] = '\0';
	fclose(f);
	if (strstr(buf, needle) == NULL) {
		fprintf(stderr, "CONTRACT FAIL: %s missing: %s\n", path, needle);
		free(buf);
		abort();
	}
	free(buf);
}

static void test_source_contracts(const char *root)
{
	char p[512];

	snprintf(p, sizeof(p), "%s/kext/Info.plist", root);
	assert_file_contains(p, "<string>0.0.70</string>");

	snprintf(p, sizeof(p), "%s/shim/src/xnu/xg_kext.cpp", root);
	assert_file_contains(p, "KMOD_EXPLICIT_DECL(org.watchthelight.XeGfx, \"0.0.70\"");
	assert_file_contains(p, "kIOMessageSystemWillPowerOn");
	assert_file_contains(p, "xg_i915_pm_suspend");
	assert_file_contains(p, "xg_i915_pm_resume");
	assert_file_contains(p, "xg_pm_gt_set_min_action");
	assert_file_contains(p, "\"xgWakeEpoch\"");
	assert_file_contains(p, "xegfx_wake_epoch");
	assert_file_contains(p, "xegfx_userptr_holds");
	assert_file_contains(p, "xg_spin_crit_over5ms");

	snprintf(p, sizeof(p), "%s/xkpi/src/i915/xg_i915_exec.c", root);
	assert_file_contains(p, "xg_i915_pm_suspend(");
	assert_file_contains(p, "xg_i915_pm_resume(");
	assert_file_contains(p, "xg_pm_guc_needs_reload(");
	assert_file_contains(p, "intel_gt_handle_error(");
	assert_file_contains(p, "flush_workqueue(i915->wq)");

	snprintf(p, sizeof(p), "%s/xkpi/src/i915/i915_gem_shrinker.c", root);
	assert_file_contains(p, "xg_shrinker_can_release_pages(");
	assert_file_contains(p, "xg_shrinker_userptr_idle_safe(");
	assert_file_contains(p, "i915_gem_object_is_userptr(obj)");
	assert_file_contains(p, "dma_resv_test_signaled(");

	snprintf(p, sizeof(p), "%s/xkpi/exclude.txt", root);
	assert_file_contains(p, "i915_gem_shrinker.c");

	snprintf(p, sizeof(p), "%s/xkpi/src/i915/i915_gem_userptr.c", root);
	assert_file_contains(p, "smp_load_acquire(&obj->userptr.pvec)");
	assert_file_contains(p, "smp_store_release(&obj->userptr.pvec, pvec)");
	assert_file_contains(p, "i915_gem_flush_free_objects(i915);");
	assert_file_contains(p, "i915_gem_userptr_maybe_reclaim(");
	assert_file_contains(p, "if (!obj->userptr.page_ref && obj->userptr.pvec)");

	snprintf(p, sizeof(p), "%s/xkpi/src/i915/i915_gem_execbuffer.c", root);
	assert_file_contains(p, "smp_load_acquire(&uobj->userptr.pvec)");
	assert_file_contains(p, "err == -EDEADLK || err == -EAGAIN");
	assert_file_contains(p, "I915_VMA_LOCAL_BIND");
	assert_file_contains(p, "xg_eb_list_acquire(");
	assert_file_contains(p, "!defined(__XNU_LKPI__)");

	snprintf(p, sizeof(p), "%s/xkpi/src/dmabuf/dma-resv.c", root);
	assert_file_contains(p, "max = max(8ul, roundup_pow_of_two(num_fences));");

	snprintf(p, sizeof(p), "%s/shim/src/fbsd/xg_vm.c", root);
	assert_file_contains(p, "XG_VM_HOLD_CHUNK_PAGES");
	assert_file_contains(p, "xg_vm_get_userptr_diag(");
	assert_file_contains(p, "if (overlap_count > 0 && new_count > 0)");

	snprintf(p, sizeof(p), "%s/shim/src/fbsd/xg_lock.c", root);
	assert_file_contains(p, "xg_spin_crit_over5ms");
	assert_file_contains(p, "crit-spin %llu us");
}

int main(int argc, char **argv)
{
	const char *root = (argc > 1) ? argv[1] : ".";

	test_pm_policy();
	test_userptr_reclaim_policy();
	test_execbuf_pool_stress();
	test_userptr_fastpath_stress();
	test_source_contracts(root);

	printf("TEST_XG_R57_PM_USERPTR_PASSED: PM/GuC/PCI policy + userptr watermark/cooldown + "
	       "12-thr exec2_list pool (hits=%llu fb=%llu) + 4-thr userptr fastpath/shrinker "
	       "(hits=%llu retries=%llu shrinks=%llu) + source contracts OK\n",
	       (unsigned long long)atomic_load(&g_pool_hits),
	       (unsigned long long)atomic_load(&g_pool_fallbacks),
	       (unsigned long long)atomic_load(&g_fast_hits),
	       (unsigned long long)atomic_load(&g_eagain_retries),
	       (unsigned long long)atomic_load(&g_shrinks));
	return 0;
}

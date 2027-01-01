#!/bin/bash
# test_xg_userptr_idle.sh [other tree]: when macOS is short of memory, surfaces that the GPU does not use are no longer kept wired
# (xkpi/src/i915/i915_gem_userptr.c). Runs the real functions against a model: objects with bindings, fences and locks, pages with
# holders, a clock that every page given back moves on, and macOS that reports a level. Works on trees from before r115 too; there it
# shows that memory idle for an hour stays wired, and that the shrinker takes what has just been wired.
set -euo pipefail
cd "$(dirname "$0")/.."; TREE=${1:-.}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/linux"; for h in types compiler mm_types; do : > "$T/linux/$h.h"; done
python3 -I - "$TREE/xkpi/src/i915" "$T" <<'P'
import re, sys
def src(n): return open(f'{sys.argv[1]}/{n}.c', encoding='utf-8').read()
def fn(s, *names):
    out = ''
    for n in names:
        m = re.search(r'^(?:static |inline |I915_SELFTEST_EXPORT )*[a-z][\w ]*[ *\n]+' + n + r'\([^;{]*\)\n\{.*?^\}\n', s, re.S | re.M)
        if not m: sys.exit(f'no function {n}')
        out += m.group(0) + '\n'
    return out
u, shr, vma, pages = map(src, ('i915_gem_userptr', 'i915_gem_shrinker', 'i915_vma', 'i915_gem_pages'))
u = re.sub(r'^#include "[^"]*"\n', lambda m: '\0' if 'xg_' in m.group(0) else '', u, flags=re.M)
block = u[u.rindex('\0') + 1:u.index('#ifdef CONFIG_MMU_NOTIFIER')]
new = 'xg_userptr_work' in block
o = f'#define NEW {int(new)}\n'
o += fn(vma, '__vma_put_pages', 'i915_vma_get_pages', 'i915_vma_put_pages', 'vma_unbind_pages') + fn(pages, '____i915_gem_object_get_pages', '__i915_gem_object_get_pages')
o = o.replace('static void __vma_put_pages', 'static int i915_gem_object_pin_pages(struct drm_i915_gem_object *obj);\nstatic void __vma_put_pages', 1)
shrink = fn(shr, 'swap_available', 'can_release_pages', 'drop_pages', 'try_to_writeback', 'i915_gem_shrink')
rest = fn(u, 'i915_gem_object_userptr_drop_ref', 'i915_gem_userptr_get_pages', 'i915_gem_userptr_put_pages', 'i915_gem_object_userptr_unbind', 'i915_gem_object_userptr_submit_init', 'i915_gem_userptr_release')
x = open(f'{sys.argv[1]}/../../../shim/src/xnu/xg_vm.cpp', encoding='utf-8').read().replace('extern "C" ', '')
level = 'extern int xg_i915_reclaim;\n' + fn(x, 'xg_vm_x_memory_level', 'xg_vm_x_memory_tight') if 'mach_vm_pressure_level_monitor(FALSE' in x else \
    'static int xg_vm_x_memory_level(void) { unsigned l; return mach_vm_pressure_level_monitor(0, &l) ? 0 : l ? l + 1 & 6 : 1; }\nstatic int xg_vm_x_memory_tight(void) { return level != 1; }\n'
open(sys.argv[2] + '/level.inc', 'w').write(level)
open(sys.argv[2] + '/a.inc', 'w').write(o)
open(sys.argv[2] + '/b.inc', 'w').write(shrink + block + rest)
P
cat > "$T/t.c" <<'C'
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "xg_pm_policy.h"
#define FAIL(...) do { printf("FAIL line %d, %s: ", __LINE__, scenario); printf(__VA_ARGS__); puts(""); fflush(stdout); _exit(1); } while (0)
#define CHECK(c, ...) do { if (!(c)) FAIL(__VA_ARGS__); } while (0)
static const char *scenario = "start";

/* ---- Linux ---- */
typedef uint64_t u64; typedef int64_t s64; typedef uint32_t u32; typedef int64_t ktime_t;
typedef struct { int v; } atomic_t; typedef struct { s64 v; } atomic64_t; typedef unsigned gfp_t; typedef void *intel_wakeref_t;
#define SC __ATOMIC_SEQ_CST
#define READ_ONCE(x) __atomic_load_n(&(x), SC)
#define WRITE_ONCE(x, y) __atomic_store_n(&(x), (y), SC)
#define smp_load_acquire(p) __atomic_load_n(p, SC)
#define smp_store_release(p, y) __atomic_store_n(p, y, SC)
#define smp_mb__before_atomic() ((void)0)
#define atomic_read(a) READ_ONCE((a)->v)
#define atomic_set(a, n) WRITE_ONCE((a)->v, n)
#define atomic_inc(a) ((void)__atomic_add_fetch(&(a)->v, 1, SC))
#define atomic_dec(a) ((void)__atomic_sub_fetch(&(a)->v, 1, SC))
#define atomic_add(n, a) ((void)__atomic_add_fetch(&(a)->v, n, SC))
#define atomic_sub_return(n, a) __atomic_sub_fetch(&(a)->v, n, SC)
#define atomic_add_unless(a, n, u) ({ int _o = atomic_read(a); while (_o != (u) && !__atomic_compare_exchange_n(&(a)->v, &_o, _o + (n), false, SC, SC)) ; _o != (u); })
#define atomic64_read(a) READ_ONCE((a)->v)
#define atomic64_set(a, n) WRITE_ONCE((a)->v, n)
#define atomic64_add(n, a) ((void)__atomic_add_fetch(&(a)->v, n, SC))
#define atomic_load_int(p) READ_ONCE(*(p))
#define VPRC_WIRE_COUNT(c) (c)
#define likely(x) (x)
#define unlikely(x) (x)
#define max(a, b) ({ __typeof__(a) _a = (a); __typeof__(b) _b = (b); _a > _b ? _a : _b; })
#define max_t(t, a, b) ({ t _a = (a), _b = (b); _a > _b ? _a : _b; })
#define container_of(p, t, m) ((t *)((char *)(p) - __builtin_offsetof(t, m)))
#define overflows_type(x, t) ((x) > UINT_MAX)
#define fetch_and_zero(p) ({ __typeof__(*(p)) _t = *(p); *(p) = 0; _t; })
#define GEM_BUG_ON(x) do { if (x) FAIL("GEM_BUG_ON(%s)", #x); } while (0)
#define GEM_WARN_ON(x) ({ if (x) FAIL("GEM_WARN_ON(%s)", #x); 0; })
#define WARN_ON_ONCE(x) ((void)(x))
#define lockdep_assert_held(x) ((void)0)
#define assert_object_held(x) ((void)0)
#define assert_object_held_shared(x) ((void)0)
#define trace_i915_gem_shrink(a, b, c) ((void)0)
#define IS_ERR(p) ((unsigned long)(p) > -4096ul)
#define PTR_ERR(p) ((long)(p))
#define MAX_ERRNO 4095
#define I915_SELFTEST_EXPORT static
#define PAGE_SHIFT 12
#define PAGE_SIZE 4096ul
#define GFP_KERNEL 0
#define FOLL_WRITE 1
#define BIT(n) (1ul << (n))
#define kmalloc(n, f) malloc(n)
#define kvmalloc_array(n, s, f) calloc(n, s)
#define kfree free
#define kvfree free
#define msecs_to_jiffies(ms) (ms)
#define system_unbound_wq NULL
struct list_head { struct list_head *next, *prev; };
#define LIST_HEAD(n) struct list_head n = { &(n), &(n) }
#define INIT_LIST_HEAD(l) ((l)->next = (l)->prev = (l))
#define list_empty(l) ((l)->next == (l))
static void list_add_tail(struct list_head *e, struct list_head *l) { e->prev = l->prev; e->next = l; l->prev->next = e; l->prev = e; }
static void list_del(struct list_head *e) { CHECK(e->next && e->prev, "list_del of something that is in no list"); e->prev->next = e->next; e->next->prev = e->prev; e->next = e->prev = NULL; }
static void list_move_tail(struct list_head *e, struct list_head *l) { list_del(e); list_add_tail(e, l); }
static void list_splice_tail(struct list_head *a, struct list_head *l) { while (!list_empty(a)) list_move_tail(a->next, l); }
#define list_first_entry_or_null(l, t, m) (list_empty(l) ? NULL : container_of((l)->next, t, m))
#define list_for_each_entry(p, l, m) for (p = container_of((l)->next, __typeof__(*p), m); &p->m != (l); p = container_of(p->m.next, __typeof__(*p), m))
static __thread int worker, list_held;	/* this thread runs the worker; it holds the lock of the worker's list */
struct mutex { pthread_mutex_t m; int kind; };
enum { ANY, OBJECT, SPACE, LIST };
#define DEFINE_MUTEX(n) struct mutex n = { PTHREAD_ERRORCHECK_MUTEX_INITIALIZER, LIST }
static void mutex_lock(struct mutex *m)
{
	CHECK(!worker || m->kind == LIST, "the worker waits for a lock of an %s", m->kind == OBJECT ? "object" : "address space");
	CHECK(!list_held, "waits for a lock with the list locked");
	CHECK(pthread_mutex_lock(&m->m) == 0, "deadlock"); list_held += m->kind == LIST;
}
static int mutex_trylock(struct mutex *m) { return pthread_mutex_trylock(&m->m) == 0; }
static void mutex_unlock(struct mutex *m) { list_held -= m->kind == LIST; CHECK(pthread_mutex_unlock(&m->m) == 0, "unlock of a lock that this thread does not hold"); }
typedef pthread_mutex_t spinlock_t;
#define spin_lock_irqsave(l, f) ((void)(f), pthread_mutex_lock(l))
#define spin_unlock_irqrestore(l, f) ((void)(f), pthread_mutex_unlock(l))
struct kref { int n; };
static int kref_get_unless_zero(struct kref *k) { int o = READ_ONCE(k->n); while (o && !__atomic_compare_exchange_n(&k->n, &o, o + 1, false, SC, SC)) ; return o != 0; }

/* ---- time, the worker, macOS ---- */
static u64 now = 1000000000ull; static int level = 1, level_reads, wq_dummy; static long long wired;
#define SEC 1000000000ull
static u64 ktime_get_ns(void) { return READ_ONCE(now); }
#define ktime_to_ns(t) ((u64)(t))
struct work_struct { int unused; };
struct delayed_work { struct work_struct work; void (*fn)(struct work_struct *); u64 due; pthread_mutex_t running; };
#define INIT_DELAYED_WORK(w, f) ((w)->fn = (f), (w)->due = 0, pthread_mutex_init(&(w)->running, NULL))
static int slow_queue;	/* 1: the next thread that queues loses the CPU right before it, 2: that is now */
static bool queue_delayed_work(int *wq, struct delayed_work *w, unsigned ms) { CHECK(wq, "no queue"); if (READ_ONCE(slow_queue) == 1) { WRITE_ONCE(slow_queue, 2); usleep(20000); } u64 none = 0; return __atomic_compare_exchange_n(&w->due, &none, ktime_get_ns() + ms * 1000000ull, false, SC, SC); }
static __attribute__((unused)) bool mod_delayed_work(int *wq, struct delayed_work *w, unsigned ms) { CHECK(wq, "no queue"); return __atomic_exchange_n(&w->due, ktime_get_ns() + ms * 1000000ull, SC) != 0; }
static void queue_work(int *wq, struct work_struct *w) { (void)wq; (void)w; }
static bool cancel_delayed_work_sync(struct delayed_work *w) { WRITE_ONCE(w->due, 0); pthread_mutex_lock(&w->running); pthread_mutex_unlock(&w->running); return true; }
static void (*at_look)(void);	/* what another thread does right after the worker has started */
typedef int kern_return_t; enum { KERN_SUCCESS, KERN_FAILURE = 5, FALSE = 0 };
static kern_return_t mach_vm_pressure_level_monitor(int wait, unsigned *out)	/* level: 1 normal, 2 warning, 4 critical, 0 cannot be read */
{
	void (*f)(void) = __atomic_exchange_n(&at_look, NULL, SC);
	if (f) f();
	const int l = READ_ONCE(level);
	CHECK(!wait, "waits for a shortage"); __atomic_add_fetch(&level_reads, 1, SC); *out = l < 2 ? 0 : l == 2 ? 1 : 3; return l ? KERN_SUCCESS : KERN_FAILURE;
}
#include "level.inc"
static unsigned long long xg_vm_x_memsize(void) { return 16ull << 30; }
static long long xg_vm_x_userptr_pages(void) { return READ_ONCE(wired); }
static long long xg_vm_x_userptr_refused(void) { return 0; }
static void xg_i915_gem_wait_backlog(long long p, unsigned ms) { (void)p; (void)ms; }
static long long xg_i915_gem_free_backlog(void) { return 0; }

/* ---- i915 ---- */
struct page { int ref_count; };
struct mm_struct { int gone; }; static void mmgrab(struct mm_struct *m) { (void)m; } static void mmdrop(struct mm_struct *m) { (void)m; }
#include <linux/mmu_notifier.h>
struct task { struct mm_struct *mm; }; static __thread struct task me;
#define current (&me)
enum { DMA_FENCE_FLAG_SIGNALED_BIT, DMA_FENCE_FLAG_TIMESTAMP_BIT }; enum { DMA_RESV_USAGE_BOOKKEEP = 3 };
struct dma_fence { unsigned long flags; ktime_t timestamp; u64 end; };	/* end: when the GPU is done */
struct dma_resv { struct mutex lock; struct dma_fence fence[2]; };	/* two engines; end 0: none */
struct dma_resv_iter { struct dma_resv *obj; int i; };
static struct dma_fence *dma_resv_iter_next(struct dma_resv_iter *c)
{
	while (c->i < 2) {
		struct dma_fence *f = &c->obj->fence[c->i++];
		if (f->end && !f->flags && f->end <= ktime_get_ns()) { f->timestamp = (s64)f->end; f->flags = BIT(DMA_FENCE_FLAG_SIGNALED_BIT) | BIT(DMA_FENCE_FLAG_TIMESTAMP_BIT); }
		if (f->end) return f;
	}
	return NULL;
}
#define dma_resv_for_each_fence(c, r, u, f) for ((c)->obj = (r), (c)->i = 0, (void)(u), f = dma_resv_iter_next(c); f; f = dma_resv_iter_next(c))
#define test_bit(b, p) ((*(p) >> (b)) & 1)
static bool dma_resv_test_signaled(struct dma_resv *r, int u) { struct dma_resv_iter c; struct dma_fence *f; dma_resv_for_each_fence(&c, r, u, f) if (!f->flags) return false; return true; }
struct sg_table { int pages; };
struct drm_i915_private { int *wq, *unordered_wq; int runtime_pm, drm; struct { spinlock_t obj_lock; struct list_head purge_list, shrink_list; struct work_struct free_work; } mm; } dev;
struct intel_gt { int x; };
struct i915_address_space { struct mutex mutex; };
struct drm_i915_gem_object;
struct i915_vma { struct drm_i915_gem_object *obj; struct i915_address_space *vm; atomic_t pages_count; struct sg_table *pages; int page_sizes; bool bound; };
#define I915_VMA_PAGES_BIAS 24
#define I915_VMA_PAGES_ACTIVE (BIT(24) | 1)
struct drm_i915_gem_object_ops { int (*get_pages)(struct drm_i915_gem_object *); void (*put_pages)(struct drm_i915_gem_object *, struct sg_table *); int (*shrink)(struct drm_i915_gem_object *, unsigned); };
struct drm_i915_gem_object {
	struct { struct kref refcount; size_t size; struct dma_resv *resv, own; struct { struct drm_i915_private *dev; } *dev; } base;
	const struct drm_i915_gem_object_ops *ops;
	struct { struct list_head link; struct sg_table *pages; atomic_t pages_pin_count; int madv, page_sizes; bool dirty; void *mapping; } mm;
	bool cache_coherent, cache_dirty;
	struct { uintptr_t ptr; unsigned long notifier_seq; struct mmu_interval_notifier notifier; struct page **pvec; int page_ref; } userptr;
	struct i915_vma vma; unsigned tlb; struct drm_i915_gem_object *next_free; const char *name;
};
#define to_i915(d) ((void)(d), &dev)
enum { I915_MADV_WILLNEED, I915_MADV_DONTNEED }; enum { I915_SHRINK_UNBOUND = 1, I915_SHRINK_BOUND = 2, I915_SHRINK_ACTIVE = 4, I915_SHRINK_VMAPS = 8, I915_SHRINK_WRITEBACK = 16 };
enum { I915_GEM_OBJECT_UNBIND_ACTIVE = 1, I915_GEM_OBJECT_UNBIND_TEST = 4, I915_GEM_OBJECT_UNBIND_VM_TRYLOCK = 8 };
enum { I915_GEM_OBJECT_SHRINK_NO_GPU_WAIT = 1, I915_GEM_OBJECT_SHRINK_WRITEBACK = 2 };
struct i915_gem_ww_ctx;
#define i915_gem_object_trylock(o, ww) mutex_trylock(&(o)->base.resv->lock)
#define i915_gem_object_lock(o, ww) (mutex_lock(&(o)->base.resv->lock), 0)
#define i915_gem_object_lock_interruptible i915_gem_object_lock
#define i915_gem_object_unlock(o) mutex_unlock(&(o)->base.resv->lock)
#define i915_gem_object_has_pages(o) ((o)->mm.pages != NULL)
#define i915_gem_object_has_pinned_pages(o) atomic_read(&(o)->mm.pages_pin_count)
#define __i915_gem_object_unpin_pages(o) atomic_dec(&(o)->mm.pages_pin_count)
#define i915_gem_object_unpin_pages __i915_gem_object_unpin_pages
#define i915_gem_object_is_userptr(o) true
#define i915_gem_object_is_shrinkable(o) true
#define i915_gem_object_is_framebuffer(o) false
#define i915_gem_object_is_readonly(o) false
#define i915_gem_object_can_bypass_llc(o) false
#define I915_BO_CACHE_COHERENT_FOR_WRITE 1
#define i915_sg_segment_size(d) (~0u)
#define sg_alloc_table_from_pages_segment(st, p, n, o, s, m, g) ((st)->pages = (int)(n), 0)
#define sg_free_table(st) ((void)(st))
#define i915_gem_gtt_prepare_pages(o, st) 0
#define i915_gem_gtt_finish_pages(o, st) ((void)0)
#define __i915_gem_object_release_shmem(o, p, d) ((void)0)
struct sgt_iter { int x; };
#define for_each_sgt_page(p, it, st) for ((void)(it), (void)(st), p = NULL; p; )
#define trylock_page(p) false
#define set_page_dirty(p) ((void)(p))
#define unlock_page(p) ((void)(p))
#define mark_page_accessed(p) ((void)(p))
#define drm_dbg(d, ...) ((void)(d))
#define is_vmalloc_addr(p) false
#define intel_vm_no_concurrent_access_wa(i) false
#define intel_runtime_pm_get_if_in_use(r) ((void *)(r))
#define intel_runtime_pm_put(r, w) ((void)(w))
#define for_each_gt(gt, i, id) for ((void)(i), (void)(id), gt = NULL; gt; )
#define intel_gt_retire_requests(gt) ((void)(gt))
#define get_nr_swap_pages() 0
#define xg_i915_shrink_helps(i) true
static void i915_gem_flush_free_objects(struct drm_i915_private *i) { (void)i; }
static int __i915_vma_get_pages(struct i915_vma *v) { v->pages = v->obj->mm.pages; return 0; }
static void __i915_gem_object_set_pages(struct drm_i915_gem_object *o, struct sg_table *st) { o->mm.pages = st; pthread_mutex_lock(&dev.mm.obj_lock); list_add_tail(&o->mm.link, &dev.mm.shrink_list); pthread_mutex_unlock(&dev.mm.obj_lock); }
#include "a.inc"
static int i915_gem_object_pin_pages(struct drm_i915_gem_object *obj) { return atomic_add_unless(&obj->mm.pages_pin_count, 1, 0) ? 0 : __i915_gem_object_get_pages(obj); }

/* pages: an address is the address of the pages of a surface; every page that nobody holds any more costs its giver 1.5 us */
static int pin_user_pages_fast(uintptr_t a, int n, unsigned f, struct page **p)
{
	struct page *pg = (struct page *)a; (void)f;
	if (READ_ONCE(current->mm->gone)) return -EFAULT;
	n = n > 64 ? 64 : n;
	for (int i = 0; i < n; i++) if (__atomic_add_fetch(&(p[i] = pg + i)->ref_count, 1, SC) == 1) __atomic_add_fetch(&wired, 1, SC);
	return n;
}
#undef PAGE_SIZE
#define PAGE_SIZE sizeof(struct page)	/* pin_user_pages_fast(ptr + pinned * PAGE_SIZE) */
static void xg_vm_unpin_user_pages(struct page **p, unsigned long n)
{
	long gone = 0;
	for (unsigned long i = 0; i < n; i++) { int c = __atomic_sub_fetch(&p[i]->ref_count, 1, SC); CHECK(c >= 0, "a page was given back twice"); gone += c == 0; }
	__atomic_sub_fetch(&wired, gone, SC); __atomic_add_fetch(&now, (u64)gone * 1500 + n * 50, SC);
}
static unsigned tlb_now = 1, tlb_done; static int tlb_questions, guc_silent; static pthread_mutex_t tlb_lock = PTHREAD_MUTEX_INITIALIZER;
static bool active(struct drm_i915_gem_object *o) { return max(o->base.resv->fence[0].end, o->base.resv->fence[1].end) > ktime_get_ns(); }
static int i915_gem_object_unbind(struct drm_i915_gem_object *o, unsigned long flags)
{
	struct i915_vma *v = &o->vma;
	if (!v->bound) return 0;
	if (flags & I915_GEM_OBJECT_UNBIND_TEST) return -EBUSY;
	if (active(o) && !(flags & I915_GEM_OBJECT_UNBIND_ACTIVE)) return -EBUSY;
	CHECK(!active(o), "waits for the GPU");
	if (flags & I915_GEM_OBJECT_UNBIND_VM_TRYLOCK) { if (!mutex_trylock(&v->vm->mutex)) return -EBUSY; } else mutex_lock(&v->vm->mutex);
	v->bound = false; o->tlb = __atomic_add_fetch(&tlb_now, 1, SC); vma_unbind_pages(v);
	mutex_unlock(&v->vm->mutex);
	return 0;
}
static struct sg_table *__i915_gem_object_unset_pages(struct drm_i915_gem_object *o)
{
	CHECK(!o->vma.bound, "%s: pages go while the GPU can reach them", o->name);
	if (!o->mm.pages) return NULL;
	pthread_mutex_lock(&tlb_lock);
	if (o->tlb > tlb_done) { tlb_questions++; if (READ_ONCE(guc_silent)) { pthread_mutex_unlock(&tlb_lock); return (void *)-EAGAIN; } tlb_done = READ_ONCE(tlb_now); }
	pthread_mutex_unlock(&tlb_lock);
	pthread_mutex_lock(&dev.mm.obj_lock); list_del(&o->mm.link); pthread_mutex_unlock(&dev.mm.obj_lock);
	return fetch_and_zero(&o->mm.pages);
}
static void i915_gem_userptr_put_pages(struct drm_i915_gem_object *o, struct sg_table *p);
static int __i915_gem_object_put_pages(struct drm_i915_gem_object *o)
{
	if (i915_gem_object_has_pinned_pages(o)) return -EBUSY;
	struct sg_table *p = __i915_gem_object_unset_pages(o);
	if (IS_ERR(p)) return (int)PTR_ERR(p);
	i915_gem_userptr_put_pages(o, p); return 0;
}
/* as if every GT were dead: what it owes goes back unconfirmed in a shortage */
static int xg_i915_shrink_put_pages(struct drm_i915_gem_object *o) { int err = __i915_gem_object_put_pages(o); if (err != -EAGAIN || !xg_vm_x_memory_tight()) return err; o->tlb = 0; return __i915_gem_object_put_pages(o); }
static struct drm_i915_gem_object *closed; static pthread_mutex_t closed_lock = PTHREAD_MUTEX_INITIALIZER;
static void i915_gem_object_put(struct drm_i915_gem_object *o)
{
	if (__atomic_sub_fetch(&o->base.refcount.n, 1, SC)) return;
	pthread_mutex_lock(&closed_lock); o->next_free = closed; closed = o; pthread_mutex_unlock(&closed_lock);
}
#include "b.inc"

/* ---- programs ---- */
static struct i915_address_space space[3]; static struct mm_struct mm[3]; static struct { struct drm_i915_private *dev; } drm = { &dev };
static const struct drm_i915_gem_object_ops ops = { i915_gem_userptr_get_pages, i915_gem_userptr_put_pages, NULL };
static struct drm_i915_gem_object *object(int program, struct page *memory, size_t pages, bool surface, const char *name)
{
	struct drm_i915_gem_object *o = calloc(1, sizeof(*o));
	o->base.refcount.n = 1; o->base.size = pages << PAGE_SHIFT; o->base.resv = &o->base.own; o->base.own.lock = (struct mutex){ PTHREAD_ERRORCHECK_MUTEX_INITIALIZER, OBJECT }; o->base.dev = (void *)&drm;
	o->ops = &ops; o->userptr.ptr = (uintptr_t)memory; o->userptr.notifier_seq = ULONG_MAX; mmu_interval_notifier_insert(&o->userptr.notifier, &mm[program], 0, 0, NULL);
	o->vma.obj = o; o->vma.vm = &space[program]; o->name = name; (void)surface;
#if NEW
	o->userptr.notifier.xg_surface = surface;
#endif
	return o;
}
static struct page *memory(size_t pages) { return calloc(pages, sizeof(struct page)); }
static bool is_wired(struct drm_i915_gem_object *o) { return READ_ONCE(o->userptr.pvec) != NULL; }
static int again, pause_us;	/* pause_us: the thread loses the CPU now and then, between the look at the object and its lock */
/* one execbuffer with one object, as i915 does it; engine 0 or 1 is busy with it for gpu_ns */
static int submit(struct drm_i915_gem_object *o, int engine, u64 gpu_ns)
{
	struct i915_vma *v = &o->vma; int err;
	current->mm = o->userptr.notifier.mm;
retry:
	if ((err = i915_gem_object_userptr_submit_init(o))) return err;
	if (pause_us && ktime_get_ns() % 16 == 0) usleep(pause_us);
	i915_gem_object_lock(o, NULL);
	if (!v->bound && !(err = i915_vma_get_pages(v))) { mutex_lock(&v->vm->mutex); atomic_add(I915_VMA_PAGES_ACTIVE, &v->pages_count); v->bound = true; mutex_unlock(&v->vm->mutex); i915_vma_put_pages(v); }
	if (!err) { CHECK(v->bound && o->mm.pages && READ_ONCE(((struct page *)o->userptr.ptr)->ref_count) > 0, "%s: the GPU works with pages that are not wired", o->name); o->base.own.fence[engine] = (struct dma_fence){ 0, 0, ktime_get_ns() + gpu_ns + 1 }; }
	i915_gem_object_unlock(o);
	if (err == -EAGAIN) { __atomic_add_fetch(&again, 1, SC); goto retry; }
	return err;
}
/* the worker that frees closed objects */
static void free_closed(void)
{
	pthread_mutex_lock(&closed_lock); struct drm_i915_gem_object *o = closed, *n; closed = NULL; pthread_mutex_unlock(&closed_lock);
	for (; o; o = n) {
		n = o->next_free;
		while (active(o)) { __atomic_add_fetch(&now, 1000000, SC); usleep(10); }
		if (o->vma.bound) { mutex_lock(&o->vma.vm->mutex); o->vma.bound = false; o->tlb = __atomic_add_fetch(&tlb_now, 1, SC); vma_unbind_pages(&o->vma); mutex_unlock(&o->vma.vm->mutex); }
		if (o->mm.pages) { struct sg_table *p = __i915_gem_object_unset_pages(o); CHECK(!IS_ERR(p), "silent"); i915_gem_userptr_put_pages(o, p); }
		CHECK(!o->userptr.pvec && !o->userptr.page_ref, "%s: freed with its pages", o->name); free(o);
	}
}
static u64 busy_ns, busy_max; static int rounds;
#if NEW
#define WORK xg_idle.work
static void work_once(void)
{
	pthread_mutex_lock(&WORK.running);
	if (READ_ONCE(WORK.due)) { WRITE_ONCE(WORK.due, 0); u64 t = ktime_get_ns(); worker = 1; WORK.fn(&WORK.work); worker = 0; t = ktime_get_ns() - t; busy_ns += t; busy_max = max(busy_max, t); rounds++; }
	pthread_mutex_unlock(&WORK.running);
}
static bool due(u64 stop) { return READ_ONCE(WORK.due) && WORK.due <= stop; }
static u64 due_at(void) { return WORK.due; }
#else
static u64 next_old; static void work_once(void) { next_old = now + SEC / 4; u64 t = now; xg_i915_userptr_reclaim(&dev); busy_ns += now - t; rounds++; } static bool due(u64 stop) { return next_old <= stop; } static u64 due_at(void) { return next_old; }
static void xg_i915_userptr_watch(int on) { (void)on; } static int xg_i915_reclaim; static void xg_i915_userptr_diag(char *b, unsigned long n) { snprintf(b, n, " none"); }
#endif
static void run(u64 ns) { u64 stop = now + ns; while (due(stop)) { if (now < due_at()) now = due_at(); work_once(); } if (now < stop) now = stop; }
static void drop(struct drm_i915_gem_object **o, int n) { for (int i = 0; i < n; i++) if (o[i]) { i915_gem_object_put(o[i]); o[i] = NULL; } now += 100 * SEC; free_closed(); CHECK(wired == 0, "%lld pages stay wired after everything is closed", wired); level = 1; run(5 * SEC); rounds = level_reads = tlb_questions = again = 0; busy_ns = busy_max = 0; }
static void numbers(long long *w, unsigned long *idle, long long *released) { char b[128]; xg_i915_userptr_diag(b, sizeof(b)); CHECK(sscanf(b, " userptr_mb %lld idle_mb %lu released_mb %lld", w, idle, released) == 3, "the numbers read '%s'", b); }

#define MB 256
static struct page *mem;	/* 4 GB of program memory */
static struct drm_i915_gem_object *o[4096];
static int stop_all;
static void *program(void *a)	/* uses, closes and makes surfaces all the time */
{
	unsigned r = (unsigned)(uintptr_t)a, p = (r - 1) % 2; struct drm_i915_gem_object *mine[24]; unsigned at[24];
	for (int i = 0; i < 24; i++) mine[i] = NULL;
	while (!READ_ONCE(stop_all)) {
		int i = rand_r(&r) % (rand_r(&r) % 64 ? 12 : 24);	/* some of them are used now and then only */
		if (!mine[i]) { at[i] = rand_r(&r) % 32 * 64; mine[i] = object((int)p, mem + at[i], 1 + rand_r(&r) % 128, true, "stress"); }	/* the programs share memory */
		CHECK(submit(mine[i], rand_r(&r) % 2, rand_r(&r) % (SEC / 10)) == 0, "a submission failed");
		if (rand_r(&r) % 8 == 0) { i915_gem_object_put(mine[i]); mine[i] = NULL; }
		if (rand_r(&r) % 4 == 0) usleep(20);
	}
	for (int i = 0; i < 24; i++) if (mine[i]) i915_gem_object_put(mine[i]);
	return NULL;
}
static void *clock_thread(void *a) { (void)a; while (!READ_ONCE(stop_all)) { __atomic_add_fetch(&now, SEC / 10 + 1, SC); usleep(50); } return NULL; }
static void *free_thread(void *a) { (void)a; while (!READ_ONCE(stop_all)) { free_closed(); usleep(100); } return NULL; }
#if NEW
static void *worker_thread(void *a) { (void)a; while (!READ_ONCE(stop_all)) { if (due(ktime_get_ns())) work_once(); usleep(20); } return NULL; }
#endif
static void *submit_thread(void *a) { CHECK(submit(a, 0, 1000) == 0, "submit"); return NULL; }
static void *reader_thread(void *a) { (void)a; long long w, r; unsigned long i; while (!READ_ONCE(stop_all)) { numbers(&w, &i, &r); usleep(300); } return NULL; }
static void *sleep_thread(void *a) { (void)a; while (!READ_ONCE(stop_all)) { usleep(5000); xg_i915_userptr_watch(false); int n = READ_ONCE(rounds); usleep(500); CHECK(n == READ_ONCE(rounds), "works during the sleep"); xg_i915_userptr_watch(true); } return NULL; }

#if NEW
static void look_submit(void) { worker = 0; submit(o[1] = object(0, mem + MB, MB, true, "b"), 0, 1000); worker = 1; }
#endif
int main(void)
{
	long long w, released, before; unsigned long idle; int i, n;
	setvbuf(stdout, NULL, _IOLBF, 0);
	mem = calloc(1 << 20, sizeof(struct page));
	dev.wq = dev.unordered_wq = &wq_dummy; pthread_mutex_init(&dev.mm.obj_lock, NULL); INIT_LIST_HEAD(&dev.mm.purge_list); INIT_LIST_HEAD(&dev.mm.shrink_list);
	for (i = 0; i < 3; i++) space[i].mutex = (struct mutex){ PTHREAD_ERRORCHECK_MUTEX_INITIALIZER, SPACE };
#if NEW
	xg_i915_userptr_init(&dev);
#endif
	CHECK(xg_i915_reclaim == 0, "it is on by default, but it has not run on a Mac yet"); xg_i915_reclaim = 1;

	scenario = "idle for an hour, then a shortage";	/* 1.4 GB idle, so the limits of older versions are passed as well */
	for (i = 0; i < 90; i++) CHECK(submit(o[i] = object(0, mem + i * 16 * MB, 16 * MB, true, "old"), 0, 1000) == 0, "submit");
	run(3600 * SEC); o[90] = object(0, mem + 90 * 16 * MB, 16 * MB, true, "in use"); o[91] = object(0, mem + 91 * 16 * MB, 16 * MB, true, "just idle"); submit(o[91], 0, 1000);
	level = 4; for (i = 0; i < 48; i++) { CHECK(submit(o[90], 0, SEC / 20) == 0, "submit"); run(SEC / 10); CHECK(is_wired(o[90]) && is_wired(o[91]), "took what is in use"); }
	for (i = n = 0; i < 90; i++) n += is_wired(o[i]);
	CHECK(n == 0, "critical for 5 s, and %d of 90 surfaces that were idle for an hour are still wired", n);
	drop(o, 4096);

	scenario = "what has just been wired";	/* another thread has wired it for its submission and has not bound it yet */
	o[0] = object(0, mem, 16 * MB, true, "just wired"); current->mm = &mm[0]; CHECK(i915_gem_object_userptr_submit_init(o[0]) == 0, "init");
	i915_gem_shrink(NULL, &dev, ~0ul, NULL, I915_SHRINK_BOUND | I915_SHRINK_UNBOUND); CHECK(is_wired(o[0]), "the shrinker took it");
	level = 4; run(600 * SEC); CHECK(is_wired(o[0]), "the worker took it"); CHECK(submit(o[0], 0, 1000) == 0 && again == 0, "submit");
	drop(o, 4096);

#if NEW
	scenario = "enough memory";
	for (i = 0; i < 40; i++) submit(o[i] = object(0, mem + i * 16 * MB, 16 * MB, true, "a"), 0, 1000);
	level_reads = rounds = 0; before = wired; run(3600 * SEC); CHECK(wired == before && busy_ns == 0, "works without a shortage"); CHECK(rounds == 1800 && level_reads == 1800, "%d looks in an hour", rounds);
	numbers(&w, &idle, &released); CHECK(w == 640 && idle == 640, "the numbers: %lld wired, %lu idle", w, idle); before = released;

	scenario = "the longest idle first, and no more than needed";
	for (i = 0; i < 40; i++) { submit(o[i * 7 % 40], 0, 1000); run(20 * SEC); }	/* idle for 20 s to 800 s, not in the order in which they were wired */
	for (level = 2, i = 0; i < 100 && wired > 400 * MB; i++) run(SEC / 10);	/* macOS is content when 240 MB are free again */
	level = 1; run(60 * SEC); for (i = n = 0; i < 40; i++) if (!is_wired(o[i * 7 % 40])) { n++; CHECK(i <= 20, "idle for %d s, and it went before others that were idle for 400 to 800 s", 800 - 20 * i); }
	CHECK(n >= 15, "%d of 40 surfaces went", n); numbers(&w, &idle, &released); CHECK(released - before == n * 16, "%lld MB counted, %d went", released - before, n * 16);

	scenario = "a warning takes nothing younger than 30 s, critical nothing younger than 5 s";
	for (i = 0; i < 8; i++) submit(o[i], 0, 1000);
	level = 2; run(29 * SEC); for (i = 0; i < 8; i++) CHECK(is_wired(o[i]), "went after 29 s"); for (i = 8; i < 40; i++) CHECK(!is_wired(o[i]), "surface %d stays", i);
	run(3 * SEC); for (i = 0; i < 8; i++) CHECK(!is_wired(o[i]), "stays after 32 s");
	level = 1; run(5 * SEC); for (i = 0; i < 8; i++) submit(o[i], 0, 1000); level = 4; run(4900 * SEC / 1000); for (i = 0; i < 8; i++) CHECK(is_wired(o[i]), "went after 4.9 s"); run(SEC); for (i = 0; i < 8; i++) CHECK(!is_wired(o[i]), "stays after 5.9 s");
	drop(o, 4096);

	scenario = "used again";
	submit(o[0] = object(0, mem, 16 * MB, true, "a"), 0, 1000); run(100 * SEC); level = 4; run(2 * SEC); CHECK(!is_wired(o[0]) && wired == 0, "stays wired");
	CHECK(submit(o[0], 0, 1000) == 0 && is_wired(o[0]) && wired == 16 * MB, "cannot be used again"); run(4 * SEC); CHECK(is_wired(o[0]), "went at once again");
	drop(o, 4096);

	scenario = "wired again by a submission that has not bound it yet";	/* its fences still say that it has been idle for minutes */
	submit(o[0] = object(0, mem, 16 * MB, true, "a"), 0, 1000); run(100 * SEC); level = 4; run(2 * SEC); CHECK(!is_wired(o[0]), "stays wired");
	current->mm = &mm[0]; CHECK(i915_gem_object_userptr_submit_init(o[0]) == 0, "init"); run(4 * SEC); CHECK(is_wired(o[0]), "the worker took it from the submission"); run(4 * SEC); CHECK(!is_wired(o[0]), "stays, and no submission came");
	drop(o, 4096);

	scenario = "a submission while the worker looks";
	submit(o[0] = object(0, mem, MB, true, "a"), 0, 1000); level = 4; at_look = look_submit; run(2 * SEC); CHECK(!at_look && o[1], "no look"); CHECK(due_at() <= now + SEC / 4, "critical, and the next look comes in %llu ms", (due_at() - now) / 1000000);
	drop(o, 4096);

	scenario = "the GPU works with it for minutes";
	submit(o[0] = object(0, mem, 16 * MB, true, "a"), 0, 600 * SEC); submit(o[0], 1, 1000); level = 4; run(599 * SEC); CHECK(is_wired(o[0]) && o[0]->vma.bound, "went during the work"); run(3 * SEC); CHECK(is_wired(o[0]), "went right after the work"); run(4 * SEC); CHECK(!is_wired(o[0]), "stays");
	drop(o, 4096);

	scenario = "somebody holds a lock";
	for (i = 0; i < 3; i++) submit(o[i] = object(i, mem + i * MB, MB, true, "a"), 0, 1000);
	run(100 * SEC); level = 4; mutex_lock(&o[0]->base.own.lock); mutex_lock(&space[1].mutex); run(5 * SEC); CHECK(is_wired(o[0]) && is_wired(o[1]) && !is_wired(o[2]), "locked objects");
	numbers(&w, &idle, &released); CHECK(idle == 1, "%lu MB idle, one object of two is locked", idle);
	mutex_unlock(&space[1].mutex); mutex_unlock(&o[0]->base.own.lock); run(SEC); CHECK(wired == 0, "not after the lock is free");
	drop(o, 4096);

	scenario = "other memory of a program";	/* listed with every submission; the program frees it, and the buffer lives on */
	submit(o[0] = object(0, mem, 16 * MB, false, "a"), 0, 1000); run(3600 * SEC); level = 4; run(60 * SEC); CHECK(is_wired(o[0]), "went");
	numbers(&w, &idle, &released); CHECK(w == 16 && idle == 0, "%lu MB idle", idle);
	mm[0].gone = 1; CHECK(submit(o[0], 0, 1000) == 0, "the program lost its GPU"); mm[0].gone = 0;
	drop(o, 4096);

	scenario = "a window: the program and the window server hold the same pages";
	submit(o[0] = object(0, mem, 16 * MB, true, "program"), 0, 1000); submit(o[1] = object(1, mem, 16 * MB, true, "server"), 0, 1000); run(100 * SEC);
	numbers(&w, &idle, &released); CHECK(w == 16 && idle == 16, "%lld wired, %lu idle", w, idle); before = released;
	level = 4; for (i = 0; i < 100; i++) { submit(o[1], 0, 1000); run(SEC / 10); } numbers(&w, &idle, &released); CHECK(w == 16 && released == before && idle == 0, "one of two holders: %lld wired, %lld counted", w, released - before);
	run(10 * SEC); numbers(&w, &idle, &released); CHECK(w == 0 && released == before + 16, "both idle: %lld wired, %lld counted", w, released - before);
	drop(o, 4096);

	scenario = "a share of one CPU, one question to the GuC";
	for (i = 0; i < 4000; i++) submit(o[i] = object(0, mem + i * MB, MB, true, "a"), 0, 1000);
	run(100 * SEC); busy_ns = busy_max = 0; level = 2; tlb_questions = 0; run(10 * SEC); CHECK(busy_ns < 10 * SEC / 14 && busy_max < 70000000ull, "warning: busy for %llu ms of 10 s, %llu at once", busy_ns / 1000000, busy_max / 1000000);
	CHECK(tlb_questions <= 10, "%d questions in 10 s", tlb_questions); CHECK(wired < 2900 * MB, "slow: %lld MB of 4000 left after 10 s", wired / MB);
	busy_ns = 0; level = 4; before = wired; run(2 * SEC); CHECK(busy_ns < 2 * SEC / 3 && before - wired > 700 * MB, "critical: busy for %llu ms of 2 s, %lld MB", busy_ns / 1000000, (before - wired) / MB);
	drop(o, 4096);

	scenario = "a GuC that says nothing";
	for (i = 0; i < 4; i++) submit(o[i] = object(0, mem + i * MB, MB, true, "a"), 0, 1000);
	run(100 * SEC); guc_silent = 1; level = 4; run(5 * SEC); CHECK(wired == 4 * MB, "pages went without an answer"); CHECK(submit(o[0], 0, 1000) == 0, "submit"); guc_silent = 0; run(3 * SEC); CHECK(wired == MB && is_wired(o[0]), "not after the answer");
	drop(o, 4096);

	scenario = "off, unknown level, sleep, and the driver goes";
	submit(o[0] = object(0, mem, MB, true, "a"), 0, 1000); run(100 * SEC); xg_i915_reclaim = 0; level = 4; run(60 * SEC); CHECK(is_wired(o[0]), "went although it is switched off"); xg_i915_reclaim = 1; level = 0; run(60 * SEC); CHECK(is_wired(o[0]), "went without a level");
	level = 4; xg_i915_userptr_watch(false); rounds = 0; run(60 * SEC); submit(o[1] = object(0, mem + MB, MB, true, "b"), 0, 1000); run(60 * SEC); CHECK(rounds == 0 && is_wired(o[0]), "works during the sleep");
	xg_i915_userptr_watch(true); run(5 * SEC); CHECK(!is_wired(o[0]) && !is_wired(o[1]), "does not go on after the sleep"); rounds = 0; run(60 * SEC); CHECK(rounds <= 1, "%d looks with nothing wired", rounds);
	submit(o[0], 0, 1000); run(20 * SEC); CHECK(!is_wired(o[0]), "does not start again");
	submit(o[0], 0, 1000); xg_i915_userptr_watch(false); rounds = 0; run(60 * SEC); CHECK(rounds == 0, "works after the driver has gone"); xg_i915_userptr_watch(true);
	drop(o, 4096);

	scenario = "a level given by hand";	/* 2 and 4: as if macOS reported them, whatever it says */
	for (level = 1, n = 2; n <= 4; n += 2) {
		submit(o[0] = object(0, mem, MB, true, "a"), 0, 1000); xg_i915_reclaim = n; level_reads = 0;
		run(n == 2 ? 29 * SEC : 4900 * SEC / 1000); CHECK(is_wired(o[0]), "%d: went too early", n);
		run(4 * SEC); CHECK(!is_wired(o[0]), "%d: stays", n); CHECK(level_reads == 0, "%d: asks macOS", n);
		xg_i915_reclaim = 1; drop(o, 4096);
	}

	scenario = "what counts as a shortage";	/* also for what closed objects may keep, and for what a dead GT owes */
	for (n = 0; n <= 4; n += n < 2 ? 1 : 2) for (i = 0; i <= 4; i += i < 2 ? 1 : 2) {
		char b[128], is[16]; const int l = n > 1 ? n : i;
		xg_i915_reclaim = n; level = i; CHECK(xg_vm_x_memory_tight() == (l >= 2), "switch %d, macOS %d: %d", n, i, xg_vm_x_memory_tight());
		xg_i915_userptr_diag(b, sizeof(b)); snprintf(is, sizeof(is), " level %d", l); CHECK(strstr(b, is), "switch %d, macOS %d: shows '%s'", n, i, b);
	}
	xg_i915_reclaim = level = 1;

	scenario = "an object that goes while it is wired";	/* nothing leads there today; the worker must not find it afterwards */
	for (i = 0; i < 2; i++) submit(o[i] = object(0, mem + i * MB, MB, true, "a"), 0, 1000);
	free(o[0]->mm.pages); pthread_mutex_lock(&dev.mm.obj_lock); list_del(&o[0]->mm.link); pthread_mutex_unlock(&dev.mm.obj_lock);
	o[0]->userptr.page_ref = 0; i915_gem_userptr_release(o[0]); CHECK(xg_idle.count == 1 && wired == MB, "%u in the list, %lld pages wired", xg_idle.count, wired);
	free(o[0]); o[0] = NULL; run(100 * SEC); level = 4; run(5 * SEC); CHECK(wired == 0 && !is_wired(o[1]), "the other one stays");
	drop(o, 4096);

	scenario = "the driver goes while a submission starts the worker";
	pthread_t t[9]; o[0] = object(0, mem, MB, true, "a"); level = 4; slow_queue = 1; pthread_create(&t[0], NULL, submit_thread, o[0]); while (READ_ONCE(slow_queue) != 2) usleep(100);
	xg_i915_userptr_watch(false); pthread_join(t[0], NULL); rounds = slow_queue = 0; run(60 * SEC); CHECK(rounds == 0, "works after the driver has gone"); xg_i915_userptr_watch(true);
	drop(o, 4096);

	scenario = "closed, but not freed yet";
	submit(o[0] = object(0, mem, MB, true, "a"), 0, 1000); run(100 * SEC); level = 4; i915_gem_object_put(o[0]); o[0] = NULL; run(SEC); CHECK(wired == MB, "took the pages of a closed object"); free_closed(); run(SEC);
	drop(o, 4096);

	scenario = "all at once";
	level = 4; pause_us = 2000; for (i = 0; i < 4; i++) pthread_create(&t[i], NULL, program, (void *)(uintptr_t)(i + 1));
	pthread_create(&t[4], NULL, clock_thread, NULL); pthread_create(&t[5], NULL, free_thread, NULL); pthread_create(&t[6], NULL, worker_thread, NULL); pthread_create(&t[7], NULL, reader_thread, NULL); pthread_create(&t[8], NULL, sleep_thread, NULL);
	sleep(2); WRITE_ONCE(stop_all, 1); for (i = 0; i < 9; i++) pthread_join(t[i], NULL);
	xg_i915_userptr_watch(true); numbers(&w, &idle, &released); printf("under load: %d looks, %d submissions had to wire again, %lld MB given back\n", rounds, again, released);
	CHECK(released > 0 && rounds > 100 && again > 0, "too little happened"); drop(o, 4096);
#endif
	puts("TEST_XG_USERPTR_IDLE_PASSED"); return 0;
}
C
for san in address,undefined thread; do
  clang -std=gnu11 -O1 -g -Wall -Wno-unused-function -Wno-unused-variable -Wno-unused-value -Wno-unused-but-set-variable -Wno-empty-body -Wno-for-loop-analysis -fsanitize=$san -I"$T" -I"$TREE/shim/include" -o "$T/t" "$T/t.c"
  perl -e 'alarm 90; exec @ARGV' "$T/t"
done

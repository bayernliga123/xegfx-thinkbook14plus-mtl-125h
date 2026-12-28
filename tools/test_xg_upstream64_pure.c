/* see test_xg_upstream64.sh: rps.inc and shmem.inc are cut out of the production sources */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
static int bad;
#define CHECK(c, ...) do { if (!(c)) { bad++; printf("FAIL line %d: %s: ", __LINE__, #c); printf(__VA_ARGS__); puts(""); } } while (0)
typedef uint32_t u32;
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define unlikely(x) (x)
typedef struct { int v; } atomic_t;
#define atomic_fetch_inc(a) ((a)->v++)
#define atomic_dec(a) ((a)->v--)

/* ---- boost waiters ---- */
struct intel_guc_slpc { u32 min_freq_softlimit, boost_freq; atomic_t num_waiters; int boost_work; };
struct intel_rps { atomic_t num_waiters; int work; u32 cur_freq, boost_freq, boosts; };
struct i915 { int unordered_wq; };
struct intel_gt { struct intel_rps rps; struct intel_guc_slpc slpc; struct i915 *i915; };
struct intel_engine_cs { struct intel_gt *gt; };
struct intel_context { unsigned long flags; };
struct i915_request { struct { unsigned long flags; unsigned long long context, seqno; } fence; struct intel_engine_cs *engine; struct intel_context *context; };
enum { CONTEXT_LOW_LATENCY, I915_FENCE_FLAG_BOOST };
static struct intel_gt gt; static int queued, low;
#define i915_request_signaled(rq) false
#define i915_request_has_waitboost(rq) (((rq)->fence.flags >> I915_FENCE_FLAG_BOOST) & 1)
#define test_bit(b, p) ((*(p) >> (b)) & 1)
static bool test_and_set_bit(int b, unsigned long *p) { bool o = (*p >> b) & 1; *p |= 1ul << b; return o; }
#define rps_uses_slpc(r) true
#define rps_to_slpc(r) (&gt.slpc)
#define rps_to_gt(r) (&gt)
#define GT_TRACE(...) do { } while (0)
#define queue_work(q, w) ((void)(q), (void)(w), queued++)
#define intel_rps_is_active(r) true
static void intel_guc_slpc_dec_waiters(struct intel_guc_slpc *s) { if (--s->num_waiters.v < low) low = s->num_waiters.v; }
#include "rps.inc"

/* i915_request_retire() */
static void retire(struct i915_request *rq) { if (test_and_set_bit(I915_FENCE_FLAG_BOOST, &rq->fence.flags)) intel_rps_dec_waiters(&rq->engine->gt->rps); }
static void rps(void) {
    struct i915 dev = { 0 }; struct intel_engine_cs e = { &gt }; struct intel_context c = { 0 };
    struct i915_request a = { .engine = &e, .context = &c }, b = a, d = a;
    gt.i915 = &dev; gt.slpc.boost_freq = 2250; gt.slpc.min_freq_softlimit = 2250;
    intel_rps_boost(&a);                    /* the floor is already at the boost frequency */
    CHECK(queued == 0, "%d", queued);
    gt.slpc.min_freq_softlimit = 1050;      /* the floor drops, b waits and is boosted */
    intel_rps_boost(&b); intel_rps_boost(&b);
    retire(&a);
    CHECK(gt.slpc.num_waiters.v == 1, "boosted request in flight, count %d", gt.slpc.num_waiters.v);
    retire(&b);
    CHECK(gt.slpc.num_waiters.v == 0 && low == 0, "count %d, lowest %d", gt.slpc.num_waiters.v, low);
    queued = 0; intel_rps_boost(&d);
    CHECK(queued == 1, "the next boost was not queued");
    retire(&d);
}

/* ---- shmem pages ---- */
#define __FreeBSD__ 15
#define PAGE_SIZE 4096ul
#define E2BIG 7
typedef void *vm_object_t; typedef unsigned gfp_t; typedef void *address_space;
struct page { int refs; unsigned long pfn; }; struct folio { struct page page; };
struct scatterlist { struct page *page; unsigned int length; };
struct sg_table { struct scatterlist *sgl; unsigned nents, n; };
struct intel_memory_region { size_t region; }; struct drm_i915_private { int x; };
struct folio_batch { unsigned nr; struct folio *f[15]; };
struct sgt_iter { unsigned s, o; };
static struct folio pages[64]; static int fail_at, tables, shrinks;
#define for_each_sgt_page(p, it, st) for ((it).s = 0; (it).s < (st)->nents; (it).s++) \
    for ((it).o = 0; (it).o < (st)->sgl[(it).s].length / PAGE_SIZE && ((p) = &((struct folio *)(st)->sgl[(it).s].page)[(it).o].page); (it).o++)
#define page_folio(p) ((struct folio *)(p))
#define folio_mark_dirty(f) ((void)0)
#define folio_mark_accessed(f) ((void)0)
#define folio_batch_init(b) ((b)->nr = 0)
#define folio_batch_add(b, x) ((b)->f[(b)->nr++] = (x), 15 - (b)->nr)
#define check_move_unevictable_folios(b) ((void)0)
#define cond_resched() ((void)0)
#define mapping_clear_unevictable(m) ((void)0)
#define mapping_set_unevictable(m) ((void)0)
static void __folio_batch_release(struct folio_batch *b) { for (unsigned i = 0; i < b->nr; i++) b->f[i]->page.refs--; b->nr = 0; }
#define overflows_type(v, t) false
#define resource_size(r) (*(r))
#define GFP_KERNEL 1
#define __GFP_NOWARN 2
#define __GFP_NORETRY 4
#define __GFP_RETRY_MAYFAIL 8
#define __GFP_DMA32 16
#define I915_SHRINK_BOUND 1
#define I915_SHRINK_UNBOUND 2
#define IS_ERR(p) ((uintptr_t)(p) >= (uintptr_t)-4095)
#define PTR_ERR(p) ((long)(p))
#define min_t(t, a, b) ((t)(a) < (t)(b) ? (t)(a) : (t)(b))
#define GEM_BUG_ON(x) ((void)0)
static int sg_alloc_table(struct sg_table *st, unsigned n, gfp_t g) { (void)g; st->sgl = calloc(n, sizeof(*st->sgl)); st->nents = st->n = n; tables++; return 0; }
static void sg_free_table(struct sg_table *st) { free(st->sgl); st->sgl = NULL; tables--; }
static struct folio *shmem_read_folio_gfp(void *m, unsigned long i, gfp_t g) { (void)m; (void)g; if ((int)i == fail_at) return (struct folio *)-ENOMEM; pages[i].page.refs++; return &pages[i]; }
static void i915_gem_shrink(void *w, struct drm_i915_private *i, unsigned long n, void *s, unsigned f) { (void)w; (void)i; (void)n; (void)s; (void)f; shrinks++; }
#define folio_nr_pages(f) 1L
#define folio_pfn(f) ((f)->page.pfn)
#define sg_next(s) ((s) + 1)
#define sg_set_folio(s, f, l, o) ((s)->page = &(f)->page, (s)->length = (unsigned)(l))
#define sg_mark_end(s) ((void)(s))
#define i915_sg_trim(st) ((void)0)
#include "shmem.inc"

static void shmem(void) {
    struct intel_memory_region mr = { 1 << 30 }; struct drm_i915_private i915 = { 0 }; struct sg_table st;
    for (int gap = 0; gap < 2; gap++)       /* one contiguous run, then a new sg entry from page 3 on */
        for (fail_at = -1; fail_at < 20; fail_at++) {
            int held = 0;
            for (int i = 0; i < 64; i++) pages[i] = (struct folio){ { 0, 100ul + i + (gap && i >= 3) * 50 } };
            int r = shmem_sg_alloc_table(&i915, &st, 20 * PAGE_SIZE, &mr, NULL, 0x7ffff000);
            if (fail_at < 0) {
                CHECK(r == 0 && st.nents == 1u + gap, "%d, %u entries", r, st.nents);
                shmem_sg_free_table(&st, NULL, false, false);
            } else CHECK(r == -ENOMEM, "%d", r);
            for (int i = 0; i < 64; i++) held += pages[i].page.refs;
            CHECK(held == 0 && tables == 0, "page %d refused: %d pages stay taken, %d tables", fail_at, held, tables);
        }
}
int main(void) { rps(); shmem(); printf("%s boost count, shmem pages (%d failed checks)\n", bad ? "FAILED" : "PASS", bad); return bad != 0; }

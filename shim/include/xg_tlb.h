/*
 * XeGfx: pages stay owned until every GT has confirmed that its TLB forgot them.
 * Linux frees them whatever comes back from the invalidation; a GuC that is late or is being reset can then still
 * lead an engine to memory that macOS has given to somebody else.
 *   intel_tlb.c               xg_gt_invalidate_tlb(): the sequence number moves only after a confirmed invalidation
 *   intel_guc_submission.c    xg_guc_invalidate_tlb_engines(): 0 only when the GuC has answered this very request
 *   intel_reset.c             XG_GT_STOPPED: a wedged GT whose engines really stopped
 *   i915_gem_pages.c          __i915_gem_object_unset_pages() leaves the pages in the object, -EAGAIN
 *   i915_gem_object.c         closed objects wait on a list, one worker asks the GTs again
 * The numbers are plain C for the host test (tools/test_xg_tlb.sh).
 */
#ifndef _XG_TLB_H_
#define _XG_TLB_H_

/* Free bits of intel_gt.reset.flags, below I915_WEDGED_ON_INIT (BITS_PER_LONG - 3). */
#define XG_GT_STOPPED	(BITS_PER_LONG - 4)	/* wedged, and a reset has stopped every engine: nothing reaches memory */
#define XG_TLB_OWED	(BITS_PER_LONG - 5)	/* did not answer; until it has, only the worker asks and nobody waits */

/*
 * How long a caller waits for the answer, which normally takes about 0.1 ms. The worker waits as long as a full queue
 * can take (2 s); nobody else has to, because the pages can stay where they are. Same limits as
 * i915_gem_flush_free_objects(): WindowServer and the kernel's own threads (privileged) must not miss a frame.
 */
static inline unsigned int
xg_tlb_wait_ms(int privileged)
{
	return privileged ? 4u : 50u;
}

/*
 * Pages of closed objects that may wait for an answer: 1/16 of the RAM, 1/64 while macOS is short of memory. Above it
 * the worker has the GT reset, which ends the wait one way or the other. Only the pages of a wedged GT whose engines
 * did not stop go back above it without a confirmation ("given_up" in sysctl debug.xegfx_vm).
 */
static inline long long
xg_tlb_held_limit_pages(unsigned long long ram_bytes, int tight)
{
	return (long long)(ram_bytes / 4096ull / (tight ? 64ull : 16ull));
}

/*
 * A GuC that has left the question unanswered for this long, and for as long as an engine may refuse to be preempted on
 * top of it (its own hang detection goes first), is reset below the memory limit too: until it answers,
 * nothing gives pages back, userptr says -EAGAIN and Mesa asks again without a pause. The question is not one of the
 * messages whose answer the CT layer waits for, so no other time limit notices.
 */
static inline unsigned int
xg_tlb_silent_limit_ms(void)
{
	return 4000u;
}

/* Pause of the worker after a round without success: 10 ms, doubled every time, 2 s at the most. 0 asks for the first. */
static inline unsigned int
xg_tlb_pause_ms(unsigned int last)
{
	return last == 0u ? 10u : last >= 1000u ? 2000u : last * 2u;
}

struct drm_i915_private;
struct intel_gt;
struct intel_guc;
struct drm_i915_gem_object;

int xg_gt_invalidate_tlb(struct intel_gt *gt, unsigned int seqno, long wait, int worker);
int xg_guc_invalidate_tlb_engines(struct intel_guc *guc, long wait);
void xg_guc_tlb_stat(unsigned long *asked, unsigned long *slowest_us);
bool xg_i915_shrink_helps(struct drm_i915_private *i915);
int xg_i915_shrink_put_pages(struct drm_i915_gem_object *obj);
void xg_i915_tlb_retry(struct drm_i915_private *i915, int now);
void xg_i915_tlb_sleep(struct drm_i915_private *i915);
void xg_i915_tlb_wake(struct drm_i915_private *i915);
void xg_i915_tlb_finish(struct drm_i915_private *i915);

#endif /* _XG_TLB_H_ */

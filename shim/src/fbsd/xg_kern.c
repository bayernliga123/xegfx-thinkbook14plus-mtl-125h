/*
 * XeGfx: FreeBSD kernel basics on XNU. curthread (a FreeBSD struct thread kept per XNU thread), CPU numbers,
 * per-CPU data blocks, critical sections, the clock globals and boot-arg tunables in place of the kernel environment.
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#include <sys/param.h>
#include <sys/systm.h>
#include <sys/kernel.h>
#include <sys/proc.h>
#include <sys/smp.h>
#include <sys/pcpu.h>
#include <sys/time.h>
#include <sys/malloc.h>
#include <machine/atomic.h>
#include "xg_xnu.h"
#include "xg_sched.h"

int hz = 1000;
sbintime_t tick_sbt = SBT_1S / 1000;
int cold = 0;
int kdb_active = 0;
bool scheduler_stopped = false;
const char *panicstr = NULL;
int mp_ncpus = 1;
u_int mp_maxid = 0;
struct proc proc0;
extern struct mtx xg_thread_lock_mtx;
static struct ucred xg_cred0;
static unsigned long long xg_boot_abs;

/* each shadow is followed by its thread's own lck_spin, held for the length of a critical section */
#define XG_TD_CRIT(td)	(*(xg_lck_spin_t **)((char *)(td) + sizeof(struct thread)))
static xg_lck_grp_t *xg_lck_grp;

/*
 * Thread shadows: 4096-bucket chained hash table backed by a pool of XG_TD_SLOTS (32768) reusable slots.
 * Each slot tracks both the XNU thread_t pointer and its unique 64-bit thread_tid(k), so:
 *  - When XNU reuses a freed thread_t address, the xtid mismatch cleanly recycles the shadow.
 *  - kthread_exit() detaches & recycles its slot immediately.
 *  - User threads entering via xg_fd self-detach on exit once live slots exceed XG_TD_SOFT_LIM.
 *  - If all XG_TD_SLOTS are ever occupied, the oldest idle non-kthread slot is reclaimed instead of panicking.
 * Shadows (struct thread *) are recycled, never freed, so concurrent tdfind()/proc0 readers never hit UAF.
 */
/*
 * Safety limits, not sizes to tune. A call through the device file or from another kext gives its shadow back at the end while more
 * than XG_TD_SOFT_LIM are live (below that they are kept, which is faster), so any number of threads and processes can come and go;
 * XG_TD_SLOTS only bounds how many are inside the driver at the same moment, out of all the threads XNU allows (kern.num_threads).
 */
#define XG_TD_BITS		15	/* more slots than macOS allows threads in the whole system (kern.num_threads 20480) */
#define XG_TD_SLOTS		(1u << XG_TD_BITS)
#define XG_TD_BUCKET_BITS	12
#define XG_TD_BUCKETS		(1u << XG_TD_BUCKET_BITS)
#define XG_TD_SOFT_LIM		2048u

struct xg_td_slot {
	void			*key;
	unsigned long long	xtid;
	struct thread		*td;
	struct xg_td_slot	*next;
	unsigned long long	last_seq;
	void			*stale_task;
	uint32_t		fd_depth;
	uint8_t			in_table;
	uint8_t			is_user;
	uint8_t			pinned;
	uint8_t			recycle_pending;	/* XG_TD_PENDING, XG_TD_RECYCLING or 0 */
};

struct xg_td_bucket {
	volatile u_int		lock;
	struct xg_td_slot	*head;
};

#define XG_TD_PENDING	1	/* the shadow still carries a dead thread's registration */
#define XG_TD_RECYCLING	2	/* its new owner is replacing that now: not reclaimable */
static struct xg_td_slot xg_td[XG_TD_SLOTS];
static struct xg_td_bucket xg_td_buckets[XG_TD_BUCKETS];
static struct xg_td_slot *xg_td_free_head;
static volatile u_int xg_td_pool_lock;
static volatile u_int xg_td_allocated;
static volatile u_int xg_td_live_count;
static volatile u_int xg_td_reclaimed;
static volatile u_int xg_td_evict_cursor;
static volatile uint64_t xg_td_seq;
static lwpid_t xg_next_tid = 100000;

/* 64-bit Fibonacci hash taking the top bits so 64B/128B/256B-aligned thread_t pointers spread uniformly */
static inline u_int
xg_td_bucket_of(const void *k)
{
	return ((u_int)(((uintptr_t)k * 11400714819323198485ULL) >> (64 - XG_TD_BUCKET_BITS)));
}

static void
xg_spin_lock(volatile u_int *l)
{
	while (!atomic_cmpset_acq_int(l, 0, 1))
		cpu_spinwait();
}

static void
xg_spin_unlock(volatile u_int *l)
{
	atomic_store_rel_int(l, 0);
}

static struct xg_td_slot *
xg_td_free_pop(void)
{
	struct xg_td_slot *s;
	int en;

	en = ml_set_interrupts_enabled(0);
	xg_spin_lock(&xg_td_pool_lock);
	s = xg_td_free_head;
	if (s != NULL) {
		xg_td_free_head = s->next;
		s->next = NULL;
	}
	xg_spin_unlock(&xg_td_pool_lock);
	ml_set_interrupts_enabled(en);
	return (s);
}

static void
xg_td_free_push(struct xg_td_slot *s)
{
	int en;

	en = ml_set_interrupts_enabled(0);
	xg_spin_lock(&xg_td_pool_lock);
	s->next = xg_td_free_head;
	xg_td_free_head = s;
	xg_spin_unlock(&xg_td_pool_lock);
	ml_set_interrupts_enabled(en);
}

static bool
xg_td_slot_reclaimable(const struct xg_td_slot *s, bool user_only)
{
	struct thread *td;

	if (!s->in_table || s->key == NULL || s->fd_depth != 0 || s->pinned || s->recycle_pending == XG_TD_RECYCLING)
		return (false);
	if (user_only && !s->is_user)
		return (false);
	td = s->td;
	if (td == NULL)
		return (false);
	if ((td->td_pflags & TDP_KTHREAD) != 0)
		return (false);
	if (td->td_critnest != 0 || td->td_md.md_spinlock_count != 0 || td->td_pinned != 0)
		return (false);
	return (true);
}

/* Reclaim the oldest idle unpinned slot when all XG_TD_SLOTS are allocated and the free list is empty.
 * Pass 0 prefers user slots with fd_depth == 0; Pass 1 falls back to non-user unpinned slots.
 * shortcut: XNU exposes no safe kext KPI to test whether an unreferenced thread_t exited; non-shim external
 * threads sleeping outside xg_fd remain reclaimable in Pass 1 if all slots fill with no user slots left. */
static struct xg_td_slot *
xg_td_reclaim_idle(void)
{
	for (int pass = 0; pass < 2; pass++) {
		bool user_only = (pass == 0);
		/* all callers want the same oldest slot: one that loses it to another takes the next, however many they are */
		for (;;) {
			struct xg_td_slot *best = NULL;
			unsigned long long best_seq = ~0ULL;
			u_int start = atomic_fetchadd_int(&xg_td_evict_cursor, 64) & (XG_TD_SLOTS - 1);

			for (u_int i = 0; i < XG_TD_SLOTS; i++) {
				struct xg_td_slot *s = &xg_td[(start + i) & (XG_TD_SLOTS - 1)];
				if (!xg_td_slot_reclaimable(s, user_only))
					continue;
				if (s->last_seq < best_seq) {
					best_seq = s->last_seq;
					best = s;
				}
			}
			if (best == NULL)
				break;
			void *ckey = (void *)atomic_load_acq_ptr((volatile uintptr_t *)&best->key);
			if (ckey == NULL)
				continue;
			struct xg_td_bucket *bk = &xg_td_buckets[xg_td_bucket_of(ckey)];
			int en = ml_set_interrupts_enabled(0);
			xg_spin_lock(&bk->lock);
			bool taken = false;
			/* used since the scan: its thread may be in the driver again without the guard of the device file */
			if (best->in_table && best->key == ckey && best->last_seq == best_seq && xg_td_slot_reclaimable(best, user_only)) {
				struct xg_td_slot **pp;
				for (pp = &bk->head; *pp != NULL; pp = &(*pp)->next) {
					if (*pp == best) {
						*pp = best->next;
						best->next = NULL;
						best->in_table = 0;
						best->is_user = 0;
						best->pinned = 0;
						best->fd_depth = 0;
						best->xtid = 0;
						atomic_store_rel_ptr((volatile uintptr_t *)&best->key, 0);
						atomic_subtract_int(&xg_td_live_count, 1);
						atomic_add_int(&xg_td_reclaimed, 1);
						taken = true;
						break;
					}
				}
			}
			xg_spin_unlock(&bk->lock);
			ml_set_interrupts_enabled(en);
			if (taken)
				return (best);
		}
	}
	return (NULL);
}

int
xg_curcpu(void)
{
	return (cpu_number());
}

/* Allocation-free check for non-preemptible / interrupt context (preemption_level > 0). */
bool
xg_in_atomic(void)
{
	void *k;
	struct xg_td_bucket *bk;
	struct xg_td_slot *s;
	bool atomic = false;
	int en;

	if (!ml_get_interrupts_enabled())
		return (true);
	k = current_thread();
	bk = &xg_td_buckets[xg_td_bucket_of(k)];
	en = ml_set_interrupts_enabled(0);
	xg_spin_lock(&bk->lock);
	for (s = bk->head; s != NULL; s = s->next) {
		if (s->key == k) {
			struct thread *td = s->td;
			atomic = (td->td_critnest != 0 || td->td_md.md_spinlock_count != 0);
			break;
		}
	}
	xg_spin_unlock(&bk->lock);
	ml_set_interrupts_enabled(en);
	return (atomic);
}

/* Finish handing a shadow to its new thread, or leave it pending for a later curthread. */
static void
xg_td_recycle(struct xg_td_bucket *bk, void *k, struct thread *td, void *stale_ts)
{
	bool done = xg_sched_td_finish_recycle(td, stale_ts);
	struct xg_td_slot *s;
	int en;

	en = ml_set_interrupts_enabled(0);
	xg_spin_lock(&bk->lock);
	for (s = bk->head; s != NULL; s = s->next) {
		if (s->key == k) {
			s->recycle_pending = done ? 0 : XG_TD_PENDING;
			break;
		}
	}
	xg_spin_unlock(&bk->lock);
	ml_set_interrupts_enabled(en);
}

struct thread *
xg_curthread(void)
{
	void *k = current_thread();
	unsigned long long xtid = xg_xnu_thread_tid(k);
	struct xg_td_bucket *bk = &xg_td_buckets[xg_td_bucket_of(k)];
	struct xg_td_slot *s, *cand = NULL;
	struct thread *td = NULL;
	void *stale_ts = NULL;
	void *overflow_ts = NULL;
	bool do_recycle = false;
	bool reclaimed_victim = false;
	int en;

	en = ml_set_interrupts_enabled(0);
	xg_spin_lock(&bk->lock);
	for (s = bk->head; s != NULL; s = s->next) {
		if (s->key == k) {
			td = s->td;
			/* Relaxed timestamp read avoids global cacheline bounce on every curthread() */
			s->last_seq = xg_td_seq;
			if (__predict_false(s->xtid != xtid)) {
				/* XNU reused this thread_t address for a brand-new thread */
				lwpid_t ntid = atomic_fetchadd_int((volatile u_int *)&xg_next_tid, 1);
				void *dead_ts;

				s->xtid = xtid;
				s->fd_depth = 0;
				s->is_user = 0;
				s->pinned = 0;
				dead_ts = xg_sched_td_reset_nosleep(td, (int)ntid);
				if (dead_ts != NULL) {
					if (s->stale_task == NULL)
						s->stale_task = dead_ts;
					else
						overflow_ts = dead_ts;
				}
				if (en && td->td_critnest == 0 && td->td_md.md_spinlock_count == 0) {
					s->recycle_pending = XG_TD_RECYCLING;
					stale_ts = s->stale_task;
					s->stale_task = NULL;
					do_recycle = true;
				} else {
					s->recycle_pending = XG_TD_PENDING;
				}
			} else if (__predict_false(s->recycle_pending == XG_TD_PENDING)) {
				if (en && td->td_critnest == 0 && td->td_md.md_spinlock_count == 0) {
					s->recycle_pending = XG_TD_RECYCLING;
					stale_ts = s->stale_task;
					s->stale_task = NULL;
					do_recycle = true;
				}
			}
			break;
		}
	}
	xg_spin_unlock(&bk->lock);
	ml_set_interrupts_enabled(en);
	if (__predict_false(overflow_ts != NULL))
		xg_sched_td_defer_put(overflow_ts);
	if (td != NULL) {
		if (__predict_false(do_recycle))
			xg_td_recycle(bk, k, td, stale_ts);
		return (td);
	}

	/* First FreeBSD-side call on this XNU thread: reuse a free slot, allocate a new one, or reclaim an idle slot */
	cand = xg_td_free_pop();
	if (cand != NULL) {
		if (cand->recycle_pending)
			reclaimed_victim = true;
	} else {
		u_int idx = XG_TD_SLOTS;
		en = ml_set_interrupts_enabled(0);
		xg_spin_lock(&xg_td_pool_lock);
		if (xg_td_allocated < XG_TD_SLOTS) {
			idx = xg_td_allocated;
			atomic_store_rel_int(&xg_td_allocated, idx + 1);
		}
		xg_spin_unlock(&xg_td_pool_lock);
		ml_set_interrupts_enabled(en);
		if (idx < XG_TD_SLOTS) {
			td = IOMallocZero(sizeof(*td) + sizeof(xg_lck_spin_t *));
			if (td == NULL)
				panic("xegfx: no memory for a thread shadow");
			if (xg_lck_grp == NULL)
				xg_lck_grp = lck_grp_alloc_init("xegfx", NULL);
			if ((XG_TD_CRIT(td) = lck_spin_alloc_init(xg_lck_grp, NULL)) == NULL)
				panic("xegfx: no spin lock for a thread shadow");
			td->td_proc = &proc0;
			td->td_ucred = &xg_cred0;
			td->td_lock = &xg_thread_lock_mtx;
			td->td_priority = PUSER;
			strlcpy(td->td_name, "xnu", sizeof(td->td_name));
			cand = &xg_td[idx];
			cand->td = td;
		} else {
			cand = xg_td_reclaim_idle();
			if (cand == NULL)
				panic("xegfx: all %u thread shadow slots actively in use", XG_TD_SLOTS);
			reclaimed_victim = true;
		}
	}

	td = cand->td;
	if (!reclaimed_victim) {
		td->td_tid = atomic_fetchadd_int((volatile u_int *)&xg_next_tid, 1);
		td->td_priority = PUSER;
		strlcpy(td->td_name, "xnu", sizeof(td->td_name));
	}

	en = ml_set_interrupts_enabled(0);
	xg_spin_lock(&bk->lock);
	for (s = bk->head; s != NULL; s = s->next) {
		if (s->key == k) {	/* raced with ourselves through an interrupt: keep the first */
			td = s->td;
			s->xtid = xtid;
			s->last_seq = (unsigned long long)atomic_fetchadd_64(&xg_td_seq, 1);
			if (s->recycle_pending == XG_TD_PENDING && en && td->td_critnest == 0 && td->td_md.md_spinlock_count == 0) {
				s->recycle_pending = XG_TD_RECYCLING;
				stale_ts = s->stale_task;
				s->stale_task = NULL;
				do_recycle = true;
			}
			break;
		}
	}
	if (s == NULL) {
		cand->xtid = xtid;
		cand->fd_depth = 0;
		cand->is_user = 0;
		cand->pinned = 0;
		cand->in_table = 1;
		if (reclaimed_victim) {
			lwpid_t ntid = atomic_fetchadd_int((volatile u_int *)&xg_next_tid, 1);
			void *dead_ts = xg_sched_td_reset_nosleep(td, (int)ntid);
			if (dead_ts != NULL) {
				if (cand->stale_task == NULL)
					cand->stale_task = dead_ts;
				else
					overflow_ts = dead_ts;
			}
			if (en && td->td_critnest == 0 && td->td_md.md_spinlock_count == 0) {
				cand->recycle_pending = XG_TD_RECYCLING;
				stale_ts = cand->stale_task;
				cand->stale_task = NULL;
				do_recycle = true;
			} else {
				cand->recycle_pending = XG_TD_PENDING;
			}
		}
		cand->last_seq = (unsigned long long)atomic_fetchadd_64(&xg_td_seq, 1);
		atomic_store_rel_ptr((volatile uintptr_t *)&cand->key, (uintptr_t)k);
		cand->next = bk->head;
		bk->head = cand;
		atomic_add_int(&xg_td_live_count, 1);
		cand = NULL;
	}
	xg_spin_unlock(&bk->lock);
	ml_set_interrupts_enabled(en);
	if (__predict_false(overflow_ts != NULL))
		xg_sched_td_defer_put(overflow_ts);

	if (cand != NULL) {
		if (reclaimed_victim)	/* its next owner cleans it up */
			cand->recycle_pending = XG_TD_PENDING;
		xg_td_free_push(cand);
		if (__predict_false(do_recycle))
			xg_td_recycle(bk, k, td, stale_ts);
		return (td);
	}
	if (reclaimed_victim) {
		if (do_recycle)
			xg_td_recycle(bk, k, td, stale_ts);
	} else {
		xg_sched_td_register(td);	/* tid lookup (tdfind) and proc0's thread list */
	}
	return (td);
}

/* Detach and recycle current thread's shadow slot (called at kthread_exit / worker exit after td cleanup). */
void
xg_td_detach_current(void)
{
	void *k = current_thread();
	struct xg_td_bucket *bk = &xg_td_buckets[xg_td_bucket_of(k)];
	struct xg_td_slot **pp, *s = NULL;
	void *stale = NULL;
	int en;

	en = ml_set_interrupts_enabled(0);
	xg_spin_lock(&bk->lock);
	for (pp = &bk->head; *pp != NULL; pp = &(*pp)->next) {
		if ((*pp)->key == k) {
			s = *pp;
			*pp = s->next;
			s->next = NULL;
			s->in_table = 0;
			s->is_user = 0;
			s->pinned = 0;
			/* a pending recycle can register td again after its cleanup: then the next owner refiles it */
			s->recycle_pending = s->td->td_hash.le_prev != NULL ? XG_TD_PENDING : 0;
			stale = s->stale_task;
			s->stale_task = NULL;
			s->fd_depth = 0;
			s->xtid = 0;
			atomic_store_rel_ptr((volatile uintptr_t *)&s->key, 0);
			atomic_subtract_int(&xg_td_live_count, 1);
			break;
		}
	}
	xg_spin_unlock(&bk->lock);
	ml_set_interrupts_enabled(en);
	xg_sched_td_defer_put(stale);
	if (s != NULL)
		xg_td_free_push(s);
}

/* Mark current shim-created thread's shadow slot non-reclaimable until it detaches on exit. */
void
xg_td_pin_current(void)
{
	void *k = current_thread();
	struct xg_td_bucket *bk = &xg_td_buckets[xg_td_bucket_of(k)];
	struct xg_td_slot *s;
	int en;

	for (;;) {
		(void)xg_curthread();
		en = ml_set_interrupts_enabled(0);
		xg_spin_lock(&bk->lock);
		for (s = bk->head; s != NULL; s = s->next) {
			if (s->key == k) {
				s->pinned = 1;
				xg_spin_unlock(&bk->lock);
				ml_set_interrupts_enabled(en);
				return;
			}
		}
		xg_spin_unlock(&bk->lock);
		ml_set_interrupts_enabled(en);
	}
}

/* for debug.xegfx_td: live, allocated and reclaimed thread shadows */
void
xg_td_diag(char *buf, unsigned long len)
{
	snprintf(buf, len, "live %u allocated %u reclaimed %u max %u",
	    atomic_load_acq_int(&xg_td_live_count),
	    atomic_load_acq_int(&xg_td_allocated),
	    atomic_load_acq_int(&xg_td_reclaimed),
	    XG_TD_SLOTS);
}

/* Track userland boundary calls (xg_fd.cpp) so exited/short-lived user threads recycle cleanly. */
void
xg_td_user_enter(void)
{
	void *k = current_thread();
	unsigned long long xtid = xg_xnu_thread_tid(k);
	struct xg_td_bucket *bk = &xg_td_buckets[xg_td_bucket_of(k)];
	struct xg_td_slot *s;
	bool found = false;
	int en;

	xg_sched_td_drain_stale();
	/* Fast single-lookup path when the user thread already has a valid shadow slot */
	en = ml_set_interrupts_enabled(0);
	xg_spin_lock(&bk->lock);
	for (s = bk->head; s != NULL; s = s->next) {
		if (s->key == k) {
			if (s->xtid == xtid && !s->recycle_pending) {
				s->is_user = 1;
				s->fd_depth++;
				s->last_seq = (unsigned long long)atomic_fetchadd_64(&xg_td_seq, 1);
				found = true;
			}
			break;
		}
	}
	xg_spin_unlock(&bk->lock);
	ml_set_interrupts_enabled(en);
	while (!found) {	/* with every slot taken, a new one can be reclaimed before it is marked */
		(void)xg_curthread();
		en = ml_set_interrupts_enabled(0);
		xg_spin_lock(&bk->lock);
		for (s = bk->head; s != NULL; s = s->next) {
			if (s->key == k) {
				s->is_user = 1;
				s->fd_depth++;
				s->last_seq = (unsigned long long)atomic_fetchadd_64(&xg_td_seq, 1);
				found = true;
				break;
			}
		}
		xg_spin_unlock(&bk->lock);
		ml_set_interrupts_enabled(en);
	}
	/* fd_depth keeps the slot ours; an interruption an earlier call swallowed must not end this one's waits */
	xg_sched_td_clear_intr(s->td);
}

void
xg_td_user_leave(void)
{
	void *k = current_thread();
	unsigned long long xtid = xg_xnu_thread_tid(k);
	struct xg_td_bucket *bk = &xg_td_buckets[xg_td_bucket_of(k)];
	struct xg_td_slot *s, *detached = NULL;
	struct thread *td = NULL;
	bool should_detach = false;
	int en;

	en = ml_set_interrupts_enabled(0);
	xg_spin_lock(&bk->lock);
	for (s = bk->head; s != NULL; s = s->next) {
		if (s->key == k) {
			s->last_seq = xg_td_seq;
			if (s->fd_depth == 1 && s->is_user && !s->pinned && !s->recycle_pending &&
			    s->stale_task == NULL && s->td != NULL &&
			    (s->td->td_pflags & TDP_KTHREAD) == 0 &&
			    s->td->td_critnest == 0 && s->td->td_md.md_spinlock_count == 0 &&
			    atomic_load_acq_int(&xg_td_live_count) > XG_TD_SOFT_LIM) {
				td = s->td;
				should_detach = true;	/* fd_depth stays 1 until the slot is unlinked, or it could be reclaimed under us */
			} else if (s->fd_depth > 0) {
				s->fd_depth--;
			}
			break;
		}
	}
	xg_spin_unlock(&bk->lock);
	ml_set_interrupts_enabled(en);

	if (!should_detach || td == NULL)
		return;
	/* Clean up td while slot is still present in bucket so any curthread call inside PROC_LOCK/put_task_struct hits it */
	xg_sched_td_cleanup(td);

	en = ml_set_interrupts_enabled(0);
	xg_spin_lock(&bk->lock);
	for (struct xg_td_slot **pp = &bk->head; *pp != NULL; pp = &(*pp)->next) {
		s = *pp;
		if (s->key == k && s->xtid == xtid) {
			s->fd_depth--;
			if (s->fd_depth == 0 && s->td == td && td->td_lkpi_task == NULL &&
			    td->td_critnest == 0 && td->td_md.md_spinlock_count == 0) {
				*pp = s->next;
				s->next = NULL;
				s->in_table = 0;
				s->is_user = 0;
				s->xtid = 0;
				atomic_store_rel_ptr((volatile uintptr_t *)&s->key, 0);
				atomic_subtract_int(&xg_td_live_count, 1);
				detached = s;
			}
			break;
		}
	}
	xg_spin_unlock(&bk->lock);
	ml_set_interrupts_enabled(en);

	if (detached != NULL)
		xg_td_free_push(detached);
	else
		xg_sched_td_register(td);
}

void
thread_reap_barrier(void)
{
}

/* per-CPU copies of a DPCPU variable, made on first use from the variable's initial value (append-only, lock-free reads) */
#define XG_DPCPU_MAX 128
static struct { const void *tmpl; void *blk; } xg_dpcpu[XG_DPCPU_MAX];
static volatile u_int xg_dpcpu_lock;

void *
xg_dpcpu_block(const void *tmpl, unsigned long size)
{
	void *blk, *dup = NULL;
	int i, en;

	for (i = 0; i < XG_DPCPU_MAX; i++) {
		const void *t = (const void *)atomic_load_acq_ptr((volatile uintptr_t *)&xg_dpcpu[i].tmpl);
		if (t == tmpl)
			return (xg_dpcpu[i].blk);
		if (t == NULL)
			break;
	}
	blk = IOMallocZero(size * XG_MAXCPU);
	if (blk == NULL)
		panic("xegfx: no memory for per-CPU data");
	for (int c = 0; c < XG_MAXCPU; c++)
		memcpy((char *)blk + c * size, tmpl, size);
	en = ml_set_interrupts_enabled(0);
	xg_spin_lock(&xg_dpcpu_lock);
	for (i = 0; i < XG_DPCPU_MAX && xg_dpcpu[i].tmpl != NULL; i++)
		if (xg_dpcpu[i].tmpl == tmpl)
			break;
	if (i == XG_DPCPU_MAX)
		panic("xegfx: too many DPCPU variables");
	if (xg_dpcpu[i].tmpl == tmpl) {
		dup = blk;
		blk = xg_dpcpu[i].blk;
	} else {
		xg_dpcpu[i].blk = blk;
		atomic_store_rel_ptr((volatile uintptr_t *)&xg_dpcpu[i].tmpl, (uintptr_t)tmpl);
	}
	xg_spin_unlock(&xg_dpcpu_lock);
	ml_set_interrupts_enabled(en);
	if (dup != NULL)
		IOFree(dup, size * XG_MAXCPU);
	return (blk);
}

/* critical sections: no preemption, so the current CPU (and its DPCPU data) stays put. Holding the thread's own,
 * never contended lck_spin is how a kext turns preemption off; sleeping inside one panics, as it should. */
void
xg_critical_enter_td(struct thread *td)
{
	if (td->td_critnest++ == 0)
		lck_spin_lock(XG_TD_CRIT(td));
}

void
xg_critical_exit_td(struct thread *td)
{
	if (--td->td_critnest == 0)
		lck_spin_unlock(XG_TD_CRIT(td));
}

void
critical_enter_KBI(void)
{
	xg_critical_enter_td(curthread);
}

void
critical_exit_KBI(void)
{
	xg_critical_exit_td(curthread);
}

/* per CPU: since when and from where interrupts are off in a spin section or the interrupt filter (I-116 watchdog) */
struct xg_irqoff xg_irqoff[XG_IRQOFF_CPUS];

void
xg_irqoff_mark(int what, const void *pc)
{
	int c = cpu_number();

	if (c < XG_IRQOFF_CPUS) {
		xg_irqoff[c].pc = (uintptr_t)pc;
		xg_irqoff[c].what = what;
		xg_irqoff[c].t0 = mach_absolute_time();
	}
}

void
xg_irqoff_clear(void)
{
	int c = cpu_number();

	if (c < XG_IRQOFF_CPUS)
		xg_irqoff[c].t0 = 0;
}

void
spinlock_enter(void)
{
	struct thread *td = curthread;

	if (td->td_md.md_spinlock_count++ == 0) {
		td->td_md.md_saved_flags = ml_set_interrupts_enabled(0);
		xg_irqoff_mark(1, __builtin_return_address(0));
	}
	critical_enter_KBI();
}

void
spinlock_exit(void)
{
	struct thread *td = curthread;

	critical_exit_KBI();
	if (--td->td_md.md_spinlock_count == 0) {
		xg_irqoff_clear();
		ml_set_interrupts_enabled((int)td->td_md.md_saved_flags);
	}
}

/* time: FreeBSD's ticks and LinuxKPI's jiffies are read through these (shim sys/kernel.h, linux/jiffies.h) */
static unsigned long long
xg_uptime_ns(void)
{
	unsigned long long ns;

	absolutetime_to_nanoseconds(mach_absolute_time() - xg_boot_abs, &ns);
	return (ns);
}

int
xg_ticks(void)
{
	return ((int)(xg_uptime_ns() / (1000000000ull / hz)));
}

unsigned long
xg_jiffies(void)
{
	return ((unsigned long)(xg_uptime_ns() / (1000000000ull / hz)));
}

sbintime_t
xg_sbinuptime(void)
{
	return (nstosbt(xg_uptime_ns()));
}

void
getnanouptime(struct timespec *ts)
{
	unsigned long long ns = xg_uptime_ns();

	ts->tv_sec = ns / 1000000000ull;
	ts->tv_nsec = ns % 1000000000ull;
}

void
DELAY(int usec)
{
	if (usec > 0)
		IODelay((unsigned)usec);
}

/* tunables come from boot-args: "hw.i915kms.enable_guc=2" is passed as i915kms.enable_guc=2 */
static const char *
xg_tunable(const char *name)
{
	if (strncmp(name, "hw.", 3) == 0)
		return (name + 3);
	return (name);
}

/*
 * debug.xegfx_env (set by the xe-guard before a stage) overrides boot-args, so one boot can try several settings:
 * space-separated name=value pairs under the same names as the boot-args. A write replaces the whole text, so a name it
 * leaves out keeps the kext's own setting: without enable_guc=3 there would be no submission and no graphics at all.
 */
extern char xg_env[];
extern const char *xg_env_default;

static int
xg_env_find(const char *p, const char *key, char *buf, size_t len)
{
	size_t kl = strlen(key), n;

	while (*p) {
		while (*p == ' ')
			p++;
		if (strncmp(p, key, kl) == 0 && p[kl] == '=') {
			p += kl + 1;
			for (n = 0; n + 1 < len && p[n] && p[n] != ' '; n++)
				buf[n] = p[n];
			buf[n] = 0;
			return (1);
		}
		while (*p && *p != ' ')
			p++;
	}
	return (0);
}

static int
xg_env_lookup(const char *name, char *buf, size_t len)
{
	const char *key = xg_tunable(name);

	return (xg_env_find(xg_env, key, buf, len) || xg_env_find(xg_env_default, key, buf, len));
}

int
getenv_int(const char *name, int *data)
{
	char buf[32];
	int v;

	if (xg_env_lookup(name, buf, sizeof(buf))) {
		*data = (int)strtol(buf, NULL, 0);
		return (1);
	}
	if (!PE_parse_boot_argn(xg_tunable(name), &v, sizeof(v)))
		return (0);
	*data = v;
	return (1);
}

int
getenv_long(const char *name, long *data)
{
	char buf[32];
	long v;

	if (xg_env_lookup(name, buf, sizeof(buf))) {
		*data = strtol(buf, NULL, 0);
		return (1);
	}
	if (!PE_parse_boot_argn(xg_tunable(name), &v, sizeof(v)))
		return (0);
	*data = v;
	return (1);
}

char *
kern_getenv(const char *name)
{
	char buf[128];
	char *s;
	size_t n;

	/* the _str variant: PE_parse_boot_argn stores a numeric value in binary */
	if (!xg_env_lookup(name, buf, sizeof(buf)) && !PE_parse_boot_arg_str(xg_tunable(name), buf, sizeof(buf)))
		return (NULL);
	n = strnlen(buf, sizeof(buf) - 1) + 1;
	s = malloc(n, M_TEMP, M_WAITOK);
	memcpy(s, buf, n - 1);
	s[n - 1] = 0;
	return (s);
}

void
freeenv(char *env)
{
	free(env, M_TEMP);
}

void
arc4random_buf(void *p, size_t n)
{
	read_random(p, (unsigned)n);
}

uint32_t
arc4random_uniform(uint32_t bound)
{
	uint32_t r, min;

	if (bound < 2)
		return (0);
	min = -bound % bound;
	do
		read_random(&r, sizeof(r));
	while (r < min);
	return (r % bound);
}

/* the shim's start: clock base and CPU counts, before any SYSINIT runs */
void
xg_kern_init(void)
{
	/* ktime counts from boot (mach_absolute_time), not from kext load; syncobj wait deadlines from userspace are
	 * rebased onto it in xg_fd.cpp */
	xg_boot_abs = 0;
	mp_ncpus = (int)real_ncpus;
	mp_maxid = mp_ncpus - 1;
	if (mp_ncpus > XG_MAXCPU)
		panic("xegfx: %d CPUs, XG_MAXCPU is %d", mp_ncpus, XG_MAXCPU);
	CPU_ZERO(&all_cpus);
	for (int i = 0; i < mp_ncpus; i++)
		CPU_SET(i, &all_cpus);
	proc0.p_pid = 0;
	strlcpy(proc0.p_comm, "kernel", sizeof(proc0.p_comm));
}

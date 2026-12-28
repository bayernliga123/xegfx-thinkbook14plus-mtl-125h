/*
 * XeGfx: what xg_sched.c offers the rest of the FreeBSD-side shim (thread registry, CPU pinning, group task queues).
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#ifndef _XG_SCHED_H_
#define _XG_SCHED_H_

struct thread;
struct gtask;
struct gtaskqueue;

/* proc0's locks and thread list, allproc, the CPUID globals; idempotent, safe before any lock is used */
void xg_sched_init(void);

/* puts a thread shadow on proc0's thread list and the tid hash (tdfind); any context, never sleeps */
void xg_sched_td_register(struct thread *td);

/* cleans up a thread shadow before detaching or recycling it (sleepable context) */
void xg_sched_td_cleanup(struct thread *td);
void xg_sched_td_recycle(struct thread *td, int new_tid);
void *xg_sched_td_reset_nosleep(struct thread *td, int new_tid);
bool xg_sched_td_finish_recycle(struct thread *td, void *stale_ts);
void xg_sched_td_defer_put(void *ts);
void xg_sched_td_drain_stale(void);
void xg_sched_td_put_task(void *ts);
void xg_sched_td_clear_intr(struct thread *td);

/* thread shadow table reclamation hooks (xg_kern.c) */
void xg_td_detach_current(void);
void xg_td_pin_current(void);
void xg_td_user_enter(void);
void xg_td_user_leave(void);
void xg_td_diag(char *buf, unsigned long len);

/* sched_pin()/sched_unpin() as critical sections: the XNU thread can neither migrate nor be preempted */
void xg_sched_pin(void);
void xg_sched_unpin(void);

/* group task queues: one XNU worker each; grouptaskqueue_enqueue() is safe from interrupt context */
struct gtaskqueue *xg_sched_gtq_create(const char *name);
void xg_sched_gtq_free(struct gtaskqueue *q);
int xg_sched_gtq_cancel(struct gtaskqueue *q, struct gtask *t);
void xg_sched_gtq_drain(struct gtaskqueue *q, struct gtask *t);
void xg_sched_gtq_drain_all(struct gtaskqueue *q);
#endif

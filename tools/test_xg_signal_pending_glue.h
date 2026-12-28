/* appended to drm_syncobj.c by test_xg_signal_pending.sh: what the plain C test needs from the kernel headers */
#include <sys/proc.h>
#include <linux/sched.h>
#include <linux/delay.h>

struct mtx Giant;
struct malloc_type M_DMABUF[1];
const struct fileops linuxfileops;
__typeof(cap_no_rights) cap_no_rights;
__typeof(falloc_caps) falloc_caps;
__typeof(scheduler_stopped) scheduler_stopped;
int linuxkpi_rcu_debug, linuxkpi_warn_dump_stack;
uint64_t lkpi_nsec2hz_rem, lkpi_nsec2hz_div = 1, lkpi_nsec2hz_max;	/* only for absolute deadlines, unused here */
extern struct thread *xg_curthread(void);
extern void *t_calloc(size_t n);
extern void xg_sched_td_clear_intr(struct thread *);
static struct proc t_proc;

void
t_init(void)
{
	mtx_init(&Giant, "giant", NULL, MTX_DEF);
	mtx_init(&t_proc.p_mtx, "proc", NULL, MTX_DEF);
}

size_t t_td_size(void) { return (sizeof(struct thread)); }
int *t_td_critnest(void *td) { return ((int *)&((struct thread *)td)->td_critnest); }

void
t_td_init(void *v)
{
	struct thread *td = v;
	struct task_struct *ts = t_calloc(sizeof(*ts));

	td->td_proc = &t_proc;
	td->td_lkpi_task = ts;
	ts->task_thread = td;
	atomic_set(&ts->state, TASK_RUNNING);
}

struct task_struct *__lkpi_current(void) { return (xg_curthread()->td_lkpi_task); }

static const char *t_name(struct dma_fence *f) { return ("t"); }
static void t_release(struct dma_fence *f) { }
static const struct dma_fence_ops t_ops = { .get_driver_name = t_name, .get_timeline_name = t_name, .release = t_release };
struct t_fence { struct dma_fence f; spinlock_t lock; };

void *
t_fence_new(void)
{
	struct t_fence *t = t_calloc(sizeof(*t));

	spin_lock_init(&t->lock);
	dma_fence_init(&t->f, &t_ops, &t->lock, 1, 1);
	return (t);
}

void t_fence_signal(void *f) { dma_fence_signal(&((struct t_fence *)f)->f); }
int t_fence_refs(void *f) { return (kref_read(&((struct t_fence *)f)->f.refcount)); }
int t_fence_waiters(void *f) { return (!list_empty(&((struct t_fence *)f)->f.cb_list)); }

void *
t_syncobj_new(void *f)
{
	struct drm_syncobj *s = t_calloc(sizeof(*s));

	kref_init(&s->refcount);
	INIT_LIST_HEAD(&s->cb_list);
	spin_lock_init(&s->lock);
	if (f != NULL)
		s->fence = dma_fence_get(&((struct t_fence *)f)->f);
	return (s);
}

/* what DRM_IOCTL_SYNCOBJ_WAIT runs, with linux_get_error() at its end */
long
t_syncobj_wait(void *s, int for_submit, long timeout)
{
	struct drm_syncobj *arr[1] = { s };
	uint32_t first = ~0;
	long r = drm_syncobj_array_wait_timeout(arr, NULL, 1, for_submit ? DRM_SYNCOBJ_WAIT_FLAGS_WAIT_FOR_SUBMIT : 0,
	    timeout, &first, NULL);

	if (r == -ERESTARTSYS)
		linux_schedule_get_interrupt_value(current);
	return (r);
}

long t_fence_wait(void *f, int intr, long timeout) { return (dma_fence_wait_timeout(&((struct t_fence *)f)->f, intr, timeout)); }

long
t_fence_wait_any(void *f, int intr, long timeout)
{
	struct dma_fence *a[1] = { &((struct t_fence *)f)->f };

	return (dma_fence_wait_any_timeout(a, 1, intr, timeout, NULL));
}

/* the loop of i915_request_wait_timeout() and intel_guc_wait_for_pending_msg() */
long
t_state_loop(volatile int *done, int intr, long timeout)
{
	const int state = intr ? TASK_INTERRUPTIBLE : TASK_UNINTERRUPTIBLE;

	for (;;) {
		set_current_state(state);
		if (*done)
			break;
		if (signal_pending_state(state, current)) {
			timeout = -ERESTARTSYS;
			break;
		}
		if (!timeout) {
			timeout = -ETIME;
			break;
		}
		timeout = io_schedule_timeout(timeout);
	}
	__set_current_state(TASK_RUNNING);
	return (timeout);
}

void *t_task(void) { return (current); }
void t_wake(void *task) { wake_up_process((struct task_struct *)task); }
int t_pending(void) { return (signal_pending(current)); }
int t_mark(void) { return (current->bsd_interrupt_value); }
void t_enter(void) { xg_sched_td_clear_intr(xg_curthread()); }
unsigned t_msleep(unsigned ms) { return (msleep_interruptible(ms)); }

void linux_rcu_read_lock(unsigned t) { }
void linux_rcu_read_unlock(unsigned t) { }
/* binary syncobjs only: point 0 is the fence itself */
int dma_fence_chain_find_seqno(struct dma_fence **f, uint64_t seqno) { return (seqno == 0 ? 0 : -EINVAL); }

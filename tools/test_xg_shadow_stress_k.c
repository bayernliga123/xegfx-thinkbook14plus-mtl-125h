/* test_xg_shadow_stress.sh: the kernel half. Production files are included whole, so that their static set-up can be called. */
#if defined(T_RCU)
#include T_RCU
void t_rcu_init(void) { linux_rcu_runtime_init(NULL); }
#elif defined(T_CURRENT)
#include T_CURRENT
void t_current_init(void) { linux_current_init(NULL); }
#else
#include <sys/param.h>
#include <sys/proc.h>
#include <sys/taskqueue.h>
#include <sys/kthread.h>
#include <linux/sched.h>
#include <linux/wait.h>
#include <linux/srcu.h>
#include <linux/slab.h>
#include <linux/dma-fence.h>
#include "xg_sched.h"

struct malloc_type M_DMABUF[1], M_TEMP[1];
cpuset_t all_cpus;
u_int first_msi_irq, num_msi_irqs;
int linuxkpi_rcu_debug, linuxkpi_warn_dump_stack;
uint64_t lkpi_nsec2hz_rem, lkpi_nsec2hz_div = 1, lkpi_nsec2hz_max;
extern struct thread *xg_curthread(void);
extern void t_free(void *, struct malloc_type *), t_delay(int), t_rcu_init(void), t_current_init(void);
extern void xg_kern_init(void), xg_sched_td_put_task(void *);
extern int linux_alloc_current(struct thread *, int);

struct task_struct *
__lkpi_current(void)
{
	struct thread *td = xg_curthread();

	if (td->td_lkpi_task == NULL)
		linux_set_current(td);
	return (td->td_lkpi_task);
}

/* as in xg_misc.c: the caller holds its thread lock, which goes first */
extern void t_nap(void);
void mi_switch(int f) { thread_unlock(curthread); t_nap(); }

void t_init(void) { xg_kern_init(); xg_sched_init(); t_rcu_init(); t_current_init(); }
size_t t_task_size(void) { return (sizeof(struct task_struct)); }
void *t_curtd(void) { return (xg_curthread()); }
int t_crit(void) { struct thread *td = xg_curthread(); return (td->td_critnest != 0 || td->td_md.md_spinlock_count != 0); }
void *t_curtask(void) { return (current); }
int t_curpid(void) { return (current->pid); }
void *t_task_td(void *ts) { return (((struct task_struct *)ts)->task_thread); }
void t_rcu_task(void *t) { struct task *tk = t; tk->ta_func(tk->ta_context, 1); }

static struct srcu_struct t_srcu;
void t_rcu(void) { rcu_read_lock(); t_delay(0); rcu_read_unlock(); }
void t_ping(void) { int s; rcu_read_lock(); s = srcu_read_lock(&t_srcu); rcu_read_unlock(); t_delay(0); srcu_read_unlock(&t_srcu, s); }
struct t_obj { struct rcu_head rcu; volatile int magic; };
static struct t_obj *volatile t_shared;
static void t_obj_free(struct rcu_head *h) { struct t_obj *o = container_of(h, struct t_obj, rcu); o->magic = 0; kfree(o); }
/* readers of a pointer another thread replaces: the grace period must cover them */
int
t_rcu_ptr(int replace)
{
	struct t_obj *o, *n;
	int ok;

	if (replace) {
		n = kzalloc(sizeof(*n), GFP_KERNEL);
		n->magic = 77;
		o = xchg(&t_shared, n);
		if (o != NULL)
			call_rcu(&o->rcu, t_obj_free);
		return (1);
	}
	rcu_read_lock();
	o = READ_ONCE(t_shared);
	t_delay(0);
	ok = o == NULL || o->magic == 77;
	rcu_read_unlock();
	return (ok);
}
void t_sync(void) { synchronize_rcu(); }

/* another thread's task by number, as the error capture and linux_task_exiting() look it up */
void
t_lookup(int pid)
{
	struct task_struct *ts = get_pid_task(pid, PIDTYPE_PID);

	if (ts != NULL) {
		t_delay(0);
		(void)atomic_read(&ts->state);
		put_task_struct(ts);
	}
}

static DECLARE_WAIT_QUEUE_HEAD(t_wq);
static volatile int t_gen;
void t_wq_init(void) { init_waitqueue_head(&t_wq); }
void t_wq_wake(void) { t_gen++; wake_up_all(&t_wq); }
void t_wq_wait(int ms, int intr) { int g = t_gen; if (intr) (void)wait_event_interruptible_timeout(t_wq, t_gen != g, ms); else (void)wait_event_timeout(t_wq, t_gen != g, ms); }

/* ---- i915_request_wait_timeout(), cut out of the source, on a request that is a fence and nothing else ---- */
struct t_gt { struct { struct { int dep_map; } mutex; } reset; };
struct t_engine { struct t_gt *gt; };
static struct t_gt t_gt;
static struct t_engine t_engine = { &t_gt };
struct i915_request { struct dma_fence fence; spinlock_t lock; struct t_engine *engine; };
#undef might_sleep
#undef mutex_acquire
#undef mutex_release
#undef wake_up_process
#define might_sleep()
#define mutex_acquire(a, b, c, d)
#define mutex_release(a, b)
#define wake_up_process(t) ({ struct task_struct *t_ = (t); t_delay(1); linux_wake_up_state(t_, TASK_NORMAL); })
#undef fetch_and_zero
#define fetch_and_zero(p) ({ typeof(*(p)) v_ = *(p); *(p) = (typeof(*(p)))0; v_; })
#define GEM_BUG_ON(x) do { if (x) panic("GEM_BUG_ON " #x); } while (0)
#define I915_WAIT_INTERRUPTIBLE BIT(0)
#define I915_WAIT_PRIORITY BIT(1)
#undef CONFIG_DRM_I915_MAX_REQUEST_BUSYWAIT
#define CONFIG_DRM_I915_MAX_REQUEST_BUSYWAIT 0
#define __i915_spin_request(a, b) 0
#define trace_i915_request_wait_begin(a, b)
#define trace_i915_request_wait_end(a)
#define i915_request_started(a) 1
#define intel_rps_boost(a)
#define i915_request_is_ready(a) 0
#define __intel_engine_flush_submission(a, b)
#include "request_wait.inc"

static const char *t_name(struct dma_fence *f) { return ("t"); }
static void t_release(struct dma_fence *f) { kfree(container_of(f, struct i915_request, fence)); }
static const struct dma_fence_ops t_ops = { .get_driver_name = t_name, .get_timeline_name = t_name, .release = t_release };
void *
t_rq_new(void)
{
	struct i915_request *rq = kzalloc(sizeof(*rq), GFP_KERNEL);

	spin_lock_init(&rq->lock);
	rq->engine = &t_engine;
	dma_fence_init(&rq->fence, &t_ops, &rq->lock, 1, 1);
	return (rq);
}
void *t_rq_get(void *v) { dma_fence_get(&((struct i915_request *)v)->fence); return (v); }
void t_rq_put(void *v) { dma_fence_put(&((struct i915_request *)v)->fence); }
long
t_rq_wait(void *v, int how, int intr, long ms)
{
	struct i915_request *rq = v;
	struct dma_fence *f = &rq->fence;

	if (how == 0)
		return (i915_request_wait_timeout(rq, intr ? I915_WAIT_INTERRUPTIBLE : 0, ms));
	if (how == 1)
		return (dma_fence_wait_timeout(f, intr, ms));
	return (dma_fence_wait_any_timeout(&f, 1, intr, ms, NULL));
}
/* how 0: dma_fence_signal(); 1: as signal_irq_work() does it, the bit first and the callbacks later */
void
t_rq_signal(void *v, int how)
{
	struct i915_request *rq = v;
	struct dma_fence_cb *cur, *tmp;
	struct list_head l;

	if (how == 0) {
		dma_fence_signal(&rq->fence);
		return;
	}
	if (test_and_set_bit(DMA_FENCE_FLAG_SIGNALED_BIT, &rq->fence.flags))
		return;
	t_delay(1);
	spin_lock(&rq->lock);
	list_replace(&rq->fence.cb_list, &l);
	list_for_each_entry_safe(cur, tmp, &l, node) {
		INIT_LIST_HEAD(&cur->node);
		cur->func(&rq->fence, cur);
	}
	spin_unlock(&rq->lock);
}

extern void t_kthread_body(void);
static void t_kmain(void *a) { t_kthread_body(); kthread_exit(); }
int t_kthread(void) { struct thread *td; return (kthread_add(t_kmain, NULL, NULL, &td, 0, 0, "t%d", 1)); }
#endif

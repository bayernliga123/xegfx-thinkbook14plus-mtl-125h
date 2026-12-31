#include <sys/param.h>
#include <sys/kernel.h>
#include <linux/irq_work.h>
#include <linux/sched.h>

struct taskqueue *xg_irq_work_tq;

/* Allocate current before a fence callback first needs it under a spinlock. */
static void
xg_irq_prepare(void *arg, int pending)
{
	if (current == NULL)
		panic("xegfx: no irq_work task");
}

static void
xg_irq_init(void *arg)
{
	static struct task prepare;

	xg_irq_work_tq = taskqueue_create_fast("xg_irq", M_WAITOK,
	    taskqueue_thread_enqueue, &xg_irq_work_tq);
	if (xg_irq_work_tq == NULL ||
	    taskqueue_start_threads(&xg_irq_work_tq, 1, PWAIT, "xg_irq") != 0)
		panic("xegfx: no irq_work worker");
	TASK_INIT(&prepare, 0, xg_irq_prepare, NULL);
	taskqueue_enqueue(xg_irq_work_tq, &prepare);
}
SYSINIT(xg_irq, SI_SUB_TASKQ, SI_ORDER_SECOND, xg_irq_init, NULL);

static void
xg_irq_uninit(void *arg)
{
	taskqueue_drain_all(xg_irq_work_tq);
	taskqueue_free(xg_irq_work_tq);
	xg_irq_work_tq = NULL;
}
SYSUNINIT(xg_irq, SI_SUB_TASKQ, SI_ORDER_SECOND, xg_irq_uninit, NULL);

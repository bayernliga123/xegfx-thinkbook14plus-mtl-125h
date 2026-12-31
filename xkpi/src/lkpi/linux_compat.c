#include <sys/param.h>
#include <linux/timer.h>

/* Running callouts return zero and are no longer pending. */
int
timer_delete(struct timer_list *timer)
{
	return (callout_stop(&timer->callout) == 1);
}

int
timer_delete_sync(struct timer_list *timer)
{
	return (callout_drain(&timer->callout) == 1);
}

#define timer_delete xg_unused_timer_delete
#define timer_delete_sync xg_unused_timer_delete_sync
#include <compat/linuxkpi/common/src/linux_compat.c>

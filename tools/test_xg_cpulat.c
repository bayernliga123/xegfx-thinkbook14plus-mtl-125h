// SPDX-License-Identifier: MIT
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include "../shim/include/xg_cpulat.h"

#define PRIMARY (1ULL << 3)
#define MEDIA (1ULL << 35)

static uint64_t mask;
static unsigned us, applied, calls, locks;
static int pending = -1;

static void set_us(unsigned value)
{
	us = value;
	pending = 0;
}

static void park(uint64_t bit)
{
	uint64_t old = mask;

	mask &= ~bit;
	if (old == bit && us && applied)
		pending = 5;
}

/* Split the mutex-protected update at the sleeping IOKit call. */
static unsigned begin(void)
{
	locks++;
	return xg_cpulat_target(mask, us);
}

static void finish(unsigned target)
{
	if (target == applied)
		return;
	calls++;
	applied = target;
	if (target && !mask)
		pending = 5;
}

static void run_work(void)
{
	assert(pending >= 0);
	pending = -1;
	finish(begin());
}

static void unpark(uint64_t bit)
{
	mask |= bit;
	if (us)
		finish(begin());
}

int main(void)
{
	unsigned target;

	assert(xg_cpulat_target(0, 10) == 0);
	assert(xg_cpulat_target(PRIMARY, 0) == 0);
	assert(xg_cpulat_target(MEDIA, 2000) == 2000);
	unpark(PRIMARY);
	park(PRIMARY);
	unpark(MEDIA);
	assert(mask == MEDIA && !locks && !calls && pending == -1);

	set_us(50);
	run_work();
	unpark(MEDIA);
	unpark(PRIMARY);
	park(PRIMARY);
	park(PRIMARY);
	assert(mask == MEDIA && calls == 1 && applied == 50 && pending == -1);

	/* A starts dropping. B sets the bit and waits even though applied still matches. */
	park(MEDIA);
	assert(pending == 5);
	pending = -1;
	target = begin();
	mask |= PRIMARY;
	finish(target);
	if (us)
		finish(begin());
	assert(applied == 50 && calls == 3);

	/* B wins the mutex before A starts the queued drop. */
	park(PRIMARY);
	unpark(MEDIA);
	run_work();
	assert(applied == 50 && calls == 3);

	/* A changes the limit, B parks before the worker runs. */
	set_us(100);
	park(MEDIA);
	run_work();
	assert(!applied && pending == -1);

	/* B parks first. A disables during the hold while a new engine wakes. */
	unpark(PRIMARY);
	park(PRIMARY);
	set_us(0);
	assert(pending == 0);
	unpark(MEDIA);
	run_work();
	assert(!applied && pending == -1);

	/* A enables while awake. B parks inside the first IOKit request. */
	set_us(10);
	pending = -1;
	target = begin();
	park(MEDIA);
	finish(target);
	assert(applied == 10 && pending == 5);
	run_work();
	assert(!applied && pending == -1);
	puts("cpulat: ok");
	return 0;
}

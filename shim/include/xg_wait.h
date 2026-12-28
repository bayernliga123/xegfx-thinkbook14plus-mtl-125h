/*
 * XeGfx: the wait flags and results of XNU's assert_wait family, in a header of their own so that the kext side can
 * check them against <kern/kern_types.h> (xg_kext.cpp).
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#ifndef _XG_WAIT_H_
#define _XG_WAIT_H_
#define XG_THREAD_UNINT		0
#define XG_THREAD_ABORTSAFE	2	/* 1 is THREAD_INTERRUPTIBLE: a signal the app has a handler for does not end that */
#define XG_THREAD_AWAKENED	0
#define XG_THREAD_TIMED_OUT	1
#define XG_THREAD_INTERRUPTED	2
#endif

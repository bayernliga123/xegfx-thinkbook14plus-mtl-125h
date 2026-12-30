/*-
 * Copyright (c) 2017 Mellanox Technologies, Ltd.
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice unmodified, this list of conditions, and the following
 *    disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
 * IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES
 * OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
 * IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT,
 * INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT
 * NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
 * DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
 * THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
 * THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

#include <sys/queue.h>

#include <linux/sched.h>
#include <linux/ww_mutex.h>

/* One sleeping thread; lives on its stack, protected by ww_mutex_global. */
struct ww_mutex_waiter {
	TAILQ_ENTRY(ww_mutex_waiter) entry;
	struct thread *thread;
	struct ww_acquire_ctx *ctx;
	struct cv cv;
	int result;		/* valid when done: 0 = lock was handed over */
	bool done;		/* already removed from the wait list */
};

static struct mtx ww_mutex_global;

static void
linux_ww_init(void *arg __unused)
{
	mtx_init(&ww_mutex_global, "lkpi-ww-mtx", NULL, MTX_DEF);
}

SYSINIT(ww_init, SI_SUB_LOCK, SI_ORDER_SECOND, linux_ww_init, NULL);

static void
linux_ww_uninit(void *arg __unused)
{
	mtx_destroy(&ww_mutex_global);
}

SYSUNINIT(ww_uninit, SI_SUB_LOCK, SI_ORDER_SECOND, linux_ww_uninit, NULL);

static inline void
linux_ww_lock(void)
{
	mtx_lock(&ww_mutex_global);
}

static inline void
linux_ww_unlock(void)
{
	mtx_unlock(&ww_mutex_global);
}

/* True when a is older than b; the difference survives a counter wrap. */
static inline bool
linux_ww_older(const struct ww_acquire_ctx *a, const struct ww_acquire_ctx *b)
{
	return ((intptr_t)(b->stamp - a->stamp) > 0);
}

static void
linux_ww_dequeue(struct ww_mutex *lock, struct ww_mutex_waiter *w)
{
	TAILQ_REMOVE(&lock->wait_list, w, entry);
	lock->condvar.cv_waiters--;
}

/* Remove a sleeping waiter, give it its final result and wake only it. */
static void
linux_ww_finish(struct ww_mutex *lock, struct ww_mutex_waiter *w, int result)
{
	linux_ww_dequeue(lock, w);
	w->result = result;
	w->done = true;
	cv_signal(&w->cv);
}

/*
 * Wait-die: ctx became the holder or a waiter; every younger waiter that
 * holds other locks has to back off.
 */
static void
linux_ww_kill_younger(struct ww_mutex *lock, struct ww_acquire_ctx *ctx)
{
	struct ww_mutex_waiter *w, *next;

	for (w = TAILQ_FIRST(&lock->wait_list); w != NULL; w = next) {
		next = TAILQ_NEXT(w, entry);
		if (w->ctx != NULL && w->ctx->acquired > 0 &&
		    linux_ww_older(ctx, w->ctx))
			linux_ww_finish(lock, w, -EDEADLK);
	}
}

/*
 * Publish the context of a lock that was just taken by sx_try_xlock().
 * A waiter may have looked at lock->ctx before it was written. It stamps
 * SX_LOCK_EXCLUSIVE_WAITERS before it looks, so either it sees our context
 * or the atomic operation below fails and we check the waiters for it.
 */
void
linux_ww_mutex_set_ctx(struct ww_mutex *lock, struct ww_acquire_ctx *ctx)
{
	volatile uintptr_t *c = &lock->base.sx.sx_lock;

	/* The previous unlock left lock->ctx NULL. */
	if (ctx == NULL)
		return;

	ctx->acquired++;
	WRITE_ONCE(lock->ctx, ctx);
	if (__predict_true(atomic_cmpset_rel_ptr(c, (uintptr_t)curthread,
	    (uintptr_t)curthread)))
		return;

	linux_ww_lock();
	linux_ww_kill_younger(lock, ctx);
	linux_ww_unlock();
}

/*
 * Lock a ww_mutex with wait-die deadlock avoidance.
 *
 * Fast path (uncontended): one compare-and-set takes base.sx, one more
 * checks for waiters when there is a context.
 *
 * Slow path: under ww_mutex_global, stamp SX_LOCK_EXCLUSIVE_WAITERS onto the
 * lock word, apply the wait-die rule and sleep. While the bit is set the
 * holder cannot release without ww_mutex_global, so no wakeup is lost and
 * the context of the holder stays valid while we read it. The unlock hands
 * the lock to the first waiter: the word is never free while the wait list
 * has entries, and nobody can overtake a waiter through the fast path.
 */
int
linux_ww_mutex_lock_sub(struct ww_mutex *lock,
    struct ww_acquire_ctx *ctx, int catch_signal)
{
	volatile uintptr_t *c = &lock->base.sx.sx_lock;
	struct ww_mutex_waiter self;
	struct ww_mutex_waiter *other, *before;
	struct ww_acquire_ctx *holder;
	struct task_struct *task;
	uintptr_t v;
	int error;

	if (__predict_true(sx_try_xlock(&lock->base.sx) != 0)) {
		linux_ww_mutex_set_ctx(lock, ctx);
		return (0);
	}

	task = current;

	linux_ww_lock();

	/* Take the free lock or mark the held one; repeats only on a change. */
	for (;;) {
		v = READ_ONCE(*c);
		if (v == SX_LOCK_UNLOCKED) {
			if (sx_try_xlock(&lock->base.sx) != 0) {
				linux_ww_unlock();
				linux_ww_mutex_set_ctx(lock, ctx);
				return (0);
			}
		} else if ((v & SX_LOCK_EXCLUSIVE_WAITERS) != 0 ||
		    atomic_cmpset_ptr(c, v, v | SX_LOCK_EXCLUSIVE_WAITERS)) {
			break;
		}
	}

	/*
	 * A bit left behind by the returns below is harmless: the unlock
	 * then finds an empty list and simply frees the lock.
	 */
	before = NULL;
	if (ctx != NULL) {
		holder = READ_ONCE(lock->ctx);
		if (holder == ctx) {
			linux_ww_unlock();
			return (-EALREADY);
		}
		if (ctx->acquired > 0 && holder != NULL &&
		    linux_ww_older(holder, ctx)) {
			linux_ww_unlock();
			return (-EDEADLK);
		}
		TAILQ_FOREACH(other, &lock->wait_list, entry) {
			if (other->ctx == NULL)
				continue;
			if (linux_ww_older(ctx, other->ctx)) {
				before = other;
				break;
			}
			/* An older context waits already. */
			if (ctx->acquired > 0) {
				linux_ww_unlock();
				return (-EDEADLK);
			}
		}
	}

	self.thread = curthread;
	self.ctx = ctx;
	self.result = 0;
	self.done = false;
	cv_init(&self.cv, "lkpi-ww");

	/* Contexts sorted by stamp, oldest first; without context FIFO. */
	if (before != NULL)
		TAILQ_INSERT_BEFORE(before, &self, entry);
	else
		TAILQ_INSERT_TAIL(&lock->wait_list, &self, entry);
	lock->condvar.cv_waiters++;

	if (ctx != NULL)
		linux_ww_kill_younger(lock, ctx);

	while (!self.done) {
		if (catch_signal) {
			error = -cv_wait_sig(&self.cv, &ww_mutex_global);
			/* A result that came together with a signal wins. */
			if (error != 0 && !self.done) {
				linux_ww_dequeue(lock, &self);
				linux_schedule_save_interrupt_value(task,
				    error);
				self.result = -EINTR;
				break;
			}
		} else {
			cv_wait(&self.cv, &ww_mutex_global);
		}
	}

	/* On success the unlocking thread has set the owner and lock->ctx. */
	if (self.result == 0 && ctx != NULL)
		ctx->acquired++;

	linux_ww_unlock();
	cv_destroy(&self.cv);
	return (self.result);
}

void
linux_ww_mutex_unlock_sub(struct ww_mutex *lock)
{
	volatile uintptr_t *c = &lock->base.sx.sx_lock;
	struct ww_acquire_ctx *ctx;
	struct ww_mutex_waiter *w;
	uintptr_t v;

	ctx = READ_ONCE(lock->ctx);
	if (ctx != NULL) {
		if (ctx->acquired > 0)
			ctx->acquired--;
		WRITE_ONCE(lock->ctx, NULL);
	}

	/*
	 * Fast path: if no waiter stamped SX_LOCK_EXCLUSIVE_WAITERS onto the
	 * lock word, release it in one step and never touch *lock again.
	 */
	if (__predict_true(atomic_cmpset_rel_ptr(c, (uintptr_t)curthread,
	    SX_LOCK_UNLOCKED)))
		return;

	linux_ww_lock();
	w = TAILQ_FIRST(&lock->wait_list);
	if (w == NULL) {
		/* The waiter backed off; *lock may vanish after this store. */
		atomic_store_rel_ptr(c, SX_LOCK_UNLOCKED);
	} else {
		/* Hand over; w cannot run before ww_mutex_global is free. */
		linux_ww_finish(lock, w, 0);
		WRITE_ONCE(lock->ctx, w->ctx);
		v = (uintptr_t)w->thread;
		if (!TAILQ_EMPTY(&lock->wait_list))
			v |= SX_LOCK_EXCLUSIVE_WAITERS;
		atomic_store_rel_ptr(c, v);
	}
	linux_ww_unlock();
}

int
linux_mutex_lock_interruptible(mutex_t *m)
{
	int error;

	error = -sx_xlock_sig(&m->sx);
	if (error != 0) {
		linux_schedule_save_interrupt_value(current, error);
		error = -EINTR;
	}
	return (error);
}

int
linux_down_read_killable(struct rw_semaphore *rw)
{
	int error;

	error = -sx_slock_sig(&rw->sx);
	if (error != 0) {
		linux_schedule_save_interrupt_value(current, error);
		error = -EINTR;
	}
	return (error);
}

int
linux_down_write_killable(struct rw_semaphore *rw)
{
	int error;

	error = -sx_xlock_sig(&rw->sx);
	if (error != 0) {
		linux_schedule_save_interrupt_value(current, error);
		error = -EINTR;
	}
	return (error);
}

#ifndef XG_LINUX_REFCOUNT_H
#define XG_LINUX_REFCOUNT_H
#include_next <linux/refcount.h>

/* refcount_t is atomic_t here, and the final put must hold the lock. */
#define refcount_dec_and_lock_irqsave(ref, lock, flags) \
	((bool)_atomic_dec_and_lock_irqsave((ref), (lock), (flags)))
#endif

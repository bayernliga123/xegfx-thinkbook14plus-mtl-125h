#ifndef _TEST_STUBS_H_
#define _TEST_STUBS_H_

#define _FORTIFY_SOURCE 0
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <sys/queue.h>
#undef vsnprintf
#undef snprintf

static inline void *xg_host_malloc(size_t sz) { return malloc(sz); }
static inline void *xg_host_calloc(size_t n, size_t sz) { return calloc(n, sz); }
static inline void xg_host_free(void *p) { free(p); }

typedef unsigned int u_int;
typedef unsigned short u_short;
typedef unsigned long u_long;
typedef unsigned char u_char;
typedef int32_t lwpid_t;
typedef int32_t pid_t;
typedef int64_t sbintime_t;
typedef uint64_t vm_paddr_t;

#ifndef __unused
#define __unused __attribute__((__unused__))
#endif
#ifndef __aligned
#define __aligned(x) __attribute__((__aligned__(x)))
#endif
#ifndef __predict_false
#define __predict_false(exp) __builtin_expect((exp), 0)
#endif
#ifndef __predict_true
#define __predict_true(exp) __builtin_expect((exp), 1)
#endif

#define CACHE_LINE_SIZE 64
#define PAGE_SHIFT 12
#define PAGE_SIZE (1UL << PAGE_SHIFT)
#define PAGE_MASK (PAGE_SIZE - 1)
#define round_page(x) (((x) + PAGE_MASK) & ~PAGE_MASK)
#define MAX(a, b) ((a) > (b) ? (a) : (b))
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define WOULD_OVERFLOW(a, b) ((b) != 0 && (a) > SIZE_MAX / (b))

#define SBT_1S ((sbintime_t)1 << 32)
static inline sbintime_t nstosbt(uint64_t ns) { return (sbintime_t)(((__uint128_t)ns << 32) / 1000000000ULL); }
static inline uint64_t sbttons(sbintime_t s) { return (uint64_t)(((__uint128_t)s * 1000000000ULL) >> 32); }

/* Minimal FreeBSD types needed by xg_kern.c, xg_task.c, xg_mem.c */
#define PUSER 120
#define PWAIT 68
#define TDP_KTHREAD 0x00000010u

#define SIGEMPTYSET(s) memset(&(s), 0, sizeof(s))

struct lock_object {
	const char *lo_name;
	u_int lo_flags;
	u_int lo_data;
	void *lo_witness;
};

struct mtx {
	struct lock_object lock_object;
	volatile uintptr_t mtx_lock;
	pthread_mutex_t pm;
	int pm_init;
};

struct cv {
	const char *cv_description;
	pthread_cond_t pc;
};

struct ucred { int cr_uid; };
struct proc {
	pid_t p_pid;
	char p_comm[20];
	struct mtx p_mtx;
	TAILQ_HEAD(, thread) p_threads;
	int p_numthreads;
};

struct mdthread {
	int md_spinlock_count;
	unsigned long md_saved_flags;
};

struct thread {
	struct proc *td_proc;
	struct ucred *td_ucred;
	struct mtx *td_lock;
	lwpid_t td_tid;
	u_char td_priority;
	int td_critnest;
	int td_pinned;
	u_int td_flags;
	u_int td_pflags;
	sigset_t td_siglist;
	char td_name[20];
	struct mdthread td_md;
	void *td_lkpi_task;
	void *td_emuldata;
	LIST_ENTRY(thread) td_hash;
	TAILQ_ENTRY(thread) td_plist;
};

struct domainset;
/* Malloc */
struct malloc_type {
	const char *ks_shortdesc;
};
#define MALLOC_DEFINE(type, shortdesc, longdesc) \
	struct malloc_type type[1] = { { shortdesc } }
#define MALLOC_DECLARE(type) extern struct malloc_type type[1]
MALLOC_DECLARE(M_TEMP);
MALLOC_DECLARE(M_DEVBUF);
#define M_NOWAIT 0x0001
#define M_WAITOK 0x0002
#define M_ZERO   0x0100

void *xg_test_malloc(size_t size, struct malloc_type *type, int flags);
void xg_test_free(void *addr, struct malloc_type *type);
#ifdef XG_MEM_UNIT
#define malloc xg_fbsd_malloc
#define free xg_fbsd_free
#define realloc xg_fbsd_realloc
#define strdup xg_fbsd_strdup
#else
#define malloc(sz, t, f) xg_test_malloc((sz), (t), (f))
#define free(p, t) xg_test_free((p), (t))
#endif

/* UMA */
typedef struct uma_zone *uma_zone_t;
typedef int (*uma_ctor)(void *, int, void *, int);
typedef void (*uma_dtor)(void *, int, void *);
typedef int (*uma_init)(void *, int, int);
typedef void (*uma_fini)(void *, int);

/* Mutex / CV */
#define MTX_DEF 0
void mtx_init(struct mtx *m, const char *name, const char *type, int opts);
void mtx_destroy(struct mtx *m);
void mtx_lock(struct mtx *m);
void mtx_unlock(struct mtx *m);
void cv_init(struct cv *cvp, const char *desc);
void cv_destroy(struct cv *cvp);
void cv_wait(struct cv *cvp, struct mtx *mp);
void cv_signal(struct cv *cvp);
void cv_broadcast(struct cv *cvp);

/* Taskqueue */
typedef void (*task_fn_t)(void *context, int pending);
typedef void (*taskqueue_enqueue_fn)(void *context);
struct task {
	STAILQ_ENTRY(task) ta_link;
	u_short ta_pending;
	u_short ta_priority;
	task_fn_t ta_func;
	void *ta_context;
};
#define TASKQUEUE_FAIL_IF_PENDING   0x01
#define TASKQUEUE_FAIL_IF_CANCELING 0x02

/* Callout */
typedef void callout_func_t(void *);
#define CALLOUT_ACTIVE         0x0002
#define CALLOUT_PENDING        0x0004
#define CALLOUT_MPSAFE         0x0008
#define CALLOUT_RETURNUNLOCKED 0x0010
#define CALLOUT_SHAREDLOCK     0x0020
#define C_ABSOLUTE             0x0200
#define CS_DRAIN               0x0001

struct callout {
	union { TAILQ_ENTRY(callout) tqe; } c_links;
	sbintime_t c_time;
	sbintime_t c_precision;
	void *c_arg;
	callout_func_t *c_func;
	struct lock_object *c_lock;
	short c_flags;
	short c_iflags;
	volatile int c_cpu;
};

void callout_init(struct callout *c, int mpsafe);
void _callout_init_lock(struct callout *c, struct lock_object *lock, int flags);
int callout_reset_sbt_on(struct callout *c, sbintime_t sbt, sbintime_t prec,
    callout_func_t *func, void *arg, int cpu, int flags);
int _callout_stop_safe(struct callout *c, int flags);
#define callout_stop(c)  _callout_stop_safe((c), 0)
#define callout_drain(c) _callout_stop_safe((c), CS_DRAIN)

/* CPU set */
typedef struct { uint64_t bits[4]; } cpuset_t;
extern cpuset_t all_cpus;
#define CPU_ZERO(p) memset((p), 0, sizeof(*(p)))
#define CPU_SET(i, p) ((p)->bits[(i)/64] |= (1ULL << ((i)%64)))

/* Atomics */
static inline int atomic_cmpset_acq_int(volatile u_int *p, u_int oldv, u_int newv) {
	return __atomic_compare_exchange_n(p, &oldv, newv, 0, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED);
}
static inline int atomic_cmpset_int(volatile u_int *p, u_int oldv, u_int newv) {
	return __atomic_compare_exchange_n(p, &oldv, newv, 0, __ATOMIC_SEQ_CST, __ATOMIC_RELAXED);
}
static inline void atomic_store_rel_int(volatile u_int *p, u_int v) {
	__atomic_store_n(p, v, __ATOMIC_RELEASE);
}
static inline u_int atomic_load_acq_int(const volatile u_int *p) {
	return __atomic_load_n(p, __ATOMIC_ACQUIRE);
}
static inline u_int atomic_fetchadd_int(volatile u_int *p, u_int v) {
	return __atomic_fetch_add(p, v, __ATOMIC_ACQ_REL);
}
static inline void atomic_add_int(volatile u_int *p, u_int v) {
	__atomic_fetch_add(p, v, __ATOMIC_ACQ_REL);
}
static inline void atomic_subtract_int(volatile u_int *p, u_int v) {
	__atomic_fetch_sub(p, v, __ATOMIC_ACQ_REL);
}
static inline void atomic_set_int(volatile u_int *p, u_int v) {
	__atomic_fetch_or(p, v, __ATOMIC_ACQ_REL);
}
static inline u_int atomic_swap_int(volatile u_int *p, u_int v) {
	return __atomic_exchange_n(p, v, __ATOMIC_ACQ_REL);
}
static inline uint64_t atomic_fetchadd_64(volatile uint64_t *p, uint64_t v) {
	return __atomic_fetch_add(p, v, __ATOMIC_ACQ_REL);
}
static inline uintptr_t atomic_load_acq_ptr(const volatile uintptr_t *p) {
	return __atomic_load_n(p, __ATOMIC_ACQUIRE);
}
static inline void atomic_store_rel_ptr(volatile uintptr_t *p, uintptr_t v) {
	__atomic_store_n(p, v, __ATOMIC_RELEASE);
}

static inline void cpu_spinwait(void) {
#if defined(__x86_64__) || defined(__i386__)
	__asm__ __volatile__("pause");
#else
	__asm__ __volatile__("yield");
#endif
}

static inline void explicit_bzero(void *b, size_t len) {
	volatile unsigned char *p = (volatile unsigned char *)b;
	while (len--) *p++ = 0;
}

#define XG_MAXCPU 256
struct thread *xg_curthread(void);
#define curthread xg_curthread()

#endif

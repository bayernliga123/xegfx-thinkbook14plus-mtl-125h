/* XeGfx: per-CPU data on XNU. FreeBSD keeps DPCPU variables in an ELF section copied per CPU and reaches the current
 * CPU's block through %gs; XNU has neither for kexts, so each DPCPU variable is an array indexed by CPU number and
 * curthread is a FreeBSD struct thread kept per XNU thread (xg_thread.c). */
#include_next <sys/pcpu.h>
#ifndef _XG_PCPU_H_
#define _XG_PCPU_H_
#define XG_MAXCPU 256
int xg_curcpu(void);
struct thread *xg_curthread(void);

/* the variable itself is the initial value; xg_dpcpu_block() returns its per-CPU copies (made on first use, from the
 * template). The pointer to them stands beside the variable and has its dimension: linux_rcu.c takes
 * linux_epoch_record[type], and a pointer kept per access site gave every type the block of the first one asked for. RCU
 * and SRCU readers then shared a list but not its links, finished readers stayed on it, and a later unlock wrote into a
 * freed task_struct (kernel panic of 2026-12-27; tools/test_xg_rcu_readers.sh). */
void *xg_dpcpu_block(const void *tmpl, unsigned long size);
#undef DPCPU_DECLARE
#undef DPCPU_DEFINE
#undef DPCPU_DEFINE_STATIC
#undef DPCPU_PTR
#undef DPCPU_ID_PTR
#define	DPCPU_DECLARE(t, n)	extern t DPCPU_NAME(n); extern void *xg_blk_##n
#define	DPCPU_DEFINE(t, n)	struct _hack; t DPCPU_NAME(n); void *xg_blk_##n
#define	DPCPU_DEFINE_STATIC(t, n)	static t DPCPU_NAME(n); static void *xg_blk_##n
#define	DPCPU_ID_PTR(i, n) __extension__ ({					\
	if (__builtin_expect(xg_blk_##n == 0, 0))				\
		xg_blk_##n = xg_dpcpu_block(&DPCPU_NAME(n), sizeof(DPCPU_NAME(n)));	\
	(__typeof(&DPCPU_NAME(n)))((char *)xg_blk_##n + (unsigned long)(i) * sizeof(DPCPU_NAME(n)));	\
})
#define	DPCPU_PTR(n)		DPCPU_ID_PTR(xg_curcpu(), n)

#undef PCPU_GET
#undef PCPU_PTR
#undef PCPU_SET
#define	PCPU_GET(member)	XG_PCPU_##member()
#define	XG_PCPU_cpuid()		xg_curcpu()
#define	XG_PCPU_curthread()	xg_curthread()
#undef curthread
#define	curthread		xg_curthread()
#undef curcpu
#define	curcpu			xg_curcpu()
#endif

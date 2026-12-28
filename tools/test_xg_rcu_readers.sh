#!/bin/bash
# RCU readers of LinuxKPI on the shim's per-CPU data: a reader that has left must be on no list, or a later reader writes
# into a task that is freed by then (kernel panic of 2026-12-27: "element modified after free", offset 112 of a 192 block).
#   bash tools/test_xg_rcu_readers.sh [source tree]   (default: this one; 0.0.65 and older must fail)
# linux_rcu.c is compiled whole with the kext's flags; xg_dpcpu_block and ck_epoch are cut out of the shim.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${1:-$HERE/..}" && pwd)"
SRC="$HOME/src/xe-src"; RCU="$ROOT/xkpi/src/lkpi/linux_rcu.c"; [ -f "$RCU" ] || RCU="$SRC/freebsd/sys/compat/linuxkpi/common/src/linux_rcu.c"
T="$(mktemp -d)"; [ -n "${KEEP:-}" ] || trap 'rm -rf "$T"' EXIT
F=(); while IFS= read -r f; do F+=("$f"); done < <(XEGFX_OVERLAY="$ROOT/xkpi" PYTHONDONTWRITEBYTECODE=1 python3 -c '
import sys; sys.path.insert(0, sys.argv[1] + "/harness"); import score
print("\n".join(f for f in score.flags("lkpi") if f not in ("-mkernel", "-O2")))' "$ROOT")
sed -n '/^\/\* per-CPU copies of a DPCPU variable/,/^}/p' "$ROOT/shim/src/fbsd/xg_kern.c" > "$T/dpcpu.inc"
sed -n '/^\/\* ---- ck_epoch (LinuxKPI RCU)/,/^\/\* ---- group task queues/p' "$ROOT/shim/src/fbsd/xg_sched.c" | sed '$d' > "$T/epoch.inc"
cat > "$T/k.c" <<C
#include <sys/param.h>
#include <sys/queue.h>
void t_between(void);
/* the stores of TAILQ_REMOVE in the order of the kext's machine code: both links are loaded, then the neighbours written */
#undef TAILQ_REMOVE
#define TAILQ_REMOVE(head, elm, field) do { \\
	__typeof(elm) n_ = TAILQ_NEXT((elm), field); __typeof((elm)->field.tqe_prev) p_ = (elm)->field.tqe_prev; \\
	t_between(); \\
	if (n_ != NULL) n_->field.tqe_prev = p_; else (head)->tqh_last = p_; \\
	*p_ = n_; \\
} while (0)
#include "$RCU"
C
cat >> "$T/k.c" <<'C'
void *IOMallocZero(unsigned long); void IOFree(void *, unsigned long); int ml_set_interrupts_enabled(int);
static void xg_spin_lock(volatile u_int *l) { while (!atomic_cmpset_acq_int(l, 0, 1)) cpu_spinwait(); }
static void xg_spin_unlock(volatile u_int *l) { atomic_store_rel_int(l, 0); }
#include "dpcpu.inc"
#include "epoch.inc"
#include <linux/srcu.h>
cpuset_t all_cpus; u_int mp_maxid; __typeof(scheduler_stopped) scheduler_stopped; __typeof(kdb_active) kdb_active; struct taskqueue *linux_irq_work_tq; struct mtx Giant; sbintime_t tick_sbt;
struct task_struct *t_current(void);
struct task_struct *__lkpi_current(void) { return (t_current()); }
static struct srcu_struct t_srcu;
void t_init(int ncpu) { mp_maxid = ncpu - 1; for (int i = 0; i < ncpu; i++) CPU_SET(i, &all_cpus); linux_rcu_runtime_init(NULL); }
size_t t_task_size(void) { return (sizeof(struct task_struct)); }
size_t t_off_next(void) { return (offsetof(struct task_struct, rcu_entry[0].tqe_next)); }
size_t t_off_prev(void) { return (offsetof(struct task_struct, rcu_entry[0].tqe_prev)); }
void t_lock(int type) { if (type) (void)srcu_read_lock(&t_srcu); else rcu_read_lock(); }
void t_unlock(int type) { if (type) srcu_read_unlock(&t_srcu, 0); else rcu_read_unlock(); }
/* readers on a list, and readers counted, of one type on one CPU, through the records the grace period looks at */
int t_readers(int type, int cpu, int *active)
{
	ck_stack_entry_t *e; struct task_struct *ts; int n = 0; *active = 0;
	CK_STACK_FOREACH(&linux_epoch[type].records, e) {
		struct linux_epoch_record *r = container_of(xg_sched_ck_record(e), struct linux_epoch_record, epoch_record);
		if (r->cpuid != cpu) continue;
		*active += r->epoch_record.active;
		if (r->type != type) return (-1);
		TAILQ_FOREACH(ts, &r->ts_head, rcu_entry[type]) if (++n > 99) break;
	}
	return (n);
}
C
cat > "$T/t.c" <<'C'
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#define NCPU 4
#define HDR 16	/* what the shim's malloc() puts in front of every object */
void t_init(int); size_t t_task_size(void), t_off_next(void), t_off_prev(void); void t_lock(int), t_unlock(int); int t_readers(int, int, int *);
static __thread int cpu, pinned; static __thread char *cur;
void *t_current(void) { return cur; } int xg_curcpu(void) { return cpu; }
void xg_sched_pin(void) { pinned++; } void xg_sched_unpin(void) { pinned--; } void critical_enter_KBI(void) { } void critical_exit_KBI(void) { }
void *IOMallocZero(unsigned long n) { return calloc(1, n); } void IOFree(void *p, unsigned long n) { (void)n; free(p); } int ml_set_interrupts_enabled(int e) { return e; }
static char *task_new(void) { return (char *)calloc(1, HDR + t_task_size()) + HDR; }
static void (*between)(void); static __thread int nested;
void t_between(void) { void (*f)(void) = between; if (f && !nested) { nested = 1; f(); nested = 0; } }
static int bad; static void ck(int ok, const char *w) { printf("%s %s\n", ok ? "ok  " : "FAIL", w); bad += !ok; }
static int idle(void) { int a, s = 1; for (int t = 0; t < 2; t++) for (int c = 0; c < NCPU; c++) { int n = t_readers(t, c, &a); if (n != 0 || a != 0) s = 0; } return s; }
/* intel_gt_reset_trylock and intel_gt_reset_unlock, as guc_timestamp_ping runs them every 28 s */
static void ping(void) { t_lock(0); t_lock(1); t_unlock(0); t_unlock(1); }
static void on(int c, char *ts, void (*f)(void)) { int oc = cpu; char *o = cur; cpu = c; cur = ts; f(); cpu = oc; cur = o; }
static void reader(void) { t_lock(0); t_unlock(0); }
static char *F; static size_t esize;
static void half(void) { t_lock(0); }
static void rest(void) { t_unlock(0); }
/* a program on CPU 1 ends its section and its ioctl: with more than 2048 threads known its task is freed at once, and XNU zeroes it */
static void f_leaves(void) { on(1, F, rest); memset(F - HDR, 0, esize); }
int main(void) {
	esize = HDR + t_task_size(); t_init(NCPU); int a;
	char *W = task_new(), *A = task_new();
	cpu = 0; cur = A;
	reader(); t_lock(1); t_unlock(1); ck(idle(), "one section of each kind: nobody is left");
	t_lock(0); ck(t_readers(0, 0, &a) == 1 && a == 1 && t_readers(1, 0, &a) == 0 && a == 0, "an RCU reader is on the RCU list and not on the SRCU list"); t_unlock(0);
	t_lock(1); ck(t_readers(1, 0, &a) == 1 && a == 1 && t_readers(0, 0, &a) == 0 && a == 0, "an SRCU reader is on the SRCU list and not on the RCU list"); t_unlock(1);
	t_lock(1); t_lock(0); t_unlock(0); t_unlock(1); ck(idle(), "RCU inside SRCU: nobody is left");
	for (int c = 0; c < NCPU; c++) on(c, W, ping);
	ck(idle(), "after the reset trylock of the busyness worker on every CPU nobody is left");
	/* the panic: the worker is on CPU 3 between load and store of its unlock, F ran on CPU 1 meanwhile and is freed */
	F = task_new(); cpu = 3; cur = W;
	t_lock(0); on(1, F, half); between = f_leaves; t_unlock(0); between = NULL;
	int words = 0; size_t off = 0; uintptr_t val = 0;
	for (size_t o = 0; o < esize; o += 8) { uintptr_t v; memcpy(&v, F - HDR + o, 8); if (v) { if (!words++) { off = o; val = v; } } }
	if (words) printf("     freed task modified: %d word(s), offset %zu, value = %s + %zu, block %zu bytes\n", words, off,
	    val - (uintptr_t)(W - HDR) < esize ? "the worker's block" : "?", val - (uintptr_t)(W - HDR), esize);
	ck(words == 0, "a freed task is not written");
	ck(pinned == 0, "every pin was given back");
	printf("%s\n", bad ? "NOT OK" : "ALL OK"); return bad != 0;
}
C
xcrun clang "${F[@]}" -O1 -g -fno-stack-protector -I "$T" -c "$T/k.c" -o "$T/k.o"
xcrun clang -O1 -g -Wall -Wextra -Wno-unused-parameter -pthread -Wl,-undefined,dynamic_lookup "$T/t.c" "$T/k.o" -o "$T/t"
perl -e 'alarm 20; exec @ARGV' "$T/t"

#!/bin/bash
# LinuxKPI tasklets: a GuC reset disables the receive tasklet and waits for it. One that is queued but disabled never runs,
# so the wait must not be for that; one whose callback is running must be waited for.
# After an enable it must run again, and nothing that is scheduled while another thread holds it (tasklet_trylock) is lost.
#   bash tools/test_xg_tasklet.sh [source tree]   (default: this one; 0.0.66 and older must fail)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "${1:-$HERE/..}" && pwd)"
C="$ROOT/xkpi/src/lkpi/linux_tasklet.c"; [ -f "$C" ] || C="$HOME/src/xe-src/freebsd/sys/compat/linuxkpi/common/src/linux_tasklet.c"
T="$(mktemp -d)"; [ -n "${KEEP:-}" ] || trap 'rm -rf "$T"' EXIT
F=(); while IFS= read -r f; do F+=("$f"); done < <(XEGFX_OVERLAY="$ROOT/xkpi" PYTHONDONTWRITEBYTECODE=1 python3 -c '
import sys; sys.path.insert(0, sys.argv[1] + "/harness"); import score
print("\n".join(f for f in score.flags("lkpi") if f not in ("-mkernel", "-O2")))' "$ROOT")
sed -n '/^\/\* per-CPU copies of a DPCPU variable/,/^}/p' "$ROOT/shim/src/fbsd/xg_kern.c" > "$T/dpcpu.inc"
printf '#include <sys/param.h>\n#include <sys/smp.h>\n#include "%s"\n' "$C" > "$T/k.c"
cat >> "$T/k.c" <<'C'
void *IOMallocZero(unsigned long); void IOFree(void *, unsigned long); int ml_set_interrupts_enabled(int);
static void xg_spin_lock(volatile u_int *l) { while (!atomic_cmpset_acq_int(l, 0, 1)) cpu_spinwait(); }
static void xg_spin_unlock(volatile u_int *l) { atomic_store_rel_int(l, 0); }
#include "dpcpu.inc"
cpuset_t all_cpus; u_int mp_maxid; struct taskqgroup *qgroup_softirq; sbintime_t tick_sbt; int linuxkpi_debug;
__typeof(lkpi_alloc_current) lkpi_alloc_current;
static struct thread t_td; struct thread *xg_curthread(void) { t_td.td_lkpi_task = (void *)1; return (&t_td); }
void t_kick(void); int grouptaskqueue_enqueue(struct gtaskqueue *q, struct gtask *g) { t_kick(); return (0); }
int taskqgroup_attach_cpu(struct taskqgroup *q, struct grouptask *g, void *u, int c, device_t d, struct resource *i, const char *n) { return (0); }
void _gtask_dummy(void) { }
static struct tasklet_struct t_ts; void t_callback(void); static void t_cb(struct tasklet_struct *ts) { t_callback(); }
void t_init(void) { CPU_SET(0, &all_cpus); tasklet_subsystem_init(NULL); tasklet_setup(&t_ts, t_cb); }
void t_schedule(void) { tasklet_schedule(&t_ts); } void t_run(void) { tasklet_handler(DPCPU_ID_PTR(0, tasklet_worker)); }
void t_disable(void) { tasklet_disable(&t_ts); } void t_enable(void) { tasklet_enable(&t_ts); }
void t_kill(void) { tasklet_kill(&t_ts); }
/* __intel_engine_flush_submission() */
void t_flush(void) { if (tasklet_trylock(&t_ts)) { if (atomic_read(&t_ts.count) == 0) t_ts.callback(&t_ts); tasklet_unlock(&t_ts); } }
/* disable_submission() and enable_submission() */
void t_off(void) { atomic_inc(&t_ts.count); tasklet_unlock_wait(&t_ts); } void t_on(void) { if (atomic_dec_and_test(&t_ts.count)) tasklet_schedule(&t_ts); }
C
cat > "$T/t.c" <<'C'
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
void t_init(void), t_schedule(void), t_run(void), t_disable(void), t_enable(void), t_kill(void), t_flush(void), t_off(void), t_on(void);
int xg_curcpu(void) { return 0; } void *IOMallocZero(unsigned long n) { return calloc(1, n); } void IOFree(void *p, unsigned long n) { (void)n; free(p); } int ml_set_interrupts_enabled(int e) { return e; }
void xg_sched_pin(void) { } void xg_sched_unpin(void) { } int xg_snprintf(char *b, size_t n, const char *f, ...) { (void)f; if (n) *b = 0; return 0; }
static pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER; void _mtx_init(void *c, const char *n, const char *t, int o) { (void)c; (void)n; (void)t; (void)o; }
void __mtx_lock_flags(void *c, int o, const char *f, int l) { (void)c; (void)o; (void)f; (void)l; pthread_mutex_lock(&m); } void __mtx_unlock_flags(void *c, int o, const char *f, int l) { (void)c; (void)o; (void)f; (void)l; pthread_mutex_unlock(&m); }
static atomic_int stress; static int bad, naps; static void ck(int ok, const char *w) { printf("%s %s\n", ok ? "ok  " : "FAIL", w); bad += !ok; }
int pause_sbt(const char *w, int64_t s, int64_t p, int f) { (void)w; (void)s; (void)p; (void)f; if (atomic_load(&stress)) { sched_yield(); return 0; } if (++naps > 3000) { printf("FAIL the wait for the disabled tasklet never ends\nNOT OK\n"); fflush(stdout); _exit(1); } usleep(100); return 0; }
static atomic_int runs, inside, hold, kicked, want, seen, wrong, step, done, stop;
void t_kick(void) { atomic_store(&kicked, 1); } static void work(void) { if (atomic_exchange(&kicked, 0)) t_run(); }
static void in_stress(void) { if (atomic_fetch_add(&inside, 1)) atomic_fetch_or(&wrong, 1); atomic_store(&seen, atomic_load(&want)); atomic_fetch_sub(&inside, 1); }
static void *worker(void *a) { while (!atomic_load(&stop)) work(); return a; }
static void act(int w) {
	if (w == 0) { atomic_fetch_add(&want, 1); t_schedule(); } else if (w == 1) t_flush();
	else { void (*off)(void) = atomic_load(&step) & 1 ? t_off : t_disable, (*on)(void) = off == t_off ? t_on : t_enable; off(); for (int i = 0; i < 20; i++) if (atomic_load(&inside)) atomic_fetch_or(&wrong, 2); on(); if (on == t_enable) t_schedule(); }
}
static void *actor(void *a) { int w = (int)(intptr_t)a, mine = 0; for (;;) { while (atomic_load(&step) == mine) if (atomic_load(&stop)) return a; mine++; for (int i = (mine * (w + 3)) % 97; i > 0; i--) __asm__ volatile("pause"); act(w); atomic_fetch_add(&done, 1); } }
void t_callback(void) { if (atomic_load(&stress)) { in_stress(); return; } atomic_store(&inside, 1); while (atomic_load(&hold)) usleep(50); atomic_store(&inside, 0); atomic_fetch_add(&runs, 1); }
static void *runner(void *a) { work(); return a; } static void *letgo(void *a) { usleep(20000); atomic_store(&hold, 0); return a; }
int main(void) {
	pthread_t r, l; t_init();
	t_schedule(); work(); ck(atomic_load(&runs) == 1, "a scheduled tasklet runs");
	naps = 0; t_disable(); ck(naps == 0, "disabling an idle one does not wait"); t_enable();
	atomic_store(&hold, 1); t_schedule(); pthread_create(&r, NULL, runner, NULL); while (!atomic_load(&inside)) usleep(50);
	pthread_create(&l, NULL, letgo, NULL); t_disable(); ck(atomic_load(&runs) == 2 && !atomic_load(&inside), "disabling a running one waits for its callback"); t_enable(); pthread_join(r, NULL); pthread_join(l, NULL);
	naps = 0; t_schedule(); t_disable(); ck(naps == 0, "disabling a queued one does not wait for ever");
	work(); ck(atomic_load(&runs) == 2, "it does not run while it is disabled");
	t_enable(); work(); ck(atomic_load(&runs) == 3, "it runs once after it is enabled again");
	naps = 0; t_schedule(); t_disable(); work(); t_kill(); ck(naps == 0, "a queued, disabled one can be killed"); t_enable(); work(); ck(atomic_load(&runs) == 3, "and does not run after that");
	pthread_t th[4]; int n = 0, lost = 0; atomic_store(&stress, 1); pthread_create(&th[3], NULL, worker, NULL); for (intptr_t i = 0; i < 3; i++) pthread_create(&th[i], NULL, actor, (void *)i);
	time_t end = time(NULL) + 8;
	for (; time(NULL) < end && !lost; n++) {
		naps = 0; atomic_store(&done, 0); atomic_fetch_add(&step, 1); while (atomic_load(&done) != 3) ;
		for (long i = 0; atomic_load(&seen) != atomic_load(&want); i++) if (i > 1000) { usleep(1000); if (i > 2000) { lost = 1; break; } }
	}
	atomic_store(&stop, 1); for (int i = 0; i < 4; i++) pthread_join(th[i], NULL);
	printf("     %d rounds of schedule, flush and disable at the same time\n", n);
	ck(!lost, "no schedule is lost"); ck(!(atomic_load(&wrong) & 1), "the callback never runs twice at the same time"); ck(!(atomic_load(&wrong) & 2), "it never runs while it is disabled");
	printf("%s\n", bad ? "NOT OK" : "ALL OK"); return bad != 0;
}
C
xcrun clang "${F[@]}" -O1 -g -fno-stack-protector -I "$T" -c "$T/k.c" -o "$T/k.o"
xcrun clang -O1 -g -Wall -Wextra -pthread -Wl,-undefined,dynamic_lookup "$T/t.c" "$T/k.o" -o "$T/t"
perl -e 'alarm 40; exec @ARGV' "$T/t"

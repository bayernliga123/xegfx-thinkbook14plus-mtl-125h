#!/bin/bash
# drm_file_update_pid(): threads that take turns on one file must not wait for an RCU grace period at every ioctl.
#   bash tools/test_xg_file_pid.sh [source tree]   (default: this one; 0.0.66 and older must fail)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "${1:-$HERE/..}" && pwd)"
C="$ROOT/xkpi/src/drm/drm_file.c"; [ -f "$C" ] || C="$HOME/src/xe-src/drm-kmod/drivers/gpu/drm/drm_file.c"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
sed -n '/^void drm_file_update_pid(/,/^}$/p' "$C" > "$T/f.inc"; [ -s "$T/f.inc" ]
cat > "$T/t.c" <<'C'
#include <stdbool.h>
#include <stdio.h>
#include <sys/types.h>
#undef __linux__
#define __FreeBSD__ 14
struct task_struct { pid_t pid; } tasks[3] = { { 100001 }, { 100002 }, { 100003 } }, *current = tasks;
struct drm_device { int filelist_mutex; }; struct drm_minor { struct drm_device *dev; };
struct drm_file { bool was_master; pid_t pid; struct drm_minor *minor; };
static int waits, locks, bad;
#define task_pid(t) ((t)->pid)
#define get_pid(x) (x)
#define put_pid(x) do { (void)(x); } while (0)
#define READ_ONCE(x) (*(volatile __typeof(x) *)&(x))
#define WRITE_ONCE(x, v) (*(volatile __typeof(x) *)&(x) = (v))
#define mutex_lock(m) ((void)(m), locks++)
#define mutex_unlock(m) ((void)(m))
#define synchronize_rcu() (waits++)
void drm_file_update_pid(struct drm_file *);
#include "f.inc"
static void ck(int ok, const char *w) { printf("%s %s\n", ok ? "ok  " : "FAIL", w); bad += !ok; }
int main(void) {
	struct drm_device d = { 0 }; struct drm_minor m = { &d }; struct drm_file f = { false, 100001, &m }, ms = { true, 100001, &m };
	int right = 1;
	for (int i = 0; i < 3000; i++) { current = &tasks[i % 3]; drm_file_update_pid(&f); right &= f.pid == current->pid; }
	ck(right, "the file names the thread that used it last");
	ck(waits == 0, "3000 changes of the thread wait for no grace period"); ck(locks == 0, "and take no device-wide lock");
	drm_file_update_pid(&ms); current = &tasks[1]; drm_file_update_pid(&ms); ck(ms.pid == 100001, "a master keeps its first owner (drm_master_check_perm)");
	printf("%s (%d waits)\n", bad ? "NOT OK" : "ALL OK", waits); return bad != 0;
}
C
xcrun clang -Wall -Wextra -Wno-builtin-macro-redefined -Wno-macro-redefined -I "$T" "$T/t.c" -o "$T/t"; "$T/t"

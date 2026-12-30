#!/bin/bash
# wake_up() wakes every waiter that is not exclusive, and this LinuxKPI has no exclusive ones. An optional argument names another linux_schedule.c.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/wake_all.XXXXXX")"; trap 'rm -rf "$T"' EXIT
sed -n '/^linux_wake_up(/,/^}/p' "${1:-$ROOT/xkpi/src/lkpi/linux_schedule.c}" > "$T/function.inc"
cat > "$T/t.c" <<'C'
#include <stdbool.h>
#include <stddef.h>
#include <stdio.h>
#ifndef __unused
#define __unused __attribute__((__unused__))
#endif
struct wait_queue; typedef struct wait_queue wait_queue_t;
struct list_head { wait_queue_t *first; };
struct wait_queue { int (*func)(wait_queue_t *, unsigned, unsigned, void *); void *private; wait_queue_t *next; int woken; };
typedef struct { int lock; struct list_head task_list; } wait_queue_head_t;
#define list_for_each_entry_safe(p, n, h, m) for (p = (h)->first; p != NULL && (n = p->next, 1); p = n)
#define spin_lock(l) (void)(l)
#define spin_unlock(l) (void)(l)
static int wake_up_task(void *t, unsigned state) { ((wait_queue_t *)t)->woken++; return (1); }
static int func(wait_queue_t *w, unsigned state, unsigned flags, void *key) { w->woken++; return (1); }
static void
#include "function.inc"
int main(void) {
	wait_queue_t w[4]; wait_queue_head_t h = { 0, { w } }; int i, all = 1;
	for (i = 0; i < 4; i++) w[i] = (wait_queue_t){ i & 1 ? func : NULL, &w[i], i < 3 ? &w[i + 1] : NULL, 0 };
	linux_wake_up(&h, 3, 1, false);	/* wake_up(&wq) */
	for (i = 0; i < 4; i++) all &= w[i].woken == 1;
	printf(all ? "PASS wake_up reaches all four waiters\n" : "FAIL woken: %d %d %d %d\n", w[0].woken, w[1].woken, w[2].woken, w[3].woken);
	return (!all);
}
C
xcrun clang -std=gnu11 -O1 -g -w -fsanitize=address,undefined -I"$T" -o "$T/t" "$T/t.c"
"$T/t"

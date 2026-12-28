#!/bin/bash
# Host test of the instance table behind /dev/dri: bash tools/test_xg_fd_inst.sh [tree]
# The real functions are cut out of xg_fd.c and xg_fd.cpp. Nothing may ever answer a devfs lookup with -1 (see xg_fd_clone).
set -euo pipefail
T="$(cd "${1:-$(dirname "$0")/..}" && pwd)"; W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
sed -n '/^enum { XI_FREE/,/^xg_fd_dev_open/p' "$T/shim/src/fbsd/xg_fd.c" | sed '$d' | sed '$d' > "$W/inst.inc"
sed -n '/^xg_fd_clone(dev_t dev, int action)/,/^}/p' "$T/shim/src/xnu/xg_fd.cpp" > "$W/clone.inc"
cat > "$W/t.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <sys/types.h>
#include <mach/mach_time.h>
#include "xg_fd.h"
struct file; struct xg_fd_cdev { int xc_refs, xc_gone; };
static struct xg_fd_cdev *xg_fd_slots[XG_FD_NCDEV]; static int ticks = -20000, hz = 1000, locked, freed; static u_int xg_fd_lock_peak;
static void *volatile xg_fd_lock_owner; static const char *volatile xg_fd_lock_where; static volatile uint64_t xg_fd_lock_since;
static void xg_fd_lock(void) { if (locked++) abort(); } static void xg_fd_unlock(void) { if (--locked) abort(); }
static void xg_fd_cdev_rele(struct xg_fd_cdev *c) { if (--c->xc_refs == 0) freed++; }
static void absolutetime_to_nanoseconds(uint64_t a, unsigned long long *n) { *n = a; }
#define DEVFS_CLONE_ALLOC 1
#define DEVFS_CLONE_FREE 0
static int xg_fd_minor(dev_t d) { return (int)((uint32_t)d & 0xffffff); }
#include "inst.inc"
static int
#include "clone.inc"
static int bad; static void ck(int ok, const char *what) { printf("%s %s\n", ok ? "ok  " : "FAIL", what); bad += !ok; }
static dev_t dv(int m) { return (dev_t)(24u << 24 | (uint32_t)m); }
static int dead(int m) { return m != -1 && XG_FD_MINOR_INST(m) >= XG_FD_NINST; }
int main(void) {
	struct xg_fd_cdev dri = { 1, 0 }; int i, m, neg = 0, badslot = 0, over = 0; static int opened[XG_FD_NINST];
	xg_fd_slots[7] = &dri;
	/* a burst: 60000 lookups in one tick, as a program that retries in a loop makes them */
	for (i = 0; i < 60000; i++) { m = xg_fd_clone(dv(7), DEVFS_CLONE_ALLOC); if (m == -1) { neg++; continue; } if ((m & (XG_FD_NCDEV - 1)) != 7) badslot++; if (dead(m)) over++; }
	ck(neg == 0, "burst: never -1"); ck(badslot == 0, "burst: the node stays readable in the minor"); ck(over == 0, "burst: every lookup gets an instance");
	/* what the last lookup reserved is still there for its open */
	m = xg_fd_clone(dv(7), DEVFS_CLONE_ALLOC); ck(m != -1 && xg_fd_insts[XG_FD_MINOR_INST(m) % XG_FD_NINST].xi_state == XI_LOOKUP, "the newest lookup can be opened");
	/* older than 5 s goes first, a fresh one is kept */
	ticks += 6 * hz; int fresh = xg_fd_clone(dv(7), DEVFS_CLONE_ALLOC), lost = 0;
	for (i = 0; i < 5000; i++) { ticks += i & 1; xg_fd_clone(dv(7), DEVFS_CLONE_ALLOC); if (fresh != -1 && xg_fd_insts[XG_FD_MINOR_INST(fresh)].xi_state != XI_LOOKUP) lost = 1; }
	ck(!lost, "a fresh lookup survives while there are old ones");
	/* open instances are never taken: all of them open, then a lookup */
	for (i = 0; i < XG_FD_NINST; i++) { if (xg_fd_insts[i].xi_state == XI_FREE) { xg_fd_insts[i].xi_cdev = &dri; dri.xc_refs++; } xg_fd_insts[i].xi_state = XI_OPEN; opened[i] = xg_fd_insts[i].xi_orphans; }
	xg_fd_nlookup = 0; int refs = dri.xc_refs;
	for (i = 0, neg = 0, over = 0; i < 1000; i++) { ticks += hz; m = xg_fd_clone(dv(7), DEVFS_CLONE_ALLOC); neg += m == -1; over += dead(m); if (m != -1) xg_fd_clone(dv(m), DEVFS_CLONE_FREE); }
	int still = 1; for (i = 0; i < XG_FD_NINST; i++) still &= xg_fd_insts[i].xi_state == XI_OPEN && (int)xg_fd_insts[i].xi_orphans == opened[i];
	ck(neg == 0 && over == 1000, "all instances open: a minor whose open fails, never -1"); ck(still && dri.xc_refs == refs, "all instances open: none is taken, no reference moves");
	/* a closed one can be used again */
	xg_fd_insts[4711].xi_state = XI_FREE; xg_fd_insts[4711].xi_orphans = 0; m = xg_fd_clone(dv(7), DEVFS_CLONE_ALLOC); ck(m != -1 && XG_FD_MINOR_INST(m) == 4711, "after a close the instance is used again");
	xg_fd_clone(dv(m), DEVFS_CLONE_FREE); ck(xg_fd_insts[4711].xi_state == XI_FREE, "an unused lookup is given back");
	/* a recycled lookup: devfs's late FREE must not take it from its new owner */
	m = xg_fd_clone(dv(7), DEVFS_CLONE_ALLOC); ticks += 6 * hz; int m2 = xg_fd_clone(dv(7), DEVFS_CLONE_ALLOC); xg_fd_clone(dv(m), DEVFS_CLONE_FREE);
	ck(m2 == m && xg_fd_insts[4711].xi_state == XI_LOOKUP, "a late FREE leaves the new owner alone");
	/* nodes that are going or gone, and a minor that is already an instance */
	dri.xc_gone = 1; ck(dead(xg_fd_clone(dv(7), DEVFS_CLONE_ALLOC)), "node being removed: never -1"); ck(dead(xg_fd_clone(dv(8), DEVFS_CLONE_ALLOC)), "empty slot: never -1");
	m = xg_fd_clone(dv(XG_FD_INST_MINOR(5, 7)), DEVFS_CLONE_ALLOC); ck(dead(m) && (m & (XG_FD_NCDEV - 1)) == 7, "instance minor: never -1"); ck(freed == 0, "no reference was lost");
	char b[256]; xg_fd_diag(b, sizeof b); printf("%s\n", b); printf("%s\n", bad ? "NOT OK" : "ALL OK"); return bad != 0;
}
C
clang -std=gnu11 -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -Wall -Wno-unused-function -I"$T/shim/include" -I"$W" "$W/t.c" -o "$W/t" && "$W/t"

#!/bin/bash
# An ioctl by number (sandboxed apps) holds no descriptor of its node. Another thread closes the process's last node while
# it runs: what the call still makes must go when it ends, and nothing may be used after it is freed.
#   bash tools/test_xg_fd_call.sh [source tree]   (default: this one; 0.0.65 must fail)
# The functions are cut out of xg_fd.c and xg_fd.cpp. Case as in rodgod-rr/XeGfx-intel-drivers e164e41e (t_fd_table.c).
set -euo pipefail
T="$(cd "${1:-$(dirname "$0")/..}" && pwd)"; W="$(mktemp -d)"; [ -n "${KEEP:-}" ] || trap 'rm -rf "$W"' EXIT
cut() { awk -v a="$2" -v b="$3" 'index($0,a)==1{p=1} p&&index($0,b)==1{exit} p{if(h)print l; l=$0; h=1}' "$1"; }	# without the line before b
cut "$T/shim/src/fbsd/xg_fd.c" 'struct xg_fd_tbl {' 'finstall(' > "$W/tbl.inc"
cut "$T/shim/src/fbsd/xg_fd.c" 'enum { XI_FREE' 'xg_fd_dev_rw(' > "$W/inst.inc"
for f in xg_fd_minor xg_fd_makedev xg_fd_inst_of xg_fd_remote_ioctl; do grep -B1 "^$f(" "$T/shim/src/xnu/xg_fd.cpp"; sed -n "/^$f(/,/^}/p" "$T/shim/src/xnu/xg_fd.cpp" | sed 1d; done > "$W/remote.inc"
cat > "$W/k.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <errno.h>
#include <sys/types.h>
#include <sys/ioccom.h>
#include <sys/filio.h>
#include <mach/mach_time.h>
#include "xg_fd.h"
#include <sys/queue.h>
#define mtx_assert(m, w) ((void)0)
#define atomic_load_int(p) (*(p))
#define atomic_set_int(p, v) (*(p) |= (v))
#define atomic_clear_int(p, v) (*(p) &= ~(v))
#define malloc(n, t, f) calloc(1, (n))
#define free(p, t) (free)(p)
#define FNONBLOCK 4
#define FMASK 7
#define DTYPE_VNODE 1
#define XG_FD_MAXFILES 1024
#ifndef S_IFCHR
#define S_IFCHR 0020000
#endif
struct ucred; struct thread { struct ucred *td_ucred; }; static struct thread td0; static struct thread *curthread = &td0;
struct fileops { int unused; }; struct fileops linuxfileops, xg_fd_badfileops, xg_fd_devfileops;
struct vnode { int unused; };
struct file { int f_count; u_int f_flag; void *f_data; struct fileops *f_ops; void *f_vnode; };
struct cdev; struct cdevsw { int (*d_fdopen)(struct cdev *, int, struct thread *, struct file *); int (*d_open)(struct cdev *, int, int, struct thread *); };
struct cdev { struct cdevsw *si_devsw; };
struct xg_fd_cdev { struct cdev xc_cdev; struct vnode xc_vnode; u_int xc_refs, xc_busy; bool xc_gone; };
static struct xg_fd_cdev *xg_fd_slots[XG_FD_NCDEV]; static int ticks = 100000, hz = 1000, locked, files; int badlock; static u_int xg_fd_lock_peak;
static void *volatile xg_fd_lock_owner; static const char *volatile xg_fd_lock_where; static volatile uint64_t xg_fd_lock_since;
static void xg_fd_lock(void) { badlock += locked++ != 0; } static void xg_fd_unlock(void) { badlock += --locked != 0; }
static void xg_fd_cdev_rele(struct xg_fd_cdev *c) { --c->xc_refs; }
static void absolutetime_to_nanoseconds(uint64_t a, unsigned long long *n) { *n = a; }
static bool fhold(struct file *fp) { fp->f_count++; return true; }
static int fdrop(struct file *fp, struct thread *td) { (void)td; if (--fp->f_count == 0) { files--; free(fp, 0); } return 0; }
static int _falloc_noinstall(struct thread *td, struct file **fpp, u_int n) { (void)td; *fpp = calloc(1, sizeof(**fpp)); (*fpp)->f_count = (int)n; (*fpp)->f_ops = &xg_fd_badfileops; files++; return 0; }
static void finit(struct file *fp, u_int fl, int t, void *d, struct fileops *ops) { fp->f_flag = fl; (void)t; fp->f_data = d; fp->f_ops = ops; }
int t_pid = 100; int xg_fd_xnu_pid(void) { return t_pid; }
static int fo_ioctl(struct file *, unsigned long, void *, struct ucred *, struct thread *);
#include "tbl.inc"
#include "inst.inc"
/* what other threads do while the ioctl of the file runs, before and after it makes a descriptor */
void (*t_during)(int step); int t_makes, t_fd;
static int fo_ioctl(struct file *fp, unsigned long cmd, void *data, struct ucred *c, struct thread *td) {
	(void)cmd; (void)c; if (t_during) t_during(0);
	if (t_makes) { struct file *n; int e; _falloc_noinstall(td, &n, 1); if ((e = xg_fd_tbl_install(n, &t_fd)) != 0) return e; }
	if (t_during) t_during(1);
	fp->f_flag += 0; ++*(int *)data; return 0; }
static struct cdevsw csw; static struct xg_fd_cdev dri = { .xc_cdev = { &csw }, .xc_refs = 1 };
int t_open(void) { xg_fd_slots[7] = &dri; int i = xg_fd_inst_alloc(7); return xg_fd_dev_open(i, 3) ? -1 : i; }
int t_tables(void) { struct xg_fd_tbl *t; int n = 0; LIST_FOREACH(t, &xg_fd_tbls, ft_link) n++; return n; }
int t_files(void) { return files; } int t_refs(void) { return (int)dri.xc_refs; }
int t_has(int fd) { return xg_fd_tbl_get(fd) != NULL; }
C
cat > "$W/t.cpp" <<'C'
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <sys/types.h>
#include <sys/ioccom.h>
#include "xg_fd.h"
extern "C" { extern int t_pid, badlock, t_makes, t_fd; extern void (*t_during)(int); int t_open(void), t_tables(void), t_files(void), t_refs(void), t_has(int); }
static int proc_selfpid(void) { return t_pid; }
typedef uint64_t user_addr_t; static int copyfail; static void (*t_copy)(void);
static int copyin(user_addr_t u, void *d, size_t n) { if (t_copy) t_copy(); if (copyfail) return EFAULT; memcpy(d, (void *)u, n); return 0; }
static int copyout(const void *s, user_addr_t u, size_t n) { memcpy((void *)u, s, n); return 0; }
static int nomem; static void *IOMalloc(size_t n) { return nomem ? nullptr : malloc(n); } static void IOFree(void *p, size_t) { free(p); }
struct xg_fd_wait_save { int unused; }; static void xg_fd_rebase_wait(unsigned long, char *, xg_fd_wait_save *) { } static void xg_fd_restore_wait(const xg_fd_wait_save *) { }
static int xg_fd_ioctl_note(int, unsigned long, int e) { return e; } static int xg_fd_ioctl_errno(int e) { return e; }
struct xg_fd_td_guard { xg_fd_td_guard() { } ~xg_fd_td_guard() { } };
#include "remote.inc"
static int bad; static void ck(int ok, const char *w) { printf("%s %s\n", ok ? "ok  " : "FAIL", w); bad += !ok; }
static int node, node2, at; static void close_at(int s) { if (s == at) { xg_fd_dev_close(node); } }
static void reopen_at(int s) { if (s == at) { xg_fd_dev_close(node); node2 = t_open(); } }
static void open_then_close(int s) { if (s == 0) node2 = t_open(); else xg_fd_dev_close(node); }
static int inner; static void second_call(int s) { if (s == 0 && !inner) { int a[4] = { 1 }; inner = 1; if (xg_fd_remote_ioctl(XG_FD_INST_MINOR(node, 7), _IOWR('d', 1, int[4]), (uintptr_t)a)) bad++; xg_fd_dev_close(node); } }
static void close_in_copy(void) { xg_fd_dev_close(node); }
static int call(size_t big = 0) { static int a[256]; a[0] = 41; unsigned long c = big ? _IOWR('d', 2, int[256]) : _IOWR('d', 1, int[4]); int e = xg_fd_remote_ioctl(XG_FD_INST_MINOR(node, 7), c, (uintptr_t)a); return e ? -e : a[0]; }
static int clean(void) { return t_tables() == 0 && t_files() == 0 && t_refs() == 1; }
int main(void) {
	node = t_open(); ck(node >= 0 && t_tables() == 1 && t_files() == 1, "a node is open");
	t_makes = 1; ck(call() == 42 && t_has(t_fd) && t_files() == 2, "a call makes a descriptor, the node stays open: it is there afterwards");
	xg_fd_dev_close(node); ck(clean(), "the last close takes table, descriptor and node");
	for (at = 0; at < 2; at++) { node = t_open(); t_during = close_at; int r = call(); t_during = nullptr;
		ck(r == 42 && clean(), at ? "closed after the call made its descriptor: nothing is left" : "closed before the call made its descriptor: nothing is left"); }
	for (at = 0; at < 2; at++) { node = t_open(); t_during = reopen_at; int r = call(); t_during = nullptr;
		int had = t_has(t_fd) && t_tables() == 1; xg_fd_dev_close(node2); ck(r == 42 && had && clean(), at ? "closed and opened again later in the call" : "closed and opened again early in the call: the descriptor lives as long as the new node"); }
	node = t_open(); t_during = open_then_close; int r = call(); t_during = nullptr; int had = t_has(t_fd); xg_fd_dev_close(node2); ck(r == 42 && had && clean(), "a second node opened, the first closed during the call");
	node = t_open(); t_during = second_call; r = call(); t_during = nullptr; ck(r == 42 && inner && clean(), "two calls at once, the node closed under both");
	node = t_open(); t_copy = close_in_copy; r = call(); ck(r == 42 && clean(), "closed during the copyin"); node = t_open(); copyfail = 1; r = call(); ck(r == -EFAULT && clean(), "closed during a copyin that fails"); copyfail = 0; t_copy = nullptr;
	node = t_open(); nomem = 1; r = call(1); nomem = 0; ck(r == -ENOMEM && t_tables() == 1 && t_files() == 1, "no memory for the argument: the node keeps its table"); xg_fd_dev_close(node); ck(clean(), "and the close takes it");
	node = t_open(); t_pid = 200; ck(call() == -EBADF, "another process is refused"); t_pid = 100; xg_fd_dev_close(node); ck(clean() && badlock == 0, "nothing is left, the lock was always balanced");
	printf("%s\n", bad ? "NOT OK" : "ALL OK"); return bad != 0;
}
C
S="-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -I$T/shim/include -I$W"
clang -std=gnu11 $S -Wno-everything -c "$W/k.c" -o "$W/k.o" && clang++ -std=c++17 $S -Wall -Wno-unused-function -c "$W/t.cpp" -o "$W/t.o" && clang++ $S "$W/k.o" "$W/t.o" -o "$W/t" && perl -e 'alarm 20; exec @ARGV' "$W/t"

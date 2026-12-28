#!/bin/bash
# No memory for the tree node of a new page: who may wait does so without the object's lock and then gets the page.
#   bash tools/test_xg_page_wait.sh [source tree]   (default: this one; 0.0.66 and older must fail)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "${1:-$HERE/..}" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
for f in xg_vm_alloc_wait xg_vm_alloc_obj xg_vm_grab_pflags vm_page_grab_iter; do
  awk -v f="$f" 'index($0, f "(") == 1 && !p {print prev; p=1} p{print} p&&/^}/{exit} {prev=$0}' "$ROOT/shim/src/fbsd/xg_vm.c" >> "$T/real.c"; done
/usr/bin/grep -q '^vm_page_grab_iter' "$T/real.c"
cat > "$T/t.c" <<'C'
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
typedef unsigned u_int; typedef unsigned long u_long, vm_pindex_t, vm_paddr_t;
enum { VM_ALLOC_NOWAIT = 1, VM_ALLOC_WAITOK = 2, VM_ALLOC_WAITFAIL = 4, VM_ALLOC_NOBUSY = 8, VM_ALLOC_IGN_SBUSY = 16, VM_ALLOC_WIRED = 32, VM_ALLOC_ZERO = 64, VM_ALLOC_SBUSY = 128, VM_ALLOC_NOCREAT = 256, VM_ALLOC_NOFREE = 512, PG_ZERO = 1 };
enum { VPB_UNBUSIED = 1, VPB_CURTHREAD_EXCLUSIVE = 2 };
#define VPB_SHARERS_WORD(n) (4u * (n) + 1)
#define PAGE_SIZE 4096ul
typedef struct vm_page { int flags, ref_count; u_int busy_lock; } *vm_page_t;
typedef struct vm_object { vm_page_t at[4]; int memattr; } *vm_object_t;
struct pctrie_iter { vm_object_t o; int resets; };
static int locked = 1, waits, tries, back, freed, bad; static long xg_vm_npages, xg_vm_mag_cnt;
static void die(const char *w) { printf("FAIL %s\nNOT OK\n", w); exit(1); }
static void ck(int ok, const char *w) { printf("%s %s\n", ok ? "ok  " : "FAIL", w); bad += !ok; }
#define atomic_load_acq_long(p) (*(p))
#define atomic_load_acq_int(p) (*(p))
#define xg_vm_max_obj_pages() 1000
#define xg_vm_mag_drain() ((void)0)
#define VM_OBJECT_ASSERT_WLOCKED(o) ((void)(o))
#define VM_OBJECT_WLOCK(o) ((void)(o), locked++)
#define VM_OBJECT_WUNLOCK(o) ((void)(o), locked--)
static void vm_wait(vm_object_t o) { (void)o; if (locked) die("waits with the lock held"); waits++; }
#define pctrie_iter_reset(p) ((p)->resets++)
#define vm_radix_iter_lookup(p, i) ((p)->o->at[i])
#define xg_vm_trybusy(m, f) ((void)(m), 1)
#define xg_vm_grab_sleep(o, m, i, f) (0)
#define pmap_zero_page(m) ((void)(m))
#define xg_vm_sunbusy(m) ((void)(m))
#define vm_page_xunbusy(m) ((m)->busy_lock = VPB_UNBUSIED)
#define xg_vm_wire(m) ((m)->ref_count++)
#define vm_page_free(m) (free(m), freed++)
static vm_page_t vm_page_alloc_noobj_contig_domain(int d, int r, u_long n, u_long lo, u_long hi, u_long al, u_long bd, int ma) { (void)d; (void)r; (void)n; (void)lo; (void)hi; (void)al; (void)bd; (void)ma; vm_page_t m = calloc(1, sizeof *m); m->flags = PG_ZERO; return m; }
static int xg_vm_insert(vm_page_t m, vm_object_t o, vm_pindex_t i) { if (++tries > 1000) die("tries again for ever with the lock held"); if (waits < back) return 12; o->at[i] = m; return 0; }
#define vm_page_iter_insert(m, o, i, p) xg_vm_insert(m, o, i)
vm_page_t vm_page_grab_iter(vm_object_t, vm_pindex_t, int, struct pctrie_iter *);
#include "real.c"
int main(void) {
	for (int f = 0; f < 3; f++) {
		struct vm_object o = { 0 }; struct pctrie_iter it = { &o, 0 }; waits = tries = freed = 0; back = 3;
		vm_page_t m = vm_page_grab_iter(&o, 1, f == 0 ? VM_ALLOC_WIRED : f == 1 ? VM_ALLOC_NOWAIT : VM_ALLOC_WAITFAIL, &it);
		if (f == 0) ck(m != NULL && waits == 3 && it.resets == 3 && m->ref_count == 1, "the page comes once there is memory again, after three waits");
		if (f == 1) ck(m == NULL && waits == 0, "who must not wait is told at once");
		if (f == 2) ck(m == NULL && waits == 1, "who wants one wait gets one");
		ck(locked == 1 && freed == tries - (m != NULL), "the lock is held again and no page is lost"); free(m);
	}
	printf("%s\n", bad ? "NOT OK" : "ALL OK"); return bad != 0;
}
C
xcrun clang -Wall -Wextra -fsanitize=address,undefined -I "$T" "$T/t.c" -o "$T/t"; "$T/t"

#!/bin/bash
# test_xg_vm_owner.sh [other xg_vm.c]: no kernel mapping may outlive the page it shows (see test_xg_vm_owner.c). SECS=<n> per load, default 4.
set -euo pipefail
cd "$(dirname "$0")/.."; SRC=${1:-shim/src/fbsd/xg_vm.c}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; S=${SECS:-4}
python3 -I - "$SRC" > "$T/vm_owner_real.inc" <<'P'
import re, sys
s = open(sys.argv[1], encoding='utf-8').read()
def fn(n):
    m = re.search(r'^(?:[a-zA-Z_][\w \t*]*\n)' + n + r'\([^;{]*\)\n\{.*?^\}\n', s, re.S | re.M)
    if not m: sys.exit(f'{sys.argv[1]}: no function {n}')
    return m.group(0)
def line(p):
    m = re.search(p, s, re.S | re.M)
    if not m: sys.exit(f'{sys.argv[1]}: nothing like {p}')
    return m.group(0) + '\n'
ren = ('xg_vm_run_destroy', 'xg_vm_phys_to_kva', 'pmap_qenter', 'xg_vm_vmap_pa', 'pmap_mapdev_attr')
print('#define __noinline __attribute__((noinline))')
for n in ren: print(f'#define {n} {n}_fixed')
print(line(r'^int xg_vm_strict;$') + line(r'^#define\tXG_VM_DEV_MAX.*?^static volatile u_int xg_vm_dev_lock;$') + fn('xg_vm_add_dev_range') + fn('xg_vm_add_stolen'))
print(line(r'^enum \{ XG_REF_PHYS.*?\};$') + line(r'^static const char \*const xg_vm_refuse_name.*?^\};$') + line(r'^static volatile u_long xg_vm_refused\[XG_REF_N\];$'))
for n in ('xg_vm_is_ram', 'xg_vm_refuse', 'xg_vm_note_unowned', 'xg_vm_owner', 'xg_vm_pmap_take', 'xg_vm_pmaps_release', 'xg_vm_mag_drain', 'xg_vm_run_unpin', 'xg_vm_pin_pages', 'xg_vm_run_destroy', 'pmap_mapdev_attr',
          'kva_alloc', 'kva_free', 'xg_vm_vmap_pa', 'xg_vm_vunmap', 'pmap_qremove', 'pmap_qenter', 'xg_vm_phys_to_kva'): print(fn(n))
P
F="-std=gnu11 -O1 -g -w -pthread -I$T tools/test_xg_vm_owner.c"
clang $F -o "$T/plain" & clang $F -fsanitize=address,undefined -fno-sanitize-recover=all -D__SANITIZE_ADDRESS__ -o "$T/asan" & clang $F -fsanitize=thread -o "$T/tsan" & wait %1 && wait %2 && wait %3
"$T/plain" cases > "$T/c.txt" || { cat "$T/c.txt"; exit 1; }
[ "$(grep -c '^SEQ .*old.*=[1-9][0-9]* fixed=0$' "$T/c.txt")" = 8 ] || { cat "$T/c.txt"; echo "FAIL: a sequence no longer shows the old fault"; exit 1; }
"$T/plain" load "$S" > "$T/p" & a=$!; "$T/asan" load "$S" > "$T/q" 2>&1 & b=$!; "$T/tsan" load "$S" > "$T/r" 2>&1 & c=$!
rc=0; wait $a || rc=1; wait $b || rc=1; wait $c || rc=1
for f in p q r; do grep -E '^LOAD|HANG|ERROR|WARNING: Thread' "$T/$f" | head -3 | cut -c1-170; done
[ $rc = 0 ] && echo "TEST_XG_VM_OWNER_PASSED: 8 sequences, load plain/ASan/TSan" || { echo FAIL; exit 1; }

#!/bin/bash
# test_xg_kernel_sysctl.sh [other tree]: a kext may only ask for a sysctl that has CTLFLAG_KERN. XNU answers EPERM to callers in the
# kernel for every other one (bsd/kern/kern_sysctl.c, sysctl_root). r115 asked for kern.memorystatus_vm_pressure_level, which has no
# such flag, so it never heard that the Mac was short of memory. The flags are those of the running system.
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 -I - "${1:-.}" <<'P'
import ctypes, pathlib, re, sys
libc = ctypes.CDLL(None, use_errno=True)
CTLFLAG_KERN = 0x01000000

def kind(name):
    """The kind word of a sysctl, None if this system has none of that name."""
    mib, n = (ctypes.c_int * 26)(0, 4), ctypes.c_size_t(24)
    if libc.sysctlnametomib(name.encode(), ctypes.byref(mib, 8), ctypes.byref(n)):
        return None
    out, size = (ctypes.c_uint * 256)(), ctypes.c_size_t(1024)
    return None if libc.sysctl(mib, 2 + n.value, out, ctypes.byref(size), None, ctypes.c_size_t(0)) else out[0]

def asked(text):
    """The names a source asks for, without its comments; a name that is not a literal comes back as it is written."""
    text = re.sub(r'//[^\n]*|/\*.*?\*/', lambda m: '\n' * m.group(0).count('\n'), text, flags=re.S)
    for m in re.finditer(r'\bsysctlbyname\s*\(\s*([^,]+?)\s*,', text):
        yield text.count('\n', 0, m.start()) + 1, m.group(1)

# the test itself: a name with the flag, the one without, and the three ways to write a call
if kind('hw.memsize') is None or not kind('hw.memsize') & CTLFLAG_KERN or kind('kern.memorystatus_vm_pressure_level') & CTLFLAG_KERN:
    sys.exit('FAIL: the flags of this system are not what the test expects')
if [n for _, n in asked('/* sysctlbyname("a", */ sysctlbyname("b", // sysctlbyname("c",\n sysctlbyname ( name,')] != ['"b"', 'name']:
    sys.exit('FAIL: the test misreads a source')

root, bad, seen = pathlib.Path(sys.argv[1]), 0, 0
for top in ('shim', 'kexts', 'xkpi', 'kext'):
    for path in sorted((root / top).rglob('*')):
        if path.suffix not in ('.c', '.cpp', '.h', '.hpp', '.inc') or 'tests' in path.parts or not path.is_file():
            continue
        for line, name in asked(path.read_text(encoding='utf-8', errors='replace')):
            seen += 1
            flags = kind(name[1:-1]) if name[0] == name[-1] == '"' else None
            if flags is None or not flags & CTLFLAG_KERN:
                bad += 1
                print(f'FAIL {path.relative_to(root)}:{line}: {name}', 'is not a name this test can check' if flags is None else 'has no CTLFLAG_KERN')
if bad or not seen:
    sys.exit(f'FAIL: {bad} of {seen} questions')
print(f'{seen} questions, all with CTLFLAG_KERN\nTEST_XG_KERNEL_SYSCTL_PASSED')
P

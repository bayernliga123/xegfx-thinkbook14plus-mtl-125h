"""make_air(cpp, level, workdir, extra_flags) -> (path of AIR-like .ll, None) or (None, why it could not come from Apple's compiler)"""
import re, subprocess

DL = '"e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"'
TRIPLE = '"air64_v28-apple-macosx26.7.0"'
KSIG = [('uchar', 1, 'a', 'read', 1), ('uint', 1, 'b', 'read', 4), ('uint', 2, 'o', 'read_write', 4), ('uint', 3, 'c', 'read', 4)]

def run(cmd, t=60):
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=t)
    if p.returncode: raise RuntimeError(p.stderr[-2000:])
    return p

def front(cpp, out, flags=()):
    run(['clang++', '-target', 'spir64', '-std=c++17', '-O2', '-Xclang', '-disable-llvm-passes', '-S', '-emit-llvm', '-Wno-everything', '-Werror=return-type', '-fno-exceptions', '-fno-rtti',
         '-fno-strict-aliasing', '-fno-jump-tables', '-ffp-contract=off', '-ffreestanding', '-Wno-c++11-narrowing', '-Xclang', '-cl-single-precision-constant', '-I/usr/include/csmith'] + list(flags) + [cpp, '-o', out])
    s = open(out).read()
    s = re.sub(r'^target datalayout = .*$', lambda m: 'target datalayout = ' + DL, s, flags=re.M)
    s = re.sub(r'^target triple = .*$', 'target triple = ' + TRIPLE, s, flags=re.M)
    s = re.sub(r' "(target-cpu|target-features|tune-cpu)"="[^"]*"', '', s)
    s = s.replace('dso_local ', '').replace('spir_func ', '').replace('spir_kernel ', '')
    s = copy_byval(s)
    # program constants live in the constant address space in AIR
    names = re.findall(r'^(@[\w.$]+) = (?:private |internal )?(?:unnamed_addr )?constant ', s, flags=re.M)
    for n in names:
        s = re.sub(r'^(' + re.escape(n) + r' = (?:private |internal )?(?:unnamed_addr )?)constant ', r'\1addrspace(2) constant ', s, flags=re.M)
    if names:
        def cpy(m):
            line = m.group(0)
            parts = line.split(', ', 2)
            if any(re.search(re.escape(n) + r'$', parts[1]) for n in names):
                parts[1] = parts[1].replace('ptr ', 'ptr addrspace(2) ', 1)
                line = ', '.join(parts).replace('@llvm.memcpy.p0.p0.i64', '@llvm.memcpy.p0.p2.i64')
            return line
        s = re.sub(r'^.*call void @llvm\.memcpy\.p0\.p0\.i64\(.*$', cpy, s, flags=re.M)
        if '@llvm.memcpy.p0.p2.i64' in s:
            s += '\ndeclare void @llvm.memcpy.p0.p2.i64(ptr, ptr addrspace(2), i64, i1 immarg)\n'
    # a program with other argument types says so in comment lines (gen.py, profile d); opt() makes the metadata from them
    s += ''.join('; ' + l[3:] for l in open(cpp) if l.startswith('// KSIG '))
    open(out, 'w').write(s)

def copy_byval(s):
    """spir64 passes structs as byval pointers; Metal's compiler passes their members, never byval. The caller makes the copy here."""
    if ' byval(' not in s: return s
    out, slots, at, n = [], [], None, 0
    for line in s.split('\n'):
        if line.startswith('define '): at, slots = len(out), []
        elif line == '}' and slots: out[at] += '\n' + '\n'.join(slots)
        elif ' byval(' in line and 'call ' in line:
            def one(m):
                nonlocal n
                n += 1; v = '%%byval.%d' % n
                slots.append('  %s = alloca %s, align %s' % (v, m.group(1), m.group(2)))
                out.append('  call void @llvm.memcpy.p0.p0.i64(ptr align %s %s, ptr align %s %s, i64 ptrtoint (ptr getelementptr (%s, ptr null, i32 1) to i64), i1 false)' % (m.group(2), v, m.group(2), m.group(3), m.group(1)))
                return 'align %s %s' % (m.group(2), v)
            line = re.sub(r'byval\(([^()]*)\) align (\d+) (%[-\w.$"]+)', one, line)
        out.append(line)
    s = re.sub(r' byval\([^()]*\)', '', '\n'.join(out))
    if 'declare void @llvm.memcpy.p0.p0.i64' not in s: s += '\ndeclare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)\n'
    return s

def opt(src, out, level):
    ll = open(src).read().replace('target triple = ' + TRIPLE, 'target triple = "unknown-unknown-unknown"')
    open(src, 'w').write(ll)
    run(['opt-18', '-passes=default<%s>' % level, '-vectorize-loops=false', '-vectorize-slp=false', '-S', src, '-o', out])
    s = open(out).read().replace('target triple = "unknown-unknown-unknown"', 'target triple = ' + TRIPLE)
    bad = re.search(r'llvm\.vector\.reduce|llvm\.experimental\.vector|llvm\.masked|atomic|llvm\.memset_pattern|llvm\.x86', s)
    if bad: return 'unfair:' + bad.group(0)
    if re.search(r'^@[^=]+= (?![^\n]*addrspace\([23]\))[^\n]*\b(global|constant)\b', s, flags=re.M): return 'unfair:global'
    # a shrunk case may lose the address spaces of its buffers: no Metal compiler writes that
    k = re.search(r'^define [^\n]*@k\(([^\n]*)\)', s, flags=re.M)
    if k and k[1].count('ptr ') != k[1].count('addrspace('): return 'unfair:address space'
    md = ['', '!air.kernel = !{!900}', '!air.version = !{!901}', '!air.language_version = !{!902}', '!900 = !{ptr @k, !903, !904}', '!901 = !{i32 2, i32 8, i32 0}',
          '!902 = !{!"Metal", i32 4, i32 0, i32 0}', '!903 = !{}', '!904 = !{!905, !906, !907, !908}']
    own = {int(m[1]): (m[5], int(m[2]), int(m[3]), int(m[4]), m[6]) for m in re.finditer(r'^; KSIG (\d) (\d) (\d+) (\d+) (\w+) (\w+)$', ll, flags=re.M)}
    for i, (ty, asp, name, access, al) in enumerate(KSIG):
        ty, space, size, al, access = own.get(i, (ty, 2 if name == 'c' else 1, al, al, access))
        md.append('!%d = !{i32 %d, !"air.buffer", %s!"air.location_index", i32 %d, i32 1, !"air.%s", !"air.address_space", i32 %d, !"air.arg_type_size", i32 %d, !"air.arg_type_align_size", i32 %d, !"air.arg_type_name", !"%s", !"air.arg_name", !"%s"}'
                  % (905 + i, i, '!"air.buffer_size", i32 4, ' if name == 'c' else '', i, access, space, size, al, ty, name))
    # renumber the added nodes behind the module's own ones
    base = max([int(x) for x in re.findall(r'^!(\d+) =', s, flags=re.M)] + [0]) + 1
    text = re.sub(r'!(9\d\d)\b', lambda m: '!%d' % (base + int(m.group(1)) - 900), '\n'.join(md))
    open(out, 'w').write(s + text + '\n')
    return None

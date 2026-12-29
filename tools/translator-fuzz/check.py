#!/usr/bin/env python3
"""check(src, dir, variant, host) -> (class, message). CLI, for reducers: check.py <src.cpp> <level> <flags,> <class> <key>: exit 0 when the same happens."""
import json, os, re, select, subprocess, sys, hashlib
F = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, F)
import air

# Metal has no double: a literal without a suffix is a float
NATFLAGS = ['-std=c++17', '-DNATIVE', '-fno-strict-aliasing', '-ffp-contract=off', '-mavx2', '-mf16c', '-Wno-everything', '-Werror=return-type', '-Wno-c++11-narrowing', '-Xclang', '-cl-single-precision-constant', '-I/usr/include/csmith']
SAN = ['-O0', '-fsanitize=undefined,address,float-cast-overflow', '-fno-sanitize-recover=all']
MSAN = ['-O0', '-fsanitize=memory', '-fno-sanitize-recover=all']

def sh(cmd, t, env=None):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=t, env=env, errors='replace')
    except subprocess.TimeoutExpired:
        return None

def native(src, d, flags, main, tag, t):
    r = sh(['clang++'] + NATFLAGS + flags + [src, F + '/' + main, '-o', d + '/' + tag], 90)
    if r is None or r.returncode: return None, 'compile ' + (r.stderr[-300:] if r else 'timeout')
    r = sh([d + '/' + tag], t)
    if r is None: return None, 'slow'
    if r.returncode: return None, 'trap ' + r.stderr[-300:]
    return [int(x) for x in r.stdout.split()], None

def reference(src, d, strict=False):
    a, w = native(src, d, SAN, 'main_san.o', 'san', 5)
    if a is None: return None, w
    b, w = native(src, d, ['-O2'], 'main.o', 'opt', 3)
    if b is None: return None, w
    if a != b: return None, 'differ %s / %s' % (a, b)
    if strict:
        c, w = native(src, d, MSAN, 'main_msan.o', 'msan', 5)
        if c != a: return None, 'msan ' + str(w)
    return a, None

class Host:
    p = None
    def ask(s, line, t=float(os.environ.get('HANG_T', 40))):
        if s.p is None or s.p.poll() is not None:
            s.p = subprocess.Popen([F + '/vkhost'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, bufsize=1,
                                   env=dict(os.environ, LP_NUM_THREADS='0', MESA_SHADER_CACHE_DISABLE='true'))
        try:
            s.p.stdin.write(line + '\n'); s.p.stdin.flush()
            if not select.select([s.p.stdout], [], [], t)[0]:
                # LLVM can need minutes for the registers of a large module: that is no endless loop in the shader
                busy = subprocess.run("T=$(ps -eLo pid,tid,pcpu | awk '$1 == %d' | sort -k3 -nr | awk 'NR == 1 {print $2}'); gdb -p $T -batch -ex 'bt 40'" % s.p.pid,
                                      shell=True, capture_output=True, text=True).stdout
                s.kill(); return 'COMPILE' if 'llvm::' in busy else 'HANG'
            out = s.p.stdout.readline()
        except (BrokenPipeError, OSError):
            out = ''
        if not out:
            rc = s.p.wait(); s.p = None
            return 'CRASH %s' % rc
        return out.strip()
    def kill(s):
        if s.p: s.p.kill(); s.p.wait(); s.p = None

def norm(msg):
    msg = re.split(r'; (?:with|raw|no local)\b', msg)[0]
    msg = re.sub(r'%[-\w.$"]+', '%N', msg)
    msg = re.sub(r'(?<![\w.])\d+', 'N', msg)
    return msg[:260]

def device(src, d, level, flags, host, expect):
    """AIR, translate, validate, run. -> (class, message)"""
    try:
        air.front(src, d + '/front.ll', flags)
        why = air.opt(d + '/front.ll', d + '/air.ll', level)
    except (RuntimeError, subprocess.TimeoutExpired) as e:
        return 'airfail', str(e)[-300:]
    if why: return 'unfair', why
    for f in ('s.spv', 's.json'):
        if os.path.exists(d + '/' + f): os.unlink(d + '/' + f)
    r = sh([os.environ.get('M2V', F + '/metal2vulkan'), d + '/air.ll', d + '/s.spv', '--stage', 'kernel', '--emit-meta', d + '/s.json'], 10, dict(os.environ, TMPDIR=d + '/tmp'))
    if r is None: return 'slow', 'translator over 10 s'
    if r.returncode:
        line = next((l for l in r.stderr.splitlines() if l.startswith('metal2vulkan: ') and 'repro' not in l and 'FALLBACK' not in l), '')
        if r.returncode != 2 or 'panicked' in r.stderr:
            p = re.search(r"panicked at [^\n]*\n[^\n]*", r.stderr)
            return 'tcrash', norm(p.group(0).replace('\n', ' ') if p else 'rc %d %s' % (r.returncode, r.stderr[-200:]))
        msg = line[len('metal2vulkan: '):]
        return ('valerr' if 'spirv-val' in msg or 'validation' in msg.lower() else 'refused'), msg
    r = sh(['spirv-val', '--target-env', 'vulkan1.3', '--scalar-block-layout', '--workgroup-scalar-block-layout', d + '/s.spv'], 30)
    if r is None or r.returncode: return 'valerr', (r.stderr if r else 'timeout')[:400]
    j = json.load(open(d + '/s.json'))
    tab, binds = -1, []
    for b in j['bindings']:
        if b['descriptor'] is None: continue
        if b['kind'] == 'Buffer': binds.append((b['descriptor']['binding'], b['metal_index']))
        elif b['kind'] == 'BufferAddressTable': tab = b['descriptor']['binding']
        else: return 'hostskip', 'binding kind ' + b['kind']
    kd = j.get('kernel_dispatch')
    push = -1
    if isinstance(kd, dict):
        v = next(iter(kd.values()))
        if isinstance(v, dict): push = v.get('offset', -1)
    out = host.ask('%s/s.spv %d %d %d %s' % (d, tab, push, len(binds), ' '.join('%d %d' % x for x in binds)))
    if out.startswith('CRASH'): return 'lvpcrash', out
    if out == 'HANG': return 'lvphang', out
    if out == 'COMPILE': return 'lvpslow', 'lavapipe still compiles'
    if out.startswith('E '): return 'hosterr', out
    got = [int(x) for x in out.split()[1:]]
    if got != expect:
        # the same module, instruction by instruction on the CPU: when that is right, the driver here (Mesa 25.2) is at fault and not the translator
        r = sh([sys.executable, F + '/spvcpu.py', d + '/s.spv'], 120)
        if r and re.findall(r'\d+', r.stdout) == [str(x) for x in expect]: return 'lvpwrong', ''
    if got != expect: return 'wrong', 'expected %s\ngot      %s' % (expect, got)
    return 'ok', ''

if __name__ == '__main__':
    src, level, flags, cls, key = sys.argv[1:6]
    d = os.getcwd() + '/_chk'; os.makedirs(d + '/tmp', exist_ok=True)
    expect, why = reference(src, d, strict=True)
    if expect is None: sys.exit(1)
    host = Host()
    c, m = device(src, d, level, [x for x in flags.split(',') if x], host, expect)
    host.kill()
    if c != cls: sys.exit(1)
    if c != 'wrong' and hashlib.md5(norm(m).encode()).hexdigest()[:10] != key: sys.exit(1)
    sys.exit(0)

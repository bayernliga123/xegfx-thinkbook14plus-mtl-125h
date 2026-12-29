#!/usr/bin/env python3
"""reduce.py <rev>: shrinks the finds with cvise, wrong results first, one case per message. Results in red/<rev>/<class>-<key>/."""
import glob, hashlib, json, multiprocessing, os, shutil, subprocess, sys, time
F = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, F)
import check

def key_of(cls, msg):
    return hashlib.md5(check.norm(msg).encode()).hexdigest()[:10]

_host = None
def test(job):
    """does this text still show the find? cheap tests first: native -O2, the device, only then the sanitizers"""
    global _host
    text, level, flags, cls, key, work = job
    d = '%s/%d' % (work, os.getpid()); os.makedirs(d + '/tmp', exist_ok=True)
    src = d + '/src.cpp'; open(src, 'w').write(text)
    e, _ = check.native(src, d, ['-O2'], 'main.o', 'opt', 3)
    if e is None: return False
    if _host is None: _host = check.Host()
    c, m = check.device(src, d, level, flags, _host, e)
    if c != cls or (c != 'wrong' and key_of(c, m) != key): return False
    return check.reference(src, d, strict=True)[0] == e

def units(lines):
    """deletable line ranges, largest first: brace-balanced blocks, their two border lines, single lines"""
    stack, out = [], []
    for n, l in enumerate(lines):
        t = l.strip()
        if t.startswith('#') or t.startswith('typedef') or t.startswith('extern'): continue
        if t.startswith('}') and t.rstrip(';').endswith('{') and stack:      # } else {
            a = stack.pop(); out.append(('range', a + 1, n)); stack.append(n); continue
        d = t.count('{') - t.count('}')
        if d > 0: stack += [n] * d
        elif d < 0:
            for _ in range(-d):
                if stack:
                    a = stack.pop(); out.append(('range', a, n + 1)); out.append(('border', a, n))
        elif t: out.append(('range', n, n + 1))
    out.sort(key=lambda u: -(u[2] - u[1]) if u[0] == 'range' else -0.5)
    return out

def apply(lines, u):
    if u[0] == 'range': return lines[:u[1]] + lines[u[2]:]
    return lines[:u[1]] + lines[u[1] + 1:u[2]] + lines[u[2] + 1:]

def ddmin(pool, text, level, flags, cls, key, work, deadline):
    lines = text.split('\n')
    progress = True
    while progress and time.time() < deadline:
        progress = False
        todo = units(lines)
        i = 0
        while i < len(todo) and time.time() < deadline:
            batch = todo[i:i + 4]
            cands = [apply(lines, u) for u in batch]
            res = pool.map(test, [('\n'.join(c), level, flags, cls, key, work) for c in cands])
            hit = next((n for n, ok in enumerate(res) if ok), None)
            if hit is None: i += 4; continue
            lines = cands[hit]; progress = True
            todo = units(lines)
            i = min(i + hit, max(len(todo) - 1, 0))
    return '\n'.join(lines)

def reduce(rev, f, limit):
    i = json.load(open(f + '/info.json'))
    out = '%s/red/%s/%s-%s' % (F, rev, i['cls'], i['key'])
    os.makedirs(out, exist_ok=True)
    shutil.copy(f + '/src.cpp', out + '/src.cpp')
    shutil.copy(f + '/src.cpp', out + '/orig.cpp')
    t = out + '/t.sh'
    open(t, 'w').write('#!/bin/bash\nexec python3 %s/check.py src.cpp %s "%s" %s %s\n' % (F, i['level'], ','.join(i['flags']), i['cls'], key_of(i['cls'], i['msg'])))
    os.chmod(t, 0o755)
    t0 = time.time()
    work = out + '/_w'
    with multiprocessing.Pool(2) as pool:
        text = ddmin(pool, open(f + '/src.cpp').read(), i['level'], i['flags'], i['cls'], key_of(i['cls'], i['msg']), work, t0 + limit)
    shutil.rmtree(work, ignore_errors=True)
    subprocess.run(['pkill', '-f', F + '/vkhost.*reducer'], capture_output=True)
    open(out + '/src.cpp', 'w').write(text)
    i['lines'] = text.count('\n')
    if i['cls'] == 'wrong' and len(text) > 1500:
        subprocess.run(['timeout', '-s', 'KILL', '600', 'nice', '-n', '7', 'cvise', '--n', '2', '--timeout', '60', './t.sh', 'src.cpp'], cwd=out, capture_output=True)
    i['reduced_size'] = os.path.getsize(out + '/src.cpp'); i['seconds'] = int(time.time() - t0)
    # the reduced case's own output and AIR
    os.makedirs(out + '/_chk/tmp', exist_ok=True)
    e, why = check.reference(out + '/src.cpp', out + '/_chk', strict=True)
    if e is not None:
        h = check.Host()
        c, m = check.device(out + '/src.cpp', out + '/_chk', i['level'], i['flags'], h, e)
        h.kill()
        i['reduced_cls'], i['reduced_msg'] = c, m
        if os.path.exists(out + '/_chk/air.ll'): shutil.copy(out + '/_chk/air.ll', out + '/air.ll')
    else:
        i['reduced_cls'], i['reduced_msg'] = 'noref', why
    shutil.rmtree(out + '/_chk', ignore_errors=True)
    json.dump(i, open(out + '/info.json', 'w'))
    print(i['cls'], i['key'], i['size'], '->', i['reduced_size'], i['seconds'], 's', i['reduced_cls'], flush=True)

if __name__ == '__main__':
    rev = sys.argv[1]
    done = set()
    order = ['wrong', 'tcrash', 'valerr', 'lvpcrash', 'slow', 'refused']
    while True:
        todo = None
        for cls in order:
            fs = [f for f in glob.glob('%s/found/%s/%s/*' % (F, rev, cls)) if os.path.exists(f + '/info.json') and f not in done
                  and not os.path.exists('%s/red/%s/%s-%s/info.json' % (F, rev, cls, os.path.basename(f)))]
            n = len(glob.glob('%s/red/%s/%s-*' % (F, rev, cls)))
            # at most 60 reduced cases of each class, so that wrong results do not hide everything else
            if fs and n < 60:
                fs.sort(key=lambda f: os.path.getsize(f + '/src.cpp')); todo = fs[0]; break
        if not todo: time.sleep(60); continue
        done.add(todo)
        reduce(rev, todo, 1200 if '/wrong/' in todo else 600)

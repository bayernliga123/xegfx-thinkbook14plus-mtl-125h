#!/usr/bin/env python3
"""run.py <rev> <workers>: the fuzzer. Counts in res/<rev>/w<i>.json, finds in found/<rev>/<class>/<key>/.
Profiles by seed: d (memory layouts) one half, b and c one fifth each, a one tenth."""
import collections, hashlib, json, multiprocessing, os, random, shutil, subprocess, sys, time
F = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, F)
import check, gen, csm

def save(rev, cls, msg, seed, prof, kind, level, flags, src, d):
    key = '%s%d' % (prof, seed) if cls == 'wrong' else hashlib.md5(check.norm(msg).encode()).hexdigest()[:10]
    top = '%s/found/%s/%s' % (F, rev, cls)
    out = '%s/%s' % (top, key)
    size = os.path.getsize(src)
    os.makedirs(top, exist_ok=True)
    if cls == 'wrong' and len(os.listdir(top)) >= 400: return
    try: old = json.load(open(out + '/info.json'))
    except (OSError, ValueError): old = None
    if old and old['size'] <= size: return
    os.makedirs(out, exist_ok=True)
    shutil.copy(src, out + '/src.cpp')
    if os.path.exists(d + '/air.ll'): shutil.copy(d + '/air.ll', out + '/air.ll')
    json.dump(dict(cls=cls, key=key, msg=msg, seed=seed, prof=prof, kind=kind, level=level, flags=flags, size=size), open(out + '/info.json', 'w'))

def profile(seed):
    # drawn, not seed modulo something: a worker sees every n-th seed only
    return random.Random('profile%d' % seed).choice('dddddbbcca')

def worker(rev, i, n):
    os.nice(5)
    d = '%s/w/%d' % (F, i); os.makedirs(d + '/tmp', exist_ok=True)
    res = '%s/res/%s' % (F, rev); os.makedirs(res, exist_ok=True)
    try: st = json.load(open('%s/w%d.json' % (res, i)))
    except (OSError, ValueError): st = {'next': int(os.environ.get('SEED0', 0)) + i, 'c': {}}
    c = collections.Counter(st['c'])
    host = check.Host()
    seed = st['next']
    while not os.path.exists(F + '/stop'):
        rng = random.Random(seed ^ 0x5eed)
        prof = profile(seed)
        kind = 'csmith' if rng.random() < .15 and prof != 'd' else 'gen'     # csmith has no profile d
        small = rng.random() < .35
        src = d + '/src.cpp'
        for f in ('air.ll',):
            if os.path.exists(d + '/' + f): os.unlink(d + '/' + f)
        try:
            text = csm.csmith(seed, prof) if kind == 'csmith' else gen.Gen(seed, prof, small).program()
        except subprocess.TimeoutExpired:
            text = None
        except Exception as e:
            text = None; c['genbug'] += 1
            open(res + '/genbug.txt', 'a').write('%s %d %r\n' % (prof, seed, e))
        key = '%s %s ' % (prof, kind)
        if text is None:
            c[key + 'nosource'] += 1
        else:
            open(src, 'w').write(text)
            expect, why = check.reference(src, d)
            if expect is None:
                c[key + 'noref ' + why.split()[0]] += 1
                if why.startswith(('differ', 'trap', 'compile')) and kind == 'gen': save(rev, 'genfault', why.split('\n')[0][:200], seed, prof, kind, '', [], src, d)
            else:
                c[key + 'programs'] += 1
                # d at O0 too: pointers then live in variables, which takes the translator through its addresses instead of its typed buffers
                levels = [rng.choice(['O2'] * 6 + ['O1', 'Os', 'O3'] + ['O0'] * 2 * (prof == 'd'))]
                if rng.random() < .3: levels.append(rng.choice([x for x in ('O1', 'Os', 'O2', 'O3') if x != levels[0]]))
                for v, level in enumerate(levels):
                    flags = []
                    if rng.random() < .3: flags.append('-fno-builtin')
                    if prof == 'c' and rng.random() < .5: flags += ['-ffast-math'] + ['-fsigned-zeros'] * (kind == 'csmith')   # csmith hashes the bits of a zero
                    cls, msg = check.device(src, d, level, flags, host, expect)
                    if v == 0: c[key + cls] += 1
                    else: c['extra ' + cls] += 1
                    if cls != 'ok':
                        if cls in ('refused', 'tcrash', 'valerr', 'slow', 'lvpcrash'): c['msg %s %s' % (cls, check.norm(msg))] += 1
                        save(rev, cls, msg, seed, prof, kind, level, flags, src, d)
        seed += n
        json.dump({'next': seed, 'c': c}, open('%s/w%d.tmp' % (res, i), 'w'))
        os.replace('%s/w%d.tmp' % (res, i), '%s/w%d.json' % (res, i))
        shutil.rmtree(d + '/tmp', ignore_errors=True); os.makedirs(d + '/tmp', exist_ok=True)
    host.kill()

if __name__ == '__main__':
    rev, n = sys.argv[1], int(sys.argv[2])
    os.chdir(F)
    ps = [multiprocessing.Process(target=worker, args=(rev, i, n)) for i in range(n)]
    for p in ps: p.start()
    for p in ps: p.join()

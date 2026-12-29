#!/usr/bin/env python3
"""gen.py <seed> <profile a|b|c|d> [small]: one UB-free random program that is valid C++ for the host and, with NATIVE unset, a Metal-like kernel."""
import random, re, sys

INTS = ['uchar', 'schar', 'ushort', 'short', 'uint', 'int', 'ulong', 'long']
W = {'uchar': 8, 'schar': 8, 'ushort': 16, 'short': 16, 'uint': 32, 'int': 32, 'ulong': 64, 'long': 64, 'bool': 8, 'float': 32, 'half': 16}
UNS = {'schar': 'uchar', 'short': 'ushort', 'int': 'uint', 'long': 'ulong'}
FL = ['float', 'half']
def signed(t): return t in UNS
def uns(t): return UNS.get(t, t)

class Ty:
    def __init__(s, k, name, **kw):
        s.k, s.name = k, name
        s.__dict__.update(kw)
    def __repr__(s): return s.name

def S(n): return Ty('s', n)
def V(e, n): return Ty('v', '%s%d' % (e, n), e=e, n=n)
def A(e, n): return Ty('a', '%s[%d]' % (e.name, n), e=e, n=n)

class Var:
    def __init__(s, name, ty, depth, ro=False):
        s.name, s.ty, s.depth, s.ro = name, ty, depth, ro

class Gen:
    def __init__(s, seed, prof, small=False):
        s.small = small
        if prof == 'd': s.seed = seed; return      # memory layouts: class Layout below
        r = s.r = random.Random(seed * 3 + 'abc'.index(prof))
        s.prof = prof
        s.floats = prof == 'c'
        s.ptrs = prof == 'b'
        ints = r.sample(INTS, r.randint(3, 8))
        if 'int' not in ints: ints.append('int')
        s.scal = ints + (['bool'] if r.random() < .5 else []) + (['float', 'half'] if s.floats else [])
        s.vecs = []
        if r.random() < .6:
            for _ in range(r.randint(1, 4)):
                e = r.choice([t for t in s.scal if t != 'bool'])
                v = V(e, r.choice([2, 3, 4, 4]))
                if v.name not in [x.name for x in s.vecs]: s.vecs.append(v)
        s.structs, s.funcs, s.members, s.scopes = [], [], [], []
        s.nid = 0
        s.cost = 0
        s.decls = []

    def nm(s, p):
        s.nid += 1
        return '%s%d' % (p, s.nid)

    # ---------- types
    def mktypes(s):
        r = s.r
        for _ in range(r.randint(0, 1 if s.small else 3)):
            isu = r.random() < .25
            name = s.nm('U' if isu else 'S')
            fields = []
            if isu:
                big = r.choice([('ulong', 1), ('uint', 2), ('uchar', 8), ('ushort', 4), ('uint', 4), ('uchar', 16)])
                size = W[big[0]] // 8 * big[1]
                fields.append(('w', A(S(big[0]), big[1]) if big[1] > 1 else S(big[0])))
                for i in range(r.randint(1, 4)):
                    opts = [S(t) for t in s.scal if t not in ('bool',) + tuple(FL) and W[t] // 8 <= size]
                    opts += [A(S(t), n) for t in s.scal if t not in ('bool',) + tuple(FL) for n in (2, 4, 8) if W[t] // 8 * n <= size]
                    opts += [v for v in s.vecs if v.n != 3 and v.e not in FL and W[v.e] // 8 * v.n <= size]
                    if opts: fields.append(('m%d' % i, r.choice(opts)))
            else:
                for i in range(r.randint(1, 6)):
                    k = r.random()
                    if k < .45: t = S(r.choice(s.scal))
                    elif k < .55 and s.vecs: t = r.choice(s.vecs)
                    elif k < .7: t = A(S(r.choice(s.scal)), r.choice([2, 4, 8]))
                    elif k < .82 and s.structs: t = r.choice(s.structs)
                    elif k < .86 and s.structs: t = A(r.choice(s.structs), 2)
                    elif k < .92 and s.vecs: t = A(r.choice(s.vecs), 2)
                    else:
                        b = r.choice(['uint', 'int', 'uint', 'ushort', 'uchar', 'ulong', 'long', 'short'])
                        t = Ty('b', b, bits=r.randint(2 if signed(b) else 1, W[b] - 1))
                    fields.append(('f%d' % i, t))
            st = Ty('u' if isu else 'r', name, fields=fields)
            s.structs.append(st)

    def anyty(s, big=True):
        r = s.r
        k = r.random()
        if k < .5: return S(r.choice(s.scal))
        if k < .65 and s.vecs: return r.choice(s.vecs)
        if k < .8 and big:
            base = r.choice([S(r.choice(s.scal))] * 3 + s.vecs + s.structs)
            return A(base, 8)
        if s.structs: return r.choice(s.structs)
        return S(r.choice(s.scal))

    # ---------- places: (expr, type, depth, writable, addressable)
    def paths(s, expr, ty, depth, wr, addr, out, d=0):
        out.append((expr, ty, depth, wr, addr))
        if d > 3: return
        if ty.k == 'a':
            i = '(%s)&%d' % (s.idx(), ty.n - 1)
            s.paths('%s[%s]' % (expr, i), ty.e, depth, wr, addr, out, d + 1)
        elif ty.k in 'ru':
            for n, t in ty.fields:
                s.paths('%s.%s' % (expr, n), t, depth, wr, addr and t.k != 'b', out, d + 1)
        elif ty.k == 'v':
            s.paths('%s.%s' % (expr, s.r.choice('xyzw'[:ty.n])), S(ty.e), depth, wr, False, out, d + 1)

    def idx(s):
        r = s.r
        loops = [v for v in s.visible() if v.ty.k == 'i']
        k = r.random()
        if loops and k < .5: return '(uint)' + r.choice(loops).name
        if k < .65: return str(r.randint(0, 15))
        if k < .8: return '(uint)a[%d]+c' % r.randint(0, 255)
        ints = [v for v in s.visible() if v.ty.k == 's' and v.ty.name not in FL]
        if ints: return '(uint)%s' % r.choice(ints).name
        return 'c+%d' % r.randint(0, 9)

    def visible(s):
        out = list(s.members)
        for sc in s.scopes: out += sc
        return out

    def places(s, pred, wr=False, addr=False, maxdepth=99, tries=6):
        r = s.r
        vs = s.visible()
        for _ in range(tries):
            if not vs: break
            v = r.choice(vs)
            out = []
            if v.ty.k == 'i':
                continue
            if v.ty.k == 'p':
                t = v.ty.to
                if v.ty.arr:
                    s.paths('%s[(%s)&7]' % (v.name, s.idx()), t, v.depth, True, True, out)
                else:
                    s.paths('(*%s)' % v.name, t, v.depth, True, True, out)
            else:
                s.paths(v.name, v.ty, v.depth, not v.ro, True, out)
            c = [p for p in out if pred(p[1]) and (not wr or p[3]) and (not addr or p[4]) and p[2] <= maxdepth]
            if c: return r.choice(c)
        return None

    # ---------- expressions
    def lit(s, t):
        r = s.r
        if t == 'bool': return r.choice(['true', 'false'])
        if t == 'float': return '%d.0f' % r.randint(-20, 100)
        if t == 'half': return '((half)%d)' % r.randint(-8, 15)
        v = r.choice([0, 1, 2, 3, 7, 8, 15, 16, 31, 32, 63, 100, 127, 128, 255, 256, 1000, 32767, 32768, 65535, 65536, 0x7fffffff, 0x80000000, 0xffffffff, r.randint(0, 2**32), r.randint(0, 2**64)])
        v &= (1 << W[t]) - 1
        if W[t] == 64: return '((%s)%dull)' % (t, v)
        return '((%s)%du)' % (t, v)

    def runtime(s):
        r = s.r
        k = r.randint(0, 3)
        if k == 0: return 'b[%d]' % r.randint(0, 63)
        if k == 1: return 'b[(%s)&63]' % s.idx()
        if k == 2: return 'a[(%s)&255]' % s.idx()
        return '(c*%du+%du)' % (r.choice([1, 3, 1000003]), r.randint(0, 99))

    def wrapf(s, t, e):
        if t == 'float': return 'wf(%s)' % e
        return 'wh(%s)' % e

    def scalar(s, t, d=0):
        r = s.r
        if d >= s.maxd or r.random() < .22:
            k = r.random()
            if k < .15: return s.lit(t)
            if k < .25:
                if t in FL: return '(%s)(%s&%d)' % (t, s.runtime(), 63 if t == 'float' else 15)
                if t == 'bool': return '(bool)(%s&1)' % s.runtime()
                return '(%s)%s' % (t, s.runtime())
            p = s.places(lambda x: x.k in 'sb' and x.name == t)
            if p: return '(%s)%s' % (t, p[0])
            p = s.places(lambda x: x.k in 'sb')
            if p: return s.conv(p[1].name, t, p[0])
            return s.lit(t)
        d += 1
        if t in FL:
            k = r.randint(0, 6)
            if k < 3:
                return s.wrapf(t, '%s %s %s' % (s.scalar(t, d), r.choice('+-*'), s.scalar(t, d)))
            if k == 3: return '(%s ? %s : %s)' % (s.cond(d), s.scalar(t, d), s.scalar(t, d))
            if k == 4: return s.conv(None, t, None, d)
            if k == 5:
                x, y = s.scalar(t, d), s.scalar(t, d)
                return s.wrapf(t, '%s * %s + %s' % (x, y, s.scalar(t, d)))
            return s.call(t, d) or s.scalar(t, d)
        if t == 'bool':
            k = r.randint(0, 3)
            if k == 0: return s.cond(d)
            if k == 1: return '(bool)(%s %s %s)' % (s.scalar('bool', d), r.choice(['&&', '||', '!=', '&', '|', '^']), s.scalar('bool', d))
            if k == 2: return '(!%s)' % s.scalar('bool', d)
            return s.call(t, d) or s.cond(d)
        k = r.randint(0, 20)
        u = 'ulong' if W[t] == 64 else 'uint'
        if k >= 18:
            x = lambda: s.scalar(t, d)
            f = r.choice(AIRFN)
            return s.air(f, t, 1, x)
        x = lambda: s.scalar(t, d)
        if k <= 4:
            op = r.choice(['+', '-', '*', '&', '|', '^'])
            return '(%s)((%s)%s %s (%s)%s)' % (t, u, x(), op, u, x())
        if k == 5:
            sh = '((uint)%s&%d)' % (s.scalar('uint', d), W[t] - 1) if r.random() < .7 else str(r.randint(0, W[t] - 1))
            if r.random() < .5: return '(%s)((%s)(%s)%s << %s)' % (t, u, uns(t), x(), sh)
            return '(%s)(%s >> %s)' % (t, x(), sh)
        if k == 6:
            return 'dv_%s(%s, %s, %d)' % (t, x(), x(), r.randint(0, 1))
        if k == 7: return '(%s)(%s(%s)%s)' % (t, r.choice(['~', '-']), u, x())
        if k == 8: return '(%s ? %s : %s)' % (s.cond(d), x(), x())
        if k == 9:
            f = r.choice(['__builtin_elementwise_min', '__builtin_elementwise_max', 'tmin', 'tmax'] * 5 + ['__builtin_elementwise_add_sat', '__builtin_elementwise_sub_sat'])
            return '(%s)%s((%s)%s, (%s)%s)' % (t, f, t, x(), t, x())
        if k == 10:
            f = r.choice(['rotl'] * 4 + ['tabs'] * 4 + ['hmul'] * 4 + ['brev', 'bswap'])
            if f == 'rotl': return 'rotl_%s(%s, %s)' % (t, x(), s.scalar('uint', d))
            if f == 'bswap':
                if W[t] == 8: return 'rotl_%s(%s, 4u)' % (t, x())
                return '(%s)__builtin_bswap%d((%s)%s)' % (t, W[t], uns(t), x())
            if f == 'brev': return '(%s)__builtin_bitreverse%d((%s)%s)' % (t, W[t], uns(t), x())
            if f == 'tabs': return 'tabs_%s(%s)' % (t, x())
            if f == 'hmul': return 'hmul_%s(%s, %s)' % (t, x(), x())
            return '(%s)%s_%s(%s)' % (t, f, t, x())
        if k == 11: return s.conv(None, t, None, d)
        if k == 12:
            c = s.call(t, d)
            if c: return c
        if k == 13:
            v = s.bitc(S(t), d)
            if v: return v
        if k == 14 and s.vecs:
            v = r.choice(s.vecs)
            if v.e not in FL:
                return '(%s)%s.%s' % (t, s.vector(v, d), r.choice('xyzw'[:v.n]))
        if k == 15:
            return '(%s)(%s)' % (t, s.cond(d))
        if k == 16:
            return '(%s)((%s)%s + (%s)%s)' % (t, u, x(), u, s.lit(t))
        return x()

    def air(s, f, t, n, x):
        """a call of an AIR builtin on the scalar (n=1) or vector type, with arguments that are inside its domain"""
        r = s.r
        w = W[t]
        name = 'air_%s_%s%s' % (f, t, n if n > 1 else '')
        s.airs.add((f, t, n))
        e = lambda: '(%s)' % x()
        if f in ('clz', 'ctz', 'popcount', 'reverse_bits', 'abs'): return '%s(%s)' % (name, e())
        if f in ('rotate', 'add_sat', 'sub_sat', 'min', 'max', 'mul_hi', 'hadd', 'rhadd', 'abs_diff'): return '%s(%s, %s)' % (name, e(), e())
        if f in ('mad_sat', 'mad_hi'): return '%s(%s, %s, %s)' % (name, e(), e(), e())
        if f == 'clamp':    # minval <= maxval, or the result is undefined
            lo = s.lit(t) if n == 1 else '(%s%d)(%s)' % (t, n, s.lit(t))
            return '%s(%s, %s, %s(%s, %s))' % (name, e(), lo, 'tmax' if n == 1 else '__builtin_elementwise_max', lo, e())
        off = r.randint(0, w - 1); bits = r.randint(0, w - off)
        if f == 'extract_bits': return '%s(%s, %du, %du)' % (name, e(), off, bits)
        return '%s(%s, %s, %du, %du)' % (name, e(), e(), off, bits)

    def conv(s, src, t, e, d=0):
        r = s.r
        if src is None:
            src = r.choice(s.scal)
            e = s.scalar(src, d)
        if src in FL and t not in FL and t != 'bool':
            return '(%s)(int)%s' % (t, e)          # floats stay within a few thousand
        if t == 'float' and src != 'float': return '(float)((int)(%s)&1023)' % e
        if t == 'half' and src != 'half': return '(half)((int)(%s)&31)' % e
        if t == 'half' and src == 'float': return 'wh(%s)' % e
        return '(%s)%s' % (t, e)

    def cond(s, d=0):
        r = s.r
        t = r.choice(s.scal)
        if t == 'bool': return '(%s)' % s.scalar('bool', s.maxd if d >= s.maxd else d + 1)
        x = s.scalar(t, d + 1)
        k = r.random()
        if k < .2 and t not in FL: return '((%s & %s) != 0)' % (x, s.lit(t))
        y = s.scalar(t, d + 1) if r.random() < .6 else s.lit(t)
        return '(%s %s %s)' % (x, r.choice(['<', '>', '<=', '>=', '==', '!=']), y)

    def bitc(s, t, d):
        """as_type between a scalar and vectors of the same size"""
        r = s.r
        size = W[t.name] * (t.n if t.k == 'v' else 1) if t.k == 's' else W[t.e] * t.n
        if t.k == 'v' and (t.n == 3 or t.e in FL): return None
        if t.name in FL or t.name == 'bool': return None
        opts = [v for v in s.vecs if v.n != 3 and W[v.e] * v.n == size and v.name != t.name]
        opts += [S(x) for x in s.scal if x != 'bool' and W[x] == size and x != t.name]
        if not opts: return None
        o = r.choice(opts)
        e = s.vector(o, d) if o.k == 'v' else s.scalar(o.name, d)
        return '__builtin_bit_cast(%s, (%s)(%s))' % (t.name, o.name, e)

    def vector(s, v, d=0):
        r = s.r
        e, n = v.e, v.n
        if d >= s.maxd or r.random() < .25:
            p = s.places(lambda x: x.k == 'v' and x.name == v.name)
            if p and r.random() < .8: return p[0]
            if r.random() < .5: return '((%s)(%s))' % (v.name, s.scalar(e, s.maxd))
            return '((%s){%s})' % (v.name, ', '.join(s.scalar(e, s.maxd) for _ in range(n)))
        d += 1
        x = lambda: s.vector(v, d)
        k = r.randint(0, 11)
        if e in FL:
            if k < 4: return '%s(%s %s %s)' % ('wv%d_%s' % (n, e), x(), r.choice('+-*'), x())
            if k == 4: return '__builtin_shufflevector(%s, %s, %s)' % (x(), x(), ', '.join(str(r.randrange(2 * n)) for _ in range(n)))
            if k == 5:
                o = [w for w in s.vecs if w.n == n and w.e not in FL]
                if o:
                    w = r.choice(o)
                    return '__builtin_convertvector(%s & (%s)(%d), %s)' % (s.vector(w, d), w.name, 31 if e == 'half' else 63, v.name)
            return x()
        u = '%s%d' % (uns(e), n)
        s.uv.add((uns(e), n))
        if r.random() < .12 and e != 'bool' and n > 1:
            return s.air(r.choice(AIRFN), e, n, x)
        if k <= 2:
            op = r.choice(['+', '-', '*', '&', '|', '^'])
            return '((%s)((%s)%s %s (%s)%s))' % (v.name, u, x(), op, u, x())
        if k == 3:
            sh = '((%s)%s & (%s)(%d))' % (u, x(), u, W[e] - 1) if r.random() < .6 else '(%s)(%d)' % (u, r.randint(0, W[e] - 1))
            if r.random() < .5: return '((%s)((%s)%s << %s))' % (v.name, u, x(), sh)
            return '((%s)(%s >> (%s)%s))' % (v.name, x(), v.name, sh)
        if k == 4:
            f = r.choice(['min', 'max'] * 5 + ['add_sat', 'sub_sat'])
            return '__builtin_elementwise_%s(%s, %s)' % (f, x(), x())
        if k == 5:
            return '__builtin_shufflevector(%s, %s, %s)' % (x(), x(), ', '.join(str(r.randrange(2 * n)) for _ in range(n)))
        if k == 6:
            o = [w for w in s.vecs if w.n == n and w.e != e]
            if o:
                w = r.choice(o)
                if w.e in FL:
                    return '__builtin_convertvector(__builtin_convertvector(%s, int%d), %s)' % (s.vector(w, d), n, v.name)
                return '__builtin_convertvector(%s, %s)' % (s.vector(w, d), v.name)
        if k == 7:
            # comparison mask select
            st = e if signed(e) else {v2: k2 for k2, v2 in UNS.items()}[e]
            s.uv.add((st, n))
            if n == 3: return x()
            m = '__builtin_bit_cast(%s, (%s %s %s))' % (v.name, x(), r.choice(['<', '>', '==', '!=', '<=', '>=']), x())
            return 'sel_%s(%s, %s, %s)' % (v.name, m, x(), x())
        if k == 8:
            b = s.bitc(v, d)
            if b: return b
        if k == 9:
            return 'dv_%s(%s, %s)' % (v.name, x(), x()) if not s.uvd.add(v.name) else x()
        if k == 10:
            return '((%s)(~(%s)%s))' % (v.name, u, x())
        return x()

    def value(s, ty, d=0):
        if ty.k == 's': return s.scalar(ty.name, d)
        if ty.k == 'v': return s.vector(ty, d)
        if ty.k == 'b': return s.scalar(ty.name, d)
        p = s.places(lambda x: x.k == ty.k and x.name == ty.name)
        return p[0] if p else None

    def call(s, t, d):
        cands = [f for f in s.funcs if f['ret'].name == t and s.costnow + s.mult * f['cost'] < s.budget]
        if not cands or s.mult > 64: return None
        f = s.r.choice(cands)
        args = []
        for pname, pty in f['params']:
            if pty.k == 'p':
                a = s.addr(pty.to, pty.arr, 99)
                if a is None: return None
                args.append(a)
            else:
                v = s.value(pty, max(d, s.maxd - 1))
                if v is None: return None
                args.append(v)
        s.costnow += s.mult * f['cost']
        return '%s(%s)' % (f['name'], ', '.join(args))

    # ---------- pointers
    def addr(s, ty, arr, maxdepth):
        r = s.r
        if arr:
            p = s.places(lambda x: x.k == 'a' and x.n == 8 and x.e.name == ty.name, wr=True, addr=True, maxdepth=maxdepth, tries=12)
            if p: return '(&%s[0])' % p[0]
        else:
            p = s.places(lambda x: x.name == ty.name and x.k == ty.k, wr=True, addr=True, maxdepth=maxdepth, tries=12)
            if p: return '(&%s)' % p[0]
        ps = [v for v in s.visible() if v.ty.k == 'p' and v.ty.to.name == ty.name and v.ty.arr == arr and v.depth <= maxdepth]
        if ps: return r.choice(ps).name
        return None

    # ---------- statements
    def assign(s, ind):
        r = s.r
        k = r.random()
        if k < .12 and s.views:
            t, name, n = r.choice(s.views)
            lv = '%s[(%s)&%d]' % (name, s.idx(), n - 1)
            if t.k == 'r':
                fs = []
                s.paths(lv, t, 0, True, False, fs)
                c = [p for p in fs if p[1].k in 'sbv' or p[0] == lv]
                p = r.choice(c)
                v = s.value(p[1])
                if not v: return []
                if p[1].k == 'r': return ['%s{ %s tv = %s; __builtin_memcpy(&%s, &tv, sizeof tv); }' % (ind, p[1].name, v, p[0])]
                return ['%s%s = %s;' % (ind, p[0], v)]
            v = s.value(t)
            return ['%s%s = %s;' % (ind, lv, v)] if v else []
        ptrvars = [v for v in s.visible() if v.ty.k == 'p']
        if ptrvars and k < .3:
            v = r.choice(ptrvars)
            if v.ro: return []
            a = s.addr(v.ty.to, v.ty.arr, v.depth)
            if a is None: return []
            if r.random() < .4:
                b = s.addr(v.ty.to, v.ty.arr, v.depth)
                if b: a = '%s ? %s : %s' % (s.cond(), a, b)
            return ['%s%s = %s;' % (ind, v.name, a)]
        pps = [v for v in s.visible() if v.ty.k == 'pp']
        if pps and k < .36:
            v = r.choice(pps)
            to = v.ty.to
            a = s.addr(to.to, to.arr, 0)
            if r.random() < .6 and a: return ['%s*%s = %s;' % (ind, v.name, a)]
            t = [p for p in s.visible() if p.ty.k == 'p' and p.ty.to.name == to.to.name and p.ty.arr == to.arr and p.depth <= v.depth]
            out = []
            if t: out.append('%s%s = &%s;' % (ind, v.name, r.choice(t).name))
            lhs = '(**%s)' % v.name if not to.arr else '(*%s)[(%s)&7]' % (v.name, s.idx())
            val = s.value(to.to)
            if val: out.append('%s%s = %s;' % (ind, lhs, val))
            return out
        p = s.places(lambda x: x.k in 'sbvru' or (x.k == 'a' and False), wr=True)
        if not p: return []
        e, t = p[0], p[1]
        if t.k in 'sb' and t.name not in FL and t.name != 'bool' and r.random() < .35:
            op = r.choice(['++', '--', '+=', '-=', '^=', '&=', '|=', '*=', '>>=', '<<='])
            u = 'ulong' if W[t.name] == 64 else 'uint'
            if t.k == 'b':
                return ['%s%s = (%s)((%s)%s %s (%s)%s);' % (ind, e, t.name, u, e, r.choice('+-^*'), u, s.scalar(t.name))]
            if op in ('++', '--'):
                if signed(t.name) and W[t.name] >= 32: op = '^='
                else: return ['%s%s%s;' % (ind, e, op)]
            if op in ('>>=', '<<='):
                if op == '<<=' and signed(t.name): op = '>>='
                return ['%s%s %s %d;' % (ind, e, op, r.randint(0, W[t.name] - 1))]
            if op in ('+=', '-=', '*='):
                if signed(t.name) and W[t.name] >= 32 or (op == '*=' and t.name == 'ushort'):
                    return ['%s%s = (%s)((%s)%s %s (%s)%s);' % (ind, e, t.name, u, e, op[0], u, s.scalar(t.name))]
                if W[t.name] >= 32: return ['%s%s %s (%s)%s;' % (ind, e, op, t.name, s.scalar(t.name))]
                return ['%s%s %s (%s)%s;' % (ind, e, op, t.name, s.scalar(t.name))]
            return ['%s%s %s %s;' % (ind, e, op, s.scalar(t.name))]
        if t.k == 'v' and r.random() < .2 and t.n >= 3:
            sw = r.choice(['xy', 'yx', 'xz', 'zy'] if t.n == 3 else ['xy', 'zw', 'wzyx', 'xz', 'yw', 'zyx'])
            sub = V(t.e, len(sw))
            src = s.value(t)
            return ['%s%s.%s = %s.%s;' % (ind, e, sw, '(%s)' % src, ''.join(r.choice('xyzw'[:t.n]) for _ in sw))]
        v = s.value(t)
        if v is None: return []
        return ['%s%s = %s;' % (ind, e, v)]

    def declare(s, ind, depth, member=False):
        r = s.r
        k = r.random()
        if s.ptrs and k < .4:
            tys = [S(t) for t in s.scal] + s.vecs + s.structs
            vis = [v for v in s.visible() if v.ty.k == 'p']
            if vis and r.random() < .25:
                to = r.choice(vis).ty
                t = [p for p in vis if p.ty.to.name == to.to.name and p.ty.arr == to.arr and (p.depth <= depth)]
                if t:
                    n = s.nm('q')
                    v = Var(n, Ty('pp', '', to=to), depth)
                    return v, '%s* %s' % (s.cty(to), n), '&%s' % r.choice(t).name
            to = r.choice(tys)
            arr = r.random() < .3
            a = s.addr(to, arr, depth)
            if a:
                pt = Ty('p', '', to=to, arr=arr)
                if r.random() < .25:
                    b = [s.addr(to, arr, depth) or a for _ in range(3)]
                    n = s.nm('pa')
                    v = Var(n, Ty('a', '', e=pt, n=4), depth)
                    return v, '%s %s[4]' % (s.cty(pt), n), '{%s}' % ', '.join([a] + b)
                n = s.nm('p')
                return Var(n, pt, depth), '%s %s' % (s.cty(pt), n), a
        ty = s.anyty()
        n = s.nm('g' if member else 'l')
        ini = s.init(ty)
        return Var(n, ty, depth), s.cdecl(ty, n), ini

    def init(s, ty):
        r = s.r
        if ty.k in 'sb':
            return s.scalar(ty.name, s.maxd - 1)
        if ty.k == 'v': return s.vector(ty, s.maxd - 1)
        if ty.k == 'a': return '{%s}' % ', '.join(s.init(ty.e) for _ in range(ty.n))
        if ty.k == 'u':
            t = ty.fields[0][1]
            return '{%s}' % s.init(t)
        return '{%s}' % ', '.join(s.init(t) for _, t in ty.fields)

    def cty(s, ty):
        if ty.k == 'p': return s.cty(ty.to) + '*'
        return ty.name

    def cdecl(s, ty, n):
        if ty.k == 'a': return '%s %s[%d]' % (s.cty(ty.e), n, ty.n)
        return '%s %s' % (s.cty(ty), n)

    def block(s, ind, depth, n, inloop, ret):
        r = s.r
        out = []
        s.scopes.append([])
        for _ in range(n):
            if s.costnow > s.budget: break
            s.costnow += s.mult
            k = r.random()
            if k < .4:
                out += s.assign(ind)
                # pointer arrays are variables of array type: retarget one element
                pas = [v for v in s.visible() if v.ty.k == 'a' and v.ty.e.k == 'p']
                if pas and r.random() < .2:
                    v = r.choice(pas)
                    a = s.addr(v.ty.e.to, v.ty.e.arr, v.depth)
                    if a: out.append('%s%s[(%s)&3] = %s;' % (ind, v.name, s.idx(), a))
                    el = '%s[(%s)&3]' % (v.name, s.idx())
                    val = s.value(v.ty.e.to)
                    if val: out.append('%s%s%s = %s;' % (ind, el if v.ty.e.arr else '*' + el, '[(%s)&7]' % s.idx() if v.ty.e.arr else '', val))
            elif k < .48:
                v, decl, ini = s.declare(ind, depth)
                out.append('%s%s = %s;' % (ind, decl, ini))
                if v.ty.k == 'a' and v.ty.e.k == 'p': s.scopes[-1].append(v)
                else: s.scopes[-1].append(v)
            elif k < .56 and depth < 5:
                out.append('%sif %s {' % (ind, s.cond()))
                out += s.block(ind + ' ', depth + 1, r.randint(1, 4), inloop, ret)
                if r.random() < .5:
                    out.append(ind + '} else {')
                    out += s.block(ind + ' ', depth + 1, r.randint(1, 4), inloop, ret)
                out.append(ind + '}')
            elif k < .68 and depth < 4 and s.mult * 8 * s.maxmult < s.budget * 4 and s.mult < 100:
                i = s.nm('i')
                nn = r.randint(1, 8)
                bound = str(nn) if r.random() < .6 else '(int)((%s)&%d)' % (s.runtime(), r.choice([3, 7]))
                if not bound.isdigit(): nn = 8
                kind = r.choice(['for', 'for', 'for', 'while', 'do', 'down'])
                if kind == 'for': head = ['%sfor (int %s = 0; %s < %s; ++%s) {' % (ind, i, i, bound, i)]; tail = [ind + '}']
                elif kind == 'down': head = ['%sfor (int %s = %s; %s > 0; %s -= %d) {' % (ind, i, bound, i, i, r.choice([1, 1, 2, 3]))]; tail = [ind + '}']
                elif kind == 'while': head = ['%s{ int %s = -1; while (++%s < %s) {' % (ind, i, i, bound)]; tail = [ind + '}}']
                else: head = ['%s{ int %s = 0; do {' % (ind, i)]; tail = ['%s} while (++%s < %s); }' % (ind, i, bound)]
                out += head
                lab = s.nm('L')
                s.labels.append([lab, False])
                old = s.mult
                s.mult *= nn
                s.scopes.append([Var(i, Ty('i', 'int'), depth + 1, ro=True)])
                out += s.block(ind + ' ', depth + 1, r.randint(1, 5), True, ret)
                s.scopes.pop()
                s.mult = old
                out += tail
                l = s.labels.pop()
                if l[1]: out.append('%s%s: ;' % (ind, l[0]))
            elif k < .73 and depth < 4:
                m = r.randint(2, 6)
                t = r.choice([x for x in s.scal if x not in FL and x != 'bool'])
                if r.random() < .7:
                    out.append('%sswitch ((int)%s %% %d) {' % (ind, s.scalar(t), m))
                    labs = list(range(-m + 1, 8))
                else:
                    out.append('%sswitch ((uint)(%s) & %d) {' % (ind, s.scalar(t), r.choice([3, 7])))
                    labs = list(range(8))
                r.shuffle(labs)
                for c in labs[:r.randint(1, 6)]:
                    out.append('%scase %d: {' % (ind, c))
                    out += s.block(ind + ' ', depth + 1, r.randint(0, 3), inloop, ret)
                    out.append(ind + '}' + (' break;' if r.random() < .75 else ' [[fallthrough]];'))
                if r.random() < .7:
                    out.append(ind + 'default: {')
                    out += s.block(ind + ' ', depth + 1, r.randint(0, 3), inloop, ret)
                    out.append(ind + '}')
                else:
                    out.append(ind + 'default: ;')
                out.append(ind + '}')
            elif k < .78 and inloop:
                e = r.choice(['break', 'continue', 'goto', 'ret'])
                if e == 'goto' and s.labels:
                    l = r.choice(s.labels)
                    l[1] = True
                    out.append('%sif %s goto %s;' % (ind, s.cond(), l[0]))
                elif e == 'ret' and ret is not None:
                    out.append('%sif %s return %s;' % (ind, s.cond(), s.value(ret) if ret.name != 'void' else ''))
                else:
                    out.append('%sif %s %s;' % (ind, s.cond(), e if e in ('break', 'continue') else 'break'))
            elif k < .84:
                t = r.choice(s.scal)
                if t in FL: out.append('%sfold((int)%s);' % (ind, s.scalar(t)))
                else: out.append('%sfold%s(%s);' % (ind, '64' if W[t] == 64 else '', s.scalar(t)))
            elif k < .9 and s.funcs:
                f = r.choice(s.funcs)
                if f['ret'].k in 'sv':
                    lv = s.places(lambda x: x.name == f['ret'].name and x.k in 'sv', wr=True)
                else:
                    lv = s.places(lambda x: x.name == f['ret'].name, wr=True)
                c = s.call(f['ret'].name, 0)
                if c and lv: out.append('%s%s = %s;' % (ind, lv[0], c))
            elif k < .93:
                # whole array or aggregate copy
                p = s.places(lambda x: x.k in 'aru' and (x.k != 'a' or x.e.k != 'p'), wr=True)
                if p:
                    q = s.places(lambda x: x.name == p[1].name and x.k == p[1].k)
                    if q:
                        if p[1].k == 'a': out.append('%s__builtin_memmove(&%s, &%s, sizeof(%s));' % (ind, p[0], q[0], p[0]))
                        else: out.append('%s%s = %s;' % (ind, p[0], q[0]))
            elif k < .96:
                p = s.places(lambda x: x.k in 'aru' and (x.k != 'a' or x.e.k != 'p') and s.size(x)[2], wr=True)
                if p and s.views:
                    t, name, nel = r.choice(s.views)
                    if r.random() < .5:
                        out.append('%s__builtin_memcpy(&%s, &%s[0], sizeof(%s) < 512 ? sizeof(%s) : 512);' % (ind, p[0], name, p[0], p[0]))
                    else:
                        out.append('%s__builtin_memcpy(&%s[0], &%s, sizeof(%s) < 512 ? sizeof(%s) : 512);' % (ind, name, p[0], p[0], p[0]))
                elif p:
                    out.append('%s__builtin_memset(&%s, %d, sizeof(%s));' % (ind, p[0], r.choice([0, 0, 255, 1]), p[0]))
                else:
                    p = s.places(lambda x: x.k in 'aru' and (x.k != 'a' or x.e.k != 'p'), wr=True)
                    if p: out.append('%s__builtin_memset(&%s, 0, sizeof(%s));' % (ind, p[0], p[0]))
            else:
                out += s.assign(ind)
        s.scopes.pop()
        return out

    def function(s, i):
        r = s.r
        ret = r.choice([S(r.choice(s.scal))] * 3 + s.vecs + [x for x in s.structs])
        params = []
        for j in range(r.randint(0, 4)):
            tys = [S(t) for t in s.scal] + s.vecs + s.structs
            t = r.choice(tys)
            if s.ptrs and r.random() < .5:
                t = Ty('p', '', to=t, arr=r.random() < .3)
            params.append(('a%d_%d' % (i, j), t))
        f = dict(name='f%d' % i, ret=ret, params=params)
        s.scopes = [[Var(n, t, 1) for n, t in params]]
        s.costnow, s.mult, s.labels, s.budget = 0, 1, [], 1500
        body = s.block('  ', 2, r.randint(2, 8), False, ret)
        rv = s.value(ret) or (s.init(ret) if ret.k in 'ru' else None)
        if ret.k in 'ru' and rv.startswith('{'): rv = '%s%s' % (ret.name, rv)
        # early returns of aggregates need a value that is visible there
        body = [l.replace('return None;', 'return %s%s;' % (ret.name, s.init(ret)) if ret.k in 'ru' else 'return %s;' % s.lit(ret.e if ret.k == 'v' else ret.name)) for l in body]
        src = ['%s %s(%s) {' % (ret.name, f['name'], ', '.join(s.cdecl(t, n) for n, t in params))] + body + ['  return %s;' % rv, '}']
        s.scopes = []
        f['cost'] = max(1, s.costnow)
        return f, src

    def program(s):
        if hasattr(s, 'seed'): return Layout(s.seed, s.small).program()
        r = s.r
        s.maxd = r.choice([1, 2] if s.small else [2, 3, 3, 4])
        s.maxmult = r.choice([1, 4, 16])
        s.uv, s.uvd, s.airs = set(), set(), set()
        s.struct_mode = r.random() < .1
        s.costnow, s.mult, s.labels, s.budget = 0, 1, [], 20000
        s.views = []
        s.mktypes()
        viewdecl, viewinit = [], []
        if r.random() < .6:
            for _ in range(r.randint(1, 3)):
                t = r.choice([S(x) for x in s.scal if x not in ('bool', 'half', 'float')] + s.structs[:2] + [v for v in s.vecs if v.e not in FL and v.n != 3])
                if t.k == 'u' or not s.size(t)[2] or s.size(t)[0] > 200: continue
                name = s.nm('dv')
                off = r.choice([16, 16, 32, 48, 64, 128])
                viewdecl.append('DEVICE %s *%s;' % (t.name, name))
                viewinit.append('%s = (DEVICE %s*)(o + %d);' % (name, t.name, off))
                n = {'s': 4096 // W.get(t.name, 32)}.get(t.k, 4)
                if t.k == 'v': n = 16
                if t.k == 'r': n = 2
                s.views.append((t, name, n))
        # members (the program's "globals")
        decls, inits = [], []
        for _ in range(r.randint(1, 3) if s.small else r.randint(3, 12)):
            v, decl, ini = s.declare('', 0, member=True)
            decls.append(decl + ';')
            inits.append(s.setter(v, ini))
            s.members.append(v)
        funcs = []
        for i in range(r.choice([0, 0, 0, 1] if s.small else [0, 0, 1, 2, 3, 5])):
            f, src = s.function(i)
            funcs.append(src)
            s.funcs.append(f)
        s.scopes = []
        s.costnow, s.mult, s.labels, s.budget = 0, 1, [], 20000
        body = s.block('  ', 1, r.randint(1, 5) if s.small else r.randint(4, 25), False, None)
        # checksum
        cs = []
        def leaves(e, ty, k):
            if ty.k == 'a':
                if ty.e.k == 'p': return
                for i in range(ty.n): leaves('%s[%d]' % (e, i), ty.e, k)
            elif ty.k in 'ru':
                fs = ty.fields if ty.k == 'r' else ty.fields[:1]
                for n, t in fs: leaves('%s.%s' % (e, n), t, k)
            elif ty.k == 'v':
                for c in 'xyzw'[:ty.n]: leaves('%s.%s' % (e, c), S(ty.e), k)
            elif ty.k == 'p':
                if ty.arr: leaves('%s[%d]' % (e, k % 8), ty.to, k)
                else: leaves('(*%s)' % e, ty.to, k)
            elif ty.k == 'pp':
                leaves('(*%s)' % e, ty.to, k)
            elif ty.k in 'sb':
                if ty.name in FL: cs.append('out(%d, (uint)(int)%s);' % (k % 7, e))
                elif W[ty.name] == 64: cs.append('out(%d, (uint)((ulong)%s>>32)); out(%d, (uint)%s);' % (k % 7, e, k % 7, e))
                else: cs.append('out(%d, (uint)%s);' % (k % 7, e))
        for k, v in enumerate(s.members):
            leaves(v.name, v.ty, k)
        return s.render(viewdecl, viewinit, decls, inits, funcs, body, cs)

    def size(s, t):
        """(bytes, alignment, safe): safe = no padding, no bool, no float, so the raw bytes may be seen and overwritten"""
        if t.k == 'a':
            n, al, ok = s.size(t.e); return n * t.n, al, ok
        if t.k == 'v':
            w = W[t.e] // 8; n = w * (4 if t.n == 3 else t.n); return n, n, t.n != 3 and t.e not in FL
        if t.k in 'ru':
            off, al, ok = 0, 1, True
            for _, x in t.fields:
                if x.k == 'b':
                    n, a, o = W[x.name] // 8, W[x.name] // 8, False
                else:
                    n, a, o = s.size(x)
                al = max(al, a); ok = ok and o
                if t.k == 'u': off = max(off, n)
                else:
                    if off % a: ok = False; off += a - off % a
                    off += n
            if off % al: ok = False; off += al - off % al
            return off, al, ok
        w = W[t.name] // 8
        return w, w, t.name != 'bool' and t.name not in FL

    def hasbool(s, t):
        if t.k == 'a': return s.hasbool(t.e)
        if t.k == 'r': return any(s.hasbool(x) for _, x in t.fields)
        return t.name == 'bool'

    def setter(s, v, ini):
        t = v.ty
        if t.k == 'a':
            parts = split(ini[1:-1])
            et = s.cty(t.e)
            return ' '.join('%s[%d] = %s;' % (v.name, i, p if not p.startswith('{') else '%s%s' % (et, p)) for i, p in enumerate(parts))
        if t.k in 'ru': return '%s = %s%s;' % (v.name, t.name, ini)
        return '%s = %s;' % (v.name, ini)

    def render(s, viewdecl, viewinit, decls, inits, funcs, body, cs):
        o = [HEAD]
        vn = {}
        for v in s.vecs: vn[v.name] = (v.e, v.n)
        for e, n in s.uv: vn['%s%d' % (e, n)] = (e, n)
        for v in s.vecs:
            vn.setdefault('int%d' % v.n, ('int', v.n))
        # swizzle helpers
        for name, (e, n) in sorted(vn.items()):
            o.append('typedef %s %s __attribute__((ext_vector_type(%d)));' % ('_Float16' if e == 'half' else e, name, n))
        for v in s.vecs:
            if v.e in FL:
                lim = 1023 if v.e == 'float' else 31
                o.append('static inline %s wv%d_%s(%s v) { %s return v; }' % (v.name, v.n, v.e, v.name, ' '.join('v.%s = %s(v.%s);' % (c, 'wf' if v.e == 'float' else 'wh', c) for c in 'xyzw'[:v.n])))
            elif v.n != 3:
                o.append('static inline %s sel_%s(%s m, %s x, %s y) { return (m & x) | (~m & y); }' % (v.name, v.name, v.name, v.name, v.name))
        for n in sorted(s.uvd):
            e, c = vn[n]
            if e in FL: continue
            u = '%s%d' % (uns(e), c)
            o.append('static inline %s dv_%s(%s x, %s y) { return x / ((y & (%s)(%d)) | (%s)(1)); }' % (n, n, n, n, n, 127 if W[e] == 8 else 1023, n))
        for f, t, n in sorted(s.airs):
            if n > 1: vn['%s%d' % (t, n)] = (t, n)
        for name, (e, n) in sorted(vn.items()):
            line = 'typedef %s %s __attribute__((ext_vector_type(%d)));' % ('_Float16' if e == 'half' else e, name, n)
            if line not in o: o.append(line)
        for f, t, n in sorted(s.airs):
            o.append(airdecl(f, t, n))
        for t in s.structs:
            o.append('%s %s {' % ('union' if t.k == 'u' else 'struct', t.name))
            for n, ft in t.fields:
                if ft.k == 'b': o.append('  %s %s : %d;' % (ft.name, n, ft.bits))
                else: o.append('  %s;' % s.cdecl(ft, n))
            o.append('};')
        tail = []
        for t, name, n in s.views:
            tail.append('for (int i = 0; i < 240; i++) out(6, o[16 + i]);')
            break
        tail.append('for (int i = 0; i < 8; i++) o[i] = h[i];')
        if s.struct_mode:
            o.append('struct Prog {')
            o.append('  const DEVICE uchar *a; const DEVICE uint *b; DEVICE uint *o; uint c; uint h[8];')
            o += ['  ' + d for d in viewdecl + decls]
            o.append('  void fold(uint v) { h[7] = (h[7] ^ v) * 16777619u; }')
            o.append('  void fold64(ulong v) { fold((uint)v); fold((uint)(v >> 32)); }')
            o.append('  void out(int k, uint v) { h[k] = (h[k] ^ v) * 16777619u; }')
            for f in funcs: o += ['  ' + l for l in f]
            o.append('  void run() {')
            o += ['  ' + d for d in viewinit + inits] + body + ['  ' + d for d in cs + tail]
            o.append('  }\n};')
            o.append(TAIL)
        else:
            o.append(KHEAD)
            o += ['  ' + d for d in viewdecl + viewinit + decls + inits]
            for f in funcs:
                m = re.match(r'(\S+) (\w+)\((.*)\) \{$', f[0])
                o.append('  auto %s = [&](%s) __attribute__((always_inline)) -> %s {' % (m.group(2), m.group(3), m.group(1)))
                o += ['  ' + l for l in f[1:-1]] + ['  };']
            o += body + ['  ' + d for d in cs + tail]
            o.append('}')
        return '\n'.join(o) + '\n'

def split(x):
    out, d, cur = [], 0, ''
    for ch in x:
        if ch in '({[': d += 1
        if ch in ')}]': d -= 1
        if ch == ',' and d == 0:
            out.append(cur.strip()); cur = ''
        else: cur += ch
    out.append(cur.strip())
    return out

AIRFN = ['clz', 'ctz', 'popcount', 'reverse_bits', 'abs', 'rotate', 'add_sat', 'sub_sat', 'min', 'max', 'mul_hi', 'hadd', 'rhadd', 'abs_diff', 'mad_sat', 'mad_hi', 'clamp', 'extract_bits', 'insert_bits']

def airdecl(f, t, n):
    w = W[t]
    ty = t if n == 1 else '%s%d' % (t, n)
    name = 'air_%s_%s' % (f, ty if n > 1 else t)
    iw = 'i%d' % w if n == 1 else 'v%di%d' % (n, w)
    sg = '' if f in ('clz', 'ctz', 'popcount', 'reverse_bits', 'rotate') else ('s.' if signed(t) else 'u.')
    air = 'air.%s.%s%s' % (f, sg, iw)
    nargs = {'clz': 1, 'ctz': 1, 'popcount': 1, 'reverse_bits': 1, 'abs': 1, 'mad_sat': 3, 'mad_hi': 3, 'clamp': 3, 'extract_bits': 1, 'insert_bits': 2}.get(f, 2)
    args = ['%s x%d' % (ty, i) for i in range(nargs)]
    if f in ('extract_bits', 'insert_bits'): args += ['uint off', 'uint bits']
    ret = ty
    # native model
    U = uns(t)
    X = lambda i: 'x%d' % i if n == 1 else 'x%d[i]' % i
    v = [X(i) for i in range(3)]
    MN = {8: ('-128', '127', '255'), 16: ('-32768', '32767', '65535'), 32: ('-2147483648ll', '2147483647', '4294967295u'), 64: ('(-9223372036854775807ll-1)', '9223372036854775807ll', '18446744073709551615ull')}[w]
    lo, hi = (MN[0], MN[1]) if signed(t) else ('0', MN[2])
    sat = lambda e: '({ __int128 z = %s; z < (__int128)%s ? (__int128)%s : z > (__int128)%s ? (__int128)%s : z; })' % (e, lo, lo, hi, hi)
    big = '__int128' if signed(t) else 'unsigned __int128'
    mhi = '((%s)((%s)%s * (%s)%s >> %d))' % (t, big, v[0], big, v[1], w)
    body = {
        'clz': '((%s)%s ? __builtin_clzl((ulong)(%s)%s) - %d : %d)' % (U, v[0], U, v[0], 64 - w, w),
        'ctz': '((%s)%s ? __builtin_ctzl((ulong)(%s)%s) : %d)' % (U, v[0], U, v[0], w),
        'popcount': '__builtin_popcountl((ulong)(%s)%s)' % (U, v[0]),
        'reverse_bits': '__builtin_bitreverse%d((%s)%s)' % (w, U, v[0]),
        'abs': '(%s < (%s)0 ? (%s)(0ull - (ulong)%s) : %s)' % (v[0], t, t, v[0], v[0]) if signed(t) else v[0],
        'rotate': '({ uint sh = (%s)%s & %d; %s q = (%s)%s; sh ? (%s)((%s)(q << sh) | (%s)(q >> (%d - sh))) : q; })' % (U, v[1], w - 1, U, U, v[0], U, U, U, w),
        'add_sat': sat('(__int128)%s + (__int128)%s' % (v[0], v[1])),
        'sub_sat': sat('(__int128)%s - (__int128)%s' % (v[0], v[1])),
        'min': '(%s < %s ? %s : %s)' % (v[0], v[1], v[0], v[1]),
        'max': '(%s > %s ? %s : %s)' % (v[0], v[1], v[0], v[1]),
        'mul_hi': mhi,
        'mad_hi': '((%s)((%s)%s + (%s)%s))' % (t, U, mhi, U, v[2]),
        'mad_sat': sat('(__int128)%s * (__int128)%s + (__int128)%s' % (v[0], v[1], v[2])) if signed(t) else '({ unsigned __int128 z = (unsigned __int128)%s * (unsigned __int128)%s + (unsigned __int128)%s; z > (unsigned __int128)%s ? (unsigned __int128)%s : z; })' % (v[0], v[1], v[2], hi, hi),
        'hadd': '((%s)(((__int128)%s + (__int128)%s) >> 1))' % (t, v[0], v[1]),
        'rhadd': '((%s)(((__int128)%s + (__int128)%s + 1) >> 1))' % (t, v[0], v[1]),
        'abs_diff': '((%s)(%s > %s ? (ulong)%s - (ulong)%s : (ulong)%s - (ulong)%s))' % (U, v[0], v[1], v[0], v[1], v[1], v[0]),
        'clamp': '(%s < %s ? %s : %s > %s ? %s : %s)' % (v[0], v[1], v[1], v[0], v[2], v[2], v[0]),
        'extract_bits': '(bits == 0 ? (%s)0 : (%s)((%s)((%s)((%s)%s << (%d - off - bits))) >> (%d - bits)))' % (t, t, t, U, U, v[0], w, w),
        'insert_bits': '({ ulong m = bits >= 64 ? ~0ull : ((1ull << bits) - 1); (%s)(((ulong)(%s)%s & ~(m << (off & 63))) | (((ulong)(%s)%s & m) << (off & 63))); })' % (t, U, v[0], U, v[1]),
    }[f]
    if n == 1:
        nat = 'static inline %s %s(%s) { return (%s)%s; }' % (ret, name, ', '.join(args), ret, body)
    else:
        nat = 'static inline %s %s(%s) { %s r; for (int i = 0; i < %d; i++) r[i] = (%s)%s; return r; }' % (ret, name, ', '.join(args), ret, n, t, body)
    decl = '%s %s(%s) __attribute__((const)) asm("%s");' % (ret, name, ', '.join(args), air)
    if f in ('clz', 'ctz'):
        decl = '%s %s_2(%s, bool) __attribute__((const)) asm("%s");\nstatic inline %s %s(%s) { return %s_2(x0, false); }' % (ret, name, args[0], air, ret, name, args[0], name)
    return '#ifdef NATIVE\n%s\n#else\n%s\n#endif' % (nat, decl)

HEAD = r'''typedef unsigned char uchar; typedef signed char schar; typedef unsigned short ushort; typedef unsigned int uint;
typedef unsigned long ulong;
#ifdef NATIVE
#define DEVICE
#define CONSTANT
#else
#define DEVICE __attribute__((address_space(1)))
#define CONSTANT __attribute__((address_space(2)))
#endif
typedef _Float16 half;
static inline float wf(float x) { return (float)((int)x % 1024); }
static inline half wh(float x) { return (half)((int)x % 32); }
#define TMM(T) static inline T tmin(T x, T y) { return x < y ? x : y; } static inline T tmax(T x, T y) { return x > y ? x : y; }
TMM(uchar) TMM(schar) TMM(ushort) TMM(short) TMM(uint) TMM(int) TMM(ulong) TMM(long)
#define IOPS(T, U, BITS) \
 static inline T dv_##T(T x, T y, int m) { if (y == 0 || ((T)-1 < (T)0 && y == (T)-1)) return x; return m ? (T)(x % y) : (T)(x / y); } \
 static inline T rotl_##T(T x, uint n) { U v = (U)x; n &= BITS - 1; return (T)(U)(n ? (U)((U)(v << n) | (U)(v >> (BITS - n))) : v); } \
 static inline uint pop_##T(T x) { return __builtin_popcountl((ulong)(U)x); } \
 static inline uint clz_##T(T x) { U v = (U)x; return v ? __builtin_clzl((ulong)v) - (64 - BITS) : BITS; } \
 static inline uint ctz_##T(T x) { U v = (U)x; return v ? __builtin_ctzl((ulong)v) : BITS; } \
 static inline T tabs_##T(T x) { return (T)-1 < (T)0 && x < 0 ? (T)(0ul - (ulong)x) : x; } \
 static inline T hmul_##T(T x, T y) { return BITS == 64 ? (T)(((ulong)(uint)x * (ulong)(uint)y) >> 32) : (T)((ulong)((ulong)x * (ulong)y) >> (BITS & 63)); }
IOPS(uchar, uchar, 8) IOPS(schar, uchar, 8) IOPS(ushort, ushort, 16) IOPS(short, ushort, 16)
IOPS(uint, uint, 32) IOPS(int, uint, 32) IOPS(ulong, ulong, 64) IOPS(long, ulong, 64)'''

KHEAD = r'''extern "C" void k(const DEVICE uchar *a, const DEVICE uint *b, DEVICE uint *o, const CONSTANT uint &cref) {
  const uint c = cref; uint h[8] = {0, 0, 0, 0, 0, 0, 0, 0};
  auto fold = [&](uint v) __attribute__((always_inline)) { h[7] = (h[7] ^ v) * 16777619u; };
  auto fold64 = [&](ulong v) __attribute__((always_inline)) { fold((uint)v); fold((uint)(v >> 32)); };
  auto out = [&](int k, uint v) __attribute__((always_inline)) { h[k] = (h[k] ^ v) * 16777619u; };'''

TAIL = r'''extern "C" void k(const DEVICE uchar *a, const DEVICE uint *b, DEVICE uint *o, const CONSTANT uint &c) {
  Prog p{};
  p.a = a; p.b = b; p.o = o; p.c = c;
  p.run();
}'''

# ---------- profile d: memory layouts.  Struct-typed buffer arguments, packed structs on any byte, typed paths with constant and
# computed indices, kept pointers, member and struct copies.  Rules that keep a program free of undefined behaviour and keep the
# translator on its typed paths:
#  - a struct-typed argument (a, b) is only ever touched through its struct type (a byte view of it would hide faults);
#  - padding is never looked at: the checksum reads members, or (casts into o) only the bytes that belong to members;
#  - float and half are only moved as bits; no address of a member that is less aligned than its type.
# Each program has its own set of features (swarm testing).  A translator has several ways to lay out a buffer, and one access that
# needs the most general way (bytes, words) moves the whole buffer there; programs that use everything would never test the others.
FEATURES = dict(vec=.75, vec3=.35, nest=.7, packed=.5, scopy=.45, mcopy=.35, snap=.35, ptr=.6, call=.5, view=.6)
LW = {'uchar': 1, 'schar': 1, 'ushort': 2, 'short': 2, 'uint': 4, 'int': 4, 'ulong': 8, 'long': 8, 'float': 4, 'half': 2}
SPACE = {'device': 'DEVICE ', 'constant': 'CONSTANT ', 'thread': ''}
MIX = '%s = (%s ^ (ulong)(%s)) * 1099511628211ul;'

LHEAD = r"""typedef unsigned char uchar; typedef signed char schar; typedef unsigned short ushort; typedef unsigned int uint;
typedef unsigned long ulong; typedef _Float16 half;
#ifdef NATIVE
#define DEVICE
#define CONSTANT
#else
#define DEVICE __attribute__((address_space(1)))
#define CONSTANT __attribute__((address_space(2)))
#endif
#define INLINE static inline __attribute__((always_inline))"""

def up(x, a): return (x + a - 1) // a * a

def lay(t):
    """(size, alignment), the same for spir64 and x86-64 with AVX2 (static_asserts in every program check it)"""
    if t.k == 's': return LW[t.name], LW[t.name]
    if t.k == 'v': n = LW[t.e] * (4 if t.n == 3 else t.n); return n, n
    if t.k == 'a': n, a = lay(t.e); return n * t.n, a
    return t.size, t.align

def used(t, at=0):
    """byte ranges that belong to members (no padding, not the fourth lane of a 3-vector)"""
    if t.k == 's': return [(at, LW[t.name])]
    if t.k == 'v': return [(at, LW[t.e] * t.n)]
    if t.k == 'a': return [x for i in range(t.n) for x in used(t.e, at + i * lay(t.e)[0])]
    return [x for (_, ft), off in zip(t.fields, t.off) for x in used(ft, at + off)]

def merge(rs):
    out = []
    for a, n in sorted(rs):
        if out and out[-1][0] + out[-1][1] == a: out[-1][1] += n
        else: out.append([a, n])
    return out

def ctext(t, name=''):
    dims = ''
    while t.k == 'a': dims += '[%d]' % t.n; t = t.e
    return ('%s %s%s' % (t.name, name, dims)) if name else t.name + dims

def subobjects(t, steps=()):
    """(steps, type) of the element itself and of every struct and array inside it; a step is a member name or an array length"""
    if t.k not in 'ra': return
    yield steps, t
    if t.k == 'r':
        for n, ft in t.fields: yield from subobjects(ft, steps + (n,))
    elif t.k == 'a':
        yield from subobjects(t.e, steps + (t.n,))

class Root:
    """something that is indexed to reach structs: a buffer, a view, a local array or a kept pointer.  Elements lo..hi are inside."""
    def __init__(s, name, t, space, lo, hi, region, wr, top=0):
        s.name, s.t, s.space, s.lo, s.hi, s.region, s.wr, s.top = name, t, space, lo, hi, region, wr, top

class Layout:
    def __init__(s, seed, small=False):
        s.r = random.Random('layout%d' % seed)
        s.small = small
        s.has = {k: s.r.random() < p for k, p in FEATURES.items()}
        s.structs, s.vecs, s.nid = [], {}, 0

    def nm(s, p):
        s.nid += 1
        return '%s%d' % (p, s.nid)

    # ---------- types
    def vec(s, packed, e):
        n = s.r.choice([2, 3, 3, 4, 4] if s.has['vec3'] else [2, 4, 4])
        if not packed and LW[e] * (4 if n == 3 else n) > 16: n = 2      # the buffers are only 16-byte aligned on the host
        s.vecs['%s%d' % (e, n)] = (e, n)
        return V(e, n)

    def mkstruct(s, packed, limit):
        r = s.r
        inner = [t for t in s.structs if t.depth < 2] if s.has['nest'] else []
        fields, off, at, al = [], [], 0, 1
        # members of one struct mostly share a scalar type, as the four floats of a point and the floats of its colour do
        main = r.choice(s.scal)
        scal = lambda: main if r.random() < .75 else r.choice(s.scal)
        for _ in range(r.randint(2, 7)):
            k = r.random()
            if k < .27: t = S(scal())
            elif k < .46: t = A(S(scal()), r.choice([2, 3, 3, 4, 5, 7]))
            elif k < .60 and s.has['vec']: t = s.vec(packed, scal())
            elif k < .72 and s.has['vec']: t = A(s.vec(packed, scal()), r.choice([2, 2, 3]))
            elif k < .84 and inner: t = r.choice(inner)
            elif inner: t = A(r.choice(inner), r.choice([2, 2, 3]))
            else: t = S(scal())
            n, a = lay(t)
            if packed: a = 1
            if up(up(at, a) + n, max(al, a)) > limit: continue
            at, al = up(at, a), max(al, a)
            off.append(at); at += n
            fields.append(('m%d' % len(fields), t))
        if len(fields) < 2: return
        depth = 1 + max([0] + [x.depth for _, t in fields for x in [t.e if t.k == 'a' else t] if x.k == 'r'])
        s.structs.append(Ty('r', s.nm('P' if packed else 'S'), fields=fields, off=off, packed=packed, size=up(at, al), align=al, depth=depth))

    def mktypes(s):
        r = s.r
        ints = r.sample(INTS, r.randint(3, 8))
        s.scal = ints + (['float', 'half'] if r.random() < .3 else [])
        want = r.randint(2, 3 if s.small else 5)
        while len(s.structs) < want:
            first = not s.structs
            s.mkstruct(s.has['packed'] and r.random() < .45, r.choice([16, 24]) if first else r.choice([42, 42, 42, 64, 128]))

    def pick(s, limit):
        """a struct of at most limit bytes: the more members the likelier, and the small ones twice (more elements fit)"""
        c = [t for t in s.structs if t.size <= limit]
        w = c + [t for t in c if t.size <= 42]
        return s.r.choices(w, [len(t.fields) for t in w])[0]

    # ---------- indices and paths
    def rt(s, ctx):
        r = s.r
        k = r.randint(0, 5)
        if k == 0: return 'c'
        if k == 1: return 'c + %du' % r.randint(1, 9)
        if k == 2: return 'c * %du + %du' % (r.choice([3, 5, 7]), r.randint(0, 9))
        if k == 3: return '(uint)(%s >> %d)' % (r.choice(ctx['z']), r.choice([0, 7, 29, 40]))
        if ctx['rv']: return r.choice(ctx['rv'])
        return 'c'

    def index(s, ctx, lo, hi):
        """an index in lo..hi (lo <= 0 <= hi): constant, computed, or a constant plus a computed step"""
        r = s.r
        k = r.random()
        if lo == hi or k < .58:
            if hi >= 1 and r.random() < .75: return str(r.randint(1, hi))
            return str(r.randint(lo, hi))
        if k < .85:
            if lo == 0: return '(%s) %% %du' % (s.rt(ctx), hi + 1)
            return '(int)((%s) %% %du) - %d' % (s.rt(ctx), hi - lo + 1, -lo)
        return '%d + (int)((%s) & 1u)' % (r.randint(lo, hi - 1), s.rt(ctx))

    def walk(s, ctx, e, t):
        """extend the path e of type t down to a scalar or a whole vector"""
        r = s.r
        while True:
            if t.k == 'r':
                n, t = r.choice(t.fields)
                e += '.' + n
            elif t.k == 'a':
                e += '[%s]' % s.index(ctx, 0, t.n - 1)
                t = t.e
            elif t.k == 'v' and r.random() < .65:
                i = r.randrange(t.n)
                e += '.' + 'xyzw'[i] if r.random() < .7 else '[%s]' % s.index(ctx, 0, t.n - 1)
                return e, S(t.e)
            else:
                return e, t

    def element(s, ctx, root):
        r = s.r
        j = s.index(ctx, root.lo, root.hi)
        if j == '0' and r.random() < .4: return '(*%s)' % root.name
        return '%s[%s]' % (root.name, j)

    def steps(s, ctx, e, steps):
        for x in steps:
            e += '.' + x if isinstance(x, str) else '[%s]' % s.index(ctx, 0, x - 1)
        return e

    def leaf(s, ctx, wr=False):
        """(expr, type, space) of a random scalar or vector in memory, or None"""
        r = s.r
        ms = [m for m in ctx['mptrs'] if m.wr or not wr]
        rs = [x for x in ctx['roots'] if x.wr or not wr]
        if ms and (not rs or r.random() < .2):
            m = r.choice(ms)
            j = s.index(ctx, m.lo, m.hi)
            e = '(*%s)' % m.name if j == '0' else '%s[%s]' % (m.name, j)
            return s.walk(ctx, e, m.t)
        if not rs: return None
        args = [x for x in rs if x.region in ('a', 'b')]      # most accesses go through the struct-typed arguments
        root = r.choice(args if args and r.random() < .6 else rs)
        return s.walk(ctx, s.element(ctx, root), root.t)

    # ---------- values
    def scalar(s, ctx, t):
        r = s.r
        k = r.randint(0, 4)
        if k == 0: x = '%s + %du' % (r.choice(ctx['z']), r.randint(0, 1000))
        elif k == 1: x = 'c * %du + %du' % (r.choice([1, 3, 257, 1000003]), r.randint(0, 2**31))
        elif k == 2: x = '%dul' % r.choice([0, 1, 127, 128, 255, 32768, 65535, 0x80000000, 2**64 - 1, r.randint(0, 2**64 - 1)])
        else:
            p = s.leaf(ctx)
            if p and p[1].k == 's': x = '%s ^ %du' % (s.bits(p[0], p[1].name), r.randint(0, 99))
            else: x = '%s >> %d' % (r.choice(ctx['z']), r.randint(0, 60))
        if t == 'float': return '__builtin_bit_cast(float, (uint)(%s) & 0xbfffffffu)' % x
        if t == 'half': return '__builtin_bit_cast(half, (ushort)((uint)(%s) & 0xbfffu))' % x
        return '(%s)(%s)' % (t, x)

    def bits(s, e, t):
        if t == 'float': return '__builtin_bit_cast(uint, %s)' % e
        if t == 'half': return '__builtin_bit_cast(ushort, %s)' % e
        return '(%s)' % e

    def value(s, ctx, t):
        r = s.r
        if t.k == 's': return s.scalar(ctx, t.name)
        k = r.random()
        if k < .35:
            for _ in range(8):
                p = s.leaf(ctx)
                if p and p[1].k == 'v' and p[1].name == t.name: return p[0]
        return '(%s){%s}' % (t.name, ', '.join(s.scalar(ctx, t.e) for _ in range(t.n)))

    def fold(s, ctx, ind, e, t):
        z = s.r.choice(ctx['z'])
        if t.k == 's': return [ind + MIX % (z, z, s.bits(e, t.name))]
        v = s.nm('t')
        return ['%s{ %s %s = %s; %s }' % (ind, t.name, v, e, ' '.join(MIX % (z, z, s.bits('%s.%s' % (v, c), t.e)) for c in 'xyzw'[:t.n]))]

    # ---------- statements
    def load(s, ctx, ind):
        p = s.leaf(ctx)
        return s.fold(ctx, ind, *p) if p else []

    def store(s, ctx, ind):
        r = s.r
        p = s.leaf(ctx, True)
        if not p: return []
        e, t = p
        if t.k == 's' and t.name in ('uchar', 'ushort', 'uint', 'ulong') and r.random() < .15:
            return ['%s%s %s= %s;' % (ind, e, r.choice('+^|&'), s.scalar(ctx, t.name))]
        return ['%s%s = %s;' % (ind, e, s.value(ctx, t))]

    def copy(s, ctx, ind):
        """a whole struct, a member struct or a member array, from any memory to writable memory"""
        r = s.r
        ws = [x for x in ctx['roots'] if x.wr]
        if not ws: return []
        dst = r.choice(ws)
        c = [(st, u) for st, u in subobjects(dst.t) if s.has['mcopy' if st else 'scopy']]
        if not c: return []
        steps, t = r.choice(c)
        key = ctext(t)
        src = [(x, st) for x in ctx['roots'] for st, u in subobjects(x.t) if ctext(u) == key]
        sr, st = r.choice(src)
        other = [(x, y) for x, y in src if x.region != dst.region]
        if other and r.random() < .6: sr, st = r.choice(other)
        d = s.steps(ctx, s.element(ctx, dst), steps)
        v = s.steps(ctx, s.element(ctx, sr), st)
        if dst.space == 'thread' and sr.space == 'thread' and t.k == 'r' and r.random() < .5: return ['%s%s = %s;' % (ind, d, v)]
        f = 'memmove' if sr.region == dst.region else 'memcpy'
        return ['%s__builtin_%s(&%s, &%s, sizeof(%s));' % (ind, f, d, v, key)]

    def snapshot(s, ctx, ind):
        """a whole struct or member array into a local of its own, then loads from it"""
        r = s.r
        x = r.choice(ctx['roots'])
        steps, t = r.choice(list(subobjects(x.t)))
        v = s.nm('y')
        out = ['%s%s; __builtin_memcpy(&%s, &%s, sizeof %s);' % (ind, ctext(t, v), v, s.steps(ctx, s.element(ctx, x), steps), v)]
        for _ in range(r.randint(1, 3)):
            out += s.fold(ctx, ind, *s.walk(ctx, v, t))
        return out

    def newptr(s, ctx, ind):
        r = s.r
        x = r.choice(ctx['roots'])
        q = 'const ' if not x.wr else ''
        if r.random() < .6:          # to an element
            n = x.hi - x.lo
            k = s.index(ctx, x.lo, x.hi)
            m = re.match(r'-?\d+$', k)
            m2 = re.match(r'(-?\d+) \+ ', k)
            if m: a = b = int(k)
            elif m2: a, b = int(m2.group(1)), int(m2.group(1)) + 1
            else: a, b = x.lo, x.hi
            p = s.nm('p')
            ctx['roots'].append(Root(p, x.t, x.space, x.lo - a, x.hi - b, x.region, x.wr, x.top))
            return ['%s%s%s%s *%s = %s + (%s);' % (ind, q, SPACE[x.space], x.t.name, p, x.name, k)]
        # to a member: an element of a member array (kept inside that array), or a member struct
        c = []
        def find(t, steps, off, al):
            if t.k == 'r':
                for (n, ft), o in zip(t.fields, t.off): find(ft, steps + (n,), off + o, al)
            elif t.k == 'a':
                e = t.e
                # an address is only taken where it is aligned for its type, at every element
                if al >= lay(e)[1] and off % lay(e)[1] == 0 and e.k != 'a': c.append((steps, e, t.n))
                find(e, steps + (t.n,), off, al if lay(e)[0] % al == 0 else 1)
            if t.k == 'r' and steps and al >= t.align and off % t.align == 0: c.append((steps, t, 1))
        find(x.t, (), 0, x.t.align)
        if not c: return []
        steps, t, n = r.choice(c)
        e = s.steps(ctx, s.element(ctx, x), steps)
        k = r.randrange(n)
        if n > 1: e += '[%d]' % k
        else: k = 0
        p = s.nm('q')
        new = Root(p, t, x.space, -k, n - 1 - k, x.region, x.wr)
        ctx['roots' if t.k == 'r' else 'mptrs'].append(new)
        return ['%s%s%s%s *%s = &%s;' % (ind, q, SPACE[x.space], t.name, p, e)]

    def move(s, ctx, ind):
        r = s.r
        ps = [x for x in ctx['roots'] + ctx['mptrs'] if x.name[0] in 'pq']
        if not ps: return []
        p = r.choice(ps)
        how = []
        if p.hi >= 1: how += ['up', 'step']
        if p.lo <= -1: how += ['down', 'back']
        if not how: return []
        h = r.choice(how)
        if h == 'up':
            k = r.randint(1, p.hi); p.lo -= k; p.hi -= k
            return ['%s%s;' % (ind, '++%s' % p.name if k == 1 and r.random() < .5 else '%s += %d' % (p.name, k))]
        if h == 'down':
            k = r.randint(1, -p.lo); p.lo += k; p.hi += k
            return ['%s%s;' % (ind, '--%s' % p.name if k == 1 and r.random() < .5 else '%s -= %d' % (p.name, k))]
        if h == 'step':
            k = r.randint(1, p.hi); p.hi -= k
            return ['%s%s += (%s) %% %du;' % (ind, p.name, s.rt(ctx), k + 1)]
        k = r.randint(1, -p.lo); p.lo += k
        return ['%s%s -= (%s) %% %du;' % (ind, p.name, s.rt(ctx), k + 1)]

    def call(s, ctx, ind):
        r = s.r
        c = []
        for f in s.funcs:
            for x in ctx['roots'] + ctx['mptrs']:
                if x.t.name == f['t'].name and x.space == f['space'] and (x.wr or not f['wr']) and x.hi - x.lo + 1 >= f['need']:
                    c.append((f, x))
        if not c: return []
        f, x = r.choice(c)
        k = s.index(ctx, x.lo, x.hi - f['need'] + 1) if x.hi - f['need'] + 1 >= 0 else str(x.lo)
        z = r.choice(ctx['z'])
        return ['%s%s = (%s ^ %s(%s + (%s), (%s) & 1u, c)) * 1099511628211ul;' % (ind, z, z, f['name'], x.name, k, s.rt(ctx))]

    def function(s, t, space, wr):
        """reads (and writes) elements 0..need-1 behind a pointer; i is 0 or 1"""
        r = s.r
        need = r.randint(1, 3)
        name = s.nm('f')
        ctx = dict(roots=[], mptrs=[], rv=['i'], z=['w0', 'w1'])
        root = Root('p', t, space, 0, need - 1, 'p', wr)
        (ctx['roots'] if t.k == 'r' else ctx['mptrs']).append(root)
        body = []
        for _ in range(r.randint(2, 6)):
            k = r.random()
            if wr and k < .35: body += s.store(ctx, '  ')
            elif wr and k < .45 and t.k == 'r': body += s.copy(ctx, '  ')
            elif need >= 2 and k < .65:          # the pointer's own element plus the step i
                e = 'p[i + %d]' % r.randint(0, need - 2)
                body += s.fold(ctx, '  ', *s.walk(ctx, e, t))
            else: body += s.load(ctx, '  ')
        attr = 'INLINE' if r.random() < .8 else 'static __attribute__((noinline))'
        src = ['%s ulong %s(%s%s%s *p, uint i, uint c) {' % (attr, name, '' if wr else 'const ', SPACE[space], t.name), '  ulong w0 = i, w1 = c;'] + body + ['  return w0 * 31ul + w1;', '}']
        s.funcs.append(dict(name=name, t=t, space=space, wr=wr, need=need))
        return src

    def block(s, ctx, ind, depth, n):
        r = s.r
        out = []
        keep = len(ctx['roots']), len(ctx['mptrs'])
        for _ in range(n):
            k = r.random()
            if k < .27: out += s.load(ctx, ind)
            elif k < .53: out += s.store(ctx, ind)
            elif k < .65: out += s.copy(ctx, ind) or s.store(ctx, ind)
            elif k < .69: out += s.snapshot(ctx, ind) if s.has['snap'] else s.load(ctx, ind)
            elif k < .77: out += s.newptr(ctx, ind) if s.has['ptr'] else s.load(ctx, ind)
            elif k < .83 and depth == 0: out += s.move(ctx, ind) or s.store(ctx, ind)     # outside blocks only, so that the range is known
            elif k < .91: out += s.call(ctx, ind) or s.load(ctx, ind)
            elif k < .96 and depth < 2:
                out.append('%sif ((%s) & %du) {' % (ind, s.rt(ctx), r.choice([1, 2])))
                out += s.block(ctx, ind + ' ', depth + 1, r.randint(1, 4))
                if r.random() < .5:
                    out.append(ind + '} else {')
                    out += s.block(ctx, ind + ' ', depth + 1, r.randint(1, 4))
                out.append(ind + '}')
            elif depth < 2:
                i = s.nm('i')
                nn = r.randint(2, 4)
                out.append('%sfor (uint %s = 0; %s < %s; ++%s) {' % (ind, i, i, '%du' % nn if r.random() < .7 else '1u + (c & 3u)', i))
                ctx['rv'].append(i)
                out += s.block(ctx, ind + ' ', depth + 1, r.randint(1, 4))
                ctx['rv'].pop()
                out.append(ind + '}')
            else: out += s.load(ctx, ind)
        del ctx['roots'][keep[0]:], ctx['mptrs'][keep[1]:]
        return out

    def every(s, e, t, ind, salt, leaf):
        """a statement for every scalar below e, arrays as loops"""
        if t.k == 'r':
            return [x for n, (fn, ft) in enumerate(t.fields) for x in s.every('%s.%s' % (e, fn), ft, ind, '%s + %d' % (salt, 17 * n + 1), leaf)]
        if t.k == 'v':
            return [x for n, c in enumerate('xyzw'[:t.n]) for x in leaf('%s.%s' % (e, c), t.e, ind, '%s + %d' % (salt, 5 * n))]
        if t.k == 'a':
            j = s.nm('j')
            return ['%sfor (uint %s = 0; %s < %du; ++%s) {' % (ind, j, j, t.n, j)] + s.every('%s[%s]' % (e, j), t.e, ind + ' ', '%s + %s * 29u' % (salt, j), leaf) + [ind + '}']
        return leaf(e, t.name, ind, salt)

    def fill(s, ctx, root, n):
        def put(e, t, ind, salt):
            x = '(i%s * 2654435761u) ^ ((%s) * 40503u) ^ (c * 977u)' % (root.name, salt)
            if t == 'float': return ['%s%s = __builtin_bit_cast(float, (%s) & 0xbfffffffu);' % (ind, e, x)]
            if t == 'half': return ['%s%s = __builtin_bit_cast(half, (ushort)((%s) & 0xbfffu));' % (ind, e, x)]
            if LW[t] == 8: return ['%s%s = (%s)((ulong)(%s) * 0x9e3779b97f4a7c15ul);' % (ind, e, t, x)]
            return ['%s%s = (%s)((%s) >> %d);' % (ind, e, t, x, 32 - 8 * LW[t] if LW[t] < 4 else 3)]
        i = 'i' + root.name
        return ['  for (uint %s = 0; %s < %du; ++%s) {' % (i, i, n, i)] + s.every('%s[%s]' % (root.name, i), root.t, '    ', '7', put) + ['  }']

    def check(s, ctx, root, n):
        """fold every member of every element; the element index is a constant or a computed one"""
        r = s.r
        def get(e, t, ind, salt):
            z = ctx['z'][len(e) % 4]
            return [ind + MIX % (z, z, s.bits(e, t))]
        out = []
        for i in range(n):
            j = str(i) if r.random() < .6 else '(c + %du) %% %du' % (i, n)
            out += s.every('%s[%s]' % (root.name, j), root.t, '  ', '0', get)
        return out

    def program(s):
        r = s.r
        s.mktypes()
        roots, pre, post, ksig, params = [], [], [], [], []
        ctx = dict(roots=roots, mptrs=[], rv=[], z=['z0', 'z1', 'z2', 'z3'])
        # the two struct-typed arguments, 256 bytes each
        for idx, name in enumerate('ab'):
            t = s.pick(128)
            n = min(6, 256 // t.size)
            const = r.random() < (.25 if name == 'a' else .3)
            wr = name == 'b' and not const
            space = 'constant' if const else 'device'
            params.append('%s%s%s *%s' % ('' if wr else 'const ', SPACE[space], t.name, name))
            ksig.append('// KSIG %d %d %d %d %s %s' % (idx, 2 if const else 1, t.size, t.align, t.name, 'read_write' if wr else 'read'))
            x = Root(name, t, space, 0, n - 1, name, wr, n)
            roots.append(x)
            if wr: pre += s.fill(ctx, x, n)
            post.append(x)          # every member of every element is read at the end, of the read-only ones too
        # casts into the result buffer (bytes 32..1023), filled through uchar
        views = r.choice([1, 1, 2]) if s.has['view'] else 0
        raw = []
        if views:
            pre.append('  DEVICE uchar *ob = (DEVICE uchar *)o;')
            pre.append('  for (uint i = 32u; i < 1024u; i++) ob[i] = (uchar)(i * 37u + c * 11u + 5u);')
        for i in range(views):
            t = s.pick(128)
            at = 32 + i * 496 + (r.randint(0, 9) if t.packed or t.align == 1 else t.align * r.randint(0, 2))
            if not (t.packed or t.align == 1): at = up(at, t.align)
            n = min(6, (32 + (i + 1) * 496 - at) // t.size)
            name = 'v%d' % i
            pre.append('  DEVICE %s *%s = (DEVICE %s *)(ob + %d);' % (t.name, name, t.name, at))
            roots.append(Root(name, t, 'device', 0, n - 1, 'o%d' % i, True, n))
            raw += [(at + e * t.size + a, k) for e in range(n) for a, k in used(t)]
        # locals
        for i in range(r.choice([1, 1, 1, 2])):
            t = s.pick(128)
            n = min(r.randint(2, 6), max(2, 512 // t.size))
            name = 'l%d' % i
            pre.append('  %s %s[%d]; __builtin_memset(%s, 0, sizeof %s);' % (t.name, name, n, name, name))
            x = Root(name, t, 'thread', 0, n - 1, name, True, n)
            roots.append(x)
            same = [y for y in roots[:2] if y.t.name == t.name]
            if same and s.has['scopy'] and r.random() < .5:
                pre.append('  __builtin_memcpy(%s, %s, sizeof(%s) * %du);' % (name, same[0].name, t.name, min(n, same[0].hi + 1)))
            else:
                pre += s.fill(ctx, x, n)
            post.append(x)
        # functions
        s.funcs, funcs = [], []
        for _ in range(r.randint(1, 1 if s.small else 4) if s.has['call'] else 0):
            x = r.choice(roots)
            if r.random() < .2:
                c = [ft.e for _, ft in x.t.fields if ft.k == 'a' and ft.e.k == 's']
                if c and not x.t.packed:
                    funcs += s.function(r.choice(c), x.space, x.wr)
                    continue
            funcs += s.function(x.t, x.space, x.wr and r.random() < .7)
        body = s.block(ctx, '  ', 0, r.randint(4, 12) if s.small else r.randint(10, 40))
        end = []
        for x in post: end += s.check(ctx, x, x.top)
        for a, k in merge(raw):
            z = ctx['z'][a % 4]
            end.append('  for (uint i = %du; i < %du; i++) %s' % (a, a + k, MIX % (z, z, 'ob[i]')))
        o = ksig + [LHEAD]
        for name, (e, n) in sorted(s.vecs.items()):
            o.append('typedef %s %s __attribute__((ext_vector_type(%d)));' % (e, name, n))
        for t in s.structs:
            o.append('struct %s%s {' % ('__attribute__((packed)) ' if t.packed else '', t.name))
            o += ['  %s;' % ctext(ft, n) for n, ft in t.fields]
            o.append('};')
            o.append('static_assert(sizeof(%s) == %d && alignof(%s) == %d, "");' % (t.name, t.size, t.name, t.align))
            o.append('static_assert(%s, "");' % ' && '.join('__builtin_offsetof(%s, %s) == %d' % (t.name, n, off) for (n, _), off in zip(t.fields, t.off)))
        o += funcs
        o.append('extern "C" void k(%s, DEVICE uint *o, const CONSTANT uint &cref) {' % ', '.join(params))
        o.append('  const uint c = cref;')
        o.append('  ulong z0 = c, z1 = 1, z2 = 2, z3 = 3;')
        o += pre + body + end
        o += ['  o[%d] = (uint)(z%d%s);' % (i, i // 2, ' >> 32' if i & 1 else '') for i in range(8)]
        o.append('}')
        return '\n'.join(o) + '\n'

if __name__ == '__main__':
    print(Gen(int(sys.argv[1]), sys.argv[2], len(sys.argv) > 3).program(), end='')

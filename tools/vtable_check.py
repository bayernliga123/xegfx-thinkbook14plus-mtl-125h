#!/usr/bin/env python3
# Usage: tools/vtable_check.py <kext binary> <subclass> <kernel class> : slot by slot, the subclass's vtable must hold what the
# kernel class's vtable holds, or a function of the subclass itself that has the same name and arguments. Reads the
# kernel file on disk, no kernel collection. A slot that differs otherwise means the SDK header and the kernel disagree.
import bisect, struct, subprocess, sys
kext, sub, base = sys.argv[1:4]
KERNEL = "/System/Library/Kernels/kernel"
def load(p):
    b = open(p, "rb").read(); n, = struct.unpack_from("<I", b, 16); o = 32; segs = []; c = {}
    for _ in range(n):
        cmd, sz = struct.unpack_from("<II", b, o)
        if cmd == 0x19: segs.append(struct.unpack_from("<QQQQ", b, o + 24))
        elif cmd == 2: c["sym"] = struct.unpack_from("<IIII", b, o + 8)
        elif cmd == 0xb: c["dy"] = struct.unpack_from("<18I", b, o + 8)
        o += sz
    so, ns, st, _ = c["sym"]; syms = []
    for i in range(ns):
        x, t, s, d, v = struct.unpack_from("<IBBHQ", b, so + 16 * i)
        if t & 0xe0: syms.append((None, None)); continue
        syms.append((b[st + x:b.index(b"\0", st + x)].decode(), v if t & 0xe else None))
    return b, segs, syms, c
def at(b, segs, va):
    for v, vs, fo, fs in segs:
        if v <= va < v + fs: return struct.unpack_from("<Q", b, fo + va - v)[0]
    return 0
def table(p, cls):
    b, segs, syms, c = load(p); names = {}; [names.setdefault(v, []).append(n) for n, v in syms if v]
    ext = {}
    if "dy" in c:
        eo, en = c["dy"][14], c["dy"][15]; first = segs[0][0]
        for i in range(en):
            a, w = struct.unpack_from("<II", b, eo + 8 * i)
            if w >> 27 & 1: ext[a] = ext[a + first] = syms[w & 0xffffff][0]
    s = f"__ZTV{len(cls)}{cls}"; va = next(v for n, v in syms if n == s and v); out = []; starts = sorted(v for n, v in syms if v)
    end = starts[bisect.bisect_right(starts, va)]; a = va + 16
    while a < end:
        if a in ext: out.append([ext[a]])
        else:
            v = at(b, segs, a)
            if not v: break
            out.append(names.get(v, [hex(v)]))
        a += 8
    return out
KSYM = {n for n, v in load(KERNEL)[2] if n and v}
k, x = table(KERNEL, base), table(kext, sub); strip = lambda n, c: n.replace(f"{len(c)}{c}", "", 1)
bad = own = 0
for i in range(max(len(k), len(x))):
    a, b = k[i] if i < len(k) else [], x[i] if i < len(x) else []
    if set(a) & set(b): continue
    if any(strip(n, sub) == strip(m, base) and n != strip(n, sub) for n in b for m in a): own += 1; print(f"  slot {i} own: {b[0]}"); continue
    # an entry the header does not know is overridden: it names an older ancestor's function, which the loader replaces
    # with the kernel class's own (never allowed for a reserved slot)
    if b and b[0] in KSYM and a and not any("_RESERVED" in m for m in a) and b[0].split("Descriptor", 1)[-1] == a[0].split("Descriptor", 1)[-1]: print(f"  slot {i} left to the loader: {b[0]} -> {a[0]}"); continue
    bad += 1; print(f"  slot {i} DIFFERS: kernel {a} kext {b}")
print(f"{'FAIL' if bad or not k else 'PASS'} {len(k)} kernel slots, {len(x)} kext slots, {own} own, {bad} differ"); sys.exit(bool(bad or not k))

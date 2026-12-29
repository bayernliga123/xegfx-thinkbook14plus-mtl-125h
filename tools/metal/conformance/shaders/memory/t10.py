def _b(n):
    return (n * 2654435761) & 0xFFFFFFFF

def _byte(off):
    return (_b(off // 4) >> ((off % 4) * 8)) & 0xFF

def _u16(off):
    return _byte(off) | (_byte(off + 1) << 8)

def _load_u4(off):
    lo = _u16(off) | (_u16(off + 2) << 16)
    hi = _u16(off + 4) | (_u16(off + 6) << 16)
    return (lo ^ ((hi * 3) & 0xFFFFFFFF)) & 0xFFFFFFFF

def want(c, i):
    z8 = _b(8) & 7
    acc = _load_u4(8)
    off = ((c + (i & 3)) & 3) * 8 + z8
    for _ in range(4):
        acc = (((acc * 5) & 0xFFFFFFFF) ^ _load_u4(off)) & 0xFFFFFFFF
        off += 8
    return acc

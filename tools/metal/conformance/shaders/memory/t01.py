def _b(n):
    return (n * 2654435761) & 0xFFFFFFFF

def _byte(off):
    return (_b(off // 4) >> ((off % 4) * 8)) & 0xFF

def _u16(off):
    return _byte(off) | (_byte(off + 1) << 8)

def _u32(off):
    return _byte(off) | (_byte(off + 1) << 8) | (_byte(off + 2) << 16) | (_byte(off + 3) << 24)

def want(c, i):
    z = _b(8) & 7
    off4 = ((i + c) & 7) * 8 + z
    lo0 = _u16(off4) | (_u16(off4 + 2) << 16)
    hi0 = _u16(off4 + 4) | (_u16(off4 + 6) << 16)

    qoff = ((((i ^ c) & 3) + 2) * 8 + z) - 8
    lo1 = _u16(qoff) | (_u16(qoff + 2) << 16)
    hi1 = _u16(qoff + 4) | (_u16(qoff + 6) << 16)

    off1 = (((i * 3 + c) & 15) * 4) + (_b(8) & 3)
    uw = _u32(off1)

    res = ((lo0 ^ ((hi0 * 3) & 0xFFFFFFFF)) + (lo1 ^ hi1) + uw) & 0xFFFFFFFF
    return res

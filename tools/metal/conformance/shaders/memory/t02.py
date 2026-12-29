def _b(n):
    return (n * 2654435761) & 0xFFFFFFFF

def _byte(off):
    return (_b(off // 4) >> ((off % 4) * 8)) & 0xFF

def _u16(off):
    return _byte(off) | (_byte(off + 1) << 8)

def _u32(off):
    return _byte(off) | (_byte(off + 1) << 8) | (_byte(off + 2) << 16) | (_byte(off + 3) << 24)

def want(c, i):
    idx = _b(_b(i & 7) & 7) & 7
    z8 = _b(8) & 7
    z4 = _b(8) & 3

    off4 = ((idx + c) & 7) * 8 + z8
    w0 = _u16(off4) | (_u16(off4 + 2) << 16)
    w1 = _u16(off4 + 4) | (_u16(off4 + 6) << 16)

    off2 = ((idx + i + c) & 15) * 4 + z4
    w2 = _u16(off2) | (_u16(off2 + 2) << 16)

    off1 = ((idx ^ i) & 15) * 4 + z4
    w3 = _u32(off1)

    return ((w0 ^ w1) + (w2 ^ w3) + idx) & 0xFFFFFFFF

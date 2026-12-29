def _b(n):
    return (n * 2654435761) & 0xFFFFFFFF

def _byte(off):
    return (_b(off // 4) >> ((off % 4) * 8)) & 0xFF

def _u16(off):
    return _byte(off) | (_byte(off + 1) << 8)

def _u32(off):
    return _byte(off) | (_byte(off + 1) << 8) | (_byte(off + 2) << 16) | (_byte(off + 3) << 24)

_KTAB = [
    (0x11223344, 0x55),
    (0x66778899, 0xAA),
    (0xBBCCDDEE, 0xFF),
    (0x13579BDF, 0x24),
]

def want(c, i):
    o1 = c + (i & 3) * 14
    a1 = _byte(o1)
    v1_0 = _u32(o1 + 1)
    v1_1 = _u32(o1 + 5)
    v1_2 = _u32(o1 + 9)
    z1 = _byte(o1 + 13)
    r1 = ((v1_0 ^ v1_1 ^ v1_2) + a1 + (z1 << 8)) & 0xFFFFFFFF

    o2 = c + (i & 7) * 8
    a2 = _byte(o2)
    v2_0 = _u16(o2 + 1)
    v2_1 = _u16(o2 + 3)
    v2_2 = _u16(o2 + 5)
    z2 = _byte(o2 + 7)
    r2 = ((v2_0 | (v2_1 << 16)) ^ ((v2_2 + a2 + (z2 << 16)) & 0xFFFFFFFF)) & 0xFFFFFFFF

    ta_x, ta_y = _KTAB[(i + c) & 3]
    tb_x, tb_y = _KTAB[(c & 1) + 1]
    t_a = (ta_x ^ (ta_y << 24)) & 0xFFFFFFFF
    t_b = (tb_x ^ (tb_y << 24)) & 0xFFFFFFFF
    return (r1 + (r2 ^ t_a ^ t_b)) & 0xFFFFFFFF

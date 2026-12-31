def _b(n):
    return (n * 2654435761) & 0xFFFFFFFF

def _byte(off):
    return (_b(off // 4) >> ((off % 4) * 8)) & 0xFF

def _u16(off):
    return _byte(off) | (_byte(off + 1) << 8)

def _u32(off):
    return _byte(off) | (_byte(off + 1) << 8) | (_byte(off + 2) << 16) | (_byte(off + 3) << 24)

def want(c, i):
    o5 = c + (i & 7) * 5
    s5_x = _u32(o5)
    s5_y = _byte(o5 + 4)

    o9 = c + (i & 3) * 9
    s9_tag = _byte(o9)
    s9_a = _u32(o9 + 1)
    s9_b = _u32(o9 + 5)

    o14 = c * 2 + (i & 3) * 14
    s14_a = _byte(o14)
    s14_b = _u16(o14 + 2)
    s14_c = _u32(o14 + 4)
    s14_d = _u32(o14 + 8)
    s14_e = _u16(o14 + 12)

    ov = c + (i & 3) * 10
    lv_x = _u32(ov + 1)
    lv_y = _u32(ov + 5)

    r0 = (s5_x ^ ((s5_y * 17) & 0xFFFFFFFF)) & 0xFFFFFFFF
    r1 = (((s9_a + s9_b) & 0xFFFFFFFF) ^ s9_tag) & 0xFFFFFFFF
    r2 = ((s14_c ^ ((s14_d * 3) & 0xFFFFFFFF)) + (s14_b << 8) + s14_a + s14_e) & 0xFFFFFFFF
    r3 = (lv_x ^ ((lv_y * 5) & 0xFFFFFFFF)) & 0xFFFFFFFF
    return (r0 + r1 + r2 + r3) & 0xFFFFFFFF

def _b(n):
    return (n * 2654435761) & 0xFFFFFFFF

def want(c, i):
    bits0 = (0x3C00 | ((_b(i + c) ^ (i * 19)) & 0x03FF)) & 0xFFFF
    bits1 = (0x4000 | ((_b(i + c + 1) >> 8) & 0x03FF)) & 0xFFFF
    bits2 = (0x4400 | ((_b(i + c + 2) >> 16) & 0x03FF)) & 0xFFFF

    lv = bits0
    lb = bits1 & 0xFF
    ls = bits2
    v1 = bits2
    a1 = bits0
    su = bits2

    fbits = (0x3F800000 | (_b(i + c + 4) & 0x007FFFFF)) & 0xFFFFFFFF
    tv_x = fbits
    tv_y = _b(i + 1)

    res = ((lv | (v1 << 16))
           ^ ((lb + (a1 << 8)) & 0xFFFFFFFF)
           ^ (ls | (su << 16))
           ^ ((tv_x + tv_y) & 0xFFFFFFFF)) & 0xFFFFFFFF
    out_hi = (0x3C00 | ((res >> 16) & 0x03FF)) & 0xFFFF
    out_lo = res & 0xFFFF
    return ((out_hi << 16) | out_lo) & 0xFFFFFFFF

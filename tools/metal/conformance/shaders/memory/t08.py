def _b(n):
    return (n * 2654435761) & 0xFFFFFFFF

def _byte(off):
    return (_b(off // 4) >> ((off % 4) * 8)) & 0xFF

def _u16(off):
    return _byte(off) | (_byte(off + 1) << 8)

def _tex(t, x, y):
    return 1000 * (t + 1) + 8 * y + x

def want(c, i):
    acc_tag = i & 0xFF
    acc_h = [0, 0, 0]
    acc_tail = 0
    s = 0
    for step in range(4):
        off = ((i & 3) * 9) + (step * 9) + c
        tag = _byte(off)
        h = [_u16(off + 1), _u16(off + 3), _u16(off + 5)]
        tail = _u16(off + 7)
        if ((i + step + c) & 1) != 0:
            acc_tag, acc_h, acc_tail = tag, h, tail
            v = (((acc_h[0] | (acc_h[1] << 16)) + acc_h[2] + acc_tail + acc_tag) & 0xFFFFFFFF)
            s = (s ^ v) & 0xFFFFFFFF
        else:
            lane = (i + step) % 3
            v = (((h[lane] << 8) ^ tail ^ tag) & 0xFFFFFFFF)
            s = (s + v) & 0xFFFFFFFF
    tx = _tex(0, i & 7, ((i >> 3) + c) & 7)
    return (((s ^ ((acc_tail * 31) & 0xFFFFFFFF)) + tx) & 0xFFFFFFFF)

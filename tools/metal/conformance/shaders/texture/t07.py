def tex(t, x, y):
    return 1000 * (t + 1) + 8 * y + x


def buf(n):
    return (n * 2654435761) & 0xFFFFFFFF


def want(c, i):
    x, y = i & 7, i >> 3
    tx = 1 if (c & 2) else 0
    ts = [tx, 0, 1]
    tv = tex(ts[(i + c) % 3], x, y)
    q_off = 4 if (c & 1) else 0
    bv = buf(i) ^ buf(i + q_off)
    return (tv + (bv & 0xFFFF)) & 0xFFFFFFFF

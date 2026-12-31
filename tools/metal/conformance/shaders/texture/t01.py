def tex(t, x, y):
    return 1000 * (t + 1) + 8 * y + x


def want(c, i):
    x, y = i & 7, i >> 3
    idx = (c + i) & 1
    if idx == 0:
        q = 8 + tex(0, x, y)
        other = tex(1, x, y)
    else:
        q = 16 + tex(1, x, y) + tex(0, x, y)
        other = tex(0, x, y)
    return (q + other) & 0xFFFFFFFF

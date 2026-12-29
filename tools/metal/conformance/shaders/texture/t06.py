def tex(t, x, y):
    return 1000 * (t + 1) + 8 * y + x


def want(c, i):
    v0 = 1 if (c & 2) else 0
    v1 = 0 if (c == 3) else 1
    p0 = v1 if ((c + i) & 1) else v0
    p1 = v1
    x, y = i & 7, i >> 3
    r0 = tex(p0 if (i & 1) == 0 else p1, x, y)
    r1 = tex(p1 if (i & 1) == 0 else p0, x, y)
    return (r0 + r1 * 10) & 0xFFFFFFFF

def tex(t, x, y):
    return 1000 * (t + 1) + 8 * y + x


def want(c, i):
    x, y = i & 7, i >> 3
    first = tex(1 if ((c + i) & 1) else 0, x, y)
    second = tex(0 if (c & 1) else 1, x, y)
    return (first + second * 10) & 0xFFFFFFFF

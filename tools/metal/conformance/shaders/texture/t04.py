def tex(t, x, y):
    return 1000 * (t + 1) + 8 * y + x


def want(c, i):
    x, y = i & 7, i >> 3
    chosen = 1 if ((c ^ i) & 1) else 0
    vals = [tex(chosen, x, y), tex(chosen, x, y), tex(0, x, y)]
    return (vals[c % 3] + vals[(c + 1) % 3] * 10) & 0xFFFFFFFF

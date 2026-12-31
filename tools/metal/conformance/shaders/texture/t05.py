def tex(t, x, y):
    return 1000 * (t + 1) + 8 * y + x


def want(c, i):
    a, other = 0, 1
    acc = 0
    y = i >> 3
    for step in range(c + 1):
        acc = (acc + tex(a, (i + step) & 7, y) * (step + 1)) & 0xFFFFFFFF
        if ((i + step) & 1) != 0:
            a, other = other, a
    acc = (acc + 8 + tex(a, i & 7, y) * 100 + tex(other, i & 7, y)) & 0xFFFFFFFF
    return acc

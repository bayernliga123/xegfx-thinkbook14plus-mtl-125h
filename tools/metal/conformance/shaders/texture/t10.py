def tex(t, x, y):
    return 1000 * (t + 1) + 8 * y + x


def buf(n):
    return (n * 2654435761) & 0xFFFFFFFF


def eval_rec(tag, bias, primary, csum, secondary, ptr_base, x, y):
    tval = tex(primary if (tag & 1) == 0 else secondary, x, y)
    return (tval + bias + csum + (buf(ptr_base + 1) & 0xFF)) & 0xFFFFFFFF


def want(c, i):
    x, y = i & 7, i >> 3
    recs = [
        (c & 1, 10 + i, 0, 1 + 2 + 3, 1),
        ((c + 1) & 1, 20 + i, 1, 4 + 5 + 6, 0),
    ]
    idx = (c + i) & 1
    a = eval_rec(*recs[idx], c, x, y)
    d = eval_rec(*recs[idx ^ 1], c + 4, x, y)
    return (a + d * 3) & 0xFFFFFFFF

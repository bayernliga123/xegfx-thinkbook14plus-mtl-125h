def _b(n):
    return (n * 2654435761) & 0xFFFFFFFF

def _rec(idx):
    base = idx * 4
    return ([_b(base), _b(base + 1), _b(base + 2)], _b(base + 3))

def want(c, i):
    r = (i + c) & 3
    col = ((i >> 2) + c) & 3
    lane = (i + c) % 3
    from_rows = (_rec(r * 4 + col)[0][lane] ^ _rec(((r + 1) & 3) * 4 + col)[1]) & 0xFFFFFFFF

    def dev_step(pos, k, ln):
        return ((_rec(pos + 1)[1] ^ _rec(pos + k)[0][ln]) + _rec(pos)[0][(ln + 1) % 3]) & 0xFFFFFFFF

    h0 = dev_step(c, 1, lane)
    h1 = dev_step((i & 3) + 1, -1, (lane + 1) % 3)
    return (from_rows + (h0 ^ ((h1 * 3) & 0xFFFFFFFF))) & 0xFFFFFFFF

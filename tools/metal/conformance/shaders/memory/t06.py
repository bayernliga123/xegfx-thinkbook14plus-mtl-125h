def _b(n):
    return (n * 2654435761) & 0xFFFFFFFF

def want(c, i):
    slots = {}
    for s in range(2):
        slot = 2 * i + s
        base = ((i + s * 7) & 7) * 5
        m = [_b(base), _b(base + 1), _b(base + 2), _b(base + 3)]
        tag = (_b(base + 4) ^ ((slot * 13) & 0xFFFFFFFF)) & 0xFFFFFFFF
        slots[slot] = (m, tag)

    s0 = 2 * i + (c & 1)
    s1 = 2 * i + 1
    direct = (slots[s0][0][c] ^ slots[s1][1]) & 0xFFFFFFFF
    h0 = (slots[s0][0][(c + 1) & 3] ^ slots[s0][1]) & 0xFFFFFFFF
    h1 = (slots[s1][0][(i + c) & 3] ^ slots[s1][1]) & 0xFFFFFFFF
    return (direct + (h0 ^ ((h1 * 3) & 0xFFFFFFFF))) & 0xFFFFFFFF

def _b(n):
    return (n * 2654435761) & 0xFFFFFFFF

def want(c, i):
    flat = []
    for idx in range(8):
        base = idx * 5 + (i & 7)
        flat.append(([_b(base), _b(base + 1), _b(base + 2), _b(base + 3)], _b(base + 4)))

    def step_helper(pos, k, lane):
        x = flat[pos + 1][1]
        y = flat[pos + k][0][lane]
        z = flat[pos + 1][0][(lane + 1) & 3]
        return ((x ^ ((y * 3) & 0xFFFFFFFF)) + z) & 0xFFFFFFFF

    v0 = step_helper(c, 1, i & 3)
    v1 = step_helper(0, c, (i + 1) & 3)
    v2 = step_helper(c + 1, -1, (i + 2) & 3)
    row = c & 1
    col0 = (c >> 1) & 1
    v3 = step_helper(row * 4 + col0, 1, (i + 3) & 3)
    return (v0 ^ ((v1 * 5) & 0xFFFFFFFF) ^ v2 ^ ((v3 * 7) & 0xFFFFFFFF)) & 0xFFFFFFFF

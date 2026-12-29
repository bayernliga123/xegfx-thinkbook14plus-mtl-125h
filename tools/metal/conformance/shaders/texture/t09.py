def want(c, i):
    acc = 0
    for step in range(c + 1):
        acc = (acc + 4000 + i + step * 10) & 0xFFFFFFFF
    return acc

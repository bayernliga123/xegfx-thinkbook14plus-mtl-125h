def want(c, i):
    if ((c + i) & 1) == 0:
        return (9000 + c * 100 + i) & 0xFFFFFFFF
    return (7000 + i) & 0xFFFFFFFF

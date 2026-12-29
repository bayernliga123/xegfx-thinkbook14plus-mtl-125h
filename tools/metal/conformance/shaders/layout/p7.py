def want(c,i):
    b=[q*1000+i for q in range(4)]; a=[q*100+i for q in range(4)]
    for q in (0,2,3): b[q]+=c; a[q]^=3
    return b[0]+b[2]*2+b[3]*4+a[0]+3*a[2]+5*b[3]+7*a[1]

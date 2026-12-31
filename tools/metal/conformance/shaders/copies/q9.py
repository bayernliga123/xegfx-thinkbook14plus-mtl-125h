import struct
M=b"".join(struct.pack("<I",(n*2654435761)&0xffffffff) for n in range(8192))
def u(at,f="<I"): return struct.unpack_from(f,M,at)[0]
F=0xffffffff
def sim(c,i,act):
    l=[[(q*10+j+i)&255 for j in range(5)]+[q+50]+[q*20+j for j in range(4)]+[q+90,q+120] for q in range(5)]
    z=act(l)
    for s in l:
        for v in s: z=((z^v)*16777619)&F
    return z
def want(c,i):
    def act(l):
        def f(q,a):
            w=((c^l[q][11])*16777619)&F; w=((w^l[q][5])*16777619)&F; l[q][11]=0; return (a*31+w)&F
        z=c
        for q,a in ((0,c&1),(1+(c&1),(c+9)&1),(4,c&1)): z=((z^f(q,a))*16777619)&F
        l[z%5][6]=(z+434)&255
        return z
    return sim(c,i,act)

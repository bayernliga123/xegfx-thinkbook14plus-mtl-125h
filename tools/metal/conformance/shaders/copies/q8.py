import struct
M=b"".join(struct.pack("<I",(n*2654435761)&0xffffffff) for n in range(8192))
def u(at,f="<I"): return struct.unpack_from(f,M,at)[0]
F=0xffffffff
def sim(c,i,act):
    l=[[q*100+i,q*100+1+i,q*7+1,q*1000,q*1000+1,q*50,q*1000+10,q*1000+11,q*50+1] for q in range(5)]
    A=lambda k:[u(k*36+4*j) for j in range(9)]
    act(l,A); z=c
    for s in l:
        for v in s: z=((z^(v&F))*16777619)&F
    return z
def want(c,i):
    def act(l,A):
        l[2]=A(c+i)
        j=(c+i)&1; l[c]=list(l[c]); l[c][3+3*j:6+3*j]=l[2][0:3]
        l[4]=list(l[4]); l[4][0:3]=l[c][6:9]
    return sim(c,i,act)

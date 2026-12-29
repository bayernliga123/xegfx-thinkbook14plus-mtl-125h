import struct
M=b"".join(struct.pack("<I",(n*2654435761)&0xffffffff) for n in range(4096))
def u(at,f="<I"): return struct.unpack_from(f,M,at)[0]

def want(c,i): return u(i*12+5*((i+c)&1))*5+u(i*12+9,'<B')+u(c*12+10,'<H')

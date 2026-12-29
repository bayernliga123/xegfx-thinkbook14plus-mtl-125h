import struct
M=b"".join(struct.pack("<I",(n*2654435761)&0xffffffff) for n in range(4096))
def u(at,f="<I"): return struct.unpack_from(f,M,at)[0]

def want(c,i): return 42+c if i==0 else u(4) if i==1 else u(i*16)

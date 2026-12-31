import struct
M=b"".join(struct.pack("<I",(n*2654435761)&0xffffffff) for n in range(8192))
def u(at,f="<I"): return struct.unpack_from(f,M,at)[0]
F=0xffffffff
def sim(c,i,act):
    l=[dict(m0=[(q*100+j+i)&65535 for j in range(5)],m1=q*7+1,m2=[q,q+1,q+2],m3=[(q*200+j*3+i)&65535 for j in range(7)],m4=q*9+5) for q in range(5)]
    A=lambda k: dict(m0=[u(k*40+2*j,"<H") for j in range(5)],m1=u(k*40+10,"<H"),m2=[u(k*40+16+2*j,"<H") for j in range(3)],m3=[u(k*40+24+2*j,"<H") for j in range(7)],m4=u(k*40+38,"<H"))
    act(l,A); z=c
    for s in l:
        for v in s["m0"]+[s["m1"],s["m2"][0],s["m2"][2]]+s["m3"]+[s["m4"]]: z=((z^v)*16777619)&F
    return z
def want(c,i):
    def act(l,A):
        t=dict(l[(c+1)%5]); t["m3"]=list(t["m3"]); t["m3"][c+1]=77
        l[(c+3)%5]=t
        l[0]=dict(l[0],m3=list(l[(c+3)%5]["m3"]))
    return sim(c,i,act)

def want(c,i):
    M=2**64-1; w0=(c&1)^1; w1=c; w0=((w0^i)*31)&M; w1=((w1^c)*1099511628211)&M; r=(w0*31+w1)&M
    return (r+(c*257+688104577)*3-1)&0xffffffff

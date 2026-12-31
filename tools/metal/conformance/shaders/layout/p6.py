def f(q,c,i): return (q*1000+i)*3+q*100+i+c
def want(c,i): return f(0,c,i)+2*f(1,c,i)+4*f(c&3,c,i)

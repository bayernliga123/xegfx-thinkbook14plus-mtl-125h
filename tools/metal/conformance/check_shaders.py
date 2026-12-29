# check.py <result dir> <dir with tNN.py>...: compares with want(c, i)
import sys,os,glob,importlib.util
bad=0
for d in sys.argv[2:]:
    for p in sorted(glob.glob(d+'/*.py')):
        n=os.path.basename(p)[:-3]; r=f'{sys.argv[1]}/{n}.txt'
        s=importlib.util.spec_from_file_location(n,p); m=importlib.util.module_from_spec(s); s.loader.exec_module(m)
        if not os.path.exists(r): print(n,'no result'); continue
        w=[]
        for l in open(r):
            c,i,v=map(int,l.split()); e=m.want(c,i)&0xffffffff
            if e!=v: w.append((c,i,v,e))
        print(n,'ok' if not w else f'WRONG {len(w)} of 64, first (c, i, got, want): {w[:3]}'); bad+=bool(w)
print('wrong sets:',bad)

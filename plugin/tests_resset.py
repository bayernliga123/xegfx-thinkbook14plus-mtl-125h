#!/usr/bin/env python3
"""The resource set's add without the lock: CPU model of the live code. Also proves that each missing clear of _mru is noticed."""
from pathlib import Path
import re, subprocess, tempfile
here = Path(__file__).resolve().parent
h, m = (here / 'NVMTLObjects.h').read_text(), (here / 'NVMTLObjects.m').read_text()
a = h.index('@interface NVMTLResSet : NSMutableSet'); decl = h[a:h.index('@interface NVMTLFunction ()', a)]
a = m.index('static NSMutableSet *nvmtl_identity_set('); b = m.index('void nvmtl_resset_add_slow(', a); impl = m[a:m.index('\n}\n', b) + 3]
MAIN = r'''
#import <Foundation/Foundation.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <pthread.h>
@interface Obj : NSObject { @public _Atomic int refs; } @end
static _Atomic int gBadFree;
@implementation Obj - (void)dealloc { if (refs) gBadFree++; } @end
static _Atomic unsigned gRes2Tick;
static void nvmtl_setref(id o, int d, BOOL tw) { ((Obj *)o)->refs += d; }
DECL
IMPL
#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); return 1; } } while (0)
static NVMTLResSet *gS; static _Atomic int gStop; static NSArray *gO;
static void *adder(void *a) { for (int i = 0; i < 200000; i++) @autoreleasepool { Obj *o = (i % 50) ? gO[(i * 7 + (long)a) % gO.count] : [Obj new]; nvmtl_resset_add(gS, o); nvmtl_resset_add(gS, o); } return 0; }
static void *taker(void *a) { while (!gStop) @autoreleasepool { NVMTLResSet *t = [gS nvmtlTakeAll]; NSUInteger n = 0; for (id o in t) n += ((Obj *)o)->refs < 0; if (n) gBadFree++; } return 0; }
// gives the object's memory back and adds new objects until one lies at the same address
static int reuse(NVMTLResSet *s, int how) {
    for (int round = 0; round < 200; round++) { uintptr_t was; 
        @autoreleasepool { Obj *o = [Obj new]; was = (uintptr_t)(__bridge void *)o; nvmtl_resset_add(s, o); CHECK([s member:o] == o && o->refs == 1);
            if (how == 0) { NVMTLResSet *t = [s nvmtlTakeAll]; CHECK(t.count == 1 && s.count == 0); } else if (how == 1) [s removeAllObjects]; else [s removeObject:o]; CHECK(how == 0 || o->refs == 0); }
        NSMutableArray *keep = [NSMutableArray new]; for (int i = 0; i < 2000; i++) { Obj *n = [Obj new]; [keep addObject:n]; if ((uintptr_t)(__bridge void *)n != was) continue;
            nvmtl_resset_add(s, n); CHECK([s member:n] == n && n->refs == 1); [s removeAllObjects]; return 0; } }
    printf("FAIL no address came back\n"); return 1; }
int main(void) { @autoreleasepool {
    NVMTLResSet *s = [NVMTLResSet new]; Obj *a = [Obj new];
    for (int i = 0; i < 5; i++) nvmtl_resset_add(s, a); nvmtl_resset_add(s, nil); nvmtl_resset_add(nil, a); CHECK(s.count == 1 && a->refs == 1);
    NVMTLResSet *t = [s nvmtlTakeAll]; CHECK(t.count == 1 && s.count == 0 && a->refs == 1); nvmtl_resset_add(s, a); CHECK(s.count == 1 && a->refs == 2); t = nil; CHECK(a->refs == 1); [s addObject:a]; CHECK(a->refs == 1);
    NSMutableArray *many = [NSMutableArray new]; for (int i = 0; i < 1000; i++) { Obj *o = [Obj new]; [many addObject:o]; nvmtl_resset_add(s, o); } for (Obj *o in many) { nvmtl_resset_add(s, o); CHECK(o->refs == 1); } CHECK(s.count == 1001); [s removeAllObjects]; CHECK(a->refs == 0 && s.count == 0);
    for (int how = 0; how < 3; how++) if (reuse([NVMTLResSet new], how)) { printf("FAIL way %d\n", how); return 1; }
    gS = [NVMTLResSet new]; gO = many; pthread_t th[5]; for (long i = 0; i < 4; i++) pthread_create(&th[i], 0, adder, (void *)i); pthread_create(&th[4], 0, taker, 0);
    for (int i = 0; i < 4; i++) pthread_join(th[i], 0); gStop = 1; pthread_join(th[4], 0); [gS removeAllObjects]; for (Obj *o in many) CHECK(o->refs == 0); CHECK(gBadFree == 0);
    printf("PASS\n"); return 0; } }
'''
def run(code):
    with tempfile.TemporaryDirectory() as d:
        (Path(d) / 't.m').write_text(MAIN.replace('DECL', decl).replace('IMPL', code))
        subprocess.run(['clang', '-fobjc-arc', '-O2', '-w', d + '/t.m', '-framework', 'Foundation', '-o', d + '/t'], check=True, timeout=30)
        r = subprocess.run([d + '/t'], capture_output=True, text=True, timeout=60); return r.returncode, r.stdout.strip()
rc, out = run(impl); print('live:', out); assert rc == 0
clear = 'for (unsigned i = 0; i < 64; i++) __atomic_store_n(&_mru[i], NULL, __ATOMIC_RELAXED);'; assert impl.count(clear) == 2
one = re.search(r'if \(_mru\[sl\] == mp\) __atomic_store_n\([^;]*;', impl).group()
i = impl.index(clear); j = impl.index(clear, i + 1)
for name, bad in (('removeAllObjects', impl[:i] + impl[i + len(clear):]), ('nvmtlTakeAll', impl[:j] + impl[j + len(clear):]), ('removeObject', impl.replace(one, ''))):
    rc, out = run(bad); assert rc != 0, name; print('noticed without the clear in', name + ':', out.split('\n')[0])
print('PASS')

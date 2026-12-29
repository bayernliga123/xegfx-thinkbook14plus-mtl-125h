// txq3tex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{7608u,9048u},{7640u,9408u},{7672u,9768u},{7704u,10128u}}},
{"q02",{{10324u,5332u},{10803u,5944u},{9594u,6556u},{10038u,7168u}}},
{"q03",{{14341u,9482u},{14419u,10057u},{14497u,10632u},{14575u,11207u}}},
{"q04",{{8516u,11532u},{8876u,12512u},{8516u,12312u},{8876u,12192u}}},
{"q05",{{13976u,6570u},{14102u,6779u},{14228u,6988u},{14354u,7197u}}},
{"q06",{{9144u,10884u},{9821u,10884u},{10165u,12684u},{9168u,10884u}}},
{"q07",{{7614u,25845u},{7974u,26835u},{8334u,27825u},{8699u,28815u}}},
{"q08",{{11908u,9244u},{11876u,9496u},{11844u,9748u},{12044u,9488u}}},
{"q09",{{6932u,20160u},{6932u,21132u},{6932u,22104u},{6932u,23076u}}},
{"q10",{{9765u,27660u},{10038u,30640u},{10316u,33620u},{10624u,36600u}}},
{"q11",{{8657u,9147u},{7772u,9061u},{9485u,10577u},{8456u,10051u}}},
{"q12",{{20000u,9057u},{20224u,9876u},{20448u,10695u},{20672u,11514u}}},
{"q13",{{11697u,8203u},{11666u,8643u},{12397u,9553u},{11516u,8543u}}},
{"q14",{{6396u,23200u},{6484u,25752u},{6572u,28304u},{6660u,30856u}}},
{"q15",{{17577u,20184u},{17937u,22384u},{17517u,21784u},{17797u,21184u}}},
{"q16",{{16700u,10590u},{15780u,10178u},{16972u,11390u},{16252u,11542u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i+c)&7u;
        uint y = (i*2u+1u)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = 10u+i*3u+c*2u;
        uint vm = 45u+i*5u;
        uint ve = 100u+i*7u;
        uint vd = 200u+i*11u+c*10u;
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint exp0 = (ve) + (0u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 1u + oldm.x * 2u + olde.x * 3u + expv.x * 5u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i+c)&7u;
        uint y = (i*2u+1u)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 1u) & 7u, (y + 0u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i*3u+c)&7u;
        uint y = 7u-i;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = uint(a[(i*5u+c)&63u]);
        uint vm = 120u-i*6u;
        uint ve = b[i&7u]%400u+20u+c*17u;
        uint vd = ve+50u+i;
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint exp0 = (ve) + (1u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 2u + oldm.x * 3u + olde.x * 5u + expv.x * 1u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i*3u+c)&7u;
        uint y = 7u-i;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 0u) & 7u, (y + 1u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 10u; i++) {
        uint x = (i*i+c)&7u;
        uint y = (i+2u*c)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = 5u+i*i+c;
        uint vm = uint(a[(i*3u)&31u])+60u;
        uint ve = 70u+i*9u;
        uint vd = 30u+i*17u+c*23u;
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint exp0 = (max(ve+va,vm)) + (i&1u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 3u + oldm.x * 5u + olde.x * 1u + expv.x * 2u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 10u; i++) {
        uint x = (i*i+c)&7u;
        uint y = (i+2u*c)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 2u) & 7u, (y + 3u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i*5u+2u*c)&7u;
        uint y = (i*3u+1u)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = t0.read(uint2((i+c)&7u,(i*3u)&7u)).x%180u+5u;
        uint vm = 200u+i*10u;
        uint ve = 55u+i*13u;
        uint vd = va+vm;
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint exp0 = (max(ve,vm)) + (0u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 5u + oldm.x * 1u + olde.x * 2u + expv.x * 3u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i*5u+2u*c)&7u;
        uint y = (i*3u+1u)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 3u) & 7u, (y + 2u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 9u; i++) {
        uint x = (i+3u*c)&7u;
        uint y = (i*i+1u)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = t3.read(uint2(i&3u,(i+c)&3u),(i+c)%3u).x+20u;
        uint vm = 80u+i*7u;
        uint ve = 150u-i*8u;
        uint vd = 260u+i*3u+c*19u;
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint exp0 = (ve) + ((i%3u==0u?0u:2u));
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 1u + oldm.x * 2u + olde.x * 3u + expv.x * 5u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 9u; i++) {
        uint x = (i+3u*c)&7u;
        uint y = (i*i+1u)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 1u) & 7u, (y + 0u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (2u*i+c)&7u;
        uint y = (5u*i+2u)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = uint(t2.read(uint2(i&3u,(i+c)&3u)).z)*12u+8u+c;
        uint vm = 90u+i*11u;
        uint ve = b[(i+2u*c)&15u]%300u+40u;
        uint vd = ve*2u+5u;
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint exp0 = (max(ve,vm)+va) + (0u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 2u + oldm.x * 3u + olde.x * 5u + expv.x * 1u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (2u*i+c)&7u;
        uint y = (5u*i+2u)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 0u) & 7u, (y + 1u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 12u; i++) {
        uint x = (c+(i&1u))&7u;
        uint y = ((i>>1u)+c)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = 25u+i*4u+c*6u;
        uint vm = 70u+(i&3u)*20u;
        uint ve = 90u+i*6u;
        uint vd = 180u+i*9u+c*15u;
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint exp0 = (ve) + ((i>>1u)&1u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 3u + oldm.x * 5u + olde.x * 1u + expv.x * 2u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 12u; i++) {
        uint x = (c+(i&1u))&7u;
        uint y = ((i>>1u)+c)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 2u) & 7u, (y + 3u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = ((7u-i)+c)&7u;
        uint y = (i*4u+c)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = uint(a[100u+i*7u+c]);
        uint vm = t0.read(uint2((i*2u)&7u,(c+1u)&7u)).x%250u;
        uint ve = 40u+i*19u;
        uint vd = 320u-i*15u;
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint exp0 = (ve+va) + (3u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 5u + oldm.x * 1u + olde.x * 2u + expv.x * 3u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = ((7u-i)+c)&7u;
        uint y = (i*4u+c)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 3u) & 7u, (y + 2u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i*2u+c)&7u;
        uint y = (i+1u)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = 15u+i*8u;
        uint vm = 60u+i*12u;
        uint ve = 110u+i*5u;
        uint vd = 210u+i*7u+c*27u;
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(q, uint4(vm, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint exp0 = (ve) + (0u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 1u + oldm.x * 2u + olde.x * 3u + expv.x * 5u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i*2u+c)&7u;
        uint y = (i+1u)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 1u) & 7u, (y + 0u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i+2u*c)&7u;
        uint y = (3u*i)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = uint(a[(i*11u+c)&127u]);
        uint vm = 100u+i*9u;
        uint ve = 65u+i*14u+c*7u;
        uint vd = 240u+i*6u+c*31u;
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint exp0 = (0u) + (0u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(q, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 2u + oldm.x * 3u + olde.x * 5u + expv.x * 1u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i+2u*c)&7u;
        uint y = (3u*i)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 0u) & 7u, (y + 1u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 10u; i++) {
        uint x = (i*7u+c)&7u;
        uint y = (i*5u+3u)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = b[(i*3u+c)&31u]%200u+10u;
        uint vm = va+40u+i*3u;
        uint ve = 130u+i*4u+c*9u;
        uint vd = vm+80u+c*13u;
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint exp0 = (ve) + (c&1u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 3u + oldm.x * 5u + olde.x * 1u + expv.x * 2u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 10u; i++) {
        uint x = (i*7u+c)&7u;
        uint y = (i*5u+3u)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 2u) & 7u, (y + 3u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = ((i>>1u)+2u*c)&7u;
        uint y = ((i&3u)*2u+c)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = 30u+uint(a[i*13u+c]);
        uint vm = 55u+i*16u;
        uint ve = t3.read(uint2((i+c)&3u,i&3u),(i+1u)%3u).x+90u;
        uint vd = 175u+i*12u+c*21u;
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint exp0 = (max(ve+va,vm)) + (0u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 5u + oldm.x * 1u + olde.x * 2u + expv.x * 3u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = ((i>>1u)+2u*c)&7u;
        uint y = ((i&3u)*2u+c)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 3u) & 7u, (y + 2u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 9u; i++) {
        uint x = (i*3u+1u+c)&7u;
        uint y = (i*6u+2u)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = t0.read(uint2((i*3u)&7u,(i+c)&7u)).x%150u+15u;
        uint vm = 85u+i*8u;
        uint ve = 95u+i*11u;
        uint vd = ve+va;
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint exp0 = (max(ve,vm)) + ((i+c)&1u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 1u + oldm.x * 2u + olde.x * 3u + expv.x * 5u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 9u; i++) {
        uint x = (i*3u+1u+c)&7u;
        uint y = (i*6u+2u)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 1u) & 7u, (y + 0u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i+c)&7u;
        uint y = (2u*i+3u)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = 20u+i*6u;
        uint vm = 75u+i*10u;
        uint ve = 125u+i*7u+c*11u;
        uint vd = 230u+i*4u+c*29u;
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(q, uint4(vm, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(q, uint4(ve, 0u, 0u, 0u));
        uint exp0 = (ve) + (0u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(q, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 2u + oldm.x * 3u + olde.x * 5u + expv.x * 1u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (i+c)&7u;
        uint y = (2u*i+3u)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 0u) & 7u, (y + 1u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 11u; i++) {
        uint x = (i*i+3u*i+c)&7u;
        uint y = (i*4u+1u+c)&7u;
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = uint(t2.read(uint2((i+c)&3u,i&3u)).x)*20u+uint(t2.read(uint2((i+c)&3u,i&3u)).y)*7u+6u;
        uint vm = 110u+i*6u;
        uint ve = b[(i*5u+c)&63u]%350u+25u;
        uint vd = 280u+i*8u;
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint exp0 = (ve) + ((i%4u==3u?5u:0u));
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 3u + oldm.x * 5u + olde.x * 1u + expv.x * 2u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 11u; i++) {
        uint x = (i*i+3u*i+c)&7u;
        uint y = (i*4u+1u+c)&7u;
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 2u) & 7u, (y + 3u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint sumv = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (3u*i+2u*c+1u)&7u;
        uint y = 7u-((i+c)&7u);
        uint2 p = uint2(x, y);
        uint2 q = uint2((x + 1u) & 7u, y);
        uint va = uint(a[(200u+i*3u+c)&255u])+10u;
        uint vm = t0.read(uint2(c&7u,i&7u)).x%220u+30u;
        uint ve = 85u+i*17u;
        uint vd = 190u+i*13u+c*20u;
        uint4 olde = t1.atomic_exchange(p, uint4(ve, 0u, 0u, 0u));
        uint4 oldm = t1.atomic_fetch_max(p, uint4(vm, 0u, 0u, 0u));
        uint4 olda = t1.atomic_fetch_add(p, uint4(va, 0u, 0u, 0u));
        uint exp0 = (max(ve,vm)+va) + ((c+i)&1u);
        uint4 expv = uint4(exp0, 0u, 0u, 1u);
        bool okv = false;
        for (uint tries = 0u; tries < 8u && !okv && expv.x == exp0; tries++) {
            okv = t1.atomic_compare_exchange_weak(p, &expv, uint4(vd, 0u, 0u, 1u));
        }
        sumv += olda.x * 5u + oldm.x * 1u + olde.x * 2u + expv.x * 3u + (okv ? 100u : 7u);
    }
    t1.fence();
    uint back = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint x = (3u*i+2u*c+1u)&7u;
        uint y = 7u-((i+c)&7u);
        back += t1.read(uint2(x, y)).x * (i + 1u) + t1.read(uint2((x + 1u) & 7u, y)).x * 11u + t1.read(uint2((x + 3u) & 7u, (y + 2u) & 7u)).x * 3u;
    }
    o[0] = sumv;
    o[1] = back;
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    id<MTLTexture> t[4]; uint32_t px[64]; __fp16 hp[64];
    for (int i = 0; i < 4; i++) { MTLTextureDescriptor *D = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:i == 2 ? MTLPixelFormatRGBA16Float : MTLPixelFormatR32Uint width:i < 2 ? 8 : 4 height:i < 2 ? 8 : 4 mipmapped:NO];
        if (i == 3) { D.textureType = MTLTextureType2DArray; D.arrayLength = 3; } D.usage = i == 1 ? MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite : MTLTextureUsageShaderRead; t[i] = [d newTextureWithDescriptor:D]; }
    for (int i = 0; i < 64; i++) px[i] = i * 100 + 7; [t[0] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
    for (int i = 0; i < 16; i++) { hp[i*4] = i % 4; hp[i*4+1] = i / 4; hp[i*4+2] = i; hp[i*4+3] = 1; } [t[2] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:hp bytesPerRow:32];
    for (int z = 0; z < 3; z++) { for (int i = 0; i < 16; i++) px[i] = z * 100 + i; [t[3] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 slice:z withBytes:px bytesPerRow:16 bytesPerImage:64]; }
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256); memset(px, 0, sizeof px); [t[1] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4]; for (int i = 0; i < 4; i++) [x setTexture:t[i] atIndex:i];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

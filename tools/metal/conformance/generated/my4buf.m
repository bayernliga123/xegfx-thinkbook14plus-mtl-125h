// my4buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{204200u,9260u},{217233u,6284u},{226660u,13556u},{230081u,4456u}}},
{"q02",{{480180u,976734u},{504087u,962905u},{521324u,1032268u},{534515u,987639u}}},
{"q03",{{391336u,24936u},{408944u,24189u},{423490u,23810u},{438686u,23543u}}},
{"q04",{{234900u,65052u},{235889u,27096u},{239054u,11716u},{226539u,18800u}}},
{"q05",{{283882u,672046u},{301603u,812676u},{313670u,727044u},{319731u,779598u}}},
{"q06",{{368600u,23674u},{382872u,23579u},{394864u,23484u},{338036u,22465u}}},
{"q07",{{349341u,29605u},{387920u,10810u},{395067u,31695u},{415584u,38358u}}},
{"q08",{{406810u,726880u},{421749u,670665u},{431018u,773500u},{437497u,698105u}}},
{"q09",{{345964u,23549u},{346504u,23518u},{347388u,23455u},{349896u,23488u}}},
{"q10",{{1295138u,55536u},{1311338u,56860u},{1320036u,61752u},{1325648u,90636u}}},
{"q11",{{104540u,815112u},{100975u,686179u},{106420u,743158u},{106475u,761601u}}},
{"q12",{{371120u,24809u},{375933u,24841u},{380586u,24905u},{385239u,24841u}}},
{"q13",{{261874u,9888u},{277336u,9614u},{288350u,6300u},{291652u,31298u}}},
{"q14",{{920516u,625604u},{966700u,607298u},{991302u,595744u},{1009682u,592734u}}},
{"q15",{{389932u,26494u},{400429u,26121u},{408376u,25860u},{409773u,25487u}}},
{"q16",{{1221753u,121341u},{1241918u,86070u},{1251637u,25347u},{1257246u,28028u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct In01 { uint b[3]; uint tag; };
struct Md01 { In01 a[2]; };
struct In02 { uint tag; uint b[4]; };
struct Md02 { In02 a[3]; uint tail; };
struct In03 { ushort b[5]; ushort tag; };
struct Md03 { uint head; In03 a[2]; };
struct In04 { uchar b[6]; };
struct Md04 { In04 a[3]; ushort tail; };
struct In05 { int b[3]; int tag; };
struct Md05 { In05 a[3]; };
struct In06 { uint b[2]; uint tag; };
struct Md06 { In06 a[4]; };
struct In07 { uint b[5]; };
struct Md07 { uint head; In07 a[2]; };
struct In08 { ushort tag; uint b[3]; uint d[2]; };
struct Md08 { In08 a[3]; uchar tail; };
struct In09 { uint tag; uint b[3]; };
struct Md09 { In09 a[3]; uint tail; };
struct In10 { ushort b[4]; uint tag; };
struct Md10 { In10 a[4]; };
struct In11 { uchar b[4]; uchar tag; };
struct Md11 { uint head; In11 a[2]; };
struct In12 { uint b[3]; uint tag; };
struct Md12 { In12 a[3]; };
struct In13 { int b[4]; };
struct Md13 { In13 a[2]; int tail; };
struct In14 { uint2 b[3]; uint tag; };
struct Md14 { In14 a[2]; };
struct In15 { uchar tag; ushort b[3]; };
struct Md15 { In15 a[3]; ushort tail; };
struct In16 { uint b[6]; uint tag; };
struct Md16 { uint head; In16 a[4]; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md01 l[4];
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 2u; j++) {
            l[i].a[j].tag = uint(30u + i * 40u + j * 6u + 3u);
            for (uint k = 0u; k < 3u; k++) {
                l[i].a[j].b[k] = uint(uint(a[(i * 37u + j * 11u + k * 5u + 3u) & 255u]) + (b[(i * 7u + j * 3u + k + 3u) & 63u] & 31u) + i * 100u + j * 10u + k + 3u);
            }
        }
    }
    uint rj = 1u;
    In01 rep;
    rep.tag = uint(900u + c * 17u + 3u);
    for (uint k = 0u; k < 3u; k++) {
        rep.b[k] = uint(500u + c * 37u + k * 13u + uint(a[(3u + k * 9u + c) & 255u]) + (b[(3u + c) & 63u] & 15u));
    }
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 2u; j++) {
            for (uint k = 0u; k < 3u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt ^= (v + i * 64u + j * 8u + k) << ((j + k) & 7u);
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md02 l[4];
    for (uint i = 0u; i < 4u; i++) {
        l[i].tail = uint(20u + i * 9u + 6u);
        for (uint j = 0u; j < 3u; j++) {
            l[i].a[j].tag = uint(30u + i * 40u + j * 6u + 6u);
            for (uint k = 0u; k < 4u; k++) {
                l[i].a[j].b[k] = uint(uint(a[(i * 37u + j * 11u + k * 5u + 6u) & 255u]) + (b[(i * 7u + j * 3u + k + 6u) & 63u] & 31u) + i * 100u + j * 10u + k + 6u);
            }
        }
    }
    uint rj = 0u;
    In02 rep;
    rep.tag = uint(900u + c * 17u + 6u);
    for (uint k = 0u; k < 4u; k++) {
        rep.b[k] = uint(500u + c * 37u + k * 13u + uint(a[(6u + k * 9u + c) & 255u]) + (b[(6u + c) & 63u] & 15u));
    }
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            for (uint k = 0u; k < 4u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt += (v & 255u) * (v & 255u) + v * (k + 2u);
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
            sum += uint(l[i].tail) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md03 l[4];
    for (uint i = 0u; i < 4u; i++) {
        l[i].head = uint(20u + i * 9u + 9u);
        for (uint j = 0u; j < 2u; j++) {
            l[i].a[j].tag = ushort(30u + i * 40u + j * 6u + 9u);
            for (uint k = 0u; k < 5u; k++) {
                l[i].a[j].b[k] = ushort(uint(a[(i * 37u + j * 11u + k * 5u + 9u) & 255u]) + (b[(i * 7u + j * 3u + k + 9u) & 63u] & 31u) + i * 100u + j * 10u + k + 9u);
            }
        }
    }
    uint rj = 1u;
    In03 rep;
    rep.tag = ushort(900u + c * 17u + 9u);
    for (uint k = 0u; k < 5u; k++) {
        rep.b[k] = ushort(500u + c * 37u + k * 13u + uint(a[(9u + k * 9u + c) & 255u]) + (b[(9u + c) & 63u] & 15u));
    }
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 2u; j++) {
            for (uint k = 0u; k < 5u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt += (j == k) ? v * 3u : v + i * 17u;
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
            sum += uint(l[i].head) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md04 l[4];
    for (uint i = 0u; i < 4u; i++) {
        l[i].tail = ushort(20u + i * 9u + 12u);
        for (uint j = 0u; j < 3u; j++) {
            for (uint k = 0u; k < 6u; k++) {
                l[i].a[j].b[k] = uchar(uint(a[(i * 37u + j * 11u + k * 5u + 12u) & 255u]) + (b[(i * 7u + j * 3u + k + 12u) & 63u] & 31u) + i * 100u + j * 10u + k + 12u);
            }
        }
    }
    uint rj = 2u;
    In04 rep;
    for (uint k = 0u; k < 6u; k++) {
        rep.b[k] = uchar(500u + c * 37u + k * 13u + uint(a[(12u + k * 9u + c) & 255u]) + (b[(12u + c) & 63u] & 15u));
    }
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            for (uint k = 0u; k < 6u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt ^= (v + i * 64u + j * 8u + k) << ((j + k) & 7u);
            }
            sum += uint(l[i].tail) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md05 l[4];
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            l[i].a[j].tag = int(30u + i * 40u + j * 6u + 15u) - 60;
            for (uint k = 0u; k < 3u; k++) {
                l[i].a[j].b[k] = int(uint(a[(i * 37u + j * 11u + k * 5u + 15u) & 255u]) + (b[(i * 7u + j * 3u + k + 15u) & 63u] & 31u) + i * 100u + j * 10u + k + 15u) - 60;
            }
        }
    }
    uint rj = 1u;
    In05 rep;
    rep.tag = int(900u + c * 17u + 15u) - 60;
    for (uint k = 0u; k < 3u; k++) {
        rep.b[k] = int(500u + c * 37u + k * 13u + uint(a[(15u + k * 9u + c) & 255u]) + (b[(15u + c) & 63u] & 15u)) - 60;
    }
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            for (uint k = 0u; k < 3u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt += (v & 255u) * (v & 255u) + v * (k + 2u);
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md06 l[4];
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 4u; j++) {
            l[i].a[j].tag = uint(30u + i * 40u + j * 6u + 18u);
            for (uint k = 0u; k < 2u; k++) {
                l[i].a[j].b[k] = uint(uint(a[(i * 37u + j * 11u + k * 5u + 18u) & 255u]) + (b[(i * 7u + j * 3u + k + 18u) & 63u] & 31u) + i * 100u + j * 10u + k + 18u);
            }
        }
    }
    uint rj = 2u;
    l[c].a[rj] = l[(c + 1u) & 3u].a[1];
    l[(c + 1u) & 3u].a[1].b[0] = uint(1234u);
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 4u; j++) {
            for (uint k = 0u; k < 2u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt += (j == k) ? v * 3u : v + i * 17u;
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md07 l[4];
    for (uint i = 0u; i < 4u; i++) {
        l[i].head = uint(20u + i * 9u + 21u);
        for (uint j = 0u; j < 2u; j++) {
            for (uint k = 0u; k < 5u; k++) {
                l[i].a[j].b[k] = uint(uint(a[(i * 37u + j * 11u + k * 5u + 21u) & 255u]) + (b[(i * 7u + j * 3u + k + 21u) & 63u] & 31u) + i * 100u + j * 10u + k + 21u);
            }
        }
    }
    uint rj = c & 1u;
    In07 rep;
    for (uint k = 0u; k < 5u; k++) {
        rep.b[k] = uint(500u + c * 37u + k * 13u + uint(a[(21u + k * 9u + c) & 255u]) + (b[(21u + c) & 63u] & 15u));
    }
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 2u; j++) {
            for (uint k = 0u; k < 5u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt ^= (v + i * 64u + j * 8u + k) << ((j + k) & 7u);
            }
            sum += uint(l[i].head) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md08 l[4];
    for (uint i = 0u; i < 4u; i++) {
        l[i].tail = uchar(20u + i * 9u + 24u);
        for (uint j = 0u; j < 3u; j++) {
            l[i].a[j].tag = ushort(30u + i * 40u + j * 6u + 24u);
            for (uint k = 0u; k < 2u; k++) l[i].a[j].d[k] = 200u + i * 50u + j * 10u + k;
            for (uint k = 0u; k < 3u; k++) {
                l[i].a[j].b[k] = uint(uint(a[(i * 37u + j * 11u + k * 5u + 24u) & 255u]) + (b[(i * 7u + j * 3u + k + 24u) & 63u] & 31u) + i * 100u + j * 10u + k + 24u);
            }
        }
    }
    uint rj = (b[5] & 1u) + 1u;
    In08 rep;
    rep.tag = ushort(900u + c * 17u + 24u);
    for (uint k = 0u; k < 2u; k++) rep.d[k] = 800u + c * 30u + k * 4u;
    for (uint k = 0u; k < 3u; k++) {
        rep.b[k] = uint(500u + c * 37u + k * 13u + uint(a[(24u + k * 9u + c) & 255u]) + (b[(24u + c) & 63u] & 15u));
    }
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            for (uint k = 0u; k < 3u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt += (v & 255u) * (v & 255u) + v * (k + 2u);
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
            for (uint k = 0u; k < 2u; k++) { sum += l[i].a[j].d[k] * (k + 3u); alt ^= l[i].a[j].d[k] << (k + 2u); }
            sum += uint(l[i].tail) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md09 l[4];
    for (uint i = 0u; i < 4u; i++) {
        l[i].tail = uint(20u + i * 9u + 27u);
        for (uint j = 0u; j < 3u; j++) {
            l[i].a[j].tag = uint(30u + i * 40u + j * 6u + 27u);
            for (uint k = 0u; k < 3u; k++) {
                l[i].a[j].b[k] = uint(uint(a[(i * 37u + j * 11u + k * 5u + 27u) & 255u]) + (b[(i * 7u + j * 3u + k + 27u) & 63u] & 31u) + i * 100u + j * 10u + k + 27u);
            }
        }
    }
    uint rj = 2u;
    In09 rep = l[c].a[0];
    rep.b[1] += 77u + c;
    rep.tag += 300u;
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            for (uint k = 0u; k < 3u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt += (j == k) ? v * 3u : v + i * 17u;
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
            sum += uint(l[i].tail) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md10 l[5];
    for (uint i = 0u; i < 5u; i++) {
        for (uint j = 0u; j < 4u; j++) {
            l[i].a[j].tag = uint(30u + i * 40u + j * 6u + 30u);
            for (uint k = 0u; k < 4u; k++) {
                l[i].a[j].b[k] = ushort(uint(a[(i * 37u + j * 11u + k * 5u + 30u) & 255u]) + (b[(i * 7u + j * 3u + k + 30u) & 63u] & 31u) + i * 100u + j * 10u + k + 30u);
            }
        }
    }
    uint rj = 3u;
    In10 rep;
    rep.tag = uint(900u + c * 17u + 30u);
    for (uint k = 0u; k < 4u; k++) {
        rep.b[k] = ushort(500u + c * 37u + k * 13u + uint(a[(30u + k * 9u + c) & 255u]) + (b[(30u + c) & 63u] & 15u));
    }
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 5u; i++) {
        for (uint j = 0u; j < 4u; j++) {
            for (uint k = 0u; k < 4u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt ^= (v + i * 64u + j * 8u + k) << ((j + k) & 7u);
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md11 l[4];
    for (uint i = 0u; i < 4u; i++) {
        l[i].head = uint(20u + i * 9u + 33u);
        for (uint j = 0u; j < 2u; j++) {
            l[i].a[j].tag = uchar(30u + i * 40u + j * 6u + 33u);
            for (uint k = 0u; k < 4u; k++) {
                l[i].a[j].b[k] = uchar(uint(a[(i * 37u + j * 11u + k * 5u + 33u) & 255u]) + (b[(i * 7u + j * 3u + k + 33u) & 63u] & 31u) + i * 100u + j * 10u + k + 33u);
            }
        }
    }
    uint rj = 0u;
    In11 rep;
    rep.tag = uchar(900u + c * 17u + 33u);
    for (uint k = 0u; k < 4u; k++) {
        rep.b[k] = uchar(500u + c * 37u + k * 13u + uint(a[(33u + k * 9u + c) & 255u]) + (b[(33u + c) & 63u] & 15u));
    }
    l[c].a[rj] = rep;
    rep.b[0] = uchar(999u);
    rep.tag = uchar(111u);
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 2u; j++) {
            for (uint k = 0u; k < 4u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt += (v & 255u) * (v & 255u) + v * (k + 2u);
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
            sum += uint(l[i].head) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md12 l[4];
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            l[i].a[j].tag = uint(30u + i * 40u + j * 6u + 36u);
            for (uint k = 0u; k < 3u; k++) {
                l[i].a[j].b[k] = uint(uint(a[(i * 37u + j * 11u + k * 5u + 36u) & 255u]) + (b[(i * 7u + j * 3u + k + 36u) & 63u] & 31u) + i * 100u + j * 10u + k + 36u);
            }
        }
    }
    uint rj = 1u;
    l[c].a[rj] = l[c].a[2];
    l[c].a[2].b[0] += 111u;
    l[c].a[2].tag += 55u;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            for (uint k = 0u; k < 3u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt += (j == k) ? v * 3u : v + i * 17u;
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md13 l[4];
    for (uint i = 0u; i < 4u; i++) {
        l[i].tail = int(20u + i * 9u + 39u) - 60;
        for (uint j = 0u; j < 2u; j++) {
            for (uint k = 0u; k < 4u; k++) {
                l[i].a[j].b[k] = int(uint(a[(i * 37u + j * 11u + k * 5u + 39u) & 255u]) + (b[(i * 7u + j * 3u + k + 39u) & 63u] & 31u) + i * 100u + j * 10u + k + 39u) - 60;
            }
        }
    }
    uint rj = 1u;
    In13 rep;
    for (uint k = 0u; k < 4u; k++) {
        rep.b[k] = int(500u + c * 37u + k * 13u + uint(a[(39u + k * 9u + c) & 255u]) + (b[(39u + c) & 63u] & 15u)) - 60;
    }
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 2u; j++) {
            for (uint k = 0u; k < 4u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt ^= (v + i * 64u + j * 8u + k) << ((j + k) & 7u);
            }
            sum += uint(l[i].tail) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md14 l[4];
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 2u; j++) {
            l[i].a[j].tag = uint(30u + i * 40u + j * 6u + 42u);
            for (uint k = 0u; k < 3u; k++) {
                l[i].a[j].b[k] = uint2(uint(a[(i * 37u + j * 11u + k * 5u + 42u) & 255u]) + (b[(i * 7u + j * 3u + k + 42u) & 63u] & 31u) + i * 100u + j * 10u + k + 42u, (uint(a[(i * 37u + j * 11u + k * 5u + 42u) & 255u]) + (b[(i * 7u + j * 3u + k + 42u) & 63u] & 31u) + i * 100u + j * 10u + k + 42u) + 7u);
            }
        }
    }
    uint rj = 1u;
    In14 rep;
    rep.tag = uint(900u + c * 17u + 42u);
    for (uint k = 0u; k < 3u; k++) {
        rep.b[k] = uint2(500u + c * 37u + k * 13u + uint(a[(42u + k * 9u + c) & 255u]) + (b[(42u + c) & 63u] & 15u), (500u + c * 37u + k * 13u + uint(a[(42u + k * 9u + c) & 255u]) + (b[(42u + c) & 63u] & 15u)) + 7u);
    }
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 2u; j++) {
            for (uint k = 0u; k < 3u; k++) {
                uint v = (l[i].a[j].b[k].x * 3u + l[i].a[j].b[k].y);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt += (v & 255u) * (v & 255u) + v * (k + 2u);
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md15 l[4];
    for (uint i = 0u; i < 4u; i++) {
        l[i].tail = ushort(20u + i * 9u + 45u);
        for (uint j = 0u; j < 3u; j++) {
            l[i].a[j].tag = uchar(30u + i * 40u + j * 6u + 45u);
            for (uint k = 0u; k < 3u; k++) {
                l[i].a[j].b[k] = ushort(uint(a[(i * 37u + j * 11u + k * 5u + 45u) & 255u]) + (b[(i * 7u + j * 3u + k + 45u) & 63u] & 31u) + i * 100u + j * 10u + k + 45u);
            }
        }
    }
    uint rj = (b[9] & 1u);
    In15 rep;
    rep.tag = uchar(900u + c * 17u + 45u);
    for (uint k = 0u; k < 3u; k++) {
        rep.b[k] = ushort(500u + c * 37u + k * 13u + uint(a[(45u + k * 9u + c) & 255u]) + (b[(45u + c) & 63u] & 15u));
    }
    l[c].a[rj] = rep;
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            for (uint k = 0u; k < 3u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt += (j == k) ? v * 3u : v + i * 17u;
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
            sum += uint(l[i].tail) * (j + 1u);
        }
    }
    o[0] = sum;
    o[1] = alt;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Md16 l[4];
    for (uint i = 0u; i < 4u; i++) {
        l[i].head = uint(20u + i * 9u + 48u);
        for (uint j = 0u; j < 4u; j++) {
            l[i].a[j].tag = uint(30u + i * 40u + j * 6u + 48u);
            for (uint k = 0u; k < 6u; k++) {
                l[i].a[j].b[k] = uint(uint(a[(i * 37u + j * 11u + k * 5u + 48u) & 255u]) + (b[(i * 7u + j * 3u + k + 48u) & 63u] & 31u) + i * 100u + j * 10u + k + 48u);
            }
        }
    }
    uint rj = 3u;
    In16 rep;
    rep.tag = uint(900u + c * 17u + 48u);
    for (uint k = 0u; k < 6u; k++) {
        rep.b[k] = uint(500u + c * 37u + k * 13u + uint(a[(48u + k * 9u + c) & 255u]) + (b[(48u + c) & 63u] & 15u));
    }
    l[c].a[rj] = rep;
    for (uint k = 0u; k < 6u; k++) s[k] = uchar(l[c].a[rj].b[k] + k);
    uint sum = 0u;
    uint alt = 0u;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 4u; j++) {
            for (uint k = 0u; k < 6u; k++) {
                uint v = uint(l[i].a[j].b[k]);
                sum += v * (i * 12u + j * 5u + k + 1u);
                alt ^= (v + i * 64u + j * 8u + k) << ((j + k) & 7u);
            }
            sum += uint(l[i].a[j].tag) * (i + j + 2u);
            alt += uint(l[i].a[j].tag) * (j + 1u);
            sum += uint(l[i].head) * (j + 1u);
        }
    }
    for (uint k = 0u; k < 6u; k++) alt += uint(s[k]) * (k + 5u);
    o[0] = sum;
    o[1] = alt;
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

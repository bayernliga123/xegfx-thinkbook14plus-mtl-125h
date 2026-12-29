// my9buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{12774u,402584u},{11547u,360282u},{9536u,299536u},{12638u,396531u}}},
{"q02",{{17154u,549312u},{22577u,733866u},{13360u,429168u},{16315u,529806u}}},
{"q03",{{16457u,537259u},{17813u,566040u},{15993u,497391u},{17004u,559479u}}},
{"q04",{{18077u,563757u},{18151u,567562u},{17736u,553149u},{24497u,764571u}}},
{"q05",{{18447u,584323u},{17226u,548225u},{17633u,548521u},{19487u,605136u}}},
{"q06",{{21523u,683539u},{24735u,785592u},{19816u,625918u},{24374u,763539u}}},
{"q07",{{19092u,617832u},{22147u,714186u},{20565u,640639u},{21947u,711373u}}},
{"q08",{{24304u,753589u},{29907u,929579u},{22652u,709633u},{32535u,1036730u}}},
{"q09",{{19911u,624239u},{17356u,551167u},{21604u,697786u},{23422u,742703u}}},
{"q10",{{25009u,777513u},{24538u,769223u},{23194u,734008u},{21485u,681250u}}},
{"q11",{{35023u,1113143u},{33617u,1062040u},{36014u,1121374u},{36044u,1155519u}}},
{"q12",{{29531u,916359u},{29914u,937803u},{27608u,869782u},{30106u,936978u}}},
{"q13",{{17896u,555300u},{27298u,878457u},{18963u,603045u},{23358u,754313u}}},
{"q14",{{15792u,503838u},{17069u,543568u},{16855u,531623u},{16122u,511685u}}},
{"q15",{{29993u,931110u},{28518u,884422u},{26983u,851992u},{28915u,901414u}}},
{"q16",{{69222u,2247666u},{67356u,2194785u},{67264u,2204902u},{73789u,2419248u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S01 {
    uint x;
    ushort y;
    uchar z;
    int w;
    uint v[3];
};
struct S02 {
    ushort y;
    uint x;
    uint v[4];
    uchar z;
    uint w;
};
struct S03 {
    uchar z;
    int w;
    uint x;
    ushort y;
    ushort v[3];
};
struct S04 {
    uint v[3];
    uint x;
    ulong t;
    ushort y;
    uchar z;
};
struct S05 {
    uint x;
    int v[3];
    ushort y;
    uchar z;
    uint w;
};
struct S06 {
    uint w;
    uchar z;
    ushort y;
    uint x;
    uchar v[4];
};
struct S07 {
    int x;
    uint y;
    ushort z;
    uchar w;
    uint v[3];
};
struct S08 {
    ulong t;
    uint x;
    ushort y;
    uint v[3];
    uchar z;
};
struct S09 {
    ushort y;
    ushort v[4];
    uint x;
    uchar z;
    int w;
};
struct S10 {
    uint x;
    uint y;
    ushort z;
    ushort w;
    uint v[3];
};
struct S11 {
    uchar z;
    uint x;
    uint v[4];
    ushort y;
    uint w;
};
struct S12 {
    int v[4];
    ushort y;
    uint x;
    uchar z;
    ulong t;
};
struct S13 {
    uint x;
    int w;
    uchar v[5];
    ushort y;
    uchar z;
};
struct S14 {
    ushort y;
    uchar z;
    uint x;
    uint v[3];
    int w;
};
struct S15 {
    uint w;
    uint v[3];
    ulong t;
    uint x;
    ushort y;
};
struct S16 {
    uint x;
    ushort y;
    ushort v[3];
    uchar z;
    uint w;
};
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S01 v;
    thread S01 *p = &v;
    p->x = uint(12u);
    p->y = ushort(25u);
    p->z = uchar(38u);
    p->w = int(51u);
    p->v[0] = uint(36u);
    p->v[1] = uint(47u);
    p->v[2] = uint(58u);
    for (uint i = 0u; i < 15u; i++) {
        uint e = b[(i * 4u + c * 5u + 1u) & 63u] % 89u + uint(a[(i * 6u + c * 17u + 3u) & 255u]) % 53u + i;
        if (i % 6u == 3u) { continue; }
        if (i == 12u && c == 1u) { break; }
        if ((e + c) % 4u == 0u) { p->y = ushort(uint(p->y) + (e + 1u)); }
        else if ((e + i) % 5u == 1u) { p->z = uchar(uint(p->z) + (e * 2u + 3u)); }
        else { p->w += int(e + i + 5u % 97u); }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 8u + c * 29u + 1u) & 255u]) % 41u + b[(j + c * 11u + 1u) & 63u] % 31u;
        if (j == 4u && c != 1u) { continue; }
        if (j == 8u && c == 2u) { break; }
        if ((e + j + c) % 2u == 0u) { p->x = uint(uint(p->x) + (e + 3u)); } else { p->y = ushort(uint(p->y) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->x) * 3u + uint(p->y) * 6u) & 255u);
    o[0] = uint(p->x) * 3u + uint(p->y) * 6u + uint(p->z) * 9u + uint(p->w) * 7u + uint(p->v[0]) * 11u + uint(p->v[1]) * 12u + uint(p->v[2]) * 13u + uint(s[0]);
    o[1] = ((uint(p->x) << 1u) ^ (uint(p->y) << 2u) ^ (uint(p->z) << 3u) ^ (uint(p->w) << 3u) ^ (uint(p->v[0]) << 4u) ^ (uint(p->v[1]) << 5u) ^ (uint(p->v[2]) << 6u)) + o[0] * 31u + c;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S02 v;
    thread S02 *p = &v;
    p->y = ushort(17u);
    p->x = uint(30u);
    p->v[0] = uint(25u);
    p->v[1] = uint(36u);
    p->v[2] = uint(47u);
    p->v[3] = uint(58u);
    p->z = uchar(56u);
    p->w = uint(69u);
    for (uint i = 0u; i < 16u; i++) {
        uint e = b[(i * 5u + c * 5u + 2u) & 63u] % 89u + uint(a[(i * 7u + c * 17u + 6u) & 255u]) % 53u + i;
        if (i % 7u == 4u) { continue; }
        if (i == 12u && c == 2u) { break; }
        if ((e ^ i ^ c) % 5u < 2u) {
            if (i % 2u == c % 2u) { p->v[(i + c + 2u) % 4u] = uint(uint(p->v[(i + c + 2u) % 4u]) + (e + 7u)); } else { p->z = uchar(uint(p->z) + (e * 3u + 1u)); }
        } else { p->w = uint(uint(p->w) + (e + 11u)); }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 9u + c * 29u + 2u) & 255u]) % 41u + b[(j + c * 11u + 2u) & 63u] % 31u;
        if (j == 4u && c != 2u) { continue; }
        if (j == 8u && c == 3u) { break; }
        if ((e + j + c) % 2u == 0u) { p->x = uint(uint(p->x) + (e + 3u)); } else { p->v[(j + 2u) % 4u] = uint(uint(p->v[(j + 2u) % 4u]) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->y) * 3u + uint(p->x) * 6u) & 255u);
    o[0] = uint(p->y) * 3u + uint(p->x) * 6u + uint(p->v[0]) * 7u + uint(p->v[1]) * 8u + uint(p->v[2]) * 9u + uint(p->v[3]) * 10u + uint(p->z) * 12u + uint(p->w) * 15u + uint(s[0]);
    o[1] = ((uint(p->y) << 1u) ^ (uint(p->x) << 2u) ^ (uint(p->v[0]) << 2u) ^ (uint(p->v[1]) << 3u) ^ (uint(p->v[2]) << 4u) ^ (uint(p->v[3]) << 5u) ^ (uint(p->z) << 4u) ^ (uint(p->w) << 5u)) + o[0] * 31u + c;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S03 v;
    thread S03 *p = &v;
    p->z = uchar(22u);
    p->w = int(35u);
    p->x = uint(48u);
    p->y = ushort(61u);
    p->v[0] = ushort(42u);
    p->v[1] = ushort(53u);
    p->v[2] = ushort(64u);
    for (uint i = 0u; i < 17u; i++) {
        uint e = b[(i * 6u + c * 5u + 3u) & 63u] % 89u + uint(a[(i * 8u + c * 17u + 9u) & 255u]) % 53u + i;
        if (i % 8u == 5u) { continue; }
        if (i == 15u && c == 3u) { break; }
        if (i < 8u) {
            if ((e + c * 3u) % 6u == 0u) { p->y = ushort(uint(p->y) + (e + 2u)); } else { p->v[(i + c + 4u) % 3u] = ushort(uint(p->v[(i + c + 4u) % 3u]) + (e + i + 4u)); }
        } else {
            if ((e + i) % 2u == 0u) { p->z = uchar(uint(p->z) + (e * 2u + 6u)); } else { p->w += int(e + 9u % 97u); }
        }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 10u + c * 29u + 3u) & 255u]) % 41u + b[(j + c * 11u + 3u) & 63u] % 31u;
        if (j == 4u && c != 3u) { continue; }
        if (j == 8u && c == 0u) { break; }
        if ((e + j + c) % 2u == 0u) { p->x = uint(uint(p->x) + (e + 3u)); } else { p->y = ushort(uint(p->y) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->z) * 3u + uint(p->w) * 5u) & 255u);
    o[0] = uint(p->z) * 3u + uint(p->w) * 5u + uint(p->x) * 9u + uint(p->y) * 12u + uint(p->v[0]) * 11u + uint(p->v[1]) * 12u + uint(p->v[2]) * 13u + uint(s[0]);
    o[1] = ((uint(p->z) << 1u) ^ (uint(p->w) << 1u) ^ (uint(p->x) << 3u) ^ (uint(p->y) << 4u) ^ (uint(p->v[0]) << 4u) ^ (uint(p->v[1]) << 5u) ^ (uint(p->v[2]) << 6u)) + o[0] * 31u + c;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S04 v;
    thread S04 *p = &v;
    p->v[0] = uint(17u);
    p->v[1] = uint(28u);
    p->v[2] = uint(39u);
    p->x = uint(40u);
    p->t = ulong(53u);
    p->y = ushort(66u);
    p->z = uchar(79u);
    for (uint i = 0u; i < 18u; i++) {
        uint e = b[(i * 7u + c * 5u + 4u) & 63u] % 89u + uint(a[(i * 9u + c * 17u + 12u) & 255u]) % 53u + i;
        if (i % 9u == 6u) { continue; }
        if (i == 15u && c == 0u) { break; }
        if ((e + i * 3u) % 5u == 1u) { p->z = uchar(uint(p->z) + (e * 2u + 8u)); }
        else {
            if (c == i % 4u) { p->v[(i + c + 0u) % 3u] = uint(uint(p->v[(i + c + 0u) % 3u]) + (e + 13u)); } else if (i % 3u == 0u) { p->x = uint(uint(p->x) + (e + i + 2u)); } else { p->t += ulong(e * 3u + 4u); }
        }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 11u + c * 29u + 4u) & 255u]) % 41u + b[(j + c * 11u + 4u) & 63u] % 31u;
        if (j == 4u && c != 0u) { continue; }
        if (j == 8u && c == 1u) { break; }
        if ((e + j + c) % 2u == 0u) { p->y = ushort(uint(p->y) + (e + 3u)); } else { p->z = uchar(uint(p->z) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->v[0]) * 3u + uint(p->v[1]) * 4u) & 255u);
    o[0] = uint(p->v[0]) * 3u + uint(p->v[1]) * 4u + uint(p->v[2]) * 5u + uint(p->x) * 6u + uint(p->t % 1000003ul) * 7u + uint(p->y) * 12u + uint(p->z) * 15u + uint(s[0]);
    o[1] = ((uint(p->v[0]) << 0u) ^ (uint(p->v[1]) << 1u) ^ (uint(p->v[2]) << 2u) ^ (uint(p->x) << 2u) ^ uint((p->t >> 3ul) % 99991ul) ^ (uint(p->y) << 4u) ^ (uint(p->z) << 5u)) + o[0] * 31u + c;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S05 v;
    thread S05 *p = &v;
    p->x = uint(32u);
    p->v[0] = int(27u);
    p->v[1] = int(38u);
    p->v[2] = int(49u);
    p->y = ushort(58u);
    p->z = uchar(71u);
    p->w = uint(84u);
    for (uint i = 0u; i < 19u; i++) {
        uint e = b[(i * 8u + c * 5u + 5u) & 63u] % 89u + uint(a[(i * 10u + c * 17u + 15u) & 255u]) % 53u + i;
        if (i % 5u == 2u) { continue; }
        if (i == 15u && c == 1u) { break; }
        if ((e + c) % 4u == 0u) { p->x = uint(uint(p->x) + (e + 1u)); }
        else if ((e + i) % 5u == 1u) { p->v[(i + c + 1u) % 3u] = int(uint(p->v[(i + c + 1u) % 3u]) + (e * 2u + 3u)); }
        else { p->y = ushort(uint(p->y) + (e + i + 5u)); }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 12u + c * 29u + 5u) & 255u]) % 41u + b[(j + c * 11u + 5u) & 63u] % 31u;
        if (j == 4u && c != 1u) { continue; }
        if (j == 8u && c == 2u) { break; }
        if ((e + j + c) % 2u == 0u) { p->w = uint(uint(p->w) + (e + 3u)); } else { p->x = uint(uint(p->x) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->x) * 3u + uint(p->v[0]) * 5u) & 255u);
    o[0] = uint(p->x) * 3u + uint(p->v[0]) * 5u + uint(p->v[1]) * 6u + uint(p->v[2]) * 7u + uint(p->y) * 9u + uint(p->z) * 12u + uint(p->w) * 15u + uint(s[0]);
    o[1] = ((uint(p->x) << 1u) ^ (uint(p->v[0]) << 1u) ^ (uint(p->v[1]) << 2u) ^ (uint(p->v[2]) << 3u) ^ (uint(p->y) << 3u) ^ (uint(p->z) << 4u) ^ (uint(p->w) << 5u)) + o[0] * 31u + c;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S06 v;
    thread S06 *p = &v;
    p->w = uint(37u);
    p->z = uchar(50u);
    p->y = ushort(63u);
    p->x = uint(76u);
    p->v[0] = uchar(51u);
    p->v[1] = uchar(62u);
    p->v[2] = uchar(73u);
    p->v[3] = uchar(84u);
    for (uint i = 0u; i < 20u; i++) {
        uint e = b[(i * 9u + c * 5u + 6u) & 63u] % 89u + uint(a[(i * 11u + c * 17u + 18u) & 255u]) % 53u + i;
        if (i % 6u == 3u) { continue; }
        if (i == 18u && c == 2u) { break; }
        if ((e ^ i ^ c) % 5u < 2u) {
            if (i % 2u == c % 2u) { p->z = uchar(uint(p->z) + (e + 7u)); } else { p->y = ushort(uint(p->y) + (e * 3u + 1u)); }
        } else { p->x = uint(uint(p->x) + (e + 11u)); }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 13u + c * 29u + 6u) & 255u]) % 41u + b[(j + c * 11u + 6u) & 63u] % 31u;
        if (j == 4u && c != 2u) { continue; }
        if (j == 8u && c == 3u) { break; }
        if ((e + j + c) % 2u == 0u) { p->w = uint(uint(p->w) + (e + 3u)); } else { p->z = uchar(uint(p->z) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->w) * 3u + uint(p->z) * 6u) & 255u);
    o[0] = uint(p->w) * 3u + uint(p->z) * 6u + uint(p->y) * 9u + uint(p->x) * 12u + uint(p->v[0]) * 11u + uint(p->v[1]) * 12u + uint(p->v[2]) * 13u + uint(p->v[3]) * 14u + uint(s[0]);
    o[1] = ((uint(p->w) << 1u) ^ (uint(p->z) << 2u) ^ (uint(p->y) << 3u) ^ (uint(p->x) << 4u) ^ (uint(p->v[0]) << 4u) ^ (uint(p->v[1]) << 5u) ^ (uint(p->v[2]) << 6u) ^ (uint(p->v[3]) << 0u)) + o[0] * 31u + c;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S07 v;
    thread S07 *p = &v;
    p->x = int(42u);
    p->y = uint(55u);
    p->z = ushort(68u);
    p->w = uchar(81u);
    p->v[0] = uint(54u);
    p->v[1] = uint(65u);
    p->v[2] = uint(76u);
    for (uint i = 0u; i < 21u; i++) {
        uint e = b[(i * 10u + c * 5u + 7u) & 63u] % 89u + uint(a[(i * 12u + c * 17u + 21u) & 255u]) % 53u + i;
        if (i % 7u == 4u) { continue; }
        if (i == 18u && c == 3u) { break; }
        if (i < 10u) {
            if ((e + c * 3u) % 6u == 0u) { p->z = ushort(uint(p->z) + (e + 2u)); } else { p->w = uchar(uint(p->w) + (e + i + 4u)); }
        } else {
            if ((e + i) % 2u == 0u) { p->v[(i + c + 4u) % 3u] = uint(uint(p->v[(i + c + 4u) % 3u]) + (e * 2u + 6u)); } else { p->x += int(e + 9u % 97u); }
        }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 14u + c * 29u + 7u) & 255u]) % 41u + b[(j + c * 11u + 7u) & 63u] % 31u;
        if (j == 4u && c != 3u) { continue; }
        if (j == 8u && c == 0u) { break; }
        if ((e + j + c) % 2u == 0u) { p->y = uint(uint(p->y) + (e + 3u)); } else { p->z = ushort(uint(p->z) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->x) * 4u + uint(p->y) * 6u) & 255u);
    o[0] = uint(p->x) * 4u + uint(p->y) * 6u + uint(p->z) * 9u + uint(p->w) * 12u + uint(p->v[0]) * 11u + uint(p->v[1]) * 12u + uint(p->v[2]) * 13u + uint(s[0]);
    o[1] = ((uint(p->x) << 0u) ^ (uint(p->y) << 2u) ^ (uint(p->z) << 3u) ^ (uint(p->w) << 4u) ^ (uint(p->v[0]) << 4u) ^ (uint(p->v[1]) << 5u) ^ (uint(p->v[2]) << 6u)) + o[0] * 31u + c;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S08 v;
    thread S08 *p = &v;
    p->t = ulong(47u);
    p->x = uint(60u);
    p->y = ushort(73u);
    p->v[0] = uint(50u);
    p->v[1] = uint(61u);
    p->v[2] = uint(72u);
    p->z = uchar(99u);
    for (uint i = 0u; i < 22u; i++) {
        uint e = b[(i * 11u + c * 5u + 8u) & 63u] % 89u + uint(a[(i * 13u + c * 17u + 24u) & 255u]) % 53u + i;
        if (i % 8u == 5u) { continue; }
        if (i == 18u && c == 0u) { break; }
        if ((e + i * 3u) % 5u == 2u) { p->v[(i + c + 3u) % 3u] = uint(uint(p->v[(i + c + 3u) % 3u]) + (e * 2u + 8u)); }
        else {
            if (c == i % 4u) { p->z = uchar(uint(p->z) + (e + 13u)); } else if (i % 3u == 0u) { p->t += ulong(e + i + 2u); } else { p->x = uint(uint(p->x) + (e * 3u + 4u)); }
        }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 15u + c * 29u + 8u) & 255u]) % 41u + b[(j + c * 11u + 8u) & 63u] % 31u;
        if (j == 4u && c != 0u) { continue; }
        if (j == 8u && c == 1u) { break; }
        if ((e + j + c) % 2u == 0u) { p->y = ushort(uint(p->y) + (e + 3u)); } else { p->v[(j + 3u) % 3u] = uint(uint(p->v[(j + 3u) % 3u]) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->t % 1000003ul) * 5u + uint(p->x) * 6u) & 255u);
    o[0] = uint(p->t % 1000003ul) * 5u + uint(p->x) * 6u + uint(p->y) * 9u + uint(p->v[0]) * 9u + uint(p->v[1]) * 10u + uint(p->v[2]) * 11u + uint(p->z) * 15u + uint(s[0]);
    o[1] = (uint((p->t >> 3ul) % 99991ul) ^ (uint(p->x) << 2u) ^ (uint(p->y) << 3u) ^ (uint(p->v[0]) << 3u) ^ (uint(p->v[1]) << 4u) ^ (uint(p->v[2]) << 5u) ^ (uint(p->z) << 5u)) + o[0] * 31u + c;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S09 v;
    thread S09 *p = &v;
    p->y = ushort(52u);
    p->v[0] = ushort(39u);
    p->v[1] = ushort(50u);
    p->v[2] = ushort(61u);
    p->v[3] = ushort(72u);
    p->x = uint(78u);
    p->z = uchar(91u);
    p->w = int(104u);
    for (uint i = 0u; i < 23u; i++) {
        uint e = b[(i * 12u + c * 5u + 9u) & 63u] % 89u + uint(a[(i * 14u + c * 17u + 27u) & 255u]) % 53u + i;
        if (i % 9u == 6u) { continue; }
        if (i == 21u && c == 1u) { break; }
        if ((e + c) % 4u == 0u) { p->w += int(e + 1u % 97u); }
        else if ((e + i) % 5u == 1u) { p->y = ushort(uint(p->y) + (e * 2u + 3u)); }
        else { p->v[(i + c + 1u) % 4u] = ushort(uint(p->v[(i + c + 1u) % 4u]) + (e + i + 5u)); }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 16u + c * 29u + 9u) & 255u]) % 41u + b[(j + c * 11u + 9u) & 63u] % 31u;
        if (j == 4u && c != 1u) { continue; }
        if (j == 8u && c == 2u) { break; }
        if ((e + j + c) % 2u == 0u) { p->z = uchar(uint(p->z) + (e + 3u)); } else { p->w += int(e * 2u + 1u % 89u); }
    }
    s[0] = uchar((uint(p->y) * 3u + uint(p->v[0]) * 5u) & 255u);
    o[0] = uint(p->y) * 3u + uint(p->v[0]) * 5u + uint(p->v[1]) * 6u + uint(p->v[2]) * 7u + uint(p->v[3]) * 8u + uint(p->x) * 9u + uint(p->z) * 12u + uint(p->w) * 8u + uint(s[0]);
    o[1] = ((uint(p->y) << 1u) ^ (uint(p->v[0]) << 1u) ^ (uint(p->v[1]) << 2u) ^ (uint(p->v[2]) << 3u) ^ (uint(p->v[3]) << 4u) ^ (uint(p->x) << 3u) ^ (uint(p->z) << 4u) ^ (uint(p->w) << 4u)) + o[0] * 31u + c;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S10 v;
    thread S10 *p = &v;
    p->x = uint(57u);
    p->y = uint(70u);
    p->z = ushort(83u);
    p->w = ushort(96u);
    p->v[0] = uint(63u);
    p->v[1] = uint(74u);
    p->v[2] = uint(85u);
    for (uint i = 0u; i < 24u; i++) {
        uint e = b[(i * 13u + c * 5u + 10u) & 63u] % 89u + uint(a[(i * 15u + c * 17u + 30u) & 255u]) % 53u + i;
        if (i % 5u == 2u) { continue; }
        if (i == 21u && c == 2u) { break; }
        if ((e ^ i ^ c) % 5u < 2u) {
            if (i % 2u == c % 2u) { p->x = uint(uint(p->x) + (e + 7u)); } else { p->y = uint(uint(p->y) + (e * 3u + 1u)); }
        } else { p->z = ushort(uint(p->z) + (e + 11u)); }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 17u + c * 29u + 10u) & 255u]) % 41u + b[(j + c * 11u + 10u) & 63u] % 31u;
        if (j == 4u && c != 2u) { continue; }
        if (j == 8u && c == 3u) { break; }
        if ((e + j + c) % 2u == 0u) { p->v[(j + 4u) % 3u] = uint(uint(p->v[(j + 4u) % 3u]) + (e + 3u)); } else { p->x = uint(uint(p->x) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->x) * 3u + uint(p->y) * 6u) & 255u);
    o[0] = uint(p->x) * 3u + uint(p->y) * 6u + uint(p->z) * 9u + uint(p->w) * 12u + uint(p->v[0]) * 11u + uint(p->v[1]) * 12u + uint(p->v[2]) * 13u + uint(s[0]);
    o[1] = ((uint(p->x) << 1u) ^ (uint(p->y) << 2u) ^ (uint(p->z) << 3u) ^ (uint(p->w) << 4u) ^ (uint(p->v[0]) << 4u) ^ (uint(p->v[1]) << 5u) ^ (uint(p->v[2]) << 6u)) + o[0] * 31u + c;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S11 v;
    thread S11 *p = &v;
    p->z = uchar(62u);
    p->x = uint(75u);
    p->v[0] = uint(52u);
    p->v[1] = uint(63u);
    p->v[2] = uint(74u);
    p->v[3] = uint(85u);
    p->y = ushort(101u);
    p->w = uint(114u);
    for (uint i = 0u; i < 25u; i++) {
        uint e = b[(i * 14u + c * 5u + 11u) & 63u] % 89u + uint(a[(i * 16u + c * 17u + 33u) & 255u]) % 53u + i;
        if (i % 6u == 3u) { continue; }
        if (i == 21u && c == 3u) { break; }
        if (i < 12u) {
            if ((e + c * 3u) % 6u == 0u) { p->x = uint(uint(p->x) + (e + 2u)); } else { p->v[(i + c + 2u) % 4u] = uint(uint(p->v[(i + c + 2u) % 4u]) + (e + i + 4u)); }
        } else {
            if ((e + i) % 2u == 0u) { p->y = ushort(uint(p->y) + (e * 2u + 6u)); } else { p->w = uint(uint(p->w) + (e + 9u)); }
        }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 18u + c * 29u + 11u) & 255u]) % 41u + b[(j + c * 11u + 11u) & 63u] % 31u;
        if (j == 4u && c != 3u) { continue; }
        if (j == 8u && c == 0u) { break; }
        if ((e + j + c) % 2u == 0u) { p->z = uchar(uint(p->z) + (e + 3u)); } else { p->x = uint(uint(p->x) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->z) * 3u + uint(p->x) * 6u) & 255u);
    o[0] = uint(p->z) * 3u + uint(p->x) * 6u + uint(p->v[0]) * 7u + uint(p->v[1]) * 8u + uint(p->v[2]) * 9u + uint(p->v[3]) * 10u + uint(p->y) * 12u + uint(p->w) * 15u + uint(s[0]);
    o[1] = ((uint(p->z) << 1u) ^ (uint(p->x) << 2u) ^ (uint(p->v[0]) << 2u) ^ (uint(p->v[1]) << 3u) ^ (uint(p->v[2]) << 4u) ^ (uint(p->v[3]) << 5u) ^ (uint(p->y) << 4u) ^ (uint(p->w) << 5u)) + o[0] * 31u + c;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S12 v;
    thread S12 *p = &v;
    p->v[0] = int(41u);
    p->v[1] = int(52u);
    p->v[2] = int(63u);
    p->v[3] = int(74u);
    p->y = ushort(80u);
    p->x = uint(93u);
    p->z = uchar(106u);
    p->t = ulong(119u);
    for (uint i = 0u; i < 26u; i++) {
        uint e = b[(i * 15u + c * 5u + 12u) & 63u] % 89u + uint(a[(i * 17u + c * 17u + 36u) & 255u]) % 53u + i;
        if (i % 7u == 4u) { continue; }
        if (i == 24u && c == 0u) { break; }
        if ((e + i * 3u) % 5u == 0u) { p->x = uint(uint(p->x) + (e * 2u + 8u)); }
        else {
            if (c == i % 4u) { p->z = uchar(uint(p->z) + (e + 13u)); } else if (i % 3u == 0u) { p->t += ulong(e + i + 2u); } else { p->v[(i + c + 0u) % 4u] = int(uint(p->v[(i + c + 0u) % 4u]) + (e * 3u + 4u)); }
        }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 19u + c * 29u + 12u) & 255u]) % 41u + b[(j + c * 11u + 12u) & 63u] % 31u;
        if (j == 4u && c != 0u) { continue; }
        if (j == 8u && c == 1u) { break; }
        if ((e + j + c) % 2u == 0u) { p->y = ushort(uint(p->y) + (e + 3u)); } else { p->x = uint(uint(p->x) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->v[0]) * 3u + uint(p->v[1]) * 4u) & 255u);
    o[0] = uint(p->v[0]) * 3u + uint(p->v[1]) * 4u + uint(p->v[2]) * 5u + uint(p->v[3]) * 6u + uint(p->y) * 6u + uint(p->x) * 9u + uint(p->z) * 12u + uint(p->t % 1000003ul) * 9u + uint(s[0]);
    o[1] = ((uint(p->v[0]) << 0u) ^ (uint(p->v[1]) << 1u) ^ (uint(p->v[2]) << 2u) ^ (uint(p->v[3]) << 3u) ^ (uint(p->y) << 2u) ^ (uint(p->x) << 3u) ^ (uint(p->z) << 4u) ^ uint((p->t >> 3ul) % 99991ul)) + o[0] * 31u + c;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S13 v;
    thread S13 *p = &v;
    p->x = uint(72u);
    p->w = int(85u);
    p->v[0] = uchar(58u);
    p->v[1] = uchar(69u);
    p->v[2] = uchar(80u);
    p->v[3] = uchar(91u);
    p->v[4] = uchar(102u);
    p->y = ushort(111u);
    p->z = uchar(124u);
    for (uint i = 0u; i < 27u; i++) {
        uint e = b[(i * 16u + c * 5u + 13u) & 63u] % 89u + uint(a[(i * 18u + c * 17u + 39u) & 255u]) % 53u + i;
        if (i % 8u == 5u) { continue; }
        if (i == 24u && c == 1u) { break; }
        if ((e + c) % 4u == 0u) { p->y = ushort(uint(p->y) + (e + 1u)); }
        else if ((e + i) % 5u == 1u) { p->z = uchar(uint(p->z) + (e * 2u + 3u)); }
        else { p->x = uint(uint(p->x) + (e + i + 5u)); }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 20u + c * 29u + 13u) & 255u]) % 41u + b[(j + c * 11u + 13u) & 63u] % 31u;
        if (j == 4u && c != 1u) { continue; }
        if (j == 8u && c == 2u) { break; }
        if ((e + j + c) % 2u == 0u) { p->v[(j + 2u) % 5u] = uchar(uint(p->v[(j + 2u) % 5u]) + (e + 3u)); } else { p->y = ushort(uint(p->y) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->x) * 3u + uint(p->w) * 5u) & 255u);
    o[0] = uint(p->x) * 3u + uint(p->w) * 5u + uint(p->v[0]) * 7u + uint(p->v[1]) * 8u + uint(p->v[2]) * 9u + uint(p->v[3]) * 10u + uint(p->v[4]) * 11u + uint(p->y) * 12u + uint(p->z) * 15u + uint(s[0]);
    o[1] = ((uint(p->x) << 1u) ^ (uint(p->w) << 1u) ^ (uint(p->v[0]) << 2u) ^ (uint(p->v[1]) << 3u) ^ (uint(p->v[2]) << 4u) ^ (uint(p->v[3]) << 5u) ^ (uint(p->v[4]) << 6u) ^ (uint(p->y) << 4u) ^ (uint(p->z) << 5u)) + o[0] * 31u + c;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S14 v;
    thread S14 *p = &v;
    p->y = ushort(77u);
    p->z = uchar(90u);
    p->x = uint(103u);
    p->v[0] = uint(68u);
    p->v[1] = uint(79u);
    p->v[2] = uint(90u);
    p->w = int(129u);
    for (uint i = 0u; i < 28u; i++) {
        uint e = b[(i * 17u + c * 5u + 14u) & 63u] % 89u + uint(a[(i * 19u + c * 17u + 42u) & 255u]) % 53u + i;
        if (i % 9u == 6u) { continue; }
        if (i == 24u && c == 2u) { break; }
        if ((e ^ i ^ c) % 5u < 2u) {
            if (i % 2u == c % 2u) { p->w += int(e + 7u % 97u); } else { p->y = ushort(uint(p->y) + (e * 3u + 1u)); }
        } else { p->z = uchar(uint(p->z) + (e + 11u)); }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 21u + c * 29u + 14u) & 255u]) % 41u + b[(j + c * 11u + 14u) & 63u] % 31u;
        if (j == 4u && c != 2u) { continue; }
        if (j == 8u && c == 3u) { break; }
        if ((e + j + c) % 2u == 0u) { p->v[(j + 3u) % 3u] = uint(uint(p->v[(j + 3u) % 3u]) + (e + 3u)); } else { p->w += int(e * 2u + 1u % 89u); }
    }
    s[0] = uchar((uint(p->y) * 3u + uint(p->z) * 6u) & 255u);
    o[0] = uint(p->y) * 3u + uint(p->z) * 6u + uint(p->x) * 9u + uint(p->v[0]) * 9u + uint(p->v[1]) * 10u + uint(p->v[2]) * 11u + uint(p->w) * 8u + uint(s[0]);
    o[1] = ((uint(p->y) << 1u) ^ (uint(p->z) << 2u) ^ (uint(p->x) << 3u) ^ (uint(p->v[0]) << 3u) ^ (uint(p->v[1]) << 4u) ^ (uint(p->v[2]) << 5u) ^ (uint(p->w) << 4u)) + o[0] * 31u + c;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S15 v;
    thread S15 *p = &v;
    p->w = uint(82u);
    p->v[0] = uint(57u);
    p->v[1] = uint(68u);
    p->v[2] = uint(79u);
    p->t = ulong(108u);
    p->x = uint(121u);
    p->y = ushort(134u);
    for (uint i = 0u; i < 29u; i++) {
        uint e = b[(i * 18u + c * 5u + 15u) & 63u] % 89u + uint(a[(i * 20u + c * 17u + 45u) & 255u]) % 53u + i;
        if (i % 5u == 2u) { continue; }
        if (i == 27u && c == 3u) { break; }
        if (i < 14u) {
            if ((e + c * 3u) % 6u == 0u) { p->w = uint(uint(p->w) + (e + 2u)); } else { p->v[(i + c + 1u) % 3u] = uint(uint(p->v[(i + c + 1u) % 3u]) + (e + i + 4u)); }
        } else {
            if ((e + i) % 2u == 0u) { p->t += ulong(e * 2u + 6u); } else { p->x = uint(uint(p->x) + (e + 9u)); }
        }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 22u + c * 29u + 15u) & 255u]) % 41u + b[(j + c * 11u + 15u) & 63u] % 31u;
        if (j == 4u && c != 3u) { continue; }
        if (j == 8u && c == 0u) { break; }
        if ((e + j + c) % 2u == 0u) { p->y = ushort(uint(p->y) + (e + 3u)); } else { p->w = uint(uint(p->w) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->w) * 3u + uint(p->v[0]) * 5u) & 255u);
    o[0] = uint(p->w) * 3u + uint(p->v[0]) * 5u + uint(p->v[1]) * 6u + uint(p->v[2]) * 7u + uint(p->t % 1000003ul) * 7u + uint(p->x) * 12u + uint(p->y) * 15u + uint(s[0]);
    o[1] = ((uint(p->w) << 1u) ^ (uint(p->v[0]) << 1u) ^ (uint(p->v[1]) << 2u) ^ (uint(p->v[2]) << 3u) ^ uint((p->t >> 3ul) % 99991ul) ^ (uint(p->x) << 4u) ^ (uint(p->y) << 5u)) + o[0] * 31u + c;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    S16 v;
    thread S16 *p = &v;
    p->x = uint(87u);
    p->y = ushort(100u);
    p->v[0] = ushort(67u);
    p->v[1] = ushort(78u);
    p->v[2] = ushort(89u);
    p->z = uchar(126u);
    p->w = uint(139u);
    for (uint i = 0u; i < 30u; i++) {
        uint e = b[(i * 19u + c * 5u + 16u) & 63u] % 89u + uint(a[(i * 21u + c * 17u + 48u) & 255u]) % 53u + i;
        if (i % 6u == 3u) { continue; }
        if (i == 27u && c == 0u) { break; }
        if ((e + i * 3u) % 5u == 1u) { p->y = ushort(uint(p->y) + (e * 2u + 8u)); }
        else {
            if (c == i % 4u) { p->v[(i + c + 2u) % 3u] = ushort(uint(p->v[(i + c + 2u) % 3u]) + (e + 13u)); } else if (i % 3u == 0u) { p->z = uchar(uint(p->z) + (e + i + 2u)); } else { p->w = uint(uint(p->w) + (e * 3u + 4u)); }
        }
    }
    for (uint j = 0u; j < 9u; j++) {
        uint e = uint(a[(j * 23u + c * 29u + 16u) & 255u]) % 41u + b[(j + c * 11u + 16u) & 63u] % 31u;
        if (j == 4u && c != 0u) { continue; }
        if (j == 8u && c == 1u) { break; }
        if ((e + j + c) % 2u == 0u) { p->x = uint(uint(p->x) + (e + 3u)); } else { p->y = ushort(uint(p->y) + (e * 2u + 1u)); }
    }
    s[0] = uchar((uint(p->x) * 3u + uint(p->y) * 6u) & 255u);
    o[0] = uint(p->x) * 3u + uint(p->y) * 6u + uint(p->v[0]) * 7u + uint(p->v[1]) * 8u + uint(p->v[2]) * 9u + uint(p->z) * 12u + uint(p->w) * 15u + uint(s[0]);
    o[1] = ((uint(p->x) << 1u) ^ (uint(p->y) << 2u) ^ (uint(p->v[0]) << 2u) ^ (uint(p->v[1]) << 3u) ^ (uint(p->v[2]) << 4u) ^ (uint(p->z) << 4u) ^ (uint(p->w) << 5u)) + o[0] * 31u + c;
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

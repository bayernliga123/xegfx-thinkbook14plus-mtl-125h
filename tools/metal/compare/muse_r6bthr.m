// r6bthr: written by Muse; kernels by Muse
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{21184u,176480u},{21712u,179520u},{22480u,180368u},{23264u,179328u}}},
{"q02",{{9968u,30688u},{10640u,32496u},{10608u,30800u},{11328u,32064u}}},
{"q03",{{11776u,32704u},{13520u,38544u},{14048u,38816u},{13664u,34064u}}},
{"q04",{{51872u,124064u},{62688u,144960u},{73504u,177248u},{84320u,197760u}}},
{"q05",{{46144u,65760u},{47776u,69616u},{49824u,76208u},{50256u,74496u}}},
{"q06",{{48512u,81664u},{54208u,97152u},{59904u,114560u},{65600u,122624u}}},
{"q07",{{18480u,96256u},{17968u,90880u},{18080u,82992u},{19584u,90000u}}},
{"q08",{{17824u,23472u},{18464u,22432u},{19104u,18064u},{20256u,22336u}}},
{"q09",{{43680u,89792u},{43824u,89168u},{43968u,90368u},{44160u,89072u}}},
{"q10",{{16800u,47072u},{17712u,43888u},{18624u,44912u},{19536u,46784u}}},
{"q11",{{18800u,43408u},{19392u,44336u},{19920u,46816u},{19312u,43184u}}},
{"q12",{{62880u,203680u},{75232u,254464u},{88096u,306144u},{95328u,324928u}}},
{"q13",{{18272u,41760u},{19360u,45536u},{20448u,46752u},{21536u,50528u}}},
{"q14",{{15632u,39520u},{16912u,39920u},{18192u,41696u},{19472u,42096u}}},
{"q15",{{33072u,72240u},{34736u,73712u},{36096u,79168u},{37152u,76448u}}},
{"q16",{{69040u,267824u},{74800u,271504u},{81216u,279904u},{87408u,286816u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S01 { uint v[4][4]; uint tag; };
struct S02 { float2x2 m; uint v[3][5]; float tail; };
struct In03 { uint v[3]; float2x2 m; };
struct S03 { In03 in[3]; uint tag; };
struct S04 { half3x3 m; ushort v[4][4]; half h; };
struct S05 { uint4 v[3]; int n[2][4]; uint tag; };
struct S06 { float4x4 m; uchar v[16]; uint tag; };
struct S07 { uint v[2][3][2]; float2 p[4]; };
struct S08 { bool f[4][4]; float v[2][4]; uint tag; };
struct S09 { short v[4][3]; int3 p[2]; uint tag; };
struct S10 { float3x3 m; uint2 v[4]; uint tag; };
struct In11 { float2x2 m; uint v[2]; };
struct S11 { In11 in[4]; float tail[3]; };
struct S12 { uchar v[3][6]; ushort w[2][4]; char n[8]; };
struct S13 { float v[2][3][2]; half2 p[4]; uint tag; };
struct Leaf14 { uint v[2]; float2x2 m; };
struct Mid14 { Leaf14 leaf[2]; uint n; };
struct S14 { Mid14 mid[2]; uint tag; };
struct In15 { float3x3 m; uint v[3]; };
struct S15 { In15 in[2]; uint tag; };
struct In16 { uint4 v[2]; float2x2 m; ushort n[3]; };
struct S16 { In16 in[2]; float4x4 big; uchar tail[8]; uint tag; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S01 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    tg.v[l >> 2][((l & 3u) + c) & 3u] = uint(a[(i * 5u + c * 37u) & 255u]) % 17u + (b[(i + c * 11u) & 63u] % 13u) + g * 3u + 1u;
    if (l == 3u) tg.tag = 20u + c * 7u + g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S01 mine = tg;
    uint sum = mine.tag;
    uint wsum = mine.tag * 2u;
    for (uint r = 0u; r < 4u; r++)
        for (uint q = 0u; q < 4u; q++) {
            sum += mine.v[r][q];
            wsum += mine.v[r][q] * (r * 4u + q + 1u);
        }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l, memory_order_relaxed);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S02 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 15u) tg.v[l / 5u][(l % 5u + c) % 5u] = uint(a[(i * 3u + 9u + c) & 255u]) % 11u + g + 1u;
    if (l < 4u) tg.m[l & 1u][((l >> 1) + c) & 1u] = float(uint(a[(i + 40u) & 255u]) % 7u) + 0.5f * float(c + 1u);
    if (l == 15u) tg.tail = 2.5f + float(g) + float(c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S02 mine = tg;
    float fsum = mine.tail + mine.m[0][0] + mine.m[0][1] + mine.m[1][0] + mine.m[1][1];
    uint sum = 0u;
    uint wsum = 0u;
    for (uint r = 0u; r < 3u; r++)
        for (uint q = 0u; q < 5u; q++) {
            sum += mine.v[r][q];
            wsum += mine.v[r][q] * (r + q + 1u);
        }
    atomic_fetch_add_explicit(&o[0], sum + uint(fsum * 2.0f), memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + uint(fsum) + l * 2u, memory_order_relaxed);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S03 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 9u) tg.in[l / 3u].v[(l % 3u + c) % 3u] = uint(a[(i * 7u + c * 3u) & 255u]) % 19u + (b[i & 63u] % 5u) + 1u;
    if (l >= 9u && l < 15u) {
        uint k = l - 9u;
        tg.in[k % 3u].m[k / 3u][(k + c) & 1u] = float(k + 1u) + 0.5f * float(g + c);
    }
    if (l == 15u) tg.tag = 30u + c * 3u + g * 5u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S03 mine = tg;
    uint sum = mine.tag;
    uint wsum = 0u;
    for (uint r = 0u; r < 3u; r++) {
        for (uint q = 0u; q < 3u; q++) {
            sum += mine.in[r].v[q];
            wsum += mine.in[r].v[q] * (r * 3u + q + 1u);
        }
        sum += uint((mine.in[r].m[0][0] + mine.in[r].m[0][1] + mine.in[r].m[1][0] + mine.in[r].m[1][1]) * 2.0f);
        wsum += uint(mine.in[r].m[0][0] + mine.in[r].m[1][1]) * (r + 1u);
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l, memory_order_relaxed);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S04 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    tg.v[l >> 2][((l & 3u) + c) & 3u] = ushort(uint(a[(i * 11u + 5u) & 255u]) % 90u + c * 10u + g);
    if (l < 9u) tg.m[l / 3u][(l % 3u + c) % 3u] = half(float(l + 1u) + 0.5f * float(c));
    if (l == 15u) tg.h = half(3.5f + float(g));
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S04 mine = tg;
    uint sum = uint(float(mine.h) * 2.0f);
    uint wsum = 0u;
    for (uint r = 0u; r < 4u; r++)
        for (uint q = 0u; q < 4u; q++) {
            sum += uint(mine.v[r][q]);
            wsum += uint(mine.v[r][q]) * (q + 1u);
        }
    for (uint r = 0u; r < 3u; r++)
        for (uint q = 0u; q < 3u; q++) {
            sum += uint(float(mine.m[r][q]) * 2.0f);
            wsum += uint(float(mine.m[r][q])) * (r + 1u);
        }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l * 3u, memory_order_relaxed);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S05 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 12u) tg.v[l >> 2][((l & 3u) + c) & 3u] = uint(a[(i * 13u + c) & 255u]) % 23u + g * 2u + 1u;
    if (l < 8u) tg.n[l >> 2][((l & 3u) + c) & 3u] = int(uint(a[(i + 80u) & 255u]) % 31u) - 15 + int(c) * 2;
    if (l == 15u) tg.tag = 40u + g * 4u + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S05 mine = tg;
    int total = int(mine.tag);
    uint wsum = 0u;
    for (uint r = 0u; r < 3u; r++)
        for (uint q = 0u; q < 4u; q++) {
            total += int(mine.v[r][q]);
            wsum += mine.v[r][q] * (r + q + 1u);
        }
    for (uint r = 0u; r < 2u; r++)
        for (uint q = 0u; q < 4u; q++) {
            total += mine.n[r][q];
            wsum += uint(mine.n[r][q] + 20) * (q + 1u);
        }
    atomic_fetch_add_explicit(&o[0], uint(total + 500), memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l, memory_order_relaxed);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S06 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    tg.v[(l * 5u + c) & 15u] = uchar(uint(a[(i * 3u + 17u) & 255u]) % 60u + c * 5u + g);
    tg.m[l & 3u][((l >> 2) + c) & 3u] = float(uint(b[(i + c * 7u) & 63u]) % 9u) + 0.25f * float(l & 3u);
    if (l == 0u) tg.tag = 12u + c * 9u + g * 2u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S06 mine = tg;
    uint sum = mine.tag;
    uint wsum = 0u;
    for (uint q = 0u; q < 16u; q++) {
        sum += uint(mine.v[q]);
        wsum += uint(mine.v[q]) * ((q & 3u) + 1u);
    }
    for (uint r = 0u; r < 4u; r++)
        for (uint q = 0u; q < 4u; q++) {
            sum += uint(mine.m[r][q] * 4.0f);
            wsum += uint(mine.m[r][q]) * (r + 1u);
        }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l * 2u, memory_order_relaxed);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S07 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 12u) tg.v[l / 6u][(l >> 1) % 3u][(l + c) & 1u] = uint(a[(i * 17u + c * 5u) & 255u]) % 29u + g + 1u;
    if (l < 8u) tg.p[l >> 1][(l + c) & 1u] = float(l + 1u) + 0.5f * float(c + g);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S07 mine = tg;
    uint sum = 0u;
    uint wsum = 0u;
    for (uint r = 0u; r < 2u; r++)
        for (uint q = 0u; q < 3u; q++)
            for (uint t = 0u; t < 2u; t++) {
                sum += mine.v[r][q][t];
                wsum += mine.v[r][q][t] * (r * 6u + q * 2u + t + 1u);
            }
    for (uint q = 0u; q < 4u; q++) {
        sum += uint((mine.p[q][0] + mine.p[q][1]) * 2.0f);
        wsum += uint(mine.p[q][0]) * (q + 1u) + uint(mine.p[q][1]) * (q + 2u);
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l, memory_order_relaxed);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S08 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    tg.f[l >> 2][((l & 3u) + c) & 3u] = ((uint(a[(i * 7u + 3u) & 255u]) >> (l & 3u)) & 1u) != 0u;
    if (l < 8u) tg.v[l >> 2][((l & 3u) + c) & 3u] = float(uint(a[(i + 120u) & 255u]) % 13u) + 0.25f * float(c + 1u);
    if (l == 15u) tg.tag = 25u + c * 6u + g * 3u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S08 mine = tg;
    uint sum = mine.tag;
    uint wsum = 0u;
    for (uint r = 0u; r < 4u; r++)
        for (uint q = 0u; q < 4u; q++) {
            uint bit = mine.f[r][q] ? (r * 4u + q + 3u) : 1u;
            sum += bit;
            wsum += bit * (q + 2u);
        }
    for (uint r = 0u; r < 2u; r++)
        for (uint q = 0u; q < 4u; q++) {
            sum += uint(mine.v[r][q] * 4.0f);
            wsum += uint(mine.v[r][q]) * (r + q + 1u);
        }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l * 2u, memory_order_relaxed);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S09 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 12u) tg.v[l / 3u][(l % 3u + c) % 3u] = short(int(uint(a[(i * 19u + 1u) & 255u]) % 70u) - 35 + int(g) * 4);
    if (l < 6u) tg.p[l / 3u][(l % 3u + c) % 3u] = int(uint(b[(i + c * 13u) & 63u]) % 41u) - 20;
    if (l == 15u) tg.tag = 50u + c * 4u + g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S09 mine = tg;
    int total = int(mine.tag);
    uint wsum = 0u;
    for (uint r = 0u; r < 4u; r++)
        for (uint q = 0u; q < 3u; q++) {
            total += int(mine.v[r][q]);
            wsum += uint(int(mine.v[r][q]) + 40) * (q + 1u);
        }
    for (uint r = 0u; r < 2u; r++)
        for (uint q = 0u; q < 3u; q++) {
            total += mine.p[r][q];
            wsum += uint(mine.p[r][q] + 25) * (r + q + 1u);
        }
    atomic_fetch_add_explicit(&o[0], uint(total + 600), memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l, memory_order_relaxed);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S10 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 3u) tg.m[(l + c) % 3u] = float3(float(l * 3u + 1u + g), float(l + 2u) + 0.5f * float(c), float(uint(a[(i + 30u) & 255u]) % 8u) + 1.0f);
    if (l < 8u) tg.v[l >> 1][(l + c) & 1u] = uint(a[(i * 23u + c * 7u) & 255u]) % 31u + g * 2u + 1u;
    if (l == 15u) tg.tag = 18u + c * 11u + g * 2u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S10 mine = tg;
    uint sum = mine.tag;
    uint wsum = 0u;
    for (uint r = 0u; r < 3u; r++)
        for (uint q = 0u; q < 3u; q++) {
            sum += uint(mine.m[r][q] * 2.0f);
            wsum += uint(mine.m[r][q]) * (r * 3u + q + 1u);
        }
    for (uint r = 0u; r < 4u; r++)
        for (uint q = 0u; q < 2u; q++) {
            sum += mine.v[r][q];
            wsum += mine.v[r][q] * (r + q + 1u);
        }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l * 3u, memory_order_relaxed);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S11 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    tg.in[l >> 2].m[(l >> 1) & 1u][(l + c) & 1u] = float(uint(a[(i * 5u + 50u) & 255u]) % 10u) + 0.5f * float(l & 1u);
    if (l < 8u) tg.in[l >> 1].v[(l + c) & 1u] = uint(b[(i + c * 9u) & 63u]) % 17u + g + 1u;
    if (l < 3u) tg.tail[(l + c) % 3u] = float(l + 4u) + 0.25f * float(g + c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S11 mine = tg;
    uint sum = 0u;
    uint wsum = 0u;
    for (uint r = 0u; r < 4u; r++) {
        for (uint q = 0u; q < 2u; q++)
            for (uint t = 0u; t < 2u; t++) {
                sum += uint(mine.in[r].m[q][t] * 2.0f);
                wsum += uint(mine.in[r].m[q][t]) * (r + q + t + 1u);
            }
        for (uint q = 0u; q < 2u; q++) {
            sum += mine.in[r].v[q];
            wsum += mine.in[r].v[q] * (r * 2u + q + 1u);
        }
    }
    for (uint q = 0u; q < 3u; q++) {
        sum += uint(mine.tail[q] * 4.0f);
        wsum += uint(mine.tail[q]) * (q + 2u);
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l, memory_order_relaxed);
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S12 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 15u) tg.v[l / 6u][(l % 6u + c) % 6u] = uchar(uint(a[(i * 29u + c) & 255u]) % 80u + g * 3u);
    if (l < 8u) tg.w[l >> 2][((l & 3u) + c) & 3u] = ushort(uint(b[(i + 20u) & 63u]) % 200u + c * 17u);
    if (l < 8u) tg.n[(l * 3u + c) & 7u] = char(int(uint(a[(i + 150u) & 255u]) % 50u) - 25);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S12 mine = tg;
    int total = 0;
    uint wsum = 0u;
    for (uint r = 0u; r < 3u; r++)
        for (uint q = 0u; q < 6u; q++) {
            total += int(mine.v[r][q]);
            wsum += uint(mine.v[r][q]) * (q + 1u);
        }
    for (uint r = 0u; r < 2u; r++)
        for (uint q = 0u; q < 4u; q++) {
            total += int(mine.w[r][q]);
            wsum += uint(mine.w[r][q]) * (r + q + 1u);
        }
    for (uint q = 0u; q < 8u; q++) {
        total += int(mine.n[q]);
        wsum += uint(int(mine.n[q]) + 30) * (q + 1u);
    }
    atomic_fetch_add_explicit(&o[0], uint(total + 300), memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l * 2u, memory_order_relaxed);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S13 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 12u) tg.v[l / 6u][(l >> 1) % 3u][(l + c) & 1u] = float(uint(a[(i * 31u + 7u) & 255u]) % 12u) + 0.5f * float(c + 1u);
    if (l < 8u) tg.p[l >> 1][(l + c) & 1u] = half(float(l + 2u) + 0.5f * float(g));
    if (l == 15u) tg.tag = 33u + c * 5u + g * 7u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S13 mine = tg;
    uint sum = mine.tag;
    uint wsum = 0u;
    for (uint r = 0u; r < 2u; r++)
        for (uint q = 0u; q < 3u; q++)
            for (uint t = 0u; t < 2u; t++) {
                sum += uint(mine.v[r][q][t] * 2.0f);
                wsum += uint(mine.v[r][q][t]) * (r * 6u + q * 2u + t + 1u);
            }
    for (uint q = 0u; q < 4u; q++) {
        sum += uint((float(mine.p[q][0]) + float(mine.p[q][1])) * 2.0f);
        wsum += uint(float(mine.p[q][0])) * (q + 1u) + uint(float(mine.p[q][1])) * (q + 3u);
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l, memory_order_relaxed);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S14 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 8u) tg.mid[l >> 2].leaf[(l >> 1) & 1u].v[(l + c) & 1u] = uint(a[(i * 37u + c * 3u) & 255u]) % 21u + g + 1u;
    if (l >= 8u) {
        uint k = l - 8u;
        tg.mid[k >> 2].leaf[(k >> 1) & 1u].m[(k & 1u)][(k + c) & 1u] = float(k + 1u) + 0.5f * float(g + c);
    }
    if (l == 1u) tg.mid[0].n = 14u + c * 3u;
    if (l == 2u) tg.mid[1].n = 22u + g * 4u + c;
    if (l == 15u) tg.tag = 27u + c * 8u + g;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S14 mine = tg;
    uint sum = mine.tag;
    uint wsum = 0u;
    for (uint r = 0u; r < 2u; r++) {
        sum += mine.mid[r].n;
        wsum += mine.mid[r].n * (r + 2u);
        for (uint q = 0u; q < 2u; q++) {
            for (uint t = 0u; t < 2u; t++) {
                sum += mine.mid[r].leaf[q].v[t];
                wsum += mine.mid[r].leaf[q].v[t] * (r * 4u + q * 2u + t + 1u);
                sum += uint(mine.mid[r].leaf[q].m[t][0] * 2.0f) + uint(mine.mid[r].leaf[q].m[t][1] * 2.0f);
                wsum += uint(mine.mid[r].leaf[q].m[t][0]) * (t + 1u) + uint(mine.mid[r].leaf[q].m[t][1]) * (t + 2u);
            }
        }
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l * 2u, memory_order_relaxed);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S15 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 9u) tg.in[0].m[l / 3u][(l % 3u + c) % 3u] = float(uint(a[(i * 41u + 11u) & 255u]) % 11u) + 0.5f * float(c);
    if (l >= 9u && l < 16u) {
        uint k = l - 9u;
        tg.in[1].m[k / 3u][(k % 3u + c) % 3u] = float(k + 3u) + 0.25f * float(g + 1u);
    }
    if (l < 6u) tg.in[l / 3u].v[(l % 3u + c) % 3u] = uint(b[(i + c * 15u) & 63u]) % 19u + g * 3u + 1u;
    if (l == 15u) tg.tag = 44u + c * 2u + g * 6u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S15 mine = tg;
    uint sum = mine.tag;
    uint wsum = 0u;
    for (uint r = 0u; r < 2u; r++) {
        for (uint q = 0u; q < 3u; q++) {
            for (uint t = 0u; t < 3u; t++) {
                sum += uint(mine.in[r].m[q][t] * 4.0f);
                wsum += uint(mine.in[r].m[q][t]) * (r * 9u + q * 3u + t + 1u);
            }
            sum += mine.in[r].v[q];
            wsum += mine.in[r].v[q] * (r * 3u + q + 1u);
        }
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l, memory_order_relaxed);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup S16 tg;
    if (l == 0u) tg = {};
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 16u) tg.in[l >> 3].v[(l >> 2) & 1u][((l & 3u) + c) & 3u] = uint(a[(i * 43u + c * 9u) & 255u]) % 27u + g + 1u;
    if (l < 8u) tg.in[l >> 2].m[(l >> 1) & 1u][(l + c) & 1u] = float(l + 1u) + 0.5f * float(c + g);
    if (l < 6u) tg.in[l / 3u].n[(l % 3u + c) % 3u] = ushort(uint(b[(i + 33u) & 63u]) % 120u + c * 13u);
    if (l < 16u) tg.big[l & 3u][((l >> 2) + c) & 3u] = float(uint(a[(i + 200u) & 255u]) % 7u) + 0.25f * float(l & 3u);
    if (l < 8u) tg.tail[(l * 3u + c) & 7u] = uchar(uint(a[(i * 3u + 90u) & 255u]) % 55u + g * 2u);
    if (l == 15u) tg.tag = 36u + c * 10u + g * 3u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    S16 mine = tg;
    uint sum = mine.tag;
    uint wsum = 0u;
    for (uint r = 0u; r < 2u; r++) {
        for (uint q = 0u; q < 2u; q++) {
            for (uint t = 0u; t < 4u; t++) {
                sum += mine.in[r].v[q][t];
                wsum += mine.in[r].v[q][t] * (r * 8u + q * 4u + t + 1u);
            }
            for (uint t = 0u; t < 2u; t++) {
                sum += uint(mine.in[r].m[q][t] * 2.0f);
                wsum += uint(mine.in[r].m[q][t]) * (r + q + t + 1u);
            }
        }
        for (uint q = 0u; q < 3u; q++) {
            sum += uint(mine.in[r].n[q]);
            wsum += uint(mine.in[r].n[q]) * (q + 1u);
        }
    }
    for (uint r = 0u; r < 4u; r++)
        for (uint q = 0u; q < 4u; q++) {
            sum += uint(mine.big[r][q] * 4.0f);
            wsum += uint(mine.big[r][q]) * (r + 1u);
        }
    for (uint q = 0u; q < 8u; q++) {
        sum += uint(mine.tail[q]);
        wsum += uint(mine.tail[q]) * (q + 1u);
    }
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], wsum + l * 2u, memory_order_relaxed);
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0, 16); memset(sc.contents, 0xee, 256);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4];
            [x dispatchThreads:MTLSizeMake(64,1,1) threadsPerThreadgroup:MTLSizeMake(16,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

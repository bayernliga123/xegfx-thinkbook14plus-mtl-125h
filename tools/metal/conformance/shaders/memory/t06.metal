#include <metal_stdlib>
using namespace metal;

struct TgRec {
    uint m[4];
    uint tag;
};

__attribute__((noinline))
uint tg_pick(threadgroup TgRec *p, uint idx, uint lane) {
    return p[idx].m[lane] ^ p[idx].tag;
}

kernel void k(
    device uint *o [[buffer(0)]],
    constant uint &c [[buffer(1)]],
    device uint *b [[buffer(2)]],
    texture2d<uint> t0 [[texture(0)]],
    texture2d<uint> t1 [[texture(1)]],
    texture2d<uint, access::read_write> w [[texture(2)]],
    uint i [[thread_position_in_grid]])
{
    // Each thread i exclusively owns slots 2*i and 2*i + 1: zero data races.
    threadgroup TgRec tg[32];
    for (uint s = 0u; s < 2u; ++s) {
        uint slot = 2u * i + s;
        uint base = ((i + s * 7u) & 7u) * 5u;
        tg[slot].m[0] = b[base];
        tg[slot].m[1] = b[base + 1u];
        tg[slot].m[2] = b[base + 2u];
        tg[slot].m[3] = b[base + 3u];
        tg[slot].tag = b[base + 4u] ^ (slot * 13u);
    }

    // Alias pointer to tg root alongside direct array indexing (tests declared_pointee / starts_at_array_element).
    threadgroup TgRec *alias = (threadgroup TgRec *)tg;
    uint direct = tg[2u * i + (c & 1u)].m[c] ^ alias[2u * i + 1u].tag;
    uint h0 = tg_pick(tg, 2u * i + (c & 1u), (c + 1u) & 3u);
    uint h1 = tg_pick(&tg[2u * i], 1u, (i + c) & 3u);

    o[i] = direct + (h0 ^ (h1 * 3u));
}

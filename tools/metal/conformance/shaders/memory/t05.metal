#include <metal_stdlib>
using namespace metal;

// Member 0 is an array of 4 uints, member 1 is a uint:
// [1, 1] is ambiguous between rec[1].b and rec[0].a[1] without record_steps.
struct Rec {
    uint a[4];
    uint b;
};

__attribute__((noinline))
uint step_helper(thread Rec *p, int k, uint lane) {
    uint x = p[1].b;
    uint y = p[k].a[lane];
    thread Rec *q = p + 1;
    uint z = q[0].a[(lane + 1u) & 3u];
    return (x ^ (y * 3u)) + z;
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
    thread Rec flat[8];
    for (uint idx = 0u; idx < 8u; ++idx) {
        uint base = idx * 5u + (i & 7u);
        flat[idx].a[0] = b[base];
        flat[idx].a[1] = b[base + 1u];
        flat[idx].a[2] = b[base + 2u];
        flat[idx].a[3] = b[base + 3u];
        flat[idx].b = b[base + 4u];
    }

    // Call 1: &flat[c] with constant step 1 (all indices in 0..4 < 8).
    uint v0 = step_helper(&flat[c], 1, i & 3u);
    // Call 2: &flat[0] with dynamic step k = c (mixed widths + second inline copy).
    uint v1 = step_helper(&flat[0], int(c), (i + 1u) & 3u);
    // Call 3: &flat[c + 1] with backwards step -1 (indices in 0..5 < 8).
    uint v2 = step_helper(&flat[c + 1u], -1, (i + 2u) & 3u);

    // 2D array within-row helper call (indices stay strictly inside row r).
    thread Rec grid[2][4];
    for (uint r = 0u; r < 2u; ++r) {
        for (uint col = 0u; col < 4u; ++col) {
            grid[r][col] = flat[r * 4u + col];
        }
    }
    uint row = c & 1u;
    uint col0 = (c >> 1u) & 1u;
    uint v3 = step_helper(&grid[row][col0], 1, (i + 3u) & 3u);

    o[i] = v0 ^ (v1 * 5u) ^ v2 ^ (v3 * 7u);
}

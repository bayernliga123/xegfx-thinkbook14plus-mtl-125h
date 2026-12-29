#include <metal_stdlib>
using namespace metal;

struct RowRec {
    uint v[3];
    uint w;
};

__attribute__((noinline))
uint dev_step(device const RowRec *p, int k, uint lane) {
    return (p[1].w ^ p[k].v[lane]) + p[0].v[(lane + 1u) % 3u];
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
    // 2D row-of-records view over b[0..63] (16 RowRec = 4 rows x 4 cols).
    using Row4 = RowRec[4];
    device const Row4 *rows = (device const Row4 *)b;
    uint r = (i + c) & 3u;
    uint col = ((i >> 2u) + c) & 3u;
    uint lane = (i + c) % 3u;
    uint from_rows = rows[r][col].v[lane] ^ rows[(r + 1u) & 3u][col].w;

    // Helper called twice with different device record pointers and positive/negative steps.
    device const RowRec *recs = (device const RowRec *)b;
    uint h0 = dev_step(&recs[c], 1, lane);
    uint h1 = dev_step(&recs[(i & 3u) + 1u], -1, (lane + 1u) % 3u);

    o[i] = from_rows + (h0 ^ (h1 * 3u));
}

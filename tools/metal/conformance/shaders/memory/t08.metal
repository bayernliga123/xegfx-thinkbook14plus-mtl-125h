#include <metal_stdlib>
using namespace metal;

struct __attribute__((packed)) Mix {
    uchar tag;
    packed_ushort3 h;
    ushort tail;
};

kernel void k(
    device uint *o [[buffer(0)]],
    constant uint &c [[buffer(1)]],
    device uint *b [[buffer(2)]],
    texture2d<uint> t0 [[texture(0)]],
    texture2d<uint> t1 [[texture(1)]],
    texture2d<uint, access::read_write> w [[texture(2)]],
    uint i [[thread_position_in_grid]])
{
    device const uchar *base = (device const uchar *)b;
    thread Mix acc;
    acc.tag = uchar(i);
    acc.h = packed_ushort3(ushort(0), ushort(0), ushort(0));
    acc.tail = 0u;

    uint sum = 0u;
    for (uint step = 0u; step < 4u; ++step) {
        uint off = ((i & 3u) * 9u) + (step * 9u) + c;
        device const Mix *p = (device const Mix *)(base + off);
        // Branch where only one side copies the packed struct into thread memory (llvm.memcpy align 1).
        if (((i + step + c) & 1u) != 0u) {
            acc = *p;
            sum ^= (uint(acc.h[0]) | (uint(acc.h[1]) << 16u)) + uint(acc.h[2]) + uint(acc.tail) + uint(acc.tag);
        } else {
            uint lane = (i + step) % 3u;
            sum += (uint(p->h[lane]) << 8u) ^ uint(p->tail) ^ uint(p->tag);
        }
    }

    uint tx = t0.read(uint2(i & 7u, ((i >> 3u) + c) & 7u)).x;
    o[i] = (sum ^ (uint(acc.tail) * 31u)) + tx;
}

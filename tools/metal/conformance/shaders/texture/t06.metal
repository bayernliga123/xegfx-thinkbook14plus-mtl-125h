#include <metal_stdlib>
using namespace metal;

struct TexEnv {
    thread texture2d<uint> *p0;
    thread texture2d<uint> *p1;
};

__attribute__((noinline))
static uint read_env(const thread TexEnv &env, uint sel, uint2 coord) {
    if (sel == 0u) {
        return env.p0->read(coord).x;
    }
    return env.p1->read(coord).x;
}

kernel void k(device uint *o [[buffer(0)]],
              constant uint &c [[buffer(1)]],
              device uint *b [[buffer(2)]],
              texture2d<uint> t0 [[texture(0)]],
              texture2d<uint> t1 [[texture(1)]],
              texture2d<uint, access::read_write> w [[texture(2)]],
              uint i [[thread_position_in_grid]]) {
    texture2d<uint> v0 = t0;
    texture2d<uint> v1 = t1;
    TexEnv env = { &v0, &v1 };
    if (((c + i) & 1u) != 0u) {
        env.p0 = &v1;
    }
    if ((c & 2u) != 0u) {
        v0 = t1;
    }
    if (c == 3u) {
        v1 = t0;
    }
    uint2 coord = uint2(i & 7u, i >> 3u);
    uint r0 = read_env(env, i & 1u, coord);
    uint r1 = read_env(env, (i ^ 1u) & 1u, coord);
    o[i] = r0 + r1 * 10u;
}

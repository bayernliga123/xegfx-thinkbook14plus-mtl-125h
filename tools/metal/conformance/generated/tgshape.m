// tgshape: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{7872u,64u},{7936u,6464u},{8000u,12864u},{8064u,19264u}}},
{"q02",{{7392u,64u},{8032u,68u},{8672u,72u},{9312u,76u}}},
{"q03",{{147584u,148928u},{148736u,150080u},{149888u,151232u},{151040u,152384u}}},
{"q04",{{11072u,884u},{35648u,3044u},{60224u,4948u},{84800u,6852u}}},
{"q05",{{112u,152968u},{112u,145352u},{112u,153736u},{112u,145352u}}},
{"q06",{{15296u,10624u},{15296u,11648u},{15296u,12672u},{15296u,13696u}}},
{"q07",{{7776u,63680u},{14176u,118080u},{20576u,172480u},{26976u,226880u}}},
{"q08",{{7936u,2668u},{8000u,2700u},{8064u,2732u},{8128u,2764u}}},
{"q09",{{207u,77136u},{271u,83541u},{335u,89945u},{399u,96350u}}},
{"q10",{{130560u,2308u},{131584u,2144u},{132608u,1920u},{133632u,1952u}}},
{"q11",{{68772u,3460u},{68836u,3460u},{68900u,3460u},{68964u,3460u}}},
{"q12",{{12192u,119712u},{12256u,120256u},{12320u,120800u},{12384u,121344u}}},
{"q13",{{7392u,65312u},{7456u,65856u},{7520u,66400u},{7584u,66944u}}},
{"q14",{{6848u,8096u},{12032u,14496u},{21312u,20896u},{30592u,27296u}}},
{"q15",{{18656u,26048u},{26304u,33760u},{33632u,41152u},{41536u,49120u}}},
{"q16",{{20160u,12944u},{25344u,29152u},{30528u,48624u},{35712u,71360u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Shared { uint vals[16]; atomic_uint counter; uint total; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup float4 tile[16];
    tile[l] = float4(float(a[i]) + float(c), float(l), float(c), 1.0f);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        float4 sum = float4(0.0f);
        for (uint k = 0; k < 16; k++) sum += tile[k];
        atomic_fetch_add_explicit(&o[0], uint(sum.x + sum.y), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], uint(sum.z * 100.0f + sum.w), memory_order_relaxed);
    }
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup Shared sh;
    if (l == 0) {
        atomic_store_explicit(&sh.counter, 0u, memory_order_relaxed);
        sh.total = 0;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint ticket = atomic_fetch_add_explicit(&sh.counter, 1u, memory_order_relaxed);
    sh.vals[ticket] = uint(a[i]) + 10u * c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint sum = 0;
        for (uint k = 0; k < 16; k++) sum += sh.vals[k];
        sh.total = sum;
        uint counter = atomic_load_explicit(&sh.counter, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[0], sh.total, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], counter + c, memory_order_relaxed);
    }
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint tile[8][8];
    threadgroup uint colSum[8];
    threadgroup uint rowSum[8];
    for (uint t = 0; t < 4; t++) {
        uint idx = l * 4 + t;
        tile[idx / 8][idx % 8] = uint(a[g * 64 + idx]) + c;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 8) {
        uint cs = 0;
        uint rs = 0;
        for (uint k = 0; k < 8; k++) {
            cs += tile[k][l];
            rs += tile[l][k];
        }
        colSum[l] = cs;
        rowSum[l] = rs;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint x = 0;
        uint y = 0;
        for (uint k = 0; k < 8; k++) {
            x += (k + 1) * colSum[k];
            y += (k + 1) * rowSum[k];
        }
        atomic_fetch_add_explicit(&o[0], x, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], y, memory_order_relaxed);
    }
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup ushort raw[16];
    threadgroup uint packed[8];
    raw[l] = ushort(uint(a[i]) + (c << 8));
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 8) packed[l] = uint(raw[2 * l]) | (uint(raw[2 * l + 1]) << 16);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint lo = 0;
        uint hi = 0;
        for (uint k = 0; k < 8; k++) {
            lo += packed[k] & 0xffffu;
            hi += packed[k] >> 16;
        }
        atomic_fetch_add_explicit(&o[0], lo + 2u * hi, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], (packed[c] & 0xffffu) + (packed[c] >> 16), memory_order_relaxed);
    }
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup bool visited[64];
    for (uint t = 0; t < 4; t++) visited[l * 4 + t] = false;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    visited[l * 4 + ((uint(a[i]) + c) & 3u)] = true;
    visited[l * 4 + (((uint(a[i]) >> 3) + 2u * c) & 3u)] = true;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint count = 0;
        uint weighted = 0;
        for (uint k = 0; k < 64; k++) {
            if (visited[k]) {
                count += 1;
                weighted += k * k;
            }
        }
        atomic_fetch_add_explicit(&o[0], count, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], weighted, memory_order_relaxed);
    }
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uchar4 tile[16];
    tile[l] = uchar4(a[i], a[i + 64], a[i + 128], uchar((a[i + 192] >> 2) + 16u * c));
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint sx = 0;
        uint sy = 0;
        uint sz = 0;
        uint sw = 0;
        for (uint k = 0; k < 16; k++) {
            sx += uint(tile[k].x);
            sy += uint(tile[k].y);
            sz += uint(tile[k].z);
            sw += uint(tile[k].w);
        }
        atomic_fetch_add_explicit(&o[0], sx + sy, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], sz + sw, memory_order_relaxed);
    }
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint ring[16];
    ring[l] = uint(a[i]) + 100u * c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint round = 0; round < 3; round++) {
        uint v = ring[(l + 15u) & 15u];
        threadgroup_barrier(mem_flags::mem_threadgroup);
        ring[l] = v + round + 1u;
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    atomic_fetch_add_explicit(&o[0], ring[l], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], ring[l] * (l + 1u), memory_order_relaxed);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup packed_float3 tile[16];
    tile[l].x = float(a[i]) + float(c);
    tile[l].y = float(l + 1u);
    tile[l].z = float(g + 2u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        float sx = 0.0f;
        float sy = 0.0f;
        float sz = 0.0f;
        for (uint k = 0; k < 16; k++) {
            sx += tile[k].x;
            sy += tile[k].y;
            sz += tile[k].z;
        }
        atomic_fetch_add_explicit(&o[0], uint(sx + sy), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], uint(sz * 10.0f + tile[c].x), memory_order_relaxed);
    }
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint depths[16];
    depths[l] = uint(a[i]) + 16u * c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint mn = depths[0];
        uint mx = depths[0];
        uint count = 0;
        for (uint k = 0; k < 16; k++) {
            mn = min(mn, depths[k]);
            mx = max(mx, depths[k]);
            if (depths[k] < 128u + 32u * c) count += 1;
        }
        atomic_fetch_add_explicit(&o[0], mn, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], mx * 100u + count, memory_order_relaxed);
    }
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint tile[8][8];
    for (uint t = 0; t < 4; t++) {
        uint idx = l * 4 + t;
        tile[idx / 8][idx % 8] = uint(a[g * 64 + idx]) + c;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint local = 0;
    for (uint t = 0; t < 4; t++) {
        uint idx = l * 4 + t;
        int r = int(idx / 8);
        int col = int(idx % 8);
        local += tile[max(r - 1, 0)][col] + tile[min(r + 1, 7)][col]
               + tile[r][max(col - 1, 0)] + tile[r][min(col + 1, 7)];
    }
    atomic_fetch_add_explicit(&o[0], local, memory_order_relaxed);
    if (l == 0) {
        int r = int(c);
        int col = int(7u - c);
        uint v = tile[max(r - 1, 0)][col] + tile[min(r + 1, 7)][col]
               + tile[r][max(col - 1, 0)] + tile[r][min(col + 1, 7)];
        atomic_fetch_add_explicit(&o[1], v, memory_order_relaxed);
    }
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint2 tile[16];
    tile[l].x = uint(a[i]) * (l + 1u) + c;
    tile[l].y = (b[i] % 97u) + l;
    tile[l].x += tile[l].y;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint sx = 0;
        uint sy = 0;
        for (uint k = 0; k < 16; k++) {
            sx += tile[k].x;
            sy += tile[k].y;
        }
        atomic_fetch_add_explicit(&o[0], sx, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], sy, memory_order_relaxed);
    }
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint idx[16];
    threadgroup uint vals[16];
    idx[l] = (l * 7u + 3u * c) & 15u;
    vals[l] = uint(a[i]) + 10u * l + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint src = idx[l];
    uint v = vals[src];
    atomic_fetch_add_explicit(&o[0], v, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], v * (src + 1u), memory_order_relaxed);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint vals[16];
    vals[l] = uint(a[i]) + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint ss = simd_sum(vals[l]);
    uint ss2 = simd_sum(vals[l] * (l + 1u));
    if (simd_is_first()) {
        atomic_fetch_add_explicit(&o[0], ss, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], ss2, memory_order_relaxed);
    }
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint bc[4];
    if (l == 0) {
        for (uint k = 0; k < 4; k++) bc[k] = uint(a[g * 16 + k * 5]) + 10u * k + 100u * c;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(&o[0], bc[c], memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], bc[(l + c) & 3u], memory_order_relaxed);
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup float weights[16];
    threadgroup ushort codes[16];
    weights[l] = float((l & 3u) + 1u + c);
    codes[l] = ushort(uint(a[i]) + c);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint src = l ^ c;
    uint v1 = uint(float(codes[src]) * weights[l]);
    uint v2 = uint(float(codes[l]) * weights[src]) + uint(codes[src]);
    atomic_fetch_add_explicit(&o[0], v1, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], v2, memory_order_relaxed);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]) {
    threadgroup uint tile[8][8];
    for (uint t = 0; t < 4; t++) {
        uint idx = l * 4 + t;
        tile[idx / 8][idx % 8] = (uint(a[g * 64 + idx]) & 7u) + 1u + c;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 8) {
        uint run = 0;
        for (uint col = 0; col < 8; col++) {
            run += tile[l][col];
            tile[l][col] = run;
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 8) {
        uint run = 0;
        for (uint r = 0; r < 8; r++) {
            run += tile[r][l];
            tile[r][l] = run;
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint local = 0;
    for (uint t = 0; t < 4; t++) {
        uint idx = l * 4 + t;
        local += tile[idx / 8][idx % 8];
    }
    atomic_fetch_add_explicit(&o[0], local, memory_order_relaxed);
    if (l == 0) atomic_fetch_add_explicit(&o[1], tile[7][c] * 100u + tile[c][7], memory_order_relaxed);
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

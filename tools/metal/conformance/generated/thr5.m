// thr5: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{62704u,130560u},{64720u,151980u},{67892u,126734u},{76312u,197583u}}},
{"q02",{{490u,286u},{478u,270u},{473u,284u},{486u,270u}}},
{"q03",{{2016u,85344u},{6112u,605536u},{10208u,1650016u},{14304u,3218784u}}},
{"q04",{{6807u,46u},{5568u,32u},{3803u,19u},{1638u,7u}}},
{"q05",{{52997u,198347u},{53041u,198351u},{53037u,198355u},{53033u,198359u}}},
{"q06",{{7392u,1156704u},{7456u,1156704u},{7520u,1156704u},{7584u,1156704u}}},
{"q07",{{4448u,49456u},{4992u,55440u},{5536u,61424u},{6080u,67408u}}},
{"q08",{{4032u,34304u},{5184u,43776u},{6336u,53248u},{7488u,62720u}}},
{"q09",{{66047u,17u},{56265u,31u},{90704u,17u},{76842u,23u}}},
{"q10",{{76312u,291687u},{77650u,276705u},{84554u,277731u},{83472u,308707u}}},
{"q11",{{19642112u,504u},{18997022u,504u},{19230828u,504u},{19464634u,504u}}},
{"q12",{{32640u,4375168u},{32640u,4343296u},{32640u,4313216u},{32640u,4284928u}}},
{"q13",{{23424u,67744u},{23616u,67520u},{24576u,69856u},{24000u,67328u}}},
{"q14",{{362668u,17141248u},{362508u,17525248u},{362668u,18229248u},{362828u,18408960u}}},
{"q15",{{98688u,34u},{197376u,34u},{132612u,34u},{134154u,34u}}},
{"q16",{{6712u,18528u},{7584u,20736u},{8128u,21728u},{8400u,22000u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Item { uint key; uint val; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup uint vals[16];
    threadgroup uint digits[16];
    threadgroup uint counts[4];
    threadgroup uint prefix[4];
    threadgroup uint sorted[16];
    vals[l] = a[g * 16 + l];
    digits[l] = (vals[l] >> (c * 2)) & 3u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 4) {
        uint n = 0;
        for (uint j = 0; j < 16; j++) if (digits[j] == l) n++;
        counts[l] = n;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 4) {
        uint p = 0;
        for (uint d = 0; d < l; d++) p += counts[d];
        prefix[l] = p;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint rank = prefix[digits[l]];
    for (uint j = 0; j < l; j++) if (digits[j] == digits[l]) rank++;
    sorted[rank] = vals[l];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint sum = 0;
        for (uint p = 0; p < 16; p++) sum += (p + 1) * sorted[p];
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], sorted[0] + 256 * sorted[15], memory_order_relaxed);
    }
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup atomic_uint hist[4];
    threadgroup uint cum[4];
    if (l < 4) atomic_store_explicit(&hist[l], 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint bin = (uint(a[(g * 37 + l * 11 + c * 13) & 255]) >> 4) & 3u;
    atomic_fetch_add_explicit(&hist[bin], 1u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l < 4) {
        uint t = 0;
        for (uint d = 0; d <= l; d++) t += atomic_load_explicit(&hist[d], memory_order_relaxed);
        cum[l] = t;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint x = 0;
        uint y = 0;
        for (uint d = 0; d < 4; d++) {
            uint h = atomic_load_explicit(&hist[d], memory_order_relaxed);
            x += cum[d] * (d + 1);
            y += h * h;
        }
        atomic_fetch_add_explicit(&o[0], x, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], y, memory_order_relaxed);
    }
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup atomic_uint counter;
    if (l == 0) atomic_store_explicit(&counter, g * 16 + c * 64, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint ticket = atomic_fetch_add_explicit(&counter, 1u, memory_order_relaxed);
    s[i] = ticket;
    atomic_fetch_add_explicit(&o[0], ticket, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], ticket * ticket, memory_order_relaxed);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup atomic_uint count;
    threadgroup uint compact[16];
    if (l == 0) atomic_store_explicit(&count, 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint v = a[g * 16 + l];
    if (v >= 64 + 48 * c) {
        uint pos = atomic_fetch_add_explicit(&count, 1u, memory_order_relaxed);
        compact[pos] = v;
        s[g * 16 + pos] = v;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint n = atomic_load_explicit(&count, memory_order_relaxed);
        uint sum = 0;
        for (uint p = 0; p < n; p++) sum += compact[p];
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], n, memory_order_relaxed);
    }
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup atomic_uint mn;
    threadgroup atomic_uint mx;
    if (l == 0) {
        atomic_store_explicit(&mn, 0xffffffffu, memory_order_relaxed);
        atomic_store_explicit(&mx, 0u, memory_order_relaxed);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint v = a[g * 16 + ((l + c) & 15)];
    atomic_fetch_min_explicit(&mn, (v << 8) | l, memory_order_relaxed);
    atomic_fetch_max_explicit(&mx, (v << 8) | (255 - l), memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        atomic_fetch_add_explicit(&o[0], atomic_load_explicit(&mn, memory_order_relaxed), memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], atomic_load_explicit(&mx, memory_order_relaxed), memory_order_relaxed);
    }
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup uint x[16];
    threadgroup uint y[16];
    uint v = a[g * 16 + l];
    x[l] = v + c;
    y[l] = v * v;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = 8; stride > 0; stride >>= 1) {
        if (l < stride) {
            x[l] += x[l + stride];
            y[l] += y[l + stride];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (l == 0) {
        atomic_fetch_add_explicit(&o[0], x[0], memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], y[0], memory_order_relaxed);
    }
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup uint A[16];
    threadgroup uint B[16];
    A[l] = (uint(a[g * 16 + l]) & 15u) + 1 + c;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint step = 0; step < 4; step++) {
        uint offset = 1u << step;
        if ((step & 1u) == 0) B[l] = A[l] + (l >= offset ? A[l - offset] : 0u);
        else A[l] = B[l] + (l >= offset ? B[l - offset] : 0u);
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (l == 0) {
        uint x = 0;
        uint y = 0;
        for (uint p = 0; p < 16; p++) {
            x += A[p];
            y += A[p] * (p + 1);
        }
        atomic_fetch_add_explicit(&o[0], x, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], y, memory_order_relaxed);
    }
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup uint A[16];
    threadgroup uint B[16];
    A[l] = ((uint(a[g * 16 + l]) >> 2) & 7u) + c;
    B[l] = (uint(a[128 + g * 16 + l]) & 7u) + 1;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint row = l / 4;
    uint col = l % 4;
    uint sum = 0;
    for (uint k = 0; k < 4; k++) sum += A[row * 4 + k] * B[k * 4 + col];
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], sum * (l + 1), memory_order_relaxed);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup uint cur[16];
    threadgroup uint nxt[16];
    cur[l] = ((b[g * 16 + l] * (l + 3) + c * 97 + g * 131) >> 5) & 1u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int r = int(l / 4);
    int col = int(l % 4);
    for (uint gen = 0; gen < 2; gen++) {
        uint n = 0;
        for (int dr = -1; dr <= 1; dr++) {
            for (int dc = -1; dc <= 1; dc++) {
                if (dr != 0 || dc != 0) {
                    uint idx = uint((r + dr + 4) % 4) * 4 + uint((col + dc + 4) % 4);
                    n += (gen == 0) ? cur[idx] : nxt[idx];
                }
            }
        }
        uint alive = (gen == 0) ? cur[l] : nxt[l];
        uint next = (n == 3 || (alive == 1 && n == 2)) ? 1u : 0u;
        if (gen == 0) nxt[l] = next;
        else cur[l] = next;
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (cur[l] == 1) {
        atomic_fetch_add_explicit(&o[0], 1u << l, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], 1u, memory_order_relaxed);
    }
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup uint x[16];
    x[l] = uint(a[g * 16 + ((l * 5 + c) & 15)]) ^ (c * 37);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint phase = 0; phase < 16; phase++) {
        if ((l & 1u) == (phase & 1u) && l + 1 < 16 && x[l] > x[l + 1]) {
            uint t = x[l];
            x[l] = x[l + 1];
            x[l + 1] = t;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (l == 0) {
        uint sum = 0;
        for (uint p = 0; p < 16; p++) sum += (p + 1) * x[p];
        atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], x[3] * 1000 + x[12], memory_order_relaxed);
    }
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup uint rows[16];
    threadgroup uint cols[16];
    uint row = uint(a[g * 32 + l * 2]) | (uint(a[g * 32 + l * 2 + 1]) << 8);
    rows[l] = ((row << c) | (row >> (16 - c))) & 0xffffu;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint bits = 0;
    for (uint r = 0; r < 16; r++) {
        if (((rows[r] >> l) & 1u) != 0) bits |= 1u << r;
    }
    cols[l] = bits;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint x = 0;
        uint y = 0;
        for (uint p = 0; p < 16; p++) {
            x += cols[p] * (p + 1);
            y += popcount(cols[p]);
        }
        atomic_fetch_add_explicit(&o[0], x, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], y, memory_order_relaxed);
    }
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    uint sum = 0;
    uint weighted = 0;
    for (uint j = 0; j < 4; j++) {
        uint v = a[(i * 4 + j + c) & 255];
        sum += v;
        weighted += (i * 4 + j + 1) * v;
    }
    s[i] = sum;
    atomic_fetch_add_explicit(&o[0], sum, memory_order_relaxed);
    atomic_fetch_add_explicit(&o[1], weighted, memory_order_relaxed);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup uint table[16];
    if (l == 0) {
        for (uint k = 0; k < 16; k++) table[k] = (uint(a[g * 16 + k]) * 3 + c * 17 + k) & 255u;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint m = (l + 5) & 15;
    uint e1 = (uint(a[g * 16 + l]) * 3 + c * 17 + l) & 255u;
    uint e2 = (uint(a[g * 16 + m]) * 3 + c * 17 + m) & 255u;
    uint score = 0;
    if (table[l] == e1) score += table[l];
    if (table[m] == e2) score += 2 * table[m];
    atomic_fetch_add_explicit(&o[0], score, memory_order_relaxed);
    if (table[l] == e1) atomic_fetch_add_explicit(&o[1], table[l] * (l + 1), memory_order_relaxed);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup Item items[16];
    items[l].key = ((uint(a[g * 16 + ((l * 7 + c * 3) & 15)]) & 63u) << 4) | l;
    items[l].val = (b[g * 16 + l] + c * 1000) & 0xffffu;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint phase = 0; phase < 16; phase++) {
        if ((l & 1u) == (phase & 1u) && l + 1 < 16 && items[l].key > items[l + 1].key) {
            Item t = items[l];
            items[l] = items[l + 1];
            items[l + 1] = t;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (l == 0) {
        uint x = 0;
        uint y = 0;
        for (uint p = 0; p < 16; p++) {
            x += (p + 1) * items[p].key;
            y += (p + 1) * items[p].val;
        }
        atomic_fetch_add_explicit(&o[0], x, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], y, memory_order_relaxed);
    }
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup atomic_uint bits;
    if (l == 0) atomic_store_explicit(&bits, 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint bit = (((uint(a[g * 16 + l]) * (l + 1)) >> 2) + c) & 15u;
    atomic_fetch_or_explicit(&bits, 1u << bit, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint v = atomic_load_explicit(&bits, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[0], v, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], popcount(v), memory_order_relaxed);
    }
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device atomic_uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uint *s [[buffer(4)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]])
{
    threadgroup atomic_uint total;
    if (l == 0) atomic_store_explicit(&total, 0u, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint amt = uint(a[g * 16 + l]) + c * 20;
    uint cap = 1800 + g * 200;
    uint old = atomic_load_explicit(&total, memory_order_relaxed);
    while (true) {
        uint desired = min(cap, old + amt);
        if (atomic_compare_exchange_weak_explicit(&total, &old, desired, memory_order_relaxed, memory_order_relaxed)) break;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (l == 0) {
        uint v = atomic_load_explicit(&total, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[0], v, memory_order_relaxed);
        atomic_fetch_add_explicit(&o[1], v * (g + 1), memory_order_relaxed);
    }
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

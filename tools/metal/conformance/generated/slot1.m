// slot1: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
#define DEV
typedef uint32_t uint;
static void arms(uint32_t *a, uint32_t *b, uint32_t *o, uint32_t c, uint32_t i) {
    DEV uint *t[2] = {a, b}; DEV uint *x = t[c & 1u]; o[i] = *x; DEV uint *p = (i & 1u) ? a : x; DEV uint *q;
    if (i & 2u) { q = p + 1; o[i] += 3u * q[i]; } else { q = p + 2; o[i] += 5u * q[i]; }
    o[i] += *q;
}
static void loop(uint32_t *a, uint32_t *b, uint32_t *o, uint32_t c, uint32_t i) {
    DEV uint *t[2] = {a, b}; uint s = 0;
    for (uint k = 0; k < 4u; k++) { DEV uint *x = t[(c + k) & 1u]; s += *x; DEV uint *p = ((i + k) & 1u) ? a : x; DEV uint *q;
        if ((i + k) & 2u) { q = p + 1; s = s * 31u + q[k]; } else { q = p + 3; s = s * 37u + q[k]; }
        t[k & 1u] = q; s += *t[k & 1u]; }
    o[i] = s;
}
static void join(uint32_t *a, uint32_t *b, uint32_t *o, uint32_t c, uint32_t i) {
    DEV uint *t[2] = {b, a}; DEV uint *x = t[c & 1u]; uint s = *x; DEV uint *p = (i == 1u) ? a : x;
    if (i & 2u) s = p[1] * 7u; else s = p[2] * 11u;
    o[i] = s + p[i];
}
static void walk(uint32_t *a, uint32_t *b, uint32_t *o, uint32_t c, uint32_t i) {
    DEV uint *t[1] = {b}; DEV uint *prev = t[0]; uint s = 0;
    for (uint k = 0; k < 4u; k++) { DEV uint *x = t[0]; s += *x; DEV uint *p = ((i + k) & 2u) ? a : x; DEV uint *q;
        if ((i + k) & 1u) q = p + 1; else q = p + 2;
        s = s * 31u + *q + *prev; prev = q; }
    o[i] = s;
}
static void two(uint32_t *a, uint32_t *b, uint32_t *o, uint32_t c, uint32_t i) {
    DEV uint *p = (i & 1u) ? a : b; DEV uint *t[2] = {a, b};
    if (i & 2u) { t[c & 1u] = p; o[i] = p[1]; } else { t[(c + 1u) & 1u] = p + 1; o[i] = p[2]; }
    o[i] = o[i] * 13u + *t[0] * 3u + *t[1] + p[i];
}
static const struct { const char *n; void (*f)(uint32_t *, uint32_t *, uint32_t *, uint32_t, uint32_t); } T[] = {{"arms",arms},{"loop",loop},{"join",join},{"walk",walk},{"two",two},};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
#define DEV device
kernel void arms(device uint *a [[buffer(0)]], device uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    DEV uint *t[2] = {a, b}; DEV uint *x = t[c & 1u]; o[i] = *x; DEV uint *p = (i & 1u) ? a : x; DEV uint *q;
    if (i & 2u) { q = p + 1; o[i] += 3u * q[i]; } else { q = p + 2; o[i] += 5u * q[i]; }
    o[i] += *q;
}
kernel void loop(device uint *a [[buffer(0)]], device uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    DEV uint *t[2] = {a, b}; uint s = 0;
    for (uint k = 0; k < 4u; k++) { DEV uint *x = t[(c + k) & 1u]; s += *x; DEV uint *p = ((i + k) & 1u) ? a : x; DEV uint *q;
        if ((i + k) & 2u) { q = p + 1; s = s * 31u + q[k]; } else { q = p + 3; s = s * 37u + q[k]; }
        t[k & 1u] = q; s += *t[k & 1u]; }
    o[i] = s;
}
kernel void join(device uint *a [[buffer(0)]], device uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    DEV uint *t[2] = {b, a}; DEV uint *x = t[c & 1u]; uint s = *x; DEV uint *p = (i == 1u) ? a : x;
    if (i & 2u) s = p[1] * 7u; else s = p[2] * 11u;
    o[i] = s + p[i];
}
kernel void walk(device uint *a [[buffer(0)]], device uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    DEV uint *t[1] = {b}; DEV uint *prev = t[0]; uint s = 0;
    for (uint k = 0; k < 4u; k++) { DEV uint *x = t[0]; s += *x; DEV uint *p = ((i + k) & 2u) ? a : x; DEV uint *q;
        if ((i + k) & 1u) q = p + 1; else q = p + 2;
        s = s * 31u + *q + *prev; prev = q; }
    o[i] = s;
}
kernel void two(device uint *a [[buffer(0)]], device uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    DEV uint *p = (i & 1u) ? a : b; DEV uint *t[2] = {a, b};
    if (i & 2u) { t[c & 1u] = p; o[i] = p[1]; } else { t[(c + 1u) & 1u] = p + 1; o[i] = p[2]; }
    o[i] = o[i] * 13u + *t[0] * 3u + *t[1] + p[i];
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 64; k++) { ((uint32_t *)a.contents)[k] = k * 1000 + 17; ((uint32_t *)b.contents)[k] = k * 77777 + 5; }
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 2; c++) { memset(o.contents, 0, 256); uint32_t want[64] = {0};
            for (uint32_t i = 0; i < 16; i++) T[k].f((uint32_t *)a.contents, (uint32_t *)b.contents, want, c, i);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3];
            [x dispatchThreads:MTLSizeMake(16,1,1) threadsPerThreadgroup:MTLSizeMake(16,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            int wrong = 0; for (int i = 0; i < 16; i++) wrong += ((uint32_t *)o.contents)[i] != want[i]; n++; bad += wrong != 0;
            printf("%s %s c=%u: %d of 16 wrong%s\n", wrong ? "FAIL" : "PASS", T[k].n, c, wrong, cb.error ? " (GPU error)" : ""); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

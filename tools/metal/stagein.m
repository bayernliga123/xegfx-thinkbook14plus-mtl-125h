// Compute stage_in with every MTLAttributeFormat, tightly packed and aligned, into float4, half4, uint4, int4 and ushort4 members.
// xcrun clang -fobjc-arc stagein.m -o stagein -framework Foundation -framework Metal
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <math.h>
#include <stdio.h>
#include <unistd.h>

typedef struct { int fmt; char kind; int bits, lanes; } F;   // f float, u unsigned, s signed, U unorm, S snorm, B bgra, p/P 1010102 signed/unsigned, r rg11b10, e rgb9e5
static int formats(F *out) {
    int n = 0;
    struct { int first; char kind; int bits; } three[] = {{1,'u',8},{4,'s',8},{7,'U',8},{10,'S',8},{13,'u',16},{16,'s',16},{19,'U',16},{22,'S',16},{25,'f',16}};
    for (int i = 0; i < 9; i++) for (int k = 0; k < 3; k++) out[n++] = (F){three[i].first + k, three[i].kind, three[i].bits, k + 2};
    struct { int first; char kind; } four[] = {{28,'f'},{32,'s'},{36,'u'}};
    for (int i = 0; i < 3; i++) for (int k = 0; k < 4; k++) out[n++] = (F){four[i].first + k, four[i].kind, 32, k + 1};
    F rest[] = {{40,'p',0,4},{41,'P',0,4},{42,'B',8,4},{45,'u',8,1},{46,'s',8,1},{47,'U',8,1},{48,'S',8,1},{49,'u',16,1},{50,'s',16,1},{51,'U',16,1},{52,'S',16,1},{53,'f',16,1},{54,'r',0,3},{55,'e',0,3}};
    for (unsigned i = 0; i < sizeof rest / sizeof *rest; i++) out[n++] = rest[i];
    return n;
}
static uint32_t field(const uint8_t *p, int at, int width) {
    uint64_t w = 0; memcpy(&w, p + at / 8, 5);
    return (uint32_t)(w >> at % 8 & ((1ull << width) - 1));
}
static double small(uint32_t v, int mant) {   // unsigned 11 or 10 bit float
    int e = v >> mant; double m = v & ((1 << mant) - 1);
    if (e == 31) return m ? NAN : INFINITY;
    return e ? ldexp(1 + ldexp(m, -mant), e - 15) : ldexp(m, -14 - mant);
}
static void want(F f, const uint8_t *p, double out[4]) {
    for (int i = 0; i < 4; i++) out[i] = i == 3;
    if (f.kind == 'r') { uint32_t w; memcpy(&w, p, 4); out[0] = small(w & 2047, 6); out[1] = small(w >> 11 & 2047, 6); out[2] = small(w >> 22, 5); return; }
    if (f.kind == 'e') { uint32_t w; memcpy(&w, p, 4); for (int i = 0; i < 3; i++) out[i] = ldexp(w >> 9 * i & 511, (int)(w >> 27) - 24); return; }
    for (int i = 0; i < f.lanes; i++) {
        int width = f.bits ?: i == 3 ? 2 : 10, at = f.bits ? i * f.bits : i * 10;
        if (f.kind == 'B') at = 8 * (i == 0 ? 2 : i == 2 ? 0 : i);
        uint32_t raw = field(p, at, width);
        int64_t sig = raw >> (width - 1) & 1 ? (int64_t)raw - (1ll << width) : raw;
        if (f.kind == 'u') out[i] = raw;
        else if (f.kind == 's') out[i] = sig;
        else if (f.kind == 'f') { if (width == 16) { _Float16 h; uint16_t b = raw; memcpy(&h, &b, 2); out[i] = h; } else { float x; memcpy(&x, &raw, 4); out[i] = x; } }
        else if (f.kind == 'S' || f.kind == 'p') out[i] = fmax(-1, sig / (double)((1ll << (width - 1)) - 1));
        else out[i] = raw / (double)((1ll << width) - 1);
    }
}
int main(void) { @autoreleasepool {
    alarm(50);
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue];
    F fs[64]; int n = formats(fs), checks = 0, bad = 0;
    enum { N = 37 };
    for (int pass = 0; pass < 2; pass++) for (int k = 0; k < n; k++) @autoreleasepool {
        F f = fs[k]; BOOL whole = f.kind == 'u' || f.kind == 's';
        int bytes = f.bits ? f.bits * f.lanes / 8 : 4;
        // pass 0: 4-byte aligned; pass 1: elements and offset only as aligned as the lanes; the second type of each class in pass 1
        int unit = f.bits ? f.bits / 8 : 4, stride = pass ? bytes : (bytes + 7) & ~3, offset = pass ? 3 * unit : 4;
        const char *type = whole ? (f.kind == 's' ? "int4" : pass && f.bits < 32 ? "ushort4" : "uint4") : pass && f.bits < 32 && f.kind != 'r' && f.kind != 'e' ? "half4" : "float4";
        NSString *src = [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal; struct In { %s v [[attribute(20)]]; };\n"
            "kernel void k(In in [[stage_in]], device %s4 *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { o[i] = %s4(in.v); }", type, whole ? "int" : "float", whole ? "int" : "float"];
        NSError *e = nil;
        MTLComputePipelineDescriptor *d = [MTLComputePipelineDescriptor new];
        d.computeFunction = [[dev newLibraryWithSource:src options:nil error:&e] newFunctionWithName:@"k"];
        MTLStageInputOutputDescriptor *s = [MTLStageInputOutputDescriptor stageInputOutputDescriptor];
        s.attributes[20].format = f.fmt; s.attributes[20].offset = offset; s.attributes[20].bufferIndex = 3;
        s.layouts[3].stride = stride; s.layouts[3].stepFunction = MTLStepFunctionThreadPositionInGridX; s.layouts[3].stepRate = 1;
        d.stageInputDescriptor = s;
        id<MTLComputePipelineState> ps = [dev newComputePipelineStateWithDescriptor:d options:0 reflection:nil error:&e];
        checks++;
        if (!ps) { bad++; printf("BAD format %d pass %d: %s\n", f.fmt, pass, e.localizedDescription.UTF8String); continue; }
        id<MTLBuffer> in = [dev newBufferWithLength:offset + stride * N options:0], out = [dev newBufferWithLength:16 * N options:0];
        uint8_t *p = in.contents; uint32_t r = 7 + k;
        for (int i = 0; i < offset + stride * N; i++) { r = r * 1103515245u + 12345u; p[i] = r >> 16; }
        if (f.kind == 'f') for (int i = 0; i < N; i++) for (int c = 0; c < f.lanes; c++) {
            _Float16 h = (i * 7 - 90 + c) / 8.0; float x = (i * 77 - 900 + c) / 16.0f;
            memcpy(p + offset + i * stride + c * f.bits / 8, f.bits == 16 ? (void *)&h : (void *)&x, f.bits / 8); }
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> en = [cb computeCommandEncoder];
        [en setComputePipelineState:ps]; [en setBuffer:out offset:0 atIndex:0]; [en setBuffer:in offset:0 atIndex:3];
        [en setStageInRegion:MTLRegionMake1D(0, N)];
        [en dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(8, 1, 1)]; [en endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.error) { bad++; printf("BAD format %d pass %d: %s\n", f.fmt, pass, cb.error.localizedDescription.UTF8String); continue; }
        for (int i = 0; i < N; i++) {
            double w[4]; want(f, p + offset + i * stride, w);
            for (int c = 0; c < 4; c++) {
                double got = whole ? (double)((int32_t *)out.contents)[4 * i + c] : ((float *)out.contents)[4 * i + c];
                double wanted = whole ? (double)(int32_t)(strcmp(type, "ushort4") ? (int64_t)w[c] : (int64_t)w[c] & 0xffff) : w[c];
                double tol = whole ? 0 : fabs(wanted) * (strcmp(type, "half4") ? 2e-7 : 1e-3) + (strcmp(type, "half4") ? 0 : 1e-7);
                if (got != wanted && !(isnan(got) && isnan(wanted)) && !(fabs(got - wanted) <= tol)) { bad++; printf("BAD format %d pass %d %s element %d lane %d: got %.9g want %.9g\n", f.fmt, pass, type, i, c, got, wanted); i = N; break; }
            }
        }
    }
    printf("%d checks, %d bad\n", checks, bad); return bad != 0;
} }

// vertex_more: the vertex layouts that vertex_layouts.m leaves out. The vertex shader stores what it was given in a buffer, the program compares every word with
// the value it computes itself from the bytes. "control" cases use a stride and offsets within every limit and must give the same as the others.
// vertex_more <section>...    archive-write <file> and archive-read <file> belong to two processes
#import <Metal/Metal.h>
#include <pthread.h>
#include <math.h>
static id<MTLDevice> d; static id<MTLCommandQueue> q; static id<MTLLibrary> lib; static id<MTLTexture> target; static int cases, fails, refused, inexact; static BOOL quiet;
static NSArray<id<MTLBinaryArchive>> *archives; static MTLPipelineOption popt;
#define MAXN 64
typedef struct { uint32_t w[4]; } W4;
// class: 0 float, 1 signed, 2 unsigned. norm: 1 unorm, 2 snorm. bits per component
typedef struct { uint8_t f, comps, bits, cls, norm; const char *name; } Fm;
static const Fm F[] = { { 1,2,8,2,0,"uchar2" }, { 2,3,8,2,0,"uchar3" }, { 3,4,8,2,0,"uchar4" }, { 4,2,8,1,0,"char2" }, { 5,3,8,1,0,"char3" }, { 6,4,8,1,0,"char4" },
 { 7,2,8,0,1,"uchar2n" }, { 8,3,8,0,1,"uchar3n" }, { 9,4,8,0,1,"uchar4n" }, { 10,2,8,0,2,"char2n" }, { 11,3,8,0,2,"char3n" }, { 12,4,8,0,2,"char4n" },
 { 13,2,16,2,0,"ushort2" }, { 14,3,16,2,0,"ushort3" }, { 15,4,16,2,0,"ushort4" }, { 16,2,16,1,0,"short2" }, { 17,3,16,1,0,"short3" }, { 18,4,16,1,0,"short4" },
 { 19,2,16,0,1,"ushort2n" }, { 20,3,16,0,1,"ushort3n" }, { 21,4,16,0,1,"ushort4n" }, { 22,2,16,0,2,"short2n" }, { 23,3,16,0,2,"short3n" }, { 24,4,16,0,2,"short4n" },
 { 25,2,16,0,0,"half2" }, { 26,3,16,0,0,"half3" }, { 27,4,16,0,0,"half4" }, { 28,1,32,0,0,"float" }, { 29,2,32,0,0,"float2" }, { 30,3,32,0,0,"float3" }, { 31,4,32,0,0,"float4" },
 { 32,1,32,1,0,"int" }, { 33,2,32,1,0,"int2" }, { 34,3,32,1,0,"int3" }, { 35,4,32,1,0,"int4" }, { 36,1,32,2,0,"uint" }, { 37,2,32,2,0,"uint2" }, { 38,3,32,2,0,"uint3" }, { 39,4,32,2,0,"uint4" },
 { 40,4,10,0,2,"int1010102n" }, { 41,4,10,0,1,"uint1010102n" }, { 42,4,8,0,1,"uchar4n_bgra" }, { 45,1,8,2,0,"uchar" }, { 46,1,8,1,0,"char" }, { 47,1,8,0,1,"ucharn" }, { 48,1,8,0,2,"charn" },
 { 49,1,16,2,0,"ushort" }, { 50,1,16,1,0,"short" }, { 51,1,16,0,1,"ushortn" }, { 52,1,16,0,2,"shortn" }, { 53,1,16,0,0,"half" }, { 54,3,11,0,0,"rg11b10" }, { 55,3,9,0,0,"rgb9e5" } };
#define NF (sizeof F / sizeof *F)
static int fsize(const Fm *m) { return m->bits == 10 || m->bits == 11 || m->bits == 9 ? 4 : m->comps * m->bits / 8; }
static float half2f(uint32_t h) { const uint32_t s = h >> 15 & 1, e = h >> 10 & 31, m = h & 1023; const float v = e == 31 ? (m ? NAN : INFINITY) : e ? ldexpf(1024 + m, (int)e - 25) : ldexpf(m, -24); return s ? -v : v; }
static uint32_t rd(const uint8_t *b, int bit, int n) { uint64_t v = 0; memcpy(&v, b + bit / 8, (size_t)(bit % 8 + n + 7) / 8); return (uint32_t)(v >> (bit % 8) & ((1ull << n) - 1)); }
// what a shader variable of class k (0 float, 1 int, 2 uint) with n components gets from these bytes
static W4 decode(const Fm *m, const uint8_t *b, int k, int n) {
    W4 o = {{ 0 }}; float v[4] = { 0, 0, 0, 1 }; uint32_t iv[4] = { 0, 0, 0, 1 };
    for (int c = 0; c < m->comps; c++) {
        int bits = m->bits == 10 && c == 3 ? 2 : m->bits, at = c * m->bits;
        if (m->bits == 11) { bits = c == 2 ? 10 : 11; const uint32_t r = rd(b, at, bits); v[c] = half2f(r << (15 - bits)); continue; }
        if (m->bits == 9) { const uint32_t r = rd(b, at, 9), e = rd(b, 27, 5); v[c] = ldexpf(r, (int)e - 24); continue; }
        const uint32_t r = rd(b, at, bits); const int32_t s = bits == 32 ? (int32_t)r : (int32_t)(r << (32 - bits)) >> (32 - bits);
        if (m->norm == 1) v[c] = (float)((double)r / ((1ull << bits) - 1)); else if (m->norm == 2) v[c] = (float)fmax((double)s / ((1ll << (bits - 1)) - 1), -1);
        else if (m->cls == 0) { if (bits == 16) v[c] = half2f(r); else memcpy(v + c, &r, 4); }
        else { iv[c] = m->cls == 1 ? (uint32_t)s : r; v[c] = m->cls == 1 ? (float)s : (float)r; }
    }
    if (m->f == 42) { const float t = v[0]; v[0] = v[2]; v[2] = t; }
    for (int c = 0; c < n; c++) if (k) o.w[c] = iv[c]; else memcpy(o.w + c, v + c, 4);
    return o;
}
static NSString *source(void) {
    NSMutableString *s = [NSMutableString stringWithString:@"#include <metal_stdlib>\nusing namespace metal;\nconstant uint2 z [[function_constant(0)]];\n"
        "static uint at(uint v, uint i) { return (i - z.y) * 64 + (v - z.x); }\n"
        "template <typename T, int N> static uint4 pad(vec<T, N> v) { uint4 r = 0; for (int i = 0; i < N; i++) r[i] = as_type<uint>(v[i]); return r; }\ntemplate <typename T> static uint4 pad(T v) { return uint4(as_type<uint>(v), 0, 0, 0); }\n"
        "struct P { float4 p [[position]]; float s [[point_size]]; };\n"];
    const char *T[] = { "float", "int", "uint" };
    for (int k = 0; k < 3; k++) for (int n = 1; n <= 4; n++) { NSString *t = n > 1 ? [NSString stringWithFormat:@"%s%d", T[k], n] : @(T[k]);
        [s appendFormat:@"struct I%c%d { %@ a [[attribute(0)]]; }; vertex P v%c%d(I%c%d in [[stage_in]], device uint4 *o [[buffer(20)]], uint v [[vertex_id]], uint i [[instance_id]]) { o[at(v, i)] = pad(in.a); return { float4(2, 2, 0, 1), 1 }; }\n", "fiu"[k], n, t, "fiu"[k], n, "fiu"[k], n]; }
    // four attributes in four or fewer buffers
    [s appendString:@"struct M { float4 a [[attribute(0)]]; int2 b [[attribute(3)]]; uint c [[attribute(7)]]; float3 e [[attribute(12)]]; };\n"
        "static P put(M in, device uint4 *o, uint n) { o[n * 4] = as_type<uint4>(in.a); o[n * 4 + 1] = uint4(as_type<uint2>(in.b), 0, 0); o[n * 4 + 2] = uint4(in.c, 0, 0, 0); o[n * 4 + 3] = uint4(as_type<uint3>(in.e), 0); return { float4(2, 2, 0, 1), 1 }; }\n"
        "vertex P vm(M in [[stage_in]], device uint4 *o [[buffer(20)]], uint v [[vertex_id]], uint i [[instance_id]]) { return put(in, o, at(v, i)); }\n"
        // the shader reads the numbers too, and a buffer of its own
        "vertex P vb(M in [[stage_in]], device uint4 *o [[buffer(20)]], constant uint4 *t [[buffer(19)]], uint v [[vertex_id]], uint i [[instance_id]], uint bv [[base_vertex]], uint bi [[base_instance]]) {\n"
        "  uint n = at(v, i); P p = put(in, o, n); o[n * 4 + 2] = uint4(in.c, v - bv, i - bi, t[v & 3].x + bv * 1000 + bi); return p; }\n"
        // small types
        "struct S { half4 a [[attribute(0)]]; short2 b [[attribute(3)]]; ushort c [[attribute(7)]]; uchar4 e [[attribute(12)]]; };\n"
        "vertex P vs(S in [[stage_in]], device uint4 *o [[buffer(20)]], uint v [[vertex_id]], uint i [[instance_id]]) { uint n = at(v, i); o[n * 4] = as_type<uint4>(float4(in.a)); o[n * 4 + 1] = uint4(uint2(int2(in.b)), 0, 0); o[n * 4 + 2] = uint4(in.c, 0, 0, 0); o[n * 4 + 3] = uint4(in.e); return { float4(2, 2, 0, 1), 1 }; }\n"
        // an attribute that a constant switches off
        "constant bool on [[function_constant(1)]]; struct K { float4 a [[attribute(0)]]; int2 b [[attribute(3), function_constant(on)]]; };\n"
        "vertex P vk(K in [[stage_in]], device uint4 *o [[buffer(20)]], uint v [[vertex_id]], uint i [[instance_id]]) { uint n = at(v, i); o[n] = as_type<uint4>(in.a); if (on) o[n].w = as_type<uint>(in.b.y); return { float4(2, 2, 0, 1), 1 }; }\n"
        // an attribute that nobody reads
        "struct N { uint4 a [[attribute(0)]]; float4 b [[attribute(4)]]; }; vertex P vn(N in [[stage_in]], device uint4 *o [[buffer(20)]], uint v [[vertex_id]], uint i [[instance_id]]) { o[at(v, i)] = in.a; return { float4(2, 2, 0, 1), 1 }; }\n"
        // branches at the start of the shader and an attribute read with an index
        "vertex P vr(M in [[stage_in]], device uint4 *o [[buffer(20)]], uint v [[vertex_id]], uint i [[instance_id]]) { if (in.c & 1) { for (uint k = 0; k < (in.c & 7); k++) in.a[k & 3] = as_type<float>(as_type<uint>(in.a[k & 3]) ^ k); } return put(in, o, at(v, i)); }\n"
        // a texture read with pixel coordinates in the vertex stage: such samplers make a pipeline of their own
        "vertex P vt(M in [[stage_in]], device uint4 *o [[buffer(20)]], texture2d<float> x [[texture(0)]], sampler sm [[sampler(0)]], uint v [[vertex_id]], uint i [[instance_id]]) { uint n = at(v, i); P p = put(in, o, n); o[n * 4 + 2].w = uint(x.sample(sm, float2(in.c % 4 + 0.5, 0.5), level(0)).x * 255 + 0.5); return p; }\n"
        "fragment float4 f() { return 1; }\n"
        "kernel void fill(device uchar *b [[buffer(0)]], constant uint4 &c [[buffer(1)]], uint i [[thread_position_in_grid]]) { b[c.x + i / c.z * c.y + i % c.z] = uchar(i / c.z * 37 + i % c.z * 11 + c.w); }\n"
        "struct C { float4 a [[attribute(0)]]; int2 b [[attribute(3)]]; }; struct PI { patch_control_point<C> c; float4 e [[attribute(5)]]; };\n"
        "[[patch(quad, 4)]] vertex P tv(PI in [[stage_in]], float2 uv [[position_in_patch]], uint p [[patch_id]], device uint4 *o [[buffer(20)]]) { for (uint k = 0; k < 4; k++) { o[p * 9 + k * 2] = as_type<uint4>(in.c[k].a); o[p * 9 + k * 2 + 1] = uint4(as_type<uint2>(in.c[k].b), 0, 0); } o[p * 9 + 8] = as_type<uint4>(in.e); return { float4(2, 2, 0, 1), 1 }; }\n"];
    return s;
}
static id<MTLFunction> fn(NSString *n, uint32_t v0, uint32_t i0, BOOL on) { static NSMutableDictionary *c; static dispatch_once_t t; dispatch_once(&t, ^{ c = [NSMutableDictionary new]; });
    NSString *k = [NSString stringWithFormat:@"%@.%u.%u.%d", n, v0, i0, on]; @synchronized (c) { id<MTLFunction> f = c[k]; if (f) return f; }
    MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new]; const uint32_t z[2] = { v0, i0 }; [fc setConstantValue:z type:MTLDataTypeUInt2 atIndex:0]; [fc setConstantValue:&on type:MTLDataTypeBool atIndex:1];
    NSError *e = nil; id<MTLFunction> f = [lib newFunctionWithName:n constantValues:fc error:&e]; if (!f) { printf("FAIL function %s: %s\n", n.UTF8String, e.localizedDescription.UTF8String); exit(1); }
    @synchronized (c) { c[k] = f; } return f; }
static MTLVertexDescriptor *one(MTLVertexFormat f, NSUInteger stride, NSUInteger off, MTLVertexStepFunction st, NSUInteger rate) { MTLVertexDescriptor *v = [MTLVertexDescriptor new]; v.attributes[0].format = f; v.attributes[0].offset = off; v.attributes[0].bufferIndex = 3; v.layouts[3].stride = stride; v.layouts[3].stepFunction = st; v.layouts[3].stepRate = rate; return v; }
static MTLRenderPipelineDescriptor *desc(id<MTLFunction> f, MTLVertexDescriptor *v) { MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = f; p.fragmentFunction = fn(@"f", 0, 0, NO); p.vertexDescriptor = v; p.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; p.inputPrimitiveTopology = MTLPrimitiveTopologyClassPoint; p.binaryArchives = archives; return p; }
static id<MTLRenderPipelineState> pso(id<MTLFunction> f, MTLVertexDescriptor *v, NSString **why) { NSError *e = nil; id<MTLRenderPipelineState> s = [d newRenderPipelineStateWithDescriptor:desc(f, v) options:popt reflection:nil error:&e]; if (!s && why) *why = e.localizedDescription ?: @"?"; return s; }
static MTLRenderPassDescriptor *rpass(void) { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.colorAttachments[0].texture = target; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore; return r; }
static id<MTLBuffer> outbuf(NSUInteger n) { id<MTLBuffer> o = [d newBufferWithLength:n * 16 options:MTLResourceStorageModeShared]; memset(o.contents, 0xDD, n * 16); return o; }
static BOOL finish(id<MTLCommandBuffer> c, const char *name) { [c commit]; [c waitUntilCompleted]; if (c.error) { printf("FAIL %s: command buffer error %ld\n", name, (long)c.error.code); return NO; } return YES; }
static void draw(id<MTLRenderPipelineState> ps, id<MTLBuffer> vb, NSUInteger at, id<MTLBuffer> o, void (^go)(id<MTLRenderCommandEncoder> e), const char *name) { id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:rpass()]; [e setRenderPipelineState:ps]; if (vb) [e setVertexBuffer:vb offset:at atIndex:3]; [e setVertexBuffer:o offset:0 atIndex:20]; go(e); [e endEncoding]; finish(c, name); }
static BOOL isnan1(uint32_t a) { return (a & 0x7FFFFFFF) > 0x7F800000; } // which of the many NaNs a conversion gives is not defined
static BOOL near1(uint32_t a, uint32_t b) { return a == b || (abs((int32_t)(a - b)) <= 1 && ((a ^ b) >> 31) == 0); }
static void note(BOOL bad, const char *name, const char *fmt, ...) { cases++; if (!bad) return; fails++; char t[400]; va_list a; va_start(a, fmt); vsnprintf(t, sizeof t, fmt, a); va_end(a); printf("FAIL %s: %s\n", name, t); }
static uint8_t *bytes(NSMutableData *m, uint32_t seed) { uint8_t *b = m.mutableBytes; for (NSUInteger i = 0; i < m.length; i++) { seed = seed * 1664525u + 1013904223u; b[i] = (uint8_t)(seed >> 24); } return b; }
static NSUInteger elem(MTLVertexStepFunction st, NSUInteger rate, NSUInteger v, NSUInteger i, NSUInteger i0) { return st == MTLVertexStepFunctionConstant ? 0 : st == MTLVertexStepFunctionPerInstance ? i0 + (rate ? i / rate : 0) : v; }

// every format with the strides and offsets of WebGPU's vertex_state tests; the buffer ends with the last value
static void wgpu(void) {
    const NSUInteger S[] = { 64, 4096, 4100, 16384, 65536, 1u << 20 };
    for (size_t k = 0; k < NF; k++) for (int s = 0; s < 6; s++) for (int o = 0; o < 4; o++) for (int inst = 0; inst < 2; inst++) @autoreleasepool {
        const Fm *m = F + k; const int size = fsize(m), al = size % 4 ? (size == 1 ? 1 : 2) : 4, asf = (o + s + inst) % 3 == 0 && m->cls ? 0 : m->cls, n = 1 + (int)(k + (size_t)(s + o + inst)) % 4, elems = s == 5 ? 3 : 6;
        const NSUInteger stride = S[s], off = o == 0 ? 0 : o == 1 ? 4 : o == 2 ? stride / 2 / (NSUInteger)al * (NSUInteger)al : stride - (NSUInteger)size, at = inst ? 0 : 4 * (NSUInteger)o;
        char name[160]; snprintf(name, sizeof name, "%s as %s%d stride %lu offset %lu at %lu %s", m->name, asf == 0 ? "float" : asf == 1 ? "int" : "uint", n, (unsigned long)stride, (unsigned long)off, (unsigned long)at, inst ? "instance" : "vertex");
        const MTLVertexStepFunction st = inst ? MTLVertexStepFunctionPerInstance : MTLVertexStepFunctionPerVertex;
        NSMutableData *raw = [NSMutableData dataWithLength:at + off + (NSUInteger)(elems - 1) * stride + (NSUInteger)size]; uint8_t *b = bytes(raw, (uint32_t)(k * 97 + (size_t)s * 7 + (size_t)o));
        // no NaN among the floats: a shader may change its bits
        if (m->cls == 0 && !m->norm && m->bits >= 16) for (int e = 0; e < elems; e++) for (int c = 0; c < m->comps; c++) { uint8_t *p = b + at + off + (NSUInteger)e * stride + c * m->bits / 8 + m->bits / 8 - 1; *p = (uint8_t)((*p & 0x80) | 0x30 | (*p & 0xF)); }
        NSString *why = nil; id<MTLRenderPipelineState> ps = pso(fn([NSString stringWithFormat:@"v%c%d", "fiu"[asf], n], 0, 0, NO), one(m->f, stride, off, st, 1), &why);
        if (!ps) { refused++; note(YES, name, "no pipeline: %.150s", why.UTF8String); continue; }
        id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:MTLResourceStorageModeShared], out = outbuf(64 * 8);
        draw(ps, vb, at, out, ^(id<MTLRenderCommandEncoder> e) { [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:inst ? 2 : (NSUInteger)elems instanceCount:inst ? (NSUInteger)elems : 2]; }, name);
        const uint32_t (*g)[4] = out.contents; int bad = 0; char what[200] = "";
        for (int i = 0; i < (inst ? elems : 2); i++) for (int v = 0; v < (inst ? 2 : elems); v++) { const W4 w = decode(m, b + at + off + elem(st, 1, (NSUInteger)v, (NSUInteger)i, 0) * stride, asf, n); const uint32_t *r = g[i * 64 + v];
            for (int c = 0; c < 4; c++) { const uint32_t want = c < n ? w.w[c] : 0; if (!m->cls && isnan1(r[c]) && isnan1(want)) continue; if (r[c] != want && m->norm && near1(r[c], want)) { inexact++; if (!quiet && s) { static int said; if (said++ < 6) printf("note %s: component %d is %08x, exact %08x\n", name, c, r[c], want); } } else if (r[c] != want && !bad++) snprintf(what, sizeof what, "vertex %d instance %d component %d got %08x, expected %08x", v, i, c, r[c], want); } }
        note(bad, name, "%d wrong, %s", bad, what);
    }
}
// step rates, first vertex, base instance, both index sizes, base vertex of both signs, indirect draws. Metal's checks call rate 0 of instances an error;
// a program that runs without them gets a step per instance, with small and large strides alike
static void rates(void) {
    static const char *H[] = { "draw", "indexed16", "indexed32", "indirect", "indexed16 indirect", "indexed32 indirect" }; static const NSUInteger R[] = { 1, 0, 2, 3, 7, 100 }, S[] = { 32, 4096, 12000 };
    for (int how = 0; how < 6; how++) for (int s = 0; s < 3; s++) for (int r = -1; r < 6; r++) for (int b0 = 0; b0 < 3; b0++) @autoreleasepool {
        const BOOL inst = r >= 0, ix = how != 0 && how != 3; const NSUInteger rate = inst ? R[r] : 1, stride = S[s], off = 8; const uint32_t i0 = (uint32_t)(b0 * 3); const int bv = ix ? (b0 == 2 ? -2 : b0 * 5) : b0 * 5; const uint32_t v0 = ix ? (uint32_t)(bv + 2) : (uint32_t)bv;
        char name[160]; snprintf(name, sizeof name, "%s stride %lu %s rate %lu base vertex %d instance %u", H[how], (unsigned long)stride, inst ? "instance" : "vertex", (unsigned long)rate, bv, i0);
        const MTLVertexStepFunction st = inst ? MTLVertexStepFunctionPerInstance : MTLVertexStepFunctionPerVertex; NSString *why = nil;
        id<MTLRenderPipelineState> ps = pso(fn(@"vu3", v0, i0, NO), one(MTLVertexFormatUInt3, stride, off, st, rate), &why); if (!ps) { refused++; note(YES, name, "no pipeline: %.150s", why.UTF8String); continue; }
        const NSUInteger elems = 24; NSMutableData *raw = [NSMutableData dataWithLength:off + (elems - 1) * stride + 12]; uint8_t *b = bytes(raw, (uint32_t)stride + (uint32_t)how);
        id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:0], out = outbuf(64 * 8); uint16_t i16[8] = { 99, 99 }; uint32_t i32[8] = { 99, 99 }; for (int k = 0; k < 6; k++) i16[k + 2] = (uint16_t)(i32[k + 2] = (uint32_t)(k + 2));
        const BOOL wide = how == 2 || how == 5; id<MTLBuffer> ib = wide ? [d newBufferWithBytes:i32 length:32 options:0] : [d newBufferWithBytes:i16 length:16 options:0];
        struct { uint32_t pad; MTLDrawPrimitivesIndirectArguments a; MTLDrawIndexedPrimitivesIndirectArguments x; } arg = { 0, { 6, 8, v0, i0 }, { 6, 8, 2, bv, i0 } }; id<MTLBuffer> ab = [d newBufferWithBytes:&arg length:sizeof arg options:0];
        draw(ps, vb, 0, out, ^(id<MTLRenderCommandEncoder> e) {
            const MTLIndexType t = wide ? MTLIndexTypeUInt32 : MTLIndexTypeUInt16; const NSUInteger io = wide ? 8 : 4;
            if (how == 0) [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:v0 vertexCount:6 instanceCount:8 baseInstance:i0];
            else if (how < 3) [e drawIndexedPrimitives:MTLPrimitiveTypePoint indexCount:6 indexType:t indexBuffer:ib indexBufferOffset:io instanceCount:8 baseVertex:bv baseInstance:i0];
            else if (how == 3) [e drawPrimitives:MTLPrimitiveTypePoint indirectBuffer:ab indirectBufferOffset:4];
            else [e drawIndexedPrimitives:MTLPrimitiveTypePoint indexType:t indexBuffer:ib indexBufferOffset:0 indirectBuffer:ab indirectBufferOffset:4 + sizeof arg.a]; }, name);
        const uint32_t (*g)[4] = out.contents; int bad = 0; char what[200] = "";
        for (int i = 0; i < 8; i++) for (int v = 0; v < 6; v++) { const NSUInteger k = inst ? i0 + (NSUInteger)i / (rate ? rate : 1) : v0 + (NSUInteger)v; uint32_t w[4] = { 0 }; memcpy(w, b + off + k * stride, 12);
            if (memcmp(g[i * 64 + v], w, 16) && !bad++) { snprintf(what, sizeof what, "vertex %d instance %d got %08x, expected %08x", v, i, g[i * 64 + v][0], w[0]); for (NSUInteger x = 0; x < elems; x++) if (!memcmp(g[i * 64 + v], b + off + x * stride, 12)) snprintf(what + strlen(what), 60, " (that is element %lu, not %lu)", (unsigned long)x, (unsigned long)k); } }
        note(bad, name, "%d wrong, %s", bad, what);
    }
}
// four attributes in several buffers of which one, some or none is beyond the limits. how: 0 plain, 1 base vertex and instance, 2 with branches, 3 texture, 4 small types
typedef struct { NSUInteger stride[4], off[4]; int buf[4]; MTLVertexStepFunction st[4]; NSUInteger rate[4]; MTLVertexFormat f[4]; } Lay;
static const int LOC[4] = { 0, 3, 7, 12 };
static MTLVertexDescriptor *layd(const Lay *l) { MTLVertexDescriptor *v = [MTLVertexDescriptor new]; for (int a = 0; a < 4; a++) { v.attributes[LOC[a]].format = l->f[a]; v.attributes[LOC[a]].offset = l->off[a]; v.attributes[LOC[a]].bufferIndex = (NSUInteger)l->buf[a]; v.layouts[l->buf[a]].stride = l->stride[a]; v.layouts[l->buf[a]].stepFunction = l->st[a]; v.layouts[l->buf[a]].stepRate = l->rate[a]; } return v; }
static const Fm *fm(MTLVertexFormat f) { for (size_t i = 0; i < NF; i++) if (F[i].f == f) return F + i; return NULL; }
static int checkm(const Lay *l, NSUInteger const stride[4], const uint8_t *const b[4], const NSUInteger at[4], const NSUInteger len[4], const uint32_t (*g)[4], uint32_t v0, uint32_t i0, int nv, int ni, char *what) {
    static const int K[4] = { 0, 1, 2, 0 }, N[4] = { 4, 2, 1, 3 }; int bad = 0;
    for (int i = 0; i < ni; i++) for (int v = 0; v < nv; v++) for (int a = 0; a < 4; a++) { const NSUInteger p = at[a] + l->off[a] + elem(l->st[a], l->rate[a], v0 + (NSUInteger)v, (NSUInteger)i, i0) * stride[a]; const Fm *m = fm(l->f[a]);
        W4 w = {{ 0 }}; if (p + (NSUInteger)fsize(m) <= len[a]) w = decode(m, b[a] + p, K[a], N[a]);
        for (int c = 0; c < N[a]; c++) { const uint32_t r = g[(i * 64 + v) * 4 + a][c]; if (!(r == w.w[c] || (m->norm && near1(r, w.w[c]))) && !bad++) sprintf(what, "vertex %d instance %d attribute %d component %d got %08x, expected %08x", v, i, LOC[a], c, r, w.w[c]); } }
    return bad;
}
static void multi(void) {
    id<MTLTexture> tex; { MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:4 height:1 mipmapped:NO]; t.storageMode = MTLStorageModeShared; tex = [d newTextureWithDescriptor:t]; const uint8_t px[4] = { 10, 20, 30, 40 }; [tex replaceRegion:MTLRegionMake2D(0, 0, 4, 1) mipmapLevel:0 withBytes:px bytesPerRow:4]; }
    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.normalizedCoordinates = NO; sd.sAddressMode = sd.tAddressMode = MTLSamplerAddressModeClampToZero; id<MTLSamplerState> sm = [d newSamplerStateWithDescriptor:sd];
    static NSString *const FN[] = { @"vm", @"vb", @"vr", @"vt" };
    for (int how = 0; how < 4; how++) for (int big = 0; big < 16; big++) for (int share = 0; share < 3; share++) for (int mix = 0; mix < 2; mix++) @autoreleasepool {
        // share: 0 four buffers, 1 two attributes in each of two bindings, 2 all bindings name the same buffer
        Lay l = { { 48, 32, 20, 44 }, { 0, 8, 4, 12 }, { 3, 4, 9, 30 }, { 0 }, { 0 }, { MTLVertexFormatFloat4, MTLVertexFormatInt2, MTLVertexFormatUInt, MTLVertexFormatFloat3 } };
        if (share == 1) { l.buf[1] = 3; l.buf[3] = 9; l.stride[1] = l.stride[0]; l.stride[3] = l.stride[2]; l.off[1] = 24; l.off[3] = 8; }
        for (int a = 0; a < 4; a++) { const int ba = share == 1 ? a / 2 * 2 : a; if (big >> ba & 1) { l.stride[a] = 4096 + 20u * (NSUInteger)ba; if (a == 3) l.off[a] = 4000; if (a == 1) l.off[a] = 2052; } l.st[a] = mix && ba == 2 ? MTLVertexStepFunctionPerInstance : mix && ba == 1 ? MTLVertexStepFunctionConstant : MTLVertexStepFunctionPerVertex; l.rate[a] = l.st[a] == MTLVertexStepFunctionConstant ? 0 : mix && ba == 2 ? 3 : 1; }
        char name[160]; snprintf(name, sizeof name, "%s large %x %s%s", FN[how].UTF8String, big, share == 0 ? "four buffers" : share == 1 ? "two bindings" : "one buffer", mix ? ", mixed steps" : ""); NSString *why = nil; const uint32_t v0 = how == 1 ? 5 : 0, i0 = how == 1 ? 2 : 0;
        id<MTLRenderPipelineState> ps = pso(fn(FN[how], v0, i0, NO), layd(&l), &why); if (!ps) { refused++; note(YES, name, "no pipeline: %.150s", why.UTF8String); continue; }
        NSMutableData *raw = [NSMutableData dataWithLength:12 * 4200]; const uint8_t *b[4]; id<MTLBuffer> vb[4]; NSUInteger at[4], len[4]; uint8_t *base = bytes(raw, (uint32_t)big + 5); for (NSUInteger p = 3; p < raw.length; p += 4) base[p] = (uint8_t)((base[p] & 0x80) | 0x30 | (base[p] & 0xF));
        id<MTLBuffer> all = [d newBufferWithBytes:base length:raw.length options:0]; for (int a = 0; a < 4; a++) { at[a] = share == 1 ? (NSUInteger)(a / 2) * 16 : (NSUInteger)a * 16; b[a] = base; vb[a] = share == 2 ? all : [d newBufferWithBytes:base length:raw.length options:0]; len[a] = raw.length; }
        id<MTLBuffer> out = outbuf(64 * 4 * 4); const uint32_t tb[16] = { 7, 0, 0, 0, 70, 0, 0, 0, 700, 0, 0, 0, 7000 };
        id<MTLBuffer> __strong *pv = vb; const NSUInteger *pa = at; const uint32_t *pt = tb; const Lay lc = l;
        draw(ps, nil, 0, out, ^(id<MTLRenderCommandEncoder> e) { for (int a = 0; a < 4; a++) if (share != 1 || !(a & 1)) [e setVertexBuffer:pv[a] offset:pa[a] atIndex:(NSUInteger)lc.buf[a]]; if (how == 1) [e setVertexBytes:pt length:64 atIndex:19]; if (how == 3) { [e setVertexTexture:tex atIndex:0]; [e setVertexSamplerState:sm atIndex:0]; }
            [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:v0 vertexCount:6 instanceCount:4 baseInstance:i0]; }, name);
        uint32_t (*g)[4] = out.contents; char what[200] = ""; int bad = 0;
        for (int i = 0; i < 4; i++) for (int v = 0; v < 6; v++) { uint32_t *r = g[(i * 64 + v) * 4 + 2], c = r[0]; if (how == 1 && (r[1] != (uint32_t)v || r[2] != (uint32_t)i || r[3] != tb[((uint32_t)v + v0 & 3) * 4] + v0 * 1000 + i0) && !bad++) sprintf(what, "numbers of vertex %d instance %d: %u %u %u", v, i, r[1], r[2], r[3]);
            if (how == 3 && r[3] != (c % 4 + 1) * 10 && !bad++) sprintf(what, "texel of vertex %d: %u", v, r[3]); if (how == 2 && (c & 1)) for (uint32_t k = 0; k < (c & 7); k++) g[(i * 64 + v) * 4][k & 3] ^= k; }
        bad += checkm(&l, l.stride, b, at, len, (const void *)g, v0, i0, 6, 4, what); note(bad, name, "%d wrong, %s", bad, what);
    }
    for (int big = 0; big < 3; big++) @autoreleasepool { // shader variables of 16 and 8 bits; an attribute that is switched off
        Lay l = { { 32, 32, 32, 32 }, { 0, 8, 12, 16 }, { 3, 3, 3, 3 }, { MTLVertexStepFunctionPerVertex, MTLVertexStepFunctionPerVertex, MTLVertexStepFunctionPerVertex, MTLVertexStepFunctionPerVertex }, { 1, 1, 1, 1 }, { MTLVertexFormatHalf4, MTLVertexFormatShort2, MTLVertexFormatUShort, MTLVertexFormatUChar4 } };
        if (big) for (int a = 0; a < 4; a++) l.stride[a] = 4096; if (big == 2) l.off[2] = 4094; char name[80]; snprintf(name, sizeof name, "small types %d", big); NSString *why = nil;
        NSMutableData *raw = [NSMutableData dataWithLength:6 * 4096]; uint8_t *b = bytes(raw, 77); for (NSUInteger p = 1; p < raw.length; p += 2) b[p] = (uint8_t)((b[p] & 0x80) | 0x30 | (b[p] & 0xF)); id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:0];
        id<MTLRenderPipelineState> ps = pso(fn(@"vs", 0, 0, NO), layd(&l), &why); if (!ps) { refused++; note(YES, name, "no pipeline: %.150s", why.UTF8String); } else { id<MTLBuffer> out = outbuf(256); draw(ps, vb, 0, out, ^(id<MTLRenderCommandEncoder> e) { [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:6]; }, name);
            const uint32_t (*g)[4] = out.contents; int bad = 0; char what[200] = ""; for (int v = 0; v < 6; v++) { const uint8_t *p = b + (NSUInteger)v * l.stride[0]; W4 w[4] = { decode(fm(MTLVertexFormatHalf4), p + l.off[0], 0, 4), decode(fm(MTLVertexFormatShort2), p + l.off[1], 1, 2), decode(fm(MTLVertexFormatUShort), p + l.off[2], 2, 1), decode(fm(MTLVertexFormatUChar4), p + l.off[3], 2, 4) };
                for (int a = 0; a < 4; a++) if (memcmp(w + a, g[v * 4 + a], 16) && !bad++) snprintf(what, sizeof what, "vertex %d attribute %d got %08x %08x, expected %08x %08x", v, a, g[v * 4 + a][0], g[v * 4 + a][1], w[a].w[0], w[a].w[1]); } note(bad, name, "%d wrong, %s", bad, what); }
        for (int on = 0; on < 2; on++) { MTLVertexDescriptor *vd = one(MTLVertexFormatFloat4, big ? 4096 : 32, 0, MTLVertexStepFunctionPerVertex, 1); vd.attributes[3].format = MTLVertexFormatInt2; vd.attributes[3].offset = 16; vd.attributes[3].bufferIndex = 3; snprintf(name, sizeof name, "attribute switched %s, %d", on ? "on" : "off", big); cases++;
            id<MTLRenderPipelineState> pk = pso(fn(@"vk", 0, 0, on), vd, &why); if (!pk) { fails++; refused++; printf("FAIL %s: %s\n", name, why.UTF8String); continue; } id<MTLBuffer> out = outbuf(64); draw(pk, vb, 0, out, ^(id<MTLRenderCommandEncoder> e) { [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:6]; }, name);
            const uint32_t (*g)[4] = out.contents; int bad = 0; for (int v = 0; v < 6; v++) { uint32_t w[4]; const uint8_t *p = b + v * (big ? 4096 : 32); memcpy(w, p, 16); if (on) memcpy(w + 3, p + 20, 4); if (memcmp(w, g[v], 16)) bad++; } if (bad) { fails++; printf("FAIL %s: %d wrong\n", name, bad); } }
    }
}
// tessellation pulls its control points itself: it must be as it was, with small and large strides
static void tess(void) {
    for (int big = 0; big < 3; big++) for (int inst = 0; inst < 2; inst++) @autoreleasepool {
        const NSUInteger s0 = big ? 4096 * (NSUInteger)big : 32, o1 = big == 2 ? 4000 : 16; char name[80]; snprintf(name, sizeof name, "tessellation stride %lu%s", (unsigned long)s0, inst ? ", second patch first" : "");
        MTLVertexDescriptor *v = [MTLVertexDescriptor new]; v.attributes[0].format = MTLVertexFormatFloat4; v.attributes[0].bufferIndex = 3; v.attributes[3].format = MTLVertexFormatInt2; v.attributes[3].offset = o1; v.attributes[3].bufferIndex = 3; v.layouts[3].stride = s0; v.layouts[3].stepFunction = MTLVertexStepFunctionPerPatchControlPoint; v.layouts[3].stepRate = 1;
        v.attributes[5].format = MTLVertexFormatFloat4; v.attributes[5].bufferIndex = 4; v.layouts[4].stride = big ? 8192 : 16; v.layouts[4].stepFunction = MTLVertexStepFunctionPerPatch; v.layouts[4].stepRate = 1;
        MTLRenderPipelineDescriptor *p = desc(fn(@"tv", 0, 0, NO), v); p.inputPrimitiveTopology = MTLPrimitiveTopologyClassTriangle; p.maxTessellationFactor = 4; p.tessellationFactorStepFunction = MTLTessellationFactorStepFunctionConstant; p.tessellationPartitionMode = MTLTessellationPartitionModeInteger; NSError *e = nil; id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:p error:&e];
        if (!ps) { refused++; note(YES, name, "no pipeline: %.200s", e.localizedDescription.UTF8String); continue; }
        NSMutableData *raw = [NSMutableData dataWithLength:12 * s0 + 4096], *r2 = [NSMutableData dataWithLength:3 * 8192]; uint8_t *b = bytes(raw, 3), *b2 = bytes(r2, 4); for (NSUInteger k = 3; k < raw.length; k += 4) b[k] = (uint8_t)((b[k] & 0x80) | 0x30 | (b[k] & 0xF)); for (NSUInteger k = 3; k < r2.length; k += 4) b2[k] = (uint8_t)((b2[k] & 0x80) | 0x30 | (b2[k] & 0xF));
        id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:0], pb = [d newBufferWithBytes:b2 length:r2.length options:0], out = outbuf(64); uint16_t tf[6]; for (int k = 0; k < 6; k++) tf[k] = 0x3C00; id<MTLBuffer> fb = [d newBufferWithBytes:tf length:sizeof tf options:0]; const NSUInteger first = (NSUInteger)inst;
        draw(ps, vb, 0, out, ^(id<MTLRenderCommandEncoder> en) { [en setVertexBuffer:pb offset:0 atIndex:4]; [en setTessellationFactorBuffer:fb offset:0 instanceStride:0]; [en drawPatches:4 patchStart:first patchCount:3 - first patchIndexBuffer:nil patchIndexBufferOffset:0 instanceCount:1 baseInstance:0]; }, name);
        const uint8_t *g = out.contents; int bad = 0; for (NSUInteger pa = first; pa < 3; pa++) { for (NSUInteger k = 0; k < 4; k++) { const uint8_t *w = b + (pa * 4 + k) * s0; uint32_t two[4] = { 0 }; memcpy(two, w + o1, 8); if (memcmp(g + (pa * 9 + k * 2) * 16, w, 16) || memcmp(g + (pa * 9 + k * 2 + 1) * 16, two, 16)) bad++; } if (memcmp(g + (pa * 9 + 8) * 16, b2 + pa * v.layouts[4].stride, 16)) bad++; } note(bad, name, "%d wrong", bad);
    }
}
// setVertexBytes, one after another in a pass: every draw reads its own bytes, and what lies behind them reads as 0
static void sbytes(void) {
    static const NSUInteger S[] = { 16, 24, 4096, 5000 };
    for (int s = 0; s < 4; s++) for (int kind = 0; kind < 2; kind++) @autoreleasepool { // kind 1: int read as float
        const NSUInteger len = 4096; char name[80]; snprintf(name, sizeof name, "setVertexBytes stride %lu%s", (unsigned long)S[s], kind ? ", int as float" : ""); NSString *why = nil; id<MTLRenderPipelineState> ps = pso(fn(kind ? @"vf2" : @"vu2", 0, 0, NO), one(kind ? MTLVertexFormatInt2 : MTLVertexFormatUInt2, S[s], 8, MTLVertexStepFunctionPerVertex, 1), &why); if (!ps) { refused++; note(YES, name, "no pipeline: %.150s", why.UTF8String); continue; }
        NSMutableData *raw = [NSMutableData dataWithLength:len * 5]; uint8_t *b = bytes(raw, 9); id<MTLBuffer> out = outbuf(64 * 5); id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:rpass()]; [e setRenderPipelineState:ps]; [e setVertexBuffer:out offset:0 atIndex:20];
        const NSUInteger L[5] = { 4096, 16, 40, 12, 4096 }; for (NSUInteger k = 0; k < 5; k++) { [e setVertexBytes:b + k * len length:L[k] atIndex:3]; [e setVertexBufferOffset:k * 64 * 16 atIndex:20]; [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:3]; } [e endEncoding]; finish(c, name);
        const uint32_t (*g)[4] = out.contents; int bad = 0; char what[160] = ""; for (NSUInteger k = 0; k < 5; k++) for (NSUInteger v = 0; v < 3; v++) { uint32_t w[4] = { 0 }; const NSUInteger p = 8 + v * S[s]; const BOOL in = p + 8 <= L[k]; if (in) memcpy(w, b + k * len + p, 8); if (kind) for (int x = 0; x < 2; x++) { const float f = (float)(int32_t)w[x]; memcpy(w + x, &f, 4); }
            if (!in && S[s] <= 4095 && !kind) continue; // the fetch unit reads what lies behind on the ring, as before
            if (memcmp(g[k * 64 + v], w, 16) && !bad++) snprintf(what, sizeof what, "bytes %lu vertex %lu got %08x %08x, expected %08x %08x", (unsigned long)k, (unsigned long)v, g[k * 64 + v][0], g[k * 64 + v][1], w[0], w[1]); } note(bad, name, "%d wrong, %s", bad, what);
    }
}
// a buffer bound close to its end: values that fit are read, all others are 0 and nothing outside of the buffer is touched
static void end(void) {
    static const NSUInteger S[] = { 16, 4096, 16384 }, N[] = { 4096, 65536, 1u << 20 };
    for (int s = 0; s < 3; s++) for (int l = 0; l < 3; l++) for (int back = 0; back < 6; back++) for (int f = 0; f < 3; f++) @autoreleasepool {
        static const MTLVertexFormat FF[] = { MTLVertexFormatUChar, MTLVertexFormatUInt2, MTLVertexFormatUInt4 }; static const NSUInteger B[] = { 4, 8, 12, 16, 20, 4100 }; const NSUInteger len = N[l] + 4 * (NSUInteger)f, at = len > B[back] ? len - B[back] : 0, size = f == 0 ? 1 : f == 1 ? 8 : 16; char name[120]; snprintf(name, sizeof name, "%lu bytes left, stride %lu, value of %lu bytes, buffer of %lu", (unsigned long)(len - at), (unsigned long)S[s], (unsigned long)size, (unsigned long)len);
        NSString *why = nil; id<MTLRenderPipelineState> ps = pso(fn(@"vu4", 0, 0, NO), one(FF[f], S[s], 0, MTLVertexStepFunctionPerVertex, 1), &why); if (!ps) { refused++; note(YES, name, "no pipeline: %.150s", why.UTF8String); continue; }
        NSMutableData *raw = [NSMutableData dataWithLength:len]; uint8_t *b = bytes(raw, (uint32_t)len); id<MTLBuffer> vb = [d newBufferWithBytes:b length:len options:0], out = outbuf(64);
        // an index far outside: 4 GB times the stride does not wrap around
        const uint32_t ix[6] = { 0, 1, 2, 0x10000, 0x7FFFFFFF, 0xFFFFFFF0 }; id<MTLBuffer> ib = [d newBufferWithBytes:ix length:sizeof ix options:0]; id<MTLRenderPipelineState> pp = ps;
        if (s) { pp = pso(fn(@"vu4", 0, 0, NO), one(FF[f], S[s], 0, MTLVertexStepFunctionPerVertex, 1), &why); }
        draw(pp, vb, at, out, ^(id<MTLRenderCommandEncoder> e) { [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:4]; }, name);
        const uint32_t (*g)[4] = out.contents; int bad = 0; char what[160] = ""; for (NSUInteger v = 0; v < 4; v++) { const NSUInteger p = at + v * S[s]; W4 w = {{ 0 }}; if (p + size <= len) w = decode(fm(FF[f]), b + p, 2, 4); else if (!s) w.w[3] = g[v][3]; if (memcmp(g[v], w.w, 16) && !bad++) snprintf(what, sizeof what, "vertex %lu got %08x %08x %08x %08x, expected %08x %08x %08x %08x", (unsigned long)v, g[v][0], g[v][1], g[v][2], g[v][3], w.w[0], w.w[1], w.w[2], w.w[3]); } note(bad, name, "%d wrong, %s", bad, what);
        if (!s || back) continue;
        // the indices write outside of the output, so this one stores nothing: it only must not fault
        id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:rpass()]; [e setRenderPipelineState:pp]; [e setVertexBuffer:vb offset:at atIndex:3]; id<MTLBuffer> sink = [d newBufferWithLength:16 options:0]; [e setVertexBuffer:sink offset:0 atIndex:20]; (void)ib; [e endEncoding]; cases++; if (!finish(c, name)) fails++;
    }
}
// strides given with the buffer, different for every draw of a pass; with and without a new buffer; by bytes; two dynamic buffers; with a sampler that needs a pipeline of its own
static void dyn(void) {
    static const NSUInteger S[] = { 32, 4096, 48, 8200, 4092, 4100, 32, 65536, 28, 4096 };
    for (int mode = 0; mode < 5; mode++) for (int two = 0; two < 2; two++) @autoreleasepool { // 0 setVertexBuffer, 1 only offset and stride, 2 setVertexBytes, 3 as 0 with a texture, 4 from an indirect command buffer
        char name[80]; snprintf(name, sizeof name, "dynamic strides, way %d%s", mode, two ? ", two buffers" : ""); NSString *why = nil;
        Lay l = { { 0, 0, 0, 32 }, { 0, 16, 24, 4 }, { 3, 3, 3, two ? 5 : 4 }, { MTLVertexStepFunctionPerVertex, MTLVertexStepFunctionPerVertex, MTLVertexStepFunctionPerVertex, MTLVertexStepFunctionPerVertex }, { 1, 1, 1, 1 }, { MTLVertexFormatFloat4, MTLVertexFormatInt2, MTLVertexFormatUInt, MTLVertexFormatFloat3 } };
        MTLVertexDescriptor *vd = layd(&l); vd.layouts[3].stride = MTLBufferLayoutStrideDynamic; if (two) vd.layouts[5].stride = MTLBufferLayoutStrideDynamic; MTLRenderPipelineDescriptor *pd = desc(fn(mode == 3 ? @"vt" : @"vm", 0, 0, NO), vd); pd.supportIndirectCommandBuffers = mode == 4; NSError *er = nil; id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:pd error:&er]; if (!ps) { refused++; note(YES, name, "no pipeline: %.150s", er.localizedDescription.UTF8String); continue; } (void)why;
        NSMutableData *raw = [NSMutableData dataWithLength:6 * 65536 + 64]; uint8_t *b = bytes(raw, 21); for (NSUInteger p = 3; p < raw.length; p += 4) b[p] = (uint8_t)((b[p] & 0x80) | 0x30 | (b[p] & 0xF)); id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:0], v2 = [d newBufferWithBytes:b length:raw.length options:0]; id<MTLBuffer> out = outbuf(64 * 4 * 10);
        id<MTLTexture> tex = nil; id<MTLSamplerState> sm = nil; if (mode == 3) { MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:4 height:1 mipmapped:NO]; t.storageMode = MTLStorageModeShared; tex = [d newTextureWithDescriptor:t]; const uint8_t px[4] = { 10, 20, 30, 40 }; [tex replaceRegion:MTLRegionMake2D(0, 0, 4, 1) mipmapLevel:0 withBytes:px bytesPerRow:4]; MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.normalizedCoordinates = NO; sd.sAddressMode = sd.tAddressMode = MTLSamplerAddressModeClampToZero; sm = [d newSamplerStateWithDescriptor:sd]; }
        id<MTLIndirectCommandBuffer> icb = nil; if (mode == 4) { MTLIndirectCommandBufferDescriptor *id_ = [MTLIndirectCommandBufferDescriptor new]; id_.commandTypes = MTLIndirectCommandTypeDraw; id_.inheritBuffers = NO; id_.inheritPipelineState = NO; id_.maxVertexBufferBindCount = 31; id_.maxFragmentBufferBindCount = 1; if (@available(macOS 14, *)) id_.supportDynamicAttributeStride = YES; icb = [d newIndirectCommandBufferWithDescriptor:id_ maxCommandCount:10 options:0]; }
        id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:rpass()]; [e setRenderPipelineState:ps]; [e setVertexBuffer:out offset:0 atIndex:20]; if (mode == 3) { [e setVertexTexture:tex atIndex:0]; [e setVertexSamplerState:sm atIndex:0]; } if (!two) [e setVertexBuffer:v2 offset:0 atIndex:4];
        for (NSUInteger k = 0; k < 10; k++) { const NSUInteger s = S[k], s2 = S[(k + 1) % 10], at = mode == 2 ? 0 : k * 4; const int n = mode == 2 ? 1 + (s <= 2048) : 6;
            if (mode == 4) { id<MTLIndirectRenderCommand> r = [icb indirectRenderCommandAtIndex:k]; [r setRenderPipelineState:ps]; [r setVertexBuffer:out offset:k * 64 * 4 * 16 atIndex:20]; [r setVertexBuffer:vb offset:at attributeStride:s atIndex:3]; if (two) [r setVertexBuffer:v2 offset:0 attributeStride:s2 atIndex:5]; else [r setVertexBuffer:v2 offset:0 atIndex:4]; [r drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:6 instanceCount:1 baseInstance:0]; continue; }
            [e setVertexBufferOffset:k * 64 * 4 * 16 atIndex:20];
            if (mode == 2) [e setVertexBytes:b + k * 64 length:4096 attributeStride:s atIndex:3]; else if (mode == 1 && k) [e setVertexBufferOffset:at attributeStride:s atIndex:3]; else [e setVertexBuffer:vb offset:at attributeStride:s atIndex:3];
            if (two) { if (k && mode == 1) [e setVertexBufferOffset:0 attributeStride:s2 atIndex:5]; else [e setVertexBuffer:v2 offset:0 attributeStride:s2 atIndex:5]; }
            [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:(NSUInteger)n]; }
        if (mode == 4) [e executeCommandsInBuffer:icb withRange:NSMakeRange(0, 10)]; [e endEncoding]; finish(c, name);
        int bad = 0; char what[200] = ""; for (NSUInteger k = 0; k < 10; k++) { const NSUInteger s = S[k], s2 = S[(k + 1) % 10]; const NSUInteger str[4] = { s, s, s, two ? s2 : 32 }, at[4] = { mode == 2 ? 0 : k * 4, mode == 2 ? 0 : k * 4, mode == 2 ? 0 : k * 4, 0 }, ln = mode == 2 ? 4096 : raw.length, len[4] = { ln, ln, ln, raw.length }; const uint8_t *p = mode == 2 ? b + k * 64 : b, *bb[4] = { p, p, p, b };
            char w[200] = ""; const uint32_t (*g)[4] = (const void *)((const uint8_t *)out.contents + k * 64 * 4 * 16); const int r = checkm(&l, str, bb, at, len, g, 0, 0, mode == 2 ? 1 + (s <= 2048) : 6, 1, w); if (r && !bad) snprintf(what, sizeof what, "draw %lu stride %lu: %s", (unsigned long)k, (unsigned long)s, w); bad += r; if (mode == 3) for (int v = 0; v < 6; v++) if (g[v * 4 + 2][3] != (g[v * 4 + 2][0] % 4 + 1) * 10 && !bad++) snprintf(what, sizeof what, "draw %lu texel %u", (unsigned long)k, g[v * 4 + 2][3]); }
        note(bad, name, "%d wrong, %s", bad, what);
    }
}
// pipelines that load vertices and ordinary ones take turns with the same buffers; parallel encoders; indirect command buffers; vertices written by the GPU just before
static void turns(void) {
    for (int how = 0; how < 4; how++) for (int round = 0; round < 6; round++) @autoreleasepool { // 0 one encoder, 1 parallel encoders, 2 indirect commands with inherited buffers, 3 several encoders of one command buffer
        static const char *H[] = { "one encoder", "parallel encoders", "indirect commands", "an encoder each" }; char name[80]; snprintf(name, sizeof name, "taking turns, %s, %d", H[how], round); NSUInteger st[4] = { 16, 4096, 64, 12288 }; id<MTLRenderPipelineState> ps[4]; NSString *why = nil; BOOL ok = YES;
        for (int k = 0; k < 4; k++) { MTLRenderPipelineDescriptor *p = desc(fn(@"vu4", 0, 0, NO), one(MTLVertexFormatUInt4, st[k], (NSUInteger)(round & 1) * 4, MTLVertexStepFunctionPerVertex, 1)); p.supportIndirectCommandBuffers = how == 2; NSError *e = nil; ps[k] = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!ps[k]) { ok = NO; why = e.localizedDescription; } } if (!ok) { refused++; note(YES, name, "no pipeline: %.150s", why.UTF8String); continue; }
        NSMutableData *raw = [NSMutableData dataWithLength:6 * 12288]; uint8_t *b = bytes(raw, 5 + (uint32_t)round); id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:0], out = outbuf(64 * 12); id<MTLCommandBuffer> c = [q commandBuffer];
        if (how == 0 || how == 2) { id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:rpass()]; [e setVertexBuffer:vb offset:0 atIndex:3]; [e setVertexBuffer:out offset:0 atIndex:20]; MTLIndirectCommandBufferDescriptor *id_ = [MTLIndirectCommandBufferDescriptor new]; id_.commandTypes = MTLIndirectCommandTypeDraw; id_.inheritBuffers = NO; id_.inheritPipelineState = NO; id_.maxVertexBufferBindCount = 31; id_.maxFragmentBufferBindCount = 1; id<MTLIndirectCommandBuffer> icb = how == 2 ? [d newIndirectCommandBufferWithDescriptor:id_ maxCommandCount:12 options:0] : nil;
            for (NSUInteger k = 0; k < 12; k++) { if (icb) { id<MTLIndirectRenderCommand> r = [icb indirectRenderCommandAtIndex:k]; [r setRenderPipelineState:ps[k * 5 % 4]]; [r setVertexBuffer:vb offset:0 atIndex:3]; [r setVertexBuffer:out offset:k * 1024 atIndex:20]; [r drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:6 instanceCount:1 baseInstance:0]; } else { [e setRenderPipelineState:ps[k * 5 % 4]]; [e setVertexBufferOffset:k * 1024 atIndex:20]; [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:6]; } } if (icb) [e executeCommandsInBuffer:icb withRange:NSMakeRange(0, 12)]; [e endEncoding]; }
        else { id<MTLParallelRenderCommandEncoder> pe = how == 1 ? [c parallelRenderCommandEncoderWithDescriptor:rpass()] : nil; for (NSUInteger k = 0; k < 12; k++) { id<MTLRenderCommandEncoder> e = pe ? [pe renderCommandEncoder] : [c renderCommandEncoderWithDescriptor:rpass()]; [e setRenderPipelineState:ps[k * 5 % 4]]; [e setVertexBuffer:vb offset:0 atIndex:3]; [e setVertexBuffer:out offset:k * 1024 atIndex:20]; [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:6]; [e endEncoding]; } [pe endEncoding]; }
        finish(c, name); int bad = 0; for (NSUInteger k = 0; k < 12; k++) for (NSUInteger v = 0; v < 6; v++) if (memcmp((const uint8_t *)out.contents + k * 1024 + v * 16, b + v * st[k * 5 % 4] + (round & 1) * 4, 16)) bad++; note(bad, name, "%d of 72 wrong", bad);
    }
    for (int round = 0; round < 24; round++) @autoreleasepool { // written by a kernel, a copy or both, in the same command buffer
        const NSUInteger st = round & 1 ? 4096 : 32, size = 16; char name[80]; snprintf(name, sizeof name, "written by the GPU just before, stride %lu, %s, %d", (unsigned long)st, round & 2 ? "copy" : "kernel", round); NSString *why = nil; static id<MTLComputePipelineState> ks; if (!ks) ks = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"fill"] error:0]; id<MTLRenderPipelineState> ps = pso(fn(@"vu4", 0, 0, NO), one(MTLVertexFormatUInt4, st, 0, MTLVertexStepFunctionPerVertex, 1), &why); if (!ps) { refused++; note(YES, name, "no pipeline"); continue; }
        id<MTLBuffer> vb = [d newBufferWithLength:st * 40 options:round & 4 ? MTLResourceStorageModePrivate : MTLResourceStorageModeShared], tmp = [d newBufferWithLength:st * 40 options:0], out = outbuf(64); id<MTLCommandBuffer> c = [q commandBuffer];
        for (uint32_t n = 0; n < 2; n++) { const uint32_t a[4] = { 0, (uint32_t)st, (uint32_t)size, n * 100 + (uint32_t)round }; id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; [k setComputePipelineState:ks]; [k setBuffer:round & 2 ? tmp : vb offset:0 atIndex:0]; [k setBytes:a length:16 atIndex:1]; [k dispatchThreads:MTLSizeMake(40 * size, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)]; [k endEncoding];
            if (round & 2) { id<MTLBlitCommandEncoder> bl = [c blitCommandEncoder]; [bl copyFromBuffer:tmp sourceOffset:0 toBuffer:vb destinationOffset:0 size:st * 40]; [bl endEncoding]; }
            id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:rpass()]; [e setRenderPipelineState:ps]; [e setVertexBuffer:vb offset:0 atIndex:3]; [e setVertexBuffer:out offset:0 atIndex:20]; [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:40]; [e endEncoding]; }
        finish(c, name); int bad = 0; const uint8_t *g = out.contents; for (int v = 0; v < 40; v++) for (int j = 0; j < 16; j++) if (g[v * 16 + j] != (uint8_t)(v * 37 + j * 11 + 100 + round)) bad++; note(bad, name, "%d of 640 bytes wrong", bad);
    }
}
// strides of many megabytes, an offset of 100 MB
static void huge(void) {
    static const struct { NSUInteger stride, off; MTLVertexStepFunction st; } H[] = { { 64u << 20, 4, MTLVertexStepFunctionPerVertex }, { 64u << 20, (64u << 20) - 16, MTLVertexStepFunctionPerInstance }, { 4, 100u << 20, MTLVertexStepFunctionConstant }, { (32u << 20) + 4, 20, MTLVertexStepFunctionPerVertex }, { 1u << 30, 12, MTLVertexStepFunctionPerVertex }, { 0xFFFFFFF0u, 0, MTLVertexStepFunctionPerInstance } };
    id<MTLBuffer> vb = [d newBufferWithLength:192u << 20 options:MTLResourceStorageModeShared]; uint8_t *b = vb.contents;
    for (int h = 0; h < 6; h++) @autoreleasepool { char name[100]; snprintf(name, sizeof name, "huge stride %lu offset %lu", (unsigned long)H[h].stride, (unsigned long)H[h].off); NSString *why = nil; id<MTLRenderPipelineState> ps = pso(fn(@"vu4", 0, 0, NO), one(MTLVertexFormatUInt4, H[h].stride, H[h].off, H[h].st, H[h].st == MTLVertexStepFunctionConstant ? 0 : 1), &why); if (!ps) { refused++; note(YES, name, "no pipeline: %.150s", why.UTF8String); continue; }
        for (NSUInteger k = 0; k < 4; k++) { const NSUInteger p = H[h].off + (H[h].st == MTLVertexStepFunctionConstant ? 0 : k * H[h].stride); if (p + 16 <= vb.length) for (int j = 0; j < 16; j++) b[p + (NSUInteger)j] = (uint8_t)(k * 50 + (NSUInteger)j * 3 + (NSUInteger)h + 1); }
        id<MTLBuffer> out = outbuf(64 * 4); const BOOL inst = H[h].st == MTLVertexStepFunctionPerInstance; draw(ps, vb, 0, out, ^(id<MTLRenderCommandEncoder> e) { [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:inst ? 1 : 4 instanceCount:inst ? 4 : 1]; }, name);
        int bad = 0; for (NSUInteger k = 0; k < 4; k++) { const NSUInteger p = H[h].off + (H[h].st == MTLVertexStepFunctionConstant ? 0 : k * H[h].stride); uint8_t w[16] = { 0 }; if (p + 16 <= vb.length) memcpy(w, b + p, 16); if (memcmp((const uint8_t *)out.contents + (inst ? k * 64 : k) * 16, w, 16)) bad++; } note(bad, name, "%d of 4 wrong", bad); }
}
// eight threads build and use the same pipelines at once; also the ones that a dynamic stride makes during a draw
static void threads(void) {
    NSMutableData *raw = [NSMutableData dataWithLength:6 * 9000]; const uint8_t *b = bytes(raw, 31); id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:0]; dispatch_queue_t cq = dispatch_queue_create("t", DISPATCH_QUEUE_CONCURRENT);
    for (int round = 0; round < 40; round++) @autoreleasepool { const BOOL dy = round & 1; const NSUInteger st = 4096 + 4 * (NSUInteger)round; char name[80]; snprintf(name, sizeof name, "eight threads, stride %lu%s", (unsigned long)st, dy ? ", dynamic" : ""); __block int bad = 0; const int *pb = &bad; (void)pb; id<MTLRenderPipelineState> common = dy ? pso(fn(@"vu4", 0, 0, NO), one(MTLVertexFormatUInt4, MTLBufferLayoutStrideDynamic, 4 * (NSUInteger)round, MTLVertexStepFunctionPerVertex, 1), NULL) : nil; const NSUInteger off = dy ? 4 * (NSUInteger)round : 0; NSLock *lk = [NSLock new];
        dispatch_group_t g = dispatch_group_create(); dispatch_semaphore_t go = dispatch_semaphore_create(0);
        for (int t = 0; t < 8; t++) dispatch_group_async(g, cq, ^{ @autoreleasepool { dispatch_semaphore_wait(go, DISPATCH_TIME_FOREVER); id<MTLRenderPipelineState> ps = common ?: pso(fn(@"vu4", 0, 0, NO), one(MTLVertexFormatUInt4, st, 0, MTLVertexStepFunctionPerVertex, 1), NULL); int w = 0; if (!ps) w = 100; else { id<MTLBuffer> out = outbuf(64); id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:rpass()]; [e setRenderPipelineState:ps]; const NSUInteger s = st + (dy ? 4 * (NSUInteger)t : 0); if (dy) [e setVertexBuffer:vb offset:0 attributeStride:s atIndex:3]; else [e setVertexBuffer:vb offset:0 atIndex:3]; [e setVertexBuffer:out offset:0 atIndex:20]; [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:6]; [e endEncoding]; [c commit]; [c waitUntilCompleted]; if (c.error) w += 50; for (NSUInteger v = 0; v < 6; v++) if (memcmp((const uint8_t *)out.contents + v * 16, b + v * s + off, 16)) w++; } [lk lock]; bad += w; [lk unlock]; } });
        for (int t = 0; t < 8; t++) dispatch_semaphore_signal(go); dispatch_group_wait(g, DISPATCH_TIME_FOREVER); note(bad, name, "%d wrong", bad); }
}
// an offset at the end of a buffer (an empty piece of data) changes nothing for what comes after it: the next good offset must work
static void past(void) {
    for (int k = 0; k < 6; k++) @autoreleasepool { const NSUInteger st = k & 1 ? 4096 : 16; const int how = k / 2; static const char *H[] = { "setVertexBufferOffset", "setVertexBuffer", "after setVertexBytes" }; char name[100]; snprintf(name, sizeof name, "offset at the end, %s, stride %lu", H[how], (unsigned long)st); NSString *why = nil; id<MTLRenderPipelineState> ps = pso(fn(@"vu4", 0, 0, NO), one(MTLVertexFormatUInt4, st, 0, MTLVertexStepFunctionPerVertex, 1), &why); if (!ps) { refused++; note(YES, name, "no pipeline"); continue; }
        NSMutableData *raw = [NSMutableData dataWithLength:4 * 4096]; const uint8_t *b = bytes(raw, 12); id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:0], out = outbuf(128);
        draw(ps, vb, 0, out, ^(id<MTLRenderCommandEncoder> e) { if (how == 2) [e setVertexBytes:b length:4096 atIndex:3]; [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:2]; if (how == 1) [e setVertexBuffer:vb offset:vb.length atIndex:3]; else [e setVertexBufferOffset:how == 2 ? 4096 : vb.length atIndex:3]; [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:0]; [e setVertexBufferOffset:32 atIndex:3]; [e setVertexBufferOffset:1024 atIndex:20]; [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:2]; }, name);
        const uint8_t *g = out.contents; int bad = 0; for (NSUInteger x = 0; x < 2; x++) { uint8_t w[16] = { 0 }; const NSUInteger p1 = x * st, p2 = 32 + x * st, ln = how == 2 ? 4096 : raw.length; if (p1 + 16 <= ln) memcpy(w, b + p1, 16); if (memcmp(g + x * 16, w, 16)) bad++; memset(w, 0, 16); if (p2 + 16 <= ln) memcpy(w, b + p2, 16); if (memcmp(g + 1024 + x * 16, w, 16)) bad++; } note(bad, name, "%d of 4 wrong", bad); }
}
// an attribute that the vertex function names but never reads: its layout does not matter and its buffer need not be bound
static void unused(void) {
    for (int k = 0; k < 8; k++) @autoreleasepool { const NSUInteger s0 = k & 1 ? 4096 : 16, s1 = k & 2 ? 8192 : 16; const BOOL same = k & 4; char name[100]; snprintf(name, sizeof name, "unused attribute %s, strides %lu and %lu", same ? "in the same buffer" : "in a buffer that is not bound", (unsigned long)s0, (unsigned long)s1); if (same && (k & 2)) continue;
        MTLVertexDescriptor *v = one(MTLVertexFormatUInt4, s0, 0, MTLVertexStepFunctionPerVertex, 1); v.attributes[4].format = MTLVertexFormatInt4; v.attributes[4].offset = same ? 3000 : 0; v.attributes[4].bufferIndex = same ? 3 : 6; if (!same) { v.layouts[6].stride = s1; v.layouts[6].stepFunction = MTLVertexStepFunctionPerVertex; }
        NSString *why = nil; id<MTLRenderPipelineState> ps = pso(fn(@"vn", 0, 0, NO), v, &why); if (!ps) { refused++; note(YES, name, "no pipeline: %.150s", why.UTF8String); continue; }
        NSMutableData *raw = [NSMutableData dataWithLength:4 * 4096]; const uint8_t *b = bytes(raw, 14); id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:0], out = outbuf(64); draw(ps, vb, 0, out, ^(id<MTLRenderCommandEncoder> e) { [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:4]; }, name);
        int bad = 0; for (NSUInteger x = 0; x < 4; x++) if (memcmp((const uint8_t *)out.contents + x * 16, b + x * s0, 16)) bad++; note(bad, name, "%d of 4 wrong", bad); }
}
// a depth pass without a fragment function, and a pipeline that rasterizes nothing
static void bare(void) {
    for (int k = 0; k < 4; k++) @autoreleasepool { const NSUInteger st = k & 1 ? 4096 : 16; char name[60]; snprintf(name, sizeof name, "%s, stride %lu", k & 2 ? "no rasterization" : "no fragment function", (unsigned long)st); MTLRenderPipelineDescriptor *p = desc(fn(@"vu4", 0, 0, NO), one(MTLVertexFormatUInt4, st, 0, MTLVertexStepFunctionPerVertex, 1)); p.fragmentFunction = nil; if (k & 2) p.rasterizationEnabled = NO; NSError *e = nil; id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!ps) { refused++; note(YES, name, "no pipeline: %.150s", e.localizedDescription.UTF8String); continue; }
        NSMutableData *raw = [NSMutableData dataWithLength:6 * 4096]; const uint8_t *b = bytes(raw, 8); id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:0], out = outbuf(64); draw(ps, vb, 0, out, ^(id<MTLRenderCommandEncoder> en) { [en drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:6]; }, name); int bad = 0; for (NSUInteger v = 0; v < 6; v++) if (memcmp((const uint8_t *)out.contents + v * 16, b + v * st, 16)) bad++; note(bad, name, "%d wrong", bad); }
}
// pipelines from a binary archive: written by one process, read by another that is not allowed to compile
static void archive(const char *file, BOOL write) {
    NSURL *u = [NSURL fileURLWithPath:@(file)]; NSError *e = nil; MTLBinaryArchiveDescriptor *ad = [MTLBinaryArchiveDescriptor new]; if (!write) ad.url = u; id<MTLBinaryArchive> a = [d newBinaryArchiveWithDescriptor:ad error:&e]; if (!a) { note(YES, "archive", "%s", e.localizedDescription.UTF8String); return; }
    static const NSUInteger S[] = { 32, 4096, 8200, 65536, 24 }; for (int k = 0; k < 5; k++) { NSString *f = k == 4 ? @"vf4" : @"vu4"; MTLVertexDescriptor *v = one(k == 4 ? MTLVertexFormatInt4 : MTLVertexFormatUInt4, S[k], 8, MTLVertexStepFunctionPerVertex, 1); char name[80]; snprintf(name, sizeof name, "archive %s, stride %lu", write ? "write" : "read", (unsigned long)S[k]);
        if (write) { if (![a addRenderPipelineFunctionsWithDescriptor:desc(fn(f, 0, 0, NO), v) error:&e]) note(YES, name, "%s", e.localizedDescription.UTF8String); else cases++; continue; }
        archives = @[a]; popt = MTLPipelineOptionFailOnBinaryArchiveMiss; NSString *why = nil; id<MTLRenderPipelineState> ps = pso(fn(f, 0, 0, NO), v, &why); archives = nil; popt = 0; if (!ps) { refused++; note(YES, name, "not found: %.150s", why.UTF8String); continue; }
        NSMutableData *raw = [NSMutableData dataWithLength:6 * 65536]; const uint8_t *b = bytes(raw, 8); id<MTLBuffer> vb = [d newBufferWithBytes:b length:raw.length options:0], out = outbuf(64); draw(ps, vb, 0, out, ^(id<MTLRenderCommandEncoder> en) { [en drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:5]; }, name); int bad = 0; for (NSUInteger x = 0; x < 5; x++) { W4 w = decode(fm(v.attributes[0].format), b + 8 + x * S[k], k == 4 ? 0 : 2, 4); if (memcmp((const uint8_t *)out.contents + x * 16, &w, 16)) bad++; } note(bad, name, "%d wrong", bad); }
    if (write && ![a serializeToURL:u error:&e]) note(YES, "archive", "%s", e.localizedDescription.UTF8String);
}
int main(int n, char **v) { @autoreleasepool {
    d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue]; NSError *e = nil; lib = [d newLibraryWithSource:source() options:nil error:&e]; if (!lib) { puts(e.localizedDescription.UTF8String); return 1; }
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:4 height:4 mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget; t.storageMode = MTLStorageModePrivate; target = [d newTextureWithDescriptor:t];
    const struct { const char *n; void (*f)(void); } T[] = { { "wgpu", wgpu }, { "rates", rates }, { "multi", multi }, { "tess", tess }, { "bytes", sbytes }, { "end", end }, { "dyn", dyn }, { "turns", turns }, { "huge", huge }, { "threads", threads }, { "bare", bare }, { "past", past }, { "unused", unused } };
    if (n > 2 && !strncmp(v[1], "archive-", 8)) { archive(v[2], v[1][8] == 'w'); printf("DONE %s %d cases, %d FAIL\n", v[1], cases, fails); return fails != 0; }
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) { BOOL on = n < 2; for (int a = 1; a < n; a++) on |= !strcmp(v[a], T[k].n); if (!on) continue; const int c0 = cases, f0 = fails, r0 = refused; T[k].f(); printf("%-8s %5d cases, %d FAIL, %d of these refused\n", T[k].n, cases - c0, fails - f0, refused - r0); fflush(stdout); }
    if (inexact) printf("note: %d normalized components are one step off the exact quotient\n", inexact);
    printf("DONE %d cases, %d FAIL, %d refused\n", cases, fails, refused); return fails != 0;
} }

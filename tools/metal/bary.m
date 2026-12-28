// [[barycentric_coord]], perspective and not, against a CPU model: component k belongs to vertex k of the primitive.
// bary [name...]: only the cases whose name contains one of the words. V=1 prints the largest error of every case.
#import <Metal/Metal.h>
#import <objc/message.h>
enum { W = 64, H = 64 };
typedef struct { float p[4]; } Vtx;
typedef struct { float b[4], l[4]; } Out;   // b.w = primitive_id + 1 (9999 when the varyings disagree), l.w = instance + 8 * sample_id
typedef struct { const char *name; MTLPrimitiveType type; const Vtx *v; int nv; const void *ix; int ni, ibytes, base, inst, samples; const char *defs; int mode; } Case;
enum { LAST = 1, MESH = 2, LINES = 4, CULL = 8 };
static const char *src =
"#include <metal_stdlib>\n#include <metal_mesh>\nusing namespace metal;\n"
"struct Out { float4 b, l; };\n"
"struct V { float4 pos [[position]]; uint inst [[flat]];\n"
"#ifdef MANY\n float4 a0, a1; float4 a2 [[center_no_perspective]]; float4 a3 [[centroid_perspective]]; float4 a4, a5, a6, a7, a8, a9, a10; uint4 f0 [[flat]];\n#endif\n"
"#ifdef POINTS\n float ps [[point_size]];\n#endif\n};\n"
"static V fill(float4 q, uint inst) { V o; q.x += float(inst) * 0.5f * q.w; o.pos = q; o.inst = inst;\n"
"#ifdef MANY\n o.a0 = q; o.a1 = q * 2 + 1; o.a2 = q; o.a3 = q; o.a4 = q * 3; o.a5 = q + 5; o.a6 = q.wzyx; o.a7 = -q; o.a8 = q * 4; o.a9 = q + 9; o.a10 = q.yxwz; o.f0 = uint4(7, 8, 9, inst);\n#endif\n"
"#ifdef POINTS\n o.ps = 6;\n#endif\n return o; }\n"
"vertex V vs(uint i [[vertex_id]], uint n [[instance_id]], const device float4 *p [[buffer(0)]]) { return fill(p[i], n); }\n"
"#ifndef POINTS\n"
"[[mesh]] void ms(mesh<V, void, 32, 32, topology::triangle> m, uint t [[thread_index_in_threadgroup]], const device float4 *p [[buffer(0)]], const device uint *ix [[buffer(1)]], constant uint2 &n [[buffer(2)]]) {\n"
" if (t) return; m.set_primitive_count(n.y / 3); for (uint i = 0; i < n.x; i++) m.set_vertex(i, fill(p[i], 0)); for (uint i = 0; i < n.y; i++) m.set_index(i, uchar(ix[i])); }\n"
"#endif\n"
"#ifndef BT\n#define BT float3\n#endif\n#ifndef LT\n#define LT float3\n#endif\n"
"static float3 wide(float3 v) { return v; }\nstatic float3 wide(float2 v) { return float3(v, -5); }\nstatic float3 wide(float v) { return float3(v, -5, -5); }\n"
"#ifdef FIELD\nstruct F { V v; BT b [[barycentric_coord, center_perspective]]; LT l [[barycentric_coord, center_no_perspective]]; };\n"
"#endif\n"
"fragment float4 fs(V i [[stage_in]], BT bb [[barycentric_coord]], LT ll [[barycentric_coord, center_no_perspective]]\n"
"#ifndef NOPID\n , uint pid [[primitive_id]]\n#endif\n#ifdef SAMPLE\n , uint sid [[sample_id]]\n#endif\n#ifdef FRONT\n , bool front [[front_facing]]\n#endif\n"
" , device Out *o [[buffer(0)]], const device float4 *p [[buffer(1)]], const device uint *ix [[buffer(2)]]) {\n"
"#ifdef NOPID\n uint pid = 0;\n#endif\n#ifndef SAMPLE\n#define NOSAMPLE 3\n uint sid = 0;\n#else\n#define NOSAMPLE 0\n#endif\n uint pid0 = pid; uint2 c = uint2(i.pos.xy); float3 b = wide(bb), l = wide(ll);\n"
"#ifdef DISCARD\n if ((c.x ^ c.y) & 1) discard_fragment();\n#endif\n"
"#ifdef MANY\n float4 q = 0, r = 0; for (uint k = 0; k < 3; k++) { float4 e = p[ix[pid * 3 + k]]; e.x += i.inst * 0.5f * e.w; q += b[k] * e; r += l[k] * e; }\n"
" float d = length(i.a0 - q) + length(i.a1 - q * 2 - 1) + length(i.a2 - r) + length(i.a4 - q * 3) + length(i.a5 - q - 5) + length(i.a6 - q.wzyx) + length(i.a7 + q) + length(i.a8 - q * 4) + length(i.a9 - q - 9) + length(i.a10 - q.yxwz);\n"
" if (d > 2e-3f || any(i.f0 != uint4(7, 8, 9, i.inst)) || !all(isfinite(i.a3))) pid = 9998;\n#endif\n"
"#ifdef FRONT\n l.z += front ? 16 : 32;\n#endif\n"
" o[(c.y * 64 + c.x) * 4 + (sid | (NOSAMPLE & pid0))] = Out{ float4(b, pid + 1), float4(l, i.inst + 8 * sid) }; return float4(b, 1); }\n";
static id<MTLDevice> d; static id<MTLCommandQueue> q; static int bad, cnt;
static uint32_t at(const Case *c, int i) { uint32_t k = !c->ix ? (uint32_t)i : c->ibytes == 2 ? ((const uint16_t *)c->ix)[i] : ((const uint32_t *)c->ix)[i]; return k; }
// the primitives as submitted, three vertex numbers each. An odd strip triangle keeps the winding of the strip: i, i+2, i+1 (last vertex provokes: i+1, i, i+2)
static int prims(const Case *c, uint32_t *o) {
    int n = c->ix ? c->ni : c->nv, m = 0, run = 0; const uint32_t cut = c->ibytes == 2 ? 0xffff : 0xffffffffu;
    int k = c->type == MTLPrimitiveTypePoint ? 1 : c->type == MTLPrimitiveTypeLine || c->type == MTLPrimitiveTypeLineStrip ? 2 : 3; BOOL strip = c->type == MTLPrimitiveTypeTriangleStrip || c->type == MTLPrimitiveTypeLineStrip;
    for (int i = 0; i < n; i++) {
        uint32_t x = at(c, i); if (strip && c->ix && x == cut) { run = 0; continue; }
        run++; if (strip ? run < k : run % k) continue;
        uint32_t t[3]; for (int j = 0; j < 3; j++) t[j] = at(c, i - k + 1 + (j < k ? j : k - 1)) + c->base;
        if (k == 3 && strip && !(run & 1)) { int a = c->mode & LAST ? 0 : 1; uint32_t s = t[a]; t[a] = t[a + 1]; t[a + 1] = s; }
        memcpy(o + m * 3, t, 12); m++; }
    return m; }
static void run(const Case *c) { @autoreleasepool {
    int S = c->samples, inst = c->inst ?: 1; uint32_t pr[300]; int np = prims(c, pr); cnt++;
    NSError *e = nil; id<MTLLibrary> lib = [d newLibraryWithSource:[NSString stringWithFormat:@"%s%s", c->defs, src] options:nil error:&e];
    if (!lib) { printf("FAIL %s: library %.300s\n", c->name, e.localizedDescription.UTF8String); bad++; return; }
    id<MTLRenderPipelineState> ps; MTLPixelFormat pf = S > 1 ? MTLPixelFormatRGBA16Float : MTLPixelFormatRGBA32Float;
    if (c->mode & MESH) { MTLMeshRenderPipelineDescriptor *m = [MTLMeshRenderPipelineDescriptor new]; m.meshFunction = [lib newFunctionWithName:@"ms"]; m.fragmentFunction = [lib newFunctionWithName:@"fs"]; m.colorAttachments[0].pixelFormat = pf; m.rasterSampleCount = S;
        ps = [d newRenderPipelineStateWithMeshDescriptor:m options:0 reflection:nil error:&e]; }
    else { MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new]; r.vertexFunction = [lib newFunctionWithName:@"vs"]; r.fragmentFunction = [lib newFunctionWithName:@"fs"]; r.colorAttachments[0].pixelFormat = pf; r.rasterSampleCount = S;
        ps = [d newRenderPipelineStateWithDescriptor:r error:&e]; }
    if (!ps) { printf("FAIL %s: pipeline %.300s\n", c->name, e.localizedDescription.UTF8String); bad++; return; }
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf width:W height:H mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate; if (S > 1) { td.textureType = MTLTextureType2DMultisample; td.sampleCount = S; }
    id<MTLTexture> tx = [d newTextureWithDescriptor:td]; id<MTLBuffer> o = [d newBufferWithLength:W * H * 4 * sizeof(Out) options:0], v = [d newBufferWithBytes:c->v length:c->nv * sizeof(Vtx) options:0], ib = [d newBufferWithBytes:pr length:sizeof pr options:0], col = [d newBufferWithLength:W * H * 16 options:0], xb = c->ix ? [d newBufferWithBytes:c->ix length:c->ni * c->ibytes options:0] : nil;
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; rp.colorAttachments[0].texture = tx; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> en = [cb renderCommandEncoderWithDescriptor:rp]; [en setRenderPipelineState:ps];
    if (c->mode & LAST) ((void (*)(id, SEL, NSUInteger))objc_msgSend)(en, sel_registerName("setProvokingVertexMode:"), 1);
    if (c->mode & LINES) [en setTriangleFillMode:MTLTriangleFillModeLines];
    [en setFragmentBuffer:o offset:0 atIndex:0]; [en setFragmentBuffer:v offset:0 atIndex:1]; [en setFragmentBuffer:ib offset:0 atIndex:2];
    if (c->mode & MESH) { uint32_t n[2] = { c->nv, np * 3 }; [en setMeshBuffer:v offset:0 atIndex:0]; [en setMeshBuffer:ib offset:0 atIndex:1]; [en setMeshBytes:n length:8 atIndex:2]; [en drawMeshThreadgroups:MTLSizeMake(1, 1, 1) threadsPerObjectThreadgroup:MTLSizeMake(1, 1, 1) threadsPerMeshThreadgroup:MTLSizeMake(1, 1, 1)]; }
    else { [en setVertexBuffer:v offset:0 atIndex:0];
        if (c->ix) [en drawIndexedPrimitives:c->type indexCount:c->ni indexType:c->ibytes == 2 ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32 indexBuffer:xb indexBufferOffset:0 instanceCount:inst baseVertex:c->base baseInstance:0];
        else [en drawPrimitives:c->type vertexStart:0 vertexCount:c->nv instanceCount:inst]; }
    [en endEncoding]; if (S == 1) { id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromTexture:tx sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toBuffer:col destinationOffset:0 destinationBytesPerRow:W * 16 destinationBytesPerImage:W * H * 16]; [b endEncoding]; }
    [cb commit]; [cb waitUntilCompleted]; if (cb.error) { printf("FAIL %s: %s\n", c->name, cb.error.localizedDescription.UTF8String); bad++; return; }
    const Out *r = o.contents; const float *cc = col.contents; int seen = 0, wrong = 0, order[7] = {0}, sampleAt = 0; double worst = 0; char first[400] = ""; uint8_t hit[100] = {0};
    BOOL nopid = strstr(c->defs, "NOPID") != 0, front = strstr(c->defs, "FRONT") != 0, disc = strstr(c->defs, "DISCARD") != 0, per = strstr(c->defs, "SAMPLE") != 0; int nb = strstr(c->defs, "BT float2") ? 2 : strstr(c->defs, "BT float\n") ? 1 : 3, nl = strstr(c->defs, "LT float2") ? 2 : 3;
    double tol = c->mode & LINES ? 5e-2 : c->type == MTLPrimitiveTypeLine || c->type == MTLPrimitiveTypeLineStrip ? 2e-2 : 1e-4; int kind = c->type == MTLPrimitiveTypePoint ? 1 : c->type == MTLPrimitiveTypeLine || c->type == MTLPrimitiveTypeLineStrip ? 2 : 3;
    static const double sx[4] = { -.125, .375, -.375, .125 }, sy[4] = { -.375, -.125, .125, .375 };
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) for (int s = 0; s < 4; s++) {
        const Out *g = r + (y * W + x) * 4 + s; int in = (int)g->l[3] % 8, pid = nopid ? 0 : (int)g->b[3] - 1; if (!g->b[3]) continue;
        seen++; if (disc && ((x ^ y) & 1)) { wrong++; continue; } if (pid < 0 || pid >= np || (per && (int)g->l[3] / 8 != s)) { if (!wrong++) snprintf(first, sizeof first, "pixel %d %d primitive %d inst+8*sample %g b %g %g %g", x, y, pid, g->l[3], g->b[0], g->b[1], g->b[2]); continue; }
        hit[pid] = 1; double best = 1e9; float gl[3] = { g->l[0], g->l[1], g->l[2] }; int ff = 0; if (front) { ff = gl[2] > 24 ? 32 : 16; gl[2] -= ff; } int bestk = 0;
        // identity first, then the other orders of the vertices, only to name the fault
        static const int P[6][3] = { {0,1,2}, {0,2,1}, {1,0,2}, {1,2,0}, {2,0,1}, {2,1,0} };
        for (int k = 0; k < (kind == 3 ? 6 : 1); k++) for (int at = 0; at < (S > 1 ? 2 : 1); at++) { double X[3], Y[3], Wc[3], b[3] = {0}, l[3] = {0}, px = (x + .5 + (at ? sx[s] : 0)) / 32 - 1, py = 1 - (y + .5 + (at ? sy[s] : 0)) / 32;
            for (int j = 0; j < 3; j++) { const float *p = c->v[pr[pid * 3 + P[k][j]]].p; Wc[j] = p[3]; X[j] = p[0] + in * .5 * p[3]; Y[j] = p[1]; }
            if (kind == 1) b[0] = l[0] = 1;
            else if (kind == 2) { double ax = X[0] / Wc[0], ay = Y[0] / Wc[0], ex = X[1] / Wc[1] - ax, ey = Y[1] / Wc[1] - ay, t = fabs(ex) > fabs(ey) ? (px - ax) / ex : (py - ay) / ey; l[0] = 1 - t; l[1] = t; double u = l[0] / Wc[0], w = t / Wc[1]; b[0] = u / (u + w); b[1] = w / (u + w); }
            else { double n = 0; for (int j = 0; j < 3; j++) { int a = (j + 1) % 3, z = (j + 2) % 3; b[j] = px * (Y[a] * Wc[z] - Y[z] * Wc[a]) + py * (Wc[a] * X[z] - Wc[z] * X[a]) + (X[a] * Y[z] - X[z] * Y[a]); n += b[j]; }
                double m = 0; for (int j = 0; j < 3; j++) { b[j] /= n; l[j] = b[j] * Wc[j]; m += l[j]; } for (int j = 0; j < 3; j++) l[j] /= m; }
            double er = 0; for (int j = 0; j < 3; j++) { double wb = j < nb ? b[j] : -5, wl = j < nl ? l[j] : -5; er = fmax(er, fmax(fabs(g->b[j] - wb), fabs(gl[j] - wl))); if (!(er == er)) er = 1e9; }
            if (kind == 3 && front) { double A = (X[1]/Wc[1] - X[0]/Wc[0]) * (Y[2]/Wc[2] - Y[0]/Wc[0]) - (X[2]/Wc[2] - X[0]/Wc[0]) * (Y[1]/Wc[1] - Y[0]/Wc[0]); if (!k && (A < 0) != (ff == 16)) er = 7; }
            if (er < best) { best = er; bestk = k; if (at && er < 1e-3) sampleAt++; }
            if (!k && er < tol) { best = er; bestk = 0; k = 6; break; } }
        if (bestk || best > tol) { order[best < 1e-3 ? bestk : 6]++; if (!wrong++) snprintf(first, sizeof first, "pixel %d %d sample %d primitive %d: b %g %g %g l %g %g %g (vertex order %d%d%d off by %g)", x, y, s, pid, g->b[0], g->b[1], g->b[2], gl[0], gl[1], gl[2], P[bestk][0], P[bestk][1], P[bestk][2], best); }
        else { worst = fmax(worst, best); if (S == 1 && nb == 3 && kind == 3 && !(c->mode & LINES)) for (int j = 0; j < 3; j++) if (cc[(y * W + x) * 4 + j] != g->b[j]) { wrong++; break; } } }
    int miss = 0; for (int i = 0; i < np && !nopid; i++) miss += !hit[i];
    if (wrong || miss || seen < 20) { bad++; printf("FAIL %s: %d of %d wrong, %d primitives without a pixel; orders 021:%d 102:%d 120:%d 201:%d 210:%d other:%d; %s\n", c->name, wrong, seen, miss, order[1], order[2], order[3], order[4], order[5], order[6], first); }
    else if (getenv("V")) printf("ok   %s: %d pixels, largest error %.2g%s\n", c->name, seen, worst, sampleAt ? " (values at the sample)" : ""); } }
#define P2(x, y) {{ (x), (y), .5f, 1 }}
#define PW(x, y, z, w) {{ (x) * (w), (y) * (w), z, w }}
static const Vtx list[] = { P2(-1,1), P2(0,1), P2(-1,-.5), P2(1,1), P2(.25,1), P2(1,-.75), P2(-.75,-1), P2(.5,-1), P2(0,0) };
static const Vtx persp[] = { PW(-1,1,.5,1), PW(0,1,.5,4), PW(-1,-.5,.5,2), PW(1,1,.5,8), PW(.25,1,.5,1), PW(1,-.75,.5,2), PW(-.75,-1,.5,.5), PW(.5,-1,.5,4), PW(0,0,.5,1) };
static const Vtx strip[] = { PW(-1,-1,.5,1), PW(-1,1,.5,2), PW(-.5,-1,.5,4), PW(-.5,1,.5,1), PW(0,-1,.5,2), PW(0,1,.5,8), PW(.5,-1,.5,1), PW(.5,1,.5,4), PW(1,-1,.5,2), PW(1,1,.5,1) };
static const Vtx inst2[] = { PW(-1,1,.5,1), PW(-.5,1,.5,4), PW(-1,-1,.5,2), PW(-1,-1,.5,2), PW(-.5,1,.5,4), PW(-.5,-1,.5,1) };
// z < 0: cut by the near plane; w < 0: behind the eye
static const Vtx nearp[] = { {{ -1, -1, .5, 1 }}, {{ 1, -1, .5, 1 }}, {{ 0, 2, -.5, 2 }}, {{ -1, 1, -.25, 1 }}, {{ -.5, 0, .75, 1 }}, {{ -1, -.5, .5, 1 }}, {{ 1, 1, -.25, 1 }}, {{ 1, -.5, .5, 1 }}, {{ .5, 0, .75, 1 }} };
static const Vtx eye[] = { {{ -1, -1, .5, 1 }}, {{ 1, -1, .5, 1 }}, {{ 0, .5, -1, -1 }} };
static const Vtx lines[] = { P2(-.984375,.921875), P2(.921875,.921875), PW(-.984375,.734375,.5,1), PW(.890625,.734375,.5,4), P2(.890625,-.578125), P2(-.984375,-.578125), P2(.953125,.921875), P2(.953125,-.921875) };
static const Vtx pts[] = { P2(-.5,.5), PW(.5,.5,.5,4), P2(0,-.5) };
static const uint16_t i16[] = { 8, 6, 7, 1, 2, 0, 5, 3, 4 }, cut16[] = { 0, 1, 2, 3, 0xffff, 5, 4, 7, 6, 9, 0xffff, 3, 5, 4 }, stripix[] = { 9, 8, 7, 6, 5, 4, 3, 2, 1, 0 };
static const uint32_t i32[] = { 0, 1, 2, 4, 5, 3, 7, 8, 6 }, base32[] = { 0, 1, 2, 5, 3, 4 }, cut32[] = { 1, 0, 3, 2, 0xffffffffu, 4, 5, 6, 7, 8, 9 }, meshix[] = { 2, 0, 1, 3, 4, 5, 7, 8, 6 };
int main(int ac, char **av) { @autoreleasepool { setvbuf(stdout, 0, _IONBF, 0); d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue];
    BOOL old = ((BOOL (*)(id, SEL))objc_msgSend)(d, sel_registerName("areBarycentricCoordsSupported")); if (!d.supportsShaderBarycentricCoordinates || !old) { printf("FAIL the device answers %d %d\n", d.supportsShaderBarycentricCoordinates, old); bad++; cnt++; }
#define T MTLPrimitiveTypeTriangle
#define TS MTLPrimitiveTypeTriangleStrip
#define A(x) x, sizeof x / sizeof *x
#define I(x) x, sizeof x / sizeof *x, sizeof *x
    const Case cs[] = {
        { "list", T, A(list), 0, 0, 0, 0, 1, 1, "", 0 }, { "list-w", T, A(persp), 0, 0, 0, 0, 1, 1, "", 0 }, { "list-nopid", T, persp, 3, 0, 0, 0, 0, 1, 1, "#define NOPID\n", 0 },
        { "strip", TS, A(strip), 0, 0, 0, 0, 1, 1, "", 0 }, { "strip-front", TS, A(strip), 0, 0, 0, 0, 1, 1, "#define FRONT\n", 0 }, { "list-front", T, A(persp), 0, 0, 0, 0, 1, 1, "#define FRONT\n", 0 },
        { "indexed16", T, A(persp), I(i16), 0, 1, 1, "", 0 }, { "indexed32", T, A(persp), I(i32), 0, 1, 1, "", 0 }, { "basevertex", T, A(persp), I(base32), 3, 1, 1, "", 0 }, { "strip-indexed", TS, A(strip), I(stripix), 0, 1, 1, "", 0 },
        { "restart16", TS, A(strip), I(cut16), 0, 1, 1, "", 0 }, { "restart32", TS, A(strip), I(cut32), 0, 1, 1, "", 0 },
        { "instances", T, A(inst2), 0, 0, 0, 0, 4, 1, "", 0 }, { "near", T, A(nearp), 0, 0, 0, 0, 1, 1, "", 0 }, { "near-front", T, A(nearp), 0, 0, 0, 0, 1, 1, "#define FRONT\n", 0 },
        { "msaa4", T, A(persp), 0, 0, 0, 0, 1, 4, "", 0 }, { "msaa4-strip", TS, A(strip), 0, 0, 0, 0, 1, 4, "", 0 }, { "samplerate", T, A(persp), 0, 0, 0, 0, 1, 4, "#define SAMPLE\n", 0 }, { "samplerate-strip", TS, A(strip), 0, 0, 0, 0, 1, 4, "#define SAMPLE\n", 0 },
        { "many", T, A(persp), 0, 0, 0, 0, 1, 1, "#define MANY\n", 0 }, { "many-strip", TS, A(strip), 0, 0, 0, 0, 1, 1, "#define MANY\n", 0 }, { "many-near", T, A(nearp), 0, 0, 0, 0, 1, 1, "#define MANY\n", 0 }, { "many-instances", T, A(inst2), 0, 0, 0, 0, 4, 1, "#define MANY\n", 0 }, { "many-msaa4", T, A(persp), 0, 0, 0, 0, 1, 4, "#define MANY\n", 0 },
        { "discard", T, A(persp), 0, 0, 0, 0, 1, 1, "#define DISCARD\n", 0 }, { "discard-strip-many", TS, A(strip), 0, 0, 0, 0, 1, 1, "#define DISCARD\n#define MANY\n", 0 },
        { "float2", T, A(persp), 0, 0, 0, 0, 1, 1, "#define BT float2\n#define LT float2\n", 0 }, { "float1", T, A(persp), 0, 0, 0, 0, 1, 1, "#define BT float\n", 0 },
        { "mesh", T, A(persp), I(meshix), 0, 1, 1, "", MESH }, { "mesh-many", T, A(persp), I(meshix), 0, 1, 1, "#define MANY\n", MESH }, { "mesh-near", T, A(nearp), I(meshix), 0, 1, 1, "", MESH },
        { "last-list", T, A(persp), 0, 0, 0, 0, 1, 1, "", LAST }, { "last-strip", TS, A(strip), 0, 0, 0, 0, 1, 1, "", LAST }, { "last-strip-many", TS, A(strip), 0, 0, 0, 0, 1, 1, "#define MANY\n", LAST }, { "last-near", T, A(nearp), 0, 0, 0, 0, 1, 1, "", LAST }, { "last-mesh", T, A(persp), I(meshix), 0, 1, 1, "", LAST | MESH },
        { "lines", MTLPrimitiveTypeLine, A(lines), 0, 0, 0, 0, 1, 1, "", 0 }, { "linestrip", MTLPrimitiveTypeLineStrip, A(lines), 0, 0, 0, 0, 1, 1, "", 0 }, { "last-lines", MTLPrimitiveTypeLine, A(lines), 0, 0, 0, 0, 1, 1, "", LAST }, { "points", MTLPrimitiveTypePoint, A(pts), 0, 0, 0, 0, 1, 1, "#define POINTS\n", 0 }, { "last-points", MTLPrimitiveTypePoint, A(pts), 0, 0, 0, 0, 1, 1, "#define POINTS\n", LAST },
        { "wireframe", T, A(list), 0, 0, 0, 0, 1, 1, "", LINES } };
    for (size_t i = 0; i < sizeof cs / sizeof *cs; i++) { BOOL go = ac < 2; for (int a = 1; a < ac; a++) go |= strstr(cs[i].name, av[a]) != 0; if (go) run(cs + i); }
    printf("DONE %d cases, %d bad\n", cnt, bad); return bad != 0; } }

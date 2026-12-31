// Arguments whose binding index or presence a function constant decides: the reflection names the same index the shader reads, an
// absent argument is not listed, and the picture or buffer has the value of the resource bound there. Each case runs with
// `on` true and false. fcargs [case]
#import <Metal/Metal.h>
#include <stdio.h>
#include <math.h>
static int checks, failed;
static void check(NSString *n, BOOL ok, NSString *d) { printf("%s %s%s%s\n", ok ? "PASS" : "FAIL", n.UTF8String, ok ? "" : " ", ok ? "" : d.UTF8String); checks++; failed += !ok; }
static id<MTLDevice> dev; static id<MTLCommandQueue> q; static const char *only;
static NSString *const head = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "constant bool on [[function_constant(0)]];\nconstant int gap [[function_constant(1)]];\nconstant bool never [[function_constant(2)]];\n"
    "constant bool off = !on;\nconstant bool has_never = is_function_constant_defined(never) && never;\n"
    "constant int first = on ? 1 : 0;\nconstant int second = first + gap;\nconstant int third = second + (on ? gap : 2);\n"
    "struct V { float4 p [[position]]; };\n"
    "vertex V tri(uint i [[vertex_id]]) { return {float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1)}; }\n";
static MTLFunctionConstantValues *constants(BOOL on) {
    MTLFunctionConstantValues *v = [MTLFunctionConstantValues new]; int step = 3; bool b = on;
    [v setConstantValue:&b type:MTLDataTypeBool atIndex:0]; [v setConstantValue:&step type:MTLDataTypeInt atIndex:1]; return v; }
static id<MTLFunction> fn(id<MTLLibrary> l, NSString *n, BOOL on, NSString *what) {
    NSError *e = nil; id<MTLFunction> f = [l newFunctionWithName:n constantValues:constants(on) error:&e];
    if (!f) check([what stringByAppendingFormat:@": function %@", n], NO, e.localizedDescription); return f; }
static id<MTLLibrary> library(NSString *src, NSString *what) {
    NSError *e = nil; id<MTLLibrary> l = [dev newLibraryWithSource:[head stringByAppendingString:src] options:nil error:&e];
    if (!l) printf("SKIP %s: does not compile: %.600s\n", what.UTF8String, e.localizedDescription.UTF8String); return l; }
// "name:index name:index" of what the reflection lists, sorted
static NSString *listed(NSArray<id<MTLBinding>> *bs) {
    NSMutableArray *a = [NSMutableArray new];
    for (id<MTLBinding> b in bs) if (![b.name hasPrefix:@"vertexBuffer."]) [a addObject:[NSString stringWithFormat:@"%@:%lu", b.name, (unsigned long)b.index]];
    [a sortUsingSelector:@selector(compare:)]; return [a componentsJoinedByString:@" "]; }
static id<MTLTexture> texture(float v) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:1 height:1 mipmapped:NO]; d.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> t = [dev newTextureWithDescriptor:d]; float p[4] = {v, v, v, 1}; [t replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:p bytesPerRow:16]; return t; }
static id<MTLBuffer> buffer(float v) { return [dev newBufferWithBytes:&v length:4 options:0]; }
typedef void (^Bind)(id<MTLRenderCommandEncoder>); typedef void (^Setup)(MTLRenderPipelineDescriptor *);
// draws one triangle over 4x4 targets; want[i] is the red of target i (NAN: not checked)
static void draw(NSString *what, id<MTLLibrary> l, NSString *vs, NSString *fs, BOOL on, NSString *names, NSString *vnames, int targets, const float *want, Setup setup, Bind bind) {
    what = [what stringByAppendingFormat:@" %s", on ? "on" : "off"];
    id<MTLFunction> vf = fn(l, vs, on, what), ff = fn(l, fs, on, what); if (!vf || !ff) return;
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = vf; d.fragmentFunction = ff; NSError *e = nil;
    for (int i = 0; i < targets; i++) d.colorAttachments[i].pixelFormat = MTLPixelFormatRGBA32Float;
    if (setup) setup(d);
    MTLRenderPipelineReflection *r = nil; id<MTLRenderPipelineState> ps = [dev newRenderPipelineStateWithDescriptor:d options:MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo reflection:&r error:&e];
    if (!ps) { check([what stringByAppendingString:@": pipeline"], NO, e.localizedDescription); return; }
    if (names) check([what stringByAppendingString:@": fragment bindings"], [listed(r.fragmentBindings) isEqual:names], [NSString stringWithFormat:@"\"%@\", want \"%@\"", listed(r.fragmentBindings), names]);
    if (vnames) check([what stringByAppendingString:@": vertex bindings"], [listed(r.vertexBindings) isEqual:vnames], [NSString stringWithFormat:@"\"%@\", want \"%@\"", listed(r.vertexBindings), vnames]);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new]; id<MTLTexture> t[8]; id<MTLBuffer> out = [dev newBufferWithLength:8 * 256 * 4 options:0];
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:4 height:4 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
    for (int i = 0; i < targets; i++) { t[i] = [dev newTextureWithDescriptor:td]; p.colorAttachments[i].texture = t[i]; p.colorAttachments[i].loadAction = MTLLoadActionClear; p.colorAttachments[i].storeAction = MTLStoreActionStore; p.colorAttachments[i].clearColor = MTLClearColorMake(-1, 0, 0, 0); }
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> en = [cb renderCommandEncoderWithDescriptor:p]; [en setRenderPipelineState:ps]; if (bind) bind(en);
    [en drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [en endEncoding];
    id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; for (int i = 0; i < targets; i++) [b copyFromTexture:t[i] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(1, 1, 0) sourceSize:MTLSizeMake(1, 1, 1) toBuffer:out destinationOffset:i * 256 destinationBytesPerRow:256 destinationBytesPerImage:256];
    [b endEncoding]; [cb commit]; [cb waitUntilCompleted];
    for (int i = 0; i < targets; i++) { float v = *(float *)((char *)out.contents + i * 256); if (!isnan(want[i])) check([what stringByAppendingFormat:@": target %d", i], fabsf(v - want[i]) < 1e-4, [NSString stringWithFormat:@"%g, want %g", v, want[i]]); }
}
#define CASE(n) if (!only || !strcmp(only, n))
int main(int argc, char **argv) { @autoreleasepool {
    setvbuf(stdout, NULL, _IONBF, 0); only = argc > 1 ? argv[1] : NULL; dev = MTLCreateSystemDefaultDevice(); q = [dev newCommandQueue];
    // on: first 1, second 4, third 7. off: first 0, second 3, third 5
    for (int on = 1; on >= 0; on--) {
        const int f = on ? 1 : 0, s = f + 3, t = s + (on ? 3 : 2);
        CASE("texture") { id<MTLLibrary> l = library(@"fragment float4 fs(texture2d<float> a [[texture(first)]], texture2d<float> b [[texture(second), function_constant(on)]],"
            " texture2d<float> x [[texture(second), function_constant(off)]], texture2d<float> z [[texture(9), function_constant(has_never)]], texture2d<float> c [[texture(third)]]) {"
            " float v = a.read(uint2(0)).x + 100 * c.read(uint2(0)).x; if (on) v += 10 * b.read(uint2(0)).x; else v -= 10 * x.read(uint2(0)).x; if (has_never) v = z.read(uint2(0)).x; return v; }", @"texture");
            if (l) { const float want[] = {(float)(f + 1 + (on ? 10 : -10) * (s + 1) + 100 * (t + 1))};
                draw(@"texture", l, @"tri", @"fs", on, [NSString stringWithFormat:on ? @"a:%1$d b:%2$d c:%3$d" : @"a:%1$d c:%3$d x:%2$d", f, s, t], @"", 1, want, nil, ^(id<MTLRenderCommandEncoder> e) { for (int i = 0; i < 10; i++) [e setFragmentTexture:texture(i + 1) atIndex:i]; }); } }
        CASE("buffer") { id<MTLLibrary> l = library(@"fragment float4 fs(constant float &a [[buffer(first)]], device const float *b [[buffer(second), function_constant(on)]],"
            " constant float2 &x [[buffer(second), function_constant(off)]], constant float &c [[buffer(third)]]) { return a + 100 * c + (on ? 10 * b[0] : -10 * x.x); }", @"buffer");
            if (l) { const float want[] = {(float)(f + 1 + (on ? 10 : -10) * (s + 1) + 100 * (t + 1))};
                draw(@"buffer", l, @"tri", @"fs", on, [NSString stringWithFormat:on ? @"a:%1$d b:%2$d c:%3$d" : @"a:%1$d c:%3$d x:%2$d", f, s, t], @"", 1, want, nil, ^(id<MTLRenderCommandEncoder> e) { for (int i = 0; i < 10; i++) { float v[2] = {i + 1, 0}; [e setFragmentBytes:v length:8 atIndex:i]; } }); } }
        CASE("sampler") { id<MTLLibrary> l = library(@"fragment float4 fs(texture2d<float> a [[texture(0)]], sampler r [[sampler(second)]], sampler n [[sampler(first), function_constant(on)]]) {"
            " float v = a.sample(r, float2(1.25, 0.5)).x; if (on) v += 10 * a.sample(n, float2(1.25, 0.5)).x; return v; }", @"sampler");
            // the sampler at `second` repeats (texel 0 = 1), every other clamps to the edge (texel 1 = 2)
            if (l) { const float want[] = {on ? 21 : 1};
                draw(@"sampler", l, @"tri", @"fs", on, on ? @"a:0 n:1 r:4" : @"a:0 r:3", @"", 1, want, nil, ^(id<MTLRenderCommandEncoder> e) {
                    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:2 height:1 mipmapped:NO]; id<MTLTexture> x = [dev newTextureWithDescriptor:d]; float p[8] = {1, 0, 0, 1, 2, 0, 0, 1};
                    [x replaceRegion:MTLRegionMake2D(0, 0, 2, 1) mipmapLevel:0 withBytes:p bytesPerRow:32]; [e setFragmentTexture:x atIndex:0];
                    for (int i = 0; i < 8; i++) { MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.sAddressMode = i == s ? MTLSamplerAddressModeRepeat : MTLSamplerAddressModeClampToEdge; [e setFragmentSamplerState:[dev newSamplerStateWithDescriptor:sd] atIndex:i]; } }); } }
        CASE("color") { id<MTLLibrary> l = library(@"struct O { float4 a [[color(first)]]; float4 b [[color(second), function_constant(on)]]; float4 c [[color(2)]]; };\n"
            "fragment O fs() { O o; o.a = 5; if (on) o.b = 6; o.c = 7; return o; }", @"color");
            if (l) { float want[5] = {-1, -1, 7, -1, -1}; want[f] = 5; if (on) want[s] = 6;
                draw(@"color", l, @"tri", @"fs", on, @"", @"", 5, want, ^(MTLRenderPipelineDescriptor *d) { for (int i = 0; i < 5; i++) if (i != f && i != 2 && !(on && i == s)) d.colorAttachments[i].writeMask = 0; }, nil); } }
        CASE("index") { id<MTLLibrary> l = library(@"constant int other = 1 - first;\nstruct O { float4 a [[color(0), index(first)]]; float4 b [[color(0), index(other)]]; };\n"
            "fragment O fs() { O o; o.a = 0.25; o.b = 0.5; return o; }", @"index");
            // source 0 * (1 - source 1)
            if (l) { const float want[] = {on ? 0.375 : 0.125}; draw(@"index", l, @"tri", @"fs", on, @"", @"", 1, want, ^(MTLRenderPipelineDescriptor *d) { d.colorAttachments[0].blendingEnabled = YES;
                d.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOneMinusSource1Color; d.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorZero; }, nil); } }
        CASE("fetch") { id<MTLLibrary> l = library(@"fragment float4 fs(float4 was [[color(0), function_constant(on)]]) { return on ? was + 9 : float4(4); }", @"fetch");
            if (l) { const float want[] = {on ? 8 : 4}; draw(@"fetch", l, @"tri", @"fs", on, @"", @"", 1, want, nil, nil); } }
        CASE("raster_order") { id<MTLLibrary> l = library(@"fragment float4 fs(float4 was [[color(0), raster_order_group(first)]], device float *n [[buffer(second), raster_order_group(first)]]) { n[0] = 3; return was + 9; }", @"raster_order");
            if (l) { const float want[] = {8}; draw(@"raster_order", l, @"tri", @"fs", on, [NSString stringWithFormat:@"n:%d", s], @"", 1, want, nil, ^(id<MTLRenderCommandEncoder> e) { [e setFragmentBuffer:buffer(0) offset:0 atIndex:s]; }); } }
        CASE("varying") { id<MTLLibrary> l = library(@"struct W { float4 p [[position]]; float a; float b [[user(bee), function_constant(on)]]; float c [[user(sea), function_constant(off)]]; float d; };\n"
            "vertex W vs(uint i [[vertex_id]]) { W o; o.p = float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); o.a = 1; if (on) o.b = 2; if (off) o.c = 3; o.d = 4; return o; }\n"
            "struct F { float d; float a; float b [[user(bee), function_constant(on)]]; float c [[user(sea), function_constant(off)]]; };\n"
            "fragment float4 fs(F i [[stage_in]]) { return i.a + 10 * i.d + 100 * (on ? i.b : i.c); }", @"varying");
            if (l) { const float want[] = {on ? 241 : 341}; draw(@"varying", l, @"vs", @"fs", on, @"", @"", 1, want, nil, nil); } }
        CASE("attribute") { id<MTLLibrary> l = library(@"struct A { float a [[attribute(1), function_constant(on)]]; float x [[attribute(0), function_constant(off)]]; float b [[attribute(4), function_constant(on)]]; float c [[attribute(7)]]; };\n"
            "struct W { float4 p [[position]]; float v; };\nvertex W vs(A in [[stage_in]], uint i [[vertex_id]], constant float &k [[buffer(second)]]) { W o; o.p = float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); o.v = (on ? in.a : in.x) + 10 * in.c + (on ? 100 * in.b : 0) + 1000 * k; return o; }\n"
            "fragment float4 fs(W i [[stage_in]]) { return i.v; }", @"attribute");
            if (l) { const float want[] = {(float)(f + 1 + 80 + (on ? 100 * (s + 1) : 0) + 1000 * (s + 1))}; id<MTLFunction> vf = fn(l, @"vs", on, @"attribute");
                NSMutableArray *at = [NSMutableArray new]; for (MTLVertexAttribute *a in vf.vertexAttributes) if (a.active) [at addObject:[NSString stringWithFormat:@"%@:%lu", a.name, (unsigned long)a.attributeIndex]];
                [at sortUsingSelector:@selector(compare:)]; NSString *have = [at componentsJoinedByString:@" "], *wantA = on ? @"a:1 b:4 c:7" : @"c:7 x:0";
                check([NSString stringWithFormat:@"attribute %s: vertexAttributes", on ? "on" : "off"], [have isEqual:wantA], [NSString stringWithFormat:@"\"%@\", want \"%@\"", have, wantA]);
                draw(@"attribute", l, @"vs", @"fs", on, @"", [NSString stringWithFormat:@"k:%d", s], 1, want, ^(MTLRenderPipelineDescriptor *d) { MTLVertexDescriptor *vd = [MTLVertexDescriptor new];
                    for (int i = 0; i < 8; i++) { vd.attributes[i].format = MTLVertexFormatFloat; vd.attributes[i].offset = i * 4; vd.attributes[i].bufferIndex = 20; } vd.layouts[20].stride = 32; d.vertexDescriptor = vd; },
                    ^(id<MTLRenderCommandEncoder> e) { float v[24]; for (int i = 0; i < 24; i++) v[i] = i % 8 + 1; [e setVertexBytes:v length:sizeof v atIndex:20]; for (int i = 0; i < 8; i++) { float k = i + 1; [e setVertexBytes:&k length:4 atIndex:i]; } }); } }
        CASE("argument_buffer") { id<MTLLibrary> l = library(@"struct R { device const float *a [[id(first)]]; texture2d<float> t [[id(second)]]; device const float *b [[id(third)]]; };\n"
            "fragment float4 fs(constant R &r [[buffer(second)]]) { return r.a[0] + 10 * r.t.read(uint2(0)).x + 100 * r.b[0]; }", @"argument_buffer");
            if (l) { id<MTLFunction> ff = fn(l, @"fs", on, @"argument_buffer"); id<MTLArgumentEncoder> ae = [ff newArgumentEncoderWithBufferIndex:s]; id<MTLBuffer> ab = [dev newBufferWithLength:MAX(ae.encodedLength, 64) options:0], a = buffer(2), b = buffer(3); id<MTLTexture> x = texture(4);
                [ae setArgumentBuffer:ab offset:0]; [ae setBuffer:a offset:0 atIndex:f]; [ae setTexture:x atIndex:s]; [ae setBuffer:b offset:0 atIndex:t]; const float want[] = {342};
                draw(@"argument_buffer", l, @"tri", @"fs", on, [NSString stringWithFormat:@"r:%d", s], @"", 1, want, nil, ^(id<MTLRenderCommandEncoder> e) { [e setFragmentBuffer:ab offset:0 atIndex:s];
                    [e useResource:a usage:MTLResourceUsageRead stages:MTLRenderStageFragment]; [e useResource:b usage:MTLResourceUsageRead stages:MTLRenderStageFragment]; [e useResource:x usage:MTLResourceUsageRead stages:MTLRenderStageFragment]; }); } }
        CASE("kernel") { NSString *what = [NSString stringWithFormat:@"kernel %s", on ? "on" : "off"];
            id<MTLLibrary> l = library(@"[[visible]] float twice(float x) { return 2 * x; }\n[[visible]] float thrice(float x) { return 3 * x; }\n"
            "kernel void k(device float *o [[buffer(first)]], constant float &c [[buffer(second)]], threadgroup float *g [[threadgroup(first)]], threadgroup float2 *h [[threadgroup(second), function_constant(on)]],"
            " texture2d<float, access::write> w [[texture(third), function_constant(on)]], visible_function_table<float(float)> tab [[buffer(third)]], uint i [[thread_index_in_threadgroup]]) {\n"
            " g[i] = c; if (on) h[i] = c + 1; threadgroup_barrier(mem_flags::mem_threadgroup); if (i == 0) { o[0] = g[3]; o[1] = on ? h[3].y : -1; o[2] = tab[1](c); if (on) w.write(float4(c), uint2(0)); } }", what);
            id<MTLFunction> kf = l ? fn(l, @"k", on, what) : nil; if (kf) { NSError *e = nil; MTLComputePipelineReflection *r = nil; MTLComputePipelineDescriptor *d = [MTLComputePipelineDescriptor new]; d.computeFunction = kf;
                MTLLinkedFunctions *lf = [MTLLinkedFunctions new]; lf.functions = @[[l newFunctionWithName:@"twice"], [l newFunctionWithName:@"thrice"]]; d.linkedFunctions = lf;
                id<MTLComputePipelineState> ps = [dev newComputePipelineStateWithDescriptor:d options:MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo reflection:&r error:&e];
                if (!ps) check([what stringByAppendingString:@": pipeline"], NO, e.localizedDescription); else {
                    NSString *names = on ? @"c:4 g:1 h:4 o:1 tab:7 w:7" : @"c:3 g:0 o:0 tab:5";
                    check([what stringByAppendingString:@": bindings"], [listed(r.bindings) isEqual:names], [NSString stringWithFormat:@"\"%@\", want \"%@\"", listed(r.bindings), names]);
                    MTLVisibleFunctionTableDescriptor *td = [MTLVisibleFunctionTableDescriptor new]; td.functionCount = 2; id<MTLVisibleFunctionTable> tab = [ps newVisibleFunctionTableWithDescriptor:td];
                    for (int i = 0; i < 2; i++) [tab setFunction:[ps functionHandleWithFunction:lf.functions[i]] atIndex:i];
                    MTLTextureDescriptor *wd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:1 height:1 mipmapped:NO]; wd.usage = MTLTextureUsageShaderWrite; id<MTLTexture> w = [dev newTextureWithDescriptor:wd];
                    id<MTLBuffer> o = [dev newBufferWithLength:16 options:0]; id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> en = [cb computeCommandEncoder]; [en setComputePipelineState:ps]; float c = 5;
                    [en setBuffer:o offset:0 atIndex:f]; [en setBytes:&c length:4 atIndex:s]; [en setVisibleFunctionTable:tab atBufferIndex:t]; [en setThreadgroupMemoryLength:32 atIndex:f]; if (on) { [en setThreadgroupMemoryLength:64 atIndex:s]; [en setTexture:w atIndex:t]; }
                    [en dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(4, 1, 1)]; [en endEncoding]; [cb commit]; [cb waitUntilCompleted]; const float *v = o.contents; float px[4] = {0}; [w getBytes:px bytesPerRow:16 fromRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0];
                    check([what stringByAppendingString:@": values"], v[0] == 5 && v[1] == (on ? 6 : -1) && v[2] == 15 && px[0] == (on ? 5 : 0), [NSString stringWithFormat:@"%g %g %g %g", v[0], v[1], v[2], px[0]]); } } }
    }
    printf("DONE %d checks, %d failed\n", checks, failed); return failed != 0;
} }

// heaplate [seed] [rounds]: textures that take their slot in the gpuResourceID heap only when a shader reads them through the table.
// Random order of: pipelines that read a bound texture directly, through a dynamic index, through an argument buffer or by picking between both;
// textures replaced between draws or not at all (bound while a direct pipeline was set, read later through the table), in the vertex, fragment and compute stage.
// Textures: private ones holding only a fast clear, private ones written by the GPU, IOSurface ones, cube faces. The CPU knows each pixel.
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#include <stdatomic.h>
enum { W = 32, CELL = 8, SIDE = 128, CELLS = (SIDE / CELL) * (SIDE / CELL), POOL = 48, SLOTS = 8, MAXD = 300 };
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct V { float4 p [[position]]; float4 c [[flat]]; };\n"
"struct K { uint k; uint pick; uint2 at; };\n"
"struct A { texture2d<float> t[4]; };\n"
"static float4 corner(uint i, constant K &k) { float2 c = float2(k.at) * 8.0 + float2(i & 1 ? 8.0 : 0.0, i & 2 ? 8.0 : 0.0); return float4(c / 64.0 - 1.0, 0, 1) * float4(1, -1, 1, 1); }\n"
"vertex V vs(uint i [[vertex_id]], constant K &k [[buffer(0)]]) { return { corner(i, k), float4(0) }; }\n"
"vertex V vsDir(uint i [[vertex_id]], constant K &k [[buffer(0)]], texture2d<float> t [[texture(3)]]) { return { corner(i, k), t.read(uint2(3, 5)) }; }\n"
"vertex V vsArr(uint i [[vertex_id]], constant K &k [[buffer(0)]], array<texture2d<float>, 8> t [[texture(0)]]) { return { corner(i, k), t[k.k].read(uint2(3, 5)) }; }\n"
"fragment float4 fsV(V v [[stage_in]]) { return v.c; }\n"
"fragment float4 fsDir(V v [[stage_in]], texture2d<float> t [[texture(2)]]) { return t.read(uint2(v.p.xy) & 31u); }\n"
"fragment float4 fsArr(V v [[stage_in]], constant K &k [[buffer(0)]], array<texture2d<float>, 8> t [[texture(0)]]) { return t[k.k].read(uint2(v.p.xy) & 31u); }\n"
"fragment float4 fsArg(V v [[stage_in]], constant K &k [[buffer(0)]], constant A &a [[buffer(1)]]) { return a.t[k.k & 3].read(uint2(v.p.xy) & 31u); }\n"
"fragment float4 fsPick(V v [[stage_in]], constant K &k [[buffer(0)]], constant A &a [[buffer(1)]], array<texture2d<float>, 8> t [[texture(0)]]) {\n"
"  return k.pick ? a.t[k.k & 3].read(uint2(v.p.xy) & 31u) : t[k.k].read(uint2(v.p.xy) & 31u); }\n"
"fragment float4 fsMix(V v [[stage_in]], constant K &k [[buffer(0)]], constant A &a [[buffer(1)]], texture2d<float> d [[texture(6)]]) {\n"
"  return (k.pick ? a.t[k.k & 3].read(uint2(v.p.xy) & 31u) : d.read(uint2(v.p.xy) & 31u)); }\n"
"kernel void csArr(constant K &k [[buffer(0)]], device uint *o [[buffer(2)]], array<texture2d<float>, 8> t [[texture(0)]], uint2 p [[thread_position_in_grid]]) {\n"
"  o[p.y * 32 + p.x] = pack_float_to_unorm4x8(t[k.k].read(p)); }\n"
"kernel void csDir(constant K &k [[buffer(0)]], device uint *o [[buffer(2)]], texture2d<float> t [[texture(4)]], uint2 p [[thread_position_in_grid]]) {\n"
"  o[p.y * 32 + p.x] = pack_float_to_unorm4x8(t.read(p)); }\n"
"kernel void csPick(constant K &k [[buffer(0)]], constant A &a [[buffer(1)]], device uint *o [[buffer(2)]], array<texture2d<float>, 8> t [[texture(0)]], uint2 p [[thread_position_in_grid]]) {\n"
"  o[p.y * 32 + p.x] = pack_float_to_unorm4x8(k.pick ? a.t[k.k & 3].read(p) : t[k.k].read(p)); }\n";
typedef struct { uint32_t k, pick, x, y; } Kc;
static id<MTLDevice> d; static id<MTLCommandQueue> q; static atomic_int bad; static uint64_t rs;
static uint32_t rnd(uint32_t n) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return (uint32_t)(rs >> 24) % n; }
@interface T : NSObject { @public id<MTLTexture> t; uint32_t px[W * W]; int kind; } @end
@implementation T
- (instancetype)init:(id<MTLCommandBuffer>)cb { kind = rnd(4); const uint32_t c = rnd(1 << 30) * 4u | rnd(4);
    MTLTextureDescriptor *m = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:W height:W mipmapped:NO];
    m.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget; m.storageMode = MTLStorageModePrivate; id<MTLTexture> base = nil; uint32_t slice = 0;
    if (kind == 1) { IOSurfaceRef s = IOSurfaceCreate((CFDictionaryRef)@{(id)kIOSurfaceWidth:@(W), (id)kIOSurfaceHeight:@(W), (id)kIOSurfaceBytesPerElement:@4, (id)kIOSurfacePixelFormat:@((uint32_t)'RGBA')});
        m.storageMode = MTLStorageModeManaged; base = t = [d newTextureWithDescriptor:m iosurface:s plane:0]; CFRelease(s); }
    else if (kind == 2) { m.textureType = MTLTextureTypeCube; m.usage |= MTLTextureUsagePixelFormatView; base = [d newTextureWithDescriptor:m]; slice = rnd(6);
        t = [base newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm textureType:MTLTextureType2D levels:NSMakeRange(0, 1) slices:NSMakeRange(slice, 1)]; }
    else base = t = [d newTextureWithDescriptor:m];
    if (kind == 3 || kind == 1) { id<MTLBuffer> b = [d newBufferWithLength:sizeof px options:0]; for (int i = 0; i < W * W; i++) px[i] = c ^ (uint32_t)i * 2654435761u; memcpy(b.contents, px, sizeof px);
        id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:W * 4 sourceBytesPerImage:0 sourceSize:MTLSizeMake(W, W, 1) toTexture:base destinationSlice:slice destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [e endEncoding]; }
    else { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = base; p.colorAttachments[0].slice = slice; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake((c & 255) / 255.0, (c >> 8 & 255) / 255.0, (c >> 16 & 255) / 255.0, (c >> 24) / 255.0); [[cb renderCommandEncoderWithDescriptor:p] endEncoding]; for (int i = 0; i < W * W; i++) px[i] = c; }
    return self; }
@end
static id<MTLRenderPipelineState> rp(id<MTLLibrary> l, NSString *v, NSString *f) { MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:v]; p.fragmentFunction = [l newFunctionWithName:f];
    p.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; NSError *e = nil; id<MTLRenderPipelineState> s = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!s) { printf("FAIL pipeline %s: %s\n", f.UTF8String, e.localizedDescription.UTF8String); bad++; } return s; }
int main(int c, char **v) { setlinebuf(stdout); @autoreleasepool {
    const uint64_t seed = c > 1 ? strtoull(v[1], 0, 10) : 1; const int rounds = c > 2 ? atoi(v[2]) : 6; rs = seed * 0x9E3779B97F4A7C15ull | 1; for (int i = 0; i < 9; i++) rnd(2);
    d = MTLCreateSystemDefaultDevice(); q = [d newCommandQueue]; NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e]; if (!l) { printf("FAIL library %s\n", e.localizedDescription.UTF8String); return 1; }
    enum { DIR, ARR, ARG, PICK, MIX, VDIR, VARR, NR }; id<MTLRenderPipelineState> R[NR] = { rp(l, @"vs", @"fsDir"), rp(l, @"vs", @"fsArr"), rp(l, @"vs", @"fsArg"), rp(l, @"vs", @"fsPick"), rp(l, @"vs", @"fsMix"), rp(l, @"vsDir", @"fsV"), rp(l, @"vsArr", @"fsV") };
    id<MTLComputePipelineState> C[3]; NSString *cn[3] = { @"csArr", @"csDir", @"csPick" }; for (int i = 0; i < 3; i++) { C[i] = [d newComputePipelineStateWithFunction:[l newFunctionWithName:cn[i]] error:&e]; if (!C[i]) { printf("FAIL %s: %s\n", cn[i].UTF8String, e.localizedDescription.UTF8String); return 1; } }
    if (bad) return 1;
    NSMutableArray<T *> *pool = [NSMutableArray new]; { id<MTLCommandBuffer> cb = [q commandBuffer]; for (int i = 0; i < POOL; i++) [pool addObject:[[T alloc] init:cb]]; [cb commit]; [cb waitUntilCompleted]; }
    MTLTextureDescriptor *m = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:SIDE height:SIDE mipmapped:NO]; m.usage = MTLTextureUsageRenderTarget; m.storageMode = MTLStorageModePrivate;
    dispatch_semaphore_t sem = dispatch_semaphore_create(3); dispatch_group_t all = dispatch_group_create(); static atomic_long checked; static atomic_int seen[NR + 3];
    for (int r = 0; r < rounds * 8; r++) @autoreleasepool { dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
        id<MTLCommandBuffer> cb = [q commandBuffer]; const int comp = r % 4 == 3; NSMutableArray *keep = [NSMutableArray new];
        for (int j = rnd(3); j > 0; j--) pool[rnd(POOL)] = [[T alloc] init:cb];     // new textures, first used in this command buffer
        T *at[SLOTS], *arg[4]; id<MTLBuffer> tab = [d newBufferWithLength:64 options:0], out = [d newBufferWithLength:comp ? MAXD * W * W * 4 : SIDE * SIDE * 4 options:0]; [keep addObject:tab];
        for (int j = 0; j < 4; j++) { arg[j] = pool[rnd(POOL)]; ((MTLResourceID *)tab.contents)[j] = arg[j]->t.gpuResourceID; [keep addObject:arg[j]]; }
        uint32_t *want = malloc(out.length); int n = 0; id<MTLTexture> rt = comp ? nil : [d newTextureWithDescriptor:m]; const int passes = 1 + rnd(3); int *who = calloc(MAXD, sizeof *who);
        if (!comp) for (int i = 0; i < SIDE * SIDE; i++) want[i] = 0xff000000u;
        for (int pass = 0; pass < passes; pass++) {
            id<MTLRenderCommandEncoder> re = nil; id<MTLComputeCommandEncoder> ce = nil; int cur = -1;
            if (comp) { ce = [cb computeCommandEncoder]; [ce setBuffer:tab offset:0 atIndex:1]; }
            else { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = pass ? MTLLoadActionLoad : MTLLoadActionClear; p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1); p.colorAttachments[0].storeAction = MTLStoreActionStore;
                re = [cb renderCommandEncoderWithDescriptor:p]; [re setFragmentBuffer:tab offset:0 atIndex:1]; }
            // half of the encoders start with a direct pipeline, so that the first textures are bound without a slot
            if (rnd(2)) { if (comp) [ce setComputePipelineState:C[1]]; else [re setRenderPipelineState:R[DIR]]; cur = comp ? 1 : DIR; }
            for (int j = 0; j < SLOTS; j++) { at[j] = pool[rnd(POOL)]; [keep addObject:at[j]]; if (comp) [ce setTexture:at[j]->t atIndex:j]; else { [re setFragmentTexture:at[j]->t atIndex:j]; [re setVertexTexture:at[j]->t atIndex:j]; } }
            for (int j = 0; j < 4; j++) { if (comp) [ce useResource:arg[j]->t usage:MTLResourceUsageRead]; else [re useResource:arg[j]->t usage:MTLResourceUsageRead stages:MTLRenderStageFragment]; }
            for (int k = 0, dn = 10 + rnd(comp ? 20 : 70); k < dn && n < (comp ? MAXD : CELLS); k++, n++) {
                if (cur < 0 || rnd(3) == 0) { cur = rnd(comp ? 3 : NR); if (comp) [ce setComputePipelineState:C[cur]]; else [re setRenderPipelineState:R[cur]]; }
                for (int j = rnd(4) == 0 ? 1 + rnd(3) : 0; j > 0; j--) { const int s = rnd(SLOTS); at[s] = pool[rnd(POOL)]; [keep addObject:at[s]]; if (comp) [ce setTexture:at[s]->t atIndex:s]; else { [re setFragmentTexture:at[s]->t atIndex:s]; [re setVertexTexture:at[s]->t atIndex:s]; } }
                Kc kc = { rnd(SLOTS), rnd(2), n % (SIDE / CELL), n / (SIDE / CELL) }; T *x; who[n] = comp ? NR + cur : cur; seen[who[n]]++;
                if (comp) { x = cur == 1 ? at[4] : cur == 2 && kc.pick ? arg[kc.k & 3] : at[kc.k]; [ce setBytes:&kc length:sizeof kc atIndex:0]; [ce setBuffer:out offset:n * W * W * 4 atIndex:2]; [ce dispatchThreads:MTLSizeMake(W, W, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; memcpy(want + n * W * W, x->px, sizeof x->px); }
                else { switch (cur) { case DIR: x = at[2]; break; case ARR: case VARR: x = at[kc.k]; break; case ARG: x = arg[kc.k & 3]; break; case PICK: x = kc.pick ? arg[kc.k & 3] : at[kc.k]; break; case MIX: x = kc.pick ? arg[kc.k & 3] : at[6]; break; default: x = at[3]; }
                    [re setVertexBytes:&kc length:sizeof kc atIndex:0]; [re setFragmentBytes:&kc length:sizeof kc atIndex:0]; [re drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
                    for (int y = 0; y < CELL; y++) for (int u = 0; u < CELL; u++) { const int X = kc.x * CELL + u, Y = kc.y * CELL + y; want[Y * SIDE + X] = cur >= VDIR ? x->px[5 * W + 3] : x->px[(Y & 31) * W + (X & 31)]; } }
            }
            [re endEncoding]; [ce endEncoding];
        }
        if (!comp) { id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromTexture:rt sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(SIDE, SIDE, 1) toBuffer:out destinationOffset:0 destinationBytesPerRow:SIDE * 4 destinationBytesPerImage:0]; [b endEncoding]; }
        const int cells = n; dispatch_group_enter(all);
        [cb addCompletedHandler:^(id<MTLCommandBuffer> z) { if (z.status != MTLCommandBufferStatusCompleted) { bad++; printf("FAIL command buffer: %s\n", z.error.description.UTF8String); }
            const uint32_t *g = out.contents; static const char *nm[] = { "direct", "array", "argument buffer", "pick", "mix", "vertex direct", "vertex array", "compute array", "compute direct", "compute pick" };
            for (int k = 0; k < cells; k++) { int wrong = 0, first = -1; for (int i = 0; i < (comp ? W * W : CELL * CELL); i++) { const int o = comp ? k * W * W + i : (k / (SIDE / CELL) * CELL + i / CELL) * SIDE + k % (SIDE / CELL) * CELL + i % CELL;
                    int far = 0; for (int s = 0; s < 32; s += 8) far |= abs((int)(g[o] >> s & 255) - (int)(want[o] >> s & 255)) > 0; if (far) { wrong++; if (first < 0) first = o; } }
                checked++; if (wrong && bad++ < 12) printf("FAIL seed %llu buffer %d draw %d (%s): %d pixels, first %08x, expected %08x\n", seed, r, k, nm[who[k]], wrong, g[first], want[first]); }
            free(want); free(who); [keep count]; dispatch_semaphore_signal(sem); dispatch_group_leave(all); }];
        [cb commit]; }
    dispatch_group_wait(all, DISPATCH_TIME_FOREVER); printf("%s heaplate seed %llu: %ld draws compared, %d wrong; draws per kind", bad ? "FAIL" : "PASS", seed, (long)checked, (int)bad); for (int i = 0; i < NR + 3; i++) printf(" %d", (int)seen[i]); printf("\nDONE %d bad\n", (int)bad); return bad != 0;
} }

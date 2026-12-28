// surfuse [seed] [rounds] [private|row]: textures on IOSurfaces (row: with a row pitch the GPU cannot use, so that they are copied; or private ones, whose fast clear state Mesa keeps in a buffer of its own) used in every way a command buffer can name them, checked against a CPU copy of
// every pixel. Our Mesa lists the memory of a surface only with the command buffers that use it; run this with NVMTL_LIST_CHECK=1
// too, then a surface whose use was not noted reads zeros. Two threads with a queue of their own, 100 surfaces each, a random few
// for each command buffer, 6 command buffers in flight, surfaces let go of and replaced while the GPU works.
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#include <stdatomic.h>
#include <unistd.h>
enum { N = 100, W = 128, PX = W * W, TABLE = 90 /* surfaces from here on are also used through an argument buffer */ };
static const char *names[] = { "sampled draw", "many draws, one binding", "compute", "compute array", "argument buffer", "texture to texture", "through a buffer", "clear", "clear part", "resolve", "colour fetch", "view of another format", "storage read_write", "both sides one encoder", "buffer fill" };
enum { K = sizeof names / sizeof *names };
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct V { float4 p [[position]]; };\n"
"vertex V vs(uint i [[vertex_id]]) { return { float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1) }; }\n"
"fragment float4 rot(V v [[stage_in]], texture2d<float> t [[texture(0)]]) { return t.read(uint2(v.p.xy)).gbra; }\n"
"fragment float4 one(V v [[stage_in]]) { return float4(1, 0, 1, 1); }\n"
"fragment float4 fetch(V v [[stage_in]], float4 c [[color(0)]]) { return c.gbra; }\n"
"kernel void crot(texture2d<float> a [[texture(0)]], texture2d<float, access::write> b [[texture(1)]], uint2 p [[thread_position_in_grid]]) { b.write(a.read(p).gbra, p); }\n"
"kernel void carr(array<texture2d<float>, 4> a [[texture(0)]], texture2d<float, access::write> b [[texture(4)]], uint2 p [[thread_position_in_grid]]) { b.write(a[(p.x / 8 + p.y / 8) & 3].read(p), p); }\n"
"struct T { texture2d<float> t[8]; };\n"
"kernel void ctab(constant T &a [[buffer(0)]], constant uint &k [[buffer(1)]], texture2d<float, access::write> b [[texture(0)]], uint2 p [[thread_position_in_grid]]) { b.write(a.t[k].read(p).gbra, p); }\n"
"kernel void crw(texture2d<float, access::read_write> a [[texture(0)]], uint2 p [[thread_position_in_grid]]) { a.write(a.read(p).gbra, p); }\n";
static id<MTLDevice> d; static id<MTLCommandQueue> cq; static atomic_int bad; static int priv; static size_t row = W * 4;
static id<MTLRenderPipelineState> pRot, pOne, pFetch; static id<MTLComputePipelineState> cRot, cArr, cTab, cRw;
typedef struct { uint64_t s; } rnd;
static uint32_t r32(rnd *r) { r->s ^= r->s << 13; r->s ^= r->s >> 7; r->s ^= r->s << 17; return (uint32_t)(r->s >> 20); }
static uint32_t rot(uint32_t v) { uint32_t b = v & 255, g = v >> 8 & 255, c = v >> 16 & 255; return (v & 0xff000000u) | g << 16 | b << 8 | c; }   // memory is b g r a; out.rgb = in.gbr
@interface S : NSObject { @public IOSurfaceRef s; id<MTLTexture> t; uint32_t px[PX]; const char *last; } @end
@implementation S
- (instancetype)init:(rnd *)r {
    if (!priv) s = IOSurfaceCreate((CFDictionaryRef)@{(id)kIOSurfaceWidth:@(W), (id)kIOSurfaceHeight:@(W), (id)kIOSurfaceBytesPerElement:@4, (id)kIOSurfaceBytesPerRow:@(row), (id)kIOSurfacePixelFormat:@((uint32_t)'BGRA')});
    uint32_t c = r32(r) | 0x01010101u; for (int i = 0; i < PX; i++) px[i] = c ^ (uint32_t)(i * 2654435761u); last = "CPU";
    if (s) { IOSurfaceLock(s, 0, NULL); for (int y = 0; y < W; y++) memcpy((char *)IOSurfaceGetBaseAddress(s) + y * row, px + y * W, W * 4); IOSurfaceUnlock(s, 0, NULL); }
    MTLTextureDescriptor *m = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:W mipmapped:NO];
    m.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget | MTLTextureUsagePixelFormatView; m.storageMode = MTLStorageModeManaged;
    if (s) { t = [d newTextureWithDescriptor:m iosurface:s plane:0]; return self; }
    m.storageMode = MTLStorageModePrivate; t = [d newTextureWithDescriptor:m]; id<MTLBuffer> b = [d newBufferWithBytes:px length:sizeof px options:0];
    [self copy:b out:0]; return self; }
- (void)copy:(id<MTLBuffer>)b out:(int)out { id<MTLCommandBuffer> cb = [cq commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; const MTLOrigin o = MTLOriginMake(0, 0, 0); const MTLSize z = MTLSizeMake(W, W, 1);
    if (out) [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:o sourceSize:z toBuffer:b destinationOffset:0 destinationBytesPerRow:W * 4 destinationBytesPerImage:0];
    else [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:W * 4 sourceBytesPerImage:0 sourceSize:z toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:o];
    [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; }
- (void)dealloc { t = nil; if (s) CFRelease(s); }
@end
static void run(uint64_t seed, int rounds) {
    rnd r = { seed * 0x9E3779B97F4A7C15ull | 1 }; for (int i = 0; i < 8; i++) r32(&r);
    id<MTLCommandQueue> q = [d newCommandQueue]; NSMutableArray<S *> *a = [NSMutableArray new]; for (int i = 0; i < N; i++) [a addObject:[[S alloc] init:&r]];
    MTLTextureDescriptor *m = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:W mipmapped:NO];
    m.textureType = MTLTextureType2DMultisample; m.sampleCount = 4; m.usage = MTLTextureUsageRenderTarget; m.storageMode = MTLStorageModePrivate; id<MTLTexture> ms = [d newTextureWithDescriptor:m];
    dispatch_semaphore_t sem = dispatch_semaphore_create(6); const MTLSize G = MTLSizeMake(W, W, 1), L = MTLSizeMake(8, 8, 1);
    for (int o = 0; o < rounds; o++) @autoreleasepool {
        id<MTLCommandBuffer> last = nil;
        for (int c = 0; c < 24; c++) @autoreleasepool {
            dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER); id<MTLCommandBuffer> cb = [q commandBuffer]; NSMutableArray *used = [NSMutableArray new];
            const int ops = 1 + r32(&r) % 5;
            for (int k = 0; k < ops; k++) {
                const int op = r32(&r) % K; const int off = op == 4 ? TABLE : 0, span = op == 4 ? N - TABLE : TABLE;   // the others keep their mark
                S *x = a[off + r32(&r) % span], *y = a[r32(&r) % TABLE]; while (y == x) y = a[r32(&r) % TABLE];
                [used addObject:x]; [used addObject:y];
                MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = y->t; p.colorAttachments[0].storeAction = MTLStoreActionStore; p.colorAttachments[0].loadAction = MTLLoadActionDontCare;
                switch (op) {
                case 0: case 11: { id<MTLTexture> v = op ? [x->t newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm] : x->t;
                    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p]; [e setRenderPipelineState:pRot]; [e setFragmentTexture:v atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
                    // the view swaps red and blue on the way in: logical r,g,b = memory 0,1,2
                    for (int i = 0; i < PX; i++) { uint32_t u = x->px[i]; if (op) u = (u & 0xff00ff00u) | (u & 255) << 16 | (u >> 16 & 255); y->px[i] = rot(u); } break; }
                case 1: { p.colorAttachments[0].loadAction = MTLLoadActionLoad; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p]; [e setRenderPipelineState:pRot]; [e setFragmentTexture:x->t atIndex:0];
                    for (int j = 0; j < 6; j++) { int X = r32(&r) % 56, Y = r32(&r) % 56; [e setScissorRect:(MTLScissorRect){ X, Y, 8, 8 }]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                        for (int v = Y; v < Y + 8; v++) for (int u = X; u < X + 8; u++) y->px[v * W + u] = rot(x->px[v * W + u]); }
                    [e endEncoding]; break; }
                case 2: { id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:cRot]; [e setTexture:x->t atIndex:0]; [e setTexture:y->t atIndex:1]; [e dispatchThreads:G threadsPerThreadgroup:L]; [e endEncoding];
                    for (int i = 0; i < PX; i++) y->px[i] = rot(x->px[i]); break; }
                case 3: { S *z[4]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:cArr];
                    for (int j = 0; j < 4; j++) { do z[j] = a[r32(&r) % TABLE]; while (z[j] == y); [used addObject:z[j]]; [e setTexture:z[j]->t atIndex:j]; } [e setTexture:y->t atIndex:4]; [e dispatchThreads:G threadsPerThreadgroup:L]; [e endEncoding];
                    for (int v = 0; v < W; v++) for (int u = 0; u < W; u++) y->px[v * W + u] = z[(u / 8 + v / 8) & 3]->px[v * W + u]; break; }
                case 4: { id<MTLBuffer> tab = [d newBufferWithLength:64 options:0]; for (int j = 0; j < 8; j++) ((MTLResourceID *)tab.contents)[j] = a[TABLE + j]->t.gpuResourceID; uint32_t j = r32(&r) % 8; x = a[TABLE + j]; [used addObject:x]; [used addObject:tab];
                    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:cTab]; [e setBuffer:tab offset:0 atIndex:0]; [e setBytes:&j length:4 atIndex:1]; [e setTexture:y->t atIndex:0]; [e useResource:x->t usage:MTLResourceUsageRead]; [e dispatchThreads:G threadsPerThreadgroup:L]; [e endEncoding];
                    for (int i = 0; i < PX; i++) y->px[i] = rot(x->px[i]); break; }
                case 5: { int X = r32(&r) % 32, Y = r32(&r) % 32, U = r32(&r) % 32, V = r32(&r) % 32; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
                    [e copyFromTexture:x->t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(X, Y, 0) sourceSize:MTLSizeMake(32, 32, 1) toTexture:y->t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(U, V, 0)]; [e endEncoding];
                    for (int v = 0; v < 32; v++) memcpy(&y->px[(V + v) * W + U], &x->px[(Y + v) * W + X], 128); break; }
                case 6: { id<MTLBuffer> b = [d newBufferWithLength:PX * 4 options:MTLResourceStorageModePrivate]; [used addObject:b]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
                    [e copyFromTexture:x->t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:G toBuffer:b destinationOffset:0 destinationBytesPerRow:W * 4 destinationBytesPerImage:0];
                    [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:W * 4 sourceBytesPerImage:0 sourceSize:G toTexture:y->t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [e endEncoding]; memcpy(y->px, x->px, sizeof y->px); break; }
                case 7: { uint32_t v = r32(&r) % 256; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].clearColor = MTLClearColorMake(v / 255.0, 0, 1, 1); [[cb renderCommandEncoderWithDescriptor:p] endEncoding];
                    for (int i = 0; i < PX; i++) y->px[i] = 0xff0000ffu | v << 16; break; }
                case 8: { p.colorAttachments[0].loadAction = MTLLoadActionLoad; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p]; [e setRenderPipelineState:pOne]; [e setScissorRect:(MTLScissorRect){ 8, 16, 24, 8 }]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
                    for (int v = 16; v < 24; v++) for (int u = 8; u < 32; u++) y->px[v * W + u] = 0xffff00ffu; break; }
                case 9: { uint32_t v = r32(&r) % 256; p.colorAttachments[0].texture = ms; p.colorAttachments[0].resolveTexture = y->t; p.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve; p.colorAttachments[0].loadAction = MTLLoadActionClear;
                    p.colorAttachments[0].clearColor = MTLClearColorMake(0, v / 255.0, 0, 1); [[cb renderCommandEncoderWithDescriptor:p] endEncoding]; for (int i = 0; i < PX; i++) y->px[i] = 0xff000000u | v << 8; break; }
                case 10: { p.colorAttachments[0].loadAction = MTLLoadActionLoad; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p]; [e setRenderPipelineState:pFetch]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
                    for (int i = 0; i < PX; i++) y->px[i] = rot(y->px[i]); break; }
                case 12: { id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:cRw]; [e setTexture:y->t atIndex:0]; [e dispatchThreads:G threadsPerThreadgroup:L]; [e endEncoding]; for (int i = 0; i < PX; i++) y->px[i] = rot(y->px[i]); break; }
                case 13: { S *z; do z = a[r32(&r) % TABLE]; while (z == x || z == y); [used addObject:z]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:cRot];   // x -> y -> z, the binding of x stays in the table
                    [e setTexture:x->t atIndex:0]; [e setTexture:y->t atIndex:1]; [e dispatchThreads:G threadsPerThreadgroup:L]; [e setTexture:y->t atIndex:0]; [e setTexture:z->t atIndex:1]; [e dispatchThreads:G threadsPerThreadgroup:L]; [e endEncoding];
                    for (int i = 0; i < PX; i++) { y->px[i] = rot(x->px[i]); z->px[i] = rot(y->px[i]); } z->last = names[op]; break; }
                case 14: { id<MTLBuffer> b = [d newBufferWithLength:PX * 4 options:MTLResourceStorageModePrivate]; [used addObject:b]; uint8_t v = r32(&r); id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e fillBuffer:b range:NSMakeRange(0, PX * 4) value:v];
                    [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:W * 4 sourceBytesPerImage:0 sourceSize:MTLSizeMake(W, 16, 1) toTexture:y->t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 8, 0)]; [e endEncoding]; memset(&y->px[8 * W], v, W * 16 * 4); break; }
                }
                y->last = names[op];
            }
            [cb addCompletedHandler:^(id<MTLCommandBuffer> z) { if (z.status != MTLCommandBufferStatusCompleted) { bad++; printf("FAIL command buffer: %s\n", z.error.description.UTF8String); } dispatch_semaphore_signal(sem); }];
            [cb commit]; last = cb; used = nil;
            for (int j = r32(&r) % 4; j > 0; j--) a[r32(&r) % N] = [[S alloc] init:&r];   // the old one may still be in use by the GPU
        }
        [last waitUntilCompleted];
        for (int i = 0; i < N; i++) { S *x = a[i]; id<MTLBuffer> rb = priv ? [d newBufferWithLength:sizeof x->px options:0] : nil; if (rb) [x copy:rb out:1]; else IOSurfaceLock(x->s, kIOSurfaceLockReadOnly, NULL); const uint32_t *g = rb ? rb.contents : IOSurfaceGetBaseAddress(x->s); const size_t gw = rb ? W : row / 4; int n = 0, at = -1; for (int k = 0; k < PX; k++) if (g[k / W * gw + k % W] != x->px[k]) { if (!n++) at = k; }
            if (n) { if (bad++ < 12) printf("FAIL seed %llu round %d surface %d: %d pixels, first (%d,%d) is %08x, expected %08x, last written by %s\n", seed, o, i, n, at % W, at / W, g[at / W * gw + at % W], x->px[at], x->last); for (int k = 0; k < PX; k++) x->px[k] = g[k / W * gw + k % W]; }
            if (!rb) IOSurfaceUnlock(x->s, kIOSurfaceLockReadOnly, NULL); }
    }
}
int main(int c, char **v) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0); uint64_t seed = c > 1 ? strtoull(v[1], 0, 0) : 1; int rounds = c > 2 ? atoi(v[2]) : 12; priv = c > 3 && !strcmp(v[3], "private"); if (c > 3 && !strcmp(v[3], "row")) row += 4; d = MTLCreateSystemDefaultDevice(); cq = [d newCommandQueue]; NSError *e = nil;
    id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e]; if (!l) { printf("FAIL library %s\n", e.description.UTF8String); return 1; }
    id<MTLRenderPipelineState> __strong *rp[] = { &pRot, &pOne, &pFetch }; NSString *rn[] = { @"rot", @"one", @"fetch" };
    for (int i = 0; i < 3; i++) { MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:@"vs"]; p.fragmentFunction = [l newFunctionWithName:rn[i]]; p.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm; *rp[i] = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!*rp[i]) { printf("FAIL pipeline %s\n", e.description.UTF8String); return 1; } }
    id<MTLComputePipelineState> __strong *cp[] = { &cRot, &cArr, &cTab, &cRw }; NSString *cn[] = { @"crot", @"carr", @"ctab", @"crw" };
    for (int i = 0; i < 4; i++) { *cp[i] = [d newComputePipelineStateWithFunction:[l newFunctionWithName:cn[i]] error:&e]; if (!*cp[i]) { printf("FAIL pipeline %s\n", e.description.UTF8String); return 1; } }
    dispatch_apply(2, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) { run(seed * 2 + i, rounds); });
    printf(bad ? "FAIL surfuse: %d wrong\n" : "PASS surfuse (%d wrong, seed %llu, %d rounds%s)\n", (int)bad, seed, rounds, priv ? ", private" : row > W * 4 ? ", odd row pitch" : ""); return bad != 0;
} }

// offend: a buffer bound with an offset at (or behind) its end, then a good offset: the shader reads that buffer, not the one that was bound before it.
#import <Metal/Metal.h>
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
"kernel void k(device const uint *in [[buffer(3)]], device uint *out [[buffer(1)]], uint i [[thread_position_in_grid]]) { out[i] = in[i]; }\n"
"struct V { float4 p [[position]]; };\nvertex V v(uint i [[vertex_id]]) { return { float4(float2((i << 1) & 2, i & 2) * 2 - 1, 0, 1) }; }\n"
"fragment float4 f(V v [[stage_in]], device const uint *in [[buffer(3)]], device uint *out [[buffer(1)]]) { uint i = uint(v.p.x); out[i] = in[i]; return 0; }\n"
"vertex void w(uint i [[vertex_id]], device const uint *in [[buffer(3)]], device uint *out [[buffer(1)]]) { out[i] = in[i]; }\n";
int main(void) { @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e]; if (!l) { puts(e.description.UTF8String); return 2; }
    id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLComputePipelineState> cp = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"k"] error:&e];
    MTLRenderPipelineDescriptor *rd = [MTLRenderPipelineDescriptor new]; rd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; rd.vertexFunction = [l newFunctionWithName:@"v"]; rd.fragmentFunction = [l newFunctionWithName:@"f"];
    id<MTLRenderPipelineState> fp = [d newRenderPipelineStateWithDescriptor:rd error:&e]; rd.vertexFunction = [l newFunctionWithName:@"w"]; rd.fragmentFunction = nil; rd.rasterizationEnabled = NO; id<MTLRenderPipelineState> vp = [d newRenderPipelineStateWithDescriptor:rd error:&e];
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:16 height:1 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate; id<MTLTexture> t = [d newTextureWithDescriptor:td];
    if (!cp || !fp || !vp) { printf("no pipeline (%d %d %d): %s\n", cp != nil, fp != nil, vp != nil, e.localizedDescription.UTF8String); return 2; }
    int bad = 0, n = 0;
    for (int stage = 0; stage < 3; stage++) for (int first = 0; first < 3; first++) for (int past = 0; past < 2; past++) for (int draw = 0; draw < 2; draw++) for (int good = 0; good < 2; good++) @autoreleasepool {
        uint32_t a[64], b[64]; for (int i = 0; i < 64; i++) { a[i] = 1000 + i; b[i] = 5000 + i; }
        id<MTLBuffer> A = [d newBufferWithBytes:a length:256 options:0], B = [d newBufferWithBytes:b length:256 options:0], out = [d newBufferWithLength:256 options:0], other = [d newBufferWithLength:256 options:0];
        id<MTLCommandBuffer> c = [q commandBuffer]; const NSUInteger off = past ? 512 : 256, ok = good ? 64 : 0;
        if (stage == 0) { id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; [k setComputePipelineState:cp]; [k setBuffer:other offset:0 atIndex:1];
            if (first == 1) [k setBuffer:A offset:0 atIndex:3]; if (first == 2) [k setBytes:a length:128 atIndex:3];
            if (draw && first) [k dispatchThreads:MTLSizeMake(16, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)];
            [k setBuffer:B offset:off atIndex:3]; [k setBufferOffset:ok atIndex:3]; [k setBuffer:out offset:0 atIndex:1]; [k dispatchThreads:MTLSizeMake(16, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)]; [k endEncoding]; }
        else { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new]; p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; id<MTLRenderCommandEncoder> r = [c renderCommandEncoderWithDescriptor:p]; [r setRenderPipelineState:stage == 1 ? fp : vp];
            void (^go)(void) = ^{ if (stage == 1) [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; else [r drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:16]; };
            if (stage == 1) { [r setFragmentBuffer:other offset:0 atIndex:1]; if (first == 1) [r setFragmentBuffer:A offset:0 atIndex:3]; if (first == 2) [r setFragmentBytes:a length:128 atIndex:3]; if (draw && first) go(); [r setFragmentBuffer:B offset:off atIndex:3]; [r setFragmentBufferOffset:ok atIndex:3]; [r setFragmentBuffer:out offset:0 atIndex:1]; }
            else { [r setVertexBuffer:other offset:0 atIndex:1]; if (first == 1) [r setVertexBuffer:A offset:0 atIndex:3]; if (first == 2) [r setVertexBytes:a length:128 atIndex:3]; if (draw && first) go(); [r setVertexBuffer:B offset:off atIndex:3]; [r setVertexBufferOffset:ok atIndex:3]; [r setVertexBuffer:out offset:0 atIndex:1]; }
            go(); [r endEncoding]; }
        [c commit]; [c waitUntilCompleted]; n++; const uint32_t *g = out.contents; int w = 0; for (int i = 0; i < 16; i++) w += g[i] != b[ok / 4 + i];
        if (w || c.error) { bad++; printf("FAIL stage %d before %d past %d draw %d good %lu: %d of 16 wrong, first %u\n", stage, first, past, draw, (unsigned long)ok, w, g[0]); }
    }
    printf("DONE %d cases, %d bad\n", n, bad); return bad != 0; } }

// texture_order.m: a kernel writes a texture that was bound before its pipeline was set, or while another pipeline only read it. Metal does not care about the order of the set calls.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
static NSString *kSrc = @"#include <metal_stdlib>\nusing namespace metal;\n"
"kernel void put(texture2d<float, access::write> t [[texture(0)]], uint2 g [[thread_position_in_grid]]) { t.write(float4(1), g); }\n"
"kernel void get(texture2d<float> t [[texture(0)]], device float4 *o [[buffer(0)]], uint2 g [[thread_position_in_grid]]) { o[g.y * 8 + g.x] = t.read(g); }\n";
enum { W = 8 };
int main(void) { @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:kSrc options:nil error:&e];
    id<MTLComputePipelineState> put = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"put"] error:&e], get = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"get"] error:&e];
    id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLBuffer> out = [d newBufferWithLength:W * W * 16 options:0]; if (!put || !get) { printf("FAIL pipeline\n"); return 1; }
    struct { MTLPixelFormat f; const char *n; int bpp; } F[] = { { MTLPixelFormatRGBA8Unorm_sRGB, "rgba8srgb", 4 }, { MTLPixelFormatBGRA8Unorm_sRGB, "bgra8srgb", 4 }, { MTLPixelFormatA8Unorm, "a8", 1 }, { MTLPixelFormatRGBA8Unorm, "rgba8", 4 }, { MTLPixelFormatBGRA8Unorm, "bgra8", 4 } };
    const char *O[] = { "pipeline,texture", "texture,pipeline", "read pipeline,texture,write pipeline", "texture,read,write,read,write" };
    int n = 0, bad = 0;
    for (int surf = 0; surf < 2; surf++) for (int f = 0; f < 5; f++) for (int o = 0; o < 4; o++) { @autoreleasepool {
        if (surf && F[f].f == MTLPixelFormatA8Unorm) continue;
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:F[f].f width:W height:W mipmapped:NO];
        td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; td.storageMode = MTLStorageModeShared;
        IOSurfaceRef s = surf ? IOSurfaceCreate((__bridge CFDictionaryRef)@{ (id)kIOSurfaceWidth: @(W), (id)kIOSurfaceHeight: @(W), (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @(0x42475241) }) : NULL;
        id<MTLTexture> t = surf ? [d newTextureWithDescriptor:td iosurface:s plane:0] : [d newTextureWithDescriptor:td]; if (!t) { if (s) CFRelease(s); continue; }
        uint8_t px[W * W * 4] = { 0 }; [t replaceRegion:MTLRegionMake2D(0, 0, W, W) mipmapLevel:0 withBytes:px bytesPerRow:W * F[f].bpp];
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setBuffer:out offset:0 atIndex:0];
        const MTLSize one = MTLSizeMake(1, 1, 1), g = MTLSizeMake(W, W, 1);
        if (o == 0) { [c setComputePipelineState:put]; [c setTexture:t atIndex:0]; [c dispatchThreadgroups:one threadsPerThreadgroup:g]; }
        if (o == 1) { [c setTexture:t atIndex:0]; [c setComputePipelineState:put]; [c dispatchThreadgroups:one threadsPerThreadgroup:g]; }
        if (o == 2) { [c setComputePipelineState:get]; [c setTexture:t atIndex:0]; [c dispatchThreadgroups:one threadsPerThreadgroup:g]; [c setComputePipelineState:put]; [c dispatchThreadgroups:one threadsPerThreadgroup:g]; }
        if (o == 3) { [c setTexture:t atIndex:0]; for (int k = 0; k < 2; k++) { [c setComputePipelineState:get]; [c dispatchThreadgroups:one threadsPerThreadgroup:g]; [c setComputePipelineState:put]; [c dispatchThreadgroups:one threadsPerThreadgroup:g]; } }
        [c endEncoding]; [cb commit]; [cb waitUntilCompleted]; memset(px, 0, sizeof px); [t getBytes:px bytesPerRow:W * F[f].bpp fromRegion:MTLRegionMake2D(0, 0, W, W) mipmapLevel:0];
        int wrong = 0; for (int i = 0; i < W * W * F[f].bpp; i++) wrong += px[i] != 255;
        n++; bad += wrong != 0; printf("%s %s%s [%s] wrong bytes %d\n", wrong ? "FAIL" : "PASS", surf ? "IOSurface " : "", F[f].n, O[o], wrong); if (s) CFRelease(s);
    } }
    printf("TOTAL %d cases, %d wrong\n", n, bad); return bad != 0;
} }

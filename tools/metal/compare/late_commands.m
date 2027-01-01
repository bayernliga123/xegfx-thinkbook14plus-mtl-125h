// late_commands.m: executeCommandsInBuffer is encoded before the commands of the indirect command buffer are written (the GPU reads them when it runs, so this is allowed until commit).
// The kernel writes a texture of an argument buffer. Its writes must arrive, also those of a plain dispatch of the same encoder before or after the indirect one.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static const NSUInteger W = 8;
static id<MTLDevice> dev; static id<MTLCommandQueue> q; static id<MTLFunction> fn; static id<MTLComputePipelineState> pso; static int cases, wrong;
static NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\nstruct A { texture2d<float, access::write> t [[id(0)]]; };\n"
    "kernel void paint(constant A &a [[buffer(0)]], constant uint &row [[buffer(1)]], uint2 p [[thread_position_in_grid]]) { a.t.write(float4(1), uint2(p.x, row)); }\n";
static void run(MTLPixelFormat f, const char *name, NSUInteger bytes, BOOL late, BOOL inherit) { @autoreleasepool {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:W height:3 mipmapped:NO]; td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> t = [dev newTextureWithDescriptor:td]; id<MTLBuffer> out = [dev newBufferWithLength:256 * 3 options:MTLResourceStorageModeShared], arg, rows[3];
    id<MTLArgumentEncoder> ae = [fn newArgumentEncoderWithBufferIndex:0]; arg = [dev newBufferWithLength:ae.encodedLength options:MTLResourceStorageModeShared]; [ae setArgumentBuffer:arg offset:0]; [ae setTexture:t atIndex:0];
    for (uint32_t r = 0; r < 3; r++) rows[r] = [dev newBufferWithBytes:&r length:4 options:MTLResourceStorageModeShared];
    MTLIndirectCommandBufferDescriptor *d = [MTLIndirectCommandBufferDescriptor new]; d.commandTypes = MTLIndirectCommandTypeConcurrentDispatchThreads; d.inheritPipelineState = NO; d.inheritBuffers = inherit; if (!inherit) d.maxKernelBufferBindCount = 2;
    id<MTLIndirectCommandBuffer> icb = [dev newIndirectCommandBufferWithDescriptor:d maxCommandCount:1 options:MTLResourceStorageModeShared];
    id<MTLBuffer> row1 = rows[1]; void (^arm)(void) = ^{ id<MTLIndirectComputeCommand> c = [icb indirectComputeCommandAtIndex:0]; [c setComputePipelineState:pso]; if (!inherit) { [c setKernelBuffer:arg offset:0 atIndex:0]; [c setKernelBuffer:row1 offset:0 atIndex:1]; } [c concurrentDispatchThreads:MTLSizeMake(W, 1, 1) threadsPerThreadgroup:MTLSizeMake(W, 1, 1)]; };
    if (!late) arm();
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:pso]; [e setBuffer:arg offset:0 atIndex:0]; [e useResource:t usage:MTLResourceUsageWrite];
    for (int r = 0; r < 3; r++) { [e setBuffer:rows[r] offset:0 atIndex:1]; [e useResource:rows[r] usage:MTLResourceUsageRead]; if (r == 1) [e executeCommandsInBuffer:icb withRange:NSMakeRange(0, 1)]; else [e dispatchThreads:MTLSizeMake(W, 1, 1) threadsPerThreadgroup:MTLSizeMake(W, 1, 1)]; }
    [e endEncoding]; id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, 3, 1) toBuffer:out destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:0]; [b endEncoding];
    if (late) arm(); [cb commit]; [cb waitUntilCompleted]; cases++; int bad[3] = {0};
    for (int r = 0; r < 3; r++) for (NSUInteger i = 0; i < W * bytes; i++) bad[r] += ((uint8_t *)out.contents)[r * 256 + i] != 255;
    const BOOL ok = !cb.error && !bad[0] && !bad[1] && !bad[2]; wrong += !ok;
    printf("%s %s, commands written %s, buffers %s: wrong bytes before %d, indirect %d, after %d%s%s\n", ok ? "PASS" : "FAIL", name, late ? "after encoding" : "first", inherit ? "of the encoder" : "of the command", bad[0], bad[1], bad[2], cb.error ? ", error " : "", cb.error.localizedDescription.UTF8String ?: "");
} }
int main(void) { @autoreleasepool { dev = MTLCreateSystemDefaultDevice(); q = [dev newCommandQueue]; NSError *e = nil; id<MTLLibrary> l = [dev newLibraryWithSource:src options:nil error:&e]; fn = [l newFunctionWithName:@"paint"];
    MTLComputePipelineDescriptor *pd = [MTLComputePipelineDescriptor new]; pd.computeFunction = fn; pd.supportIndirectCommandBuffers = YES; pso = [dev newComputePipelineStateWithDescriptor:pd options:0 reflection:nil error:&e]; if (!pso) { printf("no pipeline: %s\n", e.localizedDescription.UTF8String); return 2; }
    for (int m = 0; m < 4; m++) { run(MTLPixelFormatRGBA8Unorm, "rgba8", 4, m & 1, m >> 1); run(MTLPixelFormatRGBA8Unorm_sRGB, "rgba8 srgb", 4, m & 1, m >> 1); run(MTLPixelFormatBGRA8Unorm_sRGB, "bgra8 srgb", 4, m & 1, m >> 1); run(MTLPixelFormatA8Unorm, "a8", 1, m & 1, m >> 1); }
    printf("TOTAL %d cases, %d wrong\n", cases, wrong); return wrong != 0;
} }

// late_commands.m: executeCommandsInBuffer comes before the commands of the indirect command buffer are written, and another dispatch of the same encoder follows. Both writes into an sRGB texture must arrive.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

static const NSUInteger kW = 8, kH = 8;

static NSString *kSrc = @"#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "kernel void paint(texture2d<float, access::write> t [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {\n"
    "  if (gid.x < t.get_width() && gid.y < t.get_height()) t.write(float4(1, 0, 0, 1), gid);\n"
    "}\n";

static int gCases, gWrong;

static void report(const char *name, int ok, unsigned got, unsigned want) {
    gCases++;
    if (ok) printf("PASS %s\n", name);
    else { gWrong++; printf("FAIL %s got %u want %u\n", name, got, want); }
}

static id<MTLTexture> make_tex(id<MTLDevice> dev) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:kW height:kH mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    d.storageMode = MTLStorageModeShared;
    return [dev newTextureWithDescriptor:d];
}

static void fill_blue(id<MTLTexture> t) {
    uint8_t px[8 * 8 * 4];
    for (NSUInteger i = 0; i < kW * kH; i++) { px[i*4] = 0; px[i*4+1] = 0; px[i*4+2] = 255; px[i*4+3] = 255; }
    [t replaceRegion:MTLRegionMake2D(0, 0, kW, kH) mipmapLevel:0 withBytes:px bytesPerRow:kW * 4];
}

static unsigned red_at0(id<MTLTexture> t) {
    uint8_t px[4] = {0};
    [t getBytes:px bytesPerRow:4 fromRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0];
    return px[0];
}

int main(void) {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev) { printf("FAIL nodevice got 0 want 1\nTOTAL 1 cases, 1 wrong\n"); return 1; }
        NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:kSrc options:nil error:&err];
        id<MTLFunction> fn = [lib newFunctionWithName:@"paint"];
        id<MTLComputePipelineState> pso = fn ? [dev newComputePipelineStateWithFunction:fn error:&err] : nil;
        id<MTLCommandQueue> q = [dev newCommandQueue];
        if (!pso || !q) { printf("FAIL pipeline got 0 want 1\nTOTAL 1 cases, 1 wrong\n"); return 1; }

        MTLIndirectCommandBufferDescriptor *idsc = [MTLIndirectCommandBufferDescriptor new];
        idsc.commandTypes = MTLIndirectCommandTypeConcurrentDispatch;
        idsc.inheritPipelineState = NO;
        idsc.inheritBuffers = NO;
        idsc.maxKernelBufferBindCount = 0;

        // Case icb_late: executeCommandsInBuffer while the command is still empty, then arm it.
        {
            id<MTLTexture> tex = make_tex(dev);
            fill_blue(tex);
            id<MTLIndirectCommandBuffer> icb = [dev newIndirectCommandBufferWithDescriptor:idsc maxCommandCount:1 options:0];
            id<MTLCommandBuffer> cb = [q commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:pso];
            [enc setTexture:tex atIndex:0];
            [enc executeCommandsInBuffer:icb withRange:NSMakeRange(0, 1)];
            [enc endEncoding];
            id<MTLIndirectComputeCommand> cmd = [icb indirectComputeCommandAtIndex:0];
            [cmd setComputePipelineState:pso];
            [cmd concurrentDispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(kW, kH, 1)];
            [cb commit];
            [cb waitUntilCompleted];
            unsigned got = red_at0(tex);
            report("icb_late", got == 255, got, 255);
        }

        // Case icb_then_dispatch: late ICB, then another write dispatch on the same encoder without rebinding.
        {
            id<MTLTexture> tex = make_tex(dev);
            fill_blue(tex);
            id<MTLIndirectCommandBuffer> icb = [dev newIndirectCommandBufferWithDescriptor:idsc maxCommandCount:1 options:0];
            id<MTLCommandBuffer> cb = [q commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:pso];
            [enc setTexture:tex atIndex:0];
            [enc executeCommandsInBuffer:icb withRange:NSMakeRange(0, 1)];
            [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(kW, kH, 1)];
            [enc endEncoding];
            id<MTLIndirectComputeCommand> cmd = [icb indirectComputeCommandAtIndex:0];
            [cmd setComputePipelineState:pso];
            [cmd concurrentDispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(kW, kH, 1)];
            [cb commit];
            [cb waitUntilCompleted];
            unsigned got = red_at0(tex);
            report("icb_then_dispatch", got == 255, got, 255);
        }

        printf("TOTAL %d cases, %d wrong\n", gCases, gWrong);
        return gWrong ? 1 : 0;
    }
}

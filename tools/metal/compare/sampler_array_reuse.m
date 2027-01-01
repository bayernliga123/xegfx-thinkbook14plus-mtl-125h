// sampler_array_reuse.m: a constexpr sampler of one pipeline, then a pipeline whose sampler array the program had filled before
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

static BOOL check(void) {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice();
    NSString *source = @"#include <metal_stdlib>\nusing namespace metal;\n"
        "vertex float4 v(uint i [[vertex_id]]) { return float4(i==1?3.0:-1.0,i==2?3.0:-1.0,0,1); }"
        "fragment float4 park(texture2d<float> t [[texture(0)]], array<sampler,2> s [[sampler(0)]],"
        " constant uint &i [[buffer(0)]]) { constexpr sampler k(coord::normalized,address::clamp_to_edge,filter::nearest);"
        " return t.sample(k,float2(0.25))+t.sample(s[i&1],float2(0.25)); }"
        "fragment float4 readSlot(texture2d<float> t [[texture(0)]], array<sampler,16> s [[sampler(0)]],"
        " constant uint &i [[buffer(0)]]) { return t.sample(s[i],float2(1.25,0.5)); }";
    id<MTLLibrary> lib = [d newLibraryWithSource:source options:nil error:NULL];
    if (!lib) return NO;
    MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new];
    p.vertexFunction = [lib newFunctionWithName:@"v"];
    p.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    p.fragmentFunction = [lib newFunctionWithName:@"park"];
    id<MTLRenderPipelineState> a = [d newRenderPipelineStateWithDescriptor:p error:NULL];
    p.fragmentFunction = [lib newFunctionWithName:@"readSlot"];
    id<MTLRenderPipelineState> b = [d newRenderPipelineStateWithDescriptor:p error:NULL];
    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
    id<MTLSamplerState> edge = [d newSamplerStateWithDescriptor:sd];
    sd.sAddressMode = MTLSamplerAddressModeRepeat;
    id<MTLSamplerState> repeat = [d newSamplerStateWithDescriptor:sd];
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:2 height:1 mipmapped:NO];
    td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td];
    const uint32_t colors[] = {0xff0000ff, 0xff00ff00};
    [tex replaceRegion:MTLRegionMake2D(0,0,2,1) mipmapLevel:0 withBytes:colors bytesPerRow:8];
    td.width = 16;
    td.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> dst = [d newTextureWithDescriptor:td];
    if (!a || !b || !edge || !repeat || !tex || !dst) return NO;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = dst;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> cb = [[d newCommandQueue] commandBuffer];
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:pass];
    [e setFragmentTexture:tex atIndex:0];
    for (unsigned i = 0; i < 16; ++i) [e setFragmentSamplerState:edge atIndex:i];
    // Try every possible app slot for the translator's constexpr sampler.
    for (uint32_t i = 0; i < 16; ++i) {
        [e setScissorRect:(MTLScissorRect){i,0,1,1}];
        [e setFragmentBytes:&i length:sizeof i atIndex:0];
        [e setFragmentSamplerState:repeat atIndex:i];
        [e setRenderPipelineState:a];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e setFragmentSamplerState:edge atIndex:i];
        [e setRenderPipelineState:b];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
    [e endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    uint32_t pixels[16] = {0};
    [dst getBytes:pixels bytesPerRow:sizeof pixels fromRegion:MTLRegionMake2D(0,0,16,1) mipmapLevel:0];
    for (unsigned i = 0; i < 16; ++i) if (pixels[i] != colors[1]) return NO;
    return cb.status == MTLCommandBufferStatusCompleted;
}

int main(void) {
    @autoreleasepool { BOOL ok = check(); puts(ok ? "PASS" : "FAIL"); return !ok; }
}

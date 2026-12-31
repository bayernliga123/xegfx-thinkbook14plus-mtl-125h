#import "check.h"

static id<MTLLibrary> lib;
static NSString *const source = @R"MSL(
#include <metal_stdlib>
using namespace metal;
constexpr sampler s(filter::nearest);
kernel void direct(texture2d<float> t [[texture(0)]], device float4 *o [[buffer(0)]]) {
    o[0]=t.read(uint2(1)); o[1]=t.sample(s,float2(.5),level(0));
    o[2]=t.gather(s,float2(.5),int2(0),component::y);
    o[3]=float4(t.get_width(),t.get_height(),t.get_num_mip_levels(),0);
}
kernel void stencil(texture2d<uint> t [[texture(0)]], device float4 *o [[buffer(0)]]) {
    o[0]=float4(t.read(uint2(1)));
}
kernel void compareDepth(depth2d<float> t [[texture(0)]], device float4 *o [[buffer(0)]]) {
    constexpr sampler cmp(filter::nearest,compare_func::less);
    o[0]=float4(t.sample_compare(cmp,float2(.5),.125),t.sample_compare(cmp,float2(.5),.75),0,0);
    o[1]=t.gather_compare(cmp,float2(.5),.125); o[2]=t.gather_compare(cmp,float2(.5),.75);
}
struct Args { texture2d<float> t [[id(0)]]; };
kernel void indirect(constant Args &a [[buffer(1)]], device float4 *o [[buffer(0)]]) {
    o[0]=a.t.read(uint2(1));
}
kernel void arrayRead(texture2d_array<float> t [[texture(0)]], device float4 *o [[buffer(0)]]) {
    o[0]=t.read(uint2(1),1); o[1]=float4(t.get_array_size(),0,0,0);
}
kernel void cubeRead(texturecube<float> t [[texture(0)]], device float4 *o [[buffer(0)]]) {
    o[0]=t.sample(s,float3(0,0,-1),level(0));
}
kernel void multi(texture2d_ms<float> t [[texture(0)]], device float4 *o [[buffer(0)]]) {
    for (uint i=0;i<4;i++) o[i]=t.read(uint2(1),i);
}
)MSL";

static id<MTLTexture> view(id<MTLTexture> t, MTLPixelFormat f, MTLTextureSwizzleChannels sw) {
    return [t newTextureViewWithPixelFormat:f textureType:t.textureType levels:NSMakeRange(0,1)
        slices:NSMakeRange(0,t.textureType==MTLTextureTypeCube ? 6 : t.arrayLength) swizzle:sw];
}

static float seen[16];   // what the last readCase read; with want = NULL it only reads
static void readCase(NSString *name, NSString *kernel, id<MTLTexture> t, int mode, const float *want, int n) {
    if (!t) { check(name,0,1); return; }
    id<MTLFunction> fn = [lib newFunctionWithName:kernel];
    NSError *err = nil;
    id<MTLComputePipelineState> p = fn ? [device newComputePipelineStateWithFunction:fn error:&err] : nil;
    id<MTLBuffer> out = [device newBufferWithLength:64 options:0], args = nil;
    if (!p || !out) { ask(name,err.localizedDescription ?: @"pipeline or output unavailable"); return; }
    memset(out.contents,0xff,64);
    if (mode) {
        id<MTLArgumentEncoder> enc = [fn newArgumentEncoderWithBufferIndex:1];
        if (!enc || !enc.encodedLength) { ask(name,@"no argument encoder"); return; }
        args = [device newBufferWithLength:enc.encodedLength options:0];
        if (!args) { check(name,0,1); return; }
        if (mode==1) {
            [enc setArgumentBuffer:args offset:0];
            [enc setTexture:t atIndex:0];
        } else {
            if (args.length < sizeof(MTLResourceID)) { ask(name,@"short argument layout"); return; }
            *(MTLResourceID *)args.contents = t.gpuResourceID;
        }
    }
    id<MTLCommandBuffer> c = [queue commandBuffer];
    id<MTLComputeCommandEncoder> e = [c computeCommandEncoder];
    [e setComputePipelineState:p];
    [e setBuffer:out offset:0 atIndex:0];
    if (args) { [e setBuffer:args offset:0 atIndex:1]; [e useResource:t usage:MTLResourceUsageRead]; }
    else [e setTexture:t atIndex:0];
    [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
    [e endEncoding];
    if (!submit(c)) { check(name,c.status,MTLCommandBufferStatusCompleted); return; }
    float *got = out.contents;
    memcpy(seen,got,64);
    if (!want) return;
    for (int i=0; i<n; i++) if (!(fabsf(got[i]-want[i]) < .0001f)) {
        printf("FAIL %s[%d]: got %g, expected %g\n",name.UTF8String,i,got[i],want[i]);
        failures++; cases++; return;
    }
    check(name,n,n);
}

static const MTLTextureSwizzleChannels order = {0,2,1,2}; // 0,R,1,R
static void depth(MTLTextureType type, BOOL descriptor) {
    MTLPixelFormat f = MTLPixelFormatDepth32Float_Stencil8;
    MTLTextureDescriptor *x = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:8 height:8 mipmapped:NO];
    x.storageMode = MTLStorageModePrivate;
    x.usage = MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView;
    x.textureType = type;
    if (type==MTLTextureType2DArray) x.arrayLength = 2;
    if (descriptor) x.swizzle = order;
    id<MTLTexture> t = [device newTextureWithDescriptor:x];
    id<MTLBuffer> in = [device newBufferWithLength:512 options:0], out = [device newBufferWithLength:512 options:0];
    if (!t || !in || !out) { check(@"D32S8 allocation",0,1); return; }
    for (int i=0; i<64; i++) ((float *)in.contents)[i] = .25f;
    memset((uint8_t *)in.contents+256,73,256);
    memset(out.contents,0,512);
    int slice = type==MTLTextureTypeCube ? 5 : type==MTLTextureType2DArray ? 1 : 0;
    id<MTLCommandBuffer> c = [queue commandBuffer];
    id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
    for (int k=0; k<2; k++)
        [e copyFromBuffer:in sourceOffset:k*256 sourceBytesPerRow:k ? 8 : 32 sourceBytesPerImage:0 sourceSize:MTLSizeMake(8,8,1)
            toTexture:t destinationSlice:slice destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)
            options:k ? MTLBlitOptionStencilFromDepthStencil : MTLBlitOptionDepthFromDepthStencil];
    for (int k=0; k<2; k++)
        [e copyFromTexture:t sourceSlice:slice sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(8,8,1)
            toBuffer:out destinationOffset:k*256 destinationBytesPerRow:k ? 8 : 32 destinationBytesPerImage:0
            options:k ? MTLBlitOptionStencilFromDepthStencil : MTLBlitOptionDepthFromDepthStencil];
    [e endEncoding];
    NSString *tag = [NSString stringWithFormat:@"D32S8 type %lu %@",(unsigned long)type,descriptor ? @"descriptor" : @"view"];
    check([tag stringByAppendingString:@" raw aspects"],submit(c) ? memcmp(in.contents,out.contents,320) : -1,0);
    id<MTLTexture> v = descriptor ? t : view(t,f,order);
    float base[] = {0,.25,1,.25, 0,.25,1,.25, .25,.25,.25,.25, 8,8,1,0};
    if (type==MTLTextureTypeCube) { readCase(tag,@"cubeRead",v,0,base,4); return; }
    if (type==MTLTextureType2DArray) { base[4]=2; readCase(tag,@"arrayRead",v,0,base,5); return; }
    readCase([tag stringByAppendingString:@" read/sample/gather/size"],@"direct",v,0,base,16);
    id<MTLTexture> child = view(v,f,MTLTextureSwizzleChannelsMake(3,4,2,1));
    // The channels of the last view alone count, taken from what a read without any swizzle gives (Apple silicon: d,d,d,1; Apple's Intel driver: d,0,0,1).
    readCase([tag stringByAppendingString:@" without a swizzle"],@"direct",view(t,f,MTLTextureSwizzleChannelsDefault),0,NULL,16);
    const float r = seen[0], g = seen[1], b = seen[2];
    float replaced[] = {g,b,r,1, g,b,r,1, b,b,b,b, 8,8,1,0};
    readCase([tag stringByAppendingString:@" child"],@"direct",child,0,replaced,16);
    readCase([tag stringByAppendingString:@" compare"],@"compareDepth",v,0,(float[]){1,0,0,0, 1,1,1,1, 0,0,0,0},12);
    if (!descriptor) {
        readCase(@"stencil constants",@"stencil",view(t,MTLPixelFormatX32_Stencil8,order),0,(float[]){0,73,1,73},4);
        readCase(@"argument encoder",@"indirect",child,1,replaced,4);
        if (device.argumentBuffersSupport==MTLArgumentBuffersTier2)
            readCase(@"gpuResourceID",@"indirect",child,2,replaced,4);
    }
}

static void multi(BOOL depthFormat, BOOL own) {
    NSString *name = [NSString stringWithFormat:@"4x %@ %@",depthFormat ? @"depth" : @"color",own ? @"descriptor" : @"view"];
    MTLTextureDescriptor *x = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:depthFormat ? MTLPixelFormatDepth32Float : MTLPixelFormatRGBA8Unorm width:8 height:8 mipmapped:NO];
    x.textureType = MTLTextureType2DMultisample; x.sampleCount = 4;
    x.storageMode = MTLStorageModePrivate;
    x.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget | MTLTextureUsagePixelFormatView;
    if (own) x.swizzle = order;
    id<MTLTexture> t = [device newTextureWithDescriptor:x];
    id<MTLHeap> heap = nil;
    if (own && depthFormat) {
        MTLHeapDescriptor *h = [MTLHeapDescriptor new];
        h.type = MTLHeapTypePlacement;
        h.storageMode = MTLStorageModePrivate;
        h.size = 2 * [device heapTextureSizeAndAlignWithDescriptor:x].size;
        if (h.size) heap = [device newHeapWithDescriptor:h];
    }
    id<MTLTexture> dst = heap ? [heap newTextureWithDescriptor:x offset:0] : [device newTextureWithDescriptor:x];
    if (!t || !dst) { ask(name,@"MSAA allocation unavailable"); return; }
    MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new];
    MTLRenderPassAttachmentDescriptor *a = depthFormat ? (id)r.depthAttachment : r.colorAttachments[0];
    a.texture = t; a.loadAction = MTLLoadActionClear; a.storeAction = MTLStoreActionStore;
    r.depthAttachment.clearDepth = .25;
    r.colorAttachments[0].clearColor = MTLClearColorMake(.2,.4,.6,.8);
    id<MTLCommandBuffer> c = [queue commandBuffer];
    [[c renderCommandEncoderWithDescriptor:r] endEncoding];
    id<MTLBlitCommandEncoder> blit = [c blitCommandEncoder];
    [blit copyFromTexture:t toTexture:dst];
    [blit endEncoding];
    if (!submit(c)) { check(name,c.status,MTLCommandBufferStatusCompleted); return; }
    float red = depthFormat ? .25f : 51.f/255, want[16];
    for (int i=0; i<16; i++) want[i] = i%2 ? red : i%4==2;
    readCase(name,@"multi",own ? t : view(t,t.pixelFormat,order),0,want,16);
    readCase([name stringByAppendingString:heap ? @" heap copy" : @" copy"],@"multi",
        own ? dst : view(dst,dst.pixelFormat,order),0,want,16);
}
int main(void) { @autoreleasepool {
    if (!start()) return finish();
    NSError *err = nil;
    lib = [device newLibraryWithSource:source options:nil error:&err];
    if (!lib) { ask(@"MSL",err.localizedDescription); return finish(); }
    depth(MTLTextureType2D,NO); depth(MTLTextureType2D,YES);
    depth(MTLTextureType2DArray,YES); depth(MTLTextureTypeCube,NO);
    if ([device supportsTextureSampleCount:4])
        for (int k=0; k<4; k++) multi(k&1,k>>1);
    return finish();
} }

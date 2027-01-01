// rgb9e5_target.m: a texture with the usage of a render target in the shared exponent format
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

static BOOL check(void) {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice();
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGB9E5Float width:64 height:1 mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td];
    uint32_t row[64];
    for (unsigned i = 0; i < 64; ++i) row[i] = 0x80000100u + i;
    id<MTLBuffer> src = [d newBufferWithBytes:row length:sizeof row options:MTLResourceStorageModeShared];
    id<MTLBuffer> dst = [d newBufferWithLength:sizeof row options:MTLResourceStorageModeShared];
    if (!tex || !src || !dst) return NO;
    id<MTLCommandBuffer> cb = [[d newCommandQueue] commandBuffer];
    id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    MTLOrigin zero = MTLOriginMake(0,0,0);
    MTLSize size = MTLSizeMake(64,1,1);
    [e copyFromBuffer:src sourceOffset:0 sourceBytesPerRow:256 sourceBytesPerImage:256 sourceSize:size
            toTexture:tex destinationSlice:0 destinationLevel:0 destinationOrigin:zero];
    [e copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:zero sourceSize:size
              toBuffer:dst destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:256];
    [e endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    return cb.status == MTLCommandBufferStatusCompleted && !memcmp(dst.contents, row, sizeof row);
}

int main(void) {
    @autoreleasepool { BOOL ok = check(); puts(ok ? "PASS" : "FAIL"); return !ok; }
}

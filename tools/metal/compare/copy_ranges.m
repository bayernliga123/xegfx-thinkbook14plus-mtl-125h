// run: partial
// run: zero-pitch
#import "check.h"
#import <IOSurface/IOSurface.h>

static MTLStorageMode cpuMode(void) {
    return device.hasUnifiedMemory ? MTLStorageModeShared : MTLStorageModeManaged;
}

// Copy level 1 of 24x24 to level 0 of 12x12, through the 1x1 tail.
static void ranges(BOOL cube, int slices, int levels) {
    NSString *name = [NSString stringWithFormat:@"%@ %d slices %d levels guard bytes",cube ? @"cube" : @"array",slices,levels];
    MTLTextureDescriptor *x = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBC1_RGBA width:24 height:24 mipmapped:YES];
    x.textureType = cube ? MTLTextureTypeCube : MTLTextureType2DArray;
    x.arrayLength = cube ? 1 : 6;
    x.storageMode = cpuMode();
    id<MTLTexture> s = [device newTextureWithDescriptor:x];
    x.width = x.height = 12; x.mipmapLevelCount = 4;
    id<MTLTexture> t = [device newTextureWithDescriptor:x];
    if (!s || !t) { ask(name,@"allocation unavailable"); return; }
    enum { pitch = 32, span = 96 };
    uint8_t a[span], b[span];
    for (int i=0; i<6; i++) for (int l=0; l<4; l++) {
        int side = MAX(1,12>>l), extent = (side+3)&~3;
        memset(a, 10*i+l+1, span);
        [s replaceRegion:MTLRegionMake2D(0,0,extent,extent) mipmapLevel:l+1 slice:i withBytes:a bytesPerRow:pitch bytesPerImage:span];
        memset(b, 99, span);
        [t replaceRegion:MTLRegionMake2D(0,0,side,side) mipmapLevel:l slice:i withBytes:b bytesPerRow:pitch bytesPerImage:span];
    }
    id<MTLCommandBuffer> c = [queue commandBuffer];
    id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
    [e copyFromTexture:s sourceSlice:1 sourceLevel:1 toTexture:t destinationSlice:2 destinationLevel:0 sliceCount:slices levelCount:levels];
    if (x.storageMode == MTLStorageModeManaged) [e synchronizeResource:t];
    [e endEncoding];
    BOOL ok = submit(c); int wrong = 0;
    for (int i=0; i<6; i++) for (int l=0; l<4; l++) {
        int side = MAX(1,12>>l), n = (side+3)/4;
        int expected = i>=2 && i<2+slices && l<levels ? 10*(i-1)+l+1 : 99;
        memset(b, 0, span);
        [t getBytes:b bytesPerRow:pitch bytesPerImage:span fromRegion:MTLRegionMake2D(0,0,n*4,n*4) mipmapLevel:l slice:i];
        for (int j=0; j<span; j++) wrong += b[j] != (j/pitch<n && j%pitch<n*8 ? expected : 0);
    }
    check(name,ok ? wrong : -1,0);
}

static void volume(BOOL implicit) {
    NSString *name = implicit ? @"BC7 zero image pitch" : @"BC7 padded volume";
    MTLTextureDescriptor *x = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBC7_RGBAUnorm width:20 height:20 mipmapped:YES];
    x.textureType = MTLTextureType3D; x.depth = 12; x.storageMode = MTLStorageModePrivate;
    id<MTLTexture> t = [device newTextureWithDescriptor:x];
    enum { row = 256, span = 3*row, total = 16*row };
    id<MTLBuffer> a = [device newBufferWithLength:total options:0], b = [device newBufferWithLength:total options:0];
    if (!t || !a || !b) { ask(name,@"unavailable"); return; }
    uint8_t *src = a.contents, *dst = b.contents;
    for (int i=0; i<total; i++) src[i] = (i/row+1)*7;
    memset(dst,0,total);
    id<MTLCommandBuffer> c = [queue commandBuffer];
    id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
    MTLOrigin z = MTLOriginMake(0,0,1);
    [e copyFromBuffer:a sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:implicit ? 0 : span
        sourceSize:MTLSizeMake(8,8,2) toTexture:t destinationSlice:0 destinationLevel:2 destinationOrigin:z];
    [e copyFromTexture:t sourceSlice:0 sourceLevel:2 sourceOrigin:z sourceSize:MTLSizeMake(5,5,2)
        toBuffer:b destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:span];
    [e endEncoding];
    BOOL ok = submit(c);
    if (implicit) { ask(name,[NSString stringWithFormat:@"planes %u %u status %lu",dst[0],dst[span],(unsigned long)c.status]); return; }
    int wrong = 0;
    for (int j=0; j<total; j++) wrong += dst[j] != (j<2*span && j%span<2*row && j%row<32 ? src[j] : 0);
    check(name,ok ? wrong : -1,0);
}

// Optional ambiguous calls, each with its own fresh destination.
static void partial(int width, int depth) {
    MTLTextureDescriptor *x = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBC1_RGBA width:12 height:4 mipmapped:NO];
    x.storageMode = cpuMode();
    id<MTLTexture> t = [device newTextureWithDescriptor:x];
    NSString *name = [NSString stringWithFormat:@"BC1 region %dx4x%d",width,depth];
    if (!t) { ask(name,@"unavailable"); return; }
    uint8_t a[24], b[24] = {};
    memset(a,0x11,24);
    [t replaceRegion:MTLRegionMake2D(0,0,12,4) mipmapLevel:0 withBytes:a bytesPerRow:24];
    memset(a,0x77,24);
    [t replaceRegion:MTLRegionMake3D(0,0,0,width,4,depth) mipmapLevel:0 withBytes:a bytesPerRow:24];
    [t getBytes:b bytesPerRow:24 fromRegion:MTLRegionMake2D(0,0,12,4) mipmapLevel:0];
    ask(name,[NSString stringWithFormat:@"blocks %02x %02x %02x",b[0],b[8],b[16]]);
}

static void linear(int mode) {
    NSString *name = (@[@"1D zero pitches",@"buffer backing",@"IOSurface backing"])[mode];
    MTLTextureDescriptor *x = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:16 height:1 mipmapped:NO];
    x.storageMode = cpuMode();
    id<MTLTexture> t;
    if (!mode) {
        x.textureType = MTLTextureType1D;
        t = [device newTextureWithDescriptor:x];
    } else if (mode==1) {
        NSUInteger align = [device minimumLinearTextureAlignmentForPixelFormat:x.pixelFormat];
        NSUInteger pitch = MAX(256,align);
        id<MTLBuffer> b = [device newBufferWithLength:pitch options:x.storageMode<<MTLResourceStorageModeShift];
        t = [b newTextureWithDescriptor:x offset:0 bytesPerRow:pitch];
    } else {
        x.pixelFormat = MTLPixelFormatBGRA8Unorm;
        IOSurfaceRef surface = IOSurfaceCreate((__bridge CFDictionaryRef)@{
            (id)kIOSurfaceWidth:@16,(id)kIOSurfaceHeight:@1,(id)kIOSurfaceBytesPerElement:@4,
            (id)kIOSurfacePixelFormat:@((uint32_t)'BGRA'),(id)kIOSurfaceBytesPerRow:@256});
        if (surface) {
            t = [device newTextureWithDescriptor:x iosurface:surface plane:0];
            CFRelease(surface);
        }
    }
    if (!t) { ask(name,@"unavailable"); return; }
    uint32_t a[16], b[16] = {};
    for (int i=0; i<16; i++) a[i] = i*19+1;
    [t replaceRegion:MTLRegionMake1D(0,16) mipmapLevel:0 withBytes:a bytesPerRow:mode ? 64 : 0];
    [t getBytes:b bytesPerRow:mode ? 64 : 0 fromRegion:MTLRegionMake1D(0,16) mipmapLevel:0];
    check(name,memcmp(a,b,sizeof a),0);
}
int main(int argc, const char **argv) { @autoreleasepool {
    if (!start()) return finish();
    for (int i=0; i<3; i++) linear(i);
    if (device.supportsBCTextureCompression) {
        ranges(NO,3,4); ranges(YES,3,4);
        ranges(NO,0,1); ranges(NO,1,0);
        volume(NO);
        if (argc>1 && !strcmp(argv[1],"partial")) { partial(5,1); partial(0,1); partial(4,0); }
        if (argc>1 && !strcmp(argv[1],"zero-pitch")) volume(YES);
    } else ask(@"BC",@"unavailable");
    return finish();
} }

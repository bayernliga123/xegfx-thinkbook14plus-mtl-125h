#import "check.h"

// Level 2 of a block-aligned base gives every possible tail, including 1x1.
// One submission per width. Padding is deliberately different on input and output.
static void sweep(int w) {
    const MTLPixelFormat formats[] = {
        MTLPixelFormatBC1_RGBA, MTLPixelFormatBC1_RGBA_sRGB, MTLPixelFormatBC2_RGBA,
        MTLPixelFormatBC2_RGBA_sRGB, MTLPixelFormatBC3_RGBA, MTLPixelFormatBC3_RGBA_sRGB,
        MTLPixelFormatBC4_RUnorm, MTLPixelFormatBC4_RSnorm, MTLPixelFormatBC5_RGUnorm,
        MTLPixelFormatBC5_RGSnorm, MTLPixelFormatBC6H_RGBFloat, MTLPixelFormatBC6H_RGBUfloat,
        MTLPixelFormatBC7_RGBAUnorm, MTLPixelFormatBC7_RGBAUnorm_sRGB
    };
    int f = (w-1) % 14, block = (f < 2 || f == 6 || f == 7) ? 8 : 16;
    enum { pitch = 256, slot = 5 * pitch, total = 17 * 5 * slot };
    id<MTLBuffer> in = [device newBufferWithLength:total options:0];
    id<MTLBuffer> out = [device newBufferWithLength:total options:0];
    if (!in || !out) { check(@"sweep buffers", 0, 1); return; }
    uint8_t *a = in.contents, *b = out.contents, expected[total];
    for (int i=0; i<total; i++) a[i] = (i*23 + i/256*37 + w) | 1;
    memset(b, 0, total);
    memset(expected, 0, total);
    id<MTLCommandBuffer> c = [queue commandBuffer];
    id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
    for (int h=1; h<=17; h++) {
        MTLTextureDescriptor *x = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:formats[f]
            width:w*4 height:h*4 mipmapped:YES];
        x.storageMode = MTLStorageModePrivate;
        x.textureType = MTLTextureType2DArray;
        x.arrayLength = 2;
        id<MTLTexture> t = [device newTextureWithDescriptor:x];
        if (!t) { check([NSString stringWithFormat:@"BC %dx%d allocation",w,h],0,1); continue; }
        for (int l=2; l<(int)x.mipmapLevelCount; l++) {
            int u = MAX(1,w>>(l-2)), v = MAX(1,h>>(l-2));
            int cols = (u+3)/4, rows = (v+3)/4, offset = ((h-1)*5+l-2)*slot;
            MTLSize px = MTLSizeMake(u,v,1), padded = MTLSizeMake(cols*4,rows*4,1);
            MTLOrigin zero = MTLOriginMake(0,0,0);
            [e copyFromBuffer:in sourceOffset:offset sourceBytesPerRow:pitch sourceBytesPerImage:0
                sourceSize:l%2 ? px : padded toTexture:t destinationSlice:1 destinationLevel:l destinationOrigin:zero];
            [e copyFromTexture:t sourceSlice:1 sourceLevel:l sourceOrigin:zero sourceSize:l%2 ? padded : px
                toBuffer:out destinationOffset:offset destinationBytesPerRow:pitch destinationBytesPerImage:slot];
            for (int y=0; y<rows; y++) {
                int k = offset + y*pitch;
                memcpy(expected+k, a+k, cols*block);
            }
        }
    }
    [e endEncoding];
    BOOL ok = submit(c);
    for (int h=1; h<=17; h++) {
        int wrong = 0;
        for (int i=(h-1)*5*slot; i<h*5*slot; i++) wrong += b[i]!=expected[i];
        check([NSString stringWithFormat:@"format %lu %dx%d to 1x1 wrong bytes",(unsigned long)formats[f],w,h],ok ? wrong : -1,0);
    }
}

// The same 2x2 blocks occupy different pixel rectangles on either side.
// Sentinel blocks surround the copy. Test the last block separately as well.
static void edge(int sw, int sh, int dw, int dh, BOOL same, BOOL last, BOOL pixels) {
    NSString *name = [NSString stringWithFormat:@"BC3 %dx%d to %dx%d %@ %@",sw,sh,dw,dh,
        same ? @"same image" : @"distinct", last ? @"last block" : pixels ? @"pixels" : @"blocks"];
    MTLTextureDescriptor *x = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBC3_RGBA
        width:sw*4 height:sh*4 mipmapped:YES];
    x.storageMode = MTLStorageModePrivate;
    id<MTLTexture> s = [device newTextureWithDescriptor:x];
    x.width = dw*2; x.height = dh*2; x.mipmapLevelCount = 2;
    id<MTLTexture> d = same ? s : [device newTextureWithDescriptor:x];
    enum { pitch = 256, span = 4*pitch };
    id<MTLBuffer> in = [device newBufferWithLength:2*span options:0];
    id<MTLBuffer> out = [device newBufferWithLength:span options:0];
    if (!in || !out || !s || !d) { check(name,0,1); return; }
    uint8_t *a = in.contents, *b = out.contents, want[span];
    for (int i=0; i<span; i++) a[i] = (i*29 + i/pitch*53) | 1;
    memset(a+span,0x22,span);
    memset(want,0x22,span);
    memset(b,0x22,span);
    id<MTLCommandBuffer> c = [queue commandBuffer];
    id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
    MTLOrigin zero = MTLOriginMake(0,0,0);
    [e copyFromBuffer:in sourceOffset:0 sourceBytesPerRow:pitch sourceBytesPerImage:0 sourceSize:MTLSizeMake(sw,sh,1)
        toTexture:s destinationSlice:0 destinationLevel:2 destinationOrigin:zero];
    [e copyFromBuffer:in sourceOffset:span sourceBytesPerRow:pitch sourceBytesPerImage:0 sourceSize:MTLSizeMake(dw,dh,1)
        toTexture:d destinationSlice:0 destinationLevel:1 destinationOrigin:zero];
    int src = last ? 4 : 0, dx = dw>8 ? 4 : 0, dy = dh>8 ? 4 : 0;
    MTLSize size = pixels ? MTLSizeMake(sw,sh,1) : MTLSizeMake(8-src,8-src,1);
    [e copyFromTexture:s sourceSlice:0 sourceLevel:2 sourceOrigin:MTLOriginMake(src,src,0) sourceSize:size
        toTexture:d destinationSlice:0 destinationLevel:1 destinationOrigin:MTLOriginMake(dx,dy,0)];
    [e copyFromTexture:d sourceSlice:0 sourceLevel:1 sourceOrigin:zero sourceSize:MTLSizeMake(dw,dh,1)
        toBuffer:out destinationOffset:0 destinationBytesPerRow:pitch destinationBytesPerImage:0];
    [e endEncoding];
    for (int y=0; y<2-src/4; y++)
        memcpy(want+(dy/4+y)*pitch+dx/4*16, a+(src/4+y)*pitch+src/4*16, (2-src/4)*16);
    int wrong = 0;
    BOOL ok = submit(c);
    for (int i=0; i<span; i++) wrong += b[i]!=want[i];
    if (pixels) ask(name,[NSString stringWithFormat:@"%d wrong bytes, status %lu",wrong,(unsigned long)c.status]);
    else check(name,ok ? wrong : -1,0);
}
int main(void) { @autoreleasepool {
    if (!start()) return finish();
    if (!device.supportsBCTextureCompression) { ask(@"BC",@"unavailable"); return finish(); }
    for (int w=1; w<=17; w++) @autoreleasepool { sweep(w); }
    edge(7,5,6,7,NO,NO,NO);
    edge(7,5,14,10,YES,NO,NO);
    edge(5,7,16,16,NO,YES,NO);
    edge(8,8,5,7,NO,NO,NO);
    edge(7,5,16,16,NO,NO,YES);
    return finish();
} }

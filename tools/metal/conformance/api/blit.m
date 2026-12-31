#import "common.h"

static void regions(MTLStorageMode mode) {
    if(mode==MTLStorageModeShared && ![gpu supportsFamily:MTLGPUFamilyApple1])
        SKIP(@"shared textures require Apple GPU on Mac");
    if(mode==MTLStorageModeManaged && [gpu supportsFamily:MTLGPUFamilyApple1])
        SKIP(@"managed storage is for Intel/AMD Macs");
    MTLTextureDescriptor *d=desc(RGBA,9,6,MTLTextureUsageShaderRead);
    d.storageMode=mode;
    Tex a=makeTexture(d), b=makeTexture(d);
    uint32_t base[54]={0}, patch[4][8]={0}, got[6][12]={0};
    for(int y=0;y<4;y++) for(int x=0;x<5;x++) patch[y][x]=0x12340000+8*y+x;
    [a replaceRegion:MTLRegionMake2D(0,0,9,6) mipmapLevel:0 withBytes:base bytesPerRow:36];
    [a replaceRegion:MTLRegionMake2D(2,1,5,4) mipmapLevel:0 withBytes:patch bytesPerRow:32];
    Blit e=[cb blitCommandEncoder];
    [e copyFromTexture:a toTexture:b];
    if(mode==MTLStorageModeManaged) [e synchronizeResource:b];
    [e endEncoding];
    finish();
    [b getBytes:got bytesPerRow:48 fromRegion:MTLRegionMake2D(0,0,9,6) mipmapLevel:0];
    for(int y=0;y<6;y++) for(int x=0;x<9;x++)
        equal(x,y,got[y][x],x>=2 && x<7 && y>=1 && y<5?patch[y-1][x-2]:0);
}
static Tex arrayTexture(void) {
    MTLTextureDescriptor *d=desc(RGBA,16,16,MTLTextureUsageShaderRead);
    d.textureType=MTLTextureType2DArray;
    d.arrayLength=3;
    d.mipmapLevelCount=3;
    return makeTexture(d);
}
static void cases(void) {
    test(@"fill-copy",^{
        Buf a=[gpu newBufferWithLength:1024 options:MTLResourceStorageModePrivate], b=buffer(1024);
        REQUIRE(a,@"no private buffer");
        memset(b.contents,7,1024);
        Blit e=[cb blitCommandEncoder];
        [e fillBuffer:a range:NSMakeRange(0,1024) value:0x35];
        [e fillBuffer:a range:NSMakeRange(64,384) value:0x9b];
        [e copyFromBuffer:a sourceOffset:32 toBuffer:b destinationOffset:128 size:512];
        [e endEncoding];
        finish();
        for(int i=0;i<1024;i++)
            equal(i,0,((uint8_t *)b.contents)[i],i<128 || i>=640?7:i>=160 && i<544?0x9b:0x35);
    });
    test(@"strided-subregion",^{
        Tex a=arrayTexture(), b=arrayTexture();
        Buf in=buffer(4096), out=buffer(4096);
        for(int i=0;i<1024;i++) ((uint32_t *)in.contents)[i]=i+100;
        Blit e=[cb blitCommandEncoder];
        [e copyFromBuffer:in sourceOffset:256 sourceBytesPerRow:512 sourceBytesPerImage:3072
            sourceSize:MTLSizeMake(6,6,1) toTexture:a destinationSlice:2 destinationLevel:1
            destinationOrigin:MTLOriginMake(1,2,0)];
        [e copyFromTexture:a sourceSlice:2 sourceLevel:1 sourceOrigin:MTLOriginMake(3,3,0)
            sourceSize:MTLSizeMake(3,4,1) toTexture:b destinationSlice:1 destinationLevel:2
            destinationOrigin:MTLOriginMake(1,0,0)];
        [e copyFromTexture:b sourceSlice:1 sourceLevel:2 sourceOrigin:MTLOriginMake(1,0,0)
            sourceSize:MTLSizeMake(3,4,1) toBuffer:out destinationOffset:512
            destinationBytesPerRow:768 destinationBytesPerImage:3072];
        [e endEncoding];
        finish();
        for(int y=0;y<4;y++) for(int x=0;x<3;x++)
            equal(x,y,((uint32_t *)out.contents)[128+y*192+x],100+64+128*(y+1)+2+x);
    });
    test(@"slices-levels",^{
        Tex a=arrayTexture(), b=arrayTexture();
        for(int s=0;s<2;s++) for(int l=0;l<3;l++) {
            uint32_t data[256];
            for(int i=0;i<256;i++) data[i]=0x10000*(s+1)+0x1000*l+i;
            upload(a,s,l,data,64>>l,16>>l);
        }
        Buf r=buffer(6*4096);
        Blit e=[cb blitCommandEncoder];
        [e copyFromTexture:a sourceSlice:0 sourceLevel:0 toTexture:b destinationSlice:1
            destinationLevel:0 sliceCount:2 levelCount:3];
        for(int s=0;s<2;s++) for(int l=0;l<3;l++)
            [e copyFromTexture:b sourceSlice:s+1 sourceLevel:l sourceOrigin:MTLOriginMake(0,0,0)
                sourceSize:MTLSizeMake(16>>l,16>>l,1) toBuffer:r destinationOffset:4096*(3*s+l)
                destinationBytesPerRow:256 destinationBytesPerImage:4096];
        [e endEncoding];
        finish();
        for(int s=0;s<2;s++) for(int l=0;l<3;l++) {
            int w=16>>l;
            for(int y=0;y<w;y++) for(int x=0;x<w;x++)
                equal(x,y,pixel(r,x,16*(3*s+l)+y),0x10000*(s+1)+0x1000*l+y*w+x);
        }
    });
    test(@"mipmaps",^{
        MTLTextureDescriptor *d=desc(RGBA,16,16,MTLTextureUsageShaderRead);
        d.mipmapLevelCount=5;
        Tex t=makeTexture(d);
        uint32_t data[256];
        for(int i=0;i<256;i++) data[i]=0xffff00ff;
        upload(t,0,0,data,64,16);
        Buf b=buffer(8192);
        Blit e=[cb blitCommandEncoder];
        [e generateMipmapsForTexture:t];
        for(int l=1;l<=4;l++)
            [e copyFromTexture:t sourceSlice:0 sourceLevel:l sourceOrigin:MTLOriginMake(0,0,0)
                sourceSize:MTLSizeMake(16>>l,16>>l,1) toBuffer:b destinationOffset:2048*(l-1)
                destinationBytesPerRow:256 destinationBytesPerImage:2048];
        [e endEncoding];
        finish();
        for(int l=1;l<=4;l++) for(int y=0;y<(16>>l);y++) for(int x=0;x<(16>>l);x++)
            equal(x,y,pixel(b,x,8*(l-1)+y),0xffff00ff);
    });
    test(@"managed-region",^{regions(MTLStorageModeManaged);});
    test(@"shared-region",^{regions(MTLStorageModeShared);});
}

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <simd/simd.h>

typedef id<MTLTexture> Tex;
typedef id<MTLBuffer> Buf;
typedef id<MTLRenderCommandEncoder> Render;
typedef id<MTLComputeCommandEncoder> Compute;
typedef id<MTLBlitCommandEncoder> Blit;
typedef id<MTLLibrary> Lib;
typedef id<MTLRenderPipelineState> RP;
typedef id<MTLComputePipelineState> CP;
typedef simd_float4 F4;
#define RGBA MTLPixelFormatRGBA8Unorm
#define SHARED MTLResourceStorageModeShared
#define F(...) [NSString stringWithFormat:__VA_ARGS__]
#define REQUIRE(cond, ...) do { if (!(cond)) [NSException raise:@"FAIL" format:__VA_ARGS__]; } while (0)
#define SKIP(...) [NSException raise:@"SKIP" format:__VA_ARGS__]

static id<MTLDevice> gpu;
static id<MTLCommandQueue> queue;
static id<MTLCommandBuffer> cb;
static void checkCB(id<MTLCommandBuffer> b) {
    [b waitUntilCompleted];
    REQUIRE(b.status == MTLCommandBufferStatusCompleted && !b.error,
            @"got status %lu error %@, want completed", (unsigned long)b.status,b.error);
}
static void finish(void) {
    [cb commit];
    checkCB(cb);
}
static void nearValue(int x,int y,int channel,double got,double want,double tol) {
    REQUIRE(fabs(got-want)<=tol, @"(%d,%d) channel %d got %.10g want %.10g ± %.6g",
            x,y,channel,got,want,tol);
}
static void equal(int x,int y,uint64_t got,uint64_t want) {
    REQUIRE(got==want, @"(%d,%d) got 0x%llx want 0x%llx",x,y,got,want);
}
static Buf buffer(size_t n) {
    Buf b=[gpu newBufferWithLength:n options:SHARED];
    REQUIRE(b && b.contents,@"shared buffer allocation failed (%zu)",n);
    return b;
}
static Buf bytes(const void *p,size_t n) {
    Buf b=buffer(n);
    memcpy(b.contents,p,n);
    return b;
}
static Tex makeTexture(MTLTextureDescriptor *d) {
    Tex t=[gpu newTextureWithDescriptor:d];
    REQUIRE(t,@"texture allocation failed %@",d);
    return t;
}
static MTLTextureDescriptor *desc(MTLPixelFormat fmt,int w,int h,MTLTextureUsage usage) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
        width:w height:h mipmapped:NO];
    d.storageMode=MTLStorageModePrivate;
    d.usage=usage;
    return d;
}
static Tex target(MTLPixelFormat fmt,int w,int h) {
    return makeTexture(desc(fmt,w,h,MTLTextureUsageRenderTarget));
}
static void upload(Tex t,int slice,int level,const void *p,int row,int h) {
    int stride=(row+255)&~255;
    Buf b=buffer(stride*h);
    for(int y=0;y<h;y++) memcpy((char *)b.contents+y*stride,(const char *)p+y*row,row);
    Blit e=[cb blitCommandEncoder];
    [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:stride sourceBytesPerImage:stride*h
        sourceSize:MTLSizeMake(MAX(1,t.width>>level),h,1) toTexture:t destinationSlice:slice
        destinationLevel:level destinationOrigin:MTLOriginMake(0,0,0)];
    [e endEncoding];
}
// Small fixtures keep each row within 256 bytes. Call finish before accessing contents.
static Buf readback(Tex t) {
    Buf b=buffer(256*t.height);
    Blit e=[cb blitCommandEncoder];
    [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
        sourceSize:MTLSizeMake(t.width,t.height,1) toBuffer:b destinationOffset:0
        destinationBytesPerRow:256 destinationBytesPerImage:256*t.height];
    [e endEncoding];
    return b;
}
static uint32_t pixel(Buf b,int x,int y) { return ((uint32_t *)b.contents)[y*64+x]; }
static void checkImage(Tex t,uint32_t (^want)(int,int)) {
    Buf b=readback(t);
    finish();
    for(int y=0;y<(int)t.height;y++) for(int x=0;x<(int)t.width;x++)
        equal(x,y,pixel(b,x,y),want(x,y));
}
static void solid(Tex t,uint32_t value) {
    checkImage(t,^uint32_t(int x,int y){ (void)x; (void)y; return value; });
}
static MTLRenderPassDescriptor *pass(Tex t) {
    MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture=t;
    p.colorAttachments[0].loadAction=MTLLoadActionClear;
    p.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
    p.colorAttachments[0].storeAction=MTLStoreActionStore;
    return p;
}
#define SCREEN \
"vertex float4 vs(uint i [[vertex_id]]){return float4(i==1?3.f:-1.f,i==2?3.f:-1.f,0.5f,1.f);}\n"
#define WHITE "fragment float4 fs(){return float4(1);}\n"
static Lib library(NSString *source) {
    NSError *err=nil;
    Lib l=[gpu newLibraryWithSource:[@"#include <metal_stdlib>\nusing namespace metal;\n"
            stringByAppendingString:source] options:nil error:&err];
    REQUIRE(l,@"library %@",err);
    return l;
}
static id<MTLFunction> fn(Lib l,NSString *name) {
    id<MTLFunction> f=[l newFunctionWithName:name];
    REQUIRE(f,@"missing function %@",name);
    return f;
}
static MTLRenderPipelineDescriptor *pipeline(NSString *src,MTLPixelFormat fmt) {
    Lib l=library(src);
    MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];
    d.vertexFunction=fn(l,@"vs");
    d.fragmentFunction=fn(l,@"fs");
    d.colorAttachments[0].pixelFormat=fmt;
    return d;
}
static RP renderPSO(MTLRenderPipelineDescriptor *d) {
    NSError *err=nil;
    RP p=[gpu newRenderPipelineStateWithDescriptor:d error:&err];
    REQUIRE(p,@"render pipeline %@",err);
    return p;
}
static Render beginRender(MTLRenderPassDescriptor *p,RP state) {
    Render e=[cb renderCommandEncoderWithDescriptor:p];
    REQUIRE(e,@"no render encoder");
    [e setRenderPipelineState:state];
    return e;
}
static void draw(Render e) { [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; }
static CP computePSO(id<MTLFunction> f) {
    NSError *err=nil;
    CP p=[gpu newComputePipelineStateWithFunction:f error:&err];
    REQUIRE(p,@"compute pipeline %@",err);
    return p;
}
static Compute kernel(NSString *src,Buf out) {
    CP p=computePSO(fn(library(src),@"k"));
    Compute e=[cb computeCommandEncoder];
    REQUIRE(e,@"no compute encoder");
    [e setComputePipelineState:p];
    if(out) [e setBuffer:out offset:0 atIndex:0];
    return e;
}
static void dispatch(Compute e,int n) {
    [e dispatchThreadgroups:MTLSizeMake(n,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
    [e endEncoding];
}

static NSArray<NSString *> *args;
static NSMutableSet *names;
static int failures;
static void test(NSString *name,void (^body)(void)) {
    if([names containsObject:name]) abort();
    [names addObject:name];
    if([args containsObject:@"--list"]) { puts(name.UTF8String); return; }
    if(args.count && ![args containsObject:name]) return;
    @autoreleasepool {
        @try {
            if(!gpu) gpu=MTLCreateSystemDefaultDevice();
            if(!queue) queue=[gpu newCommandQueue];
            cb=[queue commandBuffer];
            REQUIRE(cb,@"no Metal device, queue or command buffer");
            cb.label=name;
            body();
            REQUIRE(cb.status==MTLCommandBufferStatusCompleted && !cb.error,@"unfinished command buffer");
            printf("PASS %s\n",name.UTF8String);
        } @catch(NSException *ex) {
            BOOL skip=[ex.name isEqual:@"SKIP"];
            failures+=!skip;
            NSString *reason=[ex.reason stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
            printf("%s %s %s\n",skip?"SKIP":"FAIL",name.UTF8String,reason.UTF8String);
        } @finally { cb=nil; fflush(stdout); }
    }
}
static void cases(void);
int main(void) {
    @autoreleasepool {
        names=[NSMutableSet set];
        NSArray *argv=NSProcessInfo.processInfo.arguments;
        args=[argv subarrayWithRange:NSMakeRange(1,argv.count-1)];
        cases();
        for(NSString *arg in args) if(![arg isEqual:@"--list"] && ![names containsObject:arg]) {
            printf("FAIL %s unknown test\n",arg.UTF8String);
            failures++;
        }
        return failures?1:0;
    }
}

// Native little-endian components for both vertex fetch and texture reads.
static F4 components(uint8_t *raw,int n,int bits,BOOL sign,BOOL norm,BOOL fp) {
    F4 v={0,0,0,1};
    for(int i=0;i<n;i++) {
        uint8_t *p=raw+i*bits/8;
        if(fp) {
            v[i]=(i-2)*.375f;
            _Float16 halfValue=v[i];
            float value=v[i];
            if(bits==16) memcpy(p,&halfValue,2);
            else memcpy(p,&value,4);
        } else {
            int x=(i+1)*(bits==8?23:bits==16?6101:456789);
            if(sign && i%2==0) x=-x;
            memcpy(p,&x,bits/8);
            v[i]=norm?(float)x/((1u<<(bits-sign))-1):x;
        }
    }
    return v;
}
static F4 packedRGB(uint32_t *raw,BOOL sharedExponent) {
    if(sharedExponent) *raw=256u|(128u<<9)|(64u<<18)|(16u<<27);
    else *raw=(15u<<6)|(14u<<17)|(13u<<27);
    return (F4){1,.5,.25,1};
}

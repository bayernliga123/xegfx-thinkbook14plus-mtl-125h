// Random chains of resources in one MTLHeap: the place of one goes to the next, every writer, reader and way to synchronise. A model on the CPU knows the contents.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <errno.h>

typedef unsigned U;
typedef unsigned long long Seed;
static Seed state;
static U random32(void) {
    Seed x = (state += 0x9e3779b97f4a7c15ULL);
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
    return (x ^ (x >> 31)) >> 32;
}
static U pick(U n) { return random32() % n; }
enum { Word, Normal, UInt8Value, Half, Float, Depth };
typedef struct {
    MTLPixelFormat pixel;
    const char *name, *packed;
    U kind, channels, bytes;
} Format;
#define F(p,t,k,c,b) {MTLPixelFormat##p,#p,#t,k,c,b}
static const Format formats[] = {
    F(Invalid,uint,Word,1,4), F(R8Unorm,uchar,Normal,1,1),
    F(R16Float,half,Half,1,2), F(R32Float,float,Float,1,4),
    F(R32Uint,uint,Word,1,4), F(RGBA8Unorm,uchar4,Normal,4,4),
    F(BGRA8Unorm,uchar4,Normal,4,4), F(RGBA8Uint,uchar4,UInt8Value,4,4),
    F(RG16Float,half2,Half,2,4), F(RGBA16Float,half4,Half,4,8),
    F(RGBA32Float,float4,Float,4,16), F(R8Uint,uchar,UInt8Value,1,1),
    F(RG32Uint,uint2,Word,2,8), F(Depth32Float,float,Depth,1,4)
};
#define COUNT(a) (sizeof(a)/sizeof((a)[0]))
static void pack(void *dst, Format f, U v) {
    for (U i=0; i<f.channels; i++) {
        U x = v + 59*i;
        float a = (x & 255)/256.f;
        switch (f.kind) {
            case Normal: ((uint8_t *)dst)[i] = (x & 1)*255; break;
            case UInt8Value: ((uint8_t *)dst)[i] = x; break;
            case Half: ((__fp16 *)dst)[i] = a; break;
            case Word: ((U *)dst)[i] = x; break;
            default: ((float *)dst)[i] = a;
        }
    }
}
static U hashValue(U x) {
    x ^= x>>16; x *= 0x7feb352d; x ^= x>>15; x *= 0x846ca68b;
    return x ^ (x>>16);
}
typedef struct { U w,h,z,mip,base,row; } Plane;
@interface Resource : NSObject {
@public
    id<MTLBuffer> buf;
    id<MTLTexture> tex;
    MTLTextureDescriptor *td;
    Format f;
    U length, offset, span, count, size;
    Plane planes[600];
    NSMutableData *model;
    BOOL defined, placed;
    NSString *writer;
}
@end
@implementation Resource
- (NSString *)description {
    if (length) return [NSString stringWithFormat:@"buffer %u bytes @%u",length,offset];
    const char *type[] = {"1D","","2D","2DArray","","cube","","3D"};
    return [NSString stringWithFormat:@"%s %lux%lux%lu layers=%lu mips=%lu %s @%u",
        type[td.textureType],td.width,td.height,td.depth,td.arrayLength,td.mipmapLevelCount,f.name,offset];
}
@end
static BOOL overlaps(Resource *a, Resource *b) {
    // In an automatic heap two resources in use never share a place, and heapOffset need not tell it.
    return a->placed && b->placed && a->offset < b->offset+b->span && b->offset < a->offset+a->span;
}
static void wrote(NSArray<Resource *> *live, Resource *r, BOOL whole, NSString *name) {
    for (Resource *other in live)
        if (other != r && overlaps(r,other)) other->defined = NO;
    r->defined |= whole;
    r->writer = name;
}
static void layout(Resource *r,U width,U height,U depth,U layers,U levels) {
    for (U m=0; m<levels; m++) {
        U w=MAX(1,width>>m), h=MAX(1,height>>m);
        U n=MAX(1,depth>>m)*layers;
        U row = (w*r->f.bytes+255)&~255u;
        for (U z=0; z<n; z++) {
            r->planes[r->count++] = (Plane){w,h,z,m,r->size,row};
            r->size += row*h;
        }
    }
    r->model = [NSMutableData dataWithLength:r->size];
}
#ifndef MODELTEST
static id<MTLDevice> dev;
static id<MTLCommandQueue> queue;
static id<MTLHeap> heap;
static id<MTLCommandBuffer> cb;
static id<MTLFence> fence;
static id<MTLComputeCommandEncoder> compute;
static BOOL fenced, grouped, concurrent, verbose;
static NSMutableDictionary *cache;
static void require(BOOL ok, NSString *why) {
    if (!ok) { fprintf(stderr,"%s\n",why.UTF8String); exit(2); }
}
static id<MTLBuffer> shared(U size) {
    id<MTLBuffer> b = [dev newBufferWithLength:size options:MTLResourceStorageModeShared];
    require(b!=nil,@"shared allocation failed");
    return b;
}
static Resource *allocate(Resource *like, Resource *reuse) {
    Resource *r = [Resource new];
    if (like) {
        r->td = [like->td copy]; r->length = like->length; r->f = like->f;
    } else if (!pick(3)) {
        r->length = 4*(4+pick(65533)); r->f = formats[0];
    } else {
        MTLTextureType types[] = {MTLTextureType1D,MTLTextureType2D,MTLTextureType2DArray,MTLTextureTypeCube,MTLTextureType3D};
        MTLTextureDescriptor *t = r->td = [MTLTextureDescriptor new];
        t.textureType = types[pick(COUNT(types))];
        BOOL cube = t.textureType==MTLTextureTypeCube, one = t.textureType==MTLTextureType1D;
        r->f = formats[1+pick(COUNT(formats)-2+(t.textureType==MTLTextureType2D))];
        t.pixelFormat = r->f.pixel;
        t.width = 1+pick(300);
        t.height = one ? 1 : cube ? t.width : 1+pick(300);
        if (t.textureType==MTLTextureType2DArray) t.arrayLength = 1+pick(6);
        if (t.textureType==MTLTextureType3D) {
            t.depth = 1+pick(6);
            if (!pick(16)) {
                // Keep deep volumes small enough for two disjoint heap allocations.
                t.depth = 1+pick(300);
                t.width = 1+pick(32);
                t.height = 1+pick(32);
            }
        }
        U levels = one ? 1 : 1+pick(4);
        while ((1u<<(levels-1)) > MAX(t.depth,MAX(t.width,t.height))) levels--;
        t.mipmapLevelCount = levels;
        t.storageMode = MTLStorageModePrivate; t.hazardTrackingMode = heap.hazardTrackingMode;
        t.usage = MTLTextureUsageShaderRead;
        if (r->f.kind!=Depth && pick(2)) t.usage |= MTLTextureUsageShaderWrite;
        if (r->f.kind==Depth || (!one && t.depth<=6 && pick(2))) t.usage |= MTLTextureUsageRenderTarget;
    }
    MTLResourceOptions opts = MTLResourceStorageModePrivate | (heap.hazardTrackingMode<<MTLResourceHazardTrackingModeShift);
    MTLSizeAndAlign sa = r->td ? [dev heapTextureSizeAndAlignWithDescriptor:r->td] :
        [dev heapBufferSizeAndAlignWithLength:r->length options:opts];
    require(sa.size && sa.align && sa.size<=heap.size,@"invalid heap requirements");
    r->span = sa.size;
    BOOL placed = r->placed = heap.type==MTLHeapTypePlacement;
    U off = pick((heap.size-sa.size)/sa.align+1)*sa.align;
    if (reuse && pick(4)) off = MIN(reuse->offset,heap.size-sa.size)/sa.align*sa.align;
    if (like && placed) off = like->offset>=sa.size ? 0 : (heap.size-sa.size)/sa.align*sa.align;
    if (r->td) r->tex = placed ? [heap newTextureWithDescriptor:r->td offset:off] : [heap newTextureWithDescriptor:r->td];
    else r->buf = placed ? [heap newBufferWithLength:r->length options:opts offset:off] : [heap newBufferWithLength:r->length options:opts];
    require(r->tex || r->buf,@"heap allocation failed");
    r->offset = r->tex ? r->tex.heapOffset : r->buf.heapOffset;
    require(!like || !overlaps(r,like),@"overlapping copy");
    MTLTextureDescriptor *t=r->td;
    if (t) layout(r,t.width,t.height,t.depth,t.textureType==MTLTextureTypeCube?6:t.arrayLength,t.mipmapLevelCount);
    else layout(r,r->length/4,1,1,1,1);
    require(r->size<=64<<20,@"staging too large");
    return r;
}
enum { Put, Get, Sample, Draw, Clear, Upload, Download, Fill, Copy };
static NSString *names[] = {@"kernel-write",@"kernel-read",@"sample",@"triangle",@"clear",@"upload",@"blit",@"fill",@"copy"};
static NSString *shader(Resource *r, U op) {
    Format f = r->f;
    BOOL integer = f.kind==Word || f.kind==UInt8Value;
    NSString *scalar = integer ? @"uint" : @"float";
    NSString *head = @"#include <metal_stdlib>\nusing namespace metal;\n";
    if (r->buf) return [head stringByAppendingFormat:
        @"kernel void run(device uint *a [[buffer(0)]], device uint *b [[buffer(1)]], constant uint4 &c [[buffer(2)]], uint2 p [[thread_position_in_grid]]) {uint i=p.x+256*p.y; if(i<c.x) %@;}",
        op==Put ? @"b[i]=a[i]" : @"a[i]=b[i]"];
    NSString *load = [NSString stringWithFormat:@"%@4 v=%@4(0); v.%s=%@%s(a[i]);",
        scalar,scalar,f.channels==1?"x":f.channels==2?"xy":"xyzw",scalar,f.channels==1?"":f.channels==2?"2":"4"];
    if (f.kind==Normal) load = [load stringByAppendingString:@"v/=255.0f;"];
    if (f.pixel==MTLPixelFormatBGRA8Unorm) load = [load stringByAppendingString:@"v=v.bgra;"];
    if (op==Draw) return [head stringByAppendingFormat:
        @"struct D {float z [[depth(any)]];}; struct V {float4 p [[position]];}; vertex V vs(uint i [[vertex_id]]) {return V{float4(i==1?3:-1,i==2?3:-1,0.5,1)};}"
         "fragment %@ run(V in [[stage_in]],device const %s *a [[buffer(0)]],constant uint &row [[buffer(1)]]) {uint i=uint(in.p.y)*row+uint(in.p.x); %@ return %@;}",
         f.kind==Depth?@"D":integer?@"uint4":@"float4",f.packed,load,f.kind==Depth?@"D{v.x}":@"v"];
    NSString *type=@"texture2d", *coord=@"p", *uv=@"q";
    switch (r->td.textureType) {
        case MTLTextureType1D: type=@"texture1d"; coord=@"p.x"; uv=@"q.x"; break;
        case MTLTextureType2DArray: type=@"texture2d_array"; coord=@"p,c.y"; uv=@"q,c.y"; break;
        case MTLTextureTypeCube: type=@"texturecube"; coord=@"p,c.y"; break;
        case MTLTextureType3D: type=@"texture3d"; coord=@"uint3(p,c.y)"; uv=@"float3(q,(float(c.y)+0.5f)/float(c.w))"; break;
        default: if (f.kind==Depth) type=@"depth2d"; break;
    }
    NSMutableString *s = [head mutableCopy];
    [s appendFormat:@"kernel void run(device %s *a [[buffer(0)]], constant uint4 &c [[buffer(2)]], %@<%@,access::%@> t [[texture(0)]], uint2 p [[thread_position_in_grid]], uint2 n [[threads_per_grid]]) {uint i=p.y*c.x+p.x;",
        f.packed,type,scalar,op==Put?@"write":op==Get?@"read":@"sample"];
    NSString *lod = r->td.textureType==MTLTextureType1D ? @"" : @",c.z";
    if (op==Put) [s appendFormat:@"%@ t.write(v,%@%@);",load,coord,lod];
    else {
        if (op==Get) [s appendFormat:@"%@4 v=t.read(%@%@);",scalar,coord,lod];
        else {
            [s appendString:@"constexpr sampler nearestS(coord::normalized,address::clamp_to_edge,filter::nearest,mip_filter::nearest); float2 q=(float2(p)+0.5f)/float2(n);"];
            if (r->td.textureType==MTLTextureTypeCube) {
                [s appendString:@"float x=q.x*2-1,y=q.y*2-1; float3 d=c.y==0?float3(1,-y,-x):c.y==1?float3(-1,-y,x):c.y==2?float3(x,1,y):c.y==3?float3(x,-1,-y):c.y==4?float3(x,-y,1):float3(-x,-y,-1);"];
                uv=@"d";
            }
            [s appendFormat:@"float4 v=float4(t.sample(nearestS,%@%@));",uv,lod.length?@",level(float(c.z))":@""];
        }
        if (f.pixel==MTLPixelFormatBGRA8Unorm) [s appendString:@"v=v.bgra;"];
        if (f.kind==Normal) [s appendString:@"v=round(clamp(v,0.0f,1.0f)*255.0f);"];
        [s appendFormat:@"a[i]=%s(v.%s);",f.packed,f.channels==1?"x":f.channels==2?"xy":"xyzw"];
    }
    [s appendString:@"}"];
    return s;
}
static id pipeline(Resource *r,U op) {
    NSString *key = [NSString stringWithFormat:@"%lu/%lu/%u",r->f.pixel,r->td.textureType,op];
    if (cache[key]) return cache[key];
    NSError *err = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:shader(r,op) options:nil error:&err];
    require(lib!=nil,err.description);
    id<MTLFunction> fn = [lib newFunctionWithName:@"run"];
    id result;
    if (op==Draw) {
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = [lib newFunctionWithName:@"vs"]; d.fragmentFunction = fn;
        if (r->f.kind==Depth) d.depthAttachmentPixelFormat = r->f.pixel;
        else d.colorAttachments[0].pixelFormat = r->f.pixel;
        result = [dev newRenderPipelineStateWithDescriptor:d error:&err];
    } else result = [dev newComputePipelineStateWithFunction:fn error:&err];
    require(result!=nil,err.description);
    cache[key] = result;
    return result;
}
static void finish(id enc) {
    if (fence) { [enc updateFence:fence]; fenced = YES; }
    [enc endEncoding];
}
static void flush(void) {
    if (compute) { finish(compute); compute=nil; }
}
static void dispatch(Resource *r,Plane p,U width,U op,id<MTLBuffer> b) {
    if (compute) [compute memoryBarrierWithScope:MTLBarrierScopeBuffers|MTLBarrierScopeTextures];
    else {
        compute = [cb computeCommandEncoderWithDispatchType:concurrent?MTLDispatchTypeConcurrent:MTLDispatchTypeSerial];
        require(compute!=nil,@"compute encoder failed");
        if (fenced) [compute waitForFence:fence];
    }
    U args[4] = {r->buf?width:p.row/r->f.bytes,p.z,p.mip,MAX(1,r->td.depth>>p.mip)};
    [compute setComputePipelineState:pipeline(r,op)];
    [compute setBuffer:b offset:p.base atIndex:0];
    [compute setBuffer:r->buf offset:0 atIndex:1];
    [compute setTexture:r->tex atIndex:0];
    [compute setBytes:args length:sizeof args atIndex:2];
    MTLSize grid = r->buf ? MTLSizeMake(MIN(width,256),(width+255)/256,1) : MTLSizeMake(width,p.h,1);
    [compute dispatchThreads:grid threadsPerThreadgroup:MTLSizeMake(8,8,1)];
    if (!grouped) flush();
}
static void render(Resource *r,Plane p,U width,U op,id<MTLBuffer> b,U value) {
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    BOOL depth = r->f.kind==Depth;
    MTLRenderPassAttachmentDescriptor *att;
    if (depth) {
        att = pass.depthAttachment;
        pass.depthAttachment.clearDepth = (value&255)/256.;
    } else {
        att = pass.colorAttachments[0];
        double a[4];
        for (U i=0;i<4;i++) {
            U x=value+59*i;
            a[i]=r->f.kind==Normal ? x&1 : r->f.kind==Word ? x : r->f.kind==UInt8Value ? x&255 : (x&255)/256.;
        }
        BOOL bgra=r->f.pixel==MTLPixelFormatBGRA8Unorm;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(a[bgra?2:0],a[1],a[bgra?0:2],a[3]);
    }
    att.texture=r->tex; att.level=p.mip;
    if (r->td.textureType==MTLTextureType3D) att.depthPlane=p.z; else att.slice=p.z;
    att.loadAction=op==Clear?MTLLoadActionClear:width<p.w?MTLLoadActionLoad:MTLLoadActionDontCare;
    att.storeAction=MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:pass];
    require(e!=nil,@"render encoder failed");
    if (fenced) [e waitForFence:fence beforeStages:MTLRenderStageVertex];
    if (op==Draw) {
        [e setRenderPipelineState:pipeline(r,op)];
        if (depth) {
            MTLDepthStencilDescriptor *d=[MTLDepthStencilDescriptor new];
            d.depthWriteEnabled=YES; d.depthCompareFunction=MTLCompareFunctionAlways;
            id<MTLDepthStencilState> ds=[dev newDepthStencilStateWithDescriptor:d];
            require(ds!=nil,@"depth state failed");
            [e setDepthStencilState:ds];
        }
        U row=p.row/r->f.bytes;
        [e setFragmentBuffer:b offset:p.base atIndex:0];
        [e setFragmentBytes:&row length:4 atIndex:1];
        [e setScissorRect:(MTLScissorRect){0,0,width,p.h}];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
    if (fence) { [e updateFence:fence afterStages:MTLRenderStageFragment]; fenced=YES; }
    [e endEncoding];
}
static void blit(Resource *r,Resource *src,Plane p,U width,U op,id<MTLBuffer> b,U value) {
    id<MTLBlitCommandEncoder> e=[cb blitCommandEncoder];
    require(e!=nil,@"blit encoder failed");
    if (fenced) [e waitForFence:fence];
    if (r->buf) {
        if (op==Fill) [e fillBuffer:r->buf range:NSMakeRange(0,width*4) value:value&255];
        else [e copyFromBuffer:src?src->buf:op==Upload?b:r->buf sourceOffset:0
                      toBuffer:op==Download?b:r->buf destinationOffset:0 size:width*4];
    } else {
        BOOL volume=r->td.textureType==MTLTextureType3D;
        U slice=volume?0:p.z;
        MTLOrigin origin=MTLOriginMake(0,0,volume?p.z:0);
        MTLSize size=MTLSizeMake(width,p.h,1);
        if (src) [e copyFromTexture:src->tex sourceSlice:slice sourceLevel:p.mip sourceOrigin:origin sourceSize:size
                          toTexture:r->tex destinationSlice:slice destinationLevel:p.mip destinationOrigin:origin];
        else if (op==Upload) [e copyFromBuffer:b sourceOffset:p.base sourceBytesPerRow:p.row sourceBytesPerImage:volume?p.row*p.h:0 sourceSize:size
                                     toTexture:r->tex destinationSlice:slice destinationLevel:p.mip destinationOrigin:origin];
        else [e copyFromTexture:r->tex sourceSlice:slice sourceLevel:p.mip sourceOrigin:origin sourceSize:size
                       toBuffer:b destinationOffset:p.base destinationBytesPerRow:p.row destinationBytesPerImage:volume?p.row*p.h:0];
    }
    finish(e);
}
@interface Check : NSObject {
@public
    Resource *resource;
    NSData *expected;
    id<MTLBuffer> output;
    NSString *writer, *reader;
    U step;
}
@end
@implementation Check @end
static void encode(Resource *r,Resource *src,U op,BOOL partial,U step,
                   NSMutableArray<Resource *> *live,NSMutableArray<Check *> *checks) {
    BOOL read=op==Get || op==Sample || op==Download;
    require(!read || r->defined,@"undefined read");
    require(!src || src->defined,@"undefined copy");
    if (op>Sample) flush();
    id<MTLBuffer> b = op==Clear || op==Fill || src ? nil : shared(r->size);
    if (read) {
        Check *c=[Check new];
        c->resource=r; c->expected=[r->model copy]; c->output=b;
        c->writer=r->writer; c->reader=names[op]; c->step=step;
        [checks addObject:c];
    }
    U salt=hashValue(step);
    if (src) [r->model setData:src->model];
    for (U j=0;j<(partial?1:r->count);j++) {
        Plane p=r->planes[j];
        U width=partial ? 1+pick(p.w-1) : p.w;
        U value=hashValue(salt+j);
        // Keep integer clears exact even through a float conversion.
        if (op==Clear && r->f.kind==Word) value &= 0xffff;
        if (!read && !src) {
            for (U y=0;y<p.h;y++) {
                uint8_t *row=(uint8_t *)r->model.mutableBytes+p.base+y*p.row;
                if (op==Fill) memset(row,value&255,width*4);
                else for (U x=0;x<width;x++)
                    pack(row+x*r->f.bytes,r->f,op==Clear?value:hashValue(salt+p.base+y*p.w+x));
            }
            if (b) memcpy((char *)b.contents+p.base,(char *)r->model.bytes+p.base,p.row*p.h);
        }
        if (op<=Sample) dispatch(r,p,width,op,b);
        else if (op<=Clear) render(r,p,width,op,b,value);
        else blit(r,src,p,width,op,b,value);
    }
    if (!read) wrote(live,r,!partial,names[op]);
}
static U writerFor(Resource *r,BOOL partial) {
    if (r->buf) { U choices[]={Put,Upload,Fill}; return choices[pick(3)]; }
    U choices[4], n=0;
    if (r->f.kind!=Depth) choices[n++]=Upload;
    if (r->td.usage&MTLTextureUsageShaderWrite) choices[n++]=Put;
    if (r->td.usage&MTLTextureUsageRenderTarget) {
        choices[n++]=Draw;
        if (!partial) choices[n++]=Clear;
    }
    return choices[pick(n)];
}
static U readerFor(Resource *r) {
    if (r->f.kind==Depth) return Sample;
    if (r->buf || r->f.kind==Word || r->f.kind==UInt8Value) return pick(2)?Get:Download;
    U choices[]={Get,Sample,Download};
    return choices[pick(3)];
}
static BOOL compare(Seed seed,NSArray<Check *> *checks,NSString *sync) {
    BOOL wrong=NO;
    for (Check *c in checks) {
        Resource *r=c->resource;
        for (U j=0;j<r->count;j++) {
            Plane p=r->planes[j];
            for (U y=0;y<p.h;y++) {
                U i=p.base+y*p.row, n=p.w*r->f.bytes;
                const uint8_t *a=(const uint8_t *)c->output.contents+i, *b=(const uint8_t *)c->expected.bytes+i;
                if (!memcmp(a,b,n) || wrong) continue;
                U x=0;
                while (a[x]==b[x]) x++;
                printf("seed=%llu step=%u %s writer=%s reader=%s sync=%s mip=%u slice=%u y=%u x=%u byte=%u got=%02x want=%02x\n",
                    seed,c->step,r.description.UTF8String,c->writer.UTF8String,c->reader.UTF8String,sync.UTF8String,
                    p.mip,p.z,y,x/r->f.bytes,x,a[x],b[x]);
                wrong=YES;
            }
        }
    }
    return wrong;
}
static BOOL chain(Seed seed,U limit,Seed *total) {
    state=seed;
    MTLHeapDescriptor *d=[MTLHeapDescriptor new];
    d.size=64<<20; d.storageMode=MTLStorageModePrivate;
    d.type=pick(2)?MTLHeapTypeAutomatic:MTLHeapTypePlacement;
    BOOL tracked=pick(2);
    d.hazardTrackingMode=tracked?MTLHazardTrackingModeTracked:MTLHazardTrackingModeUntracked;
    heap=[dev newHeapWithDescriptor:d];
    fence=tracked?nil:[dev newFence]; fenced=NO;
    require(heap && (tracked || fence),@"heap or fence failed");
    grouped=pick(2); concurrent=grouped && pick(2);
    U buffers=1+pick(3), steps=12+pick(29);
    NSString *sync=[NSString stringWithFormat:@"%@/%@/%@/%uCB",d.type==MTLHeapTypePlacement?@"placement":@"auto",
        tracked?@"tracked":@"fence",grouped?(concurrent?@"concurrent-barrier":@"serial-barrier"):@"separate",buffers];
    NSMutableArray<Resource *> *live=[NSMutableArray array];
    NSMutableArray<Check *> *checks=[NSMutableArray array];
    Resource *r=nil,*reuse=nil,*src=nil;
    enum {Create,Write,Part,Read,Clone,Transfer,Release} action=Create;
    for (U step=1;step<=steps && step<=limit;step++) {
        if (!cb) { cb=[queue commandBuffer]; require(cb!=nil,@"command buffer failed"); }
        NSString *label;
        if (action==Create || action==Clone) {
            src=action==Clone?r:nil;
            r=allocate(src,reuse); [live addObject:r];
            label=@"create"; action=src?Transfer:Write;
        } else if (action==Release) {
            flush();
            Resource *old=live.firstObject;
            if (d.type==MTLHeapTypeAutomatic) [old->buf ?: (id)old->tex makeAliasable];
            // Command buffers retain encoded resources until completion.
            old->buf=nil; old->tex=nil;
            [live removeObjectAtIndex:0]; reuse=old;
            label=@"release"; r=old;
            action=live.count?Release:Create;
        } else {
            BOOL part=action==Part;
            U op=action==Read?readerFor(r):action==Transfer?Copy:writerFor(r,part);
            label=part?[names[op] stringByAppendingString:@"-partial"]:names[op];
            encode(r,src,op,part,step,live,checks);
            src=nil;
            if (action==Read) {
                if (live.count==1 && steps-step>=3 && r->f.kind!=Depth && !pick(4)) action=Clone;
                else if (live.count==1 && d.type==MTLHeapTypePlacement && !pick(3)) { reuse=r; action=Create; }
                else action=Release;
            } else if (action==Write && r->planes[0].w>1 && steps-step>=2 && !pick(3)) action=Part;
            else if (action!=Transfer && checks.count && steps-step>=4 && !pick(4)) action=Release;
            else action=Read;
        }
        if (verbose) printf("seed=%llu step=%u %s %s %s\n",seed,step,sync.UTF8String,label.UTF8String,r.description.UTF8String);
        if (step==limit || step*buffers/steps!=(step-1)*buffers/steps) {
            flush(); [cb commit]; [cb waitUntilCompleted];
            require(!cb.error && cb.status==MTLCommandBufferStatusCompleted,cb.error.description ?: @"command failed");
            cb=nil; fenced=NO;
        }
    }
    *total+=checks.count;
    BOOL wrong=compare(seed,checks,sync);
    heap=nil; fence=nil;
    return wrong;
}
static Seed number(const char *s) {
    char *end;
    errno=0;
    Seed n=strtoull(s,&end,10);
    require(!errno && *s>='0' && *s<='9' && !*end,@"invalid number");
    return n;
}
int main(int argc,char **argv) { @autoreleasepool {
    // heap_random [first seed] [number of seeds]
    Seed first=argc>1?number(argv[1]):1, count=argc>2?number(argv[2]):120, checks=0, wrong=0;
    Seed limit=getenv("ONLY_STEPS")?number(getenv("ONLY_STEPS")):40;
    verbose=getenv("VERBOSE") && !strcmp(getenv("VERBOSE"),"1");
    dev=MTLCreateSystemDefaultDevice(); queue=[dev newCommandQueue];
    require(queue!=nil,@"no Metal queue");
    cache=[NSMutableDictionary dictionary];
    for (Seed i=0;i<count;i++) @autoreleasepool {
        wrong+=chain(first+i,MIN(limit,40),&checks);
    }
    printf("%s random heaps: %llu seeds, %llu checks, %llu wrong\nDONE\n",wrong?"FAIL":"PASS",count,checks,wrong);
    return wrong!=0;
} }
#endif

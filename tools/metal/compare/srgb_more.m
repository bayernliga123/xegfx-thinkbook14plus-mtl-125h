#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#include <math.h>
#include <unistd.h>

typedef uint8_t Pixel __attribute__((ext_vector_type(4)));
typedef float Color __attribute__((ext_vector_type(4)));
typedef struct { Pixel linear, srgb; } Samples;
typedef struct { unsigned w, h, depth, pitch, offset; } Level; // pitch and offset in pixels
typedef struct { unsigned x, y, w, h, z, count, seed, pad; } Region;
typedef struct { int wrong; char first[320]; } Result;

@interface Image : NSObject {
@public
    unsigned levels, slices, pixels;
    Level mip[3];
    BOOL bgra;
    NSMutableData *expected;
    id<MTLTexture> texture;
    id<MTLBuffer> raw, sampled;
}
@end
@implementation Image
@end

static double encode(double x) {
    return x <= 0.0031308 ? 12.92*x : 1.055*pow(x, 1/2.4) - 0.055;
}
static double decode(double x) {
    return x <= 0.04045 ? x/12.92 : pow((x+0.055)/1.055, 2.4);
}
static uint8_t byte(double x) { return (uint8_t)lround(255*fmax(0, fmin(x, 1))); }
static Pixel swapRB(Pixel p, BOOL bgra) {
    return bgra ? (Pixel){p[2],p[1],p[0],p[3]} : p;
}
static Pixel pack(Color c, BOOL srgb, BOOL bgra) {
    Pixel p;
    for (int i=0; i<4; i++) p[i] = byte(srgb && i<3 ? encode(c[i]) : c[i]);
    return swapRB(p,bgra);
}
static Color unpack(Pixel p, BOOL srgb, BOOL bgra) {
    p = swapRB(p,bgra);
    Color c;
    for (int i=0; i<4; i++) c[i] = srgb && i<3 ? decode(p[i]/255.) : p[i]/255.;
    return c;
}
#define VALUES -0.25f,0.f,0.00312f,0.00314f,0.0404f,0.0405f,0.125f,0.25f,0.5f,0.75f,1.f,1.25f
static Color color(unsigned x, unsigned y, unsigned z, unsigned seed) {
    static const float v[] = {VALUES};
    unsigned i = (x + 5*y + 7*z + seed)%12;
    return (Color){v[i],v[(i+4)%12],v[(i+8)%12],v[(i+6)%12]};
}
static unsigned at(Level m, unsigned x, unsigned y, unsigned plane) {
    return m.offset + (plane*m.h + y)*m.pitch + x;
}
static Image *modelImage(unsigned w, unsigned h, unsigned depth, unsigned slices,
                         unsigned levels, BOOL bgra, unsigned seed) {
    Image *a = [Image new];
    a->levels = levels;
    a->slices = slices;
    a->bgra = bgra;
    for (unsigned l=0; l<levels; l++) {
        Level m = {MAX(w>>l,1u),MAX(h>>l,1u),MAX(depth>>l,1u),0,a->pixels};
        m.pitch = (m.w+63)&~63u;
        a->mip[l] = m;
        a->pixels += m.pitch*m.h*m.depth*slices;
    }
    a->expected = [NSMutableData dataWithLength:a->pixels*sizeof(Pixel)];
    Pixel *p = a->expected.mutableBytes;
    for (unsigned l=0; l<levels; l++) {
        Level m = a->mip[l];
        for (unsigned z=0; z<slices*m.depth; z++)
            for (unsigned y=0; y<m.h; y++)
                for (unsigned x=0; x<m.w; x++) {
                    unsigned k = 13*x + 19*y + 37*l + 53*z + 29*seed + 31*(x>>8) + 61*(y>>8);
                    p[at(m,x,y,z)] = (Pixel){k,3*k+y,5*k+x,7*k+11};
                }
    }
    return a;
}
static void paint(Image *a, unsigned l, unsigned base, Region r, BOOL srgb) {
    Pixel *p = a->expected.mutableBytes;
    for (unsigned z=0; z<r.count; z++)
        for (unsigned y=0; y<r.h; y++)
            for (unsigned x=0; x<r.w; x++)
                p[at(a->mip[l],r.x+x,r.y+y,base+r.z+z)] = pack(color(x,y,z,r.seed),srgb,a->bgra);
}
static BOOL differs(Pixel a, Pixel b) {
    for (int i=0; i<4; i++) if (abs(a[i]-b[i])>1) return YES;
    return NO;
}
static void compare(Image *a, const Pixel *raw, const Samples *samples, int object, Result *result) {
    const Pixel *p = a->expected.bytes;
    for (unsigned l=0; l<a->levels; l++) {
        Level m = a->mip[l];
        for (unsigned z=0; z<m.depth*a->slices; z++)
            for (unsigned y=0; y<m.h; y++)
                for (unsigned x=0; x<m.w; x++) {
                    unsigned i = at(m,x,y,z);
                    Pixel want = p[i], got = raw[i];
                    const char *path = "blit";
                    if (!differs(want,got)) {
                        path = "linear";
                        want = swapRB(p[i],a->bgra);
                        got = samples[i].linear;
                        if (!differs(want,got)) {
                            path = "sRGB";
                            want = pack(unpack(raw[i],YES,a->bgra),NO,NO);   // of the byte that is stored: the curve would stretch its tolerance
                            got = samples[i].srgb;
                            if (!differs(want,got)) continue;
                        }
                    }
                    if (result->wrong++ == 0)
                        snprintf(result->first,sizeof result->first,
                            "texture %d %s level %u slice %u xyz %u,%u,%u expected %u,%u,%u,%u real %u,%u,%u,%u",
                            object,path,l,z/m.depth,x,y,z%m.depth,want[0],want[1],want[2],want[3],
                            got[0],got[1],got[2],got[3]);
                }
    }
}

static int model(void) {
    const struct { double linear; int code; } pairs[] = {
        {0,0},{0.0031308,10},{0.04045,57},{0.18,118},{0.25,137},{0.5,188},{0.75,225},{1,255}
    };
    for (int i=0; i<sizeof pairs/sizeof *pairs; i++)
        if (byte(encode(pairs[i].linear)) != pairs[i].code ||
            fabs(decode(pairs[i].code/255.)-pairs[i].linear)>0.005) return puts("FAIL curve"),1;
    if (fabs(decode(0.04045)-0.003130805)>1e-8 ||
        differs(pack((Color){-1,.25,.5,1.5},YES,YES),(Pixel){188,137,0,255}) ||
        pack((Color){0,0,0,.5},YES,NO)[3]!=128) return puts("FAIL channels"),1;
    for (unsigned i=0; i<12; i++) {
        Color f = color(i,0,0,0), h = f;
        for (int j=0; j<4; j++) h[j] = (_Float16)f[j];
        for (int s=0; s<2; s++) {
            Pixel fp = pack(f,s,NO), hp = pack(h,s,NO);
            if (memcmp(&fp,&hp,4)) return puts("FAIL half palette"),1;
        }
    }
    puts("PASS curve, clamp, BGRA, alpha and half palette");
    Image *a = modelImage(23,45,1,5,3,YES,1);
    Region r = {1,2,8,12,0,1,3};
    paint(a,1,1,r,YES);
    const char *names[] = {"control","dropped write","missing encoding","double encoding",
                           "wrong level","wrong slice","linear sample","sRGB sample"};
    for (int k=0; k<8; k++) {
        Image *b = modelImage(23,45,1,5,3,YES,1);
        if (k!=1) paint(b,k==4?0:1,k==5?0:1,r,k!=2);
        Pixel *raw = b->expected.mutableBytes;
        NSMutableData *data = [NSMutableData dataWithLength:b->pixels*sizeof(Samples)];
        Samples *s = data.mutableBytes;
        if (k==3) {
            for (unsigned y=0; y<r.h; y++)
                for (unsigned x=0; x<r.w; x++) {
                    unsigned i = at(b->mip[1],r.x+x,r.y+y,1);
                    raw[i] = pack(unpack(raw[i],NO,YES),YES,YES);
                }
        }
        for (unsigned i=0; i<b->pixels; i++) {
            s[i].linear = swapRB(raw[i],YES);
            s[i].srgb = pack(unpack(raw[i],YES,YES),NO,NO);
        }
        if (k==6) s[0].linear[0] ^= 128;
        if (k==7) s[0].srgb[1] ^= 128;
        Result result = {0};
        compare(a,raw,s,0,&result);
        const int counts[] = {0,96,96,96,192,192,1,1};
        if (result.wrong!=counts[k]) return printf("FAIL %s\n",names[k]),1;
        printf("PASS %s (%d wrong texels)\n",names[k],result.wrong);
    }
    return 0;
}


typedef id<MTLTexture> Tex;
typedef id<MTLBuffer> Buffer;
typedef id<MTLCommandBuffer> Command;
typedef id<MTLComputeCommandEncoder> Compute;
typedef id<MTLComputePipelineState> Pipeline;
static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLLibrary> library;
static NSMutableDictionary<NSString *,Pipeline> *pipelines;

#define STRINGIFY(...) #__VA_ARGS__
#define MSL(...) STRINGIFY(__VA_ARGS__)
static NSString *source = @"#include <metal_stdlib>\n" MSL(
    using namespace metal;
    constant float values[] = {VALUES};
    struct Region { uint x,y,w,h,z,count,seed,pad; };
    float4 color(uint3 p, uint seed) {
        uint i = (p.x+5*p.y+7*p.z+seed)%12;
        return float4(values[i],values[(i+4)%12],values[(i+8)%12],values[(i+6)%12]);
    }
    uint inside(uint3 p, constant Region &r) { return all(p < uint3(r.w,r.h,r.count)); }
    uint2 xy(uint3 p, constant Region &r) { return p.xy + uint2(r.x,r.y); }
    kernel void put2(texture2d<float,access::write> t [[texture(0)]],
                     constant Region &r [[buffer(1)]], uint3 p [[thread_position_in_grid]]) {
        if (inside(p,r)) t.write(color(p,r.seed),xy(p,r));
    }
    kernel void putA(texture2d_array<float,access::write> t [[texture(0)]],
                     constant Region &r [[buffer(1)]], uint3 p [[thread_position_in_grid]]) {
        if (inside(p,r)) t.write(color(p,r.seed),xy(p,r),r.z+p.z);
    }
    kernel void put3(texture3d<float,access::write> t [[texture(0)]],
                     constant Region &r [[buffer(1)]], uint3 p [[thread_position_in_grid]]) {
        if (inside(p,r)) t.write(color(p,r.seed),uint3(xy(p,r),r.z+p.z));
    }
    struct Samples { uchar4 lin, enc; };
    constexpr sampler pointSampler(coord::normalized, filter::nearest, mip_filter::nearest,
                                    address::clamp_to_edge);
    void recordSample(device Samples *out, uint3 p, constant Region &r, float4 a, float4 b) {
        uint i = r.x + (p.z*r.h+p.y)*r.y+p.x;
        out[i].lin = uchar4(round(saturate(a)*255.f));
        out[i].enc = uchar4(round(saturate(b)*255.f));
    }
    kernel void get2(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]],
                     device Samples *out [[buffer(0)]], constant Region &r [[buffer(1)]],
                     uint3 p [[thread_position_in_grid]]) {
        if (!inside(p,r)) return;
        float2 uv = (float2(p.xy)+0.5f)/float2(r.w,r.h);
        recordSample(out,p,r,a.sample(pointSampler,uv,level(float(r.z))),
                             b.sample(pointSampler,uv,level(float(r.z))));
    }
    kernel void getA(texture2d_array<float> a [[texture(0)]], texture2d_array<float> b [[texture(1)]],
                     device Samples *out [[buffer(0)]], constant Region &r [[buffer(1)]],
                     uint3 p [[thread_position_in_grid]]) {
        if (!inside(p,r)) return;
        float2 uv = (float2(p.xy)+0.5f)/float2(r.w,r.h);
        recordSample(out,p,r,a.sample(pointSampler,uv,p.z,level(float(r.z))),
                             b.sample(pointSampler,uv,p.z,level(float(r.z))));
    }
    kernel void get3(texture3d<float> a [[texture(0)]], texture3d<float> b [[texture(1)]],
                     device Samples *out [[buffer(0)]], constant Region &r [[buffer(1)]],
                     uint3 p [[thread_position_in_grid]]) {
        if (!inside(p,r)) return;
        float3 uv = (float3(p)+0.5f)/float3(r.w,r.h,r.count);
        recordSample(out,p,r,a.sample(pointSampler,uv,level(float(r.z))),
                             b.sample(pointSampler,uv,level(float(r.z))));
    }
    kernel void putHalf(texture2d<half,access::write> t [[texture(0)]],
                        constant Region &r [[buffer(1)]], uint3 p [[thread_position_in_grid]]) {
        if (!inside(p,r)) return;
        half4 v = half4(color(p,r.seed));
        t.write(v,xy(p,r));
    }
    kernel void putTriple(texture2d<float,access::write> t [[texture(0)]],
                          constant Region &r [[buffer(1)]], uint3 p [[thread_position_in_grid]]) {
        if (!inside(p,r)) return;
        float4 v = color(p,r.seed);
        float3 rgb = v.rgb;
        t.write(float4(rgb,v.a),xy(p,r));
    }
);

static NSString *argSource = @MSL(
    struct Args { texture2d<float,access::write> target [[id(0)]]; };
    kernel void putArg(constant Args &args [[buffer(0)]], constant Region &r [[buffer(1)]],
                       uint3 p [[thread_position_in_grid]]) {
        if (inside(p,r)) args.target.write(color(p,r.seed),xy(p,r));
    }
);
static NSString *indexedSource = @MSL(
    kernel void indexed(array<texture2d<float,access::write>,8> targets [[texture(0)]],
                        constant uint *indices [[buffer(0)]], uint3 g [[threadgroup_position_in_grid]],
                        uint3 p [[thread_position_in_threadgroup]]) {
        uint i = g.y*8+g.x;
        targets[indices[i]].write(color(p,i),g.xy*8u+p.xy+uint2(2,3));
    }
);
static NSString *rwSource = @MSL(
    kernel void changeFloat(texture2d<float,access::read_write> t [[texture(0)]],
                            constant Region &r [[buffer(1)]], uint3 p [[thread_position_in_grid]]) {
        if (!inside(p,r)) return;
        float4 v = t.read(xy(p,r));
        t.write(1.f-v.brga,xy(p,r));
    }
    kernel void changeHalf(texture2d<half,access::read_write> t [[texture(0)]],
                           constant Region &r [[buffer(1)]], uint3 p [[thread_position_in_grid]]) {
        if (!inside(p,r)) return;
        half4 v = t.read(xy(p,r));
        t.write(half(1)-v.brga,xy(p,r));
    }
);
static NSString *renderSource = @MSL(
    vertex float4 triangle(uint i [[vertex_id]]) {
        return float4(i==1 ? 3.f : -1.f, i==2 ? 3.f : -1.f, 0.f, 1.f);
    }
    fragment float4 pattern(float4 pos [[position]], constant Region &r [[buffer(0)]]) {
        return color(uint3(uint2(pos.xy)-uint2(r.x,r.y),0),r.seed);
    }
    fragment float4 sampleImage(float4 pos [[position]], texture2d<float> src [[texture(0)]]) {
        float2 size = float2(src.get_width(),src.get_height());
        return src.sample(pointSampler,pos.xy/size,level(0.f));
    }
);

static void fail(NSString *reason) __attribute__((noreturn));
static void fail(NSString *reason) { @throw [NSException exceptionWithName:@"FAIL" reason:reason userInfo:nil]; }
static Pipeline pipeline(NSString *name) {
    Pipeline ps = pipelines[name];
    if (!ps) {
        NSError *error = nil;
        id<MTLFunction> fn = [library newFunctionWithName:name];
        if (!fn) fail(name);
        ps = [device newComputePipelineStateWithFunction:fn error:&error];
        if (!ps) fail(error.localizedDescription ?: name);
        pipelines[name] = ps;
    }
    return ps;
}
static Buffer buffer(NSUInteger size) {
    if (!size || size>16*1024*1024 || size>device.maxBufferLength) fail(@"invalid buffer size");
    Buffer b = [device newBufferWithLength:size options:MTLResourceStorageModeShared];
    if (!b) fail(@"buffer allocation");
    return b;
}
static MTLPixelFormat format(BOOL bgra, BOOL srgb) {
    if (bgra) return srgb ? MTLPixelFormatBGRA8Unorm_sRGB : MTLPixelFormatBGRA8Unorm;
    return srgb ? MTLPixelFormatRGBA8Unorm_sRGB : MTLPixelFormatRGBA8Unorm;
}
static MTLTextureDescriptor *descriptor(MTLTextureType type, unsigned w, unsigned h,
                                        unsigned levels, BOOL bgra, BOOL srgb) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format(bgra,srgb)
        width:w height:h mipmapped:NO];
    d.textureType = type;
    if (type==MTLTextureType2DArray) d.arrayLength = 5;
    if (type==MTLTextureType3D) d.depth = 9;
    d.mipmapLevelCount = levels;
    d.storageMode = MTLStorageModePrivate;
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsagePixelFormatView;
    return d;
}
static MTLTextureType viewType(Image *a) {
    return a->slices>1 ? MTLTextureType2DArray : a->texture.textureType;
}
static Tex view(Image *a, BOOL srgb, unsigned l, unsigned levels, unsigned base, unsigned slices) {
    Tex t = [a->texture newTextureViewWithPixelFormat:format(a->bgra,srgb) textureType:viewType(a)
              levels:NSMakeRange(l,levels) slices:NSMakeRange(base,slices)];
    if (!t) fail(@"texture view");
    return t;
}
static void blit(Command cb, Image *a, Buffer data, BOOL upload) {
    id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
    if (!b) fail(@"blit encoder");
    for (unsigned l=0; l<a->levels; l++) {
        Level m = a->mip[l];
        MTLSize size = MTLSizeMake(m.w,m.h,m.depth);
        unsigned row = m.pitch*4, image = a->texture.textureType==MTLTextureType3D ? row*m.h : 0;
        for (unsigned s=0; s<a->slices; s++) {
            unsigned offset = at(m,0,0,s)*4;
            if (upload) [b copyFromBuffer:data sourceOffset:offset sourceBytesPerRow:row
                sourceBytesPerImage:image sourceSize:size toTexture:a->texture destinationSlice:s
                destinationLevel:l destinationOrigin:MTLOriginMake(0,0,0)];
            else [b copyFromTexture:a->texture sourceSlice:s sourceLevel:l sourceOrigin:MTLOriginMake(0,0,0)
                sourceSize:size toBuffer:data destinationOffset:offset destinationBytesPerRow:row
                destinationBytesPerImage:image];
        }
    }
    [b endEncoding];
}
static Image *fill(Command cb, Tex t, unsigned seed) {
    if (!t) fail(@"texture allocation");
    BOOL bgra = t.pixelFormat==format(YES,NO) || t.pixelFormat==format(YES,YES);
    Image *a = modelImage((unsigned)t.width,(unsigned)t.height,(unsigned)t.depth,
        t.textureType==MTLTextureTypeCube ? 6 : (unsigned)t.arrayLength,(unsigned)t.mipmapLevelCount,bgra,seed);
    a->texture = t;
    Buffer data = buffer(a->expected.length);
    memcpy(data.contents,a->expected.bytes,a->expected.length);
    blit(cb,a,data,YES);
    return a;
}
static MTLSize groups(Region r) { return MTLSizeMake((r.w+7)/8,(r.h+7)/8,r.count); }
static void dispatchRegion(Compute c, Region r) {
    [c setBytes:&r length:sizeof r atIndex:1];
    [c dispatchThreadgroups:groups(r) threadsPerThreadgroup:MTLSizeMake(8,8,1)];
}
static void readback(Command cb, Image *a) {
    a->raw = buffer(a->expected.length);
    a->sampled = buffer(a->pixels*sizeof(Samples));
    blit(cb,a,a->raw,NO);
    Compute c = [cb computeCommandEncoder];
    if (!c) fail(@"sample encoder");
    [c setComputePipelineState:pipeline(a->slices>1 ? @"getA" :
        viewType(a)==MTLTextureType3D ? @"get3" : @"get2")];
    [c setTexture:view(a,NO,0,a->levels,0,a->slices) atIndex:0];
    [c setTexture:view(a,YES,0,a->levels,0,a->slices) atIndex:1];
    [c setBuffer:a->sampled offset:0 atIndex:0];
    for (unsigned l=0; l<a->levels; l++) {
        Level m = a->mip[l];
        dispatchRegion(c,(Region){m.offset,m.pitch,m.w,m.h,l,m.depth*a->slices});
    }
    [c endEncoding];
}
static void waitSignal(dispatch_semaphore_t signal) {
    if (dispatch_semaphore_wait(signal,dispatch_time(DISPATCH_TIME_NOW,20*NSEC_PER_SEC)))
        @throw [NSException exceptionWithName:@"Timeout" reason:@"20 s timeout" userInfo:nil];
}
static void submit(Command cb) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [cb addCompletedHandler:^(Command command) { dispatch_semaphore_signal(done); }];
    [cb commit];
    waitSignal(done);
    if (cb.status!=MTLCommandBufferStatusCompleted) fail(cb.error.localizedDescription ?: @"command failed");
}
static void finish(Command cb, NSArray<Image *> *images, Result *result) {
    for (Image *a in images) readback(cb,a);
    submit(cb);
    int index = 0;
    for (Image *a in images) compare(a,a->raw.contents,a->sampled.contents,index++,result);
}
static void direct(Command cb, Pipeline ps, Tex t, Region r) {
    Compute c = [cb computeCommandEncoder];
    if (!c) fail(@"write encoder");
    [c setComputePipelineState:ps];
    [c setTexture:t atIndex:0];
    dispatchRegion(c,r);
    [c endEncoding];
}
static void basic(Tex t, BOOL srgb, unsigned l, Result *result) {
    Command cb = [queue commandBuffer];
    Image *a = fill(cb,t,1);
    Level m = a->mip[l];
    unsigned base = a->slices>1 ? 1 : 0;
    unsigned count = base ? 3 : 1;
    Region r = {1,2,m.w-3,m.h-4,m.depth>1 ? 1u : 0u,m.depth>1 ? m.depth-2 : count,2};
    Tex w = view(a,srgb,l,1,base,count);
    direct(cb,pipeline(base ? @"putA" : m.depth>1 ? @"put3" : @"put2"),w,r);
    paint(a,l,base,r,srgb);
    finish(cb,@[a],result);
}

static int group, cases, wrong, skipped, lines;
static BOOL timedOut;
static void test(NSString *name, void (^run)(Result *)) {
    if (timedOut) return;
    @autoreleasepool {
        Result result = {0};
        @try {
            run(&result);
        } @catch (NSException *e) {
            BOOL omit = [e.name isEqualToString:@"SKIP"];
            if (omit) skipped++;
            else { cases++; wrong++; }
            timedOut = [e.name isEqualToString:@"Timeout"];
            if (lines++<6)
                printf("GROUP %d %s %s: %s\n",group,name.UTF8String,omit?"SKIP":"FAIL",
                       [e.reason componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet].firstObject.UTF8String);
            return;
        }
        cases++;
        if (result.wrong) {
            wrong++;
            if (lines++<6) printf("GROUP %d %s FAIL: %s, %d wrong texels\n",
                                  group,name.UTF8String,result.first,result.wrong);
        }
    }
}
static void shapes(void) {
    const MTLTextureType types[] = {MTLTextureType2D,MTLTextureType2DArray,MTLTextureType3D,MTLTextureTypeCube};
    const char *names[] = {"2D","array","3D","cube"};
    for (int i=0; i<4; i++) for (unsigned levels=1; levels<=3; levels+=2) {
        BOOL large = i==0 && levels==3;
        unsigned w = large ? 535 : 23, h = large ? 527 : 45;
        if (i==3) h = w;
        MTLTextureDescriptor *d = descriptor(types[i],w,h,levels,NO,NO);
        test([NSString stringWithFormat:@"%s-%ux%u-%umip",names[i],w,h,levels],^(Result *r) {
            basic([device newTextureWithDescriptor:d],YES,levels==3,r);
        });
    }
}
static void skip(NSString *reason) __attribute__((noreturn));
static void skip(NSString *reason) { @throw [NSException exceptionWithName:@"SKIP" reason:reason userInfo:nil]; }
static BOOL appleGPU(void) { return [device supportsFamily:MTLGPUFamilyApple1]; }
static BOOL mac2(void) { return [device supportsFamily:MTLGPUFamilyMac2]; }

static void storage(void) {
    test(@"private",^(Result *r) {
        basic([device newTextureWithDescriptor:descriptor(MTLTextureType2D,23,45,1,NO,YES)],YES,0,r);
    });
    test(@"shared",^(Result *r) {
        if (!appleGPU()) skip(@"shared standalone textures require Apple GPU on macOS");
        MTLTextureDescriptor *d = descriptor(MTLTextureType2D,23,45,1,NO,NO);
        d.storageMode = MTLStorageModeShared;
        basic([device newTextureWithDescriptor:d],YES,0,r);
    });
    for (int placement=0; placement<2; placement++) test(placement ? @"placement-reuse" : @"automatic",^(Result *r) {
        if (!mac2() && !appleGPU()) skip(@"requires Mac2 or Apple GPU heap support");
        MTLTextureDescriptor *d = descriptor(MTLTextureType2D,67,45,1,NO,NO);
        MTLSizeAndAlign sa = [device heapTextureSizeAndAlignWithDescriptor:d];
        if (!sa.align || !sa.size || sa.size>16*1024*1024 || sa.align>16*1024*1024)
            skip(@"unsupported heap size or alignment");
        MTLHeapDescriptor *hd = [MTLHeapDescriptor new];
        hd.type = placement ? MTLHeapTypePlacement : MTLHeapTypeAutomatic;
        hd.storageMode = d.storageMode;
        hd.hazardTrackingMode = MTLHazardTrackingModeTracked;
        hd.size = (sa.size+sa.align-1)/sa.align*sa.align;
        id<MTLHeap> heap = [device newHeapWithDescriptor:hd];
        if (!heap || heap.size<sa.size || (!placement && [heap maxAvailableSizeWithAlignment:sa.align]<sa.size))
            skip(@"insufficient aligned heap space");
        Tex first = placement ? [heap newTextureWithDescriptor:d offset:0] : [heap newTextureWithDescriptor:d];
        basic(first,YES,0,r);
        // Completion and verification precede aliasing. Never access first again.
        if (placement) basic([heap newTextureWithDescriptor:d offset:0],NO,0,r);
    });
    test(@"IOSurface-BGRA",^(Result *r) {
        MTLTextureDescriptor *d = descriptor(MTLTextureType2D,64,45,1,YES,NO);
        d.storageMode = appleGPU() ? MTLStorageModeShared : MTLStorageModeManaged;
        NSDictionary *props = @{(__bridge NSString *)kIOSurfaceWidth:@(d.width),
            (__bridge NSString *)kIOSurfaceHeight:@(d.height), (__bridge NSString *)kIOSurfaceBytesPerElement:@4,
            (__bridge NSString *)kIOSurfaceBytesPerRow:@(IOSurfaceAlignProperty(kIOSurfaceBytesPerRow,d.width*4)),
            (__bridge NSString *)kIOSurfacePixelFormat:@((uint32_t)'BGRA')};
        IOSurfaceRef surface = IOSurfaceCreate((__bridge CFDictionaryRef)props);
        if (!surface) skip(@"IOSurfaceCreate unavailable");
        Tex t = [device newTextureWithDescriptor:d iosurface:surface plane:0];
        CFRelease(surface);
        if (!t) skip(@"BGRA IOSurface texture unavailable");
        basic(t,YES,0,r);
    });
    test(@"buffer-linear",^(Result *r) {
        MTLTextureDescriptor *d = descriptor(MTLTextureType2D,23,45,1,NO,NO);
        d.storageMode = MTLStorageModeShared;
        NSUInteger align = [device minimumLinearTextureAlignmentForPixelFormat:d.pixelFormat];
        if (!align || align>16*1024*1024/d.height) skip(@"unsupported linear texture alignment");
        NSUInteger row = (4*d.width+align-1)/align*align;
        Buffer backing = buffer(row*d.height);
        Tex t = [backing newTextureWithDescriptor:d offset:0 bytesPerRow:row];
        if (!t) skip(@"buffer-backed RGBA8 unavailable");
        basic(t,YES,0,r);
    });
}
static void formats(void) {
    const char *names[] = {"linear","sRGB","parent"};
    for (int b=0; b<2; b++) for (int p=0; p<2; p++) for (int v=0; v<3; v++) {
        NSString *name = [NSString stringWithFormat:@"%s-%s-%s",b?"BGRA":"RGBA",names[p],names[v]];
        test(name,^(Result *r) {
            Tex t = [device newTextureWithDescriptor:descriptor(MTLTextureType2D,23,45,1,b,p)];
            if (v<2) basic(t,v,0,r);
            else {
                Command cb = [queue commandBuffer];
                Image *a = fill(cb,t,2);
                Region rect = {2,3,19,39,0,1,0};
                direct(cb,pipeline(@"put2"),t,rect);
                paint(a,0,0,rect,p);
                finish(cb,@[a],r);
            }
        });
    }
}
static void accessTests(void) {
    NSArray *names = @[@"put2",@"putHalf",@"putTriple",@"changeFloat",@"changeHalf"];
    for (int i=(int)names.count-1; i>=0; i--) for (int s=0; s<2; s++) {
        NSString *fn = names[i];
        test([fn stringByAppendingString:s ? @"-sRGB" : @"-linear"],^(Result *result) {
            BOOL rw = i>=3;
            if (rw && device.readWriteTextureSupport!=MTLReadWriteTextureTier2)
                skip(@"RGBA8 read_write needs tier 2");
            if (rw && s) skip(@"RGBA8Unorm_sRGB outside tier 2 read_write format list");
            Command cb = [queue commandBuffer];
            Tex t = [device newTextureWithDescriptor:descriptor(MTLTextureType2D,23,45,1,NO,!s)];
            Image *a = fill(cb,t,4);
            Region r = {2,2,18,40,0,1,4};
            direct(cb,pipeline(fn),view(a,s,0,1,0,1),r);
            if (rw) {
                Pixel *p = a->expected.mutableBytes;
                for (unsigned y=r.y; y<r.y+r.h; y++) for (unsigned x=r.x; x<r.x+r.w; x++) {
                    unsigned j = at(a->mip[0],x,y,0);
                    Pixel v = p[j];
                    p[j] = (Pixel){255-v[2],255-v[0],255-v[1],255-v[3]};
                }
            } else paint(a,0,0,r,s);
            finish(cb,@[a],result);
        });
    }
}
static void indirect(Compute c, id<MTLFunction> fn, Buffer args, Region region) {
    MTLComputePipelineDescriptor *pd = [MTLComputePipelineDescriptor new];
    pd.computeFunction = fn;
    pd.supportIndirectCommandBuffers = YES;
    NSError *error = nil;
    Pipeline ps = [device newComputePipelineStateWithDescriptor:pd options:0 reflection:nil error:&error];
    if (!ps) fail(error.localizedDescription ?: @"ICB pipeline");
    MTLIndirectCommandBufferDescriptor *d = [MTLIndirectCommandBufferDescriptor new];
    d.commandTypes = MTLIndirectCommandTypeConcurrentDispatch;
    d.inheritBuffers = NO;
    d.inheritPipelineState = NO;
    d.maxKernelBufferBindCount = 2;
    id<MTLIndirectCommandBuffer> icb = [device newIndirectCommandBufferWithDescriptor:d
        maxCommandCount:1 options:MTLResourceStorageModeShared];
    if (!icb) fail(@"ICB allocation");
    Buffer params = buffer(sizeof region);
    memcpy(params.contents,&region,sizeof region);
    id<MTLIndirectComputeCommand> cmd = [icb indirectComputeCommandAtIndex:0];
    [cmd setComputePipelineState:ps];
    [cmd setKernelBuffer:args offset:0 atIndex:0];
    [cmd setKernelBuffer:params offset:0 atIndex:1];
    [cmd concurrentDispatchThreadgroups:groups(region) threadsPerThreadgroup:MTLSizeMake(8,8,1)];
    [c useResource:args usage:MTLResourceUsageRead];
    [c useResource:params usage:MTLResourceUsageRead];
    [c executeCommandsInBuffer:icb withRange:NSMakeRange(0,1)];
}

static BOOL tier2Args(void) { return device.argumentBuffersSupport==MTLArgumentBuffersTier2; }
static void bindings(void) {
    enum { Direct, Before, Encoder, ResourceID, Indirect };
    NSArray *names = @[@"direct",@"texture-first",@"argument-encoder",@"gpuResourceID",@"compute-ICB"];
    for (int mode=Direct; mode<=Indirect; mode++) test(names[mode],^(Result *result) {
        if (mode>=Encoder && !tier2Args()) skip(@"writable argument textures require tier 2");
        if (mode==Indirect && !mac2() && ![device supportsFamily:MTLGPUFamilyApple4])
            skip(@"compute ICB requires Mac2 or Apple4");
        Command cb = [queue commandBuffer];
        Image *a = fill(cb,[device newTextureWithDescriptor:descriptor(MTLTextureType2D,47,45,3,NO,NO)],1);
        Tex t = view(a,YES,1,1,0,1);
        Region r = {1,2,19,17,0,1,5};
        Compute c = mode==Indirect ? [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent]
                                   : [cb computeCommandEncoder];
        if (!c) fail(@"binding encoder");
        if (mode<Encoder) {
            if (mode==Before) [c setTexture:t atIndex:0];
            [c setComputePipelineState:pipeline(@"put2")];
            if (mode==Direct) [c setTexture:t atIndex:0];
            dispatchRegion(c,r);
        } else {
            id<MTLFunction> fn = [library newFunctionWithName:@"putArg"];
            if (!fn) fail(@"putArg");
            Buffer ab;
            if (mode==ResourceID) {
                if (@available(macOS 13.0,*)) {
                    MTLResourceID rid = t.gpuResourceID;
                    ab = buffer(sizeof rid);
                    memcpy(ab.contents,&rid,sizeof rid);
                } else skip(@"gpuResourceID layout requires macOS 13");
            } else {
                id<MTLArgumentEncoder> encoder = [fn newArgumentEncoderWithBufferIndex:0];
                ab = buffer(encoder.encodedLength);
                [encoder setArgumentBuffer:ab offset:0];
                [encoder setTexture:t atIndex:0];
            }
            [c useResource:t usage:MTLResourceUsageWrite];
            if (mode==Indirect) indirect(c,fn,ab,r);
            else {
                [c setComputePipelineState:pipeline(@"putArg")];
                [c setBuffer:ab offset:0 atIndex:0];
                dispatchRegion(c,r);
            }
        }
        [c endEncoding];
        paint(a,1,0,r,YES);
        finish(cb,@[a],result);
    });
    test(@"setTextures-indexed-8",^(Result *result) {
        if (!mac2() && ![device supportsFamily:MTLGPUFamilyApple4])
            skip(@"requires indexed arrays of eight writable textures");
        Command cb = [queue commandBuffer];
        NSMutableArray *images = [NSMutableArray array];
        Tex views[8];
        for (int i=0; i<8; i++) {
            Tex t = [device newTextureWithDescriptor:descriptor(MTLTextureType2D,71,23,1,NO,NO)];
            Image *a = fill(cb,t,i);
            [images addObject:a];
            views[i] = view(a,i%2,0,1,0,1);
        }
        const unsigned order[16] = {3,0,6,5,1,7,4,2, 4,3,2,1,6,0,5,7};
        Buffer indices = buffer(sizeof order);
        memcpy(indices.contents,order,sizeof order);
        Compute c = [cb computeCommandEncoder];
        if (!c) fail(@"indexed encoder");
        [c setComputePipelineState:pipeline(@"indexed")];
        [c setTextures:views withRange:NSMakeRange(0,8)];
        [c setBuffer:indices offset:0 atIndex:0];
        [c dispatchThreadgroups:MTLSizeMake(8,2,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];
        [c endEncoding];
        for (unsigned i=0; i<16; i++) {
            Region r = {2+8*(i%8),3+8*(i/8),8,8,0,1,i};
            paint(images[order[i]],0,0,r,order[i]%2);
        }
        finish(cb,images,result);
    });
}
static void reuse(void) {
    NSArray *names = @[@"single-encoder",@"texture-barriers",@"separate-encoders"];
    for (int mode=0; mode<3; mode++) test(names[mode],^(Result *result) {
        Command cb = [queue commandBuffer];
        Image *a = fill(cb,[device newTextureWithDescriptor:descriptor(MTLTextureType2D,99,79,3,NO,NO)],3);
        Image *b = fill(cb,[device newTextureWithDescriptor:descriptor(MTLTextureType2D,99,79,3,NO,YES)],7);
        Tex targets[] = {view(a,NO,0,1,0,1),view(a,YES,0,1,0,1),view(a,NO,1,1,0,1),view(b,YES,0,1,0,1)};
        Pipeline ps = pipeline(@"put2");
        Compute c = nil;
        for (unsigned i=0; i<12; i++) {
            if (!c) {
                c = mode==1 ? [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent]
                            : [cb computeCommandEncoder];
                if (!c) fail(@"reuse encoder");
                [c setComputePipelineState:ps];
            }
            unsigned j = i%4;
            Region r = {2+11*j,2+11*(i/4),9,9,0,1,i};
            if (mode==1 && i) [c memoryBarrierWithScope:MTLBarrierScopeTextures];
            [c setTexture:targets[j] atIndex:0];
            dispatchRegion(c,r);
            paint(j==3 ? b : a,j==2,0,r,j%2);
            if (mode==2 || i==11) {
                [c endEncoding];
                c = nil;
            }
        }
        finish(cb,@[a,b],result);
    });
}
static void draw(Command cb, Image *dst, Image *src, MTLLoadAction action, Region r) {
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = [library newFunctionWithName:@"triangle"];
    pd.fragmentFunction = [library newFunctionWithName:src ? @"sampleImage" : @"pattern"];
    pd.colorAttachments[0].pixelFormat = dst->texture.pixelFormat;
    NSError *error = nil;
    id<MTLRenderPipelineState> ps = [device newRenderPipelineStateWithDescriptor:pd error:&error];
    if (!ps) fail(error.localizedDescription ?: @"render pipeline");
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    MTLRenderPassColorAttachmentDescriptor *out = pass.colorAttachments[0];
    out.texture = dst->texture;
    out.loadAction = action;
    out.clearColor = MTLClearColorMake(0,1,0,0.25);
    out.storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> c = [cb renderCommandEncoderWithDescriptor:pass];
    if (!c) fail(@"render encoder");
    [c setRenderPipelineState:ps];
    [c setScissorRect:(MTLScissorRect){r.x,r.y,r.w,r.h}];
    if (src) [c setFragmentTexture:src->texture atIndex:0];
    else [c setFragmentBytes:&r length:sizeof r atIndex:0];
    [c drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [c endEncoding];

    Level m = dst->mip[0];
    Pixel *p = dst->expected.mutableBytes;
    if (action==MTLLoadActionClear)
        for (unsigned y=0; y<m.h; y++) for (unsigned x=0; x<m.w; x++)
            p[at(m,x,y,0)] = (Pixel){0,255,0,64};
    if (src) {
        const Pixel *input = src->expected.bytes;
        for (unsigned y=r.y; y<r.y+r.h; y++) for (unsigned x=r.x; x<r.x+r.w; x++)
            p[at(m,x,y,0)] = pack(unpack(input[at(src->mip[0],x,y,0)],YES,src->bgra),NO,dst->bgra);
    } else paint(dst,0,0,r,YES);
}
static void mixed(void) {
    for (int b=0; b<2; b++) test(b ? @"BGRA-mixed" : @"RGBA-mixed",^(Result *result) {
        Command cb = [queue commandBuffer];
        MTLTextureDescriptor *d = descriptor(MTLTextureType2D,53,45,3,b,YES);
        d.usage |= MTLTextureUsageRenderTarget;
        Image *a = fill(cb,[device newTextureWithDescriptor:d],3);
        d.pixelFormat = format(b,NO);
        d.usage &= ~MTLTextureUsageShaderWrite;
        Image *snapshot = fill(cb,[device newTextureWithDescriptor:d],4);
        d.usage &= ~MTLTextureUsageRenderTarget;
        Image *copy = fill(cb,[device newTextureWithDescriptor:d],5);

        draw(cb,a,nil,MTLLoadActionClear,(Region){2,3,25,30,0,1,3});
        Region r = {14,12,33,29,0,1,9};
        direct(cb,pipeline(@"put2"),a->texture,r);
        paint(a,0,0,r,YES);
        draw(cb,snapshot,a,MTLLoadActionLoad,(Region){1,1,51,43});
        draw(cb,a,nil,MTLLoadActionLoad,(Region){5,21,28,12,0,1,6});

        // Blit endpoints have identical formats. The destination parent is linear.
        id<MTLBlitCommandEncoder> blitter = [cb blitCommandEncoder];
        if (!blitter) fail(@"copy encoder");
        [blitter copyFromTexture:a->texture sourceSlice:0 sourceLevel:0
             toTexture:view(copy,YES,0,1,0,1) destinationSlice:0 destinationLevel:0 sliceCount:1 levelCount:1];
        [blitter endEncoding];
        memcpy(copy->expected.mutableBytes,a->expected.bytes,a->mip[1].offset*sizeof(Pixel));
        finish(cb,@[a,snapshot,copy],result);
    });
}
static void threaded(void) {
    for (unsigned round=0; round<20; round++) test([NSString stringWithFormat:@"round-%u",round+1],^(Result *result) {
        Pipeline ps = pipeline(@"put2");
        Command first = [queue commandBuffer], second = [queue commandBuffer];
        Tex t = [device newTextureWithDescriptor:descriptor(MTLTextureType2D,67,45,1,NO,round%2)];
        Image *a = fill(first,t,round);
        Tex left = view(a,round%2,0,1,0,1), right = view(a,!(round%2),0,1,0,1);
        Region l = {1,2,30,39,0,1,round}, r = {35,2,30,39,0,1,round+3};
        dispatch_semaphore_t ready = dispatch_semaphore_create(0);
        dispatch_semaphore_t start = dispatch_semaphore_create(0);
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block NSException *error = nil;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            @autoreleasepool {
                dispatch_semaphore_signal(ready);
                @try {
                    waitSignal(start);
                    direct(second,ps,right,r);
                } @catch (NSException *e) { error = e; }
                dispatch_semaphore_signal(done);
            }
        });
        waitSignal(ready);
        dispatch_semaphore_signal(start);
        direct(first,ps,left,l);
        waitSignal(done);
        if (error) @throw error;
        paint(a,0,0,l,round%2);
        paint(a,0,0,r,!(round%2));
        submit(first);
        finish(second,@[a],result);
    });
}
static void noShaderWrite(void) {
    for (int b=0; b<2; b++) for (int render=0; render<2; render++) {
        NSString *name = [NSString stringWithFormat:@"%s-%s",b?"BGRA":"RGBA",render?"render-sample":"sample-only"];
        test(name,^(Result *result) {
            Command cb = [queue commandBuffer];
            MTLTextureDescriptor *d = descriptor(MTLTextureType2D,53,45,3,b,YES);
            d.usage = MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView;
            if (render) d.usage |= MTLTextureUsageRenderTarget;
            Image *a = fill(cb,[device newTextureWithDescriptor:d],6);
            d.pixelFormat = format(b,NO);
            d.usage |= MTLTextureUsageRenderTarget;
            Image *snapshot = fill(cb,[device newTextureWithDescriptor:d],7);
            if (render) draw(cb,a,nil,MTLLoadActionLoad,(Region){3,2,43,40,0,1,8});
            draw(cb,snapshot,a,MTLLoadActionLoad,(Region){1,1,51,43});
            finish(cb,@[a,snapshot],result);
        });
    }
}
static void timeoutHandler(int signo) {
    static const char msg[] = "FAIL run timeout\n";
    write(STDOUT_FILENO,msg,sizeof msg-1);
    _exit(1);
}
int main(int argc, char **argv) { @autoreleasepool {
    if (argc==2 && !strcmp(argv[1],"model")) return model();
    void (*groupsToRun[])(void) = {shapes,storage,formats,accessTests,bindings,reuse,mixed,threaded,noShaderWrite};
    int n = sizeof groupsToRun/sizeof *groupsToRun, only = 0;
    if (argc==3 && !strcmp(argv[1],"-g") && strlen(argv[2])==1 &&
        argv[2][0]>'0' && argv[2][0]<='0'+n) only = argv[2][0]-'0';
    else if (argc!=1) return fprintf(stderr,"usage: srgbmore [model | -g 1..%d]\n",n),2;
    setbuf(stdout,NULL);
    signal(SIGALRM,timeoutHandler);
    alarm(29);
    device = MTLCreateSystemDefaultDevice();
    queue = [device newCommandQueue];
    if (!queue) return puts("FAIL no Metal command queue"),1;
    NSError *error = nil;
    if ((!only || only==4) && device.readWriteTextureSupport==MTLReadWriteTextureTier2)
        source = [source stringByAppendingString:rwSource];
    if (!only || only==7 || only==9) source = [source stringByAppendingString:renderSource];
    if (!only || only==5) {
        if (tier2Args()) source = [source stringByAppendingString:argSource];
        if (mac2() || [device supportsFamily:MTLGPUFamilyApple4])
            source = [source stringByAppendingString:indexedSource];
    }
    library = [device newLibraryWithSource:source options:nil error:&error];
    if (!library) return printf("FAIL %s\n",error.description.UTF8String),1;
    pipelines = [NSMutableDictionary dictionary];
    int total = 0, bad = 0;
    for (group=1; group<=n; group++) if (!only || only==group) {
        cases = wrong = skipped = lines = 0;
        groupsToRun[group-1]();
        printf("GROUP %d: %d cases, %d wrong, %d skipped\n",group,cases,wrong,skipped);
        total += cases;
        bad += wrong;
        if (timedOut) break;
    }
    printf("TOTAL %d cases, %d wrong\n",total,bad);
    return bad!=0;
} }

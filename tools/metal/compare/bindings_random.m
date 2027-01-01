// bindings_random.m [seed sequences [only n] [list]]: random changes of buffers, offsets, bytes, textures, samplers and argument buffers between draws;
// every draw writes what it saw, a model on the CPU says what it must see.
// run: 2 40
// run: 3 40
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <dispatch/dispatch.h>
#include <assert.h>
#include <time.h>

enum { NP=21, Max=200, Width=512, AB=27, Snap=4, NW=32 };
typedef struct { int v,nv,f,nf,t,nt,s,ns,out; BOOL park,snapshot,arg,vert,k; } Layout;
static Layout layout(int p) {
    if (p<2) return (Layout){0,1,0,1,0,1,0,p?16:2,29,YES,NO,NO,NO,!p};
    if (p==2) return (Layout){.nv=1,.nt=1,.snapshot=YES,.out=29};
    if (p>=19) return (Layout){.v=p==19?0:29,.nv=p==19?1:2,.vert=YES,.out=28};
    int j=p-3, i=j==15?29:2*j, f=(i+10)%30;
    return (Layout){i,2,f,1+(p%3!=0),i,2,j,1,f>=28?0:29,NO,NO,p<=4,NO,p%4==0};
}

typedef struct { int type,idn,off; uint32_t first,hash; } Binding;
enum { Empty, Buf, Bytes, Fresh, Args, Output };
typedef struct { Binding b[2][31]; int tex[31],sm[16],ps; unsigned resident; } State;
typedef struct { uint32_t w[NW]; } Record;
typedef struct { int ps,op,count; Record want[2]; char name[NW][24]; } Draw;
static State st;
static Draw draws[Max];
static uint32_t data[4][8][64], words[1024];
static id<MTLDevice> dev;
static id<MTLCommandQueue> queue;
static id<MTLRenderPipelineState> pipes[NP];
static id<MTLBuffer> buffers[4], indices[2], output, args[2], indirect;
static id<MTLTexture> textures[5], target;
static id<MTLSamplerState> samplers[16];
static id<MTLHeap> heap;
static void check(BOOL ok, NSError *err) {
    if (!ok) { fprintf(stderr,"Metal: %s\n",err ? err.localizedDescription.UTF8String : "object creation failed"); exit(1); }
}

// Low ten bits give the number of additional words, even for a four-byte bind.
static uint32_t hashWords(const uint32_t *b) {
    uint32_t h=2166136261u;
    for (unsigned i=0;i<=(b[0]&1023);i++) h=(h^b[i])*16777619u;
    return h;
}
static Binding modelBuffer(int b,int off) {
    uint32_t *w=data[b][off];
    return (Binding){Buf,b,off,w[0],hashWords(w)};
}
static int alpha(int t) { return t==2?160:t==3?96:32; }
static uint32_t texel(int t) { return alpha(t)+(t==1?0:256); }
// Alpha steps of 16 make the half-way sample's bit 3 independent of nearest ties.
static uint32_t sampleCode(int t,int s) {
    int mode=(s/2)%4, base=s>=16?(t==3?192:160):alpha(t);
    int a=base+16*(int[]){3,1,2,0}[mode];
    return (mode==3?0:a) + (s%16>=8?2048:0) + (base<<12);
}
static void field(Draw *d,int i,uint32_t x,const char *kind,int n) {
    snprintf(d->name[i],24,"%s %d",kind,n);
    d->want[0].w[i]=d->want[1].w[i]=x;
}
static void predict(Draw *d,int vid,int base,int inst) {
    int p=st.ps;
    Layout l=layout(p);
    assert(st.b[!l.vert][l.out].type==Output);
    field(d,0,0xb100u+p,"pipeline",p);
    field(d,1,vid,"vertex",0);
    field(d,2,base,"baseVertex",0);
    field(d,3,inst,"instance",0);
    d->want[1].w[3]++;
    field(d,4,inst,"baseInstance",0);
    for (int z=0;z<2;z++) for (int j=0;j<(z?l.nf:l.nv);j++) {
        int i=(z?l.f:l.v)+j;
        Binding b=st.b[z][i];
        assert(b.type>=Buf && b.type<=Fresh);
        field(d,5+2*z+j,b.hash,z?"fragmentBuffer":"vertexBuffer",i);
    }
    for (int j=0;j<l.nt;j++) {
        int t=st.tex[l.t+j];
        assert(t>=0 && (t==Snap)==l.snapshot);
        field(d,9+j,l.snapshot?0xff0000ffu:texel(t),"texture",l.t+j);
    }
    if (l.ns) {
        for (int j=0;j<l.ns;j++) assert(st.sm[l.s+j]>=0);
        int i=l.park?(st.b[1][0].first>>10)%l.ns:l.s;
        field(d,11,sampleCode(st.tex[l.t],st.sm[i]),"sampler",i);
        if (l.park) for (int j=0;j<l.ns;j++)
            field(d,16+j,sampleCode(st.tex[0],st.sm[j]),"sampler",j);
    }
    if (l.k) field(d,12,sampleCode(st.tex[l.t],0),"constexpr",l.t);
    if (l.arg) {
        Binding b=st.b[1][AB];
        int a=b.idn,t=a*3;
        assert(b.type==Args && (st.resident&(1u<<a)));
        field(d,13,hashWords(data[3][a]),"argBuffer",0);
        field(d,14,texel(t),"argTexture",1);
        field(d,15,sampleCode(t,2+8*a),"argSampler",2);
    }
}

static NSString *source(void) {
    NSMutableString *s=[NSMutableString stringWithString:
    @"#include <metal_stdlib>\nusing namespace metal;\n"
    "constant uint tag [[function_constant(0)]];\n"
    "struct A { device const uint *b [[id(0)]]; texture2d<float> t [[id(1)]]; sampler sm [[id(2)]]; };\n"
    "struct V { float4 pos [[position]]; float size [[point_size]]; uint4 ids [[flat]]; uint2 h [[flat]]; };\n"
    "struct F { uint4 ids [[flat]]; uint2 h [[flat]]; };\n"
    "uint hashB(device const uint *b) { uint h=2166136261u;"
    " for(uint i=0;i<=(b[0]&1023u);i++) h=(h^b[i])*16777619u; return h; }\n"
    "uint tex(texture2d<float> t) { float4 c=t.read(uint2(0)); return uint(c.a*255+0.5f)+(c.r>0.375f?256u:0u); }\n"
    "static inline __attribute__((always_inline)) uint probe(texture2d<float> t,sampler sm) {"
    " uint a=uint(t.sample(sm,float2(1.375f,0.5f),level(0)).a*255+0.5f);"
    " uint b=uint(t.sample(sm,float2(0.5f),level(0)).a*255+0.5f);"
    " return a+((b&8u)<<8)+(((b-16u)&224u)<<12); }\n"];
    for (int p=0;p<NP;p++) {
        Layout l=layout(p);
        [s appendFormat:@"vertex %s v%d(uint n [[vertex_id]],uint b [[base_vertex]],uint i [[instance_id]],uint a [[base_instance]]",l.vert?"void":"V",p];
        for (int j=0;j<l.nv;j++) [s appendFormat:@",device const uint *v%d [[buffer(%d)]]",j,l.v+j];
        if (l.vert) [s appendFormat:@",device uint *o [[buffer(%d)]]",l.out];
        [s appendFormat:@"){ uint4 ids=uint4(n,(n&1u)?b:0u,i,a); uint2 h=uint2(hashB(v0),%s);"
            " uint x=(n&510u)+(i&1u);",l.nv==2?"hashB(v1)":"0u"];
        if (!l.vert) {
            [s appendFormat:@"return V{float4((float(x)+1.5f)/256-1,0,0,1),1,ids,h}; }\n"
                "fragment float4 f%d(F in [[stage_in]],device uint *o [[buffer(%d)]]",p,l.out];
            for (int j=0;j<l.nf;j++) [s appendFormat:@",device const uint *f%d [[buffer(%d)]]",j,l.f+j];
            for (int j=0;j<l.nt;j++) [s appendFormat:@",texture2d<%s> t%d [[texture(%d)]]",l.snapshot?"uint,access::read":"float",j,l.t+j];
            if (l.park) [s appendFormat:@",array<sampler,%d> sm [[sampler(0)]]",l.ns];
            else if (l.ns) [s appendFormat:@",sampler sm [[sampler(%d)]]",l.s];
            if (l.arg) [s appendFormat:@",constant A &arg [[buffer(%d)]]",AB];
            [s appendString:@"){ uint4 ids=in.ids; uint2 h=in.h; uint x=(ids.x&510u)+(ids.z&1u);"];
        }
        [s appendFormat:@"device uint *r=o+%d*x; r[0]=tag; r[1]=ids.x; r[2]=ids.y; r[3]=ids.z; r[4]=ids.w; r[5]=h.x; r[6]=h.y;",NW];
        for (int j=0;j<l.nf;j++) [s appendFormat:@"r[%d]=hashB(f%d);",7+j,j];
        if (l.snapshot) [s appendString:@"r[9]=t0.read(uint2(0)).x;"];
        else for (int j=0;j<l.nt;j++) [s appendFormat:@"r[%d]=tex(t%d);",9+j,j];
        if (l.park) [s appendFormat:@"r[11]=probe(t0,sm[(f0[0]>>10)&%du]);"
            " for(uint j=0;j<%du;j++) r[16+j]=probe(t0,sm[j]);",l.ns-1,l.ns];
        else if (l.ns) [s appendString:@"r[11]=probe(t0,sm);"];
        if (l.k) [s appendString:@"constexpr sampler k(coord::normalized,address::clamp_to_edge,filter::nearest); r[12]=probe(t0,k);"];
        if (l.arg) [s appendString:@"r[13]=hashB(arg.b); r[14]=tex(arg.t); r[15]=probe(arg.t,arg.sm);"];
        [s appendString:l.vert?@"}\n":@"return float4(0,1,0,1); }\n"];
    }
    return s;
}

static id<MTLFunction> function(id<MTLLibrary> lib,NSString *name,int p) {
    NSError *err=nil;
    MTLFunctionConstantValues *c=[MTLFunctionConstantValues new];
    uint32_t tag=0xb100+p;
    [c setConstantValue:&tag type:MTLDataTypeUInt atIndex:0];
    id<MTLFunction> f=[lib newFunctionWithName:name constantValues:c error:&err];
    check(f!=nil,err);
    return f;
}
static id<MTLBuffer> shared(NSUInteger n) {
    id<MTLBuffer> b=[dev newBufferWithLength:n options:MTLResourceStorageModeShared];
    check(b!=nil,nil);
    return b;
}
static void initMetal(void) {
    dev=MTLCreateSystemDefaultDevice();
    queue=[dev newCommandQueue];
    check(queue!=nil,nil);
    NSError *err=nil;
    id<MTLLibrary> lib=[dev newLibraryWithSource:source() options:nil error:&err];
    check(lib!=nil,err);
    id<MTLArgumentEncoder> ae=nil;
    for (int p=0;p<NP;p++) @autoreleasepool {
        MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];
        NSString *v=[NSString stringWithFormat:@"v%d",p];
        d.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm;
        if (layout(p).vert) {
            d.vertexFunction=function(lib,v,p);
            d.rasterizationEnabled=NO;
        } else {
            d.vertexFunction=[lib newFunctionWithName:v];
            d.fragmentFunction=function(lib,[NSString stringWithFormat:@"f%d",p],p);
            if (p==3) ae=[d.fragmentFunction newArgumentEncoderWithBufferIndex:AB];
        }
        pipes[p]=[dev newRenderPipelineStateWithDescriptor:d error:&err];
        check(pipes[p]!=nil,err);
    }
    check(ae!=nil,nil);
    output=shared(Width*sizeof(Record));
    for (int j=0;j<4;j++) buffers[j]=shared(sizeof data[j]);
    for (int j=0;j<2;j++) {
        indices[j]=shared(4);
        *(uint32_t *)indices[j].contents=1;
    }
    MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:Width height:1 mipmapped:NO];
    td.usage=MTLTextureUsageShaderRead|MTLTextureUsagePixelFormatView|MTLTextureUsageRenderTarget;
    td.storageMode=MTLStorageModePrivate;
    target=[dev newTextureWithDescriptor:td];
    textures[Snap]=[target newTextureViewWithPixelFormat:MTLPixelFormatR32Uint];
    td.width=8; td.mipmapLevelCount=2; td.arrayLength=2; td.textureType=MTLTextureType2DArray;
    td.storageMode=dev.hasUnifiedMemory?MTLStorageModeShared:MTLStorageModeManaged;
    td.usage=MTLTextureUsageShaderRead|MTLTextureUsagePixelFormatView;
    id<MTLTexture> root=[dev newTextureWithDescriptor:td];
    for (int a=0;a<2;a++) for (int m=0;m<2;m++) {
        // Duplicate level-zero texels so 1.375 selects the same pair at either LOD.
        int n=8>>m, base=m?160+32*a:32+64*a;
        uint32_t pix[8];
        for (int j=0;j<n;j++) pix[j]=128u|((uint32_t)(base+16*(m?j:j/2))<<24);
        [root replaceRegion:MTLRegionMake2D(0,0,n,1) mipmapLevel:m slice:a withBytes:pix bytesPerRow:4*n bytesPerImage:4*n];
    }
    for (int t=0;t<4;t++)
        textures[t]=[root newTextureViewWithPixelFormat:t==1?MTLPixelFormatRGBA8Unorm_sRGB:MTLPixelFormatRGBA8Unorm
            textureType:MTLTextureType2D levels:NSMakeRange(t==2,2-(t==2)) slices:NSMakeRange(t==3,1)];
    for (int t=0;t<=Snap;t++) check(textures[t]!=nil,nil);
    for (int i=0;i<16;i++) {
        MTLSamplerDescriptor *d=[MTLSamplerDescriptor new];
        d.sAddressMode=(MTLSamplerAddressMode[]){MTLSamplerAddressModeClampToEdge,MTLSamplerAddressModeRepeat,
            MTLSamplerAddressModeMirrorRepeat,MTLSamplerAddressModeClampToZero}[(i/2)%4];
        if (i>=8) d.minFilter=d.magFilter=MTLSamplerMinMagFilterLinear;
        if (i>=2) d.mipFilter=MTLSamplerMipFilterNearest;
        d.supportArgumentBuffers=(i==2 || i==3 || i==10 || i==11);
        samplers[i]=[dev newSamplerStateWithDescriptor:d];
        check(samplers[i]!=nil,nil);
    }
    MTLHeapDescriptor *hd=[MTLHeapDescriptor new];
    hd.storageMode=MTLStorageModePrivate;
    hd.hazardTrackingMode=MTLHazardTrackingModeTracked;
    hd.size=1<<20;
    heap=[dev newHeapWithDescriptor:hd];
    indirect=[heap newBufferWithLength:sizeof data[3] options:MTLResourceStorageModePrivate];
    check(indirect!=nil,nil);
    for (int a=0;a<2;a++) {
        args[a]=shared(ae.encodedLength);
        [ae setArgumentBuffer:args[a] offset:0];
        [ae setBuffer:indirect offset:a*256 atIndex:0];
        [ae setTexture:textures[3*a] atIndex:1];
        [ae setSamplerState:samplers[2+8*a] atIndex:2];
    }
}

static uint32_t seed,rng;
static dispatch_time_t deadline;
static int seq,nop,ndraw,checked,failures;
static long long total;
static BOOL listing,parallel;
static char history[Max][256];
static id<MTLCommandBuffer> cb;
static id<MTLParallelRenderCommandEncoder> parent;
static id<MTLRenderCommandEncoder> enc;
static uint32_t random32(void) {
    rng^=rng<<13; rng^=rng>>17; rng^=rng<<5; return rng;
}
static int pick(int n) { return random32()%n; }
static void logOp(const char *fmt,...) __attribute__((format(printf,1,2)));
static void logOp(const char *fmt,...) {
    assert(nop<Max);
    va_list a;
    va_start(a,fmt);
    int len=vsnprintf(history[nop],sizeof history[0],fmt,a);
    va_end(a);
    assert(len>0 && len<sizeof history[0]);
    if (listing) printf("%d %d %s\n",seq,nop,history[nop]);
    nop++;
}
static void fail(int k,const char *slot,uint32_t have,uint32_t want) {
    Draw *d=&draws[k];
    printf("FAIL seed %u seq %d draw %d pipeline %d: %s (%u/%u)\n",seed,seq,k,d->ps,slot,have,want);
    for (int i=MAX(0,d->op-11);i<=d->op;i++) printf("  %s\n",history[i]);
    failures++;
}
static BOOL finish(void) {
    [enc endEncoding]; enc=nil;
    assert(!parallel);
    if (!listing) {
        dispatch_semaphore_t completed=dispatch_semaphore_create(0);
        [cb addCompletedHandler:^(id<MTLCommandBuffer> b) { dispatch_semaphore_signal(completed); }];
        [cb commit];
        if (dispatch_semaphore_wait(completed,deadline)) {
            fail(ndraw-1,"commandTimeout 0",0,1);
            return NO;
        }
    }
    if (!listing && (cb.error || cb.status!=MTLCommandBufferStatusCompleted)) {
        fprintf(stderr,"command buffer: %s\n",cb.error?cb.error.localizedDescription.UTF8String:"incomplete");
        fail(ndraw-1,"commandBuffer 0",(uint32_t)cb.status,MTLCommandBufferStatusCompleted);
        cb=nil; return NO;
    }
    if (!listing) {
        Record *got=output.contents;
        for (int k=checked;k<ndraw;k++) {
            Draw *d=&draws[k];
            for (int i=0;i<d->count;i++) for (int j=0;j<NW;j++) {
                uint32_t h=got[2*k+i].w[j],w=d->want[i].w[j];
                if (d->name[j][0] && h!=w) { fail(k,d->name[j],h,w); goto nextDraw; }
            }
            nextDraw:;
        }
    }
    checked=ndraw; cb=nil;
    return YES;
}
static void resetState(void) {
    st=(State){.ps=-1};
    for (int i=0;i<31;i++) st.tex[i]=-1;
    for (int i=0;i<16;i++) st.sm[i]=-1;
}
static void startPass(BOOL clear,BOOL par) {
    [enc endEncoding]; enc=nil;
    logOp("%s %s",par?"parallel":"encoder",clear?"clear":"load");
    if (!listing) {
        MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture=target;
        rp.colorAttachments[0].clearColor=MTLClearColorMake(1,0,0,1);
        rp.colorAttachments[0].loadAction=clear?MTLLoadActionClear:MTLLoadActionLoad;
        rp.colorAttachments[0].storeAction=MTLStoreActionStore;
        if (par) parent=[cb parallelRenderCommandEncoderWithDescriptor:rp];
        else enc=[cb renderCommandEncoderWithDescriptor:rp];
        check((par?parent!=nil:enc!=nil),nil);
    }
    parallel=par;
    resetState();
}
static void command(BOOL first) {
    logOp("command");
    cb=[queue commandBuffer];
    if (!listing) check(cb!=nil,nil);
    if (first) {
        logOp("heapCopy");
        id<MTLBlitCommandEncoder> bl=[cb blitCommandEncoder];
        if (!listing) check(bl!=nil,nil);
        [bl copyFromBuffer:buffers[3] sourceOffset:0 toBuffer:indirect destinationOffset:0 size:sizeof data[3]];
        [bl endEncoding];
    }
    startPass(first,NO);
}
static void pipeline(int p) {
    logOp("%s p=%d",st.ps==p?"pipelineAgain":"pipeline",p);
    st.ps=p;
    [enc setRenderPipelineState:pipes[p]];
}
static void bind(int z,int i,Binding b,id<MTLBuffer> obj,const char *op) {
    st.b[z][i]=b;
    logOp("%s %c%d=%c%d@%d",op,"vf"[z],i,"-BDRAO"[b.type],b.idn,b.off*256);
    if (z) [enc setFragmentBuffer:obj offset:b.off*256 atIndex:i];
    else [enc setVertexBuffer:obj offset:b.off*256 atIndex:i];
}
static void buffer(int z,int i,int n,int off) {
    Binding b=st.b[z][i];
    bind(z,i,modelBuffer(n,off),buffers[n],b.type==Buf && b.idn==n && b.off==off?"bufferAgain":
        b.type==Bytes?"bytesToBuffer":z?"fragmentBuffer":"vertexBuffer");
}
static void offset(int z,int i) {
    Binding b=st.b[z][i];
    if (b.type!=Buf) { buffer(z,i,pick(4),pick(8)); b=st.b[z][i]; }
    int off=(b.off+1+pick(7))%8;
    st.b[z][i]=modelBuffer(b.idn,off);
    logOp("%s %c%d=B%d@%d",z?"fragmentOffset":"vertexOffset","vf"[z],i,b.idn,off*256);
    if (z) [enc setFragmentBufferOffset:off*256 atIndex:i];
    else [enc setVertexBufferOffset:off*256 atIndex:i];
}
static void rangeBind(int z,int i) {
    int n=pick(4),a=pick(8),b=pick(8);
    id<MTLBuffer> pair[]={buffers[n],buffers[n]};
    NSUInteger off[]={256u*a,256u*b};
    st.b[z][i]=modelBuffer(n,a); st.b[z][i+1]=modelBuffer(n,b);
    logOp("bufferRange %c%d=B%d@%d %c%d=B%d@%d","vf"[z],i,n,a*256,"vf"[z],i+1,n,b*256);
    if (z) [enc setFragmentBuffers:pair offsets:off withRange:NSMakeRange(i,2)];
    else [enc setVertexBuffers:pair offsets:off withRange:NSMakeRange(i,2)];
}
static void bytes(int z,int i,int n,const char *op) {
    uint32_t h=hashWords(words);
    st.b[z][i]=(Binding){Bytes,0,0,words[0],h};
    logOp("%s %c%d=D%d/%08x",op,"vf"[z],i,4*n,h);
    if (z) [enc setFragmentBytes:words length:n*4 atIndex:i];
    else [enc setVertexBytes:words length:n*4 atIndex:i];
}
static void newBytes(int z,int i,int n) {
    for (int j=0;j<n;j++) words[j]=random32();
    words[0]=(words[0]&~1023u)|(n-1);
    bytes(z,i,n,z?"fragmentBytes":"vertexBytes");
}
static void fresh(int z,int i) { @autoreleasepool {
    uint32_t x=random32()&~1023u;
    id<MTLBuffer> b=nil;
    if (!listing) { b=shared(256); *(uint32_t *)b.contents=x; }
    bind(z,i,(Binding){Fresh,(int)(x>>10),0,x,hashWords(&x)},b,"release");
} }
static void texture(int i,int t) {
    const char *ops[]={"texture","formatView","levelView","sliceView","targetView"};
    logOp("%s t%d=%d",t<0?"textureNil":t==st.tex[i]?"textureAgain":ops[t],i,t);
    st.tex[i]=t;
    [enc setFragmentTexture:t<0?nil:textures[t] atIndex:i];
}
static void sampler(int i,int s) {
    int old=st.sm[i];
    logOp("%s s%d=%d",s<0?"samplerNil":s==old?"samplerAgain":(s^1)==old?"samplerEqual":s>=16?"lodClamp":"sampler",i,s);
    st.sm[i]=s;
    if (s>=16) [enc setFragmentSamplerState:samplers[s-16] lodMinClamp:1 lodMaxClamp:1 atIndex:i];
    else [enc setFragmentSamplerState:s<0?nil:samplers[s] atIndex:i];
}
static void argument(int a) {
    logOp("useHeap");
    [enc useHeap:heap stages:MTLRenderStageFragment];
    logOp("useResource indirect");
    [enc useResource:indirect usage:MTLResourceUsageRead stages:MTLRenderStageFragment];
    logOp("useResource t%d",3*a);
    [enc useResource:textures[3*a] usage:MTLResourceUsageRead stages:MTLRenderStageFragment];
    st.resident|=1u<<a;
    bind(1,AB,(Binding){Args,a},args[a],"argument");
}
static void prepare(int p) {
    Layout l=layout(p);
    if (st.ps!=p) pipeline(p);
    if (st.b[!l.vert][l.out].type!=Output) bind(!l.vert,l.out,(Binding){Output},output,"output");
    for (int z=0;z<2;z++) for (int j=0;j<(z?l.nf:l.nv);j++) {
        int i=(z?l.f:l.v)+j;
        int type=st.b[z][i].type;
        if (type<Buf || type>Fresh) buffer(z,i,pick(4),pick(8));
    }
    for (int i=l.t;i<l.t+l.nt;i++)
        if (st.tex[i]<0 || (st.tex[i]==Snap)!=l.snapshot) texture(i,l.snapshot?Snap:pick(4));
    for (int i=l.s;i<l.s+l.ns;i++) if (st.sm[i]<0) sampler(i,pick(16));
    if (l.arg && st.b[1][AB].type!=Args) argument(pick(2));
}

static void draw(int p,int kind) {
    prepare(p);
    Layout l=layout(p);
    int k=ndraw++, indexed=kind==1 || kind==2, count=kind==0?1:2, inst=kind?2+2*pick(16):0;
    Draw *d=&draws[k];
    *d=(Draw){.ps=p,.op=nop,.count=count};
    predict(d,2*k+indexed,indexed?2*k:0,inst);
    char reads[160];
    int n=snprintf(reads,sizeof reads,"%c%d:O",l.vert?'v':'f',l.out);
    for (int z=0;z<2;z++) for (int j=0;j<(z?l.nf:l.nv);j++)
        n+=sprintf(reads+n," %c%d:B","vf"[z],(z?l.f:l.v)+j);
    for (int j=0;j<l.nt;j++) n+=sprintf(reads+n," t%d:%c",l.t+j,l.snapshot?'X':'T');
    for (int j=0;j<l.ns;j++) n+=sprintf(reads+n," s%d:S",l.s+j);
    if (l.arg) sprintf(reads+n," f%d:A",AB);
    logOp("%s %d %d %d %s",(const char *[]){"draw","indexed16","indexed32","instanced"}[kind],k,p,inst,reads);
    if (indexed) [enc drawIndexedPrimitives:MTLPrimitiveTypePoint indexCount:1
        indexType:kind==1?MTLIndexTypeUInt16:MTLIndexTypeUInt32 indexBuffer:indices[kind-1]
        indexBufferOffset:0 instanceCount:count baseVertex:2*k baseInstance:inst];
    else if (kind) [enc drawPrimitives:MTLPrimitiveTypePoint vertexStart:2*k vertexCount:1 instanceCount:count baseInstance:inst];
    else [enc drawPrimitives:MTLPrimitiveTypePoint vertexStart:2*k vertexCount:1];
    total++;
}
static void parking(void) {
    texture(0,0);
    id<MTLSamplerState> all[16];
    for (int i=0;i<16;i++) { all[i]=samplers[0]; st.sm[i]=0; }
    [enc setFragmentSamplerStates:all withRange:NSMakeRange(0,16)];
    logOp("samplerRange s0=0 s1=0 s2=0 s3=0 s4=0 s5=0 s6=0 s7=0 s8=0 s9=0 s10=0 s11=0 s12=0 s13=0 s14=0 s15=0");
    for (int i=0;i<16;i++) {
        words[0]=i<<10;
        bytes(1,0,1,"selector");
        sampler(i,2);
        draw(0,0);
        sampler(i,0);
        draw(1,0);
    }
}
static void children(void) {
    startPass(NO,YES);
    int p=3+pick(16);
    for (int i=0;i<2;i++) {
        resetState();
        logOp("child %d",i);
        enc=[parent renderCommandEncoder];
        if (!listing) check(enc!=nil,nil);
        draw(p,pick(4));
        [enc endEncoding]; enc=nil;
    }
    [parent endEncoding]; parent=nil; parallel=NO;
    startPass(NO,NO);
}
static void change(int p) {
    Layout l=layout(p);
    int z=l.nf?pick(2):0, i=z?l.f+pick(l.nf):l.v+pick(l.nv);
    int t=l.nt?l.t+pick(l.nt):pick(31),s=l.ns?l.s+pick(l.ns):pick(16);
    Binding b=st.b[z][i];
    switch (pick(23)) {
    case 0: case 1: pipeline(p); break;
    case 2: pipeline(pick(NP)); break;
    case 3: case 4: buffer(z,i,pick(4),pick(8)); break;
    case 5: offset(z,i); break;
    case 6: rangeBind(z,MIN(i,29)); break;
    case 7: newBytes(z,i,1+pick(1024)); break;
    case 8: fresh(z,i); fresh(z,(i+1)%31); break;
    case 9: texture(t,pick(4)); break;
    case 10: texture(t,st.tex[t]<0?0:st.tex[t]); break;
    case 11: sampler(s,pick(16)); break;
    case 12: sampler(s,st.sm[s]<0?0:st.sm[s]); break;
    case 13: sampler(s,st.sm[s]<0?1:st.sm[s]^1); break;
    case 14: sampler(s,18+pick(14)); break;
    case 15: bind(z,(i+5)%31,(Binding){0},nil,"bufferNil"); break;
    case 16: texture((t+5)%31,-1); break;
    case 17: sampler((s+1)%16,-1); break;
    case 18: logOp("barrier");
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers afterStages:MTLRenderStageVertex|MTLRenderStageFragment
            beforeStages:MTLRenderStageVertex|MTLRenderStageFragment]; break;
    case 19: logOp("push"); [enc pushDebugGroup:@"bind"]; logOp("pop"); [enc popDebugGroup]; break;
    case 20: argument(pick(2)); break;
    default: if (b.type==Buf) buffer(z,i,b.idn,b.off); else rangeBind(z,pick(30)); break;
    }
}
static BOOL sequence(void) {
    rng=seed+0x9e3779b9u*(seq+1u);
    if (!rng) rng=1;
    nop=ndraw=checked=0;
    for (int b=0;b<4;b++) {
        for (int j=0;j<8;j++) {
            data[b][j][0]=(random32()&~1023u)|1;
            data[b][j][1]=random32();
        }
        if (!listing) memcpy(buffers[b].contents,data[b],sizeof data[b]);
    }
    if (!listing) memset(output.contents,0,output.length);
    command(YES);
    int p=3+pick(16);
    switch (seq%5) {
    case 0: parking(); break;
    case 1: draw(2,0); break;
    case 2: {
        int i=layout(p).v,n=pick(2)?1:1024;
        newBytes(0,i,n); draw(p,pick(4));
        bytes(0,i,n,"bytesAgain"); draw(p,pick(4));
        words[n-1]^=0x80000000u;
        bytes(0,i,n,"bytesChanged"); draw(p,pick(4));
        buffer(0,i,pick(4),pick(8)); draw(p,pick(4));
        break;
    }
    case 3: {
        int i=layout(p).v;
        buffer(0,i,0,0); draw(p,pick(4));
        if (!finish()) return NO;
        data[0][0][1]^=0x10001;
        if (!listing) memcpy(buffers[0].contents,data[0][0],8);
        logOp("mutate B0@0");
        command(NO);
        buffer(0,i,0,0); draw(p,pick(4));
        break;
    }
    case 4: children(); break;
    }
    int limit=125+pick(76);
    while (nop+32<=limit) {
        if (pick(12)==0) startPass(NO,NO);
        if (st.ps<0 || st.ps<3 || pick(3)==0) p=3+pick(NP-3);
        else p=st.ps;
        int changes=2+pick(5);
        // Reserve four operations for a change and fourteen for prepare + draw.
        for (int j=0;j<changes && nop+18<=Max;j++) change(p);
        draw(p,pick(4));
    }
    assert(nop>=20 && nop<=Max);
    return finish();
}
static uint32_t number(const char *s,uint32_t max) {
    char *end;
    unsigned long n=strtoul(s,&end,10);
    if (!*s || *end || *s=='-' || n>max) { fprintf(stderr,"invalid number: %s\n",s); exit(2); }
    return (uint32_t)n;
}
int main(int argc,char **argv) { @autoreleasepool {
    char *plain[]={argv[0],"1","40"};
    if (argc==1) { argc=3; argv=plain; }
    if (argc>1 && !strcmp(argv[argc-1],"list")) { listing=YES; argc--; }
    if (argc!=3 && !(argc==5 && !strcmp(argv[3],"only"))) {
        fprintf(stderr,"usage: bindings_random <seed> <sequences> [only <n>] [list]\n"); return 2;
    }
    seed=number(argv[1],UINT32_MAX);
    int end=number(argv[2],INT_MAX),done=0;
    if (argc==5) {
        seq=number(argv[4],INT_MAX);
        if (seq>=end) { fprintf(stderr,"sequence out of range\n"); return 2; }
        end=seq+1;
    }
    deadline=dispatch_time(DISPATCH_TIME_NOW,50*NSEC_PER_SEC);
    if (!listing) @autoreleasepool { initMetal(); }
    for (;seq<end && dispatch_time(DISPATCH_TIME_NOW,0)<deadline;seq++) @autoreleasepool {
        done++;
        if (!sequence()) break;
    }
    printf("DONE seed %u: %d sequences, %lld draws, %d FAIL\n",seed,done,total,failures);
    return failures!=0;
} }

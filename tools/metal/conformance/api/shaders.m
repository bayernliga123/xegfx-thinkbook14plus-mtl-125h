#import "common.h"

static void records(void) {
    // packed_float3 requires four-byte alignment, including at offset 4 and stride 28.
    uint8_t raw[9*28];
    for(int i=0;i<9;i++) {
        uint8_t *p=raw+28*i;
        uint32_t tag=100+i;
        float xyz[]={i+.5f,2*i-3.f,7-i};
        uint16_t uvw[]={65000-i,17+i,9*i};
        int16_t s=-30000+i;
        _Float16 h=i+.25f;
        memcpy(p,&tag,4);
        memcpy(p+4,xyz,12);
        memcpy(p+16,uvw,6);
        memcpy(p+22,&s,2);
        p[24]=i+160;
        p[25]=240-i;
        memcpy(p+26,&h,2);
    }
    Buf r=buffer(9*16);
    Compute e=kernel(@"struct Rec{uint tag;packed_float3 p;packed_ushort3 q;short s;char a;uchar b;half h;};"
        "kernel void k(device int4 *r [[buffer(0)]],device const Rec *v [[buffer(1)]],"
        "uint i [[thread_position_in_grid]]){Rec x=v[i];float3 p=float3(x.p);"
        "r[i]=int4(int(x.tag)+int(dot(p,float3(2,3,5))),int(x.q.x)+2*int(x.q.y)+3*int(x.q.z),"
        "int(x.s)+int(x.a),int(x.b)+int(x.h*4.0h));}",r);
    [e setBuffer:bytes(raw,sizeof raw) offset:0 atIndex:1];
    dispatch(e,9);
    finish();
    for(int i=0;i<9;i++) {
        int want[]={100+i+2*i+1+3*(2*i-3)+5*(7-i),65000-i+2*(17+i)+27*i,
                    -30000+i+i-96,240-i+4*i+1};
        for(int j=0;j<4;j++) equal(i,j,((int32_t *)r.contents)[4*i+j],want[j]);
    }
}
static void longMath(void) {
    int64_t v[32];
    for(int i=0;i<32;i++) v[i]=(i-13)*0x100000003LL+37;
    Buf r=buffer(sizeof v);
    Compute e=kernel(@"kernel void k(device long *r [[buffer(0)]],device const long *v [[buffer(1)]],"
        "uint i [[thread_position_in_grid]]){long x=v[i];r[i]=x*long(i+3u)+(x<0?17L:-23L);}",r);
    [e setBuffer:bytes(v,sizeof v) offset:0 atIndex:1];
    dispatch(e,32);
    finish();
    for(int i=0;i<32;i++) equal(i,0,((int64_t *)r.contents)[i],v[i]*(i+3)+(v[i]<0?17:-23));
}
static void matrix(void) {
    float columns[]={1,2,-3,4,5,-6};
    Buf r=buffer(16*16);
    Compute e=kernel(@"kernel void k(device float4 *r [[buffer(0)]],constant float3x2 &a [[buffer(1)]],"
        "uint i [[thread_position_in_grid]]){float2 b=a*float3(float(i),-2,1);"
        "r[i]=float4(transpose(a)*b,b.y);}",r);
    [e setBytes:columns length:sizeof columns atIndex:1];
    dispatch(e,16);
    finish();
    for(int i=0;i<16;i++) {
        float x=i+11,y=2*i-14;
        F4 want={x+2*y,-3*x+4*y,5*x-6*y,y};
        for(int j=0;j<4;j++) nearValue(i,0,j,((F4 *)r.contents)[i][j],want[j],0);
    }
}
static void pointers(void) {
    uint32_t v[64];
    for(int i=0;i<64;i++) v[i]=i*i+9;
    Buf r=buffer(sizeof v);
    Compute e=kernel(@"struct Span {device const uint *base;uint count;};"
        "uint at(thread const Span &s,uint i){return s.base[i%s.count];}"
        "kernel void k(device uint *r [[buffer(0)]],device const uint *v [[buffer(1)]],"
        "uint i [[thread_position_in_grid]]){Span s={v+((i&1u)*32u),32u};r[i]=at(s,7*i);}",r);
    [e setBuffer:bytes(v,sizeof v) offset:0 atIndex:1];
    dispatch(e,64);
    finish();
    for(int i=0;i<64;i++) equal(i,0,((uint32_t *)r.contents)[i],v[32*(i%2)+(7*i)%32]);
}
static void flow(void) {
    Buf r=buffer(128*4);
    memset(r.contents,0xa5,r.length);
    Compute e=kernel(@"kernel void k(device uint *r [[buffer(0)]],uint i [[thread_position_in_grid]]){"
        "if(i%7==2)return; uint n=3;"
        "for(uint a=0;a<=i%5;a++)for(uint b=0;b<i%11;b++){"
        "switch((a+b+i)%4){case 0:n+=a;break;case 1:n^=b;break;case 2:continue;default:n*=3;}"
        "n+=b+2;}r[i]=n;}",r);
    dispatch(e,128);
    finish();
    for(int i=0;i<128;i++) {
        uint32_t n=3;
        for(int a=0;a<=i%5;a++) for(int b=0;b<i%11;b++) {
            int k=(a+b+i)%4;
            if(k!=2) n=(k==0?n+a:k==1?n^b:n*3)+b+2;
        }
        equal(i,0,((uint32_t *)r.contents)[i],i%7==2?0xa5a5a5a5u:n);
    }
}
static void arrays(void) {
    Tex t[3];
    id<MTLSamplerState> s[2];
    for(int i=0;i<3;i++) {
        uint8_t v[]={20+i,50+i,80+i,110+i};
        t[i]=makeTexture(desc(MTLPixelFormatR8Unorm,4,1,MTLTextureUsageShaderRead));
        upload(t[i],0,0,v,4,1);
    }
    for(int i=0;i<2;i++) {
        MTLSamplerDescriptor *d=[MTLSamplerDescriptor new];
        d.sAddressMode=i?MTLSamplerAddressModeRepeat:MTLSamplerAddressModeClampToEdge;
        s[i]=[gpu newSamplerStateWithDescriptor:d];
        REQUIRE(s[i],@"missing sampler");
    }
    Buf r=buffer(24);
    Compute e=kernel(@"kernel void k(device float *r [[buffer(0)]],array<texture2d<float>,3> t [[texture(4)]],"
        "array<sampler,2> s [[sampler(1)]],uint i [[thread_position_in_grid]]){"
        "r[i]=t[i%3].sample(s[i/3],float2(1.375f,.5f),level(0.f)).r;}",r);
    [e setTextures:t withRange:NSMakeRange(4,3)];
    [e setSamplerStates:s withRange:NSMakeRange(1,2)];
    dispatch(e,6);
    finish();
    for(int i=0;i<6;i++) nearValue(i,0,0,255*((float *)r.contents)[i],(i<3?110:50)+i%3,.01);
}
static void functions(void) {
    if(!gpu.supportsFunctionPointers) SKIP(@"no function pointers");
    Lib l=library(@"[[visible]] uint inc(uint x){return x+17;}"
        "[[visible]] uint triple(uint x){return x*3;}"
        "using Fn=uint(uint);kernel void k(device uint *r [[buffer(0)]],"
        "visible_function_table<Fn> table [[buffer(1)]],uint i [[thread_position_in_grid]]){"
        "r[i]=table[i%2](i);}");
    MTLLinkedFunctions *links=[MTLLinkedFunctions new];
    links.functions=@[fn(l,@"inc"),fn(l,@"triple")];
    MTLComputePipelineDescriptor *d=[MTLComputePipelineDescriptor new];
    d.computeFunction=fn(l,@"k");
    d.linkedFunctions=links;
    NSError *error=nil;
    CP ps=[gpu newComputePipelineStateWithDescriptor:d options:0 reflection:nil error:&error];
    REQUIRE(ps,@"link %@",error);
    MTLVisibleFunctionTableDescriptor *td=[MTLVisibleFunctionTableDescriptor new];
    td.functionCount=2;
    id<MTLVisibleFunctionTable> table=[ps newVisibleFunctionTableWithDescriptor:td];
    REQUIRE(table,@"missing table");
    for(int i=0;i<2;i++) {
        id<MTLFunctionHandle> h=[ps functionHandleWithFunction:links.functions[i]];
        REQUIRE(h,@"missing handle %d",i);
        [table setFunction:h atIndex:i];
    }
    Buf r=buffer(256);
    Compute e=[cb computeCommandEncoder];
    [e setComputePipelineState:ps];
    [e setVisibleFunctionTable:table atBufferIndex:1];
    [e setBuffer:r offset:0 atIndex:0];
    [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
    [e endEncoding];
    finish();
    for(int i=0;i<64;i++) equal(i,0,((uint32_t *)r.contents)[i],i%2?3*i:i+17);
}
static void discardEffects(void) {
    Tex t=target(RGBA,16,8);
    Buf flags=buffer(8*4);
    memset(flags.contents,0,flags.length);
    Render e=beginRender(pass(t),renderPSO(pipeline(@SCREEN
        "fragment float4 fs(float4 p [[position]],device atomic_uint *flags [[buffer(0)]]){"
        "uint2 q=uint2(p.xy);if((q.x+q.y)%2==0) discard_fragment();"
        "atomic_fetch_or_explicit(flags+q.y,1u<<q.x,memory_order_relaxed);return float4(1);}",RGBA)));
    [e setFragmentBuffer:flags offset:0 atIndex:0];
    draw(e);
    [e endEncoding];
    checkImage(t,^uint32_t(int x,int y){return (x+y)%2?UINT32_MAX:0;});
    for(int y=0;y<8;y++) equal(0,y,((uint32_t *)flags.contents)[y],y%2?0x5555:0xaaaa);
}
static void gradients(BOOL interpolate) {
    NSString *src=interpolate?
        @"struct V{float4 p [[position]];float a [[center_perspective]];float b [[center_no_perspective]];"
         "float c [[centroid_no_perspective]];float tag [[flat]];};"
         "vertex V vs(uint i [[vertex_id]]){float u=i==1?1.f:0.f;float w=1+u;"
         "return V{float4(4*u-1,i==2?3.f:-1.f,0,1)*w,u,u,u,7.f};}"
         "fragment float4 fs(V v [[stage_in]]){return float4(v.a,v.b,v.c,v.tag);}":
        @SCREEN "fragment float4 fs(float4 p [[position]]){float v=2*p.x-3*p.y;"
         "return float4(dfdx(v),dfdy(v),fwidth(v),dfdy(p.x));}";
    Tex t=target(MTLPixelFormatRGBA32Float,8,8);
    Render e=beginRender(pass(t),renderPSO(pipeline(src,t.pixelFormat)));
    draw(e);
    [e endEncoding];
    Buf r=readback(t);
    finish();
    for(int y=0;y<8;y++) for(int x=0;x<8;x++) {
        float u=(x+.5f)/16;
        F4 want=interpolate?(F4){u/(2-u),u,u,7}:(F4){2,-3,5,0};
        for(int c=0;c<4;c++) nearValue(x,y,c,((F4 *)r.contents)[y*16+x][c],want[c],.0002);
    }
}
static void layerOrViewport(BOOL layer) {
    NSString *src=F(@"struct V{float4 p [[position]];uint dst [[%@]];uint id [[flat]];};"
        "vertex V vs(uint i [[vertex_id]],uint j [[instance_id]]){"
        "return V{float4(i==1?3.f:-1.f,i==2?3.f:-1.f,0,1),1u-j,j};}"
        "fragment float4 fs(V v [[stage_in]]){return v.id==0?float4(1,0,0,1):float4(0,1,0,1);}",
        layer?@"render_target_array_index":@"viewport_array_index");
    MTLTextureDescriptor *d=desc(RGBA,16,8,MTLTextureUsageRenderTarget);
    if(layer) {
        d.textureType=MTLTextureType2DArray;
        d.arrayLength=2;
    }
    Tex t=makeTexture(d);
    MTLRenderPassDescriptor *p=pass(t);
    if(layer) p.renderTargetArrayLength=2;
    MTLRenderPipelineDescriptor *q=pipeline(src,RGBA);
    q.inputPrimitiveTopology=MTLPrimitiveTopologyClassTriangle; // a layer needs it on Apple GPUs
    Render e=beginRender(p,renderPSO(q));
    if(!layer) {
        MTLViewport v[]={{0,0,8,8,0,1},{8,0,8,8,0,1}};
        MTLScissorRect s[]={{0,0,16,8},{0,0,16,8}};
        [e setViewports:v count:2];
        [e setScissorRects:s count:2];
    }
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:2];
    [e endEncoding];
    Buf r[2];
    for(int i=0;i<(layer?2:1);i++) {
        Tex v=layer?[t newTextureViewWithPixelFormat:RGBA textureType:MTLTextureType2D
            levels:NSMakeRange(0,1) slices:NSMakeRange(i,1)]:t;
        REQUIRE(v,@"missing slice %d",i);
        r[i]=readback(v);
    }
    finish();
    for(int i=0;i<(layer?2:1);i++) for(int y=0;y<8;y++) for(int x=0;x<16;x++)
        equal(x,y+8*i,pixel(r[i],x,y),(layer?i:x/8)?0xff0000ff:0xff00ff00);
}
static void minLod(void) {
    MTLTextureDescriptor *d=desc(RGBA,8,8,MTLTextureUsageShaderRead);
    d.mipmapLevelCount=4;
    Tex src=makeTexture(d),t=target(RGBA,8,8);
    for(int i=0;i<4;i++) {
        uint32_t data[64];
        for(int j=0;j<64;j++) data[j]=0xff000010u+48*i;
        upload(src,0,i,data,32>>i,8>>i);
    }
    Render e=beginRender(pass(t),renderPSO(pipeline(@SCREEN
        "fragment float4 fs(float4 p [[position]],texture2d<float> t [[texture(0)]]){"
        "constexpr sampler s(filter::nearest,mip_filter::nearest);"
        "return t.sample(s,p.xy/8.f,min_lod_clamp(p.x<4?1.f:2.f));}",RGBA)));
    [e setFragmentTexture:src atIndex:0];
    draw(e);
    [e endEncoding];
    checkImage(t,^uint32_t(int x,int y){(void)y;return 0xff000010u+48*(x<4?1:2);});
}
static void rasterCases(void) {
    test(@"discard-atomic",^{discardEffects();});
    test(@"derivatives",^{gradients(NO);});
    test(@"interpolation",^{gradients(YES);});
    test(@"clip-distance",^{
        Tex t=target(RGBA,16,8);
        Render e=beginRender(pass(t),renderPSO(pipeline(
            @"struct V{float4 p [[position]];float d [[clip_distance]] [2];};"
             "vertex V vs(uint i [[vertex_id]]){float x=i==1?3.f:-1.f;"
             "return V{float4(x,i==2?3.f:-1.f,0,1),{x+.5f,.25f-x}};}" WHITE,RGBA)));
        draw(e);
        [e endEncoding];
        checkImage(t,^uint32_t(int x,int y){(void)y;return x>=4 && x<10?UINT32_MAX:0;});
    });
    test(@"point-size",^{
        Tex t=target(RGBA,16,8);
        Render e=beginRender(pass(t),renderPSO(pipeline(
            @"struct V{float4 p [[position]];float s [[point_size]];};"
             "vertex V vs(uint i [[vertex_id]]){return V{float4(i?.5f:-.5f,0,0,1),i?6.f:2.f};}" WHITE,RGBA)));
        [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:2];
        [e endEncoding];
        checkImage(t,^uint32_t(int x,int y){
            int half=x<8?1:3;
            return abs(x%8*2-7)<2*half && abs(2*y-7)<2*half?UINT32_MAX:0;
        });
    });
    test(@"front-facing",^{
        Tex t=target(RGBA,16,8);
        Render e=beginRender(pass(t),renderPSO(pipeline(@SCREEN
            "fragment float4 fs(bool f [[front_facing]]){return float4(f?1.f:0.f,0,0,1);}",RGBA)));
        for(int i=0;i<2;i++) {
            [e setFrontFacingWinding:i?MTLWindingClockwise:MTLWindingCounterClockwise];
            [e setScissorRect:(MTLScissorRect){8*i,0,8,8}];
            draw(e);
        }
        [e endEncoding];
        checkImage(t,^uint32_t(int x,int y){(void)y;return x<8?0xff0000ff:0xff000000;});
    });
    test(@"primitive-id",^{
        Tex t=target(RGBA,16,8);
        Render e=beginRender(pass(t),renderPSO(pipeline(
            @"vertex float4 vs(uint i [[vertex_id]]){float x=i==1||i==3||i==4?1.f:-1.f;"
             "float y=i==2||i==4||i==5?1.f:-1.f;return float4(x,y,0,1);}"
             "fragment float4 fs(uint id [[primitive_id]]){return float4(float(id),0,0,1);}",RGBA)));
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
        [e endEncoding];
        checkImage(t,^uint32_t(int x,int y){return x>2*y?0xff0000ff:0xff000000;});
    });
    test(@"layer-index",^{layerOrViewport(YES);});
    test(@"viewport-index",^{layerOrViewport(NO);});
    test(@"min-lod",^{minLod();});
}
static void lanes(BOOL quad) {
    NSString *src=quad?
        @"kernel void k(device uint4 *r [[buffer(0)]],uint i [[thread_index_in_threadgroup]],"
         "uint lane [[thread_index_in_quadgroup]]){"
         "r[i]=uint4(lane,quad_shuffle(lane+5u,ushort(2)),quad_shuffle_xor(lane,ushort(3)),"
         "quad_broadcast(lane,ushort(1)));}":
        @"kernel void k(device uint4 *r [[buffer(0)]],uint i [[thread_index_in_threadgroup]],"
         "uint lane [[thread_index_in_simdgroup]]){"
         "r[i]=uint4(lane,simd_sum(lane+1u),simd_prefix_exclusive_sum(lane+1u),"
         "simd_shuffle_xor(lane,ushort(1)));}";
    CP ps=computePSO(fn(library(src),@"k"));
    int w=(int)ps.threadExecutionWidth;
    if(w<4 || w%4) SKIP(@"need complete quads, SIMD width %d",w);
    Buf r=buffer(w*16);
    Compute e=[cb computeCommandEncoder];
    [e setComputePipelineState:ps];
    [e setBuffer:r offset:0 atIndex:0];
    [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(w,1,1)];
    [e endEncoding];
    finish();
    int seen[w];
    memset(seen,0,sizeof seen);
    for(int i=0;i<w;i++) {
        uint32_t *v=(uint32_t *)r.contents+4*i;
        unsigned lane=v[0];
        REQUIRE(lane<(unsigned)(quad?4:w),@"thread %d invalid lane %u",i,lane);
        seen[lane]++;
        equal(i,1,v[1],quad?7:w*(w+1)/2);
        equal(i,2,v[2],quad?(lane^3):lane*(lane+1)/2);
        equal(i,3,v[3],quad?1:(lane^1));
    }
    for(int i=0;i<(quad?4:w);i++) equal(i,0,seen[i],quad?w/4:1);
}
static void atomicTickets(void) {
    Buf r=buffer(4);
    memset(r.contents,0,r.length);
    Compute e=kernel(@"kernel void k(device atomic_uint *n [[buffer(0)]],device uint *r [[buffer(1)]],"
        "uint i [[thread_position_in_grid]]){r[i]=atomic_fetch_add_explicit(n,1u,memory_order_relaxed);}",r);
    Buf tickets=buffer(256*4);
    [e setBuffer:tickets offset:0 atIndex:1];
    [e dispatchThreadgroups:MTLSizeMake(4,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
    [e endEncoding];
    finish();
    equal(0,0,*(uint32_t *)r.contents,256);
    int counts[256]={0};
    for(int i=0;i<256;i++) {
        unsigned n=((uint32_t *)tickets.contents)[i];
        REQUIRE(n<256,@"thread %d got ticket %u want 0..255",i,n);
        counts[n]++;
    }
    for(int i=0;i<256;i++) equal(i,0,counts[i],1);
}
static void textureAtomic(void) {
    if(gpu.readWriteTextureSupport==MTLReadWriteTextureTierNone ||
       !([gpu supportsFamily:MTLGPUFamilyApple6] || [gpu supportsFamily:MTLGPUFamilyMac2]))
        SKIP(@"requires read/write texture atomics");
    Tex t=makeTexture(desc(MTLPixelFormatR32Uint,8,1,
        MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite|MTLTextureUsageShaderAtomic));
    uint32_t start[]={1,2,3,4,5,6,7,8};
    upload(t,0,0,start,32,1);
    Compute e=kernel(@"kernel void k(texture2d<uint,access::read_write> t [[texture(0)]],"
        "uint i [[thread_position_in_grid]]){t.atomic_fetch_add(uint2(i%8,0),uint4(i+1u));}",nil);
    [e setTexture:t atIndex:0];
    [e dispatchThreadgroups:MTLSizeMake(4,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
    [e endEncoding];
    checkImage(t,^uint32_t(int x,int y){
        (void)y;
        unsigned n=x+1;
        for(int i=x;i<256;i+=8) n+=i+1;
        return n;
    });
}
static void sizes(int first,int last) {
    static CP ps;
    if(!ps) ps=computePSO(fn(library(
        @"kernel void k(device uint *out [[buffer(0)]],uint i [[thread_index_in_threadgroup]],"
         "uint3 sz [[threads_per_threadgroup]]){threadgroup uint a[1024];"
         "a[i]=i+sz.x*1024;threadgroup_barrier(mem_flags::mem_threadgroup);"
         "out[i]=a[sz.x-1-i];}"),@"k"));
    int limit=(int)MIN(ps.maxTotalThreadsPerThreadgroup,gpu.maxThreadsPerThreadgroup.width);
    if(first>limit) SKIP(@"maximum width %d",limit);
    last=MIN(last,limit);
    Buf r=buffer(4096*(last-first+1));
    memset(r.contents,0xff,r.length);
    Compute e=[cb computeCommandEncoder];
    [e setComputePipelineState:ps];
    for(int n=first;n<=last;n++) {
        [e setBuffer:r offset:(n-first)*4096 atIndex:0];
        [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(n,1,1)];
    }
    [e endEncoding];
    finish();
    for(int n=first;n<=last;n++) for(int i=0;i<1024;i++)
        equal(i,n,((uint32_t *)r.contents)[(n-first)*1024+i],i<n?(unsigned)(n*1024+n-1-i):UINT32_MAX);
}
static void cases(void) {
    test(@"packed-records",^{records();});
    test(@"long",^{longMath();});
    test(@"matrix-transpose",^{matrix();});
    test(@"struct-pointers",^{pointers();});
    test(@"switch-loop-return",^{flow();});
    test(@"texture-sampler-arrays",^{arrays();});
    test(@"visible-indirect",^{functions();});
    rasterCases();
    test(@"simd",^{lanes(NO);});
    test(@"quad",^{lanes(YES);});
    test(@"atomic-tickets",^{atomicTickets();});
    test(@"texture-atomic",^{textureAtomic();});
    for(int i=1;i<=1024;i+=64) test(F(@"group-%d-%d",i,i+63),^{sizes(i,i+63);});
}

#import "common.h"

static void stripe(Render e,int i) {
    [e setScissorRect:(MTLScissorRect){4*i,0,4,4}];
    draw(e);
}
static void renderBindings(void) {
    NSString *src=@"struct V {float4 p [[position]]; uint r [[flat]];};"
        "vertex V vs(uint i [[vertex_id]],constant uint &r [[buffer(5)]]){"
        "return V{float4(i==1?3.f:-1.f,i==2?3.f:-1.f,0,1),r};}"
        "fragment float4 fs(V v [[stage_in]],constant uint &g [[buffer(5)]]){"
        "return float4(float(v.r)/255.f,float(g)/255.f,0,1);}";
    RP a=renderPSO(pipeline(src,RGBA));
    RP b=renderPSO(pipeline(@SCREEN WHITE,RGBA));
    Buf data=buffer(1024);
    for(int i=0;i<4;i++) ((uint32_t *)data.contents)[64*i]=20+i;
    Tex t=target(RGBA,28,4);
    Render e=beginRender(pass(t),a);
    [e setVertexBuffer:data offset:0 atIndex:5];
    [e setFragmentBuffer:data offset:256 atIndex:5];
    stripe(e,0);
    [e setVertexBufferOffset:512 atIndex:5];
    [e setFragmentBufferOffset:768 atIndex:5];
    stripe(e,1);
    [e setRenderPipelineState:b];
    stripe(e,2);
    [e setRenderPipelineState:a];
    stripe(e,3);
    uint32_t n=41;
    [e setVertexBytes:&n length:4 atIndex:5];
    n=59;
    [e setFragmentBytes:&n length:4 atIndex:5];
    n=0;
    stripe(e,4);
    [e setVertexBuffer:data offset:256 atIndex:5];
    stripe(e,5);
    [e setFragmentBuffer:data offset:0 atIndex:5];
    stripe(e,6);
    [e endEncoding];
    checkImage(t,^uint32_t(int x,int y){
        (void)y;
        int r[]={20,22,0,22,41,21,21},g[]={21,23,0,23,59,59,20};
        return x/4==2?UINT32_MAX:0xff000000u+r[x/4]+256*g[x/4];
    });
}
static void computeBindings(void) {
    Lib l=library(@"kernel void a(device uint *o [[buffer(0)]],constant uint &v [[buffer(7)]]){o[0]=v;}"
                  "kernel void b(device uint *o [[buffer(0)]],constant uint &v [[buffer(7)]]){o[0]=v*5;}");
    CP a=computePSO(fn(l,@"a")), b=computePSO(fn(l,@"b"));
    Buf data=buffer(768),r=buffer(1536);
    for(int i=0;i<3;i++) ((uint32_t *)data.contents)[64*i]=31+i;
    Compute e=[cb computeCommandEncoder];
    [e setComputePipelineState:a];
    [e setBuffer:data offset:256 atIndex:7];
    [e setBuffer:r offset:0 atIndex:0];
    for(int i=0;i<6;i++) {
        if(i) [e setBufferOffset:i*256 atIndex:0];
        if(i==1) [e setBufferOffset:512 atIndex:7];
        if(i==2) [e setComputePipelineState:b];
        if(i==3) {
            uint32_t v=107;
            [e setBytes:&v length:4 atIndex:7];
        }
        if(i==4) [e setComputePipelineState:a];
        if(i==5) [e setBuffer:data offset:0 atIndex:7];
        [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
    }
    [e endEncoding];
    finish();
    int want[]={32,33,165,535,107,31};
    for(int i=0;i<6;i++) equal(i,0,((uint32_t *)r.contents)[64*i],want[i]);
}
static Tex swatch(MTLTextureType type,int red) {
    MTLTextureDescriptor *d=desc(RGBA,2,2,MTLTextureUsageShaderRead);
    d.textureType=type;
    if(type==MTLTextureType2DArray) d.arrayLength=2;
    Tex t=makeTexture(d);
    for(int s=0;s<(type==MTLTextureTypeCube?6:(int)d.arrayLength);s++) {
        uint32_t v[4];
        for(int j=0;j<4;j++) v[j]=0xff000000u+red+s;
        upload(t,s,0,v,8,2);
    }
    return t;
}
static void rangeHoles(BOOL render) {
    uint32_t v[]={13,37};
    Buf inputs[]={bytes(v,4),nil,bytes(v+1,4)};
    NSUInteger offsets[]={0,0,0};
    Tex textures[]={swatch(MTLTextureType2D,67),nil,swatch(MTLTextureType2D,89)};
    MTLSamplerDescriptor *d=[MTLSamplerDescriptor new];
    id<MTLSamplerState> samplers[]={[gpu newSamplerStateWithDescriptor:d],nil,[gpu newSamplerStateWithDescriptor:d]};
    REQUIRE(samplers[0] && samplers[2],@"missing sampler");
    NSRange range=NSMakeRange(3,3);
    // Only access the live slots on either side of the hole.
    NSString *params=@"constant uint &a [[buffer(3)]],constant uint &b [[buffer(5)]],"
        "texture2d<float> t [[texture(3)]],texture2d<float> u [[texture(5)]],"
        "sampler s [[sampler(3)]],sampler q [[sampler(5)]]){"
        "float4 c=float4(float(a)/255.f,float(b)/255.f,t.sample(s,float2(.25f),level(0.f)).r,"
        "u.sample(q,float2(.75f),level(0.f)).r);";
    if(render) {
        RP ps=renderPSO(pipeline(F(@SCREEN "fragment float4 fs(%@return c;}",params),RGBA));
        Tex t=target(RGBA,4,4);
        Render e=beginRender(pass(t),ps);
        [e setFragmentBuffers:inputs offsets:offsets withRange:range];
        [e setFragmentTextures:textures withRange:range];
        [e setFragmentSamplerStates:samplers withRange:range];
        draw(e);
        [e endEncoding];
        solid(t,0x5943250d);
    } else {
        Buf r=buffer(16);
        Compute e=kernel(F(@"kernel void k(device float4 *o [[buffer(0)]],%@o[0]=c;}",params),r);
        [e setBuffers:inputs offsets:offsets withRange:range];
        [e setTextures:textures withRange:range];
        [e setSamplerStates:samplers withRange:range];
        dispatch(e,1);
        finish();
        int want[]={13,37,67,89};
        for(int i=0;i<4;i++) nearValue(0,0,i,255*((float *)r.contents)[i],want[i],.01);
    }
}
static void layouts(void) {
    NSString *src=@"struct A{float4 c [[attribute(0)]];};"
        "struct V{float4 p [[position]]; float4 c;};"
        "vertex V vs(A a [[stage_in]],uint i [[vertex_id]]){"
        "return V{float4(i==1?3.f:-1.f,i==2?3.f:-1.f,0,1),a.c};}"
        "fragment float4 fs(V v [[stage_in]]){return v.c;}";
    MTLRenderPipelineDescriptor *d=pipeline(src,RGBA);
    MTLVertexDescriptor *v=[MTLVertexDescriptor vertexDescriptor];
    v.attributes[0].bufferIndex=3;
    v.attributes[0].format=MTLVertexFormatUChar4Normalized;
    v.layouts[3].stride=8;
    d.vertexDescriptor=v;
    RP a=renderPSO(d);
    v.attributes[0].format=MTLVertexFormatFloat4;
    v.attributes[0].offset=32;
    v.layouts[3].stride=48;
    d.vertexDescriptor=v;
    RP b=renderPSO(d);
    Buf data=buffer(144);
    memset(data.contents,0,data.length);
    for(int i=0;i<3;i++) {
        ((uint32_t *)data.contents)[2*i]=0xff0000ff;
        ((F4 *)data.contents)[3*i+2]=(F4){0,1,0,1};
    }
    Tex t=target(RGBA,12,4);
    Render e=beginRender(pass(t),a);
    [e setVertexBuffer:data offset:0 atIndex:3];
    stripe(e,0);
    [e setRenderPipelineState:b];
    stripe(e,1);
    [e setRenderPipelineState:a];
    stripe(e,2);
    [e endEncoding];
    checkImage(t,^uint32_t(int x,int y){(void)y; return x/4==1?0xff00ff00:0xff0000ff;});
}
static void samplerBindings(void) {
    Tex src=makeTexture(desc(RGBA,2,1,MTLTextureUsageShaderRead));
    uint32_t colors[]={0xff0000ff,0xff00ff00};
    upload(src,0,0,colors,8,1);
    MTLSamplerDescriptor *d=[MTLSamplerDescriptor new];
    id<MTLSamplerState> edge=[gpu newSamplerStateWithDescriptor:d];
    d.sAddressMode=MTLSamplerAddressModeRepeat;
    id<MTLSamplerState> repeat=[gpu newSamplerStateWithDescriptor:d];
    REQUIRE(edge && repeat,@"missing samplers");
    RP ps=renderPSO(pipeline(@SCREEN
        "fragment float4 fs(texture2d<float> t [[texture(4)]],sampler s [[sampler(2)]]){"
        "return t.sample(s,float2(1.25f,.5f),level(0.f));}",RGBA));
    RP other=renderPSO(pipeline(@SCREEN WHITE,RGBA));
    Tex t=target(RGBA,24,4);
    MTLRenderPassDescriptor *p=pass(t);
    Render e=beginRender(p,ps);
    [e setFragmentTexture:src atIndex:4];
    [e setFragmentSamplerState:repeat atIndex:2];
    stripe(e,0);
    [e setRenderPipelineState:other];
    stripe(e,1);
    [e setRenderPipelineState:ps];
    stripe(e,2);
    [e setFragmentSamplerState:edge atIndex:2];
    stripe(e,3);
    [e endEncoding];
    p.colorAttachments[0].loadAction=MTLLoadActionLoad;
    e=beginRender(p,ps);
    [e setFragmentTexture:src atIndex:4];
    [e setFragmentSamplerState:repeat atIndex:2];
    stripe(e,4);
    stripe(e,5);
    [e endEncoding];
    checkImage(t,^uint32_t(int x,int y){
        (void)y;
        return x/4==1?UINT32_MAX:x/4==3?0xff00ff00:0xff0000ff;
    });
}
static void textureSwitch(void) {
    NSArray *types=@[@"texture2d<float>",@"texture2d_array<float>",@"texturecube<float>",
                     @"texture_buffer<float,access::read>"];
    NSArray *fetch=@[@"t.sample(s,float2(.5f))",@"t.sample(s,float2(.5f),1u)",
                     @"t.sample(s,float3(0,0,-1))",@"t.read(7u)"];
    RP ps[4];
    for(int i=0;i<4;i++) ps[i]=renderPSO(pipeline(F(@SCREEN
        "fragment float4 fs(%@ t [[texture(2)]]){constexpr sampler s(filter::nearest);return %@;}",
        types[i],fetch[i]),RGBA));
    Buf data=buffer(256);
    ((uint32_t *)data.contents)[7]=0xff000077;
    MTLTextureDescriptor *td=[MTLTextureDescriptor textureBufferDescriptorWithPixelFormat:RGBA
        width:64 resourceOptions:SHARED usage:MTLTextureUsageShaderRead];
    Tex views[]={swatch(MTLTextureType2D,11),swatch(MTLTextureType2DArray,30),
        swatch(MTLTextureTypeCube,50),[data newTextureWithDescriptor:td offset:0 bytesPerRow:256]};
    REQUIRE(views[3],@"missing buffer view");
    Tex t=target(RGBA,20,4);
    Render e=beginRender(pass(t),ps[0]);
    for(int i=0;i<5;i++) {
        [e setRenderPipelineState:ps[i%4]];
        [e setFragmentTexture:views[i%4] atIndex:2];
        stripe(e,i);
    }
    [e endEncoding];
    checkImage(t,^uint32_t(int x,int y){
        (void)y;
        int red[]={11,31,55,119,11};
        return 0xff000000u+red[x/4];
    });
}
static void defaults(int kind) {
    Tex t=target(RGBA,12,8);
    MTLRenderPassDescriptor *p=pass(t);
    MTLRenderPipelineDescriptor *pd=pipeline(@SCREEN WHITE,RGBA);
    MTLDepthStencilDescriptor *ds=[MTLDepthStencilDescriptor new];
    if(kind==2) {
        pd.depthAttachmentPixelFormat=MTLPixelFormatDepth32Float;
        p.depthAttachment.texture=target(pd.depthAttachmentPixelFormat,12,8);
        p.depthAttachment.loadAction=MTLLoadActionClear;
        p.depthAttachment.clearDepth=.25;
        p.depthAttachment.storeAction=MTLStoreActionStore;
        ds.depthCompareFunction=MTLCompareFunctionNever;
        ds.depthWriteEnabled=YES;
    }
    MTLStencilDescriptor *st=[MTLStencilDescriptor new];
    if(kind>=3) {
        pd.stencilAttachmentPixelFormat=MTLPixelFormatStencil8;
        p.stencilAttachment.texture=target(MTLPixelFormatStencil8,12,8);
        p.stencilAttachment.loadAction=MTLLoadActionClear;
        p.stencilAttachment.clearStencil=0;
        st.stencilCompareFunction=MTLCompareFunctionNever;
        ds.frontFaceStencil=ds.backFaceStencil=st;
    }
    RP ps=renderPSO(pd);
    Render e=beginRender(p,ps);
    if(kind==0) [e setViewport:(MTLViewport){1,1,3,3,0,1}];
    if(kind==1) [e setScissorRect:(MTLScissorRect){3,2,4,3}];
    if(kind>=2) {
        id<MTLDepthStencilState> state=[gpu newDepthStencilStateWithDescriptor:ds];
        REQUIRE(state,@"missing depth/stencil state");
        [e setDepthStencilState:state];
        if(kind>=3) [e setStencilReferenceValue:91];
    }
    draw(e);
    [e endEncoding];
    e=beginRender(p,ps);
    if(kind==4) {
        st.stencilCompareFunction=MTLCompareFunctionEqual;
        ds.frontFaceStencil=ds.backFaceStencil=st;
        id<MTLDepthStencilState> state=[gpu newDepthStencilStateWithDescriptor:ds];
        REQUIRE(state,@"missing stencil state");
        [e setDepthStencilState:state];
    }
    draw(e);
    [e endEncoding];
    Buf depth=kind==2?readback(p.depthAttachment.texture):nil;
    solid(t,UINT32_MAX);
    if(depth) for(int y=0;y<8;y++) for(int x=0;x<12;x++)
        nearValue(x,y,0,((float *)depth.contents)[64*y+x],.25,0);
}
static void samples(int n) {
    if(![gpu supportsTextureSampleCount:n]) SKIP(@"%dx unavailable",n);
    MTLRenderPipelineDescriptor *d=pipeline(@SCREEN
        "fragment float4 fs(constant float4 &c [[buffer(0)]]){return c;}",RGBA);
    RP single=renderPSO(d);
    d.rasterSampleCount=n;
    RP many=renderPSO(d);
    MTLTextureDescriptor *td=desc(RGBA,8,8,MTLTextureUsageRenderTarget);
    td.textureType=MTLTextureType2DMultisample;
    td.sampleCount=n;
    Tex ms=makeTexture(td), t=target(RGBA,8,8);
    Buf r[3];
    for(int i=0;i<3;i++) {
        MTLRenderPassDescriptor *p=pass(i==1?ms:t);
        if(i==1) {
            p.colorAttachments[0].resolveTexture=t;
            p.colorAttachments[0].storeAction=MTLStoreActionMultisampleResolve;
        }
        Render e=beginRender(p,i==1?many:single);
        F4 v={i==0,i==1,i==2,1};
        [e setFragmentBytes:&v length:sizeof v atIndex:0];
        draw(e);
        [e endEncoding];
        r[i]=readback(t);
    }
    finish();
    for(int i=0;i<3;i++) for(int y=0;y<8;y++) for(int x=0;x<8;x++)
        equal(x,y,pixel(r[i],x,y),0xff000000u|(255u<<(8*i)));
}
static void dependency(BOOL separate) {
    Tex src=makeTexture(desc(RGBA,16,8,MTLTextureUsageShaderRead|MTLTextureUsageRenderTarget));
    Tex t=target(RGBA,16,8);
    RP write=renderPSO(pipeline(@SCREEN "fragment float4 fs(float4 p [[position]]){"
        "return float4(p.x<8?1.f:0.f,p.y<4?1.f:0.f,0,1);}",RGBA));
    RP read=renderPSO(pipeline(@SCREEN "fragment float4 fs(float4 p [[position]],texture2d<float> t [[texture(0)]]){"
        "constexpr sampler s(filter::nearest); return t.sample(s,p.xy/float2(16,8)).grba;}",RGBA));
    Render e=beginRender(pass(src),write);
    draw(e);
    [e endEncoding];
    id<MTLCommandBuffer> first=cb;
    if(separate) {
        cb=[queue commandBuffer];
        REQUIRE(cb,@"missing second command buffer");
    }
    e=beginRender(pass(t),read);
    [e setFragmentTexture:src atIndex:0];
    draw(e);
    [e endEncoding];
    Buf r=readback(t);
    if(separate) [first commit];
    [cb commit];
    [cb waitUntilCompleted];
    if(separate) checkCB(first);
    checkCB(cb);
    for(int y=0;y<8;y++) for(int x=0;x<16;x++)
        equal(x,y,pixel(r,x,y),0xff000000u+(y<4?255:0)+(x<8?65280:0));
}
static void cases(void) {
    test(@"render-bindings",^{renderBindings();});
    test(@"compute-bindings",^{computeBindings();});
    test(@"fragment-range-nil",^{rangeHoles(YES);});
    test(@"compute-range-nil",^{rangeHoles(NO);});
    test(@"vertex-layout-switch",^{layouts();});
    test(@"sampler-bindings",^{samplerBindings();});
    test(@"texture-type-switch",^{textureSwitch();});
    NSArray *states=@[@"viewport",@"scissor",@"depth",@"stencil",@"stencil-reference"];
    for(int i=0;i<5;i++) test(F(@"default-%@",states[i]),^{defaults(i);});
    for(int n=2;n<=4;n+=2) test(F(@"switch-1-%d-1",n),^{samples(n);});
    test(@"render-sample-encoders",^{dependency(NO);});
    test(@"render-sample-buffers",^{dependency(YES);});
}

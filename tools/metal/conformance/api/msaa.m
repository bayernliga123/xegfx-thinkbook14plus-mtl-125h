#import "common.h"

static Tex multi(MTLPixelFormat fmt,int n,BOOL readable) {
    if(![gpu supportsTextureSampleCount:n]) SKIP(@"%dx unavailable",n);
    MTLTextureDescriptor *d=desc(fmt,8,8,MTLTextureUsageRenderTarget);
    if(readable) d.usage|=MTLTextureUsageShaderRead;
    d.textureType=MTLTextureType2DMultisample;
    d.sampleCount=n;
    return makeTexture(d);
}
static void color(int n,int mode) {
    Tex ms=multi(RGBA,n,mode==3), t=target(RGBA,8,8);
    NSArray *frag=@[@WHITE,
        (@"struct Out { float4 c [[color(0)]]; uint mask [[sample_mask]]; };"
         "fragment Out fs(){return Out{float4(1),5u};}"),
        @"fragment float4 fs(float4 p [[position]]){return float4(1,1,1,p.x<4?0.f:1.f);}",
        @"fragment float4 fs(uint i [[sample_id]]){return float4(float(i+1)*.25f,0,0,1);}"];
    MTLRenderPipelineDescriptor *pd=pipeline([@SCREEN stringByAppendingString:frag[mode]],RGBA);
    pd.rasterSampleCount=n;
    pd.alphaToCoverageEnabled=mode==2;
    MTLRenderPassDescriptor *p=pass(ms);
    p.colorAttachments[0].resolveTexture=t;
    p.colorAttachments[0].storeAction=mode==3?MTLStoreActionStoreAndMultisampleResolve:MTLStoreActionMultisampleResolve;
    Render e=beginRender(p,renderPSO(pd));
    draw(e);
    [e endEncoding];
    Buf samples=nil;
    if(mode==3) {
        samples=buffer(64*n*4);
        Compute c=kernel(@"kernel void k(texture2d_ms<float,access::read> t [[texture(0)]],"
            "device float *v [[buffer(0)]],uint i [[thread_position_in_grid]]){"
            "v[i]=t.read(uint2(i%8,(i/8)%8),i/64).r;}",samples);
        [c setTexture:ms atIndex:0];
        dispatch(c,64*n);
    }
    Buf b=readback(t);
    finish();
    for(int y=0;y<8;y++) for(int x=0;x<8;x++) {
        if(mode==3) for(int s=0;s<n;s++)
            nearValue(x,y,s,((float *)samples.contents)[64*s+8*y+x],.25*(s+1),.004);
        for(int c=0;c<4;c++) {
            double v=mode==1?.5:mode==2?(x>=4):mode==3?(c==0?(n+1)/8.0:c==3):1;
            nearValue(x,y,c,(pixel(b,x,y)>>(8*c))&255,255*v,1.01);
        }
    }
}
static void depthResolve(int n) {
    MTLPixelFormat f=MTLPixelFormatDepth32Float;
    Tex z=multi(f,n,NO), resolved=target(f,8,8);
    MTLRenderPassDescriptor *p=pass(multi(RGBA,n,NO));
    p.colorAttachments[0].storeAction=MTLStoreActionDontCare;
    p.depthAttachment.texture=z;
    p.depthAttachment.resolveTexture=resolved;
    p.depthAttachment.loadAction=MTLLoadActionClear;
    p.depthAttachment.clearDepth=1;
    p.depthAttachment.storeAction=MTLStoreActionMultisampleResolve;
    p.depthAttachment.depthResolveFilter=MTLMultisampleDepthResolveFilterSample0;
    MTLRenderPipelineDescriptor *pd=pipeline(@SCREEN
        "struct Out { float4 c [[color(0)]]; float z [[depth(any)]]; };"
        "fragment Out fs(uint i [[sample_id]]){return Out{float4(1),i==0?.25f:.75f};}",RGBA);
    pd.depthAttachmentPixelFormat=f;
    pd.rasterSampleCount=n;
    MTLDepthStencilDescriptor *ds=[MTLDepthStencilDescriptor new];
    ds.depthWriteEnabled=YES;
    ds.depthCompareFunction=MTLCompareFunctionAlways;
    id<MTLDepthStencilState> state=[gpu newDepthStencilStateWithDescriptor:ds];
    REQUIRE(state,@"missing depth state");
    Render e=beginRender(p,renderPSO(pd));
    [e setDepthStencilState:state];
    draw(e);
    [e endEncoding];
    Buf b=readback(resolved);
    finish();
    for(int y=0;y<8;y++) for(int x=0;x<8;x++) nearValue(x,y,0,((float *)b.contents)[64*y+x],.25,0);
}
static void cases(void) {
    NSArray *modes=@[@"resolve",@"mask",@"alpha-coverage",@"per-sample"];
    for(int n=2;n<=4;n+=2) {
        for(int i=0;i<4;i++) test(F(@"%dx-%@",n,modes[i]),^{color(n,i);});
        test(F(@"%dx-depth",n),^{depthResolve(n);});
    }
}

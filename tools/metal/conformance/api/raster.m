#import "common.h"

static Render plain(Tex t) { return beginRender(pass(t),renderPSO(pipeline(@SCREEN WHITE,RGBA))); }
static void setDS(Render e,MTLDepthStencilDescriptor *d) {
    id<MTLDepthStencilState> state=[gpu newDepthStencilStateWithDescriptor:d];
    REQUIRE(state,@"no depth/stencil state");
    [e setDepthStencilState:state];
}
#define COLOR "fragment float4 fs(constant float &v [[buffer(0)]]){return float4(v);}"
static void paint(Render e,float v) {
    [e setFragmentBytes:&v length:sizeof v atIndex:0];
    draw(e);
}
static void depth(MTLPixelFormat fmt,int cmp,BOOL bias) {
    if(fmt==MTLPixelFormatDepth24Unorm_Stencil8 && !gpu.depth24Stencil8PixelFormatSupported)
        SKIP(@"D24S8 unsupported");
    Tex t=target(RGBA,16,8);
    MTLRenderPassDescriptor *p=pass(t);
    p.depthAttachment.texture=target(fmt,16,8);
    p.depthAttachment.loadAction=MTLLoadActionClear;
    p.depthAttachment.clearDepth=bias?.5:.75;
    p.depthAttachment.storeAction=MTLStoreActionDontCare;
    NSString *vs=bias?@"vertex float4 vs(uint i [[vertex_id]]){"
        "return float4(i==1?3.f:-1.f,i==2?3.f:-1.f,i==1?.75f:.25f,1.f);}" : @SCREEN;
    MTLRenderPipelineDescriptor *pd=pipeline([vs stringByAppendingString:@COLOR],RGBA);
    pd.depthAttachmentPixelFormat=fmt;
    if(fmt==MTLPixelFormatDepth24Unorm_Stencil8 || fmt==MTLPixelFormatDepth32Float_Stencil8) {
        p.stencilAttachment.texture=p.depthAttachment.texture;
        p.stencilAttachment.loadAction=MTLLoadActionClear;
        p.stencilAttachment.storeAction=MTLStoreActionDontCare;
        pd.stencilAttachmentPixelFormat=fmt;
    }
    Render e=beginRender(p,renderPSO(pd));
    MTLDepthStencilDescriptor *ds=[MTLDepthStencilDescriptor new];
    ds.depthCompareFunction=cmp;
    ds.depthWriteEnabled=YES;
    setDS(e,ds);
    if(bias) [e setDepthBias:0 slopeScale:8 clamp:0];
    paint(e,1);
    if(!bias && fmt==MTLPixelFormatDepth32Float && cmp==MTLCompareFunctionLess) paint(e,0); // Equal after the first write.
    [e endEncoding];
    BOOL passLess[]={NO,YES,NO,YES,NO,YES,NO,YES};
    BOOL ok=passLess[cmp];
    checkImage(t,^uint32_t(int x,int y){
        (void)y;
        // z = .25 + (x+.5)/64, slope bias = 8/64
        return (bias?x<8:ok)?UINT32_MAX:0;
    });
}
static void stencil(int op,BOOL fail) {
    unsigned initial[]={51,51,51,255,0,51,255,0};
    unsigned expected[]={51,0,91,255,0,204,0,255};
    Tex t=target(RGBA,8,8);
    MTLRenderPassDescriptor *p=pass(t);
    p.stencilAttachment.texture=target(MTLPixelFormatStencil8,8,8);
    p.stencilAttachment.loadAction=MTLLoadActionClear;
    p.stencilAttachment.clearStencil=initial[op];
    p.stencilAttachment.storeAction=MTLStoreActionDontCare;
    MTLRenderPipelineDescriptor *pd=pipeline(@SCREEN COLOR,RGBA);
    pd.stencilAttachmentPixelFormat=MTLPixelFormatStencil8;
    Render e=beginRender(p,renderPSO(pd));
    MTLDepthStencilDescriptor *ds=[MTLDepthStencilDescriptor new];
    MTLStencilDescriptor *st=[MTLStencilDescriptor new];
    st.stencilCompareFunction=fail?MTLCompareFunctionNever:MTLCompareFunctionAlways;
    if(fail) st.stencilFailureOperation=op;
    else st.depthStencilPassOperation=op;
    ds.frontFaceStencil=ds.backFaceStencil=st;
    setDS(e,ds);
    [e setStencilReferenceValue:91];
    paint(e,0);
    st.stencilCompareFunction=MTLCompareFunctionEqual;
    st.writeMask=0;
    ds.frontFaceStencil=ds.backFaceStencil=st;
    setDS(e,ds);
    [e setStencilReferenceValue:expected[op]];
    paint(e,1);
    [e endEncoding];
    solid(t,UINT32_MAX);
}
static void cases(void) {
    for(int i=0;i<2;i++) test(i?@"viewport":@"scissor",^{
        Tex t=target(RGBA,16,12);
        Render e=plain(t);
        if(i) [e setViewport:(MTLViewport){3,2,7,6,0,1}];
        else [e setScissorRect:(MTLScissorRect){3,2,7,6}];
        draw(e);
        [e endEncoding];
        checkImage(t,^uint32_t(int x,int y){return x>=3 && x<10 && y>=2 && y<8?UINT32_MAX:0;});
    });
    test(@"depth-range",^{
        Tex t=target(RGBA,8,8);
        Render e=beginRender(pass(t),renderPSO(pipeline(@SCREEN
            "fragment float4 fs(float4 p [[position]]){return float4(p.z==.375f?1.f:0.f);}",RGBA)));
        [e setViewport:(MTLViewport){0,0,8,8,.125,.625}];
        draw(e);
        [e endEncoding];
        solid(t,UINT32_MAX);
    });
    for(int i=0;i<2;i++) test(i?@"clamp":@"clip",^{
        Tex t=target(RGBA,8,8);
        NSString *src=[@SCREEN WHITE stringByReplacingOccurrencesOfString:@"0.5f" withString:@"-0.5f"];
        Render e=beginRender(pass(t),renderPSO(pipeline(src,RGBA)));
        [e setDepthClipMode:i?MTLDepthClipModeClamp:MTLDepthClipModeClip];
        draw(e);
        [e endEncoding];
        solid(t,i?UINT32_MAX:0);
    });
    test(@"winding-cull",^{
        Tex t=target(RGBA,16,4);
        Render e=plain(t);
        for(int i=0;i<4;i++) {
            [e setFrontFacingWinding:i&1?MTLWindingClockwise:MTLWindingCounterClockwise];
            [e setCullMode:i&2?MTLCullModeFront:MTLCullModeBack];
            [e setScissorRect:(MTLScissorRect){i*4,0,4,4}];
            draw(e);
        }
        [e endEncoding];
        checkImage(t,^uint32_t(int x,int y){(void)y; return x<4 || x>=12?UINT32_MAX:0;});
    });
    test(@"wireframe",^{
        Tex t=target(RGBA,16,16);
        Render e=beginRender(pass(t),renderPSO(pipeline(
            @"vertex float4 vs(uint i [[vertex_id]]){return float4(i==1?.6875f:-.6875f,"
             "i==2?.6875f:-.6875f,0,1);}" WHITE,RGBA)));
        [e setTriangleFillMode:MTLTriangleFillModeLines];
        draw(e);
        [e endEncoding];
        Buf b=readback(t);
        finish();
        for(int x=4;x<=11;x++) equal(x,13,pixel(b,x,13),UINT32_MAX);
        equal(5,10,pixel(b,5,10),0);
    });
    NSArray *cmp=@[@"never",@"less",@"equal",@"le",@"greater",@"ne",@"ge",@"always"];
    for(int i=0;i<8;i++) test(F(@"d32-%@",cmp[i]),^{depth(MTLPixelFormatDepth32Float,i,NO);});
    test(@"d16",^{depth(MTLPixelFormatDepth16Unorm,1,NO);});
    test(@"d24s8",^{depth(MTLPixelFormatDepth24Unorm_Stencil8,1,NO);});
    test(@"d32s8",^{depth(MTLPixelFormatDepth32Float_Stencil8,1,NO);});
    test(@"slope-bias",^{depth(MTLPixelFormatDepth32Float,1,YES);});
    NSArray *ops=@[@"keep",@"zero",@"replace",@"inc-clamp",@"dec-clamp",@"invert",@"inc-wrap",@"dec-wrap"];
    for(int i=0;i<8;i++) test(F(@"stencil-%@",ops[i]),^{stencil(i,NO);});
    test(@"stencil-fail",^{stencil(2,YES);});
}

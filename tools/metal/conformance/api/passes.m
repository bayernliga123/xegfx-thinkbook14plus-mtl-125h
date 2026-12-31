#import "common.h"

static void clear(Tex t,MTLStoreAction store) {
    MTLRenderPassDescriptor *p=pass(t);
    p.colorAttachments[0].clearColor=MTLClearColorMake(1,0,0,1);
    p.colorAttachments[0].storeAction=store;
    Render e=[cb renderCommandEncoderWithDescriptor:p];
    REQUIRE(e,@"clear encoder unavailable");
    if(store==MTLStoreActionUnknown) [e setColorStoreAction:MTLStoreActionStore atIndex:0];
    [e endEncoding];
}
static void cases(void) {
    test(@"clear-store",^{
        Tex t=target(RGBA,13,7);
        clear(t,MTLStoreActionStore);
        solid(t,0xff0000ff);
    });
    test(@"deferred-store",^{
        Tex t=target(RGBA,9,3);
        clear(t,MTLStoreActionUnknown);
        solid(t,0xff0000ff);
    });
    for(int load=0;load<=1;load++) test(load?@"resume":@"discard-overwrite",^{
        Tex t=target(RGBA,16,8);
        clear(t,load?MTLStoreActionStore:MTLStoreActionDontCare);
        MTLRenderPassDescriptor *p=pass(t);
        p.colorAttachments[0].loadAction=load?MTLLoadActionLoad:MTLLoadActionDontCare;
        Render e=beginRender(p,renderPSO(pipeline(@SCREEN WHITE,RGBA)));
        if(load) [e setScissorRect:(MTLScissorRect){4,0,8,8}];
        draw(e);
        [e endEncoding];
        checkImage(t,^uint32_t(int x,int y){
            (void)y;
            return load && (x<4 || x>=12)?0xff0000ff:UINT32_MAX;
        });
    });
    test(@"parallel",^{
        Tex t=target(RGBA,16,8);
        RP ps=renderPSO(pipeline(@SCREEN WHITE,RGBA));
        id<MTLParallelRenderCommandEncoder> p=[cb parallelRenderCommandEncoderWithDescriptor:pass(t)];
        Render a=[p renderCommandEncoder], b=[p renderCommandEncoder];
        REQUIRE(a && b,@"parallel encoder unavailable");
        for(Render e in @[b,a]) {
            [e setRenderPipelineState:ps];
            [e setScissorRect:(MTLScissorRect){e==a?0:9,0,7,8}];
            draw(e);
            [e endEncoding];
        }
        [p endEncoding];
        checkImage(t,^uint32_t(int x,int y){(void)y; return x==7 || x==8?0:UINT32_MAX;});
    });
    test(@"memoryless",^{
        if(![gpu supportsFamily:MTLGPUFamilyApple1] || ![gpu supportsTextureSampleCount:4])
            SKIP(@"requires Apple GPU memoryless storage and 4x MSAA");
        MTLTextureDescriptor *d=desc(RGBA,8,8,MTLTextureUsageRenderTarget);
        d.textureType=MTLTextureType2DMultisample;
        d.sampleCount=4;
        d.storageMode=MTLStorageModeMemoryless;
        Tex t=target(RGBA,8,8);
        MTLRenderPassDescriptor *p=pass(makeTexture(d));
        p.colorAttachments[0].resolveTexture=t;
        p.colorAttachments[0].storeAction=MTLStoreActionMultisampleResolve;
        MTLRenderPipelineDescriptor *pd=pipeline(@SCREEN WHITE,RGBA);
        pd.rasterSampleCount=4;
        Render e=beginRender(p,renderPSO(pd));
        draw(e);
        [e endEncoding];
        solid(t,UINT32_MAX);
    });
}

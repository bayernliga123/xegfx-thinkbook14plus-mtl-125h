#import "common.h"

static MTLVertexDescriptor *layout(MTLVertexFormat fmt,int stride,int offset,
                                   MTLVertexStepFunction step,int rate) {
    MTLVertexDescriptor *v=[MTLVertexDescriptor vertexDescriptor];
    v.attributes[0].format=fmt;
    v.attributes[0].bufferIndex=0;
    v.attributes[0].offset=offset;
    v.layouts[0].stride=stride;
    v.layouts[0].stepFunction=step;
    v.layouts[0].stepRate=rate;
    return v;
}
static void fetch(int fmt,int n,NSString *type,const void *raw,F4 want) {
    NSString *src=F(@"struct In { %@%@ a [[attribute(0)]]; };"
        "struct Out { float4 p [[position]]; float4 v [[flat]]; };"
        "vertex Out vs(In a [[stage_in]],uint i [[vertex_id]]){"
        "return Out{float4(i==1?3.f:-1.f,i==2?3.f:-1.f,0,1),float4(float%@(a.a)%@)};}"
        "fragment float4 fs(Out p [[stage_in]]){return p.v;}",
        type,n==1?@"":@(n),n==1?@"":@(n),(@[@"",@",0,0,1",@",0,1",@",1",@""])[n]);
    Tex t=target(MTLPixelFormatRGBA32Float,2,2);
    MTLRenderPipelineDescriptor *pd=pipeline(src,t.pixelFormat);
    pd.vertexDescriptor=layout(fmt,24,4,MTLVertexStepFunctionPerVertex,1);
    Buf b=buffer(72);
    for(int i=0;i<3;i++) memcpy((char *)b.contents+24*i+4,raw,16);
    Render e=beginRender(pass(t),renderPSO(pd));
    [e setVertexBuffer:b offset:0 atIndex:0];
    draw(e);
    [e endEncoding];
    Buf r=readback(t);
    finish();
    for(int y=0;y<2;y++) for(int x=0;x<2;x++) for(int c=0;c<4;c++)
        nearValue(x,y,c,((F4 *)r.contents)[y*16+x][c],want[c],.00002);
}
static void strip(BOOL wide) {
    simd_float2 v[]={{0,0},{-1,1},{-1,-1},{-.5,1},{-.5,-1},{.5,1},{.5,-1},{1,1},{1,-1}};
    uint16_t a[]={0,0,0,1,2,3,65535,4,5,6,7};
    uint32_t b[]={0,0,1,2,3,UINT32_MAX,4,5,6,7};
    Tex t=target(RGBA,16,4);
    Render e=beginRender(pass(t),renderPSO(pipeline(
        @"vertex float4 vs(device const float2 *v [[buffer(0)]],uint i [[vertex_id]])"
         "{return float4(v[i],0,1);}" WHITE,RGBA)));
    [e setVertexBuffer:bytes(v,sizeof v) offset:0 atIndex:0];
    [e drawIndexedPrimitives:MTLPrimitiveTypeTriangleStrip indexCount:9
        indexType:wide?MTLIndexTypeUInt32:MTLIndexTypeUInt16
        indexBuffer:wide?bytes(b,sizeof b):bytes(a,sizeof a) indexBufferOffset:4
        instanceCount:1 baseVertex:1 baseInstance:0];
    [e endEncoding];
    checkImage(t,^uint32_t(int x,int y){(void)y; return x<4 || x>=12?UINT32_MAX:0;});
}
static void points(int base,int rate) {
    Tex t=target(RGBA,8,1);
    MTLRenderPipelineDescriptor *pd=pipeline(
        @"struct In { uint v [[attribute(0)]]; };"
         "struct Out { float4 p [[position]]; float size [[point_size]]; float r [[flat]]; };"
         "vertex Out vs(In a [[stage_in]], uint i [[instance_id]]){"
         "return Out{float4((float(i)+.5f)/4.f-1.f,0,0,1),1.f,float(a.v)/255.f};}"
         "fragment float4 fs(Out p [[stage_in]]){return float4(p.r,0,0,1);}",RGBA);
    pd.vertexDescriptor=layout(MTLVertexFormatUInt,12,4,
        rate?MTLVertexStepFunctionPerInstance:MTLVertexStepFunctionConstant,rate);
    Buf b=buffer(96);
    for(int i=0;i<8;i++) ((uint32_t *)b.contents)[3*i+1]=10+i;
    Render e=beginRender(pass(t),renderPSO(pd));
    [e setVertexBuffer:b offset:0 atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:1 instanceCount:6 baseInstance:base];
    [e endEncoding];
    checkImage(t,^uint32_t(int x,int y){
        (void)y;
        return x<base || x>=base+6?0:0xff000000u+10+(rate?x/rate:0);
    });
}
static void cases(void) {
    NSArray *families=@[@"uchar",@"char",@"unorm8",@"snorm8",@"ushort",@"short",
        @"unorm16",@"snorm16",@"half",@"float",@"int",@"uint"];
    for(int f=0;f<12;f++) for(int n=1;n<=4;n++) test(F(@"%@-%d",families[f],n),^{
        int fmt=f<9?(n==1?45+f:1+3*f+n-2):28+4*(f-9)+n-1;
        BOOL sign=f==10 || (f<8 && f%2), norm=f<8 && f%4>=2, fp=f==8 || f==9;
        uint8_t raw[16]={0};
        F4 v=components(raw,n,f<4?8:f<=8?16:32,sign,norm,fp);
        fetch(fmt,n,fp || norm?@"float":sign?@"int":@"uint",raw,v);
    });
    for(int i=0;i<2;i++) test(i?@"s1010102":@"u1010102",^{
        uint32_t raw[4]={(i?769u:255u)|(127u<<10)|(63u<<20)|(1u<<30)};
        float scale=i?511:1023;
        fetch(i?40:41,4,@"float",raw,(F4){(i?-255:255)/scale,127/scale,63/scale,i?1:1.f/3});
    });
    test(@"bgra8",^{
        uint32_t raw[4]={0xff0080ff};
        fetch(42,4,@"float",raw,(F4){0,128.f/255,1,1});
    });
    for(int i=0;i<2;i++) test(i?@"rgb9e5":@"rg11b10",^{
        if(![gpu supportsFamily:MTLGPUFamilyApple6]) SKIP(@"requires packed float vertex formats");
        uint32_t raw[4]={0};
        F4 want=packedRGB(raw,i);
        fetch(54+i,3,@"float",raw,want);
    });
    test(@"pulled-restart16",^{strip(NO);});
    test(@"pulled-restart32",^{strip(YES);});
    test(@"constant",^{points(0,0);});
    test(@"base-instance",^{points(2,1);});
    test(@"step-two",^{points(0,2);});
    test(@"line",^{
        Tex t=target(RGBA,8,5);
        Render e=beginRender(pass(t),renderPSO(pipeline(
            @"vertex float4 vs(uint i [[vertex_id]]){return float4(i?1.f:-1.f,0,0,1);}" WHITE,RGBA)));
        [e drawPrimitives:MTLPrimitiveTypeLine vertexStart:0 vertexCount:2];
        [e endEncoding];
        Buf r=readback(t);
        finish();
        for(int y=0;y<5;y++) for(int x=1;x<7;x++) equal(x,y,pixel(r,x,y),y==2?UINT32_MAX:0);
    });
    test(@"patch-steps",^{
        MTLRenderPipelineDescriptor *pd=pipeline(
            @"struct CPIn { float2 v [[attribute(0)]]; };"
             "struct PatchIn { patch_control_point<CPIn> points; float shift [[attribute(1)]]; };"
             "[[patch(triangle,3)]] vertex float4 vs(PatchIn a [[stage_in]],"
             "float3 b [[position_in_patch]]){float2 p=a.points[0].v*b.x+a.points[1].v*b.y+"
             "a.points[2].v*b.z; return float4(p.x+a.shift,p.y,0,1);}" WHITE,RGBA);
        MTLVertexDescriptor *v=layout(MTLVertexFormatFloat2,8,0,MTLVertexStepFunctionPerPatchControlPoint,1);
        v.attributes[1].format=MTLVertexFormatFloat;
        v.attributes[1].bufferIndex=1;
        v.layouts[1].stride=4;
        v.layouts[1].stepFunction=MTLVertexStepFunctionPerPatch;
        pd.vertexDescriptor=v;
        pd.tessellationPartitionMode=MTLTessellationPartitionModeInteger;
        pd.maxTessellationFactor=4;
        pd.tessellationFactorStepFunction=MTLTessellationFactorStepFunctionConstant;
        Tex t=target(RGBA,8,8);
        Render e=beginRender(pass(t),renderPSO(pd));
        float pts[]={-1,-1,0,-1,-1,1, 0,1,0,-1,-1,1}, shifts[]={0,1};
        _Float16 factors[]={1,1,1,1};
        [e setVertexBuffer:bytes(pts,sizeof pts) offset:0 atIndex:0];
        [e setVertexBuffer:bytes(shifts,sizeof shifts) offset:0 atIndex:1];
        [e setTessellationFactorBuffer:bytes(factors,sizeof factors) offset:0 instanceStride:0];
        [e drawPatches:3 patchStart:0 patchCount:2 patchIndexBuffer:nil patchIndexBufferOffset:0
            instanceCount:1 baseInstance:0];
        [e endEncoding];
        checkImage(t,^uint32_t(int x,int y){return x<4? (2*x<y?UINT32_MAX:0):
            (2*(x-4)>=y?UINT32_MAX:0);});
    });
}

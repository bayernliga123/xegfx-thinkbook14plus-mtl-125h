#import "common.h"

static const F4 s={.25,.125,.375,.5}, d={.5,.25,.125,.75};
static const F4 k={.125,.25,.5,.375}, second={.75,.625,.5,.25};
static double factor(int f,int c,F4 dst) {
    double values[]={0,1,s[c],1-s[c],s.w,1-s.w,dst[c],1-dst[c],dst.w,1-dst.w,
        c==3?1:fmin(s.w,1-dst.w),k[c],1-k[c],k.w,1-k.w,
        second[c],1-second[c],second.w,1-second.w};
    return values[f];
}
static double encode(double x) {
    return x<=.0031308?12.92*x:1.055*pow(x,1./2.4)-.055;
}
static void blend(MTLPixelFormat fmt,int sf,int df,int op,int mask,BOOL mrt) {
    BOOL srgb=fmt==MTLPixelFormatBGRA8Unorm_sRGB || fmt==MTLPixelFormatRGBA8Unorm_sRGB;
    BOOL bgra=fmt==MTLPixelFormatBGRA8Unorm || fmt==MTLPixelFormatBGRA8Unorm_sRGB;
    BOOL fp=fmt==MTLPixelFormatRGBA16Float, ten=fmt==MTLPixelFormatRGB10A2Unorm;
    F4 dst=srgb?(F4){1,0,1,1}:d;
    if(ten) dst.w=1;
    NSString *frag=@"fragment float4 fs(constant float4 &a [[buffer(0)]]){return a;}";
    if(mrt || (sf>=15 && sf<=18) || (df>=15 && df<=18))
        frag=F(@"struct Out { float4 a [[color(0)]]; float4 b [[%@]]; };"
                "fragment Out fs(constant float4 *v [[buffer(0)]]){return Out{v[0],v[1]};}",
                mrt?@"color(1)":@"color(0), index(1)");
    MTLRenderPipelineDescriptor *pd=pipeline([@SCREEN stringByAppendingString:frag],fmt);
    MTLRenderPipelineColorAttachmentDescriptor *a=pd.colorAttachments[0];
    a.blendingEnabled=YES;
    a.sourceRGBBlendFactor=a.sourceAlphaBlendFactor=sf;
    a.destinationRGBBlendFactor=a.destinationAlphaBlendFactor=df;
    a.rgbBlendOperation=a.alphaBlendOperation=op;
    a.writeMask=mask;
    Tex t=target(fmt,4,4);
    MTLRenderPassDescriptor *p=pass(t);
    p.colorAttachments[0].clearColor=MTLClearColorMake(dst.x,dst.y,dst.z,dst.w);
    if(mrt) {
        pd.colorAttachments[1].pixelFormat=RGBA;
        pd.colorAttachments[1].writeMask=MTLColorWriteMaskGreen|MTLColorWriteMaskAlpha;
        p.colorAttachments[1].texture=target(RGBA,4,4);
        p.colorAttachments[1].loadAction=MTLLoadActionClear;
        p.colorAttachments[1].clearColor=MTLClearColorMake(0,0,0,0);
        p.colorAttachments[1].storeAction=MTLStoreActionStore;
    }
    Render e=beginRender(p,renderPSO(pd));
    F4 colors[]={s,second};
    [e setFragmentBytes:colors length:sizeof colors atIndex:0];
    [e setBlendColorRed:k.x green:k.y blue:k.z alpha:k.w];
    draw(e);
    [e endEncoding];
    Buf b=readback(t), b2=mrt?readback(p.colorAttachments[1].texture):nil;
    finish();
    int n=fmt==MTLPixelFormatR8Unorm?1:fmt==MTLPixelFormatRG8Unorm?2:4;
    for(int y=0;y<4;y++) for(int x=0;x<4;x++) for(int c=0;c<n;c++) {
        double u=s[c]*factor(sf==19?1:sf,c,dst),v=dst[c]*factor(df==19?0:df,c,dst);
        double ops[]={u+v,u-v,v-u,fmin(s[c],dst[c]),fmax(s[c],dst[c]),u+v};
        double want=(mask==16 || (mask&(8>>c)))?ops[op]:dst[c];
        if(srgb && c<3) want=encode(want);
        uint8_t *row=(uint8_t *)b.contents+256*y;
        if(fp) nearValue(x,y,c,((_Float16 *)row)[4*x+c],want,.001);
        else {
            int scale=ten?(c==3?3:1023):255;
            int got=ten?(pixel(b,x,y)>>(10*c))&scale:row[n*x+(bgra && c<3?2-c:c)];
            nearValue(x,y,c,got,scale*fmin(1,fmax(0,want)),scale==3?.51:2);
        }
        if(mrt) nearValue(x,y,c,(pixel(b2,x,y)>>(8*c))&255,c%2?255*second[c]:0,1);
    }
}
static void cases(void) {
    NSArray *factors=@[@"zero",@"one",@"src",@"inv-src",@"sa",@"inv-sa",@"dst",@"inv-dst",
        @"da",@"inv-da",@"saturate",@"constant",@"inv-constant",@"ca",@"inv-ca",
        @"src1",@"inv-src1",@"sa1",@"inv-sa1"];
    for(int i=0;i<19;i++) {
        test(F(@"src-%@",factors[i]),^{blend(RGBA,i,0,0,15,NO);});
        if(i!=10) test(F(@"dst-%@",factors[i]),^{blend(RGBA,0,i,0,15,NO);});
    }
    NSArray *ops=@[@"add",@"subtract",@"reverse",@"min",@"max"];
    for(int i=0;i<5;i++) test(ops[i],^{blend(MTLPixelFormatRGBA16Float,1,1,i,15,NO);});
    for(int i=0;i<15;i++) test(F(@"mask-%x",i),^{blend(RGBA,1,0,0,i,NO);});
    test(@"mrt",^{blend(RGBA,1,5,0,15,YES);});
    test(@"unspecialized",^{
        if(![gpu supportsFamily:MTLGPUFamilyMetal4]) SKIP(@"Metal 4 unavailable");
        blend(RGBA,19,19,5,16,NO);
    });
    MTLPixelFormat fmts[]={MTLPixelFormatBGRA8Unorm,MTLPixelFormatRGBA16Float,
        MTLPixelFormatRGB10A2Unorm,MTLPixelFormatR8Unorm,MTLPixelFormatRG8Unorm,
        MTLPixelFormatRGBA8Unorm_sRGB,MTLPixelFormatBGRA8Unorm_sRGB};
    int j=0;
    for(NSString *name in @[@"bgra",@"half",@"rgb10a2",@"r",@"rg",@"srgb",@"bgra-srgb"]) {
        MTLPixelFormat fmt=fmts[j++];
        test(F(@"text-%@",name),^{blend(fmt,1,5,0,15,NO);});
    }
}

#import "common.h"

static id<MTLSamplerState> samplerState(MTLSamplerDescriptor *d) {
    id<MTLSamplerState> s=[gpu newSamplerStateWithDescriptor:d];
    REQUIRE(s,@"sampler unavailable");
    return s;
}
static void probe(Tex t,NSString *type,NSString *expr,MTLSamplerDescriptor *sam,F4 want,float tol) {
    NSString *src=F(@"kernel void k(device float4 *out [[buffer(0)]], %@ t [[texture(0)]]%@)"
        "{out[0]=float4(%@);}",type,sam?@",sampler s [[sampler(0)]]":@"",expr);
    Buf r=buffer(16);
    memset(r.contents,0xff,16);
    Compute e=kernel(src,r);
    [e setTexture:t atIndex:0];
    if(sam) [e setSamplerState:samplerState(sam) atIndex:0];
    dispatch(e,1);
    finish();
    for(int c=0;c<4;c++) nearValue(0,0,c,((float *)r.contents)[c],want[c],tol);
}
static void formatTest(MTLPixelFormat fmt,const void *data,int size,NSString *type,F4 want,float tol) {
    Tex t=makeTexture(desc(fmt,1,1,MTLTextureUsageShaderRead));
    upload(t,0,0,data,size,1);
    probe(t,F(@"texture2d<%@,access::read>",type),@"t.read(uint2(0))",nil,want,tol);
}
static void formats(void) {
    NSArray *prefix=@[@"R",@"RG",@"RGBA"];
    NSArray *suffix=@[@"Unorm",@"Snorm",@"Uint",@"Sint",@"Float"];
    int bases[3][3]={{10,30,70},{20,60,110},{50,100,120}};
    int offsets[]={0,2,3,4,5};
    for(int i=0;i<3;i++) for(int j=0;j<3;j++) for(int f=0;f<5;f++) {
        if((i==2 && f<2) || (i==0 && f==4)) continue;
        int bits=8<<i,n=1<<j,fmt=bases[i][j]+offsets[f];
        test(F(@"%@%d%@",prefix[j],bits,suffix[f]),^{
            uint8_t data[16]={0};
            F4 want=components(data,n,bits,f==1 || f==3,f<=1,f==4);
            formatTest(fmt,data,n*bits/8,f==2?@"uint":f==3?@"int":@"float",want,.00002);
        });
    }
    test(@"A8",^{
        uint8_t a=63;
        formatTest(MTLPixelFormatA8Unorm,&a,1,@"float",(F4){0,0,0,63.f/255},.00002);
    });
    for(int i=0;i<3;i++) test((@[@"BGRA8",@"BGRA8-srgb",@"RGBA8-srgb"])[i],^{
        uint32_t a=0xff0080ff;
        float g=128.f/255;
        if(i) g=powf((g+.055f)/1.055f,2.4f);
        formatTest(i==2?71:80+i,&a,4,@"float",(F4){i==2,g,i!=2,1},.002);
    });
    for(int i=0;i<2;i++) test(i?@"RGB9E5":@"RG11B10",^{
        uint32_t a;
        F4 v=packedRGB(&a,i);
        formatTest(92+i,&a,4,@"float",v,.00002);
    });
    for(int i=0;i<3;i++) test((@[@"RGB10A2",@"RGB10A2Uint",@"BGR10A2"])[i],^{
        uint32_t a=7|(567<<10)|(1000<<20)|(2u<<30);
        F4 v={7,567,1000,2};
        if(i!=1) v/=(F4){1023,1023,1023,3};
        formatTest(i==2?94:90+i,&a,4,i==1?@"uint":@"float",i==2?v.zyxw:v,.00002);
    });
}
static void compressed(int i) {
    if(!gpu.supportsBCTextureCompression) SKIP(@"no BC texture support");
    MTLPixelFormat formats[]={130,132,134,140,142,151,152,141,143,150};
    Tex t=makeTexture(desc(formats[i],4,4,MTLTextureUsageShaderRead));
    Buf b=buffer(256);
    uint8_t *p=b.contents;
    memset(p,0,256);
    F4 v={1,0,0,1};
    switch(i) {
        case 0: p[1]=0xf8; break; // 565 red endpoint and index zero
        case 1: memset(p,255,8); p[9]=0xf8; break;
        case 2: p[0]=255; p[9]=0xf8; break;
        case 3: p[0]=255; break;
        case 4: p[0]=p[8]=255; v.y=1; break;
        case 5: case 9: v.x=0; break; // BC6H mode 00, zero endpoints
        case 6:
            // BC7 mode 6, R and A endpoints 127, both P bits zero.
            p[0]=0xc0; p[1]=255; p[2]=31; p[6]=0xfe; p[7]=127;
            v.x=v.w=254.f/255;
            break;
        case 7: p[0]=129; v.x=-1; break;
        case 8: p[0]=127; p[8]=129; v.y=-1; break;
    }
    Blit e=[cb blitCommandEncoder];
    [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:256 sourceBytesPerImage:256
        sourceSize:MTLSizeMake(4,4,1) toTexture:t destinationSlice:0 destinationLevel:0
        destinationOrigin:MTLOriginMake(0,0,0)];
    [e endEncoding];
    probe(t,@"texture2d<float>",@"t.sample(s,float2(.375f),level(0.f))",[MTLSamplerDescriptor new],v,.002);
}
static void shape(MTLTextureType kind,NSString *type) {
    BOOL cube=kind==MTLTextureTypeCube || kind==MTLTextureTypeCubeArray;
    BOOL array=kind==MTLTextureType1DArray || kind==MTLTextureType2DArray || kind==MTLTextureTypeCubeArray;
    BOOL line=kind==MTLTextureType1D || kind==MTLTextureType1DArray;
    BOOL volume=kind==MTLTextureType3D;
    MTLTextureDescriptor *d=desc(RGBA,4,line?1:4,MTLTextureUsageShaderRead);
    d.textureType=kind;
    d.arrayLength=array?2:1;
    d.depth=volume?2:1;
    Tex t=makeTexture(d);
    int count=(cube?6:1)*(int)d.arrayLength*(int)d.depth;
    Buf b=buffer(1024*count);
    Blit e=[cb blitCommandEncoder];
    for(int z=0;z<count;z++) {
        for(int y=0;y<4;y++) for(int x=0;x<4;x++)
            ((uint32_t *)b.contents)[256*z+64*y+x]=0xff000000u+16*z+(cube?0:4*y+x);
        [e copyFromBuffer:b sourceOffset:z*1024 sourceBytesPerRow:256 sourceBytesPerImage:1024
            sourceSize:MTLSizeMake(4,d.height,1) toTexture:t destinationSlice:volume?0:z
            destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,volume?z:0)];
    }
    [e endEncoding];
    NSString *pos=line?@"2u":volume?@"uint3(2,1,1)":@"uint2(2,1)";
    NSString *expr=cube?F(@"t.sample(s,float3(0,0,-1)%@,level(0.f))",array?@",1u":@""):
        F(@"t.read(%@%@)",pos,array?@",1u":@"");
    NSString *tex=F(@"texture%@<float%@>",type,cube?@"":@",access::read");
    int r=16*(count-1)+(cube?0:line?2:6);
    probe(t,tex,expr,cube?[MTLSamplerDescriptor new]:nil,(F4){r/255.f,0,0,1},.00002);
}
static void view(int i) {
    MTLTextureDescriptor *d=desc(RGBA,4,4,MTLTextureUsageShaderRead|MTLTextureUsagePixelFormatView);
    d.textureType=MTLTextureType2DArray;
    d.arrayLength=2;
    d.mipmapLevelCount=2;
    Tex t=makeTexture(d);
    for(int s=0;s<2;s++) for(int l=0;l<2;l++) {
        uint32_t a[16];
        for(int j=0;j<16;j++) a[j]=0xff008000+16*s+32*l+j;
        upload(t,s,l,a,16>>l,4>>l);
    }
    MTLTextureSwizzleChannels sw=MTLTextureSwizzleChannelsDefault;
    if(i==2) sw=MTLTextureSwizzleChannelsMake(MTLTextureSwizzleGreen,MTLTextureSwizzleOne,
                                               MTLTextureSwizzleRed,MTLTextureSwizzleZero);
    Tex v=[t newTextureViewWithPixelFormat:i==1?MTLPixelFormatRGBA8Uint:RGBA
        textureType:MTLTextureType2D levels:NSMakeRange(1,1) slices:NSMakeRange(1,1) swizzle:sw];
    REQUIRE(v,@"missing view");
    equal(0,0,v.width,2);
    F4 want={51,128,0,255};
    if(i==2) want=(F4){128,255,51,0};
    probe(v,i==1?@"texture2d<uint,access::read>":@"texture2d<float,access::read>",
        @"t.read(uint2(1))",nil,i==1?want:want/255.f,.00002);
}

static void filter(int mode) {
    Tex t=makeTexture(desc(RGBA,4,2,MTLTextureUsageShaderRead));
    uint32_t data[8];
    for(int i=0;i<8;i++) data[i]=0xff000000+20*(i+1);
    upload(t,0,0,data,16,2);
    MTLSamplerDescriptor *d=[MTLSamplerDescriptor new];
    NSString *expr=@"t.sample(s,float2(-.375f,.25f),level(0.f))";
    F4 want={0,0,0,1};
    if(mode<6) {
        d.sAddressMode=mode;
        if(mode==5) d.borderColor=MTLSamplerBorderColorOpaqueWhite;
        int r[]={20,40,60,40,0,255};
        want.x=r[mode]/255.f;
        if(mode==4) want.w=0;
        if(mode==5) want.y=want.z=1;
    } else if(mode==6) {
        d.minFilter=d.magFilter=MTLSamplerMinMagFilterLinear;
        expr=@"t.sample(s,float2(.5f),level(0.f))";
        want.x=90.f/255;
    } else {
        expr=@"t.gather(s,float2(.5f))";
        want=(F4){120,140,60,40}/255.f;
    }
    probe(t,@"texture2d<float>",expr,d,want,.005);
}
static void lod(int mode) {
    MTLTextureDescriptor *d=desc(RGBA,8,8,MTLTextureUsageShaderRead);
    d.mipmapLevelCount=4;
    Tex t=makeTexture(d);
    for(int l=0;l<4;l++) {
        uint32_t data[64];
        for(int j=0;j<64;j++) data[j]=0xff000000+64*l;
        upload(t,0,l,data,32>>l,8>>l);
    }
    MTLSamplerDescriptor *s=[MTLSamplerDescriptor new];
    s.mipFilter=MTLSamplerMipFilterNearest;
    if(mode==3) {
        s.mipFilter=MTLSamplerMipFilterLinear;
        probe(t,@"texture2d<float>",@"t.sample(s,float2(.5f),level(1.5f))",s,(F4){96.f/255,0,0,1},.005);
        return;
    }
    if(mode==0) s.lodMinClamp=2;
    if(mode==1) s.lodMaxClamp=1;
    NSString *src=F(@SCREEN "fragment float4 fs(float4 p [[position]], texture2d<float> t [[texture(0)]],"
        "sampler s [[sampler(0)]]){return t.sample(s,p.xy*%@%@);}",
        mode==1?@".5f":@".125f",mode==2?@",bias(2.f)":@"");
    Tex r=target(RGBA,8,8);
    Render e=beginRender(pass(r),renderPSO(pipeline(src,RGBA)));
    [e setFragmentTexture:t atIndex:0];
    [e setFragmentSamplerState:samplerState(s) atIndex:0];
    draw(e);
    [e endEncoding];
    solid(r,mode==1?0xff000040:0xff000080);
}
static void cases(void) {
    formats();
    NSArray *bc=@[@"bc1",@"bc2",@"bc3",@"bc4",@"bc5",@"bc6h",@"bc7",@"bc4s",@"bc5s",@"bc6hs"];
    for(int i=0;i<10;i++) test(bc[i],^{compressed(i);});
    NSArray *types=@[@"1d",@"1d_array",@"2d",@"2d_array",@"",@"cube",@"cube_array",@"3d"];
    for(int i=0;i<8;i++) if(i!=4) test(types[i],^{shape(i,types[i]);});
    NSArray *views=@[@"mip-slice",@"reinterpret",@"swizzle"];
    for(int i=0;i<3;i++) test(views[i],^{view(i);});
    NSArray *filters=@[@"edge",@"mirror-clamp",@"repeat",@"mirror-repeat",@"zero",@"border",@"linear",@"gather"];
    for(int i=0;i<8;i++) test(filters[i],^{filter(i);});
    NSArray *mips=@[@"lod-min",@"lod-max",@"bias",@"trilinear"];
    for(int i=0;i<4;i++) test(mips[i],^{lod(i);});
    test(@"compare",^{
        Tex d=makeTexture(desc(MTLPixelFormatDepth32Float,4,4,MTLTextureUsageShaderRead|MTLTextureUsageRenderTarget));
        MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
        p.depthAttachment.texture=d;
        p.depthAttachment.loadAction=MTLLoadActionClear;
        p.depthAttachment.clearDepth=.5;
        p.depthAttachment.storeAction=MTLStoreActionStore;
        [[cb renderCommandEncoderWithDescriptor:p] endEncoding];
        MTLSamplerDescriptor *s=[MTLSamplerDescriptor new];
        s.compareFunction=MTLCompareFunctionLess;
        Tex r=target(RGBA,4,4);
        Render e=beginRender(pass(r),renderPSO(pipeline(@SCREEN
            "fragment float4 fs(depth2d<float> t [[texture(0)]],sampler s [[sampler(0)]]){"
            "return float4(t.sample_compare(s,float2(.5f),.25f),t.sample_compare(s,float2(.5f),.75f),0,1);}",RGBA)));
        [e setFragmentTexture:d atIndex:0];
        [e setFragmentSamplerState:samplerState(s) atIndex:0];
        draw(e);
        [e endEncoding];
        solid(r,0xff0000ff);
    });
    test(@"read-write",^{
        if(gpu.readWriteTextureSupport==MTLReadWriteTextureTierNone) SKIP(@"no read/write textures");
        Tex t=makeTexture(desc(MTLPixelFormatR32Uint,8,1,MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite));
        uint32_t a[]={4,5,6,7,8,9,10,11};
        upload(t,0,0,a,32,1);
        Compute e=kernel(@"kernel void k(texture2d<uint,access::read_write> t [[texture(0)]],"
            "uint i [[thread_position_in_grid]]){uint2 p=uint2(i,0);t.write(t.read(p)*3u,p);}",nil);
        [e setTexture:t atIndex:0];
        dispatch(e,8);
        checkImage(t,^uint32_t(int x,int y){(void)y; return (4+x)*3;});
    });
}

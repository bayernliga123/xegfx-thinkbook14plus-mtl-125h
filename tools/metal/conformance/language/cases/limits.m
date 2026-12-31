#import "common.h"

static void inlineBytes(int stage,int n) {
    uint8_t data[4096];
    uint32_t want=0;
    for(int i=0;i<n;i++) {
        data[i]=1+(37*i+11)%251;
        want+=(i+1)*data[i];
    }
    NSString *sum=F(@"uint checksum(constant uchar *v){uint r=0;"
        "for(uint i=0;i<%du;i++)r+=(i+1)*uint(v[i]);return r;}",n);
    if(stage==0) {
        Buf r=buffer(4);
        Compute e=kernel([sum stringByAppendingString:
            @"kernel void k(device uint *r [[buffer(0)]],constant uchar *v [[buffer(30)]]){r[0]=checksum(v);}"],r);
        [e setBytes:data length:n atIndex:30];
        memset(data,0,n);
        dispatch(e,1);
        finish();
        equal(0,0,*(uint32_t *)r.contents,want);
    } else {
        NSString *src=stage==1?
            @"struct V{float4 p [[position]];uint value [[flat]];};"
             "vertex V vs(uint i [[vertex_id]],constant uchar *v [[buffer(30)]]){"
             "return V{float4(i==1?3.f:-1.f,i==2?3.f:-1.f,0,1),checksum(v)};}"
             "fragment uint fs(V v [[stage_in]]){return v.value;}":
            @SCREEN "fragment uint fs(constant uchar *v [[buffer(30)]]){return checksum(v);}";
        Tex t=target(MTLPixelFormatR32Uint,2,2);
        Render e=beginRender(pass(t),renderPSO(pipeline([sum stringByAppendingString:src],t.pixelFormat)));
        if(stage==1) [e setVertexBytes:data length:n atIndex:30];
        else [e setFragmentBytes:data length:n atIndex:30];
        memset(data,0,n);
        draw(e);
        [e endEncoding];
        solid(t,want);
    }
}
static void buffers(void) {
    Buf b[31];
    NSUInteger offsets[31]={0};
    NSMutableString *src=[NSMutableString stringWithString:@"kernel void k(device uint *r [[buffer(30)]]"];
    for(int i=0;i<30;i++) {
        [src appendFormat:@",device const uint *v%d [[buffer(%d)]]",i,i];
        b[i]=buffer(512);
        offsets[i]=256*(i%2);
        ((uint32_t *)b[i].contents)[offsets[i]/4]=3001+i*17;
    }
    [src appendString:@"){"];
    for(int i=0;i<30;i++) [src appendFormat:@"r[%d]=v%d[0];",i,i];
    [src appendString:@"}"];
    b[30]=buffer(120);
    Compute e=kernel(src,nil);
    [e setBuffers:b offsets:offsets withRange:NSMakeRange(0,31)];
    dispatch(e,1);
    finish();
    for(int i=0;i<30;i++) equal(i,0,((uint32_t *)b[30].contents)[i],3001+i*17);
}
static void textures(void) {
    if(![gpu supportsFamily:MTLGPUFamilyMac2] && ![gpu supportsFamily:MTLGPUFamilyApple6])
        SKIP(@"requires 128 texture slots");
    Tex t[128];
    Buf data=buffer(128*256),r=buffer(128*4);
    Blit b=[cb blitCommandEncoder];
    for(int i=0;i<128;i++) {
        t[i]=makeTexture(desc(MTLPixelFormatR32Uint,1,1,MTLTextureUsageShaderRead));
        ((uint32_t *)data.contents)[i*64]=1+i*31;
        [b copyFromBuffer:data sourceOffset:256*i sourceBytesPerRow:256 sourceBytesPerImage:256
            sourceSize:MTLSizeMake(1,1,1) toTexture:t[i] destinationSlice:0 destinationLevel:0
            destinationOrigin:MTLOriginMake(0,0,0)];
    }
    [b endEncoding];
    Compute e=kernel(@"kernel void k(device uint *r [[buffer(0)]],"
        "array<texture2d<uint,access::read>,128> t [[texture(0)]],uint i [[thread_position_in_grid]]){"
        "r[i]=t[127-i].read(uint2(0)).x;}",r);
    [e setTextures:t withRange:NSMakeRange(0,128)];
    dispatch(e,128);
    finish();
    for(int i=0;i<128;i++) equal(i,0,((uint32_t *)r.contents)[i],1+(127-i)*31);
}
static void samplers(void) {
    Tex t=makeTexture(desc(MTLPixelFormatR8Unorm,4,4,MTLTextureUsageShaderRead));
    uint8_t data[16];
    id<MTLSamplerState> s[16];
    for(int i=0;i<16;i++) {
        data[i]=11*(1+i);
        MTLSamplerDescriptor *d=[MTLSamplerDescriptor new];
        d.sAddressMode=i%4;
        d.tAddressMode=i/4;
        s[i]=[gpu newSamplerStateWithDescriptor:d];
        REQUIRE(s[i],@"missing sampler %d",i);
    }
    upload(t,0,0,data,4,4);
    Buf r=buffer(64);
    Compute e=kernel(@"kernel void k(device float *r [[buffer(0)]],texture2d<float> t [[texture(0)]],"
        "array<sampler,16> s [[sampler(0)]],uint i [[thread_position_in_grid]]){"
        "r[i]=t.sample(s[i],float2(-2.375f),level(0.f)).r;}",r);
    [e setTexture:t atIndex:0];
    [e setSamplerStates:s withRange:NSMakeRange(0,16)];
    dispatch(e,16);
    finish();
    // At -2.375, edge, mirror-clamp, repeat and mirror-repeat select different texels.
    int coord[]={0,3,2,1};
    for(int i=0;i<16;i++)
        nearValue(i,0,0,255*((float *)r.contents)[i],data[4*coord[i/4]+coord[i%4]],.01);
}
static void nullTexture(BOOL range) {
    Tex t=makeTexture(desc(RGBA,1,1,MTLTextureUsageShaderRead));
    uint32_t white=UINT32_MAX;
    upload(t,0,0,&white,4,1);
    Buf r=buffer(768);
    memset(r.contents,0xff,r.length);
    Compute e=kernel(@"kernel void k(device uint *r [[buffer(0)]],texture2d<float,access::read> t [[texture(6)]]){"
        "r[0]=is_null_texture(t)?17u:uint(t.read(uint2(0)).r);}",r);
    for(int i=0;i<3;i++) {
        [e setBufferOffset:256*i atIndex:0];
        if(range) {
            Tex v[]={t,i==1?nil:t,t};
            [e setTextures:v withRange:NSMakeRange(5,3)];
        } else [e setTexture:i==1?nil:t atIndex:6];
        [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
    }
    [e endEncoding];
    finish();
    for(int i=0;i<3;i++) equal(i,0,((uint32_t *)r.contents)[64*i],i==1?17:1);
}
static void cases(void) {
    NSArray *stages=@[@"compute",@"vertex",@"fragment"];
    for(int i=0;i<3;i++) for(NSNumber *size in @[@1,@4095,@4096])
        test(F(@"%@-bytes-%@",stages[i],size),^{inlineBytes(i,size.intValue);});
    test(@"buffers-31",^{buffers();});
    test(@"textures-128",^{textures();});
    test(@"samplers-16",^{samplers();});
    test(@"texture-nil",^{nullTexture(NO);});
    test(@"texture-range-nil",^{nullTexture(YES);});
}

#import "common.h"

static void compositor(void) {
    uint32_t image[64];
    uint8_t coverage[64];
    for(int i=0;i<64;i++) {
        image[i]=0x80200000u+((i/8)*16<<8)+(i%8)*16;
        coverage[i]=(i%3+1)*85;
    }
    Tex src=makeTexture(desc(RGBA,8,8,MTLTextureUsageShaderRead));
    Tex mask=makeTexture(desc(MTLPixelFormatR8Unorm,8,8,MTLTextureUsageShaderRead));
    upload(src,0,0,image,32,8);
    upload(mask,0,0,coverage,8,8);
    Tex t=target(MTLPixelFormatBGRA8Unorm,32,24);
    MTLRenderPipelineDescriptor *d=pipeline(
        @"vertex float4 vs(uint i [[vertex_id]],constant uint2 &base [[buffer(0)]]){"
         "float2 p=float2(base)+float2(i&1u,i>>1)*8.f;"
         "return float4(p/float2(16,-12)+float2(-1,1),0,1);}"
         "fragment float4 fs(float4 p [[position]],constant uint2 &base [[buffer(0)]],"
         "texture2d<float,access::read> src [[texture(0)]],texture2d<float,access::read> m [[texture(1)]]){"
         "uint2 q=uint2(p.xy)-base; float2 v=max(abs(float2(q)-3.5f)-1.f,float2(0.f));"
         "if(dot(v,v)>9.f) discard_fragment(); return src.read(q)*m.read(q).r;}",t.pixelFormat);
    MTLRenderPipelineColorAttachmentDescriptor *a=d.colorAttachments[0];
    a.blendingEnabled=YES;
    a.sourceRGBBlendFactor=a.sourceAlphaBlendFactor=MTLBlendFactorOne;
    a.destinationRGBBlendFactor=a.destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    Render e=beginRender(pass(t),renderPSO(d));
    [e setFragmentTexture:src atIndex:0];
    [e setFragmentTexture:mask atIndex:1];
    F4 expected[24][32]={0};
    for(int i=0;i<24;i++) {
        int x0=4*(i%6), y0=5*(i/6), trim=i%3;
        simd_uint2 base={x0,y0};
        [e setVertexBytes:&base length:8 atIndex:0];
        [e setFragmentBytes:&base length:8 atIndex:0];
        [e setScissorRect:(MTLScissorRect){x0+trim,y0,8-trim,7}];
        [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
        for(int y=0;y<7;y++) for(int x=trim;x<8;x++) {
            double dx=fmax(0,fabs(x-3.5)-1),dy=fmax(0,fabs(y-3.5)-1);
            if(dx*dx+dy*dy>9) continue;
            F4 srcBGRA=(F4){32,y*16,x*16,128}*(coverage[8*y+x]/255.f);
            F4 *dst=&expected[y0+y][x0+x];
            *dst=srcBGRA+*dst*(1-srcBGRA.w/255.f);
        }
    }
    [e endEncoding];
    Buf r=readback(t);
    finish();
    for(int y=0;y<24;y++) for(int x=0;x<32;x++) for(int c=0;c<4;c++)
        nearValue(x,y,c,(pixel(r,x,y)>>(8*c))&255,expected[y][x][c],3);
}
static void atlas(void) {
    MTLTextureDescriptor *d=desc(MTLPixelFormatR8Unorm,8,8,MTLTextureUsageShaderRead);
    d.storageMode=[gpu supportsFamily:MTLGPUFamilyApple1]?MTLStorageModeShared:MTLStorageModeManaged;
    Tex a=makeTexture(d), t=target(RGBA,16,8);
    uint8_t glyph[64],patch[16];
    for(int i=0;i<64;i++) glyph[i]=(i/8==i%8)?255:32;
    for(int i=0;i<16;i++) patch[i]=80+i*7;
    [a replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:glyph bytesPerRow:8];
    RP ps=renderPSO(pipeline(@SCREEN "fragment float4 fs(float4 p [[position]],"
        "texture2d<float,access::read> a [[texture(0)]]){"
        "float v=a.read(uint2(uint(p.x)%8,uint(p.y))).r; return float4(v,0,v,v);}",RGBA));
    MTLRenderPassDescriptor *p=pass(t);
    for(int i=0;i<2;i++) {
        if(i) {
            finish();
            [a replaceRegion:MTLRegionMake2D(2,1,4,4) mipmapLevel:0 withBytes:patch bytesPerRow:4];
            cb=[queue commandBuffer];
            REQUIRE(cb,@"missing second command buffer");
            p.colorAttachments[0].loadAction=MTLLoadActionLoad;
        }
        Render e=beginRender(p,ps);
        [e setFragmentTexture:a atIndex:0];
        [e setScissorRect:(MTLScissorRect){8*i,0,8,8}];
        draw(e);
        [e endEncoding];
    }
    Buf r=readback(t);
    finish();
    for(int y=0;y<8;y++) for(int x=0;x<16;x++) {
        unsigned v=x>=10 && x<14 && y>=1 && y<5?patch[4*(y-1)+x-10]:glyph[8*y+x%8];
        equal(x,y,pixel(r,x,y),v*0x01010001u);
    }
}
static Tex levelView(Tex t,MTLPixelFormat fmt,int level,int slice) {
    Tex v=[t newTextureViewWithPixelFormat:fmt textureType:MTLTextureType2D
        levels:NSMakeRange(level,1) slices:NSMakeRange(slice,1)];
    REQUIRE(v,@"no view for mip %d slice %d",level,slice);
    return v;
}
static void blur(void) {
    MTLTextureDescriptor *d=desc(MTLPixelFormatR32Float,16,16,MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite);
    d.mipmapLevelCount=4;
    Tex a=makeTexture(d), b=makeTexture(d);
    float ref[2][256];
    for(int i=0;i<256;i++) ref[0][i]=(i*17+i/16*5)%43;
    upload(a,0,0,ref[0],64,16);
    CP ps=computePSO(fn(library(
        @"kernel void k(texture2d<float,access::read> a [[texture(0)]],"
         "texture2d<float,access::write> b [[texture(1)]],uint2 p [[thread_position_in_grid]]){"
         "bool down=b.get_width()<a.get_width(); uint2 q=down?p*2u:p/2u;"
         "uint2 edge=uint2(a.get_width()-1); float v=0;"
         "for(uint y=0;y<2;y++) for(uint x=0;x<2;x++) v+=a.read(min(q+uint2(x,y),edge)).r;"
         "b.write(float4(v*.25f),p);}"),@"k"));
    int levels[]={0,1,2,3,2,1,0};
    Buf result[6];
    for(int i=0;i<6;i++) {
        Tex src=levelView(i%2?b:a,d.pixelFormat,levels[i],0);
        Tex dst=levelView(i%2?a:b,d.pixelFormat,levels[i+1],0);
        Compute e=[cb computeCommandEncoder];
        [e setComputePipelineState:ps];
        [e setTexture:src atIndex:0];
        [e setTexture:dst atIndex:1];
        [e dispatchThreadgroups:MTLSizeMake(dst.width,dst.height,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
        [e endEncoding];
        result[i]=readback(dst);
    }
    finish();
    for(int i=0;i<6;i++) {
        int w=16>>levels[i],n=16>>levels[i+1];
        for(int y=0;y<n;y++) for(int x=0;x<n;x++) {
            int u=x*w/n,v=y*w/n;
            float sum=0;
            for(int j=v;j<=v+1;j++) for(int k=u;k<=u+1;k++)
                sum+=ref[i%2][MIN(j,w-1)*w+MIN(k,w-1)];
            ref[1-i%2][y*n+x]=sum/4;
            nearValue(x,y,i,((float *)result[i].contents)[64*y+x],sum/4,0);
        }
    }
}
static void video(BOOL ten) {
    Tex luma=makeTexture(desc(ten?MTLPixelFormatR16Unorm:MTLPixelFormatR8Unorm,16,8,MTLTextureUsageShaderRead));
    Tex uv=makeTexture(desc(ten?MTLPixelFormatRG16Unorm:MTLPixelFormatRG8Unorm,8,4,MTLTextureUsageShaderRead));
    uint8_t y8[128],uv8[64];
    uint16_t y10[128],uv10[64];
    for(int i=0;i<128;i++) {
        y8[i]=16+(i*13)%220;
        y10[i]=(4*y8[i]+i%4)<<6;
    }
    for(int i=0;i<64;i++) {
        uv8[i]=56+(i*19)%144;
        uv10[i]=(4*uv8[i]+i%4)<<6;
    }
    upload(luma,0,0,ten?(void *)y10:(void *)y8,ten?32:16,8);
    upload(uv,0,0,ten?(void *)uv10:(void *)uv8,ten?32:16,4);
    Tex t=target(MTLPixelFormatRGBA32Float,16,8);
    Render e=beginRender(pass(t),renderPSO(pipeline(@SCREEN
        "fragment float4 fs(float4 p [[position]],texture2d<float,access::read> y [[texture(0)]],"
        "texture2d<float,access::read> uv [[texture(1)]],constant float &scale [[buffer(0)]]){"
        "uint2 q=uint2(p.xy); float l=(y.read(q).r*scale-16.f)/219.f;"
        "float2 c=(uv.read(q/2u).rg*scale-128.f)/224.f;"
        "return float4(l+1.5748f*c.y,l-.187324f*c.x-.468124f*c.y,l+1.8556f*c.x,1);}",t.pixelFormat)));
    float scale=ten?65535.f/256:255;
    [e setFragmentBytes:&scale length:4 atIndex:0];
    [e setFragmentTexture:luma atIndex:0];
    [e setFragmentTexture:uv atIndex:1];
    draw(e);
    [e endEncoding];
    Buf r=readback(t);
    finish();
    for(int y=0;y<8;y++) for(int x=0;x<16;x++) {
        int i=y*16+x,j=(y/2)*16+(x/2)*2;
        double l=((ten?y10[i]/256.:y8[i])-16)/219;
        double u=((ten?uv10[j]/256.:uv8[j])-128)/224;
        double v=((ten?uv10[j+1]/256.:uv8[j+1])-128)/224;
        double red=l+1.5748*v,blue=l+1.8556*u;
        double want[]={red,(l-.2126*red-.0722*blue)/.7152,blue,1};
        for(int c=0;c<4;c++) nearValue(x,y,c,((F4 *)r.contents)[y*16+x][c],want[c],.00003);
    }
}
static void shadowMap(void) {
    Tex z=makeTexture(desc(MTLPixelFormatDepth32Float,16,8,MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead));
    MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
    p.depthAttachment.texture=z;
    p.depthAttachment.loadAction=MTLLoadActionClear;
    p.depthAttachment.clearDepth=1;
    p.depthAttachment.storeAction=MTLStoreActionStore;
    MTLRenderPipelineDescriptor *d=[MTLRenderPipelineDescriptor new];
    d.vertexFunction=fn(library(@SCREEN),@"vs");
    d.depthAttachmentPixelFormat=z.pixelFormat;
    MTLDepthStencilDescriptor *ds=[MTLDepthStencilDescriptor new];
    ds.depthWriteEnabled=YES;
    ds.depthCompareFunction=MTLCompareFunctionLess;
    id<MTLDepthStencilState> state=[gpu newDepthStencilStateWithDescriptor:ds];
    REQUIRE(state,@"missing shadow depth state");
    Render e=beginRender(p,renderPSO(d));
    [e setDepthStencilState:state];
    [e setScissorRect:(MTLScissorRect){3,1,8,6}];
    draw(e);
    [e endEncoding];
    Tex t=target(RGBA,16,8);
    e=beginRender(pass(t),renderPSO(pipeline(@SCREEN
        "fragment float4 fs(float4 p [[position]],depth2d<float> z [[texture(0)]],sampler s [[sampler(0)]]){"
        "float v=z.sample_compare(s,p.xy/float2(16,8),p.y<4.f?.75f:.25f);return float4(v,v,v,1);}",RGBA)));
    MTLSamplerDescriptor *sd=[MTLSamplerDescriptor new];
    sd.compareFunction=MTLCompareFunctionLess;
    id<MTLSamplerState> s=[gpu newSamplerStateWithDescriptor:sd];
    REQUIRE(s,@"missing compare sampler");
    [e setFragmentTexture:z atIndex:0];
    [e setFragmentSamplerState:s atIndex:0];
    draw(e);
    [e endEncoding];
    checkImage(t,^uint32_t(int x,int y){
        double depth=x>=3 && x<11 && y>=1 && y<7?.5:1;
        return (y<4?.75:.25)<depth?UINT32_MAX:0xff000000;
    });
}
static void particles(void) {
    simd_float4 initial[8];
    for(int i=0;i<8;i++) initial[i]=(F4){2*i,i,1,7-2*i};
    Buf data=bytes(initial,sizeof initial),cmd=buffer(sizeof(MTLDrawPrimitivesIndirectArguments));
    Compute c=kernel(@"kernel void k(device float4 *a [[buffer(0)]],device uint4 *cmd [[buffer(1)]],"
        "uint i [[thread_position_in_grid]]){a[i].xy+=a[i].zw; if(i==0) cmd[0]=uint4(1,8,0,0);}",data);
    [c setBuffer:cmd offset:0 atIndex:1];
    dispatch(c,8);
    Tex t=target(RGBA,16,8);
    Render e=beginRender(pass(t),renderPSO(pipeline(
        @"struct V{float4 p [[position]]; float size [[point_size]];};"
         "vertex V vs(uint i [[instance_id]],device const float4 *a [[buffer(0)]]){"
         "float2 p=(a[i].xy+.5f)/float2(8,-4)+float2(-1,1);return V{float4(p,0,1),1.f};}" WHITE,RGBA)));
    [e setVertexBuffer:data offset:0 atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypePoint indirectBuffer:cmd indirectBufferOffset:0];
    [e endEncoding];
    checkImage(t,^uint32_t(int x,int y){return x==2*(7-y)+1?UINT32_MAX:0;});
    for(int i=0;i<8;i++) for(int j=0;j<2;j++)
        nearValue(i,0,j,((F4 *)data.contents)[i][j],initial[i][j]+initial[i][j+2],0);
}
static void histogram(void) {
    uint8_t data[512];
    unsigned bins[16]={0};
    for(int i=0;i<512;i++) {
        data[i]=((i*i+7*i)%23)%16;
        bins[data[i]]++;
    }
    Lib l=library(@"kernel void hist(device atomic_uint *h [[buffer(0)]],device const uchar *v [[buffer(1)]],"
        "uint i [[thread_position_in_grid]]){atomic_fetch_add_explicit(h+v[i],1u,memory_order_relaxed);}"
        "kernel void scan(device const uint *h [[buffer(0)]],device uint *r [[buffer(1)]],"
        "uint i [[thread_index_in_threadgroup]]){threadgroup uint a[16]; a[i]=h[i];"
        "for(uint step=1;step<16;step*=2){threadgroup_barrier(mem_flags::mem_threadgroup);"
        "uint v=i>=step?a[i-step]:0u;threadgroup_barrier(mem_flags::mem_threadgroup);a[i]+=v;}"
        "r[i]=a[i];}");
    Buf h=buffer(64),r=buffer(64);
    memset(h.contents,0,64);
    for(int i=0;i<2;i++) {
        CP ps=computePSO(fn(l,i?@"scan":@"hist"));
        Compute e=[cb computeCommandEncoder];
        [e setComputePipelineState:ps];
        [e setBuffer:h offset:0 atIndex:0];
        [e setBuffer:i?r:bytes(data,sizeof data) offset:0 atIndex:1];
        [e dispatchThreadgroups:MTLSizeMake(i?1:8,1,1) threadsPerThreadgroup:MTLSizeMake(i?16:64,1,1)];
        [e endEncoding];
    }
    finish();
    unsigned sum=0;
    for(int i=0;i<16;i++) {
        sum+=bins[i];
        equal(i,0,((uint32_t *)h.contents)[i],bins[i]);
        equal(i,1,((uint32_t *)r.contents)[i],sum);
    }
}
static void imageView(void) {
    MTLTextureDescriptor *d=desc(RGBA,16,16,MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite|MTLTextureUsagePixelFormatView);
    d.textureType=MTLTextureType2DArray;
    d.arrayLength=d.mipmapLevelCount=2;
    Tex t=makeTexture(d);
    uint32_t data[256];
    for(int s=0;s<2;s++) for(int l=0;l<2;l++) {
        for(int i=0;i<256;i++) data[i]=0xff002000u+(s<<16)+(l<<12)+i;
        upload(t,s,l,data,64>>l,16>>l);
    }
    Tex src=makeTexture(desc(MTLPixelFormatRGBA8Uint,8,8,MTLTextureUsageShaderRead));
    upload(src,0,0,data,32,8);
    Compute e=kernel(@"kernel void k(texture2d<uint,access::read> a [[texture(0)]],"
        "texture2d<uint,access::write> b [[texture(1)]],uint2 p [[thread_position_in_grid]]){"
        "uint4 v=a.read(uint2(7u-p.x,p.y)); b.write(v.bgra,p);}",nil);
    [e setTexture:src atIndex:0];
    [e setTexture:levelView(t,MTLPixelFormatRGBA8Uint,1,1) atIndex:1];
    [e dispatchThreadgroups:MTLSizeMake(8,8,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
    [e endEncoding];
    Buf r[4];
    for(int i=0;i<4;i++) r[i]=readback(levelView(t,RGBA,i%2,i/2));
    finish();
    for(int i=0;i<4;i++) {
        int n=16>>(i%2);
        for(int y=0;y<n;y++) for(int x=0;x<n;x++) {
            unsigned want=0xff002000u+((i/2)<<16)+((i%2)<<12)+y*n+x;
            if(i==3) want=0xff003001u+((8*y+7-x)<<16);
            equal(x,y,pixel(r[i],x,y),want);
        }
    }
}
static void cases(void) {
    test(@"compositor",^{compositor();});
    test(@"atlas-replace",^{atlas();});
    test(@"mip-blur",^{blur();});
    test(@"video-nv12",^{video(NO);});
    test(@"video-p010",^{video(YES);});
    test(@"shadow-map",^{shadowMap();});
    test(@"particles-indirect",^{particles();});
    test(@"histogram-scan",^{histogram();});
    test(@"image-view-write",^{imageView();});
}

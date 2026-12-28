// Resolves an older driver carried out must not fail the command buffer: single-sample sources, sRGB and HDR conversions, depth between packed and plain formats.
// The expected bytes: left half drawn, right half cleared; two rows, two columns.
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#include <stdio.h>
static id<MTLDevice> D; static id<MTLCommandQueue> Q; static id<MTLLibrary> L;
static id<MTLTexture> T(int type,int f,int w,int h,int mips,int arr,int depth,int s,int us,int st){ MTLTextureDescriptor *x=[MTLTextureDescriptor new]; x.pixelFormat=f;x.textureType=type;x.width=w;x.height=h;x.depth=depth;x.arrayLength=arr;x.mipmapLevelCount=mips;x.sampleCount=s;x.usage=us;x.storageMode=st; return [D newTextureWithDescriptor:x]; }
static id<MTLRenderPipelineState> PSO(NSString *fs,int f,int s,int df,int sf,int ncol){ MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new]; p.vertexFunction=[L newFunctionWithName:@"v"]; if (fs) p.fragmentFunction=[L newFunctionWithName:fs]; for (int i=0;i<ncol;i++) p.colorAttachments[i].pixelFormat=f; p.rasterSampleCount=s; p.depthAttachmentPixelFormat=df; p.stencilAttachmentPixelFormat=sf; NSError *e=nil; id r=[D newRenderPipelineStateWithDescriptor:p error:&e]; if(!r) printf("  pso nil %s\n", e.localizedDescription.UTF8String); return r; }
static void rd(id<MTLCommandBuffer> cb,id<MTLTexture> t,int sl,int lv,int z,id<MTLBuffer> b,int opt){ int w=MAX(1,t.width>>lv),h=MAX(1,t.height>>lv); id<MTLBlitCommandEncoder> e=[cb blitCommandEncoder]; [e copyFromTexture:t sourceSlice:sl sourceLevel:lv sourceOrigin:MTLOriginMake(0,0,z) sourceSize:MTLSizeMake(w,h,1) toBuffer:b destinationOffset:0 destinationBytesPerRow:1024 destinationBytesPerImage:1024*h options:opt]; [e endEncoding]; }
static const char *W[]={"A1 single resolve st 4 err -: 4080ffff 000000ff 4080ffff 000000ff",
 "A1 single store+resolve st 4 err -: 4080ffff 000000ff 4080ffff 000000ff",
 "B resolve fmt 81 st 4 err -: 89bcffff 000000ff 89bcffff 000000ff",
 "B resolve fmt 70 st 4 err -: ff8040ff 000000ff ff8040ff 000000ff",
 "B resolve fmt 80 st 4 err -: 4080ffff 000000ff 4080ffff 000000ff",
 "B2 view st 4 err -: 89bbffff 000000ff 89bbffff 000000ff",
 "J resolve 115 to 80 st 4 err -: 4080ffff 000000ff 4080ffff 000000ff",
 "J resolve 80 to 115 st 4 err -: 003c04380434003c 000000000000003c 003c04380434003c 000000000000003c",
 "J resolve 110 to 80 st 4 err -: 4080ffff 000000ff 4080ffff 000000ff",
 "K samples 1 depth 252 to 252 st 4 err -: 0000003e 0000003e 0000003e 0000003e",
 "K samples 1 depth 260 to 260 st 4 err -: 0000003e 0000003e 0000003e 0000003e",
 "K samples 1 depth 260 to 252 st 4 err -: 0000003e 0000003e 0000003e 0000003e",
 "K samples 1 depth 252 to 260 st 4 err -: 0000003e 0000003e 0000003e 0000003e",
 "K samples 1 depth 250 to 250 st 4 err -: 0020 0020 eeee eeee",
 "K samples 4 depth 252 to 252 st 4 err -: 0000003f 0000803f 0000003f 0000803f",
 "K samples 4 depth 260 to 260 st 4 err -: 0000003f 0000803f 0000003f 0000803f",
 "K samples 4 depth 260 to 252 st 4 err -: 0000003f 0000803f 0000003f 0000803f",
 "K samples 4 depth 252 to 260 st 4 err -: 0000003f 0000803f 0000003f 0000803f",
 "K samples 4 depth 250 to 250 st 4 err -: 0080 ffff eeee eeee"}; static int wi, bad;
static void check(const char *l){ int ok=wi<(int)(sizeof W/sizeof *W)&&!strcmp(l,W[wi]); printf("%s %s%s%s\n",ok?"PASS":"FAIL",l,ok?"":" | want ",ok?"":W[wi]); wi++; bad|=!ok; }
static void show(const char *n,id<MTLCommandBuffer> cb,id<MTLBuffer> b,int bpp,int w,int h){ char l[512]; int k0=sprintf(l,"%s st %ld err %s:",n,(long)cb.status,cb.error?cb.error.localizedDescription.UTF8String:"-"); unsigned char *p=b.contents; for (int y=1;y<h;y+=h/2) for (int x=1;x<w;x+=w/2){ l[k0++]=' '; for (int k=0;k<bpp;k++) k0+=sprintf(l+k0,"%02x",p[y*1024+x*bpp+k]); } check(l); }
static id<MTLBuffer> B(void){ id<MTLBuffer> b=[D newBufferWithLength:1<<20 options:0]; memset(b.contents,0xee,1<<20); return b; }
#define GO(n,t,sl,lv,z,bpp,opt) do { id<MTLBuffer> b=B(); rd(cb,t,sl,lv,z,b,opt); [cb commit]; [cb waitUntilCompleted]; show(n,cb,b,bpp,MAX(1,t.width>>lv),MAX(1,t.height>>lv)); } while(0)
#define DRAW(e,w,h) do { [e setScissorRect:(MTLScissorRect){0,0,(w)/2,h}]; [e drawPrimitives:3 vertexStart:0 vertexCount:3]; } while(0)
static void half(id<MTLRenderCommandEncoder> e,int w,int h){ DRAW(e,w,h); }
int main(){ @autoreleasepool { setbuf(stdout,0); D=MTLCreateSystemDefaultDevice(); Q=[D newCommandQueue];
 L=[D newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; struct O{float4 p [[position]]; uint l [[render_target_array_index]];}; vertex float4 v(uint i [[vertex_id]], constant float &z [[buffer(0)]]) { return float4(float2(i&1,i>>1)*4-1,z,1); } fragment float4 f() { return float4(1,0.5,0.25,1); } struct M{float4 a [[color(0)]]; float4 b [[color(1)]];}; fragment M f2() { return M{float4(1,0,0,1),float4(0,1,0,1)}; } fragment void fb(device atomic_uint *c [[buffer(0)]]) { atomic_fetch_add_explicit(c,1,memory_order_relaxed);} fragment float4 smp(float4 p [[position]], texture2d<float> t [[texture(0)]]) { return t.read(uint2(p.xy),0); }" options:nil error:nil];
 float z=0.5; id<MTLRenderPipelineState> p1=PSO(@"f",80,1,0,0,1),p4=PSO(@"f",80,4,0,0,1);
 // A single-sample colour with a resolve texture
 for (int sa=2; sa<=3; sa++) { id<MTLTexture> c=T(2,80,64,64,1,1,1,1,5,2), r=T(2,80,64,64,1,1,1,1,5,2); id<MTLCommandBuffer> cb=[Q commandBuffer]; MTLRenderPassDescriptor *d=[MTLRenderPassDescriptor new]; d.colorAttachments[0].texture=c; d.colorAttachments[0].resolveTexture=r; d.colorAttachments[0].loadAction=2; d.colorAttachments[0].storeAction=sa; id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:d]; [e setRenderPipelineState:p1]; [e setVertexBytes:&z length:4 atIndex:0]; half(e,64,64); [e endEncoding]; GO(sa==2?"A1 single resolve":"A1 single store+resolve",c,0,0,0,4,0); }
 // B resolve into sRGB / other view of same class
 { int rf[]={81,70,80}; for (int k=0;k<3;k++) { id<MTLTexture> c=T(4,80,64,64,1,1,1,4,4,2), r=T(2,rf[k],64,64,1,1,1,1,5,2); id<MTLCommandBuffer> cb=[Q commandBuffer]; MTLRenderPassDescriptor *d=[MTLRenderPassDescriptor new]; d.colorAttachments[0].texture=c; d.colorAttachments[0].resolveTexture=r; d.colorAttachments[0].loadAction=2; d.colorAttachments[0].storeAction=2; id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:d]; [e setRenderPipelineState:p4]; [e setVertexBytes:&z length:4 atIndex:0]; half(e,64,64); [e endEncoding]; char n[40]; sprintf(n,"B resolve fmt %d",rf[k]); GO(n,r,0,0,0,4,0); } }
 // B2 sRGB MSAA into a UNORM texture's sRGB view and the reverse
 { id<MTLTexture> c0=T(4,80,64,64,1,1,1,4,4|16,2), c=[c0 newTextureViewWithPixelFormat:81]; id<MTLTexture> r=T(2,81,64,64,1,1,1,1,5,2); id<MTLRenderPipelineState> ps=PSO(@"f",81,4,0,0,1); id<MTLCommandBuffer> cb=[Q commandBuffer]; MTLRenderPassDescriptor *d=[MTLRenderPassDescriptor new]; d.colorAttachments[0].texture=c; d.colorAttachments[0].resolveTexture=r; d.colorAttachments[0].loadAction=2; d.colorAttachments[0].storeAction=2; id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:d]; [e setRenderPipelineState:ps]; [e setVertexBytes:&z length:4 atIndex:0]; half(e,64,64); [e endEncoding]; GO("B2 view",r,0,0,0,4,0); }
 // J resolve into a format of another size
 { int cf[]={115,80,110}, rf[]={80,115,80}; for (int k=0;k<3;k++) { id<MTLTexture> c=T(4,cf[k],64,64,1,1,1,4,4,2), r=T(2,rf[k],64,64,1,1,1,1,5,2); id<MTLRenderPipelineState> ps=PSO(@"f",cf[k],4,0,0,1); id<MTLCommandBuffer> cb=[Q commandBuffer]; MTLRenderPassDescriptor *d=[MTLRenderPassDescriptor new]; d.colorAttachments[0].texture=c; d.colorAttachments[0].resolveTexture=r; d.colorAttachments[0].loadAction=2; d.colorAttachments[0].storeAction=2; id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:d]; [e setRenderPipelineState:ps]; [e setVertexBytes:&z length:4 atIndex:0]; half(e,64,64); [e endEncoding]; char n[40]; sprintf(n,"J resolve %d to %d",cf[k],rf[k]); GO(n,r,0,0,0,rf[k]==115?8:4,0); } }
 // K depth resolves: samples 1/4, formats
 { int sf[]={252,260,260,252,250}, rf[]={252,260,252,260,250}; for (int s=1;s<=4;s+=3) for (int k=0;k<5;k++) { id<MTLTexture> c=T(s>1?4:2,sf[k],64,64,1,1,1,s,4,2), r=T(2,rf[k],64,64,1,1,1,1,5,2); id<MTLRenderPipelineState> ps=PSO(nil,0,s,sf[k],sf[k]==260?260:0,0); MTLDepthStencilDescriptor *dd=[MTLDepthStencilDescriptor new]; dd.depthCompareFunction=7; dd.depthWriteEnabled=YES; id w=[D newDepthStencilStateWithDescriptor:dd];
   { id<MTLCommandBuffer> cb=[Q commandBuffer]; MTLRenderPassDescriptor *d=[MTLRenderPassDescriptor new]; d.depthAttachment.texture=r; d.depthAttachment.clearDepth=0.125; d.depthAttachment.loadAction=2; d.depthAttachment.storeAction=1; [[cb renderCommandEncoderWithDescriptor:d] endEncoding]; [cb commit]; }
   id<MTLCommandBuffer> cb=[Q commandBuffer]; MTLRenderPassDescriptor *d=[MTLRenderPassDescriptor new]; d.depthAttachment.texture=c; d.depthAttachment.resolveTexture=r; d.depthAttachment.loadAction=2; d.depthAttachment.clearDepth=1; d.depthAttachment.storeAction=2; if (sf[k]==260) { d.stencilAttachment.texture=c; d.stencilAttachment.loadAction=2; d.stencilAttachment.storeAction=0; } id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:d]; [e setRenderPipelineState:ps]; [e setDepthStencilState:w]; [e setVertexBytes:&z length:4 atIndex:0]; half(e,64,64); [e endEncoding]; char n[60]; sprintf(n,"K samples %d depth %d to %d",s,sf[k],rf[k]); GO(n,r,0,0,0,sf[k]==250?2:4,MTLBlitOptionDepthFromDepthStencil); } }
 return bad;
}}

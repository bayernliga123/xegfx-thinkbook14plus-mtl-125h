// The stencil attachment may be another view of the depth texture.
// The expected bytes: left half drawn, right half cleared; two rows, two columns.
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#include <stdio.h>
static id<MTLDevice> D; static id<MTLCommandQueue> Q; static id<MTLLibrary> L;
static id<MTLTexture> T(int type,int f,int w,int h,int mips,int arr,int depth,int s,int us,int st){ MTLTextureDescriptor *x=[MTLTextureDescriptor new]; x.pixelFormat=f;x.textureType=type;x.width=w;x.height=h;x.depth=depth;x.arrayLength=arr;x.mipmapLevelCount=mips;x.sampleCount=s;x.usage=us;x.storageMode=st; return [D newTextureWithDescriptor:x]; }
static id<MTLRenderPipelineState> PSO(NSString *fs,int f,int s,int df,int sf,int ncol){ MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new]; p.vertexFunction=[L newFunctionWithName:@"v"]; if (fs) p.fragmentFunction=[L newFunctionWithName:fs]; for (int i=0;i<ncol;i++) p.colorAttachments[i].pixelFormat=f; p.rasterSampleCount=s; p.depthAttachmentPixelFormat=df; p.stencilAttachmentPixelFormat=sf; NSError *e=nil; id r=[D newRenderPipelineStateWithDescriptor:p error:&e]; if(!r) printf("  pso nil %s\n", e.localizedDescription.UTF8String); return r; }
static void rd(id<MTLCommandBuffer> cb,id<MTLTexture> t,int sl,int lv,int z,id<MTLBuffer> b,int opt){ int w=MAX(1,t.width>>lv),h=MAX(1,t.height>>lv); id<MTLBlitCommandEncoder> e=[cb blitCommandEncoder]; [e copyFromTexture:t sourceSlice:sl sourceLevel:lv sourceOrigin:MTLOriginMake(0,0,z) sourceSize:MTLSizeMake(w,h,1) toBuffer:b destinationOffset:0 destinationBytesPerRow:1024 destinationBytesPerImage:1024*h options:opt]; [e endEncoding]; }
static const char *W[]={"D ds 260 stencil via 0 st 4 err -: 09 07 09 07",
 "D ds 260 stencil via 1 st 4 err -: 09 07 09 07",
 "D ds 260 stencil via 2 st 4 err -: 09 07 09 07",
 "D ds 255 stencil via 0 st 4 err -: 09 07 09 07",
 "D ds 255 stencil via 1 st 4 err -: 09 07 09 07",
 "D ds 255 stencil via 2 st 4 err -: 09 07 09 07"}; static int wi, bad;
static void check(const char *l){ int ok=wi<(int)(sizeof W/sizeof *W)&&!strcmp(l,W[wi]); printf("%s %s%s%s\n",ok?"PASS":"FAIL",l,ok?"":" | want ",ok?"":W[wi]); wi++; bad|=!ok; }
static void show(const char *n,id<MTLCommandBuffer> cb,id<MTLBuffer> b,int bpp,int w,int h){ char l[512]; int k0=sprintf(l,"%s st %ld err %s:",n,(long)cb.status,cb.error?cb.error.localizedDescription.UTF8String:"-"); unsigned char *p=b.contents; for (int y=1;y<h;y+=h/2) for (int x=1;x<w;x+=w/2){ l[k0++]=' '; for (int k=0;k<bpp;k++) k0+=sprintf(l+k0,"%02x",p[y*1024+x*bpp+k]); } check(l); }
static id<MTLBuffer> B(void){ id<MTLBuffer> b=[D newBufferWithLength:1<<20 options:0]; memset(b.contents,0xee,1<<20); return b; }
#define GO(n,t,sl,lv,z,bpp,opt) do { id<MTLBuffer> b=B(); rd(cb,t,sl,lv,z,b,opt); [cb commit]; [cb waitUntilCompleted]; show(n,cb,b,bpp,MAX(1,t.width>>lv),MAX(1,t.height>>lv)); } while(0)
#define DRAW(e,w,h) do { [e setScissorRect:(MTLScissorRect){0,0,(w)/2,h}]; [e drawPrimitives:3 vertexStart:0 vertexCount:3]; } while(0)
static void half(id<MTLRenderCommandEncoder> e,int w,int h){ DRAW(e,w,h); }
int main(){ @autoreleasepool { setbuf(stdout,0); D=MTLCreateSystemDefaultDevice(); Q=[D newCommandQueue];
 L=[D newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; struct O{float4 p [[position]]; uint l [[render_target_array_index]];}; vertex float4 v(uint i [[vertex_id]], constant float &z [[buffer(0)]]) { return float4(float2(i&1,i>>1)*4-1,z,1); } fragment float4 f() { return float4(1,0.5,0.25,1); } struct M{float4 a [[color(0)]]; float4 b [[color(1)]];}; fragment M f2() { return M{float4(1,0,0,1),float4(0,1,0,1)}; } fragment void fb(device atomic_uint *c [[buffer(0)]]) { atomic_fetch_add_explicit(c,1,memory_order_relaxed);} fragment float4 smp(float4 p [[position]], texture2d<float> t [[texture(0)]]) { return t.read(uint2(p.xy),0); }" options:nil error:nil];
 float z=0.5; id<MTLRenderPipelineState> p1=PSO(@"f",80,1,0,0,1),p4=PSO(@"f",80,4,0,0,1);
 // D stencil attachment is a view of the depth texture
 { int dfs[]={260,255}; for (int k=0;k<2;k++) for (int vw=0; vw<3; vw++) { int df=dfs[k]; id<MTLTexture> ds=T(2,df,64,64,1,1,1,1,4|1|16,2); if (!ds) { printf("D no format %d\n",df); continue; } id<MTLTexture> sv=vw==0?ds:vw==1?[ds newTextureViewWithPixelFormat:df]:[ds newTextureViewWithPixelFormat:df==260?261:262]; id<MTLTexture> c=T(2,80,64,64,1,1,1,1,5,2); id<MTLRenderPipelineState> ps=PSO(@"f",80,1,df,df,1); MTLDepthStencilDescriptor *dd=[MTLDepthStencilDescriptor new]; dd.depthCompareFunction=7; MTLStencilDescriptor *s=[MTLStencilDescriptor new]; s.stencilCompareFunction=7; s.depthStencilPassOperation=2; dd.frontFaceStencil=s; dd.backFaceStencil=s; id w=[D newDepthStencilStateWithDescriptor:dd];
   id<MTLCommandBuffer> cb=[Q commandBuffer]; MTLRenderPassDescriptor *d=[MTLRenderPassDescriptor new]; d.colorAttachments[0].texture=c; d.colorAttachments[0].loadAction=2; d.colorAttachments[0].storeAction=1; d.depthAttachment.texture=ds; d.depthAttachment.loadAction=2; d.depthAttachment.storeAction=1; d.stencilAttachment.texture=sv; d.stencilAttachment.loadAction=2; d.stencilAttachment.clearStencil=7; d.stencilAttachment.storeAction=1; id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:d]; [e setRenderPipelineState:ps]; [e setDepthStencilState:w]; [e setStencilReferenceValue:9]; [e setVertexBytes:&z length:4 atIndex:0]; half(e,64,64); [e endEncoding]; char n[60]; sprintf(n,"D ds %d stencil via %d",df,vw); GO(n,ds,0,0,0,1,MTLBlitOptionStencilFromDepthStencil); } }
 return bad;
}}

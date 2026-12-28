// Integer attachments with blending enabled are drawn unblended, as with blending off.
#import <Metal/Metal.h>
#include <stdio.h>
// draws into every colour format, blending off/on, prints the bytes
int main() { @autoreleasepool { id<MTLDevice> D=MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q=[D newCommandQueue];
 id<MTLLibrary> L=[D newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; vertex float4 v(uint i [[vertex_id]]) { return float4(float2(i&1,i>>1)*4-1,0.5,1); } fragment float4 f() { return float4(1,0.5,0.25,0.5); } fragment int4 fi() { return int4(5,6,7,8); } fragment uint4 fu() { return uint4(5,6,7,8); }" options:nil error:nil];
 static int F[]={13,14,23,24,33,34,53,54,63,64,73,74,91,103,104,113,114,123,124}; static unsigned char first[16]; int bad=0;
 static int isI[600]; int I1[]={14,24,34,54,64,74,104,114,124}, U1[]={13,23,33,53,63,73,91,103,113,123}; for (int i=0;i<9;i++) isI[I1[i]]=1; for (int i=0;i<10;i++) isI[U1[i]]=2;
 for (int k=0;k<sizeof F/4;k++) for (int bl=0;bl<2;bl++) { int f=F[k];
  MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:16 height:16 mipmapped:NO]; td.usage=5; td.storageMode=2; id<MTLTexture> t=[D newTextureWithDescriptor:td];
  MTLRenderPipelineDescriptor *pd=[MTLRenderPipelineDescriptor new]; pd.vertexFunction=[L newFunctionWithName:@"v"]; pd.fragmentFunction=[L newFunctionWithName:isI[f]==1?@"fi":isI[f]==2?@"fu":@"f"]; pd.colorAttachments[0].pixelFormat=f; pd.colorAttachments[0].blendingEnabled=bl; pd.colorAttachments[0].sourceRGBBlendFactor=MTLBlendFactorSourceAlpha; pd.colorAttachments[0].destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
  id<MTLRenderPipelineState> p=[D newRenderPipelineStateWithDescriptor:pd error:nil]; if (!t||!p) { bad=1; printf("FAIL "); printf("fmt %d blend %d tex %d pipe %d\n",f,bl,t!=nil,p!=nil); continue; }
  id<MTLBuffer> b=[D newBufferWithLength:16*16*16 options:0]; id<MTLCommandBuffer> cb=[q commandBuffer]; MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture=t; rp.colorAttachments[0].loadAction=2; rp.colorAttachments[0].storeAction=1; rp.colorAttachments[0].clearColor=MTLClearColorMake(isI[f]?3:0.2,isI[f]?3:0.2,isI[f]?3:0.2,1);
  id<MTLRenderCommandEncoder> e=[cb renderCommandEncoderWithDescriptor:rp]; [e setRenderPipelineState:p]; [e setScissorRect:(MTLScissorRect){0,0,8,16}]; [e drawPrimitives:3 vertexStart:0 vertexCount:3]; [e endEncoding];
  id<MTLBlitCommandEncoder> bl2=[cb blitCommandEncoder]; [bl2 copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(16,16,1) toBuffer:b destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:4096]; [bl2 endEncoding]; [cb commit]; [cb waitUntilCompleted];
  int bp=f<20?1:f<50?2:f<100?4:f<120?8:16; unsigned char *x=(unsigned char *)b.contents+256*8+2*bp; if (!bl) memcpy(first,x,bp); int ok=cb.status==4&&x[0]==5&&!memcmp(first,x,bp); bad|=!ok; printf("%s format %d blend %d\n",ok?"PASS":"FAIL",f,bl); }
 return bad;
}}

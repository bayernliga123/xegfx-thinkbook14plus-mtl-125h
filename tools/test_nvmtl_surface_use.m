/* A command buffer must keep the IOSurfaces it reads in use until the GPU is done, and no longer.
 * clang -O2 -fobjc-arc tools/test_nvmtl_surface_use.m -o t -framework Foundation -framework Metal -framework IOSurface -framework IOKit
 * M_DRV=<NVMTLDriver binary> ./t     (without M_DRV: the installed driver) */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#include <dlfcn.h>
#import <objc/message.h>
#import <IOKit/IOKitLib.h>
static id mkdev(void){const char*p=getenv("M_DRV");if(!p)return MTLCreateSystemDefaultDevice();if(!dlopen(p,RTLD_NOW)){puts(dlerror());exit(3);}Class c=NSClassFromString(@"NVMTLDevice");Dl_info i;dladdr((__bridge void*)c,&i);if(strcmp(i.dli_fname,p)){printf("wrong driver %s\n",i.dli_fname);exit(4);}return ((id(*)(id,SEL,mach_port_t))objc_msgSend)([c alloc],sel_registerName("initWithAcceleratorPort:"),IOServiceGetMatchingService(0,IOServiceMatching("NMXAccel")));}
int main(){@autoreleasepool{id<MTLDevice>d=mkdev();id<MTLCommandQueue>q=[d newCommandQueue];int w=1920,h=1080;
 IOSurfaceRef s=IOSurfaceCreate((__bridge CFDictionaryRef)@{(id)kIOSurfaceWidth:@(w),(id)kIOSurfaceHeight:@(h),(id)kIOSurfaceBytesPerElement:@1,(id)kIOSurfaceBytesPerRow:@1920,(id)kIOSurfacePixelFormat:@('L008')});
 id<MTLBuffer>o=[d newBufferWithLength:w*h options:0];int stuck=0,inuse=0,torn=0,N=60;
 for(int f=0;f<N;f++){@autoreleasepool{IOSurfaceLock(s,0,0);memset(IOSurfaceGetBaseAddress(s),10,w*h);IOSurfaceUnlock(s,0,0);
  id<MTLCommandBuffer>c=[q commandBuffer];{MTLTextureDescriptor*t=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:w height:h mipmapped:NO];t.storageMode=0;id<MTLTexture>x=[d newTextureWithDescriptor:t iosurface:s plane:0];
   id<MTLBlitCommandEncoder>b=[c blitCommandEncoder];for(int k=0;k<60;k++)[b copyFromTexture:x sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(w,h,1) toBuffer:o destinationOffset:0 destinationBytesPerRow:w destinationBytesPerImage:w*h];[b endEncoding];}
  [c commit];if(IOSurfaceIsInUse(s))inuse++;
  if(!IOSurfaceIsInUse(s)&&c.status<MTLCommandBufferStatusCompleted){/* what a pixel-buffer pool does: reuse a free surface */IOSurfaceLock(s,0,0);memset(IOSurfaceGetBaseAddress(s),200,w*h);IOSurfaceUnlock(s,0,0);}
  [c waitUntilCompleted];if(IOSurfaceIsInUse(s))stuck++;uint8_t*p=o.contents;for(int i=0;i<w*h;i+=997)if(p[i]!=10){torn++;break;}
 }}
{id<MTLCommandBuffer>u=[q commandBuffer];(void)u;}
 int left=IOSurfaceGetUseCount(s);printf("still-in-use-after-wait=%d ",stuck);printf("left-in-use-after=%d ",left);printf("frames=%d in-use-while-GPU-reads=%d overwritten-before-read-finished=%d\n",N,inuse,torn);return !(inuse==N&&!torn&&!stuck&&!left);}}

#import <Metal/Metal.h>
#include <mach/mach_time.h>
#include <stdio.h>
static void ck(const char*n,BOOL ok,NSString*w){printf("%s %s %s\n",ok?"PASS":"FAIL",n,w.UTF8String?:"");fflush(stdout);}
#define F(...) [NSString stringWithFormat:__VA_ARGS__]
int main(){@autoreleasepool{
 id<MTLDevice> d=MTLCreateSystemDefaultDevice(); NSError*e=nil;
 id<MTLCommandQueue> q=[d newCommandQueue],q2=[d newCommandQueue];
 id<MTLLibrary> l=[d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;kernel void k(device uint*b[[buffer(0)]],constant uint&n[[buffer(1)]],uint i[[thread_position_in_grid]]){uint x=i;for(uint j=0;j<n;j++)x=x*1664525u+1013904223u;b[i]=x|1;}" options:nil error:&e];
 id<MTLComputePipelineState> ps=[d newComputePipelineStateWithFunction:[l newFunctionWithName:@"k"] error:&e];
 MTLCounterSampleBufferDescriptor*sd=[MTLCounterSampleBufferDescriptor new]; sd.counterSet=d.counterSets.firstObject; sd.sampleCount=256; sd.storageMode=MTLStorageModeShared;
 id<MTLCounterSampleBuffer> sb=[d newCounterSampleBufferWithDescriptor:sd error:&e];
 if(!sb){ck("sample buffer",NO,e.description);return 1;}
 printf("sets %s stage %d draw %d disp %d blit %d\n",sd.counterSet.name.UTF8String,[d supportsCounterSampling:0],[d supportsCounterSampling:1],[d supportsCounterSampling:2],[d supportsCounterSampling:4]);
 id<MTLBuffer> w=[d newBufferWithLength:1<<16 options:MTLResourceStorageModeShared], r=[d newBufferWithLength:4096 options:MTLResourceStorageModeShared],
  pr=[d newBufferWithLength:4096 options:MTLResourceStorageModePrivate], o=[d newBufferWithLength:4096 options:MTLResourceStorageModeShared], a=[d newBufferWithLength:4096 options:MTLResourceStorageModeShared];
 memset(a.contents,0x5a,4096);
 void(^work)(id<MTLCommandBuffer>,NSUInteger,uint32_t)=^(id<MTLCommandBuffer> c,NSUInteger s,uint32_t n){ id<MTLComputeCommandEncoder> x=[c computeCommandEncoder];
  [x sampleCountersInBuffer:sb atSampleIndex:s withBarrier:YES]; [x setComputePipelineState:ps]; [x setBuffer:w offset:0 atIndex:0]; [x setBytes:&n length:4 atIndex:1];
  [x dispatchThreads:MTLSizeMake(16384,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)]; [x sampleCountersInBuffer:sb atSampleIndex:s+1 withBarrier:YES]; [x endEncoding];};
 // A: one command buffer, split inside the blit encoder
 { id<MTLCommandBuffer> c=[q commandBuffer]; work(c,0,2000); id<MTLBlitCommandEncoder> b=[c blitCommandEncoder];
  [b fillBuffer:o range:NSMakeRange(0,1024) value:7]; [b sampleCountersInBuffer:sb atSampleIndex:2 withBarrier:YES];
  [b resolveCounters:sb inRange:NSMakeRange(0,3) destinationBuffer:pr destinationOffset:0];
  [b copyFromBuffer:pr sourceOffset:0 toBuffer:r destinationOffset:0 size:24]; [b copyFromBuffer:a sourceOffset:0 toBuffer:o destinationOffset:1024 size:1024];
  [b sampleCountersInBuffer:sb atSampleIndex:3 withBarrier:YES]; [b resolveCounters:sb inRange:NSMakeRange(3,1) destinationBuffer:r destinationOffset:256];
  [b fillBuffer:o range:NSMakeRange(2048,1024) value:9]; [b endEncoding]; work(c,4,10); [c commit]; [c waitUntilCompleted];
  uint64_t*t=r.contents; uint8_t*p=o.contents; uint64_t t3=t[32]; ck("one buffer",c.status==4&&t[0]&&t[0]<t[1]&&t[1]<=t[2]&&t[2]<=t3,F(@"st %lu %llu +%llu +%llu +%llu",c.status,t[0],t[1]-t[0],t[2]-t[0],t3-t[0]));
  ck("blits round the split",p[0]==7&&p[1023]==7&&p[1024]==0x5a&&p[2047]==0x5a&&p[2048]==9&&p[3071]==9,nil);
  ck("GPU interval",c.GPUEndTime>c.GPUStartTime,F(@"%g",c.GPUEndTime-c.GPUStartTime)); }
 // B: second command buffer resolves, not waited for
 for(int two=0;two<2;two++){ int bad=0,N=100; NSString*why=nil; id<MTLSharedEvent> ev=[d newSharedEvent]; id<MTLCommandBuffer> last=nil; id<MTLBuffer> R=[d newBufferWithLength:N*256 options:0]; NSMutableArray*all=[NSMutableArray new];
  double t0=mach_absolute_time();
  for(int i=0;i<N;i++){ id<MTLCommandBuffer> c=[q commandBuffer]; if(two&&i)[c encodeWaitForEvent:ev value:2*i]; work(c,8,200); if(two)[c encodeSignalEvent:ev value:2*i+1]; [c commit];
   id<MTLCommandBuffer> c2=[two?q2:q commandBuffer]; if(two)[c2 encodeWaitForEvent:ev value:2*i+1]; id<MTLBlitCommandEncoder> b=[c2 blitCommandEncoder]; [b resolveCounters:sb inRange:NSMakeRange(8,2) destinationBuffer:R destinationOffset:i*256]; [b endEncoding]; if(two)[c2 encodeSignalEvent:ev value:2*i+2]; [c2 commit]; [all addObject:c];[all addObject:c2]; last=c2;}
  double tc=mach_absolute_time(); [last waitUntilCompleted]; double t1=mach_absolute_time(); uint64_t prev=0; for(int i=0;i<N;i++){uint64_t*t=(uint64_t*)((char*)R.contents+i*256); if(!(t[0]>=prev&&t[1]>t[0])){bad++; if(!why)why=F(@"i %d prev %llu %llu %llu",i,prev,t[0],t[1]);} prev=t[1];}
  for(id<MTLCommandBuffer> c in all) if(c.status!=4) bad++;
  ck(two?"two queues":"two command buffers",!bad,F(@"%d bad %@ encode %.2f ms all %.2f ms",bad,why,(tc-t0)/1e6,(t1-t0)/1e6)); }
 // C: against sampleTimestamps
 { MTLTimestamp c0,g0,c1,g1; [d sampleTimestamps:&c0 gpuTimestamp:&g0]; id<MTLCommandBuffer> c=[q commandBuffer]; work(c,20,20000); [c commit]; [c waitUntilCompleted]; usleep(200000); [d sampleTimestamps:&c1 gpuTimestamp:&g1];
  NSData*D=[sb resolveCounterRange:NSMakeRange(20,2)]; const uint64_t*t=D.bytes; double f=(double)(g1-g0)/(c1-c0)*1e9; ck("counters lie between the two samples",t[0]>=g0&&t[1]<=g1,F(@"g0 %llu t %llu %llu g1 %llu ticks/s %.0f",g0,t[0],t[1],g1,f));
  double gpu=(t[1]-t[0])/f; ck("same length as the command buffer",fabs(gpu-(c.GPUEndTime-c.GPUStartTime))<0.2*gpu+2e-4,F(@"%g %g",gpu,c.GPUEndTime-c.GPUStartTime));
  double fr=(double)(NSUInteger)[(id)d performSelector:NSSelectorFromString(@"getTimestampFrequency")]; ck("frequency",fabs(f-fr)<0.01*fr,F(@"%.0f %.0f",f,fr));
  uint64_t s=mach_absolute_time(); for(int i=0;i<1000;i++)[d sampleTimestamps:&c1 gpuTimestamp:&g1]; printf("sampleTimestamps %.2f us\n",(mach_absolute_time()-s)/1e6); }
}}

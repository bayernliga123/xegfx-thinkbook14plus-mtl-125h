#import "common.h"

#define PRIVATE_BUF (MTLResourceStorageModePrivate|MTLResourceHazardTrackingModeTracked)
static id<MTLHeap> smallHeap(void) {
    MTLSizeAndAlign a=[gpu heapBufferSizeAndAlignWithLength:65536 options:PRIVATE_BUF];
    REQUIRE(a.size && a.size<=4194304 && a.align,@"unexpected heap size %lu",(unsigned long)a.size);
    MTLHeapDescriptor *d=[MTLHeapDescriptor new];
    d.size=a.size;
    d.storageMode=MTLStorageModePrivate;
    d.hazardTrackingMode=MTLHazardTrackingModeTracked;
    id<MTLHeap> h=[gpu newHeapWithDescriptor:d];
    REQUIRE(h,@"heap unavailable");
    return h;
}
static void argument(BOOL direct,BOOL heap) {
    if(direct && gpu.argumentBuffersSupport!=MTLArgumentBuffersTier2) SKIP(@"tier 2 required");
    id<MTLFunction> f=fn(library(
        @"struct Args { device const uint *data [[id(0)]]; };"
         "kernel void k(device uint *out [[buffer(0)]],constant Args &a [[buffer(1)]],"
         "uint i [[thread_position_in_grid]]){out[i]=a.data[i]+i;}"),@"k");
    id<MTLHeap> h=heap?smallHeap():nil;
    __attribute__((objc_precise_lifetime)) Buf input=heap?
        [h newBufferWithLength:65536 options:PRIVATE_BUF]:buffer(256);
    REQUIRE(input,@"argument input allocation failed");
    Blit b=[cb blitCommandEncoder];
    [b fillBuffer:input range:NSMakeRange(0,256) value:0x2a];
    [b endEncoding];
    Buf argsBuffer=nil;
    if(direct) {
        MTLGPUAddress address=input.gpuAddress;
        REQUIRE(address,@"no GPU address");
        argsBuffer=bytes(&address,sizeof address);
    } else {
        id<MTLArgumentEncoder> encoder=[f newArgumentEncoderWithBufferIndex:1];
        REQUIRE(encoder && encoder.encodedLength,@"no argument encoder");
        argsBuffer=buffer(encoder.encodedLength);
        [encoder setArgumentBuffer:argsBuffer offset:0];
        [encoder setBuffer:input offset:0 atIndex:0];
    }
    Buf r=buffer(256);
    Compute e=[cb computeCommandEncoder];
    [e setComputePipelineState:computePSO(f)];
    [e setBuffer:r offset:0 atIndex:0];
    [e setBuffer:argsBuffer offset:0 atIndex:1];
    if(heap) [e useHeap:h];
    else [e useResource:input usage:MTLResourceUsageRead];
    dispatch(e,64);
    finish();
    for(int i=0;i<64;i++) equal(i,0,((uint32_t *)r.contents)[i],0x2a2a2a2a+i);
}
static void aliasHeap(void) {
    id<MTLHeap> h=smallHeap();
    for(int i=0;i<2;i++) {
        if(i) cb=[queue commandBuffer];
        Buf a=[h newBufferWithLength:65536 options:PRIVATE_BUF], r=buffer(65536);
        REQUIRE(cb && a,@"heap allocation %d failed",i);
        Blit e=[cb blitCommandEncoder];
        [e fillBuffer:a range:NSMakeRange(0,65536) value:0x15+i];
        [e copyFromBuffer:a sourceOffset:0 toBuffer:r destinationOffset:0 size:65536];
        [e endEncoding];
        finish();
        for(int j=0;j<65536;j++) equal(j,i,((uint8_t *)r.contents)[j],0x15+i);
        if(!i) {
            [a makeAliasable];
            REQUIRE(a.isAliasable,@"got non-aliasable after makeAliasable");
        }
    }
}
static void syncTest(int kind) {
    Buf a=[gpu newBufferWithLength:256 options:MTLResourceStorageModePrivate|MTLResourceHazardTrackingModeUntracked];
    Buf r=buffer(256);
    id<MTLFence> fence=kind==0?[gpu newFence]:nil;
    id<MTLSharedEvent> shared=kind==2?[gpu newSharedEvent]:nil;
    id<MTLEvent> event=kind==1?[gpu newEvent]:shared;
    REQUIRE(a && (kind?event!=nil:fence!=nil),@"sync resource unavailable");
    Blit b=[cb blitCommandEncoder];
    [b fillBuffer:a range:NSMakeRange(0,256) value:37];
    if(fence) [b updateFence:fence];
    [b endEncoding];
    if(event) {
        [cb encodeSignalEvent:event value:7];
        [cb encodeWaitForEvent:event value:7];
    }
    Compute e=kernel(@"kernel void k(device uint *out [[buffer(0)]],device const uint *in [[buffer(1)]],"
        "uint i [[thread_position_in_grid]]){out[i]=in[i]^i;}",r);
    if(fence) [e waitForFence:fence];
    [e setBuffer:a offset:0 atIndex:1];
    dispatch(e,64);
    finish();
    if(shared) equal(0,0,shared.signaledValue,7);
    for(int i=0;i<64;i++) equal(i,0,((uint32_t *)r.contents)[i],0x25252525^i);
}
static void cases(void) {
    test(@"argument-encoder",^{argument(NO,NO);});
    test(@"argument-tier2",^{argument(YES,NO);});
    test(@"use-heap",^{argument(NO,YES);});
    test(@"heap-alias",^{aliasHeap();});
    test(@"purgeable",^{
        Buf a=buffer(4096), b=buffer(4096);
        memset(a.contents,63,4096);
        equal(0,0,[a setPurgeableState:MTLPurgeableStateKeepCurrent],MTLPurgeableStateNonVolatile);
        [a setPurgeableState:MTLPurgeableStateVolatile];
        MTLPurgeableState before=[a setPurgeableState:MTLPurgeableStateNonVolatile];
        if(before==MTLPurgeableStateEmpty) memset(a.contents,63,4096);
        equal(1,0,[a setPurgeableState:MTLPurgeableStateKeepCurrent],MTLPurgeableStateNonVolatile);
        Blit e=[cb blitCommandEncoder];
        [e copyFromBuffer:a sourceOffset:0 toBuffer:b destinationOffset:0 size:4096];
        [e endEncoding];
        finish();
        for(int i=0;i<4096;i++) equal(i,0,((uint8_t *)b.contents)[i],63);
    });
    test(@"fence",^{syncTest(0);});
    test(@"event",^{syncTest(1);});
    test(@"shared-event",^{syncTest(2);});
    test(@"handlers",^{
        NSMutableArray *order=[NSMutableArray array];
        [cb addScheduledHandler:^(id<MTLCommandBuffer> b){
            (void)b;
            @synchronized(order) { [order addObject:@0]; }
        }];
        for(int i=1;i<=3;i++) [cb addCompletedHandler:^(id<MTLCommandBuffer> b){
            @synchronized(order) { [order addObject:b.status==MTLCommandBufferStatusCompleted?@(i):@(-1)]; }
        }];
        Blit e=[cb blitCommandEncoder];
        [e fillBuffer:buffer(256) range:NSMakeRange(0,256) value:17];
        [e endEncoding];
        finish();
        @synchronized(order) {
            NSArray *expected=@[@0,@1,@2,@3];
            REQUIRE([order isEqual:expected],@"got %@ want %@",order,expected);
        }
    });
    test(@"in-flight",^{
        NSMutableArray<id<MTLCommandBuffer>> *batch=[NSMutableArray array];
        Buf r=buffer(32*256);
        for(int i=0;i<32;i++) {
            id<MTLCommandBuffer> b=i?[queue commandBuffer]:cb;
            REQUIRE(b,@"command buffer %d unavailable",i);
            Blit e=[b blitCommandEncoder];
            [e fillBuffer:r range:NSMakeRange(256*i,256) value:i+1];
            [e endEncoding];
            [batch addObject:b];
            [b commit];
        }
        for(id<MTLCommandBuffer> b in batch) [b waitUntilCompleted];
        for(id<MTLCommandBuffer> b in batch) checkCB(b);
        for(int i=0;i<32*256;i++) equal(i%256,i/256,((uint8_t *)r.contents)[i],i/256+1);
    });
}

#import "common.h"

typedef id<MTLCommandBuffer> Command;

static void workers(void (^body)(int)) {
    NSMutableArray<NSException *> *errors=[NSMutableArray array];
    dispatch_group_t group=dispatch_group_create();
    for(int i=0;i<4;i++) dispatch_group_async(group,dispatch_get_global_queue(QOS_CLASS_DEFAULT,0),^{
        @autoreleasepool {
            @try { body(i); }
            @catch(NSException *error) {
                @synchronized(errors) { [errors addObject:error]; }
            }
        }
    });
    dispatch_group_wait(group,DISPATCH_TIME_FOREVER);
    if(errors.count) @throw errors.firstObject;
}
static void drain(NSArray<Command> *batch) {
    for(Command b in batch) [b waitUntilCompleted];
    for(Command b in batch) checkCB(b);
}
static void concurrent(BOOL ownQueue,BOOL churn) {
    CP ps=computePSO(fn(library(
        @"kernel void k(device uint *out [[buffer(0)]],device const uint *in [[buffer(1)]],"
         "constant uint &tag [[buffer(2)]],uint i [[thread_position_in_grid]]){"
         "out[i]=(in[i]^tag)+3*i;}"),@"k"));
    Buf shared=buffer(256);
    Blit init=[cb blitCommandEncoder];
    [init fillBuffer:shared range:NSMakeRange(0,256) value:0x51];
    [init endEncoding];
    finish();
    workers(^(int worker){
        id<MTLCommandQueue> q=ownQueue?[gpu newCommandQueue]:queue;
        REQUIRE(q,@"worker %d has no queue",worker);
        Buf r=buffer(12*256);
        NSMutableArray<Command> *batch=[NSMutableArray array];
        for(int j=0;j<12;j++) @autoreleasepool {
            Command b=[q commandBuffer];
            REQUIRE(b,@"worker %d missing buffer %d",worker,j);
            uint32_t tag=1000*(worker+1)+j;
            Compute e=[b computeCommandEncoder];
            REQUIRE(e,@"missing compute encoder");
            [e setComputePipelineState:ps];
            [e setBuffer:r offset:256*j atIndex:0];
            [e setBuffer:shared offset:0 atIndex:1];
            if(churn) [e setBuffer:bytes(&tag,4) offset:0 atIndex:2];
            else [e setBytes:&tag length:4 atIndex:2];
            [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
            [e endEncoding];
            [batch addObject:b];
            [b commit];
        }
        drain(batch);
        for(int j=0;j<12;j++) for(int i=0;i<64;i++) {
            uint32_t tag=1000*(worker+1)+j;
            equal(i,worker*12+j,((uint32_t *)r.contents)[64*j+i],(0x51515151u^tag)+3*i);
        }
    });
}
// Every buffer snapshots the previous writer, then publishes its own token.
// Callback scheduling across buffers need not match queue execution order.
static void ordered(id<MTLCommandQueue> q,int count,int seed,BOOL reserve,BOOL reverse) {
    REQUIRE(q,@"missing queue");
    Buf token=buffer(256),snapshots=buffer(count*256);
    memset(token.contents,seed,256);
    NSMutableArray<Command> *batch=[NSMutableArray array];
    NSCountedSet *completed=[NSCountedSet set];
    for(int i=0;i<count;i++) @autoreleasepool {
        Command b=[q commandBuffer];
        REQUIRE(b,@"missing command buffer %d",i);
        Blit e=[b blitCommandEncoder];
        REQUIRE(e,@"missing blit encoder %d",i);
        [e copyFromBuffer:token sourceOffset:0 toBuffer:snapshots destinationOffset:256*i size:256];
        [e endEncoding];
        e=[b blitCommandEncoder];
        REQUIRE(e,@"missing token encoder %d",i);
        [e fillBuffer:token range:NSMakeRange(0,256) value:seed+i+1];
        [e endEncoding];
        [b addCompletedHandler:^(Command done){
            @autoreleasepool {
                @synchronized(completed) {
                    [completed addObject:done.status==MTLCommandBufferStatusCompleted && !done.error?@(i):@(-1)];
                }
            }
        }];
        [batch addObject:b];
        if(reserve) [b enqueue];
        else [b commit];
    }
    if(reserve) for(int i=0;i<count;i++) [batch[reverse?count-1-i:i] commit];
    drain(batch);
    @synchronized(completed) {
        equal(0,0,[completed countForObject:@(-1)],0);
        for(int i=0;i<count;i++) equal(i,0,[completed countForObject:@(i)],1);
    }
    for(int i=0;i<count*256;i++)
        equal(i%256,i/256,((uint8_t *)snapshots.contents)[i],seed+i/256);
    for(int i=0;i<256;i++) equal(i,count,((uint8_t *)token.contents)[i],seed+count);
}
static void cases(void) {
    test(@"shared-queue",^{concurrent(NO,NO);});
    test(@"worker-queues",^{concurrent(YES,NO);});
    test(@"shared-queue-churn",^{concurrent(NO,YES);});
    test(@"worker-queues-churn",^{concurrent(YES,YES);});
    test(@"per-queue-order",^{
        finish();
        workers(^(int i){ordered([gpu newCommandQueue],12,32*i+1,YES,YES);});
    });
    test(@"reserve-200",^{
        finish();
        ordered([gpu newCommandQueueWithMaxCommandBufferCount:200],200,11,YES,NO);
    });
    test(@"limit-8-submit-200",^{
        finish();
        ordered([gpu newCommandQueueWithMaxCommandBufferCount:8],200,17,NO,NO);
    });
}

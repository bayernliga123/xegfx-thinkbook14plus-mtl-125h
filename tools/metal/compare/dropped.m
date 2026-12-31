#import "check.h"
#include <spawn.h>
#include <sys/wait.h>
#include <crt_externs.h>

// Keep exceptional lifetime probes in children. A driver abort must not hide later answers.
static void probe(const char *kind) {
    __block id<MTLCommandQueue> q = [device newCommandQueueWithMaxCommandBufferCount:1];
    __block id<MTLCommandBuffer> saved;
    __block int seen = 0;
    BOOL sched = !strcmp(kind,"add-scheduled"), complete = !strcmp(kind,"add-completed");
    @try {
        @autoreleasepool {
            id<MTLCommandBuffer> b = [q commandBuffer];
            [b addScheduledHandler:^(id<MTLCommandBuffer> x) {
                seen = seen*10+1;
                if (sched) [x addScheduledHandler:^(id<MTLCommandBuffer> __unused y) { seen = seen*10+5; }];
                if (!strcmp(kind,"add-between")) [x addCompletedHandler:^(id<MTLCommandBuffer> __unused y) { seen = seen*10+6; }];
            }];
            [b addScheduledHandler:^(id<MTLCommandBuffer> __unused x) { seen = seen*10+2; }];
            [b addCompletedHandler:^(id<MTLCommandBuffer> x) {
                seen = seen*10+3;
                if (complete) [x addCompletedHandler:^(id<MTLCommandBuffer> __unused y) { seen = seen*10+7; }];
                if (!strcmp(kind,"keep")) saved = x;
                if (!strcmp(kind,"release-queue")) q = nil;
                if (!strcmp(kind,"commit-dropped")) [x commit];
            }];
            [b addCompletedHandler:^(id<MTLCommandBuffer> __unused x) { seen = seen*10+4; }];
            if (!strcmp(kind,"dump")) {
                MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:8 height:8 mipmapped:NO];
                d.storageMode = MTLStorageModePrivate;
                d.usage = MTLTextureUsageRenderTarget;
                MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new];
                r.colorAttachments[0].texture = [device newTextureWithDescriptor:d];
                r.colorAttachments[0].loadAction = MTLLoadActionClear;
                r.colorAttachments[0].storeAction = MTLStoreActionStore;
                id<MTLRenderCommandEncoder> e = [b renderCommandEncoderWithDescriptor:r];
                [e pushDebugGroup:@"drop-probe"];
                [e popDebugGroup];
                [e endEncoding];
            }
            if (!strcmp(kind,"open-encoder")) (void)[b blitCommandEncoder];
            if (!strcmp(kind,"enqueued")) [b enqueue];
        }
        if (!strcmp(kind,"dump")) usleep(100000);
        long status = saved ? (long)saved.status : -1L;
        saved = nil;
        printf("ask  %s: order %d, kept status %ld, queue held %d\n",kind,seen,status,q!=nil);
    } @catch (NSException *ex) {
        printf("ask  %s: %s after %d\n",kind,ex.name.UTF8String,seen);
    }
}

static void capacity(void) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block int created = 0;
    __block _Atomic int scheduled = 0, completed = 0, nested = 0;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT,0), ^{
        @autoreleasepool {
            id<MTLCommandQueue> q = [device newCommandQueueWithMaxCommandBufferCount:1];
            for (int i=0; i<1000; i++) @autoreleasepool {
                id<MTLCommandBuffer> b = i%2 ? [q commandBufferWithUnretainedReferences] : [q commandBuffer];
                if (!b) break;
                created++;
                [b addScheduledHandler:^(id<MTLCommandBuffer> __unused x) { scheduled++; }];
                [b addCompletedHandler:^(id<MTLCommandBuffer> __unused x) { completed++; }];
            }
            @autoreleasepool {
                id<MTLCommandBuffer> b = [q commandBuffer];
                [b addCompletedHandler:^(id<MTLCommandBuffer> x) {
                    id<MTLCommandBuffer> next = [x.commandQueue commandBuffer];
                    if (next && submit(next)) nested++;
                }];
            }
            dispatch_semaphore_signal(done);
        }
    });
    if (dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC))) {
        ask(@"capacity 1",@"timeout during drops or reentry"); return;
    }
    check(@"capacity 1 allocations",created,1000);
    ask(@"1000 drops alternating unretained",[NSString stringWithFormat:@"%d scheduled, %d completed",(int)scheduled,(int)completed]);
    ask(@"same queue committed from completion",[NSString stringWithFormat:@"%d finished",(int)nested]);
}

int main(int argc, char **argv) { @autoreleasepool {
    if (!start()) return finish();
    if (argc==2) { alarm(1); probe(argv[1]); return 0; }
    capacity();
    const char *kinds[] = {"add-scheduled","add-completed","add-between","release-queue","enqueued","keep","open-encoder","commit-dropped","dump"};
    for (size_t i=0; i<sizeof kinds/sizeof *kinds; i++) {
        pid_t pid;
        char *args[] = {argv[0],(char *)kinds[i],NULL};
        int status;
        if (posix_spawnp(&pid,argv[0],NULL,NULL,args,*_NSGetEnviron()) || waitpid(pid,&status,0)<0)
            ask(@(kinds[i]),@"child unavailable");
        else if (WIFSIGNALED(status)) ask(@(kinds[i]),[NSString stringWithFormat:@"signal %d",WTERMSIG(status)]);
        else if (WEXITSTATUS(status)) ask(@(kinds[i]),@"child failed");
        else cases++;
    }
    return finish();
} }

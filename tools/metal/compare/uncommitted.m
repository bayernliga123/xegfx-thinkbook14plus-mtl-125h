// uncommitted: handlers of a command buffer that is released without commit. When, on which thread and in which order are they called?
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <pthread.h>
static char seen[64]; static _Atomic int n, inside, during, sameThread; static pthread_t me; static dispatch_semaphore_t done;
static void note(char c, id<MTLCommandBuffer> b) { if (n < 63) seen[n] = c; n++; during += inside; sameThread += pthread_equal(pthread_self(), me) != 0; if (b.status != MTLCommandBufferStatusNotEnqueued) seen[62] = '0' + (int)b.status; dispatch_semaphore_signal(done); }
int main(void) { me = pthread_self(); done = dispatch_semaphore_create(0); id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; const char *name[] = {"empty", "encoded", "encoder still open", "enqueued", "unretained", "only scheduled", "only completed"};
  for (int k = 0; k < 7; k++) if (k != 2)   /* Apple: an encoder may not be released before endEncoding */ { memset(seen, 0, sizeof seen); n = during = sameThread = 0; int want = k < 5 ? 4 : 2; @autoreleasepool { id<MTLCommandBuffer> b = k == 4 ? [q commandBufferWithUnretainedReferences] : [q commandBuffer];
      if (k != 6) { [b addScheduledHandler:^(id<MTLCommandBuffer> x) { note('S', x); }]; [b addScheduledHandler:^(id<MTLCommandBuffer> x) { note('T', x); }]; } if (k != 5) { [b addCompletedHandler:^(id<MTLCommandBuffer> x) { note('C', x); }]; [b addCompletedHandler:^(id<MTLCommandBuffer> x) { note('D', x); }]; }
      if (k == 1 || k == 2) { id<MTLBuffer> z = [d newBufferWithLength:256 options:0]; id<MTLBlitCommandEncoder> e = [b blitCommandEncoder]; [e fillBuffer:z range:NSMakeRange(0, 256) value:1]; if (k == 1) [e endEncoding]; } if (k == 3) [b enqueue]; inside = 1; } inside = 0;
    int got = 0; for (int i = 0; i < want; i++) got += !dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2)); usleep(20000); printf("INFO %s | order %s, %d of %d called, %d before the release returned, %d on the same thread, last status %c\n", name[k], seen[0] ? seen : "none", got, want, during, sameThread, seen[62] ?: '0'); fflush(stdout);
    if (k == 3) { id<MTLCommandBuffer> b = [q commandBuffer]; [b addCompletedHandler:^(id<MTLCommandBuffer> x) { dispatch_semaphore_signal(done); }]; [b commit]; printf("INFO a later buffer of the queue %s\n", dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) ? "is stuck behind it" : "completes"); q = [d newCommandQueue]; } }
  puts("DONE"); }

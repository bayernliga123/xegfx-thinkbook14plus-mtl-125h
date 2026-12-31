#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <unistd.h>

enum { Trials = 20 };
static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLComputePipelineState> pipeline;
static id<MTLBuffer> tag;
static uint32_t loops = 20000;
static double deadline;

static BOOL more(int i) { return i < Trials && CACurrentMediaTime() < deadline; }

static void busy(id<MTLCommandBuffer> cb) {
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:pipeline];
    [e setBuffer:tag offset:0 atIndex:0];
    [e setBytes:&loops length:sizeof loops atIndex:1];
    [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
    [e endEncoding];
}

static BOOL setup(void) {
    alarm(57);
    setlinebuf(stdout);
    deadline = CACurrentMediaTime() + 17;
    device = MTLCreateSystemDefaultDevice() ?: MTLCopyAllDevices().firstObject;
    queue = [device newCommandQueue];
    tag = [device newBufferWithLength:256 options:MTLResourceStorageModeShared];
    // surface_lock.m's bounded xorshift. The final blit can depend on this word.
    NSString *source = @"#include <metal_stdlib>\nusing namespace metal;\n"
        "kernel void busy(device uint *out [[buffer(0)]], constant uint &n [[buffer(1)]]) {"
        "uint x=n|1u; for(uint i=0;i<n;i++){x^=x<<13;x^=x>>17;x^=x<<5;}"
        "out[0]=x ? 0x55555555u : 0u;}";
    id<MTLLibrary> lib = [device newLibraryWithSource:source options:nil error:NULL];
    id<MTLFunction> fn = [lib newFunctionWithName:@"busy"];
    if (fn) pipeline = [device newComputePipelineStateWithFunction:fn error:NULL];
    if (!queue || !tag || !pipeline) return NO;
    for (int i = 0; i < 14 && more(i); i++) @autoreleasepool {
        double best = INFINITY;
        for (int j = 0; j < 3; j++) {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            busy(cb);
            double start = CACurrentMediaTime();
            [cb commit];
            [cb waitUntilCompleted];
            if (cb.status != MTLCommandBufferStatusCompleted ||
                *(uint32_t *)tag.contents != 0x55555555) return NO;
            double wall = CACurrentMediaTime() - start, gpu = cb.GPUEndTime - cb.GPUStartTime;
            best = fmin(best, gpu > 1e-6 && gpu < wall * 1.5 + .001 ? gpu : wall);
        }
        if (best >= .012 && best <= .018) break;
        loops = fmin(2e9, fmax(100, loops * fmin(6, fmax(.1, .015 / fmax(best, 1e-6)))));
    }
    return YES;
}

// Uppercase = first queue, lowercase = second. S/T scheduled, C/D completed,
// W wait returned, N notification, V CPU event wait returned. Snapshot order
// is the order observers acquire the lock, not a claim about GPU timestamps.
typedef void (^Record)(char, id<MTLCommandBuffer>);

static void handlers(id<MTLCommandBuffer> cb, BOOL second, Record record) {
    [cb addScheduledHandler:^(id<MTLCommandBuffer> c) { record(second ? 's' : 'S', c); }];
    [cb addScheduledHandler:^(id<MTLCommandBuffer> c) { record(second ? 't' : 'T', c); }];
    [cb addCompletedHandler:^(id<MTLCommandBuffer> c) { record(second ? 'c' : 'C', c); }];
    [cb addCompletedHandler:^(id<MTLCommandBuffer> c) { record(second ? 'd' : 'D', c); }];
}

static NSString *histogram(NSCountedSet *set) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *s in [set.allObjects sortedArrayUsingSelector:@selector(compare:)])
        [parts addObject:[NSString stringWithFormat:@"%@=%lu", s, (unsigned long)[set countForObject:s]]];
    return [parts componentsJoinedByString:@","];
}

typedef enum { Single, Two, Empty, Dropped } Mode;
static void observe(Mode mode, const char *name) {
    id<MTLCommandQueue> other = [device newCommandQueue];
    MTLSharedEventListener *listener = [MTLSharedEventListener new];
    NSCountedSet *orders = [NSCountedSet new], *states = [NSCountedSet new];
    int n = 0, overlap = 0, missing = 0;
    double lastStart = 0, lastEnd = 0;
    for (int i = 0; more(i); i++) @autoreleasepool {
        BOOL signals = mode == Single || mode == Two;
        id<MTLSharedEvent> event = signals ? [device newSharedEvent] : nil;
        if ((signals && (!event || !listener)) || (mode == Two && !other)) break;
        NSMutableString *sequence = [NSMutableString string];
        NSMutableArray *samples = [NSMutableArray array];
        __block double cStart = 0, cEnd = 0;
        Record record = ^(char label, id<MTLCommandBuffer> c) {
            @synchronized (sequence) {
                uint64_t value = event.signaledValue;
                unsigned long status = c.status;
                double start = c.GPUStartTime, end = c.GPUEndTime;
                NSError *error = c.error;
                [sequence appendFormat:@"%c", label];
                [samples addObject:[NSString stringWithFormat:@"%c:%lu/%d%d/%ld/%llu",
                    label, status, start > 0, end > 0, (long)error.code, value]];
                if (label == 'C') { cStart = start; cEnd = end; }
            }
        };
        if (mode == Dropped) {
            __weak id<MTLCommandBuffer> weak;
            @autoreleasepool {
                id<MTLCommandBuffer> unsubmitted = [queue commandBuffer];
                if (!unsubmitted) break;
                weak = unsubmitted;
                handlers(unsubmitted, NO, record);
            }
            // Bound the observation window by a different, completed submission.
            id<MTLCommandBuffer> drain = [queue commandBuffer];
            busy(drain);
            [drain commit];
            [drain waitUntilScheduled];
            BOOL live = drain.status == MTLCommandBufferStatusScheduled;
            [drain waitUntilCompleted];
            if (weak || !live || drain.status != MTLCommandBufferStatusCompleted) continue;
        } else {
            id<MTLCommandBuffer> a = [queue commandBuffer];
            id<MTLCommandBuffer> b = mode == Two ? [other commandBuffer] : nil;
            if (!a || (mode == Two && !b)) break;
            handlers(a, NO, record);
            if (b) {
                handlers(b, YES, record);
                id<MTLBuffer> scratch = [device newBufferWithLength:256 options:MTLResourceStorageModePrivate];
                if (!scratch) break;
                id<MTLBlitCommandEncoder> blit = [b blitCommandEncoder];
                [blit fillBuffer:scratch range:NSMakeRange(0,256) value:1];
                [blit endEncoding];
            }
            dispatch_group_t group = dispatch_group_create();
            dispatch_queue_t workers = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
            if (signals) {
                busy(a);
                [a encodeSignalEvent:event value:1];
                dispatch_group_enter(group);
                [event notifyListener:listener atValue:1 block:^(id<MTLSharedEvent> e, uint64_t v) {
                    (void)e; (void)v;
                    record('N', a);
                    dispatch_group_leave(group);
                }];
                dispatch_group_async(group, workers, ^{
                    if ([event waitUntilSignaledValue:1 timeoutMS:250]) record('V', a);
                });
            }
            [a commit];
            if (b) {
                [b commit];
                dispatch_group_async(group, workers, ^{ [b waitUntilCompleted]; record('w', b); });
            }
            [a waitUntilScheduled];
            BOOL live = a.status == MTLCommandBufferStatusScheduled;
            [a waitUntilCompleted];
            record('W', a);
            if (dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, 350*NSEC_PER_MSEC))) {
                missing++;
                [b waitUntilCompleted];
            }
            if (signals && !live && a.status != MTLCommandBufferStatusError) continue;
            overlap += live;
        }
        @synchronized (sequence) {
            lastStart = cStart; lastEnd = cEnd;
            n++;
            [orders addObject:sequence.length ? [sequence copy] : @"none"];
            for (NSString *s in samples) [states addObject:s];
        }
    }
    printf("%s order.%s %s | n=%d scheduled=%d timeout=%d orders=%s "
           "observer:status/startEnd/error/event=%s | lastC=%.9f,%.9f\n",
           n ? "INFO" : "SKIP", name, orders.count > 1 ? "varies" :
           n ? [[orders anyObject] UTF8String] : "unobserved", n, overlap, missing,
           histogram(orders).UTF8String, histogram(states).UTF8String, lastStart, lastEnd);
}

int main(void) { @autoreleasepool {
    if (!setup()) { puts("SKIP order.setup | 0"); return 0; }
    observe(Single, "single");
    observe(Two, "two-queues");
    observe(Empty, "no-encoders");
    observe(Dropped, "uncommitted");
    return 0;
} }

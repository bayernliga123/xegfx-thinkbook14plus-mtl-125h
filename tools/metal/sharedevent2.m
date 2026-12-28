// One shared event in two processes: the mach port of its handle goes to a child, both sides signal from the CPU and from command buffers.
// Then in one process: waits that began before the event had a handle, notifications that outlive the event, and mach ports that must not pile up.
// xcrun clang -fobjc-arc sharedevent2.m -o sharedevent2 -framework Foundation -framework Metal
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <mach/mach.h>
#include <spawn.h>
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>
@interface MTLSharedEventHandle (Port) - (unsigned int)eventPort; @end
@protocol PortDevice - (id<MTLSharedEvent>)newSharedEventWithMachPort:(unsigned int)port; @end
extern char **environ;
static int checks, bad;
static void expect(const char *who, const char *what, uint64_t got, uint64_t want) { checks++; if (got != want) { bad++; printf("BAD %s %s: got %llu want %llu\n", who, what, got, want); } }
static BOOL reach(id<MTLSharedEvent> e, uint64_t v) { return [e waitUntilSignaledValue:v timeoutMS:8000]; }
static BOOL fires(dispatch_semaphore_t s) { return dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC)) == 0; }
static unsigned ports(void) {
    mach_port_name_array_t n; mach_port_type_array_t t; mach_msg_type_number_t a = 0, b = 0;
    if (mach_port_names(mach_task_self(), &n, &a, &t, &b)) return 0;
    vm_deallocate(mach_task_self(), (vm_address_t)n, a * sizeof *n); vm_deallocate(mach_task_self(), (vm_address_t)t, b * sizeof *t);
    return a;
}
static void oneProcess(id<MTLDevice> dev, id<MTLCommandQueue> q) {
    MTLSharedEventListener *l = [MTLSharedEventListener new];
    // everything that waits before there is a handle is reached by a signal of the twin, which stands for another process
    id<MTLSharedEvent> e = [dev newSharedEvent];
    dispatch_semaphore_t told = dispatch_semaphore_create(0), waited = dispatch_semaphore_create(0);
    __block uint64_t value = 0; __block BOOL same = NO, ok = NO;
    __unsafe_unretained id mine = e;
    [e notifyListener:l atValue:2 block:^(id<MTLSharedEvent> ev, uint64_t v) { value = v; same = ev == mine; dispatch_semaphore_signal(told); }];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ ok = [e waitUntilSignaledValue:2 timeoutMS:8000]; dispatch_semaphore_signal(waited); });
    id<MTLCommandBuffer> c = [q commandBuffer]; [c encodeWaitForEvent:e value:2]; [c encodeSignalEvent:e value:3]; [c commit];
    [NSThread sleepForTimeInterval:0.05];
    id<MTLSharedEvent> twin = [dev newSharedEventWithHandle:[e newSharedEventHandle]];
    expect("handle later", "a wait of 0 ms before the signal", [twin waitUntilSignaledValue:2 timeoutMS:0], 0);
    twin.signaledValue = 2;
    expect("handle later", "a wait of 0 ms after the signal", [e waitUntilSignaledValue:2 timeoutMS:0], 1);
    expect("handle later", "notification", fires(told), 1);
    expect("handle later", "notified with the same event", same, 1);
    expect("handle later", "notified value reached", value >= 2, 1);
    expect("handle later", "CPU wait ended", fires(waited), 1);
    expect("handle later", "CPU wait succeeded", ok, 1);
    [c waitUntilCompleted];
    expect("handle later", "command buffer", c.status, MTLCommandBufferStatusCompleted);
    expect("handle later", "twin sees the GPU's signal", reach(twin, 3), 1);
    // notifications at several values, asked for in any order, on an event that the app has let go
    dispatch_semaphore_t each = dispatch_semaphore_create(0);
    id<MTLSharedEvent> other;
    @autoreleasepool {
        id<MTLSharedEvent> gone = [dev newSharedEvent];
        other = [dev newSharedEventWithHandle:[gone newSharedEventHandle]];
        for (NSNumber *v in @[@7, @2, @5]) [gone notifyListener:l atValue:v.unsignedLongLongValue block:^(id<MTLSharedEvent> ev, uint64_t got) { if (got >= v.unsignedLongLongValue) dispatch_semaphore_signal(each); }];
    }
    other.signaledValue = 1;
    expect("let go", "nothing before its value", dispatch_semaphore_wait(each, dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC)) != 0, 1);
    other.signaledValue = 2; expect("let go", "first", fires(each), 1);
    expect("let go", "only the first", dispatch_semaphore_wait(each, dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC)) != 0, 1);
    other.signaledValue = 7; expect("let go", "second", fires(each), 1); expect("let go", "third", fires(each), 1);
    // no port may stay behind an event that is done, whether somebody waited for it or not
    unsigned before = 0;
    for (int i = 0; i < 330; i++) @autoreleasepool {
        if (i == 30) { [NSThread sleepForTimeInterval:0.2]; before = ports(); }
        id<MTLSharedEvent> a = [dev newSharedEvent], b = [dev newSharedEventWithHandle:[a newSharedEventHandle]];
        a.signaledValue = 1;
        if (i % 3 == 1) { dispatch_semaphore_t s = dispatch_semaphore_create(0); [b notifyListener:l atValue:2 block:^(id<MTLSharedEvent> ev, uint64_t v) { dispatch_semaphore_signal(s); }]; a.signaledValue = 2; if (!fires(s)) bad++; }
        if (i % 3 == 2 && [b waitUntilSignaledValue:9 timeoutMS:1]) bad++;
    }
    [NSThread sleepForTimeInterval:0.3];
    const unsigned after = ports();
    if (after > before + 10) printf("ports %u -> %u\n", before, after);
    expect("300 events", "mach ports left behind", after > before + 10, 0);
}
int main(int argc, char **argv) { @autoreleasepool {
    alarm(55);
    char *driver = getenv("CHILD_DRIVER"); if (driver) setenv("NVMTL_PREWARM_DRIVER_BIN", driver, 1);   // the test loader drops it after use
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue];
    if (argc > 1) {   // child
        mach_port_array_t given = NULL; mach_msg_type_number_t n = 0;
        mach_ports_lookup(mach_task_self(), &given, &n);
        id<MTLSharedEvent> e = n && given[0] ? [(id<PortDevice>)dev newSharedEventWithMachPort:given[0]] : nil;
        expect("child", "event from port", e != nil, 1);
        expect("child", "value set before it existed", e.signaledValue, 3);
        dispatch_semaphore_t seen = dispatch_semaphore_create(0);
        [e notifyListener:[MTLSharedEventListener new] atValue:5 block:^(id<MTLSharedEvent> ev, uint64_t v) { dispatch_semaphore_signal(seen); }];
        e.signaledValue = 4;
        expect("child", "notification for the parent's signal", fires(seen), 1);
        id<MTLCommandBuffer> c = [q commandBuffer];   // GPU work that waits for the parent and answers it
        [c encodeWaitForEvent:e value:6]; [c encodeSignalEvent:e value:7]; [c commit]; [c waitUntilCompleted];
        expect("child", "command buffer", c.status, MTLCommandBufferStatusCompleted);
        expect("child", "last value", reach(e, 9), 1);
        return bad != 0;
    }
    id<MTLSharedEvent> e = [dev newSharedEvent]; e.signaledValue = 3;
    MTLSharedEventHandle *h = [e newSharedEventHandle];
    expect("parent", "handle", h != nil, 1);
    id<MTLSharedEvent> twin = h ? [dev newSharedEventWithHandle:h] : nil;
    expect("parent", "event from its own handle", twin.signaledValue, 3);
    mach_port_t port = h.eventPort; mach_ports_register(mach_task_self(), &port, 1);
    pid_t pid = 0; char *args[] = { argv[0], "child", NULL }; posix_spawn(&pid, argv[0], NULL, NULL, args, environ);
    expect("parent", "child's CPU signal", reach(e, 4), 1);
    id<MTLCommandBuffer> c = [q commandBuffer];
    [c encodeSignalEvent:e value:5]; [c encodeSignalEvent:e value:6]; [c encodeWaitForEvent:e value:7]; [c encodeSignalEvent:e value:9];
    [c commit]; [c waitUntilCompleted];
    expect("parent", "command buffer", c.status, MTLCommandBufferStatusCompleted);
    expect("parent", "twin sees the end", reach(twin, 9), 1);
    int st = -1; waitpid(pid, &st, 0); expect("parent", "child exit", st, 0);
    oneProcess(dev, q);
    printf("%d checks, %d bad\n", checks, bad); return bad != 0;
} }

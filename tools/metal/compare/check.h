#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <unistd.h>

static int cases, failures;
static id<MTLDevice> device;
static id<MTLCommandQueue> queue;

static BOOL start(void) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    alarm(200);
    device = MTLCreateSystemDefaultDevice();
    queue = [device newCommandQueue];
    if (!queue) { puts("ask  Metal: no device or queue"); cases++; }
    return queue != nil;
}
static int finish(void) {
    printf("DONE %d cases, %d FAIL\n", cases, failures);
    return failures != 0;
}
static void check(NSString *name, long got, long expected) {
    cases++;
    if (got == expected) printf("ok   %s\n", name.UTF8String);
    else {
        printf("FAIL %s: got %ld, expected %ld\n", name.UTF8String, got, expected);
        failures++;
    }
}
static void ask(NSString *name, NSString *value) {
    cases++;
    NSString *line = [[value componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
    printf("ask  %s: %s\n", name.UTF8String, line.UTF8String ?: "unavailable");
}
static inline BOOL submit(id<MTLCommandBuffer> c) {
    [c commit];
    [c waitUntilCompleted];
    return c.status == MTLCommandBufferStatusCompleted;
}

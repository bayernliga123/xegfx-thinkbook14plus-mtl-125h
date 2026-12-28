// GPUStartTime and GPUEndTime of a finished command buffer without a usable pair of GPU and host clocks (run it twice: as it is, and with the argument "off", which switches the pair off after the driver has loaded: a release driver forgets the variable while it loads): between commit and completion, never 0.
#import <Metal/Metal.h>
#include <time.h>
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
int main(int argc, char **argv) { @autoreleasepool {
  int fails = 0;
  {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); if (argc > 1) setenv("NVMTL_GPU_TIMING", "0", 1); id<MTLCommandQueue> q = [d newCommandQueue]; id<MTLBuffer> b = [d newBufferWithLength:1 << 20 options:0]; int zero = 0, out = 0;
    for (int i = 0; i < 20; i++) { double a = now(); id<MTLCommandBuffer> c = [q commandBuffer]; if (i % 4) { id<MTLBlitCommandEncoder> e = [c blitCommandEncoder]; [e fillBuffer:b range:NSMakeRange(0, b.length) value:i]; [e endEncoding]; } [c commit]; [c waitUntilCompleted]; double z = now();
      if (!(c.GPUStartTime > 0) || !(c.GPUEndTime > 0)) zero++; else if (c.GPUStartTime < a - 0.003 || c.GPUEndTime > z + 0.003 || c.GPUEndTime < c.GPUStartTime) out++; }
    const char *w = argc > 1 ? "without a clock pair" : "with the clock"; printf("%s %s: %d of 20 are zero\n%s %s: %d outside commit to completion\n", zero ? "FAIL" : "PASS", w, zero, out ? "FAIL" : "PASS", w, out); fails += zero + out; }
  return fails != 0; } }

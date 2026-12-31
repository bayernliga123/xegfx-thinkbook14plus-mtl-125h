// fatom: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    NSString *s = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "kernel void one(device atomic_float *p [[buffer(0)]], device float *o [[buffer(1)]]) { atomic_store_explicit(p, 1.25f, memory_order_relaxed);"
    " o[0]=atomic_fetch_add_explicit(p, 0.5f, memory_order_relaxed); o[1]=atomic_load_explicit(p, memory_order_relaxed);"
    " o[2]=atomic_exchange_explicit(p, -3.0f, memory_order_relaxed); float x=5.0f; o[3]=atomic_compare_exchange_weak_explicit(p,&x,7.0f,memory_order_relaxed,memory_order_relaxed); o[4]=x;"
    " x=-3.0f; bool ok=false; for(int k=0;k<8&&!ok;k++){ x=-3.0f; ok=atomic_compare_exchange_weak_explicit(p,&x,7.0f,memory_order_relaxed,memory_order_relaxed);} o[5]=ok; o[6]=atomic_load_explicit(p,memory_order_relaxed);"
    " atomic_fetch_sub_explicit(p, 2.0f, memory_order_relaxed); o[7]=atomic_load_explicit(p,memory_order_relaxed); }\n"
    // 256 threads: add by compare-exchange in p[0], maximum in p[1], fetch_add in p[2]
    "kernel void many(device atomic_float *p [[buffer(0)]], uint i [[thread_position_in_grid]]) {"
    " float x=atomic_load_explicit(p,memory_order_relaxed); while(!atomic_compare_exchange_weak_explicit(p,&x,x+1.0f,memory_order_relaxed,memory_order_relaxed)) {}"
    " float v=float((i*37)&255); x=atomic_load_explicit(p+1,memory_order_relaxed); while(x<v && !atomic_compare_exchange_weak_explicit(p+1,&x,v,memory_order_relaxed,memory_order_relaxed)) {}"
    " atomic_fetch_add_explicit(p+2, 0.25f, memory_order_relaxed); }\n";
    id<MTLLibrary> l = [d newLibraryWithSource:s options:nil error:&e]; if (!l) { printf("FAIL library %s\n", e.localizedDescription.UTF8String); return 1; }
    float w1[8] = {1.25f,1.75f,1.75f,0,-3,1,7,5}, w2[3] = {256,255,64};
    for (int k = 0; k < 2; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:k ? @"many" : @"one"] error:&e];
        if (!p) { printf("FAIL %s pipeline %s\n", k ? "many" : "one", e.localizedDescription.UTF8String); bad++; continue; }
        id<MTLBuffer> a = [d newBufferWithLength:64 options:0], o = [d newBufferWithLength:64 options:0]; memset(a.contents, 0, 64); memset(o.contents, 0xff, 64);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:p]; [c setBuffer:a offset:0 atIndex:0]; [c setBuffer:o offset:0 atIndex:1];
        [c dispatchThreads:MTLSizeMake(k ? 256 : 1,1,1) threadsPerThreadgroup:MTLSizeMake(k ? 32 : 1,1,1)]; [c endEncoding]; [cb commit]; [cb waitUntilCompleted];
        float *r = (float *)(k ? a : o).contents, *w = k ? w2 : w1;
        for (int j = 0; j < (k ? 3 : 8); j++) { int ok = r[j] == w[j]; n++; bad += !ok; printf("%s %s %d: got %g want %g\n", ok ? "PASS" : "FAIL", k ? "many" : "one", j, r[j], w[j]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

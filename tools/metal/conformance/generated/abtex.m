// abtex: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; char kind; uint32_t w[4][2]; } T[] = {
{"k01",'A',{{8, 4},{16, 4},{8, 4},{16, 4}}},
{"k02",'A',{{25, 4},{25, 4},{75, 4},{75, 4}}},
{"k03",'A',{{25, 8},{75, 16},{25, 8},{25, 8}}},
{"k04",'A',{{25, 8},{75, 16},{25, 8},{75, 16}}},
{"k05",'R',{{8, 4},{16, 4},{8, 4},{16, 4}}},
{"k06",'R',{{25, 8},{75, 16},{25, 8},{75, 16}}},
{"k07",'R',{{16, 75},{16, 75},{8, 25},{8, 25}}},
{"k08",'S',{{25, 8},{75, 16},{25, 8},{75, 16}}},
{"k09",'A',{{75, 16},{75, 16},{25, 8},{25, 8}}},
{"k10",'A',{{8, 16},{16, 8},{8, 16},{16, 8}}},
{"k11",'A',{{8, 4},{8, 4},{16, 4},{16, 4}}},
{"k12",'A',{{25, 8},{75, 16},{75, 16},{25, 8}}},
};
int main(void) { alarm(25); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct A { texture2d<float> a, b; };
struct R { texture2d<float> t[4]; };
struct S { texture2d<float> a, b; sampler s; };

// k01: ternary choice, size query; needs both bound
kernel void k01(constant A &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> t = (c & 1) ? s.b : s.a;
    o[0] = t.get_width();
    o[1] = t.get_height();
}

// k02: if/else choice, assignment in each branch, read; needs both bound
kernel void k02(constant A &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> t = s.a;
    if (c < 2) {
        t = s.a;
    } else {
        t = s.b;
    }
    o[0] = uint(t.read(uint2(0, 0)).r * 100 + 0.5);
    o[1] = t.get_height();
}

// k03: switch choice over three cases
kernel void k03(constant A &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> t = s.a;
    switch (c) {
        case 0:  t = s.a; break;
        case 1:  t = s.b; break;
        default: t = s.a; break;
    }
    if (is_null_texture(t)) {
        o[0] = 0;
        o[1] = 0;
    } else {
        o[0] = uint(t.read(uint2(0, 0)).r * 100 + 0.5);
        o[1] = t.get_width();
    }
}

// k04: choice in a loop, keeps the last non-null texture
kernel void k04(constant A &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> t = s.a;
    for (uint k = 0; k <= c; ++k) {
        texture2d<float> cand = (k & 1) ? s.b : s.a;
        if (!is_null_texture(cand)) {
            t = cand;
        }
    }
    if (is_null_texture(t)) {
        o[0] = 0;
        o[1] = 0;
    } else {
        o[0] = uint(t.read(uint2(0, 0)).r * 100 + 0.5);
        o[1] = t.get_width();
    }
}

// k05: dynamic array index, size query; needs both bound
kernel void k05(constant R &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> t = s.t[c];
    o[0] = t.get_width();
    o[1] = t.get_height();
}

// k06: masked dynamic array index, read; needs both bound
kernel void k06(constant R &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> t = s.t[c & 1];
    o[0] = uint(t.read(uint2(0, 0)).r * 100 + 0.5);
    o[1] = t.get_width();
}

// k07: ternary of two array elements
kernel void k07(constant R &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> t = (c < 2) ? s.t[1] : s.t[2];
    if (is_null_texture(t)) {
        o[0] = 0;
        o[1] = 0;
    } else {
        o[0] = t.get_width();
        o[1] = uint(t.read(uint2(0, 0)).r * 100 + 0.5);
    }
}

// k08: sample through a chosen texture with the sampler of S; needs both bound
kernel void k08(constant S &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> t = (c & 1) ? s.b : s.a;
    o[0] = uint(t.sample(s.s, float2(0.5f, 0.5f), level(0.0f)).r * 100 + 0.5);
    o[1] = t.get_width();
}

// k09: is_null_texture of a chosen texture, read only when not null
kernel void k09(constant A &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> t = (c < 2) ? s.b : s.a;
    if (is_null_texture(t)) {
        o[0] = 0;
        o[1] = 0;
    } else {
        o[0] = uint(t.read(uint2(0, 0)).r * 100 + 0.5);
        o[1] = t.get_width();
    }
}

// k10: two choices with opposite conditions
kernel void k10(constant A &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> t1 = (c & 1) ? s.b : s.a;
    texture2d<float> t2 = (c & 1) ? s.a : s.b;
    if (is_null_texture(t1) || is_null_texture(t2)) {
        o[0] = 0;
        o[1] = 0;
    } else {
        o[0] = t1.get_width();
        o[1] = t2.get_width();
    }
}

// k11: choice passed to a static helper that queries the size
static uint2 chosen_size(texture2d<float> t) {
    if (is_null_texture(t)) {
        return uint2(0, 0);
    }
    return uint2(t.get_width(), t.get_height());
}

kernel void k11(constant A &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> t = (c & 2) ? s.b : s.a;
    uint2 sz = chosen_size(t);
    o[0] = sz.x;
    o[1] = sz.y;
}

// k12: a choice made of another choice
kernel void k12(constant A &s [[buffer(2)]], device uint *o [[buffer(0)]], constant uint &c [[buffer(1)]]) {
    texture2d<float> inner1 = (c & 1) ? s.b : s.a;
    texture2d<float> inner2 = (c & 1) ? s.a : s.b;
    texture2d<float> t = (c < 2) ? inner1 : inner2;
    if (is_null_texture(t)) {
        o[0] = 0;
        o[1] = 0;
    } else {
        o[0] = uint(t.read(uint2(0, 0)).r * 100 + 0.5);
        o[1] = t.get_width();
    }
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLTexture> t[2];
    for (int k = 0; k < 2; k++) { int w = k ? 16 : 8; float px[64 * 4];
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:w height:4 mipmapped:NO];
        t[k] = [d newTextureWithDescriptor:td]; for (int i = 0; i < w * 4; i++) { px[i*4] = k ? 0.75f : 0.25f; px[i*4+1] = px[i*4+2] = 0; px[i*4+3] = 1; }
        [t[k] replaceRegion:MTLRegionMake2D(0, 0, w, 4) mipmapLevel:0 withBytes:px bytesPerRow:w * 16]; }
    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.supportArgumentBuffers = YES; id<MTLSamplerState> smp = [d newSamplerStateWithDescriptor:sd];
    id<MTLBuffer> o = [d newBufferWithLength:16 options:0];
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLFunction> f = [l newFunctionWithName:@(T[k].n)]; id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:f error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        id<MTLArgumentEncoder> ae = [f newArgumentEncoderWithBufferIndex:2]; id<MTLBuffer> ab = [d newBufferWithLength:ae.encodedLength options:0];
        [ae setArgumentBuffer:ab offset:0]; int cnt = T[k].kind == 'R' ? 4 : 2; for (int i = 0; i < cnt; i++) [ae setTexture:t[i & 1] atIndex:i];
        if (T[k].kind == 'S') [ae setSamplerState:smp atIndex:2];
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:o offset:0 atIndex:0]; [x setBytes:&c length:4 atIndex:1]; [x setBuffer:ab offset:0 atIndex:2];
            [x useResource:t[0] usage:MTLResourceUsageRead]; [x useResource:t[1] usage:MTLResourceUsageRead];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

// structsel: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"p01",{{1017u,0u},{9759u,45u},{1017u,0u},{9759u,45u}}},
{"p02",{{12017u,11017u},{4176603875u,45739u},{14017u,11017u},{808002075u,45739u}}},
{"p03",{{12017u,11017u},{4176603875u,45739u},{14017u,11017u},{808002075u,45739u}}},
{"p04",{{9759u,2290186867u},{45739u,336398079u},{1017u,4017u},{6017u,9017u}}},
{"p05",{{2017u,1017u},{16955u,9759u},{2017u,1017u},{16955u,9759u}}},
{"p06",{{2017u,4017u},{1818582615u,2290186867u},{4017u,4017u},{2761791119u,2290186867u}}},
{"p07",{{0u,2017u},{9u,763u},{0u,2017u},{9u,763u}}},
{"p08",{{16017u,17017u},{11017u,12017u},{6017u,7017u},{51907u,4109231839u}}},
{"p09",{{10017u,13017u},{2761791119u,4176603875u},{10017u,13017u},{2761791119u,4176603875u}}},
{"p10",{{17u,0u},{403769859u,13357u},{17u,0u},{403769859u,13357u}}},
{"p11",{{0u,1017u},{1u,777u},{0u,1017u},{1u,777u}}},
{"p12",{{7034u,12034u},{15776u,1818591632u},{46756u,336401096u},{55498u,2154980694u}}},
{"p13",{{1117u,0u},{9760u,45u},{1117u,0u},{9762u,45u}}},
{"p14",{{1017u,2017u},{45739u,3704999623u},{1017u,2017u},{45739u,3704999623u}}},
{"p15",{{1017u,3017u},{9759u,1818582615u},{15927u,2222814831u},{15927u,2222814831u}}},
{"p16",{{6017u,14034u},{45924u,3098189198u},{6017u,14034u},{45924u,3098189198u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct S { uint x; ushort y; uchar z; uchar w; uint v[3]; };
struct N { uint tag; S s[2]; };
struct P { float f; short h; short g; };
static uint2 read_two(device const S *p) { return uint2(p->x, p->v[1]); }
kernel void p01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const S *p = (c & 1u) ? sa : sb;
  o[0] = p->y; o[1] = p->z;
}
kernel void p02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const S *p = (c & 1u) ? &sa[1] : &sb[2];
  o[0] = p->v[c]; o[1] = p->y;
}
kernel void p03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const S *p;
  if (c & 1u) p = &sa[1]; else p = &sb[2];
  o[0] = p->v[c]; o[1] = p->y;
}
kernel void p04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const S *p = sa;
  switch (c) {
    case 0u: p = sa; break;
    case 1u: p = &sa[1]; break;
    case 2u: p = sb; break;
    default: p = &sb[1]; break;
  }
  o[0] = p->y; o[1] = p->v[2];
}
kernel void p05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const ushort *y = (c & 1u) ? &sa->y : &sb->y;
  o[0] = y[2]; o[1] = y[0];
}
kernel void p06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const uint *v = (c & 1u) ? sa->v : sb->v;
  o[0] = v[c]; o[1] = v[2];
}
kernel void p07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const N *na = (device const N *)a, *nb = (device const N *)b;
  device const N *p = (c & 1u) ? &na[1] : nb;
  o[0] = p->s[c & 1u].z; o[1] = p->s[c & 1u].y;
}
kernel void p08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const S *p = sa;
  for (uint k = 0; k < 3u; k++) { p++; if (k == c) p = &sb[1]; }
  o[0] = p->y; o[1] = p->v[0];
}
kernel void p09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const S *p = (c & 1u) ? &sa[1] : &sb[2];
  uint2 r = read_two(p);
  o[0] = r.x; o[1] = r.y;
}
kernel void p10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const P *pa = (device const P *)a, *pb = (device const P *)b;
  device const P *p = (c & 1u) ? pa : pb;
  o[0] = as_type<uint>(p->f); o[1] = uint(int(p->g));
}
kernel void p11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const S *p = (c & 1u) ? sa : sb;
  o[0] = (p == sa) ? 1u : 0u; o[1] = (p != sa) ? uint(p->y) : 777u;
}
kernel void p12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const S *p = (c & 1u) ? sa : sb;
  device const S *q = (c & 2u) ? &sa[1] : &sb[1];
  o[0] = uint(p->y) + uint(q->y); o[1] = p->v[1] + q->v[2];
}
kernel void p13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  S x = *sa; S y = *sb;
  x.y = ushort(x.y + c); y.y = ushort(y.y + 100u);
  thread const S *p = (c & 1u) ? &x : &y;
  o[0] = p->y; o[1] = p->z;
}
kernel void p14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const S *arr[2] = {sb, &sa[1]};
  device const S *p = arr[c & 1u];
  o[0] = p->y; o[1] = p->v[0];
}
kernel void p15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  device const S *p = (c & 1u) ? sa : sb;
  p = (c & 2u) ? &sa[2] : p;
  o[0] = p->y; o[1] = p->v[1];
}
kernel void p16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]]) {
  device const S *sa = (device const S *)a, *sb = (device const S *)b;
  S s = *((c & 1u) ? &sa[1] : &sb[1]);
  o[0] = uint(s.y) + uint(s.z); o[1] = s.x + s.v[2];
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

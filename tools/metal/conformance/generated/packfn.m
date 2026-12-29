// every pack and unpack function of the Metal language against plain CPU code: from memory, and pack directly followed by unpack
#import <Metal/Metal.h>
#include <math.h>
#define N 4096
static uint32_t in[N]; static int bad, all;
static float un(uint32_t v, int b) { return (float)((double)v / ((1u << b) - 1)); }
static float sn(uint32_t v, int b) { int32_t s = (int32_t)(v << (32 - b)) >> (32 - b); float f = (float)((double)s / ((1 << (b - 1)) - 1)); return f < -1 ? -1 : f; }
static float ref(NSString *k, uint32_t x, int c) {
  BOOL s = [k containsString:@"snorm"];
  if ([k containsString:@"4x8"]) return s ? sn(x >> 8 * c & 255, 8) : un(x >> 8 * c & 255, 8);
  if ([k containsString:@"2x16"]) return s ? sn(x >> 16 * c & 65535, 16) : un(x >> 16 * c & 65535, 16);
  if ([k containsString:@"565"]) { x &= 65535; return c == 0 ? un(x & 31, 5) : c == 1 ? un(x >> 5 & 63, 6) : un(x >> 11 & 31, 5); } // component 0 is the lowest field, as Apple's driver answers
  return c == 3 ? (s ? sn(x >> 30, 2) : un(x >> 30, 2)) : s ? sn(x >> 10 * c & 1023, 10) : un(x >> 10 * c & 1023, 10); }
int main() { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; srand(7);
  for (int i = 0; i < N; i++) in[i] = i < 64 ? (uint32_t[]){0,0xffff,0xffff0000,0xffffffff,0x80008000,0x7fff7fff,0x00ff00ff,0xff00ff00,0x01010101,0x80808080,0x7f7f7f7f,0x12345678,0x0000ff00,0x00ff0000,1,0x00010000}[i & 15] : ((uint32_t)rand() << 16) ^ rand();
  id<MTLBuffer> a = [d newBufferWithBytes:in length:sizeof in options:0], o = [d newBufferWithLength:N * 16 options:0];
  NSArray *f = @[@"unorm4x8 4", @"snorm4x8 4", @"unorm2x16 2", @"snorm2x16 2", @"unorm10a2 4", @"snorm10a2 4", @"unorm565 3"];
  for (NSString *e in f) for (NSString *t in @[@"float", @"half"]) for (int mode = 0; mode < 6; mode++) {
    NSString *k = [e componentsSeparatedByString:@" "][0]; int n = [[e substringFromIndex:e.length - 1] intValue]; NSString *it = [k hasSuffix:@"565"] ? @"ushort" : @"uint";
    // 0 unpack from memory, 1 unpack of a pack in the same shader, 2 pack from memory (values made by the CPU), 3 unpack, one component by a run-time index
    NSString *u = [NSString stringWithFormat:@"%@%d v = unpack_%@_to_%@(%@(x));", t, n, k, t, it], *w = @"float4 r = 0; for (int c = 0; c < N; c++) r[c] = float(v[c]); o[i] = as_type<uint4>(r);";
    NSString *b = mode == 0 ? [u stringByAppendingString:w] : mode == 1 ? [NSString stringWithFormat:@"%@ %@ p = pack_%@_to_%@(v); %@%d y = unpack_%@_to_%@(p); v = y; %@", u, it, t, k, t, n, k, t, w]
      : mode == 2 ? [NSString stringWithFormat:@"%@ o[i] = uint4(uint(pack_%@_to_%@(v)), 0, 0, 0);", u, t, k] : [NSString stringWithFormat:@"%@ uint c = i %% N; o[i] = uint4(as_type<uint>(float(v[c])), 0, 0, 0);", u];
    if (mode > 3) { BOOL sg = [k hasPrefix:@"s"]; NSString *K = [k containsString:@"4x8"] ? (sg ? @"float4(127)" : @"float4(255)") : [k containsString:@"2x16"] ? (sg ? @"float2(32767)" : @"float2(65535)") : [k containsString:@"565"] ? @"float3(31, 63, 31)" : sg ? @"float4(511, 511, 511, 1)" : @"float4(1023, 1023, 1023, 3)";
      b = [NSString stringWithFormat:@"%@ float%d m = float%d(v) * %@; uint4 r = 0; for (int c = 0; c < N; c++) r[c] = uint(%@(m[c])); o[i] = r;", u, n, n, K, mode == 4 ? @"uint" : @"int"]; }
    NSString *s = [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\n#define N %d\nkernel void k(device const uint *a [[buffer(0)]], device uint4 *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { uint x = a[i]; %@ }", n, b];
    NSError *er = nil; id<MTLLibrary> l = [d newLibraryWithSource:s options:nil error:&er]; id<MTLComputePipelineState> p = l ? [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"k"] error:&er] : nil;
    NSString *name = [NSString stringWithFormat:@"%@_%@_%@", @[@"unpack", @"pack+unpack", @"pack", @"unpack[i]", @"uint(unpack*max)", @"int(unpack*max)"][mode], k, t]; all++;
    if (!p) { bad++; printf("FAIL %s: %s\n", name.UTF8String, [er.localizedDescription substringToIndex:MIN(160, er.localizedDescription.length)].UTF8String); continue; }
    memset(o.contents, 0xee, o.length); id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p]; [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:o offset:0 atIndex:1];
    [x dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
    int wrong = 0, at = 0, ac = 0; float g = 0, h = 0; BOOL half = [t isEqual:@"half"]; const uint32_t *r = o.contents;
    for (int i = 0; i < N; i++) { if (mode == 2) { uint32_t y = 0; int bits[4] = {0};  // the packed word gives the same fields again (−max and −max−1 are the same value)
          for (int c = 0; c < n; c++) { float A = ref(k, r[i * 4], c), B = ref(k, in[i], c); if (fabsf(A - B) > (half ? 0.0011f : 1e-6f) && !wrong++) { at = i; ac = c; g = A; h = B; } } (void)y; (void)bits; continue; }
      if (mode > 3) { if ([t isEqual:@"half"] && [k containsString:@"2x16"]) continue;  // half cannot hold 16 bits
        for (int c = 0; c < n; c++) { float W = ref(k, in[i], c); int mx = [k containsString:@"4x8"] ? 255 : [k containsString:@"2x16"] ? 65535 : [k containsString:@"565"] ? (c == 1 ? 63 : 31) : c == 3 ? 3 : 1023; if ([k hasPrefix:@"s"]) mx >>= 1;
          if (mode == 4 && W < 0) continue; int w = (int)lrint((double)W * mx), v = (int)r[i * 4 + c]; if (v != w && v != w - (w > 0) && v != w + (w < 0) && !wrong++) { at = i; ac = c; g = v; h = w; } } continue; }
      for (int c = 0; c < (mode == 3 ? 1 : n); c++) { float G; memcpy(&G, &r[i * 4 + c], 4); int cc = mode == 3 ? i % n : c; float W = ref(k, in[i], cc); if (!(fabsf(G - W) <= (half ? 0.0011f : 1.2e-7f)) && !wrong++) { at = i; ac = cc; g = G; h = W; } } }
    if (wrong) { bad++; printf("FAIL %s: %d wrong, first input 0x%08x component %d: got %.8g want %.8g\n", name.UTF8String, wrong, in[at], ac, g, h); } }
  printf("DONE %d checks, %d bad\n", all, bad); return bad != 0; } }

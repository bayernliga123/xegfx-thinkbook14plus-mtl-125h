// math9: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{320035u,3217u},{320042u,3225u},{320049u,3201u},{320056u,3209u}}},
{"q02",{{146800641u,3221225678u},{529530881u,1342177374u},{124256257u,2281701505u},{331874305u,402653201u}}},
{"q03",{{98320u,3221061600u},{98552u,3220241916u},{98528u,3219553256u},{98504u,3219911124u}}},
{"q04",{{1379161706u,2863311532u},{1110726027u,2863311550u},{1916031388u,2863311496u},{1647599037u,2863311514u}}},
{"q05",{{2147483664u,1073741813u},{2147484663u,1073741315u},{2147485663u,1073740815u},{2147486662u,1073740312u}}},
{"q06",{{2147483667u,13u},{2147484673u,519u},{2147485680u,1026u},{2147486686u,1533u}}},
{"q07",{{2155839598u,2155839612u},{2155839622u,2155839605u},{2155839646u,2155839598u},{2155839670u,2155839591u}}},
{"q08",{{2147516412u,2147516398u},{2147516405u,2147516166u},{2147516398u,2147516190u},{2147516391u,2147516214u}}},
{"q09",{{4294967292u,4294967278u},{4294967285u,4294967046u},{4294967278u,4294967070u},{4294967271u,4294967094u}}},
{"q10",{{4294967295u,2147483643u},{4294967295u,2147483634u},{4294967295u,2147483625u},{4294967295u,2147483616u}}},
{"q11",{{100663329u,3296722968u},{335546353u,3472885236u},{570429377u,3649047504u},{805312401u,3825209772u}}},
{"q12",{{163839u,16375u},{33554559u,193u},{2147483647u,1073741043u},{8388607u,4194118u}}},
{"q13",{{3579145182u,15995u},{3579267157u,4294828300u},{3579232782u,4294732299u},{3578895357u,312000u}}},
{"q14",{{135u,4294967279u},{4063u,4294966281u},{4029u,4294965283u},{3013u,4294964281u}}},
{"q15",{{2001u,1279u},{1984u,1270u},{1001u,1261u},{1001u,1252u}}},
{"q16",{{305609938u,2070300u},{305605868u,2043210u},{305605862u,2403300u},{305607648u,2405100u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Edge { int hi; int lo; uint bits; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { uint z = uint(s[c]) - 238u; uint f = ~z; o[0] = clz(z) + clz(f) * 100u + ctz(z) * 10000u + ctz(f) * 1000000u + uint(a[c]); o[1] = popcount(z) + popcount(f) * 100u + (b[c] & 31u); }
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { uint x = b[c] ^ 0x80000001u ^ (uint(a[c]) << 8); o[0] = reverse_bits(x); o[1] = reverse_bits(uint(a[c]) | (uint(a[c + 16]) << 24)); }
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { uint x = 0x80000001u ^ b[c] ^ (uint(a[c]) << 16); int y = as_type<int>(x); o[0] = extract_bits(x, 0u, 8u) | (extract_bits(x, 24u, 8u) << 8) | (extract_bits(x, 31u, 1u) << 16) | (extract_bits(x, 0u, 1u) << 17); o[1] = uint(extract_bits(y, 28u, 4u)) ^ uint(extract_bits(y, 0u, 31u)) ^ extract_bits(x, 1u, 31u); }
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { uint x = b[c] ^ 0x12345678u; o[0] = insert_bits(insert_bits(x, 0xau + c, 0u, 4u), 0x5u ^ c, 28u, 4u); o[1] = insert_bits(0xffffffffu ^ x, 0x55555555u ^ uint(a[c]), 1u, 31u) ^ insert_bits(x, 0u, 0u, 31u); }
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { o[0] = mulhi(0xffffffffu - c, b[c] | 0x80000000u); o[1] = uint(mulhi(as_type<int>(0x80000000u + c), -int(b[c]) - 3) ^ mulhi(2147483647, 2147483647 - int(c))); }
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { o[0] = madhi(0xffffffffu - c, b[c] | 0x80000000u, uint(a[c])); o[1] = uint(madhi(as_type<int>(0x80000000u + c), -int(b[c]) - 3, int(a[c]))); }
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { char hi = char(127); char lo = char(-128); char d = char(c); char e = char(a[c] & 63); o[0] = (uint(uchar(addsat(hi, d))) | (uint(uchar(addsat(lo, char(-d)))) << 8) | (uint(uchar(subsat(hi, char(-d)))) << 16) | (uint(uchar(subsat(lo, d))) << 24)) ^ (b[c] & 255u); o[1] = (uint(uchar(addsat(hi, e))) | (uint(uchar(addsat(lo, char(-e)))) << 8) | (uint(uchar(subsat(hi, char(-e)))) << 16) | (uint(uchar(subsat(lo, e))) << 24)) ^ uint(a[c]); }
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { short hi = short(32767); short lo = short(-32768); short d = short(c); o[0] = (uint(ushort(addsat(hi, d))) | (uint(ushort(addsat(lo, short(-d)))) << 16)) ^ uint(a[c]); o[1] = (uint(ushort(subsat(hi, short(-d)))) | (uint(ushort(subsat(lo, d))) << 16)) ^ (b[c] & 255u); }
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { Edge e = {2147483647, as_type<int>(0x80000000u), 0xffffffffu}; o[0] = uint(addsat(e.hi, int(c) + 1)) ^ uint(subsat(e.lo, int(c) + 1)) ^ uint(a[c]); o[1] = uint(addsat(e.lo, -(int(c) + 1))) ^ uint(subsat(e.hi, -(int(c) + 1))) ^ (b[c] & 255u); }
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { Edge e = {2147483647, as_type<int>(0x80000000u), 0xffffffffu}; o[0] = absdiff(e.lo, e.hi); o[1] = absdiff(e.hi, e.lo) ^ absdiff(e.lo, int(c)) ^ absdiff(-int(c) - 1, int(a[c])); }
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { uint x = b[c] ^ 0x80000001u ^ (uint(a[c]) << 24); o[0] = rotate(x, 33u); o[1] = rotate(x, 0u) + rotate(x, 31u); }
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { uint sh = b[c] & 31u; o[0] = (0x80000001u << sh) | (0xffffffffu >> sh); o[1] = uint(as_type<int>(0x80000000u | b[c]) >> int(sh)) ^ uint(-int(b[c]) >> (int(c) + 1)); }
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { Edge e = {2147483647, as_type<int>(0x80000000u), 0xffffffffu}; int x = -int(b[c]) - 100 - int(c); int y = 7 + int(c); int w = e.lo + int(b[c]); o[0] = uint((x / y) * 1000 + (x % y)) ^ uint(w / -3); o[1] = uint((x / -y) * 1000 + (x % -y)) ^ uint(w % -3); }
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { ulong v = (ulong(b[c]) << 32u) | ulong(0xffffffffu - c); ulong p = v * ((ulong(1u) << 32u) | ulong(1u)); o[0] = uint(p >> (29u + c)); o[1] = uint((p >> 32u) ^ p); }
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { int x = -int(b[c]); uint y = b[c]; o[0] = uint(min(x, int(c))) ^ uint(max(x, -int(c) - 1)) ^ min(y, 1000u + c) ^ max(y, 2000u); o[1] = uint(clamp(x, 42, 42)) ^ clamp(y, 1234u, 1234u) ^ uint(clamp(int(a[c]), -5, -5)) ^ max(0xffffffffu, y) ^ min(0u, y) ^ uint(a[c]); }
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) { uint x0 = 0xffffffffu - c; uint x1 = b[c]; uint x2 = 0xffffff00u + uint(a[c]); uint x3 = 0x12345678u ^ b[c + 4]; uint s01 = x0 + x1; uint carry1 = s01 < x0 ? 1u : 0u; uint s012 = s01 + x2; uint carry2 = carry1 + (s012 < s01 ? 1u : 0u); uint total = s012 + x3; uint carry3 = carry2 + (total < s012 ? 1u : 0u); int mask = int(carry3) - 1; int chosen = select(-111111, 222222, mask != 0); int4 im = int4(int(c) - 1, int(c) - 2, int(c), 1 - int(c)); bool4 bm = bool4(im.x != 0, im.y > 0, im.z == 0, im.w < 0); int4 chosen4 = select(int4(10, 20, 30, 40), int4(100, 200, 300, 400), bm); o[0] = total ^ uint(chosen); o[1] = carry3 * 1000000u + uint(chosen4.x + chosen4.y * 10 + chosen4.z * 100 + chosen4.w * 1000); }
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256);
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

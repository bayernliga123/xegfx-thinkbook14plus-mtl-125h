// mx8buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1097859072u,50271u},{1101004800u,50420u},{1103626240u,50545u},{1107820544u,50746u}}},
{"q02",{{1191199810u,33243u},{1216365897u,263205u},{1233143376u,1051427u},{1249920855u,4204105u}}},
{"q03",{{18u,16798u},{18u,16796u},{72u,17050u},{72u,17048u}}},
{"q04",{{1101004800u,1233144285u},{1103626240u,1249924330u},{1106247680u,1266704379u},{1108082688u,1279284072u}}},
{"q05",{{3821513615u,1867739571u},{3939414678u,1985643634u},{4057315741u,2103547697u},{4175216804u,2221451760u}}},
{"q06",{{195052676u,1053u},{174081675u,1474u},{168839314u,1895u},{229656985u,2316u}}},
{"q07",{{1276886080u,8182u},{1281681152u,9111u},{1286475840u,10132u},{1291270528u,11189u}}},
{"q08",{{1442551747u,1102577687u},{1493347914u,1103626265u},{1820959953u,1104674843u},{1737538904u,1105723421u}}},
{"q09",{{1099966241u,18584u},{1103112969u,19232u},{1106259697u,19880u},{1108357849u,20512u}}},
{"q10",{{1224754511u,525452u},{1241531990u,2101704u},{1258309469u,8406868u},{1275086948u,33628256u}}},
{"q11",{{2u,1076904466u},{10u,1092633298u},{36u,1108362130u},{128u,1124090962u}}},
{"q12",{{260712u,198209862u},{300915u,175141543u},{341118u,243824516u},{381321u,257427557u}}},
{"q13",{{1174423839u,1106790082u},{1233144226u,1107839715u},{1275087397u,1108627072u},{1296059048u,1109414561u}}},
{"q14",{{808006018u,22060u},{1279601078u,37452u},{1751204154u,53844u},{2222811454u,73236u}}},
{"q15",{{32506047u,545328395u},{31457478u,620827507u},{17825997u,687937755u},{14155988u,755047747u}}},
{"q16",{{193992978u,1140909336u},{220735347u,1191243130u},{167783216u,1224799708u},{219689553u,1249967678u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct SF { float first; uint mid; half2 last; };
struct SU { uint first; half2 mid; float last; };
struct SH { half2 first; float mid; uint last; };
struct SC { float first; half2 last; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float f = float(12u + c * 6u + (b[2] & 7u) + uint(a[5 + c] & 3u));
    uint u = as_type<uint>(f);
    half2 h = as_type<half2>(u);
    o[0] = u;
    o[1] = uint(as_type<ushort>(h.x)) + uint(as_type<ushort>(h.y)) * 3u + uint(f);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    half2 h = half2(half(float(3u + c + (b[1] & 1u))), half(float(7u + 2u * c)));
    uint u = as_type<uint>(h);
    float f = as_type<float>(u);
    o[0] = u ^ uint(a[9 + c]);
    o[1] = uint(f) + uint(float(h.x)) * 100u + uint(float(h.y));
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint u = ((130u + c) << 23) | ((b[3 + c] & 15u) << 20) | uint(a[12 + c] & 7u);
    float f = as_type<float>(u);
    half2 h = as_type<half2>(u);
    o[0] = uint(f);
    o[1] = uint(as_type<ushort>(h.y)) + (u & 65535u) + uint(as_type<ushort>(h.x));
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    SF box;
    box.first = float(20u + 5u * c);
    box.mid = b[4 + c];
    box.last = half2(half(float(6u + c)), half(float(11u + 2u * c)));
    thread uchar *p = reinterpret_cast<thread uchar *>(&box);
    uint fb = uint(p[0]) | (uint(p[1]) << 8) | (uint(p[2]) << 16) | (uint(p[3]) << 24);
    uint lb = uint(p[8]) | (uint(p[9]) << 8) | (uint(p[10]) << 16) | (uint(p[11]) << 24);
    o[0] = fb;
    o[1] = lb ^ box.mid ^ uint(a[15 + c]);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    SH box;
    thread uchar *p = reinterpret_cast<thread uchar *>(&box);
    p[0] = a[20 + c]; p[1] = a[24 + c]; p[2] = a[28 + c]; p[3] = a[32 + c];
    box.mid = float(14u + 3u * c + (b[6] & 3u));
    p[8] = a[40 + c]; p[9] = a[44 + c]; p[10] = a[48 + c]; p[11] = a[52 + c];
    o[0] = as_type<uint>(box.first);
    o[1] = box.last + uint(box.mid) * 1000u;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint tg;
    threadgroup half2 th;
    tg = as_type<uint>(float(9u + 4u * c + (b[7] & 1u)));
    th = half2(half(float(4u + 2u * c)), half(float(13u + c)));
    threadgroup uchar *p = reinterpret_cast<threadgroup uchar *>(&tg);
    threadgroup uchar *q = reinterpret_cast<threadgroup uchar *>(&th);
    uint u = uint(p[0]) | (uint(p[1]) << 8) | (uint(p[2]) << 16) | (uint(p[3]) << 24);
    uint v = uint(q[0]) | (uint(q[1]) << 8) | (uint(q[2]) << 16) | (uint(q[3]) << 24);
    float f = as_type<float>(u);
    half2 h = as_type<half2>(v);
    o[0] = u ^ v ^ uint(a[55 + c]);
    o[1] = uint(f) * 100u + uint(float(h.x)) * 10u + uint(float(h.y));
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup SF tg;
    tg.first = float(18u + 6u * c);
    tg.mid = b[8 + c];
    tg.last = half2(half(float(5u + 3u * c)), half(float(16u + c)));
    threadgroup uchar *p = reinterpret_cast<threadgroup uchar *>(&tg);
    threadgroup float *fp = reinterpret_cast<threadgroup float *>(&tg);
    threadgroup half2 *hp = reinterpret_cast<threadgroup half2 *>(p + 8);
    half2 hv = *hp;
    uint mb = uint(p[4]) | (uint(p[5]) << 8) | (uint(p[6]) << 16) | (uint(p[7]) << 24);
    o[0] = uint(*fp) * 100000u + as_type<uint>(hv);
    o[1] = mb ^ uint(a[60 + c]);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup SU tg;
    threadgroup uchar *p = reinterpret_cast<threadgroup uchar *>(&tg);
    p[0] = a[64 + c]; p[1] = a[68 + c]; p[2] = a[72 + c]; p[3] = a[76 + c];
    tg.mid = half2(half(float(8u + c)), half(float(3u + 4u * c)));
    tg.last = float(22u + 2u * c + (b[9] & 3u));
    uint lb = uint(p[8]) | (uint(p[9]) << 8) | (uint(p[10]) << 16) | (uint(p[11]) << 24);
    o[0] = tg.first ^ as_type<uint>(tg.mid);
    o[1] = lb + uint(tg.last);
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device float *fp = reinterpret_cast<device float *>(s + 16);
    *fp = float(15u + 7u * c + uint(a[80 + c] & 3u));
    uint u = uint(s[16]) | (uint(s[17]) << 8) | (uint(s[18]) << 16) | (uint(s[19]) << 24);
    half2 h = as_type<half2>(u);
    o[0] = u ^ b[10 + c];
    o[1] = uint(*fp) * 100u + uint(as_type<ushort>(h.y));
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device half2 *hp = reinterpret_cast<device half2 *>(s + 32);
    *hp = half2(half(float(5u + c)), half(float(9u + 2u * c + (b[11] & 1u))));
    uint u = uint(s[32]) | (uint(s[33]) << 8) | (uint(s[34]) << 16) | (uint(s[35]) << 24);
    float f = as_type<float>(u);
    half2 hv = *hp;
    o[0] = u ^ uint(a[84 + c]);
    o[1] = uint(f) + uint(float(hv.x)) * 10u + uint(float(hv.y));
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint bits = ((128u + 2u * c) << 23) | ((uint(a[88 + c]) & 7u) << 20) | (b[12 + c] & 255u);
    s[48] = uchar(bits); s[49] = uchar(bits >> 8); s[50] = uchar(bits >> 16); s[51] = uchar(bits >> 24);
    device uint *up = reinterpret_cast<device uint *>(s + 48);
    float f = as_type<float>(*up);
    half2 h = as_type<half2>(*up);
    o[0] = uint(f);
    o[1] = *up + uint(as_type<ushort>(h.x)) + uint(as_type<ushort>(h.y));
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SF *dp = reinterpret_cast<device SF *>(s + 64);
    dp->first = float(26u + 4u * c);
    dp->mid = b[14 + c];
    dp->last = half2(half(float(7u + 2u * c)), half(float(12u + 3u * c)));
    device float *fp = reinterpret_cast<device float *>(s + 64);
    device half2 *hp = reinterpret_cast<device half2 *>(s + 72);
    half2 hv = *hp;
    uint fb = uint(s[64]) | (uint(s[65]) << 8) | (uint(s[66]) << 16) | (uint(s[67]) << 24);
    uint lb = uint(s[72]) | (uint(s[73]) << 8) | (uint(s[74]) << 16) | (uint(s[75]) << 24);
    o[0] = uint(*fp) * 10000u + uint(float(hv.x)) * 100u + uint(float(hv.y));
    o[1] = fb ^ lb ^ dp->mid ^ uint(a[92 + c]);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SH *dp = reinterpret_cast<device SH *>(s + 96);
    dp->first = half2(half(float(10u + c)), half(float(6u + 5u * c)));
    dp->mid = float(30u + 3u * c + (b[16] & 3u));
    dp->last = b[18 + c] ^ uint(a[96 + c]);
    device half2 *hp = reinterpret_cast<device half2 *>(s + 96);
    device float *fp = reinterpret_cast<device float *>(s + 100);
    device uint *up = reinterpret_cast<device uint *>(s + 104);
    half2 hv = *hp;
    uint mb = uint(s[100]) | (uint(s[101]) << 8) | (uint(s[102]) << 16) | (uint(s[103]) << 24);
    o[0] = as_type<uint>(hv) + uint(*fp);
    o[1] = *up ^ mb;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uint *ap = reinterpret_cast<device const uint *>(a + 40 + 4 * c);
    uint u = ap[0];
    half2 h = as_type<half2>(u);
    device const uchar *bp = reinterpret_cast<device const uchar *>(b + 5 + c);
    uint v = uint(bp[0]) | (uint(bp[1]) << 8) | (uint(bp[2]) << 16) | (uint(bp[3]) << 24);
    uint bits = ((127u + c) << 23) | ((v & 15u) << 20);
    float f = as_type<float>(bits);
    o[0] = u ^ v;
    o[1] = uint(f) * 1000u + uint(as_type<ushort>(h.x)) + uint(as_type<ushort>(h.y));
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    float arr[4];
    half2 harr[4];
    for (uint i = 0u; i < 4u; i++) {
        arr[i] = float(4u + i * 3u + c + (b[20 + i] & 1u));
        harr[i] = half2(half(float(2u + i + c)), half(float(10u - i + 2u * c)));
    }
    thread uchar *p = reinterpret_cast<thread uchar *>(&arr[0]);
    thread uchar *q = reinterpret_cast<thread uchar *>(&harr[0]);
    uint x = 0u;
    uint y = 0u;
    for (uint i = 0u; i < 4u; i++) {
        uint fw = uint(p[4 * i]) | (uint(p[4 * i + 1]) << 8) | (uint(p[4 * i + 2]) << 16) | (uint(p[4 * i + 3]) << 24);
        uint hw = uint(q[4 * i]) | (uint(q[4 * i + 1]) << 8) | (uint(q[4 * i + 2]) << 16) | (uint(q[4 * i + 3]) << 24);
        x ^= fw + i;
        y += hw;
    }
    o[0] = x ^ uint(a[100 + c]);
    o[1] = y + uint(arr[0]) * 100u + uint(arr[3]) + uint(float(harr[0].x)) + uint(float(harr[3].y));
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device SU *dp = reinterpret_cast<device SU *>(s + 128);
    uint x = 0u;
    uint y = 0u;
    for (uint i = 0u; i < 3u; i++) {
        dp[i].first = b[24 + i + c];
        dp[i].mid = half2(half(float(3u + i * 2u + c)), half(float(15u - i + c)));
        dp[i].last = float(8u + i * 5u + 3u * c);
        x ^= dp[i].first ^ as_type<uint>(dp[i].mid);
        y += uint(dp[i].last) * (i + 1u);
    }
    uint lb = uint(s[160]) | (uint(s[161]) << 8) | (uint(s[162]) << 16) | (uint(s[163]) << 24);
    device SC *ep = reinterpret_cast<device SC *>(s + 176);
    ep->first = float(40u + 2u * c);
    ep->last = half2(half(float(9u + c)), half(float(4u + 3u * c)));
    o[0] = x ^ lb ^ uint(a[104 + c]);
    o[1] = y + uint(ep->first) * 1000u + as_type<uint>(ep->last);
}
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

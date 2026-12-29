// narrow: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1417665337u,52021u},{1888805440u,53815u},{2359945543u,55608u},{2831085646u,57402u}}},
{"q02",{{3640725889u,956830183u},{3706262889u,1481125183u},{3771799889u,2005420183u},{3837336889u,2529715183u}}},
{"q03",{{1311838593u,3876902131u},{1377375593u,3893289131u},{1442912593u,3909676131u},{1508449593u,3926063131u}}},
{"q04",{{206479u,57899u},{208278u,54322u},{210077u,50745u},{211876u,47168u}}},
{"q05",{{22462u,87207u},{25178u,99107u},{27718u,110087u},{30562u,122115u}}},
{"q06",{{4294901760u,4294901756u},{65535u,4294967293u},{131070u,65534u},{196605u,131071u}}},
{"q07",{{4104851001u,2825894015u},{4222752064u,3297953428u},{45685831u,3770012841u},{163586894u,4242072254u}}},
{"q08",{{521592u,709205u},{537592u,738205u},{553592u,767205u},{569592u,599597u}}},
{"q09",{{55152597u,3582937347u},{173053660u,3700838410u},{290954723u,3818739473u},{408855786u,3936640536u}}},
{"q10",{{679613640u,60536u},{2350827786u,160436u},{684332142u,260336u},{3407771658u,360236u}}},
{"q11",{{55152597u,4008611587u},{173053660u,4008613386u},{290954723u,4008615185u},{408855786u,4008616984u}}},
{"q12",{{20034u,20034u},{22035u,22034u},{24036u,24034u},{26037u,26034u}}},
{"q13",{{14549103u,29098317u},{14550009u,2032730445u},{787548129u,2098266445u},{853085129u,2163802445u}}},
{"q14",{{3582937347u,1967229729u},{3700838410u,2032766729u},{3818739473u,2098303729u},{3936640536u,2163840729u}}},
{"q15",{{2950339665u,327705519u},{3015876665u,327704519u},{3081413665u,327703519u},{3146950665u,327702519u}}},
{"q16",{{590u,614u},{618u,642u},{646u,670u},{674u,698u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Box { uchar v; uchar w; ushort n; };

static void change_y(thread uint3 &v, uint c) { v.y = v.y * 2u + c; }

// u = a[30+c] = 213+7c; o[0] packs uchar(u+100), uchar(u-250), uchar(u*3), uchar(u<<2); o[1] packs u>>2 and u-10.
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar u = a[30 + c];
    o[0] = uint(uchar(u + 100)) | (uint(uchar(u - 250)) << 8) | (uint(uchar(u * 3)) << 16) | (uint(uchar(u << 2)) << 24);
    o[1] = uint(u >> 2) | (uint(u - 10) << 8);
}

// us = ushort(b[10+c]) = 10017+1000c; o[0] packs ushort(us+60000), ushort(us-20000); o[1] packs ushort(us*7), ushort(us<<3).
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort us = ushort(b[10 + c]);
    o[0] = uint(ushort(us + 60000)) | (uint(ushort(us - 20000)) << 16);
    o[1] = uint(ushort(us * 7)) | (uint(ushort(us << 3)) << 16);
}

// sh = short(b[40+c]) = -25519+1000c; o[0] packs short(sh+30000), short(sh-20000); o[1] packs short(sh*3), short(sh>>2).
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short sh = short(b[40 + c]);
    o[0] = uint(ushort(short(sh + 30000))) | (uint(ushort(short(sh - 20000))) << 16);
    o[1] = uint(ushort(short(sh * 3))) | (uint(ushort(short(sh >> 2))) << 16);
}

// ch = char(a[20+c]) = -113+7c, other = char(a[5+c]) = 38+7c; min=ch, max=other, ch>1000u is true after sign-extension then conversion to uint, ch<0 is true; d = char(ch-100) = 43+7c.
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    char ch = char(a[20 + c]);
    char other = char(a[5 + c]);
    char d = char(ch - 100);
    bool cmp = (ch > 1000u);
    o[0] = uint(uchar(min(ch, other))) | (uint(uchar(max(ch, other))) << 8) | (uint(cmp) << 16) | (uint(ch < 0) << 17);
    o[1] = uint(uchar(d)) | (uint(ch * -2) << 8);
}

// box.v starts 213+7c, then +=100, <<=2, ^=0x5A, truncating to uchar each time; box.w starts 73+7c, then -=100, *=3, >>=1; box.n = 17+1000c.
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Box box;
    box.v = a[30 + c];
    box.w = a[10 + c];
    box.n = ushort(b[c]);
    box.v += 100;
    box.v <<= 2;
    box.v ^= 0x5A;
    box.w -= 100;
    box.w *= 3;
    box.w >>= 1;
    o[0] = uint(box.v) | (uint(box.w) << 8);
    o[1] = uint(box.v) + 1000u * uint(box.w) + uint(box.n);
}

// x = ushort(65535-c) then ++x; y = ushort(c) then --y; z = ushort(65532+c), old = z++, then ++z; all wrap modulo 65536.
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort x = ushort(65535u - c);
    ++x;
    ushort y = ushort(c);
    --y;
    ushort z = ushort(65532u + c);
    ushort old = z++;
    ++z;
    o[0] = uint(x) | (uint(y) << 16);
    o[1] = uint(old) | (uint(z) << 16);
}

// v = (213+7c, 220+7c, 227+7c, 234+7c); o[0] packs v+uchar4(100,50,200,10), o[1] packs v*uchar4(3,2,5,4), each lane modulo 256.
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 v = uchar4(a[30 + c], a[31 + c], a[32 + c], a[33 + c]);
    uchar4 w = v + uchar4(100, 50, 200, 10);
    uchar4 u = v * uchar4(3, 2, 5, 4);
    o[0] = uint(w.x) | (uint(w.y) << 8) | (uint(w.z) << 16) | (uint(w.w) << 24);
    o[1] = uint(u.x) | (uint(u.y) << 8) | (uint(u.z) << 16) | (uint(u.w) << 24);
}

// v = (-25519+1000c, -24519+1000c, -23519+1000c, -22519+1000c); w = v+short4(20000,-10000,30000,5000), u = v*short4(2,3,-2,4), lanes modulo 65536; outputs are weighted sums of the ushort lanes with weights 1,3,5,7.
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short4 v = short4(short(b[40 + c]), short(b[41 + c]), short(b[42 + c]), short(b[43 + c]));
    short4 w = v + short4(20000, -10000, 30000, 5000);
    short4 u = v * short4(2, 3, -2, 4);
    o[0] = uint(ushort(w.x)) + 3u * uint(ushort(w.y)) + 5u * uint(ushort(w.z)) + 7u * uint(ushort(w.w));
    o[1] = uint(ushort(u.x)) + 3u * uint(ushort(u.y)) + 5u * uint(ushort(u.z)) + 7u * uint(ushort(u.w));
}

// v starts (3+7c, 73+7c, 143+7c, 213+7c); v.xz=v.zx, then v=v.wzyx, then v.yw=v.wy gives (213+7c, 143+7c, 73+7c, 3+7c); o[1] packs v.wzyx.
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 v = uchar4(a[c], a[10 + c], a[20 + c], a[30 + c]);
    v.xz = v.zx;
    v = v.wzyx;
    v.yw = v.wy;
    uchar4 w = v.wzyx;
    o[0] = uint(v.x) | (uint(v.y) << 8) | (uint(v.z) << 16) | (uint(v.w) << 24);
    o[1] = uint(w.x) | (uint(w.y) << 8) | (uint(w.z) << 16) | (uint(w.w) << 24);
}

// i=c; v=(10,20,30,40), v[i]=200+c, v[(i+2)&3] increases by 100 modulo 256; t=(1000,2000,3000,4000), t[i]=-5000-100c.
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint i = c;
    uchar4 v = uchar4(10, 20, 30, 40);
    v[i] = uchar(200u + c);
    uint j = (i + 2u) & 3u;
    v[j] = uchar(v[j] + 100);
    short4 t = short4(1000, 2000, 3000, 4000);
    t[i] = short(-5000 - int(c) * 100);
    o[0] = uint(v.x) | (uint(v.y) << 8) | (uint(v.z) << 16) | (uint(v.w) << 24);
    o[1] = uint(ushort(t[i])) + 100000u * i;
}

// v = (3+7c, 73+7c, 143+7c, 213+7c); s[16..19] receives v.wzyx, s[20..21] receives v.xz, s[22..23] stay 0xEE.
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 v = uchar4(a[c], a[10 + c], a[20 + c], a[30 + c]);
    *reinterpret_cast<device uchar4 *>(s + 16) = v.wzyx;
    *reinterpret_cast<device uchar2 *>(s + 20) = v.xz;
    o[0] = uint(s[16]) | (uint(s[17]) << 8) | (uint(s[18]) << 16) | (uint(s[19]) << 24);
    o[1] = uint(s[20]) | (uint(s[21]) << 8) | (uint(s[22]) << 16) | (uint(s[23]) << 24);
}

// v = (17+1000c, 10017+1000c, 20017+1000c); helper changes v.y to 2*v.y+c; o[1] = v.x+v.z.
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint3 v = uint3(b[c], b[10 + c], b[20 + c]);
    change_y(v, c);
    o[0] = v.y;
    o[1] = v.x + v.z;
}

// v = (17+1000c, 10017+1000c, 20017+1000c, 30017+1000c), w = (111,222,333,444); mask = v > (17,11017,23017,30017); select(w,v,mask) picks v where mask is true.
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ushort4 v = ushort4(ushort(b[c]), ushort(b[10 + c]), ushort(b[20 + c]), ushort(b[30 + c]));
    ushort4 w = ushort4(111, 222, 333, 444);
    bool4 mask = v > ushort4(17, 11017, 23017, 30017);
    ushort4 r = select(w, v, mask);
    o[0] = uint(r.x) | (uint(r.y) << 16);
    o[1] = uint(r.z) | (uint(r.w) << 16);
}

// v = (3+7c, 73+7c, 143+7c, 213+7c), o[0] = as_type<uint>(v); word = (b[30+c]<<16)|b[10+c], its bytes are taken with as_type<uchar4>, byte 1 increases by 100 modulo 256, then packed back with as_type<uint>.
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar4 v = uchar4(a[c], a[10 + c], a[20 + c], a[30 + c]);
    uint word = (b[30 + c] << 16) | b[10 + c];
    uchar4 bytes = as_type<uchar4>(word);
    bytes.y = uchar(bytes.y + 100);
    o[0] = as_type<uint>(v);
    o[1] = as_type<uint>(bytes);
}

// v = (short(b[40+c]), short(b[45+c])) = (-25519+1000c, -20519+1000c); packed through as_type<int>/as_type<short2> with w.y increased by 1 for o[0]; o[1] packs abs(v.x)=25519-1000c and absdiff(v.x,v.y)=5000 as a short2.
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    short2 v = short2(short(b[40 + c]), short(b[45 + c]));
    int packed = as_type<int>(v);
    short2 w = as_type<short2>(packed);
    w.y += 1;
    short av = abs(v.x);
    short diff = short(absdiff(v.x, v.y));
    o[0] = uint(as_type<int>(w));
    o[1] = uint(as_type<int>(short2(av, diff)));
}

// word bytes are a[20+c..23+c] = (143+7c, 150+7c, 157+7c, 164+7c), as signed chars (-113+7c, -106+7c, -99+7c, -92+7c), signed sum = -410+28c; o[0] = signed sum+1000, o[1] = unsigned byte sum = 614+28c.
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint word = as_type<uint>(uchar4(a[20 + c], a[21 + c], a[22 + c], a[23 + c]));
    char x0 = char(word & 255u);
    char x1 = char((word >> 8) & 255u);
    char x2 = char((word >> 16) & 255u);
    char x3 = char((word >> 24) & 255u);
    int signed_sum = int(x0) + int(x1) + int(x2) + int(x3);
    uint unsigned_sum = (word & 255u) + ((word >> 8) & 255u) + ((word >> 16) & 255u) + ((word >> 24) & 255u);
    o[0] = uint(signed_sum + 1000);
    o[1] = unsigned_sum;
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

// alias: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{97264u,164384u},{148584u,185087u},{115390u,184510u},{167340u,205465u}}},
{"q02",{{44987u,241412u},{119764u,249461u},{194575u,257254u},{267014u,265303u}}},
{"q03",{{45028u,107275u},{191934u,113305u},{63048u,119335u},{210054u,125365u}}},
{"q04",{{223566u,166371u},{262092u,171708u},{303178u,177813u},{378752u,183918u}}},
{"q05",{{179692u,88206u},{198944u,96227u},{328476u,104248u},{347497u,112269u}}},
{"q06",{{2905u,2006u},{12538u,2148u},{5679u,2290u},{13452u,2432u}}},
{"q07",{{319136u,142081u},{357760u,148312u},{399270u,154543u},{429888u,160006u}}},
{"q08",{{497476u,187692u},{517568u,196783u},{319906u,205618u},{338997u,214709u}}},
{"q09",{{756601u,252039u},{994951u,261137u},{1238159u,270235u},{1475098u,279333u}}},
{"q10",{{505423u,176186u},{488856u,184375u},{472751u,192564u},{448145u,199985u}}},
{"q11",{{1861184u,221122u},{911174u,229199u},{1925082u,237020u},{973338u,245097u}}},
{"q12",{{204796u,413932u},{599938u,430767u},{984562u,447858u},{1378413u,464949u}}},
{"q13",{{3551u,1844u},{10190u,1964u},{7277u,1828u},{1324u,1948u}}},
{"q14",{{670163u,249244u},{709586u,257363u},{744295u,265226u},{717361u,273345u}}},
{"q15",{{669550u,260950u},{597283u,205083u},{605570u,212960u},{661463u,221093u}}},
{"q16",{{1992747u,430512u},{2409643u,445823u},{1562506u,462493u},{1984585u,478259u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Cell { uint v[8]; uint tag; };
struct Grid { uint m[4][4]; uint tag; };

static uint alias_thread(thread uint &x, thread uint &y, uint delta) {
    uint before = x;
    y = y + delta;
    uint after = x;
    return before * 3u + after * 5u + y;
}
static void bump_thread(thread uint &x, thread uint &y, uint delta) {
    x = x + delta;
    y = y + delta * 2u;
}
static uint alias_device(device uint *x, device uint *y, uint delta) {
    uint before = *x;
    *y = *y + delta;
    uint after = *x;
    return before * 7u + after * 11u + *y;
}
static void bump_device(device uint *x, device uint *y, uint delta) {
    *x = *x + delta;
    *y = *y + delta * 2u;
}
static uint alias_mixed(thread uint &x, thread uint *y, uint delta) {
    uint before = x;
    *y = *y + delta;
    uint after = x;
    return before * 13u + after * 17u + *y;
}
static void bump_mixed(thread uint &x, thread uint *y, uint delta) {
    x = x + delta;
    *y = *y + delta * 2u;
}
static uint alias_uchar_thread(thread uchar &x, thread uchar &y, uint delta) {
    uint before = (uint)x;
    y = (uchar)((uint)y + delta);
    uint after = (uint)x;
    return before * 19u + after * 23u + (uint)y;
}
static uint alias_uchar_device(device uchar *x, device uchar *y, uint delta) {
    uint before = (uint)*x;
    *y = (uchar)((uint)*y + delta);
    uint after = (uint)*x;
    return before * 29u + after * 31u + (uint)*y;
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[8];
    for (uint i = 0u; i < 8u; i++) v[i] = b[(i * 5u + c) & 63u] + (uint)a[(i * 17u + 3u) & 255u] + i * 100u;
    uint idx = 2u + (c & 1u);
    uint r = alias_thread(v[idx], v[3], (uint)a[(40u + c * 9u) & 255u] + 11u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += v[i];
    o[0] = r;
    o[1] = sum + v[idx] * 2u;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cell cell;
    for (uint i = 0u; i < 8u; i++) cell.v[i] = b[(i * 7u + 2u + c) & 63u] + (uint)a[(i * 13u + 5u) & 255u] + i * 1000u;
    cell.tag = b[10u + c] + 77u;
    uint r = alias_thread(cell.v[c], cell.v[2], (uint)a[(100u + c * 7u) & 255u] + 25u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += cell.v[i];
    o[0] = r + cell.tag;
    o[1] = sum;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = b[3u + c] + (uint)a[9];
    uint y = b[20u + c] + (uint)a[30];
    uint z = b[40u + c];
    thread uint *p = ((c & 1u) == 0u) ? &x : &y;
    uint r = alias_thread(*p, y, 37u + c * 10u + (uint)a[50]);
    o[0] = r;
    o[1] = x * 2u + y * 3u + z;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[6];
    for (uint i = 0u; i < 6u; i++) v[i] = b[(i * 11u + c) & 63u] + (uint)a[(i * 19u + 1u) & 255u];
    uint idx = (c == 3u) ? 4u : c;
    bump_thread(v[idx], v[4], (uint)a[(70u + c * 5u) & 255u] + 13u);
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) sum += v[i];
    o[0] = v[idx] * 3u + v[4] * 5u;
    o[1] = sum;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *base = reinterpret_cast<device uint *>(s);
    for (uint i = 0u; i < 8u; i++) base[i] = b[(i * 3u + c) & 63u] + (uint)a[(i * 23u + 7u) & 255u] + i * 100u;
    uint idx = (c < 2u) ? 3u : 5u;
    uint r = alias_device(&base[idx], &base[3], (uint)a[(60u + c * 3u) & 255u] + 19u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += base[i];
    o[0] = r;
    o[1] = sum;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint i = 0u; i < 16u; i++) s[i] = (uchar)((uint)a[(i * 9u + c) & 255u] + i * 3u);
    uint idx = 5u - (c & 1u) * 2u;
    uint r = alias_uchar_device(s + idx, s + 5u, 200u + c * 30u);
    uint sum = 0u;
    for (uint i = 0u; i < 16u; i++) sum += (uint)s[i];
    o[0] = r;
    o[1] = sum + (uint)s[16];
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *base = reinterpret_cast<device uint *>(s);
    for (uint i = 0u; i < 6u; i++) base[i] = b[(i * 9u + 1u + c) & 63u] + (uint)a[(i * 15u + 11u) & 255u];
    uint idx = 2u + c;
    bump_device(base + idx, base + 4u, (uint)a[(80u + c * 11u) & 255u] + 17u);
    uint sum = 0u;
    for (uint i = 0u; i < 6u; i++) sum += base[i];
    o[0] = base[idx] * 3u + base[4] * 7u;
    o[1] = sum;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *base = reinterpret_cast<device uint *>(s);
    for (uint i = 0u; i < 8u; i++) base[i] = b[(i * 13u + c) & 63u] + (uint)a[(i * 21u + 2u) & 255u] + i * 10u;
    device uint *p = ((c & 2u) == 0u) ? &base[2] : &base[6];
    uint r = alias_device(p, &base[2], (uint)a[(90u + c * 13u) & 255u] + 23u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += base[i];
    o[0] = r;
    o[1] = sum + base[6];
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[8];
    for (uint i = 0u; i < 8u; i++) v[i] = b[(i * 7u + 3u + c) & 63u] + (uint)a[(i * 17u + 9u) & 255u];
    thread uint *mid = &v[4];
    uint idx = 3u + c;
    uint r = alias_mixed(v[idx], mid, (uint)a[(110u + c * 7u) & 255u] + 29u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += v[i];
    o[0] = r;
    o[1] = sum + v[4];
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[8];
    for (uint i = 0u; i < 8u; i++) v[i] = b[(i * 5u + 4u + c) & 63u] + (uint)a[(i * 27u + 4u) & 255u] + i * 100u;
    thread uint *mid = &v[4];
    uint idx = 6u - c;
    bump_mixed(v[idx], mid, (uint)a[(120u + c * 9u) & 255u] + 31u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += v[i];
    o[0] = v[3] * 2u + v[4] * 3u + v[5] * 5u + v[idx] * 7u;
    o[1] = sum;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Cell cell;
    for (uint i = 0u; i < 8u; i++) cell.v[i] = b[(i * 11u + 5u + c) & 63u] + (uint)a[(i * 31u + 6u) & 255u];
    cell.tag = b[30u + c] + 55u;
    thread uint *mid = &cell.v[2];
    uint idx = ((c & 1u) != 0u) ? 2u : 5u;
    uint r = alias_mixed(cell.v[idx], mid, (uint)a[(130u + c * 11u) & 255u] + 37u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += cell.v[i];
    o[0] = r + cell.tag;
    o[1] = sum;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Grid g;
    for (uint i = 0u; i < 4u; i++)
        for (uint j = 0u; j < 4u; j++)
            g.m[i][j] = b[((i * 4u + j) * 3u + c) & 63u] + (uint)a[((i * 4u + j) * 11u + 2u) & 255u] + (i * 4u + j) * 10u;
    g.tag = b[50u + c] + 99u;
    thread uint *mid = &g.m[1][2];
    uint r = alias_mixed(g.m[c][2], mid, (uint)a[(140u + c * 13u) & 255u] + 41u);
    uint sum = 0u;
    for (uint i = 0u; i < 4u; i++)
        for (uint j = 0u; j < 4u; j++) sum += g.m[i][j];
    o[0] = r;
    o[1] = sum + g.tag;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar bytes[16];
    for (uint i = 0u; i < 16u; i++) bytes[i] = (uchar)((uint)a[(i * 7u + c * 3u) & 255u] + i * 5u);
    uint idx = 7u - (c & 1u) * 3u;
    uint r = alias_uchar_thread(bytes[idx], bytes[7], 180u + c * 40u);
    uint sum = 0u;
    for (uint i = 0u; i < 16u; i++) sum += (uint)bytes[i];
    o[0] = r;
    o[1] = sum;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint *base = reinterpret_cast<device uint *>(s);
    for (uint i = 0u; i < 8u; i++) base[i] = b[(i * 17u + c) & 63u] + (uint)a[(i * 29u + 8u) & 255u] + i * 1000u;
    device uint *p = &base[2];
    device uint *q = reinterpret_cast<device uint *>(s + (c + 1u) * 4u);
    uint r = alias_device(p, q, (uint)a[(150u + c * 17u) & 255u] + 43u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += base[i];
    o[0] = r;
    o[1] = sum;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[8];
    for (uint i = 0u; i < 8u; i++) v[i] = b[(i * 19u + 6u + c) & 63u] + (uint)a[(i * 37u + 10u) & 255u];
    thread uint *mid = &v[3];
    mid += (c & 1u);
    uint r = alias_mixed(v[4], mid, (uint)a[(160u + c * 19u) & 255u] + 47u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += v[i];
    o[0] = r + v[3];
    o[1] = sum;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint v[8];
    for (uint i = 0u; i < 8u; i++) v[i] = b[(i * 23u + c) & 63u] + (uint)a[(i * 41u + 12u) & 255u] + i * 100u;
    device uint *base = reinterpret_cast<device uint *>(s);
    for (uint i = 0u; i < 8u; i++) base[i] = b[(i * 29u + 7u + c) & 63u] + (uint)a[(i * 43u + 14u) & 255u];
    uint r1 = alias_thread(v[2u + (c & 1u)], v[3], (uint)a[(170u + c * 21u) & 255u] + 53u);
    base[1] = base[1] + r1 % 997u;
    uint idx = ((c & 2u) != 0u) ? 3u : 1u;
    uint r2 = alias_device(&base[1], &base[idx], (uint)a[(180u + c * 23u) & 255u] + 59u);
    thread uint *mid = &v[5];
    uint r3 = alias_mixed(v[4u + c], mid, r2 % 89u + 5u);
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) sum += v[i] + base[i];
    o[0] = r1 + r2 + r3;
    o[1] = sum;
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

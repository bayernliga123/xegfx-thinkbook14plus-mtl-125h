// lanes: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1971303u,193040u},{1992458u,183040u},{6755338u,173040u},{1971210u,163103u}}},
{"q02",{{71041586u,2004u},{71172659u,2004u},{71303732u,2004u},{71434805u,2004u}}},
{"q03",{{740365894u,67305985u},{740378379u,67305985u},{742921739u,67305985u},{1226905099u,67305985u}}},
{"q04",{{67328513u,235736075u},{235756299u,404166165u},{404184085u,572596255u},{572611871u,67305985u}}},
{"q05",{{3355640321u,235736075u},{3373075467u,404166165u},{3390510613u,572596255u},{3407945759u,67305985u}}},
{"q06",{{11003u,124233u},{11103u,124233u},{11203u,124233u},{11303u,124233u}}},
{"q07",{{150830u,1007u},{150831u,1007u},{150832u,1007u},{150833u,1007u}}},
{"q08",{{674370570u,10003111u},{674436106u,10003112u},{674501642u,10003113u},{674567178u,10003114u}}},
{"q09",{{740365904u,55080u},{740380939u,55011u},{743577099u,55011u},{1394677259u,55011u}}},
{"q10",{{387188229u,5006u},{387384837u,5006u},{387581445u,5006u},{387778053u,5006u}}},
{"q11",{{740365835u,2273079654u},{757208844u,2289922663u},{774051853u,2306765672u},{790894862u,2323608681u}}},
{"q12",{{673061140u,115u},{673061396u,116u},{673061652u,117u},{673061908u,118u}}},
{"q13",{{2151751699u,134678021u},{2151817235u,134678021u},{2151948307u,134678021u},{2152210451u,134678021u}}},
{"q14",{{268632578u,66002u},{537068034u,66002u},{1073938946u,66002u},{2147680770u,66002u}}},
{"q15",{{839329801u,9040u},{856107273u,41007u},{872884745u,7052u},{889662217u,53009u}}},
{"q16",{{67306074u,10511u},{235756299u,20522u},{408688149u,30533u},{1562451999u,40504u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct PF { uint w; packed_float3 p; uint tail; };
struct PS { packed_short3 p; uint w; };
struct Item { uint w; uchar4 col; ushort2 uv; };
struct Holder { uint4 v; uint w; };

static uint bump_lane(uint x) { return x * 3u + 5u; }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *v = (device uint4 *)s;
    v[0] = uint4(10u, 20u, 30u, 40u);
    v[0][c] = 100u + uint(a[0]);
    o[0] = v[0].x | (v[0].y << 8) | (v[0].z << 16);
    o[1] = v[0].w + (v[0].x + v[0].y + v[0].z + v[0].w) * 1000u;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *v = (device uint4 *)s;
    v[0] = uint4(1u, 2u, 3u, 4u);
    v[0].xz = uint2(50u + c, 60u + 2u * c);
    o[0] = v[0].x | (v[0].y << 8) | (v[0].z << 16) | (v[0].w << 24);
    o[1] = v[0].y * 1000u + v[0].w;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint4 tg[2];
    tg[0] = uint4(1u, 2u, 3u, 4u);
    tg[1] = uint4(11u, 22u, 33u, 44u);
    tg[1][c] = 70u + c;
    o[0] = tg[1].x | (tg[1].y << 8) | (tg[1].z << 16) | (tg[1].w << 24);
    o[1] = tg[0].x | (tg[0].y << 8) | (tg[0].z << 16) | (tg[0].w << 24);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 arr[4];
    arr[0] = uint4(1u, 2u, 3u, 4u);
    arr[1] = uint4(11u, 12u, 13u, 14u);
    arr[2] = uint4(21u, 22u, 23u, 24u);
    arr[3] = uint4(31u, 32u, 33u, 34u);
    thread uint4 *p = arr;
    p += c;
    p->y = 90u + c;
    uint4 v = arr[c];
    uint4 n = arr[(c + 1u) & 3u];
    o[0] = v.x | (v.y << 8) | (v.z << 16) | (v.w << 24);
    o[1] = n.x | (n.y << 8) | (n.z << 16) | (n.w << 24);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *v = (device uint4 *)s;
    for (uint i = 0u; i < 4u; i++) {
        v[i] = uint4(i * 10u + 1u, i * 10u + 2u, i * 10u + 3u, i * 10u + 4u);
    }
    device uint4 *p = v + c;
    p->w = 200u + c;
    uint4 x = v[c];
    uint4 n = v[(c + 1u) & 3u];
    o[0] = x.x | (x.y << 8) | (x.z << 16) | (x.w << 24);
    o[1] = n.x | (n.y << 8) | (n.z << 16) | (n.w << 24);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device PF *q = (device PF *)s;
    q->w = 123456u;
    q->p = packed_float3(1.0f, 2.0f, 3.0f);
    q->tail = 777u;
    q->p.y = float(10u + c);
    o[0] = uint(q->p.x) * 10000u + uint(q->p.y) * 100u + uint(q->p.z);
    o[1] = q->w + q->tail;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    PS t;
    t.p = packed_short3(short(5), short(-2), short(7));
    t.w = 999u;
    t.p.z = short(20 + int(c));
    o[0] = uint(int(t.p.x) + 10) * 10000u + uint(int(t.p.y) + 10) * 100u + uint(int(t.p.z) + 10);
    o[1] = t.w + uint(int(t.p.y) + 10);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Item *m = (device Item *)s;
    m->w = 111u;
    m->col = uchar4(10, 20, 30, 40);
    m->uv = ushort2(1000, 2000);
    m->col.z = uchar(50u + c);
    m->uv.y = ushort(3000u + c);
    o[0] = uint(m->col.x) | (uint(m->col.y) << 8) | (uint(m->col.z) << 16) | (uint(m->col.w) << 24);
    o[1] = uint(m->uv.x) * 10000u + uint(m->uv.y) + m->w;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Holder src;
    src.v = uint4(11u, 22u, 33u, 44u);
    src.w = 55u;
    src.v[c] = 80u + c;
    Holder dst = src;
    o[0] = dst.v.x | (dst.v.y << 8) | (dst.v.z << 16) | (dst.v.w << 24);
    o[1] = dst.w * 1000u + src.v.x;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 v[1];
    v[0] = uint4(5u, 6u, 7u, 8u);
    v[0].z = bump_lane(v[0].x + c);
    v[0].w = bump_lane(v[0].y);
    o[0] = v[0].x | (v[0].y << 8) | (v[0].z << 16) | (v[0].w << 24);
    o[1] = v[0].x * 1000u + v[0].y;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint4 arr[3];
    arr[0] = uint4(1u, 2u, 3u, 4u);
    arr[1] = uint4(10u, 20u, 30u, 40u);
    arr[2] = uint4(100u, 110u, 120u, 130u);
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 4u; j++) {
            arr[i][j] += i + j + c;
        }
    }
    o[0] = arr[1].x | (arr[1].y << 8) | (arr[1].z << 16) | (arr[1].w << 24);
    o[1] = arr[2].x | (arr[2].y << 8) | (arr[2].z << 16) | (arr[2].w << 24);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *v = (device uint4 *)s;
    v[0] = uint4(10u, 20u, 30u, 40u);
    v[0].y += 5u + c;
    v[0].x += uint(a[1]);
    o[0] = v[0].x | (v[0].y << 8) | (v[0].z << 16) | (v[0].w << 24);
    o[1] = v[0].x + v[0].y + v[0].z + v[0].w;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint4 tg[2];
    tg[0] = uint4(16u, 32u, 64u, 128u);
    tg[1] = uint4(5u, 6u, 7u, 8u);
    tg[0].z |= (1u << c);
    tg[0].x |= 3u;
    o[0] = tg[0].x | (tg[0].y << 8) | (tg[0].z << 16) | (tg[0].w << 24);
    o[1] = tg[1].x | (tg[1].y << 8) | (tg[1].z << 16) | (tg[1].w << 24);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Holder t;
    t.v = uint4(1u, 2u, 3u, 4u);
    t.w = 66u;
    t.v.w <<= (2u + c);
    t.v.x <<= 1u;
    o[0] = t.v.x | (t.v.y << 8) | (t.v.z << 16) | (t.v.w << 24);
    o[1] = t.w * 1000u + t.v.y;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device uint4 *v = (device uint4 *)s;
    v[0] = uint4(9u, 8u, 7u, 6u);
    v[0].yw = uint2(40u + c, 50u + c);
    o[0] = v[0].x | (v[0].y << 8) | (v[0].z << 16) | (v[0].w << 24);
    o[1] = v[0][c] * 1000u + v[0][(c + 1u) & 3u];
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Item *items = (device Item *)s;
    for (uint i = 0u; i < 4u; i++) {
        items[i].w = i + 1u;
        items[i].col = uchar4(uchar(i * 10u + 1u), uchar(i * 10u + 2u), uchar(i * 10u + 3u), uchar(i * 10u + 4u));
        items[i].uv = ushort2(ushort(400u + i), ushort(600u + i));
    }
    device Item *p = items + c;
    p->col[c] = uchar(90u + c);
    p->uv.x = ushort(500u + c);
    o[0] = uint(p->col.x) | (uint(p->col.y) << 8) | (uint(p->col.z) << 16) | (uint(p->col.w) << 24);
    o[1] = p->w * 10000u + uint(p->uv.x) + uint(items[(c + 1u) & 3u].col.x);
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

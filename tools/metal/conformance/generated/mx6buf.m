// mx6buf: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{9955u,16340u},{18692u,22389u},{17941u,28376u},{17584u,14425u}}},
{"q02",{{26617u,23481u},{28937u,25596u},{30966u,48677u},{33286u,50792u}}},
{"q03",{{47701u,20951u},{49708u,20991u},{72718u,21142u},{53722u,21071u}}},
{"q04",{{56405u,49608u},{59624u,57693u},{62489u,55716u},{65708u,63801u}}},
{"q05",{{22419u,29917u},{24469u,36933u},{38343u,43975u},{36032u,32952u}}},
{"q06",{{2328u,68017u},{1234u,57047u},{1249u,68048u},{2414u,68078u}}},
{"q07",{{27049u,104539u},{18690u,96337u},{2847u,104441u},{52688u,108545u}}},
{"q08",{{2862u,125511u},{3141u,77624u},{3420u,29737u},{3442u,29739u}}},
{"q09",{{18765u,5942u},{18682u,6056u},{18599u,6426u},{18158u,6300u}}},
{"q10",{{22450u,190225u},{22667u,246451u},{23016u,282421u},{23595u,338647u}}},
{"q11",{{23629u,93700u},{24692u,117748u},{23787u,99790u},{24594u,123724u}}},
{"q12",{{42955u,14724u},{50829u,14899u},{58861u,15012u},{57811u,15187u}}},
{"q13",{{53852u,18519u},{22858u,18976u},{2076u,18623u},{18746u,19024u}}},
{"q14",{{81941u,22331u},{84969u,22372u},{84247u,22644u},{93560u,22703u}}},
{"q15",{{49439u,58075u},{58574u,52242u},{3551u,66347u},{56882u,70576u}}},
{"q16",{{58799u,81419u},{49771u,72384u},{50585u,73411u},{51655u,74438u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Leaf { uint v; uint w; };
struct Mid { Leaf cell[3]; uint tag; };
struct Outer { Mid item[4]; uint tail; };
struct LeafS { ushort x; ushort y; uint z; };
struct MidS { LeafS cell[4]; ushort tag; ushort pad; };
struct OuterS { MidS item[3]; uint tail; };
struct LeafB { uchar x; uchar y; ushort z; uint w; };
struct MidB { LeafB cell[5]; uint tag; };
struct OuterB { MidB item[3]; uint tail; };
struct LeafI { int v; int w; };
struct MidI { LeafI cell[3]; int tag; };
struct OuterI { MidI item[4]; int tail; };
void fillOuter(thread Outer &x, device const uchar *a, device const uint *b, uint base) {
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            x.item[i].cell[j].v = uint(a[(base + i * 11u + j * 7u) & 255u]) + i * 100u + j;
            x.item[i].cell[j].w = b[(base + i * 5u + j * 3u) & 63u] + j * 10u;
        }
        x.item[i].tag = 1000u + base * 17u + i * 31u;
    }
    x.tail = 7000u + base;
}
void fillOuterDev(device Outer *x, device const uchar *a, device const uint *b, uint base) {
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            x->item[i].cell[j].v = uint(a[(base + i * 13u + j * 5u) & 255u]) + i * 200u + j * 3u;
            x->item[i].cell[j].w = b[(base + i * 7u + j) & 63u] + i;
        }
        x->item[i].tag = 2000u + base * 19u + i * 37u;
    }
    x->tail = 8000u + base;
}
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer x;
    fillOuter(x, a, b, 3u + c);
    Mid copy = x.item[(c + 1u) & 3u];
    thread Mid *p = &x.item[1];
    if ((c & 1u) != 0u) { p = &x.item[2]; }
    Leaf leaf = p->cell[c % 3u];
    o[0] = copy.cell[2].v + copy.tag + leaf.w + x.item[3].cell[0].v;
    o[1] = p->tag + copy.cell[0].w + x.tail + uint(s[0]);
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Outer *d = (device Outer *)s;
    fillOuterDev(d, a, b, 10u + c * 2u);
    uint i = (c + 2u) & 3u;
    Mid copy = d->item[i];
    device Mid *p = &d->item[0];
    if (c >= 2u) { p = &d->item[3]; }
    p->cell[1].v += 50u + c;
    Leaf leaf = p->cell[1];
    o[0] = copy.cell[1].v + leaf.v + d->item[2].cell[2].w;
    o[1] = copy.tag + p->tag + leaf.w + d->tail;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Outer *d = (device Outer *)s;
    fillOuterDev(d, a, b, 21u + c);
    Outer x = *d;
    thread Mid *p = &x.item[0];
    if ((c & 2u) != 0u) { p = &x.item[(c + 1u) & 3u]; }
    p->cell[2].w += 900u;
    Mid copy = x.item[3];
    o[0] = p->cell[2].w + d->item[0].cell[2].w + copy.cell[0].v;
    o[1] = x.tail + d->tail + p->tag + copy.tag;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer x;
    fillOuter(x, a, b, 30u + c * 3u);
    device Outer *d = (device Outer *)s;
    *d = x;
    x.item[1].cell[1].v += 5000u;
    device Mid *p = &d->item[1];
    if (c == 1u || c == 3u) { p = &d->item[2]; }
    Mid copy = *p;
    o[0] = copy.cell[1].v + x.item[1].cell[1].v + d->item[3].cell[2].w;
    o[1] = copy.tag + copy.cell[2].w + d->tail;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    OuterS x;
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 4u; j++) {
            x.item[i].cell[j].x = ushort(uint(a[(40u + c + i * 17u + j * 9u) & 255u]) + i * 300u + j);
            x.item[i].cell[j].y = ushort(b[(i * 9u + j * 4u + c) & 63u] & 1023u);
            x.item[i].cell[j].z = b[(20u + i * 6u + j + c) & 63u];
        }
        x.item[i].tag = ushort(400u + i * 13u + c);
        x.item[i].pad = ushort(50u + i);
    }
    x.tail = 9100u + c;
    MidS copy = x.item[c % 3u];
    thread MidS *p = &x.item[2];
    if (c < 2u) { p = &x.item[0]; }
    LeafS leaf = p->cell[(c + 1u) & 3u];
    o[0] = uint(copy.cell[3].x) + uint(leaf.y) + leaf.z + uint(s[1]);
    o[1] = uint(copy.tag) + uint(p->tag) + copy.cell[0].z + x.tail;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device OuterS *d = (device OuterS *)s;
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 4u; j++) {
            d->item[i].cell[j].x = ushort(uint(a[(60u + i * 21u + j * 3u + c) & 255u]) + j * 100u);
            d->item[i].cell[j].y = ushort(700u + i * 40u + j * 7u + c);
            d->item[i].cell[j].z = b[(30u + i * 11u + j * 2u) & 63u];
        }
        d->item[i].tag = ushort(800u + i * 29u);
        d->item[i].pad = ushort(9u + i + c);
    }
    d->tail = 9200u + c;
    MidS copy = d->item[1];
    copy.cell[2].x = ushort(uint(copy.cell[2].x) + 1000u + c);
    device MidS *p = &d->item[0];
    if ((c & 1u) != 0u) { p = &d->item[2]; }
    d->item[(c + 1u) % 3u] = copy;
    o[0] = uint(p->cell[1].x) + uint(d->item[1].cell[2].x) + uint(copy.cell[0].y);
    o[1] = uint(p->tag) + d->item[2].cell[3].z + d->tail;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    OuterB x;
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 5u; j++) {
            x.item[i].cell[j].x = a[(70u + c * 5u + i * 23u + j * 11u) & 255u];
            x.item[i].cell[j].y = uchar(uint(a[(90u + i * 7u + j * 13u) & 255u]) + c);
            x.item[i].cell[j].z = ushort(b[(i * 13u + j * 6u + c) & 63u] & 2047u);
            x.item[i].cell[j].w = b[(40u + i * 4u + j) & 63u] + i;
        }
        x.item[i].tag = 3000u + i * 101u + c;
    }
    x.tail = 9300u + c;
    MidB copy = x.item[(c + 2u) % 3u];
    thread LeafB *p = &x.item[1].cell[0];
    if (c >= 2u) { p = &x.item[1].cell[4]; }
    LeafB leaf = *p;
    o[0] = uint(copy.cell[4].x) * 256u + uint(leaf.y) + uint(copy.cell[1].z) + uint(s[2]);
    o[1] = copy.tag + leaf.w + copy.cell[0].w + x.tail;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device OuterB *d = (device OuterB *)s;
    for (uint i = 0u; i < 3u; i++) {
        for (uint j = 0u; j < 5u; j++) {
            d->item[i].cell[j].x = a[(100u + i * 29u + j * 7u + c * 3u) & 255u];
            d->item[i].cell[j].y = a[(120u + i * 3u + j * 17u) & 255u];
            d->item[i].cell[j].z = ushort(1000u + i * 100u + j * 10u + c);
            d->item[i].cell[j].w = b[(50u + i * 8u + j * 3u) & 63u];
        }
        d->item[i].tag = 4000u + i * 111u + c;
    }
    d->tail = 9400u + c;
    device MidB *p = &d->item[2];
    if ((c & 2u) == 0u) { p = &d->item[c & 1u]; }
    MidB copy = *p;
    copy.cell[0].w += 77u;
    o[0] = uint(copy.cell[3].x) + uint(p->cell[3].y) * 10u + uint(copy.cell[2].z);
    o[1] = copy.tag + copy.cell[0].w + p->cell[4].w + d->tail;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    OuterI x;
    for (uint i = 0u; i < 4u; i++) {
        for (uint j = 0u; j < 3u; j++) {
            x.item[i].cell[j].v = int(a[(130u + c + i * 19u + j * 7u) & 255u]) - 100 - int(i) * 10;
            x.item[i].cell[j].w = int(b[(i * 10u + j * 5u + c) & 63u] & 511u) - 200;
        }
        x.item[i].tag = -500 - int(i) * 37 + int(c);
    }
    x.tail = 9500 + int(c);
    MidI copy = x.item[c];
    thread MidI *p = &x.item[3];
    if (c < 3u) { p = &x.item[c + 1u]; }
    LeafI leaf = p->cell[1];
    int sum = copy.cell[0].v + copy.cell[2].w + leaf.v + leaf.w + copy.tag + p->tag + x.tail + int(s[3]);
    o[0] = uint(sum + 10000);
    o[1] = uint(copy.cell[1].v - leaf.w + 5000) + uint(x.item[0].cell[0].w + 1000);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer x;
    fillOuter(x, a, b, 140u + c * 7u);
    uint sum = 0u;
    uint wsum = 0u;
    for (uint i = 0u; i < 4u; i++) {
        Mid copy = x.item[i];
        thread Mid *p = &x.item[i];
        if (i == c) { p = &x.item[(i + 2u) & 3u]; }
        sum += copy.cell[(i + c) % 3u].v + p->tag;
        wsum += copy.cell[2].w + p->cell[0].w;
    }
    o[0] = sum + x.tail + uint(s[4]);
    o[1] = wsum + x.item[c].cell[1].v;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Outer *d = (device Outer *)s;
    fillOuterDev(d, a, b, 150u + c);
    device Mid *p = &d->item[0];
    if ((c & 1u) != 0u) { p = &d->item[1]; }
    uint sum = 0u;
    uint wsum = 0u;
    for (uint i = 0u; i < 3u; i++) {
        Mid copy = *p;
        sum += copy.cell[i].v + copy.tag;
        wsum += p->cell[2].w;
        if (i < 2u) { p++; }
    }
    o[0] = sum + d->tail;
    o[1] = wsum + d->item[3].cell[c % 3u].v;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer x;
    fillOuter(x, a, b, 160u + c * 5u);
    thread Leaf *p = &x.item[2].cell[0];
    if (c != 0u) { p += c % 3u; }
    Leaf copy = *p;
    thread Mid *q = &x.item[2];
    if ((c & 2u) != 0u) { q = &x.item[0]; }
    o[0] = copy.v + copy.w + q->cell[1].v + uint(s[5]);
    o[1] = q->tag + x.item[2].tag + x.tail;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer x;
    Outer y;
    fillOuter(x, a, b, 170u + c);
    fillOuter(y, a, b, 190u + c * 3u);
    thread Mid *p = &x.item[(c + 1u) & 3u];
    if ((c & 1u) != 0u) { p = &y.item[(c + 2u) & 3u]; }
    Mid copy = *p;
    copy.cell[0].v += 123u;
    o[0] = copy.cell[0].v + p->cell[0].v + copy.cell[2].w;
    o[1] = copy.tag + x.tail + y.tail + uint(s[6]);
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device Outer *d0 = (device Outer *)s;
    device Outer *d1 = (device Outer *)(s + 128);
    fillOuterDev(d0, a, b, 200u + c * 2u);
    fillOuterDev(d1, a, b, 220u + c);
    device Mid *p = &d0->item[3];
    if (c >= 2u) { p = &d1->item[c - 2u]; }
    Mid copy = *p;
    o[0] = copy.cell[1].v + p->cell[1].w + d0->item[0].cell[0].v + d1->item[3].cell[2].w;
    o[1] = copy.tag + d0->tail + d1->tail;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer x;
    fillOuter(x, a, b, 230u + c * 4u);
    thread Mid *p = &x.item[1];
    if ((c & 2u) != 0u) { p = &x.item[3]; }
    uint k = (c + 1u) & 3u;
    Mid tmp = x.item[0];
    x.item[0] = x.item[k];
    x.item[k] = tmp;
    Leaf leafTmp = x.item[2].cell[0];
    x.item[2].cell[0] = x.item[2].cell[2];
    x.item[2].cell[2] = leafTmp;
    o[0] = p->cell[1].v + x.item[0].cell[2].w + x.item[2].cell[0].v;
    o[1] = p->tag + x.item[k].tag + x.item[2].cell[2].w + uint(s[7]);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Outer x;
    fillOuter(x, a, b, 240u + c);
    device Outer *d = (device Outer *)s;
    fillOuterDev(d, a, b, 10u + c * 9u);
    d->item[1] = x.item[(c + 2u) & 3u];
    d->item[3] = x.item[0];
    device Mid *p = &d->item[1];
    if ((c & 1u) != 0u) { p = &d->item[3]; }
    Mid copy = *p;
    x.item[2] = copy;
    o[0] = x.item[2].cell[2].v + copy.cell[0].w + d->item[2].cell[1].v;
    o[1] = copy.tag + x.tail + d->tail + p->cell[1].w;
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

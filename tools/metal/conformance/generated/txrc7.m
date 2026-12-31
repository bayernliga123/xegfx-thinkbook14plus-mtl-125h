// txrc7: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{21958u,78u},{23402u,82u},{25102u,89u},{26546u,95u}}},
{"q02",{{21958u,78u},{34534u,127u},{35078u,177u},{31526u,226u}}},
{"q03",{{21958u,78u},{36234u,132u},{34382u,190u},{32274u,244u}}},
{"q04",{{28246u,101u},{26546u,95u},{25102u,89u},{23402u,82u}}},
{"q05",{{27974u,276u},{31526u,226u},{35078u,177u},{34534u,127u}}},
{"q06",{{30166u,302u},{32274u,244u},{34382u,190u},{36234u,132u}}},
{"q07",{{27974u,276u},{29130u,233u},{34382u,190u},{39378u,145u}}},
{"q08",{{28246u,101u},{39378u,145u},{34382u,190u},{29130u,233u}}},
{"q09",{{36234u,132u},{37934u,140u},{39378u,145u},{41078u,152u}}},
{"q10",{{36234u,132u},{32682u,183u},{29130u,233u},{25578u,284u}}},
{"q11",{{36234u,132u},{34382u,190u},{32274u,244u},{30166u,302u}}},
{"q12",{{35826u,194u},{34382u,190u},{32682u,183u},{35078u,177u}}},
{"q13",{{30574u,239u},{34382u,190u},{37934u,140u},{25102u,89u}}},
{"q14",{{21958u,78u},{30574u,239u},{41078u,152u},{25578u,284u}}},
{"q15",{{32682u,183u},{31526u,226u},{26546u,95u},{37934u,140u}}},
{"q16",{{21958u,78u},{28246u,101u},{27974u,276u},{30166u,302u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Rec { uchar kind; ushort code; uint weight; ulong stamp; };
struct RowSum { uint code; uint weight; };
RowSum sumRowA(thread Rec *row) { RowSum r; r.code = 0u; r.weight = 0u; for (uint k = 0u; k < 4u; k++) { r.code += uint(row[k].code); r.weight += row[k].weight; } return r; }
RowSum sumRowB(thread Rec *row) { RowSum r; r.code = 0u; r.weight = 0u; thread Rec *cur = row; for (uint k = 0u; k < 4u; k++) { r.code += uint(cur->code); r.weight += cur->weight; cur++; } return r; }
RowSum sumRowC(thread Rec *row) { RowSum r; r.code = uint(row[0].code) + uint(row[1].code) + uint(row[2].code) + uint(row[3].code); r.weight = row[0].weight + row[1].weight + row[2].weight + row[3].weight; return r; }
RowSum sumRowD(thread Rec *row) { RowSum r; r.code = 0u; r.weight = 0u; uint k = 0u; while (k < 4u) { r.code += uint(row[k].code); r.weight += row[k].weight; k++; } return r; }

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = c; uint sy = 0u; uint dx = 0u; uint dy = 0u;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        rec[y][x].kind = uchar(v);
        rec[y][x].code = ushort(v >> 8u);
        rec[y][x].weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        rec[y][x].stamp = ulong(rec[y][x].weight) * 23ul + ulong(rec[y][x].kind);
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowA(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = 0u; uint sy = c; uint dx = 4u; uint dy = 0u;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        thread Rec tmp;
        tmp.kind = uchar(v);
        tmp.code = ushort(v >> 8u);
        tmp.weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        tmp.stamp = ulong(tmp.weight * 23u + uint(tmp.kind));
        rec[y][x] = tmp;
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowB(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = c; uint sy = c; uint dx = 0u; uint dy = 4u;
    for (uint y = 0u; y < 4u; y++) { thread Rec *row = rec[y]; for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        row[x].kind = uchar(v);
        row[x].code = ushort(v >> 8u);
        row[x].weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        row[x].stamp = ulong(row[x].weight) * 23ul + ulong(row[x].kind);
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowC(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = 4u - c; uint sy = 0u; uint dx = 4u; uint dy = 4u;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint2 pos = uint2(sx + x, sy + y);
        uint2 tpos = uint2(sx + y, sy + x);
        uint v = t0.read(pos).x;
        thread Rec tmp;
        tmp.kind = uchar(v);
        tmp.code = ushort(v >> 8u);
        tmp.weight = t0.read(tpos).x & 4095u;
        tmp.stamp = ulong(tmp.weight) * 23ul + ulong(tmp.kind);
        rec[y][x] = tmp;
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowD(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = 0u; uint sy = 4u - c; uint dx = c; uint dy = 0u;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        rec[y][x].kind = uchar(v);
        rec[y][x].code = ushort(v >> 8u);
        rec[y][x].weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        rec[y][x].stamp = ulong(rec[y][x].weight) * 23ul + ulong(rec[y][x].kind);
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowA(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = 4u - c; uint sy = 4u - c; uint dx = 0u; uint dy = c;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        thread Rec tmp;
        tmp.kind = uchar(v);
        tmp.code = ushort(v >> 8u);
        tmp.weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        tmp.stamp = ulong(tmp.weight * 23u + uint(tmp.kind));
        rec[y][x] = tmp;
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowB(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = c; uint sy = 4u - c; uint dx = 4u - c; uint dy = 0u;
    for (uint y = 0u; y < 4u; y++) { thread Rec *row = rec[y]; for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        row[x].kind = uchar(v);
        row[x].code = ushort(v >> 8u);
        row[x].weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        row[x].stamp = ulong(row[x].weight) * 23ul + ulong(row[x].kind);
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowC(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = 4u - c; uint sy = c; uint dx = 0u; uint dy = 4u - c;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint2 pos = uint2(sx + x, sy + y);
        uint2 tpos = uint2(sx + y, sy + x);
        uint v = t0.read(pos).x;
        thread Rec tmp;
        tmp.kind = uchar(v);
        tmp.code = ushort(v >> 8u);
        tmp.weight = t0.read(tpos).x & 4095u;
        tmp.stamp = ulong(tmp.weight) * 23ul + ulong(tmp.kind);
        rec[y][x] = tmp;
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowD(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = c + 1u; uint sy = 1u; uint dx = 1u; uint dy = 1u;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        rec[y][x].kind = uchar(v);
        rec[y][x].code = ushort(v >> 8u);
        rec[y][x].weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        rec[y][x].stamp = ulong(rec[y][x].weight) * 23ul + ulong(rec[y][x].kind);
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowA(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = 1u; uint sy = c + 1u; uint dx = 3u; uint dy = 1u;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        thread Rec tmp;
        tmp.kind = uchar(v);
        tmp.code = ushort(v >> 8u);
        tmp.weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        tmp.stamp = ulong(tmp.weight * 23u + uint(tmp.kind));
        rec[y][x] = tmp;
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowB(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = c + 1u; uint sy = c + 1u; uint dx = 1u; uint dy = 3u;
    for (uint y = 0u; y < 4u; y++) { thread Rec *row = rec[y]; for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        row[x].kind = uchar(v);
        row[x].code = ushort(v >> 8u);
        row[x].weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        row[x].stamp = ulong(row[x].weight) * 23ul + ulong(row[x].kind);
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowC(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = 3u - c; uint sy = 2u; uint dx = 2u; uint dy = 2u;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint2 pos = uint2(sx + x, sy + y);
        uint2 tpos = uint2(sx + y, sy + x);
        uint v = t0.read(pos).x;
        thread Rec tmp;
        tmp.kind = uchar(v);
        tmp.code = ushort(v >> 8u);
        tmp.weight = t0.read(tpos).x & 4095u;
        tmp.stamp = ulong(tmp.weight) * 23ul + ulong(tmp.kind);
        rec[y][x] = tmp;
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowD(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = 2u; uint sy = 3u - c; uint dx = 4u; uint dy = 1u;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        rec[y][x].kind = uchar(v);
        rec[y][x].code = ushort(v >> 8u);
        rec[y][x].weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        rec[y][x].stamp = ulong(rec[y][x].weight) * 23ul + ulong(rec[y][x].kind);
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowA(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = (2u * c) % 5u; uint sy = (3u * c) % 5u; uint dx = 1u; uint dy = 4u;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        thread Rec tmp;
        tmp.kind = uchar(v);
        tmp.code = ushort(v >> 8u);
        tmp.weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        tmp.stamp = ulong(tmp.weight * 23u + uint(tmp.kind));
        rec[y][x] = tmp;
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowB(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = c ^ 1u; uint sy = c ^ 2u; uint dx = 4u; uint dy = 2u;
    for (uint y = 0u; y < 4u; y++) { thread Rec *row = rec[y]; for (uint x = 0u; x < 4u; x++) {
        uint v = t0.read(uint2(sx + x, sy + y)).x;
        row[x].kind = uchar(v);
        row[x].code = ushort(v >> 8u);
        row[x].weight = t0.read(uint2(sx + y, sy + x)).x & 4095u;
        row[x].stamp = ulong(row[x].weight) * 23ul + ulong(row[x].kind);
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowC(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    thread Rec rec[4][4];
    uint sx = (c & 1u) ? 4u : 0u; uint sy = (c & 2u) ? 4u : 0u; uint dx = 2u; uint dy = 4u;
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        uint2 pos = uint2(sx + x, sy + y);
        uint2 tpos = uint2(sx + y, sy + x);
        uint v = t0.read(pos).x;
        thread Rec tmp;
        tmp.kind = uchar(v);
        tmp.code = ushort(v >> 8u);
        tmp.weight = t0.read(tpos).x & 4095u;
        tmp.stamp = ulong(tmp.weight) * 23ul + ulong(tmp.kind);
        rec[y][x] = tmp;
    } }
    uint totalCode = 0u; uint totalWeight = 0u;
    for (uint y = 0u; y < 4u; y++) { RowSum part = sumRowD(rec[y]); totalCode += part.code; totalWeight += part.weight; }
    for (uint y = 0u; y < 4u; y++) { for (uint x = 0u; x < 4u; x++) {
        t1.write(uint4(uint(rec[y][x].kind), uint(rec[y][x].code), rec[y][x].weight, 1u), uint2(dx + y, dy + x));
    } }
    thread Rec copied = rec[1][2];
    copied.kind = uchar(copied.kind + 7);
    o[0] = totalWeight + uint(copied.kind);
    o[1] = totalCode;
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], o = [d newBufferWithLength:16 options:0], sc = [d newBufferWithLength:256 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    id<MTLTexture> t[4]; uint32_t px[64]; __fp16 hp[64];
    for (int i = 0; i < 4; i++) { MTLTextureDescriptor *D = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:i == 2 ? MTLPixelFormatRGBA16Float : MTLPixelFormatR32Uint width:i < 2 ? 8 : 4 height:i < 2 ? 8 : 4 mipmapped:NO];
        if (i == 3) { D.textureType = MTLTextureType2DArray; D.arrayLength = 3; } D.usage = i == 1 ? MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite : MTLTextureUsageShaderRead; t[i] = [d newTextureWithDescriptor:D]; }
    for (int i = 0; i < 64; i++) px[i] = i * 100 + 7; [t[0] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
    for (int i = 0; i < 16; i++) { hp[i*4] = i % 4; hp[i*4+1] = i / 4; hp[i*4+2] = i; hp[i*4+3] = 1; } [t[2] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:hp bytesPerRow:32];
    for (int z = 0; z < 3; z++) { for (int i = 0; i < 16; i++) px[i] = z * 100 + i; [t[3] replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 slice:z withBytes:px bytesPerRow:16 bytesPerImage:64]; }
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(T[k].n)] error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(o.contents, 0xff, 16); memset(sc.contents, 0xee, 256); memset(px, 0, sizeof px); [t[1] replaceRegion:MTLRegionMake2D(0,0,8,8) mipmapLevel:0 withBytes:px bytesPerRow:32];
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [cb computeCommandEncoder]; [x setComputePipelineState:p];
            [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBuffer:o offset:0 atIndex:2]; [x setBytes:&c length:4 atIndex:3]; [x setBuffer:sc offset:0 atIndex:4]; for (int i = 0; i < 4; i++) [x setTexture:t[i] atIndex:i];
            [x dispatchThreads:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [x endEncoding]; [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)o.contents; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

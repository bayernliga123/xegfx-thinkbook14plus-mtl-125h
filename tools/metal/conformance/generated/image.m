// image: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1056u,117u},{1098u,122u},{1161u,129u},{1224u,136u}}},
{"q02",{{504u,2056u},{392u,1800u},{520u,1800u},{632u,2056u}}},
{"q03",{{402784512u,3u},{2286240061u,195u},{4176143581u,683u},{1747461410u,111u}}},
{"q04",{{66u,1050624u},{6372u,2169880u},{10663u,3748905u},{16970u,5392706u}}},
{"q05",{{6490048u,298u},{7734992u,332u},{9045729u,369u},{10290674u,404u}}},
{"q06",{{215u,54976u},{216u,55200u},{217u,55424u},{217u,55648u}}},
{"q07",{{36u,501u},{36u,501u},{28u,500u},{28u,505u}}},
{"q08",{{192u,41255u},{192u,6255u},{69u,6255u},{69u,6220u}}},
{"q09",{{2u,117508352u},{3u,151126529u},{3u,150996227u},{2u,151127809u}}},
{"q10",{{421477791u,1033836831u},{2787362224u,3316688419u},{3969193111u,345500821u},{2981506849u,790737334u}}},
{"q11",{{1228932729u,18752u},{1052772473u,16064u},{1581254777u,24128u},{767559289u,11712u}}},
{"q12",{{10767u,29443u},{10956u,31242u},{33027u,33041u},{33216u,34840u}}},
{"q13",{{1891715u,3007389u},{2007306u,3007841u},{25745u,3000100u},{141336u,3000552u}}},
{"q14",{{141u,136u},{173u,88u},{200u,17u},{223u,288u}}},
{"q15",{{16u,1400u},{16u,1528u},{16u,1656u},{16u,1784u}}},
{"q16",{{246768u,1107966723u},{254192u,46857155u},{270832u,3263871875u},{296688u,2185919299u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Rgb { uint r; uint g; uint b; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int x = int(c);
    int y = 2;
    uint sum = 0u;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            int cx = clamp(x + dx, 0, 7);
            int cy = clamp(y + dy, 0, 7);
            sum += uint(a[cy * 8 + cx]);
        }
    }
    o[0] = sum;
    o[1] = (sum + 4u) / 9u;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 3u + c;
    uint y = 3u;
    int p00 = int(a[(y - 1u) * 8u + x - 1u]);
    int p10 = int(a[(y - 1u) * 8u + x]);
    int p20 = int(a[(y - 1u) * 8u + x + 1u]);
    int p01 = int(a[y * 8u + x - 1u]);
    int p21 = int(a[y * 8u + x + 1u]);
    int p02 = int(a[(y + 1u) * 8u + x - 1u]);
    int p12 = int(a[(y + 1u) * 8u + x]);
    int p22 = int(a[(y + 1u) * 8u + x + 1u]);
    int gx = -p00 + p20 - 2 * p01 + 2 * p21 - p02 + p22;
    int gy = -p00 - 2 * p10 - p20 + p02 + 2 * p12 + p22;
    o[0] = uint(abs(gx) + abs(gy));
    o[1] = uint(gx + 2000);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    device const uchar4 *p = (device const uchar4 *)(a + c * 16u);
    uchar4 px = *p;
    uint alpha = uint(px.w);
    uint4 pm = uint4((uint(px.x) * alpha + 127u) / 255u,
                     (uint(px.y) * alpha + 127u) / 255u,
                     (uint(px.z) * alpha + 127u) / 255u,
                     alpha);
    o[0] = pm.x | (pm.y << 8) | (pm.z << 16) | (pm.w << 24);
    o[1] = pm.x + pm.y + pm.z;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint r = uint(a[c * 3u]);
    uint g = uint(a[c * 3u + 1u]);
    uint bl = uint(a[c * 3u + 2u]);
    ushort packed = ushort(((r >> 3) << 11) | ((g >> 2) << 5) | (bl >> 3));
    uint r5 = (uint(packed) >> 11) & 31u;
    uint g6 = (uint(packed) >> 5) & 63u;
    uint b5 = uint(packed) & 31u;
    uint ur = (r5 << 3) | (r5 >> 2);
    uint ug = (g6 << 2) | (g6 >> 4);
    uint ub = (b5 << 3) | (b5 >> 2);
    o[0] = uint(packed);
    o[1] = ur | (ug << 8) | (ub << 16);
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int yy = int(a[10u + c]);
    int cb = int(a[20u + c]) - 128;
    int cr = int(a[30u + c]) - 128;
    Rgb rgb;
    rgb.r = uint(clamp(((yy << 16) + 91881 * cr) >> 16, 0, 255));
    rgb.g = uint(clamp(((yy << 16) - 22554 * cb - 46802 * cr) >> 16, 0, 255));
    rgb.b = uint(clamp(((yy << 16) + 116130 * cb) >> 16, 0, 255));
    o[0] = rgb.r | (rgb.g << 8) | (rgb.b << 16);
    o[1] = rgb.r + rgb.g + rgb.b;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint fx = 64u + c * 32u;
    uint fy = 128u;
    uint p00 = uint(a[3u * 8u + 2u]);
    uint p10 = uint(a[3u * 8u + 3u]);
    uint p01 = uint(a[4u * 8u + 2u]);
    uint p11 = uint(a[4u * 8u + 3u]);
    uint num = (p00 * (256u - fx) + p10 * fx) * (256u - fy)
             + (p01 * (256u - fx) + p11 * fx) * fy;
    o[0] = (num + 32768u) >> 16;
    o[1] = num >> 8;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    threadgroup uint hist[16];
    for (uint i = 0u; i < 16u; i++) hist[i] = 0u;
    for (uint k = 0u; k < 64u; k++) hist[uint(a[c * 64u + k]) >> 4]++;
    uint cum = 0u;
    for (uint i = 0u; i < 8u; i++) cum += hist[i];
    uint best = 0u;
    uint arg = 0u;
    for (uint i = 0u; i < 16u; i++) {
        if (hist[i] > best) { best = hist[i]; arg = i; }
    }
    o[0] = cum;
    o[1] = best * 100u + arg;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = 3u + c;
    uint y = 4u;
    uint v[9];
    uint n = 0u;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            v[n++] = uint(a[uint(int(y) + dy) * 8u + uint(int(x) + dx)]);
        }
    }
    for (uint i = 0u; i < 9u; i++) {
        for (uint j = 0u; j + 1u < 9u - i; j++) {
            if (v[j] > v[j + 1u]) {
                uint t = v[j]; v[j] = v[j + 1u]; v[j + 1u] = t;
            }
        }
    }
    o[0] = v[4];
    o[1] = v[0] * 1000u + v[8];
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint cur = uint(a[c * 16u]) >> 6;
    uint run = 1u;
    uint out = 0u;
    for (uint i = 1u; i < 16u; i++) {
        uint v = uint(a[c * 16u + i]) >> 6;
        if (v == cur) {
            run++;
        } else {
            s[out++] = uchar(cur);
            s[out++] = uchar(run);
            cur = v;
            run = 1u;
        }
    }
    s[out++] = uchar(cur);
    s[out++] = uchar(run);
    o[0] = out / 2u;
    o[1] = uint(s[0]) | (uint(s[1]) << 8) | (uint(s[2]) << 16) | (uint(s[3]) << 24);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint crc = 0xFFFFFFFFu;
    for (uint i = 0u; i < 16u; i++) {
        crc ^= uint(a[c * 16u + i]);
        for (uint k = 0u; k < 8u; k++) {
            uint mask = 0u - (crc & 1u);
            crc = (crc >> 1) ^ (0xEDB88320u & mask);
        }
    }
    crc ^= 0xFFFFFFFFu;
    o[0] = crc;
    o[1] = (crc >> 16) | (crc << 16);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint ad_a = 1u;
    uint ad_b = 0u;
    for (uint i = 0u; i < 16u; i++) {
        ad_a = (ad_a + uint(a[32u + c * 16u + i])) % 65521u;
        ad_b = (ad_b + ad_a) % 65521u;
    }
    o[0] = (ad_b << 16) | ad_a;
    o[1] = ad_b;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = uint(a[c]);
    uint y = uint(a[16u + c]);
    uint m = 0u;
    for (uint i = 0u; i < 8u; i++) {
        m |= ((x >> i) & 1u) << (2u * i);
        m |= ((y >> i) & 1u) << (2u * i + 1u);
    }
    ushort code = ushort(m);
    uint dx = 0u;
    uint dy = 0u;
    for (uint i = 0u; i < 8u; i++) {
        dx |= ((uint(code) >> (2u * i)) & 1u) << i;
        dy |= ((uint(code) >> (2u * i + 1u)) & 1u) << i;
    }
    o[0] = uint(code);
    o[1] = dx | (dy << 8);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    s[0] = uchar(0x80u | (uint(a[c]) & 0x7Fu));
    s[1] = uchar(0x80u | (uint(a[8u + c]) & 0x7Fu));
    s[2] = uchar(uint(a[16u + c]) & 0x7Fu);
    uint value = 0u;
    uint shift = 0u;
    uint used = 0u;
    for (uint i = 0u; i < 5u; i++) {
        uint byte = uint(s[i]);
        value |= (byte & 0x7Fu) << shift;
        shift += 7u;
        used++;
        if ((byte & 0x80u) == 0u) break;
    }
    o[0] = value;
    o[1] = used * 1000000u + (value >> 8);
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint n = b[20u + c * 10u];
    uint r = 256u;
    for (uint i = 0u; i < 16u; i++) {
        uint nr = (r + n / r) / 2u;
        if (nr >= r) break;
        r = nr;
    }
    o[0] = r;
    o[1] = n - r * r;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int x = 0;
    int y = int(c);
    int x1 = 15;
    int y1 = 10;
    int dx = 15;
    int dy = abs(y1 - y);
    int err = dx - dy;
    for (uint step = 0u; step < 64u; step++) {
        s[y * 16 + x] = uchar(1);
        if (x == x1 && y == y1) break;
        int e2 = 2 * err;
        if (e2 > -dy) { err -= dy; x++; }
        if (e2 < dx) { err += dx; y++; }
    }
    uint count = 0u;
    uint checksum = 0u;
    for (uint i = 0u; i < 256u; i++) {
        if (s[i] == uchar(1)) { count++; checksum += i; }
    }
    o[0] = count;
    o[1] = checksum;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    for (uint y = 0u; y < 8u; y++) {
        for (uint x = 0u; x < 8u; x++) {
            s[x * 8u + y] = a[c * 64u + y * 8u + x];
        }
    }
    uint checksum = 0u;
    for (uint i = 0u; i < 64u; i++) checksum += uint(s[i]) * (i + 1u);
    o[0] = checksum;
    o[1] = uint(s[0]) | (uint(s[1]) << 8) | (uint(s[8]) << 16) | (uint(s[9]) << 24);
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

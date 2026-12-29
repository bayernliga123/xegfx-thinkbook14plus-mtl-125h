// imgflt: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{2607u,5214u},{2707u,5414u},{2807u,5614u},{2907u,5814u}}},
{"q02",{{3407u,38u},{3507u,38u},{3607u,38u},{3707u,38u}}},
{"q03",{{2607u,5214u},{2707u,5414u},{2807u,5614u},{2907u,5814u}}},
{"q04",{{1807u,3407u},{1907u,3507u},{2007u,3607u},{2107u,3707u}}},
{"q05",{{0u,40u},{1u,56u},{2u,72u},{3u,88u}}},
{"q06",{{1357u,5428u},{1457u,5828u},{1557u,6228u},{1657u,6628u}}},
{"q07",{{34512u,13242u},{36112u,13842u},{37712u,14442u},{39312u,15042u}}},
{"q08",{{13u,37291u},{13u,38591u},{13u,39891u},{13u,41191u}}},
{"q09",{{2000u,15500u},{3000u,22000u},{4000u,28500u},{5000u,35000u}}},
{"q10",{{0u,1740u},{0u,1807u},{5u,2057u},{5u,2057u}}},
{"q11",{{3607u,32463u},{3607u,90175u},{3607u,176743u},{3507u,284067u}}},
{"q12",{{3u,3825u},{3u,9225u},{3u,29025u},{6u,36450u}}},
{"q13",{{1673u,1707u},{2473u,2507u},{3273u,3307u},{4073u,4107u}}},
{"q14",{{3207u,285352u},{3307u,298952u},{3407u,312552u},{3507u,326152u}}},
{"q15",{{12u,1u},{12u,2u},{12u,1u},{12u,1u}}},
{"q16",{{4u,62u},{4u,23u},{4u,46u},{8u,23u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct Cand { int x; int y; int d; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int cx = 2 + int(c);
    int cy = 3;
    uint v[9];
    int n = 0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            v[n++] = t0.read(uint2(uint(cx + dx), uint(cy + dy))).x;
        }
    }
    for (int i = 0; i < 8; i++) {
        for (int j = 0; j < 8 - i; j++) {
            if (v[j] > v[j + 1]) {
                uint tmp = v[j];
                v[j] = v[j + 1];
                v[j + 1] = tmp;
            }
        }
    }
    o[0] = v[4];
    o[1] = v[0] + v[8];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int cx = 2 + int(c);
    int cy = 4;
    uint center = t0.read(uint2(uint(cx), uint(cy))).x;
    uint sum = 0;
    uint wsum = 0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            uint val = t0.read(uint2(uint(cx + dx), uint(cy + dy))).x;
            int diff = abs(int(val) - int(center));
            int spatial = (dx == 0 && dy == 0) ? 4 : ((dx == 0 || dy == 0) ? 2 : 1);
            int rangeW = (diff < 150) ? 3 : ((diff < 900) ? 2 : 1);
            uint w = uint(spatial * rangeW);
            sum += w * val;
            wsum += w;
        }
    }
    o[0] = sum / wsum;
    o[1] = wsum;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    const uint w[5] = {1u, 2u, 3u, 2u, 1u};
    int cx = 2 + int(c);
    int cy = 3;
    uint tmp[5];
    for (int j = 0; j < 5; j++) {
        uint acc = 0;
        for (int i = 0; i < 5; i++) {
            acc += w[i] * t0.read(uint2(uint(cx - 2 + i), uint(cy - 2 + j))).x;
        }
        tmp[j] = acc / 9u;
    }
    uint acc = 0;
    for (int j = 0; j < 5; j++) {
        acc += w[j] * tmp[j];
    }
    o[0] = acc / 9u;
    o[1] = tmp[0] + tmp[4];
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    const int se[3][3] = {{0, 1, 0}, {1, 1, 1}, {0, 1, 0}};
    int cx = 2 + int(c);
    int cy = 3;
    uint ero = 1000000u;
    uint dil = 0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            if (se[dy + 1][dx + 1] != 0) {
                uint val = t0.read(uint2(uint(cx + dx), uint(cy + dy))).x;
                ero = min(ero, val);
                dil = max(dil, val);
            }
        }
    }
    o[0] = ero;
    o[1] = dil;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint count[8] = {0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u};
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            uint val = t0.read(uint2(uint(int(c) + x), uint(1 + y))).x;
            int bin = int((val / 100u) % 8u);
            count[bin]++;
        }
    }
    int peak = 0;
    uint checksum = 0;
    for (int i = 0; i < 8; i++) {
        if (count[i] > count[peak]) {
            peak = i;
        }
        checksum += count[i] * uint(i + 1);
    }
    o[0] = uint(peak);
    o[1] = checksum;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint lvl0[16];
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            lvl0[y * 4 + x] = t0.read(uint2(uint(int(c) + x), uint(y))).x;
        }
    }
    uint lvl1[4];
    for (int y = 0; y < 2; y++) {
        for (int x = 0; x < 2; x++) {
            lvl1[y * 2 + x] = (lvl0[(2 * y) * 4 + 2 * x] + lvl0[(2 * y) * 4 + 2 * x + 1] +
                                lvl0[(2 * y + 1) * 4 + 2 * x] + lvl0[(2 * y + 1) * 4 + 2 * x + 1]) / 4u;
        }
    }
    uint sum = lvl1[0] + lvl1[1] + lvl1[2] + lvl1[3];
    o[0] = sum / 4u;
    o[1] = sum;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int ii[5][5];
    for (int y = 0; y < 5; y++) {
        for (int x = 0; x < 5; x++) {
            ii[y][x] = 0;
        }
    }
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            int val = int(t0.read(uint2(uint(int(c) + x), uint(1 + y))).x);
            ii[y + 1][x + 1] = val + ii[y][x + 1] + ii[y + 1][x] - ii[y][x];
        }
    }
    o[0] = uint(ii[4][4]);
    o[1] = uint(ii[3][4] - ii[1][4] - ii[3][1] + ii[1][1]);
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint vals[16];
    uint mask[16];
    uint visited[16];
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            int i = y * 4 + x;
            vals[i] = t0.read(uint2(uint(int(c) + x), uint(2 + y))).x;
            mask[i] = ((int(vals[i] / 100u) % 5) != int(c)) ? 1u : 0u;
            visited[i] = 0u;
        }
    }
    const int dxs[4] = {1, -1, 0, 0};
    const int dys[4] = {0, 0, 1, -1};
    int stack[16];
    int sp = 0;
    stack[sp++] = 4;
    visited[4] = 1u;
    uint count = 0;
    uint sum = 0;
    while (sp > 0) {
        int cur = stack[--sp];
        count++;
        sum += vals[cur];
        int cx = cur % 4;
        int cy = cur / 4;
        for (int k = 0; k < 4; k++) {
            int nx = cx + dxs[k];
            int ny = cy + dys[k];
            if (nx >= 0 && nx < 4 && ny >= 0 && ny < 4) {
                int ni = ny * 4 + nx;
                if (mask[ni] != 0u && visited[ni] == 0u) {
                    visited[ni] = 1u;
                    stack[sp++] = ni;
                }
            }
        }
    }
    o[0] = count;
    o[1] = sum;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int buf[8];
    int y = 2 + int(c);
    for (int x = 0; x < 8; x++) {
        buf[x] = int(t0.read(uint2(uint(x), uint(y))).x);
    }
    int sum = 0;
    int last = 0;
    for (int x = 0; x < 8; x++) {
        int q = ((buf[x] + 250) / 500) * 500;
        int err = buf[x] - q;
        if (x < 7) {
            buf[x + 1] += err * 7 / 16;
        }
        sum += q;
        last = q;
    }
    o[0] = uint(last);
    o[1] = uint(sum);
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint count[8] = {0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u};
    uint sums[8] = {0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u};
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            uint val = t0.read(uint2(uint(int(c) + x), uint(1 + y))).x;
            int idx = int(val / 100u);
            int r = idx % 8;
            int g = idx / 8;
            int bl = (idx * 3) % 8;
            int bucket = ((r >= 4) ? 4 : 0) | ((g >= 4) ? 2 : 0) | ((bl >= 4) ? 1 : 0);
            count[bucket]++;
            sums[bucket] += val;
        }
    }
    int peak = 0;
    for (int i = 1; i < 8; i++) {
        if (count[i] > count[peak]) {
            peak = i;
        }
    }
    o[0] = uint(peak);
    o[1] = sums[peak] / count[peak];
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int r = int(c) + 1;
    uint sum = 0;
    uint count = 0;
    for (int dy = -r; dy <= r; dy++) {
        for (int dx = -r; dx <= r; dx++) {
            int sx = clamp(4 + dx, 0, 7);
            int sy = clamp(4 + dy, 0, 7);
            sum += t0.read(uint2(uint(sx), uint(sy))).x;
            count++;
        }
    }
    o[0] = sum / count;
    o[1] = sum;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    const uint3 pal[8] = {uint3(0u, 0u, 0u), uint3(255u, 0u, 0u), uint3(0u, 255u, 0u), uint3(0u, 0u, 255u),
                          uint3(255u, 255u, 0u), uint3(0u, 255u, 255u), uint3(255u, 0u, 255u), uint3(255u, 255u, 255u)};
    float4 tex = t2.read(uint2(c, 1u));
    int3 target = int3(tex.xyz * 60.0f);
    int best = 0;
    int bestDist = 1000000;
    for (int i = 0; i < 8; i++) {
        int3 diff = int3(int(pal[i].x), int(pal[i].y), int(pal[i].z)) - target;
        int dist = (diff.x * diff.x + diff.y * diff.y + diff.z * diff.z);
        if (dist < bestDist) {
            bestDist = dist;
            best = i;
        }
    }
    o[0] = uint(best);
    o[1] = uint(bestDist);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int cy = 2 + int(c);
    uint sum = 0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            int sx = (dx < 0) ? -dx : dx;
            sum += t0.read(uint2(uint(sx), uint(cy + dy))).x;
        }
    }
    o[0] = sum / 9u;
    o[1] = t0.read(uint2(1u, uint(cy))).x;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint src[16];
    uint dst[16];
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            src[y * 4 + x] = t0.read(uint2(uint(int(c) + x), uint(1 + y))).x;
        }
    }
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            dst[x * 4 + (3 - y)] = src[y * 4 + x];
        }
    }
    uint checksum = 0;
    for (int i = 0; i < 16; i++) {
        checksum += dst[i] * uint(i + 1);
    }
    o[0] = dst[0];
    o[1] = checksum;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int y = 2 + int(c);
    int band[3][8];
    for (int dy = 0; dy < 3; dy++) {
        for (int x = 0; x < 8; x++) {
            band[dy][x] = int(t0.read(uint2(uint(x), uint(y - 1 + dy))).x / 100u) % 6;
        }
    }
    int bestMag = -1;
    int bestX = 0;
    for (int x = 1; x <= 6; x++) {
        int gx = (band[0][x + 1] + 2 * band[1][x + 1] + band[2][x + 1]) -
                 (band[0][x - 1] + 2 * band[1][x - 1] + band[2][x - 1]);
        int gy = (band[2][x - 1] + 2 * band[2][x] + band[2][x + 1]) -
                 (band[0][x - 1] + 2 * band[0][x] + band[0][x + 1]);
        int mag = abs(gx) + abs(gy);
        if (mag > bestMag) {
            bestMag = mag;
            bestX = x;
        }
    }
    o[0] = uint(bestMag);
    o[1] = uint(bestX);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int px = 4;
    int py = 2 + int(c);
    Cand cand[9];
    int n = 0;
    for (int dy = -2; dy <= 2; dy += 2) {
        for (int dx = -2; dx <= 2; dx += 2) {
            cand[n].x = px + dx;
            cand[n].y = py + dy;
            cand[n].d = dx * dx + dy * dy;
            n++;
        }
    }
    int bestDist = 1000000;
    int bestCode = 99;
    for (int i = 0; i < 9; i++) {
        uint val = t0.read(uint2(uint(cand[i].x), uint(cand[i].y))).x;
        bool seed = ((cand[i].x * 3 + cand[i].y * 5) % 7 == 0) && (val != 0u);
        if (seed && cand[i].d < bestDist) {
            bestDist = cand[i].d;
            bestCode = cand[i].x * 10 + cand[i].y;
        }
    }
    o[0] = uint(bestDist);
    o[1] = uint(bestCode);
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

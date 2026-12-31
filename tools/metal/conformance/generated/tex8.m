// tex8: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{23463u,5214u},{24363u,5414u},{25263u,5614u},{26163u,5814u}}},
{"q02",{{807u,700u},{1607u,700u},{2407u,700u},{3207u,700u}}},
{"q03",{{1228u,1628u},{4428u,4828u},{7628u,8028u},{10828u,11228u}}},
{"q04",{{9063u,4800u},{16263u,4800u},{23463u,4800u},{30663u,4800u}}},
{"q05",{{24u,200u},{2741u,300u},{9065u,500u},{18989u,700u}}},
{"q06",{{2u,4u},{2u,6u},{1u,8u},{1u,8u}}},
{"q07",{{0u,10u},{1u,10u},{2u,10u},{3u,10u}}},
{"q08",{{1300000u,3407u},{1300000u,3507u},{1300000u,3607u},{1300000u,3707u}}},
{"q09",{{6u,1307u},{5u,2007u},{4u,2707u},{3u,3407u}}},
{"q10",{{808u,2u},{909u,13u},{1010u,24u},{1111u,35u}}},
{"q11",{{2u,204u},{2u,205u},{2u,206u},{2u,207u}}},
{"q12",{{4u,13756u},{5u,14056u},{5u,14356u},{5u,14656u}}},
{"q13",{{8u,40u},{8u,80u},{8u,120u},{8u,160u}}},
{"q14",{{7u,900u},{7u,900u},{7u,900u},{7u,900u}}},
{"q15",{{8017u,17u},{9017u,129u},{10017u,241u},{11017u,97u}}},
{"q16",{{34776u,0u},{36376u,0u},{37976u,0u},{39576u,0u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct MinMax {
    uint mn;
    uint mx;
};

struct Pal {
    uint mul;
    uint add;
};

struct CacheEntry {
    uint key;
    uint value;
    bool valid;
};

constant Pal kPalette[4] = {{2u, 10u}, {3u, 20u}, {5u, 30u}, {7u, 40u}};

void fill9(texture2d<uint> t, uint cx, uint cy, thread uint (&arr)[9]) {
    uint n = 0u;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            arr[n++] = t.read(uint2(uint(int(cx) + dx), uint(int(cy) + dy))).x;
        }
    }
}

MinMax scanRow(texture2d<uint> t, uint y) {
    MinMax r;
    r.mn = t.read(uint2(0u, y)).x;
    r.mx = r.mn;
    for (uint x = 1u; x < 8u; x++) {
        uint v = t.read(uint2(x, y)).x;
        r.mn = min(r.mn, v);
        r.mx = max(r.mx, v);
    }
    return r;
}

float4 fetchTexel(texture2d<float> t, sampler smp, float2 p) {
    return t.sample(smp, p);
}

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint arr[9];
    fill9(t0, 2u + c, 3u, arr);
    uint sum = 0u;
    for (uint i = 0u; i < 9u; i++) sum += arr[i];
    o[0] = sum;
    o[1] = arr[0] + arr[8];
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    MinMax r = scanRow(t0, 1u + c);
    o[0] = r.mn;
    o[1] = r.mx - r.mn;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint evenAcc = 0u;
    uint oddAcc = 0u;
    for (uint x = 0u; x < 8u; x++) {
        uint v = t0.read(uint2(x, c)).x;
        thread uint *p = ((x & 1u) == 0u) ? &evenAcc : &oddAcc;
        *p += v;
    }
    o[0] = evenAcc;
    o[1] = oddAcc;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint rowSum[8];
    for (uint y = 0u; y < 8u; y++) {
        uint sum = 0u;
        for (uint x = 1u; x < 4u; x++) sum += t0.read(uint2(x, y)).x;
        rowSum[y] = sum;
    }
    o[0] = rowSum[c] + rowSum[c + 1u] + rowSum[c + 2u];
    o[1] = rowSum[c + 2u] - rowSum[c];
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    Pal p = kPalette[c];
    uint v0 = t0.read(uint2(c, c)).x * p.mul + p.add;
    uint v1 = t0.read(uint2(c + 1u, c)).x * p.mul + p.add;
    o[0] = v0;
    o[1] = v1 - v0;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint prev = t0.read(uint2(0u, 2u + c)).x / 1000u;
    uint runs = 1u;
    uint cur = 1u;
    uint longest = 1u;
    for (uint x = 1u; x < 8u; x++) {
        uint bucket = t0.read(uint2(x, 2u + c)).x / 1000u;
        if (bucket == prev) {
            cur++;
        } else {
            runs++;
            cur = 1u;
            prev = bucket;
        }
        longest = max(longest, cur);
    }
    o[0] = runs;
    o[1] = longest;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint candidate = 0u;
    int votes = 0;
    for (uint y = c; y < c + 2u; y++) {
        for (uint x = 0u; x < 8u; x++) {
            uint v = t0.read(uint2(x, y)).x / 1000u;
            if (votes == 0) {
                candidate = v;
                votes = 1;
            } else if (v == candidate) {
                votes++;
            } else {
                votes--;
            }
        }
    }
    uint count = 0u;
    for (uint y = c; y < c + 2u; y++) {
        for (uint x = 0u; x < 8u; x++) {
            if (t0.read(uint2(x, y)).x / 1000u == candidate) count++;
        }
    }
    o[0] = candidate;
    o[1] = count;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint cx = 2u + c;
    int center = int(t0.read(uint2(cx, 4u)).x);
    int d[4];
    d[0] = int(t0.read(uint2(cx - 1u, 4u)).x) - center;
    d[1] = int(t0.read(uint2(cx + 1u, 4u)).x) - center;
    d[2] = int(t0.read(uint2(cx, 3u)).x) - center;
    d[3] = int(t0.read(uint2(cx, 5u)).x) - center;
    uint score = 0u;
    for (uint i = 0u; i < 4u; i++) score += uint(d[i] * d[i]);
    o[0] = score;
    o[1] = uint(center);
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint threshold = 1400u + 700u * c;
    uint count = 0u;
    uint last = 0u;
    for (uint x = 0u; x < 8u; x++) {
        uint v = t0.read(uint2(x, 1u + c)).x;
        if (v > threshold) break;
        count++;
        last = v;
    }
    o[0] = count;
    o[1] = last;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    constexpr sampler sClamp(coord::normalized, filter::nearest, address::clamp_to_edge);
    constexpr sampler sRepeat(coord::normalized, filter::nearest, address::repeat);
    float u = float(c) * 0.25f + 0.125f;
    float4 first = fetchTexel(t2, sClamp, float2(u, 0.625f));
    float4 second = fetchTexel(t2, sRepeat, float2(u + 1.0f, -0.375f));
    o[0] = uint(first.z * 100.0f + second.z);
    o[1] = uint(first.x * 10.0f + first.y + second.x);
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint bestLayer = 0u;
    uint bestValue = t3.read(uint2(c, 1u), 0u).x;
    for (uint layer = 1u; layer < 3u; layer++) {
        uint v = t3.read(uint2(c, 1u), layer).x;
        if (v > bestValue) {
            bestValue = v;
            bestLayer = layer;
        }
    }
    o[0] = bestLayer;
    o[1] = bestValue;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    CacheEntry cache[4];
    for (uint i = 0u; i < 4u; i++) {
        cache[i].key = 0u;
        cache[i].value = 0u;
        cache[i].valid = false;
    }
    uint keys[8] = {c, 1u, c, 2u, 1u, 3u, c, 2u};
    uint nextSlot = 0u;
    uint hits = 0u;
    uint sum = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint key = keys[i];
        uint value = 0u;
        bool found = false;
        for (uint j = 0u; j < 4u; j++) {
            if (cache[j].valid && cache[j].key == key) {
                value = cache[j].value;
                found = true;
            }
        }
        if (found) {
            hits++;
        } else {
            value = t0.read(uint2(key, 2u)).x;
            cache[nextSlot].key = key;
            cache[nextSlot].value = value;
            cache[nextSlot].valid = true;
            nextSlot++;
        }
        sum += value;
    }
    o[0] = hits;
    o[1] = sum;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint tmpl[4];
    for (int dy = 0; dy < 2; dy++) {
        for (int dx = 0; dx < 2; dx++) {
            tmpl[dy * 2 + dx] = t0.read(uint2(uint(3 + dx), uint(2 + int(c) + dy))).x + 10u * (c + 1u);
        }
    }
    uint bestSad = 0xffffffffu;
    uint bestIndex = 0u;
    uint index = 0u;
    for (int oy = -1; oy <= 1; oy++) {
        for (int ox = -1; ox <= 1; ox++) {
            uint sad = 0u;
            for (int dy = 0; dy < 2; dy++) {
                for (int dx = 0; dx < 2; dx++) {
                    int diff = int(tmpl[dy * 2 + dx]) - int(t0.read(uint2(uint(2 + ox + dx), uint(1 + int(c) + oy + dy))).x);
                    sad += uint(diff >= 0 ? diff : -diff);
                }
            }
            if (sad < bestSad) {
                bestSad = sad;
                bestIndex = index;
            }
            index++;
        }
    }
    o[0] = bestIndex;
    o[1] = bestSad;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    int dx[8] = {1, 1, 0, -1, -1, -1, 0, 1};
    int dy[8] = {0, -1, -1, -1, 0, 1, 1, 1};
    int cx = 3 + int(c);
    int center = int(t0.read(uint2(uint(cx), 3u)).x);
    uint bestDir = 0u;
    int bestDiff = -1000000;
    for (uint i = 0u; i < 8u; i++) {
        int diff = int(t0.read(uint2(uint(cx + dx[i]), uint(3 + dy[i]))).x) - center;
        if (diff > bestDiff) {
            bestDiff = diff;
            bestDir = i;
        }
    }
    o[0] = bestDir;
    o[1] = uint(bestDiff);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    float4 v = t2.read(uint2(c, 2u));
    o[0] = b[uint(v.z)];
    o[1] = uint(a[uint(v.x) * 16u + uint(v.y)]);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint, access::read_write> t1 [[texture(1)]], texture2d<float> t2 [[texture(2)]], texture2d_array<uint> t3 [[texture(3)]]) {
    uint tile[4][4];
    for (uint y = 0u; y < 4u; y++) {
        for (uint x = 0u; x < 4u; x++) {
            tile[y][x] = t0.read(uint2(x + c, y + 1u)).x + x * 10u + y;
            t1.write(uint4(tile[y][x], 0u, 0u, 0u), uint2(x, y));
        }
    }
    uint sum = 0u;
    uint mismatches = 0u;
    for (uint y = 0u; y < 4u; y++) {
        for (uint x = 0u; x < 4u; x++) {
            uint v = t1.read(uint2(x, y)).x;
            sum += v;
            if (v != tile[y][x]) mismatches++;
        }
    }
    o[0] = sum;
    o[1] = mismatches;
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

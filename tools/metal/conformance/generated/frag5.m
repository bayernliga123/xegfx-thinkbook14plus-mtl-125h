// frag5: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{230u,24u},{940u,94u},{1312u,164u},{655u,234u}}},
{"q02",{{250u,9u},{500u,19u},{750u,32u},{1000u,46u}}},
{"q03",{{19u,38u},{70u,102u},{134u,166u},{217u,230u}}},
{"q04",{{0u,16u},{255u,23u},{0u,32u},{255u,39u}}},
{"q05",{{44u,16u},{44u,16u},{76u,20u},{140u,36u}}},
{"q06",{{64u,48u},{100u,39u},{144u,28u},{196u,15u}}},
{"q07",{{234u,500u},{227u,333u},{224u,250u},{221u,200u}}},
{"q08",{{78u,100u},{80u,140u},{64u,156u},{52u,164u}}},
{"q09",{{78u,167u},{134u,223u},{190u,45u},{12u,101u}}},
{"q10",{{24u,8u},{4u,10u},{24u,4u},{84u,10u}}},
{"q11",{{102u,255u},{140u,68u},{247u,238u},{81u,51u}}},
{"q12",{{1164u,209u},{1761u,309u},{2368u,409u},{577u,109u}}},
{"q13",{{255u,0u},{180u,1u},{120u,2u},{60u,3u}}},
{"q14",{{506u,65u},{308u,83u},{209u,92u},{209u,92u}}},
{"q15",{{27u,45u},{601u,97u},{224u,87u},{170u,99u}}},
{"q16",{{1400u,800u},{1100u,400u},{950u,200u},{875u,100u}}},
};
int main(void) { alarm(40); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct VOut { float4 pos [[position]]; float2 uv; float w; uint id [[flat]]; float3 n; };
struct FOut { uint2 col [[color(0)]]; float depth [[depth(any)]]; };
vertex VOut vs(uint v [[vertex_id]], constant uint &c [[buffer(3)]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); VOut o; o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0.5, 1); o.uv = p * 8; o.w = p.x * 4 + 1; o.id = c * 10 + 3; o.n = float3(p.y * 8, 2, p.x * 8); return o; }
fragment uint2 q01(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float ly[4] = {0.8f, 0.6f, 0.0f, -0.6f};
    float lz[4] = {0.6f, 0.8f, 1.0f, 0.8f};
    float3 n = float3(0.0f, 0.6f, 0.8f);
    float3 l = float3(0.0f, ly[c], lz[c]);
    float lambert = max(dot(n, l), 0.0f);
    uint albedo = uint(a[in.id]);
    return uint2(uint(round(lambert * float(albedo) * 10.0f)), albedo);
}
fragment uint2 q02(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint sx = uint(round(in.uv.x * 4.0f)) / 8u;
    uint sy = uint(round(in.uv.y * 4.0f)) / 8u;
    uint lit = 0u;
    uint sum = 0u;
    for (uint dy = 0u; dy < 2u; dy++) {
        for (uint dx = 0u; dx < 2u; dx++) {
            float4 tex = t.read(uint2(sx + dx, sy + dy), 0u);
            if (tex.z <= float(9u + 2u * c)) {
                lit += 1u;
                sum += uint(tex.z);
            }
        }
    }
    return uint2(lit * 250u, sum);
}
fragment uint2 q03(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint tab[5] = {0u, 32u, 96u, 160u, 256u};
    uint x = uint(a[5]) + 64u * c;
    uint seg = min(x / 64u, 3u);
    uint y = tab[seg] + (x - 64u * seg) * (tab[seg + 1u] - tab[seg]) / 64u;
    return uint2(y, x);
}
fragment uint2 q04(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint qx = uint(round(in.uv.x * 4.0f));
    uint qy = uint(round(in.uv.y * 4.0f));
    uint cx = qx * (c + 2u) / 4u;
    uint cy = qy * (c + 2u) / 4u;
    uint parity = (cx + cy) & 1u;
    return uint2(parity * 255u, cx + cy);
}
fragment uint2 q05(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    int qx = int(round(in.uv.x * 4.0f));
    int qy = int(round(in.uv.y * 4.0f));
    int dx = qx - int(8u + 4u * c);
    int dy = qy - 20;
    int circle = dx * dx + dy * dy - 64 + 100;
    int qbx = abs(dx) - 6;
    int qby = abs(qy - 24) - 4;
    int ox = max(qbx, 0);
    int oy = max(qby, 0);
    int inside = min(max(qbx, qby), 0);
    int box = ox * ox + oy * oy - inside * inside + 20;
    return uint2(uint(circle), uint(box));
}
fragment uint2 q06(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    int qx = int(round(in.uv.x * 4.0f));
    int qy = int(round(in.uv.y * 4.0f));
    int dx = qx - int(6u - c);
    int dy = qy - 22;
    int d2 = dx * dx + dy * dy;
    if (d2 < 9 || d2 > 64) discard_fragment();
    return uint2(uint(d2 * 4), uint(64 - d2));
}
fragment FOut q07(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint qz = uint(round(in.pos.z * 4.0f));
    uint den = 2u + c;
    float fog = saturate(float(qz - 1u) / float(den));
    uint scene = uint(a[30]);
    uint blended = (scene * (den - 1u) + 255u + den / 2u) / den;
    FOut out;
    out.col = uint2(blended, uint(round(fog * 1000.0f)));
    out.depth = in.pos.z;
    return out;
}
fragment uint2 q08(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float2 acc = float2(0.0f, 0.0f);
    float accA = 0.0f;
    for (int i = 0; i < 5; i++) {
        float alpha = min(float(i + 2) * float(c + 1u) / 16.0f, 1.0f);
        float weight = (1.0f - accA) * alpha;
        acc += weight * float2(float(30 + 35 * i), float(180 - 25 * i));
        accA += weight;
        if (accA >= 0.999f) break;
    }
    return uint2(uint(round(acc.x)), uint(round(acc.y)));
}
fragment uint2 q09(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint pal[8] = {12u, 45u, 78u, 101u, 134u, 167u, 190u, 223u};
    uint px = uint(round(in.uv.x * 4.0f)) / 4u;
    uint py = uint(round(in.uv.y * 4.0f)) / 4u;
    uint idx = (in.id + px + py) & 7u;
    return uint2(pal[idx], pal[(idx + 3u) & 7u]);
}
fragment uint2 q10(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    int qx = int(round(in.uv.x * 4.0f));
    int qy = int(round(in.uv.y * 4.0f));
    int best = 1000;
    int second = 1000;
    int cell = 0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            int cx = 2 + dx;
            int cy = 5 + dy;
            int hx = (cx * 31 + cy * 17 + int(c) * 7) % 4;
            int hy = (cx * 13 + cy * 29 + int(c) * 11) % 4;
            int fx = cx * 4 + hx;
            int fy = cy * 4 + hy;
            int d = (qx - fx) * (qx - fx) + (qy - fy) * (qy - fy);
            if (d < best) {
                second = best;
                best = d;
                cell = (dy + 1) * 3 + (dx + 1);
            } else if (d < second) {
                second = d;
            }
        }
    }
    return uint2(uint(best * 10 + cell), uint(second));
}
fragment uint2 q11(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    int qx = int(round(in.uv.x * 4.0f)) + int(c);
    int qy = int(round(in.uv.y * 4.0f));
    int lx = qx / 4;
    int ly = qy / 4;
    int fx = qx & 3;
    int fy = qy & 3;
    uint total = 0u;
    uint h00 = 0u;
    for (int dy = 0; dy < 2; dy++) {
        for (int dx = 0; dx < 2; dx++) {
            uint h = ((uint(lx + dx) * 37u + uint(ly + dy) * 17u + c * 5u) & 15u) * 17u;
            if (dx == 0 && dy == 0) h00 = h;
            uint wx = uint(dx == 0 ? 4 - fx : fx);
            uint wy = uint(dy == 0 ? 4 - fy : fy);
            total += h * wx * wy;
        }
    }
    return uint2((total + 8u) / 16u, h00);
}
fragment uint2 q12(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint px = uint(round(in.uv.x * 4.0f)) / 4u;
    uint py = uint(round(in.uv.y * 4.0f)) / 4u;
    uint tile = (py / 2u) * 4u + (px / 2u);
    uint count = (b[tile + c] / 1000u) % 4u + 1u;
    uint sum = 0u;
    for (uint i = 0u; i < count; i++) {
        uint idx = 20u + tile * 4u + i;
        sum += (b[idx] / 1000u) * 10u + (b[idx] % 100u);
    }
    return uint2(sum, count * 100u + tile);
}
fragment uint2 q13(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint colors[4] = {255u, 180u, 120u, 60u};
    uint depth8 = uint(round(in.pos.z * 4.0f)) * 2u + c;
    uint cascade = 3u;
    for (uint i = 0u; i < 4u; i++) {
        if (depth8 <= 4u + i) {
            cascade = i;
            break;
        }
    }
    return uint2(colors[cascade], cascade);
}
fragment uint2 q14(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint steps = 7u;
    uint hit = 4u;
    for (int i = 0; i < 8; i++) {
        int x = 3 - (i % 4);
        int y = 2 - (i / 4);
        float4 tex = t.read(uint2(uint(x), uint(y)), 0u);
        float height = tex.z / 15.0f;
        float ray = 1.0f - float(i) * float(c + 2u) / 16.0f;
        if (ray <= height) {
            steps = uint(i);
            hit = uint(tex.z);
            break;
        }
    }
    return uint2(steps * 100u + hit, hit * 10u + steps);
}
fragment uint2 q15(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    uint px = uint(round(in.uv.x * 4.0f)) / 4u;
    uint py = uint(round(in.uv.y * 4.0f)) / 4u;
    uint mat = (px + py + c) % 6u;
    uint r = 0u;
    uint g = 0u;
    switch (mat) {
        case 0u: r = uint(a[30]) + 10u * c; g = b[3] / 100u; break;
        case 1u: r = uint(a[40u + c]); g = px * 20u + py; break;
        case 2u: r = b[5u + c] / 10u; g = uint(a[50]); break;
        case 3u: r = (px + py) * (30u + c); g = b[7] % 90u; break;
        case 4u: r = uint(a[60]) + c; g = (in.id * 3u) % 100u; break;
        case 5u: r = b[10] / 20u; g = uint(a[70]); break;
        default: r = 0u; g = 0u; break;
    }
    return uint2(r, g);
}
fragment uint2 q16(VOut in [[stage_in]], device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], constant uint &c [[buffer(3)]], texture2d<float> t [[texture(0)]]) {
    float ndotv = 0.5f;
    float base = 1.0f - ndotv;
    float power = 1.0f;
    for (uint i = 0u; i < 5u + c; i++) {
        power *= base;
    }
    float fresnel = 0.04f + 0.96f * power;
    return uint2(uint(round(fresnel * 20000.0f)), uint(round(power * 25600.0f)));
}
)MSL" options:nil error:&e];
    if (!l) { printf("FAIL library: %s\n", e.localizedDescription.UTF8String); return 1; }
    id<MTLBuffer> a = [d newBufferWithLength:256 options:0], b = [d newBufferWithLength:256 options:0], out = [d newBufferWithLength:4096 options:0];
    for (int k = 0; k < 256; k++) ((uint8_t *)a.contents)[k] = (k * 7 + 3) & 255;
    for (int k = 0; k < 64; k++) ((uint32_t *)b.contents)[k] = k * 1000 + 17;
    MTLTextureDescriptor *D = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG32Uint width:8 height:8 mipmapped:NO]; D.usage = MTLTextureUsageRenderTarget; D.storageMode = MTLStorageModePrivate;
    id<MTLTexture> rt = [d newTextureWithDescriptor:D]; D.pixelFormat = MTLPixelFormatDepth32Float; id<MTLTexture> z = [d newTextureWithDescriptor:D];
    D.pixelFormat = MTLPixelFormatRGBA16Float; D.width = D.height = 4; D.usage = MTLTextureUsageShaderRead; D.storageMode = MTLStorageModeShared; id<MTLTexture> t = [d newTextureWithDescriptor:D];
    __fp16 hp[64]; for (int i = 0; i < 16; i++) { hp[i*4] = i % 4; hp[i*4+1] = i / 4; hp[i*4+2] = i; hp[i*4+3] = 1; } [t replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:hp bytesPerRow:32];
    MTLDepthStencilDescriptor *S = [MTLDepthStencilDescriptor new]; S.depthCompareFunction = MTLCompareFunctionLessEqual; S.depthWriteEnabled = YES; id<MTLDepthStencilState> ds = [d newDepthStencilStateWithDescriptor:S];
    for (size_t k = 0; k < sizeof T / sizeof *T; k++) {
        MTLRenderPipelineDescriptor *P = [MTLRenderPipelineDescriptor new]; P.vertexFunction = [l newFunctionWithName:@"vs"]; P.fragmentFunction = [l newFunctionWithName:@(T[k].n)];
        P.colorAttachments[0].pixelFormat = MTLPixelFormatRG32Uint; P.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        id<MTLRenderPipelineState> p = [d newRenderPipelineStateWithDescriptor:P error:&e];
        if (!p) { bad++; printf("FAIL %s pipeline: %s\n", T[k].n, e.localizedDescription.UTF8String); continue; }
        for (uint32_t c = 0; c < 4; c++) { memset(out.contents, 0xff, 4096);
            MTLRenderPassDescriptor *R = [MTLRenderPassDescriptor renderPassDescriptor]; R.colorAttachments[0].texture = rt; R.colorAttachments[0].loadAction = MTLLoadActionClear; R.colorAttachments[0].clearColor = MTLClearColorMake(77, 88, 0, 0);
            R.colorAttachments[0].storeAction = MTLStoreActionStore; R.depthAttachment.texture = z; R.depthAttachment.loadAction = MTLLoadActionClear; R.depthAttachment.clearDepth = 1; R.depthAttachment.storeAction = MTLStoreActionDontCare;
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> x = [cb renderCommandEncoderWithDescriptor:R]; [x setRenderPipelineState:p]; [x setDepthStencilState:ds];
            [x setVertexBytes:&c length:4 atIndex:3]; [x setFragmentBuffer:a offset:0 atIndex:0]; [x setFragmentBuffer:b offset:0 atIndex:1]; [x setFragmentBytes:&c length:4 atIndex:3]; [x setFragmentTexture:t atIndex:0];
            [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [x endEncoding];
            id<MTLBlitCommandEncoder> y = [cb blitCommandEncoder]; [y copyFromTexture:rt sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(8,8,1) toBuffer:out destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:2048]; [y endEncoding];
            [cb commit]; [cb waitUntilCompleted];
            uint32_t *r = (uint32_t *)((char *)out.contents + 256 * 5) + 2 * 2; int ok = r[0] == T[k].w[c][0] && r[1] == T[k].w[c][1]; n++; bad += !ok;
            printf("%s %s c=%u: got %u,%u want %u,%u\n", ok ? "PASS" : "FAIL", T[k].n, c, r[0], r[1], T[k].w[c][0], T[k].w[c][1]); }
    }
    printf("DONE %d checks, %d bad\n", n, bad); return bad; } }

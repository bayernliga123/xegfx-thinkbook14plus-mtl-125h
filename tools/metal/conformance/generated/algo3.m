// algo3: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1680u,2624010u},{1699u,2689546u},{1718u,2755082u},{1737u,2820618u}}},
{"q02",{{2500u,504629790u},{2535u,504630046u},{2570u,504630302u},{2605u,504630558u}}},
{"q03",{{1480742483u,1935043928u},{1701070421u,2054707034u},{1815425366u,911100002u},{1935043928u,1114714979u}}},
{"q04",{{396294u,137394u},{396294u,137395u},{396294u,137396u},{396294u,137397u}}},
{"q05",{{760u,524304u},{840u,524561u},{920u,524818u},{1000u,525074u}}},
{"q06",{{1424u,16777454u},{712u,8388727u},{2404u,4194363u},{3250u,136314909u}}},
{"q07",{{3806550392u,2567524794u},{2274618364u,3772115230u},{3898188724u,1789927666u},{695641466u,325883990u}}},
{"q08",{{1587547193u,3128u},{1649937577u,3240u},{1695550489u,3096u},{1724386185u,2952u}}},
{"q09",{{737861968u,226409854u},{2437085326u,2262130359u},{4163122222u,235809897u},{122512925u,831651452u}}},
{"q10",{{355248013u,41705475u},{115840646u,727733074u},{1638299445u,2125552714u},{2843708035u,386091090u}}},
{"q11",{{55611u,108501u},{55800u,110300u},{56871u,112099u},{57060u,113898u}}},
{"q12",{{134480385u,2151686160u},{134611200u,8413200u},{201523200u,49200u},{251658240u,240u}}},
{"q13",{{151389440u,3233809412u},{67897856u,3234071556u},{135795712u,3301180416u},{271591424u,3301179392u}}},
{"q14",{{34u,131172u},{36u,131172u},{38u,131172u},{40u,131172u}}},
{"q15",{{117637381u,100795392u},{117637381u,33948672u},{117637381u,33555972u},{117637381u,132102u}}},
{"q16",{{0u,15u},{1u,16u},{1u,19u},{3u,21u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct HuffNode { uint sym; uint value; };
struct Item { uint pri; uint id; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint counts[4] = {3u, 1u, 4u, 2u};
    uint vals[4] = {10u, 20u, 30u, 40u + c};
    uint n = 0u;
    for (uint i = 0u; i < 4u; i++)
        for (uint j = 0u; j < counts[i]; j++) s[n++] = uchar(vals[i]);
    uint sum = 0u;
    for (uint i = 0u; i < n; i++) sum += (i + 1u) * uint(s[i]);
    o[0] = sum;
    o[1] = n | (uint(s[0]) << 8) | (uint(s[n - 1u]) << 16);
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    s[0] = uchar(10u + c); s[1] = 20u; s[2] = 30u;
    for (uint i = 3u; i < 15u; i++) s[i] = s[i - 3u];
    uint sum = 0u;
    for (uint i = 0u; i < 15u; i++) sum += (i + 1u) * uint(s[i]);
    o[0] = sum;
    o[1] = uint(s[11]) | (uint(s[12]) << 8) | (uint(s[13]) << 16) | (uint(s[14]) << 24);
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint in[6];
    for (uint i = 0u; i < 6u; i++) in[i] = uint(a[10u + c + i]);
    uint v[8];
    for (uint g = 0u; g < 2u; g++) {
        uint x = in[3u * g], y = in[3u * g + 1u], z = in[3u * g + 2u];
        v[4u * g] = x >> 2;
        v[4u * g + 1u] = ((x & 3u) << 4) | (y >> 4);
        v[4u * g + 2u] = ((y & 15u) << 2) | (z >> 6);
        v[4u * g + 3u] = z & 63u;
    }
    for (uint i = 0u; i < 8u; i++) {
        char ch;
        if (v[i] < 26u) ch = char('A' + int(v[i]));
        else if (v[i] < 52u) ch = char('a' + int(v[i]) - 26);
        else if (v[i] < 62u) ch = char('0' + int(v[i]) - 52);
        else if (v[i] == 62u) ch = '+';
        else ch = '/';
        s[i] = uchar(ch);
    }
    o[0] = uint(s[0]) | (uint(s[1]) << 8) | (uint(s[2]) << 16) | (uint(s[3]) << 24);
    o[1] = uint(s[4]) | (uint(s[5]) << 8) | (uint(s[6]) << 16) | (uint(s[7]) << 24);
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar p[12] = {0x41u, 0xC3u, 0xA9u, 0xE2u, 0x82u, 0xACu,
                   0xF0u, 0x9Fu, 0x98u, 0x80u, uchar(0x62u + c), 0x7Au};
    uint i = 0u, count = 0u, cont = 0u, sum = 0u;
    while (i < 12u) {
        uint x = uint(p[i]);
        uint len = x < 0x80u ? 1u : (x < 0xE0u ? 2u : (x < 0xF0u ? 3u : 4u));
        uint cp = len == 1u ? x : (len == 2u ? (x & 0x1Fu) : (len == 3u ? (x & 0x0Fu) : (x & 0x07u)));
        for (uint j = 1u; j < len; j++) cp = (cp << 6) | (uint(p[i + j]) & 0x3Fu);
        cont += len - 1u;
        sum += cp;
        count++;
        i += len;
    }
    o[0] = count | (12u << 8) | (cont << 16);
    o[1] = sum;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    HuffNode table[4] = {{0u, 10u}, {1u, 20u}, {2u, 30u}, {3u, 40u}};
    uint streams[4] = {0x5BAC0000u, 0x5BAD0000u, 0x5BAD8000u, 0x5BADC000u};
    uint stream = streams[c];
    uint pos = 0u, sum = 0u, last = 0u;
    for (uint k = 0u; k < 8u; k++) {
        uint sym;
        if (((stream >> (31u - pos)) & 1u) == 0u) { sym = 0u; pos += 1u; }
        else if (((stream >> (30u - pos)) & 1u) == 0u) { sym = 1u; pos += 2u; }
        else if (((stream >> (29u - pos)) & 1u) == 0u) { sym = 2u; pos += 3u; }
        else { sym = 3u; pos += 3u; }
        sum += (k + 1u) * table[sym].value;
        last = table[sym].sym;
    }
    o[0] = sum;
    o[1] = pos | (last << 8) | (8u << 16);
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint widths[3] = {12u, 20u, 8u};
    uint fields[3];
    uint pos = 28u + c;
    for (uint k = 0u; k < 3u; k++) {
        uint w = 60u + pos / 32u;
        uint off = pos % 32u;
        ulong window = ((ulong)b[w + 1u] << 32) | (ulong)b[w];
        fields[k] = uint((window >> off) & (((ulong)1u << widths[k]) - 1u));
        pos += widths[k];
    }
    o[0] = fields[0];
    o[1] = fields[1] | (fields[2] << 20);
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint table[256];
    for (uint i = 0u; i < 256u; i++) {
        uint x = i;
        for (uint j = 0u; j < 8u; j++)
            x = (x >> 1) ^ ((x & 1u) != 0u ? 0xEDB88320u : 0u);
        table[i] = x;
    }
    uint crc = 0xFFFFFFFFu;
    for (uint i = 0u; i < 8u; i++)
        crc = table[(crc ^ uint(a[c + i])) & 0xFFu] ^ (crc >> 8);
    o[0] = crc ^ 0xFFFFFFFFu;
    o[1] = table[uint(a[c])];
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint A = 1u, B = 0u, sum = 0u;
    for (uint i = 0u; i < 16u; i++) {
        uint x = uint(a[20u + c + i]);
        A = (A + x) % 65521u;
        B = (B + A) % 65521u;
        sum += x;
    }
    o[0] = (B << 16) | A;
    o[1] = sum;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = b[c];
    uint acc = 0u;
    for (uint i = 0u; i < 10u; i++) {
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        acc ^= x;
    }
    o[0] = x;
    o[1] = acc;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ulong state = (((ulong)0x853C49E6u << 32) | (ulong)0x748FEA9Bu)
                + (ulong)c * (((ulong)0x9E3779B9u << 32) | (ulong)0x7F4A7C15u);
    ulong inc = ((ulong)0xDA3E39CBu << 32) | (ulong)0x94B95BDBu;
    ulong mul = ((ulong)0x5851F42Du << 32) | (ulong)0x4C957F2Du;
    uint outv[2];
    for (uint k = 0u; k < 2u; k++) {
        ulong old = state;
        state = old * mul + inc;
        uint x = uint(((old >> 18) ^ old) >> 27);
        uint rot = uint(old >> 59);
        outv[k] = (x >> rot) | (x << ((0u - rot) & 31u));
    }
    o[0] = outv[0];
    o[1] = outv[1];
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint x = uint(a[30u + c]);
    uint y = uint(a[60u + c]);
    uint m = 0u;
    for (uint i = 0u; i < 8u; i++)
        m |= (((x >> i) & 1u) << (2u * i)) | (((y >> i) & 1u) << (2u * i + 1u));
    uint dx = 0u, dy = 0u;
    for (uint i = 0u; i < 8u; i++) {
        dx |= ((m >> (2u * i)) & 1u) << i;
        dy |= ((m >> (2u * i + 1u)) & 1u) << i;
    }
    o[0] = m;
    o[1] = dx | (dy << 8) | ((dx == x && dy == y ? 1u : 0u) << 16);
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int x = 0, y = int(c), x1 = 7, y1 = 7 - int(c);
    int dx = x1 > x ? x1 - x : x - x1;
    int sx = x < x1 ? 1 : -1;
    int dy = -(y1 > y ? y1 - y : y - y1);
    int sy = y < y1 ? 1 : -1;
    int err = dx + dy;
    ulong mask = 0u;
    for (uint i = 0u; i < 16u; i++) {
        mask |= (ulong)1u << (y * 8 + x);
        if (x == x1 && y == y1) break;
        int e2 = 2 * err;
        if (e2 >= dy) { err += dy; x += sx; }
        if (e2 <= dx) { err += dx; y += sy; }
    }
    o[0] = uint(mask);
    o[1] = uint(mask >> 32);
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint cx[12] = {1u + c, 2u + c, c, 1u + c, 2u + c, 1u, 2u, 3u, 6u, 7u, 6u, 7u};
    uint cy[12] = {0u, 1u, 2u, 2u, 2u, 4u + c, 4u + c, 4u + c, 6u, 6u, 7u, 7u};
    uint2 board = uint2(0u, 0u);
    for (uint i = 0u; i < 12u; i++) {
        uint idx = cy[i] * 8u + cx[i];
        if (idx < 32u) board.x |= 1u << idx;
        else board.y |= 1u << (idx - 32u);
    }
    uint2 next = uint2(0u, 0u);
    for (uint y = 0u; y < 8u; y++) {
        for (uint x = 0u; x < 8u; x++) {
            uint n = 0u;
            for (int ddy = -1; ddy <= 1; ddy++) {
                for (int ddx = -1; ddx <= 1; ddx++) {
                    if (ddx == 0 && ddy == 0) continue;
                    int nx = int(x) + ddx, ny = int(y) + ddy;
                    if (nx < 0 || nx > 7 || ny < 0 || ny > 7) continue;
                    uint idx = uint(ny) * 8u + uint(nx);
                    n += idx < 32u ? ((board.x >> idx) & 1u) : ((board.y >> (idx - 32u)) & 1u);
                }
            }
            uint idx = y * 8u + x;
            uint alive = idx < 32u ? ((board.x >> idx) & 1u) : ((board.y >> (idx - 32u)) & 1u);
            if (n == 3u || (n == 2u && alive != 0u)) {
                if (idx < 32u) next.x |= 1u << idx;
                else next.y |= 1u << (idx - 32u);
            }
        }
    }
    o[0] = next.x;
    o[1] = next.y;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar prog[14] = {0u, uchar(10u + c), 0u, 7u, 1u, 4u, 0u, 3u, 2u, 5u, 3u, 0u, 100u, 5u};
    uint st[8];
    uint sp = 0u, pc = 0u;
    while (pc < 14u) {
        switch (prog[pc++]) {
            case 0u: st[sp++] = uint(prog[pc++]); break;
            case 1u: { uint y = st[--sp]; uint x = st[--sp]; st[sp++] = x + y; break; }
            case 2u: { uint y = st[--sp]; uint x = st[--sp]; st[sp++] = x * y; break; }
            case 3u: { uint y = st[--sp]; uint x = st[--sp]; st[sp++] = x - y; break; }
            case 4u: st[sp] = st[sp - 1u]; sp++; break;
            case 5u: { uint t = st[sp - 1u]; st[sp - 1u] = st[sp - 2u]; st[sp - 2u] = t; break; }
            default: break;
        }
    }
    o[0] = st[sp - 1u];
    o[1] = st[sp - 2u] | (sp << 16);
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint pri[8] = {42u + c * 10u, 17u, 68u, 29u, 55u, 8u, 71u - c * 6u, 34u};
    Item heap[8];
    uint n = 0u;
    for (uint i = 0u; i < 8u; i++) {
        uint j = n++;
        heap[j].pri = pri[i];
        heap[j].id = i;
        while (j > 0u) {
            uint p = (j - 1u) / 2u;
            if (heap[p].pri <= heap[j].pri) break;
            Item t = heap[p]; heap[p] = heap[j]; heap[j] = t;
            j = p;
        }
    }
    uint order[8];
    for (uint k = 0u; k < 8u; k++) {
        order[k] = heap[0].id;
        n--;
        heap[0] = heap[n];
        uint j = 0u;
        while (true) {
            uint l = 2u * j + 1u, r = l + 1u, m = j;
            if (l < n && heap[l].pri < heap[m].pri) m = l;
            if (r < n && heap[r].pri < heap[m].pri) m = r;
            if (m == j) break;
            Item t = heap[m]; heap[m] = heap[j]; heap[j] = t;
            j = m;
        }
    }
    o[0] = order[0] | (order[1] << 8) | (order[2] << 16) | (order[3] << 24);
    o[1] = order[4] | (order[5] << 8) | (order[6] << 16) | (order[7] << 24);
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    char w1[5] = {'a', 'p', 'p', 'l', 'e'};
    char w2[4][5] = {{'a', 'p', 'p', 'l', 'e'},
                     {'a', 'p', 'p', 'l', 'y'},
                     {'a', 'm', 'p', 'l', 'e'},
                     {'a', 'p', 'r', 'o', 'n'}};
    uint prev[6], cur[6];
    for (uint j = 0u; j < 6u; j++) prev[j] = j;
    for (uint i = 1u; i < 6u; i++) {
        cur[0] = i;
        for (uint j = 1u; j < 6u; j++) {
            uint cost = w1[i - 1u] == w2[c][j - 1u] ? 0u : 1u;
            uint del = prev[j] + 1u;
            uint ins = cur[j - 1u] + 1u;
            uint sub = prev[j - 1u] + cost;
            uint m = del < ins ? del : ins;
            cur[j] = m < sub ? m : sub;
        }
        for (uint j = 0u; j < 6u; j++) prev[j] = cur[j];
    }
    uint sum = 0u;
    for (uint j = 0u; j < 6u; j++) sum += prev[j];
    o[0] = prev[5];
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

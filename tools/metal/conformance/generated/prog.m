// prog: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{4101989873u,4101996438u},{1681243993u,1681195451u},{176198266u,176181100u},{3347471350u,3347480103u}}},
{"q02",{{1574979636u,1050205411u},{1456851470u,2289498912u},{981024819u,3262908165u},{2819850757u,2827943739u}}},
{"q03",{{1684092266u,2037730160u},{1798467692u,894121841u},{1918067054u,1097757299u},{2037730160u,1212441461u}}},
{"q04",{{17104897u,10u},{33816836u,8u},{33816834u,10u},{50659844u,8u}}},
{"q05",{{3041972u,850109u},{3157972u,856109u},{3273972u,862109u},{3389972u,868109u}}},
{"q06",{{50731u,704885u},{48530u,705262u},{46121u,705143u},{40528u,705520u}}},
{"q07",{{6840u,212044u},{5992u,184046u},{5960u,196026u},{5496u,176008u}}},
{"q08",{{34607113u,9350u},{270409239u,19550u},{506211365u,30774u},{742013491u,42254u}}},
{"q09",{{436775u,4282885u},{436778u,4348421u},{436781u,4413957u},{436784u,4479493u}}},
{"q10",{{1491u,1308622908u},{1555u,1476395068u},{1928u,1728053308u},{2115u,1996488764u}}},
{"q11",{{3958342459u,266595038u},{910301408u,43552776u},{1083485581u,86848883u},{2339062322u,130210460u}}},
{"q12",{{3671u,7412u},{3547u,7224u},{3773u,7732u},{3917u,7344u}}},
{"q13",{{9762u,24760u},{27934u,32992u},{56438u,29496u},{44986u,36096u}}},
{"q14",{{2744023308u,4158836152u},{2626099717u,4040935089u},{2861901843u,4276737215u},{2738233612u,4158836152u}}},
{"q15",{{2406u,83952393u},{2170u,83952136u},{2450u,83952136u},{2730u,83952136u}}},
{"q16",{{2545007468u,2633397594u},{2638316143u,2694281483u},{2641463136u,2761194808u},{3363887715u,2830467273u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct FloatRows { float4 r[4]; };
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint crc = 0xFFFFFFFFu;
    uint sum = 0u;
    uint ones = 0u;
    for (uint i = 0u; i < 32u; i++)
    {
        uint byte = uint(a[16u + c * 4u + i]);
        sum += byte * (i + 1u);
        crc ^= byte;
        for (uint bit = 0u; bit < 8u; bit++)
        {
            uint low = crc & 1u;
            ones += low;
            crc >>= 1u;
            if (low != 0u)
            {
                crc ^= 0xEDB88320u;
            }
        }
    }
    crc ^= 0xFFFFFFFFu;
    uint folded = crc ^ (crc >> 16u);
    o[0] = crc;
    o[1] = (sum ^ folded) + ones;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    const uint p1 = 0x9E3779B1u;
    const uint p2 = 0x85EBCA77u;
    const uint p3 = 0xC2B2AE3Du;
    const uint p4 = 0x27D4EB2Fu;
    uint seed = c + 0x1234u;
    uint acc[4];
    acc[0] = seed + p1 + p2;
    acc[1] = seed + p2;
    acc[2] = seed;
    acc[3] = seed - p1;
    uint lane[4];
    lane[0] = b[10u + c];
    lane[1] = b[20u + c];
    lane[2] = b[30u + c];
    lane[3] = b[40u + c];
    for (uint i = 0u; i < 4u; i++)
    {
        acc[i] += lane[i] * p2;
        acc[i] = (acc[i] << 13u) | (acc[i] >> 19u);
        acc[i] *= p1;
    }
    uint pre = acc[0] + acc[1] + acc[2] + acc[3];
    uint h = ((acc[0] << 1u) | (acc[0] >> 31u)) + ((acc[1] << 7u) | (acc[1] >> 25u));
    h += ((acc[2] << 12u) | (acc[2] >> 20u)) + ((acc[3] << 18u) | (acc[3] >> 14u));
    h += 16u;
    for (uint i = 0u; i < 4u; i++)
    {
        uint v = acc[i] * p2;
        v = (v << 13u) | (v >> 19u);
        v *= p1;
        h ^= v;
        h = h * p1 + p4;
    }
    h ^= h >> 15u;
    h *= p2;
    h ^= h >> 13u;
    h *= p3;
    h ^= h >> 16u;
    o[0] = h;
    o[1] = pre ^ h;
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uchar tbl[64];
    for (uint i = 0u; i < 26u; i++)
    {
        tbl[i] = uchar('A' + int(i));
    }
    for (uint i = 0u; i < 26u; i++)
    {
        tbl[26u + i] = uchar('a' + int(i));
    }
    for (uint i = 0u; i < 10u; i++)
    {
        tbl[52u + i] = uchar('0' + int(i));
    }
    tbl[62] = uchar('+');
    tbl[63] = uchar('/');
    for (uint g = 0u; g < 2u; g++)
    {
        uint base = 20u + c + g * 3u;
        uint v = (uint(a[base]) << 16u) | (uint(a[base + 1u]) << 8u) | uint(a[base + 2u]);
        s[g * 4u] = tbl[(v >> 18u) & 63u];
        s[g * 4u + 1u] = tbl[(v >> 12u) & 63u];
        s[g * 4u + 2u] = tbl[(v >> 6u) & 63u];
        s[g * 4u + 3u] = tbl[v & 63u];
    }
    uint p0 = 0u;
    uint p1 = 0u;
    for (uint i = 0u; i < 4u; i++)
    {
        p0 |= uint(s[i]) << (i * 8u);
        p1 |= uint(s[4u + i]) << (i * 8u);
    }
    o[0] = p0;
    o[1] = p1;
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint out = 0u;
    uint runVal = uint(a[40u + c * 2u]) >> 5u;
    uint runLen = 1u;
    for (uint i = 1u; i < 16u; i++)
    {
        uint v = uint(a[40u + c * 2u + i]) >> 5u;
        if (v == runVal)
        {
            runLen++;
        }
        else
        {
            s[out++] = uchar(runLen);
            s[out++] = uchar(runVal);
            runVal = v;
            runLen = 1u;
        }
    }
    s[out++] = uchar(runLen);
    s[out++] = uchar(runVal);
    uint p = 0u;
    for (uint i = 0u; i < 4u; i++)
    {
        p |= uint(s[i]) << (i * 8u);
    }
    o[0] = p;
    o[1] = out;
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint ring[8];
    uint head = 0u;
    uint tail = 0u;
    uint count = 0u;
    uint popped = 0u;
    for (uint i = 0u; i < 10u; i++)
    {
        ring[tail] = b[5u + c + i];
        tail = (tail + 1u) & 7u;
        head = (count == 8u) ? ((head + 1u) & 7u) : head;
        count = (count < 8u) ? (count + 1u) : 8u;
    }
    for (uint i = 0u; i < 3u; i++)
    {
        popped += ring[head] * (i + 1u);
        head = (head + 1u) & 7u;
        count--;
    }
    for (uint i = 0u; i < 5u; i++)
    {
        ring[tail] = b[30u + c + i];
        tail = (tail + 1u) & 7u;
        head = (count == 8u) ? ((head + 1u) & 7u) : head;
        count = (count < 8u) ? (count + 1u) : 8u;
    }
    uint checksum = 0u;
    for (uint i = 0u; i < 8u; i++)
    {
        if (i < count)
        {
            checksum += ring[(head + i) & 7u] * (i + 11u);
        }
    }
    o[0] = checksum;
    o[1] = popped + count * 100000u + head;
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint heap[16];
    uint n = 0u;
    uint popped = 0u;
    for (uint i = 0u; i < 12u; i++)
    {
        uint v = uint(a[50u + c * 3u + i * 5u]) * 37u + i;
        uint pos = n;
        n++;
        heap[pos] = v;
        while (pos > 0u)
        {
            uint parent = (pos - 1u) / 2u;
            if (heap[parent] <= heap[pos]) break;
            uint tmp = heap[pos];
            heap[pos] = heap[parent];
            heap[parent] = tmp;
            pos = parent;
        }
    }
    for (uint k = 0u; k < 5u; k++)
    {
        uint top = heap[0];
        popped += top * (k + 1u);
        n--;
        heap[0] = heap[n];
        uint pos = 0u;
        for (uint step = 0u; step < 8u; step++)
        {
            uint left = pos * 2u + 1u;
            if (left >= n) break;
            uint child = left;
            if (left + 1u < n && heap[left + 1u] < heap[left]) child++;
            if (heap[pos] <= heap[child]) break;
            uint tmp = heap[pos];
            heap[pos] = heap[child];
            heap[child] = tmp;
            pos = child;
        }
    }
    o[0] = popped;
    o[1] = heap[0] + n * 100000u;
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint A[4][4];
    uint B[4][4];
    uint C[4][4];
    for (uint i = 0u; i < 4u; i++)
    {
        for (uint j = 0u; j < 4u; j++)
        {
            A[i][j] = uint(a[10u + c + i * 4u + j]) & 7u;
            B[i][j] = (b[20u + c + i * 4u + j] >> 4u) & 7u;
        }
    }
    for (uint i = 0u; i < 4u; i++)
    {
        for (uint j = 0u; j < 4u; j++)
        {
            uint sum = 0u;
            for (uint k = 0u; k < 4u; k++)
            {
                sum += A[i][k] * B[k][j];
            }
            C[i][j] = sum;
        }
    }
    uint checksum = 0u;
    uint trace = 0u;
    for (uint i = 0u; i < 4u; i++)
    {
        for (uint j = 0u; j < 4u; j++)
        {
            checksum += C[i][j] * (i * 4u + j + 1u);
            if (i == j) trace += C[i][j];
        }
    }
    o[0] = checksum;
    o[1] = trace * 1000u + C[3][3];
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    for (uint i = 0u; i < 6u; i++)
    {
        s[i] = a[70u + c * 2u + i];
    }
    uint dst = 6u;
    uint dist = 3u;
    for (uint i = 0u; i < 18u; i++)
    {
        s[dst + i] = s[dst + i - dist];
    }
    dst = 24u;
    dist = 7u;
    for (uint i = 0u; i < 16u; i++)
    {
        s[dst + i] = s[dst + i - dist];
    }
    uint checksum = 0u;
    for (uint i = 0u; i < 40u; i++)
    {
        checksum += uint(s[i]) * (i + 1u);
    }
    uint p = 0u;
    for (uint i = 0u; i < 4u; i++)
    {
        p |= uint(s[36u + i]) << (i * 8u);
    }
    o[0] = p;
    o[1] = checksum;
}
kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uchar bytes[8];
    bytes[0] = uchar(0x41u + c);
    bytes[1] = uchar(0xC3u);
    bytes[2] = uchar(0xA9u);
    bytes[3] = uchar(0xE2u);
    bytes[4] = uchar(0x82u);
    bytes[5] = uchar(0xACu);
    bytes[6] = uchar(0xFFu);
    bytes[7] = uchar(0x5Au);
    uint i = 0u;
    uint cpSum = 0u;
    uint count = 0u;
    uint first = 0u;
    uint last = 0u;
    while (i < 8u)
    {
        uint lead = uint(bytes[i]);
        uint len = 1u;
        uint cp = lead;
        if (lead < 0x80u) { len = 1u; cp = lead; }
        else if ((lead & 0xE0u) == 0xC0u) { len = 2u; cp = lead & 0x1Fu; }
        else if ((lead & 0xF0u) == 0xE0u) { len = 3u; cp = lead & 0x0Fu; }
        else if ((lead & 0xF8u) == 0xF0u) { len = 4u; cp = lead & 0x07u; }
        else { len = 1u; cp = 0xFFFDu; }
        bool ok = (i + len <= 8u);
        for (uint j = 1u; j < len; j++)
        {
            uint cont = (i + j < 8u) ? uint(bytes[i + j]) : 0u;
            if ((cont & 0xC0u) != 0x80u) ok = false;
            cp = (cp << 6u) | (cont & 0x3Fu);
        }
        if (!ok) cp = 0xFFFDu;
        count++;
        if (count == 1u) first = cp;
        cpSum += cp * (count + 2u);
        last = cp;
        i += len;
    }
    o[0] = cpSum;
    o[1] = count | (last << 8u) | (first << 16u);
}
kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint bitPos = 0u;
    uint sum = 0u;
    uint last = 0u;
    uint base = 20u + c;
    uint widths[3] = {3u, 5u, 7u};
    uint lo = 127u;
    uint hi = 0u;
    for (uint i = 0u; i < 12u; i++)
    {
        uint width = widths[i % 3u];
        uint wordIndex = base + (bitPos >> 5u);
        uint off = bitPos & 31u;
        uint v = b[wordIndex] >> off;
        if (off + width > 32u)
        {
            v |= b[wordIndex + 1u] << (32u - off);
        }
        v &= (1u << width) - 1u;
        sum += (v + 1u) * (i + 3u);
        last = v;
        if (v < lo) lo = v;
        if (v > hi) hi = v;
        bitPos += width;
    }
    o[0] = sum;
    o[1] = bitPos | (last << 8u) | (lo << 16u) | (hi << 24u);
}
kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    for (uint i = 0u; i < 16u; i++)
    {
        s[i] = uchar(0u);
    }
    uint bitPos = 0u;
    uint widths[3] = {3u, 5u, 7u};
    for (uint i = 0u; i < 12u; i++)
    {
        uint width = widths[i % 3u];
        uint value = uint(a[120u + c * 3u + i * 4u]) & ((1u << width) - 1u);
        for (uint j = 0u; j < width; j++)
        {
            if (((value >> j) & 1u) != 0u)
            {
                s[bitPos >> 3u] |= uchar(1u << (bitPos & 7u));
            }
            bitPos++;
        }
    }
    uint p0 = 0u;
    uint p1 = 0u;
    for (uint i = 0u; i < 4u; i++)
    {
        p0 |= uint(s[i]) << (i * 8u);
        p1 |= uint(s[4u + i]) << (i * 8u);
    }
    o[0] = p0;
    o[1] = p1;
}
kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    int tree[17];
    for (int i = 0; i < 17; i++)
    {
        tree[i] = 0;
    }
    for (int i = 1; i <= 16; i++)
    {
        int v = int(a[30u + c + uint(i) * 3u] & 15u) + 1;
        for (int j = i; j <= 16; j += j & -j)
        {
            tree[j] += v;
        }
    }
    int points[3] = {int(5u + c), 16, int(3u + c)};
    int results[3] = {0, 0, 0};
    for (int q = 0; q < 3; q++)
    {
        int sum = 0;
        for (int j = points[q]; j > 0; j -= j & -j)
        {
            sum += tree[j];
        }
        results[q] = sum;
    }
    for (int j = int(3u + c); j <= 16; j += j & -j)
    {
        tree[j] += 100;
    }
    int after = 0;
    for (int j = 16; j > 0; j -= j & -j)
    {
        after += tree[j];
    }
    int checksum = 0;
    for (int i = 1; i <= 16; i++)
    {
        checksum += tree[i] * i;
    }
    o[0] = uint(results[0] * 3 + results[1] * 5 + results[2] * 7 + after * 11);
    o[1] = uint(checksum);
}
kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    FloatRows m;
    for (uint r = 0u; r < 4u; r++)
    {
        float scale = 0.25f + 0.25f * float(r);
        float4 row;
        row.x = float(a[20u + c + r * 4u] & 15u) * scale;
        row.y = float(a[21u + c + r * 4u] & 15u) * scale;
        row.z = float(a[22u + c + r * 4u] & 15u) * scale;
        row.w = float(a[23u + c + r * 4u] & 15u) * scale;
        m.r[r] = row;
    }
    uint r0 = c;
    uint r1 = (c + 1u) & 3u;
    float d = dot(m.r[r0], m.r[r1]);
    float self0 = dot(m.r[r0], m.r[r0]);
    float self1 = dot(m.r[r1], m.r[r1]);
    float total = 0.0f;
    for (uint r = 0u; r < 4u; r++)
    {
        total += dot(m.r[r], float4(1.0f, 1.0f, 1.0f, 1.0f));
    }
    float energy = 0.0f;
    for (uint r = 0u; r < 4u; r++)
    {
        energy += dot(m.r[r], m.r[r]);
    }
    uint dScaled = uint(d * 16.0f + 0.5f);
    uint self0Scaled = uint(self0 * 16.0f + 0.5f);
    uint self1Scaled = uint(self1 * 16.0f + 0.5f);
    uint energyScaled = uint(energy * 16.0f + 0.5f);
    uint totalScaled = uint(total * 4.0f + 0.5f);
    o[0] = dScaled * 3u + self0Scaled * 5u + self1Scaled * 7u;
    o[1] = energyScaled * 3u + totalScaled * 5u;
}
kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uchar v[8];
    for (uint i = 0u; i < 8u; i++)
    {
        v[i] = a[90u + c * 2u + i * 3u];
    }
    uint lo[19] = {0u, 2u, 4u, 6u, 0u, 1u, 4u, 5u, 1u, 5u, 0u, 1u, 2u, 3u, 2u, 3u, 1u, 3u, 5u};
    uint hi[19] = {1u, 3u, 5u, 7u, 2u, 3u, 6u, 7u, 2u, 6u, 4u, 5u, 6u, 7u, 4u, 5u, 2u, 4u, 6u};
    for (uint k = 0u; k < 19u; k++)
    {
        uint i = lo[k];
        uint j = hi[k];
        uchar x = v[i];
        uchar y = v[j];
        v[i] = (x < y) ? x : y;
        v[j] = (x < y) ? y : x;
    }
    uint p0 = 0u;
    uint p1 = 0u;
    for (uint i = 0u; i < 4u; i++)
    {
        p0 |= uint(v[i]) << (i * 8u);
        p1 |= uint(v[4u + i]) << (i * 8u);
    }
    o[0] = p0;
    o[1] = p1;
}
kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint state = 0u;
    uint tokenLen = 0u;
    uint tokens = 0u;
    uint words = 0u;
    uint numbers = 0u;
    uint symbols = 0u;
    uint checksum = 0u;
    for (uint i = 0u; i < 48u; i++)
    {
        uint ch = uint(a[160u + c * 5u + i]);
        bool letter = (ch >= 65u && ch <= 90u) || (ch >= 97u && ch <= 122u);
        bool digit = (ch >= 48u && ch <= 57u);
        uint kind = letter ? 1u : (digit ? 2u : ((ch == 32u) ? 0u : 3u));
        if (kind != state)
        {
            if (state != 0u)
            {
                checksum += (tokenLen + 3u) * (state + 5u) * tokens;
            }
            state = kind;
            tokenLen = 0u;
            if (kind != 0u)
            {
                tokens++;
                if (kind == 1u) words++;
                else if (kind == 2u) numbers++;
                else symbols++;
            }
        }
        if (kind != 0u) tokenLen++;
    }
    if (state != 0u)
    {
        checksum += (tokenLen + 3u) * (state + 5u) * tokens;
    }
    o[0] = checksum;
    o[1] = tokens | (words << 8u) | (numbers << 16u) | (symbols << 24u);
}
kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]])
{
    uint xRaw = b[30u + c];
    uint yRaw = b[40u + c];
    uint x = (xRaw ^ uint(a[40u + c])) & 0xFFFFu;
    uint y = (yRaw ^ uint(a[60u + c])) & 0xFFFFu;
    uint morton = 0u;
    for (uint i = 0u; i < 16u; i++)
    {
        uint xBit = (x >> i) & 1u;
        uint yBit = (y >> i) & 1u;
        morton |= xBit << (2u * i);
        morton |= yBit << (2u * i + 1u);
    }
    uint dx = 0u;
    uint dy = 0u;
    for (uint i = 0u; i < 16u; i++)
    {
        uint xBit = (morton >> (2u * i)) & 1u;
        uint yBit = (morton >> (2u * i + 1u)) & 1u;
        dx |= xBit << i;
        dy |= yBit << i;
    }
    uint check = (dx == x && dy == y) ? 1u : 0u;
    o[0] = morton;
    o[1] = (dy << 16u) | dx;
    if (check == 0u)
    {
        o[1] = 0u;
    }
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

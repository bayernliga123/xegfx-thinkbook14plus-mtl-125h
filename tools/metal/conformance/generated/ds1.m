// ds1: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{20u,1208u},{16u,5428u},{14u,5656u},{10u,1204u}}},
{"q02",{{325u,701841u},{1480u,703997u},{2635u,706153u},{370u,704944u}}},
{"q03",{{4u,11264u},{5u,11747u},{5u,11623u},{5u,13698u}}},
{"q04",{{3144u,112493u},{5031u,103200u},{8842u,113907u},{9581u,104614u}}},
{"q05",{{1u,321776u},{1u,241460u},{6u,241236u},{2u,241652u}}},
{"q06",{{8575u,704711u},{22540u,701267u},{9625u,704991u},{16678u,701547u}}},
{"q07",{{110081u,141u},{150135u,1141u},{180198u,4151u},{220280u,4151u}}},
{"q08",{{329u,1205u},{283u,1204u},{265u,1205u},{221u,1205u}}},
{"q09",{{615u,1210u},{630u,1210u},{619u,1211u},{563u,1203u}}},
{"q10",{{727u,411u},{759u,477u},{787u,435u},{811u,477u}}},
{"q11",{{2872u,1548u},{2952u,1468u},{2855u,1565u},{2893u,1527u}}},
{"q12",{{23151u,4033u},{4646u,2012u},{37938u,2023u},{81408u,2018u}}},
{"q13",{{1637576u,75896u},{1114762u,60489u},{805716u,44424u},{703836u,35210u}}},
{"q14",{{337u,24032u},{363u,25032u},{324u,23032u},{347u,24032u}}},
{"q15",{{9007u,38713u},{9007u,36514u},{9007u,40914u},{12004u,32076u}}},
{"q16",{{3034u,4122u},{2029u,1783u},{2030u,581u},{2036u,983u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;

struct ListNode { uint val; int next; };
struct TrieNode { int child[4]; uint count; };
struct Frame { uint node; uint next; };
struct Item { uint key; uint val; };
struct CacheEntry { int key; uint val; int last; };

kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int table[16];
    for (uint i = 0; i < 16u; i++) table[i] = -1;
    for (uint i = 0; i < 12u; i++) {
        int key = int(a[c * 13u + i]);
        uint h = uint(key) & 15u;
        for (uint step = 0; step < 16u; step++) {
            if (table[h] == -1) { table[h] = key; break; }
            h = (h + 1u) & 15u;
        }
    }
    uint probes = 0u, checksum = 0u;
    for (uint q = 0; q < 8u; q++) {
        int key = (q < 4u) ? int(a[c * 13u + q * 2u]) : int(a[200u + c * 4u + q - 4u]);
        uint h = uint(key) & 15u;
        for (uint step = 0; step < 16u; step++) {
            probes++;
            if (table[h] == key) { checksum += (h + 1u) * uint(key + 1); break; }
            if (table[h] == -1) break;
            h = (h + 1u) & 15u;
        }
    }
    o[0] = probes;
    o[1] = checksum;
}

kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint heap[16];
    for (uint i = 0; i < 16u; i++) heap[i] = 0u;
    uint n = 0u;
    for (uint i = 0; i < 12u; i++) {
        heap[n] = uint(a[c * 11u + i]);
        uint j = n;
        n++;
        for (uint step = 0; step < 16u && j > 0u; step++) {
            uint p = (j - 1u) / 2u;
            if (heap[j] >= heap[p]) break;
            uint t = heap[j]; heap[j] = heap[p]; heap[p] = t;
            j = p;
        }
    }
    uint popped = 0u;
    for (uint k = 0; k < 5u; k++) {
        popped += heap[0] * (k + 1u);
        n--;
        heap[0] = heap[n];
        uint j = 0u;
        for (uint step = 0; step < 16u; step++) {
            uint left = 2u * j + 1u, right = left + 1u;
            if (left >= n) break;
            uint child = (right < n && heap[right] < heap[left]) ? right : left;
            if (heap[child] >= heap[j]) break;
            uint t = heap[j]; heap[j] = heap[child]; heap[child] = t;
            j = child;
        }
    }
    uint rest = 0u;
    for (uint i = 0; i < n; i++) rest += heap[i] * (i + 1u);
    o[0] = popped;
    o[1] = n * 100000u + rest;
}

kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int parent[16];
    uint size[16];
    for (uint i = 0; i < 16u; i++) { parent[i] = int(i); size[i] = 1u; }
    for (uint i = 0; i < 12u; i++) {
        int rx = int(a[32u + c * 7u + i] & 15u);
        int ry = int((a[64u + c * 5u + i] >> 4u) & 15u);
        for (uint step = 0; step < 16u && parent[rx] != rx; step++) {
            parent[rx] = parent[parent[rx]];
            rx = parent[rx];
        }
        for (uint step = 0; step < 16u && parent[ry] != ry; step++) {
            parent[ry] = parent[parent[ry]];
            ry = parent[ry];
        }
        if (rx != ry) {
            if (size[rx] < size[ry]) { int t = rx; rx = ry; ry = t; }
            parent[ry] = rx;
            size[rx] += size[ry];
        }
    }
    uint roots = 0u, weighted = 0u;
    for (uint i = 0; i < 16u; i++) {
        int r = int(i);
        for (uint step = 0; step < 16u && parent[r] != r; step++) {
            parent[r] = parent[parent[r]];
            r = parent[r];
        }
        if (r == int(i)) roots++;
        weighted += uint(r) * (i + 1u);
    }
    int rc = int(c);
    for (uint step = 0; step < 16u && parent[rc] != rc; step++) {
        parent[rc] = parent[parent[rc]];
        rc = parent[rc];
    }
    o[0] = roots;
    o[1] = weighted + size[rc] * 1000u;
}

kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    ListNode nodes[16];
    int head = -1;
    for (uint i = 0; i < 10u; i++) {
        nodes[i].val = uint(a[c * 9u + i]);
        nodes[i].next = head;
        head = int(i);
    }
    int prev = -1, cur = head;
    for (uint iter = 0; iter < 16u && cur != -1; iter++) {
        int nxt = nodes[cur].next;
        if (nodes[cur].val % 4u == c) {
            if (prev == -1) head = nxt;
            else nodes[prev].next = nxt;
        } else {
            prev = cur;
        }
        cur = nxt;
    }
    nodes[10].val = uint(a[200u + c]);
    nodes[10].next = head;
    head = 10;
    nodes[11].val = uint(a[210u + c]);
    nodes[11].next = -1;
    cur = head;
    for (uint iter = 0; iter < 16u && nodes[cur].next != -1; iter++) cur = nodes[cur].next;
    nodes[cur].next = 11;
    uint sum = 0u, length = 0u, tailVal = 0u;
    cur = head;
    for (uint iter = 0; iter < 16u && cur != -1; iter++) {
        sum += nodes[cur].val * (length + 1u);
        tailVal = nodes[cur].val;
        length++;
        cur = nodes[cur].next;
    }
    o[0] = sum;
    o[1] = length * 10000u + nodes[head].val * 100u + tailVal;
}

kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint bits[4] = {0u, 0u, 0u, 0u};
    for (uint i = 0; i < 32u; i++) {
        uint bit = uint(a[c * 17u + i]) & 127u;
        bits[bit >> 5u] |= 1u << (bit & 31u);
    }
    for (uint i = 0; i < 8u; i++) {
        uint bit = uint(a[160u + c * 8u + i]) & 127u;
        bits[bit >> 5u] &= ~(1u << (bit & 31u));
    }
    uint first = 128u, pop = 0u, indexSum = 0u;
    for (uint w = 0; w < 4u; w++) {
        pop += popcount(bits[w]);
        if (first == 128u && bits[w] != 0u) first = w * 32u + ctz(bits[w]);
    }
    for (uint i = 0; i < 128u; i++) {
        if (((bits[i >> 5u] >> (i & 31u)) & 1u) != 0u) indexSum += i;
    }
    o[0] = first;
    o[1] = pop * 10000u + indexSum;
}

kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint ring[8];
    for (uint i = 0; i < 8u; i++) ring[i] = 0u;
    uint head = 0u, tail = 0u, count = 0u, popped = 0u, popIndex = 0u;
    for (uint i = 0; i < 28u; i++) {
        if (i % 4u == 3u) {
            if (count > 0u) {
                popped += ring[head] * (popIndex + 1u);
                popIndex++;
                head = (head + 1u) & 7u;
                count--;
            }
        } else {
            if (count == 8u) {
                popped += ring[head] * (popIndex + 1u);
                popIndex++;
                head = (head + 1u) & 7u;
                count--;
            }
            ring[tail] = uint(a[c * 19u + i]);
            tail = (tail + 1u) & 7u;
            count++;
        }
    }
    uint rest = 0u;
    for (uint j = 0; j < count; j++) rest += ring[(head + j) & 7u] * (j + 1u);
    o[0] = popped;
    o[1] = count * 100000u + rest;
}

kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    TrieNode nodes[24];
    for (uint i = 0; i < 24u; i++) {
        for (uint j = 0; j < 4u; j++) nodes[i].child[j] = -1;
        nodes[i].count = 0u;
    }
    uint words[7] = {228u, 36u, 244u, 104u, 229u, 141u, 230u};
    uint nodeCount = 1u;
    for (uint i = 0; i < 4u + c; i++) {
        uint node = 0u;
        for (uint pos = 0; pos < 4u; pos++) {
            uint sym = (words[i] >> (pos * 2u)) & 3u;
            if (nodes[node].child[sym] == -1) {
                nodes[node].child[sym] = int(nodeCount);
                nodeCount++;
            }
            node = uint(nodes[node].child[sym]);
            nodes[node].count++;
        }
    }
    uint query = 141u, node = 0u, matched = 0u;
    for (uint pos = 0; pos < 4u; pos++) {
        uint sym = (query >> (pos * 2u)) & 3u;
        if (nodes[node].child[sym] == -1) break;
        node = uint(nodes[node].child[sym]);
        matched++;
    }
    uint weighted = 0u;
    for (uint i = 0; i < nodeCount; i++) weighted += nodes[i].count * (i + 1u);
    o[0] = nodeCount * 10000u + weighted;
    o[1] = matched * 1000u + (matched == 4u ? nodes[node].count * 10u : 0u) + query;
}

kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint adj[12] = {6u, 25u, 33u, 66u, 386u, 260u, 520u, 528u, 1072u, 2240u, 2304u, 1536u};
    int dist[12];
    uint queue[12];
    for (uint i = 0; i < 12u; i++) dist[i] = -1;
    uint head = 0u, tail = 0u, start = c * 3u;
    dist[start] = 0;
    queue[tail++] = start;
    for (uint iter = 0; iter < 12u && head < tail; iter++) {
        uint u = queue[head++];
        for (uint v = 0; v < 12u; v++) {
            if (((adj[u] >> v) & 1u) != 0u && dist[v] == -1) {
                dist[v] = dist[u] + 1;
                queue[tail++] = v;
            }
        }
    }
    uint sum = 0u, maxDist = 0u;
    for (uint i = 0; i < 12u; i++) {
        sum += uint(dist[i] + 1) * (i + 1u);
        if (dist[i] > int(maxDist)) maxDist = uint(dist[i]);
    }
    o[0] = sum;
    o[1] = tail * 100u + maxDist;
}

kernel void q09(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint adj[12] = {6u, 25u, 33u, 66u, 386u, 260u, 520u, 528u, 1072u, 2240u, 2304u, 1536u};
    bool visited[12];
    for (uint i = 0; i < 12u; i++) visited[i] = false;
    Frame stack[16];
    uint sp = 0u, start = c * 2u + 1u;
    uint orderCount = 0u, checksum = 0u, last = start;
    visited[start] = true;
    checksum += (start + 1u) * (orderCount + 1u);
    orderCount++;
    stack[sp].node = start;
    stack[sp].next = 0u;
    sp++;
    for (uint iter = 0; iter < 256u && sp > 0u; iter++) {
        uint node = stack[sp - 1u].node;
        uint nb = stack[sp - 1u].next;
        if (nb < 12u) {
            stack[sp - 1u].next = nb + 1u;
            if (((adj[node] >> nb) & 1u) != 0u && !visited[nb]) {
                visited[nb] = true;
                last = nb;
                checksum += (nb + 1u) * (orderCount + 1u);
                orderCount++;
                stack[sp].node = nb;
                stack[sp].next = 0u;
                sp++;
            }
        } else {
            sp--;
        }
    }
    o[0] = checksum;
    o[1] = orderCount * 100u + last;
}

kernel void q10(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Item items[12];
    for (uint i = 0; i < 12u; i++) {
        items[i].key = uint(a[c * 9u + i]) & 15u;
        items[i].val = i;
    }
    for (uint i = 1; i < 12u; i++) {
        Item cur = items[i];
        int j = int(i) - 1;
        for (uint step = 0; step < 12u && j >= 0 && items[j].key > cur.key; step++) {
            items[j + 1] = items[j];
            j--;
        }
        items[j + 1] = cur;
    }
    uint keySum = 0u, valSum = 0u;
    for (uint i = 0; i < 12u; i++) {
        keySum += items[i].key * (i + 1u);
        valSum += items[i].val * (i + 1u);
    }
    o[0] = keySum;
    o[1] = valSum;
}

kernel void q11(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint left[8], right[8], merged[16];
    for (uint i = 0; i < 8u; i++) {
        left[i] = (uint(a[c * 3u]) & 7u) + i * 3u + (i & 1u);
        right[i] = (uint(a[40u + c * 5u]) & 7u) + i * 4u + (i >> 1u);
    }
    thread uint *p = left;
    thread uint *q = right;
    thread uint *r = merged;
    thread uint *leftEnd = left + 8u;
    thread uint *rightEnd = right + 8u;
    for (uint iter = 0; iter < 16u; iter++) {
        if (p < leftEnd && (q >= rightEnd || *p <= *q)) *r++ = *p++;
        else *r++ = *q++;
    }
    uint forward = 0u, reverse = 0u;
    for (uint i = 0; i < 16u; i++) {
        forward += merged[i] * (i + 1u);
        reverse += merged[i] * (16u - i);
    }
    o[0] = forward;
    o[1] = reverse;
}

kernel void q12(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint ia[8] = {0u, 2u, 5u, 7u, 10u, 13u, 16u, 20u};
    uint ib[8] = {1u, 2u, 5u, 9u, 10u, 14u, 16u, 21u};
    uint va[8], vb[8];
    for (uint i = 0; i < 8u; i++) {
        ib[i] += c;
        va[i] = uint(a[c * 9u + i]);
        vb[i] = uint(a[64u + c * 11u + i]);
    }
    uint i = 0u, j = 0u, dot = 0u, matches = 0u, indexSum = 0u;
    for (uint iter = 0; iter < 16u && i < 8u && j < 8u; iter++) {
        if (ia[i] == ib[j]) {
            dot += va[i] * vb[j];
            matches++;
            indexSum += ia[i];
            i++;
            j++;
        } else if (ia[i] < ib[j]) {
            i++;
        } else {
            j++;
        }
    }
    o[0] = dot;
    o[1] = matches * 1000u + indexSum;
}

kernel void q13(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uchar src[32], enc[64], dec[32];
    for (uint i = 0; i < 32u; i++) src[i] = uchar(((i / (c + 2u)) * 17u + 3u) & 255u);
    uint encBytes = 0u, i = 0u;
    for (uint iter = 0; iter < 32u && i < 32u; iter++) {
        uint j = i;
        for (uint scan = 0; scan < 32u && j < 32u && src[j] == src[i]; scan++) j++;
        enc[encBytes++] = src[i];
        enc[encBytes++] = uchar(j - i);
        i = j;
    }
    uint outPos = 0u;
    for (uint k = 0; k < encBytes / 2u; k++) {
        for (uint r = 0; r < uint(enc[2u * k + 1u]) && outPos < 32u; r++) {
            dec[outPos++] = enc[2u * k];
        }
    }
    uint encSum = 0u, decSum = 0u, mismatches = 0u;
    for (uint j = 0; j < encBytes; j++) encSum += uint(enc[j]) * (j + 1u);
    for (uint j = 0; j < 32u; j++) {
        decSum += uint(dec[j]) * (j + 1u);
        if (dec[j] != src[j]) mismatches++;
    }
    o[0] = (encBytes / 2u) * 100000u + encSum;
    o[1] = mismatches * 100000u + decSum;
}

kernel void q14(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint codeTable[5] = {0u, 2u, 6u, 14u, 15u};
    uint lenTable[5] = {1u, 2u, 3u, 4u, 4u};
    uint word = b[8u + c] ^ (b[24u + c] << 1u);
    uint code = 0u, len = 0u, symbols = 0u, checksum = 0u;
    for (uint bitPos = 0; bitPos < 32u; bitPos++) {
        code = (code << 1u) | ((word >> bitPos) & 1u);
        len++;
        for (uint t = 0; t < 5u; t++) {
            if (len == lenTable[t] && code == codeTable[t]) {
                checksum += (t + 1u) * (symbols + 1u);
                symbols++;
                code = 0u;
                len = 0u;
                break;
            }
        }
    }
    o[0] = checksum;
    o[1] = symbols * 1000u + 32u + len * 100u;
}

kernel void q15(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    CacheEntry entries[4];
    for (uint i = 0; i < 4u; i++) {
        entries[i].key = -1;
        entries[i].val = 0u;
        entries[i].last = -1;
    }
    uint hits = 0u, misses = 0u;
    for (uint i = 0; i < 16u; i++) {
        int key = int((uint(a[c * 9u + i]) >> 4u) % 6u);
        int slot = -1;
        for (uint j = 0; j < 4u; j++) {
            if (entries[j].key == key) { slot = int(j); break; }
        }
        if (slot >= 0) {
            hits++;
            entries[slot].val++;
            entries[slot].last = int(i);
        } else {
            misses++;
            slot = 0;
            for (uint j = 1; j < 4u; j++) {
                if (entries[j].last < entries[slot].last) slot = int(j);
            }
            entries[slot].key = key;
            entries[slot].val = uint(key) * 100u + i;
            entries[slot].last = int(i);
        }
    }
    uint checksum = 0u;
    for (uint j = 0; j < 4u; j++) {
        checksum += uint(entries[j].key + 1) * (j + 1u) * 1000u + entries[j].val * (j + 1u);
    }
    o[0] = hits * 1000u + misses;
    o[1] = checksum;
}

kernel void q16(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint2 intervals[10], merged[10];
    for (uint i = 0; i < 10u; i++) {
        uint start = uint(a[c * 9u + i]) & 31u;
        intervals[i] = uint2(start, start + 1u + (uint(a[80u + c * 7u + i]) & 7u));
    }
    for (uint i = 1; i < 10u; i++) {
        uint2 cur = intervals[i];
        int j = int(i) - 1;
        for (uint step = 0; step < 10u && j >= 0 &&
             (intervals[j].x > cur.x || (intervals[j].x == cur.x && intervals[j].y > cur.y)); step++) {
            intervals[j + 1] = intervals[j];
            j--;
        }
        intervals[j + 1] = cur;
    }
    uint mergedCount = 0u;
    for (uint i = 0; i < 10u; i++) {
        if (mergedCount > 0u && intervals[i].x <= merged[mergedCount - 1u].y) {
            merged[mergedCount - 1u].y = max(merged[mergedCount - 1u].y, intervals[i].y);
        } else {
            merged[mergedCount++] = intervals[i];
        }
    }
    uint total = 0u, checksum = 0u;
    for (uint j = 0; j < mergedCount; j++) {
        total += merged[j].y - merged[j].x;
        checksum += (merged[j].x * 32u + merged[j].y) * (j + 1u);
    }
    o[0] = mergedCount * 1000u + total;
    o[1] = checksum;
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

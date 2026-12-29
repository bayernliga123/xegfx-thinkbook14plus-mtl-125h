// long: generated kernels with expected results
#import <Metal/Metal.h>
#include <unistd.h>
static const struct { const char *n; uint32_t w[4][2]; } T[] = {
{"q01",{{1178019514u,4527622u},{1460718159u,3542974u},{2156814906u,2690751u},{3460563104u,4525014u}}},
{"q02",{{2551539478u,60755u},{827849261u,75442u},{2318954476u,59350u},{4221322778u,74732u}}},
{"q03",{{3368351434u,235144493u},{2054936206u,50593830u},{1087930038u,251659311u},{2846752135u,67700009u}}},
{"q04",{{27193u,18025953u},{29983u,1157055u},{35129u,18025745u},{44203u,1161665u}}},
{"q05",{{1316756598u,1623421733u},{2081797150u,1892836926u},{3891414372u,1703113645u},{2797204792u,1949459948u}}},
{"q06",{{2692860654u,387386119u},{1644243892u,269551880u},{23746864u,186389262u},{1732658278u,471140616u}}},
{"q07",{{289005888u,462461u},{1687050484u,1264411217u},{639470425u,118884429u},{4094195362u,852296735u}}},
{"q08",{{333636841u,3419735406u},{3643878251u,3205978840u},{3421320705u,2927287623u},{3832021702u,3853808215u}}},
};
int main(void) { alarm(30); @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; int bad = 0, n = 0;
    id<MTLLibrary> l = [d newLibraryWithSource:@R"MSL(#include <metal_stdlib>
using namespace metal;
struct Pt { int x; int y; };
struct Acc { uint sum; uint cnt; };
struct Item { uint key; uint val; };
struct Tok { int kind; int val; };
struct Centre { int x; int y; uint n; };
constexpr constant uint SHADE[4] = {3u, 17u, 41u, 99u};
constexpr constant int COS8[8][8] = {
    {16, 16, 16, 16, 16, 16, 16, 16},
    {22, 19, 13, 4, -4, -13, -19, -22},
    {21, 9, -9, -21, -21, -9, 9, 21},
    {19, -4, -22, -13, 13, 22, 4, -19},
    {16, -16, -16, 16, 16, -16, -16, 16},
    {13, -22, 4, 19, -19, -4, 22, -13},
    {9, -21, 21, -9, -9, 21, -21, 9},
    {4, -13, 19, -22, 22, -19, 13, -4}};
constexpr constant uint ZIG[64] = {
    0u, 1u, 8u, 16u, 9u, 2u, 3u, 10u, 17u, 24u, 32u, 25u, 18u, 11u, 4u, 5u,
    12u, 19u, 26u, 33u, 40u, 48u, 41u, 34u, 27u, 20u, 13u, 6u, 7u, 14u, 21u, 28u,
    35u, 42u, 49u, 56u, 57u, 50u, 43u, 36u, 29u, 22u, 15u, 23u, 30u, 37u, 44u, 51u,
    58u, 59u, 52u, 45u, 38u, 31u, 39u, 46u, 53u, 60u, 61u, 54u, 47u, 55u, 62u, 63u};
constexpr constant uint WGT[6][6] = {
    {0u, 4u, 2u, 999u, 999u, 9u},
    {4u, 0u, 1u, 5u, 999u, 999u},
    {2u, 1u, 0u, 8u, 10u, 999u},
    {999u, 5u, 8u, 0u, 2u, 6u},
    {999u, 999u, 10u, 2u, 0u, 3u},
    {9u, 999u, 999u, 6u, 3u, 0u}};
constexpr constant uchar EXPR_A[18] = {'8', '+', '3', '*', '(', '1', '2', '-', '5', ')', '-', '6', '/', '2', '+', 'c', '*', '4'};
constexpr constant uchar EXPR_B[18] = {'(', '9', '-', '2', ')', '*', '(', 'c', '+', '3', ')', '+', '1', '8', '/', '3', '-', '5'};
constexpr constant uchar LZ_A[16] = {2u, 'a', 'b', 'c', 130u, 2u, 2u, 'x', 'y', 'z', 131u, 10u, 0u, '!', 133u, 17u};
constexpr constant uchar LZ_B[16] = {3u, 'p', 'q', 'r', 's', 132u, 3u, 1u, 'm', 'n', 134u, 12u, 0u, '?', 131u, 18u};
constexpr constant int OFF4[4][2] = {{0, 0}, {3, 1}, {1, 4}, {5, 2}};
constexpr constant uint SEED[8] = {24u, 60u, 36u, 126u, 36u, 60u, 24u, 0u};
constexpr constant uint K16[16] = {
    1116352408u, 1899447441u, 3049323471u, 3921009573u,
    961987163u, 1508970993u, 2453635748u, 2870763221u,
    3624381080u, 310598401u, 607225278u, 1426881987u,
    1925078388u, 2162078206u, 2614888103u, 3248222580u};
__attribute__((noinline)) static int cross_pt(Pt u, Pt v) { return u.x * v.y - u.y * v.x; }
__attribute__((noinline)) static Acc acc_add(thread Acc *p, uint v) {
    p->sum += v;
    p->cnt += 1u;
    return *p;
}
__attribute__((noinline)) static uint tg_sum(threadgroup uint *p, uint n) {
    uint sum = 0u;
    for (uint i = 0u; i < n; i++) sum += p[i];
    return sum;
}
__attribute__((noinline)) static uint mix_step(thread uint *p, uint v) {
    *p = (*p ^ v) * 16777619u;
    *p ^= *p >> 13;
    return *p;
}
__attribute__((noinline)) static void put_word(device uchar *s, uint idx, uint v) {
    reinterpret_cast<device uint *>(s)[idx] = v;
}
__attribute__((noinline)) static void pq_push(thread Item *pq, thread uint *n, uint key, uint val) {
    if (*n < 32u) {
        pq[*n].key = key;
        pq[*n].val = val;
        *n += 1u;
    }
}
__attribute__((noinline)) static int prec_op(int op) {
    switch (op) {
        case '*': return 2;
        case '/': return 2;
        case '+': return 1;
        case '-': return 1;
        default: return 0;
    }
}
__attribute__((noinline)) static int apply_op(thread int *vals, thread uint *sp, int op) {
    int rhs = vals[*sp - 1u];
    int lhs = vals[*sp - 2u];
    int r = 0;
    switch (op) {
        case '+': r = lhs + rhs; break;
        case '-': r = lhs - rhs; break;
        case '*': r = lhs * rhs; break;
        case '/': r = (rhs != 0) ? lhs / rhs : 0; break;
        default: r = lhs; break;
    }
    *sp -= 1u;
    vals[*sp - 1u] = r;
    return r;
}
__attribute__((noinline)) static void copy_match(device uchar *s, uint outpos, uint offset, uint len) {
    for (uint i = 0u; i < len; i++) s[outpos + i] = s[outpos + i - offset];
}
__attribute__((noinline)) static int dist2(thread Pt *p, thread Centre *ctr) {
    int dx = p->x - ctr->x;
    int dy = p->y - ctr->y;
    return dx * dx + dy * dy;
}
__attribute__((noinline)) static uint count_nb(thread uint *rows, int x, int y) {
    uint n = 0u;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            if (dx != 0 || dy != 0) {
                uint row = rows[(y + dy + 8) & 7];
                n += (row >> uint((x + dx + 8) & 7)) & 1u;
            }
        }
    }
    return n;
}
__attribute__((noinline)) static uint rotr32(uint x, uint n) {
    return (x >> n) | (x << (32u - n));
}
kernel void q01(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pt tri[3] = {{2 + int(c), 2}, {13, 4 + int(c)}, {4, 13 - int(c)}};
    threadgroup uint rows[16];
    Acc acc = {0u, 0u};
    device const uchar *src = (c & 1u) ? a + 128 : a;
    uint seed = uint(src[(c * 17u) & 63u]);
    for (uint y = 0u; y < 16u; y++) {
        rows[y] = 0u;
        for (uint x = 0u; x < 16u; x++) {
            Pt p = {int(x), int(y)};
            Pt e0v = {tri[1].x - tri[0].x, tri[1].y - tri[0].y};
            Pt e0p = {p.x - tri[0].x, p.y - tri[0].y};
            Pt e1v = {tri[2].x - tri[1].x, tri[2].y - tri[1].y};
            Pt e1p = {p.x - tri[1].x, p.y - tri[1].y};
            Pt e2v = {tri[0].x - tri[2].x, tri[0].y - tri[2].y};
            Pt e2p = {p.x - tri[2].x, p.y - tri[2].y};
            int e0 = cross_pt(e0v, e0p);
            int e1 = cross_pt(e1v, e1p);
            int e2 = cross_pt(e2v, e2p);
            uint shade = 0u;
            if (e0 >= 0 && e1 >= 0 && e2 >= 0) {
                uchar4 col = uchar4(uchar(30 + (e0 >> 1)), uchar(20 + (e1 >> 1)),
                                    uchar(10 + (e2 >> 1)), uchar(200));
                uint packed = as_type<uint>(col);
                shade = (packed >> ((x & 3u) * 8u)) & 255u;
                switch ((x + y) & 3u) {
                    case 0u: shade ^= SHADE[0]; break;
                    case 1u: shade ^= SHADE[1]; break;
                    case 2u: shade ^= SHADE[2]; break;
                    default: shade ^= SHADE[3]; break;
                }
                shade ^= uint(src[(y * 16u + x) & 63u]) & 15u;
                rows[y] += 1u;
                acc = acc_add(&acc, shade);
            }
            s[y * 16u + x] = uchar(shade);
        }
    }
    uint first_big = 99u;
    uint scan = 0u;
    while (scan < 16u) {
        if (rows[scan] > 9u) { first_big = scan; break; }
        scan += 1u;
    }
    device const uint *words = reinterpret_cast<device const uint *>(s);
    uint hash = 2166136261u ^ seed ^ b[c];
    for (uint i = 0u; i < 64u; i++) hash = mix_step(&hash, words[i]);
    ushort2 pair = ushort2(ushort(acc.sum), ushort(tg_sum(rows, 16u)));
    o[0] = hash ^ (acc.sum << 8) ^ seed;
    o[1] = as_type<uint>(pair) ^ (first_big << 16) ^ acc.cnt;
}
kernel void q02(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    int input[64];
    int tmp[64];
    int coef[64];
    Pt pos[8];
    threadgroup uint tg[8];
    Acc acc = {0u, 0u};
    device const uchar *src = (c & 1u) ? a + 64 : a;
    for (uint i = 0u; i < 8u; i++) {
        pos[i].x = int(i);
        pos[i].y = int(ZIG[i] & 7u);
        tg[i] = 0u;
    }
    for (uint r = 0u; r < 8u; r++) {
        for (uint col = 0u; col < 8u; col++) {
            uint idx = (r * 8u + col + c * 8u) & 63u;
            input[r * 8u + col] = int(src[idx]) - 128;
        }
    }
    for (uint r = 0u; r < 8u; r++) {
        for (uint k = 0u; k < 8u; k++) {
            int sum = 0;
            for (uint col = 0u; col < 8u; col++)
                sum += COS8[k][col] * input[r * 8u + col];
            tmp[r * 8u + k] = sum >> 4;
        }
    }
    for (uint col = 0u; col < 8u; col++) {
        for (uint k = 0u; k < 8u; k++) {
            int sum = 0;
            for (uint r = 0u; r < 8u; r++)
                sum += COS8[k][r] * tmp[r * 8u + col];
            coef[k * 8u + col] = sum >> 4;
        }
        tg[col] = uint(coef[col] + 8192);
    }
    uint first_big = 999u;
    for (uint i = 0u; i < 64u; i++) {
        int qv = coef[ZIG[i]];
        int divisor = 4;
        switch (i >> 4) {
            case 0u: divisor = 4; break;
            case 1u: divisor = 8; break;
            case 2u: divisor = 16; break;
            default: divisor = 32; break;
        }
        qv /= divisor;
        qv = (qv > 127) ? 127 : qv;
        qv = (qv < -127) ? -127 : qv;
        s[i] = uchar(qv + 128);
        acc = acc_add(&acc, uint(qv + 128));
        if (first_big == 999u && (qv > 20 || qv < -20)) first_big = i;
    }
    uint scan = 0u;
    uint first_hot = 999u;
    while (scan < 64u) {
        if (s[scan] > 200u) { first_hot = scan; break; }
        scan += 1u;
    }
    uchar4 head = uchar4(s[0], s[1], s[2], s[3]);
    device const uint *words = reinterpret_cast<device const uint *>(s);
    uint hash = 2166136261u ^ b[c + 8u] ^ uint(pos[c].y);
    for (uint i = 0u; i < 16u; i++) hash = mix_step(&hash, words[i]);
    o[0] = hash ^ as_type<uint>(head);
    o[1] = acc.sum ^ (first_big << 16) ^ (first_hot << 8) ^ tg_sum(tg, 8u);
}
kernel void q03(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Item pq[32];
    uint dist[6];
    uint done[6];
    threadgroup uint tg[6];
    Acc acc = {0u, 0u};
    uint pq_n = 0u;
    uint source = c;
    device const uint *bp = (c & 1u) ? b + 32 : b;
    for (uint i = 0u; i < 6u; i++) {
        dist[i] = 999u;
        done[i] = 0u;
        tg[i] = 0u;
    }
    dist[source] = 0u;
    pq_push(pq, &pq_n, 0u, source);
    uint visited = 0u;
    while (pq_n > 0u) {
        uint best = 0u;
        for (uint i = 1u; i < pq_n; i++)
            if (pq[i].key < pq[best].key) best = i;
        Item cur = pq[best];
        pq_n -= 1u;
        pq[best] = pq[pq_n];
        if (done[cur.val] != 0u) continue;
        done[cur.val] = 1u;
        visited += 1u;
        acc = acc_add(&acc, cur.key + uint(a[cur.val * 7u + c]));
        if (cur.val == 5u) break;
        for (uint v = 0u; v < 6u; v++) {
            if (WGT[cur.val][v] < 900u && done[v] == 0u) {
                uint penalty = 0u;
                switch ((cur.val + v) & 3u) {
                    case 0u: penalty = 0u; break;
                    case 1u: penalty = 1u; break;
                    case 2u: penalty = 2u; break;
                    default: penalty = 3u; break;
                }
                uint nd = dist[cur.val] + WGT[cur.val][v] + penalty;
                if (nd < dist[v]) {
                    dist[v] = nd;
                    pq_push(pq, &pq_n, nd, v);
                }
            }
        }
    }
    for (uint i = 0u; i < 6u; i++) {
        tg[i] = dist[i];
        s[i] = uchar((dist[i] > 255u) ? 255u : dist[i]);
        s[16u + i] = uchar(done[i] * 77u + i);
    }
    uchar4 head = uchar4(s[0], s[1], s[2], s[3]);
    device const uint *words = reinterpret_cast<device const uint *>(s);
    uint hash = 2166136261u ^ (bp[source] & 15u);
    for (uint i = 0u; i < 6u; i++) hash = mix_step(&hash, words[i]);
    o[0] = hash ^ (dist[5] << 12) ^ acc.sum;
    o[1] = as_type<uint>(head) ^ (visited << 24) ^ tg_sum(tg, 6u);
}
kernel void q04(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Tok toks[32];
    Tok rpn[32];
    int vals[16];
    int ops[16];
    threadgroup uint tg[16];
    Acc acc = {0u, 0u};
    for (uint k = 0u; k < 16u; k++) tg[k] = 0u;
    constant uchar *expr = (c & 1u) ? EXPR_B : EXPR_A;
    uint ntok = 0u;
    uint i = 0u;
    while (i < 18u) {
        uchar ch = expr[i];
        if (ch >= '0' && ch <= '9') {
            int value = 0;
            while (i < 18u && expr[i] >= '0' && expr[i] <= '9') {
                value = value * 10 + int(expr[i] - '0');
                i += 1u;
            }
            toks[ntok].kind = 0; toks[ntok].val = value; ntok += 1u;
        } else if (ch == 'c') {
            toks[ntok].kind = 0; toks[ntok].val = int(c); ntok += 1u; i += 1u;
        } else {
            toks[ntok].kind = (ch == '(') ? 2 : ((ch == ')') ? 3 : 1);
            toks[ntok].val = int(ch); ntok += 1u; i += 1u;
        }
    }
    uint nrpn = 0u;
    uint nops = 0u;
    for (uint t = 0u; t < ntok; t++) {
        s[t] = uchar(toks[t].val);
        switch (toks[t].kind) {
            case 0: rpn[nrpn] = toks[t]; nrpn += 1u; break;
            case 2: ops[nops] = toks[t].val; nops += 1u; break;
            case 3:
                while (nops > 0u && ops[nops - 1u] != '(') {
                    rpn[nrpn].kind = 1; rpn[nrpn].val = ops[nops - 1u];
                    nrpn += 1u; nops -= 1u;
                }
                if (nops > 0u) nops -= 1u;
                break;
            default:
                while (nops > 0u && ops[nops - 1u] != '(' &&
                       prec_op(ops[nops - 1u]) >= prec_op(toks[t].val)) {
                    rpn[nrpn].kind = 1; rpn[nrpn].val = ops[nops - 1u];
                    nrpn += 1u; nops -= 1u;
                }
                ops[nops] = toks[t].val; nops += 1u;
                break;
        }
    }
    while (nops > 0u) {
        rpn[nrpn].kind = 1; rpn[nrpn].val = ops[nops - 1u];
        nrpn += 1u; nops -= 1u;
        if (nrpn >= 32u) break;
    }
    uint sp = 0u;
    int result = 0;
    for (uint t = 0u; t < nrpn; t++) {
        acc = acc_add(&acc, uint(rpn[t].val + 64));
        if (rpn[t].kind == 0) {
            vals[sp] = rpn[t].val; sp += 1u;
        } else {
            result = apply_op(vals, &sp, rpn[t].val);
        }
        tg[t & 15u] = uint(vals[sp - 1u] + 100);
    }
    uchar4 kinds = uchar4(uchar(toks[0].kind), uchar(toks[1].kind),
                          uchar(toks[2].kind), uchar(toks[3].kind));
    device const ushort *halves = reinterpret_cast<device const ushort *>(s);
    uint readback = 0u;
    for (uint k = 0u; k < 9u; k++) readback += uint(halves[k]);
    o[0] = uint(result * 1000 + int(acc.sum)) ^ (b[c + 16u] & 255u) ^ uint(a[c * 31u]);
    o[1] = as_type<uint>(kinds) ^ (ntok << 16) ^ (nrpn << 8) ^ readback ^ tg_sum(tg, 16u);
}
kernel void q05(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Item freq[8];
    threadgroup uint tg[8];
    Acc acc = {0u, 0u};
    constant uchar *stream = (c & 1u) ? LZ_B : LZ_A;
    uint outpos = 0u;
    for (uint i = 0u; i < 8u; i++) {
        freq[i].key = uint('a') + i;
        freq[i].val = 0u;
        tg[i] = 0u;
    }
    for (uint rep = 0u; rep <= c; rep++) {
        uint ip = 0u;
        while (ip < 16u) {
            uint tag = uint(stream[ip]);
            ip += 1u;
            if (tag < 128u) {
                uint len = tag + 1u;
                for (uint k = 0u; k < len; k++) {
                    s[outpos] = stream[ip];
                    outpos += 1u;
                    ip += 1u;
                }
            } else {
                uint len = (tag & 127u) + 3u;
                uint offset = uint(stream[ip]) + 1u;
                ip += 1u;
                copy_match(s, outpos, offset, len);
                outpos += len;
            }
            if (outpos > 200u) break;
        }
    }
    for (uint i = 0u; i < outpos; i++) {
        uint cls = 0u;
        switch (s[i]) {
            case 'a': cls = 1u; break;
            case 'b': cls = 2u; break;
            case 'c': cls = 3u; break;
            case 'p': cls = 4u; break;
            case 'q': cls = 5u; break;
            case 'r': cls = 6u; break;
            case 's': cls = 7u; break;
            default: cls = 0u; break;
        }
        freq[cls].val += 1u;
        acc = acc_add(&acc, uint(s[i]) + cls * 16u);
    }
    for (uint i = 0u; i < 8u; i++) tg[i] = freq[i].val * (i + 1u);
    uchar4 head = uchar4(s[0], s[1], s[2], s[3]);
    device const uint *words = reinterpret_cast<device const uint *>(s);
    uint hash = 2166136261u ^ outpos ^ uint(a[c * 13u + 7u]);
    for (uint i = 0u; i < outpos / 4u; i++) hash = mix_step(&hash, words[i]);
    uint scan = 0u;
    uint first_bang = 999u;
    while (scan < outpos) {
        if (s[scan] == '!' || s[scan] == '?') { first_bang = scan; break; }
        scan += 1u;
    }
    o[0] = hash ^ acc.sum ^ (b[c + 24u] & 1023u);
    o[1] = as_type<uint>(head) ^ (outpos << 20) ^ (first_bang << 8) ^ tg_sum(tg, 8u);
}
kernel void q06(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    Pt pts[8];
    Centre ctr[2];
    Centre sums[2];
    uint assign[8];
    threadgroup uint tg[8];
    Acc acc = {0u, 0u};
    for (uint i = 0u; i < 8u; i++) {
        pts[i].x = int((uint(a[i * 11u + 5u]) + c * 5u) & 31u);
        pts[i].y = int((uint(a[i * 17u + 80u]) + c * 3u) & 31u);
        assign[i] = 0u;
        tg[i] = 0u;
    }
    ctr[0].x = 2 + OFF4[c][0];
    ctr[0].y = 4 + OFF4[c][1];
    ctr[0].n = 0u;
    ctr[1].x = 27 - OFF4[c][0];
    ctr[1].y = 26 - OFF4[c][1];
    ctr[1].n = 0u;
    uint iter = 0u;
    while (iter < 8u) {
        sums[0].x = 0; sums[0].y = 0; sums[0].n = 0u;
        sums[1].x = 0; sums[1].y = 0; sums[1].n = 0u;
        acc.sum = 0u;
        acc.cnt = 0u;
        for (uint i = 0u; i < 8u; i++) {
            int d0 = dist2(&pts[i], &ctr[0]);
            int d1 = dist2(&pts[i], &ctr[1]);
            uint k = (d1 < d0) ? 1u : 0u;
            assign[i] = k;
            tg[i] = k;
            sums[k].x += pts[i].x;
            sums[k].y += pts[i].y;
            sums[k].n += 1u;
            switch (k) {
                case 0u: acc = acc_add(&acc, uint(d0)); break;
                default: acc = acc_add(&acc, uint(d1)); break;
            }
        }
        Centre next0 = ctr[0];
        Centre next1 = ctr[1];
        if (sums[0].n > 0u) {
            next0.x = sums[0].x / int(sums[0].n);
            next0.y = sums[0].y / int(sums[0].n);
        }
        if (sums[1].n > 0u) {
            next1.x = sums[1].x / int(sums[1].n);
            next1.y = sums[1].y / int(sums[1].n);
        }
        next0.n = sums[0].n;
        next1.n = sums[1].n;
        uint changed = (next0.x != ctr[0].x || next0.y != ctr[0].y ||
                        next1.x != ctr[1].x || next1.y != ctr[1].y) ? 1u : 0u;
        ctr[0] = next0;
        ctr[1] = next1;
        iter += 1u;
        if (changed == 0u) break;
    }
    for (uint i = 0u; i < 8u; i++) s[i] = uchar(assign[i] * 90u + uint(pts[i].x));
    s[16] = uchar(ctr[0].x);
    s[17] = uchar(ctr[0].y);
    s[18] = uchar(ctr[1].x);
    s[19] = uchar(ctr[1].y);
    thread Centre *main_ctr = (c & 1u) ? &ctr[1] : &ctr[0];
    uchar4 packed_ctr = uchar4(s[16], s[17], s[18], s[19]);
    device const uint *words = reinterpret_cast<device const uint *>(s);
    uint hash = 2166136261u ^ uint(main_ctr->x * 31 + main_ctr->y);
    for (uint i = 0u; i < 5u; i++) hash = mix_step(&hash, words[i]);
    o[0] = hash ^ acc.sum ^ (iter << 20) ^ (b[c + 32u] & 511u);
    o[1] = as_type<uint>(packed_ctr) ^ (ctr[0].n << 16) ^ (ctr[1].n << 24) ^ tg_sum(tg, 8u);
}
kernel void q07(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint cur[8];
    uint nxt[8];
    Acc stats[8];
    threadgroup uint tg[8];
    Acc acc = {0u, 0u};
    for (uint i = 0u; i < 8u; i++) {
        cur[i] = SEED[i] ^ (uint(a[i * 13u + c * 29u]) & 102u);
        nxt[i] = 0u;
        stats[i].sum = 0u;
        stats[i].cnt = 0u;
        tg[i] = cur[i];
    }
    uint gens = c + 3u;
    uint gen = 0u;
    uint stable = 0u;
    while (gen < gens) {
        thread uint *src_rows = (gen & 1u) ? nxt : cur;
        thread uint *dst_rows = (gen & 1u) ? cur : nxt;
        uint changed = 0u;
        for (uint y = 0u; y < 8u; y++) {
            uint row = 0u;
            for (uint x = 0u; x < 8u; x++) {
                uint n = count_nb(src_rows, int(x), int(y));
                uint alive = (src_rows[y] >> x) & 1u;
                uint next_alive = 0u;
                switch (n) {
                    case 2u: next_alive = alive; break;
                    case 3u: next_alive = 1u; break;
                    default: next_alive = 0u; break;
                }
                row |= next_alive << x;
            }
            dst_rows[y] = row;
            tg[y] = row;
            if (row != src_rows[y]) changed = 1u;
            stats[y] = acc_add(&stats[y], row);
        }
        gen += 1u;
        if (changed == 0u) { stable = 1u; break; }
    }
    thread uint *final_rows = (gen & 1u) ? nxt : cur;
    uint population = 0u;
    for (uint y = 0u; y < 8u; y++) {
        s[y] = uchar(final_rows[y]);
        uint word = final_rows[y];
        while (word != 0u) {
            population += word & 1u;
            word >>= 1;
            if (population > 64u) break;
        }
        acc = acc_add(&acc, final_rows[y] * (y + 1u));
    }
    uchar4 head = uchar4(s[0], s[1], s[2], s[3]);
    device const uint *words = reinterpret_cast<device const uint *>(s);
    uint hash = 2166136261u ^ population ^ (stable << 9);
    for (uint i = 0u; i < 2u; i++) hash = mix_step(&hash, words[i]);
    ushort2 pair = ushort2(ushort(acc.sum), ushort(tg_sum(tg, 8u)));
    o[0] = hash ^ acc.sum ^ (gen << 18) ^ (b[c + 40u] & 255u);
    o[1] = as_type<uint>(head) ^ as_type<uint>(pair) ^ (population << 24);
}
kernel void q08(device const uchar *a [[buffer(0)]], device const uint *b [[buffer(1)]], device uint *o [[buffer(2)]], constant uint &c [[buffer(3)]], device uchar *s [[buffer(4)]]) {
    uint h[8];
    uint w[16];
    threadgroup uint tg[8];
    Acc acc = {0u, 0u};
    device const uint *bp = (c & 1u) ? b + 16 : b;
    for (uint i = 0u; i < 8u; i++) {
        h[i] = bp[i + c] ^ K16[i];
        tg[i] = h[i];
    }
    for (uint i = 0u; i < 16u; i++) {
        uchar4 bytes = uchar4(a[i * 4u + c], a[i * 4u + c + 1u],
                              a[i * 4u + c + 2u], a[i * 4u + c + 3u]);
        w[i] = as_type<uint>(bytes);
    }
    uint i = 8u;
    while (i < 16u) {
        uint x = w[i - 8u];
        uint y = w[i - 3u];
        switch (i & 3u) {
            case 0u: w[i] ^= rotr32(x, 7u) + y; break;
            case 1u: w[i] ^= rotr32(x, 11u) ^ (y << 3); break;
            case 2u: w[i] += rotr32(x, 17u) + (y >> 5); break;
            default: w[i] ^= rotr32(x, 23u) - y; break;
        }
        i += 1u;
        if (i > 20u) break;
    }
    for (uint r = 0u; r < 16u; r++) {
        uint s1 = rotr32(h[4], 6u) ^ rotr32(h[4], 11u) ^ rotr32(h[4], 25u);
        uint ch = (h[4] & h[5]) ^ ((~h[4]) & h[6]);
        uint temp1 = h[7] + s1 + ch + K16[r] + w[r];
        uint s0 = rotr32(h[0], 2u) ^ rotr32(h[0], 13u) ^ rotr32(h[0], 22u);
        uint maj = (h[0] & h[1]) ^ (h[0] & h[2]) ^ (h[1] & h[2]);
        uint temp2 = s0 + maj;
        h[7] = h[6];
        h[6] = h[5];
        h[5] = h[4];
        h[4] = h[3] + temp1;
        h[3] = h[2];
        h[2] = h[1];
        h[1] = h[0];
        h[0] = temp1 + temp2;
        switch (r & 3u) {
            case 0u: h[1] = mix_step(&h[1], K16[r] >> 16); break;
            case 1u: h[2] ^= w[r] >> 9; break;
            case 2u: h[3] += rotr32(w[r], 5u); break;
            default: h[6] ^= K16[r] << 1; break;
        }
        tg[r & 7u] = h[r & 7u];
        acc = acc_add(&acc, h[0] >> 24);
    }
    for (uint k = 0u; k < 8u; k++) put_word(s, k, h[k]);
    device const ushort *halves = reinterpret_cast<device const ushort *>(s);
    uint readback = 0u;
    for (uint k = 0u; k < 16u; k++) readback += uint(halves[k]);
    uint scan = 0u;
    uint nonzero = 0u;
    while (scan < 8u) {
        if (tg[scan] == 0u) break;
        nonzero += 1u;
        scan += 1u;
    }
    uchar4 tail = uchar4(uchar(h[7]), uchar(h[7] >> 8), uchar(h[7] >> 16), uchar(h[7] >> 24));
    o[0] = h[0] ^ h[4] ^ acc.sum ^ (nonzero << 20);
    o[1] = h[1] + h[5] + readback + as_type<uint>(tail);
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

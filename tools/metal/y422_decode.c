/* cc -O3 -march=x86-64-v3 -I../plugin y422_decode.c: the packed 4:2:2 row decoder against the rule written pixel by pixel */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "nvmtl_yuv422.h"
static uint8_t mix(uint8_t own, uint8_t other) { return (uint8_t)((3u * own + other + 2u) >> 2); }
static void rule(uint32_t fmt, const uint8_t *src, uint32_t w, uint8_t *o)
{
    const int gb = fmt == NVMTL_PF_GBGR422, g0 = !gb, g1 = gb ? 2 : 3, b = gb, r = gb ? 3 : 2;
    for (uint32_t x = 0, pairs = w / 2; x < w; x++, o += 4) {
        const uint32_t k = x / 2, odd = x & 1u, n = odd ? (k + 1 < pairs ? k + 1 : k) : (k ? k - 1 : 0);
        o[0] = mix(src[4 * k + r], src[4 * n + r]); o[1] = src[4 * k + (odd ? g1 : g0)];
        o[2] = mix(src[4 * k + b], src[4 * n + b]); o[3] = 255;
    }
}
int main(void)
{
    enum { W = 3840, H = 2160 };
    static uint8_t src[W * 2 + 1], a[W * 4 + 8], c[W * 4 + 8];
    int bad = 0;
    for (int f = NVMTL_PF_GBGR422; f <= NVMTL_PF_BGRG422; f++)
        for (uint32_t w = 0; w <= W; w += w < 128 ? 2 : 466) {
            for (size_t i = 0; i < sizeof src; i++) src[i] = (uint8_t)rand();
            memset(a, 0x5a, sizeof a); memset(c, 0x5a, sizeof c);
            rule(f, src + 1, w, a); nvmtl_y422_decode_row(f, src + 1, w, c);
            bad += !!memcmp(a, c, sizeof a);
        }
    const uint64_t t = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);
    for (int y = 0; y < H; y++) { src[y] ^= 1; nvmtl_y422_decode_row(NVMTL_PF_BGRG422, src, W, c); }
    printf("%s y422_decode, one 4K frame %.2f ms\n", bad ? "FAIL" : "PASS", (clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t) / 1e6);
    return bad != 0;
}

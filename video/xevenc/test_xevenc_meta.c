// HDR metadata and filler, read back by the rules of the standards.
#include "xevenc_bitstream.h"
#include <assert.h>
#include <stdlib.h>

int main(void) {
    assert(xevenc_hdr_size_valid(true, 24) && !xevenc_hdr_size_valid(true, 23));
    assert(xevenc_hdr_size_valid(false, 4) && !xevenc_hdr_size_valid(false, 5));
    assert(!xevenc_hdr_size_valid(true, 0) && !xevenc_hdr_size_valid(false, 24));
    /* BT.2020 primaries, D65, 1000 to 0.005 cd/m2; 1000 / 400 */
    static const uint8_t mdcv[24] = { 0x21,0x34, 0x9b,0xaa, 0x19,0x96, 0x08,0xfc, 0x8a,0x48, 0x39,0x08, 0x3d,0x13, 0x40,0x42,
                                      0x00,0x98,0x96,0x80, 0x00,0x00,0x00,0x32 };
    static const uint8_t clli[4] = { 0x03, 0xe8, 0x01, 0x90 };
    uint8_t sei[80], raw[80];
    size_t n = xevenc_hevc_hdr_sei(mdcv, clli, sei), r = 0;
    assert(xevenc_be(sei, 4) == n - 4 && sei[4] == 0x4e && sei[5] == 1);
    for (size_t i = 6, z = 0; i < n; i++) { /* no start code or its like inside; undo the escapes */
        if (z >= 2) { assert(sei[i] >= 3); if (sei[i] == 3) { z = 0; continue; } }
        raw[r++] = sei[i];
        z = sei[i] ? 0 : z + 1;
    }
    assert(r == 33 && raw[0] == 137 && raw[1] == 24 && !memcmp(raw + 2, mdcv, 24) && raw[26] == 144 && raw[27] == 4 && !memcmp(raw + 28, clli, 4) && raw[32] == 0x80);
    static const uint8_t zero[24] = {0};
    n = xevenc_hevc_hdr_sei(zero, zero, sei);
    for (size_t i = 6; i + 2 < n; i++) assert(sei[i] || sei[i + 1] || sei[i + 2] > 2);
    assert(n <= sizeof sei && xevenc_hevc_hdr_sei(NULL, NULL, sei) == 0);

    uint8_t obu[40];
    n = xevenc_av1_hdr_obus(mdcv, clli, obu);
    assert(n == 36 && obu[0] == 0x2a && obu[1] == 6 && obu[2] == 1 && !memcmp(obu + 3, clli, 4) && obu[7] == 0x80);
    const uint8_t *m = obu + 8;
    assert(m[0] == 0x2a && m[1] == 26 && m[2] == 2 && m[27] == 0x80);
    static const double want[8] = { 0.708, 0.292, 0.170, 0.797, 0.131, 0.046, 0.3127, 0.3290 }; /* red, green, blue, white */
    for (int i = 0; i < 8; i++) assert(fabs(xevenc_be(m + 3 + 2 * i, 2) / 65536.0 - want[i]) < 1e-4);
    assert(xevenc_be(m + 19, 4) == 1000u << 8 && xevenc_be(m + 23, 4) == 82); /* 0.005 * 16384 */

    for (int kind = 0; kind < 3; kind++) for (size_t want2 = 0; want2 < 40000; want2 += 13) {
        uint8_t *b = malloc(want2 + 1);
        const size_t got = xevenc_write_filler(b, want2, kind == 2, kind == 1);
        assert(got == (want2 < 16 ? 0 : want2));
        if (got && kind == 2) { size_t pos = 1; uint64_t v = 0; assert(b[0] == 0x7a && xevenc_read_leb128(b, got, &pos, &v) && pos + v == got && b[got - 1]); }
        else if (got) assert(xevenc_be(b, 4) + 4 == got && b[4] == (kind ? 0x4c : 0x0c) && b[got - 1] == 0x80);
        free(b);
    }
    static const uint8_t ref[] = { 0,0,0,1,0x67,1,0,0,1,0x41,9 }, nonref[] = { 0,0,1,0x01,9 };
    assert(xevenc_h264_is_reference(ref, sizeof ref) && !xevenc_h264_is_reference(nonref, sizeof nonref));
    return 0;
}

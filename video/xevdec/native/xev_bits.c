/* SPDX-License-Identifier: MIT
 * avcC/hvcC/av1C (ISO 14496-15, AV1-ISOBMFF), Annex B framing, HDR SEI (H.264/H.265 Annex D) and AV1 metadata OBUs. */
#include "xev_bits.h"
#include <stdlib.h>
#include <string.h>

static const uint8_t start_code[4] = { 0, 0, 0, 1 };

int xev_h26x_extradata(enum AVCodecID id, const uint8_t *p, size_t n, uint8_t **out, size_t *out_size, int *nal_len_size) {
    int hevc = id == AV_CODEC_ID_HEVC;
    if ((!hevc && id != AV_CODEC_ID_H264) || n < 3 || n > INT32_MAX / 4) return AVERROR_INVALIDDATA;
    size_t zeros = 0;
    while (zeros < n && !p[zeros]) zeros++;
    int annexb = zeros >= 2 && zeros < n && p[zeros] == 1;
    size_t header = hevc ? 23 : 6;
    if (!annexb && (n < header || (!hevc && p[0] != 1))) return AVERROR_INVALIDDATA;
    /* a NAL costs at least 2 input bytes and gains 2, so 2n is enough; the rest is zero padding */
    uint8_t *o = calloc(1, 2 * n + AV_INPUT_BUFFER_PADDING_SIZE);
    if (!o) return AVERROR(ENOMEM);
    size_t pos = header, len = 0;
    if (annexb) {
        memcpy(o, p, len = n);
        *nal_len_size = 0;
    } else {
        *nal_len_size = (p[hevc ? 21 : 4] & 3) + 1;
        /* avcC: SPS list then PPS list; hvcC: numOfArrays arrays */
        int lists = hevc ? p[22] : 2;
        for (int i = 0; i < lists; i++) {
            unsigned count;
            if (hevc) {
                if (n - pos < 3) goto bad;
                count = p[pos + 1] << 8 | p[pos + 2];
                pos += 3;
            } else if (i == 0) {
                count = p[5] & 31;
            } else {
                if (pos >= n) goto bad;
                count = p[pos++];
            }
            while (count--) {
                if (n - pos < 2) goto bad;
                size_t size = (size_t)p[pos] << 8 | p[pos + 1];
                pos += 2;
                if (size > n - pos) goto bad;
                if (size) {
                    memcpy(o + len, start_code, 4);
                    memcpy(o + len + 4, p + pos, size);
                    len += 4 + size;
                    pos += size;
                }
            }
        }
    }
    *out = o;
    *out_size = len;
    return 0;
bad:
    free(o);
    return AVERROR_INVALIDDATA;
}

/* Walk length-prefixed NALs; dst NULL only measures. Returns the Annex B size, 0 if broken. */
static size_t annexb(uint8_t *dst, const uint8_t *p, size_t n, int nal_len_size) {
    size_t pos = 0, out = 0;
    if (nal_len_size < 1 || nal_len_size > 4) return 0;
    while (pos < n) {
        size_t len = 0;
        if (n - pos < (size_t)nal_len_size) return 0;
        for (int i = 0; i < nal_len_size; i++) len = len << 8 | p[pos++];
        if (len > n - pos) return 0;
        if (!len) continue;
        if (out > SIZE_MAX - 4 - len) return 0;
        if (dst) {
            memcpy(dst + out, start_code, 4);
            memcpy(dst + out + 4, p + pos, len);
        }
        out += 4 + len;
        pos += len;
    }
    return out;
}

size_t xev_annexb_size(const uint8_t *p, size_t n, int nal_len_size) {
    return nal_len_size ? annexb(NULL, p, n, nal_len_size) : n;
}

void xev_annexb_write(uint8_t *dst, const uint8_t *p, size_t n, int nal_len_size) {
    if (!nal_len_size) { if (n) memcpy(dst, p, n); }
    else if (annexb(NULL, p, n, nal_len_size)) annexb(dst, p, n, nal_len_size);
}

const uint8_t *xev_av1c_obus(const uint8_t *p, size_t n, size_t *out_size) {
    *out_size = 0;
    if (n > 4 && p[0] == 0x81) { *out_size = n - 4; return p + 4; }
    if (n && (p[0] & 0xf8) == 1 << 3) { *out_size = n; return p; } /* OBU_SEQUENCE_HEADER */
    return NULL;
}

static unsigned be16(const uint8_t *p) { return p[0] << 8 | p[1]; }
static uint32_t be32(const uint8_t *p) { return (uint32_t)be16(p) << 16 | be16(p + 2); }
static AVRational q(uint32_t num, int den) { return (AVRational){ (int)num, den }; }

static void set_clli(XevHdr *hdr, const uint8_t *b) {
    hdr->has_clli = 1;
    hdr->clli = (AVContentLightMetadata){ be16(b), be16(b + 2) };
}

/* 24 bytes: three primaries, white point, max and min luminance. SEI orders the primaries G, B, R; AV1 R, G, B. */
static void set_mdcv(XevHdr *hdr, const uint8_t *b, int av1) {
    AVMasteringDisplayMetadata m = { .has_primaries = 1, .has_luminance = 1 };
    uint32_t max = be32(b + 16), min = be32(b + 20);
    for (int i = 0; i < 4; i++) { /* 3 = white point */
        int s = i == 3 || av1 ? i : (i + 2) % 3;
        for (int c = 0; c < 2; c++) {
            unsigned v = be16(b + 4 * s + 2 * c);
            AVRational r = q(v, av1 ? 1 << 16 : 50000);
            if (i < 3) m.display_primaries[i][c] = r;
            else m.white_point[c] = r;
            if (!av1) m.has_primaries &= v >= 5 && v <= (c ? 42000u : 37000u);
        }
    }
    m.max_luminance = q(max, av1 ? 1 << 8 : 10000);
    m.min_luminance = q(min, av1 ? 1 << 14 : 10000);
    if (!av1) m.has_luminance = max >= 50000 && max <= 100000000 && min <= 50000 && min < max;
    hdr->has_mdcv = 1;
    hdr->mdcv = m;
}

/* RBSP reader that drops emulation prevention bytes; -1 at the end */
typedef struct { const uint8_t *p, *end; int zeros; } Rbsp;
static int rbsp_byte(Rbsp *r) {
    if (r->zeros >= 2 && r->p < r->end && *r->p == 3) { r->p++; r->zeros = 0; }
    if (r->p >= r->end) return -1;
    int c = *r->p++;
    r->zeros = c ? 0 : r->zeros + 1;
    return c;
}

static void parse_sei(const uint8_t *p, const uint8_t *end, XevHdr *hdr) {
    Rbsp r = { p, end, 0 };
    for (;;) {
        size_t v[2] = { 0, 0 }; /* payload type, size */
        for (int i = 0; i < 2; i++) {
            int c;
            do {
                if ((c = rbsp_byte(&r)) < 0) return;
                v[i] += c;
            } while (c == 0xff);
        }
        uint8_t b[24];
        for (size_t k = 0; k < v[1]; k++) {
            int c = rbsp_byte(&r);
            if (c < 0) return;
            if (k < sizeof(b)) b[k] = c;
        }
        if (v[0] == 137 && v[1] >= 24) set_mdcv(hdr, b, 0);
        else if (v[0] == 144 && v[1] >= 4) set_clli(hdr, b);
    }
}

/* first byte after the next 00 00 01, or NULL */
static const uint8_t *next_nal(const uint8_t *p, const uint8_t *end) {
    for (const uint8_t *s = p; end - s > 2; s++) {
        s = memchr(s + 2, 1, end - s - 2);
        if (!s) break;
        s -= 2;
        if (!s[0] && !s[1]) return s + 3;
    }
    return NULL;
}

static void parse_annexb(int hevc, const uint8_t *p, const uint8_t *end, XevHdr *hdr) {
    for (const uint8_t *nal = next_nal(p, end), *next; nal && nal < end; nal = next) {
        int type = hevc ? nal[0] >> 1 & 63 : nal[0] & 31;
        if (hevc ? type < 32 : type >= 1 && type <= 5) return; /* slice: do not scan its data */
        next = next_nal(nal, end);
        if (hevc ? type != 39 && type != 40 : type != 6) continue;
        const uint8_t *stop = next ? next - 3 : end;
        while (stop > nal && !stop[-1]) stop--;
        if (stop - nal > 1 + hevc) parse_sei(nal + 1 + hevc, stop, hdr);
    }
}

static int leb128(const uint8_t **p, const uint8_t *end, uint64_t *v) {
    *v = 0;
    for (int i = 0; i < 8 && *p < end; i++) {
        uint8_t c = *(*p)++;
        *v |= (uint64_t)(c & 127) << (7 * i);
        if (!(c & 128)) return 1;
    }
    return 0;
}

static void parse_av1(const uint8_t *p, const uint8_t *end, XevHdr *hdr) {
    while (p < end) {
        uint8_t h = *p++;
        int type = h >> 3 & 15;
        if (h & 0x80 || type == 3 || type == 4 || type == 6) return; /* frame header, tile group, frame */
        if (h & 4) {
            if (p >= end) return;
            p++;
        }
        uint64_t size = end - p;
        if (h & 2 && (!leb128(&p, end, &size) || size > (uint64_t)(end - p))) return;
        const uint8_t *m = p;
        p += size;
        uint64_t kind;
        if (type != 5 || !leb128(&m, p, &kind)) continue;
        if (kind == 1 && p - m >= 4) set_clli(hdr, m);
        else if (kind == 2 && p - m >= 24) set_mdcv(hdr, m, 1);
    }
}

void xev_parse_hdr(enum AVCodecID id, const uint8_t *p, size_t n, XevHdr *hdr) {
    if (!n) return;
    if (id == AV_CODEC_ID_H264 || id == AV_CODEC_ID_HEVC) parse_annexb(id == AV_CODEC_ID_HEVC, p, p + n, hdr);
    else if (id == AV_CODEC_ID_AV1) parse_av1(p, p + n, hdr);
}

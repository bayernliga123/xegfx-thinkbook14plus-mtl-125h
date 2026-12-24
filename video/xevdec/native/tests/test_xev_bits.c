/* SPDX-License-Identifier: MIT
 * Run without arguments for everything (ASan+UBSan build), "threads" for the refcount race test only (TSan build). */
#include "../xev_bits.h"
#include <assert.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#define FF "ffmpeg -hide_banner -loglevel error -nostdin -y"
#define PASS(name) (printf("PASS %s\n", name), fflush(stdout))

/* exact-size heap copy so ASan sees any overread */
static uint8_t *dup_exact(const uint8_t *p, size_t n) {
    uint8_t *q = malloc(n);
    assert(q || !n);
    if (n) memcpy(q, p, n);
    return q;
}

/* ---- xev_av.c ---- */
static atomic_int freed;
static void count_free(void *opaque, uint8_t *data) {
    int sum = 0;
    for (int i = 0; i < 8; i++) sum += data[i]; /* reads what the other threads wrote */
    assert(opaque == &freed && sum == 8);
    atomic_fetch_add(&freed, 1);
}
typedef struct { AVBufferRef *ref; int slot; } Job;
static void *churn(void *arg) {
    Job *j = arg;
    j->ref->data[j->slot] = 1;
    for (int i = 0; i < 20000; i++) {
        AVBufferRef *r = av_buffer_ref(j->ref);
        assert(r && r->data == j->ref->data);
        av_buffer_unref(&r);
        assert(!r);
    }
    av_buffer_unref(&j->ref);
    return NULL;
}
static void test_threads(void) {
    static uint8_t data[8];
    for (int round = 0; round < 20; round++) {
        memset(data, 0, sizeof(data));
        atomic_store(&freed, 0);
        AVBufferRef *root = av_buffer_create(data, sizeof(data), count_free, &freed, 0);
        Job job[8];
        pthread_t t[8];
        for (int i = 0; i < 8; i++) job[i] = (Job){ av_buffer_ref(root), i };
        av_buffer_unref(&root);
        for (int i = 0; i < 8; i++) assert(!pthread_create(&t[i], NULL, churn, &job[i]));
        for (int i = 0; i < 8; i++) pthread_join(t[i], NULL);
        assert(atomic_load(&freed) == 1);
    }
    PASS("threaded refcount");
}

static void check_blank(const AVFrame *f) {
    assert(f->format == -1 && f->pts == AV_NOPTS_VALUE && !f->buf[0] && !f->hw_frames_ctx && !f->data[0]);
    assert(f->color_primaries == 2 && f->color_trc == 2 && f->colorspace == 2 && !f->color_range && !f->width);
    assert(!av_frame_get_side_data(f, AV_FRAME_DATA_CONTENT_LIGHT_LEVEL));
}
static void test_av(void) {
    AVFrame *a = av_frame_alloc(), *b = av_frame_alloc(), *c = av_frame_alloc();
    check_blank(a);
    static const int fmt[] = { AV_PIX_FMT_YUV420P, AV_PIX_FMT_YUV422P, AV_PIX_FMT_YUV444P, AV_PIX_FMT_GRAY8,
        AV_PIX_FMT_YUVJ420P, AV_PIX_FMT_YUVJ422P, AV_PIX_FMT_YUVJ444P, AV_PIX_FMT_NV12, AV_PIX_FMT_YUV420P10LE,
        AV_PIX_FMT_P010LE };
    for (unsigned i = 0; i < sizeof(fmt) / sizeof(*fmt); i++) {
        const AVPixFmtDescriptor *d = av_pix_fmt_desc_get(fmt[i]);
        a->format = fmt[i], a->width = 67, a->height = 35;
        assert(!av_frame_get_buffer(a, 0));
        for (int p = 0; p < 3 && a->data[p]; p++) {
            int h = p ? (35 + d->log2_chroma_h) >> d->log2_chroma_h : 35;
            assert(a->linesize[p] >= 34 && !(a->linesize[p] % 64) && !((uintptr_t)a->data[p] % 64));
            for (int k = 0; k < a->linesize[p] * h; k++) assert(!a->data[p][k]);
            memset(a->data[p], 0xff, (size_t)a->linesize[p] * h);
        }
        av_frame_unref(a);
        check_blank(a);
    }
    a->format = AV_PIX_FMT_P010LE, a->width = a->height = 1 << 30;
    assert(av_frame_get_buffer(a, 0) == AVERROR(EINVAL));
    a->format = AV_PIX_FMT_VULKAN, a->width = a->height = 16;
    assert(av_frame_get_buffer(a, 0) == AVERROR(EINVAL));
    assert(!av_pix_fmt_desc_get(AV_PIX_FMT_NONE) && av_pix_fmt_desc_get(AV_PIX_FMT_VULKAN)->flags);

    a->format = AV_PIX_FMT_NV12, a->pts = 7, a->crop_left = 2, a->colorspace = AVCOL_SPC_BT709;
    assert(!av_frame_get_buffer(a, 0));
    a->hw_frames_ctx = av_buffer_alloc(4);
    a->clli = (AVContentLightMetadata){ 9, 8 };
    a->mdcv.has_luminance = 1;
    a->sd[0] = (AVFrameSideData){ 0, (uint8_t *)&a->mdcv, sizeof(a->mdcv) };
    a->sd[1] = (AVFrameSideData){ 1, (uint8_t *)&a->clli, sizeof(a->clli) };
    assert(!av_frame_ref(b, a));
    assert(b->pts == 7 && b->crop_left == 2 && b->colorspace == 1 && b->data[1] == a->data[1]);
    assert(b->buf[0] != a->buf[0] && b->hw_frames_ctx->data == a->hw_frames_ctx->data);
    av_frame_unref(a);
    b->data[1][0] = 1;
    av_frame_move_ref(c, b);
    check_blank(b);
    assert(av_frame_get_side_data(c, 0)->data == (uint8_t *)&c->mdcv);
    assert(av_frame_get_side_data(c, 1)->data == (uint8_t *)&c->clli && c->clli.MaxCLL == 9);
    av_frame_free(&a), av_frame_free(&b), av_frame_free(&c), av_frame_free(&c);
    assert(!c);

    AVPacket *pkt = av_packet_alloc();
    assert(pkt->pts == AV_NOPTS_VALUE && !av_new_packet(pkt, 100) && pkt->size == 100);
    for (int i = 0; i < AV_INPUT_BUFFER_PADDING_SIZE; i++) assert(!pkt->data[100 + i]);
    av_packet_free(&pkt);
    assert(!pkt);
    AVDictionary *dict = NULL;
    assert(!av_dict_set(&dict, "a", "b", 0) && !dict);
    av_dict_free(&dict);
    void *m = av_mallocz(0);
    assert(m);
    av_free(m);
    PASS("frames, packets, buffers");
}

/* ---- handmade vectors ---- */
static const uint8_t avcc[] = { 1, 0x64, 0, 0x1f, 0xff, 0xe1, 0, 3, 0x67, 0xaa, 0xbb, 1, 0, 2, 0x68, 0xcc,
                                0xfd, 0xf8, 0xf8, 1, 0, 1, 0x6d }; /* High profile trailer with an SPS ext */
static const uint8_t avcc_annexb[] = { 0, 0, 0, 1, 0x67, 0xaa, 0xbb, 0, 0, 0, 1, 0x68, 0xcc };
static const uint8_t hvcc[] = { 1, 1, 0x60, 0, 0, 0, 0x90, 0, 0, 0, 0, 0, 0x5d, 0xf0, 0, 0xfc, 0xfd, 0xf8, 0xf8, 0, 0,
    0x0e, 2, 0xa0, 0, 1, 0, 3, 0x40, 0x01, 0x0c, 0x21, 0, 3, 0, 2, 0x42, 0x01, 0, 0, 0, 1, 0x44 };
static const uint8_t hvcc_annexb[] = { 0, 0, 0, 1, 0x40, 0x01, 0x0c, 0, 0, 0, 1, 0x42, 0x01, 0, 0, 0, 1, 0x44 };
static const uint8_t lengths[] = { 0, 2, 9, 8, 0, 0, 0, 3, 7, 6, 5 };
static const uint8_t av1c[] = { 0x81, 4, 0x0c, 0, 0x0a, 1, 0x42 };
/* mastering display G(13250,34500) B(7500,3000) R(34000,16000) WP(15635,16450) L(10000000,1), then MaxCLL 1000/400,
 * with the emulation prevention bytes an encoder has to insert */
#define SEI_BODY 0x89, 24, 0x33, 0xc2, 0x86, 0xc4, 0x1d, 0x4c, 0x0b, 0xb8, 0x84, 0xd0, 0x3e, 0x80, 0x3d, 0x13, 0x40, \
    0x42, 0x00, 0x98, 0x96, 0x80, 0x00, 0x00, 0x03, 0x00, 0x01, 0x90, 4, 0x03, 0xe8, 0x01, 0x90, 0x80
static const uint8_t sei264[] = { 0, 0, 0, 1, 0x09, 0x10, 0, 0, 1, 0x06, SEI_BODY, 0, 0, 0, 1, 0x65, 0x88 };
/* prefix SEI with an ff-coded unknown payload first */
static const uint8_t sei265[] = { 0, 0, 0, 1, 0x4e, 0x01, 0xff, 0x01, 0x00, SEI_BODY, 0, 0, 1, 0x26, 0x01, 0xaf };
static const uint8_t av1hdr[] = { 0x12, 0, /* temporal delimiter */
    0x2a, 6, 1, 0x03, 0xe8, 0x01, 0x90, 0x80, /* CLL */
    0x2e, 0x00, 26, 2, 0xb5, 0, 0x4a, 0x3d, 0x2b, 0x85, 0xcb, 0x85, 0x26, 0x66, 0x0f, 0x5c, /* MDCV, extension byte */
    0x50, 0x0d, 0x54, 0x39, 0, 0x03, 0xe8, 0, 0, 0, 0, 0x52, 0x80, 0x32, 1, 0 };
static const uint8_t av1_nosize[] = { 0x28, 1, 0, 5, 0, 6 };

static void check_extradata(enum AVCodecID id, const uint8_t *in, size_t n, const uint8_t *want, size_t wn, int len) {
    uint8_t *copy = dup_exact(in, n), *out;
    size_t os;
    int nls = -1;
    assert(!xev_h26x_extradata(id, copy, n, &out, &os, &nls));
    assert(out && os == wn && nls == len && (!wn || !memcmp(out, want, wn)));
    free(out), free(copy);
}

static void check_hdr264_5(const XevHdr *h) {
    static const int prim[3][2] = { { 34000, 16000 }, { 13250, 34500 }, { 7500, 3000 } };
    assert(h->has_mdcv && h->has_clli && h->clli.MaxCLL == 1000 && h->clli.MaxFALL == 400);
    assert(h->mdcv.has_primaries == 1 && h->mdcv.has_luminance == 1);
    for (int i = 0; i < 3; i++)
        for (int c = 0; c < 2; c++)
            assert(h->mdcv.display_primaries[i][c].num == prim[i][c] && h->mdcv.display_primaries[i][c].den == 50000);
    assert(h->mdcv.white_point[0].num == 15635 && h->mdcv.white_point[1].num == 16450);
    assert(h->mdcv.max_luminance.num == 10000000 && h->mdcv.max_luminance.den == 10000);
    assert(h->mdcv.min_luminance.num == 1 && h->mdcv.min_luminance.den == 10000);
}

static XevHdr parse(enum AVCodecID id, const uint8_t *p, size_t n) {
    XevHdr h = { 0 };
    uint8_t *copy = dup_exact(p, n);
    xev_parse_hdr(id, copy, n, &h);
    free(copy);
    return h;
}

static void test_vectors(void) {
    check_extradata(AV_CODEC_ID_H264, avcc, sizeof(avcc), avcc_annexb, sizeof(avcc_annexb), 4);
    check_extradata(AV_CODEC_ID_HEVC, hvcc, sizeof(hvcc), hvcc_annexb, sizeof(hvcc_annexb), 3);
    static const uint8_t empty264[] = { 1, 0x42, 0, 0x1e, 0xfc, 0xe0, 0 };
    check_extradata(AV_CODEC_ID_H264, empty264, sizeof(empty264), NULL, 0, 1);
    uint8_t empty265[23];
    memcpy(empty265, hvcc, 22);
    empty265[22] = 0;
    check_extradata(AV_CODEC_ID_HEVC, empty265, 23, NULL, 0, 3);
    check_extradata(AV_CODEC_ID_H264, avcc_annexb, sizeof(avcc_annexb), avcc_annexb, sizeof(avcc_annexb), 0);
    check_extradata(AV_CODEC_ID_HEVC, hvcc_annexb + 1, sizeof(hvcc_annexb) - 1, hvcc_annexb + 1,
                    sizeof(hvcc_annexb) - 1, 0);
    uint8_t *out;
    size_t os;
    int nls;
    assert(xev_h26x_extradata(AV_CODEC_ID_VP9, avcc, sizeof(avcc), &out, &os, &nls) == AVERROR_INVALIDDATA);
    PASS("avcC/hvcC vectors");

    /* lengths = {00 02 | 09 08} {00 00} {00 03 | 07 06 05} with 2-byte sizes */
    static const uint8_t want[] = { 0, 0, 0, 1, 9, 8, 0, 0, 0, 1, 7, 6, 5 };
    assert(xev_annexb_size(lengths, sizeof(lengths), 2) == sizeof(want));
    uint8_t dst[sizeof(want)];
    xev_annexb_write(dst, lengths, sizeof(lengths), 2);
    assert(!memcmp(dst, want, sizeof(want)));
    for (int len = 1; len <= 4; len++) {
        uint8_t in[8] = { 0 }, o[6];
        in[len - 1] = 2, in[len] = 0x41, in[len + 1] = 0x9a;
        assert(xev_annexb_size(in, len + 2, len) == 6);
        xev_annexb_write(o, in, len + 2, len);
        assert(!memcmp(o, "\0\0\0\1\x41\x9a", 6));
        assert(!xev_annexb_size(in, len + 1, len)); /* NAL past the end */
    }
    assert(!xev_annexb_size(lengths, sizeof(lengths), 5) && !xev_annexb_size(lengths, sizeof(lengths), -1));
    static const uint8_t huge[] = { 0xff, 0xff, 0xff, 0xff, 1 };
    assert(!xev_annexb_size(huge, 5, 4));
    assert(xev_annexb_size(lengths, sizeof(lengths), 0) == sizeof(lengths));
    uint8_t same[sizeof(lengths)];
    xev_annexb_write(same, lengths, sizeof(lengths), 0);
    assert(!memcmp(same, lengths, sizeof(lengths)));
    PASS("Annex B conversion vectors");

    assert(xev_av1c_obus(av1c, sizeof(av1c), &os) == av1c + 4 && os == 3);
    assert(xev_av1c_obus(av1c + 4, 3, &os) == av1c + 4 && os == 3);
    assert(!xev_av1c_obus(av1c, 4, &os) && !os && !xev_av1c_obus(av1c, 0, &os) && !xev_av1c_obus(avcc, 9, &os));
    PASS("av1C vectors");

    XevHdr h = parse(AV_CODEC_ID_H264, sei264, sizeof(sei264));
    check_hdr264_5(&h);
    h = parse(AV_CODEC_ID_HEVC, sei265, sizeof(sei265));
    check_hdr264_5(&h);
    XevHdr kept = h;
    xev_parse_hdr(AV_CODEC_ID_HEVC, lengths, sizeof(lengths), &kept);
    assert(!memcmp(&kept, &h, sizeof(h)));
    /* SEI after the first slice is not looked at */
    uint8_t late[sizeof(sei265) + 8] = { 0, 0, 1, 0x26, 0x01 };
    memcpy(late + 8, sei265, sizeof(sei265));
    h = parse(AV_CODEC_ID_HEVC, late, sizeof(late));
    assert(!h.has_mdcv && !h.has_clli);
    /* out of range values clear the flags but keep the metadata */
    uint8_t bad[sizeof(sei264)];
    memcpy(bad, sei264, sizeof(bad));
    bad[12] = 0xff;           /* first primary x */
    bad[12 + 16] = 0x7f;      /* max luminance */
    h = parse(AV_CODEC_ID_H264, bad, sizeof(bad));
    assert(h.has_mdcv && !h.mdcv.has_primaries && !h.mdcv.has_luminance);
    h = parse(AV_CODEC_ID_AV1, av1hdr, sizeof(av1hdr));
    assert(h.has_clli && h.clli.MaxCLL == 1000 && h.clli.MaxFALL == 400 && h.has_mdcv);
    assert(h.mdcv.has_primaries && h.mdcv.has_luminance);
    assert(h.mdcv.display_primaries[0][0].num == 0xb500 && h.mdcv.display_primaries[0][0].den == 65536);
    assert(h.mdcv.display_primaries[2][1].num == 0x0f5c && h.mdcv.white_point[0].num == 0x500d);
    assert(h.mdcv.max_luminance.num == 0x3e800 && h.mdcv.max_luminance.den == 256);
    assert(h.mdcv.min_luminance.num == 0x52 && h.mdcv.min_luminance.den == 16384);
    h = parse(AV_CODEC_ID_AV1, av1_nosize, sizeof(av1_nosize));
    assert(h.has_clli && h.clli.MaxCLL == 5 && h.clli.MaxFALL == 6 && !h.has_mdcv);
    PASS("HDR metadata vectors");
}

static void test_truncation(void) {
    static const struct { const uint8_t *p; size_t n; enum AVCodecID id; } in[] = {
        { avcc, sizeof(avcc), AV_CODEC_ID_H264 }, { hvcc, sizeof(hvcc), AV_CODEC_ID_HEVC },
        { lengths, sizeof(lengths), AV_CODEC_ID_H264 }, { av1c, sizeof(av1c), AV_CODEC_ID_AV1 },
        { sei264, sizeof(sei264), AV_CODEC_ID_H264 }, { sei265, sizeof(sei265), AV_CODEC_ID_HEVC },
        { av1hdr, sizeof(av1hdr), AV_CODEC_ID_AV1 }, { av1_nosize, sizeof(av1_nosize), AV_CODEC_ID_AV1 } };
    for (unsigned i = 0; i < sizeof(in) / sizeof(*in); i++)
        for (size_t n = 0; n <= in[i].n; n++) {
            uint8_t *c = dup_exact(in[i].p, n), *out;
            size_t os;
            int nls;
            XevHdr h = { 0 };
            int r = xev_h26x_extradata(in[i].id, c, n, &out, &os, &nls);
            if (!r) free(out);
            /* avcC is complete once the PPS list is, at byte 16 */
            if (in[i].p == avcc) assert(!r == (n >= 16));
            if (in[i].p == hvcc) assert(!r == (n == in[i].n));
            if (in[i].p == lengths) assert(!!xev_annexb_size(c, n, 2) == (n == 4 || n == 6 || n == 11));
            xev_av1c_obus(c, n, &os);
            xev_parse_hdr(in[i].id, c, n, &h);
            free(c);
        }
    PASS("truncation at every length");
}

/* ---- random and mutated input ---- */
static uint64_t rng;
static unsigned rnd(unsigned n) {
    rng ^= rng << 13, rng ^= rng >> 7, rng ^= rng << 17;
    return rng % n;
}
static void fuzz(int seed, int count) {
    static const struct { const uint8_t *p; size_t n; } seeds[] = {
        { avcc, sizeof(avcc) }, { hvcc, sizeof(hvcc) }, { lengths, sizeof(lengths) }, { av1c, sizeof(av1c) },
        { sei264, sizeof(sei264) }, { sei265, sizeof(sei265) }, { av1hdr, sizeof(av1hdr) } };
    static const uint8_t spice[] = { 0, 0, 0, 1, 3, 0xff, 0x80, 6, 0x4e, 0x89, 0x90, 0x2a };
    uint8_t buf[512];
    rng = 0x9e3779b97f4a7c15u * (seed + 1);
    while (count--) {
        size_t n;
        if (rnd(4)) {
            unsigned s = rnd(sizeof(seeds) / sizeof(*seeds));
            memcpy(buf, seeds[s].p, n = seeds[s].n);
            for (int k = 1 + rnd(6); k--;) {
                if (n && rnd(3)) buf[rnd(n)] = rnd(2) ? spice[rnd(sizeof(spice))] : rnd(256);
                else if (n && rnd(2)) n = rnd(n + 1);
                else {
                    size_t add = rnd(32);
                    while (add-- && n < sizeof(buf)) buf[n++] = spice[rnd(sizeof(spice))];
                }
            }
        } else {
            n = rnd(96);
            for (size_t i = 0; i < n; i++) buf[i] = rnd(2) ? spice[rnd(sizeof(spice))] : rnd(256);
        }
        uint8_t *c = dup_exact(buf, n), *out;
        size_t os;
        int nls;
        for (enum AVCodecID id = AV_CODEC_ID_H264; id <= AV_CODEC_ID_AV1; id++) {
            XevHdr h = { 0 };
            if (!xev_h26x_extradata(id, c, n, &out, &os, &nls)) {
                assert(out && os <= 2 * n && nls >= 0 && nls <= 4);
                free(out);
            }
            xev_parse_hdr(id, c, n, &h);
        }
        int len = rnd(6);
        size_t size = xev_annexb_size(c, n, len);
        uint8_t *dst = malloc(size);
        xev_annexb_write(dst, c, n, len); /* also called when broken: must write nothing */
        if (size && len) assert(!memcmp(dst, "\0\0\0\1", 4));
        free(dst);
        const uint8_t *o = xev_av1c_obus(c, n, &os);
        assert(o ? os && o >= c && o + os == c + n : !os);
        free(c);
    }
}
static void test_fuzz(void) {
    for (int i = 0; i < 8; i++)
        if (!fork()) { fuzz(i, 250000); _exit(0); }
    for (int i = 0, status; i < 8; i++) assert(wait(&status) > 0 && WIFEXITED(status) && !WEXITSTATUS(status));
    PASS("2000000 random/mutated inputs");
}

/* ---- real files ---- */
static uint8_t *slurp(const char *path, size_t *n) {
    FILE *f = fopen(path, "rb");
    assert(f && !fseek(f, 0, SEEK_END));
    *n = ftell(f);
    rewind(f);
    uint8_t *p = malloc(*n);
    assert(p && fread(p, 1, *n, f) == *n);
    fclose(f);
    return p;
}
typedef struct { const uint8_t *p; size_t n; } Nal;
/* split Annex B with 3 or 4 byte start codes */
static int split(const uint8_t *p, size_t n, Nal *nal, int max) {
    int count = 0;
    for (size_t i = 0; i + 3 <= n; i++) {
        if (p[i] || p[i + 1] || p[i + 2] != 1) continue;
        if (count) {
            const uint8_t *end = p + i;
            while (!end[-1]) end--;
            nal[count - 1].n = end - nal[count - 1].p;
        }
        assert(count < max);
        nal[count++] = (Nal){ p + i + 3, 0 };
        i += 2;
    }
    if (count) nal[count - 1].n = p + n - nal[count - 1].p;
    return count;
}
static int same(Nal a, Nal b) { return a.n == b.n && !memcmp(a.p, b.p, a.n); }

static void compare(const char *dir, int hevc) {
    char cmd[2048], path[512];
    const char *codec = hevc ? "hevc" : "h264";
    snprintf(cmd, sizeof(cmd),
             FF " -f lavfi -i testsrc2=size=320x180:rate=25 -frames:v 20 -pix_fmt %s %s '%s/%s.mp4' && "
             FF " -i '%s/%s.mp4' -map 0:v -c copy -f data '%s/%s.pkt' && "
             FF " -i '%s/%s.mp4' -map 0:v -c copy -bsf:v %s_mp4toannexb -f %s '%s/%s.exp'",
             hevc ? "yuv420p10le" : "yuv420p",
             hevc ? "-c:v libx265 -tag:v hvc1 -x265-params 'log-level=error:keyint=8:master-display="
                    "G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,1):max-cll=1000,400'"
                  : "-c:v libx264 -g 8",
             dir, codec, dir, codec, dir, codec, dir, codec, codec, codec, dir, codec);
    assert(!system(cmd));
    size_t mn, pn, en, os;
    snprintf(path, sizeof(path), "%s/%s.mp4", dir, codec);
    uint8_t *mp4 = slurp(path, &mn), *extra;
    unlink(path);
    snprintf(path, sizeof(path), "%s/%s.pkt", dir, codec);
    uint8_t *pkt = slurp(path, &pn);
    unlink(path);
    snprintf(path, sizeof(path), "%s/%s.exp", dir, codec);
    uint8_t *exp = slurp(path, &en);
    unlink(path);

    const uint8_t *box = memmem(mp4, mn, hevc ? "hvcC" : "avcC", 4);
    assert(box);
    size_t bn = ((size_t)box[-4] << 24 | box[-3] << 16 | box[-2] << 8 | box[-1]) - 8;
    int nls;
    uint8_t *config = dup_exact(box + 4, bn);
    assert(!xev_h26x_extradata(hevc ? AV_CODEC_ID_HEVC : AV_CODEC_ID_H264, config, bn, &extra, &os, &nls) && nls == 4);
    size_t size = xev_annexb_size(pkt, pn, nls);
    assert(size);
    uint8_t *ours = malloc(size);
    xev_annexb_write(ours, pkt, pn, nls);

    static Nal a[512], b[512], x[64];
    int na = split(ours, size, a, 512), nb = split(exp, en, b, 512), nx = split(extra, os, x, 64);
    assert(na && nx >= 2);
    /* the filter repeats the whole extradata (x265 puts its SEI there too) before every IDR; the rest must be equal */
    int i = 0, j = 0, sets = 0;
    while (j < nb) {
        int k = 0;
        while (k < nx && j + k < nb && same(x[k], b[j + k])) k++;
        if (k == nx) { sets++, j += nx; continue; }
        assert(i < na && same(a[i], b[j]));
        i++, j++;
    }
    assert(i == na && sets >= 2);
    if (hevc) {
        XevHdr h = parse(AV_CODEC_ID_HEVC, ours, size);
        check_hdr264_5(&h);
    }
    printf("PASS real %s file (%d NALs, %d inserted copies of %d extradata NALs match %s_mp4toannexb%s)\n", codec, na,
           sets, nx, codec, hevc ? ", x265 HDR SEI parsed" : "");
    fflush(stdout);
    free(mp4), free(pkt), free(exp), free(extra), free(config), free(ours);
}

int main(int argc, char **argv) {
    test_threads();
    if (argc > 1 && !strcmp(argv[1], "threads")) return 0;
    test_av();
    test_vectors();
    test_truncation();
    test_fuzz();
    char dir[] = "/tmp/xevbits.XXXXXX";
    const char *tmp = getenv("TMPDIR");
    char path[512];
    snprintf(path, sizeof(path), "%s/xevbits.XXXXXX", tmp ? tmp : dir);
    assert(mkdtemp(path));
    compare(path, 0);
    compare(path, 1);
    rmdir(path);
    return 0;
}

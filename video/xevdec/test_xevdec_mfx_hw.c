/*
 * test_xevdec_mfx_hw.c — Unit, fuzz, and live vcs0 hardware tests for xevdec_mfx_hw.h
 *
 * Mode 1 (ASan+UBSan standalone unit + fuzz tests, zero external deps):
 *   xcrun clang -arch x86_64 -O2 -g -fsanitize=address,undefined -fno-omit-frame-pointer \
 *     -Wall -Wextra -Werror -Ivideo/xevdec \
 *     video/xevdec/test_xevdec_mfx_hw.c -o /tmp/test_mfx_unit && /tmp/test_mfx_unit
 *
 * Mode 2 (Live Intel MTL 0x8086:0x7d55 vcs0 hardware JPEG & MPEG-2 decode + PSNR vs libavcodec):
 *   xcrun clang -arch x86_64 -O2 -march=x86-64-v3 -Wall -Wextra -DXEVDEC_MFX_TEST_LIVE \
 *     -Ivideo/xevdec -I$HOME/src/ffmpeg-vk/src \
 *     -I$HOME/src/ffmpeg-vk/build \
 *     video/xevdec/test_xevdec_mfx_hw.c \
 *     $HOME/src/ffmpeg-vk/build/libavcodec/libavcodec.a \
 *     $HOME/src/ffmpeg-vk/build/libavutil/libavutil.a \
 *     $HOME/src/ffmpeg-vk/build/libswresample/libswresample.a \
 *     -lz -lbz2 -liconv -lpthread -lm -o /tmp/test_mfx_live && /tmp/test_mfx_live <dir>
 */

#include <assert.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef XEVDEC_MFX_TEST_LIVE
#define XEVDEC_MFX_ENABLE_RUNTIME
#include <mach/mach_time.h>
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/dict.h>
#include <libavutil/imgutils.h>
#endif

#include "xevdec_mfx_hw.h"

static int g_checks = 0;

#define CHECK(cond) do { \
    g_checks++; \
    if (!(cond)) { \
        fprintf(stderr, "FAIL at %s:%d: %s\n", __FILE__, __LINE__, #cond); \
        exit(1); \
    } \
} while (0)

/* ---- Deterministic PRNG for fuzzing ---- */
static uint64_t g_rng = 0x9E3779B97F4A7C15ULL;
static uint32_t next_u32(void) {
    uint64_t x = g_rng;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    g_rng = x;
    return (uint32_t)(x >> 32);
}

/* ---- Synthetic JPEG Builder ---- */
typedef struct {
    uint8_t data[4096];
    size_t  len;
} ByteBuf;

static void bb_u8(ByteBuf *b, uint8_t v) {
    assert(b->len < sizeof(b->data));
    b->data[b->len++] = v;
}
static void bb_be16(ByteBuf *b, uint16_t v) {
    bb_u8(b, (uint8_t)(v >> 8));
    bb_u8(b, (uint8_t)(v & 0xFFu));
}

static void build_synthetic_jpeg(ByteBuf *b, uint16_t w, uint16_t h, uint8_t nf,
                                 const uint8_t hv[3], uint8_t sofMarker, uint8_t prec,
                                 bool includeDht, uint16_t dri, bool adobeRgb, bool secondSos) {
    b->len = 0;
    bb_u8(b, 0xFF); bb_u8(b, 0xD8); /* SOI */

    /* APP0 JFIF */
    bb_u8(b, 0xFF); bb_u8(b, 0xE0); bb_be16(b, 16);
    for (int i = 0; i < 14; i++) bb_u8(b, 0);

    if (adobeRgb) {
        bb_u8(b, 0xFF); bb_u8(b, 0xEE); bb_be16(b, 14);
        const char tag[6] = "Adobe";
        for (int i = 0; i < 5; i++) bb_u8(b, (uint8_t)tag[i]);
        for (int i = 0; i < 6; i++) bb_u8(b, 0);
        bb_u8(b, 0); /* transform = 0 (RGB) */
    }

    /* DQT (table 0 & table 1 packed in one marker) */
    bb_u8(b, 0xFF); bb_u8(b, 0xDB); bb_be16(b, (uint16_t)(2 + 2 * 65));
    for (int t = 0; t < 2; t++) {
        bb_u8(b, (uint8_t)t);
        for (int j = 0; j < 64; j++) bb_u8(b, (uint8_t)(16 + t + (j & 7)));
    }

    if (dri > 0) {
        bb_u8(b, 0xFF); bb_u8(b, 0xDD); bb_be16(b, 4); bb_be16(b, dri);
    }

    /* SOF */
    bb_u8(b, 0xFF); bb_u8(b, sofMarker);
    bb_be16(b, (uint16_t)(8 + 3 * nf));
    bb_u8(b, prec);
    bb_be16(b, h);
    bb_be16(b, w);
    bb_u8(b, nf);
    for (uint8_t i = 0; i < nf; i++) {
        bb_u8(b, (uint8_t)(i + 1));
        bb_u8(b, hv[i]);
        bb_u8(b, (i == 0) ? 0u : 1u);
    }

    if (includeDht) {
        /* Emit minimal valid DC0, AC0, DC1, AC1 */
        bb_u8(b, 0xFF); bb_u8(b, 0xC4);
        bb_be16(b, (uint16_t)(2 + 4 * (1 + 16 + 1)));
        const uint8_t hdrs[4] = { 0x00, 0x10, 0x01, 0x11 };
        for (int t = 0; t < 4; t++) {
            bb_u8(b, hdrs[t]);
            bb_u8(b, 1); /* 1 code of len 1 */
            for (int k = 1; k < 16; k++) bb_u8(b, 0);
            bb_u8(b, 0); /* symbol 0 */
        }
    }

    /* SOS */
    bb_u8(b, 0xFF); bb_u8(b, 0xDA);
    bb_be16(b, (uint16_t)(6 + 2 * nf));
    bb_u8(b, nf);
    for (uint8_t i = 0; i < nf; i++) {
        bb_u8(b, (uint8_t)(i + 1));
        bb_u8(b, (i == 0) ? 0x00u : 0x11u);
    }
    bb_u8(b, 0); bb_u8(b, 63); bb_u8(b, 0);

    /* Scan payload with byte stuffing 0xFF00 and RST0 0xFFD0 */
    bb_u8(b, 0x12); bb_u8(b, 0xFF); bb_u8(b, 0x00);
    bb_u8(b, 0x34); bb_u8(b, 0xFF); bb_u8(b, 0xD0);
    bb_u8(b, 0x56); bb_u8(b, 0x78);

    if (secondSos) {
        bb_u8(b, 0xFF); bb_u8(b, 0xDA);
        bb_be16(b, 8);
        bb_u8(b, 1); bb_u8(b, 1); bb_u8(b, 0);
        bb_u8(b, 0); bb_u8(b, 63); bb_u8(b, 0);
        bb_u8(b, 0xAA);
    }

    bb_u8(b, 0xFF); bb_u8(b, 0xD9); /* EOI */
}

/* ---- Unit Test 1: JPEG Parser & Packer ---- */
static void test_jpeg_parser_and_packer(void) {
    ByteBuf b;
    XeMfxJpegFrame jf;

    /* 4:2:0 with DHT + DRI */
    const uint8_t hv420[3] = { 0x22, 0x11, 0x11 };
    build_synthetic_jpeg(&b, 1920, 1080, 3, hv420, 0xC0, 8, true, 120, false, false);
    CHECK(xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    CHECK(jf.width == 1920 && jf.height == 1080);
    CHECK(jf.alignedWidth == 1920 && jf.alignedHeight == 1088);
    CHECK(jf.inputFormatYuv == XEVDEC_MFX_JPEG_FMT_YUV420);
    CHECK(jf.outputFormatYuv == XEVDEC_MFX_JPEG_OUT_NV12);
    CHECK(!jf.vertDownSample && !jf.horizDownSample);
    CHECK(jf.mcuCount == 120u * 68u);
    CHECK(jf.restartInterval == 120u);
    CHECK(!jf.injectedStdHuff);
    CHECK(jf.scanDataLen == 8u); /* Kept 0xFF00 and 0xFFD0 inside scan */

    /* Verify probe helper */
    int pw = 0, ph = 0; bool pfr = false;
    CHECK(xevdec_mfx_jpeg_probe(b.data, b.len, &pw, &ph, &pfr));
    CHECK(pw == 1920 && ph == 1080 && pfr == true);

    /* MJPEG without DHT -> Annex K auto-injection */
    build_synthetic_jpeg(&b, 1280, 720, 3, hv420, 0xC0, 8, false, 0, false, false);
    CHECK(xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    CHECK(jf.injectedStdHuff);
    CHECK(memcmp(jf.dcBits[0], xevdec_mfx_std_dc_luma_bits, 12) == 0);
    CHECK(memcmp(jf.acVals[1], xevdec_mfx_std_ac_chroma_vals, 162) == 0);

    /* 4:2:2 H 2Y (1920x1080 -> 1920x1080, vertDownSample=true) */
    const uint8_t hv422h[3] = { 0x21, 0x11, 0x11 };
    build_synthetic_jpeg(&b, 1920, 1080, 3, hv422h, 0xC0, 8, true, 0, false, false);
    CHECK(xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    CHECK(jf.inputFormatYuv == XEVDEC_MFX_JPEG_FMT_YUV422H_2Y);
    CHECK(jf.outputFormatYuv == XEVDEC_MFX_JPEG_OUT_NV12);
    CHECK(jf.vertDownSample && !jf.horizDownSample);
    CHECK(jf.alignedWidth == 1920 && jf.alignedHeight == 1080);
    CHECK(jf.mcuCount == 120u * 135u);

    /* 4:2:2 V 2Y */
    const uint8_t hv422v[3] = { 0x12, 0x11, 0x11 };
    build_synthetic_jpeg(&b, 640, 480, 3, hv422v, 0xC0, 8, true, 0, false, false);
    CHECK(xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    CHECK(jf.inputFormatYuv == XEVDEC_MFX_JPEG_FMT_YUV422V_2Y);
    CHECK(jf.horizDownSample && !jf.vertDownSample);

    /* 4:4:4 -> 3-plane planar output */
    const uint8_t hv444[3] = { 0x11, 0x11, 0x11 };
    build_synthetic_jpeg(&b, 643, 481, 3, hv444, 0xC0, 8, true, 0, false, false);
    CHECK(xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    CHECK(jf.inputFormatYuv == XEVDEC_MFX_JPEG_FMT_YUV444);
    CHECK(jf.outputFormatYuv == XEVDEC_MFX_JPEG_OUT_PLANAR);
    CHECK(jf.alignedWidth == 648 && jf.alignedHeight == 488);

    /* 4:0:0 grayscale */
    const uint8_t hv400[3] = { 0x11, 0x00, 0x00 };
    build_synthetic_jpeg(&b, 513, 257, 1, hv400, 0xC0, 8, false, 0, false, false);
    CHECK(xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    CHECK(jf.inputFormatYuv == XEVDEC_MFX_JPEG_FMT_YUV400);
    CHECK(jf.outputFormatYuv == XEVDEC_MFX_JPEG_OUT_PLANAR);
    CHECK(jf.huffValid[0] && !jf.huffValid[1]);

    /* Max dimension 16384x16384 (4:2:0) */
    build_synthetic_jpeg(&b, 16384, 16384, 3, hv420, 0xC0, 8, true, 0, false, false);
    CHECK(xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    CHECK(jf.mcuCount == 1024u * 1024u);

    /* Rejections: progressive SOF2, lossless SOF3, 12-bit, Adobe RGB, multi-scan, >16384, CMYK */
    build_synthetic_jpeg(&b, 640, 480, 3, hv420, 0xC2, 8, true, 0, false, false);
    CHECK(!xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    build_synthetic_jpeg(&b, 640, 480, 3, hv420, 0xC3, 8, true, 0, false, false);
    CHECK(!xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    build_synthetic_jpeg(&b, 640, 480, 3, hv420, 0xC0, 12, true, 0, false, false);
    CHECK(!xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    build_synthetic_jpeg(&b, 640, 480, 3, hv420, 0xC0, 8, true, 0, true, false);
    CHECK(!xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    build_synthetic_jpeg(&b, 640, 480, 3, hv420, 0xC0, 8, true, 0, false, true);
    CHECK(!xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    build_synthetic_jpeg(&b, 16385, 64, 3, hv420, 0xC0, 8, true, 0, false, false);
    CHECK(!xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    build_synthetic_jpeg(&b, 0, 64, 3, hv420, 0xC0, 8, true, 0, false, false);
    CHECK(!xevdec_mfx_parse_jpeg(b.data, b.len, &jf));

    /* Verify JPEG command packer exact DWs & opcodes */
    build_synthetic_jpeg(&b, 1920, 1080, 3, hv420, 0xC0, 8, false, 64, false, false);
    CHECK(xevdec_mfx_parse_jpeg(b.data, b.len, &jf));
    XeMfxSurfaceLayout surf;
    CHECK(xevdec_mfx_calc_surface_layout(jf.alignedWidth, jf.alignedHeight, false, false, &surf));
    CHECK(surf.pitch == 1920u); /* 1920 is a multiple of 128! */
    CHECK(surf.yOffsetUCb == 1088u); /* 1088 is a multiple of 32! */

    uint32_t dws[512];
    XeMfxJpegBatchAddrs addrs = {
        .dstSurfAddr = 0x10000000ULL,
        .bsAddr = 0x20000000ULL,
        .bsUpperBound = 0x20200000ULL,
        .mocsIo = XEVDEC_MFX_MTL_MOCS_UC,
        .tileMode = XEVDEC_MFX_TILEMODE_TILE4,
    };
    size_t n = xevdec_mfx_pack_jpeg_batch(&jf, &surf, &addrs, dws, 512);
    /* Expected: preamble(5+2+1+5+1=14) + surf(6) + buf(68) + ind(26) + pic(3) + 3*qm(54) + 2*huff(106) + bsd(6) + epilogue(1+5+1=7 + 1 pad = 8) = 291 -> padded even 290? Let's check exact sum! */
    /* 14 + 6 + 68 + 26 + 3 + 54 + 106 + 6 = 283; +1(WAIT)+5(FLUSH)+1(END)=290 (already even!) */
    CHECK(n == 290u);
    CHECK(dws[0] == XEVDEC_MFX_CMD_MI_FLUSH_DW);
    CHECK(dws[5] == XEVDEC_MFX_CMD_MI_FORCE_WAKEUP);
    CHECK(dws[6] == ((0x0300u << 16) | (1u << 9)));
    CHECK(dws[7] == XEVDEC_MFX_CMD_MFX_WAIT);
    CHECK(dws[8] == XEVDEC_MFX_CMD_PIPE_MODE_SELECT);
    CHECK((dws[9] & 0xFu) == XEVDEC_MFX_SS_JPEG);
    CHECK(dws[14] == XEVDEC_MFX_CMD_SURFACE_STATE);
    CHECK((dws[17] & 3u) == XEVDEC_MFX_TILEMODE_TILE4);
    CHECK(((dws[17] >> 27) & 1u) == 0u); /* InterleaveChroma == 0 */
    CHECK(dws[20] == XEVDEC_MFX_CMD_PIPE_BUF_ADDR);
    CHECK(dws[23] == XEVDEC_MFX_MTL_MOCS_UC);
    CHECK(dws[88] == XEVDEC_MFX_CMD_IND_OBJ_BASE_ADDR);
    CHECK(dws[114] == XEVDEC_MFX_CMD_JPEG_PIC_STATE);
    CHECK(dws[117] == XEVDEC_MFX_CMD_QM_STATE);
    CHECK(dws[171] == XEVDEC_MFX_CMD_JPEG_HUFF_TABLE);
    CHECK(dws[224] == XEVDEC_MFX_CMD_JPEG_HUFF_TABLE);
    CHECK(dws[277] == XEVDEC_MFX_CMD_JPEG_BSD_OBJECT);
    CHECK(dws[289] == XEVDEC_MFX_CMD_MI_BATCH_END);
    /* Overflow protection */
    CHECK(xevdec_mfx_pack_jpeg_batch(&jf, &surf, &addrs, dws, 100) == 0u);
}

/* ---- Synthetic MPEG-2 BitWriter & Unit Test 2 ---- */
typedef struct {
    uint8_t data[4096];
    size_t  bitPos;
} BitWriter;

static void bw_bits(BitWriter *bw, uint32_t val, int n) {
    for (int i = n - 1; i >= 0; i--) {
        size_t byteIdx = bw->bitPos >> 3;
        assert(byteIdx < sizeof(bw->data));
        uint32_t shift = 7u - (uint32_t)(bw->bitPos & 7u);
        if ((bw->bitPos & 7u) == 0u) bw->data[byteIdx] = 0;
        if ((val >> i) & 1u) bw->data[byteIdx] |= (uint8_t)(1u << shift);
        bw->bitPos++;
    }
}
static void bw_align(BitWriter *bw) {
    while (bw->bitPos & 7u) bw_bits(bw, 0, 1);
}
static void bw_sc(BitWriter *bw, uint8_t code) {
    bw_align(bw);
    bw_bits(bw, 0x00000100u | code, 32);
}

static size_t build_synthetic_mpeg2_frame(uint8_t *out, uint16_t w, uint16_t h,
                                          uint8_t chromaFmt, uint8_t picType, uint8_t picStruct,
                                          bool includeSeq, bool includeSeqExt, bool customQm,
                                          bool multiSliceFirstRow) {
    BitWriter bw;
    memset(&bw, 0, sizeof(bw));
    if (includeSeq) {
        bw_sc(&bw, 0xB3);
        bw_bits(&bw, w & 0xFFFu, 12);
        bw_bits(&bw, h & 0xFFFu, 12);
        bw_bits(&bw, 2, 4);     /* aspect */
        bw_bits(&bw, 4, 4);     /* fps */
        bw_bits(&bw, 1000, 18); /* bitrate */
        bw_bits(&bw, 1, 1);     /* marker */
        bw_bits(&bw, 112, 10);  /* vbv */
        bw_bits(&bw, 0, 1);     /* constrained */
        bw_bits(&bw, customQm ? 1u : 0u, 1);
        if (customQm) {
            for (int j = 0; j < 64; j++) bw_bits(&bw, (uint32_t)(8 + (j & 31)), 8);
        }
        bw_bits(&bw, 0, 1); /* default non-intra */
    }
    if (includeSeqExt) {
        bw_sc(&bw, 0xB5);
        bw_bits(&bw, 0x1, 4); /* SeqExt */
        bw_bits(&bw, 0x48, 8); /* Main@Main */
        bw_bits(&bw, 1, 1); /* progressive_sequence */
        bw_bits(&bw, chromaFmt, 2);
        bw_bits(&bw, (w >> 12) & 3u, 2);
        bw_bits(&bw, (h >> 12) & 3u, 2);
        bw_bits(&bw, 0, 12);
        bw_bits(&bw, 1, 1);
        bw_bits(&bw, 0, 8);
        bw_bits(&bw, 0, 1); /* low_delay = 0 */
        bw_bits(&bw, 0, 7);
    }
    /* Picture Header */
    bw_sc(&bw, 0x00);
    bw_bits(&bw, 0, 10); /* temporal_ref */
    bw_bits(&bw, picType, 3);
    bw_bits(&bw, 0xFFFF, 16);
    bw_bits(&bw, 0, 3);

    /* Picture Coding Extension */
    bw_sc(&bw, 0xB5);
    bw_bits(&bw, 0x8, 4);
    bw_bits(&bw, 15, 4); bw_bits(&bw, 15, 4);
    bw_bits(&bw, 15, 4); bw_bits(&bw, 15, 4);
    bw_bits(&bw, 1, 2); /* intra_dc_precision */
    bw_bits(&bw, picStruct, 2);
    bw_bits(&bw, 0, 1); /* tff */
    bw_bits(&bw, 1, 1); /* frame_pred_frame_dct */
    bw_bits(&bw, 0, 1); /* concealment_mv */
    bw_bits(&bw, 1, 1); /* q_scale_type */
    bw_bits(&bw, 1, 1); /* intra_vlc_format */
    bw_bits(&bw, 0, 1); /* alternate_scan */
    bw_bits(&bw, 0, 1); /* rff */
    bw_bits(&bw, 1, 1); /* c420 */
    bw_bits(&bw, 1, 1); /* progressive_frame */
    bw_bits(&bw, 0, 1); /* composite */

    uint32_t hMbs = (h + 15u) / 16u;
    for (uint32_t r = 0; r < hMbs; r++) {
        bw_sc(&bw, (uint8_t)(r + 1u));
        bw_bits(&bw, 12, 5); /* quantiser_scale_code */
        bw_bits(&bw, 0, 1);  /* extra_bit_slice = 0 */
        bw_bits(&bw, 1, 1);  /* MBA increment = 1 (hpos = 0) */
        bw_bits(&bw, 0x55, 8);
        if (multiSliceFirstRow && r == 0u && w >= 640u) {
            /* 2nd slice on row 0 starting at hpos = 34 (escape 33 + increment 2 -> 35 -> hpos=34) */
            bw_sc(&bw, 1u);
            bw_bits(&bw, 14, 5);
            bw_bits(&bw, 1, 1); /* intra_slice_flag = 1 */
            bw_bits(&bw, 0, 8); /* intra_slice + reserved */
            bw_bits(&bw, 0, 1); /* extra_bit_slice = 0 */
            bw_bits(&bw, 0x00F, 11); /* macroblock_stuffing */
            bw_bits(&bw, 0x008, 11); /* macroblock_escape (+33) */
            bw_bits(&bw, 0x003, 3);  /* increment 2 -> total 35 -> hpos = 34 */
            bw_bits(&bw, 0xAA, 8);
        }
    }
    bw_align(&bw);
    size_t nBytes = bw.bitPos >> 3;
    memcpy(out, bw.data, nBytes);
    return nBytes;
}

static void test_mpeg2_parser_and_packer(void) {
    uint8_t buf[4096];
    XeMfxMpeg2SeqState seq;
    XeMfxMpeg2Pic pic;
    xevdec_mfx_mpeg2_seq_reset(&seq);

    /* Valid 640x480 I-frame with custom QM and multi-slice row 0 */
    size_t len = build_synthetic_mpeg2_frame(buf, 640, 480, 1, 1, 3, true, true, true, true);
    CHECK(xevdec_mfx_parse_mpeg2(&seq, buf, len, &pic));
    CHECK(pic.width == 640 && pic.height == 480);
    CHECK(pic.widthInMbs == 40 && pic.heightInMbs == 30);
    CHECK(pic.pictureCodingType == 1 && pic.pictureStructure == 3);
    CHECK(pic.numSlices == 31u);
    CHECK(pic.slices[0].vpos == 0 && pic.slices[0].hpos == 0 && pic.slices[0].mbCount == 34);
    CHECK(!pic.slices[0].mbRowLastSlice);
    CHECK(pic.slices[1].vpos == 0 && pic.slices[1].hpos == 34 && pic.slices[1].mbCount == 6);
    CHECK(pic.slices[1].mbRowLastSlice);
    CHECK(pic.slices[1].macroblockBitOffset == 32u + 5u + 1u + 8u + 1u); /* 47 bits */
    CHECK(pic.slices[30].isLastSlice && pic.slices[30].nextVpos == 30 && pic.slices[30].nextHpos == 0);

    /* Persistent sequence state: P-frame without sequence header succeeds! */
    len = build_synthetic_mpeg2_frame(buf, 640, 480, 1, 2, 3, false, false, false, false);
    CHECK(xevdec_mfx_parse_mpeg2(&seq, buf, len, &pic));
    CHECK(pic.pictureCodingType == 2 && pic.numSlices == 30u);

    /* Rejections: field picture (1 & 2), 4:2:2 (chroma=2), MPEG-1 (no SeqExt), >2048px */
    XeMfxMpeg2SeqState badSeq;
    xevdec_mfx_mpeg2_seq_reset(&badSeq);
    len = build_synthetic_mpeg2_frame(buf, 640, 480, 1, 1, 1, true, true, false, false);
    CHECK(!xevdec_mfx_parse_mpeg2(&badSeq, buf, len, &pic));
    len = build_synthetic_mpeg2_frame(buf, 640, 480, 2, 1, 3, true, true, false, false);
    CHECK(!xevdec_mfx_parse_mpeg2(&badSeq, buf, len, &pic));
    len = build_synthetic_mpeg2_frame(buf, 640, 480, 1, 1, 3, true, false, false, false);
    CHECK(!xevdec_mfx_parse_mpeg2(&badSeq, buf, len, &pic));
    len = build_synthetic_mpeg2_frame(buf, 2064, 480, 1, 1, 3, true, true, false, false);
    CHECK(!xevdec_mfx_parse_mpeg2(&badSeq, buf, len, &pic));

    /* Verify MPEG-2 command packer exact DWs & opcodes */
    len = build_synthetic_mpeg2_frame(buf, 640, 480, 1, 2, 3, true, true, false, false);
    xevdec_mfx_mpeg2_seq_reset(&seq);
    CHECK(xevdec_mfx_parse_mpeg2(&seq, buf, len, &pic));
    XeMfxSurfaceLayout surf;
    CHECK(xevdec_mfx_calc_surface_layout(640, 480, false, false, &surf));
    uint32_t dws[1024];
    XeMfxMpeg2BatchAddrs addrs = {
        .dstSurfAddr = 0x10000000ULL,
        .fwdRefAddr = 0x11000000ULL,
        .bwdRefAddr = 0x12000000ULL,
        .intraRowAddr = 0x13000000ULL,
        .deblockRowAddr = 0x14000000ULL,
        .bsdMpcRowAddr = 0x15000000ULL,
        .mprRowAddr = 0x16000000ULL,
        .bsAddr = 0x20000000ULL,
        .bsUpperBound = 0x20200000ULL,
        .mocsIo = XEVDEC_MFX_MTL_MOCS_UC,
        .mocsScratch = XEVDEC_MFX_MTL_MOCS_WB,
        .tileMode = XEVDEC_MFX_TILEMODE_TILE4,
    };
    size_t n = xevdec_mfx_pack_mpeg2_batch(&pic, &surf, &addrs, dws, 1024);
    /* preamble(14) + surf(6) + buf(68) + ind(26) + bsp(10) + pic(13) + 2*qm(36) + 30*bsd(150) + epilogue(7) = 330 (even!) */
    CHECK(n == 330u);
    CHECK((dws[9] & 0xFu) == XEVDEC_MFX_SS_MPEG2);
    CHECK(((dws[17] >> 27) & 1u) == 1u); /* InterleaveChroma == 1 */
    CHECK(((dws[17] >> 28) & 0xFu) == 4u); /* PLANAR_420_8 */
    CHECK(dws[114] == XEVDEC_MFX_CMD_BSP_BUF_BASE_ADDR);
    CHECK(dws[124] == XEVDEC_MFX_CMD_MPEG2_PIC_STATE);
    CHECK(((dws[126] >> 9) & 3u) == 2u); /* P-picture */
    CHECK((dws[127] & 0xFFu) == 39u && ((dws[127] >> 16) & 0xFFu) == 29u);
    CHECK(dws[137] == XEVDEC_MFX_CMD_QM_STATE);
    CHECK(dws[155] == XEVDEC_MFX_CMD_QM_STATE);
    CHECK(dws[173] == XEVDEC_MFX_CMD_MPEG2_BSD_OBJECT);
    CHECK(dws[329] == XEVDEC_MFX_CMD_MI_BATCH_END);
    CHECK(xevdec_mfx_pack_mpeg2_batch(&pic, &surf, &addrs, dws, 200) == 0u);
}

/* ---- Unit Test 3: Tile4 Detiler & 4:4:4 -> NV12 Converter ---- */
static void test_tile4_detiler(void) {
    const uint32_t cases[][2] = { {16, 16}, {128, 32}, {129, 33}, {301, 117}, {640, 480} };
    for (size_t c = 0; c < sizeof(cases) / sizeof(cases[0]); c++) {
        uint32_t w = cases[c][0], h = cases[c][1];
        uint32_t pitch = xevdec_mfx_align_up_u32(w, 128u);
        uint32_t rows = xevdec_mfx_align_up_u32(h, 32u);
        size_t sz = (size_t)pitch * (size_t)rows;
        uint8_t *tiled = (uint8_t *)calloc(1, sz);
        uint8_t *tiledU = (uint8_t *)calloc(1, sz);
        uint8_t *tiledV = (uint8_t *)calloc(1, sz);
        CHECK(tiled && tiledU && tiledV);

        for (uint32_t y = 0; y < h; y++) {
            for (uint32_t x = 0; x < w; x++) {
                size_t off = xevdec_mfx_tile4_offset(x, y, pitch);
                tiled[off] = (uint8_t)((x * 3u + y * 7u + 11u) & 0xFFu);
                tiledU[off] = (uint8_t)((x + 2u * y) & 0xFFu);
                tiledV[off] = (uint8_t)((255u - ((x * 5u + y) & 0xFFu)) & 0xFFu);
            }
        }

        /* Odd destination stride with canary bytes */
        size_t dstStride = (size_t)w + 13u;
        uint8_t *dst = (uint8_t *)malloc(dstStride * h);
        CHECK(dst);
        memset(dst, 0xCC, dstStride * h);
        xevdec_mfx_detile4_plane(dst, dstStride, tiled, pitch, w, h);

        for (uint32_t y = 0; y < h; y++) {
            for (uint32_t x = 0; x < w; x++) {
                uint8_t exp = (uint8_t)((x * 3u + y * 7u + 11u) & 0xFFu);
                CHECK(dst[y * dstStride + x] == exp);
            }
            for (size_t x = w; x < dstStride; x++) {
                CHECK(dst[y * dstStride + x] == 0xCCu); /* Stride padding untouched */
            }
        }

        /* Verify 4:4:4 -> NV12 UV average */
        uint32_t uvW = (w + 1u) >> 1, uvH = (h + 1u) >> 1;
        size_t uvStride = (size_t)uvW * 2u + 7u;
        uint8_t *dstUV = (uint8_t *)malloc(uvStride * uvH);
        CHECK(dstUV);
        memset(dstUV, 0xDD, uvStride * uvH);
        xevdec_mfx_detile4_444_to_nv12_uv(dstUV, uvStride, tiledU, tiledV, pitch, w, h);

        for (uint32_t uy = 0; uy < uvH; uy++) {
            uint32_t y0 = uy * 2u;
            uint32_t y1 = (y0 + 1u < h) ? (y0 + 1u) : y0;
            for (uint32_t ux = 0; ux < uvW; ux++) {
                uint32_t x0 = ux * 2u;
                uint32_t x1 = (x0 + 1u < w) ? (x0 + 1u) : x0;
                uint32_t uSum = tiledU[xevdec_mfx_tile4_offset(x0, y0, pitch)] +
                                tiledU[xevdec_mfx_tile4_offset(x1, y0, pitch)] +
                                tiledU[xevdec_mfx_tile4_offset(x0, y1, pitch)] +
                                tiledU[xevdec_mfx_tile4_offset(x1, y1, pitch)] + 2u;
                uint32_t vSum = tiledV[xevdec_mfx_tile4_offset(x0, y0, pitch)] +
                                tiledV[xevdec_mfx_tile4_offset(x1, y0, pitch)] +
                                tiledV[xevdec_mfx_tile4_offset(x0, y1, pitch)] +
                                tiledV[xevdec_mfx_tile4_offset(x1, y1, pitch)] + 2u;
                CHECK(dstUV[uy * uvStride + ux * 2u] == (uint8_t)(uSum >> 2));
                CHECK(dstUV[uy * uvStride + ux * 2u + 1u] == (uint8_t)(vSum >> 2));
            }
            for (size_t b = (size_t)uvW * 2u; b < uvStride; b++)
                CHECK(dstUV[uy * uvStride + b] == 0xDDu);
        }

        free(dstUV); free(dst); free(tiledV); free(tiledU); free(tiled);
    }
}

/* ---- Unit Test 4: Bounds & Fuzz Hardening (20,000 mutations under ASan+UBSan) ---- */
static void test_parsers_fuzz(void) {
    ByteBuf seedJpeg;
    const uint8_t hv420[3] = { 0x22, 0x11, 0x11 };
    build_synthetic_jpeg(&seedJpeg, 320, 240, 3, hv420, 0xC0, 8, true, 16, false, false);

    uint8_t seedMpeg2[4096];
    size_t seedMpeg2Len = build_synthetic_mpeg2_frame(seedMpeg2, 320, 240, 1, 1, 3, true, true, true, false);

    XeMfxJpegFrame jf;
    XeMfxMpeg2SeqState seq;
    XeMfxMpeg2Pic pic;

    /* Exhaustive prefix truncations */
    for (size_t t = 0; t < seedJpeg.len; t++) {
        (void)xevdec_mfx_parse_jpeg(seedJpeg.data, t, &jf);
    }
    for (size_t t = 0; t < seedMpeg2Len; t++) {
        xevdec_mfx_mpeg2_seq_reset(&seq);
        (void)xevdec_mfx_parse_mpeg2(&seq, seedMpeg2, t, &pic);
    }

    /* 10,000 JPEG + 10,000 MPEG-2 mutations & random buffers */
    uint8_t mut[4096];
    for (int iter = 0; iter < 10000; iter++) {
        size_t len;
        if ((iter & 3) == 0) {
            len = next_u32() % 512u;
            for (size_t i = 0; i < len; i++) mut[i] = (uint8_t)next_u32();
        } else {
            len = seedJpeg.len;
            memcpy(mut, seedJpeg.data, len);
            int flips = 1 + (int)(next_u32() % 6u);
            for (int f = 0; f < flips; f++) {
                size_t idx = next_u32() % len;
                mut[idx] ^= (uint8_t)(1u << (next_u32() & 7u));
            }
            if ((iter & 7) == 1) len = next_u32() % (len + 1u);
        }
        if (xevdec_mfx_parse_jpeg(mut, len, &jf)) {
            CHECK(jf.width >= 1u && jf.width <= XEVDEC_MFX_JPEG_MAX_DIM);
            CHECK(jf.height >= 1u && jf.height <= XEVDEC_MFX_JPEG_MAX_DIM);
            CHECK(jf.scanDataOffset + jf.scanDataLen <= len);
        }

        if ((iter & 3) == 0) {
            len = next_u32() % 512u;
            for (size_t i = 0; i < len; i++) mut[i] = (uint8_t)next_u32();
        } else {
            len = seedMpeg2Len;
            memcpy(mut, seedMpeg2, len);
            int flips = 1 + (int)(next_u32() % 6u);
            for (int f = 0; f < flips; f++) {
                size_t idx = next_u32() % len;
                mut[idx] ^= (uint8_t)(1u << (next_u32() & 7u));
            }
            if ((iter & 7) == 1) len = next_u32() % (len + 1u);
        }
        xevdec_mfx_mpeg2_seq_reset(&seq);
        if (xevdec_mfx_parse_mpeg2(&seq, mut, len, &pic)) {
            CHECK(pic.width >= 16u && pic.width <= XEVDEC_MFX_MPEG2_MAX_DIM);
            CHECK(pic.height >= 16u && pic.height <= XEVDEC_MFX_MPEG2_MAX_DIM);
            CHECK(pic.numSlices >= 1u && pic.numSlices <= XEVDEC_MFX_MPEG2_MAX_SLICES);
            for (uint32_t s = 0; s < pic.numSlices; s++) {
                CHECK((size_t)pic.slices[s].startOffset + (size_t)pic.slices[s].sliceSize <= len);
                CHECK((pic.slices[s].macroblockBitOffset >> 3) < pic.slices[s].sliceSize);
            }
        }
    }
}

/* ============================================================================
 * LIVE HARDWARE vcs0 TESTS (JPEG/MJPEG + MPEG-2 vs libavcodec SW reference)
 * ============================================================================ */
#ifdef XEVDEC_MFX_TEST_LIVE

static double now_ms(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * (double)tb.numer / ((double)tb.denom * 1e6);
}

static uint8_t *read_entire_file(const char *path, size_t *outLen) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (sz <= 0) { fclose(f); return NULL; }
    uint8_t *buf = (uint8_t *)malloc((size_t)sz);
    if (!buf) { fclose(f); return NULL; }
    if (fread(buf, 1, (size_t)sz, f) != (size_t)sz) { free(buf); fclose(f); return NULL; }
    fclose(f);
    *outLen = (size_t)sz;
    return buf;
}

static double calc_psnr(const uint8_t *a, size_t strideA, const uint8_t *b, size_t strideB,
                        int w, int h) {
    double mse = 0.0;
    for (int y = 0; y < h; y++) {
        const uint8_t *ra = a + (size_t)y * strideA;
        const uint8_t *rb = b + (size_t)y * strideB;
        for (int x = 0; x < w; x++) {
            double d = (double)ra[x] - (double)rb[x];
            mse += d * d;
        }
    }
    mse /= (double)((int64_t)w * (int64_t)h);
    if (mse <= 1e-12) return 99.99;
    return 10.0 * log10((255.0 * 255.0) / mse);
}

/* Convert any libavcodec YUV420P/422P/444P/GRAY8/YUVJ* AVFrame to NV12 reference */
static void avframe_to_nv12_ref(const AVFrame *f, uint8_t *dstY, size_t strideY,
                                uint8_t *dstUV, size_t strideUV) {
    const int w = f->width, h = f->height;
    const int uvW = (w + 1) / 2, uvH = (h + 1) / 2;
    for (int y = 0; y < h; y++)
        memcpy(dstY + (size_t)y * strideY, f->data[0] + (size_t)y * (size_t)f->linesize[0], (size_t)w);

    if (f->format == AV_PIX_FMT_GRAY8) {
        for (int y = 0; y < uvH; y++)
            memset(dstUV + (size_t)y * strideUV, 0x80, (size_t)uvW * 2u);
    } else if (f->format == AV_PIX_FMT_YUV420P || f->format == AV_PIX_FMT_YUVJ420P) {
        for (int y = 0; y < uvH; y++) {
            const uint8_t *su = f->data[1] + (size_t)y * (size_t)f->linesize[1];
            const uint8_t *sv = f->data[2] + (size_t)y * (size_t)f->linesize[2];
            uint8_t *d = dstUV + (size_t)y * strideUV;
            for (int x = 0; x < uvW; x++) { d[2 * x] = su[x]; d[2 * x + 1] = sv[x]; }
        }
    } else if (f->format == AV_PIX_FMT_YUV422P || f->format == AV_PIX_FMT_YUVJ422P) {
        for (int y = 0; y < uvH; y++) {
            int y0 = y * 2, y1 = (y0 + 1 < h) ? (y0 + 1) : y0;
            const uint8_t *su0 = f->data[1] + (size_t)y0 * (size_t)f->linesize[1];
            const uint8_t *su1 = f->data[1] + (size_t)y1 * (size_t)f->linesize[1];
            const uint8_t *sv0 = f->data[2] + (size_t)y0 * (size_t)f->linesize[2];
            const uint8_t *sv1 = f->data[2] + (size_t)y1 * (size_t)f->linesize[2];
            uint8_t *d = dstUV + (size_t)y * strideUV;
            for (int x = 0; x < uvW; x++) {
                d[2 * x]     = (uint8_t)(((int)su0[x] + (int)su1[x] + 1) >> 1);
                d[2 * x + 1] = (uint8_t)(((int)sv0[x] + (int)sv1[x] + 1) >> 1);
            }
        }
    } else if (f->format == AV_PIX_FMT_YUV444P || f->format == AV_PIX_FMT_YUVJ444P) {
        for (int y = 0; y < uvH; y++) {
            int y0 = y * 2, y1 = (y0 + 1 < h) ? (y0 + 1) : y0;
            const uint8_t *su0 = f->data[1] + (size_t)y0 * (size_t)f->linesize[1];
            const uint8_t *su1 = f->data[1] + (size_t)y1 * (size_t)f->linesize[1];
            const uint8_t *sv0 = f->data[2] + (size_t)y0 * (size_t)f->linesize[2];
            const uint8_t *sv1 = f->data[2] + (size_t)y1 * (size_t)f->linesize[2];
            uint8_t *d = dstUV + (size_t)y * strideUV;
            for (int x = 0; x < uvW; x++) {
                int x0 = x * 2, x1 = (x0 + 1 < w) ? (x0 + 1) : x0;
                d[2 * x]     = (uint8_t)(((int)su0[x0] + su0[x1] + su1[x0] + su1[x1] + 2) >> 2);
                d[2 * x + 1] = (uint8_t)(((int)sv0[x0] + sv0[x1] + sv1[x0] + sv1[x1] + 2) >> 2);
            }
        }
    } else {
        fprintf(stderr, "Unsupported ref AVPixelFormat %d\n", f->format);
        exit(1);
    }
}

/* Strip DHT markers from a valid JPEG to create an MJPEG-without-DHT test frame */
static uint8_t *strip_dht_markers(const uint8_t *src, size_t len, size_t *outLen) {
    uint8_t *dst = (uint8_t *)malloc(len);
    CHECK(dst != NULL);
    size_t pos = 0, wp = 0;
    if (len >= 2 && src[0] == 0xFF && src[1] == 0xD8) {
        dst[wp++] = src[pos++];
        dst[wp++] = src[pos++];
    }
    while (pos + 1 < len) {
        if (src[pos] != 0xFF) {
            memcpy(dst + wp, src + pos, len - pos);
            wp += (len - pos);
            break;
        }
        size_t mStart = pos;
        while (pos < len && src[pos] == 0xFF) pos++;
        if (pos >= len) break;
        uint8_t m = src[pos++];
        if (m == 0xDA || m == 0xD9) {
            memcpy(dst + wp, src + mStart, len - mStart);
            wp += (len - mStart);
            break;
        }
        if (len - pos < 2) break;
        uint16_t segLen = xevdec_mfx_be16(src + pos);
        if (m == 0xC4) {
            pos += segLen; /* Drop DHT! */
        } else {
            size_t total = (pos - mStart) + segLen;
            memcpy(dst + wp, src + mStart, total);
            wp += total;
            pos += segLen;
        }
    }
    *outLen = wp;
    return dst;
}

static void run_live_jpeg_case(XeMfxHwContext *hw, const char *label,
                               const uint8_t *jpegData, size_t jpegLen, int benchIters) {
    /* 1. Decode SW reference with libavcodec MJPEG */
    const AVCodec *codec = avcodec_find_decoder(AV_CODEC_ID_MJPEG);
    CHECK(codec != NULL);
    AVCodecContext *avctx = avcodec_alloc_context3(codec);
    CHECK(avctx != NULL && avcodec_open2(avctx, codec, NULL) == 0);
    AVPacket *pkt = av_packet_alloc();
    AVFrame *fr = av_frame_alloc();
    CHECK(pkt && fr);
    pkt->data = (uint8_t *)jpegData;
    pkt->size = (int)jpegLen;
    CHECK(avcodec_send_packet(avctx, pkt) == 0);
    CHECK(avcodec_receive_frame(avctx, fr) == 0);

    const int w = fr->width, h = fr->height;
    const int uvW = (w + 1) / 2, uvH = (h + 1) / 2;
    const size_t strideY = (size_t)((w + 63) & ~63);
    const size_t strideUV = (size_t)(((uvW * 2) + 63) & ~63);

    uint8_t *refY  = (uint8_t *)calloc(1, strideY * (size_t)h);
    uint8_t *refUV = (uint8_t *)calloc(1, strideUV * (size_t)uvH);
    uint8_t *hwY   = (uint8_t *)calloc(1, strideY * (size_t)h);
    uint8_t *hwUV  = (uint8_t *)calloc(1, strideUV * (size_t)uvH);
    CHECK(refY && refUV && hwY && hwUV);

    avframe_to_nv12_ref(fr, refY, strideY, refUV, strideUV);

    /* 2. Warmup + correctness check on vcs0 */
    int outW = 0, outH = 0;
    bool fullRange = false;
    bool ok = xevdec_mfx_decode_jpeg(hw, jpegData, jpegLen, hwY, strideY, hwUV, strideUV,
                                     &outW, &outH, &fullRange);
    CHECK(ok);
    CHECK(outW == w && outH == h && fullRange);

    double psnrY = calc_psnr(hwY, strideY, refY, strideY, w, h);
    double psnrUV = calc_psnr(hwUV, strideUV, refUV, strideUV, uvW * 2, uvH);

    /* 3. Steady-state benchmark */
    double t0 = now_ms();
    for (int i = 0; i < benchIters; i++) {
        CHECK(xevdec_mfx_decode_jpeg(hw, jpegData, jpegLen, hwY, strideY, hwUV, strideUV,
                                     &outW, &outH, &fullRange));
    }
    double msPerFrame = (now_ms() - t0) / (double)benchIters;

    printf("  [JPEG vcs0] %-22s %4dx%-4d  Y-PSNR=%6.2f dB  UV-PSNR=%6.2f dB  %6.3f ms/f (%6.1f fps)\n",
           label, w, h, psnrY, psnrUV, msPerFrame, 1000.0 / msPerFrame);
    CHECK(psnrY >= 45.0 && psnrUV >= 45.0);

    free(hwUV); free(hwY); free(refUV); free(refY);
    av_frame_free(&fr);
    av_packet_free(&pkt);
    avcodec_free_context(&avctx);
}

static void run_live_mpeg2_case(XeMfxHwContext *hw, const char *label, const char *esPath) {
    size_t esLen = 0;
    uint8_t *esData = read_entire_file(esPath, &esLen);
    CHECK(esData != NULL && esLen > 32u);

    const AVCodec *codec = avcodec_find_decoder(AV_CODEC_ID_MPEG2VIDEO);
    CHECK(codec != NULL);
    AVCodecContext *avctx = avcodec_alloc_context3(codec);
    CHECK(avctx != NULL && avcodec_open2(avctx, codec, NULL) == 0);

    /* Split MPEG-2 elementary stream into per-picture access units by start code:
     * a new AU starts at 0xB3 (seq), 0xB8 (GOP), or 0x00 (pic) once current AU has seen a 0x00 pic hdr. */
    typedef struct { uint8_t *data; size_t len; } AuPkt;
    AuPkt pkts[512];
    int nPkts = 0;

    size_t auStart = xevdec_mfx_mpeg2_find_start_code(esData, esLen, 0u);
    bool auHasPic = false;
    size_t pos = auStart;
    while (pos + 4u <= esLen && nPkts < 512) {
        uint8_t code = esData[pos + 3u];
        if (auHasPic && (code == 0xB3u || code == 0xB8u || code == 0x00u || code == 0xB7u)) {
            size_t auLen = pos - auStart;
            if (auLen > 8u) {
                pkts[nPkts].data = (uint8_t *)malloc(auLen);
                CHECK(pkts[nPkts].data != NULL);
                memcpy(pkts[nPkts].data, esData + auStart, auLen);
                pkts[nPkts].len = auLen;
                nPkts++;
            }
            if (code == 0xB7u) { /* Sequence End */
                auStart = xevdec_mfx_mpeg2_find_start_code(esData, esLen, pos + 4u);
                auHasPic = false;
                pos = auStart;
                continue;
            }
            auStart = pos;
            auHasPic = (code == 0x00u);
        } else if (code == 0x00u) {
            auHasPic = true;
        }
        pos = xevdec_mfx_mpeg2_find_start_code(esData, esLen, pos + 3u);
    }
    if (auHasPic && auStart < esLen && nPkts < 512) {
        size_t auLen = esLen - auStart;
        pkts[nPkts].data = (uint8_t *)malloc(auLen);
        CHECK(pkts[nPkts].data != NULL);
        memcpy(pkts[nPkts].data, esData + auStart, auLen);
        pkts[nPkts].len = auLen;
        nPkts++;
    }
    CHECK(nPkts >= 3);

    /* Decode SW reference frames in display order */
    AVFrame *swFrames[512];
    int nSw = 0;
    AVPacket *avp = av_packet_alloc();
    CHECK(avp != NULL);
    for (int i = 0; i < nPkts; i++) {
        avp->data = pkts[i].data;
        avp->size = (int)pkts[i].len;
        CHECK(avcodec_send_packet(avctx, avp) == 0);
        while (1) {
            AVFrame *f = av_frame_alloc();
            int r = avcodec_receive_frame(avctx, f);
            if (r == 0) {
                swFrames[nSw++] = f;
            } else {
                av_frame_free(&f);
                break;
            }
        }
    }
    avcodec_send_packet(avctx, NULL);
    while (1) {
        AVFrame *f = av_frame_alloc();
        if (avcodec_receive_frame(avctx, f) == 0) swFrames[nSw++] = f;
        else { av_frame_free(&f); break; }
    }
    CHECK(nSw == nPkts);

    const int w = swFrames[0]->width, h = swFrames[0]->height;
    const int uvW = (w + 1) / 2, uvH = (h + 1) / 2;
    const size_t strideY = (size_t)((w + 63) & ~63);
    const size_t strideUV = (size_t)(((uvW * 2) + 63) & ~63);

    uint8_t *refY  = (uint8_t *)calloc(1, strideY * (size_t)h);
    uint8_t *refUV = (uint8_t *)calloc(1, strideUV * (size_t)uvH);
    uint8_t *hwY   = (uint8_t *)calloc(1, strideY * (size_t)h);
    uint8_t *hwUV  = (uint8_t *)calloc(1, strideUV * (size_t)uvH);
    CHECK(refY && refUV && hwY && hwUV);

    /* Decode on vcs0 hardware and compare every frame in display order */
    xevdec_mfx_reset_dpb(hw);
    xevdec_mfx_mpeg2_seq_reset(&hw->mpeg2Seq);

    int hwEmitted = 0;
    double minPsnrY = 999.0, minPsnrUV = 999.0;
    double sumPsnrY = 0.0, sumPsnrUV = 0.0;

    double t0 = now_ms();
    for (int i = 0; i < nPkts; i++) {
        int outW = 0, outH = 0;
        bool emit = false;
        void *outOp = NULL;
        int64_t outPts = -1;
        void *inOp = (void *)(uintptr_t)(0x1000u + (uintptr_t)i);
        bool ok = xevdec_mfx_decode_mpeg2_ex(hw, pkts[i].data, pkts[i].len, inOp, (int64_t)i,
                                             hwY, strideY, hwUV, strideUV,
                                             &outW, &outH, &emit, &outOp, &outPts);
        CHECK(ok);
        if (emit) {
            CHECK(hwEmitted < nSw && outW == w && outH == h);
            CHECK(outOp == (void *)(uintptr_t)(0x1000u + (uintptr_t)outPts));
            avframe_to_nv12_ref(swFrames[hwEmitted], refY, strideY, refUV, strideUV);
            double py = calc_psnr(hwY, strideY, refY, strideY, w, h);
            double puv = calc_psnr(hwUV, strideUV, refUV, strideUV, uvW * 2, uvH);
            if (py < minPsnrY) minPsnrY = py;
            if (puv < minPsnrUV) minPsnrUV = puv;
            sumPsnrY += py;
            sumPsnrUV += puv;
            hwEmitted++;
        }
    }
    /* Flush final held reference frame */
    {
        int outW = 0, outH = 0;
        void *outOp = NULL;
        int64_t outPts = -1;
        if (xevdec_mfx_flush_mpeg2(hw, hwY, strideY, hwUV, strideUV, &outW, &outH, &outOp, &outPts)) {
            CHECK(hwEmitted < nSw && outW == w && outH == h);
            CHECK(outOp == (void *)(uintptr_t)(0x1000u + (uintptr_t)outPts));
            avframe_to_nv12_ref(swFrames[hwEmitted], refY, strideY, refUV, strideUV);
            double py = calc_psnr(hwY, strideY, refY, strideY, w, h);
            double puv = calc_psnr(hwUV, strideUV, refUV, strideUV, uvW * 2, uvH);
            if (py < minPsnrY) minPsnrY = py;
            if (puv < minPsnrUV) minPsnrUV = puv;
            sumPsnrY += py;
            sumPsnrUV += puv;
            hwEmitted++;
        }
    }
    double totalMs = now_ms() - t0;
    CHECK(hwEmitted == nSw);

    double msPerFrame = totalMs / (double)hwEmitted;
    printf("  [MPEG2 vcs0] %-21s %4dx%-4d (%d f I+P+B) min/avg Y=%.2f/%.2f dB UV=%.2f/%.2f dB  %.3f ms/f (%.1f fps)\n",
           label, w, h, hwEmitted,
           minPsnrY, sumPsnrY / hwEmitted, minPsnrUV, sumPsnrUV / hwEmitted,
           msPerFrame, 1000.0 / msPerFrame);
    CHECK(minPsnrY >= 45.0 && minPsnrUV >= 45.0);

    free(hwUV); free(hwY); free(refUV); free(refY);
    for (int i = 0; i < nSw; i++) av_frame_free(&swFrames[i]);
    for (int i = 0; i < nPkts; i++) free(pkts[i].data);
    av_packet_free(&avp);
    avcodec_free_context(&avctx);
    free(esData);
}

/* Encode a rich synthetic test pattern into a real JPEG using libavcodec MJPEG encoder */
static uint8_t *encode_test_jpeg(int w, int h, enum AVPixelFormat fmt, bool stdHuff, bool useDri, size_t *outLen) {
    const AVCodec *enc = avcodec_find_encoder(AV_CODEC_ID_MJPEG);
    CHECK(enc != NULL);
    AVCodecContext *c = avcodec_alloc_context3(enc);
    CHECK(c != NULL);
    c->width = w;
    c->height = h;
    c->pix_fmt = fmt;
    c->time_base = (AVRational){1, 25};
    c->strict_std_compliance = FF_COMPLIANCE_UNOFFICIAL;
    c->flags |= AV_CODEC_FLAG_QSCALE;
    c->global_quality = FF_QP2LAMBDA * 2;
    if (useDri) {
        c->thread_count = 4;
        c->thread_type = FF_THREAD_SLICE;
    }
    AVDictionary *opts = NULL;
    if (stdHuff)
        av_dict_set(&opts, "huffman", "default", 0);
    CHECK(avcodec_open2(c, enc, &opts) == 0);
    av_dict_free(&opts);

    AVFrame *f = av_frame_alloc();
    CHECK(f != NULL);
    f->format = fmt;
    f->width = w;
    f->height = h;
    CHECK(av_frame_get_buffer(f, 32) == 0);

    /* Rich high-frequency + gradient test pattern */
    for (int y = 0; y < h; y++) {
        uint8_t *row = f->data[0] + (size_t)y * (size_t)f->linesize[0];
        for (int x = 0; x < w; x++) {
            int v = (x * 200) / (w > 1 ? w - 1 : 1) + (y * 100) / (h > 1 ? h - 1 : 1);
            if (((x >> 4) ^ (y >> 4)) & 1) v += 36;
            row[x] = (uint8_t)((v > 255) ? 255 : (v < 0 ? 0 : v));
        }
    }
    if (fmt != AV_PIX_FMT_GRAY8) {
        int cw = (fmt == AV_PIX_FMT_YUVJ444P) ? w : ((w + 1) / 2);
        int ch = (fmt == AV_PIX_FMT_YUVJ420P) ? ((h + 1) / 2) : h;
        for (int y = 0; y < ch; y++) {
            uint8_t *ru = f->data[1] + (size_t)y * (size_t)f->linesize[1];
            uint8_t *rv = f->data[2] + (size_t)y * (size_t)f->linesize[2];
            for (int x = 0; x < cw; x++) {
                ru[x] = (uint8_t)(24 + (x * 208) / (cw > 1 ? cw - 1 : 1));
                rv[x] = (uint8_t)(232 - (y * 208) / (ch > 1 ? ch - 1 : 1));
            }
        }
    }
    f->pts = 0;

    AVPacket *pkt = av_packet_alloc();
    CHECK(pkt != NULL);
    CHECK(avcodec_send_frame(c, f) == 0);
    CHECK(avcodec_receive_packet(c, pkt) == 0);
    uint8_t *out = (uint8_t *)malloc((size_t)pkt->size);
    CHECK(out != NULL);
    memcpy(out, pkt->data, (size_t)pkt->size);
    *outLen = (size_t)pkt->size;

    av_packet_free(&pkt);
    av_frame_free(&f);
    avcodec_free_context(&c);
    return out;
}

static void run_live_suite(int argc, char **argv) {
    av_log_set_level(AV_LOG_QUIET);
    XeMfxHwContext hw;
    CHECK(xevdec_mfx_init(&hw));
    printf("Live Intel vcs0 MFX initialized: chipset=0x%04x ctxId=%u execFlags=0x%llx\n",
           hw.chipsetId, hw.ctxId, (unsigned long long)hw.execFlags);

    size_t len = 0;
    uint8_t *buf = NULL;

    /* 1. JPEG 4:2:0 1080p (custom optimal Huffman tables) */
    buf = encode_test_jpeg(1920, 1080, AV_PIX_FMT_YUVJ420P, false, false, &len);
    run_live_jpeg_case(&hw, "4:2:0 1080p", buf, len, 30);
    free(buf);

    /* 2. MJPEG-without-DHT 1080p (encoded with Annex K, then DHT markers stripped!) */
    buf = encode_test_jpeg(1920, 1080, AV_PIX_FMT_YUVJ420P, true, false, &len);
    size_t mjpegLen = 0;
    uint8_t *mjpegBuf = strip_dht_markers(buf, len, &mjpegLen);
    CHECK(mjpegBuf != NULL && mjpegLen < len);
    run_live_jpeg_case(&hw, "MJPEG no-DHT 1080p", mjpegBuf, mjpegLen, 30);
    free(mjpegBuf);
    free(buf);

    /* 2b. JPEG 4:2:0 1080p with DRI restart markers */
    buf = encode_test_jpeg(1920, 1080, AV_PIX_FMT_YUVJ420P, false, true, &len);
    {
        XeMfxJpegFrame jf;
        CHECK(xevdec_mfx_parse_jpeg(buf, len, &jf) && jf.restartInterval > 0u);
    }
    run_live_jpeg_case(&hw, "4:2:0 DRI 1080p", buf, len, 30);
    free(buf);

    /* 3. JPEG 4:2:0 4K */
    buf = encode_test_jpeg(3840, 2160, AV_PIX_FMT_YUVJ420P, false, false, &len);
    run_live_jpeg_case(&hw, "4:2:0 4K", buf, len, 15);
    free(buf);

    /* 4. JPEG 4:2:2 H 1080p */
    buf = encode_test_jpeg(1920, 1080, AV_PIX_FMT_YUVJ422P, false, false, &len);
    run_live_jpeg_case(&hw, "4:2:2 H 1080p", buf, len, 30);
    free(buf);

    /* 5. JPEG 4:4:4 1080p: FFmpeg mjpegenc emits 1x2 MCUs for 4:4:4 (unsupported by HW -> must return false cleanly!).
     *    Standard 1x1 4:4:4 JPEG (from ImageIO/libjpeg) is tested below if provided via JPEG_4:4:4:<path>. */
    buf = encode_test_jpeg(1920, 1080, AV_PIX_FMT_YUVJ444P, false, false, &len);
    {
        uint8_t dY[1920 * 2], dUV[1920];
        int ow = 0, oh = 0; bool fr = false;
        CHECK(!xevdec_mfx_decode_jpeg(&hw, buf, len, dY, 1920, dUV, 1920, &ow, &oh, &fr));
        printf("  [JPEG fallback] FFmpeg 1x2-MCU 4:4:4 cleanly rejected (returns false)\n");
    }
    free(buf);

    /* 6. JPEG odd dimensions 643x481 4:2:0 */
    buf = encode_test_jpeg(643, 481, AV_PIX_FMT_YUVJ420P, false, false, &len);
    run_live_jpeg_case(&hw, "4:2:0 643x481 odd", buf, len, 20);
    free(buf);

    /* 8. Verify graceful false return on progressive JPEG */
    {
        ByteBuf prog;
        const uint8_t hv420[3] = { 0x22, 0x11, 0x11 };
        build_synthetic_jpeg(&prog, 64, 64, 3, hv420, 0xC2, 8, true, 0, false, false);
        uint8_t dummyY[64 * 64], dummyUV[64 * 32];
        int ow = 0, oh = 0; bool fr = false;
        CHECK(!xevdec_mfx_decode_jpeg(&hw, prog.data, prog.len, dummyY, 64, dummyUV, 64, &ow, &oh, &fr));
        printf("  [JPEG fallback] progressive SOF2 cleanly rejected (returns false)\n");
    }

    /* 9. Extra JPEG/MPEG-2 files passed on command line (arg = label:path) */
    for (int i = 1; i < argc; i++) {
        const char *sep = strrchr(argv[i], ':');
        if (sep) {
            char label[64];
            size_t n = (size_t)(sep - argv[i]);
            if (n >= sizeof(label)) n = sizeof(label) - 1;
            memcpy(label, argv[i], n);
            label[n] = '\0';
            if (strncmp(label, "JPEG_", 5) == 0) {
                size_t jlen = 0;
                uint8_t *jdata = read_entire_file(sep + 1, &jlen);
                CHECK(jdata != NULL && jlen > 32);
                run_live_jpeg_case(&hw, label + 5, jdata, jlen, 30);
                free(jdata);
            } else if (strncmp(label, "REJECT_", 7) == 0) {
                /* Verify unsupported MPEG-2 (e.g. 4:2:2 / field picture) returns false cleanly */
                size_t rlen = 0;
                uint8_t *rdata = read_entire_file(sep + 1, &rlen);
                CHECK(rdata != NULL && rlen > 32);
                uint8_t dY[64 * 64], dUV[64 * 32];
                int ow = 0, oh = 0; bool em = false;
                xevdec_mfx_reset_dpb(&hw);
                xevdec_mfx_mpeg2_seq_reset(&hw.mpeg2Seq);
                CHECK(!xevdec_mfx_decode_mpeg2(&hw, rdata, rlen, dY, 64, dUV, 64, &ow, &oh, &em));
                printf("  [MPEG2 fallback] %-20s cleanly rejected (returns false)\n", label + 7);
                free(rdata);
            } else {
                run_live_mpeg2_case(&hw, label, sep + 1);
            }
        }
    }

    XeMfxHwStats st;
    xevdec_mfx_get_stats(&hw, &st);
    printf("Live MFX stats: jpegFrames=%llu jpegFallbacks=%llu mpeg2Frames=%llu mpeg2Fallbacks=%llu gpuSubmits=%llu gpuErrors=%llu\n",
           (unsigned long long)st.jpegFrames, (unsigned long long)st.jpegFallbacks,
           (unsigned long long)st.mpeg2Frames, (unsigned long long)st.mpeg2Fallbacks,
           (unsigned long long)st.gpuSubmits, (unsigned long long)st.gpuErrors);
    CHECK(st.gpuErrors == 0u);
    CHECK(st.jpegFrames >= 100u);

    xevdec_mfx_destroy(&hw);
}
#endif /* XEVDEC_MFX_TEST_LIVE */

int main(int argc, char **argv) {
    test_jpeg_parser_and_packer();
    test_mpeg2_parser_and_packer();
    test_tile4_detiler();
    test_parsers_fuzz();
    printf("PASS unit+fuzz suite: %d assertions passed, 0 errors.\n", g_checks);

#ifdef XEVDEC_MFX_TEST_LIVE
    run_live_suite(argc, argv);
    printf("PASS live vcs0 MFX suite: %d total assertions passed, 0 GPU errors.\n", g_checks);
#else
    (void)argc; (void)argv;
#endif
    return 0;
}

/*
 * xevdec_mfx_hw.h — Direct Intel VDBox MFX (vcs0) hardware decoder for JPEG/MJPEG & MPEG-2
 * Target: Intel Core Ultra 5 125H (Meteor Lake Xe-LPM+, 0x8086:0x7d55, GFX125 vcs0, macOS Tahoe x86_64).
 *
 * Pure bitstream parsers (JPEG SOF0/DQT/DHT/DRI/SOS + Annex K fallback; MPEG-2 sequence/extension/
 * quant/picture/slice), Xe-LPM+ Gen12.5 MFX command-buffer packers, and Tile4 detilers are always
 * exposed without runtime/DRM/CoreVideo headers so standalone ASan+UBSan unit & fuzz tests cover
 * every branch and malformed-input boundary.
 *
 * Define XEVDEC_MFX_ENABLE_RUNTIME before including to enable the live XeMfxHwContext runtime
 * (loads /Library/GPUBundles/nvmtl/libdrm.2.dylib via dlopen so libxevdec.dylib otool -L never changes).
 */
#ifndef XEVDEC_MFX_HW_H
#define XEVDEC_MFX_HW_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#if defined(__x86_64__)
#include <immintrin.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* ---- Architectural Constants (Intel Meteor Lake Xe-LPM+ / Gen12.5 MFX) ---- */

#define XEVDEC_MFX_JPEG_MAX_DIM          16384u
#define XEVDEC_MFX_MPEG2_MAX_DIM         2048u
#define XEVDEC_MFX_MPEG2_MAX_SLICES      2048u
#define XEVDEC_MFX_TILE4_WIDTH_B         128u
#define XEVDEC_MFX_TILE4_HEIGHT          32u
#define XEVDEC_MFX_TILE4_SIZE_B          4096u

/* Meteor Lake (BSpec 45101 / Mesa isl.c): MOCS index shifted left by 1 (bit 0 = encrypted/rsvd) */
#define XEVDEC_MFX_MTL_MOCS_WB           (1u << 1)  /* Index 1: L3+L4 cached WB (internal scratch) */
#define XEVDEC_MFX_MTL_MOCS_UC           (5u << 1)  /* Index 5: Uncached GO:Mem (CPU-visible I/O)  */

/* Xe-LPM+ MFX_SURFACE_STATE TileMode (DW3 bits [1:0]) */
#define XEVDEC_MFX_TILEMODE_LINEAR       0u
#define XEVDEC_MFX_TILEMODE_TILE4        3u         /* TILEMODE_TILEF (Tile4 on Xe-LPM+ / MTL) */

/* Xe-LPM+ MFX_PIPE_MODE_SELECT StandardSelect (DW1 bits [3:0]) */
#define XEVDEC_MFX_SS_MPEG2              0u
#define XEVDEC_MFX_SS_JPEG               3u

/* Xe-LPM+ MFX_JPEG_PIC_STATE InputFormatYUV (DW1 bits [2:0]) */
#define XEVDEC_MFX_JPEG_FMT_YUV400       0u
#define XEVDEC_MFX_JPEG_FMT_YUV420       1u
#define XEVDEC_MFX_JPEG_FMT_YUV422H_2Y   2u
#define XEVDEC_MFX_JPEG_FMT_YUV444       3u
#define XEVDEC_MFX_JPEG_FMT_YUV411       4u
#define XEVDEC_MFX_JPEG_FMT_YUV422V_2Y   5u
#define XEVDEC_MFX_JPEG_FMT_YUV422H_4Y   6u
#define XEVDEC_MFX_JPEG_FMT_YUV422V_4Y   7u

/* Xe-LPM+ MFX_JPEG_PIC_STATE OutputFormatYUV & MFX_SURFACE_STATE JPEG SurfaceFormat */
#define XEVDEC_MFX_JPEG_OUT_PLANAR       0u         /* 3 separate planes (Y, U, V) or Y-only */
#define XEVDEC_MFX_JPEG_OUT_NV12         1u         /* Semi-planar NV12 4:2:0 */

/* Xe-LPM+ Command DW0 Headers (verified against Xe-LPM+ hwcmd & gen125_video_pack.h) */
#define XEVDEC_MFX_CMD_MI_NOOP           0x00000000u
#define XEVDEC_MFX_CMD_MI_BATCH_END      0x05000000u /* (0<<29)|(10<<23) */
#define XEVDEC_MFX_CMD_MI_FORCE_WAKEUP   0x0E800000u /* (0<<29)|(29<<23)|0, len=2 */
#define XEVDEC_MFX_CMD_MI_FLUSH_DW       0x13000083u /* (0<<29)|(38<<23)|(1<<7)|3, VideoPipeInv=1, len=5 */
#define XEVDEC_MFX_CMD_MFX_WAIT          0x68000100u /* (3<<29)|(1<<27)|(1<<8), MFXSyncControlFlag=1, len=1 */
#define XEVDEC_MFX_CMD_PIPE_MODE_SELECT  0x70000003u /* len=5 */
#define XEVDEC_MFX_CMD_SURFACE_STATE     0x70010004u /* len=6 */
#define XEVDEC_MFX_CMD_PIPE_BUF_ADDR     0x70020042u /* Xe-LPM+ len=68 (DWordLength=66=0x42) */
#define XEVDEC_MFX_CMD_IND_OBJ_BASE_ADDR 0x70030018u /* len=26 (DWordLength=24=0x18) */
#define XEVDEC_MFX_CMD_BSP_BUF_BASE_ADDR 0x70040008u /* len=10 (DWordLength=8) */
#define XEVDEC_MFX_CMD_QM_STATE          0x70070010u /* len=18 (DWordLength=16=0x10) */
#define XEVDEC_MFX_CMD_MPEG2_PIC_STATE   0x7300000Bu /* len=13 (DWordLength=11=0x0B) */
#define XEVDEC_MFX_CMD_MPEG2_BSD_OBJECT  0x73280003u /* len=5  (DWordLength=3) */
#define XEVDEC_MFX_CMD_JPEG_PIC_STATE    0x77000001u /* len=3  (DWordLength=1) */
#define XEVDEC_MFX_CMD_JPEG_HUFF_TABLE   0x77020033u /* len=53 (DWordLength=51=0x33) */
#define XEVDEC_MFX_CMD_JPEG_BSD_OBJECT   0x77280004u /* len=6  (DWordLength=4) */

/* ---- Shared Alignment & Zig-Zag Utilities ---- */

static inline uint32_t xevdec_mfx_align_up_u32(uint32_t v, uint32_t a) {
    return (v + (a - 1u)) & ~(a - 1u);
}

static inline uint64_t xevdec_mfx_align_up_u64(uint64_t v, uint64_t a) {
    return (v + (a - 1u)) & ~(a - 1u);
}

static inline uint16_t xevdec_mfx_be16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}

/* Standard 8x8 zig-zag scan index -> raster index (ITU-T.81 Fig. A.6 & ISO/IEC 13818-2 Fig. 7-2) */
static const uint8_t xevdec_mfx_zigzag_to_raster[64] = {
     0,  1,  8, 16,  9,  2,  3, 10,
    17, 24, 32, 25, 18, 11,  4,  5,
    12, 19, 26, 33, 40, 48, 41, 34,
    27, 20, 13,  6,  7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36,
    29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46,
    53, 60, 61, 54, 47, 55, 62, 63,
};

/* ============================================================================
 * PART 1: PURE BITSTREAM PARSER — JPEG / MJPEG (Baseline DCT SOF0)
 * ============================================================================ */

/* ITU-T.81 Annex K standard Huffman tables (auto-injected when MJPEG omits DHT) */
static const uint8_t xevdec_mfx_std_dc_luma_bits[12] = {
    0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0
};
static const uint8_t xevdec_mfx_std_dc_luma_vals[12] = {
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
};
static const uint8_t xevdec_mfx_std_dc_chroma_bits[12] = {
    0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0
};
static const uint8_t xevdec_mfx_std_dc_chroma_vals[12] = {
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
};
static const uint8_t xevdec_mfx_std_ac_luma_bits[16] = {
    0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 125
};
static const uint8_t xevdec_mfx_std_ac_luma_vals[162] = {
    0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12,
    0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07,
    0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xA1, 0x08,
    0x23, 0x42, 0xB1, 0xC1, 0x15, 0x52, 0xD1, 0xF0,
    0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0A, 0x16,
    0x17, 0x18, 0x19, 0x1A, 0x25, 0x26, 0x27, 0x28,
    0x29, 0x2A, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39,
    0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49,
    0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59,
    0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69,
    0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79,
    0x7A, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89,
    0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98,
    0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7,
    0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6,
    0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3, 0xC4, 0xC5,
    0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4,
    0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA, 0xE1, 0xE2,
    0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA,
    0xF1, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
    0xF9, 0xFA,
};
static const uint8_t xevdec_mfx_std_ac_chroma_bits[16] = {
    0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 119
};
static const uint8_t xevdec_mfx_std_ac_chroma_vals[162] = {
    0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21,
    0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71,
    0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91,
    0xA1, 0xB1, 0xC1, 0x09, 0x23, 0x33, 0x52, 0xF0,
    0x15, 0x62, 0x72, 0xD1, 0x0A, 0x16, 0x24, 0x34,
    0xE1, 0x25, 0xF1, 0x17, 0x18, 0x19, 0x1A, 0x26,
    0x27, 0x28, 0x29, 0x2A, 0x35, 0x36, 0x37, 0x38,
    0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48,
    0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
    0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68,
    0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78,
    0x79, 0x7A, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
    0x88, 0x89, 0x8A, 0x92, 0x93, 0x94, 0x95, 0x96,
    0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5,
    0xA6, 0xA7, 0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4,
    0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3,
    0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2,
    0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA,
    0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9,
    0xEA, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
    0xF9, 0xFA,
};

typedef struct XeMfxJpegComp {
    uint8_t id;
    uint8_t hSamp;
    uint8_t vSamp;
    uint8_t qtSel;
    uint8_t dcSel;
    uint8_t acSel;
} XeMfxJpegComp;

typedef struct XeMfxJpegFrame {
    uint32_t       width;
    uint32_t       height;
    uint32_t       alignedWidth;     /* MCU-aligned pixel width */
    uint32_t       alignedHeight;    /* MCU-aligned pixel height */
    uint32_t       mcuCount;
    uint16_t       restartInterval;
    uint8_t        numComponents;    /* 1 or 3 */
    uint8_t        inputFormatYuv;   /* XEVDEC_MFX_JPEG_FMT_* */
    uint8_t        outputFormatYuv;  /* XEVDEC_MFX_JPEG_OUT_NV12 or PLANAR */
    bool           vertDownSample;
    bool           horizDownSample;
    bool           fullRange;
    bool           injectedStdHuff;

    XeMfxJpegComp  comp[3];
    uint8_t        qtRaster[3][64];  /* Per-component 8x8 quant table in RASTER order */

    /* Hardware supports 2 Huffman slots: [0] = Luma/Y, [1] = Chroma/UV */
    bool           huffValid[2];
    uint8_t        dcBits[2][12];
    uint8_t        dcVals[2][12];
    uint8_t        acBits[2][16];
    uint8_t        acVals[2][162];

    size_t         scanDataOffset;
    size_t         scanDataLen;
} XeMfxJpegFrame;

static inline bool xevdec_mfx_parse_jpeg(const uint8_t *data, size_t len, XeMfxJpegFrame *out) {
    if (!data || !out || len < 4u)
        return false;
    if (data[0] != 0xFFu || data[1] != 0xD8u) /* SOI */
        return false;

    memset(out, 0, sizeof(*out));
    out->fullRange = true;

    bool hasSof = false;
    bool hasSos = false;
    bool qtPresent[4] = { false, false, false, false };
    uint8_t qtZigzag[4][64];
    bool dcPresent[4] = { false, false, false, false };
    bool acPresent[4] = { false, false, false, false };
    uint8_t dcBitsRaw[4][12];
    uint8_t dcValsRaw[4][12];
    uint8_t acBitsRaw[4][16];
    uint8_t acValsRaw[4][162];
    int adobeTransform = -1;

    memset(qtZigzag, 0, sizeof(qtZigzag));
    memset(dcBitsRaw, 0, sizeof(dcBitsRaw));
    memset(dcValsRaw, 0, sizeof(dcValsRaw));
    memset(acBitsRaw, 0, sizeof(acBitsRaw));
    memset(acValsRaw, 0, sizeof(acValsRaw));

    size_t pos = 2u;
    while (pos < len) {
        if (data[pos] != 0xFFu) {
            /* Unexpected non-marker data before SOS */
            return false;
        }
        while (pos < len && data[pos] == 0xFFu)
            pos++;
        if (pos >= len)
            return false;
        uint8_t marker = data[pos++];

        if (marker == 0x00u)
            return false;
        if (marker == 0xD9u) { /* EOI */
            break;
        }
        if (marker == 0xD8u || marker == 0x01u || (marker >= 0xD0u && marker <= 0xD7u)) {
            continue;
        }

        if (len - pos < 2u)
            return false;
        uint16_t segLen = xevdec_mfx_be16(data + pos);
        if (segLen < 2u || (size_t)segLen > len - pos)
            return false;
        const uint8_t *seg = data + pos + 2u;
        size_t payloadLen = (size_t)segLen - 2u;
        pos += (size_t)segLen;

        if (marker == 0xC0u) { /* SOF0: Baseline DCT */
            if (hasSof || payloadLen < 6u)
                return false;
            uint8_t prec = seg[0];
            uint16_t h = xevdec_mfx_be16(seg + 1u);
            uint16_t w = xevdec_mfx_be16(seg + 3u);
            uint8_t nf = seg[5];
            if (prec != 8u)
                return false;
            if (w == 0u || h == 0u || w > XEVDEC_MFX_JPEG_MAX_DIM || h > XEVDEC_MFX_JPEG_MAX_DIM)
                return false;
            if (nf != 1u && nf != 3u)
                return false;
            if (payloadLen != (size_t)(6u + 3u * nf))
                return false;

            out->width = w;
            out->height = h;
            out->numComponents = nf;
            for (uint8_t i = 0; i < nf; i++) {
                uint8_t cid = seg[6u + 3u * i];
                uint8_t hv = seg[7u + 3u * i];
                uint8_t tq = seg[8u + 3u * i];
                uint8_t hs = (uint8_t)(hv >> 4);
                uint8_t vs = (uint8_t)(hv & 0x0Fu);
                if (hs == 0u || hs > 4u || vs == 0u || vs > 4u || tq >= 4u)
                    return false;
                for (uint8_t j = 0; j < i; j++) {
                    if (out->comp[j].id == cid)
                        return false;
                }
                out->comp[i].id = cid;
                out->comp[i].hSamp = hs;
                out->comp[i].vSamp = vs;
                out->comp[i].qtSel = tq;
            }
            hasSof = true;
        } else if ((marker >= 0xC1u && marker <= 0xC3u) ||
                   (marker >= 0xC5u && marker <= 0xC7u) ||
                   (marker >= 0xC9u && marker <= 0xCBu) ||
                   (marker >= 0xCDu && marker <= 0xCFu)) {
            /* Progressive, lossless, differential, arithmetic, etc. -> SW fallback */
            return false;
        } else if (marker == 0xDBu) { /* DQT */
            size_t off = 0u;
            while (off < payloadLen) {
                uint8_t pqTq = seg[off++];
                uint8_t pq = (uint8_t)(pqTq >> 4);
                uint8_t tq = (uint8_t)(pqTq & 0x0Fu);
                if (pq != 0u || tq >= 4u) /* 8-bit baseline only */
                    return false;
                if (payloadLen - off < 64u)
                    return false;
                memcpy(qtZigzag[tq], seg + off, 64u);
                qtPresent[tq] = true;
                off += 64u;
            }
        } else if (marker == 0xC4u) { /* DHT */
            size_t off = 0u;
            while (off < payloadLen) {
                uint8_t tcTh = seg[off++];
                uint8_t tc = (uint8_t)(tcTh >> 4);
                uint8_t th = (uint8_t)(tcTh & 0x0Fu);
                if (tc > 1u || th >= 4u)
                    return false;
                if (payloadLen - off < 16u)
                    return false;
                const uint8_t *bits = seg + off;
                off += 16u;
                uint32_t total = 0u;
                for (int i = 0; i < 16; i++)
                    total += bits[i];
                if (total > payloadLen - off)
                    return false;
                if (tc == 0u) {
                    /* MFX_JPEG_HUFF_TABLE_STATE holds 12 DC_BITS (code lengths 1..12) and 12 DC_HUFFVAL */
                    if (total > 12u)
                        return false;
                    if (bits[12] | bits[13] | bits[14] | bits[15])
                        return false;
                    memset(dcBitsRaw[th], 0, 12u);
                    memset(dcValsRaw[th], 0, 12u);
                    memcpy(dcBitsRaw[th], bits, 12u);
                    if (total > 0u)
                        memcpy(dcValsRaw[th], seg + off, total);
                    dcPresent[th] = true;
                } else {
                    if (total > 162u)
                        return false;
                    memset(acBitsRaw[th], 0, 16u);
                    memset(acValsRaw[th], 0, 162u);
                    memcpy(acBitsRaw[th], bits, 16u);
                    if (total > 0u)
                        memcpy(acValsRaw[th], seg + off, total);
                    acPresent[th] = true;
                }
                off += total;
            }
        } else if (marker == 0xDDu) { /* DRI */
            if (payloadLen != 2u)
                return false;
            out->restartInterval = xevdec_mfx_be16(seg);
        } else if (marker == 0xEEu) { /* APP14 Adobe */
            if (payloadLen >= 12u && memcmp(seg, "Adobe", 5u) == 0) {
                adobeTransform = seg[11];
            }
        } else if (marker == 0xDAu) { /* SOS */
            if (!hasSof || hasSos)
                return false;
            if (payloadLen < 1u)
                return false;
            uint8_t ns = seg[0];
            if (ns != out->numComponents)
                return false; /* Non-interleaved / multi-scan -> SW fallback */
            if (payloadLen != (size_t)(1u + 2u * ns + 3u))
                return false;
            for (uint8_t i = 0; i < ns; i++) {
                uint8_t cs = seg[1u + 2u * i];
                uint8_t tdTa = seg[2u + 2u * i];
                uint8_t td = (uint8_t)(tdTa >> 4);
                uint8_t ta = (uint8_t)(tdTa & 0x0Fu);
                if (td >= 4u || ta >= 4u)
                    return false;
                /* Require canonical SOF0 component ordering so MFX_QM_STATE/ScanComponents align */
                if (cs != out->comp[i].id)
                    return false;
                out->comp[i].dcSel = td;
                out->comp[i].acSel = ta;
            }
            uint8_t ss = seg[1u + 2u * ns];
            uint8_t se = seg[2u + 2u * ns];
            uint8_t ahAl = seg[3u + 2u * ns];
            if (ss != 0u || se != 63u || ahAl != 0u)
                return false;

            /* Locate end of entropy-coded scan data (keep 0xFF00 stuffing & 0xFFD0..D7 RST markers) */
            size_t scanStart = pos;
            size_t scanEnd = len;
            bool sawSecondSos = false;
            size_t scanPos = scanStart;
            while (scanPos < len) {
                if (data[scanPos] == 0xFFu) {
                    size_t ffStart = scanPos;
                    while (scanPos < len && data[scanPos] == 0xFFu)
                        scanPos++;
                    if (scanPos >= len) {
                        scanEnd = ffStart;
                        break;
                    }
                    uint8_t b = data[scanPos++];
                    if (b == 0x00u || (b >= 0xD0u && b <= 0xD7u)) {
                        continue; /* Byte-stuffed 0xFF or RSTn inside scan */
                    }
                    scanEnd = ffStart;
                    if (b == 0xDAu)
                        sawSecondSos = true;
                    /* Check whether any subsequent SOS appears before EOI */
                    if (b != 0xD9u) {
                        pos = ffStart;
                    } else {
                        pos = scanPos;
                    }
                    break;
                }
                scanPos++;
            }
            if (sawSecondSos || scanEnd <= scanStart)
                return false;
            out->scanDataOffset = scanStart;
            out->scanDataLen = scanEnd - scanStart;
            hasSos = true;
            if (scanEnd < len && data[scanEnd] == 0xFFu) {
                /* Continue scanning remaining markers to reject hidden multi-scan frames */
                pos = scanEnd;
            } else {
                break;
            }
        }
    }

    if (!hasSof || !hasSos)
        return false;

    /* Reject RGB-encoded JPEGs (Adobe transform == 0 or 'R','G','B' component IDs) -> SW handles color */
    if (out->numComponents == 3u) {
        if (adobeTransform == 0)
            return false;
        if (out->comp[0].id == 'R' && out->comp[1].id == 'G' && out->comp[2].id == 'B')
            return false;
    }

    /* Classify chroma subsampling & hardware output path */
    uint32_t mcuW = 8u, mcuH = 8u;
    if (out->numComponents == 1u) {
        out->inputFormatYuv = XEVDEC_MFX_JPEG_FMT_YUV400;
        out->outputFormatYuv = XEVDEC_MFX_JPEG_OUT_PLANAR;
        mcuW = 8u;
        mcuH = 8u;
    } else {
        uint8_t h0 = out->comp[0].hSamp, v0 = out->comp[0].vSamp;
        uint8_t h1 = out->comp[1].hSamp, v1 = out->comp[1].vSamp;
        uint8_t h2 = out->comp[2].hSamp, v2 = out->comp[2].vSamp;
        if (h0 == 2u && h1 == 1u && h2 == 1u && v0 == 2u && v1 == 1u && v2 == 1u) {
            out->inputFormatYuv = XEVDEC_MFX_JPEG_FMT_YUV420;
            out->outputFormatYuv = XEVDEC_MFX_JPEG_OUT_NV12;
            mcuW = 16u;
            mcuH = 16u;
        } else if (h0 == 2u && h1 == 1u && h2 == 1u && v0 == 1u && v1 == 1u && v2 == 1u) {
            out->inputFormatYuv = XEVDEC_MFX_JPEG_FMT_YUV422H_2Y;
            out->outputFormatYuv = XEVDEC_MFX_JPEG_OUT_NV12;
            out->vertDownSample = true;
            mcuW = 16u;
            mcuH = 8u;
        } else if (h0 == 2u && h1 == 1u && h2 == 1u && v0 == 2u && v1 == 2u && v2 == 2u) {
            out->inputFormatYuv = XEVDEC_MFX_JPEG_FMT_YUV422H_4Y;
            out->outputFormatYuv = XEVDEC_MFX_JPEG_OUT_NV12;
            out->vertDownSample = true;
            mcuW = 16u;
            mcuH = 16u;
        } else if (h0 == 1u && h1 == 1u && h2 == 1u && v0 == 2u && v1 == 1u && v2 == 1u) {
            out->inputFormatYuv = XEVDEC_MFX_JPEG_FMT_YUV422V_2Y;
            out->outputFormatYuv = XEVDEC_MFX_JPEG_OUT_NV12;
            out->horizDownSample = true;
            mcuW = 8u;
            mcuH = 16u;
        } else if (h0 == 2u && h1 == 2u && h2 == 2u && v0 == 2u && v1 == 1u && v2 == 1u) {
            out->inputFormatYuv = XEVDEC_MFX_JPEG_FMT_YUV422V_4Y;
            out->outputFormatYuv = XEVDEC_MFX_JPEG_OUT_NV12;
            out->horizDownSample = true;
            mcuW = 16u;
            mcuH = 16u;
        } else if (h0 == h1 && h1 == h2 && v0 == v1 && v1 == v2 && h0 == 1u && v0 == 1u) {
            out->inputFormatYuv = XEVDEC_MFX_JPEG_FMT_YUV444;
            out->outputFormatYuv = XEVDEC_MFX_JPEG_OUT_PLANAR;
            mcuW = 8u;
            mcuH = 8u;
        } else {
            return false; /* Unsupported subsampling (e.g. 4:1:1 or 4:4:0 non-standard) */
        }
    }

    out->alignedWidth = xevdec_mfx_align_up_u32(out->width, mcuW);
    out->alignedHeight = xevdec_mfx_align_up_u32(out->height, mcuH);
    uint64_t mcuCols = (uint64_t)(out->alignedWidth / mcuW);
    uint64_t mcuRows = (uint64_t)(out->alignedHeight / mcuH);
    uint64_t totalMcus = mcuCols * mcuRows;
    if (totalMcus == 0u || totalMcus > 0x03FFFFFFu) /* MFD_JPEG_BSD_OBJECT MCUCount is 26 bits */
        return false;
    out->mcuCount = (uint32_t)totalMcus;

    /* Validate & rasterize per-component quantization tables */
    for (uint8_t c = 0; c < out->numComponents; c++) {
        uint8_t tq = out->comp[c].qtSel;
        if (!qtPresent[tq])
            return false;
        for (int j = 0; j < 64; j++)
            out->qtRaster[c][xevdec_mfx_zigzag_to_raster[j]] = qtZigzag[tq][j];
    }

    /* Validate & assign Huffman tables (slot 0 = Luma, slot 1 = Chroma) with Annex K fallback */
    if (out->numComponents == 3u) {
        if (out->comp[1].dcSel != out->comp[2].dcSel ||
            out->comp[1].acSel != out->comp[2].acSel)
            return false; /* HW shares HuffTableID=1 for Cb and Cr */
    }

    const uint8_t numHuffSlots = (out->numComponents == 1u) ? 1u : 2u;
    for (uint8_t slot = 0; slot < numHuffSlots; slot++) {
        uint8_t td = out->comp[slot].dcSel;
        uint8_t ta = out->comp[slot].acSel;
        out->huffValid[slot] = true;
        if (dcPresent[td]) {
            memcpy(out->dcBits[slot], dcBitsRaw[td], 12u);
            memcpy(out->dcVals[slot], dcValsRaw[td], 12u);
        } else {
            out->injectedStdHuff = true;
            if (slot == 0u) {
                memcpy(out->dcBits[slot], xevdec_mfx_std_dc_luma_bits, 12u);
                memcpy(out->dcVals[slot], xevdec_mfx_std_dc_luma_vals, 12u);
            } else {
                memcpy(out->dcBits[slot], xevdec_mfx_std_dc_chroma_bits, 12u);
                memcpy(out->dcVals[slot], xevdec_mfx_std_dc_chroma_vals, 12u);
            }
        }
        if (acPresent[ta]) {
            memcpy(out->acBits[slot], acBitsRaw[ta], 16u);
            memcpy(out->acVals[slot], acValsRaw[ta], 162u);
        } else {
            out->injectedStdHuff = true;
            if (slot == 0u) {
                memcpy(out->acBits[slot], xevdec_mfx_std_ac_luma_bits, 16u);
                memcpy(out->acVals[slot], xevdec_mfx_std_ac_luma_vals, 162u);
            } else {
                memcpy(out->acBits[slot], xevdec_mfx_std_ac_chroma_bits, 16u);
                memcpy(out->acVals[slot], xevdec_mfx_std_ac_chroma_vals, 162u);
            }
        }
    }

    return true;
}

static inline bool xevdec_mfx_jpeg_probe(const uint8_t *data, size_t len,
                                         int *outW, int *outH, bool *outFullRange) {
    XeMfxJpegFrame jf;
    if (!xevdec_mfx_parse_jpeg(data, len, &jf))
        return false;
    if (outW) *outW = (int)jf.width;
    if (outH) *outH = (int)jf.height;
    if (outFullRange) *outFullRange = jf.fullRange;
    return true;
}

/* ============================================================================
 * PART 2: PURE BITSTREAM PARSER — MPEG-2 (ISO/IEC 13818-2, 4:2:0 Frame Pics)
 * ============================================================================ */

/* ISO/IEC 13818-2 Table 7-1 default Intra quantizer matrix (RASTER order) */
static const uint8_t xevdec_mfx_mpeg2_default_intra_qm[64] = {
     8, 16, 19, 22, 26, 27, 29, 34,
    16, 16, 22, 24, 27, 29, 34, 37,
    19, 22, 26, 27, 29, 34, 34, 38,
    22, 22, 26, 27, 29, 34, 37, 40,
    22, 26, 27, 29, 32, 35, 40, 48,
    26, 27, 29, 32, 35, 40, 48, 58,
    26, 27, 29, 34, 38, 46, 56, 69,
    27, 29, 35, 38, 46, 56, 69, 83,
};

typedef struct XeMfxBitReader {
    const uint8_t *buf;
    size_t         sizeBytes;
    size_t         bitPos;
} XeMfxBitReader;

static inline void xevdec_mfx_br_init(XeMfxBitReader *br, const uint8_t *buf, size_t sizeBytes) {
    br->buf = buf;
    br->sizeBytes = sizeBytes;
    br->bitPos = 0u;
}

static inline size_t xevdec_mfx_br_remaining(const XeMfxBitReader *br) {
    size_t totalBits = br->sizeBytes * 8u;
    return (br->bitPos <= totalBits) ? (totalBits - br->bitPos) : 0u;
}

static inline bool xevdec_mfx_br_read(XeMfxBitReader *br, uint32_t nbits, uint32_t *outVal) {
    if (nbits == 0u || nbits > 32u || nbits > xevdec_mfx_br_remaining(br))
        return false;
    uint32_t v = 0u;
    for (uint32_t i = 0; i < nbits; i++) {
        size_t byteIdx = br->bitPos >> 3;
        uint32_t shift = 7u - (uint32_t)(br->bitPos & 7u);
        v = (v << 1) | ((uint32_t)(br->buf[byteIdx] >> shift) & 1u);
        br->bitPos++;
    }
    if (outVal) *outVal = v;
    return true;
}

static inline bool xevdec_mfx_br_skip(XeMfxBitReader *br, size_t nbits) {
    if (nbits > xevdec_mfx_br_remaining(br))
        return false;
    br->bitPos += nbits;
    return true;
}

/* Peek ISO/IEC 13818-2 Table B.1 macroblock_address_increment without modifying br */
typedef struct XeMfxMbaVlc {
    uint16_t code;
    uint8_t  len;
    uint8_t  val; /* 1..33, 254 = escape (+33), 255 = stuffing */
} XeMfxMbaVlc;

static const XeMfxMbaVlc xevdec_mfx_mba_table[] = {
    { 0x001,  1,  1 }, { 0x003,  3,  2 }, { 0x002,  3,  3 }, { 0x003,  4,  4 },
    { 0x002,  4,  5 }, { 0x003,  5,  6 }, { 0x002,  5,  7 }, { 0x007,  7,  8 },
    { 0x006,  7,  9 }, { 0x00B,  8, 10 }, { 0x00A,  8, 11 }, { 0x009,  8, 12 },
    { 0x008,  8, 13 }, { 0x007,  8, 14 }, { 0x006,  8, 15 }, { 0x017, 10, 16 },
    { 0x016, 10, 17 }, { 0x015, 10, 18 }, { 0x014, 10, 19 }, { 0x013, 10, 20 },
    { 0x012, 10, 21 }, { 0x023, 11, 22 }, { 0x022, 11, 23 }, { 0x021, 11, 24 },
    { 0x020, 11, 25 }, { 0x01F, 11, 26 }, { 0x01E, 11, 27 }, { 0x01D, 11, 28 },
    { 0x01C, 11, 29 }, { 0x01B, 11, 30 }, { 0x01A, 11, 31 }, { 0x019, 11, 32 },
    { 0x018, 11, 33 },
    { 0x008, 11, 254 }, /* macroblock_escape (0000 0001 000) */
    { 0x00F, 11, 255 }, /* macroblock_stuffing (0000 0001 111) */
};

static inline bool xevdec_mfx_mpeg2_peek_mba(const XeMfxBitReader *origBr, uint32_t *outInc) {
    XeMfxBitReader br = *origBr;
    uint32_t accum = 0u;
    for (int iter = 0; iter < 64; iter++) {
        size_t rem = xevdec_mfx_br_remaining(&br);
        if (rem == 0u)
            return false;
        uint32_t maxBits = (rem < 11u) ? (uint32_t)rem : 11u;
        XeMfxBitReader tmp = br;
        uint32_t peek = 0u;
        if (!xevdec_mfx_br_read(&tmp, maxBits, &peek))
            return false;
        bool matched = false;
        for (size_t i = 0; i < sizeof(xevdec_mfx_mba_table) / sizeof(xevdec_mfx_mba_table[0]); i++) {
            uint8_t l = xevdec_mfx_mba_table[i].len;
            if (l > maxBits)
                continue;
            uint32_t prefix = peek >> (maxBits - l);
            if (prefix == xevdec_mfx_mba_table[i].code) {
                br.bitPos += l;
                uint8_t val = xevdec_mfx_mba_table[i].val;
                if (val == 255u) {
                    matched = true;
                    break; /* stuffing: keep reading */
                } else if (val == 254u) {
                    accum += 33u;
                    matched = true;
                    break; /* escape: add 33 and keep reading */
                } else {
                    *outInc = accum + (uint32_t)val;
                    return true;
                }
            }
        }
        if (!matched)
            return false;
    }
    return false;
}

typedef struct XeMfxMpeg2SeqState {
    bool     hasSeqHdr;
    bool     hasSeqExt;
    uint32_t width;
    uint32_t height;
    uint8_t  chromaFormat;        /* 1 = 4:2:0 */
    bool     progressiveSequence;
    bool     lowDelay;
    uint8_t  intraQmRaster[64];
    uint8_t  nonIntraQmRaster[64];
} XeMfxMpeg2SeqState;

typedef struct XeMfxMpeg2Slice {
    uint32_t startOffset;         /* Offset of 00 00 01 xx inside packet */
    uint32_t sliceSize;           /* Byte length from startOffset to next start code / end */
    uint32_t macroblockBitOffset; /* Bit offset from startOffset to first MB bit (>= 38) */
    uint8_t  vpos;                /* 0-based MB row */
    uint8_t  hpos;                /* 0-based MB col */
    uint8_t  quantScaleCode;      /* 1..31 */
    uint8_t  mbCount;             /* 1..255 */
    uint8_t  nextHpos;
    uint16_t nextVpos;
    bool     mbRowLastSlice;
    bool     isLastSlice;
} XeMfxMpeg2Slice;

typedef struct XeMfxMpeg2Pic {
    uint32_t        width;
    uint32_t        height;
    uint32_t        widthInMbs;
    uint32_t        heightInMbs;
    uint16_t        temporalReference;
    uint8_t         pictureCodingType;     /* 1=I, 2=P, 3=B */
    uint8_t         fCode[2][2];           /* [0][0],[0][1],[1][0],[1][1] */
    uint8_t         intraDcPrecision;      /* 0..3 */
    uint8_t         pictureStructure;      /* 3 = MPEG_FRAME */
    bool            topFieldFirst;
    bool            framePredFrameDct;
    bool            concealmentMv;
    bool            qScaleType;
    bool            intraVlcFormat;
    bool            alternateScan;
    bool            progressiveFrame;
    bool            lowDelay;
    uint8_t         intraQmRaster[64];
    uint8_t         nonIntraQmRaster[64];
    uint32_t        numSlices;
    XeMfxMpeg2Slice slices[XEVDEC_MFX_MPEG2_MAX_SLICES];
} XeMfxMpeg2Pic;

static inline void xevdec_mfx_mpeg2_seq_reset(XeMfxMpeg2SeqState *seq) {
    if (!seq) return;
    memset(seq, 0, sizeof(*seq));
    memcpy(seq->intraQmRaster, xevdec_mfx_mpeg2_default_intra_qm, 64u);
    memset(seq->nonIntraQmRaster, 16, 64u);
}

/* Scan for next 0x00 0x00 0x01 start code at or after startPos. Returns len if none found. */
static inline size_t xevdec_mfx_mpeg2_find_start_code(const uint8_t *data, size_t len, size_t startPos) {
    if (len < 4u || startPos > len - 4u)
        return len;
    for (size_t i = startPos; i + 3u < len; i++) {
        if (data[i] == 0x00u && data[i + 1u] == 0x00u && data[i + 2u] == 0x01u)
            return i;
    }
    return len;
}

/* Parse sequence header / extension / quant matrix updates without requiring picture/slices */
static inline bool xevdec_mfx_mpeg2_parse_headers_only(XeMfxMpeg2SeqState *seq,
                                                       const uint8_t *data, size_t len) {
    if (!seq || !data || len < 4u)
        return false;
    bool updated = false;
    size_t pos = xevdec_mfx_mpeg2_find_start_code(data, len, 0u);
    while (pos + 4u <= len) {
        size_t nextPos = xevdec_mfx_mpeg2_find_start_code(data, len, pos + 3u);
        uint8_t code = data[pos + 3u];
        const uint8_t *payload = data + pos + 4u;
        size_t payloadLen = nextPos - (pos + 4u);

        if (code == 0xB3u) { /* Sequence Header */
            XeMfxBitReader br;
            xevdec_mfx_br_init(&br, payload, payloadLen);
            uint32_t hs = 0u, vs = 0u, loadIntra = 0u, loadNonIntra = 0u;
            if (!xevdec_mfx_br_read(&br, 12u, &hs) ||
                !xevdec_mfx_br_read(&br, 12u, &vs) ||
                !xevdec_mfx_br_skip(&br, 38u) || /* aspect(4)+fps(4)+bitrate(18)+marker(1)+vbv(10)+constrained(1) */
                !xevdec_mfx_br_read(&br, 1u, &loadIntra))
                return false;
            if (loadIntra) {
                for (int j = 0; j < 64; j++) {
                    uint32_t qv = 0u;
                    if (!xevdec_mfx_br_read(&br, 8u, &qv) || qv == 0u)
                        return false;
                    seq->intraQmRaster[xevdec_mfx_zigzag_to_raster[j]] = (uint8_t)qv;
                }
            } else {
                memcpy(seq->intraQmRaster, xevdec_mfx_mpeg2_default_intra_qm, 64u);
            }
            if (!xevdec_mfx_br_read(&br, 1u, &loadNonIntra))
                return false;
            if (loadNonIntra) {
                for (int j = 0; j < 64; j++) {
                    uint32_t qv = 0u;
                    if (!xevdec_mfx_br_read(&br, 8u, &qv) || qv == 0u)
                        return false;
                    seq->nonIntraQmRaster[xevdec_mfx_zigzag_to_raster[j]] = (uint8_t)qv;
                }
            } else {
                memset(seq->nonIntraQmRaster, 16, 64u);
            }
            seq->width = hs;
            seq->height = vs;
            seq->hasSeqHdr = true;
            seq->hasSeqExt = false;
            updated = true;
        } else if (code == 0xB5u && payloadLen >= 1u) { /* Extension */
            XeMfxBitReader br;
            xevdec_mfx_br_init(&br, payload, payloadLen);
            uint32_t extId = 0u;
            if (!xevdec_mfx_br_read(&br, 4u, &extId))
                return false;
            if (extId == 0x1u) { /* Sequence Extension */
                uint32_t profLvl = 0u, progSeq = 0u, chromaFmt = 0u, hsExt = 0u, vsExt = 0u, lowDelay = 0u;
                if (!xevdec_mfx_br_read(&br, 8u, &profLvl) ||
                    !xevdec_mfx_br_read(&br, 1u, &progSeq) ||
                    !xevdec_mfx_br_read(&br, 2u, &chromaFmt) ||
                    !xevdec_mfx_br_read(&br, 2u, &hsExt) ||
                    !xevdec_mfx_br_read(&br, 2u, &vsExt) ||
                    !xevdec_mfx_br_skip(&br, 21u) || /* bitrate_ext(12)+marker(1)+vbv_ext(8) */
                    !xevdec_mfx_br_read(&br, 1u, &lowDelay))
                    return false;
                (void)profLvl;
                seq->width = (seq->width & 0x0FFFu) | (hsExt << 12);
                seq->height = (seq->height & 0x0FFFu) | (vsExt << 12);
                seq->chromaFormat = (uint8_t)chromaFmt;
                seq->progressiveSequence = (progSeq != 0u);
                seq->lowDelay = (lowDelay != 0u);
                seq->hasSeqExt = true;
                updated = true;
            } else if (extId == 0x3u) { /* Quant Matrix Extension */
                uint32_t loadIntra = 0u, loadNonIntra = 0u;
                if (!xevdec_mfx_br_read(&br, 1u, &loadIntra))
                    return false;
                if (loadIntra) {
                    for (int j = 0; j < 64; j++) {
                        uint32_t qv = 0u;
                        if (!xevdec_mfx_br_read(&br, 8u, &qv) || qv == 0u)
                            return false;
                        seq->intraQmRaster[xevdec_mfx_zigzag_to_raster[j]] = (uint8_t)qv;
                    }
                }
                if (!xevdec_mfx_br_read(&br, 1u, &loadNonIntra))
                    return false;
                if (loadNonIntra) {
                    for (int j = 0; j < 64; j++) {
                        uint32_t qv = 0u;
                        if (!xevdec_mfx_br_read(&br, 8u, &qv) || qv == 0u)
                            return false;
                        seq->nonIntraQmRaster[xevdec_mfx_zigzag_to_raster[j]] = (uint8_t)qv;
                    }
                }
            }
        }
        pos = nextPos;
    }
    return updated || (seq->hasSeqHdr && seq->hasSeqExt);
}

static inline bool xevdec_mfx_parse_mpeg2(XeMfxMpeg2SeqState *seq,
                                          const uint8_t *data, size_t len,
                                          XeMfxMpeg2Pic *out) {
    if (!seq || !data || !out || len < 8u)
        return false;

    memset(out, 0, sizeof(*out));
    XeMfxMpeg2SeqState workSeq = *seq;

    bool hasPicHdr = false;
    bool hasPicExt = false;

    size_t pos = xevdec_mfx_mpeg2_find_start_code(data, len, 0u);
    while (pos + 4u <= len) {
        size_t nextPos = xevdec_mfx_mpeg2_find_start_code(data, len, pos + 3u);
        uint8_t code = data[pos + 3u];
        const uint8_t *payload = data + pos + 4u;
        size_t payloadLen = nextPos - (pos + 4u);

        if (code == 0xB3u) { /* Sequence Header */
            XeMfxBitReader br;
            xevdec_mfx_br_init(&br, payload, payloadLen);
            uint32_t hs = 0u, vs = 0u, loadIntra = 0u, loadNonIntra = 0u;
            if (!xevdec_mfx_br_read(&br, 12u, &hs) ||
                !xevdec_mfx_br_read(&br, 12u, &vs) ||
                !xevdec_mfx_br_skip(&br, 38u) ||
                !xevdec_mfx_br_read(&br, 1u, &loadIntra))
                return false;
            if (loadIntra) {
                for (int j = 0; j < 64; j++) {
                    uint32_t qv = 0u;
                    if (!xevdec_mfx_br_read(&br, 8u, &qv) || qv == 0u)
                        return false;
                    workSeq.intraQmRaster[xevdec_mfx_zigzag_to_raster[j]] = (uint8_t)qv;
                }
            } else {
                memcpy(workSeq.intraQmRaster, xevdec_mfx_mpeg2_default_intra_qm, 64u);
            }
            if (!xevdec_mfx_br_read(&br, 1u, &loadNonIntra))
                return false;
            if (loadNonIntra) {
                for (int j = 0; j < 64; j++) {
                    uint32_t qv = 0u;
                    if (!xevdec_mfx_br_read(&br, 8u, &qv) || qv == 0u)
                        return false;
                    workSeq.nonIntraQmRaster[xevdec_mfx_zigzag_to_raster[j]] = (uint8_t)qv;
                }
            } else {
                memset(workSeq.nonIntraQmRaster, 16, 64u);
            }
            workSeq.width = hs;
            workSeq.height = vs;
            workSeq.hasSeqHdr = true;
            workSeq.hasSeqExt = false;
        } else if (code == 0x00u) { /* Picture Header */
            if (hasPicHdr)
                return false; /* Multiple pictures in one access unit -> SW fallback */
            XeMfxBitReader br;
            xevdec_mfx_br_init(&br, payload, payloadLen);
            uint32_t tempRef = 0u, picType = 0u;
            if (!xevdec_mfx_br_read(&br, 10u, &tempRef) ||
                !xevdec_mfx_br_read(&br, 3u, &picType) ||
                !xevdec_mfx_br_skip(&br, 16u)) /* vbv_delay */
                return false;
            if (picType < 1u || picType > 3u)
                return false;
            out->temporalReference = (uint16_t)tempRef;
            out->pictureCodingType = (uint8_t)picType;
            hasPicHdr = true;
        } else if (code == 0xB5u && payloadLen >= 1u) { /* Extension */
            XeMfxBitReader br;
            xevdec_mfx_br_init(&br, payload, payloadLen);
            uint32_t extId = 0u;
            if (!xevdec_mfx_br_read(&br, 4u, &extId))
                return false;
            if (extId == 0x1u) { /* Sequence Extension */
                uint32_t profLvl = 0u, progSeq = 0u, chromaFmt = 0u, hsExt = 0u, vsExt = 0u, lowDelay = 0u;
                if (!xevdec_mfx_br_read(&br, 8u, &profLvl) ||
                    !xevdec_mfx_br_read(&br, 1u, &progSeq) ||
                    !xevdec_mfx_br_read(&br, 2u, &chromaFmt) ||
                    !xevdec_mfx_br_read(&br, 2u, &hsExt) ||
                    !xevdec_mfx_br_read(&br, 2u, &vsExt) ||
                    !xevdec_mfx_br_skip(&br, 21u) ||
                    !xevdec_mfx_br_read(&br, 1u, &lowDelay))
                    return false;
                (void)profLvl;
                workSeq.width = (workSeq.width & 0x0FFFu) | (hsExt << 12);
                workSeq.height = (workSeq.height & 0x0FFFu) | (vsExt << 12);
                workSeq.chromaFormat = (uint8_t)chromaFmt;
                workSeq.progressiveSequence = (progSeq != 0u);
                workSeq.lowDelay = (lowDelay != 0u);
                workSeq.hasSeqExt = true;
            } else if (extId == 0x3u) { /* Quant Matrix Extension */
                uint32_t loadIntra = 0u, loadNonIntra = 0u;
                if (!xevdec_mfx_br_read(&br, 1u, &loadIntra))
                    return false;
                if (loadIntra) {
                    for (int j = 0; j < 64; j++) {
                        uint32_t qv = 0u;
                        if (!xevdec_mfx_br_read(&br, 8u, &qv) || qv == 0u)
                            return false;
                        workSeq.intraQmRaster[xevdec_mfx_zigzag_to_raster[j]] = (uint8_t)qv;
                    }
                }
                if (!xevdec_mfx_br_read(&br, 1u, &loadNonIntra))
                    return false;
                if (loadNonIntra) {
                    for (int j = 0; j < 64; j++) {
                        uint32_t qv = 0u;
                        if (!xevdec_mfx_br_read(&br, 8u, &qv) || qv == 0u)
                            return false;
                        workSeq.nonIntraQmRaster[xevdec_mfx_zigzag_to_raster[j]] = (uint8_t)qv;
                    }
                }
            } else if (extId == 0x8u) { /* Picture Coding Extension */
                if (!hasPicHdr || hasPicExt)
                    return false;
                uint32_t f00 = 0u, f01 = 0u, f10 = 0u, f11 = 0u;
                uint32_t dcPrec = 0u, picStruct = 0u, tff = 0u, fpfd = 0u;
                uint32_t cmv = 0u, qst = 0u, ivlc = 0u, altScan = 0u;
                uint32_t rff = 0u, c420 = 0u, progFrame = 0u;
                if (!xevdec_mfx_br_read(&br, 4u, &f00) ||
                    !xevdec_mfx_br_read(&br, 4u, &f01) ||
                    !xevdec_mfx_br_read(&br, 4u, &f10) ||
                    !xevdec_mfx_br_read(&br, 4u, &f11) ||
                    !xevdec_mfx_br_read(&br, 2u, &dcPrec) ||
                    !xevdec_mfx_br_read(&br, 2u, &picStruct) ||
                    !xevdec_mfx_br_read(&br, 1u, &tff) ||
                    !xevdec_mfx_br_read(&br, 1u, &fpfd) ||
                    !xevdec_mfx_br_read(&br, 1u, &cmv) ||
                    !xevdec_mfx_br_read(&br, 1u, &qst) ||
                    !xevdec_mfx_br_read(&br, 1u, &ivlc) ||
                    !xevdec_mfx_br_read(&br, 1u, &altScan) ||
                    !xevdec_mfx_br_read(&br, 1u, &rff) ||
                    !xevdec_mfx_br_read(&br, 1u, &c420) ||
                    !xevdec_mfx_br_read(&br, 1u, &progFrame))
                    return false;
                (void)rff;
                (void)c420;
                /* Support frame pictures only (field pictures -> SW fallback) */
                if (picStruct != 3u)
                    return false;
                out->fCode[0][0] = (uint8_t)f00;
                out->fCode[0][1] = (uint8_t)f01;
                out->fCode[1][0] = (uint8_t)f10;
                out->fCode[1][1] = (uint8_t)f11;
                out->intraDcPrecision = (uint8_t)dcPrec;
                out->pictureStructure = (uint8_t)picStruct;
                out->topFieldFirst = (tff != 0u);
                out->framePredFrameDct = (fpfd != 0u);
                out->concealmentMv = (cmv != 0u);
                out->qScaleType = (qst != 0u);
                out->intraVlcFormat = (ivlc != 0u);
                out->alternateScan = (altScan != 0u);
                out->progressiveFrame = (progFrame != 0u);
                hasPicExt = true;
            }
        } else if (code >= 0x01u && code <= 0xAFu) { /* Slice */
            if (!workSeq.hasSeqHdr || !workSeq.hasSeqExt || !hasPicHdr || !hasPicExt)
                return false;
            if (out->numSlices >= XEVDEC_MFX_MPEG2_MAX_SLICES)
                return false;
            if (workSeq.chromaFormat != 1u) /* 4:2:0 only */
                return false;
            if (workSeq.width < 16u || workSeq.height < 16u ||
                workSeq.width > XEVDEC_MFX_MPEG2_MAX_DIM || workSeq.height > XEVDEC_MFX_MPEG2_MAX_DIM)
                return false;

            uint32_t wMbs = (workSeq.width + 15u) / 16u;
            uint32_t hMbs = (workSeq.height + 15u) / 16u;
            uint32_t vpos = (uint32_t)(code - 1u);
            if (vpos >= hMbs)
                return false;

            size_t sliceLen = nextPos - pos;
            if (sliceLen < 5u || sliceLen > 0x0FFFFFFFu || pos > 0x0FFFFFFFu)
                return false;

            XeMfxBitReader br;
            xevdec_mfx_br_init(&br, data + pos, sliceLen);
            if (!xevdec_mfx_br_skip(&br, 32u)) /* 00 00 01 xx */
                return false;
            uint32_t qscale = 0u, extraBit = 0u;
            if (!xevdec_mfx_br_read(&br, 5u, &qscale) || qscale == 0u)
                return false;
            if (!xevdec_mfx_br_read(&br, 1u, &extraBit))
                return false;
            if (extraBit) {
                /* intra_slice (1) + reserved (7) + extra_bit_slice loop */
                if (!xevdec_mfx_br_skip(&br, 8u))
                    return false;
                uint32_t more = 0u;
                int guard = 0;
                do {
                    if (!xevdec_mfx_br_read(&br, 1u, &more))
                        return false;
                    if (more) {
                        if (!xevdec_mfx_br_skip(&br, 8u))
                            return false;
                    }
                    if (++guard > 256)
                        return false;
                } while (more);
            }
            size_t mbBitOffset = br.bitPos;
            if ((mbBitOffset >> 3) >= sliceLen)
                return false;

            uint32_t mbaInc = 0u;
            if (!xevdec_mfx_mpeg2_peek_mba(&br, &mbaInc) || mbaInc == 0u || (mbaInc - 1u) >= wMbs)
                return false;

            XeMfxMpeg2Slice *sl = &out->slices[out->numSlices++];
            sl->startOffset = (uint32_t)pos;
            sl->sliceSize = (uint32_t)sliceLen;
            sl->macroblockBitOffset = (uint32_t)mbBitOffset;
            sl->vpos = (uint8_t)vpos;
            sl->hpos = (uint8_t)(mbaInc - 1u);
            sl->quantScaleCode = (uint8_t)qscale;
        }

        pos = nextPos;
    }

    if (!workSeq.hasSeqHdr || !workSeq.hasSeqExt || !hasPicHdr || !hasPicExt)
        return false;
    if (workSeq.chromaFormat != 1u)
        return false;
    if (workSeq.width < 16u || workSeq.height < 16u ||
        workSeq.width > XEVDEC_MFX_MPEG2_MAX_DIM || workSeq.height > XEVDEC_MFX_MPEG2_MAX_DIM)
        return false;
    if (out->numSlices == 0u)
        return false;

    const uint32_t wMbs = (workSeq.width + 15u) / 16u;
    const uint32_t hMbs = (workSeq.height + 15u) / 16u;
    const uint32_t totalMbs = wMbs * hMbs;

    /* Must start at MB (0, 0) and progress monotonically without exceeding 8-bit MBCount */
    if (out->slices[0].vpos != 0u || out->slices[0].hpos != 0u)
        return false;

    for (uint32_t i = 0; i < out->numSlices; i++) {
        XeMfxMpeg2Slice *cur = &out->slices[i];
        uint32_t curMb = (uint32_t)cur->vpos * wMbs + (uint32_t)cur->hpos;
        uint32_t nextMb;
        if (i + 1u < out->numSlices) {
            const XeMfxMpeg2Slice *nxt = &out->slices[i + 1u];
            nextMb = (uint32_t)nxt->vpos * wMbs + (uint32_t)nxt->hpos;
            cur->nextHpos = nxt->hpos;
            cur->nextVpos = nxt->vpos;
            cur->isLastSlice = false;
        } else {
            nextMb = totalMbs;
            cur->nextHpos = 0u;
            cur->nextVpos = (uint16_t)hMbs;
            cur->isLastSlice = true;
        }
        if (nextMb <= curMb || nextMb > totalMbs)
            return false;
        uint32_t cnt = nextMb - curMb;
        if (cnt > 255u) /* MFD_MPEG2_BSD_OBJECT DW3 MacroblockCount is 8 bits (0..255) */
            return false;
        cur->mbCount = (uint8_t)cnt;
        cur->mbRowLastSlice = ((nextMb / wMbs) != (uint32_t)cur->vpos);
    }

    /* Commit validated sequence state back to caller */
    *seq = workSeq;
    out->width = workSeq.width;
    out->height = workSeq.height;
    out->widthInMbs = wMbs;
    out->heightInMbs = hMbs;
    out->lowDelay = workSeq.lowDelay;
    memcpy(out->intraQmRaster, workSeq.intraQmRaster, 64u);
    memcpy(out->nonIntraQmRaster, workSeq.nonIntraQmRaster, 64u);
    return true;
}

/* ============================================================================
 * PART 3: XE-LPM+ (GEN12.5) MFX COMMAND-BUFFER PACKERS (PURE, STANDALONE)
 * ============================================================================ */

typedef struct XeMfxSurfaceLayout {
    uint32_t width;          /* Active or MCU-aligned surface width */
    uint32_t height;         /* Active or MCU-aligned surface height */
    uint32_t pitch;          /* Tile4-aligned pitch (multiple of 128 bytes) */
    uint32_t yOffsetUCb;     /* Row offset of U/UV plane (multiple of 32) */
    uint32_t yOffsetVCr;     /* Row offset of V plane (multiple of 32; == yOffsetUCb for NV12) */
    uint64_t totalBytes;     /* Page-aligned total surface buffer size */
    bool     threePlane;     /* true for 4:4:4 planar JPEG (Y + U + V) */
    bool     monoOnly;       /* true for 4:0:0 Y-only JPEG */
} XeMfxSurfaceLayout;

static inline bool xevdec_mfx_calc_surface_layout(uint32_t width, uint32_t height,
                                                  bool threePlane, bool monoOnly,
                                                  XeMfxSurfaceLayout *out) {
    if (!out || width == 0u || height == 0u || width > XEVDEC_MFX_JPEG_MAX_DIM || height > XEVDEC_MFX_JPEG_MAX_DIM)
        return false;
    uint32_t pitch = xevdec_mfx_align_up_u32(width, XEVDEC_MFX_TILE4_WIDTH_B);
    uint32_t yRows = xevdec_mfx_align_up_u32(height, XEVDEC_MFX_TILE4_HEIGHT);
    uint32_t totalRows;
    uint32_t yOffU = yRows;
    uint32_t yOffV = yRows;
    if (monoOnly) {
        totalRows = yRows;
    } else if (threePlane) {
        yOffU = yRows;
        yOffV = yRows * 2u;
        totalRows = yRows * 3u;
    } else {
        /* NV12 4:2:0: UV plane height = align32(ceil(height/2)) */
        uint32_t uvRows = xevdec_mfx_align_up_u32((height + 1u) / 2u, XEVDEC_MFX_TILE4_HEIGHT);
        yOffU = yRows;
        yOffV = yRows;
        totalRows = yRows + uvRows;
    }
    if (yOffU > 0x7FFFu || yOffV > 0xFFFFu) /* MFX_SURFACE_STATE bit-field widths */
        return false;
    uint64_t bytes = (uint64_t)pitch * (uint64_t)totalRows;
    bytes = xevdec_mfx_align_up_u64(bytes, 4096u);

    out->width = width;
    out->height = height;
    out->pitch = pitch;
    out->yOffsetUCb = yOffU;
    out->yOffsetVCr = yOffV;
    out->totalBytes = bytes;
    out->threePlane = threePlane;
    out->monoOnly = monoOnly;
    return true;
}

typedef struct XeMfxBatchWriter {
    uint32_t *dw;
    size_t    capDws;
    size_t    count;
    bool      overflow;
} XeMfxBatchWriter;

static inline void xevdec_mfx_bw_init(XeMfxBatchWriter *bw, uint32_t *buf, size_t capDws) {
    bw->dw = buf;
    bw->capDws = capDws;
    bw->count = 0u;
    bw->overflow = false;
}

static inline void xevdec_mfx_bw_emit(XeMfxBatchWriter *bw, uint32_t val) {
    if (bw->count < bw->capDws) {
        bw->dw[bw->count++] = val;
    } else {
        bw->overflow = true;
    }
}

static inline void xevdec_mfx_bw_emit_zeros(XeMfxBatchWriter *bw, size_t n) {
    for (size_t i = 0; i < n; i++)
        xevdec_mfx_bw_emit(bw, 0u);
}

static inline void xevdec_mfx_bw_emit_addr64(XeMfxBatchWriter *bw, uint64_t gpuAddr) {
    xevdec_mfx_bw_emit(bw, (uint32_t)(gpuAddr & 0xFFFFFFFFu));
    xevdec_mfx_bw_emit(bw, (uint32_t)((gpuAddr >> 32) & 0xFFFFu));
}

static inline void xevdec_mfx_emit_preamble(XeMfxBatchWriter *bw, uint32_t standardSelect) {
    /* 1. MI_FLUSH_DW (5 DWs): VideoPipelineCacheInvalidate = 1 */
    xevdec_mfx_bw_emit(bw, XEVDEC_MFX_CMD_MI_FLUSH_DW);
    xevdec_mfx_bw_emit_zeros(bw, 4u);

    /* 2. MI_FORCE_WAKEUP (2 DWs): MFXPowerWellControl=1 (bit 9), MaskBits=0x0300 (bits 25:24) */
    xevdec_mfx_bw_emit(bw, XEVDEC_MFX_CMD_MI_FORCE_WAKEUP);
    xevdec_mfx_bw_emit(bw, (0x0300u << 16) | (1u << 9));

    /* 3. MFX_WAIT (1 DW): MFXSyncControlFlag=1 */
    xevdec_mfx_bw_emit(bw, XEVDEC_MFX_CMD_MFX_WAIT);

    /* 4. MFX_PIPE_MODE_SELECT (5 DWs): Decode, PreDeblockingOutputEnable=1, VLDMode=0, LongFormat=1 */
    xevdec_mfx_bw_emit(bw, XEVDEC_MFX_CMD_PIPE_MODE_SELECT);
    xevdec_mfx_bw_emit(bw,
                       (1u << 17) | /* LongFormatDriverInterface */
                       (0u << 15) | /* VLDMode */
                       (0u << 9)  | /* PostDeblockingOutputEnable = 0 */
                       (1u << 8)  | /* PreDeblockingOutputEnable = 1 */
                       (0u << 4)  | /* CodecSelect = Decode */
                       (standardSelect & 0xFu));
    xevdec_mfx_bw_emit_zeros(bw, 3u);

    /* 5. MFX_WAIT (1 DW) */
    xevdec_mfx_bw_emit(bw, XEVDEC_MFX_CMD_MFX_WAIT);
}

static inline void xevdec_mfx_emit_epilogue(XeMfxBatchWriter *bw) {
    /* MFX_WAIT (1 DW) */
    xevdec_mfx_bw_emit(bw, XEVDEC_MFX_CMD_MFX_WAIT);
    /* MI_FLUSH_DW (5 DWs) */
    xevdec_mfx_bw_emit(bw, XEVDEC_MFX_CMD_MI_FLUSH_DW);
    xevdec_mfx_bw_emit_zeros(bw, 4u);
    /* MI_BATCH_BUFFER_END (1 DW) + pad to even DW count (8B alignment) */
    xevdec_mfx_bw_emit(bw, XEVDEC_MFX_CMD_MI_BATCH_END);
    if ((bw->count & 1u) != 0u)
        xevdec_mfx_bw_emit(bw, XEVDEC_MFX_CMD_MI_NOOP);
}

static inline void xevdec_mfx_emit_qm_state(XeMfxBatchWriter *bw, uint32_t qmType,
                                            const uint8_t qmRaster[64]) {
    xevdec_mfx_bw_emit(bw, XEVDEC_MFX_CMD_QM_STATE);
    xevdec_mfx_bw_emit(bw, qmType & 3u);
    for (int i = 0; i < 64; i += 4) {
        uint32_t w = (uint32_t)qmRaster[i] |
                     ((uint32_t)qmRaster[i + 1] << 8) |
                     ((uint32_t)qmRaster[i + 2] << 16) |
                     ((uint32_t)qmRaster[i + 3] << 24);
        xevdec_mfx_bw_emit(bw, w);
    }
}

static inline void xevdec_mfx_emit_ind_obj_base_addr(XeMfxBatchWriter *bw,
                                                     uint64_t bsGpuAddr,
                                                     uint64_t bsUpperBound,
                                                     uint32_t mocs) {
    /* MFX_IND_OBJ_BASE_ADDR_STATE (26 DWs) */
    xevdec_mfx_bw_emit(bw, XEVDEC_MFX_CMD_IND_OBJ_BASE_ADDR);
    xevdec_mfx_bw_emit_addr64(bw, bsGpuAddr);    /* DW1..2: Bitstream base */
    xevdec_mfx_bw_emit(bw, mocs & 0x7Fu);        /* DW3: Attributes */
    xevdec_mfx_bw_emit_addr64(bw, bsUpperBound); /* DW4..5: Upper bound */
    /* DW6..25: MV, ITCOEFF, ITDBLK, PAKBSE unused for VLD decode */
    for (int i = 0; i < 4; i++) {
        xevdec_mfx_bw_emit_zeros(bw, 2u);
        xevdec_mfx_bw_emit(bw, mocs & 0x7Fu);
        xevdec_mfx_bw_emit_zeros(bw, 2u);
    }
}

typedef struct XeMfxJpegBatchAddrs {
    uint64_t dstSurfAddr;
    uint64_t bsAddr;
    uint64_t bsUpperBound;
    uint32_t mocsIo;       /* Uncached MOCS (XEVDEC_MFX_MTL_MOCS_UC) for CPU-visible buffers */
    uint32_t tileMode;     /* XEVDEC_MFX_TILEMODE_TILE4 (3) */
} XeMfxJpegBatchAddrs;

/* Pack complete Xe-LPM+ SS_JPEG batch buffer. Returns DW count, or 0 on error/overflow. */
static inline size_t xevdec_mfx_pack_jpeg_batch(const XeMfxJpegFrame *jf,
                                                const XeMfxSurfaceLayout *surf,
                                                const XeMfxJpegBatchAddrs *addrs,
                                                uint32_t *outDws, size_t capDws) {
    if (!jf || !surf || !addrs || !outDws || capDws < 256u)
        return 0u;
    if ((addrs->dstSurfAddr & 0x3Fu) != 0u || (addrs->bsAddr & 0xFFFu) != 0u)
        return 0u;
    if (jf->alignedWidth < 8u || jf->alignedHeight < 8u)
        return 0u;

    XeMfxBatchWriter bw;
    xevdec_mfx_bw_init(&bw, outDws, capDws);

    xevdec_mfx_emit_preamble(&bw, XEVDEC_MFX_SS_JPEG);

    /* MFX_SURFACE_STATE (6 DWs): InterleaveChroma MUST be 0 for JPEG */
    xevdec_mfx_bw_emit(&bw, XEVDEC_MFX_CMD_SURFACE_STATE);
    xevdec_mfx_bw_emit(&bw, 0u); /* DW1: SurfaceID = 0 (Decoded picture) */
    xevdec_mfx_bw_emit(&bw,
                       (((surf->height - 1u) & 0x3FFFu) << 18) |
                       (((surf->width - 1u) & 0x3FFFu) << 4));
    xevdec_mfx_bw_emit(&bw,
                       (((uint32_t)jf->outputFormatYuv & 0xFu) << 28) |
                       (0u << 27) | /* InterleaveChroma = 0 for JPEG */
                       (((surf->pitch - 1u) & 0x1FFFFu) << 3) |
                       (addrs->tileMode & 3u));
    xevdec_mfx_bw_emit(&bw, surf->yOffsetUCb & 0x7FFFu);
    xevdec_mfx_bw_emit(&bw, surf->yOffsetVCr & 0xFFFFu);

    /* MFX_PIPE_BUF_ADDR_STATE (68 DWs on Xe-LPM+) */
    xevdec_mfx_bw_emit(&bw, XEVDEC_MFX_CMD_PIPE_BUF_ADDR);
    xevdec_mfx_bw_emit_addr64(&bw, addrs->dstSurfAddr); /* DW1..2: PreDeblocking dst */
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);     /* DW3: PreDeblocking attrs */
    /* DW4..6: PostDeblocking (unused) */
    xevdec_mfx_bw_emit_zeros(&bw, 2u);
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);
    /* DW7..18: OrigSrc, StreamOut, IntraRow, DeblockRow (unused for JPEG) */
    for (int i = 0; i < 4; i++) {
        xevdec_mfx_bw_emit_zeros(&bw, 2u);
        xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);
    }
    /* DW19..50: 16 ReferencePicture addresses (unused for JPEG) */
    xevdec_mfx_bw_emit_zeros(&bw, 32u);
    /* DW51: ReferencePictureAttributes */
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);
    /* DW52..60: MBStatus, MBILDB, SecondMBILDB */
    for (int i = 0; i < 3; i++) {
        xevdec_mfx_bw_emit_zeros(&bw, 2u);
        xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);
    }
    /* DW61: ReferencePictureMemoryCompression */
    xevdec_mfx_bw_emit(&bw, 0u);
    /* DW62..64: ScaledReferenceSurface */
    xevdec_mfx_bw_emit_zeros(&bw, 2u);
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);
    /* DW65..67: SliceSizeStreamoutDataDestination (Xe-LPM+) */
    xevdec_mfx_bw_emit_zeros(&bw, 2u);
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);

    /* MFX_IND_OBJ_BASE_ADDR_STATE (26 DWs) */
    xevdec_mfx_emit_ind_obj_base_addr(&bw, addrs->bsAddr, addrs->bsUpperBound, addrs->mocsIo);

    /* MFX_JPEG_PIC_STATE (3 DWs) */
    uint32_t wBlocksM1 = (jf->alignedWidth / 8u) - 1u;
    uint32_t hBlocksM1 = (jf->alignedHeight / 8u) - 1u;
    uint32_t avgDs = (jf->vertDownSample || jf->horizDownSample) ? 1u : 0u;
    xevdec_mfx_bw_emit(&bw, XEVDEC_MFX_CMD_JPEG_PIC_STATE);
    xevdec_mfx_bw_emit(&bw,
                       ((jf->horizDownSample ? 1u : 0u) << 18) |
                       ((jf->vertDownSample ? 1u : 0u) << 17) |
                       (avgDs << 16) |
                       (((uint32_t)jf->outputFormatYuv & 0xFu) << 8) |
                       (0u << 4) | /* Rotation = 0 */
                       ((uint32_t)jf->inputFormatYuv & 0x7u));
    xevdec_mfx_bw_emit(&bw,
                       ((hBlocksM1 & 0x1FFFu) << 16) |
                       (wBlocksM1 & 0x1FFFu));

    /* MFX_QM_STATE (18 DWs per component) */
    for (uint8_t c = 0; c < jf->numComponents; c++) {
        xevdec_mfx_emit_qm_state(&bw, c, jf->qtRaster[c]);
    }

    /* MFX_JPEG_HUFF_TABLE_STATE (53 DWs per active table slot) */
    for (uint8_t slot = 0; slot < 2u; slot++) {
        if (!jf->huffValid[slot])
            continue;
        xevdec_mfx_bw_emit(&bw, XEVDEC_MFX_CMD_JPEG_HUFF_TABLE);
        xevdec_mfx_bw_emit(&bw, (uint32_t)slot); /* DW1: HuffmanTableID [0:0] */
        /* DW2..4: DC_BITS[12] */
        for (int i = 0; i < 12; i += 4) {
            xevdec_mfx_bw_emit(&bw,
                               (uint32_t)jf->dcBits[slot][i] |
                               ((uint32_t)jf->dcBits[slot][i + 1] << 8) |
                               ((uint32_t)jf->dcBits[slot][i + 2] << 16) |
                               ((uint32_t)jf->dcBits[slot][i + 3] << 24));
        }
        /* DW5..7: DC_HUFFVAL[12] */
        for (int i = 0; i < 12; i += 4) {
            xevdec_mfx_bw_emit(&bw,
                               (uint32_t)jf->dcVals[slot][i] |
                               ((uint32_t)jf->dcVals[slot][i + 1] << 8) |
                               ((uint32_t)jf->dcVals[slot][i + 2] << 16) |
                               ((uint32_t)jf->dcVals[slot][i + 3] << 24));
        }
        /* DW8..11: AC_BITS[16] */
        for (int i = 0; i < 16; i += 4) {
            xevdec_mfx_bw_emit(&bw,
                               (uint32_t)jf->acBits[slot][i] |
                               ((uint32_t)jf->acBits[slot][i + 1] << 8) |
                               ((uint32_t)jf->acBits[slot][i + 2] << 16) |
                               ((uint32_t)jf->acBits[slot][i + 3] << 24));
        }
        /* DW12..51: AC_HUFFVAL[0..159] */
        for (int i = 0; i < 160; i += 4) {
            xevdec_mfx_bw_emit(&bw,
                               (uint32_t)jf->acVals[slot][i] |
                               ((uint32_t)jf->acVals[slot][i + 1] << 8) |
                               ((uint32_t)jf->acVals[slot][i + 2] << 16) |
                               ((uint32_t)jf->acVals[slot][i + 3] << 24));
        }
        /* DW52: AC_HUFFVAL[160..161] in bits [15:0] */
        xevdec_mfx_bw_emit(&bw,
                           (uint32_t)jf->acVals[slot][160] |
                           ((uint32_t)jf->acVals[slot][161] << 8));
    }

    /* MFD_JPEG_BSD_OBJECT (6 DWs): scan data copied at offset 0 of bitstream BO */
    uint32_t scanMask = (jf->numComponents == 1u) ? 0x1u : 0x7u;
    uint32_t interleaved = (jf->numComponents > 1u) ? 1u : 0u;
    xevdec_mfx_bw_emit(&bw, XEVDEC_MFX_CMD_JPEG_BSD_OBJECT);
    xevdec_mfx_bw_emit(&bw, (uint32_t)jf->scanDataLen);
    xevdec_mfx_bw_emit(&bw, 0u); /* IndirectDataStartAddress = 0 within bsAddr */
    xevdec_mfx_bw_emit(&bw, 0u); /* ScanHorizontalPosition = 0, ScanVerticalPosition = 0 */
    xevdec_mfx_bw_emit(&bw,
                       (interleaved << 30) |
                       (scanMask << 27) |
                       (jf->mcuCount & 0x03FFFFFFu));
    xevdec_mfx_bw_emit(&bw, (uint32_t)jf->restartInterval);

    xevdec_mfx_emit_epilogue(&bw);
    return bw.overflow ? 0u : bw.count;
}

typedef struct XeMfxMpeg2BatchAddrs {
    uint64_t dstSurfAddr;
    uint64_t fwdRefAddr;       /* Set to dstSurfAddr if unused (I-frame) */
    uint64_t bwdRefAddr;       /* Set to fwdRefAddr/dstSurfAddr if unused (I/P-frame) */
    uint64_t intraRowAddr;
    uint64_t deblockRowAddr;
    uint64_t bsdMpcRowAddr;
    uint64_t mprRowAddr;
    uint64_t bsAddr;
    uint64_t bsUpperBound;
    uint32_t mocsIo;           /* XEVDEC_MFX_MTL_MOCS_UC */
    uint32_t mocsScratch;      /* XEVDEC_MFX_MTL_MOCS_WB */
    uint32_t tileMode;         /* XEVDEC_MFX_TILEMODE_TILE4 (3) */
} XeMfxMpeg2BatchAddrs;

/* Pack complete Xe-LPM+ SS_MPEG2 batch buffer. Returns DW count, or 0 on error/overflow. */
static inline size_t xevdec_mfx_pack_mpeg2_batch(const XeMfxMpeg2Pic *pic,
                                                 const XeMfxSurfaceLayout *surf,
                                                 const XeMfxMpeg2BatchAddrs *addrs,
                                                 uint32_t *outDws, size_t capDws) {
    if (!pic || !surf || !addrs || !outDws || pic->numSlices == 0u)
        return 0u;
    if ((addrs->dstSurfAddr & 0x3Fu) != 0u || (addrs->bsAddr & 0xFFFu) != 0u)
        return 0u;
    if (pic->widthInMbs == 0u || pic->heightInMbs == 0u)
        return 0u;

    XeMfxBatchWriter bw;
    xevdec_mfx_bw_init(&bw, outDws, capDws);

    xevdec_mfx_emit_preamble(&bw, XEVDEC_MFX_SS_MPEG2);

    /* MFX_SURFACE_STATE (6 DWs): PLANAR_420_8 (4), InterleaveChroma = 1 (NV12) */
    xevdec_mfx_bw_emit(&bw, XEVDEC_MFX_CMD_SURFACE_STATE);
    xevdec_mfx_bw_emit(&bw, 0u); /* SurfaceID = 0 */
    xevdec_mfx_bw_emit(&bw,
                       (((surf->height - 1u) & 0x3FFFu) << 18) |
                       (((surf->width - 1u) & 0x3FFFu) << 4));
    xevdec_mfx_bw_emit(&bw,
                       (4u << 28) | /* MFX_PLANAR_420_8 */
                       (1u << 27) | /* InterleaveChroma = 1 (NV12) */
                       (((surf->pitch - 1u) & 0x1FFFFu) << 3) |
                       (addrs->tileMode & 3u));
    xevdec_mfx_bw_emit(&bw, surf->yOffsetUCb & 0x7FFFu);
    xevdec_mfx_bw_emit(&bw, surf->yOffsetVCr & 0xFFFFu);

    /* MFX_PIPE_BUF_ADDR_STATE (68 DWs on Xe-LPM+) */
    uint64_t fwdAddr = addrs->fwdRefAddr ? addrs->fwdRefAddr : addrs->dstSurfAddr;
    uint64_t bwdAddr = addrs->bwdRefAddr ? addrs->bwdRefAddr : fwdAddr;
    xevdec_mfx_bw_emit(&bw, XEVDEC_MFX_CMD_PIPE_BUF_ADDR);
    xevdec_mfx_bw_emit_addr64(&bw, addrs->dstSurfAddr);     /* DW1..2: PreDeblocking dst */
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);         /* DW3 */
    xevdec_mfx_bw_emit_zeros(&bw, 2u);                      /* DW4..5: PostDeblocking unused */
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);         /* DW6 */
    xevdec_mfx_bw_emit_zeros(&bw, 2u);                      /* DW7..8: OrigSrc unused */
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);         /* DW9 */
    xevdec_mfx_bw_emit_zeros(&bw, 2u);                      /* DW10..11: StreamOut unused */
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);         /* DW12 */
    xevdec_mfx_bw_emit_addr64(&bw, addrs->intraRowAddr);    /* DW13..14: IntraRowStore */
    xevdec_mfx_bw_emit(&bw, addrs->mocsScratch & 0x7Fu);    /* DW15 */
    xevdec_mfx_bw_emit_addr64(&bw, addrs->deblockRowAddr);  /* DW16..17: DeblockingRowStore */
    xevdec_mfx_bw_emit(&bw, addrs->mocsScratch & 0x7Fu);    /* DW18 */
    /* DW19..50: ReferencePictureAddress[0..15]:
     * [0]=FwdTop, [1]=BwdTop, [2]=FwdBottom, [3]=BwdBottom */
    xevdec_mfx_bw_emit_addr64(&bw, fwdAddr); /* Ref[0] */
    xevdec_mfx_bw_emit_addr64(&bw, bwdAddr); /* Ref[1] */
    xevdec_mfx_bw_emit_addr64(&bw, fwdAddr); /* Ref[2] */
    xevdec_mfx_bw_emit_addr64(&bw, bwdAddr); /* Ref[3] */
    for (int i = 4; i < 16; i++)
        xevdec_mfx_bw_emit_zeros(&bw, 2u);
    /* DW51: ReferencePictureAttributes */
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);
    /* DW52..60: MBStatus, MBILDB, SecondMBILDB */
    for (int i = 0; i < 3; i++) {
        xevdec_mfx_bw_emit_zeros(&bw, 2u);
        xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);
    }
    /* DW61: ReferencePictureMemoryCompression = 0 */
    xevdec_mfx_bw_emit(&bw, 0u);
    /* DW62..64: ScaledReferenceSurface */
    xevdec_mfx_bw_emit_zeros(&bw, 2u);
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);
    /* DW65..67: SliceSizeStreamoutDataDestination (Xe-LPM+) */
    xevdec_mfx_bw_emit_zeros(&bw, 2u);
    xevdec_mfx_bw_emit(&bw, addrs->mocsIo & 0x7Fu);

    /* MFX_IND_OBJ_BASE_ADDR_STATE (26 DWs) */
    xevdec_mfx_emit_ind_obj_base_addr(&bw, addrs->bsAddr, addrs->bsUpperBound, addrs->mocsIo);

    /* MFX_BSP_BUF_BASE_ADDR_STATE (10 DWs) */
    xevdec_mfx_bw_emit(&bw, XEVDEC_MFX_CMD_BSP_BUF_BASE_ADDR);
    xevdec_mfx_bw_emit_addr64(&bw, addrs->bsdMpcRowAddr);  /* DW1..2: BSD/MPC RowStore */
    xevdec_mfx_bw_emit(&bw, addrs->mocsScratch & 0x7Fu);   /* DW3 */
    xevdec_mfx_bw_emit_addr64(&bw, addrs->mprRowAddr);     /* DW4..5: MPR RowStore */
    xevdec_mfx_bw_emit(&bw, addrs->mocsScratch & 0x7Fu);   /* DW6 */
    xevdec_mfx_bw_emit_zeros(&bw, 2u);                     /* DW7..8: BitplaneRead unused */
    xevdec_mfx_bw_emit(&bw, addrs->mocsScratch & 0x7Fu);   /* DW9 */

    /* MFX_MPEG2_PIC_STATE (13 DWs on Gen8+/Xe-LPM+) */
    xevdec_mfx_bw_emit(&bw, XEVDEC_MFX_CMD_MPEG2_PIC_STATE);
    xevdec_mfx_bw_emit(&bw,
                       (((uint32_t)pic->fCode[1][1] & 0xFu) << 28) |
                       (((uint32_t)pic->fCode[1][0] & 0xFu) << 24) |
                       (((uint32_t)pic->fCode[0][1] & 0xFu) << 20) |
                       (((uint32_t)pic->fCode[0][0] & 0xFu) << 16) |
                       (((uint32_t)pic->intraDcPrecision & 3u) << 14) |
                       (((uint32_t)pic->pictureStructure & 3u) << 12) |
                       ((pic->topFieldFirst ? 1u : 0u) << 11) |
                       ((pic->framePredFrameDct ? 1u : 0u) << 10) |
                       ((pic->concealmentMv ? 1u : 0u) << 9) |
                       ((pic->qScaleType ? 1u : 0u) << 8) |
                       ((pic->intraVlcFormat ? 1u : 0u) << 7) |
                       ((pic->alternateScan ? 1u : 0u) << 6));
    xevdec_mfx_bw_emit(&bw,
                       (1u << 14) | /* LoadBitstreamPointerPerSlice = 1 */
                       (((uint32_t)pic->pictureCodingType & 3u) << 9));
    xevdec_mfx_bw_emit(&bw,
                       (1u << 31) | /* SliceConcealmentDisableBit = 1 */
                       (((pic->heightInMbs - 1u) & 0xFFu) << 16) |
                       ((pic->widthInMbs - 1u) & 0xFFu));
    /* DW4..DW12: 0 for VLD decode (encoder bitrate/rounding fields) */
    xevdec_mfx_bw_emit_zeros(&bw, 9u);

    /* MFX_QM_STATE: 0 = Intra, 1 = Non-Intra */
    xevdec_mfx_emit_qm_state(&bw, 0u, pic->intraQmRaster);
    xevdec_mfx_emit_qm_state(&bw, 1u, pic->nonIntraQmRaster);

    /* Per-slice MFD_MPEG2_BSD_OBJECT (5 DWs each) */
    for (uint32_t s = 0; s < pic->numSlices; s++) {
        const XeMfxMpeg2Slice *sl = &pic->slices[s];
        uint32_t byteSkip = sl->macroblockBitOffset >> 3;
        uint32_t bitOff = sl->macroblockBitOffset & 7u;
        uint32_t bsdLen = sl->sliceSize - byteSkip;
        uint32_t bsdStart = sl->startOffset + byteSkip;
        xevdec_mfx_bw_emit(&bw, XEVDEC_MFX_CMD_MPEG2_BSD_OBJECT);
        xevdec_mfx_bw_emit(&bw, bsdLen);
        xevdec_mfx_bw_emit(&bw, bsdStart & 0x1FFFFFFFu);
        xevdec_mfx_bw_emit(&bw,
                           ((uint32_t)sl->hpos << 24) |
                           ((uint32_t)sl->vpos << 16) |
                           ((uint32_t)sl->mbCount << 8) |
                           ((sl->isLastSlice ? 1u : 0u) << 5) |
                           ((sl->mbRowLastSlice ? 1u : 0u) << 4) |
                           ((sl->isLastSlice ? 1u : 0u) << 3) |
                           bitOff);
        xevdec_mfx_bw_emit(&bw,
                           (((uint32_t)sl->quantScaleCode & 0x1Fu) << 24) |
                           (((uint32_t)sl->nextVpos & 0x1FFu) << 8) |
                           ((uint32_t)sl->nextHpos & 0xFFu));
    }

    xevdec_mfx_emit_epilogue(&bw);
    return bw.overflow ? 0u : bw.count;
}

/* ============================================================================
 * PART 4: TILE4 DETILER & PLANAR-4:4:4 -> NV12 CONVERTER (PURE + SSE4.1 WC)
 * ============================================================================ */

/*
 * Intel Tile4 (4KB tile = 128 bytes wide x 32 rows tall):
 *   64 cells of 64 bytes each (4 rows x 16 bytes):
 *   cell_idx = ((y >> 3) << 4) | (((x >> 6) & 1) << 3) | (((y >> 2) & 1) << 2) | ((x >> 4) & 3)
 *   offset_in_tile = (cell_idx << 6) | ((y & 3) << 4) | (x & 15)
 *
 * Iterating tile-by-tile and cell 0..63 sequentially performs strictly linear 4KB streaming
 * reads from WC memory (saturating full Meteor Lake memory bandwidth).
 */
static inline size_t xevdec_mfx_tile4_offset(uint32_t xByte, uint32_t yRow, uint32_t pitchBytes) {
    uint32_t tilesPerRow = pitchBytes >> 7;
    uint32_t tileIdx = (yRow >> 5) * tilesPerRow + (xByte >> 7);
    uint32_t tx = xByte & 127u;
    uint32_t ty = yRow & 31u;
    uint32_t cell = ((ty >> 3) << 4) | (((tx >> 6) & 1u) << 3) |
                    (((ty >> 2) & 1u) << 2) | ((tx >> 4) & 3u);
    return ((size_t)tileIdx << 12) | ((size_t)cell << 6) | ((size_t)(ty & 3u) << 4) | (size_t)(tx & 15u);
}

static inline void xevdec_mfx_load16_wc(uint8_t dst16[16], const uint8_t *src16) {
#if defined(__x86_64__) && defined(__SSE4_1__)
    if (((uintptr_t)src16 & 15u) == 0u) {
        __m128i v = _mm_stream_load_si128((const __m128i *)(const void *)src16);
        _mm_storeu_si128((__m128i *)(void *)dst16, v);
        return;
    }
#endif
    memcpy(dst16, src16, 16u);
}

static inline void xevdec_mfx_detile4_plane(uint8_t *dst, size_t dstStride,
                                            const uint8_t *srcTile4, uint32_t srcPitchBytes,
                                            uint32_t widthBytes, uint32_t heightRows) {
    if (!dst || !srcTile4 || widthBytes == 0u || heightRows == 0u ||
        (srcPitchBytes & 127u) != 0u || dstStride < (size_t)widthBytes)
        return;

    const uint32_t tilesPerRow = srcPitchBytes >> 7;
    const uint32_t tileRows = (heightRows + 31u) >> 5;
    const uint32_t tileCols = (widthBytes + 127u) >> 7;

    for (uint32_t ty = 0; ty < tileRows; ty++) {
        const uint32_t baseY = ty << 5;
        for (uint32_t tx = 0; tx < tileCols; tx++) {
            const uint32_t baseX = tx << 7;
            const uint8_t *tilePtr = srcTile4 + (((size_t)ty * (size_t)tilesPerRow + (size_t)tx) << 12);

            /* Walk cells 0..63 in strictly sequential memory order for peak WC read throughput */
            for (uint32_t cell = 0; cell < 64u; cell++) {
                const uint32_t cellX = (((cell >> 3) & 1u) << 6) | ((cell & 3u) << 4);
                const uint32_t cellY = ((cell >> 4) << 3) | (((cell >> 2) & 1u) << 2);
                const uint32_t gx = baseX + cellX;
                const uint32_t gy = baseY + cellY;
                if (gx >= widthBytes || gy >= heightRows)
                    continue;
                const uint32_t copyW = (widthBytes - gx < 16u) ? (widthBytes - gx) : 16u;
                const uint32_t copyH = (heightRows - gy < 4u) ? (heightRows - gy) : 4u;
                const uint8_t *cellPtr = tilePtr + ((size_t)cell << 6);

                if (copyW == 16u) {
                    for (uint32_t r = 0; r < copyH; r++) {
                        xevdec_mfx_load16_wc(dst + (size_t)(gy + r) * dstStride + gx,
                                             cellPtr + ((size_t)r << 4));
                    }
                } else {
                    uint8_t tmp[16];
                    for (uint32_t r = 0; r < copyH; r++) {
                        xevdec_mfx_load16_wc(tmp, cellPtr + ((size_t)r << 4));
                        memcpy(dst + (size_t)(gy + r) * dstStride + gx, tmp, copyW);
                    }
                }
            }
        }
    }
}

/* Detile Tile4 planar U & V (4:4:4) and 2x2-average into interleaved NV12 UV plane */
static inline void xevdec_mfx_detile4_444_to_nv12_uv(uint8_t *dstUV, size_t strideUV,
                                                     const uint8_t *srcUTile4,
                                                     const uint8_t *srcVTile4,
                                                     uint32_t srcPitchBytes,
                                                     uint32_t width, uint32_t height) {
    if (!dstUV || !srcUTile4 || !srcVTile4 || width == 0u || height == 0u ||
        (srcPitchBytes & 127u) != 0u)
        return;
    const uint32_t uvW = (width + 1u) >> 1;
    if (strideUV < (size_t)uvW * 2u)
        return;

    const uint32_t tilesPerRow = srcPitchBytes >> 7;
    const uint32_t tileRows = (height + 31u) >> 5;
    const uint32_t tileCols = (width + 127u) >> 7;

    for (uint32_t ty = 0; ty < tileRows; ty++) {
        const uint32_t baseY = ty << 5;
        for (uint32_t tx = 0; tx < tileCols; tx++) {
            const uint32_t baseX = tx << 7;
            const size_t tileOff = ((size_t)ty * (size_t)tilesPerRow + (size_t)tx) << 12;
            const uint8_t *tileU = srcUTile4 + tileOff;
            const uint8_t *tileV = srcVTile4 + tileOff;

            for (uint32_t cell = 0; cell < 64u; cell++) {
                const uint32_t cellX = (((cell >> 3) & 1u) << 6) | ((cell & 3u) << 4);
                const uint32_t cellY = ((cell >> 4) << 3) | (((cell >> 2) & 1u) << 2);
                const uint32_t gx = baseX + cellX;
                const uint32_t gy = baseY + cellY;
                if (gx >= width || gy >= height)
                    continue;

                /* Each 16x4 cell yields up to 8x2 NV12 chroma pairs */
                uint8_t uBuf[64], vBuf[64];
                const uint8_t *cu = tileU + ((size_t)cell << 6);
                const uint8_t *cv = tileV + ((size_t)cell << 6);
                for (uint32_t r = 0; r < 4u; r++) {
                    xevdec_mfx_load16_wc(uBuf + r * 16u, cu + r * 16u);
                    xevdec_mfx_load16_wc(vBuf + r * 16u, cv + r * 16u);
                }

                for (uint32_t r = 0; r < 4u && (gy + r) < height; r += 2u) {
                    const uint32_t r1 = (gy + r + 1u < height) ? (r + 1u) : r;
                    uint8_t *drow = dstUV + (size_t)((gy + r) >> 1) * strideUV + (size_t)(gx >> 1) * 2u;
                    for (uint32_t c = 0; c < 16u && (gx + c) < width; c += 2u) {
                        const uint32_t c1 = (gx + c + 1u < width) ? (c + 1u) : c;
                        uint32_t uSum = (uint32_t)uBuf[r * 16u + c] + (uint32_t)uBuf[r * 16u + c1] +
                                        (uint32_t)uBuf[r1 * 16u + c] + (uint32_t)uBuf[r1 * 16u + c1] + 2u;
                        uint32_t vSum = (uint32_t)vBuf[r * 16u + c] + (uint32_t)vBuf[r * 16u + c1] +
                                        (uint32_t)vBuf[r1 * 16u + c] + (uint32_t)vBuf[r1 * 16u + c1] + 2u;
                        drow[c] = (uint8_t)(uSum >> 2);
                        drow[c + 1u] = (uint8_t)(vSum >> 2);
                    }
                }
            }
        }
    }
}

/* ============================================================================
 * PART 5: LIVE RUNTIME (XeGfx Darwin libdrm.2.dylib + i915 vcs0 submission)
 * ============================================================================ */

#ifdef XEVDEC_MFX_ENABLE_RUNTIME

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

/* Minimal self-contained Linux/XeGfx i915 DRM uAPI ABI (verified against mesa/include/drm-uapi) */
#define XEVDEC_DRM_IOCTL_BASE                 'd'
#define XEVDEC_DRM_COMMAND_BASE               0x40u

typedef struct { uint32_t handle; uint32_t pad; } XeDrmGemClose;
typedef struct { int32_t param; int *value; } XeDrmI915GetParam;
typedef struct { uint64_t size; uint32_t handle; uint32_t pad; } XeDrmI915GemCreate;
typedef struct { uint32_t handle; uint32_t pad; uint64_t offset; uint64_t flags; uint64_t extensions; } XeDrmI915GemMmapOffset;
typedef struct { uint32_t bo_handle; uint32_t flags; int64_t timeout_ns; } XeDrmI915GemWait;
typedef struct { uint32_t ctx_id; uint32_t pad; } XeDrmI915GemCtxCreate;
typedef struct { uint32_t ctx_id; uint32_t flags; uint64_t extensions; } XeDrmI915GemCtxCreateExt;
typedef struct { uint32_t ctx_id; uint32_t pad; } XeDrmI915GemCtxDestroy;
typedef struct { uint64_t next_extension; uint32_t name; uint32_t flags; uint32_t rsvd[4]; } XeI915UserExt;
typedef struct { uint32_t ctx_id; uint32_t size; uint64_t param; uint64_t value; } XeDrmI915GemCtxParam;
typedef struct { XeI915UserExt base; XeDrmI915GemCtxParam param; } XeDrmI915GemCtxCreateExtSetParam;
typedef struct { uint16_t engine_class; uint16_t engine_instance; } XeI915EngineCI;
typedef struct __attribute__((packed)) { uint64_t extensions; XeI915EngineCI engines[1]; } XeI915CtxParamEngines1;

typedef struct {
    uint32_t handle;
    uint32_t relocation_count;
    uint64_t relocs_ptr;
    uint64_t alignment;
    uint64_t offset;
    uint64_t flags;
    uint64_t rsvd1;
    uint64_t rsvd2;
} XeDrmI915ExecObj2;

typedef struct {
    uint64_t buffers_ptr;
    uint32_t buffer_count;
    uint32_t batch_start_offset;
    uint32_t batch_len;
    uint32_t DR1;
    uint32_t DR4;
    uint32_t num_cliprects;
    uint64_t cliprects_ptr;
    uint64_t flags;
    uint64_t rsvd1;
    uint64_t rsvd2;
} XeDrmI915ExecBuf2;

#define XEVDEC_DRM_IOCTL_GEM_CLOSE              _IOW(XEVDEC_DRM_IOCTL_BASE, 0x09u, XeDrmGemClose)
#define XEVDEC_DRM_IOCTL_I915_GETPARAM          _IOWR(XEVDEC_DRM_IOCTL_BASE, XEVDEC_DRM_COMMAND_BASE + 0x06u, XeDrmI915GetParam)
#define XEVDEC_DRM_IOCTL_I915_GEM_CREATE        _IOWR(XEVDEC_DRM_IOCTL_BASE, XEVDEC_DRM_COMMAND_BASE + 0x1Bu, XeDrmI915GemCreate)
#define XEVDEC_DRM_IOCTL_I915_GEM_MMAP_OFFSET   _IOWR(XEVDEC_DRM_IOCTL_BASE, XEVDEC_DRM_COMMAND_BASE + 0x24u, XeDrmI915GemMmapOffset)
#define XEVDEC_DRM_IOCTL_I915_GEM_EXECBUFFER2   _IOW(XEVDEC_DRM_IOCTL_BASE,  XEVDEC_DRM_COMMAND_BASE + 0x29u, XeDrmI915ExecBuf2)
#define XEVDEC_DRM_IOCTL_I915_GEM_WAIT          _IOWR(XEVDEC_DRM_IOCTL_BASE, XEVDEC_DRM_COMMAND_BASE + 0x2Cu, XeDrmI915GemWait)
#define XEVDEC_DRM_IOCTL_I915_GEM_CTX_CREATE    _IOWR(XEVDEC_DRM_IOCTL_BASE, XEVDEC_DRM_COMMAND_BASE + 0x2Du, XeDrmI915GemCtxCreate)
#define XEVDEC_DRM_IOCTL_I915_GEM_CTX_CREATE_EX _IOWR(XEVDEC_DRM_IOCTL_BASE, XEVDEC_DRM_COMMAND_BASE + 0x2Du, XeDrmI915GemCtxCreateExt)
#define XEVDEC_DRM_IOCTL_I915_GEM_CTX_DESTROY   _IOW(XEVDEC_DRM_IOCTL_BASE,  XEVDEC_DRM_COMMAND_BASE + 0x2Eu, XeDrmI915GemCtxDestroy)

#define XEVDEC_I915_PARAM_CHIPSET_ID            4
#define XEVDEC_I915_MMAP_OFFSET_WC              1u
#define XEVDEC_I915_MMAP_OFFSET_WB              2u
#define XEVDEC_I915_ENGINE_CLASS_VIDEO          2u
#define XEVDEC_I915_CTX_CREATE_USE_EXT          (1u << 0)
#define XEVDEC_I915_CTX_EXT_SETPARAM            0u
#define XEVDEC_I915_CTX_PARAM_RECOVERABLE       0x8u
#define XEVDEC_I915_CTX_PARAM_ENGINES           0xAu

#define XEVDEC_EXEC_OBJ_WRITE                   (1ULL << 2)
#define XEVDEC_EXEC_OBJ_48B                     (1ULL << 3)
#define XEVDEC_EXEC_OBJ_PINNED                  (1ULL << 4)
#define XEVDEC_I915_EXEC_BSD_RING1              ((2ULL << 0) | (1ULL << 13))
#define XEVDEC_I915_EXEC_NO_RELOC               (1ULL << 11)
#define XEVDEC_I915_EXEC_HANDLE_LUT             (1ULL << 12)

typedef int   (*XeDrmOpenFn)(const char *path, int flags);
typedef int   (*XeDrmCloseFn)(int fd);
typedef int   (*XeDrmIoctlFn)(int fd, unsigned long request, void *arg);
typedef void *(*XeDrmNmxMmapFn)(size_t length, int prot, int flags, int fd, off_t offset);
typedef int   (*XeDrmNmxMunmapFn)(void *addr, size_t length);

typedef struct XeMfxGemBo {
    uint32_t handle;
    uint64_t size;
    uint64_t gpuAddr;
    void    *map;
    bool     isWc;
} XeMfxGemBo;

typedef struct XeMfxMpeg2DpbSlot {
    XeMfxGemBo bo;
    bool       valid;
    uint32_t   width;
    uint32_t   height;
    void      *opaque;
    int64_t    pts;
} XeMfxMpeg2DpbSlot;

typedef struct XeMfxHwStats {
    uint64_t jpegFrames;
    uint64_t jpegFallbacks;
    uint64_t mpeg2Frames;
    uint64_t mpeg2Fallbacks;
    uint64_t gpuSubmits;
    uint64_t gpuErrors;
} XeMfxHwStats;

typedef struct XeMfxHwContext {
    bool              initialized;
    pthread_mutex_t   lock;

    void             *drmLib;
    XeDrmOpenFn       fnOpen;
    XeDrmCloseFn      fnClose;
    XeDrmIoctlFn      fnIoctl;
    XeDrmNmxMmapFn    fnMmap;
    XeDrmNmxMunmapFn  fnMunmap;

    int               drmFd;
    int               chipsetId;
    uint32_t          ctxId;
    uint64_t          execFlags;
    uint64_t          nextGpuVa;

    /* Reusable GEM BOs (zero per-frame alloc in steady state) */
    XeMfxGemBo        batchBo;
    XeMfxGemBo        bsBo;
    XeMfxGemBo        jpegSurfBo;

    /* MPEG-2 persistent sequence state + 3-slot DPB + rowstore scratch BOs */
    XeMfxMpeg2SeqState mpeg2Seq;
    XeMfxMpeg2DpbSlot  mpeg2Dpb[3];
    XeMfxSurfaceLayout mpeg2Layout;
    int                mpeg2FwdSlot;  /* Older ref (displayed upon next I/P) */
    int                mpeg2BwdSlot;  /* Newer ref (held for reorder / B-ref) */
    uint32_t           mpeg2RowMbs;
    XeMfxGemBo         mpeg2IntraRowBo;
    XeMfxGemBo         mpeg2DeblockRowBo;
    XeMfxGemBo         mpeg2BsdMpcRowBo;
    XeMfxGemBo         mpeg2MprRowBo;

    XeMfxHwStats       stats;
} XeMfxHwContext;

static inline void xevdec_mfx_clflush_range(const void *ptr, size_t len) {
#if defined(__x86_64__)
    if (!ptr || len == 0u) return;
    const uintptr_t start = (uintptr_t)ptr & ~(uintptr_t)63u;
    const uintptr_t end = (uintptr_t)ptr + len;
    _mm_mfence();
    for (uintptr_t p = start; p < end; p += 64u) {
        _mm_clflush((const void *)p);
    }
    _mm_mfence();
#else
    (void)ptr; (void)len;
#endif
}

static inline int xevdec_mfx_ioctl(const XeMfxHwContext *ctx, unsigned long req, void *arg) {
    int ret;
    do {
        ret = ctx->fnIoctl(ctx->drmFd, req, arg);
    } while (ret == -1 && (errno == EINTR || errno == EAGAIN));
    return ret;
}

static inline void xevdec_mfx_bo_free(XeMfxHwContext *ctx, XeMfxGemBo *bo) {
    if (!ctx || !bo) return;
    if (bo->map && bo->map != MAP_FAILED) {
        if (ctx->fnMunmap)
            ctx->fnMunmap(bo->map, (size_t)bo->size);
        else
            munmap(bo->map, (size_t)bo->size);
    }
    if (bo->handle != 0u && ctx->drmFd >= 0 && ctx->fnIoctl) {
        XeDrmGemClose cl = { .handle = bo->handle, .pad = 0u };
        xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_GEM_CLOSE, &cl);
    }
    memset(bo, 0, sizeof(*bo));
}

static inline bool xevdec_mfx_bo_alloc(XeMfxHwContext *ctx, XeMfxGemBo *bo,
                                       uint64_t reqSize, bool mapCpu) {
    if (!ctx || !bo || reqSize == 0u)
        return false;
    uint64_t size = xevdec_mfx_align_up_u64(reqSize, 4096u);
    if (bo->handle != 0u && bo->size >= size && (!mapCpu || bo->map != NULL))
        return true;

    xevdec_mfx_bo_free(ctx, bo);

    XeDrmI915GemCreate cr = { .size = size, .handle = 0u, .pad = 0u };
    if (xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_I915_GEM_CREATE, &cr) != 0 || cr.handle == 0u)
        return false;

    uint64_t va = xevdec_mfx_align_up_u64(ctx->nextGpuVa, 65536u);
    uint64_t allocSpan = xevdec_mfx_align_up_u64(cr.size, 65536u);
    if (va + allocSpan > (1ULL << 47)) {
        XeDrmGemClose cl = { .handle = cr.handle, .pad = 0u };
        xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_GEM_CLOSE, &cl);
        return false;
    }

    void *ptr = NULL;
    bool isWc = false;
    if (mapCpu) {
        XeDrmI915GemMmapOffset mo = {
            .handle = cr.handle, .pad = 0u, .offset = 0u,
            .flags = XEVDEC_I915_MMAP_OFFSET_WC, .extensions = 0u
        };
        if (xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_I915_GEM_MMAP_OFFSET, &mo) == 0) {
            isWc = true;
        } else {
            mo.flags = XEVDEC_I915_MMAP_OFFSET_WB;
            if (xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_I915_GEM_MMAP_OFFSET, &mo) != 0) {
                XeDrmGemClose cl = { .handle = cr.handle, .pad = 0u };
                xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_GEM_CLOSE, &cl);
                return false;
            }
        }
        if (ctx->fnMmap)
            ptr = ctx->fnMmap((size_t)cr.size, PROT_READ | PROT_WRITE, MAP_SHARED, ctx->drmFd, (off_t)mo.offset);
        else
            ptr = mmap(NULL, (size_t)cr.size, PROT_READ | PROT_WRITE, MAP_SHARED, ctx->drmFd, (off_t)mo.offset);
        if (!ptr || ptr == MAP_FAILED) {
            XeDrmGemClose cl = { .handle = cr.handle, .pad = 0u };
            xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_GEM_CLOSE, &cl);
            return false;
        }
    }

    ctx->nextGpuVa = va + allocSpan;
    bo->handle = cr.handle;
    bo->size = cr.size;
    bo->gpuAddr = va;
    bo->map = ptr;
    bo->isWc = isWc;
    return true;
}

static inline bool xevdec_mfx_submit_and_wait(XeMfxHwContext *ctx,
                                              XeDrmI915ExecObj2 *objs, uint32_t objCount,
                                              size_t batchDws) {
    if (!ctx || !objs || objCount == 0u || batchDws == 0u)
        return false;

    /* Flush CPU caches for batch buffer before VCS reads it (MTL has no LLC) */
    xevdec_mfx_clflush_range(ctx->batchBo.map, batchDws * sizeof(uint32_t));

    XeDrmI915ExecBuf2 eb;
    memset(&eb, 0, sizeof(eb));
    eb.buffers_ptr = (uint64_t)(uintptr_t)objs;
    eb.buffer_count = objCount;
    eb.batch_start_offset = 0u;
    eb.batch_len = (uint32_t)(batchDws * sizeof(uint32_t));
    eb.flags = XEVDEC_I915_EXEC_NO_RELOC | XEVDEC_I915_EXEC_HANDLE_LUT | ctx->execFlags;
    eb.rsvd1 = ctx->ctxId;

    if (xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_I915_GEM_EXECBUFFER2, &eb) != 0) {
        ctx->stats.gpuErrors++;
        return false;
    }
    ctx->stats.gpuSubmits++;

    /* Wait up to 2 seconds on the batch BO so we never deadlock */
    XeDrmI915GemWait wt = {
        .bo_handle = ctx->batchBo.handle,
        .flags = 0u,
        .timeout_ns = 2000000000LL,
    };
    if (xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_I915_GEM_WAIT, &wt) != 0) {
        ctx->stats.gpuErrors++;
        return false;
    }
    return true;
}

static inline void xevdec_mfx_reset_dpb_locked(XeMfxHwContext *ctx) {
    for (int i = 0; i < 3; i++) {
        ctx->mpeg2Dpb[i].valid = false;
        ctx->mpeg2Dpb[i].opaque = NULL;
        ctx->mpeg2Dpb[i].pts = 0;
    }
    ctx->mpeg2FwdSlot = -1;
    ctx->mpeg2BwdSlot = -1;
}

static inline void xevdec_mfx_reset_dpb(XeMfxHwContext *ctx) {
    if (!ctx || !ctx->initialized) return;
    pthread_mutex_lock(&ctx->lock);
    xevdec_mfx_reset_dpb_locked(ctx);
    pthread_mutex_unlock(&ctx->lock);
}

static inline void xevdec_mfx_get_stats(const XeMfxHwContext *ctx, XeMfxHwStats *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    if (!ctx || !ctx->initialized) return;
    *out = ctx->stats;
}

static inline bool xevdec_mfx_init(XeMfxHwContext *ctx) {
    if (!ctx) return false;
    memset(ctx, 0, sizeof(*ctx));
    ctx->drmFd = -1;
    ctx->mpeg2FwdSlot = -1;
    ctx->mpeg2BwdSlot = -1;
    ctx->nextGpuVa = 0x0000000010000000ULL; /* 256 MiB PPGTT base */
    xevdec_mfx_mpeg2_seq_reset(&ctx->mpeg2Seq);

    if (pthread_mutex_init(&ctx->lock, NULL) != 0)
        return false;

    const char *drmPath = getenv("XEVDEC_LIBDRM_PATH");
    if (!drmPath || !drmPath[0])
        drmPath = "/Library/GPUBundles/nvmtl/libdrm.2.dylib";

    ctx->drmLib = dlopen(drmPath, RTLD_LAZY | RTLD_LOCAL);
    if (!ctx->drmLib)
        goto fail;

    ctx->fnOpen   = (XeDrmOpenFn)dlsym(ctx->drmLib, "drmXeGfxOpen");
    ctx->fnClose  = (XeDrmCloseFn)dlsym(ctx->drmLib, "drmXeGfxClose");
    ctx->fnIoctl  = (XeDrmIoctlFn)dlsym(ctx->drmLib, "drmIoctl");
    ctx->fnMmap   = (XeDrmNmxMmapFn)dlsym(ctx->drmLib, "drmNmxMmap");
    ctx->fnMunmap = (XeDrmNmxMunmapFn)dlsym(ctx->drmLib, "drmNmxMunmap");
    if (!ctx->fnOpen || !ctx->fnIoctl)
        goto fail;

    ctx->drmFd = ctx->fnOpen("/dev/dri/renderD128", O_RDWR | O_CLOEXEC);
    if (ctx->drmFd < 0)
        goto fail;

    int devId = 0;
    XeDrmI915GetParam gp = { .param = XEVDEC_I915_PARAM_CHIPSET_ID, .value = &devId };
    if (xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_I915_GETPARAM, &gp) != 0 || devId <= 0)
        goto fail;
    ctx->chipsetId = devId;

    /* Create dedicated vcs0 (I915_ENGINE_CLASS_VIDEO, instance 0) GEM context */
    XeI915CtxParamEngines1 eng;
    memset(&eng, 0, sizeof(eng));
    eng.engines[0].engine_class = XEVDEC_I915_ENGINE_CLASS_VIDEO;
    eng.engines[0].engine_instance = 0u;

    XeDrmI915GemCtxCreateExtSetParam setRecov;
    memset(&setRecov, 0, sizeof(setRecov));
    setRecov.base.name = XEVDEC_I915_CTX_EXT_SETPARAM;
    setRecov.param.param = XEVDEC_I915_CTX_PARAM_RECOVERABLE;
    setRecov.param.value = 0u;

    XeDrmI915GemCtxCreateExtSetParam setEng;
    memset(&setEng, 0, sizeof(setEng));
    setEng.base.next_extension = (uint64_t)(uintptr_t)&setRecov.base;
    setEng.base.name = XEVDEC_I915_CTX_EXT_SETPARAM;
    setEng.param.param = XEVDEC_I915_CTX_PARAM_ENGINES;
    setEng.param.size = (uint32_t)sizeof(eng);
    setEng.param.value = (uint64_t)(uintptr_t)&eng;

    XeDrmI915GemCtxCreateExt cext;
    memset(&cext, 0, sizeof(cext));
    cext.flags = XEVDEC_I915_CTX_CREATE_USE_EXT;
    cext.extensions = (uint64_t)(uintptr_t)&setEng.base;

    if (xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_I915_GEM_CTX_CREATE_EX, &cext) == 0 && cext.ctx_id != 0u) {
        ctx->ctxId = cext.ctx_id;
        ctx->execFlags = 0u; /* Index 0 = vcs0 */
    } else {
        XeDrmI915GemCtxCreate cc = { .ctx_id = 0u, .pad = 0u };
        if (xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_I915_GEM_CTX_CREATE, &cc) != 0 || cc.ctx_id == 0u)
            goto fail;
        ctx->ctxId = cc.ctx_id;
        ctx->execFlags = XEVDEC_I915_EXEC_BSD_RING1;
    }

    /* Pre-allocate 64 KB command batch buffer & 2 MB bitstream buffer */
    if (!xevdec_mfx_bo_alloc(ctx, &ctx->batchBo, 65536u, true) ||
        !xevdec_mfx_bo_alloc(ctx, &ctx->bsBo, 2u * 1024u * 1024u, true))
        goto fail;

    ctx->initialized = true;
    return true;

fail:
    xevdec_mfx_bo_free(ctx, &ctx->batchBo);
    xevdec_mfx_bo_free(ctx, &ctx->bsBo);
    if (ctx->ctxId != 0u && ctx->drmFd >= 0 && ctx->fnIoctl) {
        XeDrmI915GemCtxDestroy cd = { .ctx_id = ctx->ctxId, .pad = 0u };
        xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_I915_GEM_CTX_DESTROY, &cd);
        ctx->ctxId = 0u;
    }
    if (ctx->drmFd >= 0) {
        if (ctx->fnClose) ctx->fnClose(ctx->drmFd);
        else close(ctx->drmFd);
        ctx->drmFd = -1;
    }
    if (ctx->drmLib) {
        dlclose(ctx->drmLib);
        ctx->drmLib = NULL;
    }
    pthread_mutex_destroy(&ctx->lock);
    return false;
}

static inline void xevdec_mfx_destroy(XeMfxHwContext *ctx) {
    if (!ctx || !ctx->initialized) return;
    pthread_mutex_lock(&ctx->lock);
    xevdec_mfx_bo_free(ctx, &ctx->batchBo);
    xevdec_mfx_bo_free(ctx, &ctx->bsBo);
    xevdec_mfx_bo_free(ctx, &ctx->jpegSurfBo);
    for (int i = 0; i < 3; i++)
        xevdec_mfx_bo_free(ctx, &ctx->mpeg2Dpb[i].bo);
    xevdec_mfx_bo_free(ctx, &ctx->mpeg2IntraRowBo);
    xevdec_mfx_bo_free(ctx, &ctx->mpeg2DeblockRowBo);
    xevdec_mfx_bo_free(ctx, &ctx->mpeg2BsdMpcRowBo);
    xevdec_mfx_bo_free(ctx, &ctx->mpeg2MprRowBo);
    if (ctx->ctxId != 0u && ctx->drmFd >= 0 && ctx->fnIoctl) {
        XeDrmI915GemCtxDestroy cd = { .ctx_id = ctx->ctxId, .pad = 0u };
        xevdec_mfx_ioctl(ctx, XEVDEC_DRM_IOCTL_I915_GEM_CTX_DESTROY, &cd);
        ctx->ctxId = 0u;
    }
    if (ctx->drmFd >= 0) {
        if (ctx->fnClose) ctx->fnClose(ctx->drmFd);
        else close(ctx->drmFd);
        ctx->drmFd = -1;
    }
    if (ctx->drmLib) {
        dlclose(ctx->drmLib);
        ctx->drmLib = NULL;
    }
    ctx->initialized = false;
    pthread_mutex_unlock(&ctx->lock);
    pthread_mutex_destroy(&ctx->lock);
}

/* ---- Live Hardware JPEG / MJPEG Decode (SS_JPEG on vcs0) ---- */

static inline bool xevdec_mfx_decode_jpeg(XeMfxHwContext *ctx,
                                          const uint8_t *data, size_t len,
                                          uint8_t *dstY, size_t strideY,
                                          uint8_t *dstUV, size_t strideUV,
                                          int *outW, int *outH, bool *outFullRange) {
    if (!ctx || !ctx->initialized || !data || len < 4u || !dstY || !dstUV)
        return false;

    XeMfxJpegFrame jf;
    if (!xevdec_mfx_parse_jpeg(data, len, &jf)) {
        pthread_mutex_lock(&ctx->lock);
        ctx->stats.jpegFallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    const uint32_t uvW = (jf.width + 1u) >> 1;
    const uint32_t uvH = (jf.height + 1u) >> 1;
    if (strideY < (size_t)jf.width || strideUV < (size_t)uvW * 2u) {
        pthread_mutex_lock(&ctx->lock);
        ctx->stats.jpegFallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    const bool isMono = (jf.numComponents == 1u);
    const bool is3Plane = (jf.outputFormatYuv == XEVDEC_MFX_JPEG_OUT_PLANAR && !isMono);
    XeMfxSurfaceLayout surf;
    if (!xevdec_mfx_calc_surface_layout(jf.alignedWidth, jf.alignedHeight, is3Plane, isMono, &surf)) {
        pthread_mutex_lock(&ctx->lock);
        ctx->stats.jpegFallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    pthread_mutex_lock(&ctx->lock);

    /* Ensure bitstream & surface BOs are large enough (pad scan data by 64 zero bytes) */
    uint64_t needBs = xevdec_mfx_align_up_u64((uint64_t)jf.scanDataLen + 64u, 4096u);
    if (!xevdec_mfx_bo_alloc(ctx, &ctx->bsBo, needBs, true) ||
        !xevdec_mfx_bo_alloc(ctx, &ctx->jpegSurfBo, surf.totalBytes, true)) {
        ctx->stats.jpegFallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    /* Upload entropy scan data + 64B zero tail to bitstream BO */
    uint8_t *bsDst = (uint8_t *)ctx->bsBo.map;
    memcpy(bsDst, data + jf.scanDataOffset, jf.scanDataLen);
    memset(bsDst + jf.scanDataLen, 0, 64u);
    xevdec_mfx_clflush_range(bsDst, jf.scanDataLen + 64u);

    XeMfxJpegBatchAddrs addrs = {
        .dstSurfAddr  = ctx->jpegSurfBo.gpuAddr,
        .bsAddr       = ctx->bsBo.gpuAddr,
        .bsUpperBound = ctx->bsBo.gpuAddr + ctx->bsBo.size,
        .mocsIo       = XEVDEC_MFX_MTL_MOCS_UC,
        .tileMode     = XEVDEC_MFX_TILEMODE_TILE4,
    };

    size_t batchDws = xevdec_mfx_pack_jpeg_batch(&jf, &surf, &addrs,
                                                 (uint32_t *)ctx->batchBo.map,
                                                 (size_t)(ctx->batchBo.size / sizeof(uint32_t)));
    if (batchDws == 0u) {
        ctx->stats.jpegFallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    /* Execbuffer2 object list: batch BO MUST be last */
    XeDrmI915ExecObj2 objs[3];
    memset(objs, 0, sizeof(objs));
    objs[0].handle = ctx->bsBo.handle;
    objs[0].offset = ctx->bsBo.gpuAddr;
    objs[0].flags  = XEVDEC_EXEC_OBJ_PINNED | XEVDEC_EXEC_OBJ_48B;

    objs[1].handle = ctx->jpegSurfBo.handle;
    objs[1].offset = ctx->jpegSurfBo.gpuAddr;
    objs[1].flags  = XEVDEC_EXEC_OBJ_PINNED | XEVDEC_EXEC_OBJ_48B | XEVDEC_EXEC_OBJ_WRITE;

    objs[2].handle = ctx->batchBo.handle;
    objs[2].offset = ctx->batchBo.gpuAddr;
    objs[2].flags  = XEVDEC_EXEC_OBJ_PINNED | XEVDEC_EXEC_OBJ_48B;

    if (!xevdec_mfx_submit_and_wait(ctx, objs, 3u, batchDws)) {
        ctx->stats.jpegFallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    /* If surface BO happened to be WB-mapped, invalidate CPU cache lines before readback */
    if (!ctx->jpegSurfBo.isWc)
        xevdec_mfx_clflush_range(ctx->jpegSurfBo.map, (size_t)surf.totalBytes);

    const uint8_t *surfBase = (const uint8_t *)ctx->jpegSurfBo.map;
    /* Detile Y plane directly into dstY */
    xevdec_mfx_detile4_plane(dstY, strideY, surfBase, surf.pitch, jf.width, jf.height);

    if (isMono) {
        for (uint32_t y = 0; y < uvH; y++)
            memset(dstUV + (size_t)y * strideUV, 0x80, (size_t)uvW * 2u);
    } else if (is3Plane) {
        const uint8_t *uPlane = surfBase + (size_t)surf.yOffsetUCb * (size_t)surf.pitch;
        const uint8_t *vPlane = surfBase + (size_t)surf.yOffsetVCr * (size_t)surf.pitch;
        xevdec_mfx_detile4_444_to_nv12_uv(dstUV, strideUV, uPlane, vPlane, surf.pitch, jf.width, jf.height);
    } else {
        /* Hardware wrote NV12 UV directly into Tile4 UV plane */
        const uint8_t *uvPlane = surfBase + (size_t)surf.yOffsetUCb * (size_t)surf.pitch;
        xevdec_mfx_detile4_plane(dstUV, strideUV, uvPlane, surf.pitch, uvW * 2u, uvH);
    }

    ctx->stats.jpegFrames++;
    pthread_mutex_unlock(&ctx->lock);

    if (outW) *outW = (int)jf.width;
    if (outH) *outH = (int)jf.height;
    if (outFullRange) *outFullRange = jf.fullRange;
    return true;
}

/* ---- Live Hardware MPEG-2 Decode (SS_MPEG2 on vcs0 with 3-slot DPB & I/P reorder) ---- */

static inline bool xevdec_mfx_mpeg2_set_extradata(XeMfxHwContext *ctx,
                                                  const uint8_t *extradata, size_t len) {
    if (!ctx || !ctx->initialized || !extradata || len < 4u)
        return false;
    pthread_mutex_lock(&ctx->lock);
    bool ok = xevdec_mfx_mpeg2_parse_headers_only(&ctx->mpeg2Seq, extradata, len);
    pthread_mutex_unlock(&ctx->lock);
    return ok;
}

static inline bool xevdec_mfx_mpeg2_held_dimensions(XeMfxHwContext *ctx,
                                                    int *outW, int *outH) {
    if (!ctx || !ctx->initialized)
        return false;
    pthread_mutex_lock(&ctx->lock);
    int slot = ctx->mpeg2BwdSlot;
    bool hasHeld = (slot >= 0 && ctx->mpeg2Dpb[slot].valid && !ctx->mpeg2Seq.lowDelay);
    if (hasHeld) {
        if (outW) *outW = (int)ctx->mpeg2Dpb[slot].width;
        if (outH) *outH = (int)ctx->mpeg2Dpb[slot].height;
    }
    pthread_mutex_unlock(&ctx->lock);
    return hasHeld;
}

static inline bool xevdec_mfx_mpeg2_peek_dimensions(XeMfxHwContext *ctx,
                                                    const uint8_t *data, size_t len,
                                                    int *outW, int *outH) {
    if (!ctx || !ctx->initialized)
        return false;
    pthread_mutex_lock(&ctx->lock);
    XeMfxMpeg2SeqState tmp = ctx->mpeg2Seq;
    if (data && len >= 4u)
        xevdec_mfx_mpeg2_parse_headers_only(&tmp, data, len);
    bool ok = tmp.hasSeqHdr && tmp.hasSeqExt && tmp.chromaFormat == 1u &&
              tmp.width >= 16u && tmp.height >= 16u &&
              tmp.width <= XEVDEC_MFX_MPEG2_MAX_DIM && tmp.height <= XEVDEC_MFX_MPEG2_MAX_DIM;
    if (ok) {
        if (outW) *outW = (int)tmp.width;
        if (outH) *outH = (int)tmp.height;
    }
    pthread_mutex_unlock(&ctx->lock);
    return ok;
}

static inline bool xevdec_mfx_mpeg2_ensure_resources_locked(XeMfxHwContext *ctx,
                                                            uint32_t width, uint32_t height,
                                                            uint32_t widthInMbs) {
    XeMfxSurfaceLayout lay;
    uint32_t codedW = xevdec_mfx_align_up_u32(width, 16u);
    uint32_t codedH = xevdec_mfx_align_up_u32(height, 16u);
    if (!xevdec_mfx_calc_surface_layout(codedW, codedH, false, false, &lay))
        return false;

    bool layoutChanged = (ctx->mpeg2Layout.width != lay.width ||
                          ctx->mpeg2Layout.height != lay.height ||
                          ctx->mpeg2Layout.pitch != lay.pitch);
    if (layoutChanged)
        xevdec_mfx_reset_dpb_locked(ctx);

    for (int i = 0; i < 3; i++) {
        if (!xevdec_mfx_bo_alloc(ctx, &ctx->mpeg2Dpb[i].bo, lay.totalBytes, true))
            return false;
    }
    ctx->mpeg2Layout = lay;

    if (ctx->mpeg2RowMbs < widthInMbs) {
        uint64_t intraSz   = xevdec_mfx_align_up_u64((uint64_t)widthInMbs * 64u, 4096u);
        uint64_t deblockSz = xevdec_mfx_align_up_u64((uint64_t)widthInMbs * 64u * 7u, 4096u);
        uint64_t bsdMpcSz  = xevdec_mfx_align_up_u64((uint64_t)widthInMbs * 64u * 2u, 4096u);
        uint64_t mprSz     = xevdec_mfx_align_up_u64((uint64_t)widthInMbs * 64u * 2u, 4096u);
        if (!xevdec_mfx_bo_alloc(ctx, &ctx->mpeg2IntraRowBo, intraSz, false) ||
            !xevdec_mfx_bo_alloc(ctx, &ctx->mpeg2DeblockRowBo, deblockSz, false) ||
            !xevdec_mfx_bo_alloc(ctx, &ctx->mpeg2BsdMpcRowBo, bsdMpcSz, false) ||
            !xevdec_mfx_bo_alloc(ctx, &ctx->mpeg2MprRowBo, mprSz, false))
            return false;
        ctx->mpeg2RowMbs = widthInMbs;
    }
    return true;
}

static inline void xevdec_mfx_mpeg2_readout_slot_locked(const XeMfxHwContext *ctx, int slotIdx,
                                                        uint8_t *dstY, size_t strideY,
                                                        uint8_t *dstUV, size_t strideUV) {
    const XeMfxMpeg2DpbSlot *sl = &ctx->mpeg2Dpb[slotIdx];
    const XeMfxSurfaceLayout *lay = &ctx->mpeg2Layout;
    if (!sl->bo.isWc)
        xevdec_mfx_clflush_range(sl->bo.map, (size_t)lay->totalBytes);
    const uint8_t *base = (const uint8_t *)sl->bo.map;
    xevdec_mfx_detile4_plane(dstY, strideY, base, lay->pitch, sl->width, sl->height);
    const uint32_t uvW = (sl->width + 1u) >> 1;
    const uint32_t uvH = (sl->height + 1u) >> 1;
    const uint8_t *uvBase = base + (size_t)lay->yOffsetUCb * (size_t)lay->pitch;
    xevdec_mfx_detile4_plane(dstUV, strideUV, uvBase, lay->pitch, uvW * 2u, uvH);
}

/*
 * Decode one MPEG-2 access unit on vcs0 with display-order I/P/B reordering:
 *   - On I/P frames (when low_delay == 0): holds the newly decoded I/P frame in DPB as the
 *     backward reference and emits the PREVIOUS held reference frame (if any) in dstY/dstUV
 *     with *outEmitFrame = true and its original *outOpaque / *outPts. Call
 *     xevdec_mfx_flush_mpeg2() at end-of-stream to drain the final held reference frame.
 *   - On I/P frames when low_delay == 1: emits immediately (*outEmitFrame = true).
 *   - On B frames: decodes against (fwdRef, bwdRef) and emits immediately (*outEmitFrame = true).
 *   - On unsupported streams (field pictures, 4:2:2, >2048px, missing ref, corrupt bitstream):
 *     returns false cleanly so caller falls back to libavcodec.
 */
static inline bool xevdec_mfx_decode_mpeg2_ex(XeMfxHwContext *ctx,
                                              const uint8_t *data, size_t len,
                                              void *inOpaque, int64_t inPts,
                                              uint8_t *dstY, size_t strideY,
                                              uint8_t *dstUV, size_t strideUV,
                                              int *outW, int *outH,
                                              bool *outEmitFrame,
                                              void **outOpaque, int64_t *outPts) {
    if (outEmitFrame) *outEmitFrame = false;
    if (outOpaque) *outOpaque = NULL;
    if (outPts) *outPts = 0;
    if (!ctx || !ctx->initialized || !data || len < 8u || !dstY || !dstUV)
        return false;

    pthread_mutex_lock(&ctx->lock);

    XeMfxMpeg2Pic pic;
    if (!xevdec_mfx_parse_mpeg2(&ctx->mpeg2Seq, data, len, &pic)) {
        ctx->stats.mpeg2Fallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    uint32_t emitChkW = pic.width;
    if (pic.pictureCodingType != 3u && !pic.lowDelay &&
        ctx->mpeg2BwdSlot >= 0 && ctx->mpeg2Dpb[ctx->mpeg2BwdSlot].valid) {
        emitChkW = ctx->mpeg2Dpb[ctx->mpeg2BwdSlot].width;
    }
    const uint32_t emitChkUvW = (emitChkW + 1u) >> 1;
    if (strideY < (size_t)emitChkW || strideUV < (size_t)emitChkUvW * 2u) {
        ctx->stats.mpeg2Fallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    if (!xevdec_mfx_mpeg2_ensure_resources_locked(ctx, pic.width, pic.height, pic.widthInMbs)) {
        ctx->stats.mpeg2Fallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    /* Validate reference availability and pick DPB destination & reference slots */
    int dstSlot = -1;
    int fwdSlot = -1;
    int bwdSlot = -1;
    int emitSlot = -1;

    if (pic.pictureCodingType == 1u) { /* I-picture */
        /* Pick a slot distinct from current bwdSlot (which we will emit before overwriting) */
        for (int i = 0; i < 3; i++) {
            if (i != ctx->mpeg2BwdSlot) { dstSlot = i; break; }
        }
        emitSlot = ctx->mpeg2BwdSlot;
    } else if (pic.pictureCodingType == 2u) { /* P-picture */
        if (ctx->mpeg2BwdSlot < 0 || !ctx->mpeg2Dpb[ctx->mpeg2BwdSlot].valid) {
            ctx->stats.mpeg2Fallbacks++;
            pthread_mutex_unlock(&ctx->lock);
            return false; /* Missing forward reference */
        }
        fwdSlot = ctx->mpeg2BwdSlot;
        for (int i = 0; i < 3; i++) {
            if (i != fwdSlot) { dstSlot = i; break; }
        }
        emitSlot = fwdSlot;
    } else { /* B-picture */
        if (ctx->mpeg2FwdSlot < 0 || ctx->mpeg2BwdSlot < 0 ||
            !ctx->mpeg2Dpb[ctx->mpeg2FwdSlot].valid || !ctx->mpeg2Dpb[ctx->mpeg2BwdSlot].valid) {
            ctx->stats.mpeg2Fallbacks++;
            pthread_mutex_unlock(&ctx->lock);
            return false; /* Missing bidirectional references */
        }
        fwdSlot = ctx->mpeg2FwdSlot;
        bwdSlot = ctx->mpeg2BwdSlot;
        for (int i = 0; i < 3; i++) {
            if (i != fwdSlot && i != bwdSlot) { dstSlot = i; break; }
        }
        emitSlot = dstSlot;
    }
    if (dstSlot < 0) {
        ctx->stats.mpeg2Fallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    /* Upload full access unit + 64B zero tail into bitstream BO */
    uint64_t needBs = xevdec_mfx_align_up_u64((uint64_t)len + 64u, 4096u);
    if (!xevdec_mfx_bo_alloc(ctx, &ctx->bsBo, needBs, true)) {
        ctx->stats.mpeg2Fallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }
    uint8_t *bsDst = (uint8_t *)ctx->bsBo.map;
    memcpy(bsDst, data, len);
    memset(bsDst + len, 0, 64u);
    xevdec_mfx_clflush_range(bsDst, len + 64u);

    uint64_t dstVa = ctx->mpeg2Dpb[dstSlot].bo.gpuAddr;
    uint64_t fwdVa = (fwdSlot >= 0) ? ctx->mpeg2Dpb[fwdSlot].bo.gpuAddr : dstVa;
    uint64_t bwdVa = (bwdSlot >= 0) ? ctx->mpeg2Dpb[bwdSlot].bo.gpuAddr : fwdVa;

    XeMfxMpeg2BatchAddrs addrs = {
        .dstSurfAddr    = dstVa,
        .fwdRefAddr     = fwdVa,
        .bwdRefAddr     = bwdVa,
        .intraRowAddr   = ctx->mpeg2IntraRowBo.gpuAddr,
        .deblockRowAddr = ctx->mpeg2DeblockRowBo.gpuAddr,
        .bsdMpcRowAddr  = ctx->mpeg2BsdMpcRowBo.gpuAddr,
        .mprRowAddr     = ctx->mpeg2MprRowBo.gpuAddr,
        .bsAddr         = ctx->bsBo.gpuAddr,
        .bsUpperBound   = ctx->bsBo.gpuAddr + ctx->bsBo.size,
        .mocsIo         = XEVDEC_MFX_MTL_MOCS_UC,
        .mocsScratch    = XEVDEC_MFX_MTL_MOCS_WB,
        .tileMode       = XEVDEC_MFX_TILEMODE_TILE4,
    };

    size_t batchDws = xevdec_mfx_pack_mpeg2_batch(&pic, &ctx->mpeg2Layout, &addrs,
                                                  (uint32_t *)ctx->batchBo.map,
                                                  (size_t)(ctx->batchBo.size / sizeof(uint32_t)));
    if (batchDws == 0u) {
        ctx->stats.mpeg2Fallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    /* Build unique BO exec list (batch BO MUST be last) */
    XeDrmI915ExecObj2 objs[10];
    uint32_t nObj = 0u;
    memset(objs, 0, sizeof(objs));

    objs[nObj].handle = ctx->bsBo.handle;
    objs[nObj].offset = ctx->bsBo.gpuAddr;
    objs[nObj].flags  = XEVDEC_EXEC_OBJ_PINNED | XEVDEC_EXEC_OBJ_48B;
    nObj++;

    objs[nObj].handle = ctx->mpeg2Dpb[dstSlot].bo.handle;
    objs[nObj].offset = ctx->mpeg2Dpb[dstSlot].bo.gpuAddr;
    objs[nObj].flags  = XEVDEC_EXEC_OBJ_PINNED | XEVDEC_EXEC_OBJ_48B | XEVDEC_EXEC_OBJ_WRITE;
    nObj++;

    if (fwdSlot >= 0 && fwdSlot != dstSlot) {
        objs[nObj].handle = ctx->mpeg2Dpb[fwdSlot].bo.handle;
        objs[nObj].offset = ctx->mpeg2Dpb[fwdSlot].bo.gpuAddr;
        objs[nObj].flags  = XEVDEC_EXEC_OBJ_PINNED | XEVDEC_EXEC_OBJ_48B;
        nObj++;
    }
    if (bwdSlot >= 0 && bwdSlot != dstSlot && bwdSlot != fwdSlot) {
        objs[nObj].handle = ctx->mpeg2Dpb[bwdSlot].bo.handle;
        objs[nObj].offset = ctx->mpeg2Dpb[bwdSlot].bo.gpuAddr;
        objs[nObj].flags  = XEVDEC_EXEC_OBJ_PINNED | XEVDEC_EXEC_OBJ_48B;
        nObj++;
    }

    XeMfxGemBo *scratchBos[4] = {
        &ctx->mpeg2IntraRowBo, &ctx->mpeg2DeblockRowBo,
        &ctx->mpeg2BsdMpcRowBo, &ctx->mpeg2MprRowBo
    };
    for (int i = 0; i < 4; i++) {
        objs[nObj].handle = scratchBos[i]->handle;
        objs[nObj].offset = scratchBos[i]->gpuAddr;
        objs[nObj].flags  = XEVDEC_EXEC_OBJ_PINNED | XEVDEC_EXEC_OBJ_48B | XEVDEC_EXEC_OBJ_WRITE;
        nObj++;
    }

    objs[nObj].handle = ctx->batchBo.handle;
    objs[nObj].offset = ctx->batchBo.gpuAddr;
    objs[nObj].flags  = XEVDEC_EXEC_OBJ_PINNED | XEVDEC_EXEC_OBJ_48B;
    nObj++;

    if (!xevdec_mfx_submit_and_wait(ctx, objs, nObj, batchDws)) {
        /* Leave mpeg2BwdSlot intact so caller can flush any held reference frame before SW fallback. */
        ctx->mpeg2Dpb[dstSlot].valid = false;
        ctx->stats.mpeg2Fallbacks++;
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    /* Record decoded slot metadata */
    ctx->mpeg2Dpb[dstSlot].valid = true;
    ctx->mpeg2Dpb[dstSlot].width = pic.width;
    ctx->mpeg2Dpb[dstSlot].height = pic.height;
    ctx->mpeg2Dpb[dstSlot].opaque = inOpaque;
    ctx->mpeg2Dpb[dstSlot].pts = inPts;

    /* Emit display-order frame */
    bool emitted = false;
    int emittedW = (int)pic.width;
    int emittedH = (int)pic.height;
    void *emittedOpaque = NULL;
    int64_t emittedPts = 0;

    if (pic.pictureCodingType == 3u) {
        /* B-frame emits immediately */
        xevdec_mfx_mpeg2_readout_slot_locked(ctx, dstSlot, dstY, strideY, dstUV, strideUV);
        emitted = true;
        emittedOpaque = inOpaque;
        emittedPts = inPts;
    } else if (pic.lowDelay) {
        /* Low-delay stream (no B-frames): emit I/P immediately and keep as bwdSlot for next P */
        xevdec_mfx_mpeg2_readout_slot_locked(ctx, dstSlot, dstY, strideY, dstUV, strideUV);
        emitted = true;
        emittedOpaque = inOpaque;
        emittedPts = inPts;
        ctx->mpeg2FwdSlot = ctx->mpeg2BwdSlot;
        ctx->mpeg2BwdSlot = dstSlot;
    } else {
        /* Standard I/P reorder: emit previous bwdSlot (if valid), promote bwdSlot -> fwdSlot */
        if (emitSlot >= 0 && ctx->mpeg2Dpb[emitSlot].valid) {
            xevdec_mfx_mpeg2_readout_slot_locked(ctx, emitSlot, dstY, strideY, dstUV, strideUV);
            emitted = true;
            emittedW = (int)ctx->mpeg2Dpb[emitSlot].width;
            emittedH = (int)ctx->mpeg2Dpb[emitSlot].height;
            emittedOpaque = ctx->mpeg2Dpb[emitSlot].opaque;
            emittedPts = ctx->mpeg2Dpb[emitSlot].pts;
        }
        ctx->mpeg2FwdSlot = ctx->mpeg2BwdSlot;
        ctx->mpeg2BwdSlot = dstSlot;
    }

    ctx->stats.mpeg2Frames++;
    pthread_mutex_unlock(&ctx->lock);

    if (outW) *outW = emittedW;
    if (outH) *outH = emittedH;
    if (outEmitFrame) *outEmitFrame = emitted;
    if (outOpaque) *outOpaque = emittedOpaque;
    if (outPts) *outPts = emittedPts;
    return true;
}

static inline bool xevdec_mfx_decode_mpeg2(XeMfxHwContext *ctx,
                                           const uint8_t *data, size_t len,
                                           uint8_t *dstY, size_t strideY,
                                           uint8_t *dstUV, size_t strideUV,
                                           int *outW, int *outH, bool *outEmitFrame) {
    return xevdec_mfx_decode_mpeg2_ex(ctx, data, len, NULL, 0,
                                      dstY, strideY, dstUV, strideUV,
                                      outW, outH, outEmitFrame, NULL, NULL);
}

/* Flush the final held I/P reference frame at end-of-stream. Returns true if a frame was emitted. */
static inline bool xevdec_mfx_flush_mpeg2(XeMfxHwContext *ctx,
                                          uint8_t *dstY, size_t strideY,
                                          uint8_t *dstUV, size_t strideUV,
                                          int *outW, int *outH,
                                          void **outOpaque, int64_t *outPts) {
    if (outOpaque) *outOpaque = NULL;
    if (outPts) *outPts = 0;
    if (!ctx || !ctx->initialized || !dstY || !dstUV)
        return false;

    pthread_mutex_lock(&ctx->lock);
    int slot = ctx->mpeg2BwdSlot;
    if (slot < 0 || !ctx->mpeg2Dpb[slot].valid || ctx->mpeg2Seq.lowDelay) {
        xevdec_mfx_reset_dpb_locked(ctx);
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }
    const uint32_t w = ctx->mpeg2Dpb[slot].width;
    const uint32_t h = ctx->mpeg2Dpb[slot].height;
    const uint32_t uvW = (w + 1u) >> 1;
    if (strideY < (size_t)w || strideUV < (size_t)uvW * 2u) {
        pthread_mutex_unlock(&ctx->lock);
        return false;
    }

    xevdec_mfx_mpeg2_readout_slot_locked(ctx, slot, dstY, strideY, dstUV, strideUV);
    void *op = ctx->mpeg2Dpb[slot].opaque;
    int64_t pts = ctx->mpeg2Dpb[slot].pts;
    xevdec_mfx_reset_dpb_locked(ctx);
    pthread_mutex_unlock(&ctx->lock);

    if (outW) *outW = (int)w;
    if (outH) *outH = (int)h;
    if (outOpaque) *outOpaque = op;
    if (outPts) *outPts = pts;
    return true;
}

#endif /* XEVDEC_MFX_ENABLE_RUNTIME */

#ifdef __cplusplus
}
#endif

#endif /* XEVDEC_MFX_HW_H */

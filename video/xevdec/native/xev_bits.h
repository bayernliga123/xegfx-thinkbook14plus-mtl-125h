/* SPDX-License-Identifier: MIT
 * Container framing and HDR metadata. Input is untrusted: nothing here reads or writes outside the given sizes. */
#ifndef XEV_BITS_H
#define XEV_BITS_H
#include "xev_av.h"
#ifdef __cplusplus
extern "C" {
#endif
/* avcC / hvcC -> Annex B parameter sets (4-byte start codes). Input that already is Annex B is copied. Returns 0 and a
 * malloc'ed buffer, or AVERROR_INVALIDDATA. nal_len_size: 1..4, or 0 for Annex B streams. */
int xev_h26x_extradata(enum AVCodecID id, const uint8_t *p, size_t n, uint8_t **out, size_t *out_size, int *nal_len_size);
/* Annex B size of a length-prefixed packet, or 0 if the framing is broken (also when a NAL runs past the end). */
size_t xev_annexb_size(const uint8_t *p, size_t n, int nal_len_size);
void xev_annexb_write(uint8_t *dst, const uint8_t *p, size_t n, int nal_len_size);
/* configOBUs inside av1C (or the input itself when it is already a sequence header OBU); NULL when there are none. */
const uint8_t *xev_av1c_obus(const uint8_t *p, size_t n, size_t *out_size);

typedef struct XevHdr { int has_mdcv, has_clli; AVMasteringDisplayMetadata mdcv; AVContentLightMetadata clli; } XevHdr;
/* Update *hdr from HEVC/H.264 SEI (137, 144) of an Annex B packet, or AV1 metadata OBUs of a temporal unit.
 * Values that are not present leave *hdr as it was; the caller clears it at a new coded video sequence. */
void xev_parse_hdr(enum AVCodecID id, const uint8_t *p, size_t n, XevHdr *hdr);
#ifdef __cplusplus
}
#endif
#endif

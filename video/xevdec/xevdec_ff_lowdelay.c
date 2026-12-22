/*
 * xevdec_ff_lowdelay.c — Non-temporal DPB immediate-output helper for FFmpeg 7.x HEVC & H.264
 *
 * When a macOS VideoToolbox caller omits kVTDecodeFrame_EnableTemporalProcessing (e.g.,
 * WallpaperExtensionKit / AVAssetImageGenerator / seek-and-present callers with flags = 0),
 * VideoToolbox requires the decoded picture for the submitted packet to be emitted before
 * VTDecompressionSessionDecodeFrame returns, while keeping reference frames intact in the
 * decoder's DPB for subsequent P/B frames.
 */
// shortcut: flush FFmpeg 7.x HEVCContext/H264Context DPB output immediately when kVTDecodeFrame_EnableTemporalProcessing is clear, update if FFmpeg internal decoder structs change

#include <limits.h>
#include <stddef.h>

#include "config.h"
#include "libavcodec/avcodec.h"
#include "libavcodec/h264dec.h"
#include "libavcodec/hevc/hevcdec.h"
#include "libavutil/frame.h"
#include "libavutil/refstruct.h"

__attribute__((visibility("hidden")))
void xevdec_ff_prepare_nontemporal_packet(AVCodecContext *avctx) {
    if (!avctx || !avctx->priv_data)
        return;
    if (avctx->codec_id == AV_CODEC_ID_H264) {
        H264Context *h = (H264Context *)avctx->priv_data;
        h->next_outputed_poc = INT_MIN;
    }
}

__attribute__((visibility("hidden")))
int xevdec_ff_flush_nontemporal_frame(AVCodecContext *avctx, AVFrame *outFrame) {
    if (!avctx || !avctx->priv_data || !outFrame)
        return AVERROR(EINVAL);

    if (avctx->codec_id == AV_CODEC_ID_HEVC) {
        HEVCContext *s = (HEVCContext *)avctx->priv_data;
        if (!s->output_fifo)
            return AVERROR(EAGAIN);
        /*
         * Flush ready output pictures from the HEVC DPB into s->output_fifo with
         * max_output=0, max_dpb=0, discard=0. ff_hevc_output_frames clears ONLY
         * HEVC_FRAME_FLAG_OUTPUT while preserving HEVC_FRAME_FLAG_SHORT_REF /
         * HEVC_FRAME_FLAG_LONG_REF in DPB for subsequent P/B frames.
         */
        int r = ff_hevc_output_frames(s, s->layers_active_decode, s->layers_active_output,
                                      0u, 0u, 0);
        if (r < 0)
            return r;
        /* Run FFmpeg's full receive/props/cropping/validation pipeline on the flushed frame. */
        return avcodec_receive_frame(avctx, outFrame);
    }

    if (avctx->codec_id == AV_CODEC_ID_H264) {
        H264Context *h = (H264Context *)avctx->priv_data;
        /*
         * Clear next_outputed_poc so subsequent lower-POC B-frames decoded after an
         * immediately-emitted anchor frame are never dropped as out_of_order in
         * h264_select_output_frame().
         */
        h->next_outputed_poc = INT_MIN;
        while (h->delayed_pic[0]) {
            H264Picture *out = h->delayed_pic[0];
            int out_idx = 0;
            for (int i = 1;
                 h->delayed_pic[i] &&
                 h->delayed_pic[i]->f &&
                 !(h->delayed_pic[i]->f->flags & AV_FRAME_FLAG_KEY) &&
                 !h->delayed_pic[i]->mmco_reset;
                 i++) {
                if (h->delayed_pic[i]->poc < out->poc) {
                    out = h->delayed_pic[i];
                    out_idx = i;
                }
            }

            for (int i = out_idx; h->delayed_pic[i]; i++)
                h->delayed_pic[i] = h->delayed_pic[i + 1];

            h->frame_recovered |= out->recovered;
            out->recovered |= h->frame_recovered & FRAME_RECOVERED_SEI;

            /* Clear only delayed-output hold; preserve short/long-term DPB reference flags. */
            out->reference &= ~DELAYED_PIC_REF;

            if (!out->recovered) {
                if (!(avctx->flags & AV_CODEC_FLAG_OUTPUT_CORRUPT) &&
                    !(avctx->flags2 & AV_CODEC_FLAG2_SHOW_ALL)) {
                    continue;
                }
            }

            AVFrame *src = out->needs_fg ? out->f_grain : out->f;
            if (!src || !src->buf[0])
                continue;

            int ret = av_frame_ref(outFrame, src);
            if (ret < 0)
                return ret;

            if (out->needs_fg) {
                ret = av_frame_copy_props(outFrame, out->f);
                if (ret < 0) {
                    av_frame_unref(outFrame);
                    return ret;
                }
            }

            if (!out->recovered)
                outFrame->flags |= AV_FRAME_FLAG_CORRUPT;

            if (out->sei_recovery_frame_cnt == 0)
                outFrame->flags |= AV_FRAME_FLAG_KEY;

            if (outFrame->width <= 0)
                outFrame->width = avctx->width;
            if (outFrame->height <= 0)
                outFrame->height = avctx->height;

            if (avctx->apply_cropping &&
                outFrame->crop_left < (size_t)INT_MAX - outFrame->crop_right &&
                outFrame->crop_top < (size_t)INT_MAX - outFrame->crop_bottom &&
                (outFrame->crop_left + outFrame->crop_right) < (size_t)outFrame->width &&
                (outFrame->crop_top + outFrame->crop_bottom) < (size_t)outFrame->height) {
                ret = av_frame_apply_cropping(outFrame,
                    (avctx->flags & AV_CODEC_FLAG_UNALIGNED) ? AV_FRAME_CROP_UNALIGNED : 0);
                if (ret < 0) {
                    av_frame_unref(outFrame);
                    return ret;
                }
            }

            av_refstruct_unref(&outFrame->private_ref);
            return 0;
        }
        return AVERROR(EAGAIN);
    }

    return AVERROR(EAGAIN);
}

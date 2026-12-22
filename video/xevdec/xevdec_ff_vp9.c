#include "config.h"
#include "libavcodec/avcodec.h"
#include "libavcodec/vp9shared.h"
#include "libavutil/refstruct.h"

__attribute__((visibility("hidden")))
void xevdec_ff_hold_vp9(AVCodecContext *ctx, void **slot) {
    VP9SharedContext *vp9 = ctx->priv_data;
    av_refstruct_replace(slot, vp9->frames[CUR_FRAME].hwaccel_picture_private);
}

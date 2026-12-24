/* SPDX-License-Identifier: MIT
 * Buffers, frames and packets of xev_av.h. */
#include "xev_av.h"
#include <limits.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct XevBuffer {
    atomic_uint refs;
    uint8_t *data;
    void (*free_fn)(void *opaque, uint8_t *data);
    void *opaque;
};

void *av_mallocz(size_t size) { return calloc(1, size ? size : 1); }
void av_free(void *p) { free(p); }
void av_log_set_level(int level) { (void)level; }

AVBufferRef *av_buffer_create(uint8_t *data, size_t size, void (*free_fn)(void *, uint8_t *), void *opaque, int flags) {
    AVBufferRef *r = malloc(sizeof(*r));
    struct XevBuffer *b = malloc(sizeof(*b));
    (void)flags;
    if (!r || !b) { free(r); free(b); return NULL; }
    atomic_init(&b->refs, 1);
    b->data = data;
    b->free_fn = free_fn;
    b->opaque = opaque;
    *r = (AVBufferRef){ b, data, size };
    return r;
}

AVBufferRef *av_buffer_alloc(size_t size) {
    uint8_t *data = av_mallocz(size);
    AVBufferRef *r = data ? av_buffer_create(data, size, NULL, NULL, 0) : NULL;
    if (!r) free(data);
    return r;
}

AVBufferRef *av_buffer_ref(const AVBufferRef *ref) {
    AVBufferRef *r = malloc(sizeof(*r));
    if (!r) return NULL;
    *r = *ref;
    atomic_fetch_add_explicit(&r->buffer->refs, 1, memory_order_relaxed);
    return r;
}

void av_buffer_unref(AVBufferRef **ref) {
    if (!ref || !*ref) return;
    struct XevBuffer *b = (*ref)->buffer;
    free(*ref);
    *ref = NULL; /* before free_fn: ref may live inside what it releases */
    if (atomic_fetch_sub_explicit(&b->refs, 1, memory_order_acq_rel) != 1) return;
    if (b->free_fn) b->free_fn(b->opaque, b->data);
    else free(b->data);
    free(b);
}

static void frame_defaults(AVFrame *f) {
    memset(f, 0, sizeof(*f));
    f->format = -1;
    f->pts = AV_NOPTS_VALUE;
    f->color_primaries = AVCOL_PRI_UNSPECIFIED;
    f->color_trc = AVCOL_TRC_UNSPECIFIED;
    f->colorspace = AVCOL_SPC_UNSPECIFIED;
}

/* side data is inline, so a copied frame must point at its own members */
static void repoint_side_data(AVFrame *f) {
    if (f->sd[AV_FRAME_DATA_MASTERING_DISPLAY_METADATA].data)
        f->sd[AV_FRAME_DATA_MASTERING_DISPLAY_METADATA].data = (uint8_t *)&f->mdcv;
    if (f->sd[AV_FRAME_DATA_CONTENT_LIGHT_LEVEL].data)
        f->sd[AV_FRAME_DATA_CONTENT_LIGHT_LEVEL].data = (uint8_t *)&f->clli;
}

AVFrame *av_frame_alloc(void) {
    AVFrame *f = malloc(sizeof(*f));
    if (f) frame_defaults(f);
    return f;
}

void av_frame_unref(AVFrame *f) {
    if (!f) return;
    for (int i = 0; i < AV_NUM_DATA_POINTERS; i++) av_buffer_unref(&f->buf[i]);
    av_buffer_unref(&f->hw_frames_ctx);
    frame_defaults(f);
}

void av_frame_free(AVFrame **f) {
    if (!f || !*f) return;
    av_frame_unref(*f);
    free(*f);
    *f = NULL;
}

int av_frame_ref(AVFrame *dst, const AVFrame *src) {
    int ok = 1;
    *dst = *src;
    for (int i = 0; i < AV_NUM_DATA_POINTERS; i++)
        if (src->buf[i]) ok &= !!(dst->buf[i] = av_buffer_ref(src->buf[i]));
    if (src->hw_frames_ctx) ok &= !!(dst->hw_frames_ctx = av_buffer_ref(src->hw_frames_ctx));
    repoint_side_data(dst);
    if (ok) return 0;
    av_frame_unref(dst);
    return AVERROR(ENOMEM);
}

void av_frame_move_ref(AVFrame *dst, AVFrame *src) {
    *dst = *src;
    repoint_side_data(dst);
    frame_defaults(src);
}

int av_frame_get_buffer(AVFrame *f, int align) {
    const AVPixFmtDescriptor *d = av_pix_fmt_desc_get(f->format);
    (void)align; /* always 64 */
    if (!d || (d->flags & AV_PIX_FMT_FLAG_HWACCEL) || f->width <= 0 || f->height <= 0 || f->buf[0])
        return AVERROR(EINVAL);
    int semi = f->format == AV_PIX_FMT_NV12 || f->format == AV_PIX_FMT_P010LE;
    int bytes = f->format == AV_PIX_FMT_P010LE || f->format == AV_PIX_FMT_YUV420P10LE ? 2 : 1;
    int planes = f->format == AV_PIX_FMT_GRAY8 ? 1 : semi ? 2 : 3;
    int64_t line[3], off[3], total = 0;
    for (int i = 0; i < planes; i++) {
        int64_t w = f->width, h = f->height;
        if (i) {
            w = (w + (1 << d->log2_chroma_w) - 1) >> d->log2_chroma_w;
            h = (h + (1 << d->log2_chroma_h) - 1) >> d->log2_chroma_h;
            if (semi) w *= 2;
        }
        line[i] = (w * bytes + 63) & ~(int64_t)63;
        off[i] = total;
        if (line[i] > INT_MAX || h > (INT_MAX - 64 - total) / line[i]) return AVERROR(EINVAL);
        total += line[i] * h;
    }
    void *mem;
    if (posix_memalign(&mem, 64, total + 64)) return AVERROR(ENOMEM);
    memset(mem, 0, total + 64);
    if (!(f->buf[0] = av_buffer_create(mem, total + 64, NULL, NULL, 0))) { free(mem); return AVERROR(ENOMEM); }
    for (int i = 0; i < planes; i++) {
        f->data[i] = (uint8_t *)mem + off[i];
        f->linesize[i] = (int)line[i];
    }
    return 0;
}

AVFrameSideData *av_frame_get_side_data(const AVFrame *f, enum AVFrameSideDataType type) {
    if ((unsigned)type >= XEV_SIDE_DATA_TYPES || !f->sd[type].data) return NULL;
    return (AVFrameSideData *)&f->sd[type];
}

AVPacket *av_packet_alloc(void) {
    AVPacket *p = av_mallocz(sizeof(*p));
    if (p) p->pts = AV_NOPTS_VALUE;
    return p;
}

void av_packet_free(AVPacket **p) {
    if (!p || !*p) return;
    av_buffer_unref(&(*p)->buf);
    free(*p);
    *p = NULL;
}

int av_new_packet(AVPacket *p, int size) {
    if (size < 0 || size > INT_MAX - AV_INPUT_BUFFER_PADDING_SIZE) return AVERROR(EINVAL);
    AVBufferRef *b = av_buffer_alloc((size_t)size + AV_INPUT_BUFFER_PADDING_SIZE);
    if (!b) return AVERROR(ENOMEM);
    *p = (AVPacket){ .buf = b, .data = b->data, .size = size, .pts = AV_NOPTS_VALUE };
    return 0;
}

/* no option is ever read back */
int av_dict_set(AVDictionary **pm, const char *key, const char *value, int flags) {
    (void)pm; (void)key; (void)value; (void)flags;
    return 0;
}
void av_dict_free(AVDictionary **m) { (void)m; }

const AVPixFmtDescriptor *av_pix_fmt_desc_get(enum AVPixelFormat fmt) {
    static const AVPixFmtDescriptor d[] = {
        [AV_PIX_FMT_YUV420P] = { 1, 1, 0 }, [AV_PIX_FMT_YUV422P] = { 1, 0, 0 }, [AV_PIX_FMT_YUV444P] = { 0, 0, 0 },
        [AV_PIX_FMT_GRAY8] = { 0, 0, 0 }, [AV_PIX_FMT_YUVJ420P] = { 1, 1, 0 }, [AV_PIX_FMT_YUVJ422P] = { 1, 0, 0 },
        [AV_PIX_FMT_YUVJ444P] = { 0, 0, 0 }, [AV_PIX_FMT_NV12] = { 1, 1, 0 },
        [AV_PIX_FMT_YUV420P10LE] = { 1, 1, 0 }, [AV_PIX_FMT_P010LE] = { 1, 1, 0 },
        [AV_PIX_FMT_VIDEOTOOLBOX] = { 0, 0, AV_PIX_FMT_FLAG_HWACCEL },
        [AV_PIX_FMT_VULKAN] = { 0, 0, AV_PIX_FMT_FLAG_HWACCEL },
    };
    return (unsigned)fmt < sizeof(d) / sizeof(*d) ? &d[fmt] : NULL;
}

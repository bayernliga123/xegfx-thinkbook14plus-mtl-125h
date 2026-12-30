/* SPDX-License-Identifier: MIT
 * Decoder types and calls that xevdec.m uses, implemented without FFmpeg. Only the names match libavcodec, so the
 * same xevdec.m builds against either one (-DXEV_NATIVE=1 selects this header) and the two can be compared. */
#ifndef XEV_AV_H
#define XEV_AV_H
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#ifndef VK_ENABLE_BETA_EXTENSIONS
#define VK_ENABLE_BETA_EXTENSIONS
#endif
#ifndef VK_NO_PROTOTYPES
#define VK_NO_PROTOTYPES
#endif
#include <vulkan/vulkan.h>
#ifdef __cplusplus
extern "C" {
#endif

#define AVERROR(e) (-(e))
#define AVERROR_EOF         (-0x20464F45)
#define AVERROR_INVALIDDATA (-0x41444E49)
#define AVERROR_EXTERNAL    (-0x20545845)
#define AV_NOPTS_VALUE INT64_MIN
#define AV_INPUT_BUFFER_PADDING_SIZE 64
#define AV_NUM_DATA_POINTERS 8
#define AV_LOG_QUIET (-8)

enum AVCodecID { AV_CODEC_ID_NONE, AV_CODEC_ID_MPEG2VIDEO, AV_CODEC_ID_MJPEG, AV_CODEC_ID_H264, AV_CODEC_ID_VP9,
                 AV_CODEC_ID_HEVC, AV_CODEC_ID_AV1 };
enum AVPixelFormat { AV_PIX_FMT_NONE = -1, AV_PIX_FMT_YUV420P, AV_PIX_FMT_YUV422P, AV_PIX_FMT_YUV444P,
    AV_PIX_FMT_GRAY8, AV_PIX_FMT_YUVJ420P, AV_PIX_FMT_YUVJ422P, AV_PIX_FMT_YUVJ444P, AV_PIX_FMT_NV12,
    AV_PIX_FMT_YUV420P10LE, AV_PIX_FMT_P010LE, AV_PIX_FMT_VIDEOTOOLBOX, AV_PIX_FMT_VULKAN };
/* values are the ISO/IEC 23091-2 code points */
enum AVColorPrimaries { AVCOL_PRI_BT709 = 1, AVCOL_PRI_UNSPECIFIED = 2, AVCOL_PRI_BT470BG = 5,
    AVCOL_PRI_SMPTE170M = 6, AVCOL_PRI_SMPTE240M = 7, AVCOL_PRI_BT2020 = 9, AVCOL_PRI_SMPTE431 = 11,
    AVCOL_PRI_SMPTE432 = 12, AVCOL_PRI_EBU3213 = 22 };
enum AVColorTransferCharacteristic { AVCOL_TRC_BT709 = 1, AVCOL_TRC_UNSPECIFIED = 2, AVCOL_TRC_SMPTE170M = 6,
    AVCOL_TRC_SMPTE240M = 7, AVCOL_TRC_LINEAR = 8, AVCOL_TRC_IEC61966_2_1 = 13, AVCOL_TRC_BT2020_10 = 14,
    AVCOL_TRC_BT2020_12 = 15, AVCOL_TRC_SMPTE2084 = 16, AVCOL_TRC_SMPTE428 = 17, AVCOL_TRC_ARIB_STD_B67 = 18 };
enum AVColorSpace { AVCOL_SPC_RGB = 0, AVCOL_SPC_BT709 = 1, AVCOL_SPC_UNSPECIFIED = 2, AVCOL_SPC_BT470BG = 5,
    AVCOL_SPC_SMPTE170M = 6, AVCOL_SPC_SMPTE240M = 7, AVCOL_SPC_BT2020_NCL = 9, AVCOL_SPC_BT2020_CL = 10 };
enum AVColorRange { AVCOL_RANGE_UNSPECIFIED, AVCOL_RANGE_MPEG, AVCOL_RANGE_JPEG };
/* 1 + chroma_sample_loc_type */
enum AVChromaLocation { AVCHROMA_LOC_UNSPECIFIED, AVCHROMA_LOC_LEFT, AVCHROMA_LOC_CENTER, AVCHROMA_LOC_TOPLEFT,
    AVCHROMA_LOC_TOP, AVCHROMA_LOC_BOTTOMLEFT, AVCHROMA_LOC_BOTTOM };
enum AVHWDeviceType { AV_HWDEVICE_TYPE_NONE, AV_HWDEVICE_TYPE_VULKAN };
enum AVFrameSideDataType { AV_FRAME_DATA_MASTERING_DISPLAY_METADATA, AV_FRAME_DATA_CONTENT_LIGHT_LEVEL,
    XEV_SIDE_DATA_TYPES };

#define AV_CODEC_FLAG_UNALIGNED   (1 << 0)
#define AV_CODEC_FLAG_COPY_OPAQUE (1 << 7)
#define AV_CODEC_CAP_DELAY        (1 << 5)
#define AV_EF_EXPLODE             (1 << 3)
#define AV_FRAME_FLAG_CORRUPT     (1 << 0)
#define AV_FRAME_FLAG_KEY         (1 << 1)
#define AV_FRAME_FLAG_DISCARD     (1 << 2)
#define FF_THREAD_FRAME 1
#define FF_THREAD_SLICE 2
#define FF_DECODE_ERROR_MISSING_REFERENCE 2
#define AV_PIX_FMT_FLAG_HWACCEL (1 << 3)

typedef struct AVRational { int num, den; } AVRational;
/* Reference counted; several AVBufferRef can share one object, whose data pointer identifies it. */
typedef struct AVBufferRef { struct XevBuffer *buffer; uint8_t *data; size_t size; } AVBufferRef;
typedef struct AVPixFmtDescriptor { uint8_t log2_chroma_w, log2_chroma_h; uint64_t flags; } AVPixFmtDescriptor;
typedef struct AVDictionary AVDictionary;
typedef struct AVMasteringDisplayMetadata {
    AVRational display_primaries[3][2]; /* R, G, B */
    AVRational white_point[2];
    AVRational min_luminance, max_luminance;
    int has_primaries, has_luminance;
} AVMasteringDisplayMetadata;
typedef struct AVContentLightMetadata { unsigned MaxCLL, MaxFALL; } AVContentLightMetadata;
typedef struct AVFrameSideData { enum AVFrameSideDataType type; uint8_t *data; size_t size; } AVFrameSideData;

typedef struct AVFrame {
    uint8_t *data[AV_NUM_DATA_POINTERS];
    int linesize[AV_NUM_DATA_POINTERS];
    int width, height;            /* before cropping, except that right/bottom cropping is already applied */
    int format;
    int64_t pts;
    void *opaque;
    AVBufferRef *buf[AV_NUM_DATA_POINTERS];
    AVBufferRef *hw_frames_ctx;   /* AVHWFramesContext */
    int flags, decode_error_flags;
    enum AVColorRange color_range;
    enum AVColorPrimaries color_primaries;
    enum AVColorTransferCharacteristic color_trc;
    enum AVColorSpace colorspace;
    enum AVChromaLocation chroma_location;
    size_t crop_top, crop_bottom, crop_left, crop_right;
    /* side data is stored inline: valid when sd[type].data is not NULL */
    AVMasteringDisplayMetadata mdcv;
    AVContentLightMetadata clli;
    AVFrameSideData sd[XEV_SIDE_DATA_TYPES];
} AVFrame;

typedef struct AVPacket { AVBufferRef *buf; uint8_t *data; int size; int64_t pts; void *opaque; } AVPacket;
typedef struct AVCodec { const char *name; enum AVCodecID id; int capabilities; } AVCodec;
typedef struct AVCodecContext {
    const AVCodec *codec;
    enum AVCodecID codec_id;
    void *priv_data;              /* the decoder; NULL until avcodec_open2 */
    void *opaque;
    int flags, err_recognition;
    uint8_t *extradata;
    int extradata_size;
    int width, height;
    enum AVPixelFormat pix_fmt, sw_pix_fmt;
    enum AVPixelFormat (*get_format)(struct AVCodecContext *s, const enum AVPixelFormat *fmt);
    AVBufferRef *hw_device_ctx;   /* owned */
    int thread_count, thread_type;
} AVCodecContext;

typedef struct AVHWDeviceContext { void *hwctx; /* AVVulkanDeviceContext */ } AVHWDeviceContext;
typedef struct AVHWFramesContext {
    AVBufferRef *device_ref;
    AVHWDeviceContext *device_ctx;
    void *hwctx;                  /* AVVulkanFramesContext */
    enum AVPixelFormat format, sw_format;
    int width, height;
} AVHWFramesContext;
typedef struct AVVulkanDeviceQueueFamily { int idx, num; VkQueueFlagBits flags; VkVideoCodecOperationFlagBitsKHR video_caps;
} AVVulkanDeviceQueueFamily;
typedef struct AVVulkanDeviceContext {
    const VkAllocationCallbacks *alloc;
    PFN_vkGetInstanceProcAddr get_proc_addr;
    VkInstance inst;
    VkPhysicalDevice phys_dev;
    VkDevice act_dev;
    const char *const *enabled_dev_extensions;
    int nb_enabled_dev_extensions;
    void (*lock_queue)(struct AVHWDeviceContext *ctx, uint32_t queue_family, uint32_t index);
    void (*unlock_queue)(struct AVHWDeviceContext *ctx, uint32_t queue_family, uint32_t index);
    AVVulkanDeviceQueueFamily qf[64];
    int nb_qf;
} AVVulkanDeviceContext;
typedef struct AVVkFrame {
    VkImage img[AV_NUM_DATA_POINTERS];            /* [0] only */
    VkAccessFlagBits access[AV_NUM_DATA_POINTERS];
    VkImageLayout layout[AV_NUM_DATA_POINTERS];
    VkSemaphore sem[AV_NUM_DATA_POINTERS];        /* timeline */
    uint64_t sem_value[AV_NUM_DATA_POINTERS];     /* last submitted value; change under lock_frame */
    uint32_t queue_family[AV_NUM_DATA_POINTERS];
} AVVkFrame;
typedef struct AVVulkanFramesContext {
    VkImageUsageFlagBits usage;
    VkFormat format[AV_NUM_DATA_POINTERS];
    void (*lock_frame)(struct AVHWFramesContext *fc, AVVkFrame *vkf);
    void (*unlock_frame)(struct AVHWFramesContext *fc, AVVkFrame *vkf);
} AVVulkanFramesContext;

/* xev_av.c */
void *av_mallocz(size_t size);
void av_free(void *p);
void av_log_set_level(int level);
AVBufferRef *av_buffer_create(uint8_t *data, size_t size, void (*free_fn)(void *opaque, uint8_t *data), void *opaque, int flags);
AVBufferRef *av_buffer_alloc(size_t size);        /* zeroed */
AVBufferRef *av_buffer_ref(const AVBufferRef *ref);
void av_buffer_unref(AVBufferRef **ref);
AVFrame *av_frame_alloc(void);
void av_frame_free(AVFrame **frame);
void av_frame_unref(AVFrame *frame);
int av_frame_ref(AVFrame *dst, const AVFrame *src); /* dst must be blank */
void av_frame_move_ref(AVFrame *dst, AVFrame *src);
int av_frame_get_buffer(AVFrame *frame, int align);
AVFrameSideData *av_frame_get_side_data(const AVFrame *frame, enum AVFrameSideDataType type);
AVPacket *av_packet_alloc(void);
void av_packet_free(AVPacket **pkt);
int av_new_packet(AVPacket *pkt, int size);       /* padded and the padding zeroed */
int av_dict_set(AVDictionary **pm, const char *key, const char *value, int flags);
void av_dict_free(AVDictionary **m);
const AVPixFmtDescriptor *av_pix_fmt_desc_get(enum AVPixelFormat fmt);

/* xev_vk.cpp */
int av_hwdevice_ctx_create(AVBufferRef **device_ctx, enum AVHWDeviceType type, const char *device, AVDictionary *opts, int flags);
int av_hwframe_transfer_data(AVFrame *dst, const AVFrame *src, int flags);

/* xev_dec.cpp */
const AVCodec *avcodec_find_decoder(enum AVCodecID id);
AVCodecContext *avcodec_alloc_context3(const AVCodec *codec);
void avcodec_free_context(AVCodecContext **avctx);
int avcodec_open2(AVCodecContext *avctx, const AVCodec *codec, AVDictionary **options);
int avcodec_is_open(AVCodecContext *avctx);
int avcodec_send_packet(AVCodecContext *avctx, const AVPacket *pkt);
int avcodec_receive_frame(AVCodecContext *avctx, AVFrame *frame);
void avcodec_flush_buffers(AVCodecContext *avctx);
void xevdec_ff_prepare_nontemporal_packet(AVCodecContext *avctx);
int xevdec_ff_flush_nontemporal_frame(AVCodecContext *avctx, AVFrame *out);
int xevdec_packet_pictures(AVCodecContext *avctx);   // pictures decoded from the last packet; 0: skipped
/* The FFmpeg build keeps finished VP9 pictures alive here; the native image pool needs no such hold. */
static inline void xevdec_ff_hold_vp9(AVCodecContext *ctx, void **slot) { (void)ctx; (void)slot; }
static inline void av_refstruct_unref(void *slot) { (void)slot; }
#ifdef __cplusplus
}
#endif
#endif

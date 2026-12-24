/* SPDX-License-Identifier: MIT
 * Vulkan Video runtime: device, session, picture pool, bitstream buffers, submission. It knows no codec syntax: the
 * caller (xev_dec.cpp) passes a VkVideoDecodeInfoKHR whose codec structures the parser filled.
 * One XevVk belongs to one AVCodecContext and is used by one thread at a time. Pictures it hands out are
 * also used, and released, on other threads. No C++ exceptions cross this interface. */
#ifndef XEV_VK_H
#define XEV_VK_H
#include "xev_av.h"

struct XevSeq {
    VkVideoCodecOperationFlagBitsKHR op;
    uint32_t stdProfile;      /* StdVideo*ProfileIdc / StdVideoAV1Profile / StdVideoVP9Profile */
    uint32_t bitDepth;        /* 8 or 10; 4:2:0 only */
    bool interlaced;          /* H.264: frame_mbs_only_flag == 0 */
    uint32_t width, height;   /* coded size: what pictures must hold */
    uint32_t dpbSlots;        /* reference slots including the setup slot */
};
/* A host-visible VIDEO_DECODE_SRC buffer from a pool. data has at least `size` writable bytes. */
struct XevBits { VkBuffer buffer; uint8_t *data; size_t size; };

struct XevDecode {
    /* pNext: codec picture info [+ inline session parameters]. The runtime fills srcBuffer, srcBufferOffset (0),
     * srcBufferRange, dstPictureResource.imageViewBinding and every pPictureResource->imageViewBinding; the caller
     * sets codedOffset, codedExtent and baseArrayLayer (0) in all of them. pReferenceSlots has
     * referenceSlotCount entries, pSetupReferenceSlot is set when the picture gets a slot, and when it is NULL the
     * picture still decodes. */
    VkVideoDecodeInfoKHR *info;
    AVBufferRef *dst;         /* from acquirePicture */
    /* The picture behind info->pReferenceSlots[i]. May be dst itself (same ->data): the second field of an H.264 frame
     * refers to the first. Several entries may also share one picture. Lock and synchronise each picture once. */
    AVBufferRef *refs[17];
    XevBits *bits;            /* from acquireBits; ownership passes to decode(), also when it fails */
    size_t bitsSize;          /* bytes used; the runtime zeroes the alignment tail and flushes the CPU cache */
};

class XevVk {
public:
    /* device: AVBufferRef of an AVHWDeviceContext made by av_hwdevice_ctx_create; a reference is taken. */
    static XevVk *create(AVBufferRef *device);
    /* 0, or AVERROR(ENOSYS) when this profile, depth or size cannot be decoded by the GPU. Keeps the VkVideoSession
     * when op, profile, depth and interlacing are equal and the new size and slot count fit it; otherwise waits
     * for submitted work and makes a new one. Pictures from earlier sizes stay valid as references. */
    virtual int configure(const XevSeq &seq) = 0;
    /* An idle picture of at least width x height for the configured format. ->data is its AVVkFrame. The last
     * av_buffer_unref returns it to the pool, from any thread, also after the XevVk is destroyed. NULL on failure. */
    virtual AVBufferRef *acquirePicture(uint32_t width, uint32_t height) = 0;
    /* New reference to the AVHWFramesContext (AVFrame.hw_frames_ctx) of a picture. */
    virtual AVBufferRef *framesContext(AVBufferRef *picture) = 0;
    virtual XevBits *acquireBits(size_t minSize) = 0;
    virtual void releaseBits(XevBits *bits) = 0;
    /* Records and submits; does not wait for the GPU unless all in-flight slots are busy. 0 or a negative AVERROR;
     * AVERROR_EXTERNAL after VK_ERROR_DEVICE_LOST. */
    virtual int decode(const XevDecode &d) = 0;
    /* The next decode() resets the session (after a seek or an error). */
    virtual void reset() = 0;
    virtual ~XevVk() {}       /* waits for submitted decodes */
};
#endif

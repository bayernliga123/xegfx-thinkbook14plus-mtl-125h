// SPDX-License-Identifier: MIT
// Connects the bitstream parser to the Vulkan runtime behind the avcodec_* calls declared in xev_av.h.
#include "xev_bits.h"
#include "xev_vk.h"
#include "vkvideo_parser/VulkanVideoParser.h"
#include "vkvideo_parser/VulkanVideoParserIf.h"
#include <deque>
#include <new>
#include <stdlib.h>
#include <string.h>
#include <vector>

namespace {

// The parser works in normal memory; one finished picture at a time is copied to a GPU buffer.
struct Bits final : VulkanBitstreamBuffer {
    std::atomic<int32_t> refs{0};
    uint8_t *data;
    VkDeviceSize size;
    std::vector<uint32_t> markers;

    explicit Bits(VkDeviceSize n) : data((uint8_t *)calloc(1, n + 64)), size(n) { if (!data) throw std::bad_alloc(); }
    ~Bits() override { free(data); }
    int32_t AddRef() override { return ++refs; }
    int32_t Release() override { int32_t r = --refs; if (!r) delete this; return r; }
    VkDeviceSize GetMaxSize() const override { return size; }
    VkDeviceSize GetOffsetAlignment() const override { return 1; }
    VkDeviceSize GetSizeAlignment() const override { return 1; }
    VkDeviceSize Resize(VkDeviceSize n, VkDeviceSize copy, VkDeviceSize off) override {
        if (!in(off, copy) || copy > n) return 0;
        Bits t(n);
        memcpy(t.data, data + off, copy);
        std::swap(data, t.data); std::swap(size, t.size);
        return size;
    }
    VkDeviceSize Clone(VkDeviceSize n, VkDeviceSize copy, VkDeviceSize off, VkSharedBaseObj<VulkanBitstreamBuffer> &out) override {
        if (!in(off, copy) || copy > n) return 0;
        VkSharedBaseObj<VulkanBitstreamBuffer> b(new Bits(n));
        b->CopyDataFromBuffer(data, off, 0, copy);
        out = b;
        return n;
    }
    int64_t MemsetData(uint32_t v, VkDeviceSize off, VkDeviceSize n) override {
        if (!in(off, n)) return -1;
        memset(data + off, (int)v, n);
        return (int64_t)n;
    }
    int64_t CopyDataToBuffer(uint8_t *dst, VkDeviceSize dstOff, VkDeviceSize off, VkDeviceSize n) const override {
        if (!in(off, n)) return -1;
        memcpy(dst + dstOff, data + off, n);
        return (int64_t)n;
    }
    int64_t CopyDataToBuffer(VkSharedBaseObj<VulkanBitstreamBuffer> &dst, VkDeviceSize dstOff, VkDeviceSize off, VkDeviceSize n) const override {
        return in(off, n) ? dst->CopyDataFromBuffer(data, off, dstOff, n) : -1;
    }
    int64_t CopyDataFromBuffer(const uint8_t *src, VkDeviceSize srcOff, VkDeviceSize off, VkDeviceSize n) override {
        if (!in(off, n)) return -1;
        if (n) memcpy(data + off, src + srcOff, n);
        return (int64_t)n;
    }
    int64_t CopyDataFromBuffer(const VkSharedBaseObj<VulkanBitstreamBuffer> &src, VkDeviceSize srcOff, VkDeviceSize off, VkDeviceSize n) override {
        return in(off, n) ? src->CopyDataToBuffer(data, off, srcOff, n) : -1;
    }
    uint8_t *GetDataPtr(VkDeviceSize off, VkDeviceSize &max) override { max = off < size ? size - off : 0; return max ? data + off : nullptr; }
    const uint8_t *GetReadOnlyDataPtr(VkDeviceSize off, VkDeviceSize &max) const override { max = off < size ? size - off : 0; return max ? data + off : nullptr; }
    void FlushRange(VkDeviceSize, VkDeviceSize) const override {}
    void InvalidateRange(VkDeviceSize, VkDeviceSize) const override {}
    VkBuffer GetBuffer() const override { return VK_NULL_HANDLE; }
    VkDeviceMemory GetDeviceMemory() const override { return VK_NULL_HANDLE; }
    uint32_t AddStreamMarker(uint32_t off) override { markers.push_back(off); return (uint32_t)markers.size() - 1; }
    uint32_t SetStreamMarker(uint32_t off, uint32_t i) override { if (i >= markers.size()) return UINT32_MAX; markers[i] = off; return i; }
    uint32_t GetStreamMarker(uint32_t i) const override { return i < markers.size() ? markers[i] : UINT32_MAX; }
    uint32_t GetStreamMarkersCount() const override { return (uint32_t)markers.size(); }
    const uint32_t *GetStreamMarkersPtr(uint32_t i, uint32_t &max) const override {
        max = i < markers.size() ? (uint32_t)markers.size() - i : 0;
        return max ? markers.data() + i : nullptr;
    }
    uint32_t ResetStreamMarkers() override { uint32_t n = (uint32_t)markers.size(); markers.clear(); return n; }
private:
    bool in(VkDeviceSize off, VkDeviceSize n) const { return off <= size && n <= size - off; }
};

// A picture the parser holds as reference or for output. `frame` is complete once the picture was submitted.
struct Pic final : vkPicBuffBase {
    AVFrame *frame = av_frame_alloc();
    VkExtent2D extent{};
    void Release() override { vkPicBuffBase::Release(); if (IsAvailable() && frame) av_frame_unref(frame); }
    ~Pic() override { av_frame_free(&frame); }
};

struct Dec final : IVulkanVideoDecoderHandler, IVulkanVideoFrameBufferParserCb {
    AVCodecContext *avctx;
    XevVk *vk = nullptr;
    VkSharedBaseObj<IVulkanVideoParser> parser;
    Pic pics[32];
    std::deque<AVFrame *> out;
    std::vector<uint8_t> annexb, headers;
    const AVPacket *pkt = nullptr;
    const uint8_t *data = nullptr;     // of the packet being parsed, after conversion to Annex B
    size_t size = 0;
    XevHdr hdr{}, headerHdr{};
    int nalLen = 0, err = 0;
    int pictures = 0;                  // decoded from the current packet
    bool draining = false;
    // A packet is one access unit. These bound what a crafted one can cost or queue.
    static constexpr int kMaxPictures = 128;

    explicit Dec(AVCodecContext *c) : avctx(c) {}
    ~Dec() override {
        parser = nullptr;
        clearOut();
        for (Pic &p : pics) av_frame_free(&p.frame);
        delete vk;
    }
    // Owned by the AVCodecContext, not by reference count: the parser is destroyed first.
    int32_t AddRef() override { return 1; }
    int32_t Release() override { return 1; }

    bool reorders() const { return avctx->codec_id == AV_CODEC_ID_H264 || avctx->codec_id == AV_CODEC_ID_HEVC; }
    void clearOut() { for (AVFrame *f : out) av_frame_free(&f); out.clear(); }
    int fail(int e) { if (!err) err = e; return -1; }

    int open() {
        if (!avctx->hw_device_ctx) return AVERROR(ENOSYS);
        for (Pic &p : pics) if (!p.frame) return AVERROR(ENOMEM);
        VkVideoCodecOperationFlagBitsKHR op;
        switch (avctx->codec_id) {
        case AV_CODEC_ID_H264: op = VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR; break;
        case AV_CODEC_ID_HEVC: op = VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR; break;
        case AV_CODEC_ID_VP9:  op = VK_VIDEO_CODEC_OPERATION_DECODE_VP9_BIT_KHR; break;
        case AV_CODEC_ID_AV1:  op = VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR; break;
        default: return AVERROR(ENOSYS);
        }
        if (!(vk = XevVk::create(avctx->hw_device_ctx))) return AVERROR(ENOMEM);
        VkSharedBaseObj<IVulkanVideoDecoderHandler> h(this);
        VkSharedBaseObj<IVulkanVideoFrameBufferParserCb> f(this);
        if (IVulkanVideoParser::Create(h, f, op, 32, 17, 256 * 1024, 0, 100, true, parser) != VK_SUCCESS || !parser)
            return AVERROR(ENOMEM);
        const uint8_t *x = avctx->extradata;
        size_t n = avctx->extradata_size > 0 ? (size_t)avctx->extradata_size : 0;
        if (!x || !n || avctx->codec_id == AV_CODEC_ID_VP9) return 0;
        if (avctx->codec_id == AV_CODEC_ID_AV1) {
            if (const uint8_t *o = xev_av1c_obus(x, n, &n)) headers.assign(o, o + n);
        } else {
            uint8_t *a = nullptr;
            int e = xev_h26x_extradata(avctx->codec_id, x, n, &a, &n, &nalLen);
            if (e < 0) return e;
            headers.assign(a, a + n);
            free(a);
        }
        if (headers.empty()) return 0;
        headers.resize(headers.size() + AV_INPUT_BUFFER_PADDING_SIZE);
        n = headers.size() - AV_INPUT_BUFFER_PADDING_SIZE;
        xev_parse_hdr(avctx->codec_id, headers.data(), n, &headerHdr);
        hdr = headerHdr;
        // Damaged parameter sets are not fatal: good ones may follow in band.
        (void)parse(headers.data(), n, 0);
        err = 0;
        return 0;
    }

    int parse(const uint8_t *p, size_t n, uint32_t flags) {
        VkParserSourceDataPacket in{};
        in.flags = flags;
        in.payload = data = p;
        in.payload_size = size = n;
        size_t used = 0;
        err = 0;
        pictures = 0;
        VkResult r = parser->ParseVideoData(&in, &used);
        data = nullptr; size = 0;
        return err ? err : r == VK_SUCCESS ? 0 : AVERROR_INVALIDDATA;
    }

    int send(const AVPacket *in) {
        if (draining) return AVERROR_EOF;
        if (!in || !in->data || in->size <= 0) {
            draining = true;
            return parse(nullptr, 0, VK_PARSER_PKT_ENDOFSTREAM);
        }
        const uint8_t *p = in->data;
        size_t n = (size_t)in->size;
        if (reorders() && nalLen) {
            size_t m = xev_annexb_size(p, n, nalLen);
            if (!m) return AVERROR_INVALIDDATA;
            annexb.resize(m + AV_INPUT_BUFFER_PADDING_SIZE);
            xev_annexb_write(annexb.data(), p, n, nalLen);
            memset(annexb.data() + m, 0, AV_INPUT_BUFFER_PADDING_SIZE);
            p = annexb.data(); n = m;
        }
        xev_parse_hdr(avctx->codec_id, p, n, &hdr);
        pkt = in;
        const size_t before = out.size();
        int e = parse(p, n, VK_PARSER_PKT_ENDOFPICTURE | VK_PARSER_PKT_TIMESTAMP);
        pkt = nullptr;
        /* VP9 spatial layers: every layer of a superframe is shown, the last one is the picture (as in libvpx) */
        while (avctx->codec_id == AV_CODEC_ID_VP9 && out.size() > before + 1) {
            av_frame_free(&out[before]);
            out.erase(out.begin() + before);
        }
        return e;
    }

    void attachHdr(AVFrame *f) {
        if (hdr.has_mdcv) { f->mdcv = hdr.mdcv; f->sd[0] = {AV_FRAME_DATA_MASTERING_DISPLAY_METADATA, (uint8_t *)&f->mdcv, sizeof f->mdcv}; }
        if (hdr.has_clli) { f->clli = hdr.clli; f->sd[1] = {AV_FRAME_DATA_CONTENT_LIGHT_LEVEL, (uint8_t *)&f->clli, sizeof f->clli}; }
    }

    int receive(AVFrame *f) {
        if (out.empty()) return draining ? AVERROR_EOF : AVERROR(EAGAIN);
        av_frame_unref(f);
        av_frame_move_ref(f, out.front());
        av_frame_free(&out.front());
        out.pop_front();
        return 0;
    }

    void flush() {
        parse(nullptr, 0, VK_PARSER_PKT_DISCONTINUITY);
        clearOut();
        hdr = headerHdr;
        draining = false;
        vk->reset();
    }

    // ---- parser callbacks ----
    int32_t StartVideoSequence(VkParserDetectedVideoFormat *f) override {
        const uint32_t depth = 8u + f->bit_depth_luma_minus8;
        if (f->chromaSubsampling != VK_VIDEO_CHROMA_SUBSAMPLING_420_BIT_KHR || (depth != 8 && depth != 10) ||
            f->bit_depth_chroma_minus8 != f->bit_depth_luma_minus8) {
            fail(AVERROR(ENOSYS));
            return 0;
        }
        XevSeq s{};
        s.op = f->codec;
        s.stdProfile = f->codecProfile;
        if (avctx->codec_id == AV_CODEC_ID_H264)   // Extended and the 8-bit 4:2:0 subset of the higher profiles
            s.stdProfile = s.stdProfile == 66 ? STD_VIDEO_H264_PROFILE_IDC_BASELINE :
                           s.stdProfile == 77 || s.stdProfile == 88 ? STD_VIDEO_H264_PROFILE_IDC_MAIN : STD_VIDEO_H264_PROFILE_IDC_HIGH;
        if (avctx->codec_id == AV_CODEC_ID_HEVC && (s.stdProfile == 9 || s.stdProfile == 11)) { fail(AVERROR(ENOSYS)); return 0; }  // SCC etc.
        if (avctx->codec_id == AV_CODEC_ID_HEVC)   // early streams code profile 0; bit depth decides
            s.stdProfile = depth == 10 ? STD_VIDEO_H265_PROFILE_IDC_MAIN_10 :
                           s.stdProfile == 3 ? STD_VIDEO_H265_PROFILE_IDC_MAIN_STILL_PICTURE : STD_VIDEO_H265_PROFILE_IDC_MAIN;
        s.bitDepth = depth;
        s.interlaced = avctx->codec_id == AV_CODEC_ID_H264 && !f->progressive_sequence;
        s.width = f->coded_width;
        s.height = f->coded_height;
        s.dpbSlots = f->maxNumDpbSlots;
        if (int e = vk->configure(s)) { fail(e); return 0; }
        avctx->sw_pix_fmt = depth == 10 ? AV_PIX_FMT_P010LE : AV_PIX_FMT_NV12;
        const AVPixelFormat offer[] = {AV_PIX_FMT_VULKAN, AV_PIX_FMT_NONE};
        avctx->pix_fmt = avctx->get_format ? avctx->get_format(avctx, offer) : AV_PIX_FMT_VULKAN;
        if (avctx->pix_fmt != AV_PIX_FMT_VULKAN) { fail(AVERROR(ENOSYS)); return 0; }
        // HDR values last for one coded video sequence; AV1 keeps them until a flush, as FFmpeg does.
        if (avctx->codec_id != AV_CODEC_ID_AV1) hdr = headerHdr;
        if (data) xev_parse_hdr(avctx->codec_id, data, size, &hdr);
        return 32;
    }

    bool UpdatePictureParameters(VkSharedBaseObj<StdVideoPictureParametersSet> &, VkSharedBaseObj<VkVideoRefCountBase> &) override { return true; }

    VkDeviceSize GetBitstreamBuffer(VkDeviceSize n, VkDeviceSize, VkDeviceSize, const uint8_t *init, VkDeviceSize initSize,
                                    VkSharedBaseObj<VulkanBitstreamBuffer> &b) override {
        b = new Bits(std::max(n, initSize));
        if (initSize) b->CopyDataFromBuffer(init, 0, 0, initSize);
        return b->GetMaxSize();
    }

    vkPicBuffBase *ReservePictureBuffer() override {
        for (int i = 0; i < 32; i++)
            if (pics[i].IsAvailable()) {
                pics[i].AddRef();
                pics[i].m_picIdx = i;
                return &pics[i];
            }
        fail(AVERROR_INVALIDDATA);
        return nullptr;
    }

    void describe(const VkParserPerFrameDecodeParameters &p, const VkParserDecodePictureInfo &d, Pic &pic) {
        AVFrame *f = pic.frame;
        uint32_t w = (uint32_t)d.displayWidth, h = (uint32_t)d.displayHeight;
        uint32_t l = 0, r = 0, t = 0, b = 0;
        auto color = [f](bool full, int pri, int trc, int spc) {
            f->color_range = full ? AVCOL_RANGE_JPEG : AVCOL_RANGE_MPEG;
            f->color_primaries = (AVColorPrimaries)pri;
            f->color_trc = (AVColorTransferCharacteristic)trc;
            f->colorspace = (AVColorSpace)spc;
        };
        if (avctx->codec_id == AV_CODEC_ID_H264) {
            const StdVideoH264SequenceParameterSet *s = p.pStdSps->GetStdH264Sps();
            const uint32_t field = s->flags.frame_mbs_only_flag ? 1 : 2;
            w = (s->pic_width_in_mbs_minus1 + 1) * 16;
            h = (s->pic_height_in_map_units_minus1 + 1) * 16 * field;
            if (s->flags.frame_cropping_flag) {
                l = s->frame_crop_left_offset * 2; r = s->frame_crop_right_offset * 2;
                t = s->frame_crop_top_offset * 2 * field; b = s->frame_crop_bottom_offset * 2 * field;
            }
            f->chroma_location = AVCHROMA_LOC_LEFT;
            if (const StdVideoH264SequenceParameterSetVui *v = s->flags.vui_parameters_present_flag ? s->pSequenceParameterSetVui : nullptr) {
                if (v->flags.video_signal_type_present_flag) {
                    bool c = v->flags.color_description_present_flag;
                    color(v->flags.video_full_range_flag, c ? v->colour_primaries : 2, c ? v->transfer_characteristics : 2, c ? v->matrix_coefficients : 2);
                }
                if (v->flags.chroma_loc_info_present_flag && v->chroma_sample_loc_type_top_field < 6)
                    f->chroma_location = (AVChromaLocation)(v->chroma_sample_loc_type_top_field + 1);
            }
        } else if (avctx->codec_id == AV_CODEC_ID_HEVC) {
            const StdVideoH265SequenceParameterSet *s = p.pStdSps->GetStdH265Sps();
            w = s->pic_width_in_luma_samples;
            h = s->pic_height_in_luma_samples;
            if (s->flags.conformance_window_flag) {
                l = s->conf_win_left_offset * 2; r = s->conf_win_right_offset * 2;
                t = s->conf_win_top_offset * 2; b = s->conf_win_bottom_offset * 2;
            }
            f->chroma_location = AVCHROMA_LOC_LEFT;
            if (const StdVideoH265SequenceParameterSetVui *v = s->flags.vui_parameters_present_flag ? s->pSequenceParameterSetVui : nullptr) {
                if (v->flags.video_signal_type_present_flag) {
                    bool c = v->flags.colour_description_present_flag;
                    color(v->flags.video_full_range_flag, c ? v->colour_primaries : 2, c ? v->transfer_characteristics : 2, c ? v->matrix_coeffs : 2);
                }
                if (v->flags.chroma_loc_info_present_flag && v->chroma_sample_loc_type_top_field < 6)
                    f->chroma_location = (AVChromaLocation)(v->chroma_sample_loc_type_top_field + 1);
            }
        } else if (avctx->codec_id == AV_CODEC_ID_AV1) {
            if (const StdVideoAV1ColorConfig *c = p.pStdSps->GetStdAV1Sps()->pColorConfig) {
                color(c->flags.color_range, c->color_primaries, c->transfer_characteristics, c->matrix_coefficients);
                f->chroma_location = c->chroma_sample_position == 1 ? AVCHROMA_LOC_LEFT :
                                     c->chroma_sample_position == 2 ? AVCHROMA_LOC_TOPLEFT : AVCHROMA_LOC_UNSPECIFIED;
            }
        } else {
            const auto *v = (const VkVideoDecodeVP9PictureInfoKHR *)p.decodeFrameInfo.pNext;
            if (const StdVideoVP9ColorConfig *c = v->pStdPictureInfo->pColorConfig) {
                static const uint8_t spc[8] = {2, 5, 1, 6, 7, 9, 2, 0};
                color(c->flags.color_range, 2, 2, spc[c->color_space & 7]);
            }
        }
        if ((uint64_t)l + r >= w || (uint64_t)t + b >= h) l = r = t = b = 0;
        pic.extent = {w, h};
        f->format = AV_PIX_FMT_VULKAN;
        f->width = (int)(w - r);
        f->height = (int)(h - b);
        f->crop_left = l;
        f->crop_top = t;
        attachHdr(f);
        if (pkt) { f->opaque = pkt->opaque; f->pts = pkt->pts; }
    }

    int32_t DecodePictureWithParameters(VkParserPerFrameDecodeParameters *p, VkParserDecodePictureInfo *d) override {
        if (p->currPicIdx < 0 || p->currPicIdx >= 32 || p->numGopReferenceSlots > 16 || !p->bitstreamData ||
            (reorders() || avctx->codec_id == AV_CODEC_ID_AV1 ? !p->pStdSps : false))
            return fail(AVERROR_INVALIDDATA);
        if (++pictures > kMaxPictures) return fail(AVERROR_INVALIDDATA);
        if (avctx->codec_id == AV_CODEC_ID_H264 && p->pStdSps->GetStdH264Sps()->flags.qpprime_y_zero_transform_bypass_flag)
            return fail(AVERROR(ENOSYS));          // lossless in band: the GPU has no transform bypass
        Pic &pic = pics[p->currPicIdx];
        VkDeviceSize avail = 0;
        const uint8_t *src = p->bitstreamData->GetReadOnlyDataPtr(p->bitstreamDataOffset, avail);
        if (!src || !p->bitstreamDataLen || p->bitstreamDataLen > avail) return fail(AVERROR_INVALIDDATA);

        if (!pic.frame->buf[0]) {                  // else: second field of the same frame
            describe(*p, *d, pic);
            AVBufferRef *b = vk->acquirePicture(pic.extent.width, pic.extent.height);
            if (!b) return fail(AVERROR(ENOMEM));
            pic.frame->buf[0] = b;
            pic.frame->data[0] = b->data;
            if (!(pic.frame->hw_frames_ctx = vk->framesContext(b))) { av_frame_unref(pic.frame); return fail(AVERROR(ENOMEM)); }
        }
        if (p->missingReference) pic.frame->decode_error_flags |= FF_DECODE_ERROR_MISSING_REFERENCE;

        XevDecode x{};
        x.info = &p->decodeFrameInfo;
        x.dst = pic.frame->buf[0];
        auto place = [](VkVideoPictureResourceInfoKHR &r, VkExtent2D e) { r.codedOffset = {0, 0}; r.codedExtent = e; r.baseArrayLayer = 0; };
        place(p->decodeFrameInfo.dstPictureResource, pic.extent);
        place(p->dpbSetupPictureResource, pic.extent);
        for (uint32_t i = 0; i < p->numGopReferenceSlots; i++) {
            const int idx = p->pGopReferenceImagesIndexes[i];
            if (idx < 0 || idx >= 32 || !pics[idx].frame->buf[0]) return drop(pic, AVERROR_INVALIDDATA);
            x.refs[i] = pics[idx].frame->buf[0];
            place(p->pictureResources[i], pics[idx].extent);
        }
        if (!(x.bits = vk->acquireBits(p->bitstreamDataLen))) return drop(pic, AVERROR(ENOMEM));
        memcpy(x.bits->data, src, p->bitstreamDataLen);
        x.bitsSize = p->bitstreamDataLen;
        if (int e = vk->decode(x)) return drop(pic, e);
        return 0;
    }
    int drop(Pic &pic, int e) { av_frame_unref(pic.frame); return fail(e); }

    int32_t QueueDecodedPictureForDisplay(int8_t idx, VulkanVideoDisplayPictureInfo *) override {
        if (idx < 0 || idx >= 32 || !pics[idx].frame->buf[0]) return idx;    // was not decoded
        if (out.size() >= kMaxPictures) { fail(AVERROR_INVALIDDATA); return idx; }
        AVFrame *f = av_frame_alloc();
        if (!f || av_frame_ref(f, pics[idx].frame) < 0) { av_frame_free(&f); fail(AVERROR(ENOMEM)); return idx; }
        // VP9 and AV1 can show an old picture again: it belongs to the packet that shows it.
        if (!reorders() && pkt) { f->opaque = pkt->opaque; f->pts = pkt->pts; }
        if (avctx->codec_id == AV_CODEC_ID_AV1) attachHdr(f);  // a shown-again picture gets today's values
        out.push_back(f);
        return idx;
    }
};

Dec *dec(AVCodecContext *c) { return c ? (Dec *)c->priv_data : nullptr; }

// Nothing may throw into the Objective-C caller.
template <class F> int guarded(F f) {
    try { return f(); } catch (const std::bad_alloc &) { return AVERROR(ENOMEM); } catch (...) { return AVERROR_EXTERNAL; }
}

} // namespace

const AVCodec *avcodec_find_decoder(enum AVCodecID id) {
    // MPEG-2 and JPEG only carry parameters for the MFX path; opening them here fails.
    static const AVCodec codecs[] = {
        {"mpeg2video", AV_CODEC_ID_MPEG2VIDEO, AV_CODEC_CAP_DELAY}, {"mjpeg", AV_CODEC_ID_MJPEG, 0},
        {"h264", AV_CODEC_ID_H264, AV_CODEC_CAP_DELAY}, {"hevc", AV_CODEC_ID_HEVC, AV_CODEC_CAP_DELAY},
        {"vp9", AV_CODEC_ID_VP9, 0}, {"av1", AV_CODEC_ID_AV1, 0}};
    for (const AVCodec &c : codecs) if (c.id == id) return &c;
    return nullptr;
}

AVCodecContext *avcodec_alloc_context3(const AVCodec *codec) {
    AVCodecContext *c = (AVCodecContext *)av_mallocz(sizeof *c);
    if (!c) return nullptr;
    c->codec = codec;
    c->codec_id = codec ? codec->id : AV_CODEC_ID_NONE;
    c->pix_fmt = c->sw_pix_fmt = AV_PIX_FMT_NONE;
    c->thread_count = 1;
    return c;
}

void avcodec_free_context(AVCodecContext **pc) {
    if (!pc || !*pc) return;
    AVCodecContext *c = *pc;
    delete dec(c);
    av_free(c->extradata);
    av_buffer_unref(&c->hw_device_ctx);
    av_free(c);
    *pc = nullptr;
}

int avcodec_open2(AVCodecContext *c, const AVCodec *, AVDictionary **) {
    if (!c || c->priv_data) return AVERROR(EINVAL);
    return guarded([c] {
        Dec *d = new Dec(c);
        int e = AVERROR(ENOMEM);
        try { e = d->open(); } catch (const std::bad_alloc &) {}
        if (e < 0) delete d; else c->priv_data = d;
        return e;
    });
}

int avcodec_is_open(AVCodecContext *c) { return dec(c) != nullptr; }

int avcodec_send_packet(AVCodecContext *c, const AVPacket *p) {
    return dec(c) ? guarded([&] { return dec(c)->send(p); }) : AVERROR(EINVAL);
}

int avcodec_receive_frame(AVCodecContext *c, AVFrame *f) { return dec(c) ? dec(c)->receive(f) : AVERROR(EINVAL); }

void avcodec_flush_buffers(AVCodecContext *c) {
    if (dec(c)) (void)guarded([&] { dec(c)->flush(); return 0; });
}

void xevdec_ff_prepare_nontemporal_packet(AVCodecContext *) {}   // FlushDisplay leaves later, lower POCs displayable

int xevdec_packet_pictures(AVCodecContext *c) { return dec(c) ? dec(c)->pictures : 0; }

int xevdec_ff_flush_nontemporal_frame(AVCodecContext *c, AVFrame *f) {
    Dec *d = dec(c);
    if (!d || !f) return AVERROR(EINVAL);
    if (d->out.empty()) (void)guarded([&] { d->parser->FlushDisplay(); return 0; });
    return d->receive(f);
}

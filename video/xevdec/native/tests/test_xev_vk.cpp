/* SPDX-License-Identifier: MIT
 * xev_vk.cpp against the real driver. Usage: test_xev_vk [nodecode]   (nodecode: run with XEGFX_NO_VIDEO_DECODE=1) */
#undef NDEBUG
#include "xev_vk.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>

#define FF "ffmpeg"
#ifndef CLIP
#define CLIP "vp9-short.mp4"   /* any short VP9 MP4 */
#endif

static std::vector<uint8_t> readFile(const std::string &path) {
    FILE *f = fopen(path.c_str(), "rb");
    assert(f);
    std::vector<uint8_t> v;
    uint8_t buf[65536];
    for (size_t n; (n = fread(buf, 1, sizeof(buf), f));) v.insert(v.end(), buf, buf + n);
    fclose(f);
    return v;
}

/* ---- minimal VP9 uncompressed header parser, profile 0 ---- */

struct Br {
    const uint8_t *p;
    size_t bit = 0;
    uint32_t f(int n) {
        uint32_t v = 0;
        while (n--) v = v << 1 | (p[bit >> 3] >> (7 - (bit & 7)) & 1), bit++;
        return v;
    }
    int su(int n) { int v = f(n); return f(1) ? -v : v; }
};

struct Vbi { AVBufferRef *pic = nullptr; int slot = -1; uint32_t w = 0, h = 0; };

struct Vp9 {
    XevVk *vk;
    Vbi vbi[8];
    int8_t refDeltas[4] = {1, 0, -1, -1}, modeDeltas[2] = {0, 0};
    StdVideoVP9Segmentation seg = {};
    uint32_t lastW = 0, lastH = 0;
    bool lastShow = false, lastIntra = false;
    bool dstAsRef = false;   /* also list the output picture as a reference (H.264 second field shape) */

    ~Vp9() { clear(); }
    void clear() {
        for (auto &v : vbi) av_buffer_unref(&v.pic), v = Vbi();
        lastShow = false;
    }

    /* decodes one frame; *out is a new reference to the picture to show, or NULL */
    void frame(const uint8_t *data, size_t size, AVBufferRef **out, uint32_t *ow, uint32_t *oh) {
        Br b{data};
        *out = nullptr;
        assert(b.f(2) == 2);
        assert(b.f(2) == 0);
        if (b.f(1)) {
            Vbi &v = vbi[b.f(3)];
            *out = av_buffer_ref(v.pic), *ow = v.w, *oh = v.h;
            return;
        }
        StdVideoDecodeVP9PictureInfo std = {};
        StdVideoVP9ColorConfig color = {{}, 8, 1, 1, 0, STD_VIDEO_VP9_COLOR_SPACE_BT_601};
        const bool key = !b.f(1);
        std.frame_type = key ? STD_VIDEO_VP9_FRAME_TYPE_KEY : STD_VIDEO_VP9_FRAME_TYPE_NON_KEY;
        std.flags.show_frame = b.f(1);
        std.flags.error_resilient_mode = b.f(1);
        uint32_t w = 0, h = 0;
        int refIdx[3] = {};
        auto size_ = [&] { w = b.f(16) + 1, h = b.f(16) + 1; };
        auto renderSize = [&] { if (b.f(1)) b.f(16), b.f(16); };
        if (key) {
            assert(b.f(24) == 0x498342);
            color.color_space = (StdVideoVP9ColorSpace)b.f(3);
            color.flags.color_range = b.f(1);
            std.refresh_frame_flags = 0xff;
            size_(), renderSize();
        } else {
            std.flags.intra_only = std.flags.show_frame ? 0 : b.f(1);
            std.reset_frame_context = std.flags.error_resilient_mode ? 0 : b.f(2);
            if (std.flags.intra_only) {
                assert(b.f(24) == 0x498342);
                std.refresh_frame_flags = b.f(8);
                size_(), renderSize();
            } else {
                std.refresh_frame_flags = b.f(8);
                for (int i = 0; i < 3; i++) {
                    refIdx[i] = b.f(3);
                    std.ref_frame_sign_bias_mask |= b.f(1) << (i + 1);
                }
                bool found = false;
                for (int i = 0; i < 3 && !found; i++)
                    if ((found = b.f(1))) w = vbi[refIdx[i]].w, h = vbi[refIdx[i]].h;
                if (!found) size_();
                renderSize();
                std.flags.allow_high_precision_mv = b.f(1);
                static const int remap[4] = {1, 0, 2, 3};
                std.interpolation_filter = b.f(1) ? STD_VIDEO_VP9_INTERPOLATION_FILTER_SWITCHABLE
                                                  : (StdVideoVP9InterpolationFilter)remap[b.f(2)];
            }
        }
        if (!std.flags.error_resilient_mode) {
            std.flags.refresh_frame_context = b.f(1);
            std.flags.frame_parallel_decoding_mode = b.f(1);
        } else {
            std.flags.frame_parallel_decoding_mode = 1;
        }
        std.frame_context_idx = b.f(2);
        const bool intra = key || std.flags.intra_only;
        if (intra || std.flags.error_resilient_mode) {
            const int8_t r[4] = {1, 0, -1, -1};
            memcpy(refDeltas, r, 4);
            memset(modeDeltas, 0, 2);
            seg = {};
        }

        StdVideoVP9LoopFilter lf = {};
        lf.loop_filter_level = b.f(6);
        lf.loop_filter_sharpness = b.f(3);
        if ((lf.flags.loop_filter_delta_enabled = b.f(1)) && (lf.flags.loop_filter_delta_update = b.f(1))) {
            for (int i = 0; i < 4; i++)
                if (b.f(1)) refDeltas[i] = b.su(6), lf.update_ref_delta |= 1 << i;
            for (int i = 0; i < 2; i++)
                if (b.f(1)) modeDeltas[i] = b.su(6), lf.update_mode_delta |= 1 << i;
        }
        memcpy(lf.loop_filter_ref_deltas, refDeltas, 4);
        memcpy(lf.loop_filter_mode_deltas, modeDeltas, 2);
        std.base_q_idx = b.f(8);
        std.delta_q_y_dc = b.f(1) ? b.su(4) : 0;
        std.delta_q_uv_dc = b.f(1) ? b.su(4) : 0;
        std.delta_q_uv_ac = b.f(1) ? b.su(4) : 0;

        seg.flags.segmentation_update_map = seg.flags.segmentation_temporal_update = seg.flags.segmentation_update_data = 0;
        if ((std.flags.segmentation_enabled = b.f(1))) {
            if ((seg.flags.segmentation_update_map = b.f(1))) {
                for (auto &p : seg.segmentation_tree_probs) p = b.f(1) ? b.f(8) : 255;
                seg.flags.segmentation_temporal_update = b.f(1);
                for (auto &p : seg.segmentation_pred_prob)
                    p = seg.flags.segmentation_temporal_update && b.f(1) ? b.f(8) : 255;
            }
            if ((seg.flags.segmentation_update_data = b.f(1))) {
                seg.flags.segmentation_abs_or_delta_update = b.f(1);
                static const int bits[4] = {8, 6, 2, 0};
                for (int i = 0; i < 8; i++) {
                    seg.FeatureEnabled[i] = 0;
                    for (int j = 0; j < 4; j++) {
                        seg.FeatureData[i][j] = 0;
                        if (!b.f(1)) continue;
                        seg.FeatureEnabled[i] |= 1 << j;
                        int v = b.f(bits[j]);
                        seg.FeatureData[i][j] = j < 2 && b.f(1) ? -v : v;
                    }
                }
            }
        }
        const uint32_t sbCols = (w + 63) / 64;
        int minLog = 0, maxLog = 1;
        while ((64u << minLog) < sbCols) minLog++;
        while ((sbCols >> maxLog) >= 4) maxLog++;
        maxLog--;
        std.tile_cols_log2 = minLog;
        while (std.tile_cols_log2 < maxLog && b.f(1)) std.tile_cols_log2++;
        std.tile_rows_log2 = b.f(1);
        if (std.tile_rows_log2) std.tile_rows_log2 += b.f(1);
        const uint32_t headerSize = b.f(16);
        std.flags.UsePrevFrameMvs = !std.flags.error_resilient_mode && lastShow && !lastIntra && w == lastW && h == lastH;
        std.pColorConfig = &color;
        std.pLoopFilter = &lf;
        std.pSegmentation = &seg;

        VkVideoDecodeVP9PictureInfoKHR pic = {};
        pic.sType = VK_STRUCTURE_TYPE_VIDEO_DECODE_VP9_PICTURE_INFO_KHR;
        pic.pStdPictureInfo = &std;
        pic.compressedHeaderOffset = (b.bit + 7) / 8;
        pic.tilesOffset = pic.compressedHeaderOffset + headerSize;

        int slot = 0;
        for (bool used = true; used; slot += used) {
            used = false;
            for (auto &v : vbi) used |= v.pic && v.slot == slot;
        }
        AVBufferRef *dst = vk->acquirePicture(w, h);
        assert(dst);

        XevDecode d = {};
        VkVideoPictureResourceInfoKHR res[5] = {};
        VkVideoReferenceSlotInfoKHR slots[5] = {};
        auto fill = [&](int i, int idx, uint32_t cw, uint32_t ch) {
            res[i].sType = VK_STRUCTURE_TYPE_VIDEO_PICTURE_RESOURCE_INFO_KHR;
            res[i].codedExtent = {cw, ch};
            slots[i].sType = VK_STRUCTURE_TYPE_VIDEO_REFERENCE_SLOT_INFO_KHR;
            slots[i].slotIndex = idx;
            slots[i].pPictureResource = &res[i];
        };
        int nbRefs = 0;
        for (int i = 0; i < 3; i++) {
            pic.referenceNameSlotIndices[i] = -1;
            if (intra) continue;
            Vbi &v = vbi[refIdx[i]];
            assert(v.pic);
            pic.referenceNameSlotIndices[i] = v.slot;
            bool seen = false;
            for (int j = 0; j < nbRefs; j++) seen |= slots[j].slotIndex == v.slot;
            if (seen) continue;
            fill(nbRefs, v.slot, v.w, v.h);
            d.refs[nbRefs++] = v.pic;
        }
        fill(4, slot, w, h);    /* setup */
        if (dstAsRef && intra) {
            fill(nbRefs, slot, w, h);
            d.refs[nbRefs++] = dst;
        }

        VkVideoDecodeInfoKHR info = {};
        info.sType = VK_STRUCTURE_TYPE_VIDEO_DECODE_INFO_KHR;
        info.pNext = &pic;
        info.dstPictureResource = res[4];
        info.pSetupReferenceSlot = &slots[4];
        info.referenceSlotCount = nbRefs;
        info.pReferenceSlots = slots;
        d.info = &info;
        d.dst = dst;
        d.bits = vk->acquireBits(size);
        assert(d.bits && d.bits->size >= size);
        memcpy(d.bits->data, data, size);
        d.bitsSize = size;
        int err = vk->decode(d);
        assert(!err);

        for (int i = 0; i < 8; i++)
            if (std.refresh_frame_flags >> i & 1) {
                av_buffer_unref(&vbi[i].pic);
                vbi[i] = {av_buffer_ref(dst), slot, w, h};
            }
        lastW = w, lastH = h, lastShow = std.flags.show_frame, lastIntra = intra;
        if (std.flags.show_frame) *out = av_buffer_ref(dst), *ow = w, *oh = h;
        av_buffer_unref(&dst);
    }
};

/* wraps a picture in the AVFrame xevdec.m would get */
static AVFrame *asFrame(XevVk *vk, AVBufferRef *pic, uint32_t w, uint32_t h) {
    AVFrame *f = av_frame_alloc();
    f->format = AV_PIX_FMT_VULKAN;
    f->width = w, f->height = h;
    f->buf[0] = av_buffer_ref(pic);
    f->data[0] = f->buf[0]->data;
    f->hw_frames_ctx = vk->framesContext(pic);
    assert(f->hw_frames_ctx);
    return f;
}

static int badFrames(AVFrame *hw, const uint8_t *ref) {
    AVFrame *sw = av_frame_alloc();
    int e = av_hwframe_transfer_data(sw, hw, 0);
    if (e) printf("transfer_data: %d\n", e);
    assert(!e);
    assert(sw->format == AV_PIX_FMT_NV12 && sw->width == hw->width && sw->height == hw->height);
    int bad = 0;
    for (int y = 0; y < sw->height && !bad; y++)
        bad |= !!memcmp(sw->data[0] + y * sw->linesize[0], ref + y * sw->width, sw->width);
    ref += (size_t)sw->width * sw->height;
    for (int y = 0; y < sw->height / 2 && !bad; y++)
        bad |= !!memcmp(sw->data[1] + y * sw->linesize[1], ref + y * sw->width, sw->width);
    av_frame_free(&sw);
    return bad;
}

static AVBufferRef *newDevice() {
    AVBufferRef *dev = nullptr;
    int e = av_hwdevice_ctx_create(&dev, AV_HWDEVICE_TYPE_VULKAN, nullptr, nullptr, 0);
    assert(!e && dev);
    return dev;
}

static void testDevice() {
    AVBufferRef *dev = nullptr;
    setenv("XEGFX_VK_LIB", "/usr/lib/libz.1.dylib", 1);     /* opens, is no Vulkan driver */
    assert(av_hwdevice_ctx_create(&dev, AV_HWDEVICE_TYPE_VULKAN, nullptr, nullptr, 0) < 0 && !dev);
    unsetenv("XEGFX_VK_LIB");
    assert(!XevVk::create(nullptr));
    for (int i = 0; i < 2; i++) {
        dev = newDevice();
        AVVulkanDeviceContext *hw = (AVVulkanDeviceContext *)((AVHWDeviceContext *)dev->data)->hwctx;
        assert(hw->inst && hw->phys_dev && hw->act_dev && hw->get_proc_addr && hw->nb_qf > 0);
        bool hostExt = false;
        for (int j = 0; j < hw->nb_enabled_dev_extensions; j++)
            hostExt |= !strcmp(hw->enabled_dev_extensions[j], "VK_EXT_external_memory_host");
        assert(hostExt);
        for (int j = 0; j < hw->nb_qf; j++)
            for (int k = 0; k < hw->qf[j].num; k++) {
                hw->lock_queue((AVHWDeviceContext *)dev->data, hw->qf[j].idx, k);
                hw->unlock_queue((AVHWDeviceContext *)dev->data, hw->qf[j].idx, k);
            }
        XevVk *vk = XevVk::create(dev);
        assert(vk);
        av_buffer_unref(&dev);      /* the runtime keeps the device */
        delete vk;
    }
    puts("PASS device create/destroy, bad library");
}

static const XevSeq kVp9 = {VK_VIDEO_CODEC_OPERATION_DECODE_VP9_BIT_KHR, STD_VIDEO_VP9_PROFILE_0, 8, false, 1280, 720, 9};

static void testPool(AVBufferRef *dev) {
    XevVk *vk = XevVk::create(dev);
    XevSeq s = kVp9;
    s.bitDepth = 12;
    assert(vk->configure(s) == AVERROR(ENOSYS));
    s = kVp9, s.width = 100000;
    assert(vk->configure(s) == AVERROR(ENOSYS));
    s = kVp9, s.dpbSlots = 99;
    assert(vk->configure(s) == AVERROR(ENOSYS));
    s = kVp9, s.op = VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR, s.stdProfile = STD_VIDEO_H265_PROFILE_IDC_SCC_EXTENSIONS;
    assert(vk->configure(s) == AVERROR(ENOSYS));
    assert(!vk->acquirePicture(64, 64));    /* not configured */
    puts("PASS unsupported profile/depth/size give ENOSYS");

    /* every codec makes a session and pictures; download of a never-written picture transitions it */
    const XevSeq all[] = {
        {VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR, STD_VIDEO_H264_PROFILE_IDC_HIGH, 8, true, 1920, 1088, 17},
        {VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR, STD_VIDEO_H265_PROFILE_IDC_MAIN_10, 10, false, 1280, 720, 16},
        {VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR, STD_VIDEO_AV1_PROFILE_MAIN, 10, false, 1280, 720, 9},
        kVp9};
    for (const XevSeq &q : all) {
        assert(!vk->configure(q) && !vk->configure(q));
        AVBufferRef *p = vk->acquirePicture(q.width - 1, q.height);
        assert(p);
        AVFrame *hw = asFrame(vk, p, 320, 240), *sw = av_frame_alloc();
        AVHWFramesContext *fc = (AVHWFramesContext *)hw->hw_frames_ctx->data;
        assert(fc->width >= (int)q.width - 1 && !(fc->width & 1) && !(fc->height & 1) && fc->device_ref && fc->device_ctx);
        assert(fc->sw_format == (q.bitDepth == 8 ? AV_PIX_FMT_NV12 : AV_PIX_FMT_P010LE));
        assert(!av_hwframe_transfer_data(sw, hw, 0) && sw->format == fc->sw_format && sw->width == 320);
        /* preset destination, smaller than the picture, with its own stride */
        std::vector<uint8_t> y(700 * 100), uv(700 * 50);
        AVFrame *pre = av_frame_alloc();
        pre->format = fc->sw_format, pre->width = 100, pre->height = 100;
        pre->data[0] = y.data(), pre->data[1] = uv.data(), pre->linesize[0] = pre->linesize[1] = 700;
        assert(!av_hwframe_transfer_data(pre, hw, 0));
        pre->format = AV_PIX_FMT_YUV420P;
        assert(av_hwframe_transfer_data(pre, hw, 0) == AVERROR(EINVAL));
        av_frame_free(&pre), av_frame_free(&sw), av_frame_free(&hw);
        av_buffer_unref(&p);
    }
    puts("PASS H.264/H.265/AV1/VP9 sessions, NV12 and P010 download");

    AVBufferRef *a = vk->acquirePicture(1280, 720);
    uint8_t *first = a->data;
    AVBufferRef *a2 = av_buffer_ref(a);
    av_buffer_unref(&a);
    AVBufferRef *b = vk->acquirePicture(1280, 720);
    assert(b->data != first);
    av_buffer_unref(&a2);
    a = vk->acquirePicture(1280, 720);
    assert(a->data == first);
    AVBufferRef *small = vk->acquirePicture(640, 360);     /* new pool; a and b stay valid */
    assert(small && small->data != first);
    av_buffer_unref(&a);
    a = vk->acquirePicture(1280, 720);
    assert(a);
    puts("PASS picture recycling and size change");

    XevBits *x = vk->acquireBits(100);
    assert(x && x->size >= 100);
    memset(x->data, 1, x->size);
    vk->releaseBits(x);
    assert(vk->acquireBits(100) == x);
    XevBits *big = vk->acquireBits(3 << 20);
    assert(big && big->size >= 3 << 20 && big != x);
    vk->releaseBits(big), vk->releaseBits(x);
    assert(vk->acquireBits(3 << 20) == big);
    std::vector<XevBits *> held;
    for (XevBits *z; (z = vk->acquireBits(1));) held.push_back(z);
    assert(held.size() >= 16);
    for (XevBits *z : held) vk->releaseBits(z);
    vk->releaseBits(big);
    puts("PASS bitstream buffer pool");

    std::vector<AVBufferRef *> out = {a, b, small};
    for (int i = 0; i < 9; i++) out.push_back(vk->acquirePicture(1280, 720));
    AVFrame *keep = asFrame(vk, out[0], 1280, 720);
    std::thread t1([&] { for (int i = 0; i < 6; i++) av_buffer_unref(&out[i]); });
    for (int i = 0; i < 4; i++) {
        AVBufferRef *p = vk->acquirePicture(1280, 720);
        assert(p);
        av_buffer_unref(&p);
    }
    t1.join();
    delete vk;
    AVFrame *sw = av_frame_alloc();
    assert(!av_hwframe_transfer_data(sw, keep, 0));
    std::thread t2([&] { for (int i = 6; i < 9; i++) av_buffer_unref(&out[i]); });
    for (size_t i = 9; i < out.size(); i++) av_buffer_unref(&out[i]);
    t2.join();
    av_frame_free(&sw), av_frame_free(&keep);
    puts("PASS release from other threads and after XevVk is destroyed");
}

/* IVF packets split into frames (VP9 superframes) */
static std::vector<std::pair<const uint8_t *, size_t>> split(const std::vector<uint8_t> &ivf) {
    std::vector<std::pair<const uint8_t *, size_t>> out;
    for (size_t at = 32; at + 12 <= ivf.size();) {
        uint32_t n;
        memcpy(&n, &ivf[at], 4);
        const uint8_t *p = &ivf[at + 12];
        at += 12 + n;
        uint8_t m = p[n - 1];
        size_t mag = (m >> 3 & 3) + 1, count = (m & 7) + 1, index = 2 + mag * count;
        if ((m & 0xe0) == 0xc0 && n >= index && p[n - index] == m) {
            const uint8_t *s = p + n - index + 1, *q = p;
            for (size_t i = 0; i < count; i++) {
                size_t len = 0;
                for (size_t k = 0; k < mag; k++) len |= (size_t)*s++ << 8 * k;
                out.push_back({q, len});
                q += len;
            }
        } else {
            out.push_back({p, n});
        }
    }
    return out;
}

static void testDecode(AVBufferRef *dev, int frames, const std::string &tmp) {
    const std::string ivf = tmp + "/a.ivf", yuv = tmp + "/a.nv12";
    std::string cmd = std::string(FF " -v error -y -i " CLIP " -c copy -f ivf ") + ivf;
    assert(!system(cmd.c_str()));
    cmd = std::string(FF " -v error -y -i " CLIP " -frames:v ") + std::to_string(frames) +
          " -vf format=nv12 -f rawvideo " + yuv;
    assert(!system(cmd.c_str()));
    const std::vector<uint8_t> stream = readFile(ivf), ref = readFile(yuv);
    unlink(ivf.c_str()), unlink(yuv.c_str());
    const size_t frameSize = 1280 * 720 * 3 / 2;
    assert(ref.size() == frameSize * frames);
    const auto packets = split(stream);

    XevVk *vk = XevVk::create(dev);
    assert(!vk->configure(kVp9));
    Vp9 dec;
    dec.vk = vk;

    /* caller errors: the bitstream buffer is taken back each time */
    AVBufferRef *p = vk->acquirePicture(1280, 720);
    VkVideoDecodeInfoKHR info = {};
    info.sType = VK_STRUCTURE_TYPE_VIDEO_DECODE_INFO_KHR;
    VkVideoReferenceSlotInfoKHR missing = {};
    info.referenceSlotCount = 1;
    info.pReferenceSlots = &missing;
    XevDecode d = {};
    d.info = &info, d.dst = p, d.bitsSize = 16;
    for (int i = 0; i < 100; i++) {
        d.bits = vk->acquireBits(16);
        assert(d.bits && vk->decode(d) == AVERROR_INVALIDDATA);
    }
    av_buffer_unref(&p);
    puts("PASS missing reference gives INVALIDDATA");

    /* pass 1: key frame and first inter frame; 2: whole run with a second thread downloading; 3: after reset() */
    for (int pass = 0; pass < 3; pass++) {
        const int want = pass == 0 ? 2 : pass == 1 ? frames : 10;
        int shown = 0, bad = 0, workerBad = 0, firstBad = -1;
        std::thread worker;
        dec.dstAsRef = pass == 2;
        for (size_t i = 0; i < packets.size() && shown < want; i++) {
            AVBufferRef *pic;
            uint32_t w, h;
            dec.frame(packets[i].first, packets[i].second, &pic, &w, &h);
            if (!pic) continue;
            assert(w == 1280 && h == 720);
            AVFrame *hw = asFrame(vk, pic, w, h);
            const uint8_t *expect = &ref[shown * frameSize];
            if (pass == 1 && shown % 3) {
                if (shown % 3 == 1) {       /* concurrent with the following decodes */
                    if (worker.joinable()) worker.join();
                    worker = std::thread([hw, expect, &workerBad]() mutable {
                        workerBad += badFrames(hw, expect);
                        av_frame_free(&hw);
                    });
                    hw = nullptr;
                }
            } else {
                if (badFrames(hw, expect)) bad++, firstBad = firstBad < 0 ? shown : firstBad;
            }
            av_frame_free(&hw);
            av_buffer_unref(&pic);
            shown++;
        }
        if (worker.joinable()) worker.join();
        assert(shown == want);
        printf("%s VP9 pass %d: %d frames decoded, %d differ from software (first at %d)\n",
               bad + workerBad ? "FAIL" : "PASS", pass, shown, bad + workerBad, firstBad);
        assert(!(bad + workerBad));
        vk->reset();
        dec.clear();
    }

    /* destroy with work in flight and pictures still referenced */
    for (size_t i = 0; i < 6; i++) {
        AVBufferRef *pic;
        uint32_t w, h;
        dec.frame(packets[i].first, packets[i].second, &pic, &w, &h);
        av_buffer_unref(&pic);
    }
    delete vk;
    dec.clear();
    puts("PASS destroy with decodes in flight");
}

int main(int argc, char **argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    if (argc > 1 && !strcmp(argv[1], "nodecode")) {
        AVBufferRef *dev = nullptr;
        assert(av_hwdevice_ctx_create(&dev, AV_HWDEVICE_TYPE_VULKAN, nullptr, nullptr, 0) == AVERROR(ENOSYS) && !dev);
        puts("PASS no decode queue gives ENOSYS");
        return 0;
    }
    const int frames = argc > 1 ? atoi(argv[1]) : 150;
    testDevice();
    AVBufferRef *dev = newDevice();
    testPool(dev);
    char tmp[] = "/tmp/xevvk.XXXXXX";
    assert(mkdtemp(tmp));
    testDecode(dev, frames, tmp);
    rmdir(tmp);
    av_buffer_unref(&dev);
    puts("PASS all");
    return 0;
}

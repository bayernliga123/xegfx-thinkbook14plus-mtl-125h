// SPDX-License-Identifier: MIT
// CPU-only test of the whole decode path: the real xev_dec.cpp + parser + xev_bits.c + xev_av.c with a fake XevVk
// that checks every decode the GPU would receive. See ../README.md for build and run commands.
//   fuzz_parser check <clip.pk>...                      print nothing but failures; writes <clip>.got (pts order)
//   fuzz_parser fuzz <seed> <seconds> <clip.pk>...      all clips of one codec; XEV_THREAD=1: release on a thread
// A .pk file: u32 codec (0 h264, 1 hevc, 2 vp9, 3 av1), u32 extradata size, extradata, then per packet
// u32 size, i64 pts, bytes (as demuxed from MP4).
#include "../xev_bits.h"
#include "../xev_vk.h"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <set>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>
#include <mach/mach.h>

// ---------------------------------------------------------------- reporting and watchdog
static std::atomic<uint64_t> gSeed{0}, gProgress{0};
static std::atomic<int> gPacket{0};
static char gWhere[1024] = "-";

static void where() {
    char b[1200];
    int n = snprintf(b, sizeof b, "\nFAILING CASE: seed %llu packet %d (%s)\n",
                     (unsigned long long)gSeed.load(), gPacket.load(), gWhere);
    (void)!write(2, b, (size_t)n);
}
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "CHECK failed line %d: %s\n", __LINE__, #c); where(); _exit(3); } } while (0)

#if defined(__has_feature)
#if __has_feature(address_sanitizer) || __has_feature(thread_sanitizer)
extern "C" void __sanitizer_set_death_callback(void (*)(void));
#define HAS_DEATH 1
#endif
#endif

static void watchdog(size_t capMB) {
    uint64_t last = ~0ull;
    int still = 0;
    for (;;) {
        std::this_thread::sleep_for(std::chrono::milliseconds(500));
        mach_task_basic_info_data_t mi;
        mach_msg_type_number_t c = MACH_TASK_BASIC_INFO_COUNT;
        if (!task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&mi, &c) && mi.resident_size >> 20 > capMB) {
            fprintf(stderr, "MEMORY CAP: %llu MB\n", (unsigned long long)(mi.resident_size >> 20));
            where(); _exit(4);
        }
        const uint64_t p = gProgress;
        still = p == last ? still + 1 : 0;
        last = p;
        if (still > 40) { fprintf(stderr, "HANG: no progress for 20 s\n"); where(); _exit(5); }
    }
}

// ---------------------------------------------------------------- fake runtime
static std::atomic<int> gPictures{0}, gBits{0}, gContexts{0};
static std::atomic<uint64_t> gDecodes{0};

struct FakePic { uint32_t magic, w, h, depth, op; std::atomic<bool> decoded{false}; };

static std::atomic<uint8_t> gSink;
static void touch(const void *p, size_t n) {
    const uint8_t *b = (const uint8_t *)p;
    uint8_t x = 0;
    for (size_t i = 0; i < n; i++) x ^= b[i];
    gSink.store(x, std::memory_order_relaxed);
}
#define T(p) touch((p), sizeof *(p))

static void freePic(void *o, uint8_t *) { gPictures--; delete (FakePic *)o; }
static void freeCtx(void *, uint8_t *d) { gContexts--; free(d); }

struct FakeVk final : XevVk {
    XevSeq seq{};
    bool configured = false;

    int configure(const XevSeq &s) override {
        if ((s.bitDepth != 8 && s.bitDepth != 10) || s.width > 8192 || s.height > 8192 || !s.width || !s.height ||
            s.dpbSlots > 17 || (s.op == VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR && (s.width > 4096 || s.height > 4096)))
            return AVERROR(ENOSYS);
        seq = s;
        configured = true;
        return 0;
    }
    AVBufferRef *acquirePicture(uint32_t w, uint32_t h) override {
        if (!configured || !w || !h || w > 8192 || h > 8192) return nullptr;
        CHECK(gPictures < 200);     // bounded: 32 parser pictures + the output queue
        FakePic *p = new FakePic{0x50494331, (w + 15) & ~15u, (h + 15) & ~15u, seq.bitDepth, (uint32_t)seq.op};
        AVBufferRef *r = av_buffer_create((uint8_t *)p, sizeof *p, freePic, p, 0);
        CHECK(r);
        gPictures++;
        return r;
    }
    AVBufferRef *framesContext(AVBufferRef *) override {
        uint8_t *d = (uint8_t *)malloc(1);
        AVBufferRef *r = av_buffer_create(d, 1, freeCtx, nullptr, 0);
        CHECK(r);
        gContexts++;
        return r;
    }
    XevBits *acquireBits(size_t n) override {
        CHECK(n && n < (1u << 28));
        uint8_t *d = (uint8_t *)malloc(n);      // exact size: ASan sees any overflow
        CHECK(d);
        gBits++;
        return new XevBits{VK_NULL_HANDLE, d, n};
    }
    void releaseBits(XevBits *b) override { gBits--; free(b->data); delete b; }
    void reset() override {}
    int decode(const XevDecode &d) override {
        check(d);
        releaseBits(d.bits);
        gDecodes++;
        return 0;
    }

    void check(const XevDecode &d) {
        CHECK(configured && d.info && d.dst && d.bits && d.bitsSize && d.bitsSize <= d.bits->size);
        const VkVideoDecodeInfoKHR &in = *d.info;
        const uint8_t *bits = d.bits->data;
        const size_t len = d.bitsSize;
        touch(bits, len);
        FakePic *dst = (FakePic *)d.dst->data;
        CHECK(dst->magic == 0x50494331 && dst->depth == seq.bitDepth && dst->op == (uint32_t)seq.op);
        CHECK(in.referenceSlotCount <= 16);
        const VkExtent2D ext = in.dstPictureResource.codedExtent;
        CHECK(ext.width <= dst->w && ext.height <= dst->h);
        const bool vpx = seq.op == VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR ||
                         seq.op == VK_VIDEO_CODEC_OPERATION_DECODE_VP9_BIT_KHR;
        uint32_t slots = 0;
        for (uint32_t i = 0; i < in.referenceSlotCount; i++) {
            const VkVideoReferenceSlotInfoKHR &s = in.pReferenceSlots[i];
            CHECK(s.slotIndex >= 0 && (uint32_t)s.slotIndex < seq.dpbSlots);
            CHECK(!(slots & (1u << s.slotIndex)));
            slots |= 1u << s.slotIndex;
            CHECK(s.pPictureResource && d.refs[i]);
            FakePic *r = (FakePic *)d.refs[i]->data;
            CHECK(r->magic == 0x50494331 && r->decoded && r->depth == dst->depth && r->op == dst->op);
            const VkExtent2D re = s.pPictureResource->codedExtent;
            CHECK(re.width <= r->w && re.height <= r->h);
            if (!vpx) CHECK(r->w == dst->w && r->h == dst->h);      // no reference scaling in H.26x
        }
        if (const VkVideoReferenceSlotInfoKHR *s = in.pSetupReferenceSlot) {
            CHECK(s->slotIndex >= 0 && (uint32_t)s->slotIndex < seq.dpbSlots && s->pPictureResource);
            const VkExtent2D e = s->pPictureResource->codedExtent;
            CHECK(e.width <= dst->w && e.height <= dst->h);
        }
        switch (seq.op) {
        case VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR: h264(d, dst); break;
        case VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR: h265(d, dst, slots); break;
        case VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR: av1(d, slots); break;
        case VK_VIDEO_CODEC_OPERATION_DECODE_VP9_BIT_KHR: vp9(d, slots); break;
        default: CHECK(0);
        }
        dst->decoded = true;
    }

    static void sliceOffsets(const XevDecode &d, const uint32_t *o, uint32_t n) {
        CHECK(n && o);
        for (uint32_t i = 0; i < n; i++) {
            CHECK((uint64_t)o[i] + 3 < d.bitsSize);
            CHECK(!d.bits->data[o[i]] && !d.bits->data[o[i] + 1] && d.bits->data[o[i] + 2] == 1);
            CHECK(!i || o[i] > o[i - 1]);
        }
    }

    void h264(const XevDecode &d, const FakePic *dst) {
        const auto *p = (const VkVideoDecodeH264PictureInfoKHR *)d.info->pNext;
        CHECK(p && p->pStdPictureInfo);
        T(p->pStdPictureInfo);
        sliceOffsets(d, p->pSliceOffsets, p->sliceCount);
        const auto *inl = (const VkVideoDecodeH264InlineSessionParametersInfoKHR *)p->pNext;
        CHECK(inl && inl->pStdSPS && inl->pStdPPS);
        const StdVideoH264SequenceParameterSet *s = inl->pStdSPS;
        T(s); T(inl->pStdPPS);
        if (s->pOffsetForRefFrame) touch(s->pOffsetForRefFrame, 4u * s->num_ref_frames_in_pic_order_cnt_cycle);
        if (s->pScalingLists) T(s->pScalingLists);
        if (s->flags.vui_parameters_present_flag && s->pSequenceParameterSetVui) {
            T(s->pSequenceParameterSetVui);
            if (s->pSequenceParameterSetVui->pHrdParameters) T(s->pSequenceParameterSetVui->pHrdParameters);
        }
        if (inl->pStdPPS->pScalingLists) T(inl->pStdPPS->pScalingLists);
        const uint32_t field = s->flags.frame_mbs_only_flag ? 1 : 2;
        CHECK((s->pic_width_in_mbs_minus1 + 1) * 16 <= dst->w);
        CHECK((s->pic_height_in_map_units_minus1 + 1) * 16 * field <= dst->h);
        CHECK(8u + s->bit_depth_luma_minus8 == dst->depth && 8u + s->bit_depth_chroma_minus8 == dst->depth);
        CHECK(s->chroma_format_idc == STD_VIDEO_H264_CHROMA_FORMAT_IDC_420);
        CHECK(inl->pStdPPS->num_ref_idx_l0_default_active_minus1 < 32 && inl->pStdPPS->num_ref_idx_l1_default_active_minus1 < 32);
    }

    static void profileDpb(const StdVideoH265ProfileTierLevel *p, const StdVideoH265DecPicBufMgr *m) {
        if (p) T(p);
        if (m) T(m);
    }

    void h265(const XevDecode &d, const FakePic *dst, uint32_t slots) {
        const auto *p = (const VkVideoDecodeH265PictureInfoKHR *)d.info->pNext;
        CHECK(p && p->pStdPictureInfo);
        const StdVideoDecodeH265PictureInfo *std = p->pStdPictureInfo;
        T(std);
        sliceOffsets(d, p->pSliceSegmentOffsets, p->sliceSegmentCount);
        const uint8_t *sets[3] = {std->RefPicSetStCurrBefore, std->RefPicSetStCurrAfter, std->RefPicSetLtCurr};
        for (const uint8_t *set : sets)
            for (int i = 0; i < 8; i++) CHECK(set[i] == 0xff || (set[i] < 32 && (slots & (1u << set[i]))));
        const auto *inl = (const VkVideoDecodeH265InlineSessionParametersInfoKHR *)p->pNext;
        CHECK(inl && inl->pStdSPS && inl->pStdPPS && inl->pStdVPS);
        const StdVideoH265VideoParameterSet *v = inl->pStdVPS;
        const StdVideoH265SequenceParameterSet *s = inl->pStdSPS;
        const StdVideoH265PictureParameterSet *q = inl->pStdPPS;
        T(v); T(s); T(q);
        profileDpb(v->pProfileTierLevel, v->pDecPicBufMgr);
        if (v->pHrdParameters) T(v->pHrdParameters);
        profileDpb(s->pProfileTierLevel, s->pDecPicBufMgr);
        if (s->pScalingLists) T(s->pScalingLists);
        CHECK(s->num_short_term_ref_pic_sets <= 64);
        if (s->pShortTermRefPicSet) touch(s->pShortTermRefPicSet, s->num_short_term_ref_pic_sets * sizeof *s->pShortTermRefPicSet);
        if (s->flags.long_term_ref_pics_present_flag && s->pLongTermRefPicsSps) T(s->pLongTermRefPicsSps);
        if (s->flags.vui_parameters_present_flag && s->pSequenceParameterSetVui) {
            T(s->pSequenceParameterSetVui);
            if (s->pSequenceParameterSetVui->pHrdParameters) T(s->pSequenceParameterSetVui->pHrdParameters);
        }
        if (s->pPredictorPaletteEntries) T(s->pPredictorPaletteEntries);
        if (q->pScalingLists) T(q->pScalingLists);
        if (q->pPredictorPaletteEntries) T(q->pPredictorPaletteEntries);
        CHECK(s->pic_width_in_luma_samples <= dst->w && s->pic_height_in_luma_samples <= dst->h);
        CHECK(8u + s->bit_depth_luma_minus8 == dst->depth && 8u + s->bit_depth_chroma_minus8 == dst->depth);
        CHECK(s->chroma_format_idc == STD_VIDEO_H265_CHROMA_FORMAT_IDC_420);
        const int ctb = s->log2_min_luma_coding_block_size_minus3 + 3 + s->log2_diff_max_min_luma_coding_block_size;
        CHECK(ctb >= 4 && ctb <= 6);
        if (q->flags.tiles_enabled_flag) {
            const uint32_t wc = (s->pic_width_in_luma_samples + (1u << ctb) - 1) >> ctb;
            const uint32_t hc = (s->pic_height_in_luma_samples + (1u << ctb) - 1) >> ctb;
            CHECK(q->num_tile_columns_minus1 < 20 && q->num_tile_rows_minus1 < 22);
            CHECK(q->num_tile_columns_minus1 < wc && q->num_tile_rows_minus1 < hc);
            if (!q->flags.uniform_spacing_flag) {
                uint32_t w = 0, h = 0;
                for (int i = 0; i < q->num_tile_columns_minus1; i++) w += q->column_width_minus1[i] + 1u;
                for (int i = 0; i < q->num_tile_rows_minus1; i++) h += q->row_height_minus1[i] + 1u;
                CHECK(w < wc && h < hc);
            }
        }
        CHECK(q->num_ref_idx_l0_default_active_minus1 < 15 && q->num_ref_idx_l1_default_active_minus1 < 15);
    }

    void av1(const XevDecode &d, uint32_t slots) {
        const auto *p = (const VkVideoDecodeAV1PictureInfoKHR *)d.info->pNext;
        CHECK(p && p->pStdPictureInfo);
        const StdVideoDecodeAV1PictureInfo *s = p->pStdPictureInfo;
        T(s);
        for (int i = 0; i < STD_VIDEO_AV1_REFS_PER_FRAME; i++) {
            const int r = p->referenceNameSlotIndices[i];
            CHECK(r == -1 || (r >= 0 && r < 32 && (slots & (1u << r))));
        }
        CHECK(p->frameHeaderOffset < d.bitsSize);
        CHECK(p->tileCount && p->tileCount <= 512 && p->pTileOffsets && p->pTileSizes);
        for (uint32_t i = 0; i < p->tileCount; i++)
            CHECK(p->pTileSizes[i] && (uint64_t)p->pTileOffsets[i] + p->pTileSizes[i] <= d.bitsSize);
        const StdVideoAV1TileInfo *ti = s->pTileInfo;
        CHECK(ti);
        T(ti);
        CHECK(ti->TileCols && ti->TileCols <= 64 && ti->TileRows && ti->TileRows <= 64);
        CHECK(p->tileCount <= (uint32_t)ti->TileCols * ti->TileRows);
        touch(ti->pMiColStarts, (ti->TileCols + 1) * sizeof *ti->pMiColStarts);
        touch(ti->pMiRowStarts, (ti->TileRows + 1) * sizeof *ti->pMiRowStarts);
        touch(ti->pWidthInSbsMinus1, ti->TileCols * sizeof *ti->pWidthInSbsMinus1);
        touch(ti->pHeightInSbsMinus1, ti->TileRows * sizeof *ti->pHeightInSbsMinus1);
        if (s->pQuantization) T(s->pQuantization);
        if (s->pSegmentation) T(s->pSegmentation);
        if (s->pLoopFilter) T(s->pLoopFilter);
        if (s->pCDEF) T(s->pCDEF);
        if (s->pLoopRestoration) T(s->pLoopRestoration);
        if (s->pGlobalMotion) T(s->pGlobalMotion);
        if (s->pFilmGrain) T(s->pFilmGrain);
        const auto *inl = (const VkVideoDecodeAV1InlineSessionParametersInfoKHR *)p->pNext;
        CHECK(inl && inl->pStdSequenceHeader);
        const StdVideoAV1SequenceHeader *h = inl->pStdSequenceHeader;
        T(h);
        if (h->pColorConfig) { T(h->pColorConfig); CHECK(h->pColorConfig->BitDepth == seq.bitDepth); }
        if (h->pTimingInfo) T(h->pTimingInfo);
        for (uint32_t i = 0; i < d.info->referenceSlotCount; i++) {
            const auto *ri = (const VkVideoDecodeAV1DpbSlotInfoKHR *)d.info->pReferenceSlots[i].pNext;
            CHECK(ri && ri->pStdReferenceInfo);
            T(ri->pStdReferenceInfo);
        }
    }

    void vp9(const XevDecode &d, uint32_t slots) {
        const auto *p = (const VkVideoDecodeVP9PictureInfoKHR *)d.info->pNext;
        CHECK(p && p->pStdPictureInfo);
        const StdVideoDecodeVP9PictureInfo *s = p->pStdPictureInfo;
        T(s);
        for (int i = 0; i < STD_VIDEO_VP9_REFS_PER_FRAME; i++) {
            const int r = p->referenceNameSlotIndices[i];
            CHECK(r == -1 || (r >= 0 && r < 32 && (slots & (1u << r))));
        }
        CHECK(p->uncompressedHeaderOffset <= p->compressedHeaderOffset && p->compressedHeaderOffset <= p->tilesOffset &&
              p->tilesOffset <= d.bitsSize);
        if (s->pColorConfig) { T(s->pColorConfig); CHECK(s->pColorConfig->BitDepth == seq.bitDepth); }
        if (s->pSegmentation) T(s->pSegmentation);
        CHECK(s->pLoopFilter);
        T(s->pLoopFilter);
    }
};

XevVk *XevVk::create(AVBufferRef *) { return new FakeVk(); }

// ---------------------------------------------------------------- clips
struct Packet { std::vector<uint8_t> data; int64_t pts; };
struct Clip { std::string path; AVCodecID id; std::vector<uint8_t> extra; std::vector<Packet> pk; };

static Clip load(const char *path) {
    Clip c;
    c.path = path;
    FILE *f = fopen(path, "rb");
    uint32_t h[2];
    if (!f || fread(h, 4, 2, f) != 2) { fprintf(stderr, "cannot read %s\n", path); exit(2); }
    const AVCodecID ids[4] = {AV_CODEC_ID_H264, AV_CODEC_ID_HEVC, AV_CODEC_ID_VP9, AV_CODEC_ID_AV1};
    c.id = ids[h[0] & 3];
    c.extra.resize(h[1]);
    if (h[1] && fread(c.extra.data(), 1, h[1], f) != h[1]) exit(2);
    uint32_t n;
    while (fread(&n, 4, 1, f) == 1) {
        Packet p;
        p.data.resize(n);
        if (fread(&p.pts, 8, 1, f) != 1 || (n && fread(p.data.data(), 1, n, f) != n)) exit(2);
        c.pk.push_back(std::move(p));
    }
    fclose(f);
    return c;
}

// ---------------------------------------------------------------- random
struct Rng {
    uint64_t s;
    uint64_t next() { s += 0x9e3779b97f4a7c15ull; uint64_t z = s; z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ull; z = (z ^ (z >> 27)) * 0x94d049bb133111ebull; return z ^ (z >> 31); }
    size_t below(size_t n) { return n ? next() % n : 0; }
    bool one(size_t n) { return !below(n); }
};

// ---------------------------------------------------------------- frames released on another thread
struct Releaser {
    std::mutex m;
    std::condition_variable cv;
    std::deque<AVFrame *> q;
    bool stop = false;
    std::thread t;
    Releaser() : t([this] {
        std::unique_lock<std::mutex> l(m);
        for (;;) {
            cv.wait(l, [this] { return stop || !q.empty(); });
            if (q.empty()) return;
            AVFrame *f = q.front();
            q.pop_front();
            l.unlock();
            touch(f->buf[0]->data, 16);
            av_frame_free(&f);
            l.lock();
        }
    }) {}
    ~Releaser() { { std::lock_guard<std::mutex> l(m); stop = true; } cv.notify_one(); t.join(); }
    void put(AVFrame *f) { { std::lock_guard<std::mutex> l(m); q.push_back(f); } cv.notify_one(); }
};
static Releaser *gReleaser;

// ---------------------------------------------------------------- driving the decoder
struct Run {
    AVCodecContext *c = nullptr;
    std::vector<int64_t> pts;           // output order
    std::deque<AVFrame *> held;         // released late, also after the decoder is gone
    Rng *rng = nullptr;
    int errors = 0;

    bool open(AVCodecID id, const std::vector<uint8_t> &extra) {
        c = avcodec_alloc_context3(avcodec_find_decoder(id));
        CHECK(c);
        c->hw_device_ctx = av_buffer_alloc(1);
        if (!extra.empty()) {
            c->extradata = (uint8_t *)malloc(extra.size());
            memcpy(c->extradata, extra.data(), extra.size());
            c->extradata_size = (int)extra.size();
        }
        return avcodec_open2(c, c->codec, nullptr) >= 0;
    }
    void take(AVFrame *f) {
        CHECK(f->format == AV_PIX_FMT_VULKAN && f->buf[0] && f->hw_frames_ctx);
        FakePic *p = (FakePic *)f->buf[0]->data;
        CHECK(p->magic == 0x50494331 && p->decoded);
        CHECK(f->width > 0 && f->height > 0 && (uint32_t)f->width <= p->w && (uint32_t)f->height <= p->h);
        CHECK(f->crop_left < (size_t)f->width && f->crop_top < (size_t)f->height && !f->crop_right && !f->crop_bottom);
        for (int t = 0; t < XEV_SIDE_DATA_TYPES; t++)
            if (const AVFrameSideData *s = av_frame_get_side_data(f, (AVFrameSideDataType)t)) touch(s->data, s->size);
        pts.push_back(f->pts);
        AVFrame *k = av_frame_alloc();
        av_frame_move_ref(k, f);
        if (gReleaser) gReleaser->put(k);
        else held.push_back(k);
        while (held.size() > (rng ? rng->below(6) : 0)) {
            const size_t i = rng ? rng->below(held.size()) : 0;
            av_frame_free(&held[i]);
            held.erase(held.begin() + (long)i);
        }
    }
    void receive() {
        AVFrame *f = av_frame_alloc();
        for (int i = 0; avcodec_receive_frame(c, f) >= 0; i++) { CHECK(i < 1000); take(f); }
        av_frame_free(&f);
    }
    int send(const uint8_t *data, size_t n, int64_t t) {
        AVPacket p{};
        p.data = (uint8_t *)malloc(n ? n : 1);
        if (n) memcpy(p.data, data, n);
        p.size = (int)n;
        p.pts = t;
        const uint64_t before = gDecodes;
        const int e = avcodec_send_packet(c, n ? &p : nullptr);
        CHECK(gDecodes - before <= 128);        // bounded work per packet
        free(p.data);
        gProgress++;
        if (e < 0) errors++;
        return e;
    }
    void drain() { send(nullptr, 0, 0); receive(); }
    void nontemporal() {
        AVFrame *f = av_frame_alloc();
        for (int i = 0; xevdec_ff_flush_nontemporal_frame(c, f) >= 0; i++) { CHECK(i < 1000); take(f); }
        av_frame_free(&f);
    }
    void close() {
        avcodec_free_context(&c);
        for (AVFrame *f : held) { touch(f->buf[0]->data, 16); av_frame_free(&f); }
        held.clear();
        if (!gReleaser) CHECK(!gPictures && !gBits && !gContexts);
    }
};

static std::vector<int64_t> decodeClean(const Clip &c) {
    Run r;
    CHECK(r.open(c.id, c.extra));
    for (const Packet &p : c.pk) {
        gPacket++;
        r.send(p.data.data(), p.data.size(), p.pts);
        r.receive();
    }
    r.drain();
    r.close();
    return r.pts;
}

// ---------------------------------------------------------------- mutation
static void mutate(std::vector<uint8_t> &d, Rng &r) {
    const int edits = 1 + (int)(r.one(4) ? r.below(16) : r.below(3));
    for (int e = 0; e < edits && !d.empty(); e++) {
        // headers are at the front of a packet: aim there half of the time
        const size_t at = r.one(2) ? r.below(std::min<size_t>(d.size(), r.one(2) ? 16 : 96)) : r.below(d.size());
        switch (r.below(9)) {
        case 0: case 1: case 2: d[at] ^= (uint8_t)(1u << r.below(8)); break;
        case 3: d[at] = (uint8_t)(r.one(2) ? (r.one(2) ? 0 : 0xff) : r.next()); break;
        case 4: for (size_t i = at, n = 1 + r.below(32); n-- && i < d.size(); i++) d[i] = (uint8_t)r.next(); break;
        case 5: d.resize(at); break;                                                            // truncate
        case 6: d.erase(d.begin() + (long)at, d.begin() + (long)std::min(d.size(), at + 1 + r.below(16))); break;
        case 7: { const size_t from = r.below(d.size()), n = std::min(d.size() - from, 1 + r.below(64));
                  std::vector<uint8_t> cp(d.begin() + (long)from, d.begin() + (long)(from + n));
                  d.insert(d.begin() + (long)at, cp.begin(), cp.end()); break; }
        case 8: for (size_t i = at, n = 1 + r.below(8); n-- && i < d.size(); i++) d[i] = r.one(2) ? 0 : 0xff; break;
        }
    }
}

// Damage inside one NAL unit of a length-prefixed packet, keeping the framing valid, so the parser sees it.
static void mutateNal(std::vector<uint8_t> &d, Rng &r, int nalLen) {
    std::vector<std::vector<uint8_t>> nals;
    for (size_t pos = 0; pos + (size_t)nalLen <= d.size();) {
        size_t n = 0;
        for (int i = 0; i < nalLen; i++) n = n << 8 | d[pos++];
        if (n > d.size() - pos) return mutate(d, r);
        nals.emplace_back(d.begin() + (long)pos, d.begin() + (long)(pos + n));
        pos += n;
    }
    if (nals.empty()) return;
    const size_t k = r.below(nals.size());
    if (r.one(12)) nals.erase(nals.begin() + (long)k);
    else if (r.one(12)) nals.insert(nals.begin() + (long)r.below(nals.size()), std::vector<uint8_t>(nals[k]));
    else mutate(nals[k], r);
    d.clear();
    for (auto &n : nals) {
        for (int i = nalLen - 1; i >= 0; i--) d.push_back((uint8_t)(n.size() >> (8 * i)));
        d.insert(d.end(), n.begin(), n.end());
    }
}

// The parameter sets of extradata as length-prefixed NAL units, to put in front of a clean key frame.
static std::vector<uint8_t> inbandSets(const Clip &c, int *nalLen) {
    std::vector<uint8_t> o;
    *nalLen = 0;
    if ((c.id != AV_CODEC_ID_H264 && c.id != AV_CODEC_ID_HEVC) || c.extra.empty()) return o;
    uint8_t *a = nullptr;
    size_t n = 0;
    if (xev_h26x_extradata(c.id, c.extra.data(), c.extra.size(), &a, &n, nalLen) < 0 || !*nalLen) { free(a); return o; }
    size_t from = 4;
    for (size_t i = 4; i <= n; i++) {
        if (i == n || (i + 4 <= n && !a[i] && !a[i + 1] && !a[i + 2] && a[i + 3] == 1)) {
            const size_t len = i - from;
            for (int k = *nalLen - 1; k >= 0; k--) o.push_back((uint8_t)(len >> (8 * k)));
            o.insert(o.end(), a + from, a + i);
            from = i + 4;
            i += 3;
        }
    }
    free(a);
    return o;
}

static bool startsWithCra(const Clip &c, int nalLen) {
    if (c.id != AV_CODEC_ID_HEVC || !nalLen || c.pk.empty()) return false;
    const std::vector<uint8_t> &d = c.pk[0].data;
    for (size_t pos = 0; pos + (size_t)nalLen < d.size();) {
        size_t n = 0;
        for (int i = 0; i < nalLen; i++) n = n << 8 | d[pos++];
        if (((d[pos] >> 1) & 63) == 21) return true;
        pos += n;
    }
    return false;
}

struct Stats { uint64_t cases = 0, packets = 0, errors = 0, outputs = 0, recoveries = 0; };

static void fuzzCase(const std::vector<Clip> &clips, const std::vector<std::vector<int64_t>> &ref, uint64_t seed, Stats &st) {
    Rng r{seed * 0x2545f4914f6cdd1dull + 1};
    gSeed = seed;
    gPacket = 0;
    const size_t mi = r.below(clips.size());
    const Clip &m = clips[mi];
    snprintf(gWhere, sizeof gWhere, "%s", m.path.c_str());
    int nalLen = 0;
    const std::vector<uint8_t> sets = inbandSets(m, &nalLen);

    // ---- the packet list
    std::vector<Packet> list;
    const size_t start = r.one(5) ? r.below(m.pk.size()) : 0;
    const size_t count = 1 + r.below(r.one(10) ? 200 : 40);
    for (size_t i = start; i < m.pk.size() && list.size() < count; i++) list.push_back(m.pk[i]);
    for (int n = r.one(3) ? 1 + (int)r.below(4) : 0; n-- > 0 && !list.empty();) {
        const size_t at = r.below(list.size());
        switch (r.below(5)) {
        case 0: list.erase(list.begin() + (long)at); break;                                       // drop
        case 1: { Packet cp = list[at]; list.insert(list.begin() + (long)r.below(list.size()), cp); break; }  // duplicate
        case 2: std::swap(list[at], list[r.below(list.size())]); break;                           // reorder
        case 3: {                                                                                 // splice
            const Clip &o = clips[r.below(clips.size())];
            const size_t from = r.one(2) ? 0 : r.below(o.pk.size());
            std::vector<Packet> part(o.pk.begin() + (long)from, o.pk.begin() + (long)std::min(o.pk.size(), from + 1 + r.below(12)));
            int ol = 0;
            std::vector<uint8_t> os = inbandSets(o, &ol);
            if (!os.empty() && ol == nalLen && !part.empty() && r.one(2))
                part[0].data.insert(part[0].data.begin(), os.begin(), os.end());
            list.insert(list.begin() + (long)at, part.begin(), part.end());
            break;
        }
        case 4: {                                   // many access units in one packet
            const Clip &o = r.one(3) ? clips[r.below(clips.size())] : m;
            for (size_t k = 0, n = 1 + r.below(r.one(4) ? 600 : 12); k < n && list[at].data.size() < (4u << 20); k++) {
                const std::vector<uint8_t> &d = o.pk[k % o.pk.size()].data;
                list[at].data.insert(list[at].data.end(), d.begin(), d.end());
            }
            break;
        }
        }
    }
    const size_t rate = r.one(3) ? 2 : r.one(2) ? 8 : 24;       // one packet in `rate` is damaged
    for (Packet &p : list) {
        if (p.data.empty() || !r.one(rate)) continue;
        if (nalLen && !r.one(6)) mutateNal(p.data, r, nalLen);
        else mutate(p.data, r);
    }
    std::vector<uint8_t> extra = m.extra;
    if (!extra.empty() && r.one(8)) mutate(extra, r);

    // ---- decode it
    Run run;
    run.rng = &r;
    st.cases++;
    if (!run.open(m.id, extra)) { run.close(); return; }
    for (const Packet &p : list) {
        gPacket++;
        if (p.data.empty()) continue;           // an empty packet means end of stream, not damage
        run.send(p.data.data(), p.data.size(), p.pts);
        if (!r.one(6)) run.receive();
        if (r.one(40)) run.nontemporal();
        if (r.one(60)) avcodec_flush_buffers(run.c);
        if (r.one(150)) { run.drain(); avcodec_flush_buffers(run.c); }
        st.packets++;
    }
    // ---- recovery: the clean clip must decode as it does in a new decoder
    // Damaged extradata (wrong NAL length size) needs a new decoder, as a new format description does.
    if (extra == m.extra && r.one(3)) {
        snprintf(gWhere, sizeof gWhere, "%s (recovery)", m.path.c_str());
        const bool drained = r.one(2);
        if (drained) run.drain();
        // A clip that starts with a CRA picture (not IDR) keeps the old POCs: jumping back to it needs a flush, as a seek does.
        if (drained || r.one(2) || startsWithCra(m, nalLen)) avcodec_flush_buffers(run.c);
        run.receive();
        run.pts.clear();
        const int64_t base = (int64_t)1 << 50;
        // After damage the parameter sets may be wrong: supply them in band, as a key frame in a stream does.
        for (size_t i = 0; i < m.pk.size(); i++) {
            gPacket++;
            std::vector<uint8_t> d = m.pk[i].data;
            if (!i) d.insert(d.begin(), sets.begin(), sets.end());
            const int e = run.send(d.data(), d.size(), base + m.pk[i].pts);
            if (e < 0) { fprintf(stderr, "recovery: error %d at clean packet %zu\n", e, i); CHECK(!"clean packet rejected after damage"); }
            run.receive();
        }
        run.drain();
        std::vector<int64_t> got;
        for (int64_t t : run.pts)
            if (t >= base / 2) got.push_back(t - base);
        if (got != ref[mi]) {
            fprintf(stderr, "recovery: %zu pictures, clean decode gives %zu\n", got.size(), ref[mi].size());
            CHECK(!"clean stream decodes differently after damage");
        }
        st.recoveries++;
    }
    if (r.one(2)) run.drain();
    st.errors += (uint64_t)run.errors;
    st.outputs += run.pts.size();
    run.close();
}

int main(int argc, char **argv) {
    if (argc < 3 || (strcmp(argv[1], "check") && (strcmp(argv[1], "fuzz") || argc < 5))) {
        fprintf(stderr, "usage: %s check <pk>... | fuzz <seed> <seconds> <pk>...\n", argv[0]);
        return 2;
    }
#ifdef HAS_DEATH
    __sanitizer_set_death_callback(where);
#endif
    signal(SIGABRT, [](int) { where(); _exit(6); });
    std::thread(watchdog, (size_t)3000).detach();
    if (!strcmp(argv[1], "check")) {
        int bad = 0;
        for (int i = 2; i < argc; i++) {
            const Clip c = load(argv[i]);
            snprintf(gWhere, sizeof gWhere, "%s", argv[i]);
            std::string base(argv[i]);
            base.resize(base.size() - 3);
            const std::vector<int64_t> got = decodeClean(c);
            std::vector<int64_t> want;
            if (FILE *f = fopen((base + ".order").c_str(), "r")) {
                long long v;
                while (fscanf(f, "%lld", &v) == 1) want.push_back(v);
                fclose(f);
            }
            if (got != want) {
                size_t k = 0;
                while (k < got.size() && k < want.size() && got[k] == want[k]) k++;
                printf("DIFF %s: %zu pictures, FFmpeg %zu, first difference at %zu\n", argv[i], got.size(), want.size(), k);
                bad++;
            }
            if (FILE *f = fopen((base + ".got").c_str(), "w")) {
                for (int64_t v : got) fprintf(f, "%lld\n", (long long)v);
                fclose(f);
            }
        }
        printf("check: %d clips, %d differ, %llu decodes\n", argc - 2, bad, (unsigned long long)gDecodes.load());
        return bad != 0;
    }
    uint64_t seed = strtoull(argv[2], nullptr, 10);
    const double seconds = atof(argv[3]);
    std::vector<Clip> clips;
    for (int i = 4; i < argc; i++) {
        clips.push_back(load(argv[i]));
        CHECK(clips.back().id == clips[0].id && !clips.back().pk.empty());
    }
    std::vector<std::vector<int64_t>> ref;
    for (const Clip &c : clips) ref.push_back(decodeClean(c));
    if (getenv("XEV_THREAD")) gReleaser = new Releaser();
    Stats st;
    const auto t0 = std::chrono::steady_clock::now();
    // XEV_ONE=1: run exactly the given seed (to reproduce a failure)
    do {
        fuzzCase(clips, ref, seed++, st);
    } while (!getenv("XEV_ONE") && std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count() < seconds);
    delete gReleaser;
    gReleaser = nullptr;
    CHECK(!gPictures && !gBits && !gContexts);
    printf("fuzz ok: %llu cases, %llu packets, %llu rejected, %llu pictures, %llu recoveries, %llu decodes, next seed %llu\n",
           (unsigned long long)st.cases, (unsigned long long)st.packets, (unsigned long long)st.errors,
           (unsigned long long)st.outputs, (unsigned long long)st.recoveries, (unsigned long long)gDecodes.load(),
           (unsigned long long)seed);
    return 0;
}

// test_intelfb_cursor.cpp -- Host C++17 ASan+UBSan unit tests for XeGfxIntelFB 0.9.47 cursor fixes:
//   1. Dynamic Meteor Lake Display v14 mode selection (64x64=0x27, 128x128=0x22, 256x256=0x23; NEVER bit 14).
//   2. Wait-free 4-slot quad-buffering inside [0xfffa0000, 0xfffdffff] with 10,000-step randomized
//      60Hz/30Hz/burst-vs-90Hz CUR_SURFLIVE_A simulation proving selectedSlot != liveSlot 100% of the time.
//   3. Clean 128 <-> 256 cursor size transitions (including back-to-back 256 -> 64 -> 64 before VBlank).
//   4. Straight-alpha 2x2 bilinear resampling -> premultiplied 0xAARRGGBB ((c * a * 0x8081u) >> 23;
//      A==0 RGB!=0 zeroed before blending; RGB<=A clamped; plus sanitizePremulArgb compatibility).
//   5. Register commit sequence on enable/move/mode-switch/disable (CUR_FBC_CTL=0, CUR_CTL=0, CUR_POS=0, CUR_BASE=0).
//   6. Scaled-mode geometry/hotspot mapping & intelfb.cpp static source invariants.
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../kexts/XeGfxIntelFB/CursorLogic.hpp"

static char *read_file_all(const char *path)
{
    FILE *f = fopen(path, "rb");
    assert(f != nullptr);
    assert(fseek(f, 0, SEEK_END) == 0);
    long sz = ftell(f);
    assert(sz > 0);
    rewind(f);
    char *buf = (char *)malloc((size_t)sz + 1u);
    assert(buf != nullptr);
    assert(fread(buf, 1u, (size_t)sz, f) == (size_t)sz);
    buf[sz] = '\0';
    fclose(f);
    return buf;
}

static void test_mode_selection(void)
{
    // Static arrows / 2x WaitCursor (48x48) -> 64x64 mode 0x27 (16 KiB, quad-buffered, NO bit 14)
    auto m48 = XifbCursor::selectMode(48u, 48u);
    assert(m48.dim == 64u && m48.ctl == 0x27u && m48.bytes == 16384u && m48.quadBuffered);
    assert((m48.ctl & (1u << 14)) == 0u);

    auto m64 = XifbCursor::selectMode(64u, 64u);
    assert(m64.dim == 64u && m64.ctl == 0x27u && m64.bytes == 16384u && m64.quadBuffered);
    assert((m64.ctl & (1u << 14)) == 0u);

    // 2x busybutclickable (56x80) -> 128x128 mode 0x22 (64 KiB, quad-buffered, NO bit 14)
    auto m56x80 = XifbCursor::selectMode(56u, 80u);
    assert(m56x80.dim == 128u && m56x80.ctl == 0x22u && m56x80.bytes == 65536u && m56x80.quadBuffered);
    assert((m56x80.ctl & (1u << 14)) == 0u);

    auto m128 = XifbCursor::selectMode(128u, 128u);
    assert(m128.dim == 128u && m128.ctl == 0x22u && m128.bytes == 65536u && m128.quadBuffered);
    assert((m128.ctl & (1u << 14)) == 0u);

    // Accessibility zoomed cursor (129..256, e.g. 240x240) -> 256x256 mode 0x23 (256 KiB, fallback)
    auto m129 = XifbCursor::selectMode(129u, 64u);
    assert(m129.dim == 256u && m129.ctl == 0x23u && m129.bytes == 262144u && !m129.quadBuffered);
    assert((m129.ctl & (1u << 14)) == 0u);

    auto m240 = XifbCursor::selectMode(240u, 240u);
    assert(m240.dim == 256u && m240.ctl == 0x23u && m240.bytes == 262144u && !m240.quadBuffered);
    assert((m240.ctl & (1u << 14)) == 0u);

    // Slot address layout stays strictly within [0xfffa0000, 0xfffdffff] (64 pages)
    for (uint32_t s = 0; s < 4u; ++s) {
        const uint32_t g = XifbCursor::slotGgtt(s);
        assert(g >= XifbCursor::kGgttBase && g + XifbCursor::kSlotStrideBytes <= XifbCursor::kGgttEnd);
        assert(XifbCursor::slotOfGgtt(g) == (int)s);
        assert(XifbCursor::slotOfGgtt(g | 0x123u) == (int)s); // low bits ignored
    }
    assert(XifbCursor::slotOfGgtt(0u) == -1);
    assert(XifbCursor::slotOfGgtt(0xffffffffu) == -1);
    assert(XifbCursor::slotOfGgtt(0xff000000u) == -1);
    assert(XifbCursor::slotOfGgtt(0xfffe0000u) == -1);

    printf("PASS: test_mode_selection\n");
}

static void test_quad_buffer_10k_randomized_stress(void)
{
    // Simulate 10,000 cursor updates mixing 60 Hz WaitCursor (48x48), 30 Hz busybutclickable (56x80),
    // and multi-update bursts within a single 90 Hz (11.16 ms) VBlank against hardware CUR_SURFLIVE_A latching.
    uint64_t rng = 0x9e3779b97f4a7c15ull;
    auto nextRand = [&]() -> uint32_t {
        rng ^= rng >> 12;
        rng ^= rng << 25;
        rng ^= rng >> 27;
        return (uint32_t)((rng * 0x2545f4914f6cdd1dull) >> 32);
    };

    int armedSlot = -1;
    int prevArmedSlot = -1;
    uint32_t hwCurBase = 0u;
    uint32_t hwCurSurflive = 0u;
    bool curOn = false;
    uint64_t tUs = 0ull;
    uint64_t nextVblUs = 11111ull; // 90 Hz

    uint32_t slotHits[4] = {};

    for (uint32_t iter = 0; iter < 10000u; ++iter) {
        // Advance time by 0..20 ms (includes same-VBlank bursts where dt=0..4ms, 60Hz=16.67ms, 30Hz=33ms)
        const uint32_t r = nextRand();
        uint64_t dtUs = 0ull;
        if ((r & 7u) < 3u)
            dtUs = (r >> 3) % 4000u;       // burst inside single 90 Hz VBlank
        else if ((r & 7u) < 6u)
            dtUs = 16667u;                 // 60 Hz WaitCursor
        else
            dtUs = 33333u;                 // 30 Hz busybutclickable
        tUs += dtUs;

        // Hardware latches armed CUR_BASE onto CUR_SURFLIVE at every 90 Hz VBlank
        while (tUs >= nextVblUs) {
            hwCurSurflive = hwCurBase;
            nextVblUs += 11111ull;
        }

        const bool isWaitCursor = ((iter & 1u) == 0u);
        const auto mode = isWaitCursor ? XifbCursor::selectMode(48u, 48u) : XifbCursor::selectMode(56u, 80u);
        assert(mode.quadBuffered);

        const int liveBefore = XifbCursor::slotOfGgtt(hwCurSurflive);
        const auto plan = XifbCursor::pickSlot(mode, hwCurSurflive, armedSlot, prevArmedSlot, false, curOn);

        // Hard invariants: 100% wait-free, NEVER collides with live DMA, armed, or prevArmed!
        assert(!plan.needDisableQuiesce);
        assert(plan.slot < 4u);
        assert((int)plan.slot != liveBefore);
        assert((int)plan.slot != armedSlot);
        assert((int)plan.slot != prevArmedSlot);
        assert(plan.ggttAddr == XifbCursor::slotGgtt(plan.slot));
        assert(plan.offsetBytes == plan.slot * XifbCursor::kSlotStrideBytes);
        assert(plan.startPage == plan.slot * 16u);
        assert(plan.pageCount == (isWaitCursor ? 4u : 16u));
        assert(plan.startPage + plan.pageCount <= XifbCursor::kTotalPages);

        // Even if a VBlank fires MID-COPY (latching hwCurBase -> hwCurSurflive right now!),
        // the newly latched live slot is armedSlot, which is STILL != plan.slot!
        const int midCopyLatched = XifbCursor::slotOfGgtt(hwCurBase);
        assert((int)plan.slot != midCopyLatched);

        prevArmedSlot = armedSlot;
        armedSlot = (int)plan.slot;
        hwCurBase = plan.ggttAddr;
        curOn = true;
        slotHits[plan.slot]++;
    }

    // All 4 slots must be actively exercised
    for (uint32_t s = 0; s < 4u; ++s)
        assert(slotHits[s] > 500u);

    printf("PASS: test_quad_buffer_10k_randomized_stress (slots: %u/%u/%u/%u)\n",
           slotHits[0], slotHits[1], slotHits[2], slotHits[3]);
}

static void test_128_256_transitions(void)
{
    // Active 128x128 on slot 2 -> upgrade to 240x240 (256 mode): MUST request disable-quiesce across all 64 pages
    auto m256 = XifbCursor::selectMode(240u, 240u);
    auto pTo256 = XifbCursor::pickSlot(m256, XifbCursor::slotGgtt(2u), 2, 1, false, true);
    assert(pTo256.slot == 0u && pTo256.ggttAddr == XifbCursor::kGgttBase && pTo256.offsetBytes == 0u);
    assert(pTo256.startPage == 0u && pTo256.pageCount == XifbCursor::kTotalPages);
    assert(pTo256.needDisableQuiesce);

    // Active 256x256 -> 256x256 update: MUST request disable-quiesce before overwriting shared 256 KiB buffer
    auto p256To256 = XifbCursor::pickSlot(m256, XifbCursor::slotGgtt(0u), 0, -1, true, true);
    assert(p256To256.slot == 0u && p256To256.pageCount == XifbCursor::kTotalPages && p256To256.needDisableQuiesce);

    // Active 256x256 on slot 0 -> shrink to 48x48 (64 mode)
    auto m64 = XifbCursor::selectMode(48u, 48u);
    auto pFrom256 = XifbCursor::pickSlot(m64, XifbCursor::slotGgtt(0u), 0, -1, true, true);
    assert(pFrom256.needDisableQuiesce);
    assert(pFrom256.slot != 0u && pFrom256.slot < 4u);
    assert(pFrom256.startPage == pFrom256.slot * 16u && pFrom256.pageCount == 4u);

    // Back-to-back second 48x48 frame BEFORE quiesce completes: still requests disable-quiesce and avoids slot 0 & armed slot
    auto pFrom256Second = XifbCursor::pickSlot(m64, XifbCursor::slotGgtt(0u), (int)pFrom256.slot, 0, true, true);
    assert(pFrom256Second.needDisableQuiesce);
    assert(pFrom256Second.slot != 0u && pFrom256Second.slot != pFrom256.slot);

    // Once hardware latches pFrom256Second (live != slot 0), was256Active clears -> steady-state wait-free!
    auto pSteady = XifbCursor::pickSlot(m64, XifbCursor::slotGgtt(pFrom256Second.slot),
                                        (int)pFrom256Second.slot, (int)pFrom256.slot, false, true);
    assert(!pSteady.needDisableQuiesce);
    assert(pSteady.slot != pFrom256Second.slot && pSteady.slot != pFrom256.slot);

    // First-ever 256x256 when cursor was completely off (CUR_SURFLIVE=0, curOn=false): no quiesce needed
    auto pCold256 = XifbCursor::pickSlot(m256, 0u, -1, -1, false, false);
    assert(!pCold256.needDisableQuiesce && pCold256.slot == 0u);

    // Hardware quiesce verification (G1/G3/G4):
    // - BAR0 0xffffffff MUST NEVER be treated as quiesced!
    assert(!XifbCursor::isHardwareQuiesced(0xffffffffu, 0u, 0u));
    assert(!XifbCursor::isHardwareQuiesced(0x80000000u, 0xffffffffu, 0u));
    assert(!XifbCursor::isHardwareQuiesced(0x80000000u, 0u, 0xffffffffu));
    // - Pipe off with live BAR0 -> quiesced
    assert(XifbCursor::isHardwareQuiesced(0x00000000u, 0x27u, XifbCursor::slotGgtt(0u)));
    // - Pipe on, cursor still enabled or CUR_SURFLIVE still inside [0xfffa0000, 0xfffe0000) -> NOT quiesced
    assert(!XifbCursor::isHardwareQuiesced(0x80000000u, 0x27u, XifbCursor::slotGgtt(0u)));
    assert(!XifbCursor::isHardwareQuiesced(0x80000000u, 0x00u, XifbCursor::slotGgtt(0u)));
    assert(!XifbCursor::isHardwareQuiesced(0x80000000u, 0x23u, 0u));
    // - Pipe on, CUR_CTL mode==0 AND CUR_SURFLIVE outside cursor GGTT range -> quiesced!
    assert(XifbCursor::isHardwareQuiesced(0x80000000u, 0x00u, 0u));
    assert(XifbCursor::isHardwareQuiesced(0x80000000u, 0x00u, 0xff000000u));

    printf("PASS: test_128_256_transitions\n");
}

static void test_premultiplied_alpha_sanitizer(void)
{
    // Valid premultiplied semi-transparent pixels MUST be preserved bit-identically (NO double-premultiply!)
    const uint32_t validPremul1 = 0x80402010u; // A=128, R=64, G=32, B=16
    assert(XifbCursor::sanitizePremulArgb(validPremul1) == validPremul1);

    const uint32_t validPremul2 = 0x80808080u; // A=128, R=G=B=128 (50% white premul)
    assert(XifbCursor::sanitizePremulArgb(validPremul2) == validPremul2);

    const uint32_t opaque = 0xff123456u;
    assert(XifbCursor::sanitizePremulArgb(opaque) == opaque);

    const uint32_t zero = 0x00000000u;
    assert(XifbCursor::sanitizePremulArgb(zero) == 0u);

    // Malformed A==0 with non-zero RGB (triggers additive/XOR ghost halo on Intel ARGB_AX) -> MUST zero!
    assert(XifbCursor::sanitizePremulArgb(0x00ffffffu) == 0u);
    assert(XifbCursor::sanitizePremulArgb(0x00ff0080u) == 0u);

    // Malformed unpremultiplied / super-luminous RGB > A -> MUST clamp R,G,B <= A!
    assert(XifbCursor::sanitizePremulArgb(0x40ff8020u) == 0x40404020u);
    assert(XifbCursor::sanitizePremulArgb(0x01ffffffu) == 0x01010101u);

    printf("PASS: test_premultiplied_alpha_sanitizer\n");
}

static void test_straight_to_premul_and_bilinear_resampler(void)
{
    // 1. Exhaustive 256 x 256 verification of premultiplyStraightArgb:
    //    exact floor((c * a) / 255) == (c * a * 0x8081u) >> 23, a==0 -> 0, a==255 -> c, 0 <= out <= a.
    for (uint32_t a = 0u; a <= 255u; ++a) {
        for (uint32_t c = 0u; c <= 255u; ++c) {
            const uint32_t p = (a << 24) | (c << 16) | ((255u - c) << 8) | (c >> 1);
            const uint32_t out = XifbCursor::premultiplyStraightArgb(p);
            if (a == 0u) {
                assert(out == 0u);
            } else if (a == 255u) {
                assert(out == p);
            } else {
                const uint32_t oa = out >> 24;
                const uint32_t or_ = (out >> 16) & 0xffu;
                const uint32_t og = (out >> 8) & 0xffu;
                const uint32_t ob = out & 0xffu;
                assert(oa == a);
                assert(or_ == (c * a) / 255u && or_ <= a);
                assert(og == ((255u - c) * a) / 255u && og <= a);
                assert(ob == ((c >> 1) * a) / 255u && ob <= a);
            }
        }
    }

    // 2. A==0 RGB garbage must NEVER bleed into neighboring semi-transparent pixels during 2x2 bilerp.
    const uint32_t opaqueBlack = 0xff000000u;
    const uint32_t garbageZero = 0x00ff00ffu;
    const uint32_t mid = XifbCursor::bilerpStraightToPremul(opaqueBlack, garbageZero, garbageZero, garbageZero, 128u, 128u);
    assert((mid & 0x00ffffffu) == 0u);
    assert((mid >> 24) == 64u);

    // 3. Resample across 1:1 and all r77 16:10 scaled modes (2304x1440 .. 3840x2400).
    static uint32_t src[256u * 256u];
    static uint32_t dst[256u * 256u];
    for (uint32_t y = 0u; y < 64u; ++y) {
        for (uint32_t x = 0u; x < 64u; ++x) {
            const uint32_t a = ((x >= 8u && x < 56u && y >= 8u && y < 56u) ? 200u : 0u);
            src[y * 256u + x] = (a << 24) | 0x00c08040u;
        }
    }
    const uint32_t modes[][2] = {
        {2304u, 1440u}, {2560u, 1600u}, {2880u, 1800u},
        {3072u, 1920u}, {3200u, 2000u}, {3360u, 2100u}, {3840u, 2400u}
    };
    for (size_t i = 0u; i < sizeof(modes) / sizeof(modes[0]); ++i) {
        memset(dst, 0xaa, sizeof(dst));
        uint32_t dw = 0u, dh = 0u;
        XifbCursor::resampleCursorPlane(src, 256u, 64u, 64u,
                                        modes[i][0], modes[i][1], 2560u, 1600u,
                                        dst, 128u, &dw, &dh);
        assert(dw > 0u && dw <= 128u && dh > 0u && dh <= 128u);
        for (uint32_t y = 0u; y < 128u; ++y) {
            for (uint32_t x = 0u; x < 128u; ++x) {
                const uint32_t px = dst[y * 128u + x];
                if (x >= dw || y >= dh) {
                    assert(px == 0u);
                } else {
                    const uint32_t pa = px >> 24;
                    assert(((px >> 16) & 0xffu) <= pa);
                    assert(((px >> 8) & 0xffu) <= pa);
                    assert((px & 0xffu) <= pa);
                }
            }
        }
    }

    // 4. Clamped 256x256 Accessibility cursor at 1152x720 (2304x1440): bottom-right border NOT cropped & hotspot exact!
    memset(src, 0, sizeof(src));
    src[255u * 256u + 255u] = 0xffffffffu;
    uint32_t cdw = 0u, cdh = 0u;
    XifbCursor::resampleCursorPlane(src, 256u, 256u, 256u, 2304u, 1440u, 2560u, 1600u, dst, 256u, &cdw, &cdh);
    assert(cdw == 256u && cdh == 256u);
    assert(dst[255u * 256u + 255u] == 0xffffffffu);

    int32_t chx = 0, chy = 0;
    // Cursor tip at backing (1152, 720) with hotSpot=(255, 255) -> x = 1152 - 255 = 897, y = 720 - 255 = 465.
    // On native 2560x1600, tip must land at (1280, 800), so hwX = 1280 - 255 = 1025, hwY = 800 - 255 = 545!
    XifbCursor::computeScaledPos(897, 465, 255u, 255u, 2304u, 1440u, 2560u, 1600u, &chx, &chy, 256u, 256u);
    assert(chx == 1025 && chy == 545);

    // 5. Codex P2-04: hotspot rounding must NEVER exceed [0, dw - 1] x [0, dh - 1]!
    //    With rawW=32, hotX=31, sw=3840, nw=2560 -> dw=21, un-clamped hwHotX=21 -> clamped to 20 == dw - 1.
    int32_t p204x = 0, p204y = 0;
    XifbCursor::computeScaledPos(-31, -31, 31u, 31u, 3840u, 2400u, 2560u, 1600u, &p204x, &p204y, 32u, 32u);
    // loc = (0, 0) -> hwLoc = (0, 0), hwHot = (20, 20) -> hwPos = (-20, -20) (NOT -21!)
    assert(p204x == -20 && p204y == -20);

    printf("PASS: test_straight_to_premul_and_bilinear_resampler\n");
}

static void test_register_commit_and_disable_sequence(void)
{
    // Enable 64x64 at (100, 200)
    auto en = XifbCursor::buildRegCommit(true, XifbCursor::kMode64Argb, XifbCursor::slotGgtt(1u),
                                         100, 200, false, 0u, false);
    assert(en.writeFbc && en.fbcCtl == 0u);
    assert(en.writeCtl && en.ctl == 0x27u && (en.ctl & (1u << 14)) == 0u);
    assert(en.pos == ((200u << 16) | 100u));
    assert(en.base == 0xfffb0000u);

    // Move same mode (64x64) to negative partially-offscreen (-12, -5): CTL unchanged, POS+BASE updated
    auto mv = XifbCursor::buildRegCommit(true, XifbCursor::kMode64Argb, XifbCursor::slotGgtt(1u),
                                         -12, -5, true, 0x27u, false);
    assert(!mv.writeCtl && !mv.writeFbc);
    assert(mv.pos == ((1u << 31) | (5u << 16) | (1u << 15) | 12u));
    assert(mv.base == 0xfffb0000u);

    // Mode switch 64x64 -> 128x128 (WaitCursor -> busybutclickable): MUST rewrite CTL + FBC_CTL + BASE
    auto sw = XifbCursor::buildRegCommit(true, XifbCursor::kMode128Argb, XifbCursor::slotGgtt(2u),
                                         100, 200, true, 0x27u, false);
    assert(sw.writeCtl && sw.writeFbc && sw.fbcCtl == 0u && sw.ctl == 0x22u && sw.base == 0xfffc0000u);

    // Disable (WindowServer switching to Metal windowed cursor or declineCursor):
    // MUST write CUR_FBC_CTL=0, CUR_CTL=0, CUR_POS=0, CUR_BASE=0!
    auto dis = XifbCursor::buildRegCommit(false, XifbCursor::kMode128Argb, XifbCursor::slotGgtt(2u),
                                          100, 200, true, 0x22u, false);
    assert(dis.writeFbc && dis.fbcCtl == 0u);
    assert(dis.writeCtl && dis.ctl == 0u);
    assert(dis.pos == 0u);
    assert(dis.base == 0u);

    // Force-disable even when previously off (declineCursor / stop)
    auto fdis = XifbCursor::buildRegCommit(false, 0u, 0u, 0, 0, false, 0u, true);
    assert(fdis.writeFbc && fdis.writeCtl && fdis.ctl == 0u && fdis.pos == 0u && fdis.base == 0u);

    // Scaled mode dims & pos (e.g. logical 3360x2100 -> native 2560x1600)
    uint32_t dw = 0, dh = 0;
    XifbCursor::computeScaledDims(64u, 64u, 3360u, 2100u, 2560u, 1600u, &dw, &dh);
    assert(dw == 49u && dh == 49u);
    int32_t hx = 0, hy = 0;
    XifbCursor::computeScaledPos(1000, 500, 16, 16, 2560u, 1600u, 2560u, 1600u, &hx, &hy);
    assert(hx == 1000 && hy == 500);

    printf("PASS: test_register_commit_and_disable_sequence\n");
}

static void test_intelfb_source_invariants(void)
{
    char *src = read_file_all("kexts/XeGfxIntelFB/intelfb.cpp");
    assert(strstr(src, "#include \"CursorLogic.hpp\"") != nullptr);
    assert(strstr(src, "#include \"DisplayScaleLogic.hpp\"") != nullptr);
    assert(strstr(src, "\"0.9.47\"") != nullptr);
    assert(strstr(src, "kIOMapDefaultCache") != nullptr);
    assert(strstr(src, "XifbCache::flushRange(ptr, bytes, fCurFlushMode)") != nullptr);
    char *cache = read_file_all("kexts/XeGfxIntelFB/CacheFlush.hpp");
    assert(strstr(cache, "clwb (%0)") != nullptr);
    free(cache);
    assert(strstr(src, "XIFB_CUR_SURFLIVE") != nullptr);
    assert(strstr(src, "XIFB_CUR_FBC_CTL") != nullptr);
    assert(strstr(src, "XifbCursor::cleanStraightArgb") != nullptr);
    assert(strstr(src, "XifbCursor::resampleCursorPlane") != nullptr);
    assert(strstr(src, "XifbCursor::isHardwareQuiesced") != nullptr);
    assert(strstr(src, "wr(0xcee8u, 1u)") != nullptr);
    // G1-G6 hardening invariants (DMA quarantine, VBL retain/release, BAR0 D3 guards, full slot PTE scan, lock hygiene)
    assert(strstr(src, "fCurDmaPinned") != nullptr);
    assert(strstr(src, "curRestorePtes()") != nullptr);
    assert(strstr(src, "curWaitDisabledQuiesced()") != nullptr);
    assert(strstr(src, "fCurStopping") != nullptr);
    assert(strstr(src, "fCurQuiescing") != nullptr);
    assert(strstr(src, "fCurNeedRestore") != nullptr);
    assert(strstr(src, "fMmio->getLength() < 0x1000000u") != nullptr);
    assert(strstr(src, "this->retain();") != nullptr);
    assert(strstr(src, "this->release();") != nullptr);
    // Must NOT contain legacy SNB/IVB trickle-feed disable bit 14 or per-frame cursor WC alias
    assert(strstr(src, "(1u << 14) | 0x23u") == nullptr);
    assert(strstr(src, "kIOMapWriteCombineCache") != nullptr); // console scanout WC map is separate from WB cursor
    free(src);

    char *plist = read_file_all("kexts/XeGfxIntelFB/Info.plist");
    assert(strstr(plist, "<string>0.9.47</string>") != nullptr);
    free(plist);

    printf("PASS: test_intelfb_source_invariants\n");
}

int main(void)
{
    test_mode_selection();
    test_quad_buffer_10k_randomized_stress();
    test_128_256_transitions();
    test_premultiplied_alpha_sanitizer();
    test_straight_to_premul_and_bilinear_resampler();
    test_register_commit_and_disable_sequence();
    test_intelfb_source_invariants();
    printf("ALL XeGfxIntelFB 0.9.47 CURSOR TESTS PASSED\n");
    return 0;
}

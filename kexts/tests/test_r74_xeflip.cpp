/*
 * Host C++17 unit + multi-threaded stress test suite for XeGfxAccel 0.9.20 (r74):
 *   1. AutoGT 2200 MHz RP0 unlock (AC & Battery) + orthogonal utilTier (/dev/dri/card0)
 *      + sub-frame accounting burst + 500 ms idle RPn drop + battMaxMhz cap
 *   2. CLWB state-machine non-escalation (transient full & in-flight partial)
 *      + 2D [bx0..bx1) x bandMask preservation + scaled HiDPI +-1 band dilation & raw-rect reject
 *   3. foreign_surf uncapped >90..1000+ FPS hygiene: readerWaiters bounded yield + slotGen safety,
 *      XF_FOREIGN_MAX_DEPTH_OWNER=128, sidHint[64] O(1) lookup + rollback, rate-limited expire,
 *      activeWaiters wakeup gating, multi-threaded writer-vs-reader fairness stress
 *   4. kept-to-idle unconditional xfScanoutHoldClear + WS-only wsEmaUs isolation from foreign waits
 *   5. r74 (0.9.20) source & Info.plist contracts
 */
#include <atomic>
#include <cassert>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <thread>
#include <vector>

#include "../XeGfxAccel/accel/xeflip_autogt.h"
#include "../XeGfxAccel/accel/xeflip_foreign_sync.h"
#include "../XeGfxAccel/accel/xeflip_pipe.h"

static char *load_src(const char *rel)
{
    FILE *fp = std::fopen(rel, "rb");
    if (!fp) {
        char alt[512];
        std::snprintf(alt, sizeof(alt), "../%s", rel);
        fp = std::fopen(alt, "rb");
    }
    assert(fp != nullptr);
    assert(std::fseek(fp, 0, SEEK_END) == 0);
    long sz = std::ftell(fp);
    assert(sz > 0 && sz < 16L * 1024L * 1024L);
    assert(std::fseek(fp, 0, SEEK_SET) == 0);
    char *buf = (char *)std::malloc((size_t)sz + 1u);
    assert(buf != nullptr);
    assert(std::fread(buf, 1u, (size_t)sz, fp) == (size_t)sz);
    buf[sz] = '\0';
    std::fclose(fp);
    return buf;
}

static void assert_foreign_invariants(const struct XfForeignSurfTable *t, bool quiescent)
{
    uint32_t grandTotal = 0u;
    for (uint32_t i = 0u; i < XF_FOREIGN_SLOTS; i++) {
        const struct XfForeignSlot *sl = &t->slots[i];
        assert(t->slotSid[i] == sl->sid);
        uint32_t slotSum = 0u;
        for (uint32_t o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            const struct XfForeignOwner *ow = &sl->owners[o];
            assert(ow->count == ow->writeCount + ow->readCount);
            if (ow->count == 0u) {
                assert(ow->token == 0ull);
                assert(ow->taskKey == 0ull);
                assert(ow->oldestHoldNs == 0ull);
            } else {
                assert(ow->token != 0ull);
                slotSum += ow->count;
            }
        }
        assert(slotSum == sl->total);
        if (sl->sid == 0u) {
            assert(sl->total == 0u);
            assert(sl->readerWaiters == 0u);
        } else {
            assert(sl->total > 0u);
        }
        if (quiescent)
            assert(sl->readerWaiters == 0u);
        grandTotal += slotSum;
    }
    assert(grandTotal == t->activeTotal);
    if (quiescent)
        assert(t->activeWaiters == 0u);
}

static void test_r74_autogt_rp0_and_util_tier(void)
{
    /* 1. Unlocked 2200 MHz RP0 on AC + thermal-balanced 1500 MHz Battery ceiling (r75), cool T1/T0 idle intact. */
    assert(XF_AUTOGT_BOOST_AC_MHZ == 2200);
    assert(XF_AUTOGT_BOOST_BATT_MHZ == 1500);
    assert(XF_AUTOGT_T1_BATT_MHZ == 1050);
    assert(XF_AUTOGT_T2_BATT_MHZ == 1350);
    assert(XF_AUTOGT_T3_BATT_MHZ == 1500);
    assert(xf_autogt_tier_mhz_ex(0, 0, 0, 2200, 2200, 0, 1500) == 0);
    assert(xf_autogt_tier_mhz_ex(1, 0, 0, 2200, 2200, 0, 1500) == 1050);
    assert(xf_autogt_tier_mhz_ex(2, 0, 0, 2200, 2200, 0, 1500) == 1350);
    assert(xf_autogt_tier_mhz_ex(3, 0, 0, 2200, 2200, 0, 1500) == 1500);
    assert(xf_autogt_boost_for_target_ex(0, 0, 1500) == 1500);
    /* Custom user battMaxMhz=1200 caps both T2/T3 and waitboost on Battery while keeping AC at 2200. */
    assert(xf_autogt_tier_mhz_ex(2, 0, 0, 2200, 2200, 0, 1200) == 1200);
    assert(xf_autogt_tier_mhz_ex(3, 0, 0, 2200, 2200, 0, 1200) == 1200);
    assert(xf_autogt_boost_for_target_ex(0, 1200, 1200) == 1200);
    assert(xf_autogt_tier_mhz_ex(3, 1, 0, 2200, 2200, 0, 1200) == 2200);

    /* 2. Direct /dev/dri/card0 heavy workload (static WS) promotes immediately to Tier 3
     *    (2200 MHz on AC, 1500 MHz on Battery), and light WS flips NEVER step down or wipe utilTier! */
    for (int onAC = 0; onAC <= 1; onAC++) {
        const int expectT3 = onAC ? 2200 : 1500;
        struct xf_autogt st;
        xf_autogt_init(&st);
        int tgt = -1;
        assert(xf_autogt_on_util_ex(&st, 700u, onAC, 0, 2200, 2200, 0, 1500, &tgt) == 1);
        assert(st.utilTier == 3 && st.tier == 0 && xf_autogt_effective_tier(&st) == 3);
        assert(tgt == expectT3);

        uint64_t t = 1000000000ull;
        int mhz = xf_autogt_on_flip_ex(&st, t, 4096ull, 2560ull * 1600, onAC, 0, 2200, 2200, 0, 600, 1500);
        assert(mhz == expectT3 && st.utilTier == 3 && xf_autogt_effective_tier(&st) == 3);
        t += 2000000000ull; /* 2 s static WS gap while /dev/dri benchmark runs */
        xf_autogt_record_ws_ready_at(&st, 200, t, 11111u);
        mhz = xf_autogt_on_flip_ex(&st, t, 4096ull, 2560ull * 1600, onAC, 0, 2200, 2200, 0, 600, 1500);
        assert(mhz == expectT3 && st.utilTier == 3 && xf_autogt_effective_tier(&st) == 3);
        for (int f = 0; f < 50; f++) {
            t += 11111000ull;
            xf_autogt_record_ws_ready_at(&st, 200, t, 11111u);
            assert(xf_autogt_on_ready_ex(&st, t, onAC, 0, 2200, 2200, 0, 1500, &tgt) == 0);
            mhz = xf_autogt_on_flip_ex(&st, t, 4096ull, 2560ull * 1600, onAC, 0, 2200, 2200, 0, 600, 1500);
            assert(mhz == expectT3 && st.utilTier == 3);
        }

        int d1 = xf_autogt_on_util_ex(&st, 0u, onAC, 0, 2200, 2200, 0, 1500, &tgt);
        assert(d1 <= 0 && st.utilZeroTicks == 1u);
        int d2 = xf_autogt_on_util_ex(&st, 0u, onAC, 0, 2200, 2200, 0, 1500, &tgt);
        assert(d2 == -1 && st.utilZeroTicks == 2u && st.utilTier == 0 && st.utilEmaPm == 0u);
        assert(xf_autogt_effective_tier(&st) == 0 && tgt == 0);
    }

    /* 3. Sub-frame accounting burst wakeup ignores < 500 us noise and escalates >= 1.5/6/10 ms cleanly. */
    {
        struct xf_autogt st;
        xf_autogt_init(&st);
        int tgt = -1;
        assert(xf_autogt_on_accounting_burst_ex(&st, 499999ull, 0, 0, 2200, 2200, 0, 1500, &tgt) == 0);
        assert(st.utilTier == 0);
        assert(xf_autogt_on_accounting_burst_ex(&st, 1499999ull, 0, 0, 2200, 2200, 0, 1500, &tgt) == 0);
        assert(st.utilTier == 0);
        assert(xf_autogt_on_accounting_burst_ex(&st, 1500000ull, 0, 0, 2200, 2200, 0, 1500, &tgt) == 1);
        assert(st.utilTier == 1 && tgt == 1050);
        assert(xf_autogt_on_accounting_burst_ex(&st, 6000000ull, 0, 0, 2200, 2200, 0, 1500, &tgt) == 1);
        assert(st.utilTier == 2 && tgt == 1350);
        assert(xf_autogt_on_accounting_burst_ex(&st, 10000000ull, 0, 0, 2200, 2200, 0, 1500, &tgt) == 1);
        assert(st.utilTier == 3 && tgt == 1500);
        /* Full idle clears utilTier cleanly. */
        xf_autogt_on_idle(&st);
        assert(st.utilTier == 0 && st.utilEmaPm == 0u && st.utilZeroTicks == 0u);
    }

    std::printf("PASS: test_r74_autogt_rp0_and_util_tier\n");
}

static void test_r74_clwb_non_escalation_and_2d_band_rect(void)
{
    const uint32_t W = 2560u, H = 1600u;
    struct XfClwbSlot sl;
    struct XfClwbRect r;
    std::memset(&sl, 0, sizeof(sl));
    std::memset(&r, 0, sizeof(r));

    /* 1. In-flight full flush + partial arrival MUST NOT bump sl->gen++ (fixes clwb_partial==0 cascade!). */
    xfClwbSlotOnMap(&sl, W, H);
    const uint32_t genAfterMap = sl.gen;
    assert(sl.fullFlushed == 0u && sl.needFull == 1u);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.isFull == 1u && r.takeGen == genAfterMap);
    /* While worker is flushing frame 1, frame 2 arrives with partial damage -> gen MUST stay genAfterMap! */
    (void)xfClwbSlotAccumulateEx(&sl, 1, 100u, 100u, 200u, 200u, 1ull << 4, W, H);
    assert(sl.gen == genAfterMap && sl.needFull == 1u && sl.pending.isFull == 1u);
    /* Worker completes frame 1 full flush -> clears needFull cleanly! */
    xfClwbSlotCompleteFlush(&sl, r, W, H, 1);
    assert(sl.fullFlushed == 1u && sl.needFull == 0u && sl.gen == genAfterMap);
    /* Frame 2 flushes its pending full (it arrived before fullFlushed==1), then Frame 3 is immediately PARTIAL! */
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1 && r.isFull == 1u);
    (void)xfClwbSlotAccumulateEx(&sl, 1, 128u, 0u, 256u, 0u, 1ull << 10, W, H);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.isFull == 0u && r.bandMask == (1ull << 10) && r.x0 == 128u && r.x1 == 256u);

    /* 2. Transient full-frame commit after fullFlushed==1 && needFull==0 MUST NOT re-arm needFull or bump gen! */
    const uint32_t genSteady = sl.gen;
    assert(xfClwbSlotAccumulateEx(&sl, 0, 0u, 0u, 0u, 0u, 0ull, W, H) == (uint64_t)W * (uint64_t)H);
    assert(sl.fullFlushed == 1u && sl.needFull == 0u && sl.gen == genSteady);
    assert(sl.pending.valid == 1u && sl.pending.isFull == 1u && sl.pending.bandMask == 0ull);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1 && r.isFull == 1u);
    /* Next partial frame narrows immediately WITHOUT needing CompleteFlush to re-clear needFull! */
    (void)xfClwbSlotAccumulateEx(&sl, 1, 300u, 0u, 364u, 0u, 1ull << 2, W, H);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.isFull == 0u && r.bandMask == (1ull << 2) && r.x0 == 300u && r.x1 == 364u);

    /* 3. OnHome mid-flush STILL bumps gen so stale CompleteFlush CANNOT clear needFull! */
    xfClwbSlotOnMap(&sl, W, H);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1 && r.isFull == 1u);
    xfClwbSlotOnHome(&sl);
    assert(sl.gen != r.takeGen);
    xfClwbSlotCompleteFlush(&sl, r, W, H, 1);
    assert(sl.fullFlushed == 0u && sl.needFull == 1u);

    /* 4. 2D [bx0..bx1) x bandMask preservation (sparse bands NOT inflated by outer y0..y1!). */
    struct XfWsDirtyTable dt;
    xfWsDirtyInit(&dt);
    const uint32_t dstSid = 0x100u;
    uint32_t x0 = 0u, y0 = 0u, x1 = 0u, y1 = 0u;
    uint64_t bmask = 0ull;
    const uint64_t sparseBands = (1ull << 0) | (1ull << 63);
    assert(xfWsDirtyRecordBandsAndRect(&dt, dstSid, sparseBands, 64u, 0u, 128u, 1595u) == 1);
    assert(xfWsDirtyConsumePairEx(&dt, dstSid, 0u, &x0, &y0, &x1, &y1, &bmask, nullptr, nullptr) == XF_WS_DIRTY_PARTIAL);
    assert(bmask == sparseBands && x0 == 64u && x1 == 128u && y0 == 0u && y1 == 0u);
    /* Re-establish fullFlushed=1 on sl and verify AccumulateEx + TakeFlush preserve sparse bands & [64..128)! */
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1 && r.isFull == 1u);
    xfClwbSlotCompleteFlush(&sl, r, W, H, 1);
    const uint64_t area = xfClwbSlotAccumulateEx(&sl, 1, x0, y0, x1, y1, bmask, W, H);
    assert(area == 50ull * 64ull); /* 2 bands (50 rows) x 64 px wide, NOT 2560 px! */
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.isFull == 0u && r.bandMask == sparseBands && r.x0 == 64u && r.x1 == 128u);

    /* 5. Multi-CB fail-safe: band+rect followed by band-only widens X to full width [0..W)! */
    assert(xfWsDirtyRecordBandsAndRect(&dt, dstSid, 1ull << 1, 64u, 25u, 128u, 45u) == 1);
    assert(xfWsDirtyRecordBands(&dt, dstSid, 1ull << 5) == 1);
    assert(xfWsDirtyConsumePairEx(&dt, dstSid, 0u, &x0, &y0, &x1, &y1, &bmask, nullptr, nullptr) == XF_WS_DIRTY_PARTIAL);
    assert(bmask == ((1ull << 1) | (1ull << 5)) && x0 == 0u && x1 == 0u);
    (void)xfClwbSlotAccumulateEx(&sl, 1, x0, y0, x1, y1, bmask, W, H);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.isFull == 0u && r.bandMask == ((1ull << 1) | (1ull << 5)) && r.x0 == 0u && r.x1 == W);

    /* 6. Scaled HiDPI (srcSid != dstSid): +-1 band dilation + unscaled X discard + raw-rect rejection! */
    const uint32_t srcSid = 0x200u;
    assert(xfWsDirtyRecordBandsAndRect(&dt, srcSid, 1ull << 10, 10u, 100u, 50u, 120u) == 1);
    assert(xfWsDirtyConsumePairEx(&dt, dstSid, srcSid, &x0, &y0, &x1, &y1, &bmask, nullptr, nullptr) == XF_WS_DIRTY_PARTIAL);
    assert(bmask == ((1ull << 9) | (1ull << 10) | (1ull << 11)) && x0 == 0u && x1 == 0u);
    /* Edge band 63 dilates cleanly to 62..63 without UB/overflow. */
    assert(xfWsDirtyRecordBands(&dt, srcSid, 1ull << 63) == 1);
    assert(xfWsDirtyConsumePairEx(&dt, dstSid, srcSid, &x0, &y0, &x1, &y1, &bmask, nullptr, nullptr) == XF_WS_DIRTY_PARTIAL);
    assert(bmask == ((1ull << 62) | (1ull << 63)));
    /* Legacy raw rect on srcSid (!= dstSid) rejects to XF_WS_DIRTY_FULL. */
    assert(xfWsDirtyRecord(&dt, srcSid, 10u, 20u, 100u, 200u) == 1);
    assert(xfWsDirtyConsumePairEx(&dt, dstSid, srcSid, &x0, &y0, &x1, &y1, &bmask, nullptr, nullptr) == XF_WS_DIRTY_FULL);

    /* 7. Sticky-poisoning counter helper detects partial overwritten by full. */
    int poisoned = 0;
    assert(xfWsDirtyRecordBandsAndRect(&dt, dstSid, 1ull << 3, 10u, 80u, 50u, 90u) == 1);
    assert(xfWsDirtyMarkFullEx(&dt, dstSid, &poisoned) == 1 && poisoned == 1);
    assert(xfWsDirtyMarkFullEx(&dt, dstSid, &poisoned) == 1 && poisoned == 0); /* already full */
    assert(xfWsDirtyConsumePairEx(&dt, dstSid, 0u, &x0, &y0, &x1, &y1, &bmask, nullptr, nullptr) == XF_WS_DIRTY_FULL);

    /* 8. LRU eviction of unconsumed damage MUST NEVER under-flush subsequent partial mark! */
    {
        struct XfWsDirtyTable ev;
        xfWsDirtyInit(&ev);
        const uint32_t sidA = 0xA001u;
        /* Case A: markFull(sidA) -> 64 evictions -> markPartial(sidA) -> consume(sidA) == XF_WS_DIRTY_FULL! */
        assert(xfWsDirtyMarkFull(&ev, sidA) == 1);
        for (uint32_t k = 0u; k < XF_WS_DIRTY_SLOTS; k++) {
            assert(xfWsDirtyRecordBandsAndRect(&ev, 0xB000u + k, 1ull << (k & 63u), 0u, 0u, 64u, 25u) == 1);
        }
        assert(ev.activeCount == XF_WS_DIRTY_SLOTS);
        assert(xfWsDirtyRecordBandsAndRect(&ev, sidA, 1ull << 2, 16u, 50u, 80u, 70u) == 1);
        assert(xfWsDirtyConsumeStatusEx(&ev, sidA, &x0, &y0, &x1, &y1, &bmask) == XF_WS_DIRTY_FULL);
        /* Subsequent clean partial mark on sidA recovers cleanly to XF_WS_DIRTY_PARTIAL (not stuck full!). */
        assert(xfWsDirtyRecordBandsAndRect(&ev, sidA, 1ull << 4, 32u, 100u, 96u, 120u) == 1);
        assert(xfWsDirtyConsumeStatusEx(&ev, sidA, &x0, &y0, &x1, &y1, &bmask) == XF_WS_DIRTY_PARTIAL);
        assert(bmask == (1ull << 4) && x0 == 32u && x1 == 96u);

        /* Case B: markPartial(sidA, r1) -> 64 evictions -> markPartial(sidA, r2) -> consume(sidA) == XF_WS_DIRTY_FULL! */
        xfWsDirtyInit(&ev);
        assert(xfWsDirtyRecord(&ev, sidA, 0u, 0u, 64u, 64u) == 1);
        for (uint32_t k = 0u; k < XF_WS_DIRTY_SLOTS; k++)
            assert(xfWsDirtyRecord(&ev, 0xC000u + k, 0u, 0u, 16u, 16u) == 1);
        assert(xfWsDirtyRecord(&ev, sidA, 200u, 200u, 264u, 264u) == 1);
        assert(xfWsDirtyConsumeStatusEx(&ev, sidA, &x0, &y0, &x1, &y1, &bmask) == XF_WS_DIRTY_FULL);

        /* Case C: markFull(sidA) -> 64 evictions -> consume ALL 64 evictors (activeCount==0) -> consume(sidA) == XF_WS_DIRTY_FULL! */
        xfWsDirtyInit(&ev);
        assert(xfWsDirtyMarkFull(&ev, sidA) == 1);
        for (uint32_t k = 0u; k < XF_WS_DIRTY_SLOTS; k++)
            assert(xfWsDirtyRecord(&ev, 0xD000u + k, 0u, 0u, 16u, 16u) == 1);
        for (uint32_t k = 0u; k < XF_WS_DIRTY_SLOTS; k++)
            assert(xfWsDirtyConsumeStatusEx(&ev, 0xD000u + k, &x0, &y0, &x1, &y1, &bmask) == XF_WS_DIRTY_PARTIAL);
        assert(ev.activeCount == 0u);
        assert(xfWsDirtyConsumeStatusEx(&ev, sidA, &x0, &y0, &x1, &y1, &bmask) == XF_WS_DIRTY_FULL);

        /* Case D: >64 distinct evictions (evictOverflow==1) -> conservative FULL once -> clean recovery -> re-evict forces FULL again! */
        xfWsDirtyInit(&ev);
        assert(xfWsDirtyMarkFull(&ev, sidA) == 1);
        for (uint32_t k = 0u; k < XF_WS_DIRTY_SLOTS + XF_WS_DIRTY_EVICT_EXACT + 8u; k++)
            assert(xfWsDirtyRecord(&ev, 0xE000u + k, 0u, 0u, 16u, 16u) == 1);
        assert(ev.evictOverflow == 1u);
        assert(xfWsDirtyRecordBandsAndRect(&ev, sidA, 1ull << 7, 10u, 10u, 50u, 50u) == 1);
        assert(xfWsDirtyConsumeStatusEx(&ev, sidA, &x0, &y0, &x1, &y1, &bmask) == XF_WS_DIRTY_FULL);
        /* Clean recovery after taking one fail-safe FULL consume: */
        assert(xfWsDirtyRecordBandsAndRect(&ev, sidA, 1ull << 8, 20u, 20u, 60u, 60u) == 1);
        assert(xfWsDirtyConsumeStatusEx(&ev, sidA, &x0, &y0, &x1, &y1, &bmask) == XF_WS_DIRTY_PARTIAL);
        assert(bmask == (1ull << 8) && x0 == 20u && x1 == 60u);
        /* Evict sidA a second time while still in evictOverflow -> invalidates cleanSids -> FULL again! */
        assert(xfWsDirtyMarkFull(&ev, sidA) == 1);
        for (uint32_t k = 0u; k < XF_WS_DIRTY_SLOTS; k++)
            assert(xfWsDirtyRecord(&ev, 0xF000u + k, 0u, 0u, 16u, 16u) == 1);
        assert(xfWsDirtyRecordBandsAndRect(&ev, sidA, 1ull << 9, 30u, 30u, 70u, 70u) == 1);
        assert(xfWsDirtyConsumeStatusEx(&ev, sidA, &x0, &y0, &x1, &y1, &bmask) == XF_WS_DIRTY_FULL);
    }

    std::printf("PASS: test_r74_clwb_non_escalation_and_2d_band_rect\n");
}

static void test_r74_foreign_fairness_and_hygiene(void)
{
    struct XfForeignSurfTable t;
    xfForeignInit(&t);
    const uint64_t ms = 1000000ull;
    const uint32_t cap = XF_FOREIGN_MAX_SLOTS_CLIENT;

    /* 1. Depth cap raised 32 -> 128 + exact byte-for-byte rollback preserving sidHint & slotGen! */
    assert(XF_FOREIGN_MAX_DEPTH_OWNER == 128u);
    const uint32_t sidHot = 0x555u;
    for (uint32_t k = 0u; k < 128u; k++)
        assert(xfForeignMarkPendingAtLoggedEx(&t, sidHot, 10ull, 0x100ull, 0, 10 * ms, cap, nullptr, nullptr) == 1);
    assert(t.sidHint[sidHot & 63u] == 0u && xfForeignFindSlot(&t, sidHot) == 0);
    struct XfForeignSurfTable snap;
    std::memcpy(&snap, &t, sizeof(t));
    const uint32_t batch[2] = { 0x556u, sidHot };
    assert(xfForeignMarkPendingBatchCappedEx(&t, batch, 2u, 10ull, 0x100ull, 0, 11 * ms, cap) ==
           XF_FOREIGN_STATUS_CAP_REJECTED);
    assert(std::memcmp(&snap, &t, sizeof(t)) == 0);

    /* 2. Rate-limited stale sweep skips within < 50 ms (staleNs/4) and sweeps at >= 50 ms. */
    const uint64_t staleNs = 200 * ms;
    assert(xfForeignExpireStaleRateLimited(&t, 20 * ms, staleNs) == 0u);
    assert(t.lastExpireSweepNs == 20 * ms);
    /* At 69 ms (< 20+50): skipped (even if we inject a stale hold, let's test at 220 ms vs 210 ms!). */
    assert(xfForeignExpireStaleRateLimited(&t, 180 * ms, staleNs) == 0u);
    assert(t.lastExpireSweepNs == 180 * ms);
    /* Hold at 10 ms becomes stale at 210 ms, but 210 - 180 = 30 ms < 50 ms -> rate-limited skips! */
    assert(xfForeignExpireStaleRateLimited(&t, 210 * ms, staleNs) == 0u);
    assert(t.activeTotal == 128u);
    /* At 230 ms (230 - 180 = 50 ms >= staleNs/4): rate-limited sweeps and expires all 128 holds! */
    assert(xfForeignExpireStaleRateLimited(&t, 230 * ms, staleNs) == 128u);
    assert(t.activeTotal == 0u);

    /* 3. readerWaiters + slotGen reuse safety: stale reader leave MUST NOT decrement new reader! */
    const uint32_t sidReuse = 0x777u;
    assert(xfForeignMarkPendingAtLoggedEx(&t, sidReuse, 10ull, 0x100ull, 0, 300 * ms, cap, nullptr, nullptr) == 1);
    const int slotIdx = xfForeignFindSlot(&t, sidReuse);
    assert(slotIdx >= 0);
    int wOld = xfForeignWaiterEnterForSids(&t, 20ull, 0x200ull, &sidReuse, 1u, 1 /*READ_ONLY*/);
    assert(wOld >= 0 && t.slots[slotIdx].readerWaiters == 1u);
    /* Writer holding writeCount > 0 MUST yield; non-holding writer MUST NOT yield. */
    assert(xfForeignWriterShouldYield(&t, &sidReuse, 1u, 10ull, 0x100ull) == 1);
    assert(xfForeignWriterShouldYield(&t, &sidReuse, 1u, 30ull, 0x300ull) == 0);
    /* Slot drains to 0 -> frees slot, bumps slotGen, clears readerWaiters! */
    assert(xfForeignMarkReadyAtEx(&t, sidReuse, 10ull, 301 * ms, 0) == 2);
    assert(t.slots[slotIdx].readerWaiters == 0u);
    /* Same sidReuse immediately re-allocated in same slot with a NEW reader wNew! */
    assert(xfForeignMarkPendingAtLoggedEx(&t, sidReuse, 40ull, 0x400ull, 0, 302 * ms, cap, nullptr, nullptr) == 1);
    assert(xfForeignFindSlot(&t, sidReuse) == slotIdx);
    int wNew = xfForeignWaiterEnterForSids(&t, 50ull, 0x500ull, &sidReuse, 1u, 1 /*READ_ONLY*/);
    assert(wNew >= 0 && t.slots[slotIdx].readerWaiters == 1u);
    /* Old reader wOld wakes up and leaves -> slotGen mismatch -> wNew's readerWaiters stays 1! */
    assert(xfForeignWaiterLeaveEx(&t, wOld) == 0);
    assert(t.slots[slotIdx].readerWaiters == 1u);
    /* New reader wNew leaves -> readerWaiters drops 1 -> 0 and returns 1 (wake writers)! */
    assert(xfForeignWaiterLeaveEx(&t, wNew) == 1);
    assert(t.slots[slotIdx].readerWaiters == 0u);
    assert(xfForeignMarkReadyAtEx(&t, sidReuse, 40ull, 303 * ms, 0) == 2);
    assert_foreign_invariants(&t, true);

    /* 4. Multi-threaded uncapped writer vs 90 Hz WindowServer reader fairness torture (ASan + TSan). */
    {
        struct XfForeignSurfTable mt;
        xfForeignInit(&mt);
        std::mutex mtx;
        std::condition_variable cv;
        std::atomic<bool> stopWriter{false};
        std::atomic<bool> stopGpu{false};
        std::atomic<uint64_t> writerFrames{0};
        std::atomic<uint64_t> writerYields{0};
        std::atomic<uint64_t> readerTimeouts{0};
        std::atomic<uint64_t> readerAcquires{0};
        const uint32_t surf = 0x888u;
        const uint64_t wTok = 100ull, wTask = 0x1000ull;
        const uint64_t rTok = 200ull, rTask = 0x2000ull;

        /* Uncapped writer keeps overlapping writeCount 1<->2 via a simulated GPU completion thread! */
        std::atomic<uint32_t> pendingGpuCbs{0};
        std::thread gpuDone([&]() {
            while (!stopGpu.load(std::memory_order_acquire) || pendingGpuCbs.load(std::memory_order_acquire) > 0u) {
                if (pendingGpuCbs.load(std::memory_order_acquire) > 0u) {
                    std::this_thread::sleep_for(std::chrono::microseconds(150));
                    std::unique_lock<std::mutex> lk(mtx);
                    if (pendingGpuCbs.load(std::memory_order_acquire) > 0u) {
                        pendingGpuCbs.fetch_sub(1u, std::memory_order_acq_rel);
                        const uint64_t ns = (uint64_t)std::chrono::duration_cast<std::chrono::nanoseconds>(
                            std::chrono::steady_clock::now().time_since_epoch()).count();
                        int wake = xfForeignMarkReadyAtEx(&mt, surf, wTok, ns, 0);
                        if (wake > 0 && mt.activeWaiters > 0u)
                            cv.notify_all();
                    }
                } else {
                    std::this_thread::yield();
                }
            }
        });

        std::thread writer([&]() {
            while (!stopWriter.load(std::memory_order_acquire)) {
                std::unique_lock<std::mutex> lk(mtx);
                /* Cap writer pipeline depth to 2 in-flight CBs (typical uncapped 2-buffer client). */
                while (pendingGpuCbs.load(std::memory_order_acquire) >= 2u && !stopWriter.load(std::memory_order_acquire)) {
                    mt.activeWaiters++;
                    cv.wait_for(lk, std::chrono::microseconds(200));
                    mt.activeWaiters--;
                }
                if (stopWriter.load(std::memory_order_acquire))
                    break;
                /* r74 bounded reader-fairness yield (up to 2000 us) when WS reader is waiting! */
                if (xfForeignWriterShouldYield(&mt, &surf, 1u, wTok, wTask)) {
                    writerYields.fetch_add(1, std::memory_order_relaxed);
                    const auto ydl = std::chrono::steady_clock::now() + std::chrono::microseconds(XF_FOREIGN_READER_YIELD_MAX_US);
                    while (!stopWriter.load(std::memory_order_acquire) &&
                           xfForeignWriterShouldYield(&mt, &surf, 1u, wTok, wTask) &&
                           std::chrono::steady_clock::now() < ydl) {
                        mt.activeWaiters++;
                        cv.wait_until(lk, ydl);
                        mt.activeWaiters--;
                    }
                }
                /* Normal WAIT_AND_MARK foreign-holder wait (e.g. wait if WS acquired READ_ONLY). */
                const auto dl = std::chrono::steady_clock::now() + std::chrono::milliseconds(50);
                while (!stopWriter.load(std::memory_order_acquire) &&
                       xfForeignHasForeignHoldEx(&mt, &surf, 1u, wTok, wTask, 0) &&
                       std::chrono::steady_clock::now() < dl) {
                    int wIdx = xfForeignWaiterEnterForSids(&mt, wTok, wTask, &surf, 1u, 0);
                    if (wIdx < 0) break;
                    mt.activeWaiters++;
                    cv.wait_until(lk, dl);
                    mt.activeWaiters--;
                    (void)xfForeignWaiterLeaveEx(&mt, wIdx);
                }
                if (!xfForeignHasForeignHoldEx(&mt, &surf, 1u, wTok, wTask, 0)) {
                    const uint64_t ns = (uint64_t)std::chrono::duration_cast<std::chrono::nanoseconds>(
                        std::chrono::steady_clock::now().time_since_epoch()).count();
                    if (xfForeignMarkPendingBatchCappedEx(&mt, &surf, 1u, wTok, wTask, 0, ns, cap) == XF_FOREIGN_STATUS_OK) {
                        pendingGpuCbs.fetch_add(1u, std::memory_order_acq_rel);
                        writerFrames.fetch_add(1, std::memory_order_relaxed);
                    }
                }
            }
        });

        /* WindowServer reader samples 40 times across the uncapped writer storm. */
        for (int s = 0; s < 40; s++) {
            std::this_thread::sleep_for(std::chrono::microseconds(500));
            std::unique_lock<std::mutex> lk(mtx);
            const auto dl = std::chrono::steady_clock::now() + std::chrono::milliseconds(50);
            bool timedOut = false;
            while (xfForeignHasForeignHoldEx(&mt, &surf, 1u, rTok, rTask, 1)) {
                if (std::chrono::steady_clock::now() >= dl) {
                    timedOut = true;
                    readerTimeouts.fetch_add(1, std::memory_order_relaxed);
                    break;
                }
                int wIdx = xfForeignWaiterEnterForSids(&mt, rTok, rTask, &surf, 1u, 1);
                assert(wIdx >= 0);
                mt.activeWaiters++;
                cv.wait_until(lk, dl);
                mt.activeWaiters--;
                if (xfForeignWaiterLeaveEx(&mt, wIdx) && mt.activeWaiters > 0u)
                    cv.notify_all();
            }
            if (!timedOut) {
                const uint64_t ns = (uint64_t)std::chrono::duration_cast<std::chrono::nanoseconds>(
                    std::chrono::steady_clock::now().time_since_epoch()).count();
                assert(xfForeignMarkPendingBatchCappedEx(&mt, &surf, 1u, rTok, rTask, 1, ns, cap) == XF_FOREIGN_STATUS_OK);
                readerAcquires.fetch_add(1, std::memory_order_relaxed);
                lk.unlock();
                std::this_thread::sleep_for(std::chrono::microseconds(100));
                lk.lock();
                const uint64_t relNs = (uint64_t)std::chrono::duration_cast<std::chrono::nanoseconds>(
                    std::chrono::steady_clock::now().time_since_epoch()).count();
                if (xfForeignMarkReadyAtEx(&mt, surf, rTok, relNs, 1) > 0 && mt.activeWaiters > 0u)
                    cv.notify_all();
            }
        }

        stopWriter.store(true, std::memory_order_release);
        {
            std::unique_lock<std::mutex> lk(mtx);
            cv.notify_all();
        }
        writer.join();
        stopGpu.store(true, std::memory_order_release);
        gpuDone.join();

        assert_foreign_invariants(&mt, true);
        assert(mt.activeTotal == 0u);
        assert(readerAcquires.load() == 40u);
        assert(readerTimeouts.load() == 0u);
        std::printf("PASS: test_r74_foreign_fairness_and_hygiene (writerFrames=%llu, yields=%llu, wsAcquires=%llu, timeouts=0)\n",
                    (unsigned long long)writerFrames.load(),
                    (unsigned long long)writerYields.load(),
                    (unsigned long long)readerAcquires.load());
    }
}

static void test_r74_kept_to_idle_and_ws_ema_isolation(void)
{
    /* 1. kept-to-idle unconditional xfScanoutHoldClear (fixes 60 ms WS stall under GPU saturation!). */
    const uint32_t heldGgtt = 0x12340000u;
    /* When promoteNext == 1 and PLANE_SURFLIVE is still on heldGgtt: preserve hold (returns 0). */
    assert(xfScanoutHoldShouldClearOnKeptEx(0, 1, 1u, heldGgtt, heldGgtt) == 0);
    /* When promoteNext == 0 (going idle, busy -> 0): MUST clear unconditionally (returns 1) even if rawLive == heldGgtt! */
    assert(xfScanoutHoldShouldClearOnKeptEx(0, 0, 1u, heldGgtt, heldGgtt) == 1);
    /* When promoteNext == 1 and PLANE_SURFLIVE moved away: clears (returns 1). */
    assert(xfScanoutHoldShouldClearOnKeptEx(0, 1, 1u, heldGgtt, 0x56780000u) == 1);

    /* 2. Dedicated WS-only wsEmaUs immune to uncapped client foreign_surf wait spikes! */
    struct xf_autogt st;
    xf_autogt_init(&st);
    uint64_t t = 5000000000ull;
    /* WS completes fast 1200 us composites -> wsEmaUs = 1200 us. */
    assert(xf_autogt_record_ws_ready_at(&st, 1200, t, 11111u) == 1200);
    assert(st.wsEmaUs == 1200 && st.emaUs == 1200);
    /* Uncapped client hits 20x 12000 us foreign_surf waits -> AutoGT emaUs spikes > 10000 us
     * (promoting GT to RP0 2200 MHz), while wsEmaUs stays at 1200 us so 90 Hz pipelining stays ON! */
    for (int i = 0; i < 20; i++) {
        t += 11111000ull;
        (void)xf_autogt_record_ready_at(&st, 12000, t, 11111u);
    }
    assert(st.emaUs > 10000);
    assert(st.wsEmaUs == 1200);
    assert(xfPipeReadyMarginSafeEx(st.emaUs, 1200, 11111u) == 0);   /* poisoned emaUs WOULD kill pipelining! */
    assert(xfPipeReadyMarginSafeEx(st.wsEmaUs, 1200, 11111u) == 1); /* isolated wsEmaUs keeps 90 Hz pipelining ON! */
    xf_autogt_on_idle(&st);
    assert(st.wsEmaUs == 0 && st.wsEmaInit == 0);

    std::printf("PASS: test_r74_kept_to_idle_and_ws_ema_isolation\n");
}

static void test_r74_source_contracts(void)
{
    char *glue = load_src("XeGfxAccel/accel/xeflip_glue.inc");
    assert(std::strstr(glue, "gXeAutoGtHighMhz = 2200, gXeAutoGtScaledMhz = 2200") != nullptr);
    assert(std::strstr(glue, "nvaccel_auto_gt_util_tier") != nullptr);
    assert(std::strstr(glue, "nvaccel_auto_gt_batt_max_mhz") != nullptr);
    assert(std::strstr(glue, "static void nvXeGtOnUtilSample(uint64_t deltaAccNs, uint64_t deltaWallNs)") != nullptr);
    assert(std::strstr(glue, "static void nvXeGtOnAccounting(uint64_t deltaNs)") != nullptr);
    assert(std::strstr(glue, "gXeWsReadyEmaUs") != nullptr);
    assert(std::strstr(glue, "xfForeignWriterShouldYield(") != nullptr);
    assert(std::strstr(glue, "xfForeignExpireStaleRateLimited(") != nullptr);
    assert(std::strstr(glue, "gForeignTable.activeWaiters") != nullptr);
    assert(std::strstr(glue, "nvXeWsDirtyRecordBandsAndRect(") != nullptr);
    /* Contracts in xeflip_glue.inc */
    assert(std::strstr(glue, "static IOLock *xfIdleLock(void)") != nullptr);
    assert(std::strstr(glue, "gXfPendingRebindInvalidate") != nullptr);
    assert(std::strstr(glue, "gXfPendingShutdownCleanup") != nullptr);
    assert(std::strstr(glue, "xfFlushPendingRebindInvalidate()") != nullptr);
    assert(std::strstr(glue, "xfProbePipeHwState(") != nullptr);
    assert(std::strstr(glue, "gXfRetiredOverflow") != nullptr);
    assert(std::strstr(glue, "xfQuarantineSlotLocked(") != nullptr);
    assert(std::strstr(glue, "xfDrainRetiredLocked(") != nullptr);
    assert(std::strstr(glue, "(size_t)m->getLength() >= slotBytes") != nullptr);
    assert(std::strstr(glue, "if (homed && gXf.boot)") != nullptr);
    assert(std::strstr(glue, "return xfNo(-12);") != nullptr);
    assert(std::strstr(glue, "nvXeWsDirtyMarkNoArgIfRelevant(") != nullptr);
    assert(std::strstr(glue, "gXfShutdownDone") != nullptr);
    std::free(glue);

    char *accel = load_src("XeGfxAccel/accel/nvrm-accel.cpp");
    assert(std::strstr(accel, "KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxAccel, \"0.9.36\"") != nullptr);
    assert(std::strstr(accel, "systemWillShutdown(IOOptionBits specifier)") != nullptr);
    assert(std::strstr(accel, "nvXeWsDirtyMarkNoArgIfRelevant(") != nullptr);
    assert(std::strstr(accel, "nvXeGtOnUtilSample(delta_acc_ns, delta_wall_ns);") != nullptr);
    assert(std::strstr(accel, "nvXeWsDirtyRecordBandsAndRect(") != nullptr);
    /* Contracts in nvrm-accel.cpp */
    assert(std::strstr(accel, "fFBNote->remove();") != nullptr);
    assert(std::strstr(accel, "fIntelNote->remove();") != nullptr);
    assert(std::strstr(accel, "fBootNote->remove();") != nullptr);
    assert(std::strstr(accel, "static NVAccel *retainLive()") != nullptr);
    assert(std::strstr(accel, "static NVAccel *retainForTeardown()") != nullptr);
    assert(std::strstr(accel, "gAccelStopping") != nullptr);
    {
        const char *stopFn = std::strstr(accel, "virtual void stop(IOService *provider)");
        const char *setStopping = stopFn ? std::strstr(stopFn, "__atomic_store_n(&gAccelStopping, 1u") : nullptr;
        const char *superStop = setStopping ? std::strstr(setStopping, "IOGraphicsAccelerator2::stop(provider);") : nullptr;
        const char *clearAccel = superStop ? std::strstr(superStop, "__atomic_store_n(&gAccel, (NVAccel *)nullptr") : nullptr;
        assert(stopFn != nullptr && setStopping != nullptr && superStop != nullptr && clearAccel != nullptr);
    }
    std::free(accel);

    char *acc = load_src("XeGfxAccel/accel/nvaccel_gpu_accounting.h");
    const char *unlock = std::strstr(acc, "IOLockUnlock(fLock);");
    const char *hook = std::strstr(acc, "nvXeGtOnAccounting(delta_ns);");
    assert(unlock != nullptr && hook != nullptr && hook > unlock); /* strictly AFTER IOLockUnlock(fLock)! */
    std::free(acc);

    char *plist = load_src("XeGfxAccel/accel/xe/Info.plist");
    assert(std::strstr(plist, "<key>CFBundleShortVersionString</key><string>0.9.36</string>") != nullptr);
    assert(std::strstr(plist, "<key>CFBundleVersion</key><string>0.9.36</string>") != nullptr);
    std::free(plist);

    /* r75 xfWsDirtyHasSid & offscreen no_arg non-eviction invariant */
    {
        struct XfWsDirtyTable dt;
        xfWsDirtyInit(&dt);
        assert(xfWsDirtyHasSid(&dt, 100u) == 0);
        assert(xfWsDirtyRecordBands(&dt, 100u, 0x0full) == 1);
        assert(xfWsDirtyHasSid(&dt, 100u) == 1);
        /* 500 offscreen layer SIDs ignored when !xfWsDirtyHasSid -> scanout SID 100u survives 100%! */
        for (uint32_t off = 1000u; off < 1500u; off++) {
            assert(xfWsDirtyHasSid(&dt, off) == 0);
        }
        uint32_t x0 = 0, y0 = 0, x1 = 0, y1 = 0;
        uint64_t bands = 0;
        int stD = 0, stS = 0;
        assert(xfWsDirtyConsumePairEx(&dt, 100u, 0u, &x0, &y0, &x1, &y1, &bands, &stD, &stS) == XF_WS_DIRTY_PARTIAL);
        assert(bands == 0x0full);
    }

    std::printf("PASS: test_r74_source_contracts + r75 invariants\n");
}

int main(void)
{
    test_r74_autogt_rp0_and_util_tier();
    test_r74_clwb_non_escalation_and_2d_band_rect();
    test_r74_foreign_fairness_and_hygiene();
    test_r74_kept_to_idle_and_ws_ema_isolation();
    test_r74_source_contracts();
    std::printf("ALL R75 XEGFXACCEL 0.9.21 UNIT + FAIRNESS STRESS TESTS PASSED!\n");
    return 0;
}

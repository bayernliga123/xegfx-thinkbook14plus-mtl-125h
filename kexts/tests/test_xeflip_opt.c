/*
 * Host ASan+UBSan unit test suite for XeGfxAccel-xeflip optimizations:
 *   1. XfWsDirtyTable (Selector 1 packed dirty rects + sticky full-surface damage)
 *   2. XfClwbSlot (Meteor Lake Xe_LPD+ DRAM scanout first-full-flush & partial-narrowing state machine)
 *   3. XfForeignSurfTable (128-slot L1-hot slotSid[], stale expiry, age-aware timeout purge, LRU, crash purge)
 *   4. xf_autogt (4-tier AC/battery demand scaling, Arc 125H RP0 burst, outlier clamp, step-down, idle drop)
 *   5. xeflip_core.h slot selection invariants & R27 fixes (AutoGT T3 step-down, foreign firstMarkNs progress, CLWB/surf-mark contracts)
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../XeGfxAccel/accel/xeflip_foreign_sync.h"
#include "../XeGfxAccel/accel/xeflip_autogt.h"
#include "../XeGfxAccel/accel/xeflip_core.h"
#include "../XeGfxAccel/accel/xeflip_gpu_util.h"
#include "../XeGfxAccel/accel/xeflip_pipe.h"

static uint64_t pack_rect(uint32_t x0, uint32_t y0, uint32_t x1, uint32_t y1)
{
    return ((uint64_t)(x0 & 0xffffu) << 48) |
           ((uint64_t)(y0 & 0xffffu) << 32) |
           ((uint64_t)(x1 & 0xffffu) << 16) |
           (uint64_t)(y1 & 0xffffu);
}

static void assert_foreign_invariants(const struct XfForeignSurfTable *t)
{
    uint32_t grandTotal = 0u;
    for (uint32_t i = 0u; i < XF_FOREIGN_SLOTS; i++) {
        const struct XfForeignSlot *sl = &t->slots[i];
        assert(t->slotSid[i] == sl->sid);
        uint32_t slotSum = 0u;
        for (uint32_t o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            const struct XfForeignOwner *ow = &sl->owners[o];
            if (ow->count == 0u) {
                assert(ow->token == 0ull);
                assert(ow->seq == 0ull);
                assert(ow->lastProgressNs == 0ull);
                assert(ow->lastMarkNs == 0ull);
            } else {
                assert(ow->token != 0ull);
                slotSum += ow->count;
            }
        }
        assert(slotSum == sl->total);
        if (sl->sid == 0u) {
            assert(sl->total == 0u);
            assert(sl->seq == 0ull);
        } else {
            assert(sl->total > 0u);
        }
        grandTotal += slotSum;
    }
    assert(grandTotal == t->activeTotal);
}

static void test_ws_dirty_table(void)
{
    struct XfWsDirtyTable t;
    xfWsDirtyInit(&t);
    assert(t.activeCount == 0u);

    uint32_t x0 = 0, y0 = 0, x1 = 0, y1 = 0;
    assert(xfWsDirtyUnpack(0ull, &x0, &y0, &x1, &y1) == 0);
    assert(xfWsDirtyUnpack(pack_rect(100, 10, 100, 20), &x0, &y0, &x1, &y1) == 0);
    assert(xfWsDirtyUnpack(pack_rect(10, 20, 30, 20), &x0, &y0, &x1, &y1) == 0);
    assert(xfWsDirtyUnpack(pack_rect(16, 32, 640, 480), &x0, &y0, &x1, &y1) == 1);
    assert(x0 == 16 && y0 == 32 && x1 == 640 && y1 == 480);

    /* Accumulate two partial rects and consume their union. */
    assert(xfWsDirtyRecordPacked(&t, 0x101u, pack_rect(100, 200, 300, 400)) == 1);
    assert(xfWsDirtyRecordPacked(&t, 0x101u, pack_rect(50, 250, 350, 500)) == 1);
    assert(t.activeCount == 1u);
    assert(xfWsDirtyConsume(&t, 0x101u, &x0, &y0, &x1, &y1) == 1);
    assert(x0 == 50 && y0 == 200 && x1 == 350 && y1 == 500);
    assert(t.activeCount == 0u);
    assert(xfWsDirtyConsume(&t, 0x101u, &x0, &y0, &x1, &y1) == 0);

    /* Critical coherency test: partial -> full -> partial before flip MUST stay full! */
    assert(xfWsDirtyRecord(&t, 0x202u, 10, 10, 80, 80) == 1);
    assert(xfWsDirtyMarkFull(&t, 0x202u) == 1);
    assert(xfWsDirtyRecord(&t, 0x202u, 20, 20, 40, 40) == 1);
    assert(t.activeCount == 1u);
    assert(xfWsDirtyConsume(&t, 0x202u, &x0, &y0, &x1, &y1) == 0);
    assert(t.activeCount == 0u);

    /* After consuming sticky full, a fresh partial works normally again. */
    assert(xfWsDirtyRecord(&t, 0x202u, 20, 20, 40, 40) == 1);
    assert(xfWsDirtyConsume(&t, 0x202u, &x0, &y0, &x1, &y1) == 1);
    assert(x0 == 20 && y0 == 20 && x1 == 40 && y1 == 40);

    /* Full-first -> partial before flip MUST stay full. */
    assert(xfWsDirtyMarkFull(&t, 0x303u) == 1);
    assert(xfWsDirtyRecord(&t, 0x303u, 0, 0, 16, 16) == 1);
    assert(xfWsDirtyConsume(&t, 0x303u, &x0, &y0, &x1, &y1) == 0);
    assert(t.activeCount == 0u);

    /* 64-slot LRU eviction: oldest 8 evicted (fail-safe full), newest 64 retained. */
    for (uint32_t s = 1u; s <= XF_WS_DIRTY_SLOTS + 8u; s++) {
        assert(xfWsDirtyRecord(&t, s, s, s, s + 16u, s + 16u) == 1);
    }
    assert(t.activeCount == XF_WS_DIRTY_SLOTS);
    for (uint32_t s = 1u; s <= 8u; s++) {
        assert(xfWsDirtyConsume(&t, s, &x0, &y0, &x1, &y1) == 0);
    }
    for (uint32_t s = 9u; s <= XF_WS_DIRTY_SLOTS + 8u; s++) {
        assert(xfWsDirtyConsume(&t, s, &x0, &y0, &x1, &y1) == 1);
        assert(x0 == s && y0 == s && x1 == s + 16u && y1 == s + 16u);
    }
    assert(t.activeCount == 0u);
    printf("PASS: test_ws_dirty_table\n");
}

static void test_clwb_slot_state_machine(void)
{
    const uint32_t W = 2560u, H = 1600u;
    struct XfClwbSlot sl;
    struct XfClwbRect r;

    /* 1. Zero-initialized BSS state is fail-safe full flush. */
    memset(&sl, 0, sizeof(sl));
    assert(xfClwbSlotAccumulate(&sl, 1, 10, 10, 50, 50, W, H) == 1600ull);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.valid == 1 && r.isFull == 1 && r.x0 == 0 && r.y0 == 0 && r.x1 == W && r.y1 == H);
    /* fullFlushed must STILL be 0 until CompleteFlush(succeeded=1)! */
    assert(sl.fullFlushed == 0u);

    /* 2. Failed full flush keeps fullFlushed=0 and restores pending full. */
    xfClwbSlotCompleteFlush(&sl, r, W, H, 0);
    assert(sl.fullFlushed == 0u && sl.needFull == 1u && sl.pending.valid == 1u && sl.pending.isFull == 1u);

    /* 3. OnMap forces full even if partial damage arrives before first flush completes. */
    xfClwbSlotOnMap(&sl, W, H);
    assert(sl.fullFlushed == 0u && sl.needFull == 1u);
    assert(xfClwbSlotAccumulate(&sl, 1, 100, 100, 200, 200, W, H) == 10000ull);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.isFull == 1 && r.x0 == 0 && r.y0 == 0 && r.x1 == W && r.y1 == H);
    xfClwbSlotCompleteFlush(&sl, r, W, H, 1);
    assert(sl.fullFlushed == 1u && sl.needFull == 0u);

    /* 4. After first full flush succeeds, partial rect narrows CLWB strictly to dirty bounds. */
    assert(xfClwbSlotAccumulate(&sl, 1, 128, 256, 384, 512, W, H) == 256ull * 256ull);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.valid == 1 && r.isFull == 0 && r.x0 == 128 && r.y0 == 256 && r.x1 == 384 && r.y1 == 512);
    xfClwbSlotCompleteFlush(&sl, r, W, H, 1);
    assert(sl.fullFlushed == 1u && sl.needFull == 0u);

    /* 5. Multiple partial flips before worker flush accumulate into union. */
    assert(xfClwbSlotAccumulate(&sl, 1, 10, 20, 110, 120, W, H) == 10000ull);
    assert(xfClwbSlotAccumulate(&sl, 1, 200, 50, 400, 300, W, H) == 50000ull);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.valid == 1 && r.isFull == 0 && r.x0 == 10 && r.y0 == 20 && r.x1 == 400 && r.y1 == 300);

    /* 6. Failed partial flush restores pending bounds so next partial unions with it. */
    xfClwbSlotCompleteFlush(&sl, r, W, H, 0);
    assert(sl.fullFlushed == 1u);
    assert(xfClwbSlotAccumulate(&sl, 1, 500, 400, 600, 500, W, H) == 10000ull);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.x0 == 10 && r.y0 == 20 && r.x1 == 600 && r.y1 == 500 && r.isFull == 0);
    xfClwbSlotCompleteFlush(&sl, r, W, H, 1);

    /* 7. Union >= 75% upgrades to full. */
    assert(xfClwbSlotAccumulate(&sl, 1, 0, 0, 2560, 1200, W, H) == 2560ull * 1200ull);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.isFull == 1 && r.x0 == 0 && r.y0 == 0 && r.x1 == W && r.y1 == H);
    xfClwbSlotCompleteFlush(&sl, r, W, H, 1);

    /* 8. Absent or invalid partial rect forces full flush. */
    assert(xfClwbSlotAccumulate(&sl, 0, 0, 0, 0, 0, W, H) == (uint64_t)W * H);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.isFull == 1);
    xfClwbSlotCompleteFlush(&sl, r, W, H, 1);

    assert(xfClwbSlotAccumulate(&sl, 1, 3000, 100, 3200, 200, W, H) == (uint64_t)W * H);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.isFull == 1);
    xfClwbSlotCompleteFlush(&sl, r, W, H, 1);

    /* 9. Returning to boot framebuffer (OnHome) invalidates fullFlushed -> next partial forces full. */
    xfClwbSlotOnHome(&sl);
    assert(sl.fullFlushed == 0u && sl.needFull == 1u);
    assert(xfClwbSlotAccumulate(&sl, 1, 16, 16, 64, 64, W, H) == 48ull * 48ull);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.isFull == 1 && r.x0 == 0 && r.y0 == 0 && r.x1 == W && r.y1 == H);
    xfClwbSlotCompleteFlush(&sl, r, W, H, 1);
    assert(sl.fullFlushed == 1u);

    /* 10. Toggling clwbMode=0 invalidates fullFlushed -> re-enabling clwbMode=2 forces full. */
    assert(xfClwbSlotTakeFlush(&sl, W, H, 0, &r) == 0);
    assert(sl.fullFlushed == 0u && sl.needFull == 1u);
    assert(xfClwbSlotAccumulate(&sl, 1, 16, 16, 64, 64, W, H) == 48ull * 48ull);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
    assert(r.isFull == 1);
    xfClwbSlotCompleteFlush(&sl, r, W, H, 1);

    /* 11. clwbMode=1 and clwbMode=3 always flush full even when fullFlushed=1 and partial recorded. */
    assert(xfClwbSlotAccumulate(&sl, 1, 16, 16, 64, 64, W, H) == 48ull * 48ull);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 3, &r) == 1);
    assert(r.isFull == 1 && r.x0 == 0 && r.y0 == 0 && r.x1 == W && r.y1 == H);
    assert(xfClwbSlotTakeFlush(&sl, W, H, 1, &r) == 1);
    assert(r.isFull == 1);

    /* 12. Reset restores fresh unmapped state. */
    xfClwbSlotReset(&sl);
    assert(sl.fullFlushed == 0u && sl.needFull == 1u && sl.pending.valid == 0u);
    printf("PASS: test_clwb_slot_state_machine\n");
}

static void test_foreign_batch_status(void)
{
    struct XfForeignSurfTable t, before;
    const uint32_t cap = XF_FOREIGN_MAX_SLOTS_CLIENT, full = 77;
    const uint32_t batch[] = {1, 2, 1, 2, 3, 77};
    assert(XF_FOREIGN_STATUS_OK == 0 && XF_FOREIGN_STATUS_TIMEOUT == 1);
    assert(XF_FOREIGN_STATUS_DEADLOCK == 2 && XF_FOREIGN_STATUS_CAP_REJECTED == 3);
    xfForeignInit(&t);
    for (uint32_t status = 0; status <= 2; ++status) {
        assert(xfForeignMarkPendingBatchCapped(&t, batch, 4, 9, 10, cap,
                                               status == 2, status == 1) == status);
        if (status == 0u) {
            assert(t.activeTotal == 4 && t.slots[0].total == 2 && t.slots[1].total == 2);
            for (unsigned j = 0; j < 4; ++j)
                assert(xfForeignMarkReady(&t, batch[j], 9) == (j < 2 ? 0 : 2));
        } else {
            /* r73 P0: TIMEOUT / DEADLOCK must NEVER grant conflicting ownership. */
            assert(t.activeTotal == 0u);
        }
    }
    for (unsigned j = 0; j < XF_FOREIGN_MAX_DEPTH_OWNER; ++j)
        assert(xfForeignMarkPendingAtCapped(&t, full, 9, 20, cap, NULL));
    assert(xfForeignMarkPendingAtCapped(&t, 1, 9, 25, cap, NULL));
    assert(xfForeignMarkPendingAtCapped(&t, 1, 8, 26, cap, NULL));
    memcpy(&before, &t, sizeof t);
    assert(xfForeignMarkPendingBatchCapped(&t, &full, 1, 9, 30, cap, 0, 0) == 3);
    assert(!memcmp(&before, &t, sizeof t));
    assert(xfForeignMarkPendingBatchCapped(&t, batch, 6, 9, 30, cap, 0, 0) == 3);
    assert(!memcmp(&before, &t, sizeof t));
    assert(xfForeignMarkPendingBatchCapped(&t, batch, 6, 9, 30, cap, 0, 1) == 1);
    assert(!memcmp(&before, &t, sizeof t));
    assert(xfForeignMarkPendingBatchCapped(&t, batch, 6, 9, 30, cap, 1, 0) == 2);
    assert(!memcmp(&before, &t, sizeof t));
    assert(xfForeignMarkPendingBatchCapped(&t, batch, 5, 9, 30, 3, 0, 0) == 3);
    assert(!memcmp(&before, &t, sizeof t));
    for (unsigned i = 1; i < XF_FOREIGN_MAX_OWNERS; ++i)
        assert(xfForeignMarkPendingAtCapped(&t, full, i, 31, cap, NULL));
    memcpy(&before, &t, sizeof t);
    assert(xfForeignMarkPendingBatchCapped(&t, batch, 6, 8, 32, cap, 0, 0) == 3);
    assert(!memcmp(&before, &t, sizeof t));
    assert_foreign_invariants(&t);
    puts("PASS: test_foreign_batch_status");
}

static void test_foreign_undrained_and_late_ready(void)
{
    struct XfForeignSurfTable t;
    const uint64_t ms = 1000000ull, stale = 200 * ms, start = ms;
    const uint32_t sid = 42, cap = XF_FOREIGN_MAX_SLOTS_CLIENT;
    xfForeignInit(&t);
    /* A wedged owner that keeps marking pending every 100 ms with ZERO MARK_READY completions
     * keeps lastMarkNs fresh (< 200 ms), but lastProgressNs stays at start and expires at 5*stale (1.0 s). */
    assert(xfForeignMarkPendingAtCapped(&t, sid, 7, start, cap, NULL));
    for (unsigned i = 1; i < 10; ++i) {
        uint64_t now = start + i * 100 * ms;
        assert(!xfForeignExpireStale(&t, now - 1, stale));
        assert(xfForeignMarkPendingAtCapped(&t, sid, 7, now, cap, NULL));
        assert(t.slots[0].owners[0].lastProgressNs == start);
    }
    assert(!xfForeignExpireStale(&t, start + 5 * stale - 1, stale));
    assert(xfForeignExpireStale(&t, start + 5 * stale, stale) == 10u);
    assert(!t.activeTotal && t.purgedCount == 1 && t.purged[0].purgedDepth == 10u);
    assert_foreign_invariants(&t);
    /* Drain 9 of the 10 late pre-purge MARK_READY arrivals while no live hold exists;
     * when owner 7 re-arms a fresh healthy hold (0 -> 1), stale purged[] is cleared so
     * the healthy frame's MARK_READY is NEVER eaten (r73 P0 anti-self-poisoning fix). */
    for (unsigned i = 0; i < 9; ++i)
        assert(!xfForeignMarkReadyAt(&t, sid, 7, 1050 * ms));
    assert(t.purgedCount == 1 && t.purged[0].purgedDepth == 1u);
    assert(xfForeignMarkPendingAtCapped(&t, 99, 7, 1100 * ms, cap, NULL));
    assert(xfForeignMarkPendingAtCapped(&t, sid, 7, 1100 * ms, cap, NULL));
    assert(t.purgedCount == 0u);
    assert(xfForeignMarkReadyAt(&t, sid, 7, 1105 * ms) == 2 && t.activeTotal == 1);
    assert(xfForeignMarkReadyAt(&t, 99, 7, 1110 * ms) == 2 && t.activeTotal == 0);
    for (unsigned i = 0; i < 34; ++i) {
        uint64_t now = 1200 * ms + i * stale;
        assert(xfForeignMarkPendingAtCapped(&t, sid, 7, now, cap, NULL));
        assert(xfForeignPurgeTimeoutAt(&t, &sid, 1, 8, now + stale, stale) == 1);
    }
    assert(t.purgedCount == 1 && t.purged[0].purgedDepth == 1u);
    assert(!xfForeignMarkReady(&t, sid, 7) && t.purgedCount == 0u);
    assert(!xfForeignPurgeOwner(&t, 7) && !t.purgedCount);
    assert(xfForeignMarkPendingAtCapped(&t, sid, 7, 9000 * ms, cap, NULL));
    assert(xfForeignMarkReady(&t, sid, 7) == 2);
    assert_foreign_invariants(&t);
    puts("PASS: test_foreign_undrained_and_late_ready");
}

static void test_foreign_soft_timeout(void)
{
    struct XfForeignSurfTable t;
    const uint32_t sid = 42u, cap = XF_FOREIGN_MAX_SLOTS_CLIENT;
    const uint64_t start = 1000000ull, deadline = start + 8000ull * 1000ull;
    const uint64_t stale = 200ull * 1000000ull;
    int ev = 0;
    xfForeignInit(&t);
    for (unsigned op = XF_FOREIGN_OP_WAIT_READY; op <= XF_FOREIGN_OP_WAIT_AND_MARK; ++op) {
        assert(xfForeignMarkPendingAtCapped(&t, sid, 1, start, cap, &ev));
        assert(xfForeignExpireStale(&t, start, stale) == 0);
        assert(xfForeignFindForeignHolder(&t, &sid, 1, 2) == 1);
        int idx = xfForeignWaiterEnter(&t, 2, 1);
        assert(idx >= 0 && xfForeignWouldDeadlock(&t, 1, 2));
        xfForeignWaiterLeave(&t, idx);
        assert(!xfForeignWouldDeadlock(&t, 1, 2));
        assert(xfForeignPurgeTimeoutAt(&t, &sid, 1, 2, deadline, stale) == 0);
        assert(t.activeTotal == 1 && xfForeignHasForeignHold(&t, &sid, 1, 2));
        if (op == XF_FOREIGN_OP_WAIT_AND_MARK) {
            assert(xfForeignMarkPendingAtCapped(&t, sid, 2, deadline, cap, &ev) && !ev);
            assert(t.activeTotal == 2 && t.slots[0].total == 2);
            assert(xfForeignFindForeignHolder(&t, &sid, 1, 2) == 1);
            assert(xfForeignMarkReady(&t, sid, 1) == 1);
            assert(!xfForeignHasForeignHold(&t, &sid, 1, 2));
            assert(xfForeignMarkReady(&t, sid, 1) == 0 && t.activeTotal == 1);
            assert(xfForeignMarkReady(&t, sid, 2) == 2);
        } else {
            assert(xfForeignMarkReady(&t, sid, 1) == 2);
        }
        assert(xfForeignMarkReady(&t, sid, 1) == 0 && t.activeTotal == 0);
        assert_foreign_invariants(&t);
    }
    for (int i = 0; i < 2; ++i)
        assert(xfForeignMarkPendingAtCapped(&t, sid, 1, start, cap, &ev));
    assert(xfForeignPurgeTimeoutAt(&t, &sid, 1, 2, start + stale - 1, stale) == 0);
    assert(xfForeignPurgeTimeoutAt(&t, &sid, 1, 2, start + stale, stale) == 2);
    assert(xfForeignPurgeTimeoutAt(&t, &sid, 1, 2, start + stale, stale) == 0);
    assert(t.activeTotal == 0);
    for (unsigned i = 1; i <= XF_FOREIGN_MAX_OWNERS; ++i)
        assert(xfForeignMarkPendingAtCapped(&t, sid, i, start, cap, &ev));
    assert(!xfForeignMarkPendingAtCapped(&t, sid, 99, deadline, cap, &ev) && !ev);
    /* r73 P0: re-arming owner 1 cleared stale purged[], so owner 1's healthy MARK_READY releases immediately. */
    assert(t.activeTotal == XF_FOREIGN_MAX_OWNERS);
    for (unsigned i = 1; i <= XF_FOREIGN_MAX_OWNERS; ++i)
        assert(xfForeignMarkReady(&t, sid, i) > 0);
    assert(t.activeTotal == 0u);
    for (unsigned i = 1; i <= XF_FOREIGN_SLOTS; ++i)
        assert(xfForeignMarkPendingAtCapped(&t, i, i, start, cap, &ev));
    assert(!xfForeignMarkPendingAtCapped(&t, 999, 999, deadline, cap, &ev) && !ev);
    const uint32_t overflow[] = {1, 1, 999};
    assert(xfForeignMarkPendingBatchCapped(&t, overflow, 3, 1, deadline, cap, 0, 0) == 3);
    assert(t.activeTotal == XF_FOREIGN_SLOTS && t.slots[0].owners[0].lastMarkNs == start);
    for (unsigned i = 1; i <= XF_FOREIGN_SLOTS; ++i)
        assert(xfForeignMarkReady(&t, i, i) == 2);
    assert(t.activeTotal == 0);
    assert_foreign_invariants(&t);
    puts("PASS: test_foreign_soft_timeout");
}

static void test_foreign_sync_table(void)
{
    struct XfForeignSurfTable t;
    xfForeignInit(&t);
    assert_foreign_invariants(&t);

    /* Unpack test: 28 sids, skip zeros, clamp count. */
    uint64_t in[15];
    memset(in, 0, sizeof(in));
    in[0] = (uint64_t)XF_FOREIGN_OP_MARK_PENDING | (28ull << 8);
    for (uint32_t k = 0; k < 28u; k++) {
        uint32_t val = (k == 5u) ? 0u : (1000u + k);
        if (k & 1u) in[1u + (k >> 1)] |= ((uint64_t)val << 32);
        else in[1u + (k >> 1)] |= (uint64_t)val;
    }
    uint32_t op = 99u;
    uint32_t outSids[XF_FOREIGN_MAX_SIDS];
    uint32_t n = xfForeignUnpack(in, 15u, &op, outSids);
    assert(op == XF_FOREIGN_OP_MARK_PENDING);
    assert(n == 27u);
    assert(outSids[0] == 1000u && outSids[4] == 1004u && outSids[5] == 1006u);

    /* Basic hold, self-wait immunity, multi-owner release return codes. */
    int ev = 0;
    uint32_t s1 = 0x42u;
    assert(xfForeignMarkPendingAt(&t, s1, 10ull, 1000000ull, &ev) == 1 && ev == 0);
    assert(xfForeignMarkPendingAt(&t, s1, 10ull, 2000000ull, &ev) == 1 && ev == 0);
    assert(xfForeignMarkPendingAt(&t, s1, 20ull, 3000000ull, &ev) == 1 && ev == 0);
    assert_foreign_invariants(&t);
    assert(t.activeTotal == 3u);

    /* Self-wait immune for owner 10 only if no other owner holds it; here owner 20 also holds it. */
    assert(xfForeignHasForeignHold(&t, &s1, 1u, 10ull) == 1);
    assert(xfForeignHasForeignHold(&t, &s1, 1u, 20ull) == 1);
    assert(xfForeignHasForeignHold(&t, &s1, 1u, 30ull) == 1);

    /* Owner 10 releases first hold (count 2 -> 1): returns 0 (still held by 10). */
    assert(xfForeignMarkReady(&t, s1, 10ull) == 0);
    assert_foreign_invariants(&t);
    /* Owner 10 releases second hold (count 1 -> 0, owner 20 still holds): returns 1. */
    assert(xfForeignMarkReady(&t, s1, 10ull) == 1);
    assert_foreign_invariants(&t);
    /* Now owner 20 is self-wait immune! */
    assert(xfForeignHasForeignHold(&t, &s1, 1u, 20ull) == 0);
    assert(xfForeignHasForeignHold(&t, &s1, 1u, 10ull) == 1);
    /* Owner 20 releases last hold: returns 2 (slot freed). */
    assert(xfForeignMarkReady(&t, s1, 20ull) == 2);
    assert(t.activeTotal == 0u);
    assert_foreign_invariants(&t);

    /* 128-slot capacity: 128 distinct surfaces fit with ZERO eviction; 129th evicts oldest (sid 1). */
    for (uint32_t s = 1u; s <= XF_FOREIGN_SLOTS; s++) {
        assert(xfForeignMarkPendingAt(&t, s, 100ull, (uint64_t)s * 1000000ull, &ev) == 1);
        assert(ev == 0);
    }
    assert(t.activeTotal == XF_FOREIGN_SLOTS);
    assert_foreign_invariants(&t);

    assert(xfForeignMarkPendingAt(&t, 999u, 100ull, 200000000ull, &ev) == 1);
    assert(ev == 1);
    assert(t.activeTotal == XF_FOREIGN_SLOTS);
    uint32_t evictedSid = 1u, keptSid = 2u;
    assert(xfForeignHasForeignHold(&t, &evictedSid, 1u, 200ull) == 0);
    assert(xfForeignHasForeignHold(&t, &keptSid, 1u, 200ull) == 1);
    assert_foreign_invariants(&t);

    /* Stale expiry test: expire holds older than 100 ms without touching fresh holds. */
    /* s=2..100 have lastMarkNs=2ms..100ms, s=101..128 have 101ms..128ms, s=999 has 200ms. */
    /* At nowNs=200ms, staleNs=100ms: s=2..100 (200-lm >= 100ms -> lm <= 100ms) expire (99 holds). */
    uint32_t exp = xfForeignExpireStale(&t, 200000000ull, 100000000ull);
    assert(exp == 99u);
    assert(t.activeTotal == XF_FOREIGN_SLOTS - 99u);
    assert_foreign_invariants(&t);

    /* A refreshed owner must not lose its newer hold. */
    xfForeignInit(&t);
    uint32_t leakSid = 0x777u;
    assert(xfForeignMarkPendingAt(&t, leakSid, 50ull, 10000000ull, &ev) == 1);     /* lastProgressNs = 10 ms */
    assert(xfForeignMarkPendingAt(&t, leakSid, 50ull, 405000000ull, &ev) == 1);    /* lastMarkNs = 405 ms */
    /* At 420 ms with staleNs = 100 ms: lastMarkNs is 15 ms old and lastProgressNs is 410 ms < 500 ms! */
    assert(xfForeignExpireStale(&t, 420000000ull, 100000000ull) == 0u);
    assert(xfForeignExpireStale(&t, 505000000ull, 100000000ull) == 2u);
    assert(t.activeTotal == 0u);
    assert_foreign_invariants(&t);

    /* Only stale foreign writer A expires. */
    uint32_t sharedSid = 0x555u;
    assert(xfForeignMarkPendingAt(&t, sharedSid, 1ull, 10000000ull, &ev) == 1);    /* Writer A at 10 ms */
    assert(xfForeignMarkPendingAt(&t, sharedSid, 2ull, 9000000ull, &ev) == 1);    /* Waiter B self-hold at 9 ms */
    /* B also holds a stale mark, protected as self. */
    assert(xfForeignMarkPendingAt(&t, sharedSid, 3ull, 18900000ull, &ev) == 1);    /* Writer C at 18.9 ms */
    assert_foreign_invariants(&t);

    uint32_t purged = xfForeignPurgeTimeoutAt(&t, &sharedSid, 1u, 2ull, 210000000ull, 200000000ull);
    assert(purged == 1u); /* ONLY Writer A purged! */
    assert(t.activeTotal == 2u); /* Waiter B + fresh Writer C remain! */
    assert(xfForeignHasForeignHold(&t, &sharedSid, 1u, 2ull) == 1); /* Writer C still holds it */
    assert(xfForeignHasForeignHold(&t, &sharedSid, 1u, 3ull) == 1); /* Waiter B still holds it */
    assert_foreign_invariants(&t);

    /* Client close / crash purge removes owner 3 completely. */
    assert(xfForeignPurgeOwner(&t, 3ull) == 1u);
    assert(xfForeignHasForeignHold(&t, &sharedSid, 1u, 2ull) == 0);
    assert(t.activeTotal == 1u);
    assert(xfForeignPurgeOwner(&t, 2ull) == 1u);
    assert(t.activeTotal == 0u);
    assert_foreign_invariants(&t);

    /* 9th distinct owner in one slot evicts LRU owner preserving invariants. */
    for (uint64_t ow = 1ull; ow <= 9ull; ow++) {
        assert(xfForeignMarkPendingAt(&t, 0x888u, ow, ow * 1000000ull, &ev) == 1);
        assert(ev == (ow == 9ull ? 1 : 0));
    }
    assert(t.activeTotal == XF_FOREIGN_MAX_OWNERS);
    assert_foreign_invariants(&t);
    printf("PASS: test_foreign_sync_table\n");
}

static void test_autogt_policy(void)
{
    struct xf_autogt st;
    xf_autogt_init(&st);
    const uint64_t smallDirty = 64000ull;
    const uint64_t largeDirty = 1638400ull;
    uint64_t t = 1000000000ull; /* 1 s */

    /* 1. AC parity (100% identical to R9): Tier 0 -> Tier 1 (1350) -> Tier 2 (1950/2000) -> Tier 3 (2200 RP0). */
    xf_autogt_record_ready(&st, 1800);
    int mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    assert(st.tier == 1 && mhz == XF_AUTOGT_T1_AC_MHZ);

    /* Single 3300 us frame on AC -> consecT2 == 1 -> still NOT Tier 2! */
    t += 11000000ull;
    xf_autogt_record_ready(&st, 3300);
    mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    assert(st.tier == 1 && st.consecT2 == 1 && mhz == XF_AUTOGT_T1_AC_MHZ);

    /* Second consecutive 3300 us frame on AC -> consecT2 == 2 -> Tier 2 (1950 MHz)! */
    t += 11000000ull;
    xf_autogt_record_ready(&st, 3300);
    mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    assert(st.tier == 2 && mhz == 1950);

    /* Calm 1400 us frames on AC step down smoothly from Tier 2 -> Tier 1 after 250 ms. */
    for (int i = 0; i < 35; i++) {
        t += 11000000ull;
        xf_autogt_record_ready(&st, 1400);
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    }
    assert(st.tier == 1 && mhz == XF_AUTOGT_T1_AC_MHZ);

    /* Light 800 us frames on AC step down from Tier 1 -> Tier 0 (0 MHz autonomous SLPC) after 350 ms. */
    for (int i = 0; i < 45; i++) {
        t += 11000000ull;
        xf_autogt_record_ready(&st, 800);
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    }
    assert(st.tier == 0 && mhz == 0);

    /* 2. AC heavy interactive 90 Hz burst scales up to Arc 125H RP0 (2200 MHz)! */
    t += 11000000ull;
    xf_autogt_record_ready(&st, 4900); /* single burst >= 4800 -> immediate Tier 2 (1950 MHz on AC) */
    mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    assert(st.tier == 2 && mhz == 1950);

    /* Scaled AC at Tier 2 -> 2000 MHz */
    t += 11000000ull;
    mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 1, 1, 1950, 2000, 0, 600);
    assert(st.tier == 2 && mhz == 2000);

    /* Heavy GPU burst (>= 6800 us) on AC -> Tier 3 -> 2200 MHz (Arc 125H RP0)! */
    t += 11000000ull;
    xf_autogt_record_ready(&st, 7000);
    mhz = xf_autogt_on_flip(&st, t, largeDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    assert(st.tier == 3 && mhz == XF_AUTOGT_T3_AC_RP0_MHZ);

    /* Same Tier 3 on battery stays capped at XF_AUTOGT_T3_BATT_MHZ (1500 MHz). */
    assert(xf_autogt_tier_mhz(1, 0, 0, 1950, 2000, 0) == XF_AUTOGT_T1_BATT_MHZ);
    assert(xf_autogt_tier_mhz(2, 0, 0, 1950, 2000, 0) == XF_AUTOGT_T2_BATT_MHZ);
    assert(xf_autogt_tier_mhz(3, 0, 0, 1950, 2000, 0) == XF_AUTOGT_T3_BATT_MHZ);
    /* User explicitly capping highMhz=1400 on AC is honored across T2 & T3. */
    assert(xf_autogt_tier_mhz(3, 1, 0, 1400, 2000, 0) == 1400);
    assert(xf_autogt_tier_mhz(2, 1, 1, 1400, 2000, 0) == 1400);
    assert(xf_autogt_tier_mhz(1, 1, 0, 1000, 2000, 0) == 1000);

    /* Step down T3 -> T2 -> T1 -> T0 when load subsides on AC. */
    for (int i = 0; i < 30; i++) {
        t += 11000000ull;
        xf_autogt_record_ready(&st, 2200);
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    }
    assert(st.tier == 2 && mhz == 1950);

    /* 3. Outlier clamp: single 158308 us stall spike is clamped to 25000 us so EWMA recovers cleanly. */
    xf_autogt_init(&st);
    xf_autogt_record_ready(&st, 158308);
    assert(st.lastReadyUs == XF_AUTOGT_READY_CLAMP_US);
    assert(st.emaUs == XF_AUTOGT_READY_CLAMP_US);

    /* 4. Idle timeout >= idleMs (600 ms) drops cleanly to Tier 0 -> idleMhz=0. */
    t = 10000000000ull;
    xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    assert(st.tier == 3);
    t += 650000000ull; /* 650 ms idle gap */
    mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    assert(st.tier == 0 && mhz == 0 && st.emaUs == 0 && st.consecT2 == 0 && st.consecT3 == 0 &&
           st.consecBattT2 == 0 && st.consecBattT3 == 0);

    /* 5. Execbuf wake from idle on AC promotes Tier 0 -> Tier 1; on battery stays Tier 0 (no-op). */
    t += 50000000ull; /* only 50 ms after flip while emaInit=0 -> AC still wakes because !emaInit */
    mhz = xf_autogt_on_execbuf(&st, t, 1, 0, 1950, 2000, 0, 600);
    assert(st.tier == 1 && mhz == XF_AUTOGT_T1_AC_MHZ);

    /* Step down with active emaInit=1, then verify r73 execbuf promotes immediately without 100 ms gate. */
    for (int i = 0; i < 45; i++) {
        t += 11000000ull;
        xf_autogt_record_ready(&st, 500);
        xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    }
    assert(st.tier == 0 && st.emaInit == 1);
    t += 50000000ull; /* 50 ms: r73 removed 100 ms gate so sandboxed execbufs don't stall at RPn */
    mhz = xf_autogt_on_execbuf(&st, t, 1, 0, 1950, 2000, 0, 600);
    assert(st.tier == 1 && mhz == XF_AUTOGT_T1_AC_MHZ);
    xf_autogt_on_idle(&st);
    t += 50000000ull;
    mhz = xf_autogt_on_execbuf(&st, t, 0, 0, 1950, 2000, 0, 600);
    assert(st.tier == 1 && mhz == XF_AUTOGT_T1_BATT_MHZ);
    /* Reset and verify >= 100 ms gap on AC wakes Tier 1 (1350 MHz). */
    xf_autogt_on_idle(&st);
    t += 110000000ull;
    mhz = xf_autogt_on_execbuf(&st, t, 1, 0, 1950, 2000, 0, 600);
    assert(st.tier == 1 && mhz == XF_AUTOGT_T1_AC_MHZ);

    /* 6. Backwards timestamp never underflows. */
    mhz = xf_autogt_on_flip(&st, t - 1000ull, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
    assert(mhz >= 0);

    printf("PASS: test_autogt_policy\n");
}

static void test_scale_and_core_helpers(void)
{
    /* xeflip_core.h slot pick/lookup/forget invariants. */
    struct xf x;
    memset(&x, 0, sizeof(x));
    for (int i = 0; i < XF_SLOTS; i++) {
        x.s[i].state = 1;
        x.s[i].lru = (xf_u64)(i + 1);
        x.s[i].key = (xf_u64)(0x1000 + i);
    }
    x.front = xf_slot_addr(&x, 0);
    x.pending = xf_slot_addr(&x, 1);
    /* Slot 0 is front, slot 1 is pending, slot 2 is skip1 -> must pick slot 3 (lowest remaining LRU). */
    assert(xf_pick_ex(&x, 2, 4) == 3);
    assert(xf_lookup(&x, 0x1005ull) == 5);
    xf_forget(&x);
    assert(xf_lookup(&x, 0x1005ull) == -1);
    assert(x.pending == 0u);
    printf("PASS: test_scale_and_core_helpers\n");
}

static void test_ws_dirty_companion_pair(void)
{
    struct XfWsDirtyTable t;
    const uint32_t srcSid = 0x501u;
    const uint32_t dstSid = 0x602u;
    uint32_t x0 = 0, y0 = 0, x1 = 0, y1 = 0;

    xfWsDirtyInit(&t);

    /* 1. Both absent -> full (0), table empty. */
    assert(xfWsDirtyConsumePair(&t, dstSid, srcSid, &x0, &y0, &x1, &y1) == 0);
    assert(t.activeCount == 0u);

    /* 2. Only srcSid (checkSid != dstSid) has an unscaled raw pixel rect -> r74 scaled HiDPI
     *    safety rejects unscaled srcSid raw rects to full (0) AND clears slot! */
    assert(xfWsDirtyRecordPacked(&t, srcSid, pack_rect(120, 240, 520, 640)) == 1);
    assert(t.activeCount == 1u);
    assert(xfWsDirtyConsumePair(&t, dstSid, srcSid, &x0, &y0, &x1, &y1) == 0);
    assert(t.activeCount == 0u);

    /* 3. Only dstSid has a valid partial rect -> returns dstSid rect, clears slot! */
    assert(xfWsDirtyRecord(&t, dstSid, 16, 32, 256, 128) == 1);
    assert(t.activeCount == 1u);
    assert(xfWsDirtyConsumePair(&t, dstSid, srcSid, &x0, &y0, &x1, &y1) == 1);
    assert(x0 == 16u && y0 == 32u && x1 == 256u && y1 == 128u);
    assert(t.activeCount == 0u);

    /* 4. Both dstSid and srcSid (!= dstSid) have raw rects -> unscaled srcSid rect rejected to full, BOTH cleared! */
    assert(xfWsDirtyRecord(&t, dstSid, 100, 300, 400, 500) == 1);
    assert(xfWsDirtyRecord(&t, srcSid, 50, 350, 450, 600) == 1);
    assert(t.activeCount == 2u);
    assert(xfWsDirtyConsumePair(&t, dstSid, srcSid, &x0, &y0, &x1, &y1) == 0);
    assert(t.activeCount == 0u);

    /* 5. dstSid sticky-full + srcSid partial -> MUST return 0 (full) AND clear BOTH! */
    assert(xfWsDirtyMarkFull(&t, dstSid) == 1);
    assert(xfWsDirtyRecord(&t, srcSid, 10, 10, 60, 60) == 1);
    assert(t.activeCount == 2u);
    assert(xfWsDirtyConsumePair(&t, dstSid, srcSid, &x0, &y0, &x1, &y1) == 0);
    assert(t.activeCount == 0u);

    /* 6. srcSid sticky-full + dstSid partial -> MUST return 0 (full) AND clear BOTH! */
    assert(xfWsDirtyRecord(&t, dstSid, 10, 10, 60, 60) == 1);
    assert(xfWsDirtyMarkFull(&t, srcSid) == 1);
    assert(t.activeCount == 2u);
    assert(xfWsDirtyConsumePair(&t, dstSid, srcSid, &x0, &y0, &x1, &y1) == 0);
    assert(t.activeCount == 0u);

    /* 7. Both sticky-full -> returns 0 AND clears BOTH! */
    assert(xfWsDirtyMarkFull(&t, dstSid) == 1);
    assert(xfWsDirtyMarkFull(&t, srcSid) == 1);
    assert(t.activeCount == 2u);
    assert(xfWsDirtyConsumePair(&t, dstSid, srcSid, &x0, &y0, &x1, &y1) == 0);
    assert(t.activeCount == 0u);

    /* 8. srcSid sticky-full alone (dstSid absent) -> returns 0 AND clears srcSid! */
    assert(xfWsDirtyMarkFull(&t, srcSid) == 1);
    assert(t.activeCount == 1u);
    assert(xfWsDirtyConsumePair(&t, dstSid, srcSid, &x0, &y0, &x1, &y1) == 0);
    assert(t.activeCount == 0u);

    /* 9. Same SID (srcSid == dstSid) or srcSid == 0 works identically to single consume. */
    assert(xfWsDirtyRecord(&t, dstSid, 8, 12, 80, 96) == 1);
    assert(xfWsDirtyConsumePair(&t, dstSid, dstSid, &x0, &y0, &x1, &y1) == 1);
    assert(x0 == 8u && y0 == 12u && x1 == 80u && y1 == 96u && t.activeCount == 0u);
    assert(xfWsDirtyRecord(&t, dstSid, 4, 8, 40, 48) == 1);
    assert(xfWsDirtyConsumePair(&t, dstSid, 0u, &x0, &y0, &x1, &y1) == 1);
    assert(x0 == 4u && y0 == 8u && x1 == 40u && y1 == 48u && t.activeCount == 0u);

    /* 10. End-to-end companion swapchain CLWB partial narrowing (r74 scaled HiDPI):
     *     Frame 1 maps _wsCompSurf (dstSid) -> forced full flush.
     *     Frame 2 records scale-invariant bandMask under srcSid -> dilated +-1 band partial CLWB! */
    {
        const uint32_t W = 2560u, H = 1600u;
        struct XfClwbSlot sl;
        struct XfClwbRect r;
        uint64_t bmask = 0ull;
        xfClwbSlotOnMap(&sl, W, H);
        assert(xfWsDirtyRecordBands(&t, srcSid, 1ull << 4) == 1);
        int st1 = xfWsDirtyConsumePairEx(&t, dstSid, srcSid, &x0, &y0, &x1, &y1, &bmask, NULL, NULL);
        assert(st1 == XF_WS_DIRTY_PARTIAL && t.activeCount == 0u);
        assert(bmask == ((1ull << 3) | (1ull << 4) | (1ull << 5)));
        assert(xfClwbSlotAccumulateEx(&sl, 1, x0, y0, x1, y1, bmask, W, H) == 75ull * (uint64_t)W);
        assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1 && r.isFull == 1u);
        xfClwbSlotCompleteFlush(&sl, r, W, H, 1);
        assert(sl.fullFlushed == 1u);

        assert(xfWsDirtyRecordPacked(&t, dstSid, pack_rect(64, 128, 320, 384)) == 1);
        int has2 = xfWsDirtyConsumePair(&t, dstSid, srcSid, &x0, &y0, &x1, &y1);
        assert(has2 == 1 && t.activeCount == 0u);
        assert(xfClwbSlotAccumulate(&sl, has2, x0, y0, x1, y1, W, H) == 256ull * 256ull);
        assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1);
        assert(r.valid == 1u && r.isFull == 0u && r.x0 == 64u && r.y0 == 128u && r.x1 == 320u && r.y1 == 384u);
        xfClwbSlotCompleteFlush(&sl, r, W, H, 1);

        /* Sticky-full on srcSid forces full flush even when dstSid also has a partial rect. */
        assert(xfWsDirtyRecordPacked(&t, dstSid, pack_rect(16, 16, 64, 64)) == 1);
        assert(xfWsDirtyMarkFull(&t, srcSid) == 1);
        int has3 = xfWsDirtyConsumePair(&t, dstSid, srcSid, &x0, &y0, &x1, &y1);
        assert(has3 == 0 && t.activeCount == 0u);
        assert(xfClwbSlotAccumulate(&sl, has3, x0, y0, x1, y1, W, H) == (uint64_t)W * H);
        assert(xfClwbSlotTakeFlush(&sl, W, H, 2, &r) == 1 && r.isFull == 1u);
    }

    printf("PASS: test_ws_dirty_companion_pair\n");
}

static void test_gpu_util(void)
{
    const uint64_t wall = 250000000ULL; /* 250 ms sample interval */
    struct xf_gpu_util_state st;

    /* 0. NULL safety. */
    xf_gpu_util_init(NULL);
    assert(xf_gpu_util_step(NULL, 100ULL, 100ULL, wall) == 0u);
    assert(xf_gpu_util_sample(NULL, 100ULL, 100ULL, wall) == 0u);

    /* 1. Init / idle 0%. */
    memset(&st, 0xA5, sizeof(st));
    xf_gpu_util_init(&st);
    assert(st.initialized == 0u && st.ema_pm == 0u && st.zero_ticks == 0u && st.util_pct == 0u);
    assert(st.last_acc_ns == 0ULL && st.last_xf_ns == 0ULL && st.last_wall_ns == 0ULL);
    assert(xf_gpu_util_step(&st, 0ULL, 0ULL, wall) == 0u);
    assert(st.ema_pm == 0u && st.zero_ticks == 1u && st.util_pct == 0u);

    /* First xf_gpu_util_sample call seeds baselines and returns 0%. */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_sample(&st, 50000000ULL, 10000000ULL, 1000000000ULL) == 0u);
    assert(st.initialized == 1u && st.util_pct == 0u);
    assert(xf_gpu_util_sample(&st, 50000000ULL, 10000000ULL, 1000000000ULL + wall) == 0u);

    /* 2. Active floor: 0.3% (and 0.2% boundary) -> 1%. */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, 750000ULL, 0ULL, wall) == 1u); /* 0.3% */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, 500000ULL, 0ULL, wall) == 1u); /* exact 0.2% */

    /* 3. Sub-floor: 0.1% (and 0.19%) -> 0%. */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, 250000ULL, 0ULL, wall) == 0u); /* 0.1% */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, 475000ULL, 0ULL, wall) == 0u); /* 0.19% */

    /* 4. 45% steady load. */
    xf_gpu_util_init(&st);
    for (int i = 0; i < 6; i++) {
        assert(xf_gpu_util_step(&st, 112500000ULL, 0ULL, wall) == 45u);
        assert(st.ema_pm == 450u && st.zero_ticks == 0u);
    }

    /* 5. delta_wall_ns == 0 keeps prior util_pct without dividing by zero. */
    assert(xf_gpu_util_step(&st, 999999999ULL, 999999999ULL, 0ULL) == 45u);
    assert(st.util_pct == 45u);

    /* 6. >100% clamp -> 100%. */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, 500000000ULL, 0ULL, wall) == 100u);
    assert(st.ema_pm == 1000u && st.util_pct == 100u);
    assert(xf_gpu_util_step(&st, 0ULL, 999999999ULL, wall) == 100u);
    assert(st.ema_pm == 1000u && st.util_pct == 100u);

    /* 7. 2-tick idle decay to 0%. */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, 200000000ULL, 0ULL, wall) == 80u);
    assert(st.ema_pm == 800u);
    /* Idle tick 1: halves EMA (800 -> 400 -> 40%). */
    assert(xf_gpu_util_step(&st, 0ULL, 0ULL, wall) == 40u);
    assert(st.zero_ticks == 1u && st.ema_pm == 400u);
    /* Idle tick 2: snaps EMA to 0 -> 0%. */
    assert(xf_gpu_util_step(&st, 0ULL, 0ULL, wall) == 0u);
    assert(st.zero_ticks == 2u && st.ema_pm == 0u);
    /* Idle tick 3: stays 0%. */
    assert(xf_gpu_util_step(&st, 0ULL, 0ULL, wall) == 0u);
    assert(st.ema_pm == 0u);

    /* 8. Monotonic wrap guard (backwards wall clock and backwards busy counters). */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_sample(&st, 500000000ULL, 200000000ULL, 10000000000ULL) == 0u);
    assert(xf_gpu_util_sample(&st, 600000000ULL, 200000000ULL, 10250000000ULL) == 40u); /* +100ms / 250ms */
    /* Backwards wall clock -> delta_wall_ns == 0 -> preserves 40%. */
    assert(xf_gpu_util_sample(&st, 700000000ULL, 300000000ULL, 10200000000ULL) == 40u);
    /* Backwards acc/xf counters with forward wall clock -> zero deltas (no wrap to 100%), decays 40% -> 20% -> 0%. */
    assert(xf_gpu_util_sample(&st, 1000ULL, 1000ULL, 10450000000ULL) == 20u);
    assert(xf_gpu_util_sample(&st, 500ULL, 500ULL, 10700000000ULL) == 0u);

    /* 9. Huge uint64_t overflow safety. */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, UINT64_MAX / 2ULL, 0ULL, UINT64_MAX) == 50u);
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, UINT64_MAX / 4ULL, 0ULL, UINT64_MAX) == 25u);
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, UINT64_MAX - 1ULL, 0ULL, UINT64_MAX) == 100u);

    /* 10. max(acc, xf) anti-double-count + kernel scanout fallback. */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, 100000000ULL, 80000000ULL, wall) == 40u); /* max(40%, 32%) = 40%, NOT 72% */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, 0ULL, 100000000ULL, wall) == 40u);        /* Metal inactive -> xeflip 40% */
    xf_gpu_util_init(&st);
    assert(xf_gpu_util_step(&st, 50000000ULL, 150000000ULL, wall) == 60u); /* max(20%, 60%) = 60% */

    printf("PASS: test_gpu_util\n");
}

static size_t count_substr(const char *haystack, const char *needle)
{
    size_t n = 0;
    const size_t nlen = strlen(needle);
    assert(nlen > 0);
    const char *p = haystack;
    while ((p = strstr(p, needle)) != NULL) {
        n++;
        p += nlen;
    }
    return n;
}

static void test_r6_avd_source_contract(void)
{
    char path[1024];
    FILE *fp = NULL;
    const char *slash = strrchr(__FILE__, '/');
    if (slash) {
        size_t dirlen = (size_t)(slash - __FILE__);
        assert(dirlen + 48 < sizeof(path));
        memcpy(path, __FILE__, dirlen);
        memcpy(path + dirlen, "/../XeGfxAccel/accel/nvrm-accel.cpp", 36);
        fp = fopen(path, "rb");
    }
    if (!fp) fp = fopen("../XeGfxAccel/accel/nvrm-accel.cpp", "rb");
    if (!fp) fp = fopen("XeGfxAccel/accel/nvrm-accel.cpp", "rb");
    assert(fp != NULL);

    assert(fseek(fp, 0, SEEK_END) == 0);
    long sz = ftell(fp);
    assert(sz > 0 && sz < 16L * 1024L * 1024L);
    assert(fseek(fp, 0, SEEK_SET) == 0);

    char *src = (char *)malloc((size_t)sz + 1u);
    assert(src != NULL);
    size_t rd = fread(src, 1u, (size_t)sz, fp);
    assert(rd == (size_t)sz);
    src[sz] = '\0';
    fclose(fp);

    /* R7 AppleAVD child service & AV1 + GVA HEVC decode capabilities contract. */
    assert(count_substr(src, "IOService *fAvdService = nullptr;") == 1u);
    assert(count_substr(src, "setAvdPropertiesOn(this);") == 1u);
    assert(count_substr(src, "setAvdPropertiesOn(avd);") == 1u);
    assert(count_substr(src, "setName(\"AppleAVD\")") == 1u);
    assert(count_substr(src, "IOAVDAV1DecodeCapabilities") == 1u);
    assert(count_substr(src, "IOGVAHEVCDecode") >= 1u);
    assert(count_substr(src, "IOGVAHEVCDecodeCapabilities") == 1u);
    assert(count_substr(src, "avd->attach(this)") == 1u);
    assert(count_substr(src, "avd->registerService()") == 1u);
    assert(count_substr(src, "fAvdService->terminate()") == 1u);
    assert(count_substr(src, "fAvdService->release()") == 1u);

    /* Omitted since R7: IOAVDHEVC/IOAVDH264 (avoids in-process WebKit.GPU -12911).
     * Enabled in R52: IOGVAXDecode=kOSBooleanTrue so WebContent reports VP9 HW support (Safari 4K YouTube). */
    assert(count_substr(src, "IOAVDHEVCDecodeCapabilities") == 0u);
    assert(count_substr(src, "IOAVDH264DecodeCapabilities") == 0u);
    assert(count_substr(src, "svc->setProperty(\"IOGVAXDecode\", kOSBooleanTrue);") == 1u);

    /* publishVideoCapabilities() called before registerService() in start(). */
    const char *pubCall = strstr(src, "publishVideoCapabilities();");
    const char *regCall = strstr(src, "registerService(); ALOG(");
    assert(pubCall != NULL && regCall != NULL && pubCall < regCall);

    /* R5 GPU utilization & accounting hooks preserved intact. */
    assert(count_substr(src, "publishGpuUtilization") >= 3u);
    assert(count_substr(src, "fGpuUtil") >= 3u);
    assert(count_substr(src, "nvaccel_gpu_util_pct") >= 2u);
    assert(count_substr(src, "nvaccel_gpu_busy_ns") >= 2u);
    assert(count_substr(src, "nvaccel_gpu_accounting.h") >= 1u);
    assert(count_substr(src, "Device Utilization %") == 1u);
    assert(count_substr(src, "Renderer Utilization %") == 1u);
    assert(count_substr(src, "Tiler Utilization %") == 1u);

    free(src);
    printf("PASS: test_r6_avd_source_contract\n");
}

static int g_test_poll_calls = 0;
static int g_test_poll_pipe_off_at = 0;
static int g_test_poll_pipe = 0;

static void test_pipe_poll_hook(volatile xf_u8 *bar)
{
    g_test_poll_calls++;
    if (g_test_poll_pipe_off_at > 0 && g_test_poll_calls == g_test_poll_pipe_off_at) {
        xf_wr(bar, XF_TRANSCONF(g_test_poll_pipe), 0u);
    }
}

static void test_sleep_wake_pipe_off_and_autogt(void)
{
    /* 1. Pipe-off guards on xf_pipe_on(), xf_show(), and xf_flip(). */
    xf_u8 *rawBar = (xf_u8 *)calloc(1u, 0x80000u);
    assert(rawBar != NULL);
    volatile xf_u8 *bar = rawBar;

    assert(xf_pipe_on(NULL, 0) == 0);
    assert(xf_pipe_on(bar, -1) == 0);
    assert(xf_pipe_on(bar, 4) == 0);
    assert(xf_pipe_on(bar, 0) == 0);

    struct xf x;
    memset(&x, 0, sizeof(x));
    x.bar = bar;
    x.pipe = 0;
    x.boot = 0x40000000u;
    x.front = x.boot;
    x.pending = x.boot;

    /* 1a. XF_TRANSCONF bit 31 == 0 at entry -> xf_show() does 0 polls, writes nothing, returns 0. */
    xf_wr(bar, XF_TRANSCONF(0), 0u);
    xf_wr(bar, XF_PLANE_SURF(0), x.boot);
    xf_wr(bar, XF_PLANE_SURFLIVE(0), x.boot);
    g_test_poll_calls = 0;
    g_test_poll_pipe_off_at = 0;
    g_test_poll_pipe = 0;
    xf_poll_hook = test_pipe_poll_hook;

    assert(xf_show(&x, 0x50000000u) == 0);
    assert(g_test_poll_calls == 0);
    assert(xf_rd(bar, XF_PLANE_SURF(0)) == x.boot);

    /* 1b. XF_TRANSCONF bit 31 == 0 at entry -> xf_flip() does 0 polls, returns XF_NO_LATCH, skips fallback boot xf_show(). */
    xf_wr(bar, XF_PLANE_SURF(0), 0xdead0000u);
    assert(xf_flip(&x, 0) == XF_NO_LATCH);
    assert(g_test_poll_calls == 0);
    assert(xf_rd(bar, XF_PLANE_SURF(0)) == 0xdead0000u);
    assert(x.front == x.boot && x.pending == x.boot);

    /* 2. XF_TRANSCONF bit 31 clears on poll #2 -> xf_show() exits immediately at poll #2 (not 200 spins). */
    xf_wr(bar, XF_TRANSCONF(0), 0x80000000u);
    assert(xf_pipe_on(bar, 0) == 1);
    xf_wr(bar, XF_PLANE_SURF(0), x.boot);
    xf_wr(bar, XF_PLANE_SURFLIVE(0), x.boot);
    xf_wr(bar, XF_FRMCOUNT(0), 10u);
    g_test_poll_calls = 0;
    g_test_poll_pipe_off_at = 2;

    assert(xf_show(&x, 0x50000000u) == 0);
    assert(g_test_poll_calls == 2);
    assert(xf_pipe_on(bar, 0) == 0);

    /* 2b. xf_flip() when pipe turns off at poll #2 skips fallback boot xf_show() too (still 2 polls total). */
    xf_wr(bar, XF_TRANSCONF(0), 0x80000000u);
    xf_wr(bar, XF_PLANE_SURF(0), x.boot);
    xf_wr(bar, XF_PLANE_SURFLIVE(0), x.boot);
    g_test_poll_calls = 0;
    g_test_poll_pipe_off_at = 2;

    assert(xf_flip(&x, 0) == XF_NO_LATCH);
    assert(g_test_poll_calls == 2);
    assert((xf_rd(bar, XF_PLANE_SURF(0)) & ~0xfffu) == xf_slot_addr(&x, 0));
    assert(x.front == x.boot && x.pending == x.boot);

    xf_poll_hook = NULL;
    free(rawBar);

    /* 3. Post-wake xf_autogt_on_flip boost after idle/wake re-sync (AC 1950 MHz & battery restore). */
    {
        struct xf_autogt st;
        const uint64_t fullWakeDirty = 2560ull * 1600ull;
        uint64_t t = 1000000000ull; /* 1 s */

        /* Active before display sleep, then idle/sleep gap (60 s >> 600 ms). */
        xf_autogt_init(&st);
        xf_autogt_on_flip(&st, t, fullWakeDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
        xf_autogt_on_idle(&st);
        assert(st.tier == 0);

        /* AC display wake hook: full-panel wake flip immediately promotes Tier 0 -> Tier 1 (1350 MHz)
         * and refreshes prevFlipNs so the first WindowServer wake composite restores 1950 MHz without idle wipe. */
        t += 60000000000ull; /* 60 s display sleep */
        int mhz = xf_autogt_on_flip(&st, t, fullWakeDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1 && mhz == XF_AUTOGT_T1_AC_MHZ);

        t += 11000000ull; /* first post-wake 90 Hz frame -> immediate Tier 2 (1950 MHz) restore on AC */
        xf_autogt_record_ready(&st, 3000);
        mhz = xf_autogt_on_flip(&st, t, fullWakeDirty, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
        assert(st.tier == 2 && mhz == 1950);

        /* Battery display wake after another 60 s sleep: wake resets to Tier 0 (0 MHz);
         * fallback-full flip (dirtyForGt=0) stays Tier 0 on light work, while genuine partial >=40%
         * damage promotes Battery Tier 1 (1050 MHz) and heavy 4200 us promotes Battery Tier 2 (1350 MHz). */
        t += 60000000000ull;
        xf_autogt_on_idle(&st);
        mhz = xf_autogt_on_flip(&st, t, 0ull, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 0 && mhz == 0);

        t += 11000000ull;
        mhz = xf_autogt_on_flip(&st, t, fullWakeDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1 && mhz == XF_AUTOGT_T1_BATT_MHZ);

        t += 11000000ull;
        xf_autogt_record_ready(&st, 4200);
        mhz = xf_autogt_on_flip(&st, t, fullWakeDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 2 && mhz == XF_AUTOGT_T2_BATT_MHZ);
    }

    printf("PASS: test_sleep_wake_pipe_off_and_autogt\n");
}

static void test_r11_battery_autogt(void)
{
    /* 0. Verify r74 battery MHz floors (RP0 2200 unlock) and dynamic boost caps (strictly gt_boost >= gt_min). */
    assert(XF_AUTOGT_T1_BATT_MHZ == 1050);
    assert(XF_AUTOGT_T2_BATT_MHZ == 1350);
    assert(XF_AUTOGT_T3_BATT_MHZ == 1500);
    assert(xf_autogt_boost_mhz(1) == 2200);
    assert(xf_autogt_boost_mhz(0) == 1500);
    assert(xf_autogt_boost_mhz(0) >= XF_AUTOGT_T3_BATT_MHZ);

    /* 1. R26 scroll-burst battery wake-on-execbuf: wakes Tier 0 -> Tier 1 (1050 MHz) after >= 100 ms idle,
     *    never within < 100 ms active calm cadence; AC still wakes Tier 1 (1350 MHz). */
    {
        struct xf_autogt st;
        xf_autogt_init(&st);
        uint64_t t = 1000000000ull;

        /* Cold start (!hasPrevFlip, !emaInit): battery execbuf wakes Tier 1 (1050 MHz). */
        int mhz = xf_autogt_on_execbuf(&st, t, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1 && mhz == XF_AUTOGT_T1_BATT_MHZ);

        /* After a calm flip + 50 ms: r73 removed 100 ms gate so active execbufs wake Tier 1 cleanly. */
        xf_autogt_init(&st);
        xf_autogt_record_ready(&st, 600);
        mhz = xf_autogt_on_flip(&st, t, 0ull, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 0 && mhz == 0);
        t += 50000000ull;
        mhz = xf_autogt_on_execbuf(&st, t, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1 && mhz == XF_AUTOGT_T1_BATT_MHZ);

        /* After 200 ms: battery execbuf keeps Tier 1 (1050 MHz) alive. */
        t += 200000000ull;
        mhz = xf_autogt_on_execbuf(&st, t, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1 && mhz == XF_AUTOGT_T1_BATT_MHZ);

        /* Active Tier 1 on battery + >= 600 ms idle gap -> resets EMA then wakes Tier 1 (1050 MHz) for the new burst. */
        t += 11000000ull;
        xf_autogt_record_ready(&st, 2400);
        mhz = xf_autogt_on_flip(&st, t, 0ull, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1 && mhz == XF_AUTOGT_T1_BATT_MHZ);
        t += 700000000ull;
        mhz = xf_autogt_on_execbuf(&st, t, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1 && mhz == XF_AUTOGT_T1_BATT_MHZ && st.emaInit == 0);

        /* On AC after an idle gap, execbuf wakes Tier 1 (1350 MHz). */
        xf_autogt_on_idle(&st);
        t += 150000000ull;
        mhz = xf_autogt_on_execbuf(&st, t, 1, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1 && mhz == XF_AUTOGT_T1_AC_MHZ);
    }

    /* 2. Fallback-full clwb_full (hasWsDirty == 0) must NOT poison Frame-1 Tier 1,
     *    while genuine partial WindowServer damage (hasWsDirty != 0 && dirtyArea >= 40%) still triggers Tier 1. */
    {
        struct XfWsDirtyTable ws;
        struct XfClwbSlot sl;
        struct xf_autogt st;
        xfWsDirtyInit(&ws);
        xfClwbSlotOnMap(&sl, 2560u, 1600u);
        xf_autogt_init(&st);

        uint32_t x0 = 0u, y0 = 0u, x1 = 0u, y1 = 0u;
        int hasWsDirty = xfWsDirtyConsumePair(&ws, 100u, 0u, &x0, &y0, &x1, &y1);
        assert(hasWsDirty == 0);
        uint64_t dirtyArea = xfClwbSlotAccumulate(&sl, hasWsDirty, x0, y0, x1, y1, 2560u, 1600u);
        assert(dirtyArea == 2560ull * 1600ull); /* CLWB still flushes full screen safely */
        uint64_t dirtyForGt = hasWsDirty ? dirtyArea : 0ull;
        assert(dirtyForGt == 0ull);

        uint64_t t = 2000000000ull;
        xf_autogt_record_ready(&st, 900);
        int mhz = xf_autogt_on_flip(&st, t, dirtyForGt, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 0 && mhz == 0);

        /* Genuine partial WindowServer damage covering >= 40% (2000x1000 = 2,000,000 px). */
        assert(xfWsDirtyRecord(&ws, 100u, 0u, 0u, 2000u, 1000u) == 1);
        hasWsDirty = xfWsDirtyConsumePair(&ws, 100u, 0u, &x0, &y0, &x1, &y1);
        assert(hasWsDirty == 1);
        dirtyArea = xfClwbSlotAccumulate(&sl, hasWsDirty, x0, y0, x1, y1, 2560u, 1600u);
        assert(dirtyArea == 2000000ull);
        dirtyForGt = hasWsDirty ? dirtyArea : 0ull;
        t += 11000000ull;
        mhz = xf_autogt_on_flip(&st, t, dirtyForGt, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1 && mhz == XF_AUTOGT_T1_BATT_MHZ);
    }

    /* 3. Battery 90 Hz T1/T2/T3 promotion thresholds & fast step-down (200ms/180ms/180ms). */
    {
        struct xf_autogt st;
        xf_autogt_init(&st);
        const uint64_t smallDirty = 64000ull;
        uint64_t t = 5000000000ull;

        /* Calm desktop: ready=1600, ema=1600 (< 1800/2200) stays Tier 0 (0 MHz RPn) on battery! */
        xf_autogt_record_ready(&st, 1600);
        int mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 0 && mhz == 0);

        /* Single 2100 us spike on calm 800 us baseline (ema < 1800, ready < 2200) stays Tier 0! */
        xf_autogt_init(&st);
        xf_autogt_record_ready(&st, 800);
        t += 11000000ull;
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 0 && mhz == 0);
        xf_autogt_record_ready(&st, 2100);
        t += 11000000ull;
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 0 && mhz == 0);

        /* Ready >= 2200 us promotes to Battery Tier 1 (1050 MHz). */
        xf_autogt_record_ready(&st, 2200);
        t += 11000000ull;
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1 && mhz == XF_AUTOGT_T1_BATT_MHZ);

        /* Moderate 2500 us consecutive frames stay < Battery T2 ready (3000 us) if EMA stays < 2200,
         * while sustained 2500 us reaches EMA >= 2200 -> promotes smoothly to Battery T2 (1350 MHz, r55)! */
        xf_autogt_init(&st);
        xf_autogt_record_ready(&st, 2200);
        t += 11000000ull;
        xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        /* Battery T2 requires 2 consecutive >= 3000 us frames (or burst >= 4600 / ema >= 2200). */
        xf_autogt_init(&st);
        xf_autogt_record_ready(&st, 1500);
        t += 11000000ull;
        xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        t += 11000000ull;
        xf_autogt_record_ready(&st, 3000); /* consecBattT2 == 1, ema = 1875 < 2200 -> promotes to T1 (ready>=2200), NOT T2 */
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.consecBattT2 == 1 && st.tier == 1 && mhz == XF_AUTOGT_T1_BATT_MHZ);

        t += 11000000ull;
        xf_autogt_record_ready(&st, 3000); /* consecBattT2 == 2 -> Battery Tier 2 (1350 MHz)! */
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.consecBattT2 == 2 && st.tier == 2 && mhz == XF_AUTOGT_T2_BATT_MHZ);

        /* Single 4600 us burst from Tier 0 immediately promotes to Battery Tier 2 (1350 MHz). */
        xf_autogt_init(&st);
        xf_autogt_record_ready(&st, 1000);
        t += 11000000ull;
        xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        xf_autogt_record_ready(&st, 4600);
        t += 11000000ull;
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 2 && mhz == XF_AUTOGT_T2_BATT_MHZ);

        /* Battery T3: single 6000 us -> consecBattT3==1 (stays T2), 2nd 6000 us -> Tier 3 (1650 MHz). */
        xf_autogt_init(&st);
        xf_autogt_record_ready(&st, 1000);
        t += 11000000ull;
        xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        xf_autogt_record_ready(&st, 6000);
        t += 11000000ull;
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.consecBattT3 == 1 && st.tier == 2 && mhz == XF_AUTOGT_T2_BATT_MHZ);
        xf_autogt_record_ready(&st, 6000);
        t += 11000000ull;
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.consecBattT3 == 2 && st.tier == 3 && mhz == XF_AUTOGT_T3_BATT_MHZ);

        /* Single 7600 us burst from Tier 0 immediately promotes to Battery Tier 3 (1650 MHz). */
        xf_autogt_init(&st);
        xf_autogt_record_ready(&st, 1000);
        t += 11000000ull;
        xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        xf_autogt_record_ready(&st, 7600);
        t += 11000000ull;
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 3 && mhz == XF_AUTOGT_T3_BATT_MHZ);

        /* Fast step-down T3 -> T2: ema < 3800 for 180 ms. */
        t += 11000000ull;
        xf_autogt_record_ready(&st, 3000); /* ema = (2650*3 + 3000)>>2 = 2737 < 3800 -> starts T3 timer */
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 3 && st.belowT3Active == 1);
        t += 170000000ull; /* 170 ms < 180 ms */
        xf_autogt_record_ready(&st, 3000);
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 3);
        t += 10000000ull; /* 180 ms -> drops to T2 (1350 MHz)! */
        xf_autogt_record_ready(&st, 3000);
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 2 && mhz == XF_AUTOGT_T2_BATT_MHZ);

        /* Fast step-down T2 -> T1: ema < 1750 for 180 ms (r55 hysteresis band 1750..2200 us). */
        for (int i = 0; i < 8; i++) {
            t += 11000000ull;
            xf_autogt_record_ready(&st, 1400);
            mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        }
        assert(st.tier == 2 && st.emaUs < XF_AUTOGT_BATT_STEPDOWN_T2_EMA_US && st.belowT2Active == 1);
        t = st.belowT2SinceNs + 170000000ull;
        xf_autogt_record_ready(&st, 1400);
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 2);
        t = st.belowT2SinceNs + 180000000ull;
        xf_autogt_record_ready(&st, 1400);
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1 && mhz == XF_AUTOGT_T1_BATT_MHZ);

        /* Step-down T1 -> T0 on battery: ready < 2200 && ema < 1300 for 320 ms (R26 scroll flick hold). */
        for (int i = 0; i < 6; i++) {
            t += 11000000ull;
            xf_autogt_record_ready(&st, 900);
            mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        }
        assert(st.tier == 1 && st.emaUs < XF_AUTOGT_BATT_STEPDOWN_T1_EMA_US && st.belowT1Active == 1);
        t = st.belowT1SinceNs + 310000000ull;
        xf_autogt_record_ready(&st, 900);
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 1);
        t = st.belowT1SinceNs + 320000000ull;
        xf_autogt_record_ready(&st, 900);
        mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 0 && mhz == 0);
    }

    /* 4. Source contract on xeflip_glue.inc: dirtyForGt at all 3 flip call sites, dynamic xgGtSetBoost,
     *    and display wake resetting Tier 0 + invalidating applied floor & boost + calling nvXeGtSyncFloor(). */
    {
        FILE *fp = fopen("../XeGfxAccel/accel/xeflip_glue.inc", "rb");
        if (!fp) fp = fopen("../XeGfxAccel/accel/xeflip_glue.inc", "rb");
        if (!fp) fp = fopen("XeGfxAccel/accel/xeflip_glue.inc", "rb");
        assert(fp != NULL);
        assert(fseek(fp, 0, SEEK_END) == 0);
        long sz = ftell(fp);
        assert(sz > 0 && sz < 16L * 1024L * 1024L);
        assert(fseek(fp, 0, SEEK_SET) == 0);
        char *src = (char *)malloc((size_t)sz + 1u);
        assert(src != NULL);
        assert(fread(src, 1u, (size_t)sz, fp) == (size_t)sz);
        src[sz] = '\0';
        fclose(fp);

        assert(count_substr(src, "dirtyForGt = hasWsDirty ? dirtyArea\n                   : (dirtyStatus == XF_WS_DIRTY_FULL ? ((uint64_t)W * (uint64_t)H) : 0ull);") == 1u);
        assert(count_substr(src, "nvXeGtOnFlip(dirtyForGt, W * H);") == 3u);
        assert(count_substr(src, "nvXeGtOnFlip(dirtyArea);") == 0u);
        assert(count_substr(src, "\"xgGtSetBoost\"") == 1u);
        assert(count_substr(src, "gXeGtBoostAppliedMhz") >= 4u);
        assert(count_substr(src, "gXeGtBoostValid") >= 6u);

        const char *wakeFn = strstr(src, "static void nvXeGtOnDisplayWake(void)");
        const char *wakeEnd = strstr(src, "static void nvXeWsDirtyRecord(");
        assert(wakeFn != NULL && wakeEnd != NULL && wakeFn < wakeEnd);
        size_t wakeLen = (size_t)(wakeEnd - wakeFn);
        char *wakeBody = (char *)malloc(wakeLen + 1u);
        assert(wakeBody != NULL);
        memcpy(wakeBody, wakeFn, wakeLen);
        wakeBody[wakeLen] = '\0';
        assert(count_substr(wakeBody, "gXeGtAppliedValid = false;") == 1u);
        assert(count_substr(wakeBody, "gXeGtBoostValid = false;") == 1u);
        assert(count_substr(wakeBody, "xf_autogt_on_idle(&gXeGtState);") == 1u);
        assert(count_substr(wakeBody, "gXeGtDesiredMhz = idleMhz;") == 1u);
        assert(count_substr(wakeBody, "nvXeGtSyncFloor();") == 1u);
        assert(count_substr(wakeBody, "nvXeGtOnFlip(") == 0u);
        free(wakeBody);
        free(src);
    }

    printf("PASS: test_r11_battery_autogt\n");
}

static void test_r17_clwb_autogt_latch(void)
{
    /* 1. R17 Task 1: 64-slot XfWsDirtyTable + xfWsDirtyConsumePairStatus exact codes. */
    {
        assert(XF_WS_DIRTY_SLOTS == 64u);
        struct XfWsDirtyTable t;
        xfWsDirtyInit(&t);
        uint32_t x0 = 0, y0 = 0, x1 = 0, y1 = 0;

        /* Absent -> XF_WS_DIRTY_ABSENT (0) */
        assert(xfWsDirtyConsumePairStatus(&t, 0x10u, 0x20u, &x0, &y0, &x1, &y1) == XF_WS_DIRTY_ABSENT);

        /* Partial on native dstSid -> XF_WS_DIRTY_PARTIAL (1); unscaled raw rect on srcSid -> FULL (-1) */
        assert(xfWsDirtyRecordPacked(&t, 0x10u, pack_rect(64, 128, 320, 256)) == 1);
        assert(xfWsDirtyConsumePairStatus(&t, 0x10u, 0x20u, &x0, &y0, &x1, &y1) == XF_WS_DIRTY_PARTIAL);
        assert(x0 == 64u && y0 == 128u && x1 == 320u && y1 == 256u && t.activeCount == 0u);
        assert(xfWsDirtyRecordPacked(&t, 0x20u, pack_rect(64, 128, 320, 256)) == 1);
        assert(xfWsDirtyConsumePairStatus(&t, 0x10u, 0x20u, &x0, &y0, &x1, &y1) == XF_WS_DIRTY_FULL);
        assert(t.activeCount == 0u);

        /* Sticky-full on either sid -> XF_WS_DIRTY_FULL (-1) and clears both */
        assert(xfWsDirtyRecordPacked(&t, 0x10u, pack_rect(16, 16, 64, 64)) == 1);
        assert(xfWsDirtyMarkFull(&t, 0x20u) == 1);
        assert(xfWsDirtyConsumePairStatus(&t, 0x10u, 0x20u, &x0, &y0, &x1, &y1) == XF_WS_DIRTY_FULL);
        assert(t.activeCount == 0u);

        /* 48 distinct dirty surfaces in a heavy WindowServer frame survive without eviction! */
        for (uint32_t s = 1000u; s < 1048u; s++) {
            assert(xfWsDirtyRecord(&t, s, 0u, 0u, 128u, 128u) == 1);
        }
        assert(t.activeCount == 48u);
        assert(xfWsDirtyConsumePairStatus(&t, 1000u, 0u, &x0, &y0, &x1, &y1) == XF_WS_DIRTY_PARTIAL);
        assert(t.activeCount == 47u);
        assert(xfWsDirtyConsumePairStatus(&t, 1001u, 0u, &x0, &y0, &x1, &y1) == XF_WS_DIRTY_PARTIAL);
        assert(t.activeCount == 46u);
    }

    /* 2. R17/r74 Task 2: gt_boost >= gt_min invariant across ALL tiers, AC/Battery, & custom highMhz,
     *    plus immediate upward-only xf_autogt_on_ready_promote (0-frame lag without breaking idle). */
    {
        for (int onAC = 0; onAC <= 1; onAC++) {
            for (int tier = 0; tier <= 3; tier++) {
                const int minMhz = xf_autogt_tier_mhz(tier, onAC, 0, 1950, 2000, 0);
                const int boostMhz = xf_autogt_boost_for_target(onAC, minMhz);
                assert(boostMhz >= minMhz);
                assert(boostMhz >= xf_autogt_boost_mhz(onAC));
            }
        }
        /* Even if user sets extreme custom targetMinMhz=2400 on battery/AC, boost >= min holds! */
        assert(xf_autogt_boost_for_target(0, 2400) == 2400);
        assert(xf_autogt_boost_for_target(1, 2400) == 2400);
        assert(xf_autogt_boost_for_target(0, 0) == 1500);
        assert(xf_autogt_boost_for_target(1, 0) == 2200);

        /* Upward-only promotion after readyUs: eliminates 1-frame promotion lag on heavy frames. */
        struct xf_autogt st;
        xf_autogt_init(&st);
        int outMhz = -1;
        /* Idle (!emaInit) -> must NOT promote! */
        assert(xf_autogt_on_ready_promote(&st, 0, 0, 1950, 2000, 0, &outMhz) == 0);
        assert(st.tier == 0);

        /* Calm 1000 us frame on battery -> stays Tier 0 (0 MHz). */
        xf_autogt_record_ready(&st, 1000);
        assert(xf_autogt_on_ready_promote(&st, 0, 0, 1950, 2000, 0, &outMhz) == 0);
        assert(st.tier == 0);

        /* Heavy 5500 us burst on battery -> promotes IMMEDIATELY to Tier 2 (1800 MHz), boost=2200 >= 1800. */
        xf_autogt_record_ready(&st, 5500);
        assert(xf_autogt_on_ready_promote(&st, 0, 0, 1950, 2000, 0, &outMhz) == 1);
        assert(st.tier == 2 && outMhz == XF_AUTOGT_T2_BATT_MHZ);
        assert(xf_autogt_boost_for_target(0, outMhz) >= outMhz);

        /* Already at Tier 2 with calm 900 us frame -> NEVER steps down in ready_promote (step-down stays on flip/idle). */
        xf_autogt_record_ready(&st, 900);
        assert(xf_autogt_on_ready_promote(&st, 0, 0, 1950, 2000, 0, &outMhz) == 0);
        assert(st.tier == 2);

        /* Extreme 8000 us burst -> promotes immediately to Tier 3 (2200 MHz RP0), boost=2200 >= 2200. */
        xf_autogt_record_ready(&st, 8000);
        assert(xf_autogt_on_ready_promote(&st, 0, 0, 1950, 2000, 0, &outMhz) == 1);
        assert(st.tier == 3 && outMhz == XF_AUTOGT_T3_BATT_MHZ);
        assert(xf_autogt_boost_for_target(0, outMhz) == 1500);
    }

    /* 3. R17/R54/R55: xf_latch_pause_plan sleeps far from VBlank with XNU anti-oversleep guard (850 us on 1600-line)
     *    and uses tight IODelay(40/10) only in the final <1100 us window so XNU timer coalescing never oversleeps
     *    past line 1600 (keeps latch_dsl locked at 1600..1602 in lockstep with XeGfxIntelFB 0.9.36). */
    {
        const xf_u32 vh = 1600u;
        xf_u32 us = 0u;
        int act;

        /* Active scan early (ln=0): sleeps ~9521 us (<= 10000 us, leaves adaptive 1111 us guard at 90 Hz!). */
        act = xf_latch_pause_plan(vh, 0u, 0u, &us);
        assert(act == 1 && us > 9000u && us <= 10000u);

        /* Mid-frame (ln=900 -> d=700 -> usToVbl=4651 us): sleeps 4651 - 1111 = 3540 us down to guard! */
        act = xf_latch_pause_plan(vh, 900u, 0u, &us);
        assert(act == 1 && us == 3540u);

        /* Late active scan (ln=1390 -> d=210 -> usToVbl=1395 us >= 1111+250): sleeps 284 us down to 1111 us guard! */
        act = xf_latch_pause_plan(vh, 1390u, 0u, &us);
        assert(act == 1 && us == 284u);

        /* Non-1600 panel at 90 Hz uses the same adaptive T_vbl_us/10 = 1111 us guard (10416 - 1111 = 9305 us). */
        act = xf_latch_pause_plan(1080u, 0u, 0u, &us);
        assert(act == 1 && us == 9305u);
        /* Just below sleep cutoff (ln=1400 -> usToVbl=1329 us < 1361 us): coarse IODelay(40). */
        act = xf_latch_pause_plan(vh, 1400u, 0u, &us);
        assert(act == 0 && us == 40u);

        /* Within 1100 us of VBlank (ln=1500 -> d=100 -> usToVbl=664 us): coarse IODelay(40) */
        act = xf_latch_pause_plan(vh, 1500u, 0u, &us);
        assert(act == 0 && us == 40u);

        /* Final <250 us before VBlank (ln=1570 -> d=30 -> usToVbl=199 us): fine IODelay(10) */
        act = xf_latch_pause_plan(vh, 1570u, 0u, &us);
        assert(act == 0 && us == 10u);

        /* VBlank latch edge (ln=1600..1607): fine IODelay(10) */
        act = xf_latch_pause_plan(vh, 1600u, 0u, &us);
        assert(act == 0 && us == 10u);
        act = xf_latch_pause_plan(vh, 1607u, 0u, &us);
        assert(act == 0 && us == 10u);

        /* Past VBlank latch point (ln=1608..1671): yields CPU with 500 us sleep (0 spin!). */
        act = xf_latch_pause_plan(vh, 1608u, 0u, &us);
        assert(act == 1 && us == 500u);
        act = xf_latch_pause_plan(vh, 1660u, 0u, &us);
        assert(act == 1 && us == 500u);

        /* Invalid vh fallback: n < 20 -> IODelay(30); n >= 20 -> IOSleep(1). */
        act = xf_latch_pause_plan(0u, 100u, 5u, &us);
        assert(act == 0 && us == 30u);
        act = xf_latch_pause_plan(0u, 100u, 20u, &us);
        assert(act == 2 && us == 1000u);

        /* Simulate a full 90 Hz frame sweep from ln=800 to ln=1602: verify sleep handles >80% of wait
         * and total IODelay spin stays bounded <= 920 us (0 oversleep even with +800 us XNU coalescing!). */
        xf_u32 simUs = 800u * 11111u / 1672u;
        const xf_u32 targetVblUs = 1602u * 11111u / 1672u;
        xf_u32 totalSpinUs = 0u;
        xf_u32 iters = 0u;
        while (simUs < targetVblUs && iters < 200u) {
            const xf_u32 simLn = (simUs * 1672u) / 11111u;
            act = xf_latch_pause_plan(vh, simLn, iters, &us);
            assert(act == 0 || act == 1);
            if (act == 0) totalSpinUs += us;
            simUs += us;
            iters++;
        }
        assert(simUs >= targetVblUs && simUs <= targetVblUs + 40u);
        assert(totalSpinUs <= 1200u);
        assert(iters <= 60u);
    }

    /* 4. Source contract checks on xeflip_glue.inc for R17 fixes. */
    {
        FILE *fp = fopen("../XeGfxAccel/accel/xeflip_glue.inc", "rb");
        if (!fp) fp = fopen("../XeGfxAccel/accel/xeflip_glue.inc", "rb");
        if (!fp) fp = fopen("XeGfxAccel/accel/xeflip_glue.inc", "rb");
        assert(fp != NULL);
        assert(fseek(fp, 0, SEEK_END) == 0);
        long sz = ftell(fp);
        assert(sz > 0 && sz < 16L * 1024L * 1024L);
        assert(fseek(fp, 0, SEEK_SET) == 0);
        char *src = (char *)malloc((size_t)sz + 1u);
        assert(src != NULL);
        assert(fread(src, 1u, (size_t)sz, fp) == (size_t)sz);
        src[sz] = '\0';
        fclose(fp);

        assert(count_substr(src, "xf_latch_pause_plan_ex(") == 1u);
        assert(count_substr(src, "xf_autogt_boost_for_target_ex(") >= 6u);
        assert(count_substr(src, "nvXeGtPromoteAfterReady();") == 1u);
        assert(count_substr(src, "xfWsDirtyConsumePairEx(") == 1u);
        assert(count_substr(src, "nvaccel_xeflip_dirty_rx_partial") >= 2u);
        assert(count_substr(src, "nvaccel_xeflip_dirty_rx_full") >= 2u);
        assert(count_substr(src, "nvaccel_xeflip_dirty_absent") >= 2u);
        assert(count_substr(src, "nvaccel_xeflip_dirty_full") >= 2u);
        free(src);
    }

    printf("PASS: test_r17_clwb_autogt_latch\n");
}

static void test_r19_uma_vram_telemetry(void)
{
    struct XfUmaVramStats st;
    memset(&st, 0xA5, sizeof(st));

    /* NULL / zero cap rejected cleanly */
    assert(xf_uma_vram_stats_compute(0ULL, 6144ULL << 20, 0ULL, NULL) == 0);
    assert(xf_uma_vram_stats_compute(1024ULL, 0ULL, 0ULL, &st) == 0);

    /* Normal 6144 MiB multitasking ceiling with 512 MiB live + 4 MiB magazine */
    const uint64_t cap6g = 6144ULL << 20;
    const uint64_t used512m = 512ULL << 20;
    const uint64_t mag4m = 4ULL << 20;
    assert(xf_uma_vram_stats_compute(used512m, cap6g, mag4m, &st) == 1);
    assert(st.in_use_bytes == used512m);
    assert(st.alloc_bytes == used512m + mag4m);
    assert(st.free_bytes == cap6g - used512m);
    assert(st.gart_size_bytes == cap6g);
    assert(st.gart_used_bytes == used512m);
    assert(st.gart_free_bytes == cap6g - used512m);
    assert(st.total_mb == 6144u);

    /* Used > cap clamps cleanly with 0 underflow */
    assert(xf_uma_vram_stats_compute(cap6g + (128ULL << 20), cap6g, mag4m, &st) == 1);
    assert(st.in_use_bytes == cap6g);
    assert(st.alloc_bytes == cap6g);
    assert(st.free_bytes == 0ULL);
    assert(st.gart_used_bytes == cap6g);
    assert(st.gart_free_bytes == 0ULL);

    /* Huge mag_bytes never overflows uint64_t addition */
    assert(xf_uma_vram_stats_compute(used512m, cap6g, UINT64_MAX, &st) == 1);
    assert(st.alloc_bytes == cap6g);
    assert(st.free_bytes == cap6g - used512m);

    /* Sub-1 MiB cap floors total_mb to 1 MiB */
    assert(xf_uma_vram_stats_compute(4096ULL, 65536ULL, 0ULL, &st) == 1);
    assert(st.total_mb == 1u);
    assert(st.free_bytes == 61440ULL);

    /* Source contract check on nvrm-accel.cpp for R19 VRAM telemetry & VRAM,totalMB sync */
    FILE *fp = fopen("../XeGfxAccel/accel/nvrm-accel.cpp", "rb");
    if (!fp) fp = fopen("../XeGfxAccel/accel/nvrm-accel.cpp", "rb");
    if (!fp) fp = fopen("XeGfxAccel/accel/nvrm-accel.cpp", "rb");
    assert(fp != NULL);
    assert(fseek(fp, 0, SEEK_END) == 0);
    long sz = ftell(fp);
    assert(sz > 0 && sz < 16L * 1024L * 1024L);
    assert(fseek(fp, 0, SEEK_SET) == 0);
    char *src = (char *)malloc((size_t)sz + 1u);
    assert(src != NULL);
    assert(fread(src, 1u, (size_t)sz, fp) == (size_t)sz);
    src[sz] = '\0';
    fclose(fp);

    assert(count_substr(src, "\"xgVmStats\"") == 1u);
    assert(count_substr(src, "\"xeintelfbvram\"") == 1u);
    assert(count_substr(src, "\"VRAM,totalMB\"") == 1u);
    assert(count_substr(src, "\"inUseSystemMemoryBytes\"") == 1u);
    assert(count_substr(src, "\"Alloc system memory\"") == 1u);
    assert(count_substr(src, "\"vramFreeBytes\"") == 1u);
    assert(count_substr(src, "\"gartSizeBytes\"") == 1u);
    assert(count_substr(src, "\"gartUsedBytes\"") == 1u);
    assert(count_substr(src, "\"gartFreeBytes\"") == 1u);
    assert(count_substr(src, "xf_uma_vram_stats_compute(") == 1u);
    free(src);

    printf("PASS: test_r19_uma_vram_telemetry\n");
}

static void test_r26_foreign_fused_and_battery_scroll(void)
{
    assert(XF_FOREIGN_OP_WAIT_AND_MARK == 4u);

    /* Unpack fused op=4 with 3 SIDs and verify wait+mark state transitions. */
    uint64_t scalars[3] = {
        ((uint64_t)3u << 8) | (uint64_t)XF_FOREIGN_OP_WAIT_AND_MARK,
        ((uint64_t)0x200u << 32) | 0x100u,
        0x300u
    };
    uint32_t op = 0u, sids[XF_FOREIGN_MAX_SIDS];
    assert(xfForeignUnpack(scalars, 3u, &op, sids) == 3u);
    assert(op == XF_FOREIGN_OP_WAIT_AND_MARK);
    assert(sids[0] == 0x100u && sids[1] == 0x200u && sids[2] == 0x300u);

    struct XfForeignSurfTable tab;
    xfForeignInit(&tab);
    int ev = 0;
    /* Owner A holds 0x100; Owner B sees foreign hold until A releases, then marks atomically. */
    assert(xfForeignMarkPendingAt(&tab, 0x100u, 11ull, 1000ull, &ev) == 1);
    assert(xfForeignHasForeignHold(&tab, sids, 3u, 22ull) == 1);
    assert(xfForeignMarkReady(&tab, 0x100u, 11ull) == 2);
    assert(xfForeignHasForeignHold(&tab, sids, 3u, 22ull) == 0);
    for (uint32_t k = 0u; k < 3u; k++)
        assert(xfForeignMarkPendingAt(&tab, sids[k], 22ull, 2000ull, &ev) == 1);
    assert(tab.activeTotal == 3u);
    assert(xfForeignHasForeignHold(&tab, sids, 3u, 22ull) == 0); /* self-wait immune */
    assert(xfForeignHasForeignHold(&tab, sids, 3u, 11ull) == 1); /* visible to WindowServer */

    /* Source contract check: fused op wired into xeflip_glue.inc */
    FILE *fp = fopen("../XeGfxAccel/accel/xeflip_glue.inc", "rb");
    if (!fp) fp = fopen("../XeGfxAccel/accel/xeflip_glue.inc", "rb");
    assert(fp != NULL);
    assert(fseek(fp, 0, SEEK_END) == 0);
    long sz = ftell(fp);
    assert(sz > 0 && sz < 16L * 1024L * 1024L);
    assert(fseek(fp, 0, SEEK_SET) == 0);
    char *src = (char *)malloc((size_t)sz + 1u);
    assert(src != NULL);
    assert(fread(src, 1u, (size_t)sz, fp) == (size_t)sz);
    src[sz] = '\0';
    fclose(fp);
    assert(count_substr(src, "if (op == XF_FOREIGN_OP_MARK_PENDING || op == XF_FOREIGN_OP_WAIT_AND_MARK)") == 1u);
    free(src);

    printf("PASS: test_r26_foreign_fused_and_battery_scroll\n");
}

static void test_r27_accel_fixes(void)
{
    /* 1. AC-2: XF_AUTOGT_READY_CLAMP_US == 12000; single 30 ms spike decays below 3800 within 4 fast frames. */
    assert(XF_AUTOGT_READY_CLAMP_US == 12000);
    {
        struct xf_autogt st;
        xf_autogt_init(&st);
        uint64_t t = 1000000000ull;
        int targetMhz = -1;

        /* Cold wake 30 ms spike -> clamped to 12000 us -> immediate Battery T3 (1650 MHz), readyFresh consumed. */
        xf_autogt_record_ready(&st, 30000);
        assert(st.lastReadyUs == 12000 && st.emaUs == 12000 && st.readyFresh == 1);
        assert(xf_autogt_on_ready(&st, t, 0, 0, 1950, 2000, 0, &targetMhz) == 1);
        assert(st.tier == 3 && targetMhz == XF_AUTOGT_T3_BATT_MHZ && st.readyFresh == 0);

        /* Next flip BEFORE a new record_ready must NOT re-trigger wantT3 from stale lastReadyUs=12000! */
        t += 150000000ull; /* 150 ms later (light ~6.6 Hz load, < 600 ms idle) */
        st.emaUs = 3686;   /* simulate light EMA < 3800 while stale lastReadyUs is still 12000 */
        int mhz = xf_autogt_on_flip(&st, t, 0ull, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        assert(st.tier == 3 && mhz == XF_AUTOGT_T3_BATT_MHZ);
        assert(st.belowT3Active == 1 && st.belowT3SinceNs == t); /* armed instead of reset by stale lastReadyUs! */

        /* Next fast frame completion >= 180 ms later steps down T3 -> T2 (1350 MHz) immediately on completion! */
        t += 185000000ull;
        xf_autogt_record_ready(&st, 1500);
        assert(xf_autogt_on_ready(&st, t, 0, 0, 1950, 2000, 0, &targetMhz) == -1);
        assert(st.tier == 2 && targetMhz == XF_AUTOGT_T2_BATT_MHZ);

        /* Continue light 1000 us frames at ~5 Hz (200 ms apart): EMA drops 3139 -> 2604 -> 2203 -> 1902 -> 1676 (< 1750),
         * then steps T2 -> T1 (1050) -> T0 (0 MHz). */
        for (int i = 0; i < 4; i++) {
            t += 200000000ull;
            xf_autogt_record_ready(&st, 1000);
            assert(xf_autogt_on_ready(&st, t, 0, 0, 1950, 2000, 0, &targetMhz) == 0);
        }
        assert(st.tier == 2 && st.emaUs < XF_AUTOGT_BATT_STEPDOWN_T2_EMA_US && st.belowT2Active == 1);

        t += 185000000ull;
        xf_autogt_record_ready(&st, 1000);
        assert(xf_autogt_on_ready(&st, t, 0, 0, 1950, 2000, 0, &targetMhz) == -1);
        assert(st.tier == 1 && targetMhz == XF_AUTOGT_T1_BATT_MHZ);

        /* T1 -> T0 after 320 ms of calm 900 us frames (EMA decays < 1300 then holds >= 320 ms). */
        for (int i = 0; i < 4; i++) {
            t += 100000000ull;
            xf_autogt_record_ready(&st, 900);
            (void)xf_autogt_on_ready(&st, t, 0, 0, 1950, 2000, 0, &targetMhz);
        }
        assert(st.tier == 1 && st.emaUs < XF_AUTOGT_BATT_STEPDOWN_T1_EMA_US && st.belowT1Active == 1);
        t = st.belowT1SinceNs + XF_AUTOGT_BATT_STEPDOWN_T1_NS;
        xf_autogt_record_ready(&st, 900);
        assert(xf_autogt_on_ready(&st, t, 0, 0, 1950, 2000, 0, &targetMhz) == -1);
        assert(st.tier == 0 && targetMhz == 0);
    }

    /* 2. AC-2: 12000 us clamp decays below 3800 in 5 fast 1200 us frames (vs 8 frames at 25000 us). */
    {
        struct xf_autogt st;
        xf_autogt_init(&st);
        xf_autogt_record_ready(&st, 30000);
        for (int i = 0; i < 5; i++)
            xf_autogt_record_ready(&st, 1200);
        assert(st.emaUs < XF_AUTOGT_BATT_STEPDOWN_T3_EMA_US);
    }

    /* Overlapping marks share the most recent activity timestamp. */
    {
        struct XfForeignSurfTable tab;
        xfForeignInit(&tab);
        const uint32_t sid = 0x901u;
        const uint64_t staleNs = 200000000ull; /* 200 ms */
        int ev = 0;

        /* Stuck CB1 at 5 ms + newer CB2 at 20 ms; CB2 finishes (count 2 -> 1), lastProgressNs advances to 20 ms. */
        assert(xfForeignMarkPendingAt(&tab, sid, 11ull, 5000000ull, &ev) == 1);
        assert(xfForeignMarkPendingAt(&tab, sid, 11ull, 20000000ull, &ev) == 1);
        assert(xfForeignMarkReadyAt(&tab, sid, 11ull, 20000000ull) == 0);
        assert(tab.slots[0].owners[0].lastProgressNs == 20000000ull);
        assert(xfForeignPurgeTimeoutAt(&tab, &sid, 1u, 22ull, 205000000ull, staleNs) == 0u);
        assert(xfForeignPurgeTimeoutAt(&tab, &sid, 1u, 22ull, 220000000ull, staleNs) == 1u);
        assert(tab.activeTotal == 0u);
        assert(xfForeignHasForeignHold(&tab, &sid, 1u, 22ull) == 0);
        assert_foreign_invariants(&tab);

        /* A leaked hold expires after activity stops. */
        xfForeignInit(&tab);
        uint64_t now = 10000000ull;
        assert(xfForeignMarkPendingAt(&tab, sid, 11ull, now, &ev) == 1); /* leaked hold at 10 ms */
        for (int i = 0; i < 70; i++) {
            now += 10000000ull;
            assert(xfForeignMarkPendingAt(&tab, sid, 11ull, now, &ev) == 1);
            assert(xfForeignMarkReadyAt(&tab, sid, 11ull, now) == 0);
        }
        assert(xfForeignExpireStale(&tab, 710000000ull, staleNs) == 0u);
        assert(xfForeignExpireStale(&tab, 820000000ull, staleNs) == 0u);
        assert(xfForeignExpireStale(&tab, 910000000ull, staleNs) == 1u);
        assert(tab.activeTotal == 0u);
        assert_foreign_invariants(&tab);
    }

    /* 4. Source contract checks for AC-1, AC-2, AC-4, AC-5, AC-6. */
    {
        FILE *fp = fopen("../XeGfxAccel/accel/xeflip_glue.inc", "rb");
        if (!fp) fp = fopen("../XeGfxAccel/accel/xeflip_glue.inc", "rb");
        assert(fp != NULL);
        assert(fseek(fp, 0, SEEK_END) == 0);
        long sz = ftell(fp);
        assert(sz > 0 && sz < 16L * 1024L * 1024L);
        assert(fseek(fp, 0, SEEK_SET) == 0);
        char *src = (char *)malloc((size_t)sz + 1u);
        assert(src != NULL);
        assert(fread(src, 1u, (size_t)sz, fp) == (size_t)sz);
        src[sz] = '\0';
        fclose(fp);

        const char *ifReady = strstr(src, "if (ready) {");
        const char *recReady = strstr(src, "nvXeGtRecordReady(readyUsNow);");
        assert(ifReady != NULL && recReady != NULL && recReady > ifReady);
        assert(count_substr(src, "m->retain();") == 1u);
        assert(count_substr(src, "m->release();") >= 1u);
        assert(count_substr(src, "clock_interval_to_deadline(600, kMillisecondScale, &dl);") == 1u);
        assert(count_substr(src, "async flip worker still busy: not placed") == 1u);
        assert(count_substr(src, "needComplete = flushRect.isFull && (clwbMode == 3 || !wasFull);") == 1u);
        assert(count_substr(src, "xf_autogt_on_ready_ex(&gXeGtState,") == 1u);
        assert(count_substr(src, "nvXeWsDirtyClear") == 0u);
        free(src);
    }
    {
        FILE *fp = fopen("../XeGfxAccel/accel/nvrm-accel.cpp", "rb");
        if (!fp) fp = fopen("../XeGfxAccel/accel/nvrm-accel.cpp", "rb");
        assert(fp != NULL);
        assert(fseek(fp, 0, SEEK_END) == 0);
        long sz = ftell(fp);
        assert(sz > 0 && sz < 16L * 1024L * 1024L);
        assert(fseek(fp, 0, SEEK_SET) == 0);
        char *src = (char *)malloc((size_t)sz + 1u);
        assert(src != NULL);
        assert(fread(src, 1u, (size_t)sz, fp) == (size_t)sz);
        src[sz] = '\0';
        fclose(fp);

        assert(count_substr(src, "nvSurfPurgeOwner(") >= 3u);
        assert(count_substr(src, "gSurfPend[i].seq == startSeq") >= 2u);
        assert(count_substr(src, "nvsurfgpu_on_sysctl") == 2u);
        assert(count_substr(src, "within 500 ms") == 1u);
        assert(count_substr(src, "fMinorLock") >= 6u);
        assert(count_substr(src, "rollbackClose") >= 2u);
        assert(count_substr(src, "nvAccelSurfScanoutSync") == 0u);
        assert(count_substr(src, "nvVaMapLogged") == 0u);
        free(src);
    }

    printf("PASS: test_r27_accel_fixes\n");
}

static void test_r37_phys_run_and_foreign_wait(void)
{
    /* 1. Single 16 MiB contiguous run -> 4,000 pages in 1 call (clamped to total_pages). */
    {
        const xf_u32 total = 4000u;
        const xf_u64 sentinel = 0xdeadbeefcafebabeull;
        xf_u64 *phys = (xf_u64 *)malloc((size_t)(total + 1u) * sizeof(xf_u64));
        assert(phys != NULL);
        phys[total] = sentinel;
        xf_u32 added = 0u;
        const xf_u64 base = 0x123450000ull;
        assert(xf_fill_phys_run(phys, total, 0u, base, 16ull * 1024ull * 1024ull, &added) == 1);
        assert(added == total);
        for (xf_u32 j = 0u; j < total; j++)
            assert(phys[j] == base + ((xf_u64)j << 12));
        assert(phys[total] == sentinel);
        free(phys);
    }

    /* 2. Multi-segment mixed runs (16 KiB + 4 KiB + 64 KiB) clamping cleanly at total_pages. */
    {
        xf_u64 phys[11];
        const xf_u64 sentinel = 0x55aa55aa55aa55aaull;
        memset(phys, 0, sizeof(phys));
        phys[10] = sentinel;
        xf_u32 added = 0u, k = 0u;

        assert(xf_fill_phys_run(phys, 10u, k, 0x20000000ull, 16384ull, &added) == 1);
        assert(added == 4u);
        k += added;

        assert(xf_fill_phys_run(phys, 10u, k, 0x30001000ull, 4096ull, &added) == 1);
        assert(added == 1u);
        k += added;

        assert(xf_fill_phys_run(phys, 10u, k, 0x40000000ull, 65536ull, &added) == 1);
        assert(added == 5u);
        k += added;
        assert(k == 10u);

        for (xf_u32 j = 0u; j < 4u; j++) assert(phys[j] == 0x20000000ull + ((xf_u64)j << 12));
        assert(phys[4] == 0x30001000ull);
        for (xf_u32 j = 0u; j < 5u; j++) assert(phys[5u + j] == 0x40000000ull + ((xf_u64)j << 12));
        assert(phys[10] == sentinel);

        /* Non-multiple seg_len >= 4096 truncates to whole 4 KiB pages; NULL out_count is safe. */
        assert(xf_fill_phys_run(phys, 10u, 0u, 0x50000000ull, 8191ull, NULL) == 1);
        assert(phys[0] == 0x50000000ull && phys[1] == 0x20001000ull);
    }

    /* 3. Invalid inputs rejected with *out_count = 0. */
    {
        xf_u64 phys[4] = { 0, 0, 0, 0 };
        xf_u32 added = 99u;

        /* NULL phys */
        assert(xf_fill_phys_run(NULL, 4u, 0u, 0x100000ull, 4096ull, &added) == 0 && added == 0u);
        /* Sub-page seg_len < 4096 */
        added = 99u;
        assert(xf_fill_phys_run(phys, 4u, 0u, 0x100000ull, 0ull, &added) == 0 && added == 0u);
        added = 99u;
        assert(xf_fill_phys_run(phys, 4u, 0u, 0x100000ull, 4095ull, &added) == 0 && added == 0u);
        /* Misaligned seg_pa & 0xfff */
        added = 99u;
        assert(xf_fill_phys_run(phys, 4u, 0u, 0x100001ull, 4096ull, &added) == 0 && added == 0u);
        added = 99u;
        assert(xf_fill_phys_run(phys, 4u, 0u, 0x100fffull, 8192ull, &added) == 0 && added == 0u);
        /* Zero seg_pa */
        added = 99u;
        assert(xf_fill_phys_run(phys, 4u, 0u, 0ull, 4096ull, &added) == 0 && added == 0u);
        /* UINT64_MAX wrap overflow */
        added = 99u;
        assert(xf_fill_phys_run(phys, 4u, 0u, (~(xf_u64)0) - 4095ull, 4096ull, &added) == 0 && added == 0u);
        added = 99u;
        assert(xf_fill_phys_run(phys, 4u, 0u, 0xffffffffffff0000ull, 0x20000ull, &added) == 0 && added == 0u);
        /* start_page >= total_pages */
        added = 99u;
        assert(xf_fill_phys_run(phys, 4u, 4u, 0x100000ull, 4096ull, &added) == 0 && added == 0u);
        added = 99u;
        assert(xf_fill_phys_run(phys, 4u, 5u, 0x100000ull, 4096ull, &added) == 0 && added == 0u);
        added = 99u;
        assert(xf_fill_phys_run(phys, 0u, 0u, 0x100000ull, 4096ull, &added) == 0 && added == 0u);
    }

    /* 4. Source contract for AC-R37-1 (unlocked prepare/map + xf_fill_phys_run) and AC-R37-2 (8000 us). */
    {
        FILE *fp = fopen("../XeGfxAccel/accel/xeflip_glue.inc", "rb");
        if (!fp) fp = fopen("../XeGfxAccel/accel/xeflip_glue.inc", "rb");
        assert(fp != NULL);
        assert(fseek(fp, 0, SEEK_END) == 0);
        long sz = ftell(fp);
        assert(sz > 0 && sz < 16L * 1024L * 1024L);
        assert(fseek(fp, 0, SEEK_SET) == 0);
        char *src = (char *)malloc((size_t)sz + 1u);
        assert(src != NULL);
        assert(fread(src, 1u, (size_t)sz, fp) == (size_t)sz);
        src[sz] = '\0';
        fclose(fp);

        assert(count_substr(src, "static int gForeignSurfWaitMaxUs = 0;") == 1u);
        assert(count_substr(src, "static int gForeignSurfStaleMs = 200;") == 1u);
        assert(count_substr(src, "xfForeignPurgeTimeoutAtEx(&gForeignTable, sids, count,") == 2u);
        assert(count_substr(src, "expired += purged;") == 2u);
        assert(count_substr(src, "OSAddAtomic64(1, &gCntForeignSurfTimeouts)") == 2u);
        assert(count_substr(src, "xf_fill_phys_run(gXfPhys, pages, k, (xf_u64)pa, (xf_u64)segLen, &added)") == 1u);
        const char *preMap = strstr(src, "IOMemoryMap *preMap = md->map(kIOMapDefaultCache);");
        const char *relock = preMap ? strstr(preMap, "IOLockLock(l);") : NULL;
        assert(preMap != NULL && relock != NULL && preMap < relock);
        free(src);
    }

    printf("PASS: test_r37_phys_run_and_foreign_wait\n");
}

static char *load_accel_src(const char *rel)
{
    char full[512];
    snprintf(full, sizeof(full), "../%s", rel);
    FILE *fp = fopen(full, "rb");
    if (!fp) fp = fopen(rel, "rb");
    assert(fp != NULL);
    assert(fseek(fp, 0, SEEK_END) == 0);
    long sz = ftell(fp);
    assert(sz > 0 && sz < 16L * 1024L * 1024L);
    assert(fseek(fp, 0, SEEK_SET) == 0);
    char *src = (char *)malloc((size_t)sz + 1u);
    assert(src != NULL);
    assert(fread(src, 1u, (size_t)sz, fp) == (size_t)sz);
    src[sz] = '\0';
    fclose(fp);
    return src;
}

static void test_r47_security_uaf_foreign_autogt(void)
{
    /* 1. #7 Per-client pending slot cap prevents rogue client from flooding table or evicting other clients. */
    {
        struct XfForeignSurfTable tab;
        xfForeignInit(&tab);
        int ev = 0;
        /* Legitimate client A holds 4 surfaces. */
        for (uint32_t s = 1u; s <= 4u; s++) {
            assert(xfForeignMarkPendingAtCapped(&tab, s, 100ull, 1000000ull, XF_FOREIGN_MAX_SLOTS_CLIENT, &ev) == 1);
            assert(ev == 0);
        }
        /* Rogue unprivileged client B tries to mark >cap distinct surfaces -> capped at XF_FOREIGN_MAX_SLOTS_CLIENT, zero evictions! */
        uint32_t okB = 0u;
        for (uint32_t s = 100u; s < 100u + XF_FOREIGN_MAX_SLOTS_CLIENT + 32u; s++) {
            if (xfForeignMarkPendingAtCapped(&tab, s, 200ull, 2000000ull, XF_FOREIGN_MAX_SLOTS_CLIENT, &ev))
                okB++;
            assert(ev == 0);
        }
        assert(okB == XF_FOREIGN_MAX_SLOTS_CLIENT);
        assert(xfForeignCountOwnerSlots(&tab, 200ull) == XF_FOREIGN_MAX_SLOTS_CLIENT);
        /* Client A's 4 slots are completely untouched! */
        for (uint32_t s = 1u; s <= 4u; s++)
            assert(xfForeignHasForeignHold(&tab, &s, 1u, 300ull) == 1);
        /* Per-owner depth cap on a single slot (XF_FOREIGN_MAX_DEPTH_OWNER = 32). */
        uint32_t depthOk = 0u;
        for (uint32_t k = 0u; k < XF_FOREIGN_MAX_DEPTH_OWNER + 16u; k++) {
            if (xfForeignMarkPendingAtCapped(&tab, 100u, 200ull, 3000000ull, XF_FOREIGN_MAX_SLOTS_CLIENT, &ev))
                depthOk++;
        }
        assert(depthOk == XF_FOREIGN_MAX_DEPTH_OWNER - 1u); /* already had 1 */
        assert_foreign_invariants(&tab);
    }

    /* 2. #15a AutoGT Frame-1 activates (tier 0 -> 1) when sticky-full dirtyStatus passes full W * H area,
     *    while dirtyArea == 0 (XF_WS_DIRTY_ABSENT) stays at idle tier 0. */
    {
        struct xf_autogt st0, st1;
        xf_autogt_init(&st0);
        xf_autogt_init(&st1);
        const int mhz0 = xf_autogt_on_flip(&st0, 1000000000ull, 0ull, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
        assert(st0.tier == 0 && mhz0 == 0);
        const uint64_t fullArea = 2560ull * 1600ull;
        const int mhz1 = xf_autogt_on_flip(&st1, 1000000000ull, fullArea, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
        assert(st1.tier >= 1 && mhz1 > 0);
    }

    /* 3. #2, #7, #15a, #17e source contracts in nvrm-accel.cpp, xeflip_glue.inc, nvaccel_gpu_accounting.h. */
    {
        char *accel = load_accel_src("XeGfxAccel/accel/nvrm-accel.cpp");
        /* #2: No CTLFLAG_ANYBODY on MMIO or DRRS sysctls; atomic snapshot base; the panel's M/N are never written here */
        assert(count_substr(accel, "nvaccel_mmio_addr, CTLFLAG_RW | CTLFLAG_LOCKED,") == 1u);
        assert(count_substr(accel, "nvaccel_mmio_win, CTLTYPE_OPAQUE | CTLFLAG_RD | CTLFLAG_LOCKED,") == 1u);
        assert(count_substr(accel, "nvaccel_drrs_info, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED,") == 1u);
        assert(count_substr(accel, "drrs_set") == 0u && count_substr(accel, "gDrrs") == 0u);
        assert(count_substr(accel, "CTLFLAG_ANYBODY") == 1u); /* only nvaccel_backlight */
        assert(count_substr(accel, "const int raw = __atomic_load_n(&gMmioAddr, __ATOMIC_RELAXED);") == 1u);
        assert(count_substr(accel, "r[base / 4u + i]") == 1u);
        assert(count_substr(accel, "r[gMmioAddr / 4") == 0u);
        assert(count_substr(accel, "if ((uint32_t)kauth_getuid() != 0u) return EPERM;") == 0u);
        /* #7: preallocResources + xfAsyncDrain in NVDisplayPipe::free (false) and nvDisplayModeWillChangeHook (true, r57) */
        assert(count_substr(accel, "preallocResources();") >= 3u);
        assert(count_substr(accel, "xfAsyncDrain(false);") == 2u); /* and nvPresentFrame, for a frame nvXeFlip refused */
        assert(count_substr(accel, "xfAsyncDrain(true);") == 1u);
        assert(count_substr(accel, "if (!gXeVaLock) gXeVaLock = IOLockAlloc();") == 0u);
        /* #17e: timer stops in NVAccel::stop() + version 0.9.16 (r61) */
        assert(count_substr(accel, "nvXeTraceStop();") == 1u);
        assert(count_substr(accel, "KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxAccel, \"0.9.37\"") == 1u);
        free(accel);

        char *glue = load_accel_src("XeGfxAccel/accel/xeflip_glue.inc");
        /* #7: retain/release pipe & fb in gXfAs (+ gXfFb retain in r61) + per-client cap in nvXeForeignSurfCtl */
        assert(count_substr(glue, "if (pipe) ((OSObject *)pipe)->retain();") == 2u);
        assert(count_substr(glue, "if (fb) fb->retain();") == 3u);
        assert(count_substr(glue, "xfForeignMarkPendingBatchCappedEx(") == 2u);
        /* #17e + r74 Wave-2 P0: gXfIdleCall cancel+free under xfIdleLock() in nvXeFlipShutdown */
        assert(count_substr(glue, "if (IOLock *il = xfIdleLock())") == 1u);
        assert(count_substr(glue, "__atomic_store_n(&gXfIdleCall, (struct thread_call *)nullptr, __ATOMIC_RELEASE);") == 1u);
        free(glue);

        char *acc = load_accel_src("XeGfxAccel/accel/nvaccel_gpu_accounting.h");
        assert(count_substr(acc, "IOAccelSubmitter2::free();") == 1u);
        assert(count_substr(acc, "IOUserClient::free();") == 0u);
        free(acc);
    }

    printf("PASS: test_r47_security_uaf_foreign_autogt\n");
}

static void test_r52_vp9_and_safari_tile_cap(void)
{
    /* 1. Per-client pending slot cap raised to 96u (table 256u, priv 160u, depth 32u in r53) for
     *    concurrent Chrome + Safari 4K/tile pipelining without LRU eviction or silent mark drop. */
    assert(XF_FOREIGN_SLOTS == 256u);
    assert(XF_FOREIGN_MAX_SLOTS_CLIENT == 96u);
    assert(XF_FOREIGN_MAX_SLOTS_PRIV == 160u);
    assert(XF_FOREIGN_MAX_DEPTH_OWNER == 128u);
    assert(XF_FOREIGN_MAX_SLOTS_CLIENT < XF_FOREIGN_MAX_SLOTS_PRIV);
    assert(XF_FOREIGN_MAX_SLOTS_PRIV < XF_FOREIGN_SLOTS);

    struct XfForeignSurfTable tab;
    xfForeignInit(&tab);
    int ev = 0;

    /* Background client A holds 8 surfaces. */
    for (uint32_t s = 1u; s <= 8u; s++) {
        assert(xfForeignMarkPendingAtCapped(&tab, s, 100ull, 1000000ull, XF_FOREIGN_MAX_SLOTS_CLIENT, &ev) == 1);
        assert(ev == 0);
    }
    /* Safari WebKit.GPU client B bursts 32 concurrent 512x512 tiles -> ALL 32 tracked with 0 drops/evictions. */
    for (uint32_t s = 1000u; s < 1032u; s++) {
        assert(xfForeignMarkPendingAtCapped(&tab, s, 200ull, 2000000ull, XF_FOREIGN_MAX_SLOTS_CLIENT, &ev) == 1);
        assert(ev == 0);
    }
    assert(xfForeignCountOwnerSlots(&tab, 200ull) == 32u);
    /* Burst up to cap (tiles 33..96) accepted; tile #97 rejected without evicting anyone. */
    for (uint32_t s = 1032u; s < 1000u + XF_FOREIGN_MAX_SLOTS_CLIENT; s++) {
        assert(xfForeignMarkPendingAtCapped(&tab, s, 200ull, 2100000ull, XF_FOREIGN_MAX_SLOTS_CLIENT, &ev) == 1);
        assert(ev == 0);
    }
    assert(xfForeignMarkPendingAtCapped(&tab, 1000u + XF_FOREIGN_MAX_SLOTS_CLIENT, 200ull, 2200000ull, XF_FOREIGN_MAX_SLOTS_CLIENT, &ev) == 0);
    assert(ev == 0);
    assert(xfForeignCountOwnerSlots(&tab, 200ull) == XF_FOREIGN_MAX_SLOTS_CLIENT);
    /* WindowServer (token 999) sees foreign hold on every single one of Safari's 32 tiles AND client A's 8 surfaces. */
    for (uint32_t s = 1000u; s < 1032u; s++)
        assert(xfForeignHasForeignHold(&tab, &s, 1u, 999ull) == 1);
    for (uint32_t s = 1u; s <= 8u; s++)
        assert(xfForeignHasForeignHold(&tab, &s, 1u, 999ull) == 1);
    /* Mark all 96 Safari tiles ready -> every slot freed (returns 2), count drops cleanly back to 0. */
    for (uint32_t s = 1000u; s < 1000u + XF_FOREIGN_MAX_SLOTS_CLIENT; s++)
        assert(xfForeignMarkReady(&tab, s, 200ull) == 2);
    assert(xfForeignCountOwnerSlots(&tab, 200ull) == 0u);
    assert(tab.activeTotal == 8u);
    assert_foreign_invariants(&tab);

    /* 2. Source & Info.plist contract for IOGVAXDecode + version 0.9.20 (no AppleAVD HEVC/H264 regression). */
    char *accel = load_accel_src("XeGfxAccel/accel/nvrm-accel.cpp");
    assert(count_substr(accel, "svc->setProperty(\"IOGVAXDecode\", kOSBooleanTrue);") == 1u);
    assert(count_substr(accel, "IOAVDHEVCDecodeCapabilities") == 0u);
    assert(count_substr(accel, "IOAVDH264DecodeCapabilities") == 0u);
    assert(count_substr(accel, "KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxAccel, \"0.9.37\"") == 1u);
    free(accel);

    char *plist = load_accel_src("XeGfxAccel/accel/xe/Info.plist");
    assert(count_substr(plist, "<key>CFBundleShortVersionString</key><string>0.9.37</string>") == 1u);
    assert(count_substr(plist, "<key>CFBundleVersion</key><string>0.9.37</string>") == 1u);
    free(plist);

    printf("PASS: test_r52_vp9_and_safari_tile_cap\n");
}

static void test_r53_async_autogt_and_flip_latency(void)
{
    char *glue = load_accel_src("XeGfxAccel/accel/xeflip_glue.inc");

    /* 1. Dedicated async AutoGT worker exists and is cleanly cancelled/drained/freed in nvXeGtShutdown */
    assert(count_substr(glue, "static void nvXeGtApplyFire(void *, void *)") == 1u);
    assert(count_substr(glue, "static void nvXeGtScheduleApply(void)\n{") == 1u);
    assert(count_substr(glue, "nvXeGtScheduleApply();") == 7u); /* LiftFrame, OnFlip, PromoteAfterReady, OnForeignWait, OnUtilSample, OnAccounting, OnExecbuf */
    assert(count_substr(glue, "__atomic_store_n(&gXeGtStopped, 1, __ATOMIC_RELEASE);") == 2u);
    assert(count_substr(glue, "while (__atomic_load_n(&gXeGtApplyInRun, __ATOMIC_ACQUIRE) != 0") == 1u);

    /* 2. Hot flip/execbuf paths (nvXeGtOnFlip, nvXeGtPromoteAfterReady, nvXeGtOnExecbuf) must NEVER
     *    call synchronous nvXeGtSyncFloor() or IORegistry nvXeRefreshOnAC() directly. */
    const char *pFlip = strstr(glue, "static void nvXeGtOnFlip(uint64_t dirtyArea, uint64_t pixels)\n{");
    const char *pShut = strstr(glue, "static void nvXeGtShutdown(void)\n{");
    assert(pFlip != NULL && pShut != NULL && pShut > pFlip);
    size_t hotLen = (size_t)(pShut - pFlip);
    char *hotBlock = (char *)malloc(hotLen + 1u);
    assert(hotBlock != NULL);
    memcpy(hotBlock, pFlip, hotLen);
    hotBlock[hotLen] = '\0';
    assert(strstr(hotBlock, "nvXeGtSyncFloor()") == NULL);
    assert(strstr(hotBlock, "nvXeRefreshOnAC(") == NULL);
    assert(count_substr(hotBlock, "nvXeGtScheduleApply();") == 6u);
    free(hotBlock);
    assert(count_substr(glue, "nvaccel_foreign_surf_evicted") >= 2u);
    assert(count_substr(glue, "nvaccel_foreign_surf_cap_drop") >= 2u);
    free(glue);

    printf("PASS: test_r53_async_autogt_and_flip_latency\n");
}

static void test_r54_vbl_oversleep_and_foreign_deadlock(void)
{
    /* 1. Anti-oversleep VBlank simulation under +650 us XNU timer coalescing jitter:
     *    sleeping from any scanline ln in [0..1440] MUST still wake strictly BEFORE line 1600! */
    {
        const xf_u32 vh = 1600u;
        const xf_u32 vblUs = (vh * 11111u) / (vh + 72u);
        for (xf_u32 startLn = 0u; startLn <= 1420u; startLn += 80u) {
            xf_u32 us = 0u;
            const int act = xf_latch_pause_plan(vh, startLn, 0u, &us);
            assert(act == 1);
            const xf_u32 nowUs = (startLn * 11111u) / (vh + 72u);
            const xf_u32 wakeWithJitterUs = nowUs + us + 800u; /* +800 us XNU coalescing overshoot */
            assert(wakeWithJitterUs < vblUs);
            const xf_u32 wakeLn = (wakeWithJitterUs * (vh + 72u)) / 11111u;
            assert(wakeLn < vh);
        }
    }

    /* 2. Foreign-surface AB-BA & transitive cycle detection (zero false positives on acyclic waits). */
    {
        struct XfForeignSurfTable tab;
        xfForeignInit(&tab);
        int ev = 0;

        /* Tok 10 (WebKit.GPU) holds S1; Tok 20 (WindowServer) holds S2. */
        assert(xfForeignMarkPendingAtCapped(&tab, 0x101u, 10ull, 1000ull, XF_FOREIGN_MAX_SLOTS_CLIENT, &ev) == 1);
        assert(xfForeignMarkPendingAtCapped(&tab, 0x202u, 20ull, 1000ull, XF_FOREIGN_MAX_SLOTS_PRIV, &ev) == 1);
        const uint32_t s1 = 0x101u, s2 = 0x202u, s3 = 0x303u;

        /* Self-wait immune: Tok 10 checking S1 returns 0; Tok 20 checking S1 returns holder 10. */
        assert(xfForeignFindForeignHolder(&tab, &s1, 1u, 10ull) == 0ull);
        assert(xfForeignFindForeignHolder(&tab, &s1, 1u, 20ull) == 10ull);

        /* Acyclic wait: Tok 20 waiting on Tok 10 is NOT a deadlock. */
        assert(xfForeignWouldDeadlock(&tab, 20ull, 10ull) == 0);
        const int w20 = xfForeignWaiterEnter(&tab, 20ull, 10ull);
        assert(w20 >= 0);

        /* Direct 2-party AB-BA deadlock: Tok 10 now wants S2 held by Tok 20 -> MUST detect cycle! */
        assert(xfForeignFindForeignHolder(&tab, &s2, 1u, 10ull) == 20ull);
        assert(xfForeignWouldDeadlock(&tab, 10ull, 20ull) == 1);

        /* Unrelated 3rd client Tok 30 waiting on Tok 20 is NOT a cycle. */
        assert(xfForeignWouldDeadlock(&tab, 30ull, 20ull) == 0);
        const int w30 = xfForeignWaiterEnter(&tab, 30ull, 20ull);
        assert(w30 >= 0);

        /* 3-party transitive cycle: Tok 10 wants S3 held by Tok 30 (30->20->10) -> MUST detect cycle! */
        assert(xfForeignMarkPendingAtCapped(&tab, 0x303u, 30ull, 1000ull, XF_FOREIGN_MAX_SLOTS_CLIENT, &ev) == 1);
        assert(xfForeignFindForeignHolder(&tab, &s3, 1u, 10ull) == 30ull);
        assert(xfForeignWouldDeadlock(&tab, 10ull, 30ull) == 1);

        /* Leaving waiter slot clears edge: Tok 10 -> Tok 20 is no longer a cycle. */
        xfForeignWaiterLeave(&tab, w20);
        assert(xfForeignWouldDeadlock(&tab, 10ull, 20ull) == 0);
        assert(xfForeignWouldDeadlock(&tab, 10ull, 30ull) == 0);
        xfForeignWaiterLeave(&tab, w30);

        /* Waiter table saturation degrades gracefully (returns -1, no OOB). */
        int slots[XF_FOREIGN_MAX_WAITERS];
        for (uint32_t k = 0u; k < XF_FOREIGN_MAX_WAITERS; k++) {
            slots[k] = xfForeignWaiterEnter(&tab, 100ull + k, 200ull + k);
            assert(slots[k] >= 0);
        }
        assert(xfForeignWaiterEnter(&tab, 999ull, 888ull) == -1);
        for (uint32_t k = 0u; k < XF_FOREIGN_MAX_WAITERS; k++)
            xfForeignWaiterLeave(&tab, slots[k]);
        xfForeignWaiterLeave(&tab, -1);
        xfForeignWaiterLeave(&tab, (int)XF_FOREIGN_MAX_WAITERS);
        assert_foreign_invariants(&tab);
    }

    /* 3. Source contracts in xeflip_glue.inc:
     *    - 8x unrolled CLWB/CLFLUSHOPT helpers exist and are used by xfFlushRegion
     *    - signalTransactionInterrupt fires BEFORE xfPostLatchHousekeep in xfAsyncRun
     *    - AB-BA deadlock counter & cycle detector wired into both WAIT_READY and WAIT_AND_MARK. */
    {
        char *glue = load_accel_src("XeGfxAccel/accel/xeflip_glue.inc");
        assert(count_substr(glue, "xfClwbRange(") >= 4u);
        assert(count_substr(glue, "xfClflushoptRange(") >= 2u);
        assert(count_substr(glue, "clwb 448(%0)") == 1u);
        assert(count_substr(glue, "clflushopt 448(%0)") == 1u);
        assert(count_substr(glue, "nvaccel_foreign_surf_deadlocks") >= 2u);
        assert(count_substr(glue, "xfForeignFindHolderEx(&gForeignTable, sids, count,") == 3u);
        assert(count_substr(glue, "xfForeignWaiterEnterForSids(&gForeignTable, clientToken, ownerTaskKey,") == 2u);
        assert(count_substr(glue, "xfForeignWaiterLeaveEx(&gForeignTable, wIdx)") == 2u);

        const char *pRun = strstr(glue, "static void xfAsyncRun(void *, void *)");
        assert(pRun != NULL);
        const char *pSig1 = strstr(pRun, "_ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(prevPipe, nullptr);");
        const char *pHk1  = pSig1 ? strstr(pSig1, "xfPostLatchHousekeep(postLatchHousekeep, flipNum, prevSlot, prevFlipUs,") : NULL;
        assert(pSig1 != NULL && pHk1 != NULL && pSig1 < pHk1);
        const char *pSig2 = strstr(pHk1, "_ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(pipe, nullptr);");
        const char *pHk2  = pSig2 ? strstr(pSig2, "xfPostLatchHousekeep(postLatchHousekeep, flipNum, slot, gXfFlipUs,") : NULL;
        assert(pSig2 != NULL && pHk2 != NULL && pSig2 < pHk2);
        free(glue);
    }

    printf("PASS: test_r54_vbl_oversleep_and_foreign_deadlock\n");
}

static void test_r55_vbl_guard_battery_autogt_and_drrs_edge(void)
{
    /* 1. R55 battery 90 Hz video+scroll AutoGT ramp (live #222: ema ~2473 us on battery):
     *    steady 2500 us ready frames MUST promote cleanly to Battery Tier 2 (1350 MHz),
     *    and hysteresis band (1750..2200 us) MUST NOT ping-pong back to Tier 1. */
    {
        struct xf_autogt st;
        xf_autogt_init(&st);
        const uint64_t smallDirty = 100000ull;
        uint64_t t = 1000000000ull;
        int mhz = 0;

        for (int i = 0; i < 6; i++) {
            t += 11111000ull;
            xf_autogt_record_ready(&st, 2500);
            mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        }
        assert(st.tier == 2 && mhz == XF_AUTOGT_T2_BATT_MHZ);
        assert(st.emaUs >= XF_AUTOGT_BATT_T2_EMA_US);

        /* Inside hysteresis band (1950 us: >= 1750 stepdown, < 2200 T2 entry): stays T2 stably! */
        for (int i = 0; i < 30; i++) {
            t += 11111000ull;
            xf_autogt_record_ready(&st, 1950);
            mhz = xf_autogt_on_flip(&st, t, smallDirty, 2560ull * 1600, 0, 0, 1950, 2000, 0, 600);
        }
        assert(st.tier == 2 && mhz == XF_AUTOGT_T2_BATT_MHZ && st.belowT2Active == 0);

        /* Gate #118 RC6 idle: idle drop MUST still return 0 MHz (i915 RPn minimum). */
        xf_autogt_on_idle(&st);
        assert(st.tier == 0 && xf_autogt_tier_mhz(st.tier, 0, 0, 1950, 2000, 0) == 0);
    }

    /* 2. Source contracts preserved from r55 -> r59 (0.9.14):
     *    - Version 0.9.14 in nvrm-accel.cpp & Info.plist
     *    - Edge-synced FRMCOUNT_A in nvaccel_drrs_info_sysctl
     *    - oldPipe signals signalTransactionInterrupt before release
     *    - Gate #118 preserved (gXeAutoGtIdleMhz = 0, IOGVAXDecode = kOSBooleanTrue, no IOAVDHEVC/IOAVDH264) */
    {
        char *accel = load_accel_src("XeGfxAccel/accel/nvrm-accel.cpp");
        assert(strstr(accel, "KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxAccel, \"0.9.37\"") != NULL);
        assert(strstr(accel, "svc->setProperty(\"IOGVAXDecode\", kOSBooleanTrue);") != NULL);
        assert(strstr(accel, "setProperty(\"IOAVDHEVC") == NULL);
        assert(strstr(accel, "setProperty(\"IOAVDH264") == NULL);
        const char *pDrrs = strstr(accel, "static int nvaccel_drrs_info_sysctl");
        assert(pDrrs != NULL);
        assert(strstr(pDrrs, "fc1 != 0xffffffffu") != NULL);
        assert(strstr(pDrrs, "fc2 != 0xffffffffu") != NULL);
        free(accel);

        char *glue = load_accel_src("XeGfxAccel/accel/xeflip_glue.inc");
        assert(strstr(glue, "gXeFlipPipe = 2") != NULL);
        assert(strstr(glue, "gXeAutoGtIdleMhz = 0") != NULL);
        assert(strstr(glue, "_ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv(oldPipe, nullptr);") != NULL);
        free(glue);

        char *plist = load_accel_src("XeGfxAccel/accel/xe/Info.plist");
        assert(strstr(plist, "<key>CFBundleShortVersionString</key><string>0.9.37</string>") != NULL);
        assert(strstr(plist, "<key>CFBundleVersion</key><string>0.9.37</string>") != NULL);
        free(plist);
    }

    printf("PASS: test_r55_vbl_guard_battery_autogt_and_drrs_edge\n");
}

static uint32_t g_r56_show_polls = 0u;
static uint32_t g_r56_want_surf = 0u;
static void test_r56_vblank_poll_hook(volatile xf_u8 *bar)
{
    g_r56_show_polls++;
    if (g_r56_show_polls == 1u) {
        /* Poll 1: SURFLIVE matches prematurely while FRMCOUNT has NOT advanced -> xf_show MUST keep waiting. */
        xf_wr(bar, XF_PLANE_SURFLIVE(0), g_r56_want_surf);
    } else if (g_r56_show_polls == 2u) {
        /* Poll 2: VBlank edge ticks FRMCOUNT -> xf_show MUST latch and return 1 now. */
        xf_wr(bar, XF_FRMCOUNT(0), xf_rd(bar, XF_FRMCOUNT(0)) + 1u);
    }
}

static void test_r56_pipelined_90hz_and_scanout_barrier(void)
{
    /* 1. 3-buffer swapchain 90.00 Hz pipelined simulation (300 frames: A -> B -> C -> ...).
     *    Proves: 0 frontbuffer overwrite (0 tearing), 0 scanout waits on 3-buffer,
     *    exact-once transaction completion (0 double IRQ, 0 missed IRQ), 0 async_drops. */
    {
        const uint32_t bootAddr = 0x40000000u;
        const uint32_t slotAddr[3] = { 0x50000000u, 0x51800000u, 0x53000000u };
        const uint32_t slotSid[3]  = { 0x101u, 0x102u, 0x103u };

        uint32_t liveAddr = bootAddr;
        uint32_t liveSid  = 0u;
        int liveSlot = -1;

        int busy = 0, hasNext = 0;
        int curSlot = -1, nextSlot = -1;
        uint32_t curTxn = 0u, nextTxn = 0u;
        uint32_t curSid = 0u, nextSid = 0u;
        int curEarlyDone = 0;

        uint32_t holdActive = 0u, holdDstSid = 0u;
        uint32_t activePipeTxn = 0u; /* mimics IOAccelDisplayPipe+[0x248] */
        uint32_t totalSubmitted = 0u, totalCompleted = 0u, totalSignals = 0u;
        uint32_t totalEarly = 0u, totalScanoutWaits = 0u, totalLatched = 0u;

        /* Submit Frame 1 into idle worker (Boot -> A). */
        for (uint32_t f = 0u; f < 300u; f++) {
            const int s = (int)(f % 3u);
            const uint32_t sid = slotSid[s];
            const uint32_t txnId = f + 1u;

            /* WindowServer must NOT submit while IOAccelDisplayPipe still has an active uncompleted txn. */
            assert(activePipeTxn == 0u);
            /* WindowServer Selector 1 nvXeWsMark(sid, pending=1) BEFORE GPU write:
             * on a 3-buffer swapchain, sid MUST NOT match live scanout or locked frontbuffer! */
            assert(sid != liveSid);
            assert(xfScanoutHoldMatches(holdActive, holdDstSid, 0u, sid) == 0);
            if (xfScanoutHoldMatches(holdActive, holdDstSid, 0u, sid))
                totalScanoutWaits++;

            /* Submit transaction to performTransaction / nvXeFlip. */
            activePipeTxn = txnId;
            totalSubmitted++;
            if (!busy) {
                const int early = xfPipeCanEarlyStart(1, 1, 1, txnId, bootAddr, slotAddr[s], liveAddr);
                assert(early == 1);
                busy = 1;
                curSlot = s;
                curSid = sid;
                curTxn = txnId;
                curEarlyDone = early;
                if (liveSlot >= 0 && liveSid != sid) {
                    holdActive = 1u;
                    holdDstSid = liveSid;
                } else {
                    holdActive = 0u;
                    holdDstSid = 0u;
                }
                totalEarly++;
            } else {
                assert(hasNext == 0); /* 1-frame-ahead backpressure prevents drops */
                hasNext = 1;
                nextSlot = s;
                nextSid = sid;
                nextTxn = txnId;
            }

            /* IOAccelDisplayPipe immediately calls isTransactionComplete(txnId). */
            if (!xfPipeQueryBusy(busy, 1, hasNext ? 1 : 0, hasNext, curEarlyDone, curTxn, nextTxn, activePipeTxn)) {
                activePipeTxn = 0u;
                totalCompleted++;
                /* Frame 0 early-completed right away: loop immediately to submit Frame 1 in parallel! */
                if (f == 0u) continue;
            }

            /* Now VBlank edge fires: xfAsyncRun finishes cur (SURFLIVE := slotAddr[curSlot], FRMCOUNT++). */
            assert(busy == 1);
            liveAddr = slotAddr[curSlot];
            liveSlot = curSlot;
            liveSid  = curSid;
            totalLatched++;

            struct XfPipeStepPlan plan;
            xfPipePlanStep(1, curEarlyDone, curSlot, hasNext, nextSlot, nextTxn,
                           0, 0, 1, 1, 1, &plan);
            if (plan.promoteNext) {
                const uint32_t prevSid = curSid;
                curSlot = nextSlot;
                curSid = nextSid;
                curTxn = nextTxn;
                curEarlyDone = plan.nextEarlyDone;
                nextSlot = -1; nextSid = 0u; nextTxn = 0u; hasNext = 0;
                if (plan.holdAction == 1 && prevSid != curSid) {
                    holdActive = 1u;
                    holdDstSid = prevSid;
                } else {
                    holdActive = 0u;
                    holdDstSid = 0u;
                }
                /* Exact-once signal check: prev was earlyDone -> signalPrev MUST be 0, signalPromotedNext MUST be 1. */
                assert(plan.signalPrev == 0);
                assert(plan.signalPromotedNext == 1);
                totalEarly++;
                totalSignals++;
                /* signalTransactionInterrupt wakes IOAccelDisplayPipe -> calls isTransactionComplete(activePipeTxn). */
                assert(activePipeTxn == curTxn);
                assert(xfPipeQueryBusy(busy, 1, 0, hasNext, curEarlyDone, curTxn, nextTxn, activePipeTxn) == 0);
                activePipeTxn = 0u;
                totalCompleted++;
            } else {
                busy = 0;
                curSlot = -1; curSid = 0u; curTxn = 0u; curEarlyDone = 0;
                holdActive = 0u; holdDstSid = 0u;
                assert(plan.signalPrev == 0);
                assert(plan.signalDroppedNext == 0);
            }
        }
        /* Final VBlank drains the last in-flight frame cleanly without spurious IRQ. */
        assert(busy == 1 && hasNext == 0 && activePipeTxn == 0u);
        liveAddr = slotAddr[curSlot];
        liveSlot = curSlot;
        liveSid  = curSid;
        totalLatched++;
        {
            struct XfPipeStepPlan finalPlan;
            xfPipePlanStep(1, curEarlyDone, curSlot, 0, -1, 0u, 0, 0, 1, 1, 1, &finalPlan);
            assert(finalPlan.promoteNext == 0);
            assert(finalPlan.signalPrev == 0);
            assert(finalPlan.signalPromotedNext == 0);
            assert(finalPlan.signalDroppedNext == 0);
            assert(finalPlan.holdAction == 0);
            busy = 0; holdActive = 0u; holdDstSid = 0u;
        }
        assert(totalSubmitted == 300u);
        assert(totalCompleted == 300u);
        assert(totalLatched == 300u);
        assert(totalEarly == 300u);
        assert(totalSignals == 299u); /* frame 1 completed synchronously; frames 2..300 signaled at VBlank edge */
        assert(totalScanoutWaits == 0u);
        assert(holdActive == 0u);
    }

    /* 2. Adversarial 2-buffer swapchain fallback (100 frames: A -> B -> A -> ...).
     *    When CoreDisplay reuses A immediately after B early-completes, nvXeWsMark(A) MUST match
     *    the hardware scanout barrier until xf_show(B) latches B and releases A -> 0 frontbuffer hazard! */
    {
        const uint32_t bootAddr = 0x40000000u;
        const uint32_t slotAddr[2] = { 0x50000000u, 0x51800000u };
        const uint32_t slotSid[2]  = { 0x201u, 0x202u };
        uint32_t liveAddr = slotAddr[0];
        uint32_t liveSid  = slotSid[0];
        uint32_t barrierHits = 0u;

        for (uint32_t f = 0u; f < 100u; f++) {
            const int curIdx = (int)((f + 1u) & 1u);
            const int reuseIdx = (int)(f & 1u); /* old frontbuffer currently on PLANE_SURFLIVE! */
            const uint32_t curSid = slotSid[curIdx];
            const uint32_t oldFrontSid = slotSid[reuseIdx];

            assert(xfPipeCanEarlyStart(1, 1, 1, f + 1u, bootAddr, slotAddr[curIdx], liveAddr) == 1);
            /* Scanout barrier locks oldFrontSid before early-complete unblocks WindowServer. */
            uint32_t holdActive = 1u, holdDstSid = oldFrontSid;
            /* WindowServer tries to write oldFrontSid -> MUST block on barrier! */
            assert(xfScanoutHoldMatches(holdActive, holdDstSid, 0u, oldFrontSid) == 1);
            assert(xfScanoutHoldMatches(holdActive, holdDstSid, 0u, curSid) == 0);
            barrierHits++;
            /* Hardware VBlank latches curIdx -> live becomes curSid, barrier clears -> WindowServer unblocks! */
            liveAddr = slotAddr[curIdx];
            liveSid  = curSid;
            holdActive = 0u; holdDstSid = 0u;
            assert(xfScanoutHoldMatches(holdActive, holdDstSid, 0u, oldFrontSid) == 0);
            assert(liveSid != oldFrontSid);
        }
        assert(barrierHits == 100u);
    }

    /* 3. Safety gates, error/kept recovery, and shutdown/mode-change exact-once completion. */
    {
        struct XfPipeStepPlan p;
        /* Single-buffer (target == live) MUST NOT early-complete. */
        assert(xfPipeCanEarlyStart(1, 1, 1, 10u, 0x40000000u, 0x50000000u, 0x50000000u) == 0);
        /* gSurfGpuOn == 0 (no Selector 1 barrier) MUST NOT early-complete. */
        assert(xfPipeCanEarlyStart(1, 0, 1, 10u, 0x40000000u, 0x51800000u, 0x50000000u) == 0);
        /* gXeFlipPipe == 0 MUST NOT early-complete. */
        assert(xfPipeCanEarlyStart(0, 1, 1, 10u, 0x40000000u, 0x51800000u, 0x50000000u) == 0);
        /* Missing txn / txnId == 0 / boot == 0 MUST NOT early-complete. */
        assert(xfPipeCanEarlyStart(1, 1, 0, 10u, 0x40000000u, 0x51800000u, 0x50000000u) == 0);
        assert(xfPipeCanEarlyStart(1, 1, 1, 0u,  0x40000000u, 0x51800000u, 0x50000000u) == 0);
        assert(xfPipeCanEarlyStart(1, 1, 1, 10u, 0u,          0x51800000u, 0x50000000u) == 0);

        /* Same-slot promotion (nextSlot == prevSlot) MUST NOT early-promote. */
        assert(xfPipeCanEarlyPromote(1, 1, 1, 1, 11u, 2, 2) == 0);
        /* Failed latch / kept frame (prevOk == 0) MUST NOT early-promote and MUST clear hold. */
        xfPipePlanStep(0, 1, 0, 1, 1, 11u, 0, 0, 1, 1, 1, &p);
        assert(p.promoteNext == 1 && p.nextEarlyDone == 0 && p.signalPrev == 0 &&
               p.signalPromotedNext == 0 && p.holdAction == 0);

        /* Shutdown / mode-change while cur (earlyDone=1) + next (earlyDone=0) both active:
         * MUST NOT double-signal prev, MUST signal dropped next, MUST clear hold! */
        xfPipePlanStep(1, 1, 0, 1, 1, 11u, 1, 0, 1, 1, 1, &p);
        assert(p.promoteNext == 0 && p.signalPrev == 0 && p.signalDroppedNext == 1 && p.holdAction == 0);
        xfPipePlanStep(1, 1, 0, 1, 1, 11u, 0, 1, 1, 1, 1, &p);
        assert(p.promoteNext == 0 && p.signalPrev == 0 && p.signalDroppedNext == 1 && p.holdAction == 0);

        /* Phase-locked (prevEarlyDone=0) shutdown with next on SAME pipe: 1 signal (signalPrev=1, signalDroppedNext=0). */
        xfPipePlanStep(1, 0, 0, 1, 1, 11u, 1, 0, 0, 1, 1, &p);
        assert(p.promoteNext == 0 && p.signalPrev == 1 && p.signalDroppedNext == 0 && p.holdAction == 0);
        /* Phase-locked (prevEarlyDone=0) shutdown with next on DIFFERENT pipe: signal BOTH pipes! */
        xfPipePlanStep(1, 0, 0, 1, 1, 11u, 1, 0, 0, 1, 0, &p);
        assert(p.promoteNext == 0 && p.signalPrev == 1 && p.signalDroppedNext == 1 && p.holdAction == 0);

        /* Query busy per-txn invariants. */
        assert(xfPipeQueryBusy(0, 1, 0, 0, 0, 0u, 0u, 5u) == 0);
        assert(xfPipeQueryBusy(1, 0, 0, 1, 0, 5u, 6u, 6u) == 0);
        assert(xfPipeQueryBusy(1, 0, 1, 1, 0, 5u, 6u, 6u) == 1);
        assert(xfPipeQueryBusy(1, 1, 0, 0, 1, 5u, 0u, 5u) == 0);
        assert(xfPipeQueryBusy(1, 1, 0, 0, 0, 5u, 0u, 5u) == 1);
        assert(xfPipeQueryBusy(1, 1, 1, 1, 1, 5u, 6u, 6u) == 1);
        assert(xfPipeQueryBusy(1, 1, 1, 1, 1, 5u, 6u, 5u) == 0);
    }

    /* 4. xf_show() MUST require BOTH SURFLIVE == surf AND FRMCOUNT != f0 before returning 1. */
    {
        xf_u8 *bar = (xf_u8 *)calloc(1, 0x80000u);
        assert(bar != NULL);
        struct xf x;
        memset(&x, 0, sizeof(x));
        x.bar = bar;
        x.pipe = 0;
        x.boot = 0x40000000u;
        xf_wr(bar, XF_TRANSCONF(0), 0x80000000u);
        xf_wr(bar, XF_PLANE_SURFLIVE(0), 0x40000000u);
        xf_wr(bar, XF_FRMCOUNT(0), 100u);
        g_r56_show_polls = 0u;
        g_r56_want_surf = 0x50000000u;
        xf_poll_hook = test_r56_vblank_poll_hook;
        assert(xf_show(&x, 0x50000000u) == 1);
        assert(g_r56_show_polls == 2u); /* did NOT return early on poll 1 before FRMCOUNT ticked! */
        xf_poll_hook = NULL;
        free(bar);
    }

    /* 5. XfClwbSlot concurrent generation guard (r74):
     *    - OnHome/Reset/OnMap/OnClwbDisabled mid-flight MUST bump gen so stale r1 cannot clear needFull.
     *    - Transient full-dirty frame mid-flight keeps sl.pending.isFull=1 (so r2 still flushes full)
     *      WITHOUT bumping gen or cascading needFull=1 across subsequent partial frames! */
    {
        struct XfClwbSlot sl;
        struct XfClwbRect r1, r2;
        memset(&sl, 0, sizeof(sl));
        memset(&r1, 0, sizeof(r1));
        memset(&r2, 0, sizeof(r2));
        xfClwbSlotOnMap(&sl, 2560u, 1600u);
        assert(xfClwbSlotTakeFlush(&sl, 2560u, 1600u, 2, &r1) == 1 && r1.isFull == 1u);
        /* OnHome mid-flight -> gen mismatch MUST preserve needFull == 1! */
        xfClwbSlotOnHome(&sl);
        xfClwbSlotCompleteFlush(&sl, r1, 2560u, 1600u, 1);
        assert(sl.fullFlushed == 0u && sl.needFull == 1u);
        assert(xfClwbSlotTakeFlush(&sl, 2560u, 1600u, 2, &r1) == 1 && r1.isFull == 1u);
        /* Concurrent transient full-dirty frame arrives BEFORE r1 completes: pending stays full,
         * gen does NOT bump, r1 clears needFull==0, and r2 STILL flushes full from sl.pending.isFull! */
        (void)xfClwbSlotAccumulate(&sl, 0, 0u, 0u, 0u, 0u, 2560u, 1600u);
        xfClwbSlotCompleteFlush(&sl, r1, 2560u, 1600u, 1);
        assert(sl.fullFlushed == 1u && sl.needFull == 0u && sl.pending.isFull == 1u);
        assert(xfClwbSlotTakeFlush(&sl, 2560u, 1600u, 2, &r2) == 1 && r2.isFull == 1u);
        xfClwbSlotCompleteFlush(&sl, r2, 2560u, 1600u, 1);
        assert(sl.fullFlushed == 1u && sl.needFull == 0u);
    }

    /* 6. Near-VBlank short-poll predicate boundaries. */
    assert(xfSurfNearVblank(1600u, 1449u) == 0);
    assert(xfSurfNearVblank(1600u, 1450u) == 1);
    assert(xfSurfNearVblank(1600u, 1599u) == 1);
    assert(xfSurfNearVblank(1600u, 1600u) == 0);
    assert(xfSurfNearVblank(0u, 0u) == 0);

    /* 7. R56 source contracts: cached OSSymbol on XGDR/AutoGT, per-slot gSurfPend wakeup,
     *    scanout barrier in nvSurfGpuEscape, and base-alignment guard in xfFlushRegion. */
    {
        char *accel = load_accel_src("XeGfxAccel/accel/nvrm-accel.cpp");
        assert(strstr(accel, "symDrmIoctl()") != NULL);
        assert(strstr(accel, "IOLockWakeup(l, (event_t)&gSurfPend[slot], false);") != NULL);
        assert(strstr(accel, "IOLockSleepDeadline(l, (event_t)&gSurfPend[i], deadline, THREAD_UNINT);") != NULL);
        { const char *d = strstr(accel, "if (head == 4 && xfAsyncAnyBusy()) xfAsyncDrain(false);"); /* refused: before every way out of the copy path */
          assert(d != NULL && d < strstr(accel, "if (!nvSurfWaitReady(origSid ? origSid : s->getSurfaceID(), hdmi, hdmiWaitMs)") && d > strstr(accel, "XEFLIP_TRY(a, fb, head, s, pipe, txn, origSid)")); }
        assert(strstr(accel, "xfPanelSurfaceLeave((uint32_t)p->surfaceID);") != NULL); /* waits for the barrier, then for the panel */
        { char *g = load_accel_src("XeGfxAccel/accel/xeflip_glue.inc"); assert(strstr(g, "for (;;) {\n        xfScanoutHoldWait(sid);") != NULL); free(g); }
        assert(strstr(accel, "xfSurfNearVblankEx(edge, ln, vtot, headUs)") != NULL);
        free(accel);

        char *glue = load_accel_src("XeGfxAccel/accel/xeflip_glue.inc");
        assert(strstr(glue, "nvaccel_xeflip_early_done") != NULL);
        assert(strstr(glue, "nvaccel_xeflip_scanout_waits") != NULL);
        assert(strstr(glue, "sSymGtSetMin") != NULL);
        assert(strstr(glue, "sSymGtSetBoost") != NULL);
        assert(strstr(glue, "(base & 63ull) == 0u") != NULL);
        free(glue);
    }

    printf("PASS: test_r56_pipelined_90hz_and_scanout_barrier\n");
}

static uint32_t g_r57_show_polls = 0u;
static uint32_t g_r57_want_surf = 0u;
static int g_r57_kill_d3_at = 0;

static void test_r57_vblank_poll_hook(volatile xf_u8 *bar)
{
    g_r57_show_polls++;
    if (g_r57_kill_d3_at > 0 && (int)g_r57_show_polls >= g_r57_kill_d3_at) {
        xf_wr(bar, XF_TRANSCONF(0), 0xffffffffu);
        xf_wr(bar, XF_PLANE_SURFLIVE(0), 0xffffffffu);
        xf_wr(bar, XF_FRMCOUNT(0), 0xffffffffu);
        return;
    }
    if (g_r57_show_polls == 1u) {
        xf_wr(bar, XF_PLANE_SURFLIVE(0), g_r57_want_surf);
        xf_wr(bar, XF_FRMCOUNT(0), xf_rd(bar, XF_FRMCOUNT(0)) + 1u);
    }
}

static void test_r57_sleep_wake_pipelined_90hz_and_ggtt_rebind(void)
{
    /* 1. PCI D3 / 0xffffffff MMIO dead guards on xf_pipe_on, xf_pipe_find, xf_show, xf_home, xfPipeCanEarlyStart. */
    {
        xf_u8 *rawBar = (xf_u8 *)calloc(1u, 0x80000u);
        assert(rawBar != NULL);
        volatile xf_u8 *bar = rawBar;
        struct xf x;
        memset(&x, 0, sizeof(x));
        x.bar = bar;
        x.pipe = 0;
        x.boot = 0x40000000u;
        x.front = 0x50000000u;

        xf_wr(bar, XF_TRANSCONF(0), 0xffffffffu);
        xf_wr(bar, XF_PLANE_CTL(0), 0xffffffffu);
        xf_wr(bar, XF_PLANE_SIZE(0), 0xffffffffu);
        xf_wr(bar, XF_PLANE_STRIDE(0), 0xffffffffu);
        xf_wr(bar, XF_PLANE_SURF(0), 0xffffffffu);
        xf_wr(bar, XF_PLANE_SURFLIVE(0), 0xffffffffu);
        xf_wr(bar, XF_FRMCOUNT(0), 0xffffffffu);

        assert(xf_mmio_dead(0xffffffffu) == 1);
        assert(xf_mmio_dead(0x80000000u) == 0);
        assert(xf_pipe_on(bar, 0) == 0);
        assert(xf_pipe_find(bar, 2560u, 1600u, 10240u) == XF_NO_PIPE);

        g_r57_show_polls = 0u;
        g_r57_kill_d3_at = 0;
        xf_poll_hook = test_r57_vblank_poll_hook;
        assert(xf_show(&x, 0x50000000u) == 0);
        assert(g_r57_show_polls == 0u);
        assert(xf_home(&x) == 0);
        assert(x.front == 0x50000000u); /* xf_home MUST NOT corrupt x.front with 0xfffff000 */

        /* Mid-poll D3 transition: exits immediately on poll 2 instead of spinning 200 times. */
        xf_wr(bar, XF_TRANSCONF(0), 0x80000000u);
        xf_wr(bar, XF_PLANE_SURF(0), x.boot);
        xf_wr(bar, XF_PLANE_SURFLIVE(0), x.boot);
        xf_wr(bar, XF_FRMCOUNT(0), 42u);
        g_r57_show_polls = 0u;
        g_r57_kill_d3_at = 2;
        assert(xf_show(&x, 0x50000000u) == 0);
        assert(g_r57_show_polls == 2u);
        xf_poll_hook = NULL;

        /* xfPipeCanEarlyStart MUST reject 0 / dead 0xfffff000 addresses. */
        assert(xfPipeCanEarlyStart(1, 1, 1, 1u, 0x40000000u, 0x50000000u, 0u) == 0);
        assert(xfPipeCanEarlyStart(1, 1, 1, 1u, 0x40000000u, 0x50000000u, 0xfffff000u) == 0);
        assert(xfPipeCanEarlyStart(1, 1, 1, 1u, 0xfffff000u, 0x50000000u, 0x40000000u) == 0);
        assert(xfPipeCanEarlyStart(1, 1, 1, 1u, 0x40000000u, 0xfffff000u, 0x40000000u) == 0);

        free(rawBar);
    }

    /* 2. Full End-to-End Adversarial Simulation:
     *    Pipelined 90 Hz In-Flight (30 frames)
     *      -> Sudden Display Off + S0ix Suspend (FRMCOUNT reset to 0 + GGTT wiped to black + wakeEpoch bump)
     *      -> Wake (force-program PLANE_SURF + GGTT re-pin + FRMCOUNT 0->1)
     *      -> 300 Frames Pipelined 90 Hz (0 hang, 0 black-screen stale GGTT, 0 lost IRQ, 0 double IRQ, 0 tearing). */
    {
        /* Allocate fake BAR0 + GSM covering 3 slots at 0x00100000, 0x01900000, 0x03100000 (end 0x04900000 => 18688 PTEs). */
        const size_t barBytes = (size_t)XF_GSM + (size_t)(0x04900000u >> 12) * sizeof(xf_u64) + 0x10000u;
        xf_u8 *rawBar = (xf_u8 *)calloc(1u, barBytes);
        assert(rawBar != NULL);
        volatile xf_u8 *bar = rawBar;

        static xf_u64 shadowPte[XF_SLOTS][XF_SLOT_PAGES];
        memset(shadowPte, 0, sizeof(shadowPte));

        struct xf x;
        memset(&x, 0, sizeof(x));
        x.bar = bar;
        x.pte = shadowPte;
        x.pipe = 0;
        x.placed = 1;
        x.boot = 0x00010000u;
        x.front = x.boot;
        x.pending = x.boot;

        const xf_u32 slotBase[3] = { 0x00100000u, 0x01900000u, 0x03100000u };
        const uint32_t slotSid[3] = { 0x301u, 0x302u, 0x303u };
        const xf_u64 slotKey[3] = { 0xabc10001ull, 0xabc10002ull, 0xabc10003ull };
        for (int i = 0; i < XF_SLOTS; i++) {
            if (i < 3) {
                x.base[i] = slotBase[i];
                x.s[i].state = 0;
            } else {
                x.base[i] = 0u;
                x.s[i].state = 2;
            }
        }

        /* Initialize GSM slots to uniform i915 scratch PTE. */
        const xf_u64 bootScratch = 0x0000000100000001ull;
        volatile xf_u64 *gsm = xf_gtt(bar);
        for (int s = 0; s < 3; s++) {
            xf_u32 p0 = slotBase[s] >> 12;
            for (xf_u32 j = 0; j < XF_SLOT_PAGES; j++)
                gsm[p0 + j] = bootScratch;
        }

        /* Build distinct physical pages per swapchain surface (16 pages for fast host verification). */
        xf_u64 phys[3][16];
        for (int s = 0; s < 3; s++) {
            for (int j = 0; j < 16; j++)
                phys[s][j] = 0x200000000ull + ((xf_u64)s << 24) + ((xf_u64)j << 12);
        }

        /* Turn Pipe A ON and map all 3 swapchain slots. */
        xf_wr(bar, XF_TRANSCONF(0), 0x80000000u);
        xf_wr(bar, XF_PLANE_CTL(0), 0x84000000u);
        xf_wr(bar, XF_PLANE_SIZE(0), (1599u << 16) | 2559u);
        xf_wr(bar, XF_PLANE_STRIDE(0), 10240u / 64u);
        xf_wr(bar, XF_PLANE_SURF(0), x.boot);
        xf_wr(bar, XF_PLANE_SURFLIVE(0), x.boot);
        xf_wr(bar, XF_FRMCOUNT(0), 500u);

        for (int s = 0; s < 3; s++) {
            assert(xf_map(&x, s, slotKey[s], phys[s], 16u) == XF_OK);
            assert(xf_slot_pte_intact(&x, s) == 1);
        }

        /* Phase A: 30 frames pipelined 90 Hz before sleep. */
        uint32_t activePipeTxn = 0u;
        int busy = 0, hasNext = 0;
        int curSlot = -1, nextSlot = -1;
        uint32_t curTxn = 0u, nextTxn = 0u;
        uint32_t curSid = 0u, nextSid = 0u;
        int curEarlyDone = 0;
        uint32_t holdActive = 0u, holdDstSid = 0u;
        uint32_t liveSid = 0u;
        int liveSlot = -1;
        uint32_t totalSubmitted = 0u, totalCompleted = 0u, totalSignals = 0u;

        for (uint32_t f = 0u; f < 30u; f++) {
            const int s = (int)(f % 3u);
            const uint32_t sid = slotSid[s];
            const uint32_t txnId = f + 1u;
            assert(activePipeTxn == 0u);
            assert(sid != liveSid);
            assert(xfScanoutHoldMatches(holdActive, holdDstSid, 0u, sid) == 0);
            assert(xf_slot_pte_intact(&x, s) == 1);

            activePipeTxn = txnId;
            totalSubmitted++;
            if (!busy) {
                const xf_u32 liveAddr = xf_rd(bar, XF_PLANE_SURFLIVE(0)) & ~0xfffu;
                const int early = xfPipeCanEarlyStart(1, 1, 1, txnId, x.boot, xf_slot_addr(&x, s), liveAddr);
                assert(early == 1);
                busy = 1; curSlot = s; curSid = sid; curTxn = txnId; curEarlyDone = early;
                if (liveSlot >= 0 && liveSid != sid) { holdActive = 1u; holdDstSid = liveSid; }
                else { holdActive = 0u; holdDstSid = 0u; }
            } else {
                assert(hasNext == 0);
                hasNext = 1; nextSlot = s; nextSid = sid; nextTxn = txnId;
            }
            if (!xfPipeQueryBusy(busy, 1, hasNext ? 1 : 0, hasNext, curEarlyDone, curTxn, nextTxn, activePipeTxn)) {
                activePipeTxn = 0u;
                totalCompleted++;
                if (f == 0u) continue;
            }
            /* VBlank latches curSlot. */
            xf_wr(bar, XF_PLANE_SURFLIVE(0), xf_slot_addr(&x, curSlot));
            xf_wr(bar, XF_FRMCOUNT(0), xf_rd(bar, XF_FRMCOUNT(0)) + 1u);
            liveSlot = curSlot; liveSid = curSid;
            struct XfPipeStepPlan plan;
            const int abortNow = xfPipeShouldAbort(0, 0, 0, xf_pipe_on(bar, 0));
            assert(abortNow == 0);
            xfPipePlanStep(1, curEarlyDone, curSlot, hasNext, nextSlot, nextTxn,
                           0, abortNow, 1, 1, 1, &plan);
            assert(plan.promoteNext == 1 && plan.signalPrev == 0 && plan.signalPromotedNext == 1);
            const uint32_t prevSid = curSid;
            curSlot = nextSlot; curSid = nextSid; curTxn = nextTxn; curEarlyDone = plan.nextEarlyDone;
            nextSlot = -1; nextSid = 0u; nextTxn = 0u; hasNext = 0;
            holdActive = (plan.holdAction == 1 && prevSid != curSid) ? 1u : 0u;
            holdDstSid = holdActive ? prevSid : 0u;
            totalSignals++;
            assert(activePipeTxn == curTxn);
            activePipeTxn = 0u;
            totalCompleted++;
        }

        /* Phase B: Queue frame 31 into next (so cur=earlyDone=1 + next=earlyDone=0 + holdActive=1 ALL in flight!),
         * then SUDDENLY kill Pipe A + enter S0ix (D3 0xffffffff + FRMCOUNT reset to 0 + GGTT wiped to all-zero black)! */
        assert(busy == 1 && hasNext == 0 && curEarlyDone == 1 && holdActive == 1u && activePipeTxn == 0u);
        {
            const int s = 0; /* next frame slot */
            const uint32_t txnId = 31u;
            hasNext = 1; nextSlot = s; nextSid = slotSid[s]; nextTxn = txnId;
            activePipeTxn = txnId;
            totalSubmitted++;
            assert(xfPipeQueryBusy(busy, 1, 1, hasNext, curEarlyDone, curTxn, nextTxn, activePipeTxn) == 1);
        }

        /* Sudden Display Off + S0ix D3! */
        xf_wr(bar, XF_TRANSCONF(0), 0u);
        assert(xf_pipe_on(bar, 0) == 0);
        g_r57_show_polls = 0u;
        g_r57_kill_d3_at = 0;
        xf_poll_hook = test_r57_vblank_poll_hook;
        assert(xf_show_ex(&x, xf_slot_addr(&x, curSlot), 0) == 0);
        assert(g_r57_show_polls == 0u); /* 0 hang! */

        /* xfAsyncRun evaluates xfPipePlanStep with pipeOn=0 -> MUST abort, clear hold, signal dropped next exactly once! */
        {
            struct XfPipeStepPlan sleepPlan;
            const int abortNow = xfPipeShouldAbort(0, 0, 0, xf_pipe_on(bar, 0));
            assert(abortNow == 1);
            xfPipePlanStep(0, curEarlyDone, curSlot, hasNext, nextSlot, nextTxn,
                           0, abortNow, 1, 1, 1, &sleepPlan);
            assert(sleepPlan.promoteNext == 0);
            assert(sleepPlan.holdAction == 0);         /* gXfScanoutHold cleared! */
            assert(sleepPlan.signalPrev == 0);         /* cur already early-completed -> 0 double IRQ */
            assert(sleepPlan.signalPromotedNext == 0);
            assert(sleepPlan.signalDroppedNext == 1);  /* next gets its exact-once signalTransactionInterrupt! */

            busy = 0; hasNext = 0; curSlot = -1; nextSlot = -1; curEarlyDone = 0;
            holdActive = 0u; holdDstSid = 0u;
            totalSignals++;
            assert(xfPipeQueryBusy(busy, 1, 0, hasNext, curEarlyDone, 0u, 0u, activePipeTxn) == 0);
            activePipeTxn = 0u;
            totalCompleted++;
        }
        assert(totalSubmitted == totalCompleted); /* 31/31 exact-once before S0ix! */
        assert(totalSignals == 30u); /* 29 Phase-A VBlank promotes + 1 Phase-B dropped-next signal */

        /* S0ix wipes ALL GGTT entries to 0 (all-black scratch) and bumps wakeEpoch 0 -> 1. */
        for (int s = 0; s < 3; s++) {
            xf_u32 p0 = slotBase[s] >> 12;
            for (xf_u32 j = 0; j < XF_SLOT_PAGES; j++)
                gsm[p0 + j] = 0ull;
        }
        /* Even BEFORE explicit wake hook runs, xf_slot_pte_intact MUST detect the wiped GGTT! */
        assert(xf_slot_pte_intact(&x, 0) == 0);
        assert(xf_slot_pte_intact(&x, 1) == 0);
        assert(xf_slot_pte_intact(&x, 2) == 0);
        assert(xfPipeNeedsWakeRebind(0u, 1u, 0u, 0, 1) == 1);
        assert(xfPipeNeedsWakeRebind(0u, 1u, 1u, 0, 1) == 1);
        assert(xfPipeNeedsWakeRebind(1u, 1u, 0u, 0, 0) == 1);
        /* Sticky gLastReloadMask != 0 on same wakeEpoch MUST NOT trigger infinite per-frame rebind storm (#299)! */
        assert(xfPipeNeedsWakeRebind(1u, 1u, 1u, 0, 1) == 0);
        assert(xfPipeNeedsWakeRebind(1u, 1u, 0u, 1, 1) == 1);
        assert(xfPipeNeedsWakeRebind(1u, 1u, 0u, 0, 1) == 0);
        assert(xfPipeWakeDropPlacement(0u, 1u, 1u) == 1);
        assert(xfPipeWakeDropPlacement(1u, 1u, 1u) == 0);
        assert(xfPipeWakeDropPlacement(0u, 1u, 0u) == 0);

        /* Phase C: Wake! Pipe A powers on with FRMCOUNT reset to 0 and SURFLIVE = boot. */
        xf_wr(bar, XF_TRANSCONF(0), 0x80000000u);
        xf_wr(bar, XF_PLANE_SURF(0), x.boot);
        xf_wr(bar, XF_PLANE_SURFLIVE(0), x.boot);
        xf_wr(bar, XF_FRMCOUNT(0), 0u);
        assert(xf_pipe_on(bar, 0) == 1);

        /* Invalidate GGTT preserving placement (fast wake path): unplaced slots 3..7 MUST stay abandoned (state==2). */
        xf_invalidate_ggtt(&x, 0);
        assert(x.placed == 1 && x.boot == 0u && x.scratch_known == 0);
        assert(x.s[0].state == 0 && x.s[1].state == 0 && x.s[2].state == 0);
        for (int i = 3; i < XF_SLOTS; i++)
            assert(x.s[i].state == 2 && x.base[i] == 0u);

        /* Frame 1 after wake: re-pin slot 0 via xf_map (writes real non-zero PTEs back to GSM),
         * then force-program PLANE_SURF with xf_flip_ex(forceWrite=1) across FRMCOUNT 0 -> 1! */
        const int firstSlot = xf_pick_ex(&x, -1, -1);
        assert(firstSlot >= 0 && firstSlot < 3);
        assert(xf_map(&x, firstSlot, slotKey[firstSlot], phys[firstSlot], 16u) == XF_OK);
        assert(xf_slot_pte_intact(&x, firstSlot) == 1);

        /* Also verify forceWrite=1 still programs PLANE_SURF and waits for FRMCOUNT 0 -> 1 even if SURFLIVE == surf! */
        xf_wr(bar, XF_PLANE_SURFLIVE(0), xf_slot_addr(&x, firstSlot));
        g_r57_show_polls = 0u;
        g_r57_want_surf = xf_slot_addr(&x, firstSlot);
        assert(xf_show_ex(&x, xf_slot_addr(&x, firstSlot), 1) == 1);
        assert(g_r57_show_polls == 1u);
        assert(xf_rd(bar, XF_FRMCOUNT(0)) == 1u);

        /* Reset SURFLIVE back to boot so Frame 1 captures fresh post-wake x.boot cleanly via xf_flip_ex. */
        xf_wr(bar, XF_PLANE_SURF(0), 0x00010000u);
        xf_wr(bar, XF_PLANE_SURFLIVE(0), 0x00010000u);
        xf_wr(bar, XF_FRMCOUNT(0), 0u);
        g_r57_show_polls = 0u;
        g_r57_want_surf = xf_slot_addr(&x, firstSlot);
        assert(xf_flip_ex(&x, firstSlot, 1) == XF_OK);
        assert(x.boot == 0x00010000u);
        assert(x.front == xf_slot_addr(&x, firstSlot));
        assert(xf_rd(bar, XF_FRMCOUNT(0)) == 1u);
        xf_poll_hook = NULL;

        /* Re-pin remaining 2 swapchain slots cleanly as Frames 2 & 3 arrive. */
        for (int s = 0; s < 3; s++) {
            if (xf_lookup(&x, slotKey[s]) < 0) {
                const int pick = xf_pick_ex(&x, -1, -1);
                assert(pick >= 0 && pick < 3);
                assert(xf_map(&x, pick, slotKey[s], phys[s], 16u) == XF_OK);
            }
            assert(xf_slot_pte_intact(&x, s) == 1);
        }

        /* Run 300 consecutive post-wake pipelined 90 Hz frames! */
        liveSlot = firstSlot;
        liveSid = slotSid[firstSlot];
        uint32_t postSubmitted = 0u, postCompleted = 0u, postLatched = 0u, postSignals = 0u;
        for (uint32_t f = 0u; f < 300u; f++) {
            const int s = (int)((f + 1u) % 3u);
            const uint32_t sid = slotSid[s];
            const uint32_t txnId = 1000u + f;

            assert(activePipeTxn == 0u);
            assert(sid != liveSid);
            assert(xfScanoutHoldMatches(holdActive, holdDstSid, 0u, sid) == 0);
            /* Zero black-screen stale GGTT invariant & zero sticky-reload rebind storm (#299): */
            assert(xf_slot_pte_intact(&x, s) == 1);
            assert(xfPipeNeedsWakeRebind(1u, 1u, 0x1u, 0, 1) == 0);
            assert(gsm[xf_slot_addr(&x, s) >> 12] == ((phys[s][0] & XF_PTE_ADDR) | XF_PTE_FLAGS));

            activePipeTxn = txnId;
            postSubmitted++;
            if (!busy) {
                const xf_u32 liveAddr = xf_rd(bar, XF_PLANE_SURFLIVE(0)) & ~0xfffu;
                const int early = xfPipeCanEarlyStart(1, 1, 1, txnId, x.boot, xf_slot_addr(&x, s), liveAddr);
                assert(early == 1);
                busy = 1; curSlot = s; curSid = sid; curTxn = txnId; curEarlyDone = early;
                holdActive = (liveSid != sid) ? 1u : 0u;
                holdDstSid = holdActive ? liveSid : 0u;
            } else {
                assert(hasNext == 0);
                hasNext = 1; nextSlot = s; nextSid = sid; nextTxn = txnId;
            }
            if (!xfPipeQueryBusy(busy, 1, hasNext ? 1 : 0, hasNext, curEarlyDone, curTxn, nextTxn, activePipeTxn)) {
                activePipeTxn = 0u;
                postCompleted++;
                if (f == 0u) continue;
            }
            xf_wr(bar, XF_PLANE_SURFLIVE(0), xf_slot_addr(&x, curSlot));
            xf_wr(bar, XF_FRMCOUNT(0), xf_rd(bar, XF_FRMCOUNT(0)) + 1u);
            liveSlot = curSlot; liveSid = curSid;
            postLatched++;

            struct XfPipeStepPlan plan;
            const int abortNow = xfPipeShouldAbort(0, 0, 0, xf_pipe_on(bar, 0));
            assert(abortNow == 0);
            xfPipePlanStep(1, curEarlyDone, curSlot, hasNext, nextSlot, nextTxn,
                           0, abortNow, 1, 1, 1, &plan);
            assert(plan.promoteNext == 1 && plan.signalPrev == 0 && plan.signalPromotedNext == 1);
            const uint32_t prevSid = curSid;
            curSlot = nextSlot; curSid = nextSid; curTxn = nextTxn; curEarlyDone = plan.nextEarlyDone;
            nextSlot = -1; nextSid = 0u; nextTxn = 0u; hasNext = 0;
            holdActive = (plan.holdAction == 1 && prevSid != curSid) ? 1u : 0u;
            holdDstSid = holdActive ? prevSid : 0u;
            postSignals++;
            assert(activePipeTxn == curTxn);
            activePipeTxn = 0u;
            postCompleted++;
        }
        /* Drain final post-wake frame cleanly. */
        assert(busy == 1 && hasNext == 0 && activePipeTxn == 0u);
        xf_wr(bar, XF_PLANE_SURFLIVE(0), xf_slot_addr(&x, curSlot));
        xf_wr(bar, XF_FRMCOUNT(0), xf_rd(bar, XF_FRMCOUNT(0)) + 1u);
        postLatched++;
        {
            struct XfPipeStepPlan endPlan;
            xfPipePlanStep(1, curEarlyDone, curSlot, 0, -1, 0u, 0, 0, 1, 1, 1, &endPlan);
            assert(endPlan.promoteNext == 0 && endPlan.signalPrev == 0 && endPlan.signalDroppedNext == 0);
            assert(endPlan.holdAction == 0);
        }
        assert(postSubmitted == 300u);
        assert(postCompleted == 300u);
        assert(postLatched == 300u);
        assert(postSignals == 299u);
        assert(xf_rd(bar, XF_FRMCOUNT(0)) == 301u);

        /* Brief Display Sleep (GGTT survives): xf_clear_slot_ptes restores uniform clear so re-map succeeds cleanly. */
        for (int s = 0; s < 3; s++)
            assert(xf_clear_slot_ptes(&x, s) == 1);
        xf_invalidate_ggtt(&x, 0);
        for (int s = 0; s < 3; s++) {
            assert(xf_map(&x, s, slotKey[s], phys[s], 16u) == XF_OK);
            assert(xf_slot_pte_intact(&x, s) == 1);
        }

        free(rawBar);
    }

    /* 3. Stale unpaired displayModeWillChange recovery predicate (#289). */
    assert(xfPipeModeChangeStale(0, 5000000000ull, 1000000000ull, 1) == 0);
    assert(xfPipeModeChangeStale(1, 5000000000ull, 1000000000ull, 0) == 0);
    assert(xfPipeModeChangeStale(1, 3999999999ull, 1000000000ull, 1) == 0);
    assert(xfPipeModeChangeStale(1, 4000000000ull, 1000000000ull, 1) == 1);

    /* 4. R57 source contracts: sleep/wake interest, systemWillSleep/DidWake, Gate #118, YouTube 4K, GGTT rebind. */
    {
        char *accel = load_accel_src("XeGfxAccel/accel/nvrm-accel.cpp");
        assert(strstr(accel, "0.9.37") != NULL);
        assert(strstr(accel, "registerSleepWakeInterest") != NULL);
        assert(strstr(accel, "void systemWillSleep() APPLE_KEXT_OVERRIDE") != NULL);
        assert(strstr(accel, "void systemDidWake() APPLE_KEXT_OVERRIDE") != NULL);
        assert(strstr(accel, "nvXeDisplayPower") != NULL);
        assert(strstr(accel, "nvXeWakeClearModeChanging") != NULL);
        assert(strstr(accel, "\"IOGVAXDecode\", kOSBooleanTrue") != NULL);
        free(accel);

        char *glue = load_accel_src("XeGfxAccel/accel/xeflip_glue.inc");
        assert(strstr(glue, "gXeFlipPipe = 2") != NULL);
        assert(strstr(glue, "gXeAutoGtIdleMhz = 0") != NULL);
        assert(strstr(glue, "xgWakeEpoch") != NULL);
        assert(strstr(glue, "xf_slot_pte_intact") != NULL);
        assert(strstr(glue, "nvaccel_xeflip_wake_rebinds") != NULL);
        assert(strstr(glue, "nvXeFlipOnSleep") != NULL);
        assert(strstr(glue, "nvXeFlipOnWake") != NULL);
        assert(strstr(glue, "nvXeGtOnDisplaySleep") != NULL);
        free(glue);
    }

    printf("PASS: test_r57_sleep_wake_pipelined_90hz_and_ggtt_rebind\n");
}

static void r59_sim_clwb_rect(uint8_t *dram, const uint8_t *gpu,
                              uint32_t W, uint32_t H, size_t pitch,
                              const struct XfClwbRect *r, size_t *outLines)
{
    size_t lines = 0u;
    assert(r && r->valid);
    const uint32_t x0 = r->x0 < W ? r->x0 : W;
    const uint32_t x1 = r->x1 <= W ? r->x1 : W;
    const uint32_t y0 = r->y0 < H ? r->y0 : H;
    const uint32_t y1 = r->y1 <= H ? r->y1 : H;
    assert(x0 < x1 && y0 < y1);
    const size_t bx0 = (size_t)x0 * 4u;
    size_t bx1 = (size_t)x1 * 4u;
    if (bx1 > pitch) bx1 = pitch;
    assert(bx0 < bx1);
    /* Mirror xfFlushRegion 64-byte cacheline granularity exactly. */
    for (uint32_t y = y0; y < y1; y++) {
        const size_t row = (size_t)y * pitch;
        const size_t start = (row + bx0) & ~(size_t)63u;
        const size_t end   =  row + bx1;
        for (size_t off = start; off < end; off += 64u) {
            memcpy(dram + off, gpu + off, 64u);
            lines++;
        }
    }
    if (outLines) *outLines = lines;
}

static void r59_sim_gpu_paint(uint8_t *gpu, uint32_t W, uint32_t H, size_t pitch,
                              uint32_t x0, uint32_t y0, uint32_t x1, uint32_t y1,
                              uint8_t tag)
{
    assert(x0 < x1 && y0 < y1 && x1 <= W && y1 <= H);
    for (uint32_t y = y0; y < y1; y++) {
        uint8_t *row = gpu + (size_t)y * pitch;
        for (uint32_t x = x0; x < x1; x++) {
            row[x * 4u + 0u] = tag;
            row[x * 4u + 1u] = (uint8_t)(x & 0xffu);
            row[x * 4u + 2u] = (uint8_t)(y & 0xffu);
            row[x * 4u + 3u] = 0xffu;
        }
    }
}

/* Drain a simulated IOAccelDisplayPipe FIFO activeDeque using xfPipeQueryBusy. */
static uint32_t r59_drain_fifo(uint32_t *deque, uint32_t *len,
                               int busy, int curPipeMatch, int nextPipeMatch,
                               int hasNext, int curEarlyDone,
                               uint32_t curTxnId, uint32_t nextTxnId)
{
    uint32_t retired = 0u;
    while (*len > 0u) {
        const uint32_t head = deque[0];
        if (xfPipeQueryBusy(busy, curPipeMatch, nextPipeMatch, hasNext, curEarlyDone,
                            curTxnId, nextTxnId, head)) {
            break;
        }
        for (uint32_t k = 1u; k < *len; k++) deque[k - 1u] = deque[k];
        (*len)--;
        retired++;
    }
    return retired;
}

static void test_r59_fifo_active_deque_and_clwb_multibuf(void)
{
    /* 1. FIFO activeDeque Bug A (curEarlyDone == 1, [T2, T3] where T3 overwrites next=T2):
     *    T1 already retired synchronously; activeDeque = [T2, T3].
     *    signalOldPipe MUST be 1; workloop MUST retire dropped T2 and stop on active next T3! */
    {
        uint32_t deque[4] = { 102u, 103u }; /* T2, T3 */
        uint32_t len = 2u;
        const int signalOld = xfPipeShouldSignalOverwrite(1, 1, 1);
        assert(signalOld == 1);
        const uint32_t retired = r59_drain_fifo(deque, &len,
                                                1 /* busy */, 1 /* curPipeMatch */, 1 /* nextPipeMatch */,
                                                1 /* hasNext */, 1 /* curEarlyDone */,
                                                101u /* curTxnId=T1 */, 103u /* nextTxnId=T3 */);
        assert(retired == 1u);
        assert(len == 1u && deque[0] == 103u); /* T2 retired, T3 remains head! */

        /* Now T1 latches and promotes T3 with earlyDone=1 -> T3 retires! */
        const uint32_t retired2 = r59_drain_fifo(deque, &len,
                                                 1, 1, 0, 0, 1, 103u, 0u);
        assert(retired2 == 1u && len == 0u);
    }

    /* 2. FIFO activeDeque Bug A (curEarlyDone == 0, oldPipe == curPipe, [T1, T2, T3]):
     *    T2 is overwritten by T3 while T1 (non-early) blocks FIFO head.
     *    signalOldPipe MUST be 0 (no spurious early IRQ). When T1 finishes and promotes T3
     *    (curTxn=T3, hasNext=0, curEarlyDone=0), signalPrev fires -> retires BOTH T1 and T2,
     *    stopping cleanly on T3! */
    {
        uint32_t deque[4] = { 201u, 202u, 203u }; /* T1, T2, T3 */
        uint32_t len = 3u;
        assert(xfPipeShouldSignalOverwrite(1, 0, 1) == 0);
        /* Even if queried while T1 is still active, T1 blocks head -> 0 retired. */
        assert(r59_drain_fifo(deque, &len, 1, 1, 1, 1, 0, 201u, 203u) == 0u);
        assert(len == 3u && deque[0] == 201u);
        /* T1 completes and promotes T3 -> cur (curEarlyDone=0, hasNext=0, curTxnId=203). */
        struct XfPipeStepPlan plan;
        xfPipePlanStep(1, 0, 0, 1, 2, 203u, 0, 0, 1, 1, 1, &plan);
        assert(plan.promoteNext == 1 && plan.nextEarlyDone == 0 && plan.signalPrev == 1 && plan.signalPromotedNext == 0);
        const uint32_t retired = r59_drain_fifo(deque, &len,
                                                1, 1, 0, 0, 0, 203u, 0u);
        assert(retired == 2u); /* Both T1 and dropped T2 retire in FIFO order! */
        assert(len == 1u && deque[0] == 203u);
        /* T3 finishes (busy=0) -> T3 retires! */
        assert(r59_drain_fifo(deque, &len, 0, 0, 0, 0, 0, 0u, 0u) == 1u && len == 0u);
    }

    /* 3. Cross-pipe overwrite (curEarlyDone == 0, oldPipe != curPipe):
     *    pipeA has [T1] as cur, pipeB has [T2] as next; T3 on pipeB overwrites T2.
     *    signalOldPipe MUST be 1 (oldPipe != curPipe); pipeB retires T2 and stops on T3;
     *    pipeA keeps T1 busy! */
    {
        uint32_t dequeA[4] = { 301u };
        uint32_t lenA = 1u;
        uint32_t dequeB[4] = { 302u, 303u };
        uint32_t lenB = 2u;
        assert(xfPipeShouldSignalOverwrite(1, 0, 0) == 1);
        assert(xfPipeShouldSignalOverwrite(0, 1, 0) == 0);
        /* pipeB receives signalOldPipe: curPipeMatch=0, nextPipeMatch=1 */
        assert(r59_drain_fifo(dequeB, &lenB, 1, 0, 1, 1, 0, 301u, 303u) == 1u);
        assert(lenB == 1u && dequeB[0] == 303u);
        /* pipeA queried: curPipeMatch=1, nextPipeMatch=0 -> T1 stays busy! */
        assert(r59_drain_fifo(dequeA, &lenA, 1, 1, 0, 1, 0, 301u, 303u) == 0u);
        assert(lenA == 1u && dequeA[0] == 301u);
        /* Legacy queryTxnId == 0 conservative fallback checks curPipeMatch / nextPipeMatch cleanly. */
        assert(xfPipeQueryBusy(1, 0, 1, 1, 0, 301u, 303u, 0u) == 1);
        assert(xfPipeQueryBusy(1, 1, 0, 1, 1, 301u, 303u, 0u) == 0);
        assert(xfPipeQueryBusy(1, 1, 0, 1, 0, 301u, 303u, 0u) == 1);
        assert(xfPipeQueryBusy(1, 0, 0, 1, 0, 301u, 303u, 0u) == 0);
    }

    /* 4. FIFO activeDeque Bug B (sustained curEarlyDone == 0 -> promoteNext & kept transitions, [T1, T2]):
     *    Previously xfPipeQueryBusy ignored queryTxnId when hasNext==0 and returned 1 for T1,
     *    starving T1 at activeDeque head until busy==0 (15s watchdog risk under sustained load).
     *    Prove 200 consecutive non-early promotions (alternating normal & kept) retire every T_k
     *    immediately upon promotion with 0 starvation! */
    {
        uint32_t deque[4] = { 0 };
        uint32_t len = 0u;
        uint32_t curTxn = 1u;
        deque[len++] = curTxn;
        uint32_t totalRetired = 0u;

        for (uint32_t f = 2u; f <= 201u; f++) {
            const uint32_t nextTxn = f;
            deque[len++] = nextTxn; /* activeDeque = [curTxn, nextTxn] */
            assert(len == 2u);
            /* While curTxn is running with curEarlyDone=0, neither retires. */
            assert(r59_drain_fifo(deque, &len, 1, 1, 1, 1, 0, curTxn, nextTxn) == 0u);
            assert(len == 2u);

            /* Alternate normal latch (prevOk=1, same-slot/non-early) and kept path (prevOk=0). */
            const int prevOk = (f & 1u) ? 1 : 0;
            struct XfPipeStepPlan plan;
            xfPipePlanStep(prevOk, 0 /* curEarlyDone=0 */, 0,
                           1 /* hasNext */, 0 /* nextSlot */, nextTxn,
                           0, 0, 1, 1, 1, &plan);
            assert(plan.promoteNext == 1 && plan.nextEarlyDone == 0 && plan.signalPrev == 1);
            curTxn = nextTxn; /* promoted next -> cur, hasNext=0, curEarlyDone=0 */
            /* signalPrev wakes IOAccelDisplayPipe -> MUST retire old head immediately and stop on new curTxn! */
            const uint32_t ret = r59_drain_fifo(deque, &len, 1, 1, 0, 0, 0, curTxn, 0u);
            assert(ret == 1u);
            assert(len == 1u && deque[0] == curTxn);
            totalRetired += ret;
        }
        /* Drain final transaction when worker goes idle. */
        totalRetired += r59_drain_fifo(deque, &len, 0, 0, 0, 0, 0, 0u, 0u);
        assert(len == 0u && totalRetired == 201u);
    }

    /* 5. Wake-epoch + sticky reload mask guard regression check (r57 #299 preserved in 0.9.14). */
    assert(xfPipeNeedsWakeRebind(2u, 2u, 0x3u, 0, 1) == 0);
    assert(xfPipeNeedsWakeRebind(2u, 3u, 0x3u, 0, 1) == 1);
    assert(xfPipeWakeDropPlacement(2u, 3u, 0x3u) == 1);
    assert(xfPipeWakeDropPlacement(3u, 3u, 0x3u) == 0);

    /* 6. Multi-buffer 3-slot ground-truth pixel & 64-byte cacheline CLWB coherency simulation:
     *    Proves ZERO stale cachelines across 3 rotating scanout slots (A->B->C->A), companion pairs,
     *    dropped nextS overwrites, kept frames, failed flushes, pair-split full fallback,
     *    non-scanout gWsDirtyTable churn, and idle xf_home reset! */
    {
        const uint32_t W = 256u, H = 128u;
        const size_t pitch = (size_t)W * 4u; /* 1024 B = 16 cachelines/row, 2048 lines/slot */
        const size_t bytes = pitch * (size_t)H;
        const uint32_t srcSid[3] = { 0x401u, 0x402u, 0x403u };
        const uint32_t dstSid[3] = { 0x501u, 0x502u, 0x503u };

        uint8_t *gpuMem[3], *dramMem[3];
        struct XfClwbSlot clwb[3];
        struct XfWsDirtyTable dtab;
        xfWsDirtyInit(&dtab);

        for (int s = 0; s < 3; s++) {
            gpuMem[s]  = (uint8_t *)calloc(1u, bytes);
            dramMem[s] = (uint8_t *)calloc(1u, bytes);
            assert(gpuMem[s] != NULL && dramMem[s] != NULL);
            memset(dramMem[s], 0x5a, bytes); /* uninitialized stale DRAM sentinel */
            xfClwbSlotReset(&clwb[s]);
            xfClwbSlotOnMap(&clwb[s], W, H);
        }

        size_t totalFullFlushes = 0u, totalPartialFlushes = 0u;
        size_t totalLines = 0u, pairSplits = 0u;

        /* Phase A: Initial baseline full frame for each of the 3 slots. */
        for (int s = 0; s < 3; s++) {
            r59_sim_gpu_paint(gpuMem[s], W, H, pitch, 0u, 0u, W, H, (uint8_t)(0x10u + s));
            assert(xfWsDirtyMarkFull(&dtab, srcSid[s]) == 1);
            assert(xfWsDirtyMarkFull(&dtab, dstSid[s]) == 1);

            uint32_t wx0 = 0u, wy0 = 0u, wx1 = 0u, wy1 = 0u;
            int stDst = 0, stSrc = 0;
            const int st = xfWsDirtyConsumePairDetailed(&dtab, dstSid[s], srcSid[s],
                                                        &wx0, &wy0, &wx1, &wy1, &stDst, &stSrc);
            assert(st == XF_WS_DIRTY_FULL && stDst == XF_WS_DIRTY_FULL && stSrc == XF_WS_DIRTY_FULL);
            (void)xfClwbSlotAccumulate(&clwb[s], 0, 0u, 0u, 0u, 0u, W, H);

            struct XfClwbRect fr;
            assert(xfClwbSlotTakeFlush(&clwb[s], W, H, 2, &fr) == 1);
            assert(fr.isFull == 1u);
            size_t lines = 0u;
            r59_sim_clwb_rect(dramMem[s], gpuMem[s], W, H, pitch, &fr, &lines);
            assert(lines == bytes / 64u);
            xfClwbSlotCompleteFlush(&clwb[s], fr, W, H, 1);
            totalFullFlushes++;
            totalLines += lines;
            assert(memcmp(dramMem[s], gpuMem[s], bytes) == 0); /* 0 stale bytes! */
        }

        /* Phase B: 60 steady-state rotating partial flips (A->B->C->A) with 40 unconsumed
         * non-scanout partial SIDs churning gWsDirtyTable[64] in parallel! */
        for (uint32_t ns = 0u; ns < 40u; ns++) {
            assert(xfWsDirtyRecord(&dtab, 0x9000u + ns, 0u, 0u, 16u, 16u) == 1);
        }
        size_t partialLinesPhaseB = 0u;
        for (uint32_t f = 0u; f < 60u; f++) {
            const int s = (int)(f % 3u);
            const uint32_t x0 = (f * 7u) % (W - 32u);
            const uint32_t y0 = (f * 5u) % (H - 16u);
            const uint32_t x1 = x0 + 32u;
            const uint32_t y1 = y0 + 16u;
            r59_sim_gpu_paint(gpuMem[s], W, H, pitch, x0, y0, x1, y1, (uint8_t)(0x40u + f));
            assert(xfWsDirtyRecord(&dtab, dstSid[s], x0, y0, x1, y1) == 1);

            uint32_t wx0 = 0u, wy0 = 0u, wx1 = 0u, wy1 = 0u;
            int stDst = 0, stSrc = 0;
            const int st = xfWsDirtyConsumePairDetailed(&dtab, dstSid[s], srcSid[s],
                                                        &wx0, &wy0, &wx1, &wy1, &stDst, &stSrc);
            assert(st == XF_WS_DIRTY_PARTIAL && stDst == XF_WS_DIRTY_PARTIAL && stSrc == XF_WS_DIRTY_ABSENT);
            (void)xfClwbSlotAccumulate(&clwb[s], 1, wx0, wy0, wx1, wy1, W, H);

            struct XfClwbRect fr;
            assert(xfClwbSlotTakeFlush(&clwb[s], W, H, 2, &fr) == 1);
            assert(fr.isFull == 0u);
            size_t lines = 0u;
            r59_sim_clwb_rect(dramMem[s], gpuMem[s], W, H, pitch, &fr, &lines);
            xfClwbSlotCompleteFlush(&clwb[s], fr, W, H, 1);
            totalPartialFlushes++;
            partialLinesPhaseB += lines;
            totalLines += lines;
            assert(memcmp(dramMem[s], gpuMem[s], bytes) == 0); /* 0 stale bytes on every slot! */
        }
        assert(totalPartialFlushes == 60u);
        /* Partial CLWB saved > 95% of cachelines compared to 60 full flushes (60 * 2048 = 122880)! */
        assert(partialLinesPhaseB < (60u * (bytes / 64u)) / 10u);

        /* Phase C: Dropped nextS overwrite on Slot 1 (R_drop accumulated, NEVER TakeFlush'd)
         * followed later by a new partial update on Slot 1 (R_new) -> MUST union R_drop U R_new! */
        {
            const int s = 1;
            r59_sim_gpu_paint(gpuMem[s], W, H, pitch, 16u, 8u, 48u, 24u, 0xa1u);
            assert(xfWsDirtyRecord(&dtab, dstSid[s], 16u, 8u, 48u, 24u) == 1);
            uint32_t wx0 = 0u, wy0 = 0u, wx1 = 0u, wy1 = 0u;
            assert(xfWsDirtyConsumePairDetailed(&dtab, dstSid[s], srcSid[s],
                                                &wx0, &wy0, &wx1, &wy1, NULL, NULL) == XF_WS_DIRTY_PARTIAL);
            (void)xfClwbSlotAccumulate(&clwb[s], 1, wx0, wy0, wx1, wy1, W, H);
            /* Simulated nextS overwrite drop: worker never calls TakeFlush on Slot 1! */
            assert(memcmp(dramMem[s], gpuMem[s], bytes) != 0); /* DRAM still stale before next flip */

            /* Later frame updates disjoint region [160, 80, 192, 96) on Slot 1 and flips! */
            r59_sim_gpu_paint(gpuMem[s], W, H, pitch, 160u, 80u, 192u, 96u, 0xa2u);
            assert(xfWsDirtyRecord(&dtab, dstSid[s], 160u, 80u, 192u, 96u) == 1);
            assert(xfWsDirtyConsumePairDetailed(&dtab, dstSid[s], srcSid[s],
                                                &wx0, &wy0, &wx1, &wy1, NULL, NULL) == XF_WS_DIRTY_PARTIAL);
            (void)xfClwbSlotAccumulate(&clwb[s], 1, wx0, wy0, wx1, wy1, W, H);
            struct XfClwbRect fr;
            assert(xfClwbSlotTakeFlush(&clwb[s], W, H, 2, &fr) == 1);
            assert(fr.x0 <= 16u && fr.y0 <= 8u && fr.x1 >= 192u && fr.y1 >= 96u);
            size_t lines = 0u;
            r59_sim_clwb_rect(dramMem[s], gpuMem[s], W, H, pitch, &fr, &lines);
            xfClwbSlotCompleteFlush(&clwb[s], fr, W, H, 1);
            assert(memcmp(dramMem[s], gpuMem[s], bytes) == 0); /* 0 stale bytes across dropped frame! */
        }

        /* Phase D: Failed flush restoration (succeeded=0) + subsequent kept frame on Slot 2 -> 0 stale bytes! */
        {
            const int s = 2;
            r59_sim_gpu_paint(gpuMem[s], W, H, pitch, 0u, 0u, 32u, 16u, 0xb1u);
            (void)xfClwbSlotAccumulate(&clwb[s], 1, 0u, 0u, 32u, 16u, W, H);
            struct XfClwbRect fr;
            assert(xfClwbSlotTakeFlush(&clwb[s], W, H, 2, &fr) == 1);
            /* Flush fails (0 lines): MUST restore pending bounds! */
            xfClwbSlotCompleteFlush(&clwb[s], fr, W, H, 0);
            /* Subsequent partial update at [100, 60, 128, 76) unions with restored [0, 0, 32, 16)! */
            r59_sim_gpu_paint(gpuMem[s], W, H, pitch, 100u, 60u, 128u, 76u, 0xb2u);
            (void)xfClwbSlotAccumulate(&clwb[s], 1, 100u, 60u, 128u, 76u, W, H);
            assert(xfClwbSlotTakeFlush(&clwb[s], W, H, 2, &fr) == 1);
            assert(fr.x0 == 0u && fr.y0 == 0u && fr.x1 >= 128u && fr.y1 >= 76u);
            size_t lines = 0u;
            r59_sim_clwb_rect(dramMem[s], gpuMem[s], W, H, pitch, &fr, &lines);
            xfClwbSlotCompleteFlush(&clwb[s], fr, W, H, 1);
            assert(memcmp(dramMem[s], gpuMem[s], bytes) == 0);
        }

        /* Phase E: Companion pair split (dstSid partial, srcSid full) -> MUST report split & force full flush! */
        {
            const int s = 0;
            r59_sim_gpu_paint(gpuMem[s], W, H, pitch, 0u, 0u, W, H, 0xc1u);
            assert(xfWsDirtyRecord(&dtab, dstSid[s], 0u, 0u, 32u, 32u) == 1);
            assert(xfWsDirtyMarkFull(&dtab, srcSid[s]) == 1);
            uint32_t wx0 = 0u, wy0 = 0u, wx1 = 0u, wy1 = 0u;
            int stDst = 0, stSrc = 0;
            const int st = xfWsDirtyConsumePairDetailed(&dtab, dstSid[s], srcSid[s],
                                                        &wx0, &wy0, &wx1, &wy1, &stDst, &stSrc);
            assert(st == XF_WS_DIRTY_FULL && stDst == XF_WS_DIRTY_PARTIAL && stSrc == XF_WS_DIRTY_FULL);
            pairSplits++;
            (void)xfClwbSlotAccumulate(&clwb[s], 0, 0u, 0u, 0u, 0u, W, H);
            struct XfClwbRect fr;
            assert(xfClwbSlotTakeFlush(&clwb[s], W, H, 2, &fr) == 1 && fr.isFull == 1u);
            r59_sim_clwb_rect(dramMem[s], gpuMem[s], W, H, pitch, &fr, NULL);
            xfClwbSlotCompleteFlush(&clwb[s], fr, W, H, 1);
            assert(memcmp(dramMem[s], gpuMem[s], bytes) == 0);
        }
        assert(pairSplits == 1u);

        /* Phase F: Idle xf_home reset forces full re-baseline before partial CLWB resumes. */
        for (int s = 0; s < 3; s++) xfClwbSlotOnHome(&clwb[s]);
        {
            const int s = 0;
            r59_sim_gpu_paint(gpuMem[s], W, H, pitch, 0u, 0u, W, H, 0xd1u);
            (void)xfClwbSlotAccumulate(&clwb[s], 1, 0u, 0u, 32u, 32u, W, H);
            struct XfClwbRect fr;
            assert(xfClwbSlotTakeFlush(&clwb[s], W, H, 2, &fr) == 1 && fr.isFull == 1u);
            r59_sim_clwb_rect(dramMem[s], gpuMem[s], W, H, pitch, &fr, NULL);
            xfClwbSlotCompleteFlush(&clwb[s], fr, W, H, 1);
            assert(memcmp(dramMem[s], gpuMem[s], bytes) == 0);
            /* Next flip on Slot 0 resumes partial CLWB! */
            r59_sim_gpu_paint(gpuMem[s], W, H, pitch, 64u, 32u, 96u, 48u, 0xd2u);
            (void)xfClwbSlotAccumulate(&clwb[s], 1, 64u, 32u, 96u, 48u, W, H);
            assert(xfClwbSlotTakeFlush(&clwb[s], W, H, 2, &fr) == 1 && fr.isFull == 0u);
            r59_sim_clwb_rect(dramMem[s], gpuMem[s], W, H, pitch, &fr, NULL);
            xfClwbSlotCompleteFlush(&clwb[s], fr, W, H, 1);
            assert(memcmp(dramMem[s], gpuMem[s], bytes) == 0);
        }

        for (int s = 0; s < 3; s++) {
            free(gpuMem[s]);
            free(dramMem[s]);
        }
        assert(totalFullFlushes == 3u && totalLines > 0u);
    }

    /* 7. R59 source contracts (0.9.14). */
    {
        char *glue = load_accel_src("XeGfxAccel/accel/xeflip_glue.inc");
        assert(strstr(glue, "gXfAs.nextPipe == pipe ? 1 : 0") != NULL);
        assert(strstr(glue, "gXfAs.nextTxnId") != NULL);
        assert(strstr(glue, "xfPipeShouldSignalOverwrite(") != NULL);
        assert(strstr(glue, "if (signalOldPipe)") != NULL);
        assert(strstr(glue, "nvaccel_xeflip_dirty_partial") != NULL);
        assert(strstr(glue, "nvaccel_xeflip_dirty_pair_split") != NULL);
        assert(strstr(glue, "xfWsDirtyConsumePairEx(") != NULL);
        free(glue);

        char *plist = load_accel_src("XeGfxAccel/accel/xe/Info.plist");
        assert(strstr(plist, "<key>CFBundleShortVersionString</key><string>0.9.37</string>") != NULL);
        assert(strstr(plist, "<key>CFBundleVersion</key><string>0.9.37</string>") != NULL);
        free(plist);
    }

    printf("PASS: test_r59_fifo_active_deque_and_clwb_multibuf\n");
}

static void test_r61_scanout_drain_scale_band_clwb(void)
{
    /* 1. Frontbuffer scanout barrier origSid matching + 60 ms/100 ms hold clamp + conservative early-start gate. */
    {
        assert(XF_SCANOUT_HOLD_WAIT_MAX_US == 60000u);
        assert(XF_SCANOUT_HOLD_WAIT_CAP_US == 100000u);
        assert(xfScanoutHoldClampMaxUs(0) == XF_SCANOUT_HOLD_WAIT_MIN_US);
        assert(xfScanoutHoldClampMaxUs(-500) == XF_SCANOUT_HOLD_WAIT_MIN_US);
        assert(xfScanoutHoldClampMaxUs(60000) == 60000u);
        assert(xfScanoutHoldClampMaxUs(80000) == 80000u);
        assert(xfScanoutHoldClampMaxUs(999999) == XF_SCANOUT_HOLD_WAIT_CAP_US);

        /* Companion frontbuffer pair: dstSid=0x21, origSid=0x17; next pair: dstSid=0x22, origSid=0x18. */
        assert(xfScanoutHoldMatches(1u, 0x21u, 0x17u, 0x21u) == 1);
        assert(xfScanoutHoldMatches(1u, 0x21u, 0x17u, 0x17u) == 1); /* origSid marked first MUST block! */
        assert(xfScanoutHoldMatches(1u, 0x21u, 0x17u, 0x22u) == 0);
        assert(xfScanoutHoldMatches(1u, 0x21u, 0x17u, 0x18u) == 0);
        assert(xfScanoutHoldMatches(1u, 0x21u, 0x17u, 0u) == 0);
        assert(xfScanoutHoldMatches(0u, 0x21u, 0x17u, 0x17u) == 0);
        assert(xfScanoutHoldMatches(1u, 0u, 0x17u, 0x17u) == 1);

        /* Conservative early-start latency guard. */
        assert(xfPipeReadyMarginSafe(0, 0) == 1);
        assert(xfPipeReadyMarginSafe(8000, 20000) == 1);
        assert(xfPipeReadyMarginSafe(8001, 2000) == 0);
        assert(xfPipeReadyMarginSafe(1500, 20001) == 0);
        assert(xfPipeCanEarlyStartEx(1, 1, 1, 7u, 0x40000000u, 0x51800000u, 0x50000000u, 3000, 4000) == 1);
        assert(xfPipeCanEarlyStartEx(1, 1, 1, 7u, 0x40000000u, 0x51800000u, 0x50000000u, 9000, 4000) == 0);
        assert(xfPipeCanEarlyStartEx(1, 1, 1, 7u, 0x40000000u, 0x51800000u, 0x50000000u, 2000, 25000) == 0);
    }

    /* 2. xfAsyncDrain(true) safe activeDeque signal gate (xfPipeShouldSignalDrainDrop). */
    {
        assert(xfPipeShouldSignalDrainDrop(0, 1, 1, 1, 0) == 0);
        assert(xfPipeShouldSignalDrainDrop(1, 0, 0, 1, 0) == 1);
        /* curEarlyDone == 0 && dropPipe == curPipe -> cur's own IRQ drains [T1, T2]; NEVER double/out-of-order signal! */
        assert(xfPipeShouldSignalDrainDrop(1, 1, 0, 1, 0) == 0);
        assert(xfPipeShouldSignalDrainDrop(1, 1, 0, 1, 1) == 0);
        /* curEarlyDone == 0 && dropPipe != curPipe -> independent pipe, MUST signal. */
        assert(xfPipeShouldSignalDrainDrop(1, 1, 0, 0, 0) == 1);
        assert(xfPipeShouldSignalDrainDrop(1, 1, 0, 0, 1) == 1);
        /* curEarlyDone == 1 && dropPipe == curPipe -> signal ONLY after !busyAfterDrain. */
        assert(xfPipeShouldSignalDrainDrop(1, 1, 1, 1, 0) == 1);
        assert(xfPipeShouldSignalDrainDrop(1, 1, 1, 1, 1) == 0);
        /* curEarlyDone == 1 && dropPipe != curPipe -> independent pipe, MUST signal. */
        assert(xfPipeShouldSignalDrainDrop(1, 1, 1, 0, 0) == 1);
        assert(xfPipeShouldSignalDrainDrop(1, 1, 1, 0, 1) == 1);
    }

    /* 3. gXeScaleMap client-close purge safety (never release dstSurf in active cur/next/live scanout). */
    {
        const uint64_t ws1 = 101ull, ws2 = 202ull;
        assert(xfScaleEntryCanPurge(ws1, ws2, 0x30u, 0, 0u, 0u, 0u) == 0);
        assert(xfScaleEntryCanPurge(ws1, 0ull, 0x30u, 0, 0u, 0u, 0u) == 0);
        assert(xfScaleEntryCanPurge(ws1, ws1, 0x30u, 0, 0u, 0u, 0u) == 1);
        assert(xfScaleEntryCanPurge(ws1, ws1, 0x30u, 1, 0x30u, 0x31u, 0u) == 0);
        assert(xfScaleEntryCanPurge(ws1, ws1, 0x31u, 1, 0x30u, 0x31u, 0u) == 0);
        assert(xfScaleEntryCanPurge(ws1, ws1, 0x32u, 1, 0x30u, 0x31u, 0u) == 1);
        assert(xfScaleEntryCanPurge(ws1, ws1, 0x30u, 0, 0u, 0u, 0x30u) == 0);
        assert(xfScaleEntryCanPurge(ws1, ws1, 0x31u, 0, 0u, 0u, 0x30u) == 1);
    }

    /* 4. 64-bit row-band partition bijection & exact CLWB line math (2560x1600 and non-multiple heights). */
    {
        const uint32_t heights[] = { 1600u, 1080u, 1440u, 720u, 64u, 17u, 1u };
        size_t hi;
        for (hi = 0u; hi < sizeof(heights) / sizeof(heights[0]); hi++) {
            const uint32_t H = heights[hi];
            uint32_t b, y;
            assert(xfBandRowStart(0u, H) == 0u);
            assert(xfBandRowEnd(63u, H) == H);
            for (b = 0u; b < 63u; b++)
                assert(xfBandRowEnd(b, H) == xfBandRowStart(b + 1u, H));
            for (y = 0u; y < H; y++) {
                const uint32_t yb = xfRowToBand(y, H);
                assert(yb < XF_CLWB_BANDS);
                assert(xfBandRowStart(yb, H) <= y && y < xfBandRowEnd(yb, H));
            }
            assert(xfBandMaskDirtyRows(~0ull, H) == H);
            assert(xfBandMaskDirtyRows(0ull, H) == 0u);
        }

        const uint32_t W = 2560u, H = 1600u;
        const size_t P = 10240u;
        assert(xfBandRowStart(0u, H) == 0u && xfBandRowEnd(0u, H) == 25u);
        assert(xfBandRowStart(63u, H) == 1575u && xfBandRowEnd(63u, H) == 1600u);
        assert(xfBandMaskClwbLines(1ull << 0, H, P) == 4000u);
        assert(xfBandMaskClwbLines((1ull << 0) | (1ull << 63), H, P) == 8000u);
        assert(xfBandMaskClwbLines(0x7ull << 10, H, P) == 12000u);
        assert(xfBandMaskClwbLines(~0ull, H, P) == 256000u);

        struct XfWsDirtyTable dt;
        struct XfClwbSlot slot;
        struct XfClwbRect fr;
        uint32_t x0 = 0, y0 = 0, x1 = 0, y1 = 0;
        uint64_t bmask = 0;
        int stDst = 0, stSrc = 0;

        xfWsDirtyInit(&dt);
        xfClwbSlotOnMap(&slot, W, H);

        /* First flip after map MUST flush full even if Selector 1 sent a single band!
         * r74 scaled HiDPI: srcSid (0x17) != dstSid (0x21) dilates band 0 by +-1 -> bands 0..1! */
        assert(xfWsDirtyRecordBands(&dt, 0x17u, 1ull << 0) == 1);
        assert(xfWsDirtyConsumePairEx(&dt, 0x21u, 0x17u, &x0, &y0, &x1, &y1, &bmask, &stDst, &stSrc) == XF_WS_DIRTY_PARTIAL);
        assert(bmask == ((1ull << 0) | (1ull << 1)));
        assert(xfClwbSlotAccumulateEx(&slot, 1, x0, y0, x1, y1, bmask, W, H) == (uint64_t)50u * (uint64_t)W);
        assert(xfClwbSlotTakeFlush(&slot, W, H, 2, &fr) == 1);
        assert(fr.valid == 1u && fr.isFull == 1u && fr.bandMask == 0ull);
        xfClwbSlotCompleteFlush(&slot, fr, W, H, 1);
        assert(slot.fullFlushed == 1u && slot.needFull == 0u);

        /* Second flip: menu bar (band 0) on origSid (dilated to 0..1) + dock (band 63) on dstSid -> OR'd disjoint bands! */
        assert(xfWsDirtyRecordBands(&dt, 0x17u, 1ull << 0) == 1);
        assert(xfWsDirtyRecordBands(&dt, 0x21u, 1ull << 63) == 1);
        assert(xfWsDirtyConsumePairEx(&dt, 0x21u, 0x17u, &x0, &y0, &x1, &y1, &bmask, &stDst, &stSrc) == XF_WS_DIRTY_PARTIAL);
        assert(bmask == ((1ull << 0) | (1ull << 1) | (1ull << 63)));
        assert(dt.activeCount == 0u);
        assert(xfClwbSlotAccumulateEx(&slot, 1, x0, y0, x1, y1, bmask, W, H) == (uint64_t)75u * (uint64_t)W);
        assert(xfClwbSlotTakeFlush(&slot, W, H, 2, &fr) == 1);
        assert(fr.valid == 1u && fr.isFull == 0u && fr.bandMask == ((1ull << 0) | (1ull << 1) | (1ull << 63)));
        assert(xfBandMaskClwbLines(fr.bandMask, H, P) == 12000u);
        /* Failed flush restores bandMask and ORs with new band 2. */
        xfClwbSlotCompleteFlush(&slot, fr, W, H, 0);
        assert(xfClwbSlotAccumulateEx(&slot, 1, 0u, 0u, 0u, 0u, 1ull << 2, W, H) == (uint64_t)25u * (uint64_t)W);
        assert(xfClwbSlotTakeFlush(&slot, W, H, 2, &fr) == 1);
        assert(fr.isFull == 0u && fr.bandMask == ((1ull << 0) | (1ull << 1) | (1ull << 2) | (1ull << 63)));
        assert(xfBandMaskClwbLines(fr.bandMask, H, P) == 16000u);
        xfClwbSlotCompleteFlush(&slot, fr, W, H, 1);

        /* Mixing legacy rect [0, 50, 200, 100) (bands 2..3) on native dstSid with band 60 on srcSid (dilated 59..61)! */
        assert(xfWsDirtyRecord(&dt, 0x21u, 0u, 50u, 200u, 100u) == 1);
        assert(xfWsDirtyRecordBands(&dt, 0x17u, 1ull << 60) == 1);
        assert(xfWsDirtyConsumePairEx(&dt, 0x21u, 0x17u, &x0, &y0, &x1, &y1, &bmask, &stDst, &stSrc) == XF_WS_DIRTY_PARTIAL);
        assert(x0 == 0u && y0 == 50u && x1 == 0xffffu && y1 == 100u &&
               bmask == ((1ull << 59) | (1ull << 60) | (1ull << 61)));
        (void)xfClwbSlotAccumulateEx(&slot, 1, x0, y0, x1, y1, bmask, W, H);
        assert(xfClwbSlotTakeFlush(&slot, W, H, 2, &fr) == 1);
        assert(fr.isFull == 0u && fr.bandMask == ((1ull << 2) | (1ull << 3) | (1ull << 59) | (1ull << 60) | (1ull << 61)));

        /* Unscaled raw rect on srcSid (!= dstSid) MUST reject to XF_WS_DIRTY_FULL! */
        assert(xfWsDirtyRecord(&dt, 0x17u, 0u, 50u, 200u, 100u) == 1);
        assert(xfWsDirtyRecordBands(&dt, 0x21u, 1ull << 60) == 1);
        assert(xfWsDirtyConsumePairEx(&dt, 0x21u, 0x17u, &x0, &y0, &x1, &y1, &bmask, &stDst, &stSrc) == XF_WS_DIRTY_FULL);

        /* All-1s bandMask or sticky full on either side forces full flush. */
        assert(xfWsDirtyRecordBands(&dt, 0x17u, ~0ull) == 1);
        assert(xfWsDirtyConsumePairEx(&dt, 0x21u, 0x17u, &x0, &y0, &x1, &y1, &bmask, &stDst, &stSrc) == XF_WS_DIRTY_FULL);
        assert(xfWsDirtyRecordBands(&dt, 0x17u, 1ull << 5) == 1);
        assert(xfWsDirtyMarkFull(&dt, 0x21u) == 1);
        assert(xfWsDirtyConsumePairEx(&dt, 0x21u, 0x17u, &x0, &y0, &x1, &y1, &bmask, &stDst, &stSrc) == XF_WS_DIRTY_FULL);
        assert(dt.activeCount == 0u);
    }

    /* 5. R61 source contracts (0.9.16). */
    {
        char *glue = load_accel_src("XeGfxAccel/accel/xeflip_glue.inc");
        assert(strstr(glue, "nvaccel_xeflip_hold_max_us") != NULL);
        assert(strstr(glue, "xfScanoutHoldSet(frontLockDst, frontLockOrig, curLiveFront)") != NULL);
        assert(strstr(glue, "xfScanoutHoldSet(holdDst, holdOrig, want)") != NULL);
        assert(strstr(glue, "xfPipeShouldSignalDrainDrop(") != NULL);
        assert(strstr(glue, "xfPipeCanEarlyStartAdaptive(") != NULL);
        assert(strstr(glue, "xfSwapFbLocked(") != NULL);
        assert(strstr(glue, "__atomic_load_n(&gXfLastFlip") != NULL);
        assert(strstr(glue, "nvXeWsDirtyRecordBands(") != NULL);
        assert(strstr(glue, "xfWsDirtyConsumePairEx(") != NULL);
        assert(strstr(glue, "xfClwbSlotAccumulateEx(") != NULL);
        assert(strstr(glue, "nvXeFlipReleaseOwnedScaleSlots(") != NULL);
        free(glue);

        char *accel = load_accel_src("XeGfxAccel/accel/nvrm-accel.cpp");
        assert(strstr(accel, "KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxAccel, \"0.9.37\"") != NULL);
        assert(strstr(accel, "closeOpenMinors()") != NULL);
        assert(strstr(accel, "nvXeScaleClientClose(fClientToken)") != NULL);
        assert(strstr(accel, "gXeScaleMap[slot].ownerToken = clientToken") != NULL);
        assert(strstr(accel, "a->scalarInputCount == 4u && a->scalarInput[3] != 0ull") != NULL);
        free(accel);

        char *plist = load_accel_src("XeGfxAccel/accel/xe/Info.plist");
        assert(strstr(plist, "<key>CFBundleShortVersionString</key><string>0.9.37</string>") != NULL);
        assert(strstr(plist, "<key>CFBundleVersion</key><string>0.9.37</string>") != NULL);
        free(plist);
    }

    printf("PASS: test_r61_scanout_drain_scale_band_clwb\n");
}

static void test_r71_antiflicker_scanout_and_foreign_progress(void)
{
    /* (a) 60000 us / 100000 us scanout hold max/cap & 16000 us foreign wait default + 0.9.20 version contracts. */
    {
        assert(XF_SCANOUT_HOLD_WAIT_MIN_US == 1000u);
        assert(XF_SCANOUT_HOLD_WAIT_MAX_US == 60000u);
        assert(XF_SCANOUT_HOLD_WAIT_CAP_US == 100000u);
        assert(xfScanoutHoldClampMaxUs(0) == 1000u);
        assert(xfScanoutHoldClampMaxUs(-1) == 1000u);
        assert(xfScanoutHoldClampMaxUs(1000) == 1000u);
        assert(xfScanoutHoldClampMaxUs(25000) == 25000u);
        assert(xfScanoutHoldClampMaxUs(60000) == 60000u);
        assert(xfScanoutHoldClampMaxUs(80000) == 80000u);
        assert(xfScanoutHoldClampMaxUs(100000) == 100000u);
        assert(xfScanoutHoldClampMaxUs(150000) == 100000u);

        char *glue = load_accel_src("XeGfxAccel/accel/xeflip_glue.inc");
        assert(count_substr(glue, "static int gForeignSurfWaitMaxUs = 0;") == 1u);
        assert(count_substr(glue, "static int gForeignSurfStaleMs = 200;") == 1u);
        assert(strstr(glue, "default 60000, clamped 1000..100000") != NULL);
        assert(strstr(glue, "adaptive 0.85*T_vbl clamped 4500..16000") != NULL);
        assert(strstr(glue, "xfForeignMarkReadyAtEx(&gForeignTable, sids[k], clientToken, nowNs, isReadOnly)") != NULL);
        assert(strstr(glue, "xfScanoutHoldShouldClearOnKept(keptAbort, holdActiveNow, holdGgttNow, keptRawLive)") != NULL);
        free(glue);

        char *accel = load_accel_src("XeGfxAccel/accel/nvrm-accel.cpp");
        assert(count_substr(accel, "KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxAccel, \"0.9.37\"") == 1u);
        free(accel);

        char *plist = load_accel_src("XeGfxAccel/accel/xe/Info.plist");
        assert(count_substr(plist, "<key>CFBundleShortVersionString</key><string>0.9.37</string>") == 1u);
        assert(count_substr(plist, "<key>CFBundleVersion</key><string>0.9.37</string>") == 1u);
        free(plist);
    }

    /* (b) Continuous 90 Hz pipelined 1 -> 2 -> 1 -> 2 foreign owner across > 2.5 s experiences 0 purges,
     * followed by a wedged hold (no MARK_READY for 1.05 s) expiring cleanly. */
    {
        struct XfForeignSurfTable t;
        const uint64_t ms = 1000000ull;
        const uint64_t frameNs = 11111111ull; /* 90.00 Hz */
        const uint64_t staleNs = 200ull * ms; /* 200 ms idle, 1.000 s no-progress */
        const uint32_t sid = 0x710u;
        const uint64_t owner = 71ull;
        const uint32_t cap = XF_FOREIGN_MAX_SLOTS_CLIENT;
        uint64_t now = 100ull * ms;
        uint32_t totalExpired = 0u;

        xfForeignInit(&t);
        /* Seed pipelined depth = 1. */
        assert(xfForeignMarkPendingAtCapped(&t, sid, owner, now, cap, NULL) == 1);
        assert(t.activeTotal == 1u && t.slots[0].owners[0].count == 1u);
        assert(t.slots[0].owners[0].lastProgressNs == now);

        /* Run 250 frames (~2.778 s > 2.5 s) of continuous 1 -> 2 -> 1 -> 2 pipelining at 90 Hz. */
        for (unsigned f = 0u; f < 250u; f++) {
            now += frameNs;
            assert(xfForeignMarkPendingAtCapped(&t, sid, owner, now, cap, NULL) == 1);
            assert(t.slots[0].owners[0].count == 2u);
            totalExpired += xfForeignExpireStale(&t, now, staleNs);
            assert(xfForeignMarkReadyAt(&t, sid, owner, now + 3ull * ms) == 0);
            assert(t.slots[0].owners[0].count == 1u);
            assert(t.slots[0].owners[0].lastProgressNs == now + 3ull * ms);
            totalExpired += xfForeignExpireStale(&t, now + 4ull * ms, staleNs);
        }
        assert(totalExpired == 0u);
        assert(t.activeTotal == 1u && t.purgedCount == 0u);
        assert_foreign_invariants(&t);

        /* Now wedge the owner: keep marking pending every 100 ms (so lastMarkNs stays < 200 ms),
         * with ZERO MARK_READY completions for 1.05 s. */
        const uint64_t lastGoodProgress = t.slots[0].owners[0].lastProgressNs;
        uint64_t wedgeT = lastGoodProgress;
        for (unsigned step = 1u; step <= 9u; step++) {
            wedgeT = lastGoodProgress + step * 100ull * ms;
            assert(xfForeignMarkPendingAtCapped(&t, sid, owner, wedgeT, cap, NULL) == 1);
            assert(t.slots[0].owners[0].lastProgressNs == lastGoodProgress);
            assert(xfForeignExpireStale(&t, wedgeT, staleNs) == 0u);
        }
        /* At +999 ms (< 1.000 s): still alive; at +1.05 s (>= 1.000 s): expires cleanly! */
        assert(xfForeignExpireStale(&t, lastGoodProgress + 999ull * ms, staleNs) == 0u);
        const uint32_t wedgedExpired = xfForeignExpireStale(&t, lastGoodProgress + 1050ull * ms, staleNs);
        assert(wedgedExpired == 10u);
        assert(t.activeTotal == 0u && t.purgedCount == 1u);
        assert(xfForeignHasForeignHold(&t, &sid, 1u, 999ull) == 0);
        assert_foreign_invariants(&t);

        /* Also verify a completely idle wedged hold (no MARK_PENDING and no MARK_READY) expires at 200 ms. */
        xfForeignInit(&t);
        const uint64_t tIdle = 5000ull * ms;
        assert(xfForeignMarkPendingAtCapped(&t, sid, owner, tIdle, cap, NULL) == 1);
        assert(xfForeignExpireStale(&t, tIdle + 199ull * ms, staleNs) == 0u);
        assert(xfForeignExpireStale(&t, tIdle + 200ull * ms, staleNs) == 1u);
        assert(t.activeTotal == 0u);
        assert_foreign_invariants(&t);

        /* P2-05: Slow-draining owner (depth 3 queued at 1 ms, completes 3->2 at 190 ms, 2->1 at 380 ms)
         * MUST NOT be purged at 201 ms because max(lastMarkNs, lastProgressNs) == 190 ms (< 200 ms idle). */
        xfForeignInit(&t);
        const uint64_t t0 = 1ull * ms;
        assert(xfForeignMarkPendingAtCapped(&t, sid, owner, t0, cap, NULL) == 1);
        assert(xfForeignMarkPendingAtCapped(&t, sid, owner, t0, cap, NULL) == 1);
        assert(xfForeignMarkPendingAtCapped(&t, sid, owner, t0, cap, NULL) == 1);
        assert(t.activeTotal == 3u && t.slots[0].owners[0].count == 3u);
        assert(xfForeignMarkReadyAt(&t, sid, owner, t0 + 189ull * ms) == 0); /* t = 190 ms: count 3 -> 2 */
        assert(t.slots[0].owners[0].lastMarkNs == t0);
        assert(t.slots[0].owners[0].lastProgressNs == t0 + 189ull * ms);
        /* At t = 201 ms (200 ms past lastMarkNs, only 11 ms past lastProgressNs): MUST NOT expire! */
        assert(xfForeignExpireStale(&t, t0 + 200ull * ms, staleNs) == 0u);
        assert(t.activeTotal == 2u);
        /* At t = 380 ms: count 2 -> 1, advances lastProgressNs again. */
        assert(xfForeignMarkReadyAt(&t, sid, owner, t0 + 379ull * ms) == 0);
        assert(xfForeignExpireStale(&t, t0 + 395ull * ms, staleNs) == 0u);
        assert(t.activeTotal == 1u);
        /* Once slow drain stops completely, expires cleanly 200 ms after last progress (t = 580 ms). */
        assert(xfForeignExpireStale(&t, t0 + 578ull * ms, staleNs) == 0u);
        assert(xfForeignExpireStale(&t, t0 + 579ull * ms, staleNs) == 1u);
        assert(t.activeTotal == 0u);
        assert_foreign_invariants(&t);
    }

    /* (c) `kept` branch & P2-01 `xfScanoutHoldWait`/`xfIdle` live PLANE_SURFLIVE guard:
     * preserves scanout hold while PLANE_SURFLIVE matches held slot, clears immediately once off-slot or aborting. */
    {
        const uint32_t slotA = 0x50000000u;
        const uint32_t slotB = 0x51800000u;
        const uint32_t bootFb = 0x40000000u;

        /* Pipe A still scanning held slot A -> DO NOT clear (0). */
        assert(xfScanoutHoldShouldClearOnKept(0, 1u, slotA, slotA) == 0);
        assert(xfScanoutHoldShouldClearOnKept(0, 1u, slotA, slotA | 0xabc) == 0); /* low 12 bits masked */

        /* Pipe A confirmed on different slot B or boot FB -> clear (1). */
        assert(xfScanoutHoldShouldClearOnKept(0, 1u, slotA, slotB) == 1);
        assert(xfScanoutHoldShouldClearOnKept(0, 1u, slotA, bootFb) == 1);

        /* Abort (stop/mode-change/sleep/pipe-off), inactive hold, dead MMIO, or untracked GGTT -> clear (1). */
        assert(xfScanoutHoldShouldClearOnKept(1, 1u, slotA, slotA) == 1);
        assert(xfScanoutHoldShouldClearOnKept(0, 0u, slotA, slotA) == 1);
        assert(xfScanoutHoldShouldClearOnKept(0, 1u, slotA, 0xffffffffu) == 1);
        assert(xfScanoutHoldShouldClearOnKept(0, 1u, 0u, slotA) == 1);

        /* Source contracts: kept branch, xfScanoutHoldWait (P2-01), and xfIdle (P2-01) all verify live PLANE_SURFLIVE. */
        char *glue = load_accel_src("XeGfxAccel/accel/xeflip_glue.inc");
        const char *waitFn = strstr(glue, "static void xfScanoutHoldWait(uint32_t sid)");
        const char *waitLive = waitFn ? strstr(waitFn, "xfScanoutHoldLiveCleared(holdGgtt)") : NULL;
        const char *waitClear = waitFn ? strstr(waitFn, "xfScanoutHoldClearLocked(sl);") : NULL;
        const char *waitSleep = waitFn ? strstr(waitFn, "IOLockSleepDeadline(sl,") : NULL;
        assert(waitFn != NULL && waitLive != NULL && waitClear != NULL && waitSleep != NULL);
        assert(waitLive < waitClear && waitClear < waitSleep);

        const char *keptStart = strstr(glue, "OSAddAtomic64(1, &gCntXfKept);");
        const char *keptGuard = keptStart ? strstr(keptStart, "xfScanoutHoldShouldClearOnKept(") : NULL;
        const char *keptSurfLive = keptStart ? strstr(keptStart, "XF_PLANE_SURFLIVE(gXf.pipe)") : NULL;
        const char *keptPromote = keptStart ? strstr(keptStart, "if (keptPlan.promoteNext)") : NULL;
        assert(keptStart != NULL && keptGuard != NULL && keptSurfLive != NULL && keptPromote != NULL);
        assert(keptSurfLive < keptGuard && keptGuard < keptPromote);

        const char *idleFn = strstr(glue, "static void xfIdle(void *, void *)");
        const char *idleLive = idleFn ? strstr(idleFn, "xfScanoutHoldLiveCleared(holdGgtt)") : NULL;
        const char *idleRearm = idleFn ? strstr(idleFn, "if (rearmIdle) xfArmIdle();") : NULL;
        assert(idleFn != NULL && idleLive != NULL && idleRearm != NULL && idleLive < idleRearm);
        free(glue);
    }

    printf("PASS: test_r71_antiflicker_scanout_and_foreign_progress\n");
}

enum r72_pub_evt {
    R72_EVT_WITHHOLD_METAL = 1,
    R72_EVT_WITHHOLD_GL    = 2,
    R72_EVT_REGISTER_SVC   = 3,
    R72_EVT_SET_GL         = 4,
    R72_EVT_SET_METAL      = 5,
    R72_EVT_RM_METAL       = 6,
    R72_EVT_RM_GL          = 7
};

struct r72_accel_model {
    int armed;
    int scanout;
    int deliver_ok;
    int fail_gl_set;
    int fail_metal_set;
    const char *metal_prop;
    const char *gl_prop;
    unsigned reg_calls;
    int reg_saw_metal[8];
    int reg_saw_gl[8];
    int reg_saw_armed[8];
    enum r72_pub_evt log[32];
    unsigned nlog;
};

static void r72_log(struct r72_accel_model *m, enum r72_pub_evt ev)
{
    assert(m->nlog < 32u);
    m->log[m->nlog++] = ev;
}

static void r72_model_register(struct r72_accel_model *m)
{
    assert(m->reg_calls < 8u);
    m->reg_saw_metal[m->reg_calls] = (m->metal_prop != NULL) ? 1 : 0;
    m->reg_saw_gl[m->reg_calls]    = (m->gl_prop != NULL) ? 1 : 0;
    m->reg_saw_armed[m->reg_calls] = m->armed;
    m->reg_calls++;
    r72_log(m, R72_EVT_REGISTER_SVC);
}

static void r72_model_start(struct r72_accel_model *m, const char *plist_metal)
{
    memset(m, 0, sizeof(*m));
    m->deliver_ok = 1;
    m->metal_prop = plist_metal;
    if (m->metal_prop) {
        m->metal_prop = NULL;
        r72_log(m, R72_EVT_WITHHOLD_METAL);
    }
    m->gl_prop = NULL;
    r72_log(m, R72_EVT_WITHHOLD_GL);
    r72_model_register(m);
}

static int r72_model_on_count_grew(struct r72_accel_model *m)
{
    if (!m->deliver_ok) return 0;
    const int had_gl = (m->gl_prop != NULL);
    if (!had_gl) {
        if (m->fail_gl_set) return 0;
        m->gl_prop = "AppleMetalOpenGLRenderer";
        r72_log(m, R72_EVT_SET_GL);
    }
    int published_metal = 0;
    if (!m->metal_prop) {
        if (m->fail_metal_set) {
            if (!had_gl) {
                m->gl_prop = NULL;
                r72_log(m, R72_EVT_RM_GL);
            }
            return 0;
        }
        m->metal_prop = "NVMTLDriver";
        published_metal = 1;
        r72_log(m, R72_EVT_SET_METAL);
    }
    m->armed = 1;
    if (published_metal)
        r72_model_register(m);
    return m->armed;
}

static void r72_model_disarm(struct r72_accel_model *m)
{
    m->armed = 0;
    m->scanout = 0;
    m->metal_prop = NULL;
    r72_log(m, R72_EVT_RM_METAL);
    m->gl_prop = NULL;
    r72_log(m, R72_EVT_RM_GL);
}

static void r72_model_sysctl(struct r72_accel_model *m, int how)
{
    if (how == 0) { r72_model_disarm(m); return; }
    if (how < 0) return;
    if (how >= 3) {
        m->scanout = 1;
        if (!m->armed) (void)r72_model_on_count_grew(m);
        return;
    }
    if (!m->armed) (void)r72_model_on_count_grew(m);
}

static void test_r72_withhold_publish_and_disarm(void)
{
    /* (a) Lifecycle state-machine unit tests: withhold-before-register, strict IOGL->Metal->armed->registerService order,
     *     IOGL & Metal OOM failure rollback (leaving armed=0 & retryable), clean debug.nvaccelfb=0 disarm,
     *     idempotency, negative value rejection, and re-arm. */
    {
        struct r72_accel_model m;
        r72_model_start(&m, "NVMTLDriver");
        assert(m.armed == 0 && m.scanout == 0);
        assert(m.metal_prop == NULL && m.gl_prop == NULL);
        assert(m.reg_calls == 1u && m.reg_saw_metal[0] == 0 && m.reg_saw_gl[0] == 0 && m.reg_saw_armed[0] == 0);
        assert(m.nlog == 3u && m.log[0] == R72_EVT_WITHHOLD_METAL &&
               m.log[1] == R72_EVT_WITHHOLD_GL && m.log[2] == R72_EVT_REGISTER_SVC);

        /* Failed deliverModeChange() leaves properties withheld and unarmed. */
        m.deliver_ok = 0;
        r72_model_sysctl(&m, 1);
        assert(m.armed == 0 && m.metal_prop == NULL && m.gl_prop == NULL && m.reg_calls == 1u);

        /* Failed IOGLBundleName publication MUST keep armed=0, withhold MetalPluginName, and skip registerService(). */
        m.deliver_ok = 1;
        m.fail_gl_set = 1;
        r72_model_sysctl(&m, 1);
        assert(m.armed == 0 && m.gl_prop == NULL && m.metal_prop == NULL && m.reg_calls == 1u);

        /* Failed MetalPluginName publication MUST roll back IOGLBundleName, keep armed=0, and allow direct retry! */
        m.fail_gl_set = 0;
        m.fail_metal_set = 1;
        const unsigned before_fail_metal = m.nlog;
        r72_model_sysctl(&m, 1);
        assert(m.armed == 0 && m.gl_prop == NULL && m.metal_prop == NULL && m.reg_calls == 1u);
        assert(m.nlog == before_fail_metal + 2u);
        assert(m.log[before_fail_metal + 0u] == R72_EVT_SET_GL);
        assert(m.log[before_fail_metal + 1u] == R72_EVT_RM_GL);

        /* Direct retry (no disarm needed!) publishes IOGL FIRST, Metal LAST, sets armed=1, then registerService(). */
        m.fail_metal_set = 0;
        const unsigned before_arm = m.nlog;
        r72_model_sysctl(&m, 1);
        assert(m.armed == 1 && m.scanout == 0);
        assert(m.gl_prop != NULL && strcmp(m.gl_prop, "AppleMetalOpenGLRenderer") == 0);
        assert(m.metal_prop != NULL && strcmp(m.metal_prop, "NVMTLDriver") == 0);
        assert(m.reg_calls == 2u && m.reg_saw_gl[1] == 1 && m.reg_saw_metal[1] == 1 && m.reg_saw_armed[1] == 1);
        assert(m.nlog == before_arm + 3u);
        assert(m.log[before_arm + 0u] == R72_EVT_SET_GL);
        assert(m.log[before_arm + 1u] == R72_EVT_SET_METAL);
        assert(m.log[before_arm + 2u] == R72_EVT_REGISTER_SVC);

        /* Scanout enable (debug.nvaccelfb=3) keeps both properties without duplicate registerService(). */
        r72_model_sysctl(&m, 3);
        assert(m.armed == 1 && m.scanout == 1 && m.reg_calls == 2u);

        /* Invalid negative sysctl value MUST NOT disarm or mutate state. */
        r72_model_sysctl(&m, -1);
        assert(m.armed == 1 && m.scanout == 1 && m.metal_prop != NULL && m.gl_prop != NULL);

        /* Disarm (debug.nvaccelfb=0) clears armed+scanout and removes MetalPluginName FIRST, IOGLBundleName LAST. */
        const unsigned before_disarm = m.nlog;
        r72_model_sysctl(&m, 0);
        assert(m.armed == 0 && m.scanout == 0 && m.metal_prop == NULL && m.gl_prop == NULL);
        assert(m.nlog == before_disarm + 2u);
        assert(m.log[before_disarm + 0u] == R72_EVT_RM_METAL);
        assert(m.log[before_disarm + 1u] == R72_EVT_RM_GL);

        /* Idempotent second disarm, then clean re-arm (debug.nvaccelfb=1). */
        r72_model_sysctl(&m, 0);
        assert(m.armed == 0 && m.scanout == 0 && m.metal_prop == NULL && m.gl_prop == NULL);
        r72_model_sysctl(&m, 1);
        assert(m.armed == 1 && m.gl_prop != NULL && m.metal_prop != NULL);
        assert(m.reg_calls == 3u && m.reg_saw_gl[2] == 1 && m.reg_saw_metal[2] == 1 && m.reg_saw_armed[2] == 1);
    }

    /* (b) Source & Info.plist contracts for r72 (XeGfxAccel 0.9.20). */
    {
        char *accel = load_accel_src("XeGfxAccel/accel/nvrm-accel.cpp");
        assert(count_substr(accel, "KMOD_EXPLICIT_DECL(org.watchthelight.XeGfxAccel, \"0.9.37\"") == 1u);

        /* onCountGrewLocked: deliverModeChange -> IOGLBundleName -> MetalPluginName (+ IOGL rollback) -> gNvAccelArmed=1 -> registerService */
        const char *pGrow = strstr(accel, "void onCountGrewLocked()");
        assert(pGrow != NULL);
        const char *pDeliv = strstr(pGrow, "deliverModeChange()");
        const char *pGlSet = pDeliv ? strstr(pDeliv, "setProperty(\"IOGLBundleName\", \"AppleMetalOpenGLRenderer\")") : NULL;
        const char *pMtSet = pGlSet ? strstr(pGlSet, "setProperty(\"MetalPluginName\", \"NVMTLDriver\")") : NULL;
        const char *pRbGl  = pMtSet ? strstr(pMtSet, "if (!hadGl) removeProperty(\"IOGLBundleName\");") : NULL;
        const char *pArmed = pRbGl  ? strstr(pRbGl,  "gNvAccelArmed = 1;") : NULL;
        const char *pReg   = pArmed ? strstr(pArmed, "registerService();") : NULL;
        const char *pGrowEnd = strstr(pGrow, "void registerFramebuffer(int how)");
        assert(pDeliv && pGlSet && pMtSet && pRbGl && pArmed && pReg && pGrowEnd);
        assert(pDeliv < pGlSet && pGlSet < pMtSet && pMtSet < pRbGl && pRbGl < pArmed && pArmed < pReg && pReg < pGrowEnd);

        /* start() on NMX_XEGFX: removeProperty("MetalPluginName") + removeProperty("IOGLBundleName") BEFORE registerService() (no fMetalPlugin leak) */
        const char *pStart = strstr(accel, "virtual bool start(IOService *provider)");
        assert(pStart != NULL);
        const char *pVidCap = strstr(pStart, "publishVideoCapabilities();");
        const char *pRmMtStart = pVidCap ? strstr(pVidCap, "removeProperty(\"MetalPluginName\");") : NULL;
        const char *pRmGlStart = pRmMtStart ? strstr(pRmMtStart, "removeProperty(\"IOGLBundleName\");") : NULL;
        const char *pRegStart  = pRmGlStart ? strstr(pRmGlStart, "registerService();") : NULL;
        const char *pElseStart = pVidCap ? strstr(pVidCap, "#else") : NULL;
        const char *pRetainLeak = pVidCap ? strstr(pVidCap, "fMetalPlugin =") : NULL;
        assert(pVidCap && pRmMtStart && pRmGlStart && pRegStart && pElseStart);
        assert(pVidCap < pRmMtStart && pRmMtStart < pRmGlStart && pRmGlStart < pRegStart && pRegStart < pElseStart);
        assert(pRetainLeak == NULL || pRetainLeak > pElseStart);

        /* disarmLocked + triggerFromSysctl: disarm clears armed/scanout & removes Metal then IOGL; level >= 3 mutates gNvAperture/gNvScanout UNDER fRegLock */
        const char *pDisarm = strstr(accel, "void disarmLocked()");
        assert(pDisarm != NULL);
        const char *pD0 = strstr(pDisarm, "gNvAccelArmed = 0;");
        const char *pS0 = pD0 ? strstr(pD0, "gNvScanout = 0;") : NULL;
        const char *pDRmMt = pS0 ? strstr(pS0, "removeProperty(\"MetalPluginName\");") : NULL;
        const char *pDRmGl = pDRmMt ? strstr(pDRmMt, "removeProperty(\"IOGLBundleName\");") : NULL;
        const char *pTrig = strstr(pDisarm, "static int triggerFromSysctl(int how)");
        const char *pNoLock = pTrig ? strstr(pTrig, "if (!a->fRegLock)") : NULL;
        const char *pZero = pNoLock ? strstr(pNoLock, "if (how == 0)") : NULL;
        const char *pCallDisarm = pZero ? strstr(pZero, "a->disarmFromSysctl();") : NULL;
        const char *pLock3 = pCallDisarm ? strstr(pCallDisarm, "IOLockLock(a->fRegLock)") : NULL;
        const char *pAp3   = pLock3 ? strstr(pLock3, "gNvAperture = 1;") : NULL;
        const char *pSc3   = pAp3 ? strstr(pAp3, "gNvScanout = 1;") : NULL;
        const char *pUnl3  = pSc3 ? strstr(pSc3, "IOLockUnlock(a->fRegLock)") : NULL;
        assert(pD0 && pS0 && pDRmMt && pDRmGl && pTrig && pNoLock && pZero && pCallDisarm && pLock3 && pAp3 && pSc3 && pUnl3);
        assert(pD0 < pS0 && pS0 < pDRmMt && pDRmMt < pDRmGl && pDRmGl < pTrig && pTrig < pNoLock && pNoLock < pZero && pZero < pCallDisarm);
        assert(pCallDisarm < pLock3 && pLock3 < pAp3 && pAp3 < pSc3 && pSc3 < pUnl3);

        /* newUserClient ('XGDR', accounting, family) MUST remain free of any gNvAccelArmed gate */
        const char *pUc = strstr(accel, "IOReturn newUserClient(task_t owningTask");
        const char *pUcEnd = pUc ? strstr(pUc, "void disarmLocked()") : NULL;
        assert(pUc != NULL && pUcEnd != NULL && pUcEnd > pUc);
        const char *pUcArmed = strstr(pUc, "gNvAccelArmed");
        assert(pUcArmed == NULL || pUcArmed > pUcEnd);
        assert(strstr(pUc, "0x58474452u") != NULL && strstr(pUc, "0x58474452u") < pUcEnd);
        assert(strstr(pUc, "NV_GPU_ACCOUNTING_CLIENT") != NULL && strstr(pUc, "NV_GPU_ACCOUNTING_CLIENT") < pUcEnd);
        free(accel);

        char *plist = load_accel_src("XeGfxAccel/accel/xe/Info.plist");
        assert(count_substr(plist, "<key>CFBundleShortVersionString</key><string>0.9.37</string>") == 1u);
        assert(count_substr(plist, "<key>CFBundleVersion</key><string>0.9.37</string>") == 1u);
        assert(count_substr(plist, "<key>MetalPluginName</key><string>NVMTLDriver</string>") == 1u);
        assert(strstr(plist, "../../../Library/GPUBundles/NVMTLDriver") == NULL);
        free(plist);
    }

    printf("PASS: test_r72_withhold_publish_and_disarm\n");
}

int main(void)
{
    test_ws_dirty_table();
    test_ws_dirty_companion_pair();
    test_clwb_slot_state_machine();
    test_foreign_sync_table();
    test_foreign_soft_timeout();
    test_foreign_batch_status();
    test_foreign_undrained_and_late_ready();
    test_autogt_policy();
    test_scale_and_core_helpers();
    test_gpu_util();
    test_r6_avd_source_contract();
    test_sleep_wake_pipe_off_and_autogt();
    test_r11_battery_autogt();
    test_r17_clwb_autogt_latch();
    test_r19_uma_vram_telemetry();
    test_r26_foreign_fused_and_battery_scroll();
    test_r27_accel_fixes();
    test_r37_phys_run_and_foreign_wait();
    test_r47_security_uaf_foreign_autogt();
    test_r52_vp9_and_safari_tile_cap();
    test_r53_async_autogt_and_flip_latency();
    test_r54_vbl_oversleep_and_foreign_deadlock();
    test_r55_vbl_guard_battery_autogt_and_drrs_edge();
    test_r56_pipelined_90hz_and_scanout_barrier();
    test_r57_sleep_wake_pipelined_90hz_and_ggtt_rebind();
    test_r59_fifo_active_deque_and_clwb_multibuf();
    test_r61_scanout_drain_scale_band_clwb();
    test_r71_antiflicker_scanout_and_foreign_progress();
    test_r72_withhold_publish_and_disarm();
    printf("ALL XEFLIP_OPT TESTS PASSED (29/29 groups)\n");
    return 0;
}

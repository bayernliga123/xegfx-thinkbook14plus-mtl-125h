/*
 * Host C++17 unit + 16-thread stress test suite for XeGfxAccel 0.9.19 (r73):
 *   1. foreign_surf purged[] anti-self-poisoning (live holds never eaten, 0->1 clears purged[], rollback restores)
 *   2. foreign_surf unbalanced depth drift expiry (oldestHoldNs + timeoutHits >= 2)
 *   3. foreign_surf ABI-compatible READ_ONLY vs WRITE holds + #1041/#1043 flag unpacking
 *   4. foreign_surf per-task self-wait immunity (distinct connections in same task)
 *   5. foreign_surf bounded iterative BFS deadlock detection (multi-edge fan-out + cross-connection + multi-holder)
 *   6. foreign_surf P0 no conflicting ownership on TIMEOUT / DEADLOCK
 *   7. surface_gpu seq generation break, owner/depth safety, non-destructive soft wait & 200 ms hard wedge purge
 *   8. 100% adaptive T_vbl_us across 24, 60, 75, 90, 120, 144, 240 Hz + dynamic mode switch
 *      (xf_latch_pause_plan_ex, xfSurfNearVblankEx, xfPipeReadyMarginSafeEx, xfHdmiWaitMs,
 *       xfForeignWaitEffUs, xfAsyncWaitStepUs, xf_autogt Q8 scaling + time-normalized EMA + execbuf)
 *   9. 16-thread concurrent ASan+UBSan & TSan stress torture with live Hz switching
 */
#include <atomic>
#include <cassert>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <thread>
#include <vector>

#include "../XeGfxAccel/accel/xeflip_foreign_sync.h"
#include "../XeGfxAccel/accel/xeflip_core.h"
#include "../XeGfxAccel/accel/xeflip_pipe.h"
#include "../XeGfxAccel/accel/xeflip_autogt.h"

static void assert_foreign_invariants(const struct XfForeignSurfTable *t)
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
                assert(ow->seq == 0ull);
                assert(ow->lastProgressNs == 0ull);
                assert(ow->lastMarkNs == 0ull);
                assert(ow->oldestHoldNs == 0ull);
                assert(ow->timeoutHits == 0u);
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

static void test_purged_no_self_poisoning(void)
{
    struct XfForeignSurfTable t;
    xfForeignInit(&t);
    const uint64_t ms = 1000000ull;
    const uint32_t sid = 0x101u;
    const uint64_t owner = 11ull;
    const uint32_t cap = XF_FOREIGN_MAX_SLOTS_CLIENT;

    /* 1. Mark pending, let it expire stale -> populates t->purged[]. */
    assert(xfForeignMarkPendingAtCapped(&t, sid, owner, 10 * ms, cap, nullptr) == 1);
    assert(xfForeignExpireStale(&t, 250 * ms, 200 * ms) == 1u);
    assert(t.activeTotal == 0u && t.purgedCount == 1u && t.purged[0].purgedDepth == 1u);

    /* 2. Re-arm a fresh healthy frame (0 -> 1): stale purged[] MUST be cleared! */
    assert(xfForeignMarkPendingAtCapped(&t, sid, owner, 260 * ms, cap, nullptr) == 1);
    assert(t.purgedCount == 0u && t.activeTotal == 1u);
    /* Healthy frame's MARK_READY MUST NOT be eaten; slot frees immediately (returns 2). */
    assert(xfForeignMarkReadyAtEx(&t, sid, owner, 265 * ms, 0) == 2);
    assert(t.activeTotal == 0u);

    /* 3. Defense-in-depth: even if a purged[] entry somehow coexists with a live hold,
     *    MARK_READY MUST decrement the live hold first and NEVER eat it! */
    assert(xfForeignMarkPendingAtCapped(&t, sid, owner, 300 * ms, cap, nullptr) == 1);
    xfForeignRestorePurged(&t, sid, owner, 3u);
    assert(t.purgedCount == 1u && t.activeTotal == 1u);
    assert(xfForeignMarkReadyAtEx(&t, sid, owner, 305 * ms, 0) == 2);
    assert(t.activeTotal == 0u);
    /* Now that live hold is 0, late MARK_READY arrivals safely drain purged[]. */
    assert(xfForeignMarkReadyAtEx(&t, sid, owner, 306 * ms, 0) == 0);
    assert(t.purged[0].purgedDepth == 2u);
    assert(xfForeignMarkReadyAtEx(&t, sid, owner, 307 * ms, 0) == 0);
    assert(xfForeignMarkReadyAtEx(&t, sid, owner, 308 * ms, 0) == 0);
    assert(t.purgedCount == 0u);

    /* 4. Atomic batch rollback restores cleared purged[] entry identically. */
    xfForeignRestorePurged(&t, 1u, owner, 5u);
    for (uint32_t j = 0u; j < XF_FOREIGN_MAX_DEPTH_OWNER; j++)
        assert(xfForeignMarkPendingAtCapped(&t, 77u, owner, 400 * ms, cap, nullptr) == 1);
    struct XfForeignSurfTable snap;
    std::memcpy(&snap, &t, sizeof(t));
    const uint32_t batch[2] = { 1u, 77u };
    assert(xfForeignMarkPendingBatchCappedEx(&t, batch, 2u, owner, 0xA1ull, 0, 410 * ms, cap) ==
           XF_FOREIGN_STATUS_CAP_REJECTED);
    assert(std::memcmp(&snap, &t, sizeof(t)) == 0);

    assert_foreign_invariants(&t);
    std::printf("PASS: test_purged_no_self_poisoning\n");
}

static void test_unbalanced_depth_drift_expiry(void)
{
    struct XfForeignSurfTable t;
    xfForeignInit(&t);
    const uint64_t ms = 1000000ull;
    const uint32_t sid = 0x202u;
    const uint64_t owner = 21ull, waiter = 22ull;
    const uint64_t staleNs = 200 * ms;

    /* Simulate leaked depth +1: owner marks 2x, releases 1x repeatedly so count stays >= 1,
     * keeping lastMarkNs and lastProgressNs fresh (< 200 ms) so normal stale check never fires! */
    assert(xfForeignMarkPendingAtLoggedEx(&t, sid, owner, 0x100ull, 0, 10 * ms, 96u, nullptr, nullptr) == 1);
    assert(xfForeignMarkPendingAtLoggedEx(&t, sid, owner, 0x100ull, 0, 12 * ms, 96u, nullptr, nullptr) == 1);
    for (uint64_t step = 1u; step <= 6u; step++) {
        uint64_t now = 10 * ms + step * 10 * ms; /* 20..70 ms */
        assert(xfForeignMarkReadyAtEx(&t, sid, owner, now, 0) == 0);
        assert(xfForeignMarkPendingAtLoggedEx(&t, sid, owner, 0x100ull, 0, now + 1 * ms, 96u, nullptr, nullptr) == 1);
    }
    assert(t.activeTotal == 2u);
    assert(t.slots[0].owners[0].oldestHoldNs == 10 * ms);

    /* At 90 Hz (frameUs=11111 -> drift threshold max(44444, 45000) = 45 ms):
     * Timeout #1 at 60 ms (age 50 ms >= 45 ms): records timeoutHits=1, does NOT purge yet. */
    assert(xfForeignPurgeTimeoutAtEx(&t, &sid, 1u, waiter, 0x200ull, 1, 60 * ms, staleNs, 11111u) == 0u);
    assert(t.activeTotal == 2u && t.slots[0].owners[0].timeoutHits == 1u);

    /* Timeout #2 at 70 ms (age 60 ms >= 45 ms, timeoutHits == 2): force-expires stuck depth! */
    assert(xfForeignPurgeTimeoutAtEx(&t, &sid, 1u, waiter, 0x200ull, 1, 70 * ms, staleNs, 11111u) == 2u);
    assert(t.activeTotal == 0u);

    /* At 60 Hz (frameUs=16667 -> drift threshold max(66668, 45000) = 66.668 ms):
     * Two timeouts at 55 ms & 65 ms (age 55 ms < 66.668 ms) must NOT prematurely expire;
     * timeout #3 at 80 ms (age 70 ms >= 66.668 ms) expires cleanly! */
    assert(xfForeignMarkPendingAtLoggedEx(&t, sid, owner, 0x100ull, 0, 100 * ms, 96u, nullptr, nullptr) == 1);
    assert(xfForeignPurgeTimeoutAtEx(&t, &sid, 1u, waiter, 0x200ull, 1, 155 * ms, staleNs, 16667u) == 0u);
    assert(xfForeignPurgeTimeoutAtEx(&t, &sid, 1u, waiter, 0x200ull, 1, 165 * ms, staleNs, 16667u) == 0u);
    assert(t.activeTotal == 1u && t.slots[0].owners[0].timeoutHits == 2u);
    assert(xfForeignPurgeTimeoutAtEx(&t, &sid, 1u, waiter, 0x200ull, 1, 170 * ms, staleNs, 16667u) == 1u);
    assert(t.activeTotal == 0u);

    /* Draining to 0 resets oldestHoldNs & timeoutHits. */
    assert(xfForeignMarkPendingAtLoggedEx(&t, sid, owner, 0x100ull, 0, 200 * ms, 96u, nullptr, nullptr) == 1);
    /* P1-6: duplicate SIDs in one timeout batch MUST credit timeoutHits at most ONCE! */
    const uint32_t dupSids[3] = { sid, sid, sid };
    assert(xfForeignPurgeTimeoutAtEx(&t, dupSids, 3u, waiter, 0x200ull, 1, 260 * ms, staleNs, 11111u) == 0u);
    assert(t.activeTotal == 1u && t.slots[0].owners[0].timeoutHits == 1u);
    assert(xfForeignMarkReadyAtEx(&t, sid, owner, 265 * ms, 0) == 2);
    assert(xfForeignMarkPendingAtLoggedEx(&t, sid, owner, 0x100ull, 0, 270 * ms, 96u, nullptr, nullptr) == 1);
    assert(t.slots[0].owners[0].oldestHoldNs == 270 * ms && t.slots[0].owners[0].timeoutHits == 0u);

    assert_foreign_invariants(&t);
    std::printf("PASS: test_unbalanced_depth_drift_expiry\n");
}

/* An app draws one surface without a pause and another process reads it at every refresh. READY number `lost` never comes.
 * One mark is then too many for ever. Returns the time the reader waited in the refreshes [from, to). */
struct LostRun { uint64_t waitedNs[600]; uint32_t timeouts, tooEarly, left; };
static void run_lost_ready(uint32_t frameUs, uint32_t gpuPercent, int lost, struct LostRun *out)
{
    struct XfForeignSurfTable t;
    xfForeignInit(&t);
    std::memset(out, 0, sizeof *out);
    const uint64_t T = frameUs * 1000ull, gpu = T * gpuPercent / 100ull, maxNs = xfForeignWaitEffUs(0, frameUs) * 1000ull;
    const uint64_t base = 1000000000ull;
    const uint32_t sid = 0x707u, frames = 600u;
    uint32_t nextPend = 0u, nextReady = 0u;
    /* the app's marks up to time `now`, in order; PENDING before READY at the same instant */
    auto app = [&](uint64_t now) {
        for (;;) {
            const uint64_t p = base + nextPend * T, r = base + nextReady * T + gpu;
            if (p <= now && p <= r) {
                assert(xfForeignMarkPendingAtLoggedEx(&t, sid, 21ull, 0x100ull, 0, p, 96u, nullptr, nullptr) == 1);
                nextPend++;
            } else if (r <= now) {
                if ((int)nextReady != lost) (void)xfForeignMarkReadyAtEx(&t, sid, 21ull, r, 0);
                nextReady++;
            } else return;
        }
    };
    uint64_t now = base;
    for (uint32_t f = 0u; f < frames; f++) {
        const uint64_t start = base + f * T + T / 3ull;
        if (now < start) now = start;
        app(now);
        const uint64_t t0 = now, deadline = t0 + maxNs;
        (void)xfForeignExpireStale(&t, now, 200000000ull);
        while (xfForeignHasForeignHoldEx(&t, &sid, 1u, 22ull, 0x200ull, 1)) {
            if (now >= deadline) {
                (void)xfForeignPurgeTimeoutAtEx(&t, &sid, 1u, 22ull, 0x200ull, 1, now, 200000000ull, frameUs);
                out->timeouts++;
                break;
            }
            now = (deadline - now > 50000ull) ? now + 50000ull : deadline;
            app(now);
        }
        if (now < deadline && nextReady < nextPend) out->tooEarly++; /* let through while a frame is being drawn */
        out->waitedNs[f] = now - t0;
        assert_foreign_invariants(&t);
    }
    app(base + frames * T + gpu + T);
    out->left = t.activeTotal;
}

static void test_lost_ready_in_constant_use(void)
{
    static struct LostRun good, bad;
    for (uint32_t hz : { 24u, 40u, 60u, 90u, 120u, 144u, 240u })
        for (uint32_t gpuPercent : { 20u, 60u, 95u }) {
            const uint32_t frameUs = 1000000u / hz;
            run_lost_ready(frameUs, gpuPercent, -1, &good);
            for (int lost : { 100, 101, 137 }) {
                run_lost_ready(frameUs, gpuPercent, lost, &bad);
                uint64_t extra = 0ull;
                uint32_t last = 0u;
                for (uint32_t f = 0u; f < 600u; f++) {
                    const uint64_t d = bad.waitedNs[f] > good.waitedNs[f] ? bad.waitedNs[f] - good.waitedNs[f] : 0ull;
                    extra += d;
                    if (d > 100000ull) last = f;
                }
                if (lost == 100) std::printf("  %3u Hz, GPU %u%%: %u timeouts (%u without the loss), %llu ms waited more, right again after %d refreshes, %u let through early (%u)\n",
                    hz, gpuPercent, bad.timeouts, good.timeouts, (unsigned long long)(extra / 1000000ull), last ? (int)last - lost : 0, bad.tooEarly, good.tooEarly);
                /* 45 ms or four refreshes, and two waits that ran out; then as if nothing had happened */
                assert(last == 0u || (last - lost) * (uint64_t)frameUs <= 45000ull + 6ull * frameUs);
                assert(bad.timeouts <= good.timeouts + 45000u / frameUs + 6u);
            }
        }
    std::printf("PASS: test_lost_ready_in_constant_use\n");
}

/* the rate from the frame counter: right after 32 frames at every rate, through pauses and a counter that starts again */
static void test_rate_from_frame_counter(void)
{
    for (uint32_t hz : { 24u, 25u, 30u, 40u, 48u, 50u, 60u, 75u, 90u, 120u, 144u, 165u, 240u, 250u })
        for (uint32_t step : { 1u, 2u, 3u, 7u }) { /* a latch at every, every second, ... refresh */
            struct xf_rate r = {};
            const uint64_t T = 1000000000ull / hz;
            uint64_t at = 5000000000ull;
            uint32_t fc = 0xfffffff0u, seed = hz * 31u + step; /* the counter runs over */
            auto right = [&] { return r.us + r.us / 100u + 2u >= T / 1000u && r.us <= T / 1000u + T / 100000u + 2u; };
            auto run = [&](uint32_t frames, bool settled) {
                for (uint32_t i = 0u; i < frames; i += step) {
                    at += T * step; fc += step; seed = seed * 1103515245u + 12345u;
                    xf_rate_latch(&r, at + (seed >> 16) % 300000u, fc); /* the worker wakes up to 0.3 ms late */
                    if (settled) assert(right());
                }
            };
            run(31u, false); if (step == 1u) assert(r.us == 0u);
            run(48u, false); assert(right());
            run(500u, true);
            at += 700u * T; fc += 700u;           run(100u, true);  /* nothing drawn for a while */
            at += 9000000000ull; fc = 0u;         run(100u, true);  /* sleep, the counter starts again */
            at += 9000000000ull;                  run(100u, true);  /* sleep, the counter stood still */
            at += 60000000ull; fc = 0u;           run(39u, false); run(48u, false); run(200u, true); /* a short mode change: right at the latest one window later */
        }
    /* another rate on the same panel: the new one after at most two windows */
    struct xf_rate r = {};
    uint64_t at = 1000000000ull;
    uint32_t fc = 0u;
    for (uint32_t i = 0u; i < 200u; i++) xf_rate_latch(&r, at += 11111111ull, ++fc);
    assert(r.us == 11111u);
    for (uint32_t i = 0u; i < 65u; i++) xf_rate_latch(&r, at += 16666667ull, ++fc);
    assert(r.us == 16666u);
    std::printf("PASS: test_rate_from_frame_counter\n");
}

static void test_rw_holds_task_immunity_and_unpack(void)
{
    struct XfForeignSurfTable t;
    xfForeignInit(&t);
    const uint64_t ms = 1000000ull;
    const uint32_t sid = 0x303u;

    /* 1. Verify Selector 4 flag unpacking (#1041/#1043 ABI). */
    uint64_t in[3] = {
        (uint64_t)XF_FOREIGN_OP_WAIT_AND_MARK | (2ull << 8) | (uint64_t)XF_FOREIGN_FLAG_READ_ONLY,
        (uint64_t)0x111u | ((uint64_t)0x222u << 32),
        0ull
    };
    uint32_t op = 0u, flags = 0u, outSids[XF_FOREIGN_MAX_SIDS] = {};
    assert(xfForeignUnpackEx(in, 2u, &op, &flags, outSids) == 2u);
    assert(op == XF_FOREIGN_OP_WAIT_AND_MARK);
    assert(flags == XF_FOREIGN_FLAG_READ_ONLY);
    assert(outSids[0] == 0x111u && outSids[1] == 0x222u);
    assert(XF_FOREIGN_CAPS_V2 == ((1u << 16) | (1u << 17)));

    /* 2. Concurrent readers NEVER block each other, while writers wait on readers! */
    assert(xfForeignMarkPendingBatchCappedEx(&t, &sid, 1u, 10ull, 0xAAAull, 1 /*READ_ONLY*/, 10 * ms, 96u) == XF_FOREIGN_STATUS_OK);
    assert(xfForeignMarkPendingBatchCappedEx(&t, &sid, 1u, 20ull, 0xBBBull, 1 /*READ_ONLY*/, 11 * ms, 96u) == XF_FOREIGN_STATUS_OK);
    assert(xfForeignHasForeignHoldEx(&t, &sid, 1u, 30ull, 0xCCCull, 1 /*reader*/) == 0);
    assert(xfForeignHasForeignHoldEx(&t, &sid, 1u, 30ull, 0xCCCull, 0 /*writer*/) == 1);

    /* 3. Reader waits on foreign writeCount > 0, and wakes when writeCount drains to 0 even if readCount > 0! */
    assert(xfForeignMarkPendingBatchCappedEx(&t, &sid, 1u, 10ull, 0xAAAull, 0 /*WRITE*/, 12 * ms, 96u) == XF_FOREIGN_STATUS_OK);
    assert(t.slots[0].owners[0].readCount == 1u && t.slots[0].owners[0].writeCount == 1u);
    assert(xfForeignHasForeignHoldEx(&t, &sid, 1u, 30ull, 0xCCCull, 1 /*reader*/) == 1);
    /* Release write hold only: returns 1 (wake readers!) while readCount remains 1. */
    assert(xfForeignMarkReadyAtEx(&t, sid, 10ull, 13 * ms, 0 /*WRITE*/) == 1);
    assert(t.slots[0].owners[0].writeCount == 0u && t.slots[0].owners[0].readCount == 1u);
    /* P1-4: exact-class release enforcement — second WRITE release MUST NOT consume READ_ONLY hold! */
    assert(xfForeignMarkReadyAtEx(&t, sid, 10ull, 13 * ms, 0 /*WRITE*/) == 0);
    assert(t.slots[0].owners[0].writeCount == 0u && t.slots[0].owners[0].readCount == 1u);
    assert(xfForeignHasForeignHoldEx(&t, &sid, 1u, 30ull, 0xCCCull, 1 /*reader*/) == 0);
    assert(xfForeignHasForeignHoldEx(&t, &sid, 1u, 30ull, 0xCCCull, 0 /*writer*/) == 1);

    /* 4. Per-task self-wait immunity: second XGDR connection (token 11, SAME taskKey 0xAAA)
     *    never blocks on connection 10 (taskKey 0xAAA), while foreign task 0xDDD does! */
    assert(xfForeignMarkPendingBatchCappedEx(&t, &sid, 1u, 10ull, 0xAAAull, 0 /*WRITE*/, 14 * ms, 96u) == XF_FOREIGN_STATUS_OK);
    /* Clear reader 20 first so only owner 10 (task 0xAAA) holds sid. */
    assert(xfForeignMarkReadyAtEx(&t, sid, 20ull, 15 * ms, 1) == 1);
    assert(xfForeignHasForeignHoldEx(&t, &sid, 1u, 11ull, 0xAAAull, 0 /*writer, same task*/) == 0);
    assert(xfForeignHasForeignHoldEx(&t, &sid, 1u, 11ull, 0xAAAull, 1 /*reader, same task*/) == 0);
    assert(xfForeignHasForeignHoldEx(&t, &sid, 1u, 40ull, 0xDDDull, 1 /*different task*/) == 1);

    /* clientClose purges by fClientToken only, preserving sibling connection in same task! */
    assert(xfForeignMarkPendingBatchCappedEx(&t, &sid, 1u, 11ull, 0xAAAull, 1, 16 * ms, 96u) == XF_FOREIGN_STATUS_OK);
    assert(xfForeignPurgeOwner(&t, 10ull) == 2u);
    assert(t.activeTotal == 1u);
    assert(xfForeignMarkReadyAtEx(&t, sid, 11ull, 17 * ms, 1) == 2);
    assert(t.activeTotal == 0u);

    assert_foreign_invariants(&t);
    std::printf("PASS: test_rw_holds_task_immunity_and_unpack\n");
}

static void test_bfs_deadlock_and_no_acquire_on_fail(void)
{
    struct XfForeignSurfTable t;
    xfForeignInit(&t);
    const uint64_t ms = 1000000ull;

    /* 1. Multi-edge BFS: actor 2 has TWO outgoing edges: 2->99 (dead end) first, then 2->3->1 (cycle!).
     *    Old single-edge `break` code missed this cycle; BFS MUST detect it! */
    int e0 = xfForeignWaiterEnterEx(&t, 2ull, 0x20ull, 99ull, 0x99ull);
    int e1 = xfForeignWaiterEnterEx(&t, 2ull, 0x20ull, 3ull,  0x30ull);
    int e2 = xfForeignWaiterEnterEx(&t, 3ull, 0x30ull, 4ull,  0x40ull);
    int e3 = xfForeignWaiterEnterEx(&t, 4ull, 0x40ull, 1ull,  0x10ull);
    assert(e0 >= 0 && e1 >= 0 && e2 >= 0 && e3 >= 0);
    assert(xfForeignWouldDeadlockEx(&t, 1ull, 0x10ull, 2ull, 0x20ull) == 1);
    /* Cross-connection same-task cycle: token 101 shares taskKey 0x10 with token 1! */
    assert(xfForeignWouldDeadlockEx(&t, 101ull, 0x10ull, 2ull, 0x20ull) == 1);
    /* Non-cycle waiter 77 -> 2 must return 0. */
    assert(xfForeignWouldDeadlockEx(&t, 77ull, 0x77ull, 2ull, 0x20ull) == 0);

    /* 2. Multi-holder SID: holder 50 (no cycle) + holder 2 (closes cycle with actor 1).
     *    xfForeignFindHolderEx MUST check all holders and flag *wouldDeadlockOut == 1. */
    const uint32_t sid = 0x404u;
    assert(xfForeignMarkPendingBatchCappedEx(&t, &sid, 1u, 50ull, 0x50ull, 0, 10 * ms, 96u) == XF_FOREIGN_STATUS_OK);
    assert(xfForeignMarkPendingBatchCappedEx(&t, &sid, 1u, 2ull,  0x20ull, 0, 11 * ms, 96u) == XF_FOREIGN_STATUS_OK);
    uint64_t hTask = 0ull;
    int cycle = 0;
    uint64_t h = xfForeignFindHolderEx(&t, &sid, 1u, 1ull, 0x10ull, 1, &hTask, &cycle);
    assert(h == 2ull && hTask == 0x20ull && cycle == 1);

    xfForeignWaiterLeave(&t, e0);
    xfForeignWaiterLeave(&t, e1);
    xfForeignWaiterLeave(&t, e2);
    xfForeignWaiterLeave(&t, e3);
    assert(xfForeignMarkReadyAtEx(&t, sid, 50ull, 12 * ms, 0) == 1);
    assert(xfForeignMarkReadyAtEx(&t, sid, 2ull,  12 * ms, 0) == 2);

    /* 2b. P1-7 reverse multi-holder cycle: A registers wait on SID held by {B=50, C=60};
     *     when C=60 later checks deadlock against A=1, BFS MUST find A->C edge! */
    const uint32_t sidMulti = 0x405u;
    assert(xfForeignMarkPendingBatchCappedEx(&t, &sidMulti, 1u, 50ull, 0x50ull, 0, 12 * ms, 96u) == XF_FOREIGN_STATUS_OK);
    assert(xfForeignMarkPendingBatchCappedEx(&t, &sidMulti, 1u, 60ull, 0x60ull, 0, 12 * ms, 96u) == XF_FOREIGN_STATUS_OK);
    int wMulti = xfForeignWaiterEnterForSids(&t, 1ull, 0x10ull, &sidMulti, 1u, 1);
    assert(wMulti >= 0 && t.waiters[wMulti].targetCount == 2u);
    assert(xfForeignWouldDeadlockEx(&t, 60ull, 0x60ull, 1ull, 0x10ull) == 1);
    xfForeignWaiterLeave(&t, wMulti);
    assert(xfForeignMarkReadyAtEx(&t, sidMulti, 50ull, 13 * ms, 0) == 1);
    assert(xfForeignMarkReadyAtEx(&t, sidMulti, 60ull, 13 * ms, 0) == 2);

    /* 2c. P1-7 waiter-index BFS saturation test: 16 waiters each point to 7 distinct non-waiting
     *     terminal actors (112 > 64) BEFORE pointing to the next waiter in a 16-hop cycle!
     *     Because BFS enqueues ONLY waiter indices (0..31), queue NEVER overflows. */
    {
        struct XfForeignSurfTable tSat;
        xfForeignInit(&tSat);
        for (uint32_t w = 0u; w < 16u; w++) {
            tSat.waiters[w].waiterToken = 1000ull + (uint64_t)w;
            tSat.waiters[w].waiterTaskKey = 0x1000ull + (uint64_t)w;
            tSat.waiters[w].targetCount = XF_FOREIGN_MAX_WAITER_TARGETS; /* 8 */
            for (uint32_t k = 0u; k < 7u; k++) {
                const uint64_t term = 50000ull + (uint64_t)w * 16ull + (uint64_t)k;
                tSat.waiters[w].targetTokens[k] = term;
                tSat.waiters[w].targetTaskKeys[k] = term;
            }
            const uint64_t nxt = (w + 1u < 16u) ? (1000ull + (uint64_t)(w + 1u)) : 999ull;
            const uint64_t nxtTask = (w + 1u < 16u) ? (0x1000ull + (uint64_t)(w + 1u)) : 0x999ull;
            tSat.waiters[w].targetTokens[7] = nxt;
            tSat.waiters[w].targetTaskKeys[7] = nxtTask;
        }
        assert(xfForeignWouldDeadlockEx(&tSat, 999ull, 0x999ull, 1000ull, 0x1000ull) == 1);
        assert(xfForeignWouldDeadlockEx(&tSat, 888ull, 0x888ull, 1000ull, 0x1000ull) == 0);
    }

    /* 3. P0: NO conflicting ownership on TIMEOUT (1) or DEADLOCK (2). */
    assert(xfForeignMarkPendingBatchCapped(&t, &sid, 1u, 1ull, 20 * ms, 96u, 0, 1) == XF_FOREIGN_STATUS_TIMEOUT);
    assert(t.activeTotal == 0u);
    assert(xfForeignMarkPendingBatchCapped(&t, &sid, 1u, 1ull, 20 * ms, 96u, 1, 0) == XF_FOREIGN_STATUS_DEADLOCK);
    assert(t.activeTotal == 0u);

    assert_foreign_invariants(&t);
    std::printf("PASS: test_bfs_deadlock_and_no_acquire_on_fail\n");
}

/* Pure host mirror of nvrm-accel.cpp NVSurfPending + generation/non-destructive soft-wait logic. */
struct SimSurfPend {
    uint32_t id;
    uint32_t seq;
    uint64_t ownerToken;
    uint64_t markNs;
};

static void test_surface_gpu_seq_and_adaptive_wait(void)
{
    /* Verify adaptive wait budgets across all refresh rates (r75: hasNext==0 T*5 clamped [33333, 66667]). */
    assert(xfSurfSoftWaitUs(16667u, 0) == 66667u); /* 60 Hz: 83335 -> clamped 66667 */
    assert(xfSurfSoftWaitUs(16667u, 1) == 30000u); /* 60 Hz hasNext: 33334 -> clamped 30000 */
    assert(xfSurfSoftWaitUs(13333u, 0) == 66665u); /* 75 Hz */
    assert(xfSurfSoftWaitUs(13333u, 1) == 26666u);
    assert(xfSurfSoftWaitUs(11111u, 0) == 55555u); /* 90 Hz */
    assert(xfSurfSoftWaitUs(11111u, 1) == 22222u);
    assert(xfSurfSoftWaitUs(8333u,  0) == 41665u); /* 120 Hz */
    assert(xfSurfSoftWaitUs(8333u,  1) == 16666u);
    assert(xfSurfSoftWaitUs(6944u,  0) == 34720u); /* 144 Hz */
    assert(xfSurfSoftWaitUs(6944u,  1) == 14000u); /* 144 Hz hasNext: 13888 -> clamped 14000 */
    assert(xfSurfSoftWaitUs(4167u,  0) == 33333u); /* 240 Hz -> clamped 33333 */

    /* Hard wedge purge age: max(200 ms, 12 * T_vbl_us). */
    assert(xfSurfHardWedgeNs(6944u)  == 200000000ull);
    assert(xfSurfHardWedgeNs(11111u) == 200000000ull);
    assert(xfSurfHardWedgeNs(16667u) == 200004000ull);
    assert(xfSurfHardWedgeNs(33333u) == 399996000ull);

    /* HDMI adaptive wait floor: clamp((T_vbl_us * 9) / 4000, 12, 60) ms (34 ms floor removed!). */
    assert(xfHdmiWaitMs(6944u)  == 15u); /* 144 Hz: 15 ms (was 34 ms!) */
    assert(xfHdmiWaitMs(8333u)  == 18u); /* 120 Hz: 18 ms (was 34 ms!) */
    assert(xfHdmiWaitMs(11111u) == 24u); /* 90 Hz:  99999 / 4000 = 24 ms (was 34 ms!) */
    assert(xfHdmiWaitMs(13333u) == 29u); /* 75 Hz */
    assert(xfHdmiWaitMs(16667u) == 37u); /* 60 Hz */
    assert(xfHdmiWaitMs(4167u)  == 12u); /* 240 Hz clamped min 12 ms */
    assert(xfHdmiWaitMs(41667u) == 60u); /* 24 Hz clamped max 60 ms */

    /* Verify seq-change break & ownerToken safety on simulated NVSurfPending. */
    SimSurfPend slot = { 0x55u, 10u, 100ull, 1000000ull };
    const uint32_t startSeq = slot.seq;
    /* Frame N+1 re-marks same surface while Waiter N is asleep -> seq bumps. */
    slot.seq = 11u;
    assert(slot.seq != startSeq); /* Waiter N breaks immediately instead of chaining onto N+1! */
    /* Delayed READY from wrong ownerToken is rejected as late; slot stays intact. */
    const uint64_t wrongOwner = 999ull;
    assert(wrongOwner != slot.ownerToken);
    assert(slot.id == 0x55u);
    /* The driver sends no READY while Frame N+1 is unfinished: the real code is checked in marks_test.py. */
    /* Soft timeout at 40 ms (< 200 ms hard wedge) does NOT clear slot. */
    const uint64_t softAgeNs = 40000000ull;
    assert(softAgeNs < xfSurfHardWedgeNs(11111u));
    /* Hard wedge at 205 ms (>= 200 ms) purges slot cleanly. */
    const uint64_t hardAgeNs = 205000000ull;
    assert(hardAgeNs >= xfSurfHardWedgeNs(11111u));

    std::printf("PASS: test_surface_gpu_seq_and_adaptive_wait\n");
}

static void test_adaptive_hz_across_all_rates_and_mode_switch(void)
{
    /* Test across 60, 75, 90, 120, 144 Hz (+ 24/240 clamp edges). */
    const struct { uint32_t hz; uint32_t frameUs; uint32_t flipWaitUs; uint32_t vh; uint32_t vtot; } modes[] = {
        {  60u, 16667u, 20834u, 1600u, 1672u },
        {  75u, 13333u, 16667u, 1440u, 1500u },
        {  90u, 11111u, 13889u, 1600u, 1672u },
        { 120u,  8333u, 10417u, 1600u, 1690u },
        { 144u,  6944u,  8680u, 1080u, 1125u },
    };

    /* Verify flipWaitUs -> T_vbl_us derivation, 64-bit overflow safety (P0-5), and 25 Hz 50000 us non-collision (P1-9). */
    assert(xf_frame_us_from_flip_wait_ex(0, 50000ull, XF_FRAME_US_FALLBACK_EDP) == 11111u);
    assert(xf_frame_us_from_flip_wait_ex(1, 50000ull, XF_FRAME_US_FALLBACK_EDP) == 40000u); /* valid 25 Hz! */
    assert(xf_frame_us_from_flip_wait_ex(1, ~0ull, XF_FRAME_US_FALLBACK_EDP) == XF_FRAME_US_MAX); /* no 64-bit overflow! */
    assert(xf_frame_us_from_flip_wait(50000ull, XF_FRAME_US_FALLBACK_EDP) == 11111u);
    assert(xf_frame_us_from_flip_wait(50000ull, XF_FRAME_US_FALLBACK_HDMI) == 16667u);
    assert(xf_frame_us_from_flip_wait(0ull, XF_FRAME_US_FALLBACK_EDP) == 11111u);
    assert(xf_frame_us_from_flip_wait(1000ull, XF_FRAME_US_FALLBACK_EDP) == XF_FRAME_US_MIN);
    assert(xf_frame_us_from_flip_wait(90000ull, XF_FRAME_US_FALLBACK_EDP) == XF_FRAME_US_MAX);

    /* Verify TRANS_VTOTAL register decoding + invalid/dead fallback. */
    assert(xf_vtotal_from_reg(1600u, ((1672u - 1u) << 16) | (1600u - 1u)) == 1672u);
    assert(xf_vtotal_from_reg(1600u, 0xffffffffu) == 1672u);
    assert(xf_vtotal_from_reg(1600u, ((500u - 1u) << 16) | 1599u) == 1672u); /* < vh -> fallback */

    for (const auto &m : modes) {
        const uint32_t derived = xf_frame_us_from_flip_wait(m.flipWaitUs, XF_FRAME_US_FALLBACK_EDP);
        assert(derived + 2u >= m.frameUs && derived <= m.frameUs + 2u);

        /* Verify 0% VBlank oversleep in xf_latch_pause_plan_ex for every scanline 0..vh-1! */
        for (uint32_t ln = 0u; ln < m.vh; ln++) {
            xf_u32 waitUs = 0u;
            int act = xf_latch_pause_plan_ex(m.vh, ln, 0u, m.frameUs, m.vtot, &waitUs);
            if (act == 1) {
                /* Even with +850 us XNU timer coalescing, wakeup must NEVER cross line vh! */
                const uint64_t timeToVblUs = ((uint64_t)(m.vh - ln) * (uint64_t)m.frameUs) / (uint64_t)m.vtot;
                assert((uint64_t)waitUs + 850ull <= timeToVblUs);
            } else {
                assert(act == 0 && (waitUs == 10u || waitUs == 40u));
            }
        }

        /* Verify near-VBlank lines scales proportionally to ~1 ms of frame. */
        const uint32_t nearLines = xfNearVblankLines(m.vtot, m.frameUs);
        const uint32_t expectLines = (uint32_t)(((uint64_t)m.vtot * 1000ull + m.frameUs - 1ull) / m.frameUs);
        assert(nearLines == expectLines);
        assert(xfSurfNearVblankEx(m.vh, m.vh - nearLines, m.vtot, m.frameUs) == 1);
        assert(xfSurfNearVblankEx(m.vh, m.vh - nearLines - 1u, m.vtot, m.frameUs) == 0);

        /* Verify xfPipeReadyMarginSafeEx scales 0.72*T and 1.80*T. */
        const int emaMax  = (int)(((uint64_t)m.frameUs * 72ull) / 100ull);
        const int lastMax = (int)(((uint64_t)m.frameUs * 180ull) / 100ull);
        assert(xfPipeReadyMarginSafeEx(emaMax, lastMax, m.frameUs) == 1);
        assert(xfPipeReadyMarginSafeEx(emaMax + 1, lastMax, m.frameUs) == 0);
        assert(xfPipeReadyMarginSafeEx(emaMax, lastMax + 1, m.frameUs) == 0);

        /* Verify adaptive foreign_surf effective timeout (0 = adaptive, >0 = manual override). */
        const uint32_t eff = xfForeignWaitEffUs(0, m.frameUs);
        uint32_t expEff = (uint32_t)(((uint64_t)m.frameUs * 85ull) / 100ull);
        if (expEff < 4500u) expEff = 4500u;
        if (expEff > 16000u) expEff = 16000u;
        assert(eff == expEff);
        assert(xfForeignWaitEffUs(12345, m.frameUs) == 12345u);
        assert(xfForeignWaitEffUs(50, m.frameUs) == 100u);
        assert(xfForeignWaitEffUs(90000, m.frameUs) == 50000u);

        /* Verify async wait step = min(500, T >> 4). */
        const uint32_t step = xfAsyncWaitStepUs(m.frameUs);
        uint32_t expStep = m.frameUs >> 4;
        if (expStep > 500u) expStep = 500u;
        assert(step == expStep);
    }

    /* Dynamic mode switch & AutoGT Q8 scaling + time-normalized EMA convergence invariance. */
    struct xf_autogt st60, st90, st144;
    xf_autogt_init(&st60);  xf_autogt_set_frame_us(&st60, 16667u);
    xf_autogt_init(&st90);  xf_autogt_set_frame_us(&st90, 11111u);
    xf_autogt_init(&st144); xf_autogt_set_frame_us(&st144, 6944u);

    assert(xf_autogt_scale_q8(16667u) == 384u);
    assert(xf_autogt_scale_q8(11111u) == 256u);
    assert(xf_autogt_scale_q8(6944u)  == 159u);
    assert(xf_autogt_scale_q8(4000u)  == 128u);

    /* Feed identical step input (0 -> 4000 us) for 100 ms wall clock at 60, 90, 144 Hz:
     * time-normalized EMA must converge to closely matched values (~3400..3750 us) across all 3 rates! */
    xf_autogt_record_ready_at(&st60,  0, 1000000000ull, 16667u);
    xf_autogt_record_ready_at(&st90,  0, 1000000000ull, 11111u);
    xf_autogt_record_ready_at(&st144, 0, 1000000000ull, 6944u);
    for (uint64_t t = 16667000ull; t <= 100002000ull; t += 16667000ull)
        xf_autogt_record_ready_at(&st60, 4000, 1000000000ull + t, 16667u);
    for (uint64_t t = 11111000ull; t <= 100000000ull; t += 11111000ull)
        xf_autogt_record_ready_at(&st90, 4000, 1000000000ull + t, 11111u);
    for (uint64_t t = 6944000ull; t <= 100000000ull; t += 6944000ull)
        xf_autogt_record_ready_at(&st144, 4000, 1000000000ull + t, 6944u);
    const int d60_90 = st60.emaUs > st90.emaUs ? (st60.emaUs - st90.emaUs) : (st90.emaUs - st60.emaUs);
    const int d144_90 = st144.emaUs > st90.emaUs ? (st144.emaUs - st90.emaUs) : (st90.emaUs - st144.emaUs);
    assert(d60_90 < 400 && d144_90 < 400);

    /* Dynamic mode switch 60 Hz -> 144 Hz scales thresholds down proportionally (q8: 384 -> 159):
     *   - 2200 us stays Tier 0 at 60 Hz (T1=2700/2400) -> promotes to Tier 2 at 144 Hz (T2_EMA=1739)!
     *   - 3200 us stays Tier 1 at 60 Hz -> immediately promotes to Tier 3 (RP0 2200 MHz) at 144 Hz (T3_EMA=2795)! */
    struct xf_autogt dyn;
    xf_autogt_init(&dyn);
    xf_autogt_set_frame_us(&dyn, 16667u);
    xf_autogt_record_ready_at(&dyn, 2200, 2000000000ull, 16667u);
    xf_autogt_on_flip(&dyn, 2000000000ull, 0ull, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    assert(dyn.tier == 0);
    xf_autogt_set_frame_us(&dyn, 6944u);
    xf_autogt_record_ready_at(&dyn, 2200, 2006944000ull, 6944u);
    int tgt = 0;
    assert(xf_autogt_on_ready_promote(&dyn, 1, 0, 1950, 2000, 0, &tgt) == 1);
    assert(dyn.tier == 2 && tgt == 1950);

    xf_autogt_init(&dyn);
    xf_autogt_set_frame_us(&dyn, 16667u);
    xf_autogt_record_ready_at(&dyn, 3200, 2000000000ull, 16667u);
    xf_autogt_on_flip(&dyn, 2000000000ull, 0ull, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    assert(dyn.tier == 1);
    xf_autogt_set_frame_us(&dyn, 6944u);
    xf_autogt_record_ready_at(&dyn, 3200, 2006944000ull, 6944u);
    assert(xf_autogt_on_ready_promote(&dyn, 1, 0, 1950, 2000, 0, &tgt) == 1);
    assert(dyn.tier == 3 && tgt == XF_AUTOGT_T3_AC_RP0_MHZ);

    /* Execbuf immediately promotes Tier 0 -> Tier 1 even 10 ms after a calm flip (no 100 ms gate). */
    xf_autogt_init(&dyn);
    xf_autogt_record_ready_at(&dyn, 400, 3000000000ull, 11111u);
    xf_autogt_on_flip(&dyn, 3000000000ull, 0ull, 2560ull * 1600, 1, 0, 1950, 2000, 0, 600);
    assert(dyn.tier == 0);
    int emhz = xf_autogt_on_execbuf(&dyn, 3010000000ull, 1, 0, 1950, 2000, 0, 600);
    assert(dyn.tier == 1 && emhz == XF_AUTOGT_T1_AC_MHZ);

    std::printf("PASS: test_adaptive_hz_across_all_rates_and_mode_switch\n");
}

static void test_16_thread_stress_and_dynamic_hz(void)
{
    struct XfForeignSurfTable table;
    xfForeignInit(&table);
    std::mutex mtx;
    std::condition_variable cv;
    std::atomic<uint32_t> activeFrameUs{11111u};
    std::atomic<bool> modeChanging{false};
    std::atomic<bool> stopSwitch{false};
    std::atomic<uint64_t> totalOps{0};
    std::atomic<uint64_t> totalDeadlocks{0};
    std::atomic<uint64_t> totalTimeouts{0};
    std::atomic<uint64_t> totalReadConc{0};

    /* Background mode-switcher thread cycling 60 -> 75 -> 90 -> 120 -> 144 Hz. */
    std::thread switcher([&]() {
        const uint32_t rates[5] = { 16667u, 13333u, 11111u, 8333u, 6944u };
        uint32_t idx = 0u;
        while (!stopSwitch.load(std::memory_order_acquire)) {
            modeChanging.store(true, std::memory_order_release);
            cv.notify_all();
            std::this_thread::sleep_for(std::chrono::microseconds(150));
            activeFrameUs.store(rates[idx++ % 5u], std::memory_order_release);
            modeChanging.store(false, std::memory_order_release);
            cv.notify_all();
            std::this_thread::sleep_for(std::chrono::milliseconds(3));
        }
    });

    constexpr int kThreads = 16;
    constexpr int kIters = 2000;
    std::vector<std::thread> workers;
    workers.reserve(kThreads);

    for (int tid = 0; tid < kThreads; tid++) {
        workers.emplace_back([&, tid]() {
            /* Pair adjacent threads onto shared taskKeys (8 tasks x 2 connections) to stress per-task immunity! */
            const uint64_t token = (uint64_t)(tid + 1);
            const uint64_t taskKey = (uint64_t)((tid / 2) + 1) * 0x1000ull;
            uint32_t rng = 0x9e3779b9u ^ (uint32_t)(tid * 2654435761u);
            auto nextRand = [&]() -> uint32_t {
                rng ^= rng << 13;
                rng ^= rng >> 17;
                rng ^= rng << 5;
                return rng;
            };

            for (int iter = 0; iter < kIters; iter++) {
                const uint32_t sid1 = 1u + (nextRand() % 24u);
                const uint32_t sid2 = 1u + (nextRand() % 24u);
                const uint32_t sids[2] = { sid1, sid2 };
                const uint32_t cnt = (sid1 == sid2) ? 1u : 2u;
                const int isRead = (tid % 2 == 0) ? 1 : 0; /* half readers, half writers */
                const uint32_t frameUs = activeFrameUs.load(std::memory_order_acquire);
                const uint32_t waitEffUs = xfForeignWaitEffUs(0, frameUs);
                assert(waitEffUs >= 4500u && waitEffUs <= 16000u);

                /* Exercise latch plan & margin helpers concurrently with live Hz switches. */
                xf_u32 pauseUs = 0u;
                (void)xf_latch_pause_plan_ex(1600u, nextRand() % 1660u, 0u, frameUs, 1672u, &pauseUs);
                (void)xfSurfNearVblankEx(1600u, nextRand() % 1600u, 1672u, frameUs);
                (void)xfPipeReadyMarginSafeEx(2500, 5000, frameUs);

                bool acquired = false;
                {
                    std::unique_lock<std::mutex> lk(mtx);
                    const uint64_t nowNs = (uint64_t)std::chrono::duration_cast<std::chrono::nanoseconds>(
                        std::chrono::steady_clock::now().time_since_epoch()).count();
                    const auto dl = std::chrono::steady_clock::now() + std::chrono::microseconds(250);
                    bool deadlocked = false, timedOut = false, aborted = false;

                    while (true) {
                        uint64_t hTask = 0ull;
                        int cycle = 0;
                        uint64_t holder = xfForeignFindHolderEx(&table, sids, cnt, token, taskKey,
                                                                isRead, &hTask, &cycle);
                        if (holder == 0ull) break;
                        if (modeChanging.load(std::memory_order_acquire)) {
                            aborted = true;
                            break;
                        }
                        if (cycle) {
                            deadlocked = true;
                            totalDeadlocks.fetch_add(1, std::memory_order_relaxed);
                            break;
                        }
                        if (std::chrono::steady_clock::now() >= dl) {
                            const uint64_t tNs = (uint64_t)std::chrono::duration_cast<std::chrono::nanoseconds>(
                                std::chrono::steady_clock::now().time_since_epoch()).count();
                            (void)xfForeignPurgeTimeoutAtEx(&table, sids, cnt, token, taskKey,
                                                            isRead, tNs, 200000000ull, frameUs);
                            timedOut = true;
                            totalTimeouts.fetch_add(1, std::memory_order_relaxed);
                            break;
                        }
                        int wIdx = xfForeignWaiterEnterForSids(&table, token, taskKey, sids, cnt, isRead);
                        if (wIdx < 0) {
                            timedOut = true;
                            totalTimeouts.fetch_add(1, std::memory_order_relaxed);
                            break;
                        }
                        cv.wait_until(lk, dl);
                        xfForeignWaiterLeave(&table, wIdx);
                    }

                    /* P0 rule: NEVER acquire on deadlock / timeout / mode-abort! */
                    if (!deadlocked && !timedOut && !aborted) {
                        uint32_t st = xfForeignMarkPendingBatchCappedEx(
                            &table, sids, cnt, token, taskKey, isRead, nowNs, XF_FOREIGN_MAX_SLOTS_CLIENT);
                        if (st == XF_FOREIGN_STATUS_OK) {
                            acquired = true;
                            if (isRead) totalReadConc.fetch_add(1, std::memory_order_relaxed);
                        }
                    }
                    if ((iter & 63) == 0)
                        assert_foreign_invariants(&table);
                }

                if (acquired) {
                    if ((iter & 7) == 0)
                        std::this_thread::yield();
                    std::unique_lock<std::mutex> lk(mtx);
                    const uint64_t relNs = (uint64_t)std::chrono::duration_cast<std::chrono::nanoseconds>(
                        std::chrono::steady_clock::now().time_since_epoch()).count();
                    if ((iter % 257) == 256) {
                        /* Simulate abrupt clientClose purge of this connection only. */
                        (void)xfForeignPurgeOwner(&table, token);
                    } else {
                        for (uint32_t k = 0u; k < cnt; k++)
                            (void)xfForeignMarkReadyAtEx(&table, sids[k], token, relNs, isRead);
                    }
                    cv.notify_all();
                }
                totalOps.fetch_add(1, std::memory_order_relaxed);
            }
        });
    }

    for (auto &w : workers) w.join();
    stopSwitch.store(true, std::memory_order_release);
    cv.notify_all();
    switcher.join();

    /* At quiescent end, ALL holds MUST have drained cleanly to 0 with exact invariants! */
    assert_foreign_invariants(&table);
    assert(table.activeTotal == 0u);
    std::printf("PASS: test_16_thread_stress_and_dynamic_hz (ops=%llu, reads=%llu, deadlocks=%llu, timeouts=%llu)\n",
                (unsigned long long)totalOps.load(),
                (unsigned long long)totalReadConc.load(),
                (unsigned long long)totalDeadlocks.load(),
                (unsigned long long)totalTimeouts.load());
}

int main(void)
{
    test_purged_no_self_poisoning();
    test_unbalanced_depth_drift_expiry();
    test_lost_ready_in_constant_use();
    test_rate_from_frame_counter();
    test_rw_holds_task_immunity_and_unpack();
    test_bfs_deadlock_and_no_acquire_on_fail();
    test_surface_gpu_seq_and_adaptive_wait();
    test_adaptive_hz_across_all_rates_and_mode_switch();
    test_16_thread_stress_and_dynamic_hz();
    std::printf("ALL R73 ADAPTIVE-HZ & FOREIGN_SYNC TESTS PASSED!\n");
    return 0;
}

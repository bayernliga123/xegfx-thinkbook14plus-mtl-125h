/*
 * xeflip_foreign_sync.h -- Pure integer C/C++ state machines for XeGfxAccel anti-flicker, CLWB coherency & HiDPI dirty rects:
 *   1. XfForeignSurfTable: 256-slot cross-process IOSurface GPU fence table (up to 8 distinct owners/slot,
 *      contiguous L1-hot slotSid[] scan array, exact activeTotal invariant, self-wait immune,
 *      stale/orphaned hold expiry by timestamp, age-aware timeout purge, LRU eviction, client-crash purge).
 *   2. Selector 4 ('XGDR' nvXeForeignSurfCtl) scalar packet unpacker (up to 28 packed uint32_t IOSurfaceIDs).
 *   3. XfWsDirtyTable: 64-slot WindowServer per-IOSurface dirty-rect accumulator (Selector 1 packed rect)
 *      with sticky full-frame flag so overlapping full+partial commits never lose full-frame damage.
 *   4. XfClwbSlot: per-GGTT-slot Meteor Lake Xe_LPD+ DRAM scanout CLWB coherency state machine enforcing
 *      full-surface flush before any partial dirty-rect narrowing (and full reset on map/home/clwb-off/invalid).
 *
 * Shared by xeflip_glue.inc (XeGfxAccel.kext) and host ASan+UBSan unit tests.
 */
#ifndef XEFLIP_FOREIGN_SYNC_H
#define XEFLIP_FOREIGN_SYNC_H

#include <stdint.h>
#include <stddef.h>

#define XF_FOREIGN_SLOTS              256u
#define XF_FOREIGN_MAX_OWNERS         8u
#define XF_FOREIGN_MAX_SIDS           28u
#define XF_FOREIGN_MAX_WAITERS        32u
#define XF_FOREIGN_MAX_WAITER_TARGETS 8u
#define XF_FOREIGN_MAX_SLOTS_CLIENT   96u
#define XF_FOREIGN_MAX_SLOTS_PRIV     160u
#define XF_FOREIGN_MAX_DEPTH_OWNER    128u
#define XF_FOREIGN_READER_YIELD_MAX_US 2000u

#define XF_FOREIGN_OP_PROBE         0u
#define XF_FOREIGN_OP_MARK_PENDING  1u
#define XF_FOREIGN_OP_MARK_READY    2u
#define XF_FOREIGN_OP_WAIT_READY    3u
#define XF_FOREIGN_OP_WAIT_AND_MARK 4u
/* 5 and the capability bits 18 and 19 belonged to a trial in 0.9.35 */
#define XF_FOREIGN_OP_JOB_START     6u /* the GPU gets a job that uses these surfaces, see xeflip_lock_jobs.h */
#define XF_FOREIGN_OP_JOB_END       7u /* the GPU is done with it */

/* ABI-compatible in[0] flags (bits 16..31) & v2 capability bits (0.9.19+, #1041/#1043). */
#define XF_FOREIGN_FLAG_READ_ONLY         (1u << 16)
#define XF_FOREIGN_CAP_READ_ONLY          (1u << 16)
#define XF_FOREIGN_CAP_NO_ACQUIRE_ON_FAIL (1u << 17)
#define XF_FOREIGN_CAP_LOCK_JOBS          (1u << 20) /* JOB_START and JOB_END are there, and CPU locks wait for jobs */
#define XF_FOREIGN_CAPS_V2                (XF_FOREIGN_CAP_READ_ONLY | XF_FOREIGN_CAP_NO_ACQUIRE_ON_FAIL)

/* WAIT_READY never marks. On 0.9.19+, WAIT_AND_MARK acquires ONLY on status 0 (OK),
 * and acquires ZERO holds on TIMEOUT (1), DEADLOCK (2), or CAP_REJECTED (3).
 * MARK_PENDING returns 0 or 3 when enabled. */
#define XF_FOREIGN_STATUS_OK           0u
#define XF_FOREIGN_STATUS_TIMEOUT      1u
#define XF_FOREIGN_STATUS_DEADLOCK     2u
#define XF_FOREIGN_STATUS_CAP_REJECTED 3u
#define XF_FOREIGN_STATUS_OFF   0x80000002u

#define XF_WS_DIRTY_SLOTS       64u

struct XfForeignOwner {
    uint64_t token;
    uint64_t taskKey;
    uint64_t seq;
    uint64_t lastProgressNs;
    uint64_t lastMarkNs;
    uint64_t oldestHoldNs;
    uint32_t count;      /* invariant: count == writeCount + readCount */
    uint32_t writeCount;
    uint32_t readCount;
    uint32_t timeoutHits;
    uint32_t writesDone; /* write holds released since the owner came from 0 to 1 */
};

struct XfForeignSlot {
    uint32_t sid;
    uint32_t total;
    uint32_t slotGen;       /* monotonic generation bumped on free/alloc/evict for readerWaiters safety */
    uint16_t readerWaiters; /* active READ_ONLY waiters currently blocked on this slot */
    uint64_t seq;
    struct XfForeignOwner owners[XF_FOREIGN_MAX_OWNERS];
};

struct XfForeignWaiter {
    uint64_t waiterToken;
    uint64_t waiterTaskKey;
    uint32_t targetCount;
    uint64_t targetTokens[XF_FOREIGN_MAX_WAITER_TARGETS];
    uint64_t targetTaskKeys[XF_FOREIGN_MAX_WAITER_TARGETS];
    uint8_t  rwCount;
    uint8_t  rwSlots[XF_FOREIGN_MAX_SIDS];
    uint32_t rwGens[XF_FOREIGN_MAX_SIDS];
};

struct XfForeignPurged {
    uint64_t token;
    uint32_t sid;
    uint32_t purgedDepth;      /* == purgedWriteDepth + purgedReadDepth */
    uint32_t purgedWriteDepth;
    uint32_t purgedReadDepth;
};

struct XfForeignSurfTable {
    /* Separate release history never reserves live slots or owner entries. */
    struct XfForeignPurged purged[XF_FOREIGN_SLOTS * XF_FOREIGN_MAX_OWNERS];
    uint32_t purgedCount;
    uint32_t nextVictim;
    uint32_t slotSid[XF_FOREIGN_SLOTS]; /* contiguous L1-hot mirror of slots[i].sid */
    struct XfForeignSlot slots[XF_FOREIGN_SLOTS];
    struct XfForeignWaiter waiters[XF_FOREIGN_MAX_WAITERS];
    uint64_t seq;
    uint64_t lastExpireSweepNs;
    uint32_t activeTotal;
    uint32_t activeWaiters;
    uint32_t ticketWaiters; /* waiters that want to hear of every released write, not only of the last */
    uint8_t  sidHint[64];
};

static inline void xfForeignZeroOwner(struct XfForeignOwner *ow)
{
    ow->token = 0ull;
    ow->taskKey = 0ull;
    ow->seq = 0ull;
    ow->lastProgressNs = 0ull;
    ow->lastMarkNs = 0ull;
    ow->oldestHoldNs = 0ull;
    ow->count = 0u;
    ow->writeCount = 0u;
    ow->readCount = 0u;
    ow->timeoutHits = 0u;
    ow->writesDone = 0u;
}

static inline void xfForeignZeroSlot(struct XfForeignSlot *sl)
{
    uint32_t o;
    sl->sid = 0u;
    sl->total = 0u;
    sl->readerWaiters = 0u;
    sl->seq = 0ull;
    for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
        xfForeignZeroOwner(&sl->owners[o]);
    }
}

static inline void xfForeignFreeSlot(struct XfForeignSurfTable *t, uint32_t idx)
{
    struct XfForeignSlot *sl = &t->slots[idx];
    t->slotSid[idx] = 0u;
    sl->sid = 0u;
    sl->seq = 0ull;
    sl->readerWaiters = 0u;
    sl->slotGen++;
}

static inline int xfForeignFindSlot(const struct XfForeignSurfTable *t, uint32_t sid)
{
    uint32_t h, i;
    if (!t || sid == 0u || t->activeTotal == 0u)
        return -1;
    h = (uint32_t)t->sidHint[sid & 63u];
    if (t->slotSid[h] == sid)
        return (int)h;
    for (i = 0u; i < XF_FOREIGN_SLOTS; i++) {
        if (t->slotSid[i] == sid)
            return (int)i;
    }
    return -1;
}

static inline void xfForeignInit(struct XfForeignSurfTable *t)
{
    uint32_t i;
    if (!t) return;
    for (i = 0u; i < XF_FOREIGN_SLOTS; i++) {
        t->slotSid[i] = 0u;
        t->slots[i].slotGen = 0u;
        xfForeignZeroSlot(&t->slots[i]);
    }
    for (i = 0u; i < XF_FOREIGN_MAX_WAITERS; i++) {
        uint32_t j;
        t->waiters[i].waiterToken = 0ull;
        t->waiters[i].waiterTaskKey = 0ull;
        t->waiters[i].targetCount = 0u;
        for (j = 0u; j < XF_FOREIGN_MAX_WAITER_TARGETS; j++) {
            t->waiters[i].targetTokens[j] = 0ull;
            t->waiters[i].targetTaskKeys[j] = 0ull;
        }
        t->waiters[i].rwCount = 0u;
        for (j = 0u; j < XF_FOREIGN_MAX_SIDS; j++) {
            t->waiters[i].rwSlots[j] = 0u;
            t->waiters[i].rwGens[j] = 0u;
        }
    }
    for (i = 0u; i < 64u; i++) {
        t->sidHint[i] = 0u;
    }
    t->purgedCount = t->nextVictim = 0u;
    t->seq = 0ull;
    t->lastExpireSweepNs = 0ull;
    t->activeTotal = 0u;
    t->activeWaiters = 0u;
    t->ticketWaiters = 0u;
}

static inline int xfForeignSameActor(uint64_t tokA, uint64_t taskA,
                                     uint64_t tokB, uint64_t taskB)
{
    if (tokA != 0ull && tokA == tokB)
        return 1;
    if (taskA != 0ull && taskA == taskB)
        return 1;
    return 0;
}

/* The foreign ABI carries no head. Mixed or unidentified batches use the panel budget. */
static inline int xfForeignHdmiOnly(const uint32_t *sids, uint32_t count, uint32_t copySid)
{
    return copySid && count == 1u && sids && sids[0] == copySid;
}

/* Pass a nonzero HDMI period only for an HDMI-associated wait. */
static inline uint32_t xfForeignWaitFrameUs(uint32_t panelFrameUs, uint32_t hdmiFrameUs)
{
    uint32_t base = (panelFrameUs != 0u) ? panelFrameUs : 11111u;
    if (base < 4000u) base = 4000u;
    if (base > 41667u) base = 41667u;
    if (hdmiFrameUs != 0u) {
        uint32_t h = hdmiFrameUs;
        if (h < 4000u) h = 4000u;
        if (h > 41667u) h = 41667u;
        if (h > base) base = h;
    }
    return base;
}

/* Effective foreign_surf wait timeout (us):
 *   cfgUs > 0  -> manual override clamped [100, 50000] us
 *   cfgUs <= 0 -> adaptive clamp((max(panelFrameUs, hdmiFrameUs) * 85) / 100, 4500, 16000) us */
static inline uint32_t xfForeignWaitEffUsEx(int cfgUs, uint32_t panelFrameUs, uint32_t hdmiFrameUs)
{
    uint32_t frameUs, eff;
    if (cfgUs > 0) {
        if (cfgUs < 100) return 100u;
        if (cfgUs > 50000) return 50000u;
        return (uint32_t)cfgUs;
    }
    frameUs = xfForeignWaitFrameUs(panelFrameUs, hdmiFrameUs);
    eff = (uint32_t)(((uint64_t)frameUs * 85ull) / 100ull);
    if (eff < 4500u) eff = 4500u;
    if (eff > 16000u) eff = 16000u;
    return eff;
}

static inline uint32_t xfForeignWaitEffUs(int cfgUs, uint32_t frameUs)
{
    return xfForeignWaitEffUsEx(cfgUs, frameUs, 0u);
}

/*
 * Unpack Selector 4 ('XGDR' nvXeForeignSurfCtl) input scalars:
 *   in[0]: low 8 bits = op, bits 8..15 = count (clamped to min((scalarInputCount - 1) * 2, 28)),
 *          bits 16..31 = flags (e.g. XF_FOREIGN_FLAG_READ_ONLY).
 *   in[1..scalarInputCount-1]: two uint32_t IOSurfaceIDs per uint64_t (lo32 then hi32).
 * Zero IOSurfaceIDs are skipped. Returns number of non-zero sids written to outSids.
 */
static inline uint32_t xfForeignUnpackEx(const uint64_t *in, uint32_t scalarInputCount,
                                         uint32_t *opOut, uint32_t *flagsOut,
                                         uint32_t outSids[XF_FOREIGN_MAX_SIDS])
{
    uint32_t op, flags, count, maxFromWords, k, n;
    if (!in || scalarInputCount < 1u) {
        if (opOut) *opOut = 0u;
        if (flagsOut) *flagsOut = 0u;
        return 0u;
    }
    op = (uint32_t)(in[0] & 0xffu);
    flags = (uint32_t)(in[0] & 0xffff0000u);
    if (opOut) *opOut = op;
    if (flagsOut) *flagsOut = flags;
    count = (uint32_t)((in[0] >> 8) & 0xffu);
    maxFromWords = (scalarInputCount >= 15u)
        ? XF_FOREIGN_MAX_SIDS
        : ((scalarInputCount > 1u) ? ((scalarInputCount - 1u) * 2u) : 0u);
    if (count > maxFromWords)
        count = maxFromWords;
    n = 0u;
    for (k = 0u; k < count; k++) {
        const uint64_t word = in[1u + (k >> 1)];
        const uint32_t sid = (k & 1u) ? (uint32_t)(word >> 32) : (uint32_t)(word & 0xffffffffu);
        if (sid != 0u) {
            if (outSids) outSids[n] = sid;
            n++;
        }
    }
    return n;
}

static inline uint32_t xfForeignUnpack(const uint64_t *in, uint32_t scalarInputCount,
                                       uint32_t *opOut, uint32_t outSids[XF_FOREIGN_MAX_SIDS])
{
    return xfForeignUnpackEx(in, scalarInputCount, opOut, NULL, outSids);
}

/*
 * Remove and return any stale purged[] counts for (sid, ownerToken) on new live acquisition.
 * Design contract (#1036 vs stateless Selector 4 v2 wire ABI #1041/#1043):
 *   Because MARK_READY carries no per-submission generation token on the wire, absorbing a
 *   MARK_READY into purged[] while a live hold (count > 0) exists causes guaranteed infinite
 *   self-poisoning whenever the expired submission's MARK_READY was genuinely lost. Clearing
 *   purged[] on 0 -> 1 and checking live holds first guarantees a healthy frame's MARK_READY
 *   is never eaten; purged[] absorbs late pre-purge releases only while no live hold exists.
 */
static inline uint32_t xfForeignTakePurgedEx(struct XfForeignSurfTable *t,
                                             uint32_t sid, uint64_t ownerToken,
                                             uint32_t *writeDepthOut, uint32_t *readDepthOut)
{
    uint32_t i;
    if (writeDepthOut) *writeDepthOut = 0u;
    if (readDepthOut) *readDepthOut = 0u;
    for (i = 0u; i < t->purgedCount; ++i) {
        if (t->purged[i].sid == sid && t->purged[i].token == ownerToken) {
            const uint32_t depth = t->purged[i].purgedDepth;
            if (writeDepthOut) *writeDepthOut = t->purged[i].purgedWriteDepth;
            if (readDepthOut) *readDepthOut = t->purged[i].purgedReadDepth;
            t->purged[i] = t->purged[--t->purgedCount];
            return depth;
        }
    }
    return 0u;
}

static inline uint32_t xfForeignTakePurged(struct XfForeignSurfTable *t,
                                           uint32_t sid, uint64_t ownerToken)
{
    return xfForeignTakePurgedEx(t, sid, ownerToken, NULL, NULL);
}

static inline void xfForeignRestorePurgedEx(struct XfForeignSurfTable *t,
                                            uint32_t sid, uint64_t ownerToken,
                                            uint32_t writeDepth, uint32_t readDepth)
{
    uint32_t i;
    const uint32_t capacity = XF_FOREIGN_SLOTS * XF_FOREIGN_MAX_OWNERS;
    uint32_t total = writeDepth + readDepth;
    if (total == 0u || sid == 0u || ownerToken == 0ull)
        return;
    for (i = 0u; i < t->purgedCount; ++i) {
        if (t->purged[i].sid == sid && t->purged[i].token == ownerToken) {
            struct XfForeignPurged *p = &t->purged[i];
            uint32_t rem = (p->purgedDepth < XF_FOREIGN_MAX_DEPTH_OWNER)
                ? (XF_FOREIGN_MAX_DEPTH_OWNER - p->purgedDepth) : 0u;
            uint32_t addW = writeDepth < rem ? writeDepth : rem;
            p->purgedWriteDepth += addW;
            rem -= addW;
            uint32_t addR = readDepth < rem ? readDepth : rem;
            p->purgedReadDepth += addR;
            p->purgedDepth = p->purgedWriteDepth + p->purgedReadDepth;
            return;
        }
    }
    if (i == capacity) {
        i = t->nextVictim;
        t->nextVictim = (i + 1u) % capacity;
    } else {
        ++t->purgedCount;
    }
    if (writeDepth > XF_FOREIGN_MAX_DEPTH_OWNER)
        writeDepth = XF_FOREIGN_MAX_DEPTH_OWNER;
    if (readDepth > XF_FOREIGN_MAX_DEPTH_OWNER - writeDepth)
        readDepth = XF_FOREIGN_MAX_DEPTH_OWNER - writeDepth;
    t->purged[i].sid = sid;
    t->purged[i].token = ownerToken;
    t->purged[i].purgedWriteDepth = writeDepth;
    t->purged[i].purgedReadDepth = readDepth;
    t->purged[i].purgedDepth = writeDepth + readDepth;
}

static inline void xfForeignRestorePurged(struct XfForeignSurfTable *t,
                                          uint32_t sid, uint64_t ownerToken, uint32_t depth)
{
    xfForeignRestorePurgedEx(t, sid, ownerToken, depth, 0u);
}

/* Allow overlapping pipelined frames while MARK_READY makes progress, but expire
 * idle holds (staleNs since max(lastMarkNs, lastProgressNs)) or wedged holds with
 * zero MARK_READY progress for 5 * staleNs.
 * Divide the elapsed time to avoid overflowing 5 * staleNs. */
static inline int xfForeignOwnerStale(const struct XfForeignOwner *owner,
                                      uint64_t nowNs, uint64_t staleNs)
{
    const uint64_t lastActNs = (owner->lastProgressNs > owner->lastMarkNs)
        ? owner->lastProgressNs : owner->lastMarkNs;
    return staleNs && ((lastActNs && nowNs >= lastActNs &&
                        nowNs - lastActNs >= staleNs) ||
                       (owner->lastProgressNs && nowNs >= owner->lastProgressNs &&
                        (nowNs - owner->lastProgressNs) / 5u >= staleNs));
}

static inline uint32_t xfForeignExpireOwner(struct XfForeignSurfTable *t,
                                            struct XfForeignSlot *sl, struct XfForeignOwner *ow)
{
    const uint32_t c = ow->count;
    const uint32_t wc = ow->writeCount;
    const uint32_t rc = ow->readCount;
    xfForeignRestorePurgedEx(t, sl->sid, ow->token, wc, rc);
    xfForeignZeroOwner(ow);
    sl->total -= c;
    t->activeTotal -= c;
    return c;
}

static inline uint32_t xfForeignExpireStale(struct XfForeignSurfTable *t,
                                            uint64_t nowNs, uint64_t staleNs)
{
    uint32_t i, o, expired = 0u;
    if (!t || staleNs == 0ull || nowNs == 0ull || t->activeTotal == 0u)
        return 0u;
    if (nowNs > t->lastExpireSweepNs)
        t->lastExpireSweepNs = nowNs;

    for (i = 0u; i < XF_FOREIGN_SLOTS; i++) {
        struct XfForeignSlot *sl;
        if (t->slotSid[i] == 0u)
            continue;
        sl = &t->slots[i];
        if (sl->total == 0u) {
            xfForeignFreeSlot(t, i);
            continue;
        }
        for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            if (sl->owners[o].count && xfForeignOwnerStale(&sl->owners[o], nowNs, staleNs)) {
                expired += xfForeignExpireOwner(t, sl, &sl->owners[o]);
            }
        }
        if (sl->total == 0u) {
            xfForeignFreeSlot(t, i);
        }
    }
    return expired;
}

static inline uint32_t xfForeignExpireStaleRateLimited(struct XfForeignSurfTable *t,
                                                       uint64_t nowNs, uint64_t staleNs)
{
    uint64_t minIntervalNs;
    if (!t || staleNs == 0ull || nowNs == 0ull || t->activeTotal == 0u)
        return 0u;
    minIntervalNs = staleNs >> 2; /* 50 ms at default staleNs=200 ms */
    if (minIntervalNs == 0ull)
        minIntervalNs = 1ull;
    if (t->lastExpireSweepNs != 0ull && nowNs >= t->lastExpireSweepNs &&
        (nowNs - t->lastExpireSweepNs) < minIntervalNs)
        return 0u;
    return xfForeignExpireStale(t, nowNs, staleNs);
}

/*
 * Count how many distinct slots currently hold an active entry for ownerToken.
 */
static inline uint32_t xfForeignCountOwnerSlots(const struct XfForeignSurfTable *t,
                                                uint64_t ownerToken)
{
    uint32_t i, o, n = 0u;
    if (!t || ownerToken == 0ull || t->activeTotal == 0u)
        return 0u;
    for (i = 0u; i < XF_FOREIGN_SLOTS; i++) {
        const struct XfForeignSlot *sl;
        if (t->slotSid[i] == 0u)
            continue;
        sl = &t->slots[i];
        if (sl->total == 0u)
            continue;
        for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            if (sl->owners[o].token == ownerToken && sl->owners[o].count > 0u) {
                n++;
                break;
            }
        }
    }
    return n;
}

struct XfForeignUndo {
    uint32_t slot, owner, sid;
    uint32_t clearedPurgedWrite, clearedPurgedRead;
    uint32_t isReadOnly, wasZero;
    uint32_t prevSlotGen;
    uint8_t  prevHint;
    uint64_t token, taskKey;
    uint64_t slotSeq, ownerSeq, lastMarkNs;
};

static inline void xfForeignSaveMark(const struct XfForeignSurfTable *t, uint32_t i,
                                     uint32_t o, uint32_t sid, uint64_t token,
                                     int isReadOnly, int wasZero,
                                     uint32_t clearedW, uint32_t clearedR,
                                     struct XfForeignUndo *undo)
{
    if (!undo) return;
    undo->slot = i;
    undo->owner = o;
    undo->sid = sid;
    undo->clearedPurgedWrite = clearedW;
    undo->clearedPurgedRead = clearedR;
    undo->isReadOnly = isReadOnly ? 1u : 0u;
    undo->wasZero = wasZero ? 1u : 0u;
    undo->prevSlotGen = t->slots[i].slotGen;
    undo->prevHint = t->sidHint[sid & 63u];
    undo->token = token;
    undo->taskKey = t->slots[i].owners[o].taskKey;
    undo->slotSeq = t->slots[i].seq;
    undo->ownerSeq = t->slots[i].owners[o].seq;
    undo->lastMarkNs = t->slots[i].owners[o].lastMarkNs;
}

/*
 * Increment hold count for (sid, ownerToken, ownerTaskKey, isReadOnly) at monotonic timestamp nowNs.
 * Clears any stale t->purged[] entry for (sid, ownerToken) so a new healthy frame's MARK_READY
 * is never swallowed. Tracks oldestHoldNs (set on 0 -> 1, cleared ONLY when hold drains to 0)
 * and separate writeCount / readCount (invariant: count == writeCount + readCount).
 */
static inline int xfForeignMarkPendingAtLoggedEx(struct XfForeignSurfTable *t, uint32_t sid,
                                                 uint64_t ownerToken, uint64_t ownerTaskKey,
                                                 int isReadOnly, uint64_t nowNs,
                                                 uint32_t maxClientSlots, int *evictedOut,
                                                 struct XfForeignUndo *undo)
{
    int found = -1, empty = -1, lru = 0;
    uint32_t i, o, hint;
    struct XfForeignSlot *sl;

    if (evictedOut) *evictedOut = 0;
    if (!t || sid == 0u || ownerToken == 0ull)
        return 0;

    hint = (uint32_t)t->sidHint[sid & 63u];
    if (t->activeTotal > 0u && t->slotSid[hint] == sid) {
        found = (int)hint;
    } else {
        for (i = 0u; i < XF_FOREIGN_SLOTS; i++) {
            const uint32_t cur = t->slotSid[i];
            if (cur == sid) {
                found = (int)i;
                break;
            }
            if (empty < 0 && cur == 0u)
                empty = (int)i;
            if (cur != 0u &&
                (t->slotSid[lru] == 0u || t->slots[i].seq < t->slots[lru].seq)) {
                lru = (int)i;
            }
        }
    }

    if (found >= 0) {
        int ownerIdx = -1, ownerEmpty = -1, ownerLru = 0;
        sl = &t->slots[found];
        for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            if (sl->owners[o].token == ownerToken && sl->owners[o].count > 0u) {
                ownerIdx = (int)o;
                break;
            }
            if (ownerEmpty < 0 && sl->owners[o].count == 0u)
                ownerEmpty = (int)o;
            if (sl->owners[o].count > 0u &&
                (sl->owners[ownerLru].count == 0u || sl->owners[o].seq < sl->owners[ownerLru].seq)) {
                ownerLru = (int)o;
            }
        }
        if (ownerIdx >= 0) {
            uint32_t cw = 0u, cr = 0u;
            if (sl->owners[ownerIdx].count == 0xffffffffu ||
                sl->total == 0xffffffffu || t->activeTotal == 0xffffffffu)
                return 0;
            if (maxClientSlots > 0u && sl->owners[ownerIdx].count >= XF_FOREIGN_MAX_DEPTH_OWNER)
                return 0;
            (void)xfForeignTakePurgedEx(t, sid, ownerToken, &cw, &cr);
            xfForeignSaveMark(t, (uint32_t)found, (uint32_t)ownerIdx, sid, ownerToken,
                              isReadOnly, 0, cw, cr, undo);
            t->sidHint[sid & 63u] = (uint8_t)found;
            sl->seq = ++t->seq;
            sl->owners[ownerIdx].count++;
            if (isReadOnly) sl->owners[ownerIdx].readCount++;
            else            sl->owners[ownerIdx].writeCount++;
            if (ownerTaskKey != 0ull && sl->owners[ownerIdx].taskKey == 0ull)
                sl->owners[ownerIdx].taskKey = ownerTaskKey;
            sl->owners[ownerIdx].seq = sl->seq;
            sl->owners[ownerIdx].lastMarkNs = nowNs;
            sl->total++;
            t->activeTotal++;
            return 1;
        }
        if (maxClientSlots > 0u && xfForeignCountOwnerSlots(t, ownerToken) >= maxClientSlots)
            return 0;
        if (ownerEmpty >= 0) {
            uint32_t cw = 0u, cr = 0u;
            if (sl->total == 0xffffffffu || t->activeTotal == 0xffffffffu)
                return 0;
            (void)xfForeignTakePurgedEx(t, sid, ownerToken, &cw, &cr);
            xfForeignSaveMark(t, (uint32_t)found, (uint32_t)ownerEmpty, sid, ownerToken,
                              isReadOnly, 1, cw, cr, undo);
            t->sidHint[sid & 63u] = (uint8_t)found;
            sl->seq = ++t->seq;
            sl->owners[ownerEmpty].token = ownerToken;
            sl->owners[ownerEmpty].taskKey = ownerTaskKey;
            sl->owners[ownerEmpty].count = 1u;
            sl->owners[ownerEmpty].writeCount = isReadOnly ? 0u : 1u;
            sl->owners[ownerEmpty].readCount = isReadOnly ? 1u : 0u;
            sl->owners[ownerEmpty].timeoutHits = 0u;
            sl->owners[ownerEmpty].seq = sl->seq;
            sl->owners[ownerEmpty].oldestHoldNs = nowNs;
            sl->owners[ownerEmpty].lastProgressNs = nowNs;
            sl->owners[ownerEmpty].lastMarkNs = nowNs;
            sl->total++;
            t->activeTotal++;
            return 1;
        }
        if (maxClientSlots) return 0;
        /* All 8 owners occupied: evict LRU owner while keeping exact total/activeTotal. */
        {
            const uint32_t oldCnt = sl->owners[ownerLru].count;
            (void)xfForeignTakePurged(t, sid, ownerToken);
            t->sidHint[sid & 63u] = (uint8_t)found;
            sl->total -= oldCnt;
            t->activeTotal -= oldCnt;
            sl->seq = ++t->seq;
            sl->owners[ownerLru].token = ownerToken;
            sl->owners[ownerLru].taskKey = ownerTaskKey;
            sl->owners[ownerLru].count = 1u;
            sl->owners[ownerLru].writeCount = isReadOnly ? 0u : 1u;
            sl->owners[ownerLru].readCount = isReadOnly ? 1u : 0u;
            sl->owners[ownerLru].timeoutHits = 0u;
            sl->owners[ownerLru].writesDone = 0u;
            sl->owners[ownerLru].seq = sl->seq;
            sl->owners[ownerLru].oldestHoldNs = nowNs;
            sl->owners[ownerLru].lastProgressNs = nowNs;
            sl->owners[ownerLru].lastMarkNs = nowNs;
            sl->total++;
            t->activeTotal++;
            if (evictedOut) *evictedOut = 1;
            return 1;
        }
    }

    if (maxClientSlots > 0u && xfForeignCountOwnerSlots(t, ownerToken) >= maxClientSlots)
        return 0;

    if (empty >= 0) {
        if (t->activeTotal == 0xffffffffu)
            return 0;
        found = empty;
        sl = &t->slots[empty];
    } else {
        if (maxClientSlots) return 0;
        found = lru;
        sl = &t->slots[lru];
        if (sl->total > 0u) {
            t->activeTotal -= sl->total;
            if (evictedOut) *evictedOut = 1;
        }
        xfForeignZeroSlot(sl);
    }

    {
        uint32_t cw = 0u, cr = 0u;
        (void)xfForeignTakePurgedEx(t, sid, ownerToken, &cw, &cr);
        xfForeignSaveMark(t, (uint32_t)found, 0u, sid, ownerToken, isReadOnly, 1, cw, cr, undo);
    }
    t->slotSid[found] = sid;
    t->sidHint[sid & 63u] = (uint8_t)found;
    sl->sid = sid;
    sl->readerWaiters = 0u;
    sl->slotGen++;
    sl->seq = ++t->seq;
    sl->total = 1u;
    sl->owners[0].token = ownerToken;
    sl->owners[0].taskKey = ownerTaskKey;
    sl->owners[0].count = 1u;
    sl->owners[0].writeCount = isReadOnly ? 0u : 1u;
    sl->owners[0].readCount = isReadOnly ? 1u : 0u;
    sl->owners[0].timeoutHits = 0u;
    sl->owners[0].seq = sl->seq;
    sl->owners[0].oldestHoldNs = nowNs;
    sl->owners[0].lastProgressNs = nowNs;
    sl->owners[0].lastMarkNs = nowNs;
    t->activeTotal++;
    return 1;
}

static inline int xfForeignMarkPendingAtLogged(struct XfForeignSurfTable *t, uint32_t sid,
                                               uint64_t ownerToken, uint64_t nowNs,
                                               uint32_t maxClientSlots, int *evictedOut,
                                               struct XfForeignUndo *undo)
{
    return xfForeignMarkPendingAtLoggedEx(t, sid, ownerToken, 0ull, 0, nowNs,
                                          maxClientSlots, evictedOut, undo);
}

static inline int xfForeignMarkPendingAtCapped(struct XfForeignSurfTable *t, uint32_t sid,
                                               uint64_t ownerToken, uint64_t nowNs,
                                               uint32_t maxClientSlots, int *evictedOut)
{
    return xfForeignMarkPendingAtLoggedEx(t, sid, ownerToken, 0ull, 0, nowNs,
                                          maxClientSlots, evictedOut, NULL);
}

/* Caller holds the table lock. Acquires the entire batch atomically or rolls back every
 * increment (including writeCount/readCount/oldestHoldNs/purged[] history).
 * NEVER grants conflicting ownership on deadlock or timeout. */
static inline uint32_t xfForeignMarkPendingBatchCappedEx(struct XfForeignSurfTable *t,
    const uint32_t *sids, uint32_t count, uint64_t token, uint64_t taskKey,
    int isReadOnly, uint64_t nowNs, uint32_t cap)
{
    struct XfForeignUndo log[XF_FOREIGN_MAX_SIDS];
    uint32_t k;
    if (!t || !sids || !token || !cap || count > XF_FOREIGN_MAX_SIDS)
        return XF_FOREIGN_STATUS_CAP_REJECTED;
    for (k = 0; k < count; ++k) {
        if (xfForeignMarkPendingAtLoggedEx(t, sids[k], token, taskKey, isReadOnly, nowNs, cap, NULL, &log[k]))
            continue;
        while (k) {
            const struct XfForeignUndo *u = &log[--k];
            struct XfForeignSlot *sl = &t->slots[u->slot];
            struct XfForeignOwner *ow = &sl->owners[u->owner];
            ow->seq = u->ownerSeq;
            ow->lastMarkNs = u->lastMarkNs;
            ow->taskKey = u->taskKey;
            if (u->isReadOnly) {
                if (ow->readCount > 0u) --ow->readCount;
            } else {
                if (ow->writeCount > 0u) --ow->writeCount;
            }
            if (--ow->count == 0u || u->wasZero)
                xfForeignZeroOwner(ow);
            sl->seq = u->slotSeq;
            t->sidHint[u->sid & 63u] = u->prevHint;
            if (--sl->total == 0u) {
                sl->sid = t->slotSid[u->slot] = 0u;
                sl->slotGen = u->prevSlotGen;
                sl->readerWaiters = 0u;
            }
            --t->activeTotal;
            --t->seq;
            if (u->clearedPurgedWrite > 0u || u->clearedPurgedRead > 0u)
                xfForeignRestorePurgedEx(t, u->sid, u->token, u->clearedPurgedWrite, u->clearedPurgedRead);
        }
        return XF_FOREIGN_STATUS_CAP_REJECTED;
    }
    return XF_FOREIGN_STATUS_OK;
}

static inline uint32_t xfForeignMarkPendingBatchCapped(struct XfForeignSurfTable *t,
    const uint32_t *sids, uint32_t count, uint64_t token, uint64_t nowNs,
    uint32_t cap, int deadlocked, int timedOut)
{
    if (deadlocked) return XF_FOREIGN_STATUS_DEADLOCK;
    if (timedOut)   return XF_FOREIGN_STATUS_TIMEOUT;
    return xfForeignMarkPendingBatchCappedEx(t, sids, count, token, 0ull, 0, nowNs, cap);
}

static inline int xfForeignMarkPendingAt(struct XfForeignSurfTable *t, uint32_t sid,
                                         uint64_t ownerToken, uint64_t nowNs, int *evictedOut)
{
    return xfForeignMarkPendingAtCapped(t, sid, ownerToken, nowNs, 0u, evictedOut);
}

/*
 * Decrement hold count for (sid, ownerToken) at monotonic timestamp nowNs.
 * Checks live holds FIRST so a healthy frame's MARK_READY is NEVER eaten by t->purged[].
 * Enforces exact hold class matching (P1-4): READ_ONLY only decrements readCount, WRITE only
 * decrements writeCount (zero cross-class consumption).
 * Only allows t->purged[] to absorb a late MARK_READY when no live hold of that class exists.
 */
static inline int xfForeignMarkReadyAtEx(struct XfForeignSurfTable *t, uint32_t sid,
                                         uint64_t ownerToken, uint64_t nowNs, int isReadOnly)
{
    uint32_t i, o;
    int hasLiveOwner = 0;
    if (!t || sid == 0u || ownerToken == 0ull)
        return 0;

    if (t->activeTotal > 0u) {
        const int slotIdx = xfForeignFindSlot(t, sid);
        if (slotIdx >= 0) {
            struct XfForeignSlot *sl = &t->slots[slotIdx];
            if (sl->total > 0u) {
                t->sidHint[sid & 63u] = (uint8_t)slotIdx;
                for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
                    struct XfForeignOwner *ow = &sl->owners[o];
                    if (ow->token == ownerToken && ow->count > 0u) {
                        const uint32_t prevWrite = ow->writeCount;
                        int wakeNeeded = 0;
                        hasLiveOwner = 1;
                        if (isReadOnly) {
                            if (ow->readCount == 0u)
                                return 0; /* Never allow READ_ONLY release to consume a WRITE hold */
                            ow->readCount--;
                        } else {
                            if (ow->writeCount == 0u)
                                return 0; /* Never allow WRITE release to consume a READ_ONLY hold */
                            ow->writeCount--;
                            ow->writesDone++;
                            wakeNeeded = t->ticketWaiters > 0u;
                        }
                        ow->count--;
                        if (ow->count == 0u) {
                            xfForeignZeroOwner(ow);
                            wakeNeeded = 1;
                        } else {
                            /* a released read is no sign that the writes of this owner move on */
                            if ((!isReadOnly || ow->writeCount == 0u) && nowNs > ow->lastProgressNs)
                                ow->lastProgressNs = nowNs;
                            if (prevWrite > 0u && ow->writeCount == 0u)
                                wakeNeeded = 1;
                        }
                        sl->total--;
                        t->activeTotal--;
                        if (sl->total == 0u) {
                            xfForeignFreeSlot(t, (uint32_t)slotIdx);
                            return 2;
                        }
                        return wakeNeeded ? 1 : 0;
                    }
                }
            }
        }
    }

    if (hasLiveOwner)
        return 0;

    /* No live hold exists for (sid, ownerToken): absorb late pre-purge MARK_READY of matching class. */
    for (i = 0u; i < t->purgedCount; ++i) {
        if (t->purged[i].sid == sid && t->purged[i].token == ownerToken) {
            if (isReadOnly) {
                if (t->purged[i].purgedReadDepth == 0u)
                    return 0;
                t->purged[i].purgedReadDepth--;
            } else {
                if (t->purged[i].purgedWriteDepth == 0u)
                    return 0;
                t->purged[i].purgedWriteDepth--;
            }
            t->purged[i].purgedDepth = t->purged[i].purgedWriteDepth + t->purged[i].purgedReadDepth;
            if (t->purged[i].purgedDepth == 0u)
                t->purged[i] = t->purged[--t->purgedCount];
            return 0;
        }
    }
    return 0;
}

static inline int xfForeignMarkReadyAt(struct XfForeignSurfTable *t, uint32_t sid,
                                       uint64_t ownerToken, uint64_t nowNs)
{
    return xfForeignMarkReadyAtEx(t, sid, ownerToken, nowNs, 0);
}

static inline int xfForeignMarkReady(struct XfForeignSurfTable *t, uint32_t sid,
                                     uint64_t ownerToken)
{
    return xfForeignMarkReadyAtEx(t, sid, ownerToken, 0ull, 0);
}

/*
 * Wait-for graph cycle detection (bounded iterative BFS across ALL XF_FOREIGN_MAX_WAITERS
 * waiter entries and ALL multi-holder target edges per waiter).
 * Queue stores ONLY waiter indices (0..XF_FOREIGN_MAX_WAITERS-1), gated by visitedMask,
 * so queue length is mathematically bounded to <= XF_FOREIGN_MAX_WAITERS (32) and can
 * never overflow regardless of non-waiting terminal actors.
 */
static inline int xfForeignWouldDeadlockEx(const struct XfForeignSurfTable *t,
                                           uint64_t waiterToken, uint64_t waiterTaskKey,
                                           uint64_t targetToken, uint64_t targetTaskKey)
{
    uint8_t qIdx[XF_FOREIGN_MAX_WAITERS];
    uint32_t head = 0u, tail = 0u, visitedMask = 0u, i, j, k;
    if (!t || waiterToken == 0ull || targetToken == 0ull)
        return 0;
    if (xfForeignSameActor(waiterToken, waiterTaskKey, targetToken, targetTaskKey))
        return 0;
    for (i = 0u; i < XF_FOREIGN_MAX_WAITERS; i++) {
        if (t->waiters[i].waiterToken == 0ull || t->waiters[i].targetCount == 0u)
            continue;
        if (xfForeignSameActor(t->waiters[i].waiterToken, t->waiters[i].waiterTaskKey,
                               targetToken, targetTaskKey)) {
            visitedMask |= (1u << i);
            if (tail < XF_FOREIGN_MAX_WAITERS)
                qIdx[tail++] = (uint8_t)i;
        }
    }
    while (head < tail) {
        const uint32_t wi = (uint32_t)qIdx[head++];
        const uint32_t tc = (t->waiters[wi].targetCount <= XF_FOREIGN_MAX_WAITER_TARGETS)
            ? t->waiters[wi].targetCount : XF_FOREIGN_MAX_WAITER_TARGETS;
        for (j = 0u; j < tc; j++) {
            const uint64_t nextTok = t->waiters[wi].targetTokens[j];
            const uint64_t nextTask = t->waiters[wi].targetTaskKeys[j];
            if (nextTok == 0ull)
                continue;
            if (xfForeignSameActor(nextTok, nextTask, waiterToken, waiterTaskKey))
                return 1;
            for (k = 0u; k < XF_FOREIGN_MAX_WAITERS; k++) {
                if (visitedMask & (1u << k))
                    continue;
                if (t->waiters[k].waiterToken == 0ull || t->waiters[k].targetCount == 0u)
                    continue;
                if (xfForeignSameActor(t->waiters[k].waiterToken, t->waiters[k].waiterTaskKey,
                                       nextTok, nextTask)) {
                    visitedMask |= (1u << k);
                    if (tail < XF_FOREIGN_MAX_WAITERS)
                        qIdx[tail++] = (uint8_t)k;
                }
            }
        }
    }
    return 0;
}

static inline int xfForeignWouldDeadlock(const struct XfForeignSurfTable *t,
                                         uint64_t waiterToken, uint64_t targetToken)
{
    return xfForeignWouldDeadlockEx(t, waiterToken, 0ull, targetToken, 0ull);
}

static inline int xfForeignOwnerBlocks(const struct XfForeignOwner *ow,
                                       uint64_t selfToken, uint64_t selfTaskKey,
                                       int waiterIsReadOnly)
{
    if (ow->count == 0u)
        return 0;
    if (xfForeignSameActor(ow->token, ow->taskKey, selfToken, selfTaskKey))
        return 0;
    if (waiterIsReadOnly)
        return (ow->writeCount > 0u) ? 1 : 0;
    return (ow->writeCount > 0u || ow->readCount > 0u) ? 1 : 0;
}

/*
 * Find blocking foreign holder for sids[0..count-1] with read-vs-write & per-task self-wait immunity.
 * Readers (waiterIsReadOnly != 0) wait ONLY on foreign writeCount > 0.
 * Writers (waiterIsReadOnly == 0) wait on foreign writeCount > 0 || readCount > 0.
 * When wouldDeadlockOut != NULL, checks ALL blocking foreign holders via BFS for cycles.
 */
static inline uint64_t xfForeignFindHolderEx(const struct XfForeignSurfTable *t,
                                             const uint32_t *sids, uint32_t count,
                                             uint64_t selfToken, uint64_t selfTaskKey,
                                             int waiterIsReadOnly,
                                             uint64_t *holderTaskKeyOut,
                                             int *wouldDeadlockOut)
{
    uint32_t k, o;
    uint64_t firstTok = 0ull, firstTask = 0ull;
    if (holderTaskKeyOut) *holderTaskKeyOut = 0ull;
    if (wouldDeadlockOut) *wouldDeadlockOut = 0;
    if (!t || !sids || count == 0u || t->activeTotal == 0u)
        return 0ull;

    for (k = 0u; k < count; k++) {
        const uint32_t sid = sids[k];
        uint32_t prev, dup = 0u;
        int slotIdx;
        const struct XfForeignSlot *sl;
        if (sid == 0u) continue;
        /* P1-6: deduplicate SIDs within one batch so each blocking owner is credited at most once per timeout. */
        for (prev = 0u; prev < k; prev++) {
            if (sids[prev] == sid) { dup = 1u; break; }
        }
        if (dup) continue;
        slotIdx = xfForeignFindSlot(t, sid);
        if (slotIdx < 0)
            continue;
        sl = &t->slots[slotIdx];
        if (sl->total == 0u)
            continue;
        for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            const struct XfForeignOwner *ow = &sl->owners[o];
            if (!xfForeignOwnerBlocks(ow, selfToken, selfTaskKey, waiterIsReadOnly))
                continue;
            if (firstTok == 0ull) {
                firstTok = ow->token;
                firstTask = ow->taskKey;
            }
            if (wouldDeadlockOut) {
                if (xfForeignWouldDeadlockEx(t, selfToken, selfTaskKey, ow->token, ow->taskKey)) {
                    *wouldDeadlockOut = 1;
                    if (holderTaskKeyOut) *holderTaskKeyOut = ow->taskKey;
                    return ow->token;
                }
            } else {
                if (holderTaskKeyOut) *holderTaskKeyOut = firstTask;
                return firstTok;
            }
        }
    }
    if (holderTaskKeyOut) *holderTaskKeyOut = firstTask;
    return firstTok;
}

static inline uint64_t xfForeignFindForeignHolder(const struct XfForeignSurfTable *t,
                                                  const uint32_t *sids, uint32_t count,
                                                  uint64_t selfToken)
{
    return xfForeignFindHolderEx(t, sids, count, selfToken, 0ull, 0, NULL, NULL);
}

static inline int xfForeignHasForeignHoldEx(const struct XfForeignSurfTable *t,
                                            const uint32_t *sids, uint32_t count,
                                            uint64_t selfToken, uint64_t selfTaskKey,
                                            int waiterIsReadOnly)
{
    return xfForeignFindHolderEx(t, sids, count, selfToken, selfTaskKey,
                                 waiterIsReadOnly, NULL, NULL) != 0ull ? 1 : 0;
}

/*
 * Returns 1 iff any sid in sids[0..count-1] has an active hold owned by any token != selfToken.
 * Holds owned by selfToken are ignored (self-wait immune).
 */
static inline int xfForeignHasForeignHold(const struct XfForeignSurfTable *t,
                                          const uint32_t *sids, uint32_t count,
                                          uint64_t selfToken)
{
    return xfForeignFindForeignHolder(t, sids, count, selfToken) != 0ull ? 1 : 0;
}

/*
 * Register an active wait entry capturing ALL unique blocking foreign holders across
 * sids[0..count-1] (up to XF_FOREIGN_MAX_WAITER_TARGETS) so reverse-direction multi-holder
 * cycles (A -> {B, C} while C -> A) are always detected.
 * Returns slot index [0..XF_FOREIGN_MAX_WAITERS-1], or -1 if the waiter table is full.
 */
static inline int xfForeignWaiterEnterForSids(struct XfForeignSurfTable *t,
                                              uint64_t waiterToken, uint64_t waiterTaskKey,
                                              const uint32_t *sids, uint32_t count,
                                              int waiterIsReadOnly)
{
    uint32_t i, k, o, m, tc = 0u, rwc = 0u;
    int slot = -1;
    if (!t || waiterToken == 0ull || !sids || count == 0u)
        return -1;
    for (i = 0u; i < XF_FOREIGN_MAX_WAITERS; i++) {
        if (t->waiters[i].waiterToken == 0ull) {
            slot = (int)i;
            break;
        }
    }
    if (slot < 0)
        return -1;
    t->waiters[slot].waiterToken = waiterToken;
    t->waiters[slot].waiterTaskKey = waiterTaskKey;
    t->waiters[slot].targetCount = 0u;
    t->waiters[slot].rwCount = 0u;
    for (k = 0u; k < count; k++) {
        const uint32_t sid = sids[k];
        uint32_t prev, dupSid = 0u;
        int slotIdx;
        struct XfForeignSlot *sl;
        int slotBlocked = 0;
        if (sid == 0u) continue;
        for (prev = 0u; prev < k; prev++) {
            if (sids[prev] == sid) { dupSid = 1u; break; }
        }
        if (dupSid) continue;
        slotIdx = xfForeignFindSlot(t, sid);
        if (slotIdx < 0) continue;
        sl = &t->slots[slotIdx];
        if (sl->total == 0u) continue;
        t->sidHint[sid & 63u] = (uint8_t)slotIdx;
        for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            const struct XfForeignOwner *ow = &sl->owners[o];
            int dup = 0;
            if (!xfForeignOwnerBlocks(ow, waiterToken, waiterTaskKey, waiterIsReadOnly))
                continue;
            slotBlocked = 1;
            if (tc < XF_FOREIGN_MAX_WAITER_TARGETS) {
                for (m = 0u; m < tc; m++) {
                    if (xfForeignSameActor(t->waiters[slot].targetTokens[m],
                                           t->waiters[slot].targetTaskKeys[m],
                                           ow->token, ow->taskKey)) {
                        dup = 1;
                        break;
                    }
                }
                if (!dup) {
                    t->waiters[slot].targetTokens[tc] = ow->token;
                    t->waiters[slot].targetTaskKeys[tc] = ow->taskKey;
                    tc++;
                }
            }
        }
        if (waiterIsReadOnly && slotBlocked && rwc < XF_FOREIGN_MAX_SIDS) {
            if (sl->readerWaiters < 0xffffu) {
                sl->readerWaiters++;
                t->waiters[slot].rwSlots[rwc] = (uint8_t)slotIdx;
                t->waiters[slot].rwGens[rwc] = sl->slotGen;
                rwc++;
            }
        }
    }
    if (tc == 0u) {
        for (k = 0u; k < rwc; k++) {
            struct XfForeignSlot *sl = &t->slots[t->waiters[slot].rwSlots[k]];
            if (sl->slotGen == t->waiters[slot].rwGens[k] && sl->readerWaiters > 0u)
                sl->readerWaiters--;
        }
        t->waiters[slot].waiterToken = 0ull;
        t->waiters[slot].waiterTaskKey = 0ull;
        t->waiters[slot].rwCount = 0u;
        return -1;
    }
    t->waiters[slot].targetCount = tc;
    t->waiters[slot].rwCount = (uint8_t)rwc;
    return slot;
}

/* Bounded reader-fairness predicate (r74): returns 1 iff caller (writer) already holds
 * writeCount > 0 on at least one sid in sids[0..count-1] that currently has waiting
 * READ_ONLY readers (sl->readerWaiters > 0). */
static inline int xfForeignWriterShouldYield(const struct XfForeignSurfTable *t,
                                             const uint32_t *sids, uint32_t count,
                                             uint64_t selfToken, uint64_t selfTaskKey)
{
    uint32_t k, o;
    if (!t || !sids || count == 0u || selfToken == 0ull || t->activeTotal == 0u)
        return 0;
    for (k = 0u; k < count; k++) {
        const uint32_t sid = sids[k];
        int slotIdx;
        const struct XfForeignSlot *sl;
        if (sid == 0u) continue;
        slotIdx = xfForeignFindSlot(t, sid);
        if (slotIdx < 0) continue;
        sl = &t->slots[slotIdx];
        if (sl->total == 0u || sl->readerWaiters == 0u)
            continue;
        for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            const struct XfForeignOwner *ow = &sl->owners[o];
            if (ow->writeCount > 0u &&
                xfForeignSameActor(ow->token, ow->taskKey, selfToken, selfTaskKey)) {
                return 1;
            }
        }
    }
    return 0;
}

static inline int xfForeignWaiterEnterEx(struct XfForeignSurfTable *t,
                                         uint64_t waiterToken, uint64_t waiterTaskKey,
                                         uint64_t targetToken, uint64_t targetTaskKey)
{
    uint32_t i;
    if (!t || waiterToken == 0ull || targetToken == 0ull)
        return -1;
    for (i = 0u; i < XF_FOREIGN_MAX_WAITERS; i++) {
        if (t->waiters[i].waiterToken == 0ull) {
            t->waiters[i].waiterToken = waiterToken;
            t->waiters[i].waiterTaskKey = waiterTaskKey;
            t->waiters[i].targetCount = 1u;
            t->waiters[i].targetTokens[0] = targetToken;
            t->waiters[i].targetTaskKeys[0] = targetTaskKey;
            t->waiters[i].rwCount = 0u;
            return (int)i;
        }
    }
    return -1;
}

static inline int xfForeignWaiterEnter(struct XfForeignSurfTable *t,
                                       uint64_t waiterToken, uint64_t targetToken)
{
    return xfForeignWaiterEnterEx(t, waiterToken, 0ull, targetToken, 0ull);
}

/* Releases waiter slot and decrements sl->readerWaiters on all recorded slots (generation-checked).
 * Returns 1 iff any slot's readerWaiters reached 0 (so yielding writers may be woken). */
static inline int xfForeignWaiterLeaveEx(struct XfForeignSurfTable *t, int idx)
{
    uint32_t j, rwc;
    int readerCleared = 0;
    if (!t || idx < 0 || (uint32_t)idx >= XF_FOREIGN_MAX_WAITERS)
        return 0;
    rwc = (uint32_t)t->waiters[idx].rwCount;
    if (rwc > XF_FOREIGN_MAX_SIDS) rwc = XF_FOREIGN_MAX_SIDS;
    for (j = 0u; j < rwc; j++) {
        struct XfForeignSlot *sl = &t->slots[t->waiters[idx].rwSlots[j]];
        if (sl->slotGen == t->waiters[idx].rwGens[j] && sl->readerWaiters > 0u) {
            sl->readerWaiters--;
            if (sl->readerWaiters == 0u)
                readerCleared = 1;
        }
        t->waiters[idx].rwSlots[j] = 0u;
        t->waiters[idx].rwGens[j] = 0u;
    }
    t->waiters[idx].rwCount = 0u;
    t->waiters[idx].waiterToken = 0ull;
    t->waiters[idx].waiterTaskKey = 0ull;
    t->waiters[idx].targetCount = 0u;
    for (j = 0u; j < XF_FOREIGN_MAX_WAITER_TARGETS; j++) {
        t->waiters[idx].targetTokens[j] = 0ull;
        t->waiters[idx].targetTaskKeys[j] = 0ull;
    }
    return readerCleared;
}

static inline void xfForeignWaiterLeave(struct XfForeignSurfTable *t, int idx)
{
    (void)xfForeignWaiterLeaveEx(t, idx);
}

/* On wait deadline timeout:
 *   1. Expire idle / 5x no-progress stale blocking foreign owners.
 *   2. Track timeoutHits on blocking foreign owners; if an owner's hold has remained > 0
 *      without draining to 0 for >= max(4 * frameUs, 45000) us AND suffered >= 2 waiter
 *      timeouts, force-expire that owner's stuck unbalanced depth. */
static inline uint32_t xfForeignPurgeTimeoutAtEx(struct XfForeignSurfTable *t,
                                                 const uint32_t *sids, uint32_t count,
                                                 uint64_t selfToken, uint64_t selfTaskKey,
                                                 int waiterIsReadOnly, uint64_t nowNs,
                                                 uint64_t staleNs, uint32_t frameUs)
{
    uint32_t k, o, purged = 0u;
    uint64_t driftUs, driftNs;
    if (!t || !sids || count == 0u || t->activeTotal == 0u)
        return 0u;

    driftUs = (uint64_t)frameUs * 4ull;
    if (driftUs < 45000ull)
        driftUs = 45000ull;
    driftNs = driftUs * 1000ull;

    for (k = 0u; k < count; k++) {
        const uint32_t sid = sids[k];
        uint32_t prev, dup = 0u;
        int slotIdx;
        struct XfForeignSlot *sl;
        if (sid == 0u) continue;
        /* P1-6: deduplicate SIDs within one batch so each blocking owner is credited at most once per timeout. */
        for (prev = 0u; prev < k; prev++) {
            if (sids[prev] == sid) { dup = 1u; break; }
        }
        if (dup) continue;
        slotIdx = xfForeignFindSlot(t, sid);
        if (slotIdx < 0)
            continue;
        sl = &t->slots[slotIdx];
        if (sl->total == 0u)
            continue;
        for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            struct XfForeignOwner *ow = &sl->owners[o];
            if (!xfForeignOwnerBlocks(ow, selfToken, selfTaskKey, waiterIsReadOnly))
                continue;
            if (ow->timeoutHits < 0xffffffffu)
                ow->timeoutHits++;
            {
                const int isStale = xfForeignOwnerStale(ow, nowNs, staleNs);
                const int isDrifted = (ow->oldestHoldNs != 0ull && nowNs >= ow->oldestHoldNs &&
                                       (nowNs - ow->oldestHoldNs) >= driftNs &&
                                       ow->timeoutHits >= 2u);
                if (!isStale && !isDrifted)
                    continue;
                purged += xfForeignExpireOwner(t, sl, ow);
            }
        }
        if (sl->total == 0u) {
            xfForeignFreeSlot(t, (uint32_t)slotIdx);
        }
    }
    return purged;
}

static inline uint32_t xfForeignPurgeTimeoutAt(struct XfForeignSurfTable *t,
                                               const uint32_t *sids, uint32_t count,
                                               uint64_t selfToken, uint64_t nowNs,
                                               uint64_t staleNs)
{
    return xfForeignPurgeTimeoutAtEx(t, sids, count, selfToken, 0ull, 0, nowNs, staleNs, 11111u);
}

/*
 * Purge all holds owned by ownerToken across the entire table (used on clientClose / crash).
 * Returns total number of holds purged.
 */
static inline uint32_t xfForeignPurgeOwner(struct XfForeignSurfTable *t, uint64_t ownerToken)
{
    uint32_t i, o, purged = 0u;
    if (!t || ownerToken == 0ull)
        return 0u;

    for (i = t->purgedCount; i > 0u; --i)
        if (t->purged[i - 1u].token == ownerToken)
            t->purged[i - 1u] = t->purged[--t->purgedCount];
    if (!t->activeTotal) return 0u;
    for (i = 0u; i < XF_FOREIGN_SLOTS; i++) {
        struct XfForeignSlot *sl;
        if (t->slotSid[i] == 0u)
            continue;
        sl = &t->slots[i];
        if (sl->total == 0u)
            continue;
        for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            if (sl->owners[o].token == ownerToken && sl->owners[o].count > 0u) {
                const uint32_t c = sl->owners[o].count;
                xfForeignZeroOwner(&sl->owners[o]);
                sl->total -= c;
                t->activeTotal -= c;
                purged += c;
            }
        }
        if (sl->total == 0u) {
            xfForeignFreeSlot(t, i);
        }
    }
    return purged;
}

/*
 * The owner's process or connection is gone, its GPU work may not be: it was submitted and runs on (measured: the draw of
 * a process that exits right after "scheduled" lands later). Its read holds go, its write holds stay. Nobody will send
 * their MARK_READY any more, so they end by age (xfForeignOwnerStale: staleNs after the last mark or release).
 */
static inline uint32_t xfForeignOwnerGone(struct XfForeignSurfTable *t, uint64_t ownerToken)
{
    uint32_t i, o, dropped = 0u;
    if (!t || ownerToken == 0ull)
        return 0u;
    for (i = t->purgedCount; i > 0u; --i)
        if (t->purged[i - 1u].token == ownerToken)
            t->purged[i - 1u] = t->purged[--t->purgedCount];
    for (i = 0u; i < XF_FOREIGN_SLOTS && t->activeTotal; i++) {
        struct XfForeignSlot *sl = &t->slots[i];
        if (t->slotSid[i] == 0u || sl->total == 0u)
            continue;
        for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            struct XfForeignOwner *ow = &sl->owners[o];
            const uint32_t r = ow->readCount;
            if (ow->token != ownerToken || ow->count == 0u)
                continue;
            ow->taskKey = 0ull; /* the address of its task may belong to another process before these holds end */
            if (r == 0u)
                continue;
            ow->readCount = 0u;
            ow->count -= r;
            sl->total -= r;
            t->activeTotal -= r;
            dropped += r;
            if (ow->count == 0u)
                xfForeignZeroOwner(ow);
        }
        if (sl->total == 0u)
            xfForeignFreeSlot(t, i);
    }
    return dropped;
}

/*
 * Tickets: a wait for the writes that are pending NOW. A surface that is drawn again and again (video, a compositor) may
 * never be without a pending write, so "until nobody writes" could wait for ever; a ticket names one owner and how many
 * of its writes have to be released. It is over when they are, or when that owner's entry has ended in any other way
 * (drained, expired, evicted, slot reused). An owner that goes on marking and releases a write now and then is alive for
 * as long as it likes, so the waiter also stops after XF_FOREIGN_TICKET_CAP_NS and takes the picture as it is.
 */
#define XF_FOREIGN_TICKET_CAP_NS 2000000000ull
struct XfForeignTicket {
    uint64_t token;
    uint64_t holdNs;
    uint32_t gen;
    uint32_t until;
    uint16_t slot;
    uint16_t owner;
};
#define XF_FOREIGN_MAX_TICKETS 32u

/* Returns the number of tickets, or XF_FOREIGN_MAX_TICKETS + 1 when they do not fit. */
static inline uint32_t xfForeignTicketsTake(const struct XfForeignSurfTable *t, const uint32_t *sids, uint32_t count,
                                            uint64_t selfToken, uint64_t selfTaskKey, struct XfForeignTicket *out)
{
    uint32_t k, o, n = 0u;
    if (!t || !sids || !out) return 0u;
    for (k = 0u; k < count; k++) {
        const int i = xfForeignFindSlot(t, sids[k]);
        if (i < 0) continue;
        for (o = 0u; o < XF_FOREIGN_MAX_OWNERS; o++) {
            const struct XfForeignOwner *ow = &t->slots[i].owners[o];
            if (!xfForeignOwnerBlocks(ow, selfToken, selfTaskKey, 1)) continue;
            if (n == XF_FOREIGN_MAX_TICKETS) return n + 1u;
            out[n].token = ow->token;
            out[n].holdNs = ow->oldestHoldNs;
            out[n].gen = t->slots[i].slotGen;
            out[n].until = ow->writesDone + ow->writeCount;
            out[n].slot = (uint16_t)i;
            out[n].owner = (uint16_t)o;
            n++;
        }
    }
    return n;
}

static inline int xfForeignTicketsDone(const struct XfForeignSurfTable *t, const struct XfForeignTicket *tk, uint32_t n)
{
    uint32_t k;
    for (k = 0u; k < n; k++) {
        const struct XfForeignSlot *sl = &t->slots[tk[k].slot];
        const struct XfForeignOwner *ow = &sl->owners[tk[k].owner];
        if (sl->slotGen == tk[k].gen && ow->count > 0u && ow->token == tk[k].token && ow->oldestHoldNs == tk[k].holdNs &&
            (int32_t)(ow->writesDone - tk[k].until) < 0)
            return 0;
    }
    return 1;
}

/* ---------------- XfWsDirtyTable (64-slot Selector 1 dirty rect + 64-bit row-band table) ---------------- */

#define XF_CLWB_BANDS           64u

static inline uint32_t xfBandRowStart(uint32_t b, uint32_t H)
{
    if (H == 0u || b >= XF_CLWB_BANDS)
        return H;
    return (uint32_t)(((uint64_t)b * (uint64_t)H + 63ull) / 64ull);
}

static inline uint32_t xfBandRowEnd(uint32_t b, uint32_t H)
{
    if (H == 0u)
        return 0u;
    if (b >= XF_CLWB_BANDS - 1u)
        return H;
    return (uint32_t)(((uint64_t)(b + 1u) * (uint64_t)H + 63ull) / 64ull);
}

static inline uint32_t xfRowToBand(uint32_t y, uint32_t H)
{
    uint32_t b;
    if (H == 0u)
        return 0u;
    if (y >= H)
        return XF_CLWB_BANDS - 1u;
    b = (uint32_t)(((uint64_t)y * 64ull) / (uint64_t)H);
    return (b < XF_CLWB_BANDS) ? b : (XF_CLWB_BANDS - 1u);
}

static inline uint64_t xfRowsToBandMask(uint32_t y0, uint32_t y1, uint32_t H)
{
    uint32_t b0, b1, n;
    if (H == 0u || y0 >= y1 || y0 >= H)
        return 0ull;
    if (y1 > H)
        y1 = H;
    b0 = xfRowToBand(y0, H);
    b1 = xfRowToBand(y1 - 1u, H);
    n = b1 - b0 + 1u;
    if (n >= 64u)
        return ~0ull;
    return (((1ull << n) - 1ull) << b0);
}

static inline uint32_t xfBandMaskDirtyRows(uint64_t mask, uint32_t H)
{
    uint32_t rows = 0u, b = 0u;
    if (H == 0u || mask == 0ull)
        return 0u;
    if (mask == ~0ull)
        return H;
    while (b < XF_CLWB_BANDS) {
        uint32_t b0, b1, r0, r1;
        while (b < XF_CLWB_BANDS && ((mask >> b) & 1ull) == 0ull)
            b++;
        if (b >= XF_CLWB_BANDS)
            break;
        b0 = b;
        while (b + 1u < XF_CLWB_BANDS && ((mask >> (b + 1u)) & 1ull) != 0ull)
            b++;
        b1 = b;
        b++;
        r0 = xfBandRowStart(b0, H);
        r1 = xfBandRowEnd(b1, H);
        if (r1 > r0)
            rows += (r1 - r0);
    }
    return rows;
}

static inline size_t xfBandMaskClwbLines(uint64_t mask, uint32_t H, size_t pitch)
{
    size_t lines = 0u;
    uint32_t b = 0u;
    if (H == 0u || pitch == 0u || mask == 0ull)
        return 0u;
    if (mask == ~0ull)
        return (((size_t)H * pitch) + 63u) >> 6;
    while (b < XF_CLWB_BANDS) {
        uint32_t b0, b1, r0, r1;
        while (b < XF_CLWB_BANDS && ((mask >> b) & 1ull) == 0ull)
            b++;
        if (b >= XF_CLWB_BANDS)
            break;
        b0 = b;
        while (b + 1u < XF_CLWB_BANDS && ((mask >> (b + 1u)) & 1ull) != 0ull)
            b++;
        b1 = b;
        b++;
        r0 = xfBandRowStart(b0, H);
        r1 = xfBandRowEnd(b1, H);
        if (r1 > r0) {
            const size_t startOff = ((size_t)r0 * pitch) & ~(size_t)63u;
            const size_t endOff = (size_t)r1 * pitch;
            if (endOff > startOff)
                lines += ((endOff - startOff) + 63u) >> 6;
        }
    }
    return lines;
}

struct XfWsDirtySlot {
    uint32_t sid;
    uint32_t x0, y0, x1, y1;
    uint32_t bx0, bx1;  /* tight horizontal X bounds when bandMask != 0 */
    uint64_t bandMask;  /* 64-bit vertical row-band bitmask; 0 = none/rect-only */
    uint64_t seq;
    uint8_t  full;      /* sticky full-surface damage until consumed by flip */
    uint8_t  hasRect;   /* 1 iff (x0,y0,x1,y1) holds a rect-only mark needing row-to-band conversion */
    uint8_t  hasBandX;  /* 1 iff (bx0,bx1) holds valid X bounds for band mode */
    uint8_t  bandFullX; /* 1 iff a band-only mark with unknown X arrived -> full-width X */
};

#define XF_WS_DIRTY_EVICT_EXACT 64u
#define XF_WS_DIRTY_CLEAN_TRACK 16u

struct XfWsDirtyTable {
    struct XfWsDirtySlot slots[XF_WS_DIRTY_SLOTS];
    uint64_t seq;
    uint32_t activeCount;
    uint32_t evictedSids[XF_WS_DIRTY_EVICT_EXACT]; /* unconsumed SIDs evicted by LRU */
    uint32_t evictedCount;
    uint32_t evictOverflow; /* 1 iff > XF_WS_DIRTY_EVICT_EXACT distinct SIDs were evicted */
    uint32_t cleanSids[XF_WS_DIRTY_CLEAN_TRACK];   /* SIDs that took a fail-safe FULL consume since overflow */
    uint32_t cleanCount;
};

static inline void xfWsDirtyInit(struct XfWsDirtyTable *t)
{
    uint32_t i;
    if (!t) return;
    for (i = 0u; i < XF_WS_DIRTY_SLOTS; i++) {
        t->slots[i].sid = 0u;
        t->slots[i].x0 = 0u;
        t->slots[i].y0 = 0u;
        t->slots[i].x1 = 0u;
        t->slots[i].y1 = 0u;
        t->slots[i].bx0 = 0u;
        t->slots[i].bx1 = 0u;
        t->slots[i].bandMask = 0ull;
        t->slots[i].seq = 0ull;
        t->slots[i].full = 0u;
        t->slots[i].hasRect = 0u;
        t->slots[i].hasBandX = 0u;
        t->slots[i].bandFullX = 0u;
    }
    t->seq = 0ull;
    t->activeCount = 0u;
    for (i = 0u; i < XF_WS_DIRTY_EVICT_EXACT; i++)
        t->evictedSids[i] = 0u;
    t->evictedCount = 0u;
    t->evictOverflow = 0u;
    for (i = 0u; i < XF_WS_DIRTY_CLEAN_TRACK; i++)
        t->cleanSids[i] = 0u;
    t->cleanCount = 0u;
}

static inline void xfWsDirtyNoteEvicted(struct XfWsDirtyTable *t, uint32_t oldSid)
{
    uint32_t i;
    if (!t || oldSid == 0u) return;
    /* Any new eviction of oldSid invalidates any prior clean-since-overflow status. */
    for (i = 0u; i < t->cleanCount; i++) {
        if (t->cleanSids[i] == oldSid) {
            t->cleanCount--;
            t->cleanSids[i] = t->cleanSids[t->cleanCount];
            t->cleanSids[t->cleanCount] = 0u;
            break;
        }
    }
    if (t->evictOverflow != 0u)
        return;
    for (i = 0u; i < t->evictedCount; i++) {
        if (t->evictedSids[i] == oldSid)
            return;
    }
    if (t->evictedCount < XF_WS_DIRTY_EVICT_EXACT) {
        t->evictedSids[t->evictedCount++] = oldSid;
        return;
    }
    /* Exact evicted set saturated -> enter fail-safe overflow mode until each SID takes one FULL consume. */
    t->evictOverflow = 1u;
    for (i = 0u; i < XF_WS_DIRTY_EVICT_EXACT; i++)
        t->evictedSids[i] = 0u;
    t->evictedCount = 0u;
    for (i = 0u; i < XF_WS_DIRTY_CLEAN_TRACK; i++)
        t->cleanSids[i] = 0u;
    t->cleanCount = 0u;
}

static inline int xfWsDirtyWasEvictedAndConsume(struct XfWsDirtyTable *t, uint32_t sid)
{
    uint32_t i;
    if (!t || sid == 0u) return 0;
    if (t->evictOverflow != 0u) {
        for (i = 0u; i < t->cleanCount; i++) {
            if (t->cleanSids[i] == sid)
                return 0;
        }
        if (t->cleanCount < XF_WS_DIRTY_CLEAN_TRACK) {
            t->cleanSids[t->cleanCount++] = sid;
        } else {
            for (i = 1u; i < XF_WS_DIRTY_CLEAN_TRACK; i++)
                t->cleanSids[i - 1u] = t->cleanSids[i];
            t->cleanSids[XF_WS_DIRTY_CLEAN_TRACK - 1u] = sid;
        }
        return 1;
    }
    for (i = 0u; i < t->evictedCount; i++) {
        if (t->evictedSids[i] == sid) {
            t->evictedCount--;
            t->evictedSids[i] = t->evictedSids[t->evictedCount];
            t->evictedSids[t->evictedCount] = 0u;
            return 1;
        }
    }
    return 0;
}

static inline int xfWsDirtyUnpack(uint64_t packed,
                                  uint32_t *x0, uint32_t *y0,
                                  uint32_t *x1, uint32_t *y1)
{
    const uint32_t ux0 = (uint32_t)((packed >> 48) & 0xffffu);
    const uint32_t uy0 = (uint32_t)((packed >> 32) & 0xffffu);
    const uint32_t ux1 = (uint32_t)((packed >> 16) & 0xffffu);
    const uint32_t uy1 = (uint32_t)(packed & 0xffffu);
    if (ux0 >= ux1 || uy0 >= uy1)
        return 0;
    if (x0) *x0 = ux0;
    if (y0) *y0 = uy0;
    if (x1) *x1 = ux1;
    if (y1) *y1 = uy1;
    return 1;
}

static inline int xfWsDirtyHasSid(const struct XfWsDirtyTable *t, uint32_t sid)
{
    uint32_t i;
    if (!t || sid == 0u)
        return 0;
    for (i = 0u; i < XF_WS_DIRTY_SLOTS; i++) {
        if (t->slots[i].sid == sid)
            return 1;
    }
    return 0;
}

/*
 * Record sticky full-surface damage for sid (when Selector 1 pending arrives with no partial rect).
 * Subsequent partial rects or band masks for sid before flip consume MUST NOT overwrite sticky full damage.
 */
static inline int xfWsDirtyMarkFullEx(struct XfWsDirtyTable *t, uint32_t sid, int *poisonedOut)
{
    int found = -1, empty = -1, lru = 0;
    uint32_t i;
    struct XfWsDirtySlot *sl;

    if (poisonedOut) *poisonedOut = 0;
    if (!t || sid == 0u)
        return 0;

    for (i = 0u; i < XF_WS_DIRTY_SLOTS; i++) {
        if (t->slots[i].sid == sid) {
            found = (int)i;
            break;
        }
        if (empty < 0 && t->slots[i].sid == 0u)
            empty = (int)i;
        if (t->slots[i].sid != 0u &&
            (t->slots[lru].sid == 0u || t->slots[i].seq < t->slots[lru].seq)) {
            lru = (int)i;
        }
    }

    if (found >= 0) {
        sl = &t->slots[found];
        if (!sl->full && (sl->hasRect || sl->bandMask != 0ull) && poisonedOut)
            *poisonedOut = 1;
    } else if (empty >= 0) {
        sl = &t->slots[empty];
        t->activeCount++;
    } else {
        sl = &t->slots[lru];
        if (sl->sid != 0u)
            xfWsDirtyNoteEvicted(t, sl->sid);
    }
    sl->sid = sid;
    sl->x0 = 0u;
    sl->y0 = 0u;
    sl->x1 = 0u;
    sl->y1 = 0u;
    sl->bx0 = 0u;
    sl->bx1 = 0u;
    sl->bandMask = 0ull;
    sl->full = 1u;
    sl->hasRect = 0u;
    sl->hasBandX = 0u;
    sl->bandFullX = 0u;
    sl->seq = ++t->seq;
    return 1;
}

static inline int xfWsDirtyMarkFull(struct XfWsDirtyTable *t, uint32_t sid)
{
    return xfWsDirtyMarkFullEx(t, sid, NULL);
}

static inline int xfWsDirtyRecord(struct XfWsDirtyTable *t, uint32_t sid,
                                  uint32_t x0, uint32_t y0, uint32_t x1, uint32_t y1)
{
    int found = -1, empty = -1, lru = 0;
    uint32_t i;
    struct XfWsDirtySlot *sl;

    if (!t || sid == 0u || x0 >= x1 || y0 >= y1)
        return 0;

    for (i = 0u; i < XF_WS_DIRTY_SLOTS; i++) {
        if (t->slots[i].sid == sid) {
            found = (int)i;
            break;
        }
        if (empty < 0 && t->slots[i].sid == 0u)
            empty = (int)i;
        if (t->slots[i].sid != 0u &&
            (t->slots[lru].sid == 0u || t->slots[i].seq < t->slots[lru].seq)) {
            lru = (int)i;
        }
    }

    if (found >= 0) {
        sl = &t->slots[found];
        if (!sl->full) {
            if (!sl->hasRect) {
                sl->x0 = x0;
                sl->y0 = y0;
                sl->x1 = x1;
                sl->y1 = y1;
                sl->hasRect = 1u;
            } else {
                if (x0 < sl->x0) sl->x0 = x0;
                if (y0 < sl->y0) sl->y0 = y0;
                if (x1 > sl->x1) sl->x1 = x1;
                if (y1 > sl->y1) sl->y1 = y1;
            }
            if (!sl->bandFullX) {
                if (!sl->hasBandX) {
                    sl->bx0 = x0;
                    sl->bx1 = x1;
                    sl->hasBandX = 1u;
                } else {
                    if (x0 < sl->bx0) sl->bx0 = x0;
                    if (x1 > sl->bx1) sl->bx1 = x1;
                }
            }
        }
        sl->seq = ++t->seq;
        return 1;
    }

    if (empty >= 0) {
        sl = &t->slots[empty];
        t->activeCount++;
    } else {
        sl = &t->slots[lru];
        if (sl->sid != 0u)
            xfWsDirtyNoteEvicted(t, sl->sid);
    }
    sl->sid = sid;
    sl->x0 = x0;
    sl->y0 = y0;
    sl->x1 = x1;
    sl->y1 = y1;
    sl->bx0 = x0;
    sl->bx1 = x1;
    sl->bandMask = 0ull;
    sl->full = 0u;
    sl->hasRect = 1u;
    sl->hasBandX = 1u;
    sl->bandFullX = 0u;
    sl->seq = ++t->seq;
    return 1;
}

static inline int xfWsDirtyRecordBands(struct XfWsDirtyTable *t, uint32_t sid, uint64_t bandMask)
{
    int found = -1, empty = -1, lru = 0;
    uint32_t i;
    struct XfWsDirtySlot *sl;

    if (!t || sid == 0u)
        return 0;
    if (bandMask == 0ull || bandMask == ~0ull)
        return xfWsDirtyMarkFull(t, sid);

    for (i = 0u; i < XF_WS_DIRTY_SLOTS; i++) {
        if (t->slots[i].sid == sid) {
            found = (int)i;
            break;
        }
        if (empty < 0 && t->slots[i].sid == 0u)
            empty = (int)i;
        if (t->slots[i].sid != 0u &&
            (t->slots[lru].sid == 0u || t->slots[i].seq < t->slots[lru].seq)) {
            lru = (int)i;
        }
    }

    if (found >= 0) {
        sl = &t->slots[found];
        if (!sl->full) {
            sl->bandMask |= bandMask;
            sl->bandFullX = 1u;
            sl->hasBandX = 0u;
            sl->bx0 = sl->bx1 = 0u;
            if (sl->bandMask == ~0ull) {
                sl->full = 1u;
                sl->hasRect = 0u;
                sl->bandMask = 0ull;
                sl->bandFullX = 0u;
                sl->x0 = sl->y0 = sl->x1 = sl->y1 = 0u;
            }
        }
        sl->seq = ++t->seq;
        return 1;
    }

    if (empty >= 0) {
        sl = &t->slots[empty];
        t->activeCount++;
    } else {
        sl = &t->slots[lru];
        if (sl->sid != 0u)
            xfWsDirtyNoteEvicted(t, sl->sid);
    }
    sl->sid = sid;
    sl->x0 = 0u;
    sl->y0 = 0u;
    sl->x1 = 0u;
    sl->y1 = 0u;
    sl->bx0 = 0u;
    sl->bx1 = 0u;
    sl->bandMask = bandMask;
    sl->full = 0u;
    sl->hasRect = 0u;
    sl->hasBandX = 0u;
    sl->bandFullX = 1u;
    sl->seq = ++t->seq;
    return 1;
}

/* Record BOTH 64-bit bandMask (in[3]) AND tight horizontal X bounds from valid in[2] (x0,y0,x1,y1).
 * Preserves sparse vertical bands (does NOT expand outer y0..y1 across gaps between disjoint bands)
 * while narrowing horizontal CLWB inside each dirty band to [bx0..bx1). */
static inline int xfWsDirtyRecordBandsAndRect(struct XfWsDirtyTable *t, uint32_t sid,
                                              uint64_t bandMask,
                                              uint32_t x0, uint32_t y0, uint32_t x1, uint32_t y1)
{
    int found = -1, empty = -1, lru = 0;
    uint32_t i;
    struct XfWsDirtySlot *sl;

    if (!t || sid == 0u)
        return 0;
    if (bandMask == 0ull || bandMask == ~0ull)
        return xfWsDirtyMarkFull(t, sid);
    if (x0 >= x1 || y0 >= y1)
        return xfWsDirtyRecordBands(t, sid, bandMask);

    for (i = 0u; i < XF_WS_DIRTY_SLOTS; i++) {
        if (t->slots[i].sid == sid) {
            found = (int)i;
            break;
        }
        if (empty < 0 && t->slots[i].sid == 0u)
            empty = (int)i;
        if (t->slots[i].sid != 0u &&
            (t->slots[lru].sid == 0u || t->slots[i].seq < t->slots[lru].seq)) {
            lru = (int)i;
        }
    }

    if (found >= 0) {
        sl = &t->slots[found];
        if (!sl->full) {
            sl->bandMask |= bandMask;
            if (!sl->bandFullX) {
                if (!sl->hasBandX) {
                    sl->bx0 = x0;
                    sl->bx1 = x1;
                    sl->hasBandX = 1u;
                } else {
                    if (x0 < sl->bx0) sl->bx0 = x0;
                    if (x1 > sl->bx1) sl->bx1 = x1;
                }
            }
            if (sl->bandMask == ~0ull) {
                sl->full = 1u;
                sl->hasRect = 0u;
                sl->hasBandX = 0u;
                sl->bandFullX = 0u;
                sl->bandMask = 0ull;
                sl->x0 = sl->y0 = sl->x1 = sl->y1 = 0u;
                sl->bx0 = sl->bx1 = 0u;
            }
        }
        sl->seq = ++t->seq;
        return 1;
    }

    if (empty >= 0) {
        sl = &t->slots[empty];
        t->activeCount++;
    } else {
        sl = &t->slots[lru];
        if (sl->sid != 0u)
            xfWsDirtyNoteEvicted(t, sl->sid);
    }
    sl->sid = sid;
    sl->x0 = 0u;
    sl->y0 = 0u;
    sl->x1 = 0u;
    sl->y1 = 0u;
    sl->bx0 = x0;
    sl->bx1 = x1;
    sl->bandMask = bandMask;
    sl->full = 0u;
    sl->hasRect = 0u;
    sl->hasBandX = 1u;
    sl->bandFullX = 0u;
    sl->seq = ++t->seq;
    return 1;
}

static inline int xfWsDirtyRecordPacked(struct XfWsDirtyTable *t, uint32_t sid, uint64_t packed)
{
    uint32_t x0 = 0u, y0 = 0u, x1 = 0u, y1 = 0u;
    if (!xfWsDirtyUnpack(packed, &x0, &y0, &x1, &y1))
        return 0;
    return xfWsDirtyRecord(t, sid, x0, y0, x1, y1);
}

#define XF_WS_DIRTY_ABSENT   0
#define XF_WS_DIRTY_PARTIAL  1
#define XF_WS_DIRTY_FULL    -1

/*
 * Consume a single surface's dirty entry (rect and/or 64-bit row-band mask) from t,
 * clearing its slot so it cannot leak.
 * Returns:
 *   XF_WS_DIRTY_PARTIAL (1)  : valid partial rect and/or bandMask written to outputs
 *   XF_WS_DIRTY_FULL    (-1) : entry existed with sticky-full or invalid rect (must full-flush)
 *   XF_WS_DIRTY_ABSENT  (0)  : no entry present for sid
 */
static inline int xfWsDirtyConsumeStatusEx(struct XfWsDirtyTable *t, uint32_t sid,
                                           uint32_t *x0, uint32_t *y0,
                                           uint32_t *x1, uint32_t *y1,
                                           uint64_t *bandMaskOut)
{
    uint32_t i;
    int wasEvicted;
    if (bandMaskOut) *bandMaskOut = 0ull;
    if (!t || sid == 0u)
        return XF_WS_DIRTY_ABSENT;
    wasEvicted = xfWsDirtyWasEvictedAndConsume(t, sid);
    if (t->activeCount == 0u)
        return wasEvicted ? XF_WS_DIRTY_FULL : XF_WS_DIRTY_ABSENT;
    for (i = 0u; i < XF_WS_DIRTY_SLOTS; i++) {
        if (t->slots[i].sid == sid) {
            const uint8_t isFull = t->slots[i].full;
            const uint8_t hasRect = t->slots[i].hasRect;
            const uint8_t hasBandX = t->slots[i].hasBandX;
            const uint8_t bandFullX = t->slots[i].bandFullX;
            const uint32_t rx0 = t->slots[i].x0;
            const uint32_t ry0 = t->slots[i].y0;
            const uint32_t rx1 = t->slots[i].x1;
            const uint32_t ry1 = t->slots[i].y1;
            const uint32_t bx0 = t->slots[i].bx0;
            const uint32_t bx1 = t->slots[i].bx1;
            const uint64_t bmask = t->slots[i].bandMask;
            t->slots[i].sid = 0u;
            t->slots[i].x0 = 0u;
            t->slots[i].y0 = 0u;
            t->slots[i].x1 = 0u;
            t->slots[i].y1 = 0u;
            t->slots[i].bx0 = 0u;
            t->slots[i].bx1 = 0u;
            t->slots[i].bandMask = 0ull;
            t->slots[i].seq = 0ull;
            t->slots[i].full = 0u;
            t->slots[i].hasRect = 0u;
            t->slots[i].hasBandX = 0u;
            t->slots[i].bandFullX = 0u;
            t->activeCount--;
            if (wasEvicted || isFull || bmask == ~0ull || (!hasRect && bmask == 0ull))
                return XF_WS_DIRTY_FULL;
            if (hasRect && (rx0 >= rx1 || ry0 >= ry1))
                return XF_WS_DIRTY_FULL;
            if (bmask != 0ull && !bandMaskOut)
                return XF_WS_DIRTY_FULL; /* legacy caller cannot consume band mask -> fail-safe full */
            if (bmask != 0ull) {
                if (hasRect) {
                    uint32_t ox0 = bandFullX ? 0u : rx0;
                    uint32_t ox1 = bandFullX ? 0xffffu : rx1;
                    if (!bandFullX && hasBandX && bx0 < bx1) {
                        if (bx0 < ox0) ox0 = bx0;
                        if (bx1 > ox1) ox1 = bx1;
                    }
                    if (x0) *x0 = ox0;
                    if (y0) *y0 = ry0;
                    if (x1) *x1 = ox1;
                    if (y1) *y1 = ry1;
                } else if (!bandFullX && hasBandX && bx0 < bx1) {
                    if (x0) *x0 = bx0;
                    if (y0) *y0 = 0u;
                    if (x1) *x1 = bx1;
                    if (y1) *y1 = 0u;
                } else {
                    if (x0) *x0 = 0u;
                    if (y0) *y0 = 0u;
                    if (x1) *x1 = 0u;
                    if (y1) *y1 = 0u;
                }
            } else if (hasRect) {
                if (x0) *x0 = rx0;
                if (y0) *y0 = ry0;
                if (x1) *x1 = rx1;
                if (y1) *y1 = ry1;
            } else {
                if (x0) *x0 = 0u;
                if (y0) *y0 = 0u;
                if (x1) *x1 = 0u;
                if (y1) *y1 = 0u;
            }
            if (bandMaskOut) *bandMaskOut = bmask;
            return XF_WS_DIRTY_PARTIAL;
        }
    }
    return wasEvicted ? XF_WS_DIRTY_FULL : XF_WS_DIRTY_ABSENT;
}

static inline int xfWsDirtyConsumeStatus(struct XfWsDirtyTable *t, uint32_t sid,
                                         uint32_t *x0, uint32_t *y0,
                                         uint32_t *x1, uint32_t *y1)
{
    return xfWsDirtyConsumeStatusEx(t, sid, x0, y0, x1, y1, (uint64_t *)0);
}

static inline int xfWsDirtyConsume(struct XfWsDirtyTable *t, uint32_t sid,
                                   uint32_t *x0, uint32_t *y0,
                                   uint32_t *x1, uint32_t *y1)
{
    return (xfWsDirtyConsumeStatus(t, sid, x0, y0, x1, y1) == XF_WS_DIRTY_PARTIAL) ? 1 : 0;
}

/*
 * Consume BOTH dstSid (companion _wsCompSurf / s->getSurfaceID()) and, when distinct
 * and non-zero, srcSid (origSid / checkSid where WindowServer recorded Selector 1 damage).
 * Always clears BOTH entries from t so neither can leak in gWsDirtyTable.
 * Merge rules (fail-safe hardware coherency):
 *   - If EITHER entry is sticky-full/invalid -> return XF_WS_DIRTY_FULL (-1)
 *   - Otherwise OR bandMasks and union any valid rects; if merged bandMask == ~0ull -> XF_WS_DIRTY_FULL
 *   - If at least one partial rect or non-zero bandMask present -> XF_WS_DIRTY_PARTIAL (1)
 *   - If BOTH are absent -> XF_WS_DIRTY_ABSENT (0)
 */
static inline int xfWsDirtyConsumePairEx(struct XfWsDirtyTable *t,
                                         uint32_t dstSid, uint32_t srcSid,
                                         uint32_t *x0, uint32_t *y0,
                                         uint32_t *x1, uint32_t *y1,
                                         uint64_t *bandMaskOut,
                                         int *outStDst, int *outStSrc)
{
    uint32_t dx0 = 0u, dy0 = 0u, dx1 = 0u, dy1 = 0u;
    uint32_t sx0 = 0u, sy0 = 0u, sx1 = 0u, sy1 = 0u;
    uint64_t dBands = 0ull, sBands = 0ull;
    const int stDst = xfWsDirtyConsumeStatusEx(t, dstSid, &dx0, &dy0, &dx1, &dy1,
                                               bandMaskOut ? &dBands : (uint64_t *)0);
    const int stSrc = (srcSid != 0u && srcSid != dstSid)
                          ? xfWsDirtyConsumeStatusEx(t, srcSid, &sx0, &sy0, &sx1, &sy1,
                                                     bandMaskOut ? &sBands : (uint64_t *)0)
                          : XF_WS_DIRTY_ABSENT;
    if (outStDst) *outStDst = stDst;
    if (outStSrc) *outStSrc = stSrc;
    if (bandMaskOut) *bandMaskOut = 0ull;

    if (stDst == XF_WS_DIRTY_FULL || stSrc == XF_WS_DIRTY_FULL)
        return XF_WS_DIRTY_FULL;

    if (stDst == XF_WS_DIRTY_ABSENT && stSrc == XF_WS_DIRTY_ABSENT)
        return XF_WS_DIRTY_ABSENT;

    {
        const int isScaledPair = (srcSid != 0u && srcSid != dstSid) ? 1 : 0;
        const int dHasYRect = (stDst == XF_WS_DIRTY_PARTIAL && dx0 < dx1 && dy0 < dy1) ? 1 : 0;
        const int dHasXBounds = (stDst == XF_WS_DIRTY_PARTIAL && dx0 < dx1) ? 1 : 0;
        const int sHasYRect = (stSrc == XF_WS_DIRTY_PARTIAL && sx0 < sx1 && sy0 < sy1) ? 1 : 0;
        uint64_t effSBands = sBands;
        uint64_t mergedBands;

        /* Scaled HiDPI safety (r74): srcSid is in unscaled logical coordinates while dstSid is
         * native scanout resolution (e.g. 1920x1200 -> 2560x1600). Reject unscaled legacy raw rects
         * on srcSid to XF_WS_DIRTY_FULL, and dilate scale-invariant sBands by +-1 adjacent band
         * for VK_FILTER_LINEAR vertical tap safety (discarding unscaled srcSid X bounds). */
        if (isScaledPair && stSrc == XF_WS_DIRTY_PARTIAL) {
            if (sHasYRect || effSBands == 0ull)
                return XF_WS_DIRTY_FULL;
            effSBands = effSBands | (effSBands << 1) | (effSBands >> 1);
            if (effSBands == ~0ull)
                return XF_WS_DIRTY_FULL;
        }

        mergedBands = dBands | effSBands;
        if (mergedBands == ~0ull)
            return XF_WS_DIRTY_FULL;

        if (isScaledPair && stSrc == XF_WS_DIRTY_PARTIAL) {
            /* Scaled srcSid contributed full-width dilated bands -> force full-width X. */
            if (dHasYRect) {
                if (x0) *x0 = 0u;
                if (y0) *y0 = dy0;
                if (x1) *x1 = 0xffffu;
                if (y1) *y1 = dy1;
            } else {
                if (x0) *x0 = 0u;
                if (y0) *y0 = 0u;
                if (x1) *x1 = 0u;
                if (y1) *y1 = 0u;
            }
        } else if (dHasYRect) {
            if (x0) *x0 = dx0;
            if (y0) *y0 = dy0;
            if (x1) *x1 = dx1;
            if (y1) *y1 = dy1;
        } else if (dHasXBounds && dBands != 0ull) {
            if (x0) *x0 = dx0;
            if (y0) *y0 = 0u;
            if (x1) *x1 = dx1;
            if (y1) *y1 = 0u;
        } else {
            if (x0) *x0 = 0u;
            if (y0) *y0 = 0u;
            if (x1) *x1 = 0u;
            if (y1) *y1 = 0u;
        }
        if (bandMaskOut) *bandMaskOut = mergedBands;
        return (mergedBands != 0ull || dHasYRect) ? XF_WS_DIRTY_PARTIAL : XF_WS_DIRTY_ABSENT;
    }
}

static inline int xfWsDirtyConsumePairDetailed(struct XfWsDirtyTable *t,
                                               uint32_t dstSid, uint32_t srcSid,
                                               uint32_t *x0, uint32_t *y0,
                                               uint32_t *x1, uint32_t *y1,
                                               int *outStDst, int *outStSrc)
{
    return xfWsDirtyConsumePairEx(t, dstSid, srcSid, x0, y0, x1, y1,
                                  (uint64_t *)0, outStDst, outStSrc);
}

static inline int xfWsDirtyConsumePairStatus(struct XfWsDirtyTable *t,
                                             uint32_t dstSid, uint32_t srcSid,
                                             uint32_t *x0, uint32_t *y0,
                                             uint32_t *x1, uint32_t *y1)
{
    return xfWsDirtyConsumePairDetailed(t, dstSid, srcSid, x0, y0, x1, y1,
                                        (int *)0, (int *)0);
}

static inline int xfWsDirtyConsumePair(struct XfWsDirtyTable *t,
                                       uint32_t dstSid, uint32_t srcSid,
                                       uint32_t *x0, uint32_t *y0,
                                       uint32_t *x1, uint32_t *y1)
{
    return (xfWsDirtyConsumePairStatus(t, dstSid, srcSid, x0, y0, x1, y1) == XF_WS_DIRTY_PARTIAL) ? 1 : 0;
}

/* Selector 1 keeps the legacy 2..4 scalar layouts. Six-scalar READY uses
 * [3..5] for raw lock count, CPU write number and validity. Zero is a valid write number. */
static inline int xfWsMarkDecode(const uint64_t *in, uint32_t count, uint64_t *tag)
{
    if (!in || !tag || (count != 6u && (count < 2u || count > 4u)) ||
        in[0] > 0xffffffffull || in[1] > 1u)
        return 0;
    *tag = 0;
    if (count == 6u) {
        if (in[1] || in[3] > 0xffffffffull || in[4] > 0xffffffffull || in[5] > 1u) return 0;
        if (in[5]) *tag = (1ull << 32) | in[4];
    }
    return 1;
}

/* ---------------- Meteor Lake Xe_LPD+ DRAM scanout CLWB slot state machine ---------------- */

struct XfClwbStamp {
    uint64_t tag;       /* zero = unknown, otherwise valid bit plus uint32 seed */
    uint64_t owner;     /* the subtraction is process-local */
    uint64_t cpuWrites; /* kernel stores into this mapping */
    uint32_t modeEpoch;
};

struct XfClwbRect {
    struct XfClwbStamp before;
    uint32_t x0, y0, x1, y1;
    uint8_t  valid;
    uint8_t  isFull;
    uint32_t takeGen;
    uint64_t bandMask; /* 0 = rect-only flush, non-zero = 64-bit row-band bitmask */
};

struct XfClwbSlot {
    struct XfClwbStamp clean;
    uint8_t fullFlushed;       /* 1 ONLY after a verified full [0..W)x[0..H) CLWB+sfence completed */
    uint8_t needFull;          /* 1 on map/home/clwb-off/invalid-dirty: forces next flush full */
    uint32_t gen;              /* bumped whenever needFull is re-armed so concurrent complete cannot clear a newer needFull */
    struct XfClwbRect pending; /* dirty bounds/bands accumulated for the next flush */
};

enum XfClwbReason {
    XF_CLWB_SKIP, XF_CLWB_REQUIRED, XF_CLWB_UNKNOWN, XF_CLWB_CHANGED
};

static inline enum XfClwbReason xfClwbReason(const struct XfClwbSlot *sl,
                                             struct XfClwbStamp now)
{
    if (!sl || !sl->fullFlushed || sl->needFull ||
        sl->clean.modeEpoch != now.modeEpoch || sl->clean.cpuWrites != now.cpuWrites)
        return XF_CLWB_REQUIRED;
    if (!now.tag || !sl->clean.tag || !now.owner || sl->clean.owner != now.owner)
        return XF_CLWB_UNKNOWN;
    return sl->clean.tag != now.tag ? XF_CLWB_CHANGED : XF_CLWB_SKIP;
}

static inline void xfClwbSlotReset(struct XfClwbSlot *sl)
{
    if (!sl) return;
    sl->fullFlushed = 0u;
    sl->needFull = 1u;
    sl->gen++;
    sl->pending.x0 = 0u;
    sl->pending.y0 = 0u;
    sl->pending.x1 = 0u;
    sl->pending.y1 = 0u;
    sl->pending.valid = 0u;
    sl->pending.isFull = 0u;
    sl->pending.takeGen = 0u;
    sl->pending.bandMask = 0ull;
}

static inline void xfClwbSlotOnMap(struct XfClwbSlot *sl, uint32_t W, uint32_t H)
{
    if (!sl) return;
    sl->fullFlushed = 0u;
    sl->needFull = 1u;
    sl->gen++;
    sl->pending.x0 = 0u;
    sl->pending.y0 = 0u;
    sl->pending.x1 = W;
    sl->pending.y1 = H;
    sl->pending.valid = (W > 0u && H > 0u) ? 1u : 0u;
    sl->pending.isFull = sl->pending.valid;
    sl->pending.takeGen = 0u;
    sl->pending.bandMask = 0ull;
}

static inline void xfClwbSlotOnHome(struct XfClwbSlot *sl)
{
    if (!sl) return;
    sl->fullFlushed = 0u;
    sl->needFull = 1u;
    sl->gen++;
}

static inline void xfClwbSlotOnClwbDisabled(struct XfClwbSlot *sl)
{
    if (!sl) return;
    sl->fullFlushed = 0u;
    sl->needFull = 1u;
    sl->gen++;
}

/*
 * Accumulate damage (rect and/or 64-bit vertical row-band bitmask) for slot before a flip.
 * HARD INVARIANT: never narrows to partial bounds/bands until sl->fullFlushed == 1 && sl->needFull == 0,
 * and always falls back to full [0..W)x[0..H) if hasPartial == 0, bandMask == ~0ull, or empty/invalid.
 * Returns the clamped dirty pixel area (for AutoGT demand input).
 */
static inline uint64_t xfClwbSlotAccumulateEx(struct XfClwbSlot *sl,
                                              int hasPartial,
                                              uint32_t x0, uint32_t y0, uint32_t x1, uint32_t y1,
                                              uint64_t bandMask,
                                              uint32_t W, uint32_t H)
{
    const uint64_t fullArea = (uint64_t)W * (uint64_t)H;
    uint32_t cx0, cy0, cx1, cy1;
    int hasYRect, hasXBounds;
    uint64_t effBands;
    uint64_t dirtyArea;

    if (!sl || W == 0u || H == 0u)
        return fullArea;

    if (!hasPartial || bandMask == ~0ull) {
        /* r74: Once fullFlushed==1 && needFull==0, a transient full-frame commit sets ONLY
         * sl->pending full — NEVER re-arm sl->needFull=1 or bump sl->gen++!
         * Also never bump sl->gen++ during an in-flight full flush (reserved strictly for
         * Reset/OnMap/OnHome/OnClwbDisabled/failed-full). */
        if (!sl->fullFlushed && !sl->needFull)
            sl->needFull = 1u;
        sl->pending.x0 = 0u;
        sl->pending.y0 = 0u;
        sl->pending.x1 = W;
        sl->pending.y1 = H;
        sl->pending.valid = 1u;
        sl->pending.isFull = 1u;
        sl->pending.bandMask = 0ull;
        return fullArea;
    }

    cx0 = (x0 < W) ? x0 : W;
    cy0 = (y0 < H) ? y0 : H;
    cx1 = (x1 <= W) ? x1 : W;
    cy1 = (y1 <= H) ? y1 : H;
    hasXBounds = (cx0 < cx1) ? 1 : 0;
    hasYRect = (hasXBounds && cy0 < cy1) ? 1 : 0;

    if (!hasYRect && bandMask == 0ull) {
        if (!sl->fullFlushed && !sl->needFull)
            sl->needFull = 1u;
        sl->pending.x0 = 0u;
        sl->pending.y0 = 0u;
        sl->pending.x1 = W;
        sl->pending.y1 = H;
        sl->pending.valid = 1u;
        sl->pending.isFull = 1u;
        sl->pending.bandMask = 0ull;
        return fullArea;
    }

    effBands = bandMask;
    if (effBands != 0ull) {
        if (hasYRect)
            effBands |= xfRowsToBandMask(cy0, cy1, H);
        if (effBands == ~0ull) {
            if (!sl->fullFlushed && !sl->needFull)
                sl->needFull = 1u;
            sl->pending.x0 = 0u;
            sl->pending.y0 = 0u;
            sl->pending.x1 = W;
            sl->pending.y1 = H;
            sl->pending.valid = 1u;
            sl->pending.isFull = 1u;
            sl->pending.bandMask = 0ull;
            return fullArea;
        }
        {
            const uint32_t effW = hasXBounds ? (cx1 - cx0) : W;
            dirtyArea = (uint64_t)xfBandMaskDirtyRows(effBands, H) * (uint64_t)effW;
        }
    } else {
        dirtyArea = (uint64_t)(cx1 - cx0) * (uint64_t)(cy1 - cy0);
    }

    if (!sl->fullFlushed || sl->needFull) {
        /* r74: Do NOT bump sl->gen++ when a partial frame arrives during an in-flight full flush,
         * so xfClwbSlotCompleteFlush clears needFull cleanly upon full-flush completion! */
        if (!sl->needFull)
            sl->needFull = 1u;
        sl->pending.x0 = 0u;
        sl->pending.y0 = 0u;
        sl->pending.x1 = W;
        sl->pending.y1 = H;
        sl->pending.valid = 1u;
        sl->pending.isFull = 1u;
        sl->pending.bandMask = 0ull;
        return dirtyArea;
    }

    if (effBands != 0ull || (sl->pending.valid && sl->pending.bandMask != 0ull)) {
        uint64_t merged = effBands;
        uint32_t inX0 = hasXBounds ? cx0 : 0u;
        uint32_t inX1 = hasXBounds ? cx1 : W;
        uint32_t mergedX0 = inX0;
        uint32_t mergedX1 = inX1;
        if (merged == 0ull && hasYRect)
            merged = xfRowsToBandMask(cy0, cy1, H);
        if (sl->pending.valid) {
            if (sl->pending.isFull) {
                merged = ~0ull;
            } else {
                const uint32_t prevX0 = (sl->pending.x0 < sl->pending.x1 && sl->pending.x1 <= W) ? sl->pending.x0 : 0u;
                const uint32_t prevX1 = (sl->pending.x0 < sl->pending.x1 && sl->pending.x1 <= W) ? sl->pending.x1 : W;
                if (prevX0 < mergedX0) mergedX0 = prevX0;
                if (prevX1 > mergedX1) mergedX1 = prevX1;
                if (sl->pending.bandMask != 0ull)
                    merged |= sl->pending.bandMask;
                else
                    merged |= xfRowsToBandMask(sl->pending.y0, sl->pending.y1, H);
            }
        }
        if (mergedX1 > W) mergedX1 = W;
        if (mergedX0 >= mergedX1) { mergedX0 = 0u; mergedX1 = W; }
        sl->pending.valid = 1u;
        if (merged == ~0ull || merged == 0ull) {
            sl->pending.x0 = 0u;
            sl->pending.y0 = 0u;
            sl->pending.x1 = W;
            sl->pending.y1 = H;
            sl->pending.isFull = 1u;
            sl->pending.bandMask = 0ull;
        } else {
            sl->pending.x0 = mergedX0;
            sl->pending.y0 = 0u;
            sl->pending.x1 = mergedX1;
            sl->pending.y1 = H;
            sl->pending.isFull = 0u;
            sl->pending.bandMask = merged;
        }
        return dirtyArea;
    }

    if (!sl->pending.valid) {
        sl->pending.x0 = cx0;
        sl->pending.y0 = cy0;
        sl->pending.x1 = cx1;
        sl->pending.y1 = cy1;
        sl->pending.valid = 1u;
        sl->pending.bandMask = 0ull;
    } else {
        if (cx0 < sl->pending.x0) sl->pending.x0 = cx0;
        if (cy0 < sl->pending.y0) sl->pending.y0 = cy0;
        if (cx1 > sl->pending.x1) sl->pending.x1 = cx1;
        if (cy1 > sl->pending.y1) sl->pending.y1 = cy1;
    }

    {
        const uint64_t unionArea =
            (uint64_t)(sl->pending.x1 - sl->pending.x0) *
            (uint64_t)(sl->pending.y1 - sl->pending.y0);
        if (unionArea * 4ull >= fullArea * 3ull ||
            (sl->pending.x0 == 0u && sl->pending.y0 == 0u &&
             sl->pending.x1 >= W && sl->pending.y1 >= H)) {
            sl->pending.x0 = 0u;
            sl->pending.y0 = 0u;
            sl->pending.x1 = W;
            sl->pending.y1 = H;
            sl->pending.isFull = 1u;
        } else {
            sl->pending.isFull = 0u;
        }
        sl->pending.bandMask = 0ull;
    }
    return dirtyArea;
}

static inline uint64_t xfClwbSlotAccumulate(struct XfClwbSlot *sl,
                                            int hasPartial,
                                            uint32_t x0, uint32_t y0, uint32_t x1, uint32_t y1,
                                            uint32_t W, uint32_t H)
{
    return xfClwbSlotAccumulateEx(sl, hasPartial, x0, y0, x1, y1, 0ull, W, H);
}

/*
 * Snapshot and clear sl->pending for the worker to flush.
 * Does NOT mark fullFlushed=1 yet; caller MUST invoke xfClwbSlotCompleteFlush after
 * CLWB+sfence actually executes.
 * Returns 1 if *outRect must be flushed, 0 if clwbMode == 0 or invalid geometry.
 */
static inline int xfClwbSlotTakeFlush(struct XfClwbSlot *sl,
                                      uint32_t W, uint32_t H,
                                      int clwbMode,
                                      struct XfClwbRect *outRect)
{
    if (!sl || !outRect)
        return 0;
    const struct XfClwbStamp unknown = { 0, 0, 0, 0 };
    outRect->before = unknown;
    if (clwbMode != 3) sl->clean.tag = 0;
    outRect->x0 = 0u;
    outRect->y0 = 0u;
    outRect->x1 = 0u;
    outRect->y1 = 0u;
    outRect->valid = 0u;
    outRect->isFull = 0u;
    outRect->takeGen = 0u;
    outRect->bandMask = 0ull;

    if (clwbMode == 0) {
        xfClwbSlotOnClwbDisabled(sl);
        return 0;
    }
    if (W == 0u || H == 0u)
        return 0;

    outRect->takeGen = sl->gen;

    if (clwbMode != 2 || !sl->fullFlushed || sl->needFull || !sl->pending.valid || sl->pending.isFull) {
        outRect->x0 = 0u;
        outRect->y0 = 0u;
        outRect->x1 = W;
        outRect->y1 = H;
        outRect->valid = 1u;
        outRect->isFull = 1u;
        outRect->bandMask = 0ull;
    } else if (sl->pending.bandMask != 0ull) {
        if (sl->pending.bandMask == ~0ull) {
            outRect->x0 = 0u;
            outRect->y0 = 0u;
            outRect->x1 = W;
            outRect->y1 = H;
            outRect->valid = 1u;
            outRect->isFull = 1u;
            outRect->bandMask = 0ull;
        } else {
            const uint32_t bx0 = (sl->pending.x0 < W) ? sl->pending.x0 : 0u;
            const uint32_t bx1 = (sl->pending.x1 <= W && sl->pending.x1 > bx0) ? sl->pending.x1 : W;
            outRect->x0 = bx0;
            outRect->y0 = 0u;
            outRect->x1 = bx1;
            outRect->y1 = H;
            outRect->valid = 1u;
            outRect->isFull = 0u;
            outRect->bandMask = sl->pending.bandMask;
        }
    } else {
        const uint32_t rx0 = (sl->pending.x0 < W) ? sl->pending.x0 : W;
        const uint32_t ry0 = (sl->pending.y0 < H) ? sl->pending.y0 : H;
        const uint32_t rx1 = (sl->pending.x1 <= W) ? sl->pending.x1 : W;
        const uint32_t ry1 = (sl->pending.y1 <= H) ? sl->pending.y1 : H;
        if (rx0 >= rx1 || ry0 >= ry1) {
            outRect->x0 = 0u;
            outRect->y0 = 0u;
            outRect->x1 = W;
            outRect->y1 = H;
            outRect->valid = 1u;
            outRect->isFull = 1u;
            outRect->bandMask = 0ull;
        } else {
            outRect->x0 = rx0;
            outRect->y0 = ry0;
            outRect->x1 = rx1;
            outRect->y1 = ry1;
            outRect->valid = 1u;
            outRect->isFull = (rx0 == 0u && ry0 == 0u && rx1 >= W && ry1 >= H) ? 1u : 0u;
            outRect->bandMask = 0ull;
        }
    }

    sl->pending.x0 = 0u;
    sl->pending.y0 = 0u;
    sl->pending.x1 = 0u;
    sl->pending.y1 = 0u;
    sl->pending.valid = 0u;
    sl->pending.isFull = 0u;
    sl->pending.bandMask = 0ull;
    return 1;
}

/*
 * Record completion of a flush started by xfClwbSlotTakeFlush.
 * Only transitions fullFlushed=1 / needFull=0 when succeeded != 0 AND flushedRect
 * covered the full [0..W)x[0..H) surface. On failure, restores dirty bounds/bands into sl->pending.
 */
static inline void xfClwbSlotCompleteFlush(struct XfClwbSlot *sl,
                                           struct XfClwbRect flushedRect,
                                           uint32_t W, uint32_t H,
                                           int succeeded)
{
    if (!sl || !flushedRect.valid)
        return;
    if (succeeded) {
        if (flushedRect.isFull && flushedRect.bandMask == 0ull &&
            flushedRect.x0 == 0u && flushedRect.y0 == 0u &&
            flushedRect.x1 >= W && flushedRect.y1 >= H) {
            if (sl->gen == flushedRect.takeGen) {
                sl->clean = flushedRect.before;
                sl->fullFlushed = 1u;
                sl->needFull = 0u;
            }
        }
        return;
    }
    /* Flush did not execute (e.g. missing mapping): preserve dirty bounds/bands & require full if it was full. */
    if (flushedRect.isFull) {
        sl->fullFlushed = 0u;
        sl->needFull = 1u;
        sl->gen++;
    }
    if (!sl->pending.valid) {
        sl->pending = flushedRect;
    } else if (flushedRect.isFull || sl->pending.isFull) {
        sl->pending.x0 = 0u;
        sl->pending.y0 = 0u;
        sl->pending.x1 = W;
        sl->pending.y1 = H;
        sl->pending.isFull = 1u;
        sl->pending.bandMask = 0ull;
    } else if (flushedRect.bandMask != 0ull || sl->pending.bandMask != 0ull) {
        const uint64_t a = flushedRect.bandMask ? flushedRect.bandMask
                                                : xfRowsToBandMask(flushedRect.y0, flushedRect.y1, H);
        const uint64_t b = sl->pending.bandMask ? sl->pending.bandMask
                                                : xfRowsToBandMask(sl->pending.y0, sl->pending.y1, H);
        const uint64_t m = a | b;
        const uint32_t ax0 = (flushedRect.x0 < flushedRect.x1 && flushedRect.x1 <= W) ? flushedRect.x0 : 0u;
        const uint32_t ax1 = (flushedRect.x0 < flushedRect.x1 && flushedRect.x1 <= W) ? flushedRect.x1 : W;
        const uint32_t bx0 = (sl->pending.x0 < sl->pending.x1 && sl->pending.x1 <= W) ? sl->pending.x0 : 0u;
        const uint32_t bx1 = (sl->pending.x0 < sl->pending.x1 && sl->pending.x1 <= W) ? sl->pending.x1 : W;
        if (m == ~0ull || m == 0ull) {
            sl->pending.x0 = 0u;
            sl->pending.y0 = 0u;
            sl->pending.x1 = W;
            sl->pending.y1 = H;
            sl->pending.isFull = 1u;
            sl->pending.bandMask = 0ull;
        } else {
            sl->pending.x0 = (ax0 < bx0) ? ax0 : bx0;
            sl->pending.y0 = 0u;
            sl->pending.x1 = (ax1 > bx1) ? ax1 : bx1;
            sl->pending.y1 = H;
            sl->pending.isFull = 0u;
            sl->pending.bandMask = m;
        }
    } else {
        if (flushedRect.x0 < sl->pending.x0) sl->pending.x0 = flushedRect.x0;
        if (flushedRect.y0 < sl->pending.y0) sl->pending.y0 = flushedRect.y0;
        if (flushedRect.x1 > sl->pending.x1) sl->pending.x1 = flushedRect.x1;
        if (flushedRect.y1 > sl->pending.y1) sl->pending.y1 = flushedRect.y1;
    }
}

#endif /* XEFLIP_FOREIGN_SYNC_H */

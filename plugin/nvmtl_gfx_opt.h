/*
 * nvmtl_gfx_opt.h -- Pure C11 helpers for NVMTLDriver anti-flicker & 90Hz
 * optimizations: partial dirty-rect alignment/packing, XGDR Selector 4 foreign
 * IOSurface packet packing, and Intel NMXAccel Electron/Chrome ANGLE matching.
 *
 * Shared by NVMTLDevice.m / NVMTLObjects.m / NVMTLEventSync.m / nvmtl_vk.c
 * and host ASan+UBSan unit tests.
 */
#ifndef NVMTL_GFX_OPT_H
#define NVMTL_GFX_OPT_H

#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <time.h>
#include <limits.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/stat.h>

#define NVMTL_FOREIGN_OP_PROBE         0u
#define NVMTL_FOREIGN_OP_MARK_PENDING  1u
#define NVMTL_FOREIGN_OP_MARK_READY    2u
#define NVMTL_FOREIGN_OP_WAIT_READY    3u
#define NVMTL_FOREIGN_OP_WAIT_AND_MARK 4u
#define NVMTL_FOREIGN_FLAG_READ_ONLY   (1u << 16)
#define NVMTL_FOREIGN_CAP_READ_ONLY          (1u << 16)
#define NVMTL_FOREIGN_CAP_NO_ACQUIRE_ON_FAIL (1u << 17)
#define NVMTL_FOREIGN_MAX_SIDS        28u
#define NVMTL_FOREIGN_BUF_SIDS        256u
#define NVMTL_WS_FOREIGN_HOLD_MAX     48u

/* Align [x0, y0, x1, y1) outward to 16px boundaries clamped to [0..natW]/[0..natH].
 * Returns 1 iff the resulting rect is non-empty, fits in 16-bit dirty packing,
 * and covers strictly less than 75% of the full surface area. */
static inline int nvmtl_align_partial_rect(
    int32_t x0, int32_t y0, int32_t x1, int32_t y1,
    uint32_t natW, uint32_t natH,
    uint32_t *ax0, uint32_t *ay0, uint32_t *ax1, uint32_t *ay1)
{
    if (natW == 0u || natH == 0u || natW > 0xffffu || natH > 0xffffu) return 0;
    if (x1 <= x0 || y1 <= y0) return 0;

    int64_t cx0 = (int64_t)x0;
    int64_t cy0 = (int64_t)y0;
    int64_t cx1 = (int64_t)x1;
    int64_t cy1 = (int64_t)y1;
    if (cx0 < 0) cx0 = 0;
    if (cy0 < 0) cy0 = 0;
    if (cx0 > (int64_t)natW) cx0 = (int64_t)natW;
    if (cy0 > (int64_t)natH) cy0 = (int64_t)natH;
    if (cx1 < 0) cx1 = 0;
    if (cy1 < 0) cy1 = 0;
    if (cx1 > (int64_t)natW) cx1 = (int64_t)natW;
    if (cy1 > (int64_t)natH) cy1 = (int64_t)natH;
    if (cx1 <= cx0 || cy1 <= cy0) return 0;

    const uint32_t rx0 = (uint32_t)((uint64_t)cx0 & ~(uint64_t)15u);
    const uint32_t ry0 = (uint32_t)((uint64_t)cy0 & ~(uint64_t)15u);
    uint64_t ux1 = ((uint64_t)cx1 + 15u) & ~(uint64_t)15u;
    uint64_t uy1 = ((uint64_t)cy1 + 15u) & ~(uint64_t)15u;
    if (ux1 > (uint64_t)natW) ux1 = (uint64_t)natW;
    if (uy1 > (uint64_t)natH) uy1 = (uint64_t)natH;
    const uint32_t rx1 = (uint32_t)ux1;
    const uint32_t ry1 = (uint32_t)uy1;
    if (rx1 <= rx0 || ry1 <= ry0) return 0;

    const uint64_t dirtyArea = (uint64_t)(rx1 - rx0) * (uint64_t)(ry1 - ry0);
    const uint64_t fullArea = (uint64_t)natW * (uint64_t)natH;
    if (dirtyArea * 4u >= fullArea * 3u) return 0;

    if (ax0) *ax0 = rx0;
    if (ay0) *ay0 = ry0;
    if (ax1) *ax1 = rx1;
    if (ay1) *ay1 = ry1;
    return 1;
}

/* Pack [x0, y0, x1, y1) into the 64-bit XGDR Selector 1 scalar payload.
 * Returns 0 if invalid/empty/out of 16-bit range (meaning full frame). */
static inline uint64_t nvmtl_pack_dirty_rect(uint32_t x0, uint32_t y0, uint32_t x1, uint32_t y1)
{
    if (x1 <= x0 || y1 <= y0 || x1 > 0xffffu || y1 > 0xffffu) return 0u;
    return ((uint64_t)(x0 & 0xffffu) << 48) |
           ((uint64_t)(y0 & 0xffffu) << 32) |
           ((uint64_t)(x1 & 0xffffu) << 16) |
           (uint64_t)(y1 & 0xffffu);
}

static inline int nvmtl_unpack_dirty_rect(
    uint64_t packed,
    uint32_t *x0, uint32_t *y0, uint32_t *x1, uint32_t *y1)
{
    if (!packed) return 0;
    const uint32_t rx0 = (uint32_t)((packed >> 48) & 0xffffu);
    const uint32_t ry0 = (uint32_t)((packed >> 32) & 0xffffu);
    const uint32_t rx1 = (uint32_t)((packed >> 16) & 0xffffu);
    const uint32_t ry1 = (uint32_t)(packed & 0xffffu);
    if (rx1 <= rx0 || ry1 <= ry0) return 0;
    if (x0) *x0 = rx0;
    if (y0) *y0 = ry0;
    if (x1) *x1 = rx1;
    if (y1) *y1 = ry1;
    return 1;
}

static inline uint32_t nvmtl_gcd_u32(uint32_t a, uint32_t b)
{
    while (b != 0u) {
        const uint32_t t = a % b;
        a = b;
        b = t;
    }
    return a;
}

/* Compute an exact rational-lattice-aligned partial vkCmdBlitImage region
 * from src (srcW x srcH) to dst (dstW x dstH) covering [x0, y0, x1, y1) + 1-texel
 * bilinear halo, plus the 16px-aligned CLWB dirty rect in dst coordinates.
 * Guarantees sx0*dstW == dx0*srcW, sx1*dstW == dx1*srcW, sy0*dstH == dy0*srcH,
 * sy1*dstH == dy1*srcH and CLWB rect area < 75% of dstW*dstH. */
static inline int nvmtl_align_scaled_partial_rect(
    int32_t x0, int32_t y0, int32_t x1, int32_t y1,
    uint32_t srcW, uint32_t srcH, uint32_t dstW, uint32_t dstH,
    uint32_t *outSx0, uint32_t *outSy0, uint32_t *outSx1, uint32_t *outSy1,
    uint32_t *outDx0, uint32_t *outDy0, uint32_t *outDx1, uint32_t *outDy1,
    uint32_t *outClwbX0, uint32_t *outClwbY0, uint32_t *outClwbX1, uint32_t *outClwbY1)
{
    if (!srcW || !srcH || !dstW || !dstH || dstW > 0xffffu || dstH > 0xffffu) return 0;
    if (x1 <= x0 || y1 <= y0) return 0;

    int64_t cx0 = (int64_t)x0;
    int64_t cy0 = (int64_t)y0;
    int64_t cx1 = (int64_t)x1;
    int64_t cy1 = (int64_t)y1;
    if (cx0 < 0) cx0 = 0;
    if (cy0 < 0) cy0 = 0;
    if (cx0 > (int64_t)srcW) cx0 = (int64_t)srcW;
    if (cy0 > (int64_t)srcH) cy0 = (int64_t)srcH;
    if (cx1 < 0) cx1 = 0;
    if (cy1 < 0) cy1 = 0;
    if (cx1 > (int64_t)srcW) cx1 = (int64_t)srcW;
    if (cy1 > (int64_t)srcH) cy1 = (int64_t)srcH;
    if (cx1 <= cx0 || cy1 <= cy0) return 0;

    const uint32_t hx0 = (cx0 > 0) ? (uint32_t)(cx0 - 1) : 0u;
    const uint32_t hy0 = (cy0 > 0) ? (uint32_t)(cy0 - 1) : 0u;
    const uint32_t hx1 = (cx1 < (int64_t)srcW) ? (uint32_t)(cx1 + 1) : srcW;
    const uint32_t hy1 = (cy1 < (int64_t)srcH) ? (uint32_t)(cy1 + 1) : srcH;

    const uint32_t gx = nvmtl_gcd_u32(srcW, dstW);
    const uint32_t gy = nvmtl_gcd_u32(srcH, dstH);
    const uint32_t px = srcW / gx;
    const uint32_t qx = dstW / gx;
    const uint32_t py = srcH / gy;
    const uint32_t qy = dstH / gy;

    const uint32_t kx0 = hx0 / px;
    const uint32_t ky0 = hy0 / py;
    uint32_t kx1 = (uint32_t)(((uint64_t)hx1 + (uint64_t)px - 1u) / (uint64_t)px);
    uint32_t ky1 = (uint32_t)(((uint64_t)hy1 + (uint64_t)py - 1u) / (uint64_t)py);
    if (kx1 > gx) kx1 = gx;
    if (ky1 > gy) ky1 = gy;
    if (kx1 <= kx0 || ky1 <= ky0) return 0;

    const uint32_t sx0 = kx0 * px;
    const uint32_t sx1 = kx1 * px;
    const uint32_t sy0 = ky0 * py;
    const uint32_t sy1 = ky1 * py;
    const uint32_t dx0 = kx0 * qx;
    const uint32_t dx1 = kx1 * qx;
    const uint32_t dy0 = ky0 * qy;
    const uint32_t dy1 = ky1 * qy;

    uint32_t ax0 = 0u, ay0 = 0u, ax1 = 0u, ay1 = 0u;
    if (!nvmtl_align_partial_rect((int32_t)dx0, (int32_t)dy0, (int32_t)dx1, (int32_t)dy1,
                                  dstW, dstH, &ax0, &ay0, &ax1, &ay1))
        return 0;

    if (outSx0) *outSx0 = sx0;
    if (outSy0) *outSy0 = sy0;
    if (outSx1) *outSx1 = sx1;
    if (outSy1) *outSy1 = sy1;
    if (outDx0) *outDx0 = dx0;
    if (outDy0) *outDy0 = dy0;
    if (outDx1) *outDx1 = dx1;
    if (outDy1) *outDy1 = dy1;
    if (outClwbX0) *outClwbX0 = ax0;
    if (outClwbY0) *outClwbY0 = ay0;
    if (outClwbX1) *outClwbX1 = ax1;
    if (outClwbY1) *outClwbY1 = ay1;
    return 1;
}

/* Merge one sealed part's dirty rect (partPacked == 0 => full frame) into a texture's
 * per-command-buffer accumulated WindowServer dirty state.
 * Invariant: once any part in cbId requires full frame (or union reaches >= 75% area),
 * *ioStickyFull becomes 1 and *ioPacked becomes 0 for the rest of cbId so a later partial
 * part in the same command buffer can never overwrite prior full-frame damage. */
static inline void nvmtl_ws_dirty_merge_part(
    uint64_t *ioOwner, uint64_t *ioPacked, uint8_t *ioStickyFull,
    uint64_t cbId, uint64_t partPacked, uint32_t natW, uint32_t natH)
{
    if (!ioOwner || !ioPacked || !ioStickyFull || !cbId) return;
    if (*ioOwner != cbId) {
        *ioOwner = cbId;
        if (partPacked != 0u) {
            uint32_t x0 = 0u, y0 = 0u, x1 = 0u, y1 = 0u;
            uint32_t ax0 = 0u, ay0 = 0u, ax1 = 0u, ay1 = 0u;
            if (nvmtl_unpack_dirty_rect(partPacked, &x0, &y0, &x1, &y1) &&
                nvmtl_align_partial_rect((int32_t)x0, (int32_t)y0, (int32_t)x1, (int32_t)y1,
                                         natW, natH, &ax0, &ay0, &ax1, &ay1)) {
                *ioPacked = nvmtl_pack_dirty_rect(ax0, ay0, ax1, ay1);
                *ioStickyFull = (*ioPacked == 0u) ? 1u : 0u;
            } else {
                *ioPacked = 0u;
                *ioStickyFull = 1u;
            }
        } else {
            *ioPacked = 0u;
            *ioStickyFull = 1u;
        }
        return;
    }
    if (*ioStickyFull || *ioPacked == 0u || partPacked == 0u) {
        *ioPacked = 0u;
        *ioStickyFull = 1u;
        return;
    }
    uint32_t px0 = 0u, py0 = 0u, px1 = 0u, py1 = 0u;
    uint32_t qx0 = 0u, qy0 = 0u, qx1 = 0u, qy1 = 0u;
    uint32_t ux0 = 0u, uy0 = 0u, ux1 = 0u, uy1 = 0u;
    if (nvmtl_unpack_dirty_rect(*ioPacked, &px0, &py0, &px1, &py1) &&
        nvmtl_unpack_dirty_rect(partPacked, &qx0, &qy0, &qx1, &qy1) &&
        nvmtl_align_partial_rect((int32_t)(px0 < qx0 ? px0 : qx0),
                                 (int32_t)(py0 < qy0 ? py0 : qy0),
                                 (int32_t)(px1 > qx1 ? px1 : qx1),
                                 (int32_t)(py1 > qy1 ? py1 : qy1),
                                 natW, natH, &ux0, &uy0, &ux1, &uy1)) {
        *ioPacked = nvmtl_pack_dirty_rect(ux0, uy0, ux1, uy1);
        if (*ioPacked == 0u) *ioStickyFull = 1u;
    } else {
        *ioPacked = 0u;
        *ioStickyFull = 1u;
    }
}

/* Seal one part's dirty rect for a direct native WindowServer scanout surface (!xescaleTiled).
 * Increments *ioFrames once per distinct cbId; enforces >= 4 completed full frames (*ioFrames > 4)
 * and !noPartial before allowing any partial packed rect, then merges with sticky-full safety. */
static inline void nvmtl_ws_native_dirty_seal(
    uint64_t *ioWsOwner, uint64_t *ioWsPacked, uint8_t *ioWsStickyFull, uint32_t *ioFrames,
    uint64_t cbId, uint64_t cbDirtyOwner, int cbDirtyFull, int cbDirtyValid,
    int32_t dx0, int32_t dy0, int32_t dx1, int32_t dy1,
    uint32_t natW, uint32_t natH, int noPartial)
{
    if (!ioWsOwner || !ioWsPacked || !ioWsStickyFull || !ioFrames || !cbId) return;
    if (*ioWsOwner != cbId && *ioFrames < 0xffffffffu) {
        (*ioFrames)++;
    }
    uint64_t partPacked = 0u;
    if (*ioFrames > 4u && !noPartial && !cbDirtyFull && cbDirtyValid && cbDirtyOwner == cbId) {
        uint32_t ax0 = 0u, ay0 = 0u, ax1 = 0u, ay1 = 0u;
        if (nvmtl_align_partial_rect(dx0, dy0, dx1, dy1, natW, natH, &ax0, &ay0, &ax1, &ay1)) {
            partPacked = nvmtl_pack_dirty_rect(ax0, ay0, ax1, ay1);
        }
    }
    nvmtl_ws_dirty_merge_part(ioWsOwner, ioWsPacked, ioWsStickyFull, cbId, partPacked, natW, natH);
}

/* Pack 16px-aligned tight [x0, y0, x1, y1) bounds without the 75% union-area cutoff when
 * a partial row-band mask (0 < popcount <= NVMTL_WS_PARTIAL_BAND_MAX) already proves the
 * frame is partial (e.g. disjoint top menu-bar + bottom dock updates), so Selector 1
 * nvXeWsMark receives both the bandMask and tight horizontal/vertical X/Y bounds.
 * Returns 0 when empty, invalid, or covering the entire [0, 0, natW, natH) surface. */
static inline uint64_t nvmtl_pack_tight_band_bounds(
    int32_t x0, int32_t y0, int32_t x1, int32_t y1,
    uint32_t natW, uint32_t natH,
    uint32_t *outAx0, uint32_t *outAy0, uint32_t *outAx1, uint32_t *outAy1)
{
    if (natW == 0u || natH == 0u || natW > 0xffffu || natH > 0xffffu) return 0u;
    if (x1 <= x0 || y1 <= y0) return 0u;
    int64_t cx0 = x0 < 0 ? 0 : (x0 > (int64_t)natW ? (int64_t)natW : (int64_t)x0);
    int64_t cy0 = y0 < 0 ? 0 : (y0 > (int64_t)natH ? (int64_t)natH : (int64_t)y0);
    int64_t cx1 = x1 < 0 ? 0 : (x1 > (int64_t)natW ? (int64_t)natW : (int64_t)x1);
    int64_t cy1 = y1 < 0 ? 0 : (y1 > (int64_t)natH ? (int64_t)natH : (int64_t)y1);
    if (cx1 <= cx0 || cy1 <= cy0) return 0u;
    const uint32_t rx0 = (uint32_t)((uint64_t)cx0 & ~(uint64_t)15u);
    const uint32_t ry0 = (uint32_t)((uint64_t)cy0 & ~(uint64_t)15u);
    uint64_t ux1 = ((uint64_t)cx1 + 15u) & ~(uint64_t)15u;
    uint64_t uy1 = ((uint64_t)cy1 + 15u) & ~(uint64_t)15u;
    if (ux1 > (uint64_t)natW) ux1 = (uint64_t)natW;
    if (uy1 > (uint64_t)natH) uy1 = (uint64_t)natH;
    const uint32_t rx1 = (uint32_t)ux1;
    const uint32_t ry1 = (uint32_t)uy1;
    if (rx1 <= rx0 || ry1 <= ry0) return 0u;
    if (outAx0) *outAx0 = rx0;
    if (outAy0) *outAy0 = ry0;
    if (outAx1) *outAx1 = rx1;
    if (outAy1) *outAy1 = ry1;
    if (rx0 == 0u && ry0 == 0u && rx1 == natW && ry1 == natH) return 0u;
    return nvmtl_pack_dirty_rect(rx0, ry0, rx1, ry1);
}

/* Pack the next chunk of up to 28 non-zero uint32_t IOSurfaceIDs for XGDR Selector 4
 * starting at sids[*ioCursor .. count-1], advancing *ioCursor past consumed slots.
 * Embedded zeros are skipped so packets are maximally dense and SIDs 28..N-1 are never truncated. */
static inline uint32_t nvmtl_pack_foreign_sids_chunk(
    uint32_t op, const uint32_t *sids, uint32_t count, uint32_t *ioCursor,
    uint64_t outScalars[15], uint32_t *outScalarCount)
{
    for (uint32_t i = 0; i < 15u; i++) outScalars[i] = 0u;
    uint32_t packed = 0u;
    uint32_t cur = ioCursor ? *ioCursor : 0u;
    if (sids && cur < count) {
        while (cur < count && packed < NVMTL_FOREIGN_MAX_SIDS) {
            const uint32_t sid = sids[cur++];
            if (!sid) continue;
            outScalars[1u + (packed >> 1)] |= (packed & 1u) ? ((uint64_t)sid << 32) : (uint64_t)sid;
            packed++;
        }
    }
    if (ioCursor) *ioCursor = cur;
    outScalars[0] = (uint64_t)(op & 0xffu) | ((uint64_t)(packed & 0xffu) << 8) | (uint64_t)(op & 0xffff0000u);
    if (outScalarCount) *outScalarCount = 1u + ((packed + 1u) >> 1);
    return packed;
}

/* Deduplicate non-zero SIDs and sort ascending (canonical lock order across processes, r73).
 * Returns the compacted count. */
static inline uint32_t nvmtl_foreign_sids_dedup_sort(uint32_t *sids, uint32_t count)
{
    if (!sids || !count) return 0u;
    uint32_t n = 0u;
    for (uint32_t i = 0u; i < count; i++) {
        if (sids[i] != 0u) sids[n++] = sids[i];
    }
    if (n <= 1u) return n;
    for (uint32_t i = 1u; i < n; i++) {
        const uint32_t key = sids[i];
        uint32_t j = i;
        while (j > 0u && sids[j - 1u] > key) {
            sids[j] = sids[j - 1u];
            j--;
        }
        sids[j] = key;
    }
    uint32_t w = 1u;
    for (uint32_t i = 1u; i < n; i++) {
        if (sids[i] != sids[w - 1u]) sids[w++] = sids[i];
    }
    return w;
}

/* Pack up to 28 non-zero uint32_t IOSurfaceIDs for XGDR Selector 4 (nvXeForeignSurfCtl).
 * outScalars[0] = (op & 0xff) | ((packedCount & 0xff) << 8).
 * outScalars[1 + (k >> 1)] packs two sids (even in low 32 bits, odd in high 32 bits).
 * *outScalarCount = 1 + ((packedCount + 1) >> 1) (in 1..15).
 * Returns the number of packed non-zero sids (<= 28). */
static inline uint32_t nvmtl_pack_foreign_sids(
    uint32_t op, const uint32_t *sids, uint32_t count,
    uint64_t outScalars[15], uint32_t *outScalarCount)
{
    uint32_t cur = 0u;
    return nvmtl_pack_foreign_sids_chunk(op, sids, count, &cur, outScalars, outScalarCount);
}

typedef int (*nvmtl_foreign_send_fn)(const uint64_t scalars[15], uint32_t scalarCount, void *ctx);

#define NVMTL_FOREIGN_STATUS_OK           0
#define NVMTL_FOREIGN_STATUS_TIMEOUT      1
#define NVMTL_FOREIGN_STATUS_DEADLOCK     2
#define NVMTL_FOREIGN_STATUS_CAP_REJECTED 3

/* Dispatch ALL non-zero SIDs in sids[0..count-1] in 28-SID chunks via sendFn.
 * op carries base op in bits 0..7 and optional flags (e.g. NVMTL_FOREIGN_FLAG_READ_ONLY) in bits 16..31.
 * sendFn returns < 0 on IOKit transport error, or kernel scalarOutput[0] status:
 *   0 = OK, 1 = TIMEOUT, 2 = DEADLOCK, 3 = CAP_REJECTED.
 * - MARK_PENDING / WAIT_AND_MARK are atomic across chunks: on < 0, CAP_REJECTED, or WAIT_AND_MARK
 *   TIMEOUT/DEADLOCK, any already-acquired holds are rolled back with MARK_READY|flags before returning sr,
 *   so callers NEVER observe partial or phantom ownership (r73).
 *   If rollback itself fails transport for any chunk, those un-rolled-back SIDs are written to
 *   outLeakedSids[0..*outLeakedCount-1] so callers retain them for cleanup (P1-C).
 *   When noAcquireOnFail != 0 (XeGfxAccel >= 0.9.19), kernel did not acquire on TIMEOUT/DEADLOCK, so only
 *   earlier chunks are rolled back; when noAcquireOnFail == 0 (0.9.18), current chunk is included in rollback.
 * - MARK_READY / WAIT_READY always visit every chunk (never truncating SIDs 28..N-1). */
static inline int nvmtl_foreign_dispatch_chunks_ex2(
    uint32_t op, const uint32_t *sids, uint32_t count,
    int noAcquireOnFail,
    nvmtl_foreign_send_fn sendFn, void *ctx,
    uint32_t *outLeakedSids, uint32_t *outLeakedCount)
{
    if (outLeakedCount) *outLeakedCount = 0u;
    if (!sids || !count || !sendFn) return 0;
    const uint32_t baseOp = op & 0xffu;
    const uint32_t flags = op & 0xffff0000u;
    const int isMarkingOp = (baseOp == NVMTL_FOREIGN_OP_MARK_PENDING || baseOp == NVMTL_FOREIGN_OP_WAIT_AND_MARK);
    int rc = NVMTL_FOREIGN_STATUS_OK;
    uint32_t cur = 0u;
    uint32_t markedPrefixEnd = 0u;
    while (cur < count) {
        uint64_t in[15];
        uint32_t nin = 0u;
        const uint32_t packed = nvmtl_pack_foreign_sids_chunk(op, sids, count, &cur, in, &nin);
        if (!packed) break;
        int sr = sendFn(in, nin, ctx);
        if (sr < 0 && baseOp == NVMTL_FOREIGN_OP_MARK_READY) {
            /* Per-chunk retry on transient transport error (r71 B01): never re-send earlier chunks. */
            sr = sendFn(in, nin, ctx);
        }
        const int isWaitFail = (baseOp == NVMTL_FOREIGN_OP_WAIT_AND_MARK &&
                                (sr == NVMTL_FOREIGN_STATUS_TIMEOUT || sr == NVMTL_FOREIGN_STATUS_DEADLOCK));
        if (sr < 0 || sr == NVMTL_FOREIGN_STATUS_CAP_REJECTED || isWaitFail) {
            if (isMarkingOp) {
                const uint32_t rbEnd = (isWaitFail && !noAcquireOnFail) ? cur : markedPrefixEnd;
                uint32_t rbCur = 0u;
                uint32_t nLeaked = 0u;
                while (rbCur < rbEnd) {
                    const uint32_t rbChunkStart = rbCur;
                    uint64_t rbIn[15];
                    uint32_t rbNin = 0u;
                    const uint32_t rbPacked = nvmtl_pack_foreign_sids_chunk(
                        NVMTL_FOREIGN_OP_MARK_READY | flags, sids, rbEnd, &rbCur, rbIn, &rbNin);
                    if (!rbPacked) break;
                    int rbr = sendFn(rbIn, rbNin, ctx);
                    if (rbr < 0) rbr = sendFn(rbIn, rbNin, ctx);
                    if (rbr < 0 && outLeakedSids) {
                        for (uint32_t k = rbChunkStart; k < rbCur; k++) {
                            if (sids[k] != 0u) outLeakedSids[nLeaked++] = sids[k];
                        }
                    }
                }
                if (outLeakedCount) *outLeakedCount = nLeaked;
                return sr;
            }
            if (sr < 0) rc = sr;
            else if (rc >= 0) rc = sr;
        } else {
            if (isMarkingOp) {
                markedPrefixEnd = cur;
            }
            if (rc >= 0 && sr != NVMTL_FOREIGN_STATUS_OK) {
                if (sr == NVMTL_FOREIGN_STATUS_TIMEOUT || rc == NVMTL_FOREIGN_STATUS_OK)
                    rc = sr;
            }
        }
    }
    return rc;
}

static inline int nvmtl_foreign_dispatch_chunks_ex(
    uint32_t op, const uint32_t *sids, uint32_t count,
    int noAcquireOnFail,
    nvmtl_foreign_send_fn sendFn, void *ctx)
{
    return nvmtl_foreign_dispatch_chunks_ex2(op, sids, count, noAcquireOnFail, sendFn, ctx, NULL, NULL);
}

static inline int nvmtl_foreign_dispatch_chunks(
    uint32_t op, const uint32_t *sids, uint32_t count,
    nvmtl_foreign_send_fn sendFn, void *ctx)
{
    return nvmtl_foreign_dispatch_chunks_ex(op, sids, count, 1, sendFn, ctx);
}

/* Dispatch MARK_READY (with optional flags in bits 16..31) in 28-SID chunks with per-chunk retry
 * on transport error (r71 B01 / r73 RO holds).
 * Never re-sends chunks that already succeeded; writes ONLY unconfirmed SIDs to outFailedSids. */
static inline int nvmtl_foreign_dispatch_release_chunks_flags(
    uint32_t flags, const uint32_t *sids, uint32_t count,
    nvmtl_foreign_send_fn sendFn, void *ctx,
    uint32_t *outFailedSids, uint32_t *outFailedCount)
{
    if (outFailedCount) *outFailedCount = 0u;
    if (!sids || !count || !sendFn) return 0;
    const uint32_t relOp = NVMTL_FOREIGN_OP_MARK_READY | (flags & 0xffff0000u);
    int rc = NVMTL_FOREIGN_STATUS_OK;
    uint32_t cur = 0u;
    uint32_t nFail = 0u;
    while (cur < count) {
        const uint32_t chunkStart = cur;
        uint64_t in[15];
        uint32_t nin = 0u;
        const uint32_t packed = nvmtl_pack_foreign_sids_chunk(
            relOp, sids, count, &cur, in, &nin);
        if (!packed) break;
        int sr = sendFn(in, nin, ctx);
        if (sr < 0) sr = sendFn(in, nin, ctx);
        if (sr < 0) {
            rc = sr;
            if (outFailedSids) {
                for (uint32_t k = chunkStart; k < cur; k++) {
                    if (sids[k] != 0u) outFailedSids[nFail++] = sids[k];
                }
            }
        } else if (rc >= 0 && sr != NVMTL_FOREIGN_STATUS_OK) {
            rc = sr;
        }
    }
    if (outFailedCount) *outFailedCount = nFail;
    return rc;
}

static inline int nvmtl_foreign_dispatch_release_chunks(
    const uint32_t *sids, uint32_t count,
    nvmtl_foreign_send_fn sendFn, void *ctx,
    uint32_t *outFailedSids, uint32_t *outFailedCount)
{
    return nvmtl_foreign_dispatch_release_chunks_flags(0u, sids, count, sendFn, ctx, outFailedSids, outFailedCount);
}

/* Remove every sid in cand[0..candCount-1] that is present in held[0..*ioHeldCount-1],
 * compacting held in-place and writing each removed sid (once) to outReleased.
 * Returns the number of SIDs moved to outReleased. */
static inline uint32_t nvmtl_foreign_take_ready_subset(
    uint32_t *held, uint32_t *ioHeldCount,
    const uint32_t *cand, uint32_t candCount,
    uint32_t *outReleased, uint32_t outCap)
{
    if (!held || !ioHeldCount || !cand || !candCount || !outReleased || !outCap) return 0u;
    const uint32_t nHeld = *ioHeldCount;
    if (!nHeld) return 0u;
    uint32_t nRel = 0u;
    uint32_t w = 0u;
    for (uint32_t i = 0u; i < nHeld; i++) {
        const uint32_t sid = held[i];
        int match = 0;
        for (uint32_t j = 0u; j < candCount; j++) {
            if (cand[j] == sid) { match = 1; break; }
        }
        if (match && nRel < outCap) {
            outReleased[nRel++] = sid;
        } else {
            held[w++] = sid;
        }
    }
    *ioHeldCount = w;
    return nRel;
}

/* Append non-zero sid into buf[0..cap-1] with deduplication. Returns 1 if appended else 0. */
static inline int nvmtl_foreign_sid_append(uint32_t *buf, uint32_t *count, uint32_t cap, uint32_t sid)
{
    if (!buf || !count || !sid) return 0;
    const uint32_t n = *count;
    if (n >= cap) return 0;
    for (uint32_t i = 0; i < n; i++) {
        if (buf[i] == sid) return 0;
    }
    buf[n] = sid;
    *count = n + 1u;
    return 1;
}

/* O(1) fast-path dedup append using last-SID cache + 2-bit 64-bit bloom filter (r54):
 * Avoids O(N^2) linear scanning when Safari/WebKit.GPU binds 40+ tiles across hundreds of draws. */
static inline int nvmtl_foreign_sid_append_fast(
    uint32_t *buf, uint32_t *count, uint32_t cap,
    uint32_t *lastSid, uint64_t *bloom, uint32_t sid)
{
    if (!buf || !count || !sid) return 0;
    if (lastSid && *lastSid == sid) return 0;
    const uint32_t n = *count;
    if (n >= cap) return 0;
    const uint64_t bit = (1ull << (sid & 63u)) | (1ull << (((sid >> 6) ^ (sid >> 13)) & 63u));
    if (bloom && (*bloom & bit) == bit) {
        for (uint32_t i = 0; i < n; i++) {
            if (buf[i] == sid) {
                if (lastSid) *lastSid = sid;
                return 0;
            }
        }
    }
    buf[n] = sid;
    *count = n + 1u;
    if (lastSid) *lastSid = sid;
    if (bloom) *bloom |= bit;
    return 1;
}

/* Skip recording a sampled IOSurface in _sampledForeign for non-WindowServer Intel processes
 * ONLY when this process itself was the last writer of that host-mapped IOSurface and its
 * IOSurfaceGetSeed() has not changed since (r54).
 * - Own prior GPU writes are already FIFO-ordered on g_queue (no kernel wait needed).
 * - Prevents WebKit.GPU reader-on-reader AB-BA 16ms deadlock against WindowServer's wsForeignHeld.
 * - Any write by another process bumps IOSurfaceGetSeed() -> returns 0 -> full foreign_surf wait. */
static inline int nvmtl_should_skip_self_foreign_sample(
    int is_ws, int is_host_img, uint64_t self_write_tag, uint32_t cur_seed)
{
    if (is_ws || !is_host_img) return 0;
    if ((self_write_tag >> 32) == 0ull) return 0;
    return ((uint32_t)(self_write_tag & 0xffffffffull) == cur_seed) ? 1 : 0;
}

/* Decide whether newTextureWithDescriptor: should emit the "shader writes will be LOST" warning (r54):
 * - Excludes MSAA textures (MTLTextureType2DMultisample=4, 2DMultisampleArray=8), already diagnosed
 *   separately (Intel ANV has shaderStorageImageMultisample=false, matching Apple's non-storage MSAA).
 * - Excludes sRGB formats handled transparently via optimal storage twins (nvmtl_storage_view_for). */
static inline int nvmtl_should_warn_shader_write_lost(
    uint64_t raw_usage, int has_stex, uint32_t mtl_tex_type, int is_srgb_fmt)
{
    if ((raw_usage & 2ull) == 0ull || has_stex) return 0;
    if (mtl_tex_type == 4u || mtl_tex_type == 8u) return 0;
    if (is_srgb_fmt) return 0;
    return 1;
}

/* Build ordered, deduplicated candidate paths for libLLVM.dylib in-memory AIR bitcode reader (r54):
 *  1. <dir(dli_fname)>/air-runtime/libLLVM.dylib (canonical bundled path)
 *  2. /Library/GPUBundles/nvmtl/libLLVM.dylib (flat sibling path alongside libnvmtl_translate.dylib)
 *  3. /Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/air-runtime/libLLVM.dylib */
static inline uint32_t nvmtl_bitcode_reader_build_candidates(
    const char *dli_fname, char out[][512], uint32_t max_out)
{
    static const char kFlat[] = "/Library/GPUBundles/nvmtl/libLLVM.dylib";
    static const char kBundle[] = "/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/air-runtime/libLLVM.dylib";
    if (!out || max_out == 0u) return 0u;
    uint32_t n = 0u;
    if (dli_fname && dli_fname[0]) {
        const char *slash = strrchr(dli_fname, '/');
        if (slash && slash > dli_fname) {
            const size_t dirlen = (size_t)(slash - dli_fname);
            static const char kRel[] = "/air-runtime/libLLVM.dylib";
            if (dirlen + sizeof(kRel) <= 512u) {
                memcpy(out[n], dli_fname, dirlen);
                memcpy(out[n] + dirlen, kRel, sizeof(kRel));
                n++;
            }
        }
    }
    const char *fallbacks[2] = { kFlat, kBundle };
    for (uint32_t k = 0; k < 2u && n < max_out; k++) {
        int dup = 0;
        for (uint32_t i = 0; i < n; i++) {
            if (strcmp(out[i], fallbacks[k]) == 0) { dup = 1; break; }
        }
        if (!dup) {
            size_t len = strlen(fallbacks[k]);
            if (len < 512u) {
                memcpy(out[n], fallbacks[k], len + 1u);
                n++;
            }
        }
    }
    return n;
}

/* Skip O(N) NSMutableArray LRU move-to-back in nvmtl_surf_pin when the entry is already
 * in the hot top quartile of the pin array (r54). */
static inline int nvmtl_surf_pin_should_promote(size_t idx, size_t count)
{
    if (count <= 4u || idx >= count) return 0;
    return (idx * 4u < count * 3u) ? 1 : 0;
}

/* Max chained in-flight async texture uploads per nvk_image before draining tail (r54). */
#define NVMTL_ASYNCUP_CHAIN_MAX 16u
static inline int nvmtl_asyncup_chain_need_drain(uint32_t depth)
{
    return depth >= NVMTL_ASYNCUP_CHAIN_MAX ? 1 : 0;
}

/* Return WindowServer read-hold slice capped to NVMTL_WS_FOREIGN_HOLD_MAX (tail = frontmost tiles). */
static inline const uint32_t *nvmtl_ws_foreign_hold_slice(
    const uint32_t *sampled, uint32_t nSampled, uint32_t *outCount)
{
    if (!sampled || !nSampled) {
        if (outCount) *outCount = 0u;
        return NULL;
    }
    if (nSampled > NVMTL_WS_FOREIGN_HOLD_MAX) {
        if (outCount) *outCount = NVMTL_WS_FOREIGN_HOLD_MAX;
        return sampled + (nSampled - NVMTL_WS_FOREIGN_HOLD_MAX);
    }
    if (outCount) *outCount = nSampled;
    return sampled;
}

static inline int nvmtl_angle_is_chrome_family(const char *procName)
{
    if (!procName || !procName[0]) return 0;
    return strncmp(procName, "Google Chrome", 13) == 0 ||
           strncmp(procName, "Brave Browser", 13) == 0 ||
           strncmp(procName, "Microsoft Edge", 14) == 0 ||
           strncmp(procName, "Chromium", 8) == 0 ||
           strncmp(procName, "Discord", 7) == 0;
}

static inline int nvmtl_angle_is_system_daemon(const char *procName)
{
    if (!procName || !procName[0]) return 1;
    return strcmp(procName, "WindowServer") == 0 ||
           strcmp(procName, "loginwindow") == 0 ||
           strcmp(procName, "Dock") == 0 ||
           strcmp(procName, "Finder") == 0 ||
           strcmp(procName, "Safari") == 0 ||
           strcmp(procName, "SystemUIServer") == 0 ||
           strcmp(procName, "ControlCenter") == 0 ||
           strcmp(procName, "NotificationCenter") == 0 ||
           strcmp(procName, "SecurityAgent") == 0 ||
           strcmp(procName, "Spotlight") == 0 ||
           strcmp(procName, "CursorUIViewService") == 0 ||
           strcmp(procName, "GeneralSettings") == 0 ||
           strcmp(procName, "TextInputMenuAgent") == 0 ||
           strcmp(procName, "TextInputSwitcher") == 0 ||
           strcmp(procName, "photolibraryd") == 0 ||
           strcmp(procName, "mediaanalysisd") == 0 ||
           strncmp(procName, "Wallpaper", 9) == 0 ||
           strcmp(procName, "coreaudiod") == 0 ||
           strcmp(procName, "launchd") == 0 ||
           strcmp(procName, "VTDecoderXPCService") == 0 ||
           strcmp(procName, "VTEncoderXPCService") == 0 ||
           strncmp(procName, "com.apple.", 10) == 0;
}

/* Decide whether to set ANGLE_FEATURE_OVERRIDES_DISABLED=disableMetalOnNvidia.
 * Never touches WindowServer or Apple system daemons.
 * Respects NVMTL_ANGLE_METAL=0 (force off) and NVMTL_ANGLE_METAL=1 (force on).
 * Chrome-family is enabled on both NVIDIA and Intel NMXAccel.
 * On Intel NMXAccel (onNmxAccel != 0), also enables Electron/CEF/Helper apps. */
static inline int nvmtl_angle_should_enable(const char *procName, int onNmxAccel, const char *optEnv)
{
    if (optEnv && strcmp(optEnv, "0") == 0) return 0;
    if (nvmtl_angle_is_system_daemon(procName)) return 0;
    if (optEnv && strcmp(optEnv, "1") == 0) return 1;
    if (nvmtl_angle_is_chrome_family(procName)) return 1;
    if (!onNmxAccel) return 0;
    if (strstr(procName, "Helper") != NULL) return 1;
    return strncmp(procName, "Antigravity", 11) == 0 ||
           strncmp(procName, "Spotify", 7) == 0 ||
           strncmp(procName, "Claude", 6) == 0 ||
           strncmp(procName, "Termius", 7) == 0 ||
           strncmp(procName, "Signal", 6) == 0 ||
           strcmp(procName, "Code") == 0 ||
           strncmp(procName, "Code ", 5) == 0 ||
           strncmp(procName, "Code-", 5) == 0 ||
           strncmp(procName, "Electron", 8) == 0 ||
           strcmp(procName, "Cursor") == 0;
}

/* Resolve MTLTexture.usage when created with MTLTextureUsageUnknown (0), matching
 * Apple's MTLIOAccelTexture / -[MTLTextureDescriptorInternal validateWithDevice:]:
 *   0x11 = ShaderRead | PixelFormatView (non-identity swizzle)
 *   0x17 = ShaderRead | ShaderWrite | RenderTarget | PixelFormatView (default) */
static inline uint64_t nvmtl_resolved_texture_usage(uint64_t raw_usage, int has_swz)
{
    if (raw_usage != 0ull) return raw_usage;
    return has_swz ? 0x11ull : 0x17ull;
}

static inline int nvmtl_usage_wants_storage(uint64_t raw_usage)
{
    return raw_usage == 0ull || (raw_usage & 2ull) != 0ull;
}

static inline int nvmtl_usage_wants_rt(uint64_t raw_usage)
{
    return raw_usage == 0ull || (raw_usage & 4ull) != 0ull;
}

/* Storage-binding permission on a texture or cached IOSurface wrapper:
 * - Unknown (0) and explicit ShaderWrite (2) permit compute writes.
 * - Explicit format/mip/slice views (has_own_view) require direct storage backing (has_stex). */
static inline int nvmtl_storage_wrapper_allows_write(uint64_t wrapper_raw_usage, int has_own_view, int has_stex)
{
    if (wrapper_raw_usage != 0ull && (wrapper_raw_usage & 2ull) == 0ull) return 0;
    if (has_own_view && !has_stex) return 0;
    return 1;
}

/* Bounded worker concurrency for async shader/pipeline compilation queues.
 * Respects envOverride in [1..64]; defaults to 4 workers on >= 4-core hosts (such as
 * 14-core Meteor Lake Core Ultra 5 125H) and scales down safely on low-core/low-RAM hosts. */
static inline int nvmtl_compile_worker_count(
    int physicalCpus, int perf0Cpus, uint64_t physMemBytes, const char *envOverride)
{
    if (envOverride && envOverride[0]) {
        long v = 0;
        const char *p = envOverride;
        while (*p == ' ' || *p == '\t') p++;
        if (*p >= '0' && *p <= '9') {
            while (*p >= '0' && *p <= '9' && v < 1000) { v = v * 10 + (*p - '0'); p++; }
            if (v >= 1 && v <= 64) return (int)v;
        }
    }
    int cores = perf0Cpus > 0 ? perf0Cpus : physicalCpus;
    int width = 1;
    if (cores >= 4) {
        width = (physicalCpus > 16) ? 8 : 4;
    } else if (cores > 1) {
        width = cores - 1;
    }
    if (physMemBytes > 0u) {
        uint64_t byMem = physMemBytes >> 31; /* 1 worker per 2 GiB */
        if (byMem < 1u) byMem = 1u;
        if ((uint64_t)width > byMem) width = (int)byMem;
    }
    return width < 1 ? 1 : width;
}

typedef int (*nvmtl_dir_probe_fn)(const char *path, void *ctx);

static inline size_t nvmtl_join_clean_path(char *dst, size_t cap, const char *base, const char *sub)
{
    if (!dst || cap == 0u || !base || !base[0]) return 0u;
    size_t blen = strlen(base);
    while (blen > 1u && base[blen - 1u] == '/') blen--;
    size_t slen = (sub && sub[0]) ? strlen(sub) : 0u;
    if (slen == 0u) {
        if (blen + 1u > cap) return 0u;
        memcpy(dst, base, blen);
        dst[blen] = '\0';
        return blen;
    }
    while (slen > 0u && sub[0] == '/') { sub++; slen--; }
    const int needSlash = (blen > 0u && base[blen - 1u] != '/');
    const size_t total = blen + (needSlash ? 1u : 0u) + slen;
    if (total + 1u > cap) return 0u;
    memcpy(dst, base, blen);
    size_t pos = blen;
    if (needSlash) dst[pos++] = '/';
    memcpy(dst + pos, sub, slen);
    dst[total] = '\0';
    return total;
}

/* Resolve a verified writable MESA_SHADER_CACHE_DIR before libvulkan_intel.dylib loads.
 * Returns:
 *   0 -> existing MESA_SHADER_CACHE_DIR / XDG_CACHE_HOME / HOME/.cache is already writable (or disabled)
 *   1 -> outDir populated with a verified writable fallback directory to setenv("MESA_SHADER_CACHE_DIR")
 *  -1 -> no writable directory available (Seatbelt denies all candidates) */
static inline int nvmtl_resolve_mesa_cache_dir(
    const char *curMesaDir, const char *curXdgCache, const char *noCacheEnv,
    const char *homeDir, const char *darwinCacheDir, const char *darwinTempDir,
    const char *tmpDir, const char *progName,
    nvmtl_dir_probe_fn probeFn, void *probeCtx,
    char *outDir, size_t outCap)
{
    if (!probeFn || !outDir || outCap < 16u) return -1;
    outDir[0] = '\0';
    if (noCacheEnv && noCacheEnv[0] && noCacheEnv[0] != '0') return 0;

    if (curMesaDir && curMesaDir[0] && probeFn(curMesaDir, probeCtx)) return 0;
    if ((!curMesaDir || !curMesaDir[0]) && curXdgCache && curXdgCache[0] && probeFn(curXdgCache, probeCtx)) return 0;
    if ((!curMesaDir || !curMesaDir[0]) && (!curXdgCache || !curXdgCache[0]) && homeDir && homeDir[0]) {
        char homeCache[1024];
        if (nvmtl_join_clean_path(homeCache, sizeof homeCache, homeDir, ".cache") > 0u &&
            probeFn(homeCache, probeCtx)) {
            return 0;
        }
    }

    char cand[1024];
    /* 1. Darwin user cache dir root (Safari com.apple.WebKit.GPU, App Sandbox) */
    if (darwinCacheDir && darwinCacheDir[0] &&
        nvmtl_join_clean_path(cand, sizeof cand, darwinCacheDir, "nvmtl-mesa") > 0u &&
        probeFn(cand, probeCtx) && strlen(cand) + 1u <= outCap) {
        memcpy(outDir, cand, strlen(cand) + 1u);
        return 1;
    }
    /* 2. Per-process Darwin user cache dir (WindowServer allows .../C/WindowServer) */
    if (darwinCacheDir && darwinCacheDir[0] && progName && progName[0]) {
        char sub[256];
        size_t plen = strlen(progName);
        if (plen > 0u && plen < 200u && !strchr(progName, '/')) {
            memcpy(sub, progName, plen);
            memcpy(sub + plen, "/nvmtl-mesa", 12u);
            if (nvmtl_join_clean_path(cand, sizeof cand, darwinCacheDir, sub) > 0u &&
                probeFn(cand, probeCtx) && strlen(cand) + 1u <= outCap) {
                memcpy(outDir, cand, strlen(cand) + 1u);
                return 1;
            }
        }
    }
    /* 3. TMPDIR/nvmtl-mesa */
    if (tmpDir && tmpDir[0] &&
        nvmtl_join_clean_path(cand, sizeof cand, tmpDir, "nvmtl-mesa") > 0u &&
        probeFn(cand, probeCtx) && strlen(cand) + 1u <= outCap) {
        memcpy(outDir, cand, strlen(cand) + 1u);
        return 1;
    }
    /* 4. Darwin user temp dir /nvmtl-mesa */
    if (darwinTempDir && darwinTempDir[0] &&
        nvmtl_join_clean_path(cand, sizeof cand, darwinTempDir, "nvmtl-mesa") > 0u &&
        probeFn(cand, probeCtx) && strlen(cand) + 1u <= outCap) {
        memcpy(outDir, cand, strlen(cand) + 1u);
        return 1;
    }
    /* 5. Darwin user temp dir /TemporaryItems/nvmtl-mesa (Chromium/Electron GPU sandbox) */
    if (darwinTempDir && darwinTempDir[0] &&
        nvmtl_join_clean_path(cand, sizeof cand, darwinTempDir, "TemporaryItems/nvmtl-mesa") > 0u &&
        probeFn(cand, probeCtx) && strlen(cand) + 1u <= outCap) {
        memcpy(outDir, cand, strlen(cand) + 1u);
        return 1;
    }
    return -1;
}

/* Resolve a verified writable XDG_RUNTIME_DIR before libvulkan_intel.dylib loads.
 * Mesa's get_or_create_user_temp_dir() reads XDG_RUNTIME_DIR and otherwise calls
 * mkdir("/tmp/xdg-runtime-mesa-<uid>"), which Seatbelt denies in sandboxed processes.
 * Returns:
 *   0 -> curXdgRuntime is already set and writable
 *   1 -> outDir populated with a verified writable directory to setenv("XDG_RUNTIME_DIR")
 *  -1 -> no writable directory available */
static inline int nvmtl_resolve_xdg_runtime_dir(
    const char *curXdgRuntime, const char *darwinTempDir, const char *tmpDir,
    const char *mesaCacheDir, const char *darwinCacheDir,
    nvmtl_dir_probe_fn probeFn, void *probeCtx,
    char *outDir, size_t outCap)
{
    if (!probeFn || !outDir || outCap < 16u) return -1;
    outDir[0] = '\0';
    if (curXdgRuntime && curXdgRuntime[0] && probeFn(curXdgRuntime, probeCtx)) return 0;

    char tiDir[1024];
    tiDir[0] = '\0';
    if (darwinTempDir && darwinTempDir[0])
        (void)nvmtl_join_clean_path(tiDir, sizeof tiDir, darwinTempDir, "TemporaryItems");

    const char *cands[5] = {
        darwinTempDir,
        tmpDir,
        tiDir[0] ? tiDir : NULL,
        mesaCacheDir,
        darwinCacheDir
    };
    for (int i = 0; i < 5; i++) {
        char clean[1024];
        if (!cands[i] || !cands[i][0]) continue;
        if (nvmtl_join_clean_path(clean, sizeof clean, cands[i], NULL) == 0u) continue;
        if (probeFn(clean, probeCtx) && strlen(clean) + 1u <= outCap) {
            memcpy(outDir, clean, strlen(clean) + 1u);
            return 1;
        }
    }
    return -1;
}

/* Determine whether a compute-bound IOSurface texture slot should be marked dirty
 * upon dispatch. Never poisons read-only textures (usage without ShaderWrite, or
 * reflection proving the slot is not a storage/write binding); fails safe to dirty
 * when shader reflection is absent and the texture carries storage capability. */
static inline int nvmtl_compute_slot_should_dirty(
    uint64_t raw_usage, int has_stex, int has_tb_storage,
    int refl_state, uint32_t slot, const uint64_t write_mask[2])
{
    if (!nvmtl_usage_wants_storage(raw_usage)) return 0;
    if (refl_state > 0 && write_mask && slot < 128u) {
        return (write_mask[slot >> 6] & (1ull << (slot & 63u))) != 0ull ? 1 : 0;
    }
    return (has_stex || has_tb_storage) ? 1 : 0;
}

/* Validate whether a texture blit destination subresource + origin/size can be tracked
 * as a partial 2D level-0 slice-0 dirty rect [outX0, outY0, outX1, outY1).
 * Returns 1 if partial rect bounds are valid, 0 if caller must fall back to full dirty. */
static inline int nvmtl_blit_dirty_rect_bounds(
    uint32_t mtlType, uint32_t dstLevel, uint32_t dstSlice,
    uint64_t ox, uint64_t oy, uint64_t oz,
    uint64_t w, uint64_t h, uint64_t d,
    int32_t *outX0, int32_t *outY0, int32_t *outX1, int32_t *outY1)
{
    if (mtlType != 2u || dstLevel != 0u || dstSlice != 0u || oz != 0u) return 0;
    if (w == 0u || h == 0u || d > 1u) return 0;
    if (ox > (uint64_t)INT32_MAX || oy > (uint64_t)INT32_MAX) return 0;
    if (w > (uint64_t)INT32_MAX - ox || h > (uint64_t)INT32_MAX - oy) return 0;
    if (outX0) *outX0 = (int32_t)ox;
    if (outY0) *outY0 = (int32_t)oy;
    if (outX1) *outX1 = (int32_t)(ox + w);
    if (outY1) *outY1 = (int32_t)(oy + h);
    return 1;
}

/* Per-command-buffer dirty-rect map (NV-1): keeps per-CB open-part and sealed
 * WindowServer dirty state off shared NVMTLTexture ivars so overlapping CBs
 * targeting the same surface never clobber or race on each other's bounds. */
#define NVMTL_CB_DIRTY_INLINE 16u
typedef struct {
    const void *texKey;
    int32_t dx0, dy0, dx1, dy1;
    uint64_t wsOwner;
    uint64_t wsPacked;
    uint64_t cbBandMask;
    uint64_t wsBandMask;
    uint8_t cbDirtyFull;
    uint8_t cbDirtyValid;
    uint8_t wsStickyFull;
    uint8_t cbTouched;
    uint8_t cbClearValid;
    float cbClearColor[4];
} nvmtl_cb_dirty_entry;

typedef struct {
    nvmtl_cb_dirty_entry inlineEntries[NVMTL_CB_DIRTY_INLINE];
    nvmtl_cb_dirty_entry *heap;
    uint32_t count;
    uint32_t cap;
} nvmtl_cb_dirty_map;

static inline nvmtl_cb_dirty_entry *nvmtl_cb_dirty_map_buf(nvmtl_cb_dirty_map *m)
{
    return m->heap ? m->heap : m->inlineEntries;
}

static inline const nvmtl_cb_dirty_entry *nvmtl_cb_dirty_map_find(const nvmtl_cb_dirty_map *m, const void *texKey)
{
    if (!m || !texKey || m->count == 0u) return NULL;
    const nvmtl_cb_dirty_entry *arr = m->heap ? m->heap : m->inlineEntries;
    for (uint32_t i = 0u; i < m->count; i++) {
        if (arr[i].texKey == texKey) return &arr[i];
    }
    return NULL;
}

static inline nvmtl_cb_dirty_entry *nvmtl_cb_dirty_map_get_or_add(nvmtl_cb_dirty_map *m, const void *texKey)
{
    if (!m || !texKey) return NULL;
    nvmtl_cb_dirty_entry *arr = nvmtl_cb_dirty_map_buf(m);
    for (uint32_t i = 0u; i < m->count; i++) {
        if (arr[i].texKey == texKey) return &arr[i];
    }
    uint32_t cap = m->heap ? m->cap : NVMTL_CB_DIRTY_INLINE;
    if (m->count >= cap) {
        if (cap > UINT32_MAX / 2u) return NULL;
        const uint32_t nextCap = cap * 2u;
        nvmtl_cb_dirty_entry *grown = (nvmtl_cb_dirty_entry *)realloc(m->heap, (size_t)nextCap * sizeof(*grown));
        if (!grown) return NULL;
        if (!m->heap && m->count > 0u) {
            memcpy(grown, m->inlineEntries, (size_t)m->count * sizeof(*grown));
        }
        m->heap = grown;
        m->cap = nextCap;
        arr = grown;
    }
    nvmtl_cb_dirty_entry *e = &arr[m->count++];
    memset(e, 0, sizeof(*e));
    e->texKey = texKey;
    return e;
}

static inline void nvmtl_cb_dirty_map_free(nvmtl_cb_dirty_map *m)
{
    if (!m) return;
    free(m->heap);
    m->heap = NULL;
    m->count = 0u;
    m->cap = 0u;
}

/* WindowServer overlapping pending-mark coalescing (NV-2):
 * tracks the union of dirty rects already sent to XeGfxAccel Selector 1 during
 * the current pending-hold epoch (prevCount == 0 starts a new epoch).
 * Returns 1 when Selector 1 must be issued (with *outSendPd set to the packed
 * rect or 0 for full-surface); returns 0 when the new pending hold is already
 * covered by prior Selector 1 calls in this epoch. */
/* 64-bit vertical row-band projection matching XeGfxAccel 0.9.15 XGDR Selector 1 ABI:
 * bit b (0..63) covers [((uint64_t)b*H + 63)/64 .. (((uint64_t)(b+1)*H + 63)/64)). */
static inline uint64_t nvmtl_band_mask_for_rows(int32_t y0, int32_t y1, uint32_t surfH)
{
    if (surfH == 0u || y1 <= y0) return 0ULL;
    if (y0 < 0) y0 = 0;
    if (y1 > (int32_t)surfH) y1 = (int32_t)surfH;
    if (y1 <= y0) return 0ULL;
    uint32_t b0 = (uint32_t)(((uint64_t)(uint32_t)y0 * 64u) / (uint64_t)surfH);
    uint32_t b1 = (uint32_t)(((uint64_t)(uint32_t)(y1 - 1) * 64u) / (uint64_t)surfH);
    if (b0 > 63u) return 0ULL;
    if (b1 > 63u) b1 = 63u;
    const uint32_t span = b1 - b0 + 1u;
    if (span >= 64u) return ~0ULL;
    return (((1ULL << span) - 1ULL) << b0);
}

static inline void nvmtl_band_run_rows(uint32_t bStart, uint32_t bEnd, uint32_t surfH,
                                       uint32_t *outY0, uint32_t *outY1)
{
    if (bEnd > 63u) bEnd = 63u;
    if (bStart > bEnd || surfH == 0u) {
        if (outY0) *outY0 = 0u;
        if (outY1) *outY1 = 0u;
        return;
    }
    uint32_t y0 = (uint32_t)(((uint64_t)bStart * (uint64_t)surfH + 63u) / 64u);
    uint32_t y1 = (uint32_t)(((uint64_t)(bEnd + 1u) * (uint64_t)surfH + 63u) / 64u);
    if (y1 > surfH) y1 = surfH;
    if (outY0) *outY0 = y0;
    if (outY1) *outY1 = y1;
}

typedef struct {
    uint32_t x0, y0, x1, y1;
    uint64_t sentBands;
    uint32_t gen;
    uint32_t inFlight;
    uint8_t isFull;
    uint8_t valid;
} nvmtl_ws_sent_dirty;

static inline int nvmtl_ws_pending_should_send(
    uint32_t prevCount, nvmtl_ws_sent_dirty *sent,
    uint64_t pd, uint32_t surfW, uint32_t surfH, uint64_t *outSendPd)
{
    if (!sent) {
        if (outSendPd) *outSendPd = pd;
        return 1;
    }
    uint32_t x0 = 0u, y0 = 0u, x1 = 0u, y1 = 0u;
    const int pdValid = nvmtl_unpack_dirty_rect(pd, &x0, &y0, &x1, &y1);
    if (prevCount == 0u || !sent->valid) {
        if (pdValid) {
            sent->x0 = x0; sent->y0 = y0; sent->x1 = x1; sent->y1 = y1;
            sent->isFull = 0u;
            sent->valid = 1u;
            if (outSendPd) *outSendPd = pd;
        } else {
            sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
            sent->isFull = 1u;
            sent->valid = 1u;
            if (outSendPd) *outSendPd = 0u;
        }
        return 1;
    }
    if (sent->isFull) return 0;
    if (!pdValid) {
        sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
        sent->isFull = 1u;
        if (outSendPd) *outSendPd = 0u;
        return 1;
    }
    if (x0 >= sent->x0 && y0 >= sent->y0 && x1 <= sent->x1 && y1 <= sent->y1) {
        return 0;
    }
    uint32_t ux0 = sent->x0 < x0 ? sent->x0 : x0;
    uint32_t uy0 = sent->y0 < y0 ? sent->y0 : y0;
    uint32_t ux1 = sent->x1 > x1 ? sent->x1 : x1;
    uint32_t uy1 = sent->y1 > y1 ? sent->y1 : y1;
    if (surfW > 0u && surfH > 0u) {
        uint32_t ax0 = 0u, ay0 = 0u, ax1 = 0u, ay1 = 0u;
        if (!nvmtl_align_partial_rect((int32_t)ux0, (int32_t)uy0, (int32_t)ux1, (int32_t)uy1,
                                      surfW, surfH, &ax0, &ay0, &ax1, &ay1)) {
            sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
            sent->isFull = 1u;
            if (outSendPd) *outSendPd = 0u;
            return 1;
        }
        ux0 = ax0; uy0 = ay0; ux1 = ax1; uy1 = ay1;
    }
    const uint64_t merged = nvmtl_pack_dirty_rect(ux0, uy0, ux1, uy1);
    if (!merged) {
        sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
        sent->isFull = 1u;
        if (outSendPd) *outSendPd = 0u;
        return 1;
    }
    sent->x0 = ux0; sent->y0 = uy0; sent->x1 = ux1; sent->y1 = uy1;
    if (outSendPd) *outSendPd = merged;
    return 1;
}

static inline int nvmtl_ws_pending_should_send_bands(
    uint32_t prevCount, nvmtl_ws_sent_dirty *sent,
    uint64_t pd, uint64_t bands, uint32_t surfW, uint32_t surfH,
    uint64_t *outSendPd, uint64_t *outSendBands)
{
    const int haveBands = (bands != 0ULL && bands != ~0ULL);
    if (!haveBands) {
        if (outSendBands) *outSendBands = (bands == ~0ULL) ? ~0ULL : 0ULL;
        int rc = nvmtl_ws_pending_should_send(prevCount, sent, pd, surfW, surfH, outSendPd);
        if (sent && sent->isFull) sent->sentBands = ~0ULL;
        return rc;
    }
    if (!sent) {
        if (outSendPd) *outSendPd = pd;
        if (outSendBands) *outSendBands = bands;
        return 1;
    }
    if (prevCount == 0u || !sent->valid) {
        uint32_t x0 = 0u, y0 = 0u, x1 = 0u, y1 = 0u;
        if (nvmtl_unpack_dirty_rect(pd, &x0, &y0, &x1, &y1)) {
            sent->x0 = x0; sent->y0 = y0; sent->x1 = x1; sent->y1 = y1;
        } else {
            sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
        }
        sent->sentBands = bands;
        sent->isFull = 0u;
        sent->valid = 1u;
        if (outSendPd) *outSendPd = pd;
        if (outSendBands) *outSendBands = bands;
        return 1;
    }
    if (sent->isFull) return 0;
    if ((sent->sentBands & bands) == bands && sent->sentBands != 0ULL) return 0;
    sent->sentBands |= bands;
    if (outSendPd) *outSendPd = pd;
    if (outSendBands) *outSendBands = sent->sentBands;
    return 1;
}

/* Two-phase Selector 1 coalescing (r70 G1):
 * Phase 1 (nvmtl_ws_pending_plan_bands): inspects ONLY kernel-confirmed sent state without
 * mutating valid/sentBands/isFull. Never coalesces while sent->inFlight > 0 or !sent->valid.
 * Phase 2 (nvmtl_ws_pending_confirm_bands): merges confirmed (sendPd, sendBands) into sent
 * ONLY after the kernel Selector 1 syscall returns 0 and gen still matches. */
static inline int nvmtl_ws_pending_plan_bands(
    uint32_t prevCount, const nvmtl_ws_sent_dirty *sent,
    uint64_t pd, uint64_t bands, uint32_t surfW, uint32_t surfH,
    uint64_t *outSendPd, uint64_t *outSendBands)
{
    const int haveBands = (bands != 0ULL && bands != ~0ULL);
    if (!sent) {
        if (outSendPd) *outSendPd = pd;
        if (outSendBands) *outSendBands = haveBands ? bands : ((bands == ~0ULL) ? ~0ULL : 0ULL);
        return 1;
    }
    const int confirmed = (prevCount > 0u && sent->valid != 0u);
    const int canCoalesce = (confirmed && sent->inFlight == 0u);
    if (!haveBands) {
        const uint64_t fullBand = (bands == ~0ULL) ? ~0ULL : 0ULL;
        uint32_t x0 = 0u, y0 = 0u, x1 = 0u, y1 = 0u;
        const int pdValid = nvmtl_unpack_dirty_rect(pd, &x0, &y0, &x1, &y1);
        if (!confirmed) {
            if (outSendPd) *outSendPd = pdValid ? pd : 0u;
            if (outSendBands) *outSendBands = pdValid ? fullBand : ~0ULL;
            return 1;
        }
        if (sent->isFull) {
            if (canCoalesce) return 0;
            if (outSendPd) *outSendPd = 0u;
            if (outSendBands) *outSendBands = ~0ULL;
            return 1;
        }
        if (!pdValid) {
            if (outSendPd) *outSendPd = 0u;
            if (outSendBands) *outSendBands = ~0ULL;
            return 1;
        }
        if (x0 >= sent->x0 && y0 >= sent->y0 && x1 <= sent->x1 && y1 <= sent->y1) {
            if (canCoalesce) return 0;
            const uint64_t curPacked = nvmtl_pack_dirty_rect(sent->x0, sent->y0, sent->x1, sent->y1);
            if (outSendPd) *outSendPd = curPacked ? curPacked : pd;
            if (outSendBands) *outSendBands = fullBand;
            return 1;
        }
        uint32_t ux0 = sent->x0 < x0 ? sent->x0 : x0;
        uint32_t uy0 = sent->y0 < y0 ? sent->y0 : y0;
        uint32_t ux1 = sent->x1 > x1 ? sent->x1 : x1;
        uint32_t uy1 = sent->y1 > y1 ? sent->y1 : y1;
        if (surfW > 0u && surfH > 0u) {
            uint32_t ax0 = 0u, ay0 = 0u, ax1 = 0u, ay1 = 0u;
            if (!nvmtl_align_partial_rect((int32_t)ux0, (int32_t)uy0, (int32_t)ux1, (int32_t)uy1,
                                          surfW, surfH, &ax0, &ay0, &ax1, &ay1)) {
                if (outSendPd) *outSendPd = 0u;
                if (outSendBands) *outSendBands = ~0ULL;
                return 1;
            }
            ux0 = ax0; uy0 = ay0; ux1 = ax1; uy1 = ay1;
        }
        const uint64_t merged = nvmtl_pack_dirty_rect(ux0, uy0, ux1, uy1);
        if (outSendPd) *outSendPd = merged;
        if (outSendBands) *outSendBands = merged ? fullBand : ~0ULL;
        return 1;
    }
    if (!confirmed) {
        if (outSendPd) *outSendPd = pd;
        if (outSendBands) *outSendBands = bands;
        return 1;
    }
    if (sent->isFull) {
        if (canCoalesce) return 0;
        if (outSendPd) *outSendPd = 0u;
        if (outSendBands) *outSendBands = ~0ULL;
        return 1;
    }
    uint32_t bx0 = 0u, by0 = 0u, bx1 = 0u, by1 = 0u;
    const int bPdValid = nvmtl_unpack_dirty_rect(pd, &bx0, &by0, &bx1, &by1);
    const int sentFullRect = (sent->x0 == 0u && sent->x1 == 0u);
    if (canCoalesce && (sent->sentBands & bands) == bands && sent->sentBands != 0ULL &&
        (sentFullRect || (bPdValid && bx0 >= sent->x0 && by0 >= sent->y0 && bx1 <= sent->x1 && by1 <= sent->y1))) {
        return 0;
    }
    const uint64_t mergedBands = sent->sentBands | bands;
    if (mergedBands == ~0ULL) {
        if (outSendPd) *outSendPd = 0u;
        if (outSendBands) *outSendBands = ~0ULL;
    } else {
        uint64_t mergedPd = 0u;
        if (!sentFullRect && bPdValid) {
            const uint32_t ux0 = sent->x0 < bx0 ? sent->x0 : bx0;
            const uint32_t uy0 = sent->y0 < by0 ? sent->y0 : by0;
            const uint32_t ux1 = sent->x1 > bx1 ? sent->x1 : bx1;
            const uint32_t uy1 = sent->y1 > by1 ? sent->y1 : by1;
            if (!surfW || !surfH || !(ux0 == 0u && uy0 == 0u && ux1 >= surfW && uy1 >= surfH))
                mergedPd = nvmtl_pack_dirty_rect(ux0, uy0, ux1, uy1);
        } else if (sent->sentBands == 0ULL && bPdValid) {
            mergedPd = pd;
        }
        if (outSendPd) *outSendPd = mergedPd;
        if (outSendBands) *outSendBands = mergedBands;
    }
    return 1;
}

static inline void nvmtl_ws_pending_confirm_bands(
    nvmtl_ws_sent_dirty *sent, uint32_t expectedGen,
    uint64_t sentPd, uint64_t sentBands, uint32_t surfW, uint32_t surfH)
{
    if (!sent || sent->gen != expectedGen) return;
    if (sentBands == ~0ULL) {
        sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
        sent->sentBands = ~0ULL;
        sent->isFull = 1u;
        sent->valid = 1u;
        return;
    }
    const int haveBands = (sentBands != 0ULL);
    uint32_t x0 = 0u, y0 = 0u, x1 = 0u, y1 = 0u;
    const int pdValid = nvmtl_unpack_dirty_rect(sentPd, &x0, &y0, &x1, &y1);
    if (!sent->valid) {
        if (pdValid) {
            sent->x0 = x0; sent->y0 = y0; sent->x1 = x1; sent->y1 = y1;
            sent->isFull = 0u;
        } else if (!haveBands) {
            sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
            sent->isFull = 1u;
            sent->sentBands = ~0ULL;
            sent->valid = 1u;
            return;
        } else {
            sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
            sent->isFull = 0u;
        }
        sent->sentBands = haveBands ? sentBands : 0ULL;
        sent->valid = 1u;
        return;
    }
    if (sent->isFull) return;
    if (haveBands) {
        if (!pdValid || (sent->sentBands != 0ULL && sent->x0 == 0u && sent->x1 == 0u)) {
            sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
        } else if (sent->x1 > sent->x0) {
            if (x0 < sent->x0) sent->x0 = x0;
            if (y0 < sent->y0) sent->y0 = y0;
            if (x1 > sent->x1) sent->x1 = x1;
            if (y1 > sent->y1) sent->y1 = y1;
        } else {
            sent->x0 = x0; sent->y0 = y0; sent->x1 = x1; sent->y1 = y1;
        }
        sent->sentBands |= sentBands;
        if (sent->sentBands == ~0ULL) {
            sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
            sent->isFull = 1u;
        }
        return;
    }
    if (!pdValid) {
        sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
        sent->sentBands = ~0ULL;
        sent->isFull = 1u;
        return;
    }
    uint32_t ux0 = sent->x0 < x0 ? sent->x0 : x0;
    uint32_t uy0 = sent->y0 < y0 ? sent->y0 : y0;
    uint32_t ux1 = sent->x1 > x1 ? sent->x1 : x1;
    uint32_t uy1 = sent->y1 > y1 ? sent->y1 : y1;
    if (surfW > 0u && surfH > 0u) {
        uint32_t ax0 = 0u, ay0 = 0u, ax1 = 0u, ay1 = 0u;
        if (!nvmtl_align_partial_rect((int32_t)ux0, (int32_t)uy0, (int32_t)ux1, (int32_t)uy1,
                                      surfW, surfH, &ax0, &ay0, &ax1, &ay1)) {
            sent->x0 = sent->y0 = sent->x1 = sent->y1 = 0u;
            sent->sentBands = ~0ULL;
            sent->isFull = 1u;
            return;
        }
        ux0 = ax0; uy0 = ay0; ux1 = ax1; uy1 = ay1;
    }
    sent->x0 = ux0; sent->y0 = uy0; sent->x1 = ux1; sent->y1 = uy1;
}

/* Persistent GL/OpenCL lowering cache record (NV-5a):
 * [4B magic "NGL1"][4B version=1][4B bcLen >= 4][4B retLen][bc bytes][ret bytes].
 * Stored via nvmtl_cf_write_ex (VCF1 length+FNV-1a footer) in spvcache so cold
 * OpenCL/GL processes skip dlopen(libLLVM + libGLDPlugin32023) on warm hit. */
#define NVMTL_NGL_HDR_SIZE 16u
#define NVMTL_NGL_MAX_BC   (64u << 20)
#define NVMTL_NGL_MAX_RET  (16u << 20)

static inline size_t nvmtl_ngl_pack_size(size_t bcLen, size_t retLen)
{
    if (bcLen < 4u || bcLen > NVMTL_NGL_MAX_BC || retLen > NVMTL_NGL_MAX_RET) return 0u;
    return (size_t)NVMTL_NGL_HDR_SIZE + bcLen + retLen;
}

static inline size_t nvmtl_ngl_pack(
    uint8_t *out, size_t outCap,
    const void *bc, size_t bcLen,
    const void *ret, size_t retLen)
{
    const size_t total = nvmtl_ngl_pack_size(bcLen, retLen);
    if (!total || !out || outCap < total || !bc || (retLen > 0u && !ret)) return 0u;
    out[0] = 'N'; out[1] = 'G'; out[2] = 'L'; out[3] = '1';
    const uint32_t ver = 1u;
    const uint32_t bl = (uint32_t)bcLen;
    const uint32_t rl = (uint32_t)retLen;
    memcpy(out + 4u, &ver, 4u);
    memcpy(out + 8u, &bl, 4u);
    memcpy(out + 12u, &rl, 4u);
    memcpy(out + NVMTL_NGL_HDR_SIZE, bc, bcLen);
    if (retLen > 0u) memcpy(out + NVMTL_NGL_HDR_SIZE + bcLen, ret, retLen);
    return total;
}

static inline int nvmtl_ngl_unpack(
    const void *buf, size_t len,
    const uint8_t **outBc, size_t *outBcLen,
    const uint8_t **outRet, size_t *outRetLen)
{
    if (!buf || len < NVMTL_NGL_HDR_SIZE || !outBc || !outBcLen || !outRet || !outRetLen) return 0;
    const uint8_t *p = (const uint8_t *)buf;
    if (p[0] != 'N' || p[1] != 'G' || p[2] != 'L' || p[3] != '1') return 0;
    uint32_t ver = 0u, bl = 0u, rl = 0u;
    memcpy(&ver, p + 4u, 4u);
    memcpy(&bl, p + 8u, 4u);
    memcpy(&rl, p + 12u, 4u);
    if (ver != 1u || bl < 4u || bl > NVMTL_NGL_MAX_BC || rl > NVMTL_NGL_MAX_RET) return 0;
    if ((uint64_t)NVMTL_NGL_HDR_SIZE + (uint64_t)bl + (uint64_t)rl != (uint64_t)len) return 0;
    *outBc = p + NVMTL_NGL_HDR_SIZE;
    *outBcLen = (size_t)bl;
    *outRet = rl ? (p + NVMTL_NGL_HDR_SIZE + (size_t)bl) : NULL;
    *outRetLen = (size_t)rl;
    return 1;
}

/* Dekker-ordered condvar waiter for _resRefs == 0 (NV-7):
 * Zero mutex traffic when waiters == 0; instant broadcast wakeup instead of usleep(50). */
typedef struct {
    pthread_mutex_t mtx;
    pthread_cond_t  cnd;
    int             waiters;
} nvmtl_resref_waiter;

#define NVMTL_RESREF_WAITER_INIT { PTHREAD_MUTEX_INITIALIZER, PTHREAD_COND_INITIALIZER, 0 }

static inline int nvmtl_resref_adjust_and_wake(nvmtl_resref_waiter *w, int *refs, int d)
{
    const int v = __atomic_add_fetch(refs, d, d < 0 ? __ATOMIC_SEQ_CST : __ATOMIC_ACQ_REL);
    if (d < 0 && v <= 0 && w && __atomic_load_n(&w->waiters, __ATOMIC_SEQ_CST) > 0) {
        pthread_mutex_lock(&w->mtx);
        pthread_cond_broadcast(&w->cnd);
        pthread_mutex_unlock(&w->mtx);
    }
    return v;
}

/* Returns 0 when *refs <= 0, -1 on timeout. */
static inline int nvmtl_resref_wait_zero_ns(nvmtl_resref_waiter *w, int *refs, uint64_t timeout_ns)
{
    if (!refs || __atomic_load_n(refs, __ATOMIC_ACQUIRE) <= 0) return 0;
    if (!w || timeout_ns == 0u) return -1;
    const uint64_t t0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    __atomic_fetch_add(&w->waiters, 1, __ATOMIC_SEQ_CST);
    pthread_mutex_lock(&w->mtx);
    int rc = 0;
    while (__atomic_load_n(refs, __ATOMIC_SEQ_CST) > 0) {
        const uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        const uint64_t elapsed = now >= t0 ? (now - t0) : 0u;
        if (elapsed >= timeout_ns) {
            rc = -1;
            break;
        }
        const uint64_t rem = timeout_ns - elapsed;
        struct timespec ts;
        ts.tv_sec = (time_t)(rem / 1000000000ull);
        ts.tv_nsec = (long)(rem % 1000000000ull);
        (void)pthread_cond_timedwait_relative_np(&w->cnd, &w->mtx, &ts);
    }
    pthread_mutex_unlock(&w->mtx);
    __atomic_fetch_sub(&w->waiters, 1, __ATOMIC_SEQ_CST);
    return rc;
}

/* Sub-allocator slab free-range coalescing (NV-4):
 * Resets empty slabs immediately (before any merge early-return), coalesces
 * across both left and right neighbors, and retracts *ioUsed when a coalesced
 * range reaches the high-water mark. */
typedef struct { size_t off, len; } nvmtl_pool_range;

static inline void nvmtl_pool_range_give(
    nvmtl_pool_range **ioFr, uint32_t *ioNfr, uint32_t *ioCfr,
    size_t *ioUsed, uint32_t nlive, size_t off, size_t len)
{
    if (!ioFr || !ioNfr || !ioCfr || !ioUsed) return;
    if (nlive == 0u) {
        *ioUsed = 0u;
        *ioNfr = 0u;
        return;
    }
    if (len == 0u) return;
    nvmtl_pool_range *fr = *ioFr;
    uint32_t nfr = *ioNfr;
    for (;;) {
        int merged = 0;
        for (uint32_t i = 0u; i < nfr; i++) {
            if (fr[i].off + fr[i].len == off) {
                off = fr[i].off;
                len += fr[i].len;
                fr[i] = fr[--nfr];
                merged = 1;
                break;
            }
            if (off + len == fr[i].off) {
                len += fr[i].len;
                fr[i] = fr[--nfr];
                merged = 1;
                break;
            }
        }
        if (!merged) break;
    }
    if (off + len == *ioUsed) {
        *ioUsed = off;
        *ioNfr = nfr;
        return;
    }
    if (nfr == *ioCfr) {
        uint32_t nextC = *ioCfr ? (*ioCfr <= UINT32_MAX / 2u ? *ioCfr * 2u : 0u) : 64u;
        if (!nextC) { *ioNfr = nfr; return; }
        nvmtl_pool_range *grown = (nvmtl_pool_range *)realloc(fr, (size_t)nextC * sizeof(*grown));
        if (!grown) { *ioNfr = nfr; return; }
        *ioFr = fr = grown;
        *ioCfr = nextC;
    }
    fr[nfr].off = off;
    fr[nfr].len = len;
    *ioNfr = nfr + 1u;
}

/* Cached translator SHA-256 identity record stored in <spvcache>/.xlate-tag (NV-5b). */
typedef struct {
    uint8_t  magic[4];   /* 'X','L','T','1' */
    uint32_t version;    /* 1 */
    uint64_t dev;
    uint64_t ino;
    uint64_t size;
    int64_t  mtime_sec;
    int64_t  mtime_nsec;
    char     tag[72];    /* NUL-terminated "sha256-<64 lowercase hex>" */
} nvmtl_xlate_tag_rec;

static inline int nvmtl_xlate_tag_str_valid(const char *tag, size_t maxLen)
{
    if (!tag || maxLen < 72u || tag[71] != '\0') return 0;
    if (strncmp(tag, "sha256-", 7) != 0) return 0;
    for (size_t i = 7u; i < 71u; i++) {
        const char c = tag[i];
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return 0;
    }
    return 1;
}

static inline int nvmtl_xlate_tag_rec_match(
    const void *buf, size_t len,
    uint64_t dev, uint64_t ino, uint64_t size,
    int64_t mtime_sec, int64_t mtime_nsec,
    char *outTag, size_t outCap)
{
    if (!buf || len != sizeof(nvmtl_xlate_tag_rec) || !outTag || outCap < 72u) return 0;
    nvmtl_xlate_tag_rec rec;
    memcpy(&rec, buf, sizeof(rec));
    if (rec.magic[0] != 'X' || rec.magic[1] != 'L' || rec.magic[2] != 'T' || rec.magic[3] != '1') return 0;
    if (rec.version != 1u) return 0;
    if (rec.dev != dev || rec.ino != ino || rec.size != size ||
        rec.mtime_sec != mtime_sec || rec.mtime_nsec != mtime_nsec) return 0;
    if (!nvmtl_xlate_tag_str_valid(rec.tag, sizeof(rec.tag))) return 0;
    memcpy(outTag, rec.tag, 72u);
    return 1;
}

/* Return 1 iff `dir` is a user-writable aircache directory eligible for LRU trim (NV-10).
 * Hard-refuses NULL, empty, relative paths, and any system /Library or /System prefix. */
static inline int nvmtl_aircache_dir_allowed_for_trim(const char *dir)
{
    if (!dir || dir[0] != '/') return 0;
    if (strncmp(dir, "/Library", 8) == 0 && (dir[8] == '/' || dir[8] == '\0')) return 0;
    if (strncmp(dir, "/System", 7) == 0 && (dir[7] == '/' || dir[7] == '\0')) return 0;
    return 1;
}

typedef struct {
    uint32_t sid;
    uint32_t pixfmt;
    uint32_t plane_count;
    size_t alloc_size;
    size_t width;
    size_t height;
    size_t bytes_per_row;
    uintptr_t base_addr;
} nvmtl_iosurf_sig;

static inline int nvmtl_iosurf_sig_equal(const nvmtl_iosurf_sig *a, const nvmtl_iosurf_sig *b)
{
    if (!a || !b || a->sid == 0u || a->sid != b->sid) return 0;
    return a->pixfmt == b->pixfmt &&
           a->plane_count == b->plane_count &&
           a->alloc_size == b->alloc_size &&
           a->width == b->width &&
           a->height == b->height &&
           a->bytes_per_row == b->bytes_per_row &&
           a->base_addr == b->base_addr;
}

static inline int nvmtl_stat_allows_uid_gid_write(
    mode_t mode, uid_t fuid, gid_t fgid,
    uid_t euid, gid_t egid, const gid_t *groups, int ngroups)
{
    if (!S_ISDIR(mode)) return 0;
    if (euid == 0) return 1;
    if (euid == fuid) return (mode & S_IWUSR) != 0;
    if (egid == fgid) return (mode & S_IWGRP) != 0;
    if (groups && ngroups > 0) {
        for (int i = 0; i < ngroups; i++) {
            if (groups[i] == fgid) return (mode & S_IWGRP) != 0;
        }
    }
    return (mode & S_IWOTH) != 0;
}

#ifdef __APPLE__
extern int sandbox_check(pid_t pid, const char *operation, int type, ...);
#endif

/* Pre-check directory writability before mkdir/open(O_CREAT):
 * 1. Always enforce UNIX DAC on dirc or its nearest existing ancestor (blocks
 *    0755 root:wheel /Library/GPUBundles/nvmtl/{aircache,spvcache} for non-root).
 * 2. Run silent Seatbelt check (SANDBOX_FILTER_PATH | SANDBOX_CHECK_NO_REPORT)
 *    only when dirc itself already exists, avoiding false rejects on missing
 *    Seatbelt-allowed children under denied parents (e.g. .../C/WindowServer,
 *    .../T/TemporaryItems), and retrying with a trailing '/' for slash-regex rules. */
static inline int nvmtl_dir_precheck_writable(const char *dirc)
{
    if (!dirc || !dirc[0]) return 0;
    char probePath[PATH_MAX];
    size_t len = strlen(dirc);
    if (len == 0u || len >= sizeof probePath) return 0;
    memcpy(probePath, dirc, len + 1u);
    while (len > 1u && probePath[len - 1u] == '/') probePath[--len] = '\0';

    struct stat st;
    int dirExists = 0;
    if (stat(probePath, &st) == 0) {
        dirExists = 1;
    } else {
        for (;;) {
            if (probePath[0] == '/' && probePath[1] == '\0') return 0;
            char *slash = strrchr(probePath, '/');
            if (!slash) return 0;
            if (slash == probePath) probePath[1] = '\0';
            else *slash = '\0';
            if (stat(probePath, &st) == 0) break;
        }
    }
    if (!S_ISDIR(st.st_mode)) return 0;

    const uid_t euid = geteuid();
    int dac_ok = 0;
    if (euid == 0u) {
        dac_ok = 1;
    } else if (st.st_uid == euid) {
        dac_ok = ((st.st_mode & S_IWUSR) != 0u && (st.st_mode & S_IXUSR) != 0u) ? 1 : 0;
    } else if ((st.st_mode & (S_IWOTH | S_IXOTH)) == (S_IWOTH | S_IXOTH)) {
        dac_ok = 1;
    } else {
        gid_t grps[64];
        const int ng = getgroups(64, grps);
        dac_ok = nvmtl_stat_allows_uid_gid_write(st.st_mode, st.st_uid, st.st_gid,
                                                 euid, getegid(), grps, ng);
    }
    if (!dac_ok) {
        return 0;
    }

#ifdef __APPLE__
    if (dirExists) {
        const pid_t pid = getpid();
        if (sandbox_check(pid, "file-write-create", 1 | 0x40000000, dirc) != 0) {
            const size_t dlen = strlen(dirc);
            if (dlen > 0u && dirc[dlen - 1u] != '/' && dlen + 2u <= sizeof probePath) {
                char dircSlash[PATH_MAX];
                memcpy(dircSlash, dirc, dlen);
                dircSlash[dlen] = '/';
                dircSlash[dlen + 1u] = '\0';
                if (sandbox_check(pid, "file-write-create", 1 | 0x40000000, dircSlash) != 0)
                    return 0;
            } else {
                return 0;
            }
        }
    }
#else
    (void)dirExists;
#endif
    return 1;
}

/* Select Vulkan queue global priority tier (NV-R37-1):
 *   0 -> disabled (omit qgp)
 *   1 -> LOW (general Metal apps)
 *   2 -> MEDIUM (Intel escape hatch when NVMTL_WS_HIGH_PRIO=0)
 *   3 -> HIGH (WindowServer; libxevdec defaults to MEDIUM in the middle) */
static inline int nvmtl_select_queue_global_priority(
    uint32_t vendor_id, int is_ws, const char *no_prio_env, const char *ws_high_prio_env)
{
    if (no_prio_env && no_prio_env[0] && no_prio_env[0] != '0') return 0;
    if (vendor_id == 0x8086u && ws_high_prio_env && ws_high_prio_env[0] == '0') return 2;
    return is_ws ? 3 : 1;
}

/* Skip unused Metal/ANV device creation in Apple video decode XPC services (NV-R37-2);
 * libxevdec.dylib uses Vulkan Video directly via the constructor. */
static inline int nvmtl_should_deny_decode_service_mtl(
    const char *prog_name, const char *enable_env, const char *allow_decode_mtl_env)
{
    if (!prog_name || !prog_name[0]) return 0;
    if (strcmp(prog_name, "VTDecoderXPCService") != 0 &&
        strcmp(prog_name, "com.apple.coremedia.videodecoder") != 0)
        return 0;
    if (enable_env && enable_env[0]) return 0;
    if (allow_decode_mtl_env && allow_decode_mtl_env[0] && allow_decode_mtl_env[0] != '0') return 0;
    return 1;
}

/* Per-process IOSurface pin cache limits (NV-R37-4) keeping i915 execbuf2 BO lists
 * lean while capping per-process UMA footprint. */
static inline void nvmtl_calc_surf_pin_limits(
    const char *prog_name, size_t *out_count, size_t *out_bytes)
{
    size_t count = 48u;
    size_t bytes = (size_t)(128u << 20);
    if (prog_name && prog_name[0]) {
        if (strcmp(prog_name, "WindowServer") == 0) {
            /* Safari's CAImageQueue holds 32-40 multi-plane 420v surfaces (72-80 pin slots, 112 MiB
             * at 1080p or 448 MiB at 4K) on top of 2560x1600 Retina desktop + swapchain layers
             * (~250-300 MiB). 256 slots / 640 MiB prevents per-frame userptr eviction thrashing
             * that dropped WindowServer from 90 Hz to 44-48 fps in r50. */
            count = 256u;
            bytes = (size_t)(640u << 20);
        } else if (strcmp(prog_name, "com.apple.WebKit.GPU") == 0 ||
                   strstr(prog_name, "Helper") != NULL ||
                   strstr(prog_name, "Electron") != NULL ||
                   strstr(prog_name, "Antigravity") != NULL ||
                   strcmp(prog_name, "firefox") == 0 ||
                   strncmp(prog_name, "Nightly", 7) == 0 ||
                   strcmp(prog_name, "Telegram") == 0 ||
                   strcmp(prog_name, "VLC") == 0 ||
                   strcmp(prog_name, "IINA") == 0 ||
                   strcmp(prog_name, "mpv") == 0) {
            count = 128u;
            bytes = (size_t)(256u << 20);
        }
    }
    if (out_count) *out_count = count;
    if (out_bytes) *out_bytes = bytes;
}

/* Per-process IOSurface pin cache limits (r53 v2):
 * Sized for 4K60 SDR (420v: 12.5 MiB/f x 40f = 500 MiB) and 4K60 10-bit HDR
 * (x420/P010: 25 MiB/f x 36f = 900 MiB) CAImageQueue rings on top of 2560x1600
 * Retina desktop layers without per-frame i915 userptr eviction thrashing.
 * Stale (>10s idle) video rings are still reaped above 256 MiB after playback stops. */
static inline void nvmtl_calc_surf_pin_limits_v2(
    const char *prog_name, size_t *out_count, size_t *out_bytes)
{
    size_t count = 48u;
    size_t bytes = (size_t)(128u << 20);
    if (prog_name && prog_name[0]) {
        if (strcmp(prog_name, "WindowServer") == 0) {
            count = 320u;
            bytes = (size_t)(1024u << 20);
        } else if (strcmp(prog_name, "com.apple.WebKit.GPU") == 0 ||
                   strstr(prog_name, "Helper") != NULL ||
                   strstr(prog_name, "Electron") != NULL ||
                   strstr(prog_name, "Antigravity") != NULL ||
                   strcmp(prog_name, "firefox") == 0 ||
                   strncmp(prog_name, "Nightly", 7) == 0 ||
                   strcmp(prog_name, "Telegram") == 0 ||
                   strcmp(prog_name, "VLC") == 0 ||
                   strcmp(prog_name, "IINA") == 0 ||
                   strcmp(prog_name, "mpv") == 0) {
            count = 192u;
            bytes = (size_t)(512u << 20);
        }
    }
    if (out_count) *out_count = count;
    if (out_bytes) *out_bytes = bytes;
}

/* Whether an Intel process sampling an IOSurface must record it in _sampledForeign
 * and synchronize via XGDR Selector 4 before GPU submission (r53):
 * MUST be enabled for ALL Intel processes (WindowServer, Chrome, Safari WebKit.GPU,
 * CoreImage, etc.) — limiting to WindowServer alone caused cross-process IOSurface
 * read races / visual corruption when _scheduleAfterPublish=NO. */
static inline int nvmtl_should_track_foreign_sample(uint32_t vendor_id, int is_xescale_tiled)
{
    return (vendor_id == 0x8086u && !is_xescale_tiled) ? 1 : 0;
}

/* Decide whether non-CAMetalLayer IOSurface writes must delay MTLCommandBuffer
 * Scheduled/waitUntilScheduled until GPU completion (r52):
 *   - WindowServer always returns 0 (its display swap waits in kernel/GPU FIFO).
 *   - Explicit NVMTL_SCHEDULE_AFTER_SURFACE_WRITES env overrides default ('0' -> 0, else 1).
 *   - On Intel (0x8086), when XeGfxAccel XGDR selector 4 foreign_surf sync is active
 *     (foreign_surf_ready != 0), kernel WAIT_READY already orders cross-process readers
 *     without stalling CGMetal/Safari multi-tile waitUntilScheduled -> return 0.
 *   - Falls back safely to 1 on Intel only when foreign_surf sync is unavailable/disabled. */
static inline int nvmtl_should_schedule_after_surface_writes(
    uint32_t vendor_id, int is_ws, int foreign_surf_ready, const char *env_override)
{
    if (is_ws) return 0;
    if (env_override && env_override[0]) return (env_override[0] != '0') ? 1 : 0;
    if (vendor_id == 0x8086u) return foreign_surf_ready ? 0 : 1;
    return 0;
}

/* Per-part refinement (r53): even when process-level `after == 0`, a non-CAMetalLayer
 * Intel command buffer that writes ANY non-hostImg (private readback) IOSurface MUST
 * still wait for nvmtlSurfaceOut before marking Scheduled, because its IOSurface RAM
 * pages are not populated until GPU completion + CPU/GPU copy-out runs. */
static inline int nvmtl_part_needs_schedule_after_publish(
    uint32_t vendor_id, int is_ws, int process_after, int has_presentations,
    int has_dirty_surfaces, int has_non_host_dirty_surface)
{
    if (is_ws || has_presentations || !has_dirty_surfaces) return 0;
    if (process_after) return 1;
    if (vendor_id == 0x8086u && has_non_host_dirty_surface) return 1;
    return 0;
}

/* Split a buffer-alias bind byte offset (moff + offset) into an alignment-compliant
 * vkBindImageMemory offset (*out_bind_at) and an explicit VkSubresourceLayout.offset
 * (*out_sub_off) for VK_EXT_image_drm_format_modifier linear multi-plane YUV images (r55).
 * Returns 0 if already aligned (*out_sub_off == 0), 1 if split, -1 on invalid align/overflow. */
static inline int nvmtl_buffer_alias_split_offset(
    size_t moff, size_t offset, uint64_t align,
    size_t *out_bind_at, size_t *out_sub_off)
{
    if (moff > SIZE_MAX - offset) return -1;
    const size_t at = moff + offset;
    if (align <= 1u) {
        if (out_bind_at) *out_bind_at = at;
        if (out_sub_off) *out_sub_off = 0u;
        return 0;
    }
    if ((align & (align - 1u)) != 0u || align > (uint64_t)SIZE_MAX) return -1;
    const size_t mask = (size_t)(align - 1u);
    const size_t sub = at & mask;
    if (out_bind_at) *out_bind_at = at - sub;
    if (out_sub_off) *out_sub_off = sub;
    return sub != 0u ? 1 : 0;
}

/* 512-slot open-addressed hash table with Knuth Algorithm R backward-shift deletion
 * for persistent VkFramebuffer caching (r55): O(1) lookup, zero tombstones. */
#define NVMTL_FB_CACHE_SLOTS 512u
#define NVMTL_FB_CACHE_MAX   384u

typedef struct {
    uint64_t hash;
    void    *node;
} nvmtl_fb_ht_slot;

typedef struct {
    nvmtl_fb_ht_slot slots[NVMTL_FB_CACHE_SLOTS];
    uint32_t         count;
} nvmtl_fb_ht;

typedef int (*nvmtl_fb_ht_match_fn)(const void *node, const void *ctx);
typedef uint64_t (*nvmtl_fb_ht_lru_fn)(const void *node);

static inline void *nvmtl_fb_ht_find(
    const nvmtl_fb_ht *ht, uint64_t hash,
    nvmtl_fb_ht_match_fn match_fn, const void *ctx, uint32_t *out_pos)
{
    if (!ht || !match_fn || ht->count == 0u) return NULL;
    const uint32_t mask = NVMTL_FB_CACHE_SLOTS - 1u;
    uint32_t idx = (uint32_t)(hash & mask);
    for (uint32_t step = 0u; step < NVMTL_FB_CACHE_SLOTS; step++) {
        void *n = ht->slots[idx].node;
        if (!n) return NULL;
        if (ht->slots[idx].hash == hash && match_fn(n, ctx)) {
            if (out_pos) *out_pos = idx;
            return n;
        }
        idx = (idx + 1u) & mask;
    }
    return NULL;
}

static inline void nvmtl_fb_ht_delete_at(nvmtl_fb_ht *ht, uint32_t pos)
{
    const uint32_t mask = NVMTL_FB_CACHE_SLOTS - 1u;
    if (!ht || pos >= NVMTL_FB_CACHE_SLOTS || !ht->slots[pos].node) return;
    uint32_t hole = pos;
    uint32_t cur = (hole + 1u) & mask;
    for (uint32_t step = 0u; step < NVMTL_FB_CACHE_SLOTS; step++) {
        if (!ht->slots[cur].node) break;
        const uint32_t home = (uint32_t)(ht->slots[cur].hash & mask);
        const uint32_t dist_hole = (hole - home) & mask;
        const uint32_t dist_cur  = (cur  - home) & mask;
        if (dist_hole < dist_cur) {
            ht->slots[hole] = ht->slots[cur];
            hole = cur;
        }
        cur = (cur + 1u) & mask;
    }
    ht->slots[hole].node = NULL;
    ht->slots[hole].hash = 0u;
    if (ht->count > 0u) ht->count--;
}

static inline int nvmtl_fb_ht_insert(nvmtl_fb_ht *ht, uint64_t hash, void *node)
{
    if (!ht || !node || ht->count >= NVMTL_FB_CACHE_MAX) return -1;
    const uint32_t mask = NVMTL_FB_CACHE_SLOTS - 1u;
    uint32_t idx = (uint32_t)(hash & mask);
    for (uint32_t step = 0u; step < NVMTL_FB_CACHE_SLOTS; step++) {
        if (!ht->slots[idx].node) {
            ht->slots[idx].hash = hash;
            ht->slots[idx].node = node;
            ht->count++;
            return 0;
        }
        idx = (idx + 1u) & mask;
    }
    return -1;
}

static inline void *nvmtl_fb_ht_evict_lru(nvmtl_fb_ht *ht, nvmtl_fb_ht_lru_fn lru_fn)
{
    if (!ht || !lru_fn || ht->count == 0u) return NULL;
    uint32_t vic = NVMTL_FB_CACHE_SLOTS;
    uint64_t best_lru = UINT64_MAX;
    for (uint32_t i = 0u; i < NVMTL_FB_CACHE_SLOTS; i++) {
        void *n = ht->slots[i].node;
        if (!n) continue;
        const uint64_t l = lru_fn(n);
        if (vic == NVMTL_FB_CACHE_SLOTS || l < best_lru) {
            best_lru = l;
            vic = i;
        }
    }
    if (vic >= NVMTL_FB_CACHE_SLOTS) return NULL;
    void *evicted = ht->slots[vic].node;
    nvmtl_fb_ht_delete_at(ht, vic);
    return evicted;
}

/* Distinguish WindowServer CoreDisplay scanout swapchain surfaces from ScreenCaptureKit /
 * replayd capture surfaces (r55): CoreDisplay::DisplayPipe::Commit calls IOSurfaceIncrementUseCount,
 * so IOSurfaceIsInUse() is ALWAYS true on scanout swapchain surfaces (useCount 1..2).
 * Screenshots (<4 frames -> !is_scanout) and external multi-consumer capture rings (!is_fbo &&
 * !is_drawable && use_count > 2) stay classified as capture surfaces for full detiled readback. */
static inline int nvmtl_ws_is_capture_surface(
    int is_scanout, int has_host_access, int is_fbo, int is_drawable, int32_t use_count)
{
    if (!has_host_access) return 0;
    if (!is_scanout) return 1;
    if (is_fbo || is_drawable) return 0;
    return (use_count > 2) ? 1 : 0;
}

/* Bounding-box union of multi-scissor rects for dirty-rect tracking (r55):
 * avoids falling back to dr_state=2 (full screen CLWB) when SkyLight sets n>1 scissors.
 * Returns 1 if a valid non-empty union rect was computed, 0 if empty/overflow (caller treats unknown). */
static inline int nvmtl_union_scissor_rects(
    const uint32_t *xs, const uint32_t *ys, const uint32_t *ws, const uint32_t *hs,
    uint32_t count, int32_t *outX, int32_t *outY, uint32_t *outW, uint32_t *outH)
{
    if (!xs || !ys || !ws || !hs || count == 0u) return 0;
    int valid = 0;
    uint64_t ux0 = UINT64_MAX, uy0 = UINT64_MAX, ux1 = 0u, uy1 = 0u;
    for (uint32_t i = 0u; i < count; i++) {
        if (ws[i] == 0u || hs[i] == 0u) continue;
        const uint64_t rx0 = xs[i];
        const uint64_t ry0 = ys[i];
        const uint64_t rx1 = rx0 + (uint64_t)ws[i];
        const uint64_t ry1 = ry0 + (uint64_t)hs[i];
        if (!valid) {
            ux0 = rx0; uy0 = ry0; ux1 = rx1; uy1 = ry1;
            valid = 1;
        } else {
            if (rx0 < ux0) ux0 = rx0;
            if (ry0 < uy0) uy0 = ry0;
            if (rx1 > ux1) ux1 = rx1;
            if (ry1 > uy1) uy1 = ry1;
        }
    }
    if (!valid || ux1 <= ux0 || uy1 <= uy0) return 0;
    if (ux0 > (uint64_t)INT32_MAX || uy0 > (uint64_t)INT32_MAX) return 0;
    if ((ux1 - ux0) > (uint64_t)UINT32_MAX || (uy1 - uy0) > (uint64_t)UINT32_MAX) return 0;
    if (outX) *outX = (int32_t)ux0;
    if (outY) *outY = (int32_t)uy0;
    if (outW) *outW = (uint32_t)(ux1 - ux0);
    if (outH) *outH = (uint32_t)(uy1 - uy0);
    return 1;
}

/* Bounding-box union of multi-viewports for dirty-rect tracking (r55).
 * Returns 1 if all viewports are finite and non-empty union exists, 0 otherwise. */
static inline int nvmtl_union_viewports(
    const float *xs, const float *ys, const float *ws, const float *hs,
    uint32_t count, float *outX, float *outY, float *outW, float *outH)
{
    if (!xs || !ys || !ws || !hs || count == 0u) return 0;
    int valid = 0;
    double ux0 = 0.0, uy0 = 0.0, ux1 = 0.0, uy1 = 0.0;
    for (uint32_t i = 0u; i < count; i++) {
        const double x = (double)xs[i], y = (double)ys[i];
        const double w = (double)ws[i], h = (double)hs[i];
        /* Reject NaN/Inf via self-comparison + finite range check without pulling math.h */
        if (!(x == x && y == y && w == w && h == h)) return 0;
        if (x < -1e9 || x > 1e9 || y < -1e9 || y > 1e9 || w < -1e9 || w > 1e9 || h < -1e9 || h > 1e9) return 0;
        const double rx0 = w >= 0.0 ? x : (x + w);
        const double rx1 = w >= 0.0 ? (x + w) : x;
        const double ry0 = h >= 0.0 ? y : (y + h);
        const double ry1 = h >= 0.0 ? (y + h) : y;
        if (rx1 <= rx0 || ry1 <= ry0) continue;
        if (!valid) {
            ux0 = rx0; uy0 = ry0; ux1 = rx1; uy1 = ry1;
            valid = 1;
        } else {
            if (rx0 < ux0) ux0 = rx0;
            if (ry0 < uy0) uy0 = ry0;
            if (rx1 > ux1) ux1 = rx1;
            if (ry1 > uy1) uy1 = ry1;
        }
    }
    if (!valid || ux1 <= ux0 || uy1 <= uy0) return 0;
    if (outX) *outX = (float)ux0;
    if (outY) *outY = (float)uy0;
    if (outW) *outW = (float)(ux1 - ux0);
    if (outH) *outH = (float)(uy1 - uy0);
    return 1;
}

/* Exact Vulkan loadOp invariant for render-pass color attachment full-dirty marking (r55):
 * Only mark dirty_full when Vulkan actually executes LOAD_OP_CLEAR (bit clear in loadMask)
 * or when rendering into non-zero mip/layer. Preserves NVMTL_DONTCARE_CLEARS=0 partial tracking. */
static inline int nvmtl_pass_color_dirty_full(
    uint32_t load_mask, uint32_t att_idx, uint32_t col_level, uint32_t col_layer)
{
    const uint32_t bit = att_idx ? (1u << (att_idx + 2u)) : 1u;
    if ((load_mask & bit) == 0u) return 1;
    if (col_level != 0u || col_layer != 0u) return 1;
    return 0;
}

/* Aligned linear texture bytesPerRow for MTLDeviceSPI requiredLinearTextureBytesPerRowForDescriptor: (r55).
 * Returning 0 triggered QuartzCore MetalLimits bit 15 chroma clamp; 64B matches Intel ANV linear stride. */
static inline size_t nvmtl_required_linear_bpr(size_t width, uint32_t bpp)
{
    if (!width || !bpp) return 0u;
    if (width > (SIZE_MAX - 63u) / (size_t)bpp) return 0u;
    return (width * (size_t)bpp + 63u) & ~(size_t)63u;
}

/* Unambiguous bytesPerRow selection for newTextureWithBytesNoCopy:length:descriptor:deallocator: (r55):
 * Never divides page-rounded length by height (which corrupted 16x16 BGRA8 in 4096B as bpr=256).
 * Returns 0 when ambiguous or out-of-range so caller refuses cleanly without invoking deallocator. */
static inline size_t nvmtl_nocopy_texture_bpr(size_t width, size_t height, uint32_t bpp, size_t length)
{
    if (!width || !height || !bpp || !length) return 0u;
    if (width > SIZE_MAX / (size_t)bpp) return 0u;
    const size_t minRow = width * (size_t)bpp;
    if (height > SIZE_MAX / minRow || length < minRow * height) return 0u;
    if (length == minRow * height) return minRow;
    const size_t reqBpr = nvmtl_required_linear_bpr(width, bpp);
    if (reqBpr >= minRow && height <= SIZE_MAX / reqBpr && length == reqBpr * height) return reqBpr;
    if (minRow == reqBpr && length >= minRow * height) return minRow;
    return 0u;
}

/* 3-tier GuC global priority selection (r56):
 *   0 -> disabled (omit qgp)
 *   1 -> LOW    (general Metal apps -> GuC NORMAL=3)
 *   2 -> MEDIUM (com.apple.WebKit.GPU, or Intel WS escape hatch NVMTL_WS_HIGH_PRIO=0 -> GuC KMD_NORMAL=2)
 *   3 -> HIGH   (WindowServer uid 88 -> GuC HIGH=1)
 * Pairs with libxevdec MEDIUM so WindowServer > WebKit.GPU + VTDecoderXPCService > other apps. */
static inline int nvmtl_select_queue_global_priority_v2(
    uint32_t vendor_id, const char *prog_name, int is_ws,
    const char *no_prio_env, const char *ws_high_prio_env)
{
    if (no_prio_env && no_prio_env[0] && no_prio_env[0] != '0') return 0;
    if (is_ws) {
        if (vendor_id == 0x8086u && ws_high_prio_env && ws_high_prio_env[0] == '0') return 2;
        return 3;
    }
    if (prog_name && strcmp(prog_name, "com.apple.WebKit.GPU") == 0) return 2;
    return 1;
}

/* Map MTLCommandQueueSPI GPUPriority (0=High, 1=AboveNormal/Default, 2=Normal/Bg, 3..5=Low)
 * into a 0..2 Vulkan queue tier (2=High, 1=Medium, 0=Low) and normalized rank (lower runs first). */
static inline uint32_t nvmtl_mtl_gpu_priority_rank(uint64_t mtl_priority)
{
    return (mtl_priority <= 5u) ? (uint32_t)mtl_priority : 5u;
}
static inline uint32_t nvmtl_mtl_gpu_priority_vk_tier(uint64_t mtl_priority)
{
    if (mtl_priority == 0u) return 2u; /* High */
    if (mtl_priority <= 1u) return 1u; /* Normal / AboveNormal */
    return 0u;                         /* Low / Background */
}

/* WindowServer CoreDisplay scanout vs capture classifier v2 (r56):
 * Triple-buffered CoreDisplay + SkyLight scanout surfaces registered with nvXeScaleRegister
 * legitimately hold useCount 1..4 (DisplayPipe + SkyLight + Metal + active swapchain) without
 * being external capture rings, eliminating false-positive full-screen readback & dirty_rx_full. */
static inline int nvmtl_ws_is_capture_surface_v2(
    int is_scanout, int has_host_access, int is_fbo, int is_drawable,
    int32_t use_count, int registered_companion)
{
    if (!has_host_access) return 0;
    if (!is_scanout) return 1;
    if (is_fbo || is_drawable) return 0;
    const int32_t maxScanoutUse = registered_companion ? 4 : 2;
    return (use_count > maxScanoutUse) ? 1 : 0;
}

/* Decide whether a _xescaleTiled WindowServer target must populate its linear IOSurface host
 * pages on GPU (ScreenCaptureKit/replayd capture OR active external HDMI scanout). */
static inline int nvmtl_ws_xescale_needs_host_copy(
    int is_xescale_tiled, int is_capture_surface, int hdmi_online)
{
    return (is_xescale_tiled && (is_capture_surface || hdmi_online)) ? 1 : 0;
}

/* Stack-allocated 24-byte IOSurface texture cache key (r56):
 * Replaces per-wrap heap NSData(56B) + NSMapTable in newTextureWithDescriptor:iosurface:plane:. */
typedef struct {
    uint32_t sid;
    uint32_t plane;
    uint32_t w;
    uint32_t h;
    uint32_t bpp;
    uint32_t flags; /* bit 0: a8 != 0, bit 1: wantStex != 0 */
} nvmtl_surf_cache_key;

static inline nvmtl_surf_cache_key nvmtl_surf_cache_key_make(
    uint32_t sid, uint32_t plane, uint32_t w, uint32_t h,
    uint32_t bpp, int a8, int wantStex)
{
    nvmtl_surf_cache_key k;
    k.sid   = sid;
    k.plane = plane;
    k.w     = w;
    k.h     = h;
    k.bpp   = bpp;
    k.flags = (uint32_t)((a8 != 0 ? 1u : 0u) | (wantStex != 0 ? 2u : 0u));
    return k;
}

static inline uint64_t nvmtl_splitmix64(uint64_t x)
{
    x += 0x9e3779b97f4a7c15ull;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ull;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebull;
    return x ^ (x >> 31);
}

static inline uint64_t nvmtl_surf_cache_key_hash(const nvmtl_surf_cache_key *k)
{
    const uint64_t w0 = ((uint64_t)k->sid << 32) | (uint64_t)k->plane;
    const uint64_t w1 = ((uint64_t)k->w   << 32) | (uint64_t)k->h;
    const uint64_t w2 = ((uint64_t)k->bpp << 32) | (uint64_t)k->flags;
    uint64_t h = nvmtl_splitmix64(w0);
    h ^= nvmtl_splitmix64(w1 + 0x517cc1b727220a95ull);
    h ^= nvmtl_splitmix64(w2 + 0x94d049bb133111ebull);
    return h ? h : 1ull;
}

static inline int nvmtl_surf_cache_key_eq(const nvmtl_surf_cache_key *a, const nvmtl_surf_cache_key *b)
{
    return a->sid == b->sid && a->plane == b->plane &&
           a->w == b->w && a->h == b->h &&
           a->bpp == b->bpp && a->flags == b->flags;
}

/* Per-part IOSurfaceID deduplication for IOSurfaceLock(kIOSurfaceLockAvoidSync) seed bumps (r56):
 * Multi-plane (NV12/P010 Y+UV) or multi-view textures sharing one IOSurfaceID only need 1 Lock/Unlock pair. */
static inline int nvmtl_seed_dedup_try_mark(
    uint32_t *seen_sids, uint32_t *io_count, uint32_t cap, uint32_t sid)
{
    if (!seen_sids || !io_count || sid == 0u) return 1;
    const uint32_t n = *io_count;
    for (uint32_t i = 0u; i < n; i++) {
        if (seen_sids[i] == sid) return 0;
    }
    if (n < cap) {
        seen_sids[n] = sid;
        *io_count = n + 1u;
    }
    return 1;
}

/* Decide whether a zero-copy (_hostImg / _xescaleTiled) surface requires an IOSurfaceLock/Unlock
 * Mach-trap seed bump on this submission part (r56). */
static inline int nvmtl_zero_copy_should_bump_seed(
    int noseed, int is_ws_internal_companion, int is_ws,
    int is_xescale_tiled, int xescale_needs_readback, int is_ws_scanout_pinned,
    int has_later_part_same_sid, int part_signals_event)
{
    if (noseed || is_ws_internal_companion) return 0;
    if (is_ws && is_xescale_tiled && !xescale_needs_readback && is_ws_scanout_pinned) return 0;
    if (has_later_part_same_sid && !part_signals_event) return 0;
    return 1;
}

/* Client CAMetalLayer present drawables (!is_ws && _hostImg && _isDrawable && _fbo) synchronize
 * with WindowServer via CAImageQueueInsertImage + XGDR Selector 4 foreign-surface marks, not
 * IOSurfaceGetSeed polling; skipping the per-frame IOSurfaceLock/Unlock(AvoidSync) pair saves two
 * IOKit Mach traps per presented frame (opt-out NVMTL_DRAWABLE_SEED=1, r74). */
static inline int nvmtl_client_drawable_skip_seed_bump(
    int drawable_seed_env, int is_ws, int is_host_img, int is_drawable, int is_fbo)
{
    if (drawable_seed_env || is_ws) return 0;
    return (is_host_img && is_drawable && is_fbo) ? 1 : 0;
}

/* Memory pressure & display-sleep purge policy for g_surf_pin / NVMTLHostBufCache (r57):
 * Prevents multi-process i915 userptr wired pages (1.75+ GiB on 16 GiB UMA) from starving
 * macOS VM compressor while guaranteeing active/in-flight GPU surfaces (_resRefs > 0) and
 * WindowServer scanout swapchain surfaces (_wsScanoutPinned) are NEVER evicted. */
enum {
    NVMTL_PIN_PURGE_IDLE     = 0,
    NVMTL_PIN_PURGE_WARN     = 1,
    NVMTL_PIN_PURGE_CRITICAL = 2,
    NVMTL_PIN_PURGE_SLEEP    = 3
};

static inline void nvmtl_surf_pin_purge_target_ex(
    int level, int is_ws, size_t max_count, size_t max_bytes,
    size_t *out_count, size_t *out_bytes)
{
    size_t tc = max_count;
    size_t tb = max_bytes;
    if (level == NVMTL_PIN_PURGE_CRITICAL || level == NVMTL_PIN_PURGE_SLEEP) {
        tc = 0u;
        tb = 0u;
    } else if (level == NVMTL_PIN_PURGE_WARN) {
        tc = max_count / 4u;
        if (tc < 8u && max_count >= 8u) tc = 8u;
        tb = max_bytes / 4u;
    } else {
        /* Idle reaper: trim WS above 128 MiB, non-WS client apps above 32 MiB (r75) */
        const size_t idleCap = is_ws ? (size_t)(128u << 20) : (size_t)(32u << 20);
        if (tb > idleCap) tb = idleCap;
        if (!is_ws && tc > 16u) tc = 16u;
    }
    if (out_count) *out_count = tc;
    if (out_bytes) *out_bytes = tb;
}

static inline void nvmtl_surf_pin_purge_target(
    int level, size_t max_count, size_t max_bytes,
    size_t *out_count, size_t *out_bytes)
{
    nvmtl_surf_pin_purge_target_ex(level, 1, max_count, max_bytes, out_count, out_bytes);
}

static inline int nvmtl_surf_pin_can_purge_entry_ex(
    int level, int res_refs, int ws_scanout_pinned,
    int surf_in_use, long surf_retain_count, long max_idle_retain_count,
    uint64_t age_ns, int pass)
{
    /* Hard safety invariants: NEVER release an in-flight GPU surface or active WS scanout. */
    if (res_refs > 0 || ws_scanout_pinned) return 0;
    const long rcCap = max_idle_retain_count > 1 ? max_idle_retain_count : 1;
    if (level == NVMTL_PIN_PURGE_CRITICAL) {
        return 1;
    }
    if (level == NVMTL_PIN_PURGE_SLEEP) {
        return (!surf_in_use || age_ns >= 1000000000ull) ? 1 : 0;
    }
    if (level == NVMTL_PIN_PURGE_WARN) {
        if (pass == 0) return (!surf_in_use && surf_retain_count <= rcCap) ? 1 : 0;
        return (age_ns >= 2000000000ull) ? 1 : 0;
    }
    /* NVMTL_PIN_PURGE_IDLE */
    return (!surf_in_use && surf_retain_count <= rcCap && age_ns >= 30000000000ull) ? 1 : 0;
}

static inline int nvmtl_surf_pin_can_purge_entry(
    int level, int res_refs, int ws_scanout_pinned,
    int surf_in_use, long surf_retain_count, uint64_t age_ns, int pass)
{
    return nvmtl_surf_pin_can_purge_entry_ex(
        level, res_refs, ws_scanout_pinned, surf_in_use, surf_retain_count, 1, age_ns, pass);
}

static inline uint64_t nvmtl_surf_pin_idle_next_delay_ns_ex(
    size_t rem_bytes, size_t idle_cap_bytes, size_t n_evicted, uint64_t min_remaining_ns)
{
    if (rem_bytes <= idle_cap_bytes) return 0ull;
    const uint64_t kOneSec = 1000000000ull;
    const uint64_t kThirtySec = 30000000000ull;
    if (min_remaining_ns != UINT64_MAX) {
        uint64_t delay = min_remaining_ns + kOneSec;
        if (delay < kOneSec) delay = kOneSec;
        if (delay > kThirtySec) delay = kThirtySec;
        return delay;
    }
    return n_evicted > 0u ? kThirtySec : 0ull;
}

/* Compute next idle reaper delay (ns) after an NVMTL_PIN_PURGE_IDLE pass (r61). */
static inline uint64_t nvmtl_surf_pin_idle_next_delay_ns(
    size_t rem_bytes, size_t n_evicted, uint64_t min_remaining_ns)
{
    return nvmtl_surf_pin_idle_next_delay_ns_ex(rem_bytes, (size_t)(128u << 20), n_evicted, min_remaining_ns);
}

/* WindowServer & app GPU timestamp gating (r70):
 * SkyLight (WSDisplayPresentUpdateFrameGPUInterval) and QuartzCore (CA::OGL::MetalContext
 * ExecutionInterval) consume [cb GPUStartTime] and [cb GPUEndTime] on every WindowServer
 * compositor frame. Keep calibrated Vulkan GPU timestamps enabled in Release WindowServer
 * too while preserving NVMTL_GPU_TIMING=0 as an explicit kill-switch. */
static inline int nvmtl_should_enable_gpu_timing(
    int is_release, const char *prog_name,
    const char *timing_env, const char *ws_acct_env)
{
    (void)is_release;
    (void)prog_name;
    (void)ws_acct_env;
    if (timing_env && timing_env[0]) return (timing_env[0] != '0') ? 1 : 0;
    return 1;
}

static inline int nvmtl_should_open_gpu_accounting(
    int is_release, const char *prog_name,
    const char *acct_env, const char *ws_acct_env)
{
    if (prog_name &&
        (strncmp(prog_name, "com.apple.WebKit.", 17) == 0 ||
         strcmp(prog_name, "VTDecoderXPCService") == 0 ||
         strcmp(prog_name, "VTEncoderXPCService") == 0)) {
        return 0;
    }
    const int is_ws = (prog_name && strcmp(prog_name, "WindowServer") == 0) ? 1 : 0;
    if (is_release && is_ws) {
        return (ws_acct_env && strcmp(ws_acct_env, "1") == 0) ? 1 : 0;
    }
    return (acct_env && strcmp(acct_env, "1") == 0) ? 1 : 0;
}

/* Sandboxed WebKit processes (com.apple.WebKit.GPUProcess.sb) always deny sysctl-read debug.*,
 * spamming unified logs on every process spawn. Prefer IORegistry IOGLBundleName directly. */
static inline int nvmtl_should_skip_debug_sysctl(const char *prog_name)
{
    return (prog_name && strncmp(prog_name, "com.apple.WebKit.", 17) == 0) ? 1 : 0;
}

/* Per-surface Clear-Background Invariant for WindowServer clwb_partial (r57):
 * Tracks whether every pixel outside prev_rect in companion & DRAM is guaranteed to hold `color`.
 * Allows steady MTLLoadActionClear(C) + partial draw(D_cur) frames to copy & CLWB only
 * (prev_rect U D_cur) while GPU still executes full VK_ATTACHMENT_LOAD_OP_CLEAR -> 0 stale pixels. */
typedef struct {
    uint8_t valid;
    uint8_t prev_valid;
    float color[4];
    int32_t prev_x0, prev_y0, prev_x1, prev_y1;
    uint64_t prev_bands;
} nvmtl_ws_bg_state;

static inline void nvmtl_ws_norm_clear_color(const float in[4], float out[4])
{
    for (int i = 0; i < 4; i++) {
        out[i] = (in[i] == 0.0f) ? 0.0f : in[i];
    }
}

static inline int nvmtl_ws_clear_bg_resolve(
    nvmtl_ws_bg_state *bg,
    int cb_dirty_full, int cb_clear_valid, const float cb_clear_color[4],
    int cb_dirty_valid, int32_t dx0, int32_t dy0, int32_t dx1, int32_t dy1,
    uint32_t surf_w, uint32_t surf_h,
    int32_t *out_x0, int32_t *out_y0, int32_t *out_x1, int32_t *out_y1)
{
    if (!bg || !surf_w || !surf_h) return 0;
    const int cur_nonempty = (cb_dirty_valid && dx1 > dx0 && dy1 > dy0) ? 1 : 0;
    if (cb_dirty_full) {
        bg->valid = 0u;
        bg->prev_valid = 0u;
        bg->prev_bands = 0ULL;
        return 0;
    }
    if (cb_clear_valid && cb_clear_color) {
        float norm[4];
        nvmtl_ws_norm_clear_color(cb_clear_color, norm);
        /* Reject NaN clear components conservatively */
        if (!(norm[0] == norm[0] && norm[1] == norm[1] && norm[2] == norm[2] && norm[3] == norm[3])) {
            bg->valid = 0u;
            bg->prev_valid = 0u;
            return 0;
        }
        if (bg->valid && memcmp(bg->color, norm, sizeof(norm)) == 0) {
            int32_t fx0 = 0, fy0 = 0, fx1 = 0, fy1 = 0;
            if (bg->prev_valid && cur_nonempty) {
                fx0 = bg->prev_x0 < dx0 ? bg->prev_x0 : dx0;
                fy0 = bg->prev_y0 < dy0 ? bg->prev_y0 : dy0;
                fx1 = bg->prev_x1 > dx1 ? bg->prev_x1 : dx1;
                fy1 = bg->prev_y1 > dy1 ? bg->prev_y1 : dy1;
            } else if (bg->prev_valid) {
                fx0 = bg->prev_x0; fy0 = bg->prev_y0; fx1 = bg->prev_x1; fy1 = bg->prev_y1;
            } else if (cur_nonempty) {
                fx0 = dx0; fy0 = dy0; fx1 = dx1; fy1 = dy1;
            } else {
                /* Two consecutive empty clear-only frames with identical clear color: 0 pixels changed. */
                fx0 = 0; fy0 = 0;
                fx1 = surf_w < 64u ? (int32_t)surf_w : 64;
                fy1 = surf_h < 64u ? (int32_t)surf_h : 64;
            }
            bg->prev_valid = (uint8_t)cur_nonempty;
            if (cur_nonempty) {
                bg->prev_x0 = dx0; bg->prev_y0 = dy0; bg->prev_x1 = dx1; bg->prev_y1 = dy1;
            }
            if (out_x0) *out_x0 = fx0;
            if (out_y0) *out_y0 = fy0;
            if (out_x1) *out_x1 = fx1;
            if (out_y1) *out_y1 = fy1;
            return 1;
        }
        /* First clear frame, post-wake, or clear color changed -> MUST emit FULL flush this frame,
         * and arm bg state because full copy + full CLWB guarantees all pixels outside cur are `norm`. */
        bg->valid = 1u;
        memcpy(bg->color, norm, sizeof(norm));
        bg->prev_valid = (uint8_t)cur_nonempty;
        if (cur_nonempty) {
            bg->prev_x0 = dx0; bg->prev_y0 = dy0; bg->prev_x1 = dx1; bg->prev_y1 = dy1;
        }
        return 0;
    }
    if (cur_nonempty) {
        /* Pure Load/Blit partial frame: expand prev_rect if bg invariant is armed so a later
         * Clear(bg->color) knows these pixels were modified away from bg->color. */
        if (bg->valid) {
            if (!bg->prev_valid) {
                bg->prev_x0 = dx0; bg->prev_y0 = dy0; bg->prev_x1 = dx1; bg->prev_y1 = dy1;
                bg->prev_valid = 1u;
            } else {
                if (dx0 < bg->prev_x0) bg->prev_x0 = dx0;
                if (dy0 < bg->prev_y0) bg->prev_y0 = dy0;
                if (dx1 > bg->prev_x1) bg->prev_x1 = dx1;
                if (dy1 > bg->prev_y1) bg->prev_y1 = dy1;
            }
        }
        if (out_x0) *out_x0 = dx0;
        if (out_y0) *out_y0 = dy0;
        if (out_x1) *out_x1 = dx1;
        if (out_y1) *out_y1 = dy1;
        return 1;
    }
    bg->valid = 0u;
    bg->prev_valid = 0u;
    bg->prev_bands = 0ULL;
    return 0;
}

static inline int nvmtl_ws_clear_bg_resolve_bands(
    nvmtl_ws_bg_state *bg,
    int cb_dirty_full, int cb_clear_valid, const float cb_clear_color[4],
    int cb_dirty_valid, int32_t dx0, int32_t dy0, int32_t dx1, int32_t dy1,
    uint64_t cb_band_mask, uint32_t surf_w, uint32_t surf_h,
    int32_t *out_x0, int32_t *out_y0, int32_t *out_x1, int32_t *out_y1,
    uint64_t *out_bands)
{
    if (out_bands) *out_bands = 0ULL;
    if (!bg || !surf_w || !surf_h) return 0;
    const uint64_t prevBands = bg->prev_bands;
    const uint8_t wasValid = bg->valid;
    const int cur_nonempty = (cb_dirty_valid && dx1 > dx0 && dy1 > dy0) ? 1 : 0;
    uint64_t curBands = cb_band_mask;
    if (!curBands && cur_nonempty) curBands = nvmtl_band_mask_for_rows(dy0, dy1, surf_h);
    const int ok = nvmtl_ws_clear_bg_resolve(
        bg, cb_dirty_full, cb_clear_valid, cb_clear_color,
        cb_dirty_valid, dx0, dy0, dx1, dy1, surf_w, surf_h,
        out_x0, out_y0, out_x1, out_y1);
    if (!ok) {
        bg->prev_bands = bg->valid ? curBands : 0ULL;
        if (out_bands) *out_bands = 0ULL;
        return 0;
    }
    uint64_t effBands = 0ULL;
    if (cb_clear_valid && wasValid) {
        effBands = prevBands | curBands;
        if (!effBands && out_y0 && out_y1) {
            effBands = nvmtl_band_mask_for_rows(*out_y0, *out_y1, surf_h);
        }
        bg->prev_bands = curBands;
    } else {
        effBands = curBands;
        if (bg->valid) bg->prev_bands = prevBands | curBands;
    }
    if (out_bands) *out_bands = effBands;
    return 1;
}

/* Partial dirty-band cutoff (56 / 64 = 87.5%) and scanout eligibility filter (r70):
 * Keeps localized UI animations partial for GPU detile copies and xeflip CLWB while
 * filtering small offscreen WindowServer bpp==4 layers out of the 64-slot gWsDirtyTable. */
#define NVMTL_WS_PARTIAL_BAND_MAX 56

static inline int nvmtl_ws_is_scanout_eligible_native(
    int is_internal_companion, int has_ws_comp,
    uint32_t w, uint32_t h, uint32_t nat_w, uint32_t nat_h)
{
    if (w == 0u || h == 0u || w > 0xffffu || h > 0xffffu) return 0;
    if (is_internal_companion || has_ws_comp) return 1;
    if (nat_w > 0u && nat_h > 0u && w == nat_w && h == nat_h) return 1;
    return 0;
}

/* Algebraic composition of Metal MTLTextureSwizzleChannels (r70):
 * Enum values: 0=Zero, 1=One, 2=Red, 3=Green, 4=Blue, 5=Alpha.
 * parent[4] maps root (R,G,B,A) -> parent (r,g,b,a);
 * child[4]  maps parent (r,g,b,a) -> child (r,g,b,a).
 * Aliasing-safe: out may alias parent or child. */
static inline int nvmtl_swizzle_is_identity(const uint8_t s[4])
{
    return s && s[0] == 2u && s[1] == 3u && s[2] == 4u && s[3] == 5u;
}

static inline void nvmtl_swizzle_compose(
    const uint8_t parent[4], const uint8_t child[4], uint8_t out[4])
{
    static const uint8_t kId[4] = { 2u, 3u, 4u, 5u };
    const uint8_t *p = parent ? parent : kId;
    const uint8_t *c = child ? child : kId;
    uint8_t res[4];
    for (int i = 0; i < 4; i++) {
        const uint8_t ch = c[i];
        if (ch == 0u || ch == 1u) {
            res[i] = ch;
        } else if (ch >= 2u && ch <= 5u) {
            const uint8_t pv = p[ch - 2u];
            res[i] = (pv <= 5u) ? pv : (uint8_t)(2u + (ch - 2u));
        } else {
            const uint8_t pv = p[i];
            res[i] = (pv <= 5u) ? pv : (uint8_t)(2u + i);
        }
    }
    for (int i = 0; i < 4; i++) out[i] = res[i];
}

#endif /* NVMTL_GFX_OPT_H */

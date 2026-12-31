#define NVMTL_FOREIGN_OP_PROBE         0u
#define NVMTL_FOREIGN_OP_MARK_PENDING  1u
#define NVMTL_FOREIGN_OP_MARK_READY    2u
#define NVMTL_FOREIGN_OP_WAIT_READY    3u
#define NVMTL_FOREIGN_OP_WAIT_AND_MARK 4u
#define NVMTL_FOREIGN_OP_LOCK_ARM      5u   /* CPU locks of these surfaces wait for the writes marked now */
#define NVMTL_FOREIGN_FLAG_READ_ONLY   (1u << 16)
#define NVMTL_FOREIGN_CAP_READ_ONLY          (1u << 16)
#define NVMTL_FOREIGN_CAP_NO_ACQUIRE_ON_FAIL (1u << 17)
#define NVMTL_FOREIGN_CAP_WRITE_ID           (1u << 19)
#define NVMTL_FOREIGN_CAP_LOCK_WAITS         (1u << 18)   /* the kext offers NVMTL_FOREIGN_OP_LOCK_ARM */
#define NVMTL_FOREIGN_MAX_SIDS        28u
// ---
static inline uint32_t nvmtl_pack_foreign_sids_chunk(
    uint64_t op, const uint32_t *sids, uint32_t count, uint32_t *ioCursor,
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
    outScalars[0] = (uint64_t)(op & 0xffu) | ((uint64_t)(packed & 0xffu) << 8) | (op & ~0xffffull);
    if (outScalarCount) *outScalarCount = 1u + ((packed + 1u) >> 1);
    return packed;
}
// ---
typedef int (*nvmtl_foreign_send_fn)(const uint64_t scalars[15], uint32_t scalarCount, void *ctx);

#define NVMTL_FOREIGN_STATUS_OK           0
#define NVMTL_FOREIGN_STATUS_TIMEOUT      1
#define NVMTL_FOREIGN_STATUS_DEADLOCK     2
#define NVMTL_FOREIGN_STATUS_CAP_REJECTED 3
// ---
static inline int nvmtl_foreign_dispatch_chunks_ex2(
    uint64_t op, const uint32_t *sids, uint32_t count,
    int noAcquireOnFail,
    nvmtl_foreign_send_fn sendFn, void *ctx,
    uint32_t *outLeakedSids, uint32_t *outLeakedCount)
{
    if (outLeakedCount) *outLeakedCount = 0u;
    if (!sids || !count || !sendFn) return 0;
    const uint32_t baseOp = op & 0xffu;
    const uint64_t flags = op & ~0xffffull;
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
// ---
static inline int nvmtl_foreign_dispatch_release_chunks_flags(
    uint64_t flags, const uint32_t *sids, uint32_t count,
    nvmtl_foreign_send_fn sendFn, void *ctx,
    uint32_t *outFailedSids, uint32_t *outFailedCount)
{
    if (outFailedCount) *outFailedCount = 0u;
    if (!sids || !count || !sendFn) return 0;
    const uint64_t relOp = NVMTL_FOREIGN_OP_MARK_READY | (flags & ~0xffffull);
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

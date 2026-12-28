/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
#ifndef NVMTL_FSCACHE_H
#define NVMTL_FSCACHE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ============================================================================
 * Unified Native-Style Monolithic Mmap Shader/Pipeline Cache Engine (r59)
 *
 * Implements:
 *   1. Two-tier monolithic mmap archive (zero tiny files, zero symlinks):
 *      - Global RO tier:  /Library/GPUBundles/nvmtl/system_functions.{list,data}
 *                         (or env NVMTL_SYSTEM_CACHE_DIR; PROT_READ|MAP_SHARED,
 *                         NEVER PROT_EXEC per WebKit.GPUProcess.sb).
 *      - Per-sandbox RW:  {DARWIN_USER_CACHE_DIR}[/{bundle_id}]/com.apple.metal/
 *                         nvmtl_v1/functions{N}.{list,data} (shared by all processes of
 *                         the folder, flock() only while one record is written;
 *                         N="1".."15" when a lock stays taken; matches Apple
 *                         MTLAssetUpgraderD & Chrome v159+ Seatbelt regex;
 *                         survives SYS_fsync -> EPERM in WebKit.GPUProcess.sb).
 *   2. 16-shard in-RAM hash table (O(1) zero-syscall misses) + refcounted
 *      PROT_READ mmap windows (100% UAF-safe under concurrent .data growth).
 *   3. Async background append queue with immediate read-your-own-writes,
 *      deduplication, CRC32C integrity checks, and configurable size cap
 *      (default 512 MiB, env NVMTL_FSCACHE_MAX_MB).
 *   4. 64-slot striped VariantEntry in-flight compile coalescer.
 *   5. Standalone single-file / pair archive builder & mmap reader
 *      (nvmtl_fsc_archive_t) shared by NVMTLBinaryArchive and system prewarm.
 * ============================================================================ */

#define NVMTL_FSC_SCHEMA_VERSION   2u
#define NVMTL_FSC_KEY_BYTES        32u
#define NVMTL_FSC_DEFAULT_MAX_MB   512u
#define NVMTL_FSC_MAX_ROTATE_SLOTS 16u
#define NVMTL_FSC_SHARDS           16u
#define NVMTL_FSC_INFLIGHT_SLOTS   64u
#define NVMTL_FSC_ALIGN            64u

/* On-disk magic values (little-endian ASCII) */
#define NVMTL_FSC_LIST_MAGIC       0x4C46564Eu /* 'NVFL' */
#define NVMTL_FSC_DATA_MAGIC       0x4446564Eu /* 'NVFD' */
#define NVMTL_FSC_REC_MAGIC        0x5246564Eu /* 'NVFR' */

/* Record types (typed 256-bit keys: (rec_type, key[32]) uniquely identifies a record) */
typedef enum nvmtl_fsc_rec_type {
    NVMTL_FSC_REC_ANY            = 0u, /* Wildcard for key enumeration only */
    NVMTL_FSC_REC_MSL_MTLB       = 1u, /* MSL + compile options -> .mtlb */
    NVMTL_FSC_REC_LIB_INDEX      = 2u, /* Metallib binary function index + airFlags */
    NVMTL_FSC_REC_STAGE_COMPILED = 3u, /* Post-lowered SPIR-V + binary refl + scan masks */
    NVMTL_FSC_REC_PSO_BINARY     = 4u, /* VK_KHR_pipeline_binary ISA + binary refl */
    NVMTL_FSC_REC_DAG_MTLB       = 5u, /* CoreImage DAG / stitched library -> .mtlb */
    NVMTL_FSC_REC_ARCHIVE_META   = 6u  /* Optional binary archive metadata record */
} nvmtl_fsc_rec_type_t;

/* Error codes (0 = success, negative = failure) */
enum {
    NVMTL_FSC_OK           =  0,
    NVMTL_FSC_ERR_INVAL    = -1,
    NVMTL_FSC_ERR_IO       = -2,
    NVMTL_FSC_ERR_NOMEM    = -3,
    NVMTL_FSC_ERR_CORRUPT  = -4,
    NVMTL_FSC_ERR_MAGIC    = -5,
    NVMTL_FSC_ERR_VERSION  = -6,
    NVMTL_FSC_ERR_CAP      = -7,
    NVMTL_FSC_ERR_READONLY = -8,
    NVMTL_FSC_ERR_NOTFOUND = -9
};

/* Open flags for nvmtl_fsc_open() */
enum {
    NVMTL_FSC_OPEN_READ_ONLY    = (1u << 0), /* Do not open/create RW tier */
    NVMTL_FSC_OPEN_NO_SYSTEM_RO = (1u << 1), /* Skip global RO system tier */
    NVMTL_FSC_OPEN_SYNC_WRITES  = (1u << 2), /* Write synchronously on put (no bg thread) */
    NVMTL_FSC_OPEN_NO_ROTATE    = (1u << 3), /* Use only slot 0 (no functions1..15 fallback) */
    NVMTL_FSC_OPEN_TRUNCATE_RW  = (1u << 4)  /* Reset RW archive on open */
};

/* Put flags for nvmtl_fsc_put() */
enum {
    NVMTL_FSC_PUT_ASYNC   = 0u,        /* Queue write on background thread (default) */
    NVMTL_FSC_PUT_SYNC    = (1u << 0), /* Persist to disk before returning */
    NVMTL_FSC_PUT_REPLACE = (1u << 1)  /* Overwrite existing RW key if already present */
};

/* Slice origin flags (returned in nvmtl_fsc_slice_t.flags) */
enum {
    NVMTL_FSC_SLICE_FROM_RO      = (1u << 0),
    NVMTL_FSC_SLICE_FROM_RW      = (1u << 1),
    NVMTL_FSC_SLICE_FROM_PENDING = (1u << 2),
    NVMTL_FSC_SLICE_FROM_ARCHIVE = (1u << 3)
};

/* Standalone archive open flags */
enum {
    NVMTL_FSC_ARC_IGNORE_VERSION = (1u << 0),
    NVMTL_FSC_ARC_READ_ONLY      = (1u << 1)
};

/* ============================================================================
 * On-Disk Binary Headers (all 64-byte aligned, little-endian)
 * ============================================================================ */

typedef struct nvmtl_fsc_list_hdr {
    uint32_t magic;            /* NVMTL_FSC_LIST_MAGIC */
    uint32_t schema_ver;       /* NVMTL_FSC_SCHEMA_VERSION */
    uint8_t  version_key[32];  /* 32B SHA-256 namespace/version binding */
    uint64_t entry_count;      /* Hint count (actual count bounded by file size) */
    uint64_t data_valid_bytes; /* Hint committed .data byte length */
    uint64_t reserved;
} nvmtl_fsc_list_hdr_t;

typedef struct nvmtl_fsc_list_entry {
    uint64_t data_offset;      /* 64B-aligned byte offset of record header in .data */
    uint32_t payload_len;      /* Exact payload length in bytes */
    uint32_t rec_type;         /* nvmtl_fsc_rec_type_t */
    uint8_t  key[32];          /* 32B record key */
    uint32_t payload_crc32c;   /* CRC32C of payload bytes */
    uint32_t flags;            /* Reserved (0) */
    uint64_t reserved;         /* Reserved (0) */
} nvmtl_fsc_list_entry_t;

typedef struct nvmtl_fsc_data_hdr {
    uint32_t magic;            /* NVMTL_FSC_DATA_MAGIC */
    uint32_t schema_ver;       /* NVMTL_FSC_SCHEMA_VERSION */
    uint8_t  version_key[32];  /* 32B SHA-256 namespace/version binding */
    uint64_t flags;            /* Reserved (0) */
    uint64_t reserved[2];      /* Reserved (0) */
} nvmtl_fsc_data_hdr_t;

typedef struct nvmtl_fsc_rec_hdr {
    uint32_t magic;            /* NVMTL_FSC_REC_MAGIC */
    uint32_t rec_type;         /* nvmtl_fsc_rec_type_t */
    uint8_t  key[32];          /* 32B record key */
    uint64_t payload_len;      /* Exact payload length in bytes */
    uint32_t payload_crc32c;   /* CRC32C of payload bytes */
    uint32_t hdr_crc32c;       /* CRC32C of bytes [0..51] of this header */
    uint64_t flags;            /* Reserved (0) */
} nvmtl_fsc_rec_hdr_t;

#ifdef __cplusplus
#define NVMTL_FSC_STATIC_ASSERT(cond, msg) static_assert((cond), msg)
#else
#define NVMTL_FSC_STATIC_ASSERT(cond, msg) _Static_assert((cond), msg)
#endif

NVMTL_FSC_STATIC_ASSERT(sizeof(nvmtl_fsc_list_hdr_t)   == 64, "list_hdr must be 64B");
NVMTL_FSC_STATIC_ASSERT(sizeof(nvmtl_fsc_list_entry_t) == 64, "list_entry must be 64B");
NVMTL_FSC_STATIC_ASSERT(sizeof(nvmtl_fsc_data_hdr_t)   == 64, "data_hdr must be 64B");
NVMTL_FSC_STATIC_ASSERT(sizeof(nvmtl_fsc_rec_hdr_t)    == 64, "rec_hdr must be 64B");

/* ============================================================================
 * Opaque Handles & Value Types
 * ============================================================================ */

typedef struct nvmtl_fsc          nvmtl_fsc_t;
typedef struct nvmtl_fsc_inflight nvmtl_fsc_inflight_t;
typedef struct nvmtl_fsc_archive  nvmtl_fsc_archive_t;

/* Configuration passed to nvmtl_fsc_open(). Zero-init + set version_key[32]. */
typedef struct nvmtl_fsc_config {
    uint8_t     version_key[32]; /* Required 32B namespace/version SHA-256 */
    const char *ro_dir;          /* NULL -> env NVMTL_SYSTEM_CACHE_DIR or /Library/GPUBundles/nvmtl */
    const char *ro_basename;     /* NULL -> "system_functions" */
    const char *rw_dir;          /* NULL -> auto Seatbelt-safe com.apple.metal/<subdir_tag> */
    const char *rw_basename;     /* NULL -> "functions" */
    const char *bundle_id;       /* NULL -> auto CFBundleIdentifier / process name */
    const char *subdir_tag;      /* NULL -> "nvmtl_v1" */
    uint64_t    max_rw_bytes;    /* 0 -> env NVMTL_FSCACHE_MAX_MB or 512 MiB */
    uint32_t    flags;           /* Bitmask of NVMTL_FSC_OPEN_* */
} nvmtl_fsc_config_t;

/* Zero-copy refcounted borrow handle returned by nvmtl_fsc_get() / archive_get().
 * Valid and UAF-safe even if the backing .data file grows concurrently.
 * Caller MUST call nvmtl_fsc_release(&slice) when done. */
typedef struct nvmtl_fsc_slice {
    const void *data;
    size_t      size;
    uint32_t    rec_type;
    uint32_t    flags;
    void       *_priv; /* Internal refcount token; do not inspect or modify */
} nvmtl_fsc_slice_t;

/* Zero-alloc visitor callback for nvmtl_fsc_get_visit(). */
typedef int (*nvmtl_fsc_visit_fn)(const void *data, size_t size,
                                  uint32_t rec_type, uint32_t flags,
                                  void *user_ctx);

/* Live telemetry counters for libraryCacheStats / pipelineCacheStats. */
typedef struct nvmtl_fsc_stats {
    uint64_t hits_ro;
    uint64_t hits_rw;
    uint64_t hits_pending;
    uint64_t misses;
    uint64_t puts_accepted;
    uint64_t puts_deduped;
    uint64_t puts_dropped_cap;
    uint64_t corrupt_rejected;
    uint64_t bytes_ro;
    uint64_t bytes_rw;
    uint64_t entry_count_ro;
    uint64_t entry_count_rw;
    uint64_t entry_count;    /* Total unique entries indexed in RAM */
    uint64_t pending_writes; /* Currently queued async writes */
    uint32_t rw_slot_index;  /* 0 = functions.{list,data}, 1..15 = functionsN */
    uint32_t rw_available;   /* 1 if RW tier is open & writable */
    uint32_t ro_available;   /* 1 if RO system tier is mapped */
    uint32_t reserved;
} nvmtl_fsc_stats_t;

/* ============================================================================
 * Hashing, Checksum & Path Resolution Helpers
 * ============================================================================ */

/* Hardware-accelerated CRC32C (Castagnoli) with portable fallback. */
uint32_t nvmtl_fsc_crc32c(uint32_t seed, const void *data, size_t len);

/* SHA-256 one-shot helper. */
void nvmtl_fsc_sha256(const void *data, size_t len, uint8_t out[32]);

/* Compute canonical 32B version_key binding:
 *   (cache_schema_ver, driver_tag, xlate_tag, mesa_lc_uuid[16], pci_device_id).
 * Any NULL string or NULL uuid is treated as empty/zeros deterministically. */
void nvmtl_fsc_compute_version_key(uint8_t out_key[32],
                                   uint32_t cache_schema_ver,
                                   const char *driver_tag,
                                   const char *xlate_tag,
                                   const uint8_t mesa_lc_uuid[16],
                                   uint32_t pci_device_id);

/* False while the process may still change its effective user (loginwindow). */
bool nvmtl_fsc_euid_is_fixed(void);

/* Resolve & create Seatbelt-universal RW cache directory matching Chrome v159+
 * & Apple MTLAssetUpgraderD grammar:
 *   {DARWIN_USER_CACHE_DIR}[/{bundle_id}]/com.apple.metal/{subdir_tag}
 * Falls back to DARWIN_USER_TEMP_DIR/TemporaryItems/com.apple.metal/{subdir_tag}
 * only if cache dir is unreachable. Returns NVMTL_FSC_OK on success. */
int nvmtl_fsc_resolve_rw_dir(char *out_dir, size_t out_cap,
                             const char *bundle_id, const char *subdir_tag);

/* ============================================================================
 * Two-Tier Monolithic Mmap Cache API (nvmtl_fsc_t)
 * ============================================================================ */

/* Open 2-tier cache (RO system tier + RW per-sandbox tier).
 * Gracefully degrades to RO-only or RAM-only if disk tiers are unavailable.
 * Returns NULL only on invalid arguments or OOM. */
nvmtl_fsc_t *nvmtl_fsc_open(const nvmtl_fsc_config_t *cfg);

/* Flush pending writes, join async writer thread, unmap, and free all memory. */
void nvmtl_fsc_close(nvmtl_fsc_t *c);

/* O(1) zero-syscall existence check against the 16-shard in-RAM index. */
bool nvmtl_fsc_contains(nvmtl_fsc_t *c, uint32_t rec_type, const uint8_t key[32]);

/* Zero-copy UAF-safe lookup. Verifies CRC32C before returning true.
 * Checks RW/pending first (so NVMTL_FSC_PUT_REPLACE overrides RO), then RO.
 * Caller MUST call nvmtl_fsc_release(&out_slice) when this returns true. */
bool nvmtl_fsc_get(nvmtl_fsc_t *c, uint32_t rec_type, const uint8_t key[32],
                   nvmtl_fsc_slice_t *out_slice);

/* Release a slice obtained from nvmtl_fsc_get() or nvmtl_fsc_archive_get().
 * Safe to call on a zeroed slice (no-op). Clears slice fields to zero. */
void nvmtl_fsc_release(nvmtl_fsc_slice_t *slice);

/* Zero-alloc lookup invoking visitor(data, size, rec_type, flags, user_ctx)
 * while holding a refcounted mmap borrow. Returns true on hit, false on miss. */
bool nvmtl_fsc_get_visit(nvmtl_fsc_t *c, uint32_t rec_type, const uint8_t key[32],
                         nvmtl_fsc_visit_fn visitor, void *user_ctx,
                         int *out_visitor_rc);

/* Convenience copy-out lookup: allocates *out_buf via malloc() on hit.
 * Caller owns *out_buf and frees with free(). Returns true on hit. */
bool nvmtl_fsc_get_copy(nvmtl_fsc_t *c, uint32_t rec_type, const uint8_t key[32],
                        void **out_buf, size_t *out_size, uint32_t *out_flags);

/* Insert a record. Immediately visible to subsequent gets via refcounted RAM
 * staging; persisted asynchronously on background thread (unless
 * NVMTL_FSC_PUT_SYNC or NVMTL_FSC_OPEN_SYNC_WRITES is set).
 * Returns NVMTL_FSC_OK on accept or dedup, negative error code on failure. */
int nvmtl_fsc_put(nvmtl_fsc_t *c, uint32_t rec_type, const uint8_t key[32],
                  const void *data, size_t size, uint32_t flags);

/* Synchronously drain all queued async writes to disk (msync MS_ASYNC;
 * tolerates SYS_fsync -> EPERM in WebKit.GPUProcess.sb). */
int nvmtl_fsc_flush(nvmtl_fsc_t *c);

/* Flush pending writes and release transient RAM caches (for unloadShaderCaches).
 * The handle remains open and usable for subsequent lookups and puts. */
void nvmtl_fsc_unload(nvmtl_fsc_t *c);

/* Snapshot live statistics. */
void nvmtl_fsc_get_stats(nvmtl_fsc_t *c, nvmtl_fsc_stats_t *out_stats);

/* Copy up to max_keys 32B keys matching rec_type (or NVMTL_FSC_REC_ANY).
 * Returns total matching keys available (may exceed max_keys). */
size_t nvmtl_fsc_copy_keys(nvmtl_fsc_t *c, uint32_t rec_type,
                           uint8_t (*out_keys)[32], size_t max_keys);

/* Inspect active resolved paths (returns "" if tier is not open). */
const char *nvmtl_fsc_rw_data_path(const nvmtl_fsc_t *c);
const char *nvmtl_fsc_rw_list_path(const nvmtl_fsc_t *c);
const char *nvmtl_fsc_ro_data_path(const nvmtl_fsc_t *c);
const char *nvmtl_fsc_ro_list_path(const nvmtl_fsc_t *c);

/* Export all valid records from this cache (RO + RW + pending) into an atomic
 * <dir>/<basename>.{list,data} pair (used by prewarm/compaction tools). */
int nvmtl_fsc_export_ro_pair(nvmtl_fsc_t *c, const char *dir, const char *basename);

/* Access the built-in 64-slot VariantEntry in-flight coalescer of this cache. */
nvmtl_fsc_inflight_t *nvmtl_fsc_inflight_table(nvmtl_fsc_t *c);

/* ============================================================================
 * In-RAM VariantEntry In-Flight Compile Coalescer (64-slot striped table)
 * ============================================================================ */

typedef enum nvmtl_fsc_inflight_status {
    NVMTL_FSC_INFLIGHT_OWNER  = 0, /* Caller must compile and call nvmtl_fsc_inflight_end() */
    NVMTL_FSC_INFLIGHT_DONE   = 1, /* Peer succeeded; inspect out_result_rc / out_result_ptr */
    NVMTL_FSC_INFLIGHT_FAILED = 2  /* Peer failed; inspect out_result_rc */
} nvmtl_fsc_inflight_status_t;

typedef struct nvmtl_fsc_inflight_token {
    uint32_t stripe;
    void    *_node;
} nvmtl_fsc_inflight_token_t;

nvmtl_fsc_inflight_t *nvmtl_fsc_inflight_create(void);
void nvmtl_fsc_inflight_destroy(nvmtl_fsc_inflight_t *tbl);

/* Begin or coalesce on (rec_type, key[32]).
 * - If no thread is currently compiling this key, returns NVMTL_FSC_INFLIGHT_OWNER
 *   and populates *out_token; caller MUST finish with nvmtl_fsc_inflight_end().
 * - If another thread is compiling this key, blocks until it calls end() and
 *   returns NVMTL_FSC_INFLIGHT_DONE (if owner passed result_rc == 0) or
 *   NVMTL_FSC_INFLIGHT_FAILED (if owner passed result_rc != 0). */
nvmtl_fsc_inflight_status_t nvmtl_fsc_inflight_begin(
    nvmtl_fsc_inflight_t *tbl,
    uint32_t rec_type,
    const uint8_t key[32],
    nvmtl_fsc_inflight_token_t *out_token,
    int *out_result_rc,
    void **out_result_ptr);

/* Complete an in-flight compile owned by this thread and wake all waiters.
 * result_rc == 0 wakes waiters with NVMTL_FSC_INFLIGHT_DONE; non-zero wakes
 * waiters with NVMTL_FSC_INFLIGHT_FAILED. */
void nvmtl_fsc_inflight_end(nvmtl_fsc_inflight_t *tbl,
                            nvmtl_fsc_inflight_token_t *token,
                            int result_rc,
                            void *result_ptr);
/* After an exception: ends what the calling thread still owns, as failed, so that nobody waits for it for ever. */
void nvmtl_fsc_inflight_drop_mine(nvmtl_fsc_inflight_t *tbl);

/* ============================================================================
 * Standalone Archive Builder & Mmap Reader (MTLBinaryArchive / Prewarm)
 * ============================================================================ */

typedef struct nvmtl_fsc_probe_info {
    uint32_t magic;
    uint32_t schema_ver;
    uint8_t  version_key[32];
    uint64_t file_size;
    bool     is_nvmtl_archive;
    bool     version_matches;
} nvmtl_fsc_probe_info_t;

/* O(1) 64-byte header probe (uses pread(64), never reads whole file into RAM).
 * Safely rejects foreign Apple AGX archives (e.g. 104.7 MB ubershader_archive). */
int nvmtl_fsc_archive_probe_file(const char *path,
                                 const uint8_t expected_version_key[32],
                                 nvmtl_fsc_probe_info_t *out_info);

/* Create an empty mutable in-memory archive bound to version_key[32]. */
nvmtl_fsc_archive_t *nvmtl_fsc_archive_create(const uint8_t version_key[32]);

/* Open a standalone single-file archive via PROT_READ|MAP_SHARED mmap.
 * Rejects non-NVMTL files in 64 bytes with NVMTL_FSC_ERR_MAGIC, and version
 * mismatches with NVMTL_FSC_ERR_VERSION (unless NVMTL_FSC_ARC_IGNORE_VERSION). */
nvmtl_fsc_archive_t *nvmtl_fsc_archive_open_file(
    const char *path,
    const uint8_t expected_version_key[32],
    uint32_t flags,
    int *out_err);

void nvmtl_fsc_archive_destroy(nvmtl_fsc_archive_t *arc);

/* Thread-safe insert/lookup/query on a standalone archive. */
int nvmtl_fsc_archive_put(nvmtl_fsc_archive_t *arc, uint32_t rec_type,
                          const uint8_t key[32], const void *data, size_t size);

bool nvmtl_fsc_archive_get(nvmtl_fsc_archive_t *arc, uint32_t rec_type,
                           const uint8_t key[32], nvmtl_fsc_slice_t *out_slice);

bool nvmtl_fsc_archive_contains(nvmtl_fsc_archive_t *arc, uint32_t rec_type,
                                const uint8_t key[32]);

size_t nvmtl_fsc_archive_count(const nvmtl_fsc_archive_t *arc);

size_t nvmtl_fsc_archive_copy_keys(const nvmtl_fsc_archive_t *arc,
                                   uint32_t rec_type,
                                   uint8_t (*out_keys)[32], size_t max_keys);

/* Atomically serialize archive to a single self-contained file (.tmp + rename).
 * Safe under WebKit.GPUProcess.sb (tolerates SYS_fsync -> EPERM). */
int nvmtl_fsc_archive_save_file(const nvmtl_fsc_archive_t *arc, const char *path);

/* Atomically export archive as a <dir>/<basename>.{list,data} pair suitable
 * for the global RO tier (/Library/GPUBundles/nvmtl/system_functions.{list,data}). */
int nvmtl_fsc_archive_export_pair(const nvmtl_fsc_archive_t *arc,
                                  const char *dir, const char *basename);

#ifdef __cplusplus
}
#endif

#endif /* NVMTL_FSCACHE_H */

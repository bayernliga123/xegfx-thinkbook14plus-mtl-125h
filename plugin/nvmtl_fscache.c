/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
#include "nvmtl_fscache.h"

#include <CommonCrypto/CommonDigest.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <os/lock.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#if defined(__x86_64__)
#include <cpuid.h>
#include <nmmintrin.h>
#endif

/* ============================================================================
 * Internal Constants & Helpers
 * ============================================================================ */

#define NVMTL_FSC_INIT_SHARD_CAP   512u
#define NVMTL_FSC_MIN_MAP_CAP      (256u * 1024u)
#define NVMTL_FSC_QUEUE_MAX_BYTES  (64u * 1024u * 1024u)
#define NVMTL_FSC_MAX_RECORD_BYTES (256u * 1024u * 1024u)
#define NVMTL_FSC_PATH_MAX         1024u

static inline uint64_t align_up_u64(uint64_t v, uint64_t a) {
    return (v + (a - 1u)) & ~(a - 1u);
}

static inline uint64_t hash_typed_key(uint32_t rec_type, const uint8_t key[32]) {
    uint64_t k0, k1, k2, k3;
    memcpy(&k0, key + 0,  8);
    memcpy(&k1, key + 8,  8);
    memcpy(&k2, key + 16, 8);
    memcpy(&k3, key + 24, 8);
    uint64_t h = (uint64_t)rec_type * 0x9E3779B97F4A7C15ULL;
    h ^= k0 * 0xBF58476D1CE4E5B9ULL;
    h ^= (k1 >> 27) ^ (k1 << 37);
    h ^= k2 * 0x94D049BB133111EBULL;
    h ^= k3;
    h ^= h >> 30;
    h *= 0xBF58476D1CE4E5B9ULL;
    h ^= h >> 27;
    h *= 0x94D049BB133111EBULL;
    h ^= h >> 31;
    return h;
}

static ssize_t pread_full(int fd, void *buf, size_t len, off_t off) {
    uint8_t *p = (uint8_t *)buf;
    size_t done = 0;
    while (done < len) {
        ssize_t n = pread(fd, p + done, len - done, off + (off_t)done);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (n == 0) break;
        done += (size_t)n;
    }
    return (ssize_t)done;
}

static int pwrite_full(int fd, const void *buf, size_t len, off_t off) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t done = 0;
    while (done < len) {
        ssize_t n = pwrite(fd, p + done, len - done, off + (off_t)done);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (n == 0) return -1;
        done += (size_t)n;
    }
    return 0;
}

static int write_full(int fd, const void *buf, size_t len) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t done = 0;
    while (done < len) {
        ssize_t n = write(fd, p + done, len - done);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (n == 0) return -1;
        done += (size_t)n;
    }
    return 0;
}

/* Tolerate SYS_fsync -> EPERM in WebKit.GPUProcess.sb! Latch EPERM/EACCES once. */
static _Atomic int g_fsc_fsync_denied;
static void safe_sync_fd_or_map(int fd, void *map_base, size_t map_len) {
    if (map_base && map_base != MAP_FAILED && map_len > 0) {
        (void)msync(map_base, map_len, MS_ASYNC);
        return;
    }
    if (fd >= 0 && !atomic_load_explicit(&g_fsc_fsync_denied, memory_order_relaxed)) {
        /* On WebKit.GPUProcess.sb, fsync returns EPERM; latch once to stop repeat denials. */
        if (fsync(fd) != 0 && (errno == EPERM || errno == EACCES)) {
            atomic_store_explicit(&g_fsc_fsync_denied, 1, memory_order_relaxed);
        }
    }
}

/* ============================================================================
 * CRC32C (Castagnoli) + SHA-256 + Version Key
 * ============================================================================ */

static uint32_t g_crc32c_table[256];
static int      g_crc32c_hw = 0;
static pthread_once_t g_crc32c_once = PTHREAD_ONCE_INIT;

static void crc32c_init_once(void) {
    for (uint32_t i = 0; i < 256u; i++) {
        uint32_t c = i;
        for (int b = 0; b < 8; b++) {
            c = (c & 1u) ? (0x82F63B78u ^ (c >> 1)) : (c >> 1);
        }
        g_crc32c_table[i] = c;
    }
#if defined(__x86_64__)
    unsigned int eax = 0, ebx = 0, ecx = 0, edx = 0;
    if (__get_cpuid(1, &eax, &ebx, &ecx, &edx)) {
        if ((ecx & (1u << 20)) != 0u) {
            g_crc32c_hw = 1;
        }
    }
#endif
}

#if defined(__x86_64__)
__attribute__((target("sse4.2")))
static uint32_t crc32c_hw_x86(uint32_t crc, const uint8_t *p, size_t len) {
    uint64_t c64 = crc;
    while (len >= 8u) {
        uint64_t v;
        memcpy(&v, p, 8u);
        c64 = _mm_crc32_u64(c64, v);
        p += 8u;
        len -= 8u;
    }
    uint32_t c32 = (uint32_t)c64;
    while (len >= 4u) {
        uint32_t v;
        memcpy(&v, p, 4u);
        c32 = _mm_crc32_u32(c32, v);
        p += 4u;
        len -= 4u;
    }
    while (len > 0u) {
        c32 = _mm_crc32_u8(c32, *p++);
        len--;
    }
    return c32;
}
#endif

uint32_t nvmtl_fsc_crc32c(uint32_t seed, const void *data, size_t len) {
    pthread_once(&g_crc32c_once, crc32c_init_once);
    if (!data || len == 0u) return seed;
    uint32_t crc = ~seed;
    const uint8_t *p = (const uint8_t *)data;
#if defined(__x86_64__)
    if (g_crc32c_hw) {
        return ~crc32c_hw_x86(crc, p, len);
    }
#endif
    for (size_t i = 0; i < len; i++) {
        crc = g_crc32c_table[(crc ^ p[i]) & 0xFFu] ^ (crc >> 8);
    }
    return ~crc;
}

void nvmtl_fsc_sha256(const void *data, size_t len, uint8_t out[32]) {
    if (!out) return;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    const uint8_t *p = (const uint8_t *)data;
    while (len > 0u) {
        CC_LONG chunk = (len > 0x40000000u) ? 0x40000000u : (CC_LONG)len;
        CC_SHA256_Update(&ctx, p, chunk);
        p += chunk;
        len -= chunk;
    }
    CC_SHA256_Final(out, &ctx);
}

static void sha256_feed_u32(CC_SHA256_CTX *ctx, uint32_t v) {
    uint8_t b[4];
    b[0] = (uint8_t)(v & 0xFFu);
    b[1] = (uint8_t)((v >> 8) & 0xFFu);
    b[2] = (uint8_t)((v >> 16) & 0xFFu);
    b[3] = (uint8_t)((v >> 24) & 0xFFu);
    CC_SHA256_Update(ctx, b, 4u);
}

static void sha256_feed_str(CC_SHA256_CTX *ctx, const char *s) {
    if (!s) s = "";
    size_t n = strlen(s);
    uint32_t len32 = (n > UINT32_MAX) ? UINT32_MAX : (uint32_t)n;
    sha256_feed_u32(ctx, len32);
    if (len32 > 0u) {
        CC_SHA256_Update(ctx, s, (CC_LONG)len32);
    }
}

void nvmtl_fsc_compute_version_key(uint8_t out_key[32],
                                   uint32_t cache_schema_ver,
                                   const char *driver_tag,
                                   const char *xlate_tag,
                                   const uint8_t mesa_lc_uuid[16],
                                   uint32_t pci_device_id) {
    if (!out_key) return;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    static const char k_domain[] = "NVMTL_FSC_VKEY_V1";
    CC_SHA256_Update(&ctx, k_domain, (CC_LONG)sizeof(k_domain));
    sha256_feed_u32(&ctx, cache_schema_ver);
    sha256_feed_str(&ctx, driver_tag);
    sha256_feed_str(&ctx, xlate_tag);
    uint8_t zeros[16] = {0};
    CC_SHA256_Update(&ctx, mesa_lc_uuid ? mesa_lc_uuid : zeros, 16u);
    sha256_feed_u32(&ctx, pci_device_id);
    CC_SHA256_Final(out_key, &ctx);
}

static uint32_t rec_hdr_compute_crc(const nvmtl_fsc_rec_hdr_t *hdr) {
    return nvmtl_fsc_crc32c(0u, hdr, offsetof(nvmtl_fsc_rec_hdr_t, hdr_crc32c));
}

static bool rec_hdr_validate(const nvmtl_fsc_rec_hdr_t *hdr,
                             uint32_t expected_rec_type,
                             const uint8_t expected_key[32],
                             uint64_t expected_len,
                             bool check_payload_crc,
                             uint32_t expected_payload_crc) {
    if (hdr->magic != NVMTL_FSC_REC_MAGIC) return false;
    if (expected_rec_type != NVMTL_FSC_REC_ANY && hdr->rec_type != expected_rec_type) return false;
    if (hdr->rec_type == NVMTL_FSC_REC_ANY) return false;
    if (expected_key && memcmp(hdr->key, expected_key, 32u) != 0) return false;
    if (expected_len != UINT64_MAX && hdr->payload_len != expected_len) return false;
    if (hdr->payload_len > NVMTL_FSC_MAX_RECORD_BYTES) return false;
    if (check_payload_crc && hdr->payload_crc32c != expected_payload_crc) return false;
    if (rec_hdr_compute_crc(hdr) != hdr->hdr_crc32c) return false;
    return true;
}

/* ============================================================================
 * Refcounted Backing Buffer (Zero-Copy MMAP or Heap Pending)
 * ============================================================================ */

typedef enum nvmtl_buf_kind {
    NVMTL_BUF_MMAP = 1u,
    NVMTL_BUF_HEAP = 2u
} nvmtl_buf_kind_t;

typedef struct nvmtl_fsc_buf {
    _Atomic uint32_t refcount;
    uint32_t         kind;
    void            *base;
    size_t           len;
} nvmtl_fsc_buf_t;

static nvmtl_fsc_buf_t *buf_new_mmap(int fd, size_t len) {
    if (fd < 0 || len == 0u) return NULL;
    /* NEVER PROT_EXEC (WebKit.GPUProcess.sb forbids file-map-executable on GPUBundles) */
    void *ptr = mmap(NULL, len, PROT_READ, MAP_SHARED, fd, 0);
    if (ptr == MAP_FAILED) return NULL;
    nvmtl_fsc_buf_t *b = (nvmtl_fsc_buf_t *)calloc(1u, sizeof(*b));
    if (!b) {
        munmap(ptr, len);
        return NULL;
    }
    atomic_init(&b->refcount, 1u);
    b->kind = NVMTL_BUF_MMAP;
    b->base = ptr;
    b->len  = len;
    return b;
}

static nvmtl_fsc_buf_t *buf_new_heap(const void *data, size_t len) {
    nvmtl_fsc_buf_t *b = (nvmtl_fsc_buf_t *)malloc(sizeof(*b) + (len ? len : 1u));
    if (!b) return NULL;
    atomic_init(&b->refcount, 1u);
    b->kind = NVMTL_BUF_HEAP;
    b->base = (void *)(b + 1);
    b->len  = len;
    if (len > 0u && data) {
        memcpy(b->base, data, len);
    }
    return b;
}

static inline void buf_retain(nvmtl_fsc_buf_t *b) {
    if (b) {
        atomic_fetch_add_explicit(&b->refcount, 1u, memory_order_relaxed);
    }
}

static void buf_release(nvmtl_fsc_buf_t *b) {
    if (!b) return;
    if (atomic_fetch_sub_explicit(&b->refcount, 1u, memory_order_acq_rel) == 1u) {
        if (b->kind == NVMTL_BUF_MMAP) {
            if (b->base && b->base != MAP_FAILED && b->len > 0u) {
                munmap(b->base, b->len);
            }
        }
        free(b);
    }
}

void nvmtl_fsc_release(nvmtl_fsc_slice_t *slice) {
    if (!slice) return;
    if (slice->_priv) {
        buf_release((nvmtl_fsc_buf_t *)slice->_priv);
    }
    memset(slice, 0, sizeof(*slice));
}

/* ============================================================================
 * Seatbelt-Universal Directory Resolution
 * ============================================================================ */

static void sanitize_component(const char *src, char *dst, size_t cap) {
    if (!dst || cap == 0u) return;
    size_t w = 0u;
    if (src) {
        for (size_t i = 0; src[i] != '\0' && w + 1u < cap; i++) {
            unsigned char ch = (unsigned char)src[i];
            if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
                (ch >= '0' && ch <= '9') || ch == '.' || ch == '_' || ch == '-') {
                dst[w++] = (char)ch;
            } else {
                dst[w++] = '_';
            }
        }
    }
    dst[w] = '\0';
    /* Reject "." or ".." */
    if (w == 0u || strcmp(dst, ".") == 0 || strcmp(dst, "..") == 0) {
        snprintf(dst, cap, "nvmtl_proc");
    }
}

static void detect_bundle_id(char *out, size_t cap) {
    /* Try CoreFoundation dynamically if already linked in process (no CF link dep!) */
    typedef void *(*fn_get_main_bundle_t)(void);
    typedef void *(*fn_get_ident_t)(void *);
    typedef unsigned char (*fn_get_cstr_t)(void *, char *, long, uint32_t);
    fn_get_main_bundle_t p_main = (fn_get_main_bundle_t)dlsym(RTLD_DEFAULT, "CFBundleGetMainBundle");
    fn_get_ident_t       p_id   = (fn_get_ident_t)dlsym(RTLD_DEFAULT, "CFBundleGetIdentifier");
    fn_get_cstr_t        p_cstr = (fn_get_cstr_t)dlsym(RTLD_DEFAULT, "CFStringGetCString");
    if (p_main && p_id && p_cstr) {
        void *bundle = p_main();
        if (bundle) {
            void *cfid = p_id(bundle);
            char raw[256];
            /* kCFStringEncodingUTF8 = 0x08000100u */
            if (cfid && p_cstr(cfid, raw, (long)sizeof(raw), 0x08000100u) && raw[0] != '\0') {
                sanitize_component(raw, out, cap);
                return;
            }
        }
    }
    const char *pn = getprogname();
    sanitize_component(pn ? pn : "nvmtl_proc", out, cap);
}

static bool path_ends_with_bare_C(const char *path) {
    if (!path) return false;
    size_t n = strlen(path);
    while (n > 1u && path[n - 1u] == '/') n--;
    if (n >= 2u && path[n - 1u] == 'C' && path[n - 2u] == '/') {
        return true;
    }
    return false;
}

static bool dir_is_real_dir(const char *path) {
    struct stat st;
    if (lstat(path, &st) != 0) return false;
    return S_ISDIR(st.st_mode);
}

/* Create directory hierarchy starting from an existing prefix without symlinks. */
static bool ensure_dir_no_symlink(const char *path) {
    if (!path || path[0] != '/') return false;
    if (dir_is_real_dir(path)) return true;

    char buf[NVMTL_FSC_PATH_MAX];
    size_t len = strlen(path);
    if (len >= sizeof(buf)) return false;
    memcpy(buf, path, len + 1u);
    while (len > 1u && buf[len - 1u] == '/') {
        buf[--len] = '\0';
    }

    /* Walk from the deepest existing ancestor forward (avoids EPERM on parent dirs in Seatbelt).
     * Permit macOS canonical system root symlinks "/tmp" and "/var" while enforcing strict
     * lstat(S_ISDIR) on every non-root descendant component. */
    size_t cut = len;
    while (cut > 1u) {
        char saved = buf[cut];
        buf[cut] = '\0';
        struct stat st;
        bool is_macos_root_link = (strcmp(buf, "/tmp") == 0 || strcmp(buf, "/var") == 0);
        int rc = is_macos_root_link ? stat(buf, &st) : lstat(buf, &st);
        if (rc == 0) {
            buf[cut] = saved;
            if (!S_ISDIR(st.st_mode)) return false; /* symlink or non-dir! */
            break;
        }
        buf[cut] = saved;
        while (cut > 1u && buf[cut - 1u] != '/') cut--;
        if (cut > 1u) cut--; /* position on '/' */
    }

    /* Create each missing component from cut forward */
    size_t pos = cut;
    while (pos < len) {
        if (buf[pos] == '/') pos++;
        while (pos < len && buf[pos] != '/') pos++;
        char saved = buf[pos];
        buf[pos] = '\0';
        /* No sandbox_check() first: it denies every path that does not exist yet, even unsandboxed. */
        if (mkdir(buf, 0755) != 0) {
            if (errno != EEXIST) {
                return false;
            }
            if (!dir_is_real_dir(buf)) {
                return false;
            }
        }
        buf[pos] = saved;
    }
    return dir_is_real_dir(buf);
}

static bool try_candidate_dir(const char *cand, char *out_dir, size_t out_cap) {
    if (!cand || cand[0] != '/') return false;
    if (strlen(cand) + 1u > out_cap) return false;
    if (!ensure_dir_no_symlink(cand)) return false;
    /* Verify we can open directory with O_NOFOLLOW (never create non-regex probe file!) */
    int dfd = open(cand, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (dfd < 0) return false;
    close(dfd);
    snprintf(out_dir, out_cap, "%s", cand);
    return true;
}

static void strip_trailing_slashes(char *s) {
    size_t n = strlen(s);
    while (n > 1u && s[n - 1u] == '/') {
        s[--n] = '\0';
    }
}

int nvmtl_fsc_resolve_rw_dir(char *out_dir, size_t out_cap,
                             const char *bundle_id, const char *subdir_tag) {
    if (!out_dir || out_cap < 32u) return NVMTL_FSC_ERR_INVAL;
    out_dir[0] = '\0';

    char tag[128];
    sanitize_component((subdir_tag && subdir_tag[0]) ? subdir_tag : "nvmtl_v1", tag, sizeof(tag));

    char bid[256];
    if (bundle_id && bundle_id[0]) {
        sanitize_component(bundle_id, bid, sizeof(bid));
    } else {
        detect_bundle_id(bid, sizeof(bid));
    }

    char base[NVMTL_FSC_PATH_MAX];
    char cand[NVMTL_FSC_PATH_MAX];

    size_t n = confstr(_CS_DARWIN_USER_CACHE_DIR, base, sizeof(base));
    if (n > 0u && n < sizeof(base)) {
        strip_trailing_slashes(base);
        bool is_bare_c = path_ends_with_bare_C(base);
        if (is_bare_c) {
            /* Bare .../C/ (unsandboxed / Chrome helper / WindowServer):
             * Prefer <C>/<bundle_id>/com.apple.metal/<tag> first (matches Chrome common.sb),
             * fall back to <C>/com.apple.metal/<tag>. */
            if (snprintf(cand, sizeof(cand), "%s/%s/com.apple.metal/%s", base, bid, tag) < (int)sizeof(cand)) {
                if (try_candidate_dir(cand, out_dir, out_cap)) return NVMTL_FSC_OK;
            }
            if (snprintf(cand, sizeof(cand), "%s/com.apple.metal/%s", base, tag) < (int)sizeof(cand)) {
                if (try_candidate_dir(cand, out_dir, out_cap)) return NVMTL_FSC_OK;
            }
        } else {
            /* Already container/WebKit-suffixed (e.g. C/<bundle> or C/com.apple.WebKit.GPU+...):
             * Prefer <C_suffixed>/com.apple.metal/<tag> first (matches WebKit.GPUProcess.sb & application.sb). */
            if (snprintf(cand, sizeof(cand), "%s/com.apple.metal/%s", base, tag) < (int)sizeof(cand)) {
                if (try_candidate_dir(cand, out_dir, out_cap)) return NVMTL_FSC_OK;
            }
            if (snprintf(cand, sizeof(cand), "%s/%s/com.apple.metal/%s", base, bid, tag) < (int)sizeof(cand)) {
                if (try_candidate_dir(cand, out_dir, out_cap)) return NVMTL_FSC_OK;
            }
        }
    }

    /* Fallback: DARWIN_USER_TEMP_DIR/TemporaryItems/com.apple.metal/<tag> */
    n = confstr(_CS_DARWIN_USER_TEMP_DIR, base, sizeof(base));
    if (n > 0u && n < sizeof(base)) {
        strip_trailing_slashes(base);
        if (snprintf(cand, sizeof(cand), "%s/TemporaryItems/com.apple.metal/%s", base, tag) < (int)sizeof(cand)) {
            if (try_candidate_dir(cand, out_dir, out_cap)) return NVMTL_FSC_OK;
        }
        if (snprintf(cand, sizeof(cand), "%s/com.apple.metal/%s", base, tag) < (int)sizeof(cand)) {
            if (try_candidate_dir(cand, out_dir, out_cap)) return NVMTL_FSC_OK;
        }
    }

    /* Container / App Sandbox fallback when confstr is unmapped: $HOME/Library/Caches/com.apple.metal/<tag> */
    const char *home = getenv("HOME");
    if (home && home[0] == '/') {
        char hbuf[NVMTL_FSC_PATH_MAX];
        if (snprintf(hbuf, sizeof(hbuf), "%s", home) < (int)sizeof(hbuf)) {
            strip_trailing_slashes(hbuf);
            if (snprintf(cand, sizeof(cand), "%s/Library/Caches/com.apple.metal/%s", hbuf, tag) < (int)sizeof(cand)) {
                if (try_candidate_dir(cand, out_dir, out_cap)) return NVMTL_FSC_OK;
            }
        }
    }
    const char *tmpdir = getenv("TMPDIR");
    if (tmpdir && tmpdir[0] == '/') {
        char tbuf[NVMTL_FSC_PATH_MAX];
        if (snprintf(tbuf, sizeof(tbuf), "%s", tmpdir) < (int)sizeof(tbuf)) {
            strip_trailing_slashes(tbuf);
            if (snprintf(cand, sizeof(cand), "%s/TemporaryItems/com.apple.metal/%s", tbuf, tag) < (int)sizeof(cand)) {
                if (try_candidate_dir(cand, out_dir, out_cap)) return NVMTL_FSC_OK;
            }
            if (snprintf(cand, sizeof(cand), "%s/com.apple.metal/%s", tbuf, tag) < (int)sizeof(cand)) {
                if (try_candidate_dir(cand, out_dir, out_cap)) return NVMTL_FSC_OK;
            }
        }
    }

    return NVMTL_FSC_ERR_IO;
}

/* ============================================================================
 * 64-Slot Striped VariantEntry In-Flight Coalescer
 * ============================================================================ */

typedef struct inflight_node {
    struct inflight_node *next;
    uint32_t rec_type;
    uint8_t  key[32];
    bool     done;
    int      result_rc;
    void    *result_ptr;
    uint32_t refcount; /* 1 for owner + 1 per waiter */
    pthread_t owner;
    pthread_override_t lift; /* the owner runs at the priority of the first waiter: it may be a utility thread */
} inflight_node_t;

typedef struct inflight_stripe {
    pthread_mutex_t  mu;
    pthread_cond_t   cv;
    inflight_node_t *head;
} inflight_stripe_t;

struct nvmtl_fsc_inflight {
    inflight_stripe_t stripes[NVMTL_FSC_INFLIGHT_SLOTS];
};

nvmtl_fsc_inflight_t *nvmtl_fsc_inflight_create(void) {
    nvmtl_fsc_inflight_t *tbl = (nvmtl_fsc_inflight_t *)calloc(1u, sizeof(*tbl));
    if (!tbl) return NULL;
    for (uint32_t i = 0; i < NVMTL_FSC_INFLIGHT_SLOTS; i++) {
        pthread_mutex_init(&tbl->stripes[i].mu, NULL);
        pthread_cond_init(&tbl->stripes[i].cv, NULL);
    }
    return tbl;
}

void nvmtl_fsc_inflight_destroy(nvmtl_fsc_inflight_t *tbl) {
    if (!tbl) return;
    for (uint32_t i = 0; i < NVMTL_FSC_INFLIGHT_SLOTS; i++) {
        inflight_node_t *n = tbl->stripes[i].head;
        while (n) {
            inflight_node_t *next = n->next;
            free(n);
            n = next;
        }
        pthread_cond_destroy(&tbl->stripes[i].cv);
        pthread_mutex_destroy(&tbl->stripes[i].mu);
    }
    free(tbl);
}

nvmtl_fsc_inflight_status_t nvmtl_fsc_inflight_begin(
    nvmtl_fsc_inflight_t *tbl,
    uint32_t rec_type,
    const uint8_t key[32],
    nvmtl_fsc_inflight_token_t *out_token,
    int *out_result_rc,
    void **out_result_ptr) {
    if (out_token) {
        out_token->stripe = 0u;
        out_token->_node  = NULL;
    }
    if (out_result_rc)  *out_result_rc  = NVMTL_FSC_ERR_INVAL;
    if (out_result_ptr) *out_result_ptr = NULL;
    if (!tbl || !key || !out_token) return NVMTL_FSC_INFLIGHT_FAILED;

    uint32_t si = (uint32_t)(hash_typed_key(rec_type, key) & (NVMTL_FSC_INFLIGHT_SLOTS - 1u));
    inflight_stripe_t *s = &tbl->stripes[si];

    pthread_mutex_lock(&s->mu);
    inflight_node_t *cur = s->head;
    while (cur) {
        if (!cur->done && cur->rec_type == rec_type && memcmp(cur->key, key, 32u) == 0) {
            break;
        }
        cur = cur->next;
    }

    if (!cur) {
        /* Become owner */
        inflight_node_t *node = (inflight_node_t *)calloc(1u, sizeof(*node));
        if (!node) {
            pthread_mutex_unlock(&s->mu);
            if (out_result_rc) *out_result_rc = NVMTL_FSC_ERR_NOMEM;
            return NVMTL_FSC_INFLIGHT_FAILED;
        }
        node->rec_type = rec_type;
        memcpy(node->key, key, 32u);
        node->done     = false;
        node->refcount = 1u; /* owner ref */
        node->owner    = pthread_self();
        node->next     = s->head;
        s->head        = node;
        pthread_mutex_unlock(&s->mu);

        if (out_token) {
            out_token->stripe = si;
            out_token->_node  = node;
        }
        if (out_result_rc) *out_result_rc = NVMTL_FSC_OK;
        return NVMTL_FSC_INFLIGHT_OWNER;
    }

    /* Join as waiter */
    cur->refcount++;
    if (!cur->lift) {
        const qos_class_t mine = qos_class_self();
        cur->lift = pthread_override_qos_class_start_np(cur->owner, mine < QOS_CLASS_USER_INITIATED ? QOS_CLASS_USER_INITIATED : mine, 0);   /* the next waiter may be the main thread */
    }
    while (!cur->done) {
        pthread_cond_wait(&s->cv, &s->mu);
    }
    int   rc  = cur->result_rc;
    void *ptr = cur->result_ptr;
    cur->refcount--;
    if (cur->refcount == 0u) {
        free(cur);
    }
    pthread_mutex_unlock(&s->mu);

    if (out_result_rc)  *out_result_rc  = rc;
    if (out_result_ptr) *out_result_ptr = ptr;
    return (rc == 0) ? NVMTL_FSC_INFLIGHT_DONE : NVMTL_FSC_INFLIGHT_FAILED;
}

void nvmtl_fsc_inflight_end(nvmtl_fsc_inflight_t *tbl,
                            nvmtl_fsc_inflight_token_t *token,
                            int result_rc,
                            void *result_ptr) {
    if (!tbl || !token || !token->_node) return;
    uint32_t si = token->stripe;
    if (si >= NVMTL_FSC_INFLIGHT_SLOTS) return;

    inflight_stripe_t *s    = &tbl->stripes[si];
    inflight_node_t   *node = (inflight_node_t *)token->_node;
    token->_node  = NULL;
    token->stripe = 0u;

    pthread_mutex_lock(&s->mu);
    if (node->lift) (void)pthread_override_qos_class_end_np(node->lift);
    node->lift = NULL;
    /* Unlink from active list so future callers start a new epoch if needed */
    inflight_node_t **pp = &s->head;
    while (*pp) {
        if (*pp == node) {
            *pp = node->next;
            break;
        }
        pp = &(*pp)->next;
    }
    node->next       = NULL;
    node->result_rc  = result_rc;
    node->result_ptr = result_ptr;
    node->done       = true;
    node->refcount--;
    if (node->refcount == 0u) {
        free(node);
    } else {
        pthread_cond_broadcast(&s->cv);
    }
    pthread_mutex_unlock(&s->mu);
}

void nvmtl_fsc_inflight_drop_mine(nvmtl_fsc_inflight_t *tbl) {
    for (uint32_t i = 0; tbl && i < NVMTL_FSC_INFLIGHT_SLOTS; i++) {
        nvmtl_fsc_inflight_token_t t = { .stripe = i };
        do {
            pthread_mutex_lock(&tbl->stripes[i].mu);
            inflight_node_t *n = tbl->stripes[i].head;
            while (n && !pthread_equal(n->owner, pthread_self())) n = n->next;
            pthread_mutex_unlock(&tbl->stripes[i].mu);
            t.stripe = i; t._node = n;
            if (n) nvmtl_fsc_inflight_end(tbl, &t, -1, NULL);
            else break;
        } while (1);
    }
}

/* ============================================================================
 * 16-Shard Open-Addressed In-RAM Hash Table
 * ============================================================================ */

enum {
    SLOT_EMPTY     = 0u,
    SLOT_OCCUPIED  = 1u,
    SLOT_TOMBSTONE = 2u
};

enum {
    TIER_RO      = 1u,
    TIER_RW      = 2u,
    TIER_PENDING = 3u
};

typedef struct fsc_slot {
    uint8_t          state;
    uint8_t          tier;
    uint8_t          prev_tier; /* Preserved RO/RW tier if PUT_REPLACE hits ERR_CAP */
    uint8_t          pad;
    uint32_t         rec_type;
    uint8_t          key[32];
    uint64_t         data_offset;
    uint32_t         payload_len;
    uint32_t         payload_crc32c;
    uint64_t         prev_offset;
    uint32_t         prev_len;
    uint32_t         prev_crc32c;
    nvmtl_fsc_buf_t *pending_buf;
    uint64_t         put_seq;
} fsc_slot_t;

typedef struct fsc_shard {
    os_unfair_lock lock;
    fsc_slot_t    *slots;
    uint32_t       cap;
    uint32_t       count;
    uint32_t       tombstones;
} fsc_shard_t;

static bool shard_init(fsc_shard_t *s, uint32_t initial_cap) {
    s->lock = OS_UNFAIR_LOCK_INIT;
    s->slots = (fsc_slot_t *)calloc(initial_cap, sizeof(fsc_slot_t));
    if (!s->slots) return false;
    s->cap        = initial_cap;
    s->count      = 0u;
    s->tombstones = 0u;
    return true;
}

static void shard_destroy(fsc_shard_t *s) {
    if (!s->slots) return;
    for (uint32_t i = 0; i < s->cap; i++) {
        if (s->slots[i].state == SLOT_OCCUPIED && s->slots[i].pending_buf) {
            buf_release(s->slots[i].pending_buf);
            s->slots[i].pending_buf = NULL;
        }
    }
    free(s->slots);
    s->slots = NULL;
    s->cap = s->count = s->tombstones = 0u;
}

static bool shard_rehash_locked(fsc_shard_t *s, uint32_t new_cap) {
    fsc_slot_t *ns = (fsc_slot_t *)calloc(new_cap, sizeof(fsc_slot_t));
    if (!ns) return false;
    uint32_t mask = new_cap - 1u;
    for (uint32_t i = 0; i < s->cap; i++) {
        if (s->slots[i].state != SLOT_OCCUPIED) continue;
        uint64_t h = hash_typed_key(s->slots[i].rec_type, s->slots[i].key);
        uint32_t idx = (uint32_t)((h >> 4) & mask);
        while (ns[idx].state == SLOT_OCCUPIED) {
            idx = (idx + 1u) & mask;
        }
        ns[idx] = s->slots[i];
    }
    free(s->slots);
    s->slots      = ns;
    s->cap        = new_cap;
    s->tombstones = 0u;
    return true;
}

static fsc_slot_t *shard_find_locked(fsc_shard_t *s, uint32_t rec_type,
                                     const uint8_t key[32], uint64_t h) {
    uint32_t mask = s->cap - 1u;
    uint32_t idx  = (uint32_t)((h >> 4) & mask);
    for (uint32_t probe = 0; probe < s->cap; probe++) {
        fsc_slot_t *sl = &s->slots[idx];
        if (sl->state == SLOT_EMPTY) return NULL;
        if (sl->state == SLOT_OCCUPIED &&
            sl->rec_type == rec_type &&
            memcmp(sl->key, key, 32u) == 0) {
            return sl;
        }
        idx = (idx + 1u) & mask;
    }
    return NULL;
}

/* Find existing slot or allocate an insert position (rehashing if needed). */
static fsc_slot_t *shard_find_or_insert_locked(fsc_shard_t *s, uint32_t rec_type,
                                               const uint8_t key[32], uint64_t h,
                                               bool *out_existed) {
    if ((s->count + s->tombstones + 1u) * 10u >= s->cap * 7u) {
        uint32_t new_cap = (s->count * 10u >= s->cap * 5u) ? (s->cap * 2u) : s->cap;
        if (new_cap < NVMTL_FSC_INIT_SHARD_CAP) new_cap = NVMTL_FSC_INIT_SHARD_CAP;
        if (!shard_rehash_locked(s, new_cap)) {
            if (out_existed) *out_existed = false;
            return NULL;
        }
    }

    uint32_t mask = s->cap - 1u;
    uint32_t idx  = (uint32_t)((h >> 4) & mask);
    fsc_slot_t *first_tomb = NULL;

    for (uint32_t probe = 0; probe < s->cap; probe++) {
        fsc_slot_t *sl = &s->slots[idx];
        if (sl->state == SLOT_EMPTY) {
            fsc_slot_t *dst = first_tomb ? first_tomb : sl;
            if (first_tomb) s->tombstones--;
            dst->state    = SLOT_OCCUPIED;
            dst->rec_type = rec_type;
            memcpy(dst->key, key, 32u);
            dst->pending_buf = NULL;
            s->count++;
            if (out_existed) *out_existed = false;
            return dst;
        }
        if (sl->state == SLOT_TOMBSTONE) {
            if (!first_tomb) first_tomb = sl;
        } else if (sl->rec_type == rec_type && memcmp(sl->key, key, 32u) == 0) {
            if (out_existed) *out_existed = true;
            return sl;
        }
        idx = (idx + 1u) & mask;
    }

    if (out_existed) *out_existed = false;
    return NULL;
}

/* ============================================================================
 * Two-Tier Monolithic Mmap Cache Implementation (nvmtl_fsc_t)
 * ============================================================================ */

typedef struct write_req {
    struct write_req *next;
    uint32_t         rec_type;
    uint8_t          key[32];
    uint32_t         payload_crc32c;
    uint64_t         put_seq;
    nvmtl_fsc_buf_t *buf;
} write_req_t;

struct nvmtl_fsc {
    uint8_t  version_key[32];
    uint64_t max_rw_bytes;
    uint32_t open_flags;

    /* Global RO tier (immutable after open) */
    nvmtl_fsc_buf_t *ro_map;
    uint64_t         ro_bytes;
    uint64_t         ro_entries;
    char             ro_data_path[NVMTL_FSC_PATH_MAX];
    char             ro_list_path[NVMTL_FSC_PATH_MAX];
    bool             ro_available;

    /* Per-sandbox RW tier */
    pthread_mutex_t  rw_io_lock;
    os_unfair_lock   rw_map_lock;
    nvmtl_fsc_buf_t *rw_map;
    int              rw_list_fd;
    int              rw_data_fd;
    uint64_t         rw_data_tail;
    uint64_t         rw_list_tail;
    uint64_t         rw_mapped_cap;
    uint64_t         rw_entries;
    uint32_t         rw_slot_index;
    char             rw_data_path[NVMTL_FSC_PATH_MAX];
    char             rw_list_path[NVMTL_FSC_PATH_MAX];
    bool             rw_available;
    bool             rw_lock_missed; /* under rw_io_lock */

    /* 16-shard RAM index */
    fsc_shard_t      shards[NVMTL_FSC_SHARDS];
    _Atomic uint64_t next_put_seq;

    /* Async background append queue (thread lazily spawned on first async put) */
    pthread_mutex_t  q_mu;
    pthread_cond_t   q_cv;
    pthread_cond_t   q_idle_cv;
    write_req_t     *q_head;
    write_req_t     *q_tail;
    uint64_t         q_count;
    uint64_t         q_bytes;
    bool             q_writer_busy;
    bool             q_stop;
    bool             q_thread_started;
    pthread_t        q_thread;

    /* Built-in VariantEntry coalescer */
    nvmtl_fsc_inflight_t *inflight;

    /* Atomic telemetry counters */
    _Atomic uint64_t hits_ro;
    _Atomic uint64_t hits_rw;
    _Atomic uint64_t hits_pending;
    _Atomic uint64_t misses;
    _Atomic uint64_t puts_accepted;
    _Atomic uint64_t puts_deduped;
    _Atomic uint64_t puts_dropped_cap;
    _Atomic uint64_t corrupt_rejected;

    /* Fork safety + VariableEUID guard + RAM-only pending byte cap (r61/r72) */
    _Atomic int      owner_pid;
    uid_t            open_euid;
    _Atomic uint64_t pending_ram_bytes;
};

#define NVMTL_FSC_RAM_PENDING_MAX_BYTES (64ULL * 1024ULL * 1024ULL)

static inline void fsc_handle_fork_if_needed(nvmtl_fsc_t *c) {
    if (!c) return;
    const int cur_pid = (int)getpid();
    int expected = atomic_load_explicit(&c->owner_pid, memory_order_acquire);
    if (__builtin_expect(expected == cur_pid, 1)) return;
    if (!atomic_compare_exchange_strong_explicit(&c->owner_pid, &expected, cur_pid,
                                                 memory_order_acq_rel, memory_order_acquire)) {
        return;
    }
    /* Forked child: parent's background thread does not exist and parent holds flock() on RW FDs.
     * Reset async queue/sync primitives and disable shared RW disk writes so child never deadlocks
     * or corrupts parent's RW files. */
    c->rw_available     = false;
    c->q_thread_started = false;
    c->q_writer_busy    = false;
    c->q_stop           = false;
    c->q_head           = NULL;
    c->q_tail           = NULL;
    c->q_count          = 0u;
    c->q_bytes          = 0u;
    pthread_mutex_init(&c->q_mu, NULL);
    pthread_cond_init(&c->q_cv, NULL);
    pthread_cond_init(&c->q_idle_cv, NULL);
    pthread_mutex_init(&c->rw_io_lock, NULL);
    c->rw_map_lock = OS_UNFAIR_LOCK_INIT;
}

/* Helper: load a .list file into the 16-shard index for either RO or RW tier.
 * Does NOT fault payload pages from .data (O(N_entries) sequential .list scan). */
static uint64_t load_list_entries(nvmtl_fsc_t *c, int list_fd, uint64_t first, uint64_t list_file_size,
                                  uint64_t data_file_size, uint8_t tier,
                                  uint64_t *out_max_data_end, uint64_t *out_valid_list_end) {
    uint64_t max_data_end = sizeof(nvmtl_fsc_data_hdr_t);
    uint64_t valid_entries = 0u;
    if (list_file_size <= sizeof(nvmtl_fsc_list_hdr_t)) {
        if (out_max_data_end)   *out_max_data_end   = max_data_end;
        if (out_valid_list_end) *out_valid_list_end = sizeof(nvmtl_fsc_list_hdr_t);
        return 0u;
    }

    uint64_t raw_entries = (list_file_size - sizeof(nvmtl_fsc_list_hdr_t)) / sizeof(nvmtl_fsc_list_entry_t);
    nvmtl_fsc_list_entry_t batch[128];
    uint64_t idx = first;

    while (idx < raw_entries) {
        uint64_t chunk = raw_entries - idx;
        if (chunk > 128u) chunk = 128u;
        off_t off = (off_t)(sizeof(nvmtl_fsc_list_hdr_t) + idx * sizeof(nvmtl_fsc_list_entry_t));
        ssize_t got = pread_full(list_fd, batch, (size_t)(chunk * sizeof(nvmtl_fsc_list_entry_t)), off);
        if (got <= 0) break;
        uint64_t got_entries = (uint64_t)got / sizeof(nvmtl_fsc_list_entry_t);
        if (got_entries == 0u) break;

        for (uint64_t i = 0; i < got_entries; i++) {
            const nvmtl_fsc_list_entry_t *e = &batch[i];
            if (e->rec_type == NVMTL_FSC_REC_ANY) continue;
            if (e->data_offset < sizeof(nvmtl_fsc_data_hdr_t)) continue;
            if ((e->data_offset & (NVMTL_FSC_ALIGN - 1u)) != 0u) continue;
            if (e->payload_len > NVMTL_FSC_MAX_RECORD_BYTES) continue;
            uint64_t rec_total = align_up_u64(sizeof(nvmtl_fsc_rec_hdr_t) + (uint64_t)e->payload_len,
                                              NVMTL_FSC_ALIGN);
            if (e->data_offset > data_file_size || rec_total > data_file_size - e->data_offset) {
                continue;
            }
            uint64_t rec_end = e->data_offset + rec_total;
            if (rec_end > max_data_end) max_data_end = rec_end;

            uint64_t h = hash_typed_key(e->rec_type, e->key);
            fsc_shard_t *sh = &c->shards[h & (NVMTL_FSC_SHARDS - 1u)];
            os_unfair_lock_lock(&sh->lock);
            bool existed = false;
            fsc_slot_t *sl = shard_find_or_insert_locked(sh, e->rec_type, e->key, h, &existed);
            if (sl && existed && sl->tier == TIER_PENDING) {
                /* This process is about to write the same key: its own copy stays, a second record does no harm. */
            } else if (sl) {
                /* Later entry (or RW over RO) wins */
                if (sl->pending_buf) {
                    buf_release(sl->pending_buf);
                    sl->pending_buf = NULL;
                }
                sl->tier           = tier;
                sl->data_offset    = e->data_offset;
                sl->payload_len    = e->payload_len;
                sl->payload_crc32c = e->payload_crc32c;
                sl->put_seq        = 0u;
                valid_entries++;
            }
            os_unfair_lock_unlock(&sh->lock);
        }
        idx += got_entries;
    }

    if (out_max_data_end) {
        *out_max_data_end = max_data_end;
    }
    if (out_valid_list_end) {
        *out_valid_list_end = sizeof(nvmtl_fsc_list_hdr_t) + raw_entries * sizeof(nvmtl_fsc_list_entry_t);
    }
    return valid_entries;
}

static void open_ro_tier(nvmtl_fsc_t *c, const nvmtl_fsc_config_t *cfg) {
    const char *ro_dir = cfg->ro_dir;
    if (!ro_dir || !ro_dir[0]) {
        ro_dir = getenv("NVMTL_SYSTEM_CACHE_DIR");
    }
    if (!ro_dir || !ro_dir[0]) {
        ro_dir = "/Library/GPUBundles/nvmtl";
    }
    const char *base = (cfg->ro_basename && cfg->ro_basename[0]) ? cfg->ro_basename : "system_functions";

    char lpath[NVMTL_FSC_PATH_MAX];
    char dpath[NVMTL_FSC_PATH_MAX];
    if (snprintf(lpath, sizeof(lpath), "%s/%s.list", ro_dir, base) >= (int)sizeof(lpath)) return;
    if (snprintf(dpath, sizeof(dpath), "%s/%s.data", ro_dir, base) >= (int)sizeof(dpath)) return;

    int lfd = open(lpath, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (lfd < 0) return;
    int dfd = open(dpath, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (dfd < 0) {
        close(lfd);
        return;
    }

    struct stat lst, dst;
    if (fstat(lfd, &lst) != 0 || fstat(dfd, &dst) != 0 ||
        !S_ISREG(lst.st_mode) || !S_ISREG(dst.st_mode) ||
        lst.st_size < (off_t)sizeof(nvmtl_fsc_list_hdr_t) ||
        dst.st_size < (off_t)sizeof(nvmtl_fsc_data_hdr_t)) {
        close(dfd);
        close(lfd);
        return;
    }

    nvmtl_fsc_list_hdr_t lhdr;
    nvmtl_fsc_data_hdr_t dhdr;
    if (pread_full(lfd, &lhdr, sizeof(lhdr), 0) != (ssize_t)sizeof(lhdr) ||
        pread_full(dfd, &dhdr, sizeof(dhdr), 0) != (ssize_t)sizeof(dhdr)) {
        close(dfd);
        close(lfd);
        return;
    }

    if (lhdr.magic != NVMTL_FSC_LIST_MAGIC ||
        dhdr.magic != NVMTL_FSC_DATA_MAGIC ||
        lhdr.schema_ver != NVMTL_FSC_SCHEMA_VERSION ||
        dhdr.schema_ver != NVMTL_FSC_SCHEMA_VERSION ||
        memcmp(lhdr.version_key, c->version_key, 32u) != 0 ||
        memcmp(dhdr.version_key, c->version_key, 32u) != 0) {
        close(dfd);
        close(lfd);
        return;
    }

    nvmtl_fsc_buf_t *map = buf_new_mmap(dfd, (size_t)dst.st_size);
    close(dfd); /* mmap remains valid after close(fd) */
    if (!map) {
        close(lfd);
        return;
    }

    c->ro_map       = map;
    c->ro_bytes     = (uint64_t)dst.st_size;
    c->ro_available = true;
    snprintf(c->ro_data_path, sizeof(c->ro_data_path), "%s", dpath);
    snprintf(c->ro_list_path, sizeof(c->ro_list_path), "%s", lpath);

    c->ro_entries = load_list_entries(c, lfd, 0u, (uint64_t)lst.st_size, (uint64_t)dst.st_size,
                                      TIER_RO, NULL, NULL);
    close(lfd);
}

static int init_fresh_rw_pair_atomic(const char *lpath, const char *dpath,
                                     const uint8_t version_key[32],
                                     int *out_lfd, int *out_dfd) {
    /* Caller holds flock(LOCK_EX|LOCK_NB) on lpath; use %s.tmp to match Chrome v159+ (\.tmp)?$ regex. */
    char ltmp[NVMTL_FSC_PATH_MAX];
    char dtmp[NVMTL_FSC_PATH_MAX];
    if (snprintf(ltmp, sizeof(ltmp), "%s.tmp", lpath) >= (int)sizeof(ltmp)) return -1;
    if (snprintf(dtmp, sizeof(dtmp), "%s.tmp", dpath) >= (int)sizeof(dtmp)) return -1;

    nvmtl_fsc_list_hdr_t lhdr;
    nvmtl_fsc_data_hdr_t dhdr;
    memset(&lhdr, 0, sizeof(lhdr));
    memset(&dhdr, 0, sizeof(dhdr));
    lhdr.magic            = NVMTL_FSC_LIST_MAGIC;
    lhdr.schema_ver       = NVMTL_FSC_SCHEMA_VERSION;
    memcpy(lhdr.version_key, version_key, 32u);
    lhdr.entry_count      = 0u;
    lhdr.data_valid_bytes = sizeof(nvmtl_fsc_data_hdr_t);

    dhdr.magic            = NVMTL_FSC_DATA_MAGIC;
    dhdr.schema_ver       = NVMTL_FSC_SCHEMA_VERSION;
    memcpy(dhdr.version_key, version_key, 32u);

    /* Create fresh .data.tmp and .list.tmp so existing RO readers on old inode never SIGBUS */
    int dfd = open(dtmp, O_RDWR | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0644);
    if (dfd < 0) return -1;
    if (pwrite_full(dfd, &dhdr, sizeof(dhdr), 0) != 0) {
        close(dfd);
        unlink(dtmp);
        return -1;
    }

    int lfd = open(ltmp, O_RDWR | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0644);
    if (lfd < 0) {
        close(dfd);
        unlink(dtmp);
        return -1;
    }
    if (pwrite_full(lfd, &lhdr, sizeof(lhdr), 0) != 0) {
        close(lfd);
        close(dfd);
        unlink(ltmp);
        unlink(dtmp);
        return -1;
    }

    /* Lock the new list inode BEFORE exposing via rename() */
    if (flock(lfd, LOCK_EX | LOCK_NB) != 0) {
        close(lfd);
        close(dfd);
        unlink(ltmp);
        unlink(dtmp);
        return -1;
    }

    if (rename(dtmp, dpath) != 0) {
        close(lfd);
        close(dfd);
        unlink(ltmp);
        unlink(dtmp);
        return -1;
    }
    if (rename(ltmp, lpath) != 0) {
        close(lfd);
        close(dfd);
        unlink(ltmp);
        return -1;
    }

    *out_lfd = lfd;
    *out_dfd = dfd;
    return 0;
}

/* The lock on functions.list may not outlive one write: macOS kills a suspended process (widget, extension) that
 * holds a file lock (RunningBoard, 0xdead10cc), so processes share the files and lock for one record at a time. */
static bool rw_file_lock(int fd, int ms) {
    /* by the clock, not by tries: a background process sleeps ten times longer than it asks for */
    const uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + (uint64_t)ms * 1000000u;
    for (;;) { /* not a blocking flock: the holder may be stopped */
        if (flock(fd, LOCK_EX | LOCK_NB) == 0) return true;
        if (errno == EINTR) continue;
        if (errno != EWOULDBLOCK || clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= end) return false;
        usleep(250);
    }
}

static bool rw_remap(nvmtl_fsc_t *c, uint64_t cap) {
    nvmtl_fsc_buf_t *m = buf_new_mmap(c->rw_data_fd, (size_t)cap);
    if (!m) return false;
    os_unfair_lock_lock(&c->rw_map_lock);
    nvmtl_fsc_buf_t *old = c->rw_map;
    c->rw_map        = m;
    c->rw_mapped_cap = cap;
    os_unfair_lock_unlock(&c->rw_map_lock);
    buf_release(old); /* active readers retain the old map until nvmtl_fsc_release() */
    return true;
}

/* Caller holds rw_io_lock. Takes the file lock and reads what other processes appended since the last time. */
static bool rw_begin(nvmtl_fsc_t *c) {
    /* after one miss the records behind it try once and do not wait again: a flush at exit would add up to seconds */
    c->rw_lock_missed = !rw_file_lock(c->rw_list_fd, c->rw_lock_missed ? 0 : 200);
    if (c->rw_lock_missed) return false;
    struct stat lst, dst;
    bool ok = fstat(c->rw_list_fd, &lst) == 0 && fstat(c->rw_data_fd, &dst) == 0 &&
              (uint64_t)lst.st_size >= c->rw_list_tail && (uint64_t)dst.st_size >= c->rw_data_tail;
    if (ok && (uint64_t)lst.st_size >= c->rw_list_tail + sizeof(nvmtl_fsc_list_entry_t)) {
        /* the map first: a lookup may find a new entry as soon as it is in the index */
        ok = (uint64_t)dst.st_size <= c->rw_mapped_cap || rw_remap(c, (uint64_t)dst.st_size);
        if (ok) {
            uint64_t data_end = 0u, list_end = c->rw_list_tail;
            c->rw_entries += load_list_entries(c, c->rw_list_fd,
                                               (c->rw_list_tail - sizeof(nvmtl_fsc_list_hdr_t)) / sizeof(nvmtl_fsc_list_entry_t),
                                               (uint64_t)lst.st_size, (uint64_t)dst.st_size, TIER_RW, &data_end, &list_end);
            if (data_end > c->rw_data_tail) c->rw_data_tail = data_end;
            c->rw_list_tail = list_end;
        }
    }
    if (!ok) (void)flock(c->rw_list_fd, LOCK_UN);
    return ok;
}

static void rw_end(nvmtl_fsc_t *c) {
    (void)flock(c->rw_list_fd, LOCK_UN);
    pthread_mutex_unlock(&c->rw_io_lock);
}

static bool try_open_rw_dir(nvmtl_fsc_t *c, const char *rw_dir, const char *rw_base) {
    int retries = 0;
    uint32_t max_slots = (c->open_flags & NVMTL_FSC_OPEN_NO_ROTATE) ? 1u : NVMTL_FSC_MAX_ROTATE_SLOTS;

    for (uint32_t slot = 0; slot < max_slots; slot++) {
        char lpath[NVMTL_FSC_PATH_MAX];
        char dpath[NVMTL_FSC_PATH_MAX];
        if (slot == 0u) {
            if (snprintf(lpath, sizeof(lpath), "%s/%s.list", rw_dir, rw_base) >= (int)sizeof(lpath)) return false;
            if (snprintf(dpath, sizeof(dpath), "%s/%s.data", rw_dir, rw_base) >= (int)sizeof(dpath)) return false;
        } else {
            if (snprintf(lpath, sizeof(lpath), "%s/%s%u.list", rw_dir, rw_base, slot) >= (int)sizeof(lpath)) return false;
            if (snprintf(dpath, sizeof(dpath), "%s/%s%u.data", rw_dir, rw_base, slot) >= (int)sizeof(dpath)) return false;
        }

        int lfd = open(lpath, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0644);
        if (lfd < 0) {
            /* EPERM/EACCES/EROFS means this directory is not writable under Seatbelt */
            if (errno == EPERM || errno == EACCES || errno == EROFS || errno == ENOENT) {
                return false;
            }
            continue;
        }

        if (!rw_file_lock(lfd, 100)) {
            const bool contended = (errno == EWOULDBLOCK);
            close(lfd);
            if (contended) {
                continue; /* Held for long (a stopped process, an older driver) -> rotate to functions{N}! */
            }
            return false;
        }

        /* Verify the path still refers to our locked inode (guards against concurrent atomic rotation) */
        struct stat fd_st, path_st;
        if (fstat(lfd, &fd_st) != 0 || lstat(lpath, &path_st) != 0 ||
            fd_st.st_ino != path_st.st_ino || fd_st.st_dev != path_st.st_dev) {
            close(lfd);
            if (retries++ < 8) slot--; /* the same slot again: it has new files now */
            continue;
        }

        int dfd = open(dpath, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0644);
        if (dfd < 0) {
            close(lfd);
            if (errno == EPERM || errno == EACCES || errno == EROFS) return false;
            continue;
        }

        struct stat lst, dst;
        bool valid_existing = false;
        if (!(c->open_flags & NVMTL_FSC_OPEN_TRUNCATE_RW) &&
            fstat(lfd, &lst) == 0 && fstat(dfd, &dst) == 0 &&
            S_ISREG(lst.st_mode) && S_ISREG(dst.st_mode) &&
            lst.st_size >= (off_t)sizeof(nvmtl_fsc_list_hdr_t) &&
            dst.st_size >= (off_t)sizeof(nvmtl_fsc_data_hdr_t)) {
            nvmtl_fsc_list_hdr_t lhdr;
            nvmtl_fsc_data_hdr_t dhdr;
            if (pread_full(lfd, &lhdr, sizeof(lhdr), 0) == (ssize_t)sizeof(lhdr) &&
                pread_full(dfd, &dhdr, sizeof(dhdr), 0) == (ssize_t)sizeof(dhdr) &&
                lhdr.magic == NVMTL_FSC_LIST_MAGIC &&
                dhdr.magic == NVMTL_FSC_DATA_MAGIC &&
                lhdr.schema_ver == NVMTL_FSC_SCHEMA_VERSION &&
                dhdr.schema_ver == NVMTL_FSC_SCHEMA_VERSION &&
                memcmp(lhdr.version_key, c->version_key, 32u) == 0 &&
                memcmp(dhdr.version_key, c->version_key, 32u) == 0) {
                /* Rotate saturated RW slot (>= 95% of max_rw_bytes) cleanly on next open (r61). The end of the last record
                 * counts: the file grows by doubling, so one that is half full can already be as long as the limit. */
                uint64_t used = (uint64_t)dst.st_size;
                nvmtl_fsc_list_entry_t last;
                const off_t at = (off_t)(sizeof(lhdr) + ((uint64_t)lst.st_size - sizeof(lhdr)) / sizeof(last) * sizeof(last)) - (off_t)sizeof(last);
                if (at >= (off_t)sizeof(lhdr) && pread_full(lfd, &last, sizeof(last), at) == (ssize_t)sizeof(last) &&
                    last.data_offset >= sizeof(dhdr) && last.data_offset <= used && last.payload_len <= used - last.data_offset)
                    used = last.data_offset + last.payload_len;
                const bool near_cap = (c->max_rw_bytes >= (1024ULL * 1024ULL)) && used >= (c->max_rw_bytes / 100ULL) * 95ULL;
                if (!near_cap) valid_existing = true;
            }
        }

        if (!valid_existing) {
            /* Cleanly rotate via .tmp + rename so any concurrent RO readers on the old
             * inode do NOT suffer SIGBUS from in-place ftruncate. */
            int new_lfd = -1, new_dfd = -1;
            if (init_fresh_rw_pair_atomic(lpath, dpath, c->version_key, &new_lfd, &new_dfd) == 0) {
                close(dfd);
                close(lfd);
                lfd = new_lfd;
                dfd = new_dfd;
            } else if (fstat(dfd, &dst) != 0 || dst.st_size > (off_t)sizeof(nvmtl_fsc_data_hdr_t)) {
                /* Another process may have these records mapped: cutting the file would crash it. */
                close(dfd);
                close(lfd);
                continue;
            } else {
                /* Fallback for new files where the sandbox forbids .tmp: header write in place */
                nvmtl_fsc_list_hdr_t lhdr;
                nvmtl_fsc_data_hdr_t dhdr;
                memset(&lhdr, 0, sizeof(lhdr));
                memset(&dhdr, 0, sizeof(dhdr));
                lhdr.magic            = NVMTL_FSC_LIST_MAGIC;
                lhdr.schema_ver       = NVMTL_FSC_SCHEMA_VERSION;
                memcpy(lhdr.version_key, c->version_key, 32u);
                lhdr.data_valid_bytes = sizeof(nvmtl_fsc_data_hdr_t);
                dhdr.magic            = NVMTL_FSC_DATA_MAGIC;
                dhdr.schema_ver       = NVMTL_FSC_SCHEMA_VERSION;
                memcpy(dhdr.version_key, c->version_key, 32u);

                if (ftruncate(dfd, (off_t)sizeof(dhdr)) != 0 ||
                    ftruncate(lfd, (off_t)sizeof(lhdr)) != 0 ||
                    pwrite_full(dfd, &dhdr, sizeof(dhdr), 0) != 0 ||
                    pwrite_full(lfd, &lhdr, sizeof(lhdr), 0) != 0) {
                    close(dfd);
                    close(lfd);
                    return false;
                }
            }
            c->rw_list_fd    = lfd;
            c->rw_data_fd    = dfd;
            c->rw_data_tail  = sizeof(nvmtl_fsc_data_hdr_t);
            c->rw_list_tail  = sizeof(nvmtl_fsc_list_hdr_t);
            c->rw_mapped_cap = sizeof(nvmtl_fsc_data_hdr_t);
            c->rw_map        = buf_new_mmap(dfd, (size_t)c->rw_mapped_cap);
            c->rw_entries    = 0u;
            c->rw_slot_index = slot;
            c->rw_available  = (c->rw_map != NULL);
            if (!c->rw_available) {
                close(dfd);
                close(lfd);
                c->rw_data_fd = c->rw_list_fd = -1;
                return false;
            }
            snprintf(c->rw_data_path, sizeof(c->rw_data_path), "%s", dpath);
            snprintf(c->rw_list_path, sizeof(c->rw_list_path), "%s", lpath);
            (void)flock(lfd, LOCK_UN);
            return true;
        }

        /* Valid existing RW pair: map .data and preload .list entries */
        nvmtl_fsc_buf_t *map = buf_new_mmap(dfd, (size_t)dst.st_size);
        if (!map) {
            close(dfd);
            close(lfd);
            return false;
        }

        c->rw_list_fd    = lfd;
        c->rw_data_fd    = dfd;
        c->rw_map        = map;
        c->rw_mapped_cap = (uint64_t)dst.st_size;
        c->rw_slot_index = slot;
        c->rw_available  = true;
        snprintf(c->rw_data_path, sizeof(c->rw_data_path), "%s", dpath);
        snprintf(c->rw_list_path, sizeof(c->rw_list_path), "%s", lpath);

        uint64_t max_data_end = sizeof(nvmtl_fsc_data_hdr_t);
        uint64_t valid_list_end = sizeof(nvmtl_fsc_list_hdr_t);
        c->rw_entries = load_list_entries(c, lfd, 0u, (uint64_t)lst.st_size, (uint64_t)dst.st_size,
                                          TIER_RW, &max_data_end, &valid_list_end);
        c->rw_data_tail = max_data_end;
        c->rw_list_tail = valid_list_end;
        (void)flock(lfd, LOCK_UN);
        return true;
    }

    return false;
}

/* loginwindow (ruid 0) moves its euid between users, so it must not open a cache folder.
 * WindowServer is also ruid 0, but drops to _windowserver once, in main(), and stays there: without this
 * exception it built every CoreAnimation pipeline again (~1 s each, on its main thread) at every start. */
bool nvmtl_fsc_euid_is_fixed(void) {
    const char *me = getprogname();
    return getuid() == geteuid() || (geteuid() != 0 && me && strcmp(me, "WindowServer") == 0);
}

static void open_rw_tier(nvmtl_fsc_t *c, const nvmtl_fsc_config_t *cfg) {
    if (!nvmtl_fsc_euid_is_fixed()) return;

    const char *rw_base = (cfg->rw_basename && cfg->rw_basename[0]) ? cfg->rw_basename : "functions";

    if (cfg->rw_dir && cfg->rw_dir[0]) {
        if (ensure_dir_no_symlink(cfg->rw_dir) && try_open_rw_dir(c, cfg->rw_dir, rw_base)) {
            return;
        }
        /* Fall through to Seatbelt-safe automatic candidates when explicit rw_dir fails. */
    }

    /* Auto-resolve Seatbelt-safe candidates and actually test file creation on each */
    char resolved[NVMTL_FSC_PATH_MAX];
    resolved[0] = '\0';
    if (nvmtl_fsc_resolve_rw_dir(resolved, sizeof(resolved), cfg->bundle_id, cfg->subdir_tag) == NVMTL_FSC_OK) {
        if (try_open_rw_dir(c, resolved, rw_base)) {
            return;
        }
    }

    /* If primary resolved dir existed but denied file creation (e.g., Chrome common.sb on bare C/),
     * try alternate order + TemporaryItems + App Sandbox $HOME/Library/Caches fallback explicitly. */
    char tag[128];
    sanitize_component((cfg->subdir_tag && cfg->subdir_tag[0]) ? cfg->subdir_tag : "nvmtl_v1", tag, sizeof(tag));
    char bid[256];
    if (cfg->bundle_id && cfg->bundle_id[0]) {
        sanitize_component(cfg->bundle_id, bid, sizeof(bid));
    } else {
        detect_bundle_id(bid, sizeof(bid));
    }

    char base[NVMTL_FSC_PATH_MAX];
    char cand[NVMTL_FSC_PATH_MAX];
    size_t n = confstr(_CS_DARWIN_USER_CACHE_DIR, base, sizeof(base));
    if (n > 0u && n < sizeof(base)) {
        strip_trailing_slashes(base);
        if (snprintf(cand, sizeof(cand), "%s/%s/com.apple.metal/%s", base, bid, tag) < (int)sizeof(cand)) {
            if (strcmp(cand, resolved) != 0 && ensure_dir_no_symlink(cand) && try_open_rw_dir(c, cand, rw_base)) {
                return;
            }
        }
        if (snprintf(cand, sizeof(cand), "%s/com.apple.metal/%s", base, tag) < (int)sizeof(cand)) {
            if (strcmp(cand, resolved) != 0 && ensure_dir_no_symlink(cand) && try_open_rw_dir(c, cand, rw_base)) {
                return;
            }
        }
    }

    n = confstr(_CS_DARWIN_USER_TEMP_DIR, base, sizeof(base));
    if (n > 0u && n < sizeof(base)) {
        strip_trailing_slashes(base);
        if (snprintf(cand, sizeof(cand), "%s/TemporaryItems/com.apple.metal/%s", base, tag) < (int)sizeof(cand)) {
            if (strcmp(cand, resolved) != 0 && ensure_dir_no_symlink(cand) && try_open_rw_dir(c, cand, rw_base)) {
                return;
            }
        }
    }

    const char *home = getenv("HOME");
    if (home && home[0] == '/') {
        if (snprintf(base, sizeof(base), "%s", home) < (int)sizeof(base)) {
            strip_trailing_slashes(base);
            if (snprintf(cand, sizeof(cand), "%s/Library/Caches/com.apple.metal/%s", base, tag) < (int)sizeof(cand)) {
                if (strcmp(cand, resolved) != 0 && ensure_dir_no_symlink(cand) && try_open_rw_dir(c, cand, rw_base)) {
                    return;
                }
            }
        }
    }

    const char *tmpdir = getenv("TMPDIR");
    if (tmpdir && tmpdir[0] == '/') {
        if (snprintf(base, sizeof(base), "%s", tmpdir) < (int)sizeof(base)) {
            strip_trailing_slashes(base);
            if (snprintf(cand, sizeof(cand), "%s/TemporaryItems/com.apple.metal/%s", base, tag) < (int)sizeof(cand)) {
                if (strcmp(cand, resolved) != 0 && ensure_dir_no_symlink(cand) && try_open_rw_dir(c, cand, rw_base)) {
                    return;
                }
            }
            if (snprintf(cand, sizeof(cand), "%s/com.apple.metal/%s", base, tag) < (int)sizeof(cand)) {
                if (strcmp(cand, resolved) != 0 && ensure_dir_no_symlink(cand) && try_open_rw_dir(c, cand, rw_base)) {
                    return;
                }
            }
        }
    }
}

/* Persist a single record to .data + .list and promote shard slot from TIER_PENDING -> TIER_RW.
 * Caller MUST NOT hold shard->lock, rw_map_lock, or q_mu. */
static void rollback_pending_slot(fsc_shard_t *sh, uint32_t rec_type,
                                  const uint8_t key[32], uint64_t h, uint64_t put_seq) {
    nvmtl_fsc_buf_t *drop_buf = NULL;
    os_unfair_lock_lock(&sh->lock);
    fsc_slot_t *sl = shard_find_locked(sh, rec_type, key, h);
    if (sl && sl->tier == TIER_PENDING && sl->put_seq == put_seq) {
        drop_buf        = sl->pending_buf;
        sl->pending_buf = NULL;
        if (sl->prev_tier == TIER_RO || sl->prev_tier == TIER_RW) {
            sl->tier           = sl->prev_tier;
            sl->data_offset    = sl->prev_offset;
            sl->payload_len    = sl->prev_len;
            sl->payload_crc32c = sl->prev_crc32c;
            sl->prev_tier      = 0u;
            sl->put_seq        = 0u;
        } else {
            sl->state = SLOT_TOMBSTONE;
            sh->count--;
            sh->tombstones++;
        }
    }
    os_unfair_lock_unlock(&sh->lock);
    buf_release(drop_buf);
}

static int persist_record_to_rw(nvmtl_fsc_t *c,
                                uint32_t rec_type,
                                const uint8_t key[32],
                                const void *payload,
                                size_t payload_len,
                                uint32_t payload_crc32c,
                                uint64_t put_seq) {
    if (!c->rw_available) return NVMTL_FSC_ERR_READONLY;

    uint64_t rec_total = align_up_u64(sizeof(nvmtl_fsc_rec_hdr_t) + (uint64_t)payload_len,
                                      NVMTL_FSC_ALIGN);

    uint64_t h = hash_typed_key(rec_type, key);
    fsc_shard_t *sh = &c->shards[h & (NVMTL_FSC_SHARDS - 1u)];

    pthread_mutex_lock(&c->rw_io_lock);

    if (!c->rw_available || c->rw_data_fd < 0 || c->rw_list_fd < 0) {
        pthread_mutex_unlock(&c->rw_io_lock);
        return NVMTL_FSC_ERR_READONLY;
    }

    /* Check under sh->lock (acyclic lock order: rw_io_lock -> sh->lock) whether this
     * put_seq is still current BEFORE touching disk. Prevents a lagging async PUT
     * from appending stale V1 to .list AFTER a newer SYNC|REPLACE V2! */
    os_unfair_lock_lock(&sh->lock);
    fsc_slot_t *pre_sl = shard_find_locked(sh, rec_type, key, h);
    bool is_current = (pre_sl && pre_sl->tier == TIER_PENDING && pre_sl->put_seq == put_seq);
    os_unfair_lock_unlock(&sh->lock);
    if (!is_current) {
        pthread_mutex_unlock(&c->rw_io_lock);
        return NVMTL_FSC_OK;
    }

    if (!rw_begin(c)) {
        pthread_mutex_unlock(&c->rw_io_lock);
        rollback_pending_slot(sh, rec_type, key, h, put_seq);
        return NVMTL_FSC_ERR_IO;
    }

    /* Enforce max_rw_bytes cap */
    if (c->max_rw_bytes > 0u &&
        (rec_total > c->max_rw_bytes || c->rw_data_tail > c->max_rw_bytes - rec_total)) {
        rw_end(c);
        atomic_fetch_add_explicit(&c->puts_dropped_cap, 1u, memory_order_relaxed);
        rollback_pending_slot(sh, rec_type, key, h, put_seq);
        return NVMTL_FSC_ERR_CAP;
    }

    uint64_t rec_off = c->rw_data_tail;
    uint64_t needed  = rec_off + rec_total;

    /* Grow .data and swap refcounted PROT_READ mmap generation BEFORE publishing offset! */
    if (needed > c->rw_mapped_cap) {
        uint64_t new_cap = c->rw_mapped_cap * 2u;
        if (new_cap < NVMTL_FSC_MIN_MAP_CAP) new_cap = NVMTL_FSC_MIN_MAP_CAP;
        if (new_cap < needed) new_cap = align_up_u64(needed, 65536u);
        if (c->max_rw_bytes > 0u && new_cap > c->max_rw_bytes) {
            new_cap = align_up_u64(needed, 4096u);
            if (new_cap > c->max_rw_bytes) new_cap = c->max_rw_bytes;
            if (new_cap < needed) new_cap = needed;
        }

        /* Never shorter than another process made it: its map would end behind the file. */
        struct stat dst;
        const bool grown = fstat(c->rw_data_fd, &dst) == 0 &&
                           ((uint64_t)dst.st_size >= new_cap || ftruncate(c->rw_data_fd, (off_t)new_cap) == 0) &&
                           rw_remap(c, new_cap);
        if (!grown) {
            rw_end(c);
            rollback_pending_slot(sh, rec_type, key, h, put_seq);
            return NVMTL_FSC_ERR_IO;
        }
    }

    /* Build 64B self-verifying record header */
    nvmtl_fsc_rec_hdr_t rhdr;
    memset(&rhdr, 0, sizeof(rhdr));
    rhdr.magic          = NVMTL_FSC_REC_MAGIC;
    rhdr.rec_type       = rec_type;
    memcpy(rhdr.key, key, 32u);
    rhdr.payload_len    = (uint64_t)payload_len;
    rhdr.payload_crc32c = payload_crc32c;
    rhdr.hdr_crc32c     = rec_hdr_compute_crc(&rhdr);

    /* Write record header + payload + zero padding to .data BEFORE committing to .list */
    if (pwrite_full(c->rw_data_fd, &rhdr, sizeof(rhdr), (off_t)rec_off) != 0) {
        rw_end(c);
        rollback_pending_slot(sh, rec_type, key, h, put_seq);
        return NVMTL_FSC_ERR_IO;
    }
    if (payload_len > 0u) {
        if (pwrite_full(c->rw_data_fd, payload, payload_len, (off_t)(rec_off + sizeof(rhdr))) != 0) {
            rw_end(c);
            rollback_pending_slot(sh, rec_type, key, h, put_seq);
            return NVMTL_FSC_ERR_IO;
        }
    }
    uint64_t pad_len = rec_total - (sizeof(rhdr) + (uint64_t)payload_len);
    if (pad_len > 0u) {
        uint8_t zeros[NVMTL_FSC_ALIGN] = {0};
        if (pwrite_full(c->rw_data_fd, zeros, (size_t)pad_len,
                        (off_t)(rec_off + sizeof(rhdr) + (uint64_t)payload_len)) != 0) {
            rw_end(c);
            rollback_pending_slot(sh, rec_type, key, h, put_seq);
            return NVMTL_FSC_ERR_IO;
        }
    }

    /* Commit 64B entry to .list */
    nvmtl_fsc_list_entry_t lent;
    memset(&lent, 0, sizeof(lent));
    lent.data_offset    = rec_off;
    lent.payload_len    = (uint32_t)payload_len;
    lent.rec_type       = rec_type;
    memcpy(lent.key, key, 32u);
    lent.payload_crc32c = payload_crc32c;

    if (pwrite_full(c->rw_list_fd, &lent, sizeof(lent), (off_t)c->rw_list_tail) != 0) {
        rw_end(c);
        rollback_pending_slot(sh, rec_type, key, h, put_seq);
        return NVMTL_FSC_ERR_IO;
    }

    c->rw_data_tail = needed;
    c->rw_list_tail += sizeof(lent);
    c->rw_entries++;

    rw_end(c);

    /* Promote shard slot from TIER_PENDING -> TIER_RW (only if put_seq still matches!) */
    nvmtl_fsc_buf_t *old_pending = NULL;

    os_unfair_lock_lock(&sh->lock);
    fsc_slot_t *sl = shard_find_locked(sh, rec_type, key, h);
    if (sl && sl->put_seq == put_seq) {
        old_pending        = sl->pending_buf;
        sl->pending_buf    = NULL;
        sl->tier           = TIER_RW;
        sl->prev_tier      = 0u;
        sl->data_offset    = rec_off;
        sl->payload_len    = (uint32_t)payload_len;
        sl->payload_crc32c = payload_crc32c;
    }
    os_unfair_lock_unlock(&sh->lock);

    buf_release(old_pending);
    return NVMTL_FSC_OK;
}

static void *bg_writer_main(void *arg) {
    nvmtl_fsc_t *c = (nvmtl_fsc_t *)arg;
    pthread_setname_np("nvmtl.fscache-io");

    for (;;) {
        pthread_mutex_lock(&c->q_mu);
        while (!c->q_head && !c->q_stop) {
            if (c->q_writer_busy) {
                c->q_writer_busy = false;
                pthread_cond_broadcast(&c->q_idle_cv);
            }
            pthread_cond_wait(&c->q_cv, &c->q_mu);
        }
        if (!c->q_head && c->q_stop) {
            c->q_writer_busy = false;
            pthread_cond_broadcast(&c->q_idle_cv);
            pthread_mutex_unlock(&c->q_mu);
            break;
        }
        write_req_t *req = c->q_head;
        c->q_head = req->next;
        if (!c->q_head) c->q_tail = NULL;
        c->q_count--;
        c->q_bytes -= req->buf->len;
        c->q_writer_busy = true;
        pthread_mutex_unlock(&c->q_mu);

        (void)persist_record_to_rw(c, req->rec_type, req->key,
                                   req->buf->base, req->buf->len,
                                   req->payload_crc32c, req->put_seq);
        buf_release(req->buf);
        free(req);
    }
    return NULL;
}

nvmtl_fsc_t *nvmtl_fsc_open(const nvmtl_fsc_config_t *cfg) {
    if (!cfg) return NULL;

    nvmtl_fsc_t *c = (nvmtl_fsc_t *)calloc(1u, sizeof(*c));
    if (!c) return NULL;

    memcpy(c->version_key, cfg->version_key, 32u);
    c->open_flags = cfg->flags;
    c->rw_list_fd = -1;
    c->rw_data_fd = -1;
    c->rw_map_lock = OS_UNFAIR_LOCK_INIT;
    pthread_mutex_init(&c->rw_io_lock, NULL);
    pthread_mutex_init(&c->q_mu, NULL);
    pthread_cond_init(&c->q_cv, NULL);
    pthread_cond_init(&c->q_idle_cv, NULL);
    atomic_init(&c->next_put_seq, 1u);
    atomic_init(&c->owner_pid, (int)getpid());
    c->open_euid = geteuid();
    atomic_init(&c->pending_ram_bytes, 0u);

    /* Determine RW max size cap (strict unsigned parse; prevent 64-bit wraparound) */
    uint64_t max_bytes = cfg->max_rw_bytes;
    if (max_bytes == 0u) {
        const char *env_mb = getenv("NVMTL_FSCACHE_MAX_MB");
        if (env_mb && env_mb[0] >= '0' && env_mb[0] <= '9') {
            char *endp = NULL;
            errno = 0;
            unsigned long long mb = strtoull(env_mb, &endp, 10);
            if (errno == 0 && endp != env_mb && *endp == '\0' && mb > 0u) {
                const uint64_t k_max_mb = UINT64_MAX / (1024ULL * 1024ULL);
                max_bytes = ((uint64_t)mb > k_max_mb) ? UINT64_MAX : ((uint64_t)mb * 1024ULL * 1024ULL);
            }
        }
    }
    if (max_bytes == 0u) {
        max_bytes = (uint64_t)NVMTL_FSC_DEFAULT_MAX_MB * 1024u * 1024u;
    }
    c->max_rw_bytes = max_bytes;

    c->inflight = nvmtl_fsc_inflight_create();
    if (!c->inflight) {
        nvmtl_fsc_close(c);
        return NULL;
    }

    for (uint32_t i = 0; i < NVMTL_FSC_SHARDS; i++) {
        if (!shard_init(&c->shards[i], NVMTL_FSC_INIT_SHARD_CAP)) {
            nvmtl_fsc_close(c);
            return NULL;
        }
    }

    /* 1. Open optional global RO tier first */
    if (!(cfg->flags & NVMTL_FSC_OPEN_NO_SYSTEM_RO)) {
        open_ro_tier(c, cfg);
    }

    /* 2. Open per-sandbox RW tier (entries override RO if duplicate keys exist) */
    if (!(cfg->flags & NVMTL_FSC_OPEN_READ_ONLY)) {
        open_rw_tier(c, cfg);
    }

    return c;
}

int nvmtl_fsc_flush(nvmtl_fsc_t *c) {
    if (!c) return NVMTL_FSC_ERR_INVAL;
    fsc_handle_fork_if_needed(c);

    /* Wait until async background queue is completely drained */
    pthread_mutex_lock(&c->q_mu);
    while (c->q_head != NULL || c->q_writer_busy) {
        pthread_cond_wait(&c->q_idle_cv, &c->q_mu);
    }
    pthread_mutex_unlock(&c->q_mu);

    if (!c->rw_available) return NVMTL_FSC_OK;

    pthread_mutex_lock(&c->rw_io_lock);
    if (c->rw_available && c->rw_list_fd >= 0 && c->rw_data_fd >= 0 && rw_begin(c)) {
        nvmtl_fsc_list_hdr_t lhdr;
        memset(&lhdr, 0, sizeof(lhdr));
        lhdr.magic            = NVMTL_FSC_LIST_MAGIC;
        lhdr.schema_ver       = NVMTL_FSC_SCHEMA_VERSION;
        memcpy(lhdr.version_key, c->version_key, 32u);
        lhdr.entry_count      = c->rw_entries;
        lhdr.data_valid_bytes = c->rw_data_tail;
        (void)pwrite_full(c->rw_list_fd, &lhdr, sizeof(lhdr), 0);
        (void)flock(c->rw_list_fd, LOCK_UN);

        os_unfair_lock_lock(&c->rw_map_lock);
        nvmtl_fsc_buf_t *m = c->rw_map;
        buf_retain(m);
        os_unfair_lock_unlock(&c->rw_map_lock);

        if (m) {
            safe_sync_fd_or_map(c->rw_data_fd, m->base, m->len);
            buf_release(m);
        }
    }
    pthread_mutex_unlock(&c->rw_io_lock);
    return NVMTL_FSC_OK;
}

void nvmtl_fsc_unload(nvmtl_fsc_t *c) {
    if (!c) return;
    fsc_handle_fork_if_needed(c);
    (void)nvmtl_fsc_flush(c);

    /* Only drop RAM-only TIER_PENDING entries when RW disk tier is unavailable.
     * When RW is active, flush() already persisted queued entries and we must NOT
     * tombstone concurrent puts arriving after flush() or unlock mid-loop across rehash. */
    if (c->rw_available) return;

    for (uint32_t i = 0; i < NVMTL_FSC_SHARDS; i++) {
        fsc_shard_t *sh = &c->shards[i];
        nvmtl_fsc_buf_t *stack_rels[64];
        nvmtl_fsc_buf_t **rels = stack_rels;
        uint32_t rel_cap = 64u;
        uint32_t rel_cnt = 0u;

        os_unfair_lock_lock(&sh->lock);
        if (sh->count > rel_cap) {
            nvmtl_fsc_buf_t **heap_rels = (nvmtl_fsc_buf_t **)malloc(sh->count * sizeof(nvmtl_fsc_buf_t *));
            if (heap_rels) {
                rels    = heap_rels;
                rel_cap = sh->count;
            }
        }
        for (uint32_t j = 0; j < sh->cap; j++) {
            fsc_slot_t *sl = &sh->slots[j];
            if (sl->state == SLOT_OCCUPIED && sl->tier == TIER_PENDING) {
                if (sl->pending_buf) {
                    if (rel_cnt < rel_cap) {
                        rels[rel_cnt++] = sl->pending_buf;
                    } else {
                        /* Fallback only on OOM when shard > 64 entries: leave slot untouched */
                        continue;
                    }
                    sl->pending_buf = NULL;
                }
                sl->state = SLOT_TOMBSTONE;
                sh->count--;
                sh->tombstones++;
            }
        }
        os_unfair_lock_unlock(&sh->lock);

        for (uint32_t k = 0; k < rel_cnt; k++) {
            const uint64_t rlen = (uint64_t)rels[k]->len;
            uint64_t cur = atomic_load_explicit(&c->pending_ram_bytes, memory_order_relaxed);
            while (cur >= rlen && !atomic_compare_exchange_weak_explicit(&c->pending_ram_bytes, &cur, cur - rlen,
                                                                         memory_order_relaxed, memory_order_relaxed)) {}
            buf_release(rels[k]);
        }
        if (rels != stack_rels) {
            free(rels);
        }
    }
}

void nvmtl_fsc_close(nvmtl_fsc_t *c) {
    if (!c) return;
    fsc_handle_fork_if_needed(c);

    if (c->q_thread_started) {
        (void)nvmtl_fsc_flush(c);
        pthread_mutex_lock(&c->q_mu);
        c->q_stop = true;
        pthread_cond_broadcast(&c->q_cv);
        pthread_mutex_unlock(&c->q_mu);
        pthread_join(c->q_thread, NULL);
        c->q_thread_started = false;
    } else if (c->rw_available) {
        (void)nvmtl_fsc_flush(c);
    }

    /* Drain any unconsumed queue items (safety) */
    while (c->q_head) {
        write_req_t *r = c->q_head;
        c->q_head = r->next;
        buf_release(r->buf);
        free(r);
    }

    for (uint32_t i = 0; i < NVMTL_FSC_SHARDS; i++) {
        shard_destroy(&c->shards[i]);
    }

    if (c->rw_map) {
        buf_release(c->rw_map);
        c->rw_map = NULL;
    }
    if (c->ro_map) {
        buf_release(c->ro_map);
        c->ro_map = NULL;
    }

    if (c->rw_data_fd >= 0) {
        close(c->rw_data_fd); /* not cut to length: another process may have the rest mapped, and holes cost no space */
        c->rw_data_fd = -1;
    }
    if (c->rw_list_fd >= 0) {
        close(c->rw_list_fd);
        c->rw_list_fd = -1;
    }

    nvmtl_fsc_inflight_destroy(c->inflight);
    pthread_cond_destroy(&c->q_idle_cv);
    pthread_cond_destroy(&c->q_cv);
    pthread_mutex_destroy(&c->q_mu);
    pthread_mutex_destroy(&c->rw_io_lock);
    free(c);
}

bool nvmtl_fsc_contains(nvmtl_fsc_t *c, uint32_t rec_type, const uint8_t key[32]) {
    if (!c || !key || rec_type == NVMTL_FSC_REC_ANY) return false;
    uint64_t h = hash_typed_key(rec_type, key);
    fsc_shard_t *sh = &c->shards[h & (NVMTL_FSC_SHARDS - 1u)];
    os_unfair_lock_lock(&sh->lock);
    bool found = (shard_find_locked(sh, rec_type, key, h) != NULL);
    os_unfair_lock_unlock(&sh->lock);
    return found;
}

bool nvmtl_fsc_get(nvmtl_fsc_t *c, uint32_t rec_type, const uint8_t key[32],
                   nvmtl_fsc_slice_t *out_slice) {
    if (out_slice) memset(out_slice, 0, sizeof(*out_slice));
    if (!c || !key || !out_slice || rec_type == NVMTL_FSC_REC_ANY) return false;

    uint64_t h = hash_typed_key(rec_type, key);
    fsc_shard_t *sh = &c->shards[h & (NVMTL_FSC_SHARDS - 1u)];

    uint8_t          tier        = 0u;
    uint64_t         data_offset = 0u;
    uint32_t         payload_len = 0u;
    uint32_t         payload_crc = 0u;
    nvmtl_fsc_buf_t *buf         = NULL;

    os_unfair_lock_lock(&sh->lock);
    fsc_slot_t *sl = shard_find_locked(sh, rec_type, key, h);
    if (sl) {
        tier        = sl->tier;
        data_offset = sl->data_offset;
        payload_len = sl->payload_len;
        payload_crc = sl->payload_crc32c;
        if (tier == TIER_PENDING) {
            buf = sl->pending_buf;
            buf_retain(buf);
        } else if (tier == TIER_RO) {
            buf = c->ro_map;
            buf_retain(buf);
        } else if (tier == TIER_RW) {
            os_unfair_lock_lock(&c->rw_map_lock);
            buf = c->rw_map;
            buf_retain(buf);
            os_unfair_lock_unlock(&c->rw_map_lock);
        }
    }
    os_unfair_lock_unlock(&sh->lock);

    if (!buf) {
        atomic_fetch_add_explicit(&c->misses, 1u, memory_order_relaxed);
        return false;
    }

    if (tier == TIER_PENDING) {
        out_slice->data     = buf->base;
        out_slice->size     = buf->len;
        out_slice->rec_type = rec_type;
        out_slice->flags    = NVMTL_FSC_SLICE_FROM_PENDING;
        out_slice->_priv    = buf;
        atomic_fetch_add_explicit(&c->hits_pending, 1u, memory_order_relaxed);
        return true;
    }

    /* Validate bounds, 64B record header, and full payload CRC32C outside all locks */
    bool ok = false;
    const uint8_t *payload_ptr = NULL;
    if (data_offset <= buf->len &&
        sizeof(nvmtl_fsc_rec_hdr_t) + (uint64_t)payload_len <= buf->len - data_offset) {
        const uint8_t *base = (const uint8_t *)buf->base;
        nvmtl_fsc_rec_hdr_t rhdr;
        memcpy(&rhdr, base + data_offset, sizeof(rhdr));
        if (rec_hdr_validate(&rhdr, rec_type, key, (uint64_t)payload_len, true, payload_crc)) {
            payload_ptr = base + data_offset + sizeof(rhdr);
            uint32_t actual_crc = nvmtl_fsc_crc32c(0u, payload_ptr, payload_len);
            if (actual_crc == rhdr.payload_crc32c) {
                ok = true;
            }
        }
    }

    if (!ok) {
        buf_release(buf);
        atomic_fetch_add_explicit(&c->corrupt_rejected, 1u, memory_order_relaxed);
        atomic_fetch_add_explicit(&c->misses, 1u, memory_order_relaxed);

        /* Evict corrupted slot so subsequent reads don't repeat corruption checks */
        os_unfair_lock_lock(&sh->lock);
        fsc_slot_t *ev = shard_find_locked(sh, rec_type, key, h);
        if (ev && ev->tier == tier && ev->data_offset == data_offset) {
            ev->state = SLOT_TOMBSTONE;
            sh->count--;
            sh->tombstones++;
        }
        os_unfair_lock_unlock(&sh->lock);
        return false;
    }

    out_slice->data     = payload_ptr;
    out_slice->size     = payload_len;
    out_slice->rec_type = rec_type;
    out_slice->flags    = (tier == TIER_RO) ? NVMTL_FSC_SLICE_FROM_RO : NVMTL_FSC_SLICE_FROM_RW;
    out_slice->_priv    = buf;

    if (tier == TIER_RO) {
        atomic_fetch_add_explicit(&c->hits_ro, 1u, memory_order_relaxed);
    } else {
        atomic_fetch_add_explicit(&c->hits_rw, 1u, memory_order_relaxed);
    }
    return true;
}

bool nvmtl_fsc_get_visit(nvmtl_fsc_t *c, uint32_t rec_type, const uint8_t key[32],
                         nvmtl_fsc_visit_fn visitor, void *user_ctx,
                         int *out_visitor_rc) {
    if (!visitor) return false;
    nvmtl_fsc_slice_t sl;
    if (!nvmtl_fsc_get(c, rec_type, key, &sl)) return false;
    int rc = visitor(sl.data, sl.size, sl.rec_type, sl.flags, user_ctx);
    nvmtl_fsc_release(&sl);
    if (out_visitor_rc) *out_visitor_rc = rc;
    return true;
}

bool nvmtl_fsc_get_copy(nvmtl_fsc_t *c, uint32_t rec_type, const uint8_t key[32],
                        void **out_buf, size_t *out_size, uint32_t *out_flags) {
    if (out_buf)   *out_buf   = NULL;
    if (out_size)  *out_size  = 0u;
    if (out_flags) *out_flags = 0u;
    if (!out_buf) return false;

    nvmtl_fsc_slice_t sl;
    if (!nvmtl_fsc_get(c, rec_type, key, &sl)) return false;

    void *copy = malloc(sl.size ? sl.size : 1u);
    if (!copy) {
        nvmtl_fsc_release(&sl);
        return false;
    }
    if (sl.size > 0u) {
        memcpy(copy, sl.data, sl.size);
    }
    *out_buf = copy;
    if (out_size)  *out_size  = sl.size;
    if (out_flags) *out_flags = sl.flags;
    nvmtl_fsc_release(&sl);
    return true;
}

int nvmtl_fsc_put(nvmtl_fsc_t *c, uint32_t rec_type, const uint8_t key[32],
                  const void *data, size_t size, uint32_t flags) {
    if (!c || !key || rec_type == NVMTL_FSC_REC_ANY) return NVMTL_FSC_ERR_INVAL;
    if (size > 0u && !data) return NVMTL_FSC_ERR_INVAL;
    if (size > NVMTL_FSC_MAX_RECORD_BYTES) return NVMTL_FSC_ERR_CAP;
    fsc_handle_fork_if_needed(c);

    bool replace = (flags & NVMTL_FSC_PUT_REPLACE) != 0u;
    bool sync_wr = ((flags & NVMTL_FSC_PUT_SYNC) != 0u) ||
                   ((c->open_flags & NVMTL_FSC_OPEN_SYNC_WRITES) != 0u);

    if (!c->rw_available) {
        const uint64_t cur_ram = atomic_load_explicit(&c->pending_ram_bytes, memory_order_relaxed);
        if (size > NVMTL_FSC_RAM_PENDING_MAX_BYTES || cur_ram > NVMTL_FSC_RAM_PENDING_MAX_BYTES - size) {
            atomic_fetch_add_explicit(&c->puts_dropped_cap, 1u, memory_order_relaxed);
            return NVMTL_FSC_ERR_CAP;
        }
    }

    uint32_t crc = nvmtl_fsc_crc32c(0u, data, size);
    nvmtl_fsc_buf_t *pbuf = buf_new_heap(data, size);
    if (!pbuf) return NVMTL_FSC_ERR_NOMEM;

    uint64_t h = hash_typed_key(rec_type, key);
    fsc_shard_t *sh = &c->shards[h & (NVMTL_FSC_SHARDS - 1u)];
    nvmtl_fsc_buf_t *old_pending = NULL;

    os_unfair_lock_lock(&sh->lock);
    bool existed = false;
    fsc_slot_t *sl = shard_find_or_insert_locked(sh, rec_type, key, h, &existed);
    if (!sl) {
        os_unfair_lock_unlock(&sh->lock);
        buf_release(pbuf);
        return NVMTL_FSC_ERR_NOMEM;
    }
    if (existed && !replace) {
        os_unfair_lock_unlock(&sh->lock);
        buf_release(pbuf);
        atomic_fetch_add_explicit(&c->puts_deduped, 1u, memory_order_relaxed);
        return NVMTL_FSC_OK;
    }

    uint64_t seq = atomic_fetch_add_explicit(&c->next_put_seq, 1u, memory_order_relaxed);
    if (existed && (sl->tier == TIER_RO || sl->tier == TIER_RW)) {
        sl->prev_tier   = sl->tier;
        sl->prev_offset = sl->data_offset;
        sl->prev_len    = sl->payload_len;
        sl->prev_crc32c = sl->payload_crc32c;
    } else if (!existed) {
        sl->prev_tier = 0u;
    }
    old_pending        = sl->pending_buf;
    sl->tier           = TIER_PENDING;
    sl->data_offset    = 0u;
    sl->payload_len    = (uint32_t)size;
    sl->payload_crc32c = crc;
    sl->pending_buf    = pbuf; /* shard owns 1 ref */
    sl->put_seq        = seq;
    buf_retain(pbuf); /* extra ref for persistence path */
    os_unfair_lock_unlock(&sh->lock);

    if (!c->rw_available) {
        const uint64_t old_len = old_pending ? (uint64_t)old_pending->len : 0u;
        atomic_fetch_add_explicit(&c->pending_ram_bytes, (uint64_t)size, memory_order_relaxed);
        if (old_len) {
            uint64_t cur = atomic_load_explicit(&c->pending_ram_bytes, memory_order_relaxed);
            while (cur >= old_len && !atomic_compare_exchange_weak_explicit(&c->pending_ram_bytes, &cur, cur - old_len,
                                                                            memory_order_relaxed, memory_order_relaxed)) {}
        }
    }
    buf_release(old_pending);
    atomic_fetch_add_explicit(&c->puts_accepted, 1u, memory_order_relaxed);

    if (!c->rw_available) {
        /* RAM-only / RO-only mode: record stays live in TIER_PENDING until unload/close */
        buf_release(pbuf);
        return NVMTL_FSC_OK;
    }

    if (sync_wr) {
        int rc = persist_record_to_rw(c, rec_type, key, pbuf->base, pbuf->len, crc, seq);
        buf_release(pbuf);
        return rc;
    }

    /* Enqueue onto background append thread */
    write_req_t *req = (write_req_t *)malloc(sizeof(*req));
    if (!req) {
        int rc = persist_record_to_rw(c, rec_type, key, pbuf->base, pbuf->len, crc, seq);
        buf_release(pbuf);
        return rc;
    }
    req->next           = NULL;
    req->rec_type       = rec_type;
    memcpy(req->key, key, 32u);
    req->payload_crc32c = crc;
    req->put_seq        = seq;
    req->buf            = pbuf; /* transfer ref to queue */

    pthread_mutex_lock(&c->q_mu);
    /* Backpressure if queue exceeds 64 MiB: fall back to sync persist */
    if (c->q_bytes + size > NVMTL_FSC_QUEUE_MAX_BYTES) {
        pthread_mutex_unlock(&c->q_mu);
        int rc = persist_record_to_rw(c, rec_type, key, req->buf->base, req->buf->len, crc, seq);
        buf_release(req->buf);
        free(req);
        return rc;
    }
    if (!c->q_thread_started && !c->q_stop) {
        if (pthread_create(&c->q_thread, NULL, bg_writer_main, c) == 0) {
            c->q_thread_started = true;
        } else {
            pthread_mutex_unlock(&c->q_mu);
            int rc = persist_record_to_rw(c, rec_type, key, req->buf->base, req->buf->len, crc, seq);
            buf_release(req->buf);
            free(req);
            return rc;
        }
    }
    if (c->q_tail) {
        c->q_tail->next = req;
    } else {
        c->q_head = req;
    }
    c->q_tail = req;
    c->q_count++;
    c->q_bytes += size;
    pthread_cond_signal(&c->q_cv);
    pthread_mutex_unlock(&c->q_mu);
    return NVMTL_FSC_OK;
}

void nvmtl_fsc_get_stats(nvmtl_fsc_t *c, nvmtl_fsc_stats_t *out_stats) {
    if (!out_stats) return;
    memset(out_stats, 0, sizeof(*out_stats));
    if (!c) return;

    out_stats->hits_ro          = atomic_load_explicit(&c->hits_ro, memory_order_relaxed);
    out_stats->hits_rw          = atomic_load_explicit(&c->hits_rw, memory_order_relaxed);
    out_stats->hits_pending     = atomic_load_explicit(&c->hits_pending, memory_order_relaxed);
    out_stats->misses           = atomic_load_explicit(&c->misses, memory_order_relaxed);
    out_stats->puts_accepted    = atomic_load_explicit(&c->puts_accepted, memory_order_relaxed);
    out_stats->puts_deduped     = atomic_load_explicit(&c->puts_deduped, memory_order_relaxed);
    out_stats->puts_dropped_cap = atomic_load_explicit(&c->puts_dropped_cap, memory_order_relaxed);
    out_stats->corrupt_rejected = atomic_load_explicit(&c->corrupt_rejected, memory_order_relaxed);

    out_stats->bytes_ro       = c->ro_bytes;
    out_stats->entry_count_ro = c->ro_entries;
    out_stats->ro_available   = c->ro_available ? 1u : 0u;

    pthread_mutex_lock(&c->rw_io_lock);
    out_stats->bytes_rw       = c->rw_available ? c->rw_data_tail : 0u;
    out_stats->entry_count_rw = c->rw_entries;
    out_stats->rw_slot_index  = c->rw_slot_index;
    out_stats->rw_available   = c->rw_available ? 1u : 0u;
    pthread_mutex_unlock(&c->rw_io_lock);

    uint64_t total_entries = 0u;
    for (uint32_t i = 0; i < NVMTL_FSC_SHARDS; i++) {
        os_unfair_lock_lock(&c->shards[i].lock);
        total_entries += c->shards[i].count;
        os_unfair_lock_unlock(&c->shards[i].lock);
    }
    out_stats->entry_count = total_entries;

    pthread_mutex_lock(&c->q_mu);
    out_stats->pending_writes = c->q_count + (c->q_writer_busy ? 1u : 0u);
    pthread_mutex_unlock(&c->q_mu);
}

size_t nvmtl_fsc_copy_keys(nvmtl_fsc_t *c, uint32_t rec_type,
                           uint8_t (*out_keys)[32], size_t max_keys) {
    if (!c) return 0u;
    size_t total = 0u;
    for (uint32_t i = 0; i < NVMTL_FSC_SHARDS; i++) {
        fsc_shard_t *sh = &c->shards[i];
        os_unfair_lock_lock(&sh->lock);
        for (uint32_t j = 0; j < sh->cap; j++) {
            const fsc_slot_t *sl = &sh->slots[j];
            if (sl->state != SLOT_OCCUPIED) continue;
            if (rec_type != NVMTL_FSC_REC_ANY && sl->rec_type != rec_type) continue;
            if (out_keys && total < max_keys) {
                memcpy(out_keys[total], sl->key, 32u);
            }
            total++;
        }
        os_unfair_lock_unlock(&sh->lock);
    }
    return total;
}

const char *nvmtl_fsc_rw_data_path(const nvmtl_fsc_t *c) {
    return (c && c->rw_available) ? c->rw_data_path : "";
}

const char *nvmtl_fsc_rw_list_path(const nvmtl_fsc_t *c) {
    return (c && c->rw_available) ? c->rw_list_path : "";
}

const char *nvmtl_fsc_ro_data_path(const nvmtl_fsc_t *c) {
    return (c && c->ro_available) ? c->ro_data_path : "";
}

const char *nvmtl_fsc_ro_list_path(const nvmtl_fsc_t *c) {
    return (c && c->ro_available) ? c->ro_list_path : "";
}

nvmtl_fsc_inflight_t *nvmtl_fsc_inflight_table(nvmtl_fsc_t *c) {
    return c ? c->inflight : NULL;
}

/* ============================================================================
 * Standalone Monolithic Archive Builder & Mmap Reader (nvmtl_fsc_archive_t)
 * ============================================================================ */

typedef struct arc_slot {
    uint8_t          state;
    uint8_t          from_map; /* 1 = offset in arc->file_map, 0 = heap_buf */
    uint16_t         pad;
    uint32_t         rec_type;
    uint8_t          key[32];
    uint64_t         data_offset;
    uint32_t         payload_len;
    uint32_t         payload_crc32c;
    nvmtl_fsc_buf_t *heap_buf;
} arc_slot_t;

struct nvmtl_fsc_archive {
    os_unfair_lock   lock;
    uint8_t          version_key[32];
    uint32_t         flags;
    nvmtl_fsc_buf_t *file_map;
    arc_slot_t      *slots;
    uint32_t         cap;
    uint32_t         count;
};

static bool arc_rehash_locked(nvmtl_fsc_archive_t *a, uint32_t new_cap) {
    arc_slot_t *ns = (arc_slot_t *)calloc(new_cap, sizeof(arc_slot_t));
    if (!ns) return false;
    uint32_t mask = new_cap - 1u;
    for (uint32_t i = 0; i < a->cap; i++) {
        if (a->slots[i].state != SLOT_OCCUPIED) continue;
        uint64_t h = hash_typed_key(a->slots[i].rec_type, a->slots[i].key);
        uint32_t idx = (uint32_t)(h & mask);
        while (ns[idx].state == SLOT_OCCUPIED) {
            idx = (idx + 1u) & mask;
        }
        ns[idx] = a->slots[i];
    }
    free(a->slots);
    a->slots = ns;
    a->cap   = new_cap;
    return true;
}

static arc_slot_t *arc_find_locked(const nvmtl_fsc_archive_t *a, uint32_t rec_type,
                                   const uint8_t key[32]) {
    if (!a->slots || a->cap == 0u) return NULL;
    uint64_t h    = hash_typed_key(rec_type, key);
    uint32_t mask = a->cap - 1u;
    uint32_t idx  = (uint32_t)(h & mask);
    for (uint32_t probe = 0; probe < a->cap; probe++) {
        arc_slot_t *sl = &a->slots[idx];
        if (sl->state == SLOT_EMPTY) return NULL;
        if (sl->state == SLOT_OCCUPIED &&
            sl->rec_type == rec_type &&
            memcmp(sl->key, key, 32u) == 0) {
            return sl;
        }
        idx = (idx + 1u) & mask;
    }
    return NULL;
}

static arc_slot_t *arc_upsert_locked(nvmtl_fsc_archive_t *a, uint32_t rec_type,
                                     const uint8_t key[32], bool *out_existed) {
    if ((a->count + 1u) * 10u >= a->cap * 7u) {
        uint32_t new_cap = a->cap ? (a->cap * 2u) : 64u;
        if (!arc_rehash_locked(a, new_cap)) {
            if (out_existed) *out_existed = false;
            return NULL;
        }
    }
    uint64_t h    = hash_typed_key(rec_type, key);
    uint32_t mask = a->cap - 1u;
    uint32_t idx  = (uint32_t)(h & mask);
    for (uint32_t probe = 0; probe < a->cap; probe++) {
        arc_slot_t *sl = &a->slots[idx];
        if (sl->state == SLOT_EMPTY) {
            sl->state    = SLOT_OCCUPIED;
            sl->rec_type = rec_type;
            memcpy(sl->key, key, 32u);
            a->count++;
            if (out_existed) *out_existed = false;
            return sl;
        }
        if (sl->rec_type == rec_type && memcmp(sl->key, key, 32u) == 0) {
            if (out_existed) *out_existed = true;
            return sl;
        }
        idx = (idx + 1u) & mask;
    }
    if (out_existed) *out_existed = false;
    return NULL;
}

int nvmtl_fsc_archive_probe_file(const char *path,
                                 const uint8_t expected_version_key[32],
                                 nvmtl_fsc_probe_info_t *out_info) {
    if (out_info) memset(out_info, 0, sizeof(*out_info));
    if (!path || !path[0]) return NVMTL_FSC_ERR_INVAL;

    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return (errno == ENOENT) ? NVMTL_FSC_ERR_NOTFOUND : NVMTL_FSC_ERR_IO;

    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
        close(fd);
        return NVMTL_FSC_ERR_IO;
    }

    if (out_info) out_info->file_size = (uint64_t)st.st_size;
    if (st.st_size < (off_t)sizeof(nvmtl_fsc_data_hdr_t)) {
        close(fd);
        return NVMTL_FSC_ERR_MAGIC;
    }

    nvmtl_fsc_data_hdr_t dhdr;
    if (pread_full(fd, &dhdr, sizeof(dhdr), 0) != (ssize_t)sizeof(dhdr)) {
        close(fd);
        return NVMTL_FSC_ERR_IO;
    }
    close(fd);

    bool is_ours = (dhdr.magic == NVMTL_FSC_DATA_MAGIC &&
                    dhdr.schema_ver == NVMTL_FSC_SCHEMA_VERSION);
    bool ver_ok  = is_ours && (!expected_version_key ||
                               memcmp(dhdr.version_key, expected_version_key, 32u) == 0);

    if (out_info) {
        out_info->magic            = dhdr.magic;
        out_info->schema_ver       = dhdr.schema_ver;
        memcpy(out_info->version_key, dhdr.version_key, 32u);
        out_info->is_nvmtl_archive = is_ours;
        out_info->version_matches  = ver_ok;
    }
    if (!is_ours) return NVMTL_FSC_ERR_MAGIC;
    if (!ver_ok)  return NVMTL_FSC_ERR_VERSION;
    return NVMTL_FSC_OK;
}

nvmtl_fsc_archive_t *nvmtl_fsc_archive_create(const uint8_t version_key[32]) {
    nvmtl_fsc_archive_t *a = (nvmtl_fsc_archive_t *)calloc(1u, sizeof(*a));
    if (!a) return NULL;
    a->lock = OS_UNFAIR_LOCK_INIT;
    if (version_key) {
        memcpy(a->version_key, version_key, 32u);
    }
    a->slots = (arc_slot_t *)calloc(64u, sizeof(arc_slot_t));
    if (!a->slots) {
        free(a);
        return NULL;
    }
    a->cap = 64u;
    return a;
}

nvmtl_fsc_archive_t *nvmtl_fsc_archive_open_file(
    const char *path,
    const uint8_t expected_version_key[32],
    uint32_t flags,
    int *out_err) {
    if (out_err) *out_err = NVMTL_FSC_OK;
    if (!path || !path[0]) {
        if (out_err) *out_err = NVMTL_FSC_ERR_INVAL;
        return NULL;
    }

    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        if (out_err) *out_err = (errno == ENOENT) ? NVMTL_FSC_ERR_NOTFOUND : NVMTL_FSC_ERR_IO;
        return NULL;
    }

    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
        close(fd);
        if (out_err) *out_err = NVMTL_FSC_ERR_IO;
        return NULL;
    }
    if (st.st_size < (off_t)sizeof(nvmtl_fsc_data_hdr_t)) {
        close(fd);
        if (out_err) *out_err = NVMTL_FSC_ERR_MAGIC;
        return NULL;
    }

    /* O(1) 64-byte header check BEFORE mmap (rejects 104.7 MB foreign Apple archives instantly) */
    nvmtl_fsc_data_hdr_t dhdr;
    if (pread_full(fd, &dhdr, sizeof(dhdr), 0) != (ssize_t)sizeof(dhdr)) {
        close(fd);
        if (out_err) *out_err = NVMTL_FSC_ERR_IO;
        return NULL;
    }
    if (dhdr.magic != NVMTL_FSC_DATA_MAGIC || dhdr.schema_ver != NVMTL_FSC_SCHEMA_VERSION) {
        close(fd);
        if (out_err) *out_err = NVMTL_FSC_ERR_MAGIC;
        return NULL;
    }
    if (expected_version_key &&
        !(flags & NVMTL_FSC_ARC_IGNORE_VERSION) &&
        memcmp(dhdr.version_key, expected_version_key, 32u) != 0) {
        close(fd);
        if (out_err) *out_err = NVMTL_FSC_ERR_VERSION;
        return NULL;
    }

    nvmtl_fsc_buf_t *map = buf_new_mmap(fd, (size_t)st.st_size);
    close(fd);
    if (!map) {
        if (out_err) *out_err = NVMTL_FSC_ERR_IO;
        return NULL;
    }

    nvmtl_fsc_archive_t *a = nvmtl_fsc_archive_create(dhdr.version_key);
    if (!a) {
        buf_release(map);
        if (out_err) *out_err = NVMTL_FSC_ERR_NOMEM;
        return NULL;
    }
    a->flags    = flags;
    a->file_map = map;

    /* Index all valid 64B-aligned records in the single-file archive */
    const uint8_t *base = (const uint8_t *)map->base;
    uint64_t off = sizeof(nvmtl_fsc_data_hdr_t);
    while (off + sizeof(nvmtl_fsc_rec_hdr_t) <= (uint64_t)map->len) {
        nvmtl_fsc_rec_hdr_t rhdr;
        memcpy(&rhdr, base + off, sizeof(rhdr));
        if (!rec_hdr_validate(&rhdr, NVMTL_FSC_REC_ANY, NULL, UINT64_MAX, false, 0u)) {
            break; /* Stop cleanly at corrupt/zero tail */
        }
        uint64_t rec_total = align_up_u64(sizeof(rhdr) + rhdr.payload_len, NVMTL_FSC_ALIGN);
        if (rec_total > (uint64_t)map->len - off) {
            break;
        }
        bool existed = false;
        arc_slot_t *sl = arc_upsert_locked(a, rhdr.rec_type, rhdr.key, &existed);
        if (!sl) {
            nvmtl_fsc_archive_destroy(a);
            if (out_err) *out_err = NVMTL_FSC_ERR_NOMEM;
            return NULL;
        }
        if (sl->heap_buf) {
            buf_release(sl->heap_buf);
            sl->heap_buf = NULL;
        }
        sl->from_map       = 1u;
        sl->data_offset    = off;
        sl->payload_len    = (uint32_t)rhdr.payload_len;
        sl->payload_crc32c = rhdr.payload_crc32c;

        off += rec_total;
    }

    return a;
}

void nvmtl_fsc_archive_destroy(nvmtl_fsc_archive_t *arc) {
    if (!arc) return;
    if (arc->slots) {
        for (uint32_t i = 0; i < arc->cap; i++) {
            if (arc->slots[i].state == SLOT_OCCUPIED && arc->slots[i].heap_buf) {
                buf_release(arc->slots[i].heap_buf);
            }
        }
        free(arc->slots);
    }
    buf_release(arc->file_map);
    free(arc);
}

int nvmtl_fsc_archive_put(nvmtl_fsc_archive_t *arc, uint32_t rec_type,
                          const uint8_t key[32], const void *data, size_t size) {
    if (!arc || !key || rec_type == NVMTL_FSC_REC_ANY) return NVMTL_FSC_ERR_INVAL;
    if (arc->flags & NVMTL_FSC_ARC_READ_ONLY) return NVMTL_FSC_ERR_READONLY;
    if (size > 0u && !data) return NVMTL_FSC_ERR_INVAL;
    if (size > NVMTL_FSC_MAX_RECORD_BYTES) return NVMTL_FSC_ERR_CAP;

    uint32_t crc = nvmtl_fsc_crc32c(0u, data, size);
    nvmtl_fsc_buf_t *hbuf = buf_new_heap(data, size);
    if (!hbuf) return NVMTL_FSC_ERR_NOMEM;

    os_unfair_lock_lock(&arc->lock);
    bool existed = false;
    arc_slot_t *sl = arc_upsert_locked(arc, rec_type, key, &existed);
    if (!sl) {
        os_unfair_lock_unlock(&arc->lock);
        buf_release(hbuf);
        return NVMTL_FSC_ERR_NOMEM;
    }
    nvmtl_fsc_buf_t *old = sl->heap_buf;
    sl->from_map       = 0u;
    sl->data_offset    = 0u;
    sl->payload_len    = (uint32_t)size;
    sl->payload_crc32c = crc;
    sl->heap_buf       = hbuf;
    os_unfair_lock_unlock(&arc->lock);

    buf_release(old);
    return NVMTL_FSC_OK;
}

bool nvmtl_fsc_archive_get(nvmtl_fsc_archive_t *arc, uint32_t rec_type,
                           const uint8_t key[32], nvmtl_fsc_slice_t *out_slice) {
    if (out_slice) memset(out_slice, 0, sizeof(*out_slice));
    if (!arc || !key || !out_slice || rec_type == NVMTL_FSC_REC_ANY) return false;

    uint8_t          from_map    = 0u;
    uint64_t         data_offset = 0u;
    uint32_t         payload_len = 0u;
    uint32_t         payload_crc = 0u;
    nvmtl_fsc_buf_t *buf         = NULL;

    os_unfair_lock_lock(&arc->lock);
    arc_slot_t *sl = arc_find_locked(arc, rec_type, key);
    if (sl) {
        from_map    = sl->from_map;
        data_offset = sl->data_offset;
        payload_len = sl->payload_len;
        payload_crc = sl->payload_crc32c;
        buf         = from_map ? arc->file_map : sl->heap_buf;
        buf_retain(buf);
    }
    os_unfair_lock_unlock(&arc->lock);

    if (!buf) return false;

    if (!from_map) {
        out_slice->data     = buf->base;
        out_slice->size     = buf->len;
        out_slice->rec_type = rec_type;
        out_slice->flags    = NVMTL_FSC_SLICE_FROM_ARCHIVE;
        out_slice->_priv    = buf;
        return true;
    }

    if (data_offset > buf->len ||
        sizeof(nvmtl_fsc_rec_hdr_t) + (uint64_t)payload_len > buf->len - data_offset) {
        buf_release(buf);
        return false;
    }

    const uint8_t *base = (const uint8_t *)buf->base;
    nvmtl_fsc_rec_hdr_t rhdr;
    memcpy(&rhdr, base + data_offset, sizeof(rhdr));
    if (!rec_hdr_validate(&rhdr, rec_type, key, (uint64_t)payload_len, true, payload_crc)) {
        buf_release(buf);
        return false;
    }
    const uint8_t *payload_ptr = base + data_offset + sizeof(rhdr);
    if (nvmtl_fsc_crc32c(0u, payload_ptr, payload_len) != rhdr.payload_crc32c) {
        buf_release(buf);
        return false;
    }

    out_slice->data     = payload_ptr;
    out_slice->size     = payload_len;
    out_slice->rec_type = rec_type;
    out_slice->flags    = NVMTL_FSC_SLICE_FROM_ARCHIVE;
    out_slice->_priv    = buf;
    return true;
}

bool nvmtl_fsc_archive_contains(nvmtl_fsc_archive_t *arc, uint32_t rec_type,
                                const uint8_t key[32]) {
    if (!arc || !key || rec_type == NVMTL_FSC_REC_ANY) return false;
    os_unfair_lock_lock(&arc->lock);
    bool ok = (arc_find_locked(arc, rec_type, key) != NULL);
    os_unfair_lock_unlock(&arc->lock);
    return ok;
}

size_t nvmtl_fsc_archive_count(const nvmtl_fsc_archive_t *arc) {
    if (!arc) return 0u;
    nvmtl_fsc_archive_t *m = (nvmtl_fsc_archive_t *)arc;
    os_unfair_lock_lock(&m->lock);
    size_t n = m->count;
    os_unfair_lock_unlock(&m->lock);
    return n;
}

size_t nvmtl_fsc_archive_copy_keys(const nvmtl_fsc_archive_t *arc,
                                   uint32_t rec_type,
                                   uint8_t (*out_keys)[32], size_t max_keys) {
    if (!arc) return 0u;
    nvmtl_fsc_archive_t *m = (nvmtl_fsc_archive_t *)arc;
    size_t total = 0u;
    os_unfair_lock_lock(&m->lock);
    for (uint32_t i = 0; i < m->cap; i++) {
        const arc_slot_t *sl = &m->slots[i];
        if (sl->state != SLOT_OCCUPIED) continue;
        if (rec_type != NVMTL_FSC_REC_ANY && sl->rec_type != rec_type) continue;
        if (out_keys && total < max_keys) {
            memcpy(out_keys[total], sl->key, 32u);
        }
        total++;
    }
    os_unfair_lock_unlock(&m->lock);
    return total;
}

static int write_record_stream(int dfd, uint64_t *io_data_off,
                               uint32_t rec_type, const uint8_t key[32],
                               const void *payload, size_t payload_len,
                               uint32_t payload_crc32c,
                               nvmtl_fsc_list_entry_t *out_lent) {
    uint64_t rec_off = *io_data_off;
    nvmtl_fsc_rec_hdr_t rhdr;
    memset(&rhdr, 0, sizeof(rhdr));
    rhdr.magic          = NVMTL_FSC_REC_MAGIC;
    rhdr.rec_type       = rec_type;
    memcpy(rhdr.key, key, 32u);
    rhdr.payload_len    = (uint64_t)payload_len;
    rhdr.payload_crc32c = payload_crc32c;
    rhdr.hdr_crc32c     = rec_hdr_compute_crc(&rhdr);

    if (write_full(dfd, &rhdr, sizeof(rhdr)) != 0) return NVMTL_FSC_ERR_IO;
    if (payload_len > 0u && write_full(dfd, payload, payload_len) != 0) return NVMTL_FSC_ERR_IO;

    uint64_t rec_total = align_up_u64(sizeof(rhdr) + (uint64_t)payload_len, NVMTL_FSC_ALIGN);
    uint64_t pad = rec_total - (sizeof(rhdr) + (uint64_t)payload_len);
    if (pad > 0u) {
        uint8_t zeros[NVMTL_FSC_ALIGN] = {0};
        if (write_full(dfd, zeros, (size_t)pad) != 0) return NVMTL_FSC_ERR_IO;
    }

    if (out_lent) {
        memset(out_lent, 0, sizeof(*out_lent));
        out_lent->data_offset    = rec_off;
        out_lent->payload_len    = (uint32_t)payload_len;
        out_lent->rec_type       = rec_type;
        memcpy(out_lent->key, key, 32u);
        out_lent->payload_crc32c = payload_crc32c;
    }
    *io_data_off = rec_off + rec_total;
    return NVMTL_FSC_OK;
}

static pthread_mutex_t g_arc_save_mu = PTHREAD_MUTEX_INITIALIZER;

/* Open and exclusively flock a .tmp file without O_TRUNC before locking, verifying
 * the locked inode still matches the directory entry, then truncate cleanly.
 * Caller keeps fd open (holding flock) until AFTER rename() completes. */
static int open_locked_tmp_trunc(const char *tmp_path, int extra_flags) {
    for (int attempt = 0; attempt < 8; attempt++) {
        int fd = open(tmp_path, extra_flags | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0644);
        if (fd < 0) return -1;
        while (flock(fd, LOCK_EX) != 0) {
            if (errno == EINTR) continue;
            close(fd);
            return -1;
        }
        struct stat fd_st, path_st;
        if (fstat(fd, &fd_st) == 0 && lstat(tmp_path, &path_st) == 0 &&
            S_ISREG(fd_st.st_mode) && fd_st.st_ino == path_st.st_ino && fd_st.st_dev == path_st.st_dev) {
            if (ftruncate(fd, 0) != 0 || lseek(fd, 0, SEEK_SET) != 0) {
                close(fd);
                return -1;
            }
            return fd;
        }
        close(fd); /* Path was renamed/unlinked while waiting for flock; retry */
    }
    return -1;
}

int nvmtl_fsc_archive_save_file(const nvmtl_fsc_archive_t *arc, const char *path) {
    if (!arc || !path || !path[0]) return NVMTL_FSC_ERR_INVAL;

    char tmp_path[NVMTL_FSC_PATH_MAX];
    if (snprintf(tmp_path, sizeof(tmp_path), "%s.tmp", path) >= (int)sizeof(tmp_path)) {
        return NVMTL_FSC_ERR_INVAL;
    }

    pthread_mutex_lock(&g_arc_save_mu);
    int fd = open_locked_tmp_trunc(tmp_path, O_WRONLY);
    if (fd < 0) {
        pthread_mutex_unlock(&g_arc_save_mu);
        return NVMTL_FSC_ERR_IO;
    }

    nvmtl_fsc_data_hdr_t dhdr;
    memset(&dhdr, 0, sizeof(dhdr));
    dhdr.magic      = NVMTL_FSC_DATA_MAGIC;
    dhdr.schema_ver = NVMTL_FSC_SCHEMA_VERSION;
    memcpy(dhdr.version_key, arc->version_key, 32u);

    if (write_full(fd, &dhdr, sizeof(dhdr)) != 0) {
        unlink(tmp_path);
        close(fd);
        pthread_mutex_unlock(&g_arc_save_mu);
        return NVMTL_FSC_ERR_IO;
    }

    uint64_t data_off = sizeof(dhdr);
    int rc = NVMTL_FSC_OK;
    nvmtl_fsc_archive_t *m = (nvmtl_fsc_archive_t *)arc;

    os_unfair_lock_lock(&m->lock);
    for (uint32_t i = 0; i < m->cap && rc == NVMTL_FSC_OK; i++) {
        const arc_slot_t *sl = &m->slots[i];
        if (sl->state != SLOT_OCCUPIED) continue;
        const void *ptr = NULL;
        if (sl->from_map) {
            if (!m->file_map ||
                sl->data_offset + sizeof(nvmtl_fsc_rec_hdr_t) + sl->payload_len > m->file_map->len) {
                continue;
            }
            ptr = (const uint8_t *)m->file_map->base + sl->data_offset + sizeof(nvmtl_fsc_rec_hdr_t);
        } else {
            ptr = sl->heap_buf ? sl->heap_buf->base : NULL;
        }
        rc = write_record_stream(fd, &data_off, sl->rec_type, sl->key,
                                 ptr, sl->payload_len, sl->payload_crc32c, NULL);
    }
    os_unfair_lock_unlock(&m->lock);

    safe_sync_fd_or_map(fd, NULL, 0u);
    if (rc != NVMTL_FSC_OK) {
        unlink(tmp_path);
        close(fd);
        pthread_mutex_unlock(&g_arc_save_mu);
        return rc;
    }
    if (rename(tmp_path, path) != 0) {
        unlink(tmp_path);
        close(fd);
        pthread_mutex_unlock(&g_arc_save_mu);
        return NVMTL_FSC_ERR_IO;
    }
    if (close(fd) != 0) {
        pthread_mutex_unlock(&g_arc_save_mu);
        return NVMTL_FSC_ERR_IO;
    }
    pthread_mutex_unlock(&g_arc_save_mu);
    return NVMTL_FSC_OK;
}

int nvmtl_fsc_archive_export_pair(const nvmtl_fsc_archive_t *arc,
                                  const char *dir, const char *basename) {
    if (!arc || !dir || !dir[0] || !basename || !basename[0]) return NVMTL_FSC_ERR_INVAL;
    if (!ensure_dir_no_symlink(dir)) return NVMTL_FSC_ERR_IO;

    char dpath[NVMTL_FSC_PATH_MAX], lpath[NVMTL_FSC_PATH_MAX];
    char dtmp[NVMTL_FSC_PATH_MAX],  ltmp[NVMTL_FSC_PATH_MAX];
    if (snprintf(dpath, sizeof(dpath), "%s/%s.data", dir, basename) >= (int)sizeof(dpath) ||
        snprintf(lpath, sizeof(lpath), "%s/%s.list", dir, basename) >= (int)sizeof(lpath) ||
        snprintf(dtmp,  sizeof(dtmp),  "%s.tmp", dpath) >= (int)sizeof(dtmp) ||
        snprintf(ltmp,  sizeof(ltmp),  "%s.tmp", lpath) >= (int)sizeof(ltmp)) {
        return NVMTL_FSC_ERR_INVAL;
    }

    pthread_mutex_lock(&g_arc_save_mu);
    int dfd = open_locked_tmp_trunc(dtmp, O_WRONLY);
    if (dfd < 0) {
        pthread_mutex_unlock(&g_arc_save_mu);
        return NVMTL_FSC_ERR_IO;
    }
    int lfd = open_locked_tmp_trunc(ltmp, O_RDWR);
    if (lfd < 0) {
        unlink(dtmp);
        close(dfd);
        pthread_mutex_unlock(&g_arc_save_mu);
        return NVMTL_FSC_ERR_IO;
    }

    nvmtl_fsc_data_hdr_t dhdr;
    nvmtl_fsc_list_hdr_t lhdr;
    memset(&dhdr, 0, sizeof(dhdr));
    memset(&lhdr, 0, sizeof(lhdr));
    dhdr.magic      = NVMTL_FSC_DATA_MAGIC;
    dhdr.schema_ver = NVMTL_FSC_SCHEMA_VERSION;
    memcpy(dhdr.version_key, arc->version_key, 32u);
    lhdr.magic      = NVMTL_FSC_LIST_MAGIC;
    lhdr.schema_ver = NVMTL_FSC_SCHEMA_VERSION;
    memcpy(lhdr.version_key, arc->version_key, 32u);

    int rc = NVMTL_FSC_OK;
    if (write_full(dfd, &dhdr, sizeof(dhdr)) != 0 ||
        write_full(lfd, &lhdr, sizeof(lhdr)) != 0) {
        rc = NVMTL_FSC_ERR_IO;
    }

    uint64_t data_off = sizeof(dhdr);
    uint64_t count = 0u;
    nvmtl_fsc_archive_t *m = (nvmtl_fsc_archive_t *)arc;

    os_unfair_lock_lock(&m->lock);
    for (uint32_t i = 0; i < m->cap && rc == NVMTL_FSC_OK; i++) {
        const arc_slot_t *sl = &m->slots[i];
        if (sl->state != SLOT_OCCUPIED) continue;
        const void *ptr = NULL;
        if (sl->from_map) {
            if (!m->file_map ||
                sl->data_offset + sizeof(nvmtl_fsc_rec_hdr_t) + sl->payload_len > m->file_map->len) {
                continue;
            }
            ptr = (const uint8_t *)m->file_map->base + sl->data_offset + sizeof(nvmtl_fsc_rec_hdr_t);
        } else {
            ptr = sl->heap_buf ? sl->heap_buf->base : NULL;
        }
        nvmtl_fsc_list_entry_t lent;
        rc = write_record_stream(dfd, &data_off, sl->rec_type, sl->key,
                                 ptr, sl->payload_len, sl->payload_crc32c, &lent);
        if (rc == NVMTL_FSC_OK) {
            if (write_full(lfd, &lent, sizeof(lent)) != 0) {
                rc = NVMTL_FSC_ERR_IO;
            } else {
                count++;
            }
        }
    }
    os_unfair_lock_unlock(&m->lock);

    if (rc == NVMTL_FSC_OK) {
        lhdr.entry_count      = count;
        lhdr.data_valid_bytes = data_off;
        if (pwrite_full(lfd, &lhdr, sizeof(lhdr), 0) != 0) rc = NVMTL_FSC_ERR_IO;
    }

    safe_sync_fd_or_map(dfd, NULL, 0u);
    safe_sync_fd_or_map(lfd, NULL, 0u);

    if (rc != NVMTL_FSC_OK) {
        unlink(dtmp);
        unlink(ltmp);
        close(dfd);
        close(lfd);
        pthread_mutex_unlock(&g_arc_save_mu);
        return rc;
    }
    if (rename(dtmp, dpath) != 0) {
        unlink(dtmp);
        unlink(ltmp);
        close(dfd);
        close(lfd);
        pthread_mutex_unlock(&g_arc_save_mu);
        return NVMTL_FSC_ERR_IO;
    }
    if (rename(ltmp, lpath) != 0) {
        /* dtmp was already renamed to dpath; NEVER unlink dtmp here (could belong to another writer). */
        unlink(ltmp);
        close(dfd);
        close(lfd);
        pthread_mutex_unlock(&g_arc_save_mu);
        return NVMTL_FSC_ERR_IO;
    }
    int c1 = close(dfd), c2 = close(lfd);
    pthread_mutex_unlock(&g_arc_save_mu);
    if (c1 != 0 || c2 != 0) return NVMTL_FSC_ERR_IO;
    return NVMTL_FSC_OK;
}

int nvmtl_fsc_export_ro_pair(nvmtl_fsc_t *c, const char *dir, const char *basename) {
    if (!c || !dir || !dir[0] || !basename || !basename[0]) return NVMTL_FSC_ERR_INVAL;
    (void)nvmtl_fsc_flush(c);

    nvmtl_fsc_archive_t *arc = nvmtl_fsc_archive_create(c->version_key);
    if (!arc) return NVMTL_FSC_ERR_NOMEM;

    int rc = NVMTL_FSC_OK;
    for (uint32_t i = 0; i < NVMTL_FSC_SHARDS && rc == NVMTL_FSC_OK; i++) {
        fsc_shard_t *sh = &c->shards[i];

        /* Snapshot (rec_type, key) pairs under shard lock, then read verified slices lock-free */
        os_unfair_lock_lock(&sh->lock);
        uint32_t n = sh->count;
        uint32_t *types = NULL;
        uint8_t (*keys)[32] = NULL;
        uint32_t k = 0u;
        if (n > 0u) {
            types = (uint32_t *)malloc(n * sizeof(uint32_t));
            keys  = (uint8_t (*)[32])malloc(n * 32u);
            if (types && keys) {
                for (uint32_t j = 0; j < sh->cap && k < n; j++) {
                    if (sh->slots[j].state == SLOT_OCCUPIED) {
                        types[k] = sh->slots[j].rec_type;
                        memcpy(keys[k], sh->slots[j].key, 32u);
                        k++;
                    }
                }
            } else {
                rc = NVMTL_FSC_ERR_NOMEM;
            }
        }
        os_unfair_lock_unlock(&sh->lock);

        for (uint32_t idx = 0; idx < k && rc == NVMTL_FSC_OK; idx++) {
            nvmtl_fsc_slice_t sl;
            if (nvmtl_fsc_get(c, types[idx], keys[idx], &sl)) {
                rc = nvmtl_fsc_archive_put(arc, sl.rec_type, keys[idx], sl.data, sl.size);
                nvmtl_fsc_release(&sl);
            }
        }
        free(types);
        free(keys);
    }

    if (rc == NVMTL_FSC_OK) {
        rc = nvmtl_fsc_archive_export_pair(arc, dir, basename);
    }
    nvmtl_fsc_archive_destroy(arc);
    return rc;
}

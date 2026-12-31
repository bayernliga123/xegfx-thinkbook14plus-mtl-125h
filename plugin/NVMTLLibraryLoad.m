/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

#include <xlocale.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <dirent.h>
#import "NVMTLObjects.h"
#include <dlfcn.h>
#include <stdatomic.h>
#include <spawn.h>
#include <sys/wait.h>
#include <signal.h>
#include <errno.h>
#include <fcntl.h>
#include <time.h>
#include <pthread.h>
#include <os/lock.h>   // <wtl>
#include "nvmtl_cache_file.h"
#include "nvmtl_fc_spec_gate.h"
#include "nvmtl_air_simplify.h"
#include "nvmtl_fscache.h"
#include <mach-o/loader.h>
extern char **environ;

void nvlog(const char *fmt, ...);

#import <CommonCrypto/CommonDigest.h>
#define NVMTL_AIR_OPT   "/Library/GPUBundles/nvmtl/air-opt"
#include <unistd.h>
static inline const char *nvmtl_pick_ll(const char *staged, const char *dev) {
    return access(staged, R_OK) == 0 ? staged : dev;
}
#ifndef NVMTL_XLATE_LIB
#define NVMTL_XLATE_LIB nvmtl_pick_ll("/Library/GPUBundles/nvmtl/libnvmtl_translate.dylib", \
                                      "/Library/GPUBundles/nvmtl/libnvmtl_translate.dylib")
#endif

typedef int (*nvmtl_translate_fn)(const char *ll, const char *stage, uint8_t **out, size_t *out_len, char *err, size_t err_len);
typedef int (*nvmtl_fc_fn)(const char *ll, const char *stage, const uint32_t *idx, const uint32_t *sizes,
                           const uint8_t *const *payloads, size_t n, uint8_t **out, size_t *out_len, char *err, size_t err_len);
typedef int (*nvmtl_refl_fn)(const char *ll, const char *stage, uint8_t **out, size_t *out_len, char *err, size_t err_len);
typedef int (*nvmtl_refl_fc_fn)(const char *ll, const char *stage,
                                const uint32_t *idx, const uint32_t *sizes, const uint8_t **payloads, size_t n,
                                uint8_t **out, size_t *out_len, char *err, size_t err_len);
typedef void (*nvmtl_free_fn)(uint8_t *p, size_t len);

typedef int (*nvmtl_lower_fn)(const uint8_t *, size_t, uint8_t **, size_t *, char *, size_t);
static nvmtl_lower_fn xlate_lower;
typedef int (*nvmtl_lower_ex_fn)(const uint8_t *, size_t, uint32_t, uint8_t **, size_t *, uint32_t *, char *, size_t);
static nvmtl_lower_ex_fn xlate_lower_ex;
typedef int (*nvmtl_rebase_storage16_align_fn)(const uint8_t *, size_t, uint32_t, uint8_t **, size_t *, uint32_t *);
static nvmtl_rebase_storage16_align_fn xlate_rebase_storage16_align;
typedef int (*nvmtl_to_uniform_fn)(const uint8_t *, size_t, uint8_t **, size_t *, char *, size_t);
static nvmtl_to_uniform_fn xlate_to_uniform;   /* the table of an unlowered module moved to a Uniform block */
static nvmtl_translate_fn xlate;
static nvmtl_air_mode gAirMode;
static nvmtl_air_stop xl_stop_after;
static char gXlateTag[96] = "untagged";
static NSString *nvmtl_spvcache_dir(void);

int nvmtl_fscache_active(void) {
    static int active = -1;
    if (active < 0) {
        const char *leg = getenv("NVMTL_LEGACY_CACHE");
        const char *off = getenv("NVMTL_FSCACHE");
        active = !((leg && leg[0] == '1') || (off && off[0] == '0'));
    }
    return active;
}

static BOOL nvmtl_extract_macho_uuid_mem(const uint8_t *buf, size_t len, uint8_t out[16]) {
    if (!buf || len < sizeof(struct mach_header_64)) return NO;
    const struct mach_header_64 *mh = (const struct mach_header_64 *)buf;
    if (mh->magic != MH_MAGIC_64) return NO;
    size_t off = sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < mh->ncmds && off + sizeof(struct load_command) <= len; i++) {
        const struct load_command *lc = (const struct load_command *)(buf + off);
        if (lc->cmdsize < sizeof(struct load_command) || off + lc->cmdsize > len) break;
        if (lc->cmd == LC_UUID && lc->cmdsize >= sizeof(struct uuid_command)) {
            const struct uuid_command *uc = (const struct uuid_command *)lc;
            memcpy(out, uc->uuid, 16);
            return YES;
        }
        off += lc->cmdsize;
    }
    return NO;
}

static BOOL nvmtl_extract_macho_uuid_file(const char *path, uint8_t out[16]) {
    if (!path || !*path) return NO;
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NO;
    uint8_t hdr[16384];
    ssize_t n = pread(fd, hdr, sizeof hdr, 0);
    close(fd);
    if (n < (ssize_t)sizeof(struct mach_header_64)) return NO;
    return nvmtl_extract_macho_uuid_mem(hdr, (size_t)n, out);
}

static const char *nvmtl_xlate_path(void) {
    static char xpath[PATH_MAX];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *env = getenv("NVMTL_XLATE_LIB");
        if (env && *env && access(env, R_OK) == 0) {
            strlcpy(xpath, env, sizeof xpath);
            return;
        }
        Dl_info info;
        if (dladdr((const void *)&nvmtl_xlate_path, &info) && info.dli_fname) {
            NSString *bundled = [[@(info.dli_fname) stringByDeletingLastPathComponent]
                                    stringByAppendingPathComponent:@"libnvmtl_translate.dylib"];
            if (bundled && access(bundled.fileSystemRepresentation, R_OK) == 0) {
                strlcpy(xpath, bundled.fileSystemRepresentation, sizeof xpath);
                return;
            }
        }
        strlcpy(xpath, NVMTL_XLATE_LIB, sizeof xpath);
    });
    return xpath;
}

static void nvmtl_translator_cache_tag(const char *path, char *tag, size_t capacity);
static const char *nvmtl_xlate_tag(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *xpath = nvmtl_xlate_path();
        if (nvmtl_fscache_active()) {
            uint8_t uuid[16] = {0};
            if (nvmtl_extract_macho_uuid_file(xpath, uuid)) {
                snprintf(gXlateTag, sizeof gXlateTag,
                         "uuid-%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x",
                         uuid[0], uuid[1], uuid[2], uuid[3], uuid[4], uuid[5], uuid[6], uuid[7],
                         uuid[8], uuid[9], uuid[10], uuid[11], uuid[12], uuid[13], uuid[14], uuid[15]);
            } else {
                struct stat st;
                if (xpath && stat(xpath, &st) == 0) {
                    snprintf(gXlateTag, sizeof gXlateTag, "st-%llx-%llx",
                             (unsigned long long)st.st_size, (unsigned long long)st.st_mtimespec.tv_sec);
                } else {
                    strlcpy(gXlateTag, "nouuid", sizeof gXlateTag);
                }
            }
        } else {
            nvmtl_translator_cache_tag(xpath, gXlateTag, sizeof gXlateTag);
            strlcat(gXlateTag, "-h2", sizeof gXlateTag);   // file cache predating extended set 2 lacks the driver UUID
        }
        if (!getenv("NVMTL_NO_AIR_UNROLL")) strlcat(gXlateTag, "-u2", sizeof gXlateTag);
        gAirMode = nvmtl_air_mode_for(getenv("NVMTL_AIR_SIMPLIFY"));
        if (gAirMode == NVMTL_AIR_OFF) strlcat(gXlateTag, "-s0", sizeof gXlateTag);
        if (gAirMode == NVMTL_AIR_ALWAYS) strlcat(gXlateTag, "-sa", sizeof gXlateTag);
    });
    return gXlateTag;
}

void nvmtl_fsc_version_key(uint8_t out[32]) {
    static uint8_t cached[32];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        char drvTag[64] = "nvmtl-r60";
        Dl_info di;
        if (dladdr((const void *)&nvmtl_fsc_version_key, &di) && di.dli_fbase) {
            uint8_t du[16] = {0};
            if (nvmtl_extract_macho_uuid_mem((const uint8_t *)di.dli_fbase, 65536, du)) {
                snprintf(drvTag, sizeof drvTag,
                         "r60-%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x",
                         du[0], du[1], du[2], du[3], du[4], du[5], du[6], du[7],
                         du[8], du[9], du[10], du[11], du[12], du[13], du[14], du[15]);
            }
        }
        if (nvmtl_vk_pci_device_id() == 0) (void)nvmtl_vk_init();
        uint8_t mesaUuid[16] = {0};
        nvmtl_vk_mesa_uuid(mesaUuid);
        uint32_t pciId = nvmtl_vk_pci_device_id();
        nvmtl_fsc_compute_version_key(cached, NVMTL_FSC_SCHEMA_VERSION,
                                      drvTag, nvmtl_xlate_tag(), mesaUuid, pciId);
    });
    if (out) memcpy(out, cached, 32);
}

static nvmtl_fsc_t *g_nvmtl_fsc;
static _Atomic(nvmtl_fsc_t *) g_nvmtl_fsc_pub;
static dispatch_once_t g_nvmtl_fsc_once;
static void nvmtl_fsc_atexit_flush(void) {
    nvmtl_fsc_t *f = atomic_load_explicit(&g_nvmtl_fsc_pub, memory_order_acquire);
    if (f) (void)nvmtl_fsc_flush(f);
}
nvmtl_fsc_t *nvmtl_fsc_global_if_init(void) {
    return atomic_load_explicit(&g_nvmtl_fsc_pub, memory_order_acquire);
}
nvmtl_fsc_t *nvmtl_fsc_global(void) {
    if (!nvmtl_fscache_active()) return NULL;
    dispatch_once(&g_nvmtl_fsc_once, ^{
        nvmtl_fsc_config_t cfg;
        memset(&cfg, 0, sizeof cfg);
        nvmtl_fsc_version_key(cfg.version_key);
        const char *rwEnv = getenv("NVMTL_FSCACHE_RW_DIR");
        if (rwEnv && *rwEnv) cfg.rw_dir = rwEnv;
        const char *roEnv = getenv("NVMTL_SYSTEM_CACHE_DIR");
        if (roEnv && *roEnv) cfg.ro_dir = roEnv;
        cfg.subdir_tag = "nvmtl_v1";
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        if (bid.length) cfg.bundle_id = bid.UTF8String;
        const char *roOnly = getenv("MTL_SHADER_CACHE_READ_ONLY");
        if (roOnly && roOnly[0] == '1') cfg.flags |= NVMTL_FSC_OPEN_READ_ONLY;
        g_nvmtl_fsc = nvmtl_fsc_open(&cfg);
        atomic_store_explicit(&g_nvmtl_fsc_pub, g_nvmtl_fsc, memory_order_release);
        if (g_nvmtl_fsc) {
            atexit(nvmtl_fsc_atexit_flush);
            nvmtl_rcp_kick();
            nvlog("fscache: UP ro=%s rw=%s",
                  nvmtl_fsc_ro_data_path(g_nvmtl_fsc),
                  nvmtl_fsc_rw_data_path(g_nvmtl_fsc));
        }
    });
    return g_nvmtl_fsc;
}

__attribute__((visibility("default")))
int nvmtl_fsc_runtime_flush(void) {
    nvmtl_fsc_t *fsc = nvmtl_fsc_global();
    return fsc ? nvmtl_fsc_flush(fsc) : NVMTL_FSC_ERR_NOTFOUND;
}

__attribute__((visibility("default")))
int nvmtl_fsc_runtime_stats(nvmtl_fsc_stats_t *out) {
    if (!out) return NVMTL_FSC_ERR_INVAL;
    memset(out, 0, sizeof *out);
    nvmtl_fsc_t *fsc = nvmtl_fsc_global();
    if (!fsc) return NVMTL_FSC_ERR_NOTFOUND;
    nvmtl_fsc_get_stats(fsc, out);
    return NVMTL_FSC_OK;
}

__attribute__((visibility("default")))
int nvmtl_fsc_runtime_export_ro_pair(const char *dir, const char *basename) {
    nvmtl_fsc_t *fsc = nvmtl_fsc_global();
    if (!fsc) return NVMTL_FSC_ERR_NOTFOUND;
    return nvmtl_fsc_export_ro_pair(fsc, dir, basename);
}
static void nvmtl_translator_cache_tag(const char *path, char *tag, size_t capacity) {
    struct stat st;
    const BOOL hasStat = (path && stat(path, &st) == 0);
    NSString *cacheDir = nvmtl_spvcache_dir();
    NSString *tagPath = cacheDir ? [cacheDir stringByAppendingPathComponent:@".xlate-tag"] : nil;
    if (hasStat && tagPath) {
        size_t rawLen = 0; nvmtl_cf_status stCf = NVMTL_CF_MISSING;
        uint8_t *raw = nvmtl_cf_read(tagPath.fileSystemRepresentation, &rawLen, &stCf);
        if (raw && stCf == NVMTL_CF_OK) {
            const int matched = nvmtl_xlate_tag_rec_match(
                raw, rawLen,
                (uint64_t)st.st_dev, (uint64_t)st.st_ino, (uint64_t)st.st_size,
                (int64_t)st.st_mtimespec.tv_sec, (int64_t)st.st_mtimespec.tv_nsec,
                tag, capacity);
            free(raw);
            if (matched) return;
        } else {
            free(raw);
        }
    }
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    struct stat fst;
    const BOOL hasFstat = (fd >= 0 && fstat(fd, &fst) == 0);
    CC_SHA256_CTX context; CC_SHA256_Init(&context);
    BOOL complete = fd >= 0; uint8_t buffer[65536];
    if (fd >= 0) {
        for (;;) {
            ssize_t n = read(fd, buffer, sizeof buffer);
            if (n > 0) { CC_SHA256_Update(&context, buffer, (CC_LONG)n); continue; }
            if (n == 0) break;
            if (errno == EINTR) continue;
            complete = NO; break;
        }
        close(fd);
    }
    if (complete) {
        uint8_t digest[CC_SHA256_DIGEST_LENGTH]; CC_SHA256_Final(digest, &context);
        char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
        for (size_t i = 0; i < sizeof digest; ++i) snprintf(hex + 2*i, 3, "%02x", digest[i]);
        snprintf(tag, capacity, "sha256-%s", hex);
        if (hasFstat && tagPath && nvmtl_xlate_tag_str_valid(tag, capacity)) {
            nvmtl_xlate_tag_rec rec;
            memset(&rec, 0, sizeof rec);
            rec.magic[0] = 'X'; rec.magic[1] = 'L'; rec.magic[2] = 'T'; rec.magic[3] = '1';
            rec.version = 1u;
            rec.dev = (uint64_t)fst.st_dev;
            rec.ino = (uint64_t)fst.st_ino;
            rec.size = (uint64_t)fst.st_size;
            rec.mtime_sec = (int64_t)fst.st_mtimespec.tv_sec;
            rec.mtime_nsec = (int64_t)fst.st_mtimespec.tv_nsec;
            memcpy(rec.tag, tag, 72u);
            (void)nvmtl_cf_write_latched(tagPath.fileSystemRepresentation, &rec, sizeof rec,
                                         nvmtl_is_sandboxed(), nvmtl_cf_process_sync_latch());
        }
    } else {
        snprintf(tag, capacity, "private-%d-%llx", getpid(),
                 (unsigned long long)clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW));
        nvlog("translator cache: content read failed; using process-private identity");
    }
}
typedef int (*nvmtl_sampler_fn)(const char *, const char *, const char *, uint8_t **, size_t *, char *, size_t);
static nvmtl_sampler_fn xlate_sampler;
typedef void (*nvmtl_tglen_fn)(const uint32_t *, uint32_t);
static nvmtl_tglen_fn xlate_tglen;
static nvmtl_fc_fn xlate_fc;
typedef int (*nvmtl_spec_fn)(const char *ll, const char *stage, uint8_t **out, size_t *out_len,
                             uint8_t **table, size_t *table_len, char *err, size_t err_len);
typedef int (*nvmtl_spec_apply_fn)(const uint8_t *spv, size_t spv_len, const uint8_t *table, size_t table_len,
                                   const uint32_t *idx, const uint32_t *sizes, const uint8_t *const *payloads, size_t n,
                                   uint8_t **out, size_t *out_len, char *err, size_t err_len);
static nvmtl_spec_fn xlate_spec;
static nvmtl_spec_apply_fn xlate_spec_apply;
static nvmtl_refl_fn xlate_refl;
static nvmtl_refl_fc_fn xlate_refl_fc;
static nvmtl_free_fn xlate_free;
typedef int (*nvmtl_vrefs_fn)(const char *, uint8_t **, size_t *, char *, size_t);
typedef int (*nvmtl_link_fn)(const char *, const char *, const char *const *, const char *const *, size_t, uint8_t **, size_t *, char *, size_t);
static nvmtl_vrefs_fn xlate_vrefs;
static nvmtl_link_fn xlate_link;
typedef int (*nvmtl_link_rt_fn)(const char *, const char *, const char *const *, const char *const *, size_t,
                                const char *const *, const char *const *, size_t, uint8_t **, size_t *, char *, size_t);
static nvmtl_link_rt_fn xlate_link_rt;
typedef int (*nvmtl_link_ext_fn)(const char *, const char *const *, size_t, uint8_t **, size_t *, char *, size_t);
static nvmtl_link_ext_fn xlate_link_ext;
typedef int (*nvmtl_lower_mesh_fn)(const char *, const char *, uint8_t **, size_t *, uint8_t **, size_t *, uint32_t *, char *, size_t);
static nvmtl_lower_mesh_fn xlate_lower_mesh;
typedef int (*nvmtl_lower_mesh2_fn)(const char *, const char *, const char *, const char *, uint32_t, uint32_t,
    uint8_t **, size_t *, uint8_t **, size_t *, uint8_t **, size_t *, uint32_t *, char *, size_t);
static nvmtl_lower_mesh2_fn xlate_lower_mesh2;
static char kNVMTLTableFns;

// The translator has process-wide caps. Keep ordinary translation heap-free,
// and publish bit 5 before translating AIR with indirect texture arguments.
// Readers may translate concurrently, but set_caps cannot race any of them.
static void (*xlate_setcaps)(uint32_t);
static pthread_rwlock_t xlate_caps_lock = PTHREAD_RWLOCK_INITIALIZER;
static _Atomic int xlate_heap_decided;
static void nvmtl_air_caps(const char *air)
{
    if (atomic_load(&xlate_heap_decided) || !air || !strstr(air, "air.indirect") || !strstr(air, "texture")) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        uint32_t caps = nvmtl_vk_storage_formatless_caps(1);
        pthread_rwlock_wrlock(&xlate_caps_lock);
        if (xlate_setcaps && (caps & 32u)) xlate_setcaps(caps);
        atomic_store(&xlate_heap_decided, 1);
        pthread_rwlock_unlock(&xlate_caps_lock);
    });
}
#define NVMTL_AIR_CALL(air, call) ({ \
    nvmtl_air_caps(air); \
    int guard_ = !atomic_load(&xlate_heap_decided); \
    if (guard_) pthread_rwlock_rdlock(&xlate_caps_lock); \
    int rc_ = (call); \
    if (guard_) pthread_rwlock_unlock(&xlate_caps_lock); \
    rc_; \
})

static int nvmtl_xlate_ready(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *xpath = nvmtl_xlate_path();
        (void)nvmtl_xlate_tag();
        void *h = dlopen(xpath, RTLD_NOW | RTLD_LOCAL);
        if (!h) { nvlog("translate: dlopen(%s): %s", xpath, dlerror()); return; }
        xlate = (nvmtl_translate_fn)dlsym(h, "nvmtl_translate");
        // An install or a roll-back can replace the file under a running app, after the cache key was made from it. The other
        // release lays out tables and push constants differently, and its shaders would be stored under this one's key.
        Dl_info di; uint8_t u[16]; char hex[40];
        if (xlate && !strncmp(gXlateTag, "uuid-", 5) && dladdr((const void *)xlate, &di) && nvmtl_extract_macho_uuid_mem(di.dli_fbase, 65536, u)) {
            for (int i = 0; i < 16; i++) snprintf(hex + 2 * i, 3, "%02x", u[i]);
            if (strncmp(gXlateTag + 5, hex, 32)) {
                xlate = NULL;
                nvlog("translate: FAILED - %s was replaced while this app runs; new shaders need a restart of the app", xpath); return;
            }
        }
        { char tid[1200];
          nvlog("translate: opened %s (cache tag %s)%s", nvmtl_image_ident((const void *)xlate, tid, sizeof tid), gXlateTag,
                xlate ? "" : " - it has NO nvmtl_translate"); }
        xlate_lower = (nvmtl_lower_fn)dlsym(h, "nvmtl_lower_buffer_addresses");
        xlate_lower_ex = (nvmtl_lower_ex_fn)dlsym(h, "nvmtl_lower_buffer_addresses_ex");
        xlate_rebase_storage16_align = (nvmtl_rebase_storage16_align_fn)dlsym(h, "nvmtl_rebase_storage16_align");
        xlate_to_uniform = (nvmtl_to_uniform_fn)dlsym(h, "nvmtl_table_to_uniform");
        if (!xlate_to_uniform) nvlog("translate: no nvmtl_table_to_uniform in this translator - a module that address lowering refuses is refused outright while the table is Uniform");
        xlate_free = (nvmtl_free_fn)dlsym(h, "nvmtl_translate_free");
        xlate_sampler = (nvmtl_sampler_fn)dlsym(h, "nvmtl_translate_samplers");
        xlate_tglen = (nvmtl_tglen_fn)dlsym(h, "nvmtl_translate_set_threadgroup_lengths");
        if (!xlate_tglen) nvlog("translate: no nvmtl_translate_set_threadgroup_lengths in this translator — dynamic threadgroup memory stays unsized (MPS convolutions read zeros)");
        xlate_fc = (nvmtl_fc_fn)dlsym(h, "nvmtl_translate_fc");
        xl_stop_after = (nvmtl_air_stop)dlsym(h, "nvmtl_translate_stop_after");
        xlate_spec = (nvmtl_spec_fn)dlsym(h, "nvmtl_translate_spec");
        xlate_spec_apply = (nvmtl_spec_apply_fn)dlsym(h, "nvmtl_spec_apply");
        xlate_vrefs = (nvmtl_vrefs_fn)dlsym(h, "nvmtl_visible_refs");
        xlate_link = (nvmtl_link_fn)dlsym(h, "nvmtl_link_visible");
        xlate_link_rt = (nvmtl_link_rt_fn)dlsym(h, "nvmtl_link_runtime");
        if (!xlate_link_rt) nvlog("translate: no nvmtl_link_runtime in this translator - visible function tables cannot be linked");
        xlate_link_ext = (nvmtl_link_ext_fn)dlsym(h, "nvmtl_link_externs");
        xlate_lower_mesh = (nvmtl_lower_mesh_fn)dlsym(h, "nvmtl_lower_mesh");
        if (!xlate_lower_mesh) nvlog("translate: no nvmtl_lower_mesh in this translator - mesh pipelines will be refused");
        xlate_lower_mesh2 = (nvmtl_lower_mesh2_fn)dlsym(h, "nvmtl_lower_mesh2");
        if (!xlate_lower_mesh2) nvlog("translate: no nvmtl_lower_mesh2 in this translator - object stages, indirect mesh draws and mesh constants will be refused");
        if (!xlate_link_ext) nvlog("translate: no nvmtl_link_externs in this translator - dynamic-library externs cannot be linked");
        if (!xlate_link) nvlog("translate: no nvmtl_link_visible in this translator — kernels with visible-function references cannot be linked");
        xlate_refl = (nvmtl_refl_fn)dlsym(h, "nvmtl_reflect");
        xlate_refl_fc = (nvmtl_refl_fc_fn)dlsym(h, "nvmtl_reflect_fc");
        xlate_setcaps = (void (*)(uint32_t))dlsym(h, "nvmtl_translate_set_caps");
        if (xlate_setcaps) {
            uint32_t caps = nvmtl_vk_storage_formatless_caps(0);
            xlate_setcaps(caps);
            if (caps & 32u) atomic_store(&xlate_heap_decided, 1);
        } else nvlog("translate: no nvmtl_translate_set_caps in this translator — written textures stay R32f-declared (one channel)");
        if (!xlate) { nvlog("translate: no nvmtl_translate symbol"); return; }
        nvlog("translate: in-process AIR->SPIR-V library loaded");
    });
    return xlate != NULL;
}

#ifndef NVMTL_AIRCACHE_DIR
#define NVMTL_AIRCACHE_DIR "/Library/GPUBundles/nvmtl/aircache"
#endif

static _Atomic unsigned long gAirHit, gAirMiss, gAirStored;

static BOOL nvmtl_dir_writable(NSString *d);

static NSString *nvmtl_safe_progname(void) {
    const char *raw = getprogname();
    char out[128];
    size_t w = 0;
    if (raw) {
        for (size_t i = 0; raw[i] && w + 1 < sizeof(out); i++) {
            unsigned char c = (unsigned char)raw[i];
            if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-') {
                out[w++] = (char)c;
            } else {
                out[w++] = '_';
            }
        }
    }
    out[w] = '\0';
    if (w == 0 || !strcmp(out, ".") || !strcmp(out, "..")) return @"nvmtl_proc";
    return @(out);
}

static NSString *nvmtl_aircache_dir(void) {
    static NSString *dir; static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *e = getenv("NVMTL_AIRCACHE");
        if (e) { dir = @(e); return; }
        /* Keep /Library/GPUBundles/nvmtl/aircache read-only even for root processes so it
         * never grows without bound; it remains consulted as a read-only tier via
         * nvmtl_aircache_global_read_path(). */
        NSArray *c = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
        NSString *base = c.count ? c[0] : NSTemporaryDirectory();
        NSString *cand = [base stringByAppendingPathComponent:@"nvmtl/aircache"];
        if (nvmtl_dir_writable(cand)) { dir = cand; return; }
        char ucd[PATH_MAX];
        const size_t n = confstr(_CS_DARWIN_USER_CACHE_DIR, ucd, sizeof ucd);
        NSString *own = (n > 0 && n <= sizeof ucd) ? [[@(ucd) stringByAppendingPathComponent:nvmtl_safe_progname()] stringByAppendingPathComponent:@"nvmtl/aircache"] : nil;
        if (nvmtl_dir_writable(own)) { dir = own; return; }
        NSString *alt = (n > 0 && n <= sizeof ucd) ? [@(ucd) stringByAppendingPathComponent:@"nvmtl/aircache"] : nil;
        if (nvmtl_dir_writable(alt)) { dir = alt; return; }
        NSString *tmpCand = [NSTemporaryDirectory() stringByAppendingPathComponent:@"nvmtl/aircache"];
        if (nvmtl_dir_writable(tmpCand)) { dir = tmpCand; return; }
        NSString *tiCand = [NSTemporaryDirectory() stringByAppendingPathComponent:@"TemporaryItems/nvmtl/aircache"];
        if (nvmtl_dir_writable(tiCand)) { dir = tiCand; return; }
        dir = nil;
    });
    return dir;
}
static _Atomic unsigned long gSpvHit, gSpvMiss, gSpvStored;
static _Atomic unsigned long gFcHit, gFcMiss, gFcStored;
// <wtl>
static _Atomic unsigned long gFcMemoHit, gFcLookups;

// Cache files are written, and their last-use time touched, on one serial utility queue. These ran on the caller's
// thread: WindowServer's coreanimation.pipelines thread translates shaders on first use and paid an fsync (the atomic
// write) for each one while a window drag waited on it (upstream nullmoth/nvidia-macos-driver#370). Reads stay on the
// caller, and so does every memo fill, so a process never reads or translates the same thing twice. NVMTL_CACHE_SYNC_IO=1
// (or nvrm610.conf) runs the work on the caller again, for an A/B.
static int nvmtl_cache_sync_io(void) {
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_CACHE_SYNC_IO"); on = (e && *e && *e != '0') ? 1 : 0; }
    return on;
}
static dispatch_queue_t gCacheIoQueue;
// A short-lived process (a tool, a test) can exit with writes still queued; give them up to 2 s to land.
static void nvmtl_cache_io_drain(void) {
    if (!gCacheIoQueue) return;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(gCacheIoQueue, ^{ dispatch_semaphore_signal(done); });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
}
static dispatch_queue_t nvmtl_cache_io_queue(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gCacheIoQueue = dispatch_queue_create("nvmtl.cache-io", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        atexit(nvmtl_cache_io_drain);
        nvlog("cache io: %s", nvmtl_cache_sync_io() ? "synchronous (NVMTL_CACHE_SYNC_IO)" : "cache writes and touches run on nvmtl.cache-io");
    });
    return gCacheIoQueue;
}
static void nvmtl_cache_io(dispatch_block_t work) {
    if (nvmtl_cache_sync_io()) { work(); return; }
    dispatch_async(nvmtl_cache_io_queue(), work);
}
// The touch only keeps the trimmer's age order, so once per file per process is enough; memo hits would otherwise
// queue a block on every lookup.
static void nvmtl_cache_touch(NSString *path) {
    static _Atomic int noTouch;
    if (!path || atomic_load_explicit(&noTouch, memory_order_relaxed)) return;
    static NSMutableSet<NSString *> *touched; static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    NSString *p = [path copy];
    os_unfair_lock_lock(&lock);
    if (!touched) touched = [NSMutableSet set];
    const BOOL first = ![touched containsObject:p];
    if (first) [touched addObject:p];
    os_unfair_lock_unlock(&lock);
    if (first) nvmtl_cache_io(^{
        if (!atomic_load_explicit(&noTouch, memory_order_relaxed) &&
            utimes(p.fileSystemRepresentation, NULL) != 0 && (errno == EPERM || errno == EACCES))
            atomic_store_explicit(&noTouch, 1, memory_order_relaxed);
    });
}
// One line after the first 500 function-constant lookups and every 2000 after: a boot log then shows whether the
// process (WindowServer above all) is translating or reading. Disk hits are the hits the memo did not serve.
static void nvmtl_fc_note_lookup(void) {
    const unsigned long n = atomic_fetch_add(&gFcLookups, 1) + 1;
    if (n != 500 && !(n > 500 && (n - 500) % 2000 == 0)) return;
    const unsigned long hit = gFcHit, memo = gFcMemoHit;
    nvlog("fc cache: %lu lookups: %lu memo hit, %lu disk hit, %lu miss, %lu stored", n, memo, hit > memo ? hit - memo : 0,
          (unsigned long)gFcMiss, (unsigned long)gFcStored);
}
// </wtl>

static _Atomic unsigned long long gSpvAdded;
static _Atomic int gSpvTrimRunning;
static _Atomic int gSpvTrimArmed = 1;
static _Atomic unsigned long long gAirAdded;
static _Atomic int gAirTrimRunning;
static _Atomic int gAirTrimArmed = 1;

typedef struct { long long use; unsigned long long size; } nvmtl_spvent;
static int nvmtl_spvent_older(const void *a, const void *b) {
    long long x = ((const nvmtl_spvent *)a)->use, y = ((const nvmtl_spvent *)b)->use;
    return (x > y) - (x < y);
}

static unsigned long long nvmtl_spvcache_rearm_bytes(void) {
    static unsigned long long rearm; static dispatch_once_t o;
    dispatch_once(&o, ^{
        rearm = 256ull * 1024 * 1024;
        const char *r = getenv("NVMTL_SPVCACHE_REARM_MB");
        if (r) rearm = strtoull(r, NULL, 10) * 1024ull * 1024;
    });
    return rearm;
}

static void nvmtl_dir_trim_now(const char *dirc, const char *label, unsigned long long cap, unsigned long long pct) {
    if (!dirc || !label || !cap) return;
    unsigned long long target = cap / 100 * pct;

    DIR *dh = opendir(dirc);
    if (!dh) { nvlog("%s: trim CANNOT READ %s: %s - cache NOT bounded this process", label, dirc, strerror(errno)); return; }
    size_t room = 4096, n = 0; unsigned long skipped = 0;
    nvmtl_spvent *ents = malloc(room * sizeof *ents);
    unsigned long long total = 0;
    struct dirent *de; char p[PATH_MAX];
    while ((de = readdir(dh))) {
        if (de->d_name[0] == '.' || strstr(de->d_name, ".tmp")) continue;
        if (snprintf(p, sizeof p, "%s/%s", dirc, de->d_name) >= (int)sizeof p) { skipped++; continue; }
        struct stat st;
        if (stat(p, &st) != 0 || !S_ISREG(st.st_mode)) { skipped++; continue; }
        total += (unsigned long long)st.st_size;
        if (!ents) continue;
        if (n == room) {
            nvmtl_spvent *r = realloc(ents, room * 2 * sizeof *ents);
            if (!r) { free(ents); ents = NULL; continue; }
            ents = r; room *= 2;
        }
        ents[n].use = (long long)st.st_mtime; ents[n].size = (unsigned long long)st.st_size; n++;
    }
    closedir(dh);
    if (!ents) { nvlog("%s: trim ABANDONED - out of memory listing %s (%llu MiB counted so far)", label, dirc, total >> 20); return; }

    if (total <= cap) {
        nvlog("%s: %llu.%llu MiB in %lu files (%lu unreadable), under the %llu MiB cap - nothing trimmed",
              label, total >> 20, ((total & 0xFFFFFull) * 10) >> 20, (unsigned long)n, skipped, cap >> 20);
        free(ents); return;
    }
    qsort(ents, n, sizeof *ents, nvmtl_spvent_older);
    unsigned long long need = total - target;
    unsigned long long slack = need + need / 16;
    unsigned long long acc = 0; long long cutoff = ents[0].use; unsigned long plan = 0;
    for (size_t i = 0; i < n; i++) { acc += ents[i].size; cutoff = ents[i].use; plan = (unsigned long)(i + 1); if (acc >= slack) break; }
    free(ents);

    nvlog("%s: %llu.%llu MiB in %lu files (%lu unreadable) over the %llu MiB cap - TRIMMING oldest-use-first to %llu MiB (%llu%%): need %llu.%llu MiB, up to %lu files at last-use <= %lld",
          label, total >> 20, ((total & 0xFFFFFull) * 10) >> 20, (unsigned long)n, skipped, cap >> 20,
          target >> 20, pct, need >> 20, ((need & 0xFFFFFull) * 10) >> 20, plan, cutoff);

    dh = opendir(dirc);
    if (!dh) { nvlog("%s: trim ABANDONED before unlinking - reopen %s: %s - NOTHING was deleted", label, dirc, strerror(errno)); return; }
    unsigned long long freed = 0; unsigned long gone = 0, failed = 0; int last = 0;
    while ((de = readdir(dh))) {
        if (freed >= need) break;
        if (de->d_name[0] == '.' || strstr(de->d_name, ".tmp")) continue;
        if (snprintf(p, sizeof p, "%s/%s", dirc, de->d_name) >= (int)sizeof p) continue;
        struct stat st;
        if (stat(p, &st) != 0 || !S_ISREG(st.st_mode)) continue;
        if ((long long)st.st_mtime > cutoff) continue;
        if (unlink(p) == 0) { freed += (unsigned long long)st.st_size; gone++; }
        else { failed++; last = errno; }
    }
    closedir(dh);
    unsigned long long remain = total > freed ? total - freed : 0;
    nvlog("%s: trimmed %lu files / %llu.%llu MiB of %llu.%llu MiB needed, %lu unlinks failed (%s); %llu.%llu MiB of the walked set remain against a %llu MiB target%s",
          label, gone, freed >> 20, ((freed & 0xFFFFFull) * 10) >> 20,
          need >> 20, ((need & 0xFFFFFull) * 10) >> 20,
          failed, failed ? strerror(last) : "none",
          remain >> 20, ((remain & 0xFFFFFull) * 10) >> 20, target >> 20,
          freed >= need ? "" : " - SHORT, TARGET NOT REACHED");
}

static void nvmtl_spvcache_trim_now(const char *dirc) {
    unsigned long long cap = 2048ull * 1024 * 1024;
    const char *e = getenv("NVMTL_SPVCACHE_MAX_MB");
    if (e) { unsigned long long v = strtoull(e, NULL, 10); if (!v) { nvlog("spvcache: trim disabled by NVMTL_SPVCACHE_MAX_MB=0"); return; } cap = v * 1024ull * 1024; }
    unsigned long long pct = 80;
    { const char *t = getenv("NVMTL_SPVCACHE_TARGET_PCT");
      if (t) { unsigned long long v = strtoull(t, NULL, 10); if (v >= 10 && v <= 99) pct = v; } }
    nvmtl_dir_trim_now(dirc, "spvcache", cap, pct);
}

static void nvmtl_spvcache_trim_async(NSString *dir) {
    unsigned long long rearm = nvmtl_spvcache_rearm_bytes();
    if (!atomic_load_explicit(&gSpvTrimArmed, memory_order_relaxed) &&
        (rearm == 0 || atomic_load_explicit(&gSpvAdded, memory_order_relaxed) < rearm)) return;
    if (atomic_exchange(&gSpvTrimRunning, 1)) return;
    atomic_store(&gSpvTrimArmed, 0);
    atomic_store(&gSpvAdded, 0);
    NSString *dirCopy = [dir copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
      locale_t nvPrevLocale = uselocale(LC_C_LOCALE);
      @try {
        char dirc[PATH_MAX];
        if ([dirCopy getFileSystemRepresentation:dirc maxLength:sizeof dirc]) nvmtl_spvcache_trim_now(dirc);
        else nvlog("spvcache: trim ABANDONED - no fs representation for the cache directory");
      } @catch (NSException *x) {
        nvlog("spvcache: trim ABANDONED for this process - %s: %s (patch_fsrep.py)",
              x.name.UTF8String ?: "?", x.reason.UTF8String ?: "?");
      }
      atomic_store(&gSpvTrimRunning, 0);
      uselocale(nvPrevLocale);
    });
}

static void nvmtl_aircache_trim_async(NSString *dir) {
    if (!dir.length || [dir isEqualToString:@NVMTL_AIRCACHE_DIR]) return;
    char check[PATH_MAX];
    if (![dir getFileSystemRepresentation:check maxLength:sizeof check] || !nvmtl_aircache_dir_allowed_for_trim(check)) return;
    const unsigned long long rearm = 32ull * 1024 * 1024;
    if (!atomic_load_explicit(&gAirTrimArmed, memory_order_relaxed) &&
        atomic_load_explicit(&gAirAdded, memory_order_relaxed) < rearm) return;
    if (atomic_exchange(&gAirTrimRunning, 1)) return;
    atomic_store(&gAirTrimArmed, 0);
    atomic_store(&gAirAdded, 0);
    NSString *dirCopy = [dir copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
      locale_t nvPrevLocale = uselocale(LC_C_LOCALE);
      @try {
        char dirc[PATH_MAX];
        if ([dirCopy getFileSystemRepresentation:dirc maxLength:sizeof dirc] && nvmtl_aircache_dir_allowed_for_trim(dirc)) {
            unsigned long long cap = 256ull * 1024 * 1024;
            const char *e = getenv("NVMTL_AIRCACHE_MAX_MB");
            if (e) {
                unsigned long long v = strtoull(e, NULL, 10);
                if (!v) { nvlog("aircache: trim disabled by NVMTL_AIRCACHE_MAX_MB=0"); cap = 0; }
                else cap = v * 1024ull * 1024;
            }
            if (cap) nvmtl_dir_trim_now(dirc, "aircache", cap, 80);
        }
      } @catch (NSException *x) {
        nvlog("aircache: trim ABANDONED for this process - %s: %s",
              x.name.UTF8String ?: "?", x.reason.UTF8String ?: "?");
      }
      atomic_store(&gAirTrimRunning, 0);
      uselocale(nvPrevLocale);
    });
}

// The SPIR-V cache folder is chosen once, by creating it and writing to it. Sandboxed agents (iconservicesagent) could
// not create the folder beside their AIR cache; every store failed with "folder doesn't exist" and every launch
// translated its shaders again. The process's own temporary folder is always writable inside its sandbox.
static BOOL nvmtl_mkdir_p(const char *path) {
    if (!path || !path[0]) return NO;
    char buf[PATH_MAX];
    const size_t n = strlcpy(buf, path, sizeof buf);
    if (n == 0 || n >= sizeof buf) return NO;
    for (char *p = buf + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            if (mkdir(buf, 0755) != 0 && errno != EEXIST) {
                struct stat st;
                if (stat(buf, &st) != 0 || !S_ISDIR(st.st_mode)) return NO;
            }
            *p = '/';
        }
    }
    if (mkdir(buf, 0755) != 0 && errno != EEXIST) {
        struct stat st;
        if (stat(buf, &st) != 0 || !S_ISDIR(st.st_mode)) return NO;
    }
    return YES;
}
static BOOL nvmtl_dir_writable(NSString *d) {
    if (!d.length) return NO;
    char dirc[PATH_MAX];
    if (![d getFileSystemRepresentation:dirc maxLength:sizeof dirc]) return NO;
    if (!nvmtl_dir_precheck_writable(dirc)) return NO;
    if (!nvmtl_mkdir_p(dirc)) return NO;
    static _Atomic unsigned s_probe_seq;
    const unsigned seq = atomic_fetch_add_explicit(&s_probe_seq, 1u, memory_order_relaxed);
    char probe[PATH_MAX];
    if (snprintf(probe, sizeof probe, "%s/.probe-%d-%u", dirc, getpid(), seq) >= (int)sizeof probe) return NO;
#ifdef __APPLE__
    if (sandbox_check(getpid(), "file-write-data", 1 | 0x40000000, probe) != 0) return NO;
#endif
    int fd = open(probe, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0644);
    if (fd < 0) return NO;
    close(fd);
    (void)unlink(probe);
    return YES;
}
// A cache entry's name carries the build of the translator that made it, so after a driver update none of the older
// entries can ever be found again: they are dead weight, and the first login after an update pays to translate
// everything from scratch while they sit there. The folder is swept once per process, on a background queue, so no
// frame waits for it.
// Measured on one machine: the window server's cache held 2,672 entries from seven translator builds (709 MB together
// with the AIR cache) of which 372 were usable, and the login after an update spent 107 s at 79% CPU in translation
// with nothing on screen. The size cap had never noticed, because the total stayed below it.
// The sweep must not run before the translator has been opened. Until then the build tag is "untagged", nothing would
// match it, and a cache the running driver can use would be deleted.
static void nvmtl_spvcache_drop_stale(const char *dirc) {
    if (!dirc || !strcmp(gXlateTag, "untagged")) {
        nvlog("spvcache: stale-tag sweep SKIPPED - the translator has no cache tag yet; nothing was deleted");
        return;
    }
    char suffix[128];
    snprintf(suffix, sizeof suffix, ".%s.c3.spv", gXlateTag);
    const size_t sn = strlen(suffix);
    DIR *eh = opendir(dirc);
    if (!eh) {
        nvlog("spvcache: stale-tag sweep CANNOT READ %s: %s - entries from older drivers are left in place",
              dirc, strerror(errno));
        return;
    }
    unsigned long gone = 0, kept = 0, failed = 0;
    unsigned long long freed = 0;
    const struct dirent *de;
    while ((de = readdir(eh)) != NULL) {
        const size_t n = strlen(de->d_name);
        if (n < 7 || strcmp(de->d_name + n - 7, ".c3.spv") != 0) continue;   /* not one of ours */
        if (n >= sn && strcmp(de->d_name + n - sn, suffix) == 0) { kept++; continue; }
        char full[1200];
        if (snprintf(full, sizeof full, "%s/%s", dirc, de->d_name) >= (int)sizeof full) continue;
        struct stat st;
        const unsigned long long sz = (stat(full, &st) == 0) ? (unsigned long long)st.st_size : 0;
        if (unlink(full) == 0) { gone++; freed += sz; } else failed++;
    }
    closedir(eh);
    if (gone || failed)
        nvlog("spvcache: dropped %lu entries / %llu MiB left by earlier drivers (%lu match %s, %lu could not be removed)",
              gone, freed >> 20, kept, gXlateTag, failed);
}
static NSString *nvmtl_spvcache_dir(void) {
    static NSString *dir; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *beside = [[nvmtl_aircache_dir() stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"spvcache"];
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:@"nvmtl/spvcache"];
        // <wtl>
        // WindowServer's sandbox allows writes only inside its own named folders (…/C/WindowServer, …/T/WindowServer):
        // both folders above refused it, so it translated every CoreAnimation shader again on each boot (seen on Tahoe).
        NSString *own = nil;
        { char ucd[PATH_MAX]; const size_t n = confstr(_CS_DARWIN_USER_CACHE_DIR, ucd, sizeof ucd);
          if (n > 0 && n <= sizeof ucd) own = [[@(ucd) stringByAppendingPathComponent:nvmtl_safe_progname()] stringByAppendingPathComponent:@"nvmtl/spvcache"]; }
        if (nvmtl_dir_writable(beside)) { dir = beside; nvlog("spvcache: caching in %s", beside.UTF8String); }   // <wtl>
        else if (nvmtl_dir_writable(own)) { dir = own; nvlog("spvcache: %s is not writable here - caching in %s", beside.UTF8String, own.UTF8String); }
        // </wtl>
        else if (nvmtl_dir_writable(tmp)) { dir = tmp; nvlog("spvcache: %s is not writable here - caching in %s", beside.UTF8String, tmp.UTF8String); }
        else {
            NSString *ti = [NSTemporaryDirectory() stringByAppendingPathComponent:@"TemporaryItems/nvmtl/spvcache"];
            if (nvmtl_dir_writable(ti)) { dir = ti; nvlog("spvcache: caching in Chromium/Electron TemporaryItems %s", ti.UTF8String); }
            else nvlog("spvcache: no writable folder in this process (%s, %s) - translated shaders are not cached", beside.UTF8String, tmp.UTF8String);
        }
    });
    return dir;
}
static NSString *nvmtl_mslcache_dir(void) {
    static NSString *dir; static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *env = getenv("NVMTL_MSLCACHE");
        if (env && *env) {
            NSString *ed = @(env);
            if (nvmtl_dir_writable(ed)) { dir = ed; nvlog("mslcache: caching in %s (NVMTL_MSLCACHE)", ed.UTF8String); return; }
        }
        NSString *spv = nvmtl_spvcache_dir();
        if (spv.length) {
            NSString *beside = [[spv stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"mslcache"];
            if (nvmtl_dir_writable(beside)) { dir = beside; nvlog("mslcache: caching in %s", beside.UTF8String); return; }
        }
        char ucd[PATH_MAX] = {0};
        const size_t n = confstr(_CS_DARWIN_USER_CACHE_DIR, ucd, sizeof ucd);
        if (n > 0 && n <= sizeof ucd) {
            NSString *rootCand = [@(ucd) stringByAppendingPathComponent:@"nvmtl/mslcache"];
            if (nvmtl_dir_writable(rootCand)) { dir = rootCand; nvlog("mslcache: caching in %s", rootCand.UTF8String); return; }
            NSString *ownCand = [[@(ucd) stringByAppendingPathComponent:nvmtl_safe_progname()] stringByAppendingPathComponent:@"nvmtl/mslcache"];
            if (nvmtl_dir_writable(ownCand)) { dir = ownCand; nvlog("mslcache: caching in %s", ownCand.UTF8String); return; }
        }
        NSString *tmpCand = [NSTemporaryDirectory() stringByAppendingPathComponent:@"nvmtl/mslcache"];
        if (nvmtl_dir_writable(tmpCand)) { dir = tmpCand; nvlog("mslcache: caching in %s", tmpCand.UTF8String); return; }
        NSString *tiCand = [NSTemporaryDirectory() stringByAppendingPathComponent:@"TemporaryItems/nvmtl/mslcache"];
        if (nvmtl_dir_writable(tiCand)) { dir = tiCand; nvlog("mslcache: caching in %s", tiCand.UTF8String); return; }
        nvlog("mslcache: no writable folder in this process - using in-memory LRU only");
    });
    return dir;
}
static NVMTLMSLCache *g_shared_msl_cache_ptr;
static _Atomic int g_shared_msl_cache_ready;
static NVMTLMSLCache *nvmtl_shared_msl_cache_if_init(void) {
    return atomic_load_explicit(&g_shared_msl_cache_ready, memory_order_acquire) ? g_shared_msl_cache_ptr : nil;
}
static NVMTLMSLCache *nvmtl_shared_msl_cache(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        g_shared_msl_cache_ptr = [[NVMTLMSLCache alloc] initWithMaxEntries:256u
                                                                  maxBytes:(32u << 20)
                                                             maxEntryBytes:(8u << 20)
                                                                   diskDir:nvmtl_mslcache_dir()
                                                           allowDeniedSync:nvmtl_is_sandboxed()
                                                             writeDispatch:^(dispatch_block_t work) { nvmtl_cache_io(work); }];
        atomic_store_explicit(&g_shared_msl_cache_ready, 1, memory_order_release);
    });
    return g_shared_msl_cache_ptr;
}
static NSString *nvmtl_spvcache_path_digest(const unsigned char h[CC_SHA256_DIGEST_LENGTH], NSString *stage) {
    NSString *d = nvmtl_spvcache_dir();
    if (!d) return nil;
    // Sweep the folder clear of other builds' entries once, here rather than where the folder is chosen: a process
    // that picks its folder before the translator is open does not know the build yet and would skip the sweep for
    // good. The window server does exactly that, so its cache kept seven builds' entries. By the time a path is
    // being built the build tag is real, because the name below is made from it.
    static dispatch_once_t sweepOnce;
    if (!getenv("NVMTL_SPVCACHE_KEEP_STALE")) dispatch_once(&sweepOnce, ^{
        NSString *chosen = d;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            char dirc[1024];
            if ([chosen getFileSystemRepresentation:dirc maxLength:sizeof dirc]) nvmtl_spvcache_drop_stale(dirc);
        });
    });
    char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) snprintf(hex + 2 * i, 3, "%02x", h[i]);
    nvmtl_spvcache_trim_async(d);
    return [d stringByAppendingPathComponent:[NSString stringWithFormat:@"%s.%@.%s.c3.spv", hex, stage, gXlateTag]];
}
static NSString *nvmtl_spvcache_path(NSData *air, NSString *stage) {
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(air.bytes, (CC_LONG)air.length, h);
    return nvmtl_spvcache_path_digest(h, stage);
}

/* The cache key of an AIR module with a short tail (function constants, sampler states ...) is SHA-256(size || air || tail).
 * The module is megabytes of text and the tail a few hundred bytes. VideoToolbox's Metal scaler makes its function again
 * on every transfer, so the same module was converted to UTF-8 and hashed three times per dispatch (function, reflection,
 * variant). Hash the module once, keep the hash state on the NSString that holds it, and finish each key from that state:
 * the digests, and so the file names, are the ones the one-shot hash gave. */
@interface NVMTLAirDigest : NSObject { @public CC_SHA256_CTX _ctx; }
@end
@implementation NVMTLAirDigest
@end
static const void *NVMTL_AIRDIGEST_KEY = &NVMTL_AIRDIGEST_KEY;
// <wtl>
static const void *NVMTL_AIRTEXT_KEY = &NVMTL_AIRTEXT_KEY;
// Marks text nvmtl_air_to_text made; it is never edited, so state can be kept on it.
static const void *NVMTL_AIRTG_KEY = &NVMTL_AIRTG_KEY;
static NSString *nvmtl_air_text_made(NSString *s) {
    if (s.length >= 4096) objc_setAssociatedObject(s, NVMTL_AIRTEXT_KEY, @YES, OBJC_ASSOCIATION_RETAIN);
    return s;
}
static NSString *nvmtl_air_text_from_bytes(const void *bytes, NSUInteger length) {
    if (!bytes) return nil;
    return nvmtl_air_text_made([[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding]);
}
BOOL nvmtl_air_analysis_cacheable(NSString *ll) {
    return ll.length >= 4096 && objc_getAssociatedObject(ll, NVMTL_AIRTEXT_KEY) != nil;
}
// newFunctionWithName scanned the whole module twice on every call for these two markers (megabytes of text, each
// time a VideoToolbox transfer made its function). The answer is kept on the text once.
static const void *NVMTL_AIRFLAGS_KEY = &NVMTL_AIRFLAGS_KEY;
uint32_t nvmtl_air_text_flags(NSString *ll) {
    if (!ll) return 0;
    const BOOL keep = ll.length >= 4096 && objc_getAssociatedObject(ll, NVMTL_AIRTEXT_KEY) != nil;
    NSNumber *have = keep ? objc_getAssociatedObject(ll, NVMTL_AIRFLAGS_KEY) : nil;
    if (have) return have.unsignedIntValue;
    uint32_t f = NVMTL_AIRF_KNOWN;
    if ([ll rangeOfString:@"@air.dyld_lib_table"].location != NSNotFound) f |= NVMTL_AIRF_DYLD_TABLE;
    if ([ll rangeOfString:@"!\"air.intersection_function_table\""].location != NSNotFound) f |= NVMTL_AIRF_ISECT_TABLE;
    // a table from an argument buffer has no entry metadata, only the calls that read it
    if ([ll rangeOfString:@"!\"air.visible_function_table\""].location != NSNotFound ||
        [ll rangeOfString:@"_visible_function_table("].location != NSNotFound) f |= NVMTL_AIRF_VFT_TABLE;
    if (keep) objc_setAssociatedObject(ll, NVMTL_AIRFLAGS_KEY, @(f), OBJC_ASSOCIATION_RETAIN);
    return f;
}
// </wtl>
static NVMTLAirDigest *nvmtl_air_state(NSString *ll) {
    if (!ll) return nil;
    // Only long strings we marked: every CF-backed string is a kind of NSMutableString, so a class test keeps nothing.
    const BOOL cacheable = ll.length >= 4096 && objc_getAssociatedObject(ll, NVMTL_AIRTEXT_KEY) != nil;
    NVMTLAirDigest *d = cacheable ? objc_getAssociatedObject(ll, NVMTL_AIRDIGEST_KEY) : nil;
    if (d) return d;
    NSData *air = [ll dataUsingEncoding:NSUTF8StringEncoding];
    if (!air) return nil;
    d = [NVMTLAirDigest new];
    uint64_t size = air.length;
    CC_SHA256_Init(&d->_ctx);
    CC_SHA256_Update(&d->_ctx, &size, sizeof size);
    for (NSUInteger off = 0; off < air.length; off += 1u << 30)
        CC_SHA256_Update(&d->_ctx, (const char *)air.bytes + off, (CC_LONG)MIN((NSUInteger)1u << 30, air.length - off));
    if (cacheable) objc_setAssociatedObject(ll, NVMTL_AIRDIGEST_KEY, d, OBJC_ASSOCIATION_RETAIN);
    return d;
}
static NSString *nvmtl_spvcache_path_air(NVMTLAirDigest *ad, NSData *tail, NSString *stage) {
    CC_SHA256_CTX c = ad->_ctx;
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Update(&c, tail.bytes, (CC_LONG)tail.length);
    CC_SHA256_Final(h, &c);
    return nvmtl_spvcache_path_digest(h, stage);
}
// <wtl>
// The memo's name for an entry when this process has no cache folder (a sandbox that allows none): the same digest
// without a directory, so a process that cannot store files still keeps what it translated.
static NSString *nvmtl_spvcache_memo_key_air(NVMTLAirDigest *ad, NSData *tail, NSString *stage) {
    CC_SHA256_CTX c = ad->_ctx;
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Update(&c, tail.bytes, (CC_LONG)tail.length);
    CC_SHA256_Final(h, &c);
    char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) snprintf(hex + 2 * i, 3, "%02x", h[i]);
    return [NSString stringWithFormat:@"memo:%s.%@.%s", hex, stage, gXlateTag];
}
// </wtl>
/* Cache-file contents kept in memory, by file name. The name is the content digest plus the translator tag, so an entry is the
 * answer for that exact input and translator; it is dropped by NSCache under memory pressure. */
static BOOL nvmtl_is_spirv(NSData *d) {
    uint32_t magic = 0;
    if (d.length < 20 || d.length % 4) return NO;
    memcpy(&magic, d.bytes, 4);
    return magic == 0x07230203;
}
static NSCache *nvmtl_memo(void) {
    static NSCache *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [NSCache new]; c.totalCostLimit = 96u << 20; c.countLimit = 256; });
    return c;
}

/* What a search through all bytes of a function's bitcode says. Kept with the bytes: a program makes the same function many times over. */
typedef struct { uint8_t sha[32]; uint32_t flags; BOOL callsOwnLibrary, matrix8x8; } nvmtl_air_facts;
static uint32_t nvmtl_air_bitcode_flags_scan(NSData *air);
static nvmtl_air_facts nvmtl_air_facts_of(NSData *air) {
    static char assoc;
    const BOOL fixed = ![air isKindOfClass:[NSMutableData class]];
    nvmtl_air_facts f; memset(&f, 0, sizeof f);
    NSData *kept = fixed ? objc_getAssociatedObject(air, &assoc) : nil;
    if (kept) { memcpy(&f, kept.bytes, sizeof f); return f; }
    nvmtl_fsc_sha256(air.bytes, air.length, f.sha);
    f.flags = nvmtl_air_bitcode_flags_scan(air);
    // the two names nvmtl_link_stage looks for
    f.callsOwnLibrary = memmem(air.bytes, air.length, "air.visible_function_reference", 30) || memmem(air.bytes, air.length, "air.dyld_flat_table", 19);
    f.matrix8x8 = memmem(air.bytes, air.length, "air.simdgroup_matrix_8x8", 24) != NULL;
    if (fixed) objc_setAssociatedObject(air, &assoc, [NSData dataWithBytes:&f length:sizeof f], OBJC_ASSOCIATION_RETAIN);
    return f;
}
static BOOL nvmtl_air_unroll_wanted(NSData *air);
static NSString *nvmtl_aircache_path(NSData *air) {
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(air.bytes, (CC_LONG)air.length, h);
    char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) snprintf(hex + 2 * i, 3, "%02x", h[i]);
    return [[nvmtl_aircache_dir() stringByAppendingPathComponent:@(hex)] stringByAppendingPathExtension:
            nvmtl_air_unroll_wanted(air) ? @"u2.ll" : @"ll"];
}

// /Library/GPUBundles/nvmtl/aircache is world-readable inside every macOS AppSandbox (system.sb);
// check it as a read-only tier before duplicating multi-MB AIR disassemblies in each container.
static NSString *nvmtl_aircache_global_read_path(NSString *localPath) {
    if (!localPath.length || getenv("NVMTL_AIRCACHE")) return nil;
    NSString *globalPath = [@NVMTL_AIRCACHE_DIR stringByAppendingPathComponent:localPath.lastPathComponent];
    return [globalPath isEqualToString:localPath] ? nil : globalPath;
}

static BOOL nvmtl_run_air_opt(const char *input, const char *output) {
    if (nvmtl_is_sandboxed()) return NO;
    posix_spawn_file_actions_t actions;
    int rc = posix_spawn_file_actions_init(&actions);
    if (rc) return NO;
    rc = posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    if (!rc) rc = posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    pid_t child = -1;
    char *argv[] = { NVMTL_AIR_OPT, "-S", (char *)input, "-o", (char *)output, NULL };
    if (!rc) rc = posix_spawn(&child, NVMTL_AIR_OPT, &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    if (rc) { nvlog("library: air-opt spawn failed: %s", strerror(rc)); return NO; }
    uint64_t deadline = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) + 20ull * 1000000000ull;
    int status = 0;
    for (;;) {
        pid_t result = waitpid(child, &status, WNOHANG);
        if (result == child) {
            if (WIFEXITED(status) && WEXITSTATUS(status) == 0) return YES;
            nvlog("library: air-opt failed (wait status %d)", status); return NO;
        }
        if (result < 0 && errno != EINTR) {
            nvlog("library: air-opt wait failed: %s", strerror(errno)); return NO;
        }
        if (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) >= deadline) {
            kill(child, SIGKILL);
            while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
            nvlog("library: air-opt exceeded 20-second limit"); return NO;
        }
        usleep(10000);
    }
}

static void *(*nvLLVMContextCreate)(void);
static void (*nvLLVMContextDispose)(void *);
static void (*nvLLVMContextSetDiagnosticHandler)(void *, void (*)(void *, void *), void *);
static void *(*nvLLVMCreateMemoryBufferWithMemoryRangeCopy)(const char *, size_t, const char *);
static void (*nvLLVMDisposeMemoryBuffer)(void *);
static int (*nvLLVMParseBitcodeInContext2)(void *, void *, void **);
static char *(*nvLLVMPrintModuleToString)(void *);
static void (*nvLLVMDisposeModule)(void *);
static void (*nvLLVMDisposeMessage)(char *);
static char *(*nvLLVMGetDiagInfoDescription)(void *);
static void *(*nvLLVMRunPasses)(void *, const char *, void *, void *);
static void *(*nvLLVMCreatePassBuilderOptions)(void);
static void (*nvLLVMDisposePassBuilderOptions)(void *);
static char *(*nvLLVMGetErrorMessage)(void *);
static void (*nvLLVMDisposeErrorMessage)(char *);
struct nvmtl_llvm_walk {
    void *(*GetFirstGlobal)(void *); void *(*GetNextGlobal)(void *); void *(*GlobalGetValueType)(void *);
    void *(*GetFirstUse)(void *); void *(*GetNextUse)(void *); void *(*GetUser)(void *);
    void *(*IsAConstantExpr)(void *); int (*GetConstOpcode)(void *); void *(*GetGEPSourceElementType)(void *);
    int (*GetNumOperands)(void *); void *(*GetOperand)(void *, unsigned); void *(*IsAConstantInt)(void *);
    long long (*ConstIntGetSExtValue)(void *); int (*GetTypeKind)(void *); unsigned (*GetIntTypeWidth)(void *);
    void *(*GetElementType)(void *); unsigned long long (*GetArrayLength2)(void *); void *(*GetModuleContext)(void *);
    void *(*Int64TypeInContext)(void *); void *(*ConstInt)(void *, unsigned long long, int);
    void *(*ConstInBoundsGEP2)(void *, void *, void **, unsigned); void (*ReplaceAllUsesWith)(void *, void *);
};
typedef struct nvmtl_llvm_walk nvmtl_llvm_walk;
#define NVMTL_LLVM_WALK_NAMES "LLVMGetFirstGlobal", "LLVMGetNextGlobal", "LLVMGlobalGetValueType", "LLVMGetFirstUse", \
    "LLVMGetNextUse", "LLVMGetUser", "LLVMIsAConstantExpr", "LLVMGetConstOpcode", "LLVMGetGEPSourceElementType", \
    "LLVMGetNumOperands", "LLVMGetOperand", "LLVMIsAConstantInt", "LLVMConstIntGetSExtValue", "LLVMGetTypeKind", \
    "LLVMGetIntTypeWidth", "LLVMGetElementType", "LLVMGetArrayLength2", "LLVMGetModuleContext", "LLVMInt64TypeInContext", \
    "LLVMConstInt", "LLVMConstInBoundsGEP2", "LLVMReplaceAllUsesWith"
static int nvmtl_scalar_bytes(const nvmtl_llvm_walk *w, void *t) {
    switch (w->GetTypeKind(t)) {
    case 1: case 18: return 2; case 2: return 4; case 3: return 8;
    case 8: { unsigned b = w->GetIntTypeWidth(t); return (b == 8 || b == 16 || b == 32 || b == 64) ? (int)(b / 8) : 0; }
    default: return 0;
    }
}
static int nvmtl_retype_byte_geps(const nvmtl_llvm_walk *w, void *module) {
    void *i64 = w->Int64TypeInContext(w->GetModuleContext(module)); int n = 0;
    for (void *g = w->GetFirstGlobal(module); g; g = w->GetNextGlobal(g)) {
        void *vt = w->GlobalGetValueType(g);
        if (w->GetTypeKind(vt) != 11) continue;
        void *et = w->GetElementType(vt); int sz = nvmtl_scalar_bytes(w, et);
        if (sz <= 1) continue;
        unsigned long long len = w->GetArrayLength2(vt);
        void *hits[256]; void *repl[256]; int nh = 0;
        for (void *u = w->GetFirstUse(g); u && nh < 256; u = w->GetNextUse(u)) {
            void *ce = w->GetUser(u);
            if (!w->IsAConstantExpr(ce) || w->GetConstOpcode(ce) != 29 ) continue;
            if (w->GetNumOperands(ce) != 2 || w->GetOperand(ce, 0) != g) continue;
            void *src = w->GetGEPSourceElementType(ce);
            if (w->GetTypeKind(src) != 8 || w->GetIntTypeWidth(src) != 8) continue;
            void *ix = w->GetOperand(ce, 1); if (!w->IsAConstantInt(ix)) continue;
            long long b = w->ConstIntGetSExtValue(ix);
            if (b < 0 || b % sz || (unsigned long long)(b / sz) > len) continue;
            void *idx[2] = { w->ConstInt(i64, 0, 0), w->ConstInt(i64, (unsigned long long)(b / sz), 0) };
            hits[nh] = ce; repl[nh] = w->ConstInBoundsGEP2(vt, g, idx, 2); nh++;
        }
        for (int k = 0; k < nh; k++) if (repl[k] && repl[k] != hits[k]) { w->ReplaceAllUsesWith(hits[k], repl[k]); n++; }
    }
    return n;
}
static int nvmtl_llvm_walk_load(nvmtl_llvm_walk *w, void *library) {
    static const char *names[] = { NVMTL_LLVM_WALK_NAMES }; void **slot = (void **)w;
    for (unsigned k = 0; k < sizeof names / sizeof *names; k++) if (!(slot[k] = dlsym(library, names[k]))) return 0;
    return 1;
}
static nvmtl_llvm_walk gLLVMWalk;
static nvmtl_air_llvm gAirSimplifier;

// Set only when the reader reports an ERROR about a module - it used to only log, so a module the reader
// had rejected was still compiled. Severity matters: the same handler carries warnings, remarks and notes,
// and treating those as fatal would refuse shaders that compile perfectly well today. The severity symbol
// is loaded optionally, so a libLLVM without it keeps the old behaviour rather than disabling the reader.
static int (*nvLLVMGetDiagInfoSeverity)(void *);
static _Thread_local int gAirError;
static void nvmtl_llvm_diagnostic(void *diagnostic, void *context) {
    (void)context;
    if (nvLLVMGetDiagInfoSeverity && nvLLVMGetDiagInfoSeverity(diagnostic) == 0) gAirError = 1;   // LLVMDSError
    char *message = nvLLVMGetDiagInfoDescription(diagnostic);
    if (message) { nvlog("library: bitcode reader: %s", message); nvLLVMDisposeMessage(message); }
}
static BOOL nvmtl_bitcode_reader_ready(void) {
    static dispatch_once_t once; static BOOL ready;
    dispatch_once(&once, ^{
        Dl_info info;
        const char *selfPath = (dladdr((const void *)&nvmtl_bitcode_reader_ready, &info) && info.dli_fname) ? info.dli_fname : NULL;
        char cands[3][512];
        const uint32_t nCands = nvmtl_bitcode_reader_build_candidates(selfPath, cands, 3u);
        void *library = NULL;
        const char *loadedPath = NULL;
        const char *lastErr = NULL;
        for (uint32_t ci = 0; ci < nCands && !library; ci++) {
            library = dlopen(cands[ci], RTLD_NOW | RTLD_LOCAL);
            if (library) loadedPath = cands[ci];
            else lastErr = dlerror();
        }
        if (!library) { nvlog("library: in-memory bitcode reader unavailable (%u path(s) tried): %s", nCands, lastErr ?: "unknown"); return; }
#define NV_LLVM_LOAD(name) do { nv##name = (void *)dlsym(library, #name); if (!nv##name) { nvlog("library: bitcode reader missing " #name); return; } } while (0)
        NV_LLVM_LOAD(LLVMContextCreate);
        NV_LLVM_LOAD(LLVMContextDispose);
        NV_LLVM_LOAD(LLVMContextSetDiagnosticHandler);
        NV_LLVM_LOAD(LLVMCreateMemoryBufferWithMemoryRangeCopy);
        NV_LLVM_LOAD(LLVMDisposeMemoryBuffer);
        NV_LLVM_LOAD(LLVMParseBitcodeInContext2);
        NV_LLVM_LOAD(LLVMPrintModuleToString);
        NV_LLVM_LOAD(LLVMDisposeModule);
        NV_LLVM_LOAD(LLVMDisposeMessage);
        NV_LLVM_LOAD(LLVMGetDiagInfoDescription);
        // optional: absent in some builds, and its absence must not disable the reader
        nvLLVMGetDiagInfoSeverity = (int (*)(void *))dlsym(library, "LLVMGetDiagInfoSeverity");
        if (!nvLLVMGetDiagInfoSeverity) nvlog("library: bitcode reader has no LLVMGetDiagInfoSeverity - reader errors are logged only");
#undef NV_LLVM_LOAD
        nvLLVMRunPasses = dlsym(library, "LLVMRunPasses"); nvLLVMCreatePassBuilderOptions = dlsym(library, "LLVMCreatePassBuilderOptions");
        nvLLVMDisposePassBuilderOptions = dlsym(library, "LLVMDisposePassBuilderOptions");
        nvLLVMGetErrorMessage = dlsym(library, "LLVMGetErrorMessage"); nvLLVMDisposeErrorMessage = dlsym(library, "LLVMDisposeErrorMessage");
        if (!nvLLVMRunPasses || !nvLLVMCreatePassBuilderOptions || !nvLLVMDisposePassBuilderOptions || !nvLLVMGetErrorMessage || !nvLLVMDisposeErrorMessage) {
            nvLLVMRunPasses = NULL; nvlog("library: air unroll unavailable - libLLVM lacks the pass-builder API"); }
        if (nvLLVMRunPasses && !nvmtl_llvm_walk_load(&gLLVMWalk, library)) {
            nvLLVMRunPasses = NULL; nvlog("library: air unroll unavailable - libLLVM lacks the IR-walk API the byte-GEP retype needs"); }
        if (!nvmtl_air_simplify_load(&gAirSimplifier, library))
            nvlog("library: AIR simplification unavailable - missing LLVM API");
        ready = YES;
        nvlog("library: in-memory bitcode reader ready (%s)", loadedPath ?: "?");
    });
    return ready;
}
#define NVMTL_AIR_UNROLL_PIPELINE "function(sroa,loop(loop-rotate),indvars,loop-unroll<O3>,sroa,simplifycfg,early-cse)"
static BOOL nvmtl_air_unroll_wanted(NSData *air) {
    static int off = -1; if (off < 0) off = getenv("NVMTL_NO_AIR_UNROLL") != NULL;
    return !off && air.length && nvmtl_air_facts_of(air).matrix8x8;
}
// The largest shader library measured in a real app is a few megabytes. The reader we hand this to is
// LLVM's, which its own documentation declines to call hardened against malicious input, so cap the blob
// before it gets there: a library over the cap falls through to the out-of-process path below, where a
// crash costs a failed translation instead of the app.
#define NVMTL_AIR_MAX_BYTES (64u * 1024u * 1024u)
static NSString *nvmtl_air_in_memory_unlocked(NSData *air);
// MPSCore builds its neural-network libraries on several queues at once, and each library goes through the bundled libLLVM
// (parse, the unroll pipeline, print). One library at a time: a translation is a one-off per library (the text is cached),
// so serialising costs nothing a second launch pays, and it removes concurrent use of the pass pipeline as a cause of a
// crash inside the analysis manager (a Photoshop 2027 launch crashed there on a CoreML model load).
static pthread_mutex_t gAirLLVMLock = PTHREAD_MUTEX_INITIALIZER;
static BOOL nvmtl_pack_air_constants(NSDictionary *fc, NSMutableData **packed, size_t *n) {
    const NSUInteger cap = fc.count;
    NSMutableData *m = nvmtl_fc_storage(cap);
    if (!m) return NO;
    uint32_t *idx = m.mutableBytes, *sz = idx + cap;
    const uint8_t **pay = (const uint8_t **)(sz + cap);
    uint8_t (*bytes)[NVMTL_FC_BYTES] = (uint8_t (*)[NVMTL_FC_BYTES])(pay + cap);
    size_t k = 0;
    for (NSString *ks in fc) {
        NSArray *a = fc[ks];
        if (![ks isKindOfClass:[NSString class]] || ![a isKindOfClass:[NSArray class]] || !a.count || a.count > NVMTL_FC_BYTES) return NO;
        idx[k] = (uint32_t)ks.integerValue; sz[k] = (uint32_t)a.count;
        for (NSUInteger j = 0; j < a.count; j++) {
            if (![a[j] isKindOfClass:[NSNumber class]]) return NO;
            bytes[k][j] = (uint8_t)[a[j] unsignedCharValue];
        }
        pay[k] = bytes[k]; k++;
    }
    *packed = m; *n = k;
    return YES;
}

static char *nvmtl_simplify_refusal(const char *air, const uint32_t *idx, const uint32_t *sizes,
                                     const uint8_t *const *payloads, size_t n, NSDictionary *samplerFC,
                                     nvmtl_air_extent extent, char *why, size_t limit) {
    if (!nvmtl_bitcode_reader_ready() || !gAirSimplifier.ready) return NULL;
    __attribute__((objc_precise_lifetime)) NSMutableData *packed = nil;
    if (samplerFC.count) {
        if (!nvmtl_pack_air_constants(samplerFC, &packed, &n)) {
            snprintf(why, limit, "cannot pack sampler constants");
            return NULL;
        }
        idx = packed.bytes;
        sizes = idx + n;
        payloads = (const uint8_t *const *)(sizes + n);
    }
    nvmtl_air_job job = { &gAirSimplifier, &gAirLLVMLock, air, idx, sizes, payloads, n,
                          extent, why, limit, NULL };
    return nvmtl_air_run_job(&job);
}

// The simplified text of a large module, by the module, its constants and the kind of run. The reflection and every variant of a
// shader ask for the same one: each starts from it, so the refusal is met once and all of them describe the same text.
static NSString *nvmtl_air_simplified_key(const char *air, const uint32_t *idx, const uint32_t *sizes, const uint8_t *const *pay,
                                          size_t n, NSDictionary *fc, nvmtl_air_extent extent) {
    const size_t len = strlen(air);
    if (len < NVMTL_AIR_LARGE) return nil;
    CC_SHA256_CTX c; CC_SHA256_Init(&c); CC_SHA256_Update(&c, &extent, sizeof extent); CC_SHA256_Update(&c, &len, sizeof len);
    CC_SHA256_Update(&c, air, (CC_LONG)len);
    __attribute__((objc_precise_lifetime)) NSMutableData *packed = nil;
    if (fc.count) {
        if (!nvmtl_pack_air_constants(fc, &packed, &n)) return nil;
        idx = packed.bytes; sizes = idx + n; pay = (const uint8_t *const *)(sizes + n);
    }
    // the constants come out of a dictionary: any order is the same set
    uint8_t all[32] = {0}, one[32];
    for (size_t i = 0; i < n; i++) {
        CC_SHA256_CTX v; CC_SHA256_Init(&v); CC_SHA256_Update(&v, &idx[i], 4); CC_SHA256_Update(&v, &sizes[i], 4);
        CC_SHA256_Update(&v, pay[i], sizes[i]); CC_SHA256_Final(one, &v);
        for (int k = 0; k < 32; k++) all[k] ^= one[k];
    }
    CC_SHA256_Update(&c, all, 32); CC_SHA256_Final(one, &c);
    return [[NSData dataWithBytes:one length:32] base64EncodedStringWithOptions:0];
}
static NSCache<NSString *, NSData *> *nvmtl_air_simplified(void) {
    static NSCache *texts; static dispatch_once_t once;
    dispatch_once(&once, ^{ texts = [NSCache new]; texts.totalCostLimit = 32u << 20; });
    return texts;
}
static char *nvmtl_simplify_keyed(NSString *key, const char *air, const uint32_t *idx, const uint32_t *sizes, const uint8_t *const *pay,
                                  size_t n, NSDictionary *fc, nvmtl_air_extent extent, char *why, size_t limit) {
    char *text = nvmtl_simplify_refusal(air, idx, sizes, pay, n, fc, extent, why, limit);
#if !NVMTL_RELEASE
    // NVMTL_AIR_DUMP=<dir>: the simplified text and the constants ("index size bytes") of each such run (diagnostic)
    { const char *dir = getenv("NVMTL_AIR_DUMP"); static _Atomic int runs;
      if (dir && text) { NSString *base = [NSString stringWithFormat:@"%s/simplified-%d", dir, atomic_fetch_add(&runs, 1)]; NSMutableString *c = [NSMutableString new];
          for (size_t i = 0; i < n; i++) { [c appendFormat:@"%u %u", idx[i], sizes[i]]; for (uint32_t k = 0; k < sizes[i]; k++) [c appendFormat:@" %02x", pay[i][k]]; [c appendString:@"\n"]; }
          [@(text) writeToFile:[base stringByAppendingString:@".ll"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
          [c writeToFile:[base stringByAppendingString:@".fc.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL]; } }
#endif
    if (text && key) { const size_t len = strlen(text) + 1; [nvmtl_air_simplified() setObject:[NSData dataWithBytes:text length:len] forKey:key cost:len]; }
    return text;
}

// Keep the translator on its caller's thread (threadgroup lengths are thread-local).
#define NVMTL_TRANSLATE(air, idx, sizes, pay, n, fc, spec, err, cap, attempt) ({ \
    const uint64_t begun_ = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); \
    const nvmtl_air_extent extent_ = (spec) ? NVMTL_AIR_KEEP_CONSTANTS : NVMTL_AIR_FULL; \
    __attribute__((objc_precise_lifetime)) NSString *key_ = gAirMode == NVMTL_AIR_NORMAL ? nvmtl_air_simplified_key(air, idx, sizes, pay, n, fc, extent_) : nil; \
    __attribute__((objc_precise_lifetime)) NSData *known_ = key_ ? [nvmtl_air_simplified() objectForKey:key_] : nil; \
    int done_ = -1; \
    if (known_) { \
        const char *air_text_ = known_.bytes; char *air_error_ = (err); size_t air_capacity_ = (cap); \
        done_ = NVMTL_AIR_CALL(air, attempt); \
        if (done_ && air_capacity_) air_error_[0] = 0; \
    } \
    if (done_) done_ = NVMTL_AIR_TRY(gAirMode, air, err, cap, xl_stop_after, \
        nvmtl_simplify_keyed(key_, air, idx, sizes, pay, n, fc, extent_, air_why_, sizeof air_why_), NVMTL_AIR_CALL(air, attempt)); \
    const uint64_t took_ = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - begun_; \
    if (took_ > 1000000000ull) nvlog("translate: a module of %zu bytes took %.1f s at line %d (rc %d) %.160s", strlen(air), (double)took_ / 1e9, __LINE__, done_, done_ ? (err) : ""); \
    done_; })

static NSArray<NSString *> *nvmtl_air_tuple_tokens(NSString *line);
// Function constants decide which arguments an entry has and, through [[texture(a + b)]], their binding indices. The metadata names a
// global for each, which a static constructor fills. The entry's arguments as its constants make them: the metadata of the module
// with the values in place of the globals and without the arguments that are absent. RealityKit finds its textures' indices by name
// here; without this it left every one with a computed index at a white picture. NULL constants count as unset, as in the shader.
NSString *nvmtl_fn_argument_air(NVMTLFunction *fn) {
    NSString *ll = nvmtl_fn_air(fn);
    if (![ll containsString:@"!\"air.function_constant\""] && ![ll containsString:@"!\"air.location_index\", ptr"]) return ll;
    static char key; NSString *have = objc_getAssociatedObject(fn, &key); if (have) return have;
    char why[1024] = {0};
    char *text = nvmtl_simplify_refusal(ll.UTF8String, NULL, NULL, NULL, 0, fn->_fc, NVMTL_AIR_CONSTRUCTORS, why, sizeof why);
    if (!text) {   // remembered for this function, but never stored: a later process may have the memory for it
        nvlog("arguments of %s: the constants are not applied (%s)", fn->_fname.UTF8String ?: "?", why);
        fn->_argsRaw = YES; objc_setAssociatedObject(fn, &key, ll, OBJC_ASSOCIATION_COPY); return ll;
    }
    NSArray<NSString *> *lines = [[[NSString alloc] initWithBytesNoCopy:text length:strlen(text) encoding:NSUTF8StringEncoding freeWhenDone:YES] componentsSeparatedByString:@"\n"];
    NSMutableDictionary<NSString *, NSString *> *value = [NSMutableDictionary new], *nodes = [NSMutableDictionary new]; NSMutableArray *order = [NSMutableArray new];
    for (NSString *line in lines) {
        const NSRange eq = [line rangeOfString:@" = "]; if (eq.location == NSNotFound) continue;
        if ([line hasPrefix:@"@"]) {
            const NSRange c = [line rangeOfString:@" constant i"]; if (c.location == NSNotFound) continue;
            NSArray<NSString *> *w = [[line substringFromIndex:NSMaxRange(c)] componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ,"]];
            if (w.count > 1) value[[line substringToIndex:eq.location]] = [w[1] isEqualToString:@"true"] ? @"1" : [w[1] isEqualToString:@"false"] ? @"0" : w[1];
        } else if ([line hasPrefix:@"!"] && [line containsString:@"!{"]) {
            NSString *name = [line substringToIndex:eq.location]; [order addObject:name]; nodes[name] = line;
        }
    }
    NSString *(^global)(NSString *) = ^NSString *(NSString *tok) {
        const NSRange at = [tok hasPrefix:@"ptr "] ? [tok rangeOfString:@"@"] : NSMakeRange(NSNotFound, 0);
        return at.location == NSNotFound ? nil : value[[tok substringFromIndex:at.location]]; };
    NSMutableSet *absent = [NSMutableSet new];
    for (NSString *name in order) {
        if (![nodes[name] containsString:@"!\"air.function_constant\""]) continue;
        NSArray<NSString *> *tok = nvmtl_air_tuple_tokens(nodes[name]); const NSUInteger at = [tok indexOfObject:@"!\"air.function_constant\""];
        if (at == NSNotFound || at + 1 >= tok.count) continue;
        if ([global(nvmtl_air_tuple_tokens(nodes[tok[at + 1]]).firstObject) isEqualToString:@"0"]) [absent addObject:name];
    }
    NSMutableString *out = [NSMutableString new];
    for (NSString *name in order) {
        NSMutableArray *keep = [NSMutableArray new];
        for (NSString *tok in nvmtl_air_tuple_tokens(nodes[name])) {
            if ([absent containsObject:tok]) continue;
            NSString *v = global(tok); [keep addObject:v ? [@"i32 " stringByAppendingString:v] : tok];
        }
        [out appendFormat:@"%@ = !{%@}\n", name, [keep componentsJoinedByString:@", "]];
    }
    objc_setAssociatedObject(fn, &key, out, OBJC_ASSOCIATION_COPY); return out;
}

static NSString *nvmtl_air_in_memory(NSData *air) {
    return nvmtl_air_in_memory_unlocked(air);
}
static NSString *nvmtl_air_in_memory_unlocked(NSData *air) {
    if (!nvmtl_bitcode_reader_ready()) return nil;
    if (air.length < 4 || air.length > NVMTL_AIR_MAX_BYTES) {
        nvlog("library: bitcode blob is %lu bytes - outside [4, %u], not read in process",
              (unsigned long)air.length, NVMTL_AIR_MAX_BYTES);
        return nil;
    }
    void *context = nvLLVMContextCreate();
    if (!context) return nil;
    nvLLVMContextSetDiagnosticHandler(context, nvmtl_llvm_diagnostic, NULL);
    void *buffer = nvLLVMCreateMemoryBufferWithMemoryRangeCopy(air.bytes, air.length, "nvmtl-air");
    void *module = NULL; NSString *result = nil;
    gAirError = 0;
    if (buffer && !nvLLVMParseBitcodeInContext2(context, buffer, &module) && module && !gAirError) {
        if (nvLLVMRunPasses && nvmtl_air_unroll_wanted(air)) {
            pthread_mutex_lock(&gAirLLVMLock);
            void *opts = nvLLVMCreatePassBuilderOptions();
            void *err = nvLLVMRunPasses(module, NVMTL_AIR_UNROLL_PIPELINE, NULL, opts);
            nvLLVMDisposePassBuilderOptions(opts);
            if (err) { char *m = nvLLVMGetErrorMessage(err); nvlog("library: air unroll FAILED (%s) - translating as decoded", m ? m : "?"); if (m) nvLLVMDisposeErrorMessage(m); }
            else { int rt = nvmtl_retype_byte_geps(&gLLVMWalk, module);
                   nvlog("library: air unroll: simdgroup_matrix module (%lu bytes) unrolled + sroa, %d byte GEPs retyped", (unsigned long)air.length, rt); }
            pthread_mutex_unlock(&gAirLLVMLock);
        }
        char *text = nvLLVMPrintModuleToString(module);
        if (text) { result = [NSString stringWithUTF8String:text]; nvLLVMDisposeMessage(text); }
    }
    if (module) nvLLVMDisposeModule(module);
    if (buffer) nvLLVMDisposeMemoryBuffer(buffer);
    nvLLVMContextDispose(context);
    return result;
}

static NSData *nvmtl_cache_read(NSString *path);
static int nvmtl_cache_write(NSString *path, NSData *d);

/* Read a framed VCF1 .ll from the process's writable aircache (auto-unlinking corrupt/legacy files). */
static NSString *nvmtl_aircache_read_local_ll(NSString *path) {
    NSData *d = nvmtl_cache_read(path);
    if (!d.length) return nil;
    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    if (!s.length) {
        unlink(path.fileSystemRepresentation);
        return nil;
    }
    return s;
}

/* Read from read-only /Library/GPUBundles/nvmtl/aircache without ever unlinking: supports both
 * VCF1-framed entries and pre-seeded legacy plain-text .ll files. */
static NSString *nvmtl_aircache_read_global_ll(NSString *path) {
    if (!path.length) return nil;
    NSData *raw = [NSData dataWithContentsOfFile:path];
    if (!raw.length) return nil;
    size_t plen = 0;
    const nvmtl_cf_status st = nvmtl_cf_check((const uint8_t *)raw.bytes, raw.length, &plen);
    if (st == NVMTL_CF_OK) {
        if (!plen) return nil;
        return [[NSString alloc] initWithBytes:raw.bytes length:plen encoding:NSUTF8StringEncoding];
    }
    if (st == NVMTL_CF_NO_FOOTER) {
        NSString *s = [[NSString alloc] initWithData:raw encoding:NSUTF8StringEncoding];
        if (s.length && ([s rangeOfString:@"!air."].location != NSNotFound ||
                         [s rangeOfString:@"define "].location != NSNotFound ||
                         [s rangeOfString:@"target datalayout"].location != NSNotFound)) {
            return s;
        }
    }
    return nil;
}

/* Read raw/VCF1 binary data from read-only /Library/GPUBundles/nvmtl/aircache without unlinking. */
static NSData *nvmtl_aircache_read_global_bin(NSString *path) {
    if (!path.length) return nil;
    NSData *raw = [NSData dataWithContentsOfFile:path];
    if (!raw.length) return nil;
    size_t plen = 0;
    const nvmtl_cf_status st = nvmtl_cf_check((const uint8_t *)raw.bytes, raw.length, &plen);
    if (st == NVMTL_CF_OK) return [NSData dataWithBytes:raw.bytes length:plen];
    if (st == NVMTL_CF_NO_FOOTER) return raw;
    return nil;
}

static void nvmtl_aircache_store_ll_async(NSString *text, NSString *file, NSString *airDir) {
    if (!text.length || !file.length) return;
    NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (!utf8.length) return;
    NSString *fileCopy = [file copy], *dirCopy = [airDir copy];
    nvmtl_cache_io(^{
        if (nvmtl_cf_write_latched(fileCopy.fileSystemRepresentation, utf8.bytes, utf8.length,
                                   nvmtl_is_sandboxed(), nvmtl_cf_process_sync_latch()) == 0) {
            gAirStored++;
            atomic_fetch_add_explicit(&gAirAdded, (unsigned long long)(utf8.length + NVMTL_CF_FOOTER), memory_order_relaxed);
            nvmtl_aircache_trim_async(dirCopy);
        }
    });
}

static NSString *nvmtl_air_to_text(NSData *air) {
    if (nvmtl_fscache_active()) {
        gAirMiss++;
        NSString *memoryIR = nvmtl_air_in_memory(air);
        if (memoryIR.length) return nvmtl_air_text_made(memoryIR);
        if (nvmtl_is_sandboxed()) return nil;
        NSString *dir = NSTemporaryDirectory();
        NSString *inp = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"nvmtl-%d-%p.air", getpid(), air]];
        NSString *outp = [inp stringByAppendingPathExtension:@"ll"];
        if (![air writeToFile:inp atomically:NO]) { nvlog("library: cannot write %s", inp.UTF8String); return nil; }
        if (!nvmtl_run_air_opt(inp.fileSystemRepresentation, outp.fileSystemRepresentation)) {
            unlink(inp.fileSystemRepresentation); unlink(outp.fileSystemRepresentation); return nil;
        }
        NSString *ll = [NSString stringWithContentsOfFile:outp encoding:NSUTF8StringEncoding error:nil];
        unlink(inp.UTF8String); unlink(outp.UTF8String);
        return nvmtl_air_text_made(ll);
    }
    NSString *cache = nvmtl_aircache_path(air);
    NSString *hit = nvmtl_aircache_read_local_ll(cache);
    if (hit.length) {
        gAirHit++;
        nvmtl_cache_touch(cache);
        return nvmtl_air_text_made(hit);   // <wtl>
    }
    NSString *globalCache = nvmtl_aircache_global_read_path(cache);
    if (globalCache) hit = nvmtl_aircache_read_global_ll(globalCache);
    if (hit.length) { gAirHit++; return nvmtl_air_text_made(hit); }   // <wtl>
    gAirMiss++;
    NSString *memoryIR = nvmtl_air_in_memory(air);
    if (memoryIR.length) {
        // <wtl>
        nvmtl_aircache_store_ll_async(memoryIR, cache, nvmtl_aircache_dir());
        // </wtl>
        return nvmtl_air_text_made(memoryIR);   // <wtl>
    }
    if (nvmtl_is_sandboxed()) return nil;

    NSString *dir = NSTemporaryDirectory();
    NSString *inp = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"nvmtl-%d-%p.air", getpid(), air]];
    NSString *outp = [inp stringByAppendingPathExtension:@"ll"];
    if (![air writeToFile:inp atomically:NO]) { nvlog("library: cannot write %s", inp.UTF8String); return nil; }
    if (!nvmtl_run_air_opt(inp.fileSystemRepresentation, outp.fileSystemRepresentation)) {
        unlink(inp.fileSystemRepresentation); unlink(outp.fileSystemRepresentation); return nil;
    }
    NSString *ll = [NSString stringWithContentsOfFile:outp encoding:NSUTF8StringEncoding error:nil];
    unlink(inp.UTF8String); unlink(outp.UTF8String);
    if (ll.length) {
        NSString *airDir = nvmtl_aircache_dir();
        if (airDir.length) {
            NSError *mkerr = nil;
            [[NSFileManager defaultManager] createDirectoryAtPath:airDir
                                      withIntermediateDirectories:YES attributes:nil error:&mkerr];
            // <wtl>
            nvmtl_aircache_store_ll_async(ll, cache, airDir);
            // </wtl>
        }
    }
    return nvmtl_air_text_made(ll);   // <wtl>
}

static BOOL nvmtl_entry_of(NSString *ll, NSString **name, NSString **stage) {
    for (NSString *s in @[ @"vertex", @"fragment", @"kernel", @"mesh", @"object" ]) {
        NSString *key = [NSString stringWithFormat:@"!air.%@ = !{!", s];
        NSRange k = [ll rangeOfString:key];
        if (k.location == NSNotFound) continue;
        NSRange rest = NSMakeRange(NSMaxRange(k), ll.length - NSMaxRange(k));
        NSRange end = [ll rangeOfString:@"}" options:0 range:rest];
        if (end.location == NSNotFound) continue;
        NSString *node = [ll substringWithRange:NSMakeRange(rest.location, end.location - rest.location)];
        NSRange nc = [node rangeOfString:@","];
        if (nc.location != NSNotFound) node = [node substringToIndex:nc.location];
        NSString *decl = [NSString stringWithFormat:@"\n!%@ = !{", node];
        NSRange d = [ll rangeOfString:decl];
        if (d.location == NSNotFound) continue;
        NSRange nl = [ll rangeOfString:@"\n" options:0 range:NSMakeRange(NSMaxRange(d), ll.length - NSMaxRange(d))];
        const NSUInteger stop = (nl.location == NSNotFound) ? ll.length : nl.location;
        NSRange dr = NSMakeRange(NSMaxRange(d), stop - NSMaxRange(d));
        NSRange at = [ll rangeOfString:@"@" options:0 range:dr];
        if (at.location == NSNotFound) continue;
        NSRange after = NSMakeRange(NSMaxRange(at), stop - NSMaxRange(at));
        NSRange comma = [ll rangeOfString:@"," options:0 range:after];
        NSRange brace = [ll rangeOfString:@"}" options:0 range:after];
        NSUInteger nameEnd = stop;
        if (comma.location != NSNotFound) nameEnd = MIN(nameEnd, comma.location);
        if (brace.location != NSNotFound) nameEnd = MIN(nameEnd, brace.location);
        if (nameEnd <= after.location) continue;
        *name = [ll substringWithRange:NSMakeRange(after.location, nameEnd - after.location)];
        if ((*name).length >= 2 && [*name hasPrefix:@"\""] && [*name hasSuffix:@"\""])
            *name = [*name substringWithRange:NSMakeRange(1, (*name).length - 2)];
        *stage = s;
        return YES;
    }
    return NO;
}

static NSArray<NSString *> *nvmtl_visible_of(NSString *ll)
{
    NSMutableDictionary<NSString *, NSString *> *node = [NSMutableDictionary new];
    NSMutableSet<NSString *> *defined = [NSMutableSet new];
    NSMutableArray<NSString *> *ids = [NSMutableArray new];
    [ll enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        if ([line hasPrefix:@"define"]) {
            NSRange at = [line rangeOfString:@"@"];
            if (at.location == NSNotFound) return;
            NSUInteger s = at.location + 1, e;
            BOOL q = (s < line.length && [line characterAtIndex:s] == '"');
            if (q) s++;
            for (e = s; e < line.length; e++) { unichar c = [line characterAtIndex:e];
                if (q ? (c == '"') : (c == '(')) break; }
            if (e > s) [defined addObject:[line substringWithRange:NSMakeRange(s, e - s)]];
            return;
        }
        if (![line hasPrefix:@"!"]) return;
        if ([line hasPrefix:@"!air.visible = "] || [line hasPrefix:@"!air.ci = "] || [line hasPrefix:@"!air.intersection = "]) {
            NSRange eq = [line rangeOfString:@"="];
            for (NSString *tok in [[line substringFromIndex:eq.location] componentsSeparatedByString:@"!"]) {
                NSUInteger d = 0;
                while (d < tok.length) { unichar c = [tok characterAtIndex:d]; if (c < '0' || c > '9') break; d++; }
                if (d) [ids addObject:[tok substringToIndex:d]];
            }
            return;
        }
        NSRange eq = [line rangeOfString:@" = !{"];
        if (eq.location == NSNotFound || eq.location < 2) return;
        NSString *idn = [line substringWithRange:NSMakeRange(1, eq.location - 1)];
        NSRange at = [line rangeOfString:@"@" options:0 range:NSMakeRange(eq.location, line.length - eq.location)];
        if (at.location == NSNotFound) return;
        NSUInteger s = at.location + 1, e;
        BOOL q = (s < line.length && [line characterAtIndex:s] == '"');
        if (q) s++;
        for (e = s; e < line.length; e++) { unichar c = [line characterAtIndex:e];
            if (q ? (c == '"') : (c == ',' || c == ')' || c == '}' || c == ' ')) break; }
        if (e > s) node[idn] = [line substringWithRange:NSMakeRange(s, e - s)];
    }];
    NSMutableArray<NSString *> *out = [NSMutableArray new];
    for (NSString *i in ids) { NSString *nm = node[i]; if (nm && [defined containsObject:nm]) [out addObject:nm]; }
    return out;
}

static NSString *nvmtl_sym_at(NSString *line)
{
    NSRange at = [line rangeOfString:@"@"];
    if (at.location == NSNotFound) return nil;
    NSUInteger i = at.location + 1, n = line.length;
    if (i < n && [line characterAtIndex:i] == '"') {
        NSRange q = [line rangeOfString:@"\"" options:0 range:NSMakeRange(i + 1, n - i - 1)];
        if (q.location == NSNotFound) return nil;
        return [line substringWithRange:NSMakeRange(i + 1, q.location - i - 1)];
    }
    NSUInteger j = i;
    while (j < n) {
        unichar c = [line characterAtIndex:j];
        if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
              c == '_' || c == '.' || c == '$')) break;
        j++;
    }
    return j > i ? [line substringWithRange:NSMakeRange(i, j - i)] : nil;
}

static NSArray<NSString *> *nvmtl_exported_defs(NSString *ll)
{
    NSMutableArray<NSString *> *out = [NSMutableArray new];
    [ll enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        if (![line hasPrefix:@"define "]) return;
        NSRange at = [line rangeOfString:@"@"];
        if (at.location == NSNotFound) return;
        NSString *head = [line substringToIndex:at.location];
        for (NSString *k in @[@" internal ", @" private ", @" hidden ", @" available_externally "])
            if ([head rangeOfString:k].location != NSNotFound) return;
        NSString *s = nvmtl_sym_at(line);
        if (s.length && ![s hasPrefix:@"air."] && ![s hasPrefix:@"llvm."]) [out addObject:s];
    }];
    return out;
}

NSArray<NSString *> *nvmtl_externs_uncached(NSDictionary<NSString *, NSString *> *airs)
{
    if (!airs.count) return @[];
    NSMutableSet<NSString *> *declared = [NSMutableSet new], *defined = [NSMutableSet new];
    NSMutableSet *seen = [NSMutableSet new];
    for (NSString *fn in airs) {
        NSString *ll = airs[fn];
        if (!ll) continue;
        NSValue *key = [NSValue valueWithPointer:(__bridge const void *)ll];
        if ([seen containsObject:key]) continue;
        [seen addObject:key];
        [ll enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
            BOOL isDecl = [line hasPrefix:@"declare"];
            if (!isDecl && ![line hasPrefix:@"define"]) return;
            NSString *sym = nvmtl_sym_at(line);
            if (!sym.length || [sym hasPrefix:@"air."] || [sym hasPrefix:@"llvm."]) return;
            [(isDecl ? declared : defined) addObject:sym];
        }];
    }
    [declared minusSet:defined];
    return declared.allObjects;
}

NSSet<NSString *> *nvmtl_mtlb_extern_names_uncached(NSData *raw)
{
    NSMutableSet<NSString *> *out = [NSMutableSet new];
    const uint8_t *b = raw.bytes; NSUInteger n = raw.length;
    if (n < 0x28 || memcmp(b, "MTLB", 4) != 0) return out;
    uint64_t off = 0; memcpy(&off, b + 0x18, 8);
    if (off + 4 > n) return out;
    uint32_t count = 0; memcpy(&count, b + off, 4);
    NSUInteger pos = (NSUInteger)off + 4;
    for (uint32_t k = 0; k < count && pos + 4 <= n; k++) {
        uint32_t size = 0; memcpy(&size, b + pos, 4);
        if (size < 4 || pos + size > n) { nvlog("mtlb: function list entry %u runs past the container - stopping", k); break; }
        NSUInteger q = pos + 4, end = pos + size; NSString *name = nil; int type = -1;
        while (q + 4 <= end) {
            const uint8_t *tag = b + q; q += 4;
            if (!memcmp(tag, "ENDT", 4)) break;
            if (q + 2 > end) break;
            uint16_t len = 0; memcpy(&len, b + q, 2); q += 2;
            if (q + len > end) break;
            if (!memcmp(tag, "NAME", 4) && len) name = [[NSString alloc] initWithBytes:b + q length:strnlen((const char *)b + q, len) encoding:NSUTF8StringEncoding];
            else if (!memcmp(tag, "TYPE", 4) && len) type = b[q];
            q += len;
        }
        if (type == 5 && name.length) [out addObject:name];
        pos = end;
    }
    return out;
}
NSSet<NSString *> *nvmtl_mtlb_extern_names(NSData *raw) {
    if (!raw.length) return [NSSet set];
    static char key;
    @synchronized (raw) {
        NSSet *hit = objc_getAssociatedObject(raw, &key); if (hit) return hit;
        NSSet *r = [nvmtl_mtlb_extern_names_uncached(raw) copy];
        objc_setAssociatedObject(raw, &key, r, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return r;
    }
}

static char gExternsKey;
NSArray<NSString *> *nvmtl_externs_of_airs(NSDictionary<NSString *, NSString *> *airs) {
    if(!airs.count)return @[];
    if([airs isKindOfClass:NSMutableDictionary.class])return nvmtl_externs_uncached(airs);
    @synchronized(airs) {
        NSArray *hit=objc_getAssociatedObject(airs,&gExternsKey);if(hit)return hit;
        if ([airs isKindOfClass:NSClassFromString(@"NVMTLLazyAirs")]) {
            NSArray *empty = @[];
            objc_setAssociatedObject(airs, &gExternsKey, empty, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return empty;
        }
        NSArray *result=nvmtl_externs_uncached(airs);
        objc_setAssociatedObject(airs,&gExternsKey,result,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return result;
    }
}

uint32_t nvmtl_air_bitcode_flags(NSData *air) { return !air || air.length < 16 ? NVMTL_AIRF_KNOWN : nvmtl_air_facts_of(air).flags; }
static uint32_t nvmtl_air_bitcode_flags_scan(NSData *air) {
    uint32_t f = NVMTL_AIRF_KNOWN;
    if (memmem(air.bytes, air.length, "air.dyld_lib_table", 18)) f |= NVMTL_AIRF_DYLD_TABLE;
    if (memmem(air.bytes, air.length, "air.intersection_function_table", 31)) f |= NVMTL_AIRF_ISECT_TABLE;
    if (memmem(air.bytes, air.length, "air.visible_function_table", 26) ||
        memmem(air.bytes, air.length, "_visible_function_table", 23)) f |= NVMTL_AIRF_VFT_TABLE;
    return f;
}

NSString *nvmtl_fn_air(NVMTLFunction *fn) {
    if (!fn) return nil;
    if (fn->_air) return fn->_air;
    @synchronized (fn) {
        if (fn->_air) return fn->_air;
        NSString *ll = nil;
        if ([fn->_lib isKindOfClass:[NVMTLLibrary class]] && fn->_fname.length) {
            NVMTLLibrary *lib = (NVMTLLibrary *)fn->_lib;
            ll = lib->_airs[fn->_fname];
        }
        if (!ll && fn->_airBitcode.length) {
            ll = nvmtl_air_to_text(fn->_airBitcode);
        }
        if (ll) fn->_air = ll;
        return fn->_air;
    }
}

static NSData *nvmtl_lib_content_key(NSData *lib);
static NSData *nvmtl_library_content_key(NVMTLLibrary *lib) {
    NSData *raw = lib->_raw;
    if (!raw.length) return nil;
    @synchronized (raw) { return lib->_libKey ?: (lib->_libKey = nvmtl_lib_content_key(raw)); }
}
// A module that calls visible functions of its own library names them only; linking takes their bodies from the library, so the
// key of the caller must cover the library.
static void nvmtl_hash_with_library(NVMTLFunction *fn, NSData *air) {
    const nvmtl_air_facts f = nvmtl_air_facts_of(air);
    memcpy(fn->_bcHash, f.sha, 32);
    if (!f.callsOwnLibrary || ![fn->_lib isKindOfClass:[NVMTLLibrary class]]) return;
    NSData *key = nvmtl_library_content_key((NVMTLLibrary *)fn->_lib);
    if (!key) return;
    uint8_t two[64]; memcpy(two, fn->_bcHash, 32); memcpy(two + 32, key.bytes, 32);
    nvmtl_fsc_sha256(two, sizeof two, fn->_bcHash);
}
BOOL nvmtl_fn_bitcode_hash(NVMTLFunction *fn, uint8_t out[32]) {
    if (!fn || !out) return NO;
    if (fn->_bcHashed) { memcpy(out, fn->_bcHash, 32); return YES; }
    @synchronized (fn) {
        if (fn->_bcHashed) { memcpy(out, fn->_bcHash, 32); return YES; }
        if (fn->_hashSpirv && fn->_spirv.length) {
            nvmtl_fsc_sha256(fn->_spirv.bytes, fn->_spirv.length, fn->_bcHash);
            fn->_bcHashed = YES;
        } else if (fn->_isLinked) {
            if (fn->_air.length) {
                NSData *u = [fn->_air dataUsingEncoding:NSUTF8StringEncoding];
                if (u.length) { nvmtl_fsc_sha256(u.bytes, u.length, fn->_bcHash); fn->_bcHashed = YES; }
            } else if (fn->_spirv.length) {
                nvmtl_fsc_sha256(fn->_spirv.bytes, fn->_spirv.length, fn->_bcHash);
                fn->_bcHashed = YES;
            }
        } else {
            NSData *src = fn->_airBitcode;
            if (!src.length && [fn->_lib isKindOfClass:[NVMTLLibrary class]] && fn->_fname.length) {
                NVMTLLibrary *lib = (NVMTLLibrary *)fn->_lib;
                src = lib->_fns[fn->_fname];
                if (!src.length && [lib->_airs respondsToSelector:@selector(bitcodeForKey:)])
                    src = [(id)lib->_airs performSelector:@selector(bitcodeForKey:) withObject:fn->_fname];
            }
            if (src.length) {
                nvmtl_hash_with_library(fn, src);
                fn->_bcHashed = YES;
            } else if (fn->_air.length) {
                NSData *u = [fn->_air dataUsingEncoding:NSUTF8StringEncoding];
                if (u.length) { nvmtl_hash_with_library(fn, u); fn->_bcHashed = YES; }
            } else if (fn->_spirv.length) {
                nvmtl_fsc_sha256(fn->_spirv.bytes, fn->_spirv.length, fn->_bcHash);
                fn->_bcHashed = YES;
            }
        }
        if (fn->_bcHashed) { memcpy(out, fn->_bcHash, 32); return YES; }
    }
    return NO;
}

static void nvmtl_sha256_update_fc(CC_SHA256_CTX *ctx, NSDictionary *fc) {
    uint32_t cnt = (uint32_t)(fc ? fc.count : 0);
    CC_SHA256_Update(ctx, &cnt, sizeof cnt);
    if (!cnt) return;
    NSArray *sortedKeys = [fc.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (id k in sortedKeys) {
        NSString *ks = [k description];
        const char *ku = ks.UTF8String ?: "";
        uint32_t kl = (uint32_t)strlen(ku);
        CC_SHA256_Update(ctx, &kl, sizeof kl);
        CC_SHA256_Update(ctx, ku, kl);
        id val = fc[k];
        if ([val isKindOfClass:[NSArray class]]) {
            NSArray *a = (NSArray *)val;
            uint32_t n = (uint32_t)a.count;
            CC_SHA256_Update(ctx, &n, sizeof n);
            uint8_t buf[64];
            for (uint32_t i = 0; i < n; ) {
                uint32_t chunk = (n - i > sizeof buf) ? (uint32_t)sizeof buf : (n - i);
                for (uint32_t j = 0; j < chunk; j++) buf[j] = (uint8_t)[a[i + j] unsignedCharValue];
                CC_SHA256_Update(ctx, buf, chunk);
                i += chunk;
            }
        }
    }
}

BOOL nvmtl_fn_stage_key(NVMTLFunction *fn, uint8_t out[32]) {
    if (!fn || !out) return NO;
    if (fn->_stageKeyValid) { memcpy(out, fn->_stageKey, 32); return YES; }
    uint8_t bc[32];
    if (!nvmtl_fn_bitcode_hash(fn, bc)) return NO;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    static const char tag[4] = {'F','N','K','2'};
    CC_SHA256_Update(&ctx, tag, 4);
    CC_SHA256_Update(&ctx, bc, 32);
    const char *st = fn->_stage ? fn->_stage.UTF8String : "";
    uint32_t sl = (uint32_t)strlen(st);
    CC_SHA256_Update(&ctx, &sl, sizeof sl);
    CC_SHA256_Update(&ctx, st, sl);
    const char *nm = fn->_fname ? fn->_fname.UTF8String : "";
    uint32_t nl = (uint32_t)strlen(nm);
    CC_SHA256_Update(&ctx, &nl, sizeof nl);
    CC_SHA256_Update(&ctx, nm, nl);
    const char *sn = fn->_specName ? fn->_specName.UTF8String : "";
    uint32_t snl = (uint32_t)strlen(sn);
    CC_SHA256_Update(&ctx, &snl, sizeof snl);
    CC_SHA256_Update(&ctx, sn, snl);
    nvmtl_sha256_update_fc(&ctx, fn->_fc);
    uint8_t unroll = (fn->_airBitcode.length && nvmtl_air_unroll_wanted(fn->_airBitcode)) ? 1u : 0u;
    CC_SHA256_Update(&ctx, &unroll, 1);
    CC_SHA256_Final(fn->_stageKey, &ctx);
    fn->_stageKeyValid = YES;
    memcpy(out, fn->_stageKey, 32);
    return YES;
}

/* The key of what a program can ask about a function: reflection, names, argument types. A linked function gets the key of its pipeline
 * (nvmtlBuildComputePSO): a process that finds the pipeline in the store never links, and has to find these by something it knows. */
BOOL nvmtl_fn_refl_key(NVMTLFunction *fn, uint8_t out[32]) {
    if (fn && fn->_reflKey) { memcpy(out, fn->_reflKey.bytes, 32); return YES; }
    return nvmtl_fn_stage_key(fn, out);
}

static void nvmtl_make_entry_fsc_key(NSData *air, NSString *stage, uint8_t out[32]) {
    uint8_t bc[32];
    nvmtl_fsc_sha256(air.bytes, air.length, bc);
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    static const char tag[4] = {'E','N','T','1'};
    CC_SHA256_Update(&ctx, tag, 4);
    CC_SHA256_Update(&ctx, bc, 32);
    const char *st = stage ? stage.UTF8String : "";
    uint32_t sl = (uint32_t)strlen(st);
    CC_SHA256_Update(&ctx, &sl, sizeof sl);
    CC_SHA256_Update(&ctx, st, sl);
    uint8_t unroll = nvmtl_air_unroll_wanted(air) ? 1u : 0u;
    CC_SHA256_Update(&ctx, &unroll, 1);
    CC_SHA256_Final(out, &ctx);
}

static void nvmtl_make_refl_fsc_key(NVMTLFunction *fn, uint8_t out[32]) {
    uint8_t sk[32] = {0};
    nvmtl_fn_refl_key(fn, sk);
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    static const char tag[5] = {'R','E','F','L','1'};
    CC_SHA256_Update(&ctx, tag, 5);
    CC_SHA256_Update(&ctx, sk, 32);
    CC_SHA256_Final(out, &ctx);
}

// ---- cache files that prove they are whole (nvmtl_cache_file.h) ----
// Every translated-shader entry is written as payload+footer and read back only when the footer agrees, so a torn,
// truncated or older-format file is a miss (and is removed), never a shader.
static _Atomic unsigned long gCacheRefused;
static NSData *nvmtl_cache_read(NSString *path) {
    if (!path) return nil;
    size_t n = 0; nvmtl_cf_status st = NVMTL_CF_MISSING;
    uint8_t *b = nvmtl_cf_read(path.fileSystemRepresentation, &n, &st);
    if (!b) {
        if (st != NVMTL_CF_MISSING) {
            unsigned long k = atomic_fetch_add(&gCacheRefused, 1) + 1;
            if (!(k & (k - 1))) nvlog("shader cache: refused and removed %s: %s [%lu refused so far]", path.lastPathComponent.UTF8String, nvmtl_cf_why(st), k);
        }
        return nil;
    }
    if (n == 0) { free(b); return [NSData data]; }
    return [NSData dataWithBytesNoCopy:b length:n freeWhenDone:YES];
}
// 0 on success, else the errno
static int nvmtl_cache_write(NSString *path, NSData *d) {
    if (!path || !d) return EINVAL;
    // Sandboxed processes can write and rename in their private cache dir while Seatbelt denies F_FULLFSYNC/fsync.
    // The VCF1 length+FNV-1a footer still discards incomplete entries after a crash.
    return nvmtl_cf_write_latched(path.fileSystemRepresentation, d.bytes, d.length,
                                  nvmtl_is_sandboxed(), nvmtl_cf_process_sync_latch());
}

/* Shared spvcache store helper: writes atomically via VCF1 and accounts every written byte
 * toward gSpvAdded + triggers nvmtl_spvcache_trim_async so NVMTL_SPVCACHE_MAX_MB stays bounded. */
static int nvmtl_spvcache_store(NSString *path, NSData *d) {
    const int werr = nvmtl_cache_write(path, d);
    if (werr == 0) {
        atomic_fetch_add_explicit(&gSpvAdded, (unsigned long long)(d.length + NVMTL_CF_FOOTER), memory_order_relaxed);
        NSString *dir = [path stringByDeletingLastPathComponent];
        if (dir.length) nvmtl_spvcache_trim_async(dir);
    }
    return werr;
}

// Distinct library objects can share the same AIR digest, stage and translator tag.
static NSData *nvmtl_spv_cached(NSString *path) {
    if (!path) return nil;
    NSData *data = [nvmtl_memo() objectForKey:path];
    if (data) return nvmtl_is_spirv(data) ? data : nil;
    data = nvmtl_cache_read(path);
    if (!nvmtl_is_spirv(data)) return nil;
    [nvmtl_memo() setObject:data forKey:path cost:data.length];
    nvmtl_cache_touch(path);
    return data;
}

// A module the translator refuses is refused again on every launch, and finding that out took 23 s for one real kernel.
// The reason is kept in the cache of translated shaders, under a key that holds the translator's build, so an update asks again.
#define NVMTL_REFUSAL_KEEP_MS 200   // chosen: a quicker refusal is not worth a file
static NSString *nvmtl_refusal_key(NSString *ll, NSString *stage, const uint32_t *idx, const uint32_t *sizes,
                                   const uint8_t *const *payloads, size_t n) {
    if (getenv("NVMTL_SPVCACHE_OFF") || getenv("NVMTL_FC_FAIL_DUMP") || getenv("NVMTL_FC_DUMP_ALL")) return nil;
    NVMTLAirDigest *ad = nvmtl_air_state(ll);
    if (!ad) return nil;
    NSMutableData *tail = [NSMutableData dataWithBytes:stage.UTF8String length:strlen(stage.UTF8String) + 1];
    for (size_t k = 0; k < n; k++) {
        [tail appendBytes:&idx[k] length:sizeof idx[k]]; [tail appendBytes:&sizes[k] length:sizeof sizes[k]];
        if (sizes[k] && payloads[k]) [tail appendBytes:payloads[k] length:sizes[k]];
    }
    nvmtl_air_caps(ll.UTF8String);
    // Old refusals predate the LLVM retry. Leave positive cache entries alone.
    NSString *tag = nvmtl_vk_heap_extended() ? @"no4" : @"no3";
    NSString *file = nvmtl_fscache_active() ? nil : nvmtl_spvcache_path_air(ad, tail, tag);
    return file ?: nvmtl_spvcache_memo_key_air(ad, tail, tag);
}
static NSString *nvmtl_known_refusal(NSString *key) {
    if (!key) return nil;
    NSData *d = [nvmtl_memo() objectForKey:key];
    if (!d) {
        if ([key hasPrefix:@"/"]) { if ((d = nvmtl_cache_read(key))) nvmtl_cache_touch(key); }
        else if (nvmtl_fscache_active()) {
            nvmtl_fsc_t *fsc = nvmtl_fsc_global(); nvmtl_fsc_slice_t sl = {0};
            uint8_t k[32]; nvmtl_fsc_sha256(key.UTF8String, strlen(key.UTF8String), k);
            if (fsc && nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, k, &sl)) { d = [NSData dataWithBytes:sl.data length:sl.size]; nvmtl_fsc_release(&sl); }
        }
        if (d) [nvmtl_memo() setObject:d forKey:key cost:d.length];
    }
    return d.length ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
}
static void nvmtl_note_refusal(NSString *key, const char *why, uint64_t since) {
    if (!key || !why[0] || clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - since < NVMTL_REFUSAL_KEEP_MS * 1000000ull) return;
    NSData *d = [NSData dataWithBytes:why length:strlen(why)];
    [nvmtl_memo() setObject:d forKey:key cost:d.length];
    if ([key hasPrefix:@"/"]) { nvmtl_cache_io(^{ (void)nvmtl_spvcache_store(key, d); }); return; }
    nvmtl_fsc_t *fsc = nvmtl_fscache_active() ? nvmtl_fsc_global() : NULL;
    uint8_t k[32]; nvmtl_fsc_sha256(key.UTF8String, strlen(key.UTF8String), k);
    if (fsc) (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, k, d.bytes, d.length, NVMTL_FSC_PUT_ASYNC);
}

NSData *nvmtl_compile_library_entry(NSData *air, NSString *ll, NSString *stage, NSString *name, NSString **error) {
    if (!air || !stage) { if (error) *error = @"missing entry or stage"; return nil; }
    if (air.length >= 20 && *(const uint32_t *)air.bytes == 0x07230203u) return air;
    uint64_t t0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (nvmtl_fscache_active() && !getenv("NVMTL_SPVCACHE_OFF")) {
        nvmtl_fsc_t *fsc = nvmtl_fsc_global();
        uint8_t fkey[32];
        nvmtl_make_entry_fsc_key(air, stage, fkey);
        if (fsc) {
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, fkey, &sl)) {
                NSData *hit = (sl.size >= 20 && (sl.size % 4) == 0 && *(const uint32_t *)sl.data == 0x07230203u)
                            ? [NSData dataWithBytes:sl.data length:sl.size] : nil;
                nvmtl_fsc_release(&sl);
                if (hit) {
                    gSpvHit++;
                    return hit;
                }
            }
        }
        nvmtl_fsc_inflight_t *ift = fsc ? nvmtl_fsc_inflight_table(fsc) : NULL;
        nvmtl_fsc_inflight_token_t tok = {0};
        int peer_rc = 0; void *peer_ptr = NULL;
        if (ift) {
            nvmtl_fsc_inflight_status_t st = nvmtl_fsc_inflight_begin(ift, NVMTL_FSC_REC_STAGE_COMPILED, fkey, &tok, &peer_rc, &peer_ptr);
            if (st != NVMTL_FSC_INFLIGHT_OWNER) {
                nvmtl_fsc_slice_t sl = {0};
                if (st == NVMTL_FSC_INFLIGHT_DONE && nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, fkey, &sl)) {
                    NSData *hit = (sl.size >= 20 && (sl.size % 4) == 0 && *(const uint32_t *)sl.data == 0x07230203u)
                                ? [NSData dataWithBytes:sl.data length:sl.size] : nil;
                    nvmtl_fsc_release(&sl);
                    if (hit) { gSpvHit++; return hit; }
                }
                if (st == NVMTL_FSC_INFLIGHT_FAILED) {
                    if (error) *error = @"entry translation failed (coalesced)";
                    return nil;
                }
            }
        }
        if (!ll) ll = nvmtl_air_to_text(air);
        if (!ll || !nvmtl_xlate_ready()) {
            if (ift && tok._node) nvmtl_fsc_inflight_end(ift, &tok, -1, NULL);
            if (error) *error = @"missing AIR or translator";
            return nil;
        }
        uint8_t *spv = NULL; size_t spvn = 0; char err[512] = { 0 };
        gSpvMiss++;
        NSString *rk = nvmtl_refusal_key(ll, stage, NULL, NULL, NULL, 0), *known = nvmtl_known_refusal(rk);
        if (known) {
            if (ift && tok._node) nvmtl_fsc_inflight_end(ift, &tok, -1, NULL);
            nvlog("library: translate %s (%s) refused before: %s", name.UTF8String, stage.UTF8String, known.UTF8String);
            if (error) *error = known;
            return nil;
        }
        const uint64_t tx = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        int attempts = 0;
        if (NVMTL_TRANSLATE(ll.UTF8String, NULL, NULL, NULL, 0, nil, NO, err, sizeof err,
                (++attempts, xlate(air_text_, stage.UTF8String, &spv, &spvn, air_error_, air_capacity_))) != 0) {
            if (attempts >= 2) nvmtl_note_refusal(rk, err, tx);
            if (ift && tok._node) nvmtl_fsc_inflight_end(ift, &tok, -1, NULL);
            nvlog("library: translate %s (%s) FAILED: %s", name.UTF8String, stage.UTF8String, err);
            if (error) *error = @(err);
            return nil;
        }
        NSData *spvData = [NSData dataWithBytes:spv length:spvn];
        if (xlate_free) xlate_free(spv, spvn);
        if (fsc && nvmtl_is_spirv(spvData)) {
            if (nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, fkey, spvData.bytes, spvData.length, NVMTL_FSC_PUT_ASYNC) == NVMTL_FSC_OK)
                gSpvStored++;
        }
        if (ift && tok._node) nvmtl_fsc_inflight_end(ift, &tok, 0, NULL);
        { double ms = (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6;
          nvtrace("XLATE %s %s %zu B %.1f ms miss", name.UTF8String, stage.UTF8String, (size_t)spvData.length, ms); }
        return spvData;
    }
    if (!ll || !nvmtl_xlate_ready()) { if(error)*error=@"missing entry or translator"; return nil; }
        NSString *spvp = nvmtl_spvcache_path(air, stage);
        NSString *memoKey = getenv("NVMTL_SPVCACHE_OFF") ? nil : spvp;
        NSData *spvData = nvmtl_spv_cached(memoKey);
        int hit = spvData != nil;
        uint8_t *spv = NULL; size_t spvn = 0; char err[512] = { 0 };
        if (hit) gSpvHit++;
        else {
            gSpvMiss++;
            NSString *rk = nvmtl_refusal_key(ll, stage, NULL, NULL, NULL, 0), *known = nvmtl_known_refusal(rk);
            if (known) { nvlog("library: translate %s (%s) refused before: %s", name.UTF8String, stage.UTF8String, known.UTF8String); if (error) *error = known; return nil; }
            const uint64_t tx = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
            int attempts = 0;
            if (NVMTL_TRANSLATE(ll.UTF8String, NULL, NULL, NULL, 0, nil, NO, err, sizeof err,
                    (++attempts, xlate(air_text_, stage.UTF8String, &spv, &spvn, air_error_, air_capacity_))) != 0) {
                if (attempts >= 2) nvmtl_note_refusal(rk, err, tx);
                nvlog("library: translate %s (%s) FAILED: %s", name.UTF8String, stage.UTF8String, err); if (error) *error = @(err); return nil;
            }
            spvData = [NSData dataWithBytes:spv length:spvn];
            // <wtl>
            if (spvp) {
                if (memoKey && nvmtl_is_spirv(spvData)) [nvmtl_memo() setObject:spvData forKey:memoKey cost:spvData.length];
                NSData *stored = [spvData copy]; NSString *file = [spvp copy];
                nvmtl_cache_io(^{
                    const int werr = nvmtl_spvcache_store(file, stored);
                    if (werr == 0) {
                        gSpvStored++;
                    } else if (werr > 0) {
                        nvlog("spvcache: STORE FAILED %s (%zu bytes): %s", file.lastPathComponent.UTF8String,
                              (size_t)stored.length, strerror(werr));
                    }
                });
            }
            // </wtl>
        }
        if (spv && xlate_free) xlate_free(spv, spvn);
        { double ms = (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6;
          nvtrace("XLATE %s %s %zu B %.1f ms %s", name.UTF8String, stage.UTF8String, (size_t)spvData.length, ms, hit ? "hit" : "miss"); }
        nvlog("library: %s (%s) -> %zu bytes of SPIR-V (%s)", name.UTF8String, stage.UTF8String, (size_t)spvData.length, hit ? "cache hit" : "translated");
        if (getenv("NVMTL_REFLECT") && xlate_refl) {
            uint8_t *j = NULL; size_t jn = 0; char je[512] = { 0 };
            if (NVMTL_TRANSLATE(ll.UTF8String, NULL, NULL, NULL, 0, nil, NO, je, sizeof je,
                    xlate_refl(air_text_, stage.UTF8String, &j, &jn, air_error_, air_capacity_)) == 0) {
                NSString *js = [[NSString alloc] initWithBytes:j length:jn encoding:NSUTF8StringEncoding];
                NSRange ab = [js rangeOfString:@"argument_buffer_fields"];
                if (ab.location != NSNotFound) {
                    NSUInteger end = MIN(js.length, ab.location + 400);
                    nvlog("reflect %s: %s", name.UTF8String, [[js substringWithRange:NSMakeRange(ab.location, end - ab.location)] UTF8String]);
                } else nvlog("reflect %s: no argument_buffer_fields in %zu bytes of reflection", name.UTF8String, jn);
                if (xlate_free) xlate_free(j, jn);
            } else nvlog("reflect %s FAILED: %s", name.UTF8String, je);
        }
    nvlog("library entry: spvcache %lu hit, %lu miss, %lu stored", gSpvHit, gSpvMiss, gSpvStored);
    return spvData;
}

NSDictionary<NSString *, NSData *> *nvmtl_index_metallib_uncached(NSData *lib, NSDictionary **stageOut, NSDictionary **airOut, NSMutableArray *rec)
{
    if (stageOut) *stageOut = nil;
    if (airOut) *airOut = nil;
    NSMutableDictionary<NSString *, NSData *> *out = [NSMutableDictionary dictionary];
    NSMutableDictionary *stages = [NSMutableDictionary new], *airs = [NSMutableDictionary new];
    const uint8_t *b = lib.bytes; NSUInteger n = lib.length, found = 0, visible = 0;
    for (NSUInteger i = 0; i + 20 <= n; i++) {
        if (!(b[i] == 0xde && b[i+1] == 0xc0 && b[i+2] == 0x17 && b[i+3] == 0x0b)) continue;
        uint32_t off = 0, size = 0;
        memcpy(&off, b + i + 8, 4); memcpy(&size, b + i + 12, 4);
        if ((NSUInteger)off + size == 0 || i + off + size > n) continue;
        found++;
        NSData *air = [NSData dataWithBytes:b + i length:off + size];
        NSString *ll = nvmtl_air_to_text(air);
        if (!ll) continue;
        NSString *name = nil, *stage = nil;
        if (!nvmtl_entry_of(ll, &name, &stage)) {
            NSArray<NSString *> *vis = nvmtl_visible_of(ll);
            for (NSString *v in vis) { airs[v] = ll; stages[v] = @"visible"; }
            if (vis.count) [rec addObject:@[@(i), vis, @"visible"]];
            if (vis.count) { visible += vis.count; continue; }
            if (n > 0x0A && memcmp(b, "MTLB", 4) == 0 && b[0x0A] == 2) {
                NSArray<NSString *> *ex = nvmtl_exported_defs(ll);
                for (NSString *v in ex) { airs[v] = ll; stages[v] = @"visible"; }
                if (ex.count) {
                    [rec addObject:@[@(i), ex, @"visible"]];
                    visible += ex.count;
                    nvlog("library: dynamic-library blob %lu exports %lu function(s): %s", (unsigned long)found,
                          (unsigned long)ex.count, [[ex componentsJoinedByString:@","] UTF8String]);
                    continue;
                }
            }
            nvlog("library: blob %lu has no air entry-point metadata and no visible functions", (unsigned long)found);
            continue;
        }
        out[name] = air;
        stages[name] = stage;
        airs[name] = ll;
        [rec addObject:@[@(i), name, stage]];
        i += off + size - 1;
    }
    nvlog("library: metallib %lu bytes, %lu bitcode blobs, %lu entries indexed, %lu visible"
          " | aircache %lu hit, %lu miss, %lu stored | spvcache %lu hit, %lu miss, %lu stored (%s)",
          (unsigned long)n, (unsigned long)found, (unsigned long)out.count, (unsigned long)visible,
          gAirHit, gAirMiss, gAirStored, gSpvHit, gSpvMiss, gSpvStored, nvmtl_aircache_dir().UTF8String ?: "(none)");
    if (stageOut) *stageOut = [stages copy];
    if (airOut) *airOut = [airs copy];
    return (out.count || visible) ? [out copy] : nil;
}

static NSString *nvmtl_idx_path(NSData *key) {
    NSMutableString *h = [NSMutableString stringWithString:@"idx2-"]; const uint8_t *d = key.bytes;
    for (NSUInteger i = 0; i < key.length; i++) [h appendFormat:@"%02x", d[i]];
    return [nvmtl_aircache_dir() stringByAppendingPathComponent:[h stringByAppendingString:@".plist"]];
}
static _Atomic unsigned long gLazyLibs, gLazyNames, gLazyForced, gLazyFail;
@interface NVMTLLazyAirs : NSDictionary { NSDictionary *_slot; NSArray *_blob; NSMutableArray *_text; NSDictionary *_ftypes; os_unfair_lock _lk; }
- (instancetype)initWithSlots:(NSDictionary *)slot blobs:(NSArray *)blob;
- (instancetype)initWithSlots:(NSDictionary *)slot blobs:(NSArray *)blob ftypes:(NSDictionary *)ftypes;
- (NSData *)bitcodeForKey:(id)key;
- (uint8_t)mtlbTypeTagForKey:(id)key;
- (NSUInteger)blobBytes;
@end
@implementation NVMTLLazyAirs
- (instancetype)initWithObjects:(const id [])o forKeys:(const id<NSCopying> [])k count:(NSUInteger)n { return self; }
- (instancetype)initWithSlots:(NSDictionary *)slot blobs:(NSArray *)blob {
    return [self initWithSlots:slot blobs:blob ftypes:nil];
}
- (instancetype)initWithSlots:(NSDictionary *)slot blobs:(NSArray *)blob ftypes:(NSDictionary *)ftypes {
    if (!(self = [super init])) return nil;
    _slot = [slot copy]; _blob = [blob copy]; _ftypes = [ftypes copy]; _lk = OS_UNFAIR_LOCK_INIT;
    _text = [NSMutableArray arrayWithCapacity:blob.count];
    for (NSUInteger i = 0; i < blob.count; i++) [_text addObject:(id)kCFNull];
    const unsigned long libs = atomic_fetch_add(&gLazyLibs, 1) + 1; atomic_fetch_add(&gLazyNames, slot.count);
    if (!(libs & (libs - 1))) nvlog("lazy air: %lu disk-indexed libraries hold %lu names, %lu texts decoded on first use, %lu failed",
                                    libs, atomic_load(&gLazyNames), atomic_load(&gLazyForced), atomic_load(&gLazyFail));
    return self;
}
- (NSData *)bitcodeForKey:(id)key {
    NSNumber *s = _slot[key]; if (!s) return nil;
    NSUInteger i = s.unsignedIntegerValue;
    return i < _blob.count ? _blob[i] : nil;
}
- (uint8_t)mtlbTypeTagForKey:(id)key {
    NSNumber *t = _ftypes[key];
    return t ? (uint8_t)t.unsignedCharValue : 0u;
}
- (NSUInteger)count { return _slot.count; }
- (NSEnumerator *)keyEnumerator { return [_slot keyEnumerator]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)st objects:(id __unsafe_unretained [])buf count:(NSUInteger)len {
    return [_slot countByEnumeratingWithState:st objects:buf count:len];
}
- (id)copyWithZone:(NSZone *)z { return self; }
- (NSUInteger)blobBytes { NSUInteger n = 0; for (NSData *d in _blob) n += d.length; return n; }
- (id)objectForKey:(id)key {
    NSNumber *s = _slot[key]; if (!s) return nil;
    const NSUInteger i = s.unsignedIntegerValue;
    os_unfair_lock_lock(&_lk); id t = _text[i]; os_unfair_lock_unlock(&_lk);
    if (t != (id)kCFNull) return t;
    NSString *ll = nvmtl_air_to_text(_blob[i]);
    if (!ll) {
        atomic_fetch_add(&gLazyFail, 1);
        nvlog("lazy air: blob %lu (asked as \"%s\") has no text - the function is absent, as in the uncached index",
              (unsigned long)i, [key description].UTF8String);
        return nil;
    }
    os_unfair_lock_lock(&_lk);
    if (_text[i] == (id)kCFNull) { _text[i] = ll; atomic_fetch_add(&gLazyForced, 1); } else ll = _text[i];
    os_unfair_lock_unlock(&_lk);
    const unsigned long f = atomic_load(&gLazyForced);
    if (!(f & (f - 1))) nvlog("lazy air: %lu texts decoded on first use across %lu disk-indexed libraries holding %lu names (%lu failed)",
                              f, atomic_load(&gLazyLibs), atomic_load(&gLazyNames), atomic_load(&gLazyFail));
    return ll;
}
@end
static NSDictionary *nvmtl_index_from_record(NSData *lib, NSDictionary *rec, NSDictionary **stageOut, NSDictionary **airOut, NSArray **extOut) {
    NSArray *blobs = rec[@"blobs"], *ext = rec[@"externs"];
    if (![blobs isKindOfClass:NSArray.class] || ![ext isKindOfClass:NSArray.class] || ![rec[@"length"] isEqual:@(lib.length)] || !blobs.count) return nil;
    NSMutableDictionary *out = [NSMutableDictionary new], *stages = [NSMutableDictionary new], *airs = [NSMutableDictionary new];
    const uint8_t *b = lib.bytes; NSUInteger n = lib.length, visible = 0;
    const int lazy = !getenv("NVMTL_NO_LAZYAIR"); NSMutableArray *blob = [NSMutableArray new];
    const int nocopy = !getenv("NVMTL_NO_NOCOPY");
    static _Atomic int nocopySaid;
    if (nocopy && !atomic_exchange(&nocopySaid, 1)) nvlog("library index: disk-indexed blobs reference the container bytes (no copy; NVMTL_NO_NOCOPY=1 copies)");
    for (NSArray *e in blobs) {
        if (![e isKindOfClass:NSArray.class] || e.count != 3 || ![e[0] isKindOfClass:NSNumber.class]) return nil;
        NSUInteger i = [e[0] unsignedIntegerValue];
        if (i + 20 > n || !(b[i] == 0xde && b[i+1] == 0xc0 && b[i+2] == 0x17 && b[i+3] == 0x0b)) return nil;
        uint32_t off = 0, size = 0; memcpy(&off, b + i + 8, 4); memcpy(&size, b + i + 12, 4);
        if ((NSUInteger)off + size == 0 || i + off + size > n) return nil;
        NSData *air = nocopy ? [[NSData alloc] initWithBytesNoCopy:(void *)(b + i) length:off + size deallocator:^(void *p, NSUInteger l) { (void)lib; }]
                             : [NSData dataWithBytes:b + i length:off + size];
        id ll = nil;
        if (lazy) { ll = @(blob.count); [blob addObject:air]; }
        else { ll = nvmtl_air_to_text(air); if (!ll) return nil; }
        if ([e[1] isKindOfClass:NSArray.class]) { for (NSString *v in e[1]) { airs[v] = ll; stages[v] = @"visible"; visible++; } }
        else if ([e[1] isKindOfClass:NSString.class] && [e[2] isKindOfClass:NSString.class]) { out[e[1]] = air; stages[e[1]] = e[2]; airs[e[1]] = ll; }
        else return nil;
    }
    if (!out.count && !visible) return nil;
    *stageOut = [stages copy]; *extOut = ext;
    *airOut = lazy ? [[NVMTLLazyAirs alloc] initWithSlots:airs blobs:blob] : [airs copy];
    return [out copy];
}
/* Direct zero-LLVM binary parser for Apple MTLB containers (0 libLLVM.dylib, 0 libnvmtl_translate.dylib). */
static NSDictionary *nvmtl_index_metallib_binary(NSData *lib, NSDictionary **stageOut, NSDictionary **airOut) {
    const uint8_t *b = (const uint8_t *)lib.bytes;
    const NSUInteger n = lib.length;
    if (!b || n < 0x58 || memcmp(b, "MTLB", 4) != 0) return nil;
    /* Dynamic libraries (type byte at 0x0A == 2) may export non-entry symbols inside bitcode; let uncached fallback handle them if needed. */
    uint64_t f_off = 0, f_sz = 0, b_off = 0, b_sz = 0;
    memcpy(&f_off, b + 0x18, 8);
    memcpy(&f_sz,  b + 0x20, 8);
    memcpy(&b_off, b + 0x48, 8);
    memcpy(&b_sz,  b + 0x50, 8);
    if (f_off > n || n - f_off < 4 || f_sz > (n - f_off - 4) || b_off > n || b_sz > n - b_off) return nil;
    uint32_t count = 0;
    memcpy(&count, b + f_off, 4);
    if (count == 0 || count > 65536u) return nil;
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:count];
    NSMutableDictionary *stages = [NSMutableDictionary dictionaryWithCapacity:count];
    NSMutableDictionary *slots = [NSMutableDictionary dictionaryWithCapacity:count];
    NSMutableDictionary *ftypes = [NSMutableDictionary dictionaryWithCapacity:count];
    NSMutableArray *blobs = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray *externs = [NSMutableArray new];
    NSMutableDictionary *blobIndexByOff = [NSMutableDictionary dictionaryWithCapacity:count];
    const NSUInteger fEnd = (NSUInteger)(f_off + 4 + f_sz);
    NSUInteger pos = (NSUInteger)f_off + 4;
    NSUInteger visible = 0;
    for (uint32_t k = 0; k < count && pos + 4 <= fEnd; k++) {
        uint32_t esize = 0;
        memcpy(&esize, b + pos, 4);
        if (esize < 4 || (NSUInteger)esize > fEnd - pos) return nil;
        NSUInteger q = pos + 4, end = pos + esize;
        NSString *name = nil;
        int ftype = -1;
        BOOL hasOfft = NO, hasMdsz = NO;
        uint64_t bcRel = 0, mdsz = 0;
        while (q + 4 <= end) {
            const uint8_t *tag = b + q; q += 4;
            if (memcmp(tag, "ENDT", 4) == 0) break;
            if (q + 2 > end) break;
            uint16_t tlen = 0;
            memcpy(&tlen, b + q, 2); q += 2;
            if (q + tlen > end) break;
            if (memcmp(tag, "NAME", 4) == 0 && tlen) {
                name = [[NSString alloc] initWithBytes:b + q length:strnlen((const char *)b + q, tlen) encoding:NSUTF8StringEncoding];
            } else if (memcmp(tag, "TYPE", 4) == 0 && tlen >= 1) {
                ftype = (int)b[q];
            } else if (memcmp(tag, "OFFT", 4) == 0 && tlen == 24) {
                memcpy(&bcRel, b + q + 16, 8);
                hasOfft = YES;
            } else if (memcmp(tag, "MDSZ", 4) == 0 && tlen == 8) {
                memcpy(&mdsz, b + q, 8);
                hasMdsz = YES;
            }
            q += tlen;
        }
        pos = end;
        if (!name.length) continue;
        if (ftype == 5) {
            [externs addObject:name];
            if (!hasOfft || !hasMdsz || bcRel > b_sz || mdsz < 20 || mdsz > b_sz - bcRel) continue;
        } else if (!hasOfft || !hasMdsz || bcRel > b_sz || mdsz < 20 || mdsz > b_sz - bcRel) {
            return nil;
        }
        const NSUInteger absOff = (NSUInteger)(b_off + bcRel);
        if (absOff + 20 > n || !(b[absOff] == 0xde && b[absOff+1] == 0xc0 && b[absOff+2] == 0x17 && b[absOff+3] == 0x0b)) {
            if (ftype == 5) continue;
            return nil;
        }
        uint32_t woff = 0, wsize = 0;
        memcpy(&woff, b + absOff + 8, 4);
        memcpy(&wsize, b + absOff + 12, 4);
        const uint64_t wsum = (uint64_t)woff + (uint64_t)wsize;
        NSUInteger bcLen = (wsum > 0 && wsum <= (uint64_t)(n - absOff)) ? (NSUInteger)wsum : (NSUInteger)mdsz;
        NSNumber *offKey = @(absOff);
        NSNumber *slotIdx = blobIndexByOff[offKey];
        NSData *air = nil;
        if (slotIdx) {
            air = blobs[slotIdx.unsignedIntegerValue];
        } else {
            air = [[NSData alloc] initWithBytesNoCopy:(void *)(b + absOff) length:bcLen deallocator:^(void *p, NSUInteger l) { (void)p; (void)l; (void)lib; }];
            slotIdx = @(blobs.count);
            [blobs addObject:air];
            blobIndexByOff[offKey] = slotIdx;
        }
        NSString *stage = nil;
        switch (ftype) {
            case 0: stage = @"vertex"; break;
            case 1: stage = @"fragment"; break;
            case 2: stage = @"kernel"; break;
            case 3: /* dylib export */
            case 4: /* visible / stitchable (IconRendering, RenderBox, CoreImage) */
            case 5: /* CoreImage extern (also recorded in externs above) */
            case 6: /* intersection (mtlbTypeTag=7 -> MTLFunctionTypeIntersection) */
                stage = @"visible"; break;
            case 7: stage = @"mesh"; break;
            case 8: stage = @"object"; break;
            default: return nil;
        }
        ftypes[name] = @(ftype + 1);
        if ([stage isEqualToString:@"visible"]) {
            stages[name] = @"visible";
            slots[name] = slotIdx;
            visible++;
        } else {
            out[name] = air;
            stages[name] = stage;
            slots[name] = slotIdx;
        }
    }
    if (!out.count && !visible) return nil;
    NVMTLLazyAirs *lazy = [[NVMTLLazyAirs alloc] initWithSlots:slots blobs:blobs ftypes:ftypes];
    objc_setAssociatedObject(lazy, &gExternsKey, [externs copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (stageOut) *stageOut = [stages copy];
    if (airOut) *airOut = lazy;
    nvlog("library index: BINARY MTLB parse bytes=%lu entries=%lu visible=%lu externs=%lu (0 libLLVM)",
          (unsigned long)n, (unsigned long)out.count, (unsigned long)visible, (unsigned long)externs.count);
    return [out copy];
}

static NSDictionary *nvmtl_index_metallib_disk(NSData *lib, NSData *key, NSDictionary **stageOut, NSDictionary **airOut) {
    if (nvmtl_fscache_active()) {
        NSDictionary *st = nil, *ai = nil;
        NSDictionary *fns = nvmtl_index_metallib_binary(lib, &st, &ai);
        if (fns) {
            if (stageOut) *stageOut = st;
            if (airOut) *airOut = ai;
            return fns;
        }
        NSMutableArray *rec = [NSMutableArray new];
        fns = nvmtl_index_metallib_uncached(lib, &st, &ai, rec);
        if (stageOut) *stageOut = st;
        if (airOut) *airOut = ai;
        return fns;
    }
    NSString *p = getenv("NVMTL_IDXCACHE_OFF") ? nil : nvmtl_idx_path(key);
    NSData *d = p ? nvmtl_cache_read(p) : nil;
    if (!d && p) {
        NSString *gp = nvmtl_aircache_global_read_path(p);
        if (gp) d = nvmtl_aircache_read_global_bin(gp);
    }
    if (d) {
        NSDictionary *rec = [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL];
        NSDictionary *st = nil, *ai = nil; NSArray *ext = nil;
        NSDictionary *fns = [rec isKindOfClass:NSDictionary.class] ? nvmtl_index_from_record(lib, rec, &st, &ai, &ext) : nil;
        if (fns) {
            objc_setAssociatedObject(ai, &gExternsKey, ext, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            nvlog("library index: DISK hit bytes=%lu entries=%lu names=%lu externs=%lu", (unsigned long)lib.length, (unsigned long)fns.count, (unsigned long)ai.count, (unsigned long)ext.count);
            if (stageOut) *stageOut = st; if (airOut) *airOut = ai;
            return fns;
        }
        nvlog("library index: disk record %s does not validate against this library - rebuilding it", p.lastPathComponent.UTF8String);
    }
    NSMutableArray *rec = [NSMutableArray new]; NSDictionary *st = nil, *ai = nil;
    NSDictionary *fns = nvmtl_index_metallib_uncached(lib, &st, &ai, rec);
    if (stageOut) *stageOut = st; if (airOut) *airOut = ai;
    if (fns && st && ai && p && rec.count) {
        NSArray *ext = nvmtl_externs_of_airs(ai) ?: @[];
        NSData *out = [NSPropertyListSerialization dataWithPropertyList:@{@"v": @1, @"length": @(lib.length), @"blobs": rec, @"externs": ext}
                                                                 format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
        // <wtl>
        NSString *file = [p copy], *airDir = [nvmtl_aircache_dir() copy];
        const unsigned long blobs = (unsigned long)rec.count, externs = (unsigned long)ext.count;
        nvmtl_cache_io(^{
            if (out && nvmtl_cache_write(file, out) == 0) {
                atomic_fetch_add_explicit(&gAirAdded, (unsigned long long)(out.length + NVMTL_CF_FOOTER), memory_order_relaxed);
                nvmtl_aircache_trim_async(airDir);
                nvlog("library index: disk record stored (%lu blobs, %lu externs) %s", blobs, externs, file.lastPathComponent.UTF8String);
            } else {
                nvlog("library index: could not store the disk record %s", file.lastPathComponent.UTF8String);
            }
        });
        // </wtl>
    }
    return fns;
}

typedef struct { char magic[8]; uint64_t dev, ino, size; int64_t mts, mtn, cts, ctn; uint8_t edge[32], key[32]; } nvmtl_lk1_rec;
static _Atomic unsigned long gLkHit, gLkMiss, gLkStale, gLkStored;
NSData *nvmtl_lib_sha256(NSData *lib) {
    CC_SHA256_CTX hash; CC_SHA256_Init(&hash);
    const uint8_t *ptr=lib.bytes; NSUInteger remaining=lib.length;
    while (remaining) { CC_LONG chunk=(CC_LONG)MIN(remaining,(NSUInteger)UINT32_MAX); CC_SHA256_Update(&hash,ptr,chunk);ptr+=chunk;remaining-=chunk; }
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(digest,&hash);
    return [NSData dataWithBytes:digest length:sizeof(digest)];
}
static void nvmtl_lk1_edge(NSData *lib, uint8_t out[32]) {
    const NSUInteger n = lib.length, e = MIN(n, (NSUInteger)65536); const uint8_t *b = lib.bytes; const uint64_t len = n;
    CC_SHA256_CTX h; CC_SHA256_Init(&h); CC_SHA256_Update(&h, &len, sizeof len);
    CC_SHA256_Update(&h, b, (CC_LONG)e); CC_SHA256_Update(&h, b + n - e, (CC_LONG)e); CC_SHA256_Final(out, &h);
}
// The key of a library's bytes. SHA-256 costs 3 ms per MB, too much for the 5 to 30 MB libraries that every app loads, so above
// 4 MB it covers the length and both ends only, and a CRC32C (0.1 ms per MB) covers all bytes.
static NSData *nvmtl_lib_content_key(NSData *lib) {
    if (lib.length <= (4u << 20)) return nvmtl_lib_sha256(lib);
    uint8_t part[36];
    nvmtl_lk1_edge(lib, part);
    const uint32_t crc = nvmtl_fsc_crc32c(0, lib.bytes, lib.length);
    memcpy(part + 32, &crc, 4);
    return nvmtl_lib_sha256([NSData dataWithBytesNoCopy:part length:sizeof part freeWhenDone:NO]);
}
int nvmtl_stat_same(const struct stat *a, const struct stat *b) {
    return a->st_dev == b->st_dev && a->st_ino == b->st_ino && a->st_size == b->st_size &&
           a->st_mtimespec.tv_sec == b->st_mtimespec.tv_sec && a->st_mtimespec.tv_nsec == b->st_mtimespec.tv_nsec &&
           a->st_ctimespec.tv_sec == b->st_ctimespec.tv_sec && a->st_ctimespec.tv_nsec == b->st_ctimespec.tv_nsec;
}
NSData *nvmtl_libkey_for_file(NSString *path, NSData *lib, const struct stat *before) {
    if (nvmtl_fscache_active()) {
        return lib.length ? nvmtl_lib_content_key(lib) : nil;
    }
    if (!path.length || !lib.length || getenv("NVMTL_NO_LIBMEMO")) return nil;
    const int weak = getenv("NVMTL_LIBMEMO_WEAK_TEST") != NULL, noct = weak || getenv("NVMTL_LIBMEMO_NOCTIME_TEST") != NULL;
    struct stat now;
    if (stat(path.fileSystemRepresentation, &now) != 0 || !nvmtl_stat_same(before, &now) || (uint64_t)now.st_size != lib.length) {
        nvlog("library key memo: %s changed while it was read (or cannot be stat'ed) - hashing the bytes, storing nothing", path.UTF8String);
        return nil; }
    uint8_t ph[CC_SHA256_DIGEST_LENGTH]; const char *pp = path.fileSystemRepresentation; CC_SHA256(pp, (CC_LONG)strlen(pp), ph);
    char name[48]; snprintf(name, sizeof name, "lk1-%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x%02x.bin",
                            ph[0], ph[1], ph[2], ph[3], ph[4], ph[5], ph[6], ph[7], ph[8], ph[9], ph[10], ph[11]);
    NSString *rp = [nvmtl_aircache_dir() stringByAppendingPathComponent:@(name)];
    uint8_t edge[32]; nvmtl_lk1_edge(lib, edge);
    nvmtl_lk1_rec r; NSData *rd = nvmtl_cache_read(rp);
    if (rd.length != sizeof r) {
        NSString *gp = nvmtl_aircache_global_read_path(rp);
        if (gp) rd = nvmtl_aircache_read_global_bin(gp);
    }
    if (rd.length == sizeof r) {
        memcpy(&r, rd.bytes, sizeof r);
        const int stat_eq = !memcmp(r.magic, "NVLK1\0\0\0", 8) && r.dev == (uint64_t)now.st_dev && r.ino == (uint64_t)now.st_ino &&
            r.size == (uint64_t)now.st_size && r.mts == now.st_mtimespec.tv_sec &&
            (weak || r.mtn == now.st_mtimespec.tv_nsec) && (noct || (r.cts == now.st_ctimespec.tv_sec && r.ctn == now.st_ctimespec.tv_nsec));
        if (stat_eq && weak) {
            nvlog("library key memo: NVMTL_LIBMEMO_WEAK_TEST served the recorded key for %s - no ctime, no content check (negative control only)", path.UTF8String);
            return [NSData dataWithBytes:r.key length:sizeof r.key]; }
        if (stat_eq && !memcmp(r.edge, edge, sizeof edge)) {
            const unsigned long h = atomic_fetch_add(&gLkHit, 1) + 1;
            if (!(h & (h - 1))) nvlog("library key memo: hit %lu (%lu B %s) - whole-library hash skipped; misses %lu stale %lu stored %lu%s",
                                      h, (unsigned long)lib.length, path.lastPathComponent.UTF8String, atomic_load(&gLkMiss),
                                      atomic_load(&gLkStale), atomic_load(&gLkStored), noct ? " (NOCTIME_TEST: ctime ignored)" : "");
            return [NSData dataWithBytes:r.key length:sizeof r.key]; }
        if (stat_eq) {
            atomic_fetch_add(&gLkStale, 1);
            nvlog("library key memo: STALE record refused for %s - stat matches%s but the first/last 64 KiB differ; re-hashing",
                  path.UTF8String, noct ? " (ctime ignored by NOCTIME_TEST)" : "");
        }
    }
    atomic_fetch_add(&gLkMiss, 1);
    NSData *key = nvmtl_lib_sha256(lib);
    memset(&r, 0, sizeof r); memcpy(r.magic, "NVLK1\0\0\0", 8);
    r.dev = (uint64_t)now.st_dev; r.ino = (uint64_t)now.st_ino; r.size = (uint64_t)now.st_size;
    r.mts = now.st_mtimespec.tv_sec; r.mtn = now.st_mtimespec.tv_nsec; r.cts = now.st_ctimespec.tv_sec; r.ctn = now.st_ctimespec.tv_nsec;
    memcpy(r.edge, edge, sizeof edge); memcpy(r.key, key.bytes, sizeof r.key);
    NSString *airDirCreate = nvmtl_aircache_dir();
    if (airDirCreate.length) {
        [[NSFileManager defaultManager] createDirectoryAtPath:airDirCreate withIntermediateDirectories:YES attributes:nil error:nil];
    }
    // <wtl>
    NSString *file = [rp copy], *base = [path.lastPathComponent copy], *entry = @(name), *airDir = [nvmtl_aircache_dir() copy];
    NSData *record = [NSData dataWithBytes:&r length:sizeof r];
    const unsigned long libBytes = (unsigned long)lib.length;
    nvmtl_cache_io(^{
        if (nvmtl_cache_write(file, record) == 0) {
            atomic_fetch_add_explicit(&gAirAdded, (unsigned long long)(record.length + NVMTL_CF_FOOTER), memory_order_relaxed);
            nvmtl_aircache_trim_async(airDir);
            const unsigned long st = atomic_fetch_add(&gLkStored, 1) + 1;
            if (!(st & (st - 1))) nvlog("library key memo: stored %lu (%lu B %s)", st, libBytes, base.UTF8String);
        } else { nvlog("library key memo: could not store %s", entry.UTF8String); }
    });
    // </wtl>
    return key;
}
NSDictionary<NSString *, NSData *> *nvmtl_translate_metallib_k(NSData *lib, NSData *knownKey, NSDictionary **stageOut, NSDictionary **airOut);
NSDictionary<NSString *, NSData *> *nvmtl_translate_metallib(NSData *lib, NSDictionary **stageOut, NSDictionary **airOut) {
    return nvmtl_translate_metallib_k(lib, nil, stageOut, airOut); }

NSDictionary<NSString *, NSData *> *nvmtl_translate_metallib_k(NSData *lib, NSData *knownKey, NSDictionary **stageOut, NSDictionary **airOut) {
    if (stageOut) *stageOut = nil;
    if (airOut) *airOut = nil;
    if (!lib) return nil;
    static NSObject *lock;
    static NSMutableDictionary *entries;
    static NSMapTable *weakEntries;
    static char metadataKey;
    static NSMutableArray *lru;
    static NSUInteger retainedBytes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock=[NSObject new]; entries=[NSMutableDictionary new]; weakEntries=[NSMapTable strongToWeakObjectsMapTable]; lru=[NSMutableArray new]; });
    NSData *key=knownKey.length==CC_SHA256_DIGEST_LENGTH ? knownKey : nvmtl_lib_sha256(lib);
    @synchronized(lock) {
        NSDictionary *hit=[weakEntries objectForKey:key];
        NSArray *meta=hit ? objc_getAssociatedObject(hit,&metadataKey) : nil;
        if(hit) {
            [lru removeObject:key];[lru addObject:key];
            if(stageOut)*stageOut=meta[0];if(airOut)*airOut=meta[1];
            nvlog("library index: hit bytes=%lu retained=%lu entries=%lu",(unsigned long)lib.length,(unsigned long)retainedBytes,(unsigned long)entries.count);
            return hit;
        }
    }
    NSDictionary *stages=nil,*airs=nil;
    NSDictionary *fns=nvmtl_index_metallib_disk(lib,key,&stages,&airs);
    if(stageOut)*stageOut=stages;if(airOut)*airOut=airs;
    if(!fns || !stages || !airs)return fns;
    const NSUInteger budget=128ull*1024*1024;
    NSUInteger cost=4096;
    for(NSData *data in fns.allValues) { if(cost>budget || data.length>budget-cost){cost=budget+1;break;}cost+=data.length; }
    const BOOL lazyAirs=[airs isKindOfClass:NVMTLLazyAirs.class];
    if(lazyAirs){ NSUInteger units=((NVMTLLazyAirs *)airs).blobBytes*4; if(cost>budget-512 || units>(budget-cost-512)/2) cost=budget+1; else cost+=units*2+512; }
    if(!lazyAirs) for(NSString *name in airs) {
        NSString *ir=airs[name];NSUInteger units=ir.length+name.length;
        if(cost>budget-512 || units>(budget-cost-512)/2){cost=budget+1;break;}
        cost+=units*2+512;
    }
    if (!fns.count) fns = [NSMutableDictionary dictionaryWithDictionary:fns];
    objc_setAssociatedObject(fns,&metadataKey,@[stages,airs,@(cost)],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @synchronized(lock) {
        NSDictionary *existing=[weakEntries objectForKey:key];
        if(!existing) {
            [lru removeObject:key];
            while(lru.count && (lru.count>=16 || (cost<=budget && retainedBytes>budget-cost))) {
                NSData *old=lru.firstObject;NSDictionary *owned=entries[old];
                if(owned)retainedBytes-=[objc_getAssociatedObject(owned,&metadataKey)[2] unsignedIntegerValue];
                [entries removeObjectForKey:old];[weakEntries removeObjectForKey:old];[lru removeObjectAtIndex:0];
            }
            [weakEntries setObject:fns forKey:key];[lru addObject:key];
            if(cost<=budget){entries[key]=fns;retainedBytes+=cost;}
            nvlog("library index: stored cost=%lu retained=%lu entries=%lu weak=%d",(unsigned long)cost,(unsigned long)retainedBytes,(unsigned long)lru.count,cost>budget);
        }
    }
    return fns;
}

static NSString *nvmtl_link_dump_dir(void) {
    const char *v = getenv("NVMTL_LINK_DUMP");
    if (!v || !*v) return nil;
    NSString *root = (v[0] == '/') ? [NSString stringWithUTF8String:v] : @"/tmp";
    return root ? [root stringByAppendingFormat:@"/nvmtl-link-%d", getpid()] : nil;
}
// Set by a caller that defers a function needing linked visible functions to pipeline creation. On that path a
// first specialization that stops at an unlinked call is expected, and logging it as a failure put a false
// failure in every report from a Mac drawing the system's icons. Everywhere else the line stays a failure,
// because a caller that is not deferring has no second chance and the refusal is real.
static __thread int g_fc_expect_link;
void nvmtl_fc_expect_link(int on) { g_fc_expect_link = on; }
BOOL nvmtl_needs_visible_link(NSString *air, NSString *why);
// Writes the module handed to the translator (AIR text after linking, stage, constant values, error) to <dir>/fc-<pid>-<n>,
// so a translation can be replayed offline with the same input. Nothing is written when dir is unset.
static void nvmtl_fc_dump(const char *dd, NSString *ll, NSString *stage, const uint32_t *idx, const uint32_t *sizes,
                          const uint8_t *const *payloads, size_t n, const char *e)
{
    if (!dd || !*dd) return;
    NSString *dir = @(dd); static _Atomic unsigned seq;
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *base = [dir stringByAppendingFormat:@"/fc-%d-%u", getpid(), atomic_fetch_add(&seq, 1)];
    [ll writeToFile:[base stringByAppendingString:@".ll"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSMutableString *meta = [NSMutableString stringWithFormat:@"stage %@\nerror %s\n", stage, e ? e : ""];
    for (size_t i = 0; i < n; i++) {
        [meta appendFormat:@"fc %u size %u bytes", idx[i], sizes[i]];
        for (uint32_t b = 0; b < sizes[i] && payloads[i]; b++) [meta appendFormat:@" %02x", payloads[i][b]];
        [meta appendString:@"\n"];
    }
    [meta writeToFile:[base stringByAppendingString:@".txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
static BOOL nvmtl_fc_spec_on(void)
{
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *e = getenv("NVMTL_FC_SPEC");
        on = nvmtl_fc_spec_env_on(e) ? YES : NO;
        nvlog("function constants: one module per function with specialization constants %s (NVMTL_FC_SPEC=%s)",
              on ? "on" : "off", e ? e : "unset");
    });
    return on;
}
static BOOL nvmtl_fc_spec_valid(NSData *entry, uint32_t *out_tlen)
{
    uint32_t magic = 0, tlen = 0;
    if (entry.length < 8) return NO;
    memcpy(&magic, entry.bytes, 4);
    memcpy(&tlen, (const char *)entry.bytes + 4, 4);
    if (magic != 0x31435053u || (size_t)tlen % 20 != 0 || entry.length < 8 + (size_t)tlen + 20) return NO;
    if (out_tlen) *out_tlen = tlen;
    return YES;
}
static BOOL nvmtl_fc_spec_module(NSString *ll, NSString *stage, NSData **module, NSData **table, NSString **why)
{
    NVMTLAirDigest *ad = nvmtl_air_state(ll);
    const BOOL useFsc = nvmtl_fscache_active() != 0;
    NSData *tail = [@"spec1" dataUsingEncoding:NSUTF8StringEncoding];
    NSString *path = (!useFsc && ad) ? nvmtl_spvcache_path_air(ad, tail, stage) : nil;
    NSString *key = ad ? (path ?: nvmtl_spvcache_memo_key_air(ad, tail, stage)) : nil;
    uint8_t fscKey[32] = {0};
    BOOL haveFscKey = NO;
    nvmtl_fsc_t *fsc = useFsc ? nvmtl_fsc_global() : NULL;
    if (useFsc && ad) {
        CC_SHA256_CTX sctx = ad->_ctx;
        static const char tag[5] = {'S','P','E','C','1'};
        CC_SHA256_Update(&sctx, tag, sizeof tag);
        const char *st = stage.UTF8String ?: "";
        CC_SHA256_Update(&sctx, st, (CC_LONG)strlen(st) + 1);
        const char *xt = nvmtl_xlate_tag();
        CC_SHA256_Update(&sctx, xt, (CC_LONG)strlen(xt) + 1);
        CC_SHA256_Final(fscKey, &sctx);
        haveFscKey = YES;
    }
    NSData *entry = key ? [nvmtl_memo() objectForKey:key] : nil;
    BOOL fromDisk = NO;
    if (!entry && useFsc && fsc && haveFscKey) {
        nvmtl_fsc_slice_t sl = {0};
        if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, fscKey, &sl)) {
            if (sl.size) entry = [NSData dataWithBytes:sl.data length:sl.size];
            nvmtl_fsc_release(&sl);
            if (entry) fromDisk = YES;
        }
    } else if (!entry && path) {
        entry = nvmtl_cache_read(path);
        fromDisk = entry != nil;
    }
    uint32_t tlen = 0;
    if (fromDisk && nvmtl_fc_spec_valid(entry, &tlen)) {
        if (path) nvmtl_cache_touch(path);
        if (key) [nvmtl_memo() setObject:entry forKey:key cost:entry.length];
    } else if (!nvmtl_fc_spec_valid(entry, &tlen)) {
        static NSObject *lock; static dispatch_once_t once;
        dispatch_once(&once, ^{ lock = [NSObject new]; });
        @synchronized (lock) {
            entry = key ? [nvmtl_memo() objectForKey:key] : nil;
            if (!nvmtl_fc_spec_valid(entry, &tlen)) {
                uint8_t *o = NULL, *t = NULL; size_t on = 0, tn = 0; char e[512] = {0};
                const uint64_t t0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
                if (NVMTL_TRANSLATE(ll.UTF8String, NULL, NULL, NULL, 0, nil, YES, e, sizeof e,
                        xlate_spec(air_text_, stage.UTF8String, &o, &on, &t, &tn, air_error_, air_capacity_)) != 0) {
                    if (why) *why = [NSString stringWithUTF8String:e[0] ? e : "no specialization-constant module"];
                    return NO;
                }
                NSMutableData *made = [NSMutableData dataWithCapacity:8 + tn + on];
                uint32_t hdr[2] = { 0x31435053u, (uint32_t)tn };
                [made appendBytes:hdr length:8];
                if (tn && t) [made appendBytes:t length:tn];
                if (on && o) [made appendBytes:o length:on];
                if (xlate_free) { xlate_free(o, on); xlate_free(t, tn); }
                if (!nvmtl_fc_spec_valid(made, &tlen)) {
                    if (why) *why = @"specialization-constant module invalid";
                    return NO;
                }
                entry = made;
                nvlog("fc spec: made the one module for this function: %lu B, %lu constants, %.1f ms",
                      (unsigned long)on, (unsigned long)(tn / 20), (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6);
                if (useFsc && fsc && haveFscKey) {
                    (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, fscKey, entry.bytes, entry.length, NVMTL_FSC_PUT_ASYNC);
                } else if (path) {
                    NSData *stored = [entry copy]; NSString *file = [path copy];
                    nvmtl_cache_io(^{ (void)nvmtl_spvcache_store(file, stored); });
                }
            }
            if (key) [nvmtl_memo() setObject:entry forKey:key cost:entry.length];
        }
    }
    *table = [entry subdataWithRange:NSMakeRange(8, tlen)];
    *module = [entry subdataWithRange:NSMakeRange(8 + tlen, entry.length - 8 - tlen)];
    return YES;
}
static NSData *nvmtl_fc_via_spec(NSString *ll, NSString *stage, const uint32_t *idx, const uint32_t *sizes,
                                 const uint8_t *const *payloads, size_t n, NSString **why)
{
    NSData *module = nil, *table = nil;
    if (!nvmtl_fc_spec_module(ll, stage, &module, &table, why)) return nil;
    uint8_t *out = NULL; size_t out_len = 0; char e[512] = {0};
    if (xlate_spec_apply(module.bytes, module.length, table.bytes, table.length, idx, sizes, payloads, n, &out, &out_len, e, sizeof e) != 0) {
        if (why) *why = [NSString stringWithUTF8String:e[0] ? e : "applying the constants failed"];
        return nil;
    }
    if (!out || out_len < 20 || (out_len % 4) != 0) {
        if (out && xlate_free) xlate_free(out, out_len);
        if (why) *why = @"specialized SPIR-V is invalid";
        return nil;
    }
    NSData *d = [NSData dataWithBytes:out length:out_len];
    if (xlate_free) xlate_free(out, out_len);
    if (!nvmtl_is_spirv(d)) {
        if (why) *why = @"specialized SPIR-V magic mismatch";
        return nil;
    }
    return d;
}
NSData *nvmtl_translate_with_fc(NSString *ll, NSString *stage, const uint32_t *idx, const uint32_t *sizes,
                                const uint8_t *const *payloads, size_t n, NSString **err)
{
    if (!nvmtl_xlate_ready()) { if (err) *err = @"the AIR->SPIR-V translator is not loaded"; return nil; }
    if (!xlate_fc) { if (err) *err = @"this translator has no nvmtl_translate_fc — rebuild nvmtl_translate"; return nil; }
    if (!ll || !stage.length) { if (err) *err = @"no AIR kept for this function"; return nil; }
    uint8_t *out = NULL; size_t out_len = 0; char e[512] = {0};
    // NVMTL_FC_DUMP_ALL=<dir>: keep every module before it is translated, including one whose translation never returns.
    nvmtl_fc_dump(getenv("NVMTL_FC_DUMP_ALL"), ll, stage, idx, sizes, payloads, n, NULL);
    NSString *rk = nvmtl_refusal_key(ll, stage, idx, sizes, payloads, n), *known = nvmtl_known_refusal(rk);
    if (known) {
        nvlog("function constants: refused before: %s", known.UTF8String);
        if (err) *err = known;
        return nil;
    }
    const uint64_t t0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (n > 0 && nvmtl_fc_spec_on() && xlate_spec && xlate_spec_apply) {
        NSString *why = nil;
        NSData *viaSpec = nvmtl_fc_via_spec(ll, stage, idx, sizes, payloads, n, &why);
        if (viaSpec) return viaSpec;
        nvlog("function constants: the one-module path declined (%s); translating this set", why.UTF8String ?: "?");
    }
    int attempts = 0;
    if (NVMTL_TRANSLATE(ll.UTF8String, idx, sizes, payloads, n, nil, NO, e, sizeof e,
            (++attempts, xlate_fc(air_text_, stage.UTF8String, idx, sizes, payloads, n, &out, &out_len, air_error_, air_capacity_))) != 0) {
        if (attempts >= 2) nvmtl_note_refusal(rk, e, t0);
        if (g_fc_expect_link && nvmtl_needs_visible_link(ll, @(e)))
            nvlog("function constants: this function calls linked visible functions; it is specialized when its pipeline is created");
        else nvlog("function constants: re-translate FAILED: %s", e);
        // NVMTL_FC_FAIL_DUMP=<dir>: keep the refused module (AIR text, stage, constant values, error) so the refusal can be
        // replayed offline against the translator; nothing is written unless the variable is set.
        nvmtl_fc_dump(getenv("NVMTL_FC_FAIL_DUMP"), ll, stage, idx, sizes, payloads, n, e);
        if (err) *err = [NSString stringWithUTF8String:e[0] ? e : "specialization failed"];
        return nil;
    }
    NSData *d = [NSData dataWithBytes:out length:out_len];
    if (xlate_free) xlate_free(out, out_len);
    return d;
}

/* Function-constant warm-up.
 * WindowServer's watchdog killed it (bug_type 409, at the login window after a driver update) while its main thread
 * translated Core Animation's fixed_frag variants one after another, 1.3-2 s each: the update's new translator build
 * swept every cached variant, and the main thread asked for dozens. A set that took long is recorded beside the cache
 * (.fcwarm.v1: the AIR text's digest and the exact key bytes), and the first time a process asks for any variant of
 * that AIR text, every other recorded variant whose cache file is missing is translated on background threads into the
 * same cache files. The main thread then reads a file, or waits for the translation already running for it, instead
 * of starting its own. Entries are written by the same code with the same key bytes (recorded verbatim) and the same
 * translator, so a warmed file is the file a live miss would have written. NVMTL_FCWARM_OFF=1 or NVMTL_FCWARM=0 turns it off. */
#define NVMTL_FCWARM_RECORD_MS 100      // chosen: a cached variant costs < 5 ms; the uber-shader variants cost 300-2000
#define NVMTL_FCWARM_MAX_RECORDS 1024   // chosen: WindowServer held 67 such variants; bounds the file at ~1 MB
#define NVMTL_FCWARM_JOIN_SEC 15        // chosen: ~5x the longest measured translation (3.2 s), well inside WindowServer's 40 s
                                        // watchdog; only a set already being translated is waited for (see nvmtl_fcwarm_join)
#define NVMTL_FCWARM_WORKERS 2
static int nvmtl_fcwarm_on(void) {
    static int on; static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *off = getenv("NVMTL_FCWARM_OFF");
        const char *en = getenv("NVMTL_FCWARM");
        if (off && *off && *off != '0') on = 0;
        else if (en && *en == '0') on = 0;
        else on = 1;
    });
    return on;
}
static unsigned nvmtl_fcwarm_max_workers(void) {
    static unsigned w; static dispatch_once_t once;
    dispatch_once(&once, ^{
        unsigned v = NSProcessInfo.processInfo.activeProcessorCount >= 12 ? 4u : NVMTL_FCWARM_WORKERS;
        const char *e = getenv("NVMTL_FCWARM_WORKERS");
        if (e && *e) {
            unsigned long p = strtoul(e, NULL, 10);
            if (p >= 1 && p <= 8) v = (unsigned)p;
        }
        w = v;
    });
    return w;
}
static int64_t nvmtl_fcwarm_join_sec(void) {
    static int64_t sec; static dispatch_once_t once;
    dispatch_once(&once, ^{
        int64_t v = NVMTL_FCWARM_JOIN_SEC;
        const char *e = getenv("NVMTL_FCWARM_JOIN_SEC");
        if (e && *e) {
            long long p = strtoll(e, NULL, 10);
            if (p >= 1 && p <= 120) v = (int64_t)p;
        }
        sec = v;
    });
    return sec;
}
static NSString *nvmtl_fcwarm_records_path(void) {
    NSString *d = nvmtl_spvcache_dir();
    // a dot name: the stale-build sweep removes only *.c3.spv and the trimmer skips dot files
    return d ? [d stringByAppendingPathComponent:@".fcwarm.v1"] : nil;
}
static NSString *nvmtl_fcwarm_air_hex(NVMTLAirDigest *ad) {
    CC_SHA256_CTX c = ad->_ctx;
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(h, &c);
    char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) snprintf(hex + 2 * i, 3, "%02x", h[i]);
    return @(hex);
}
static os_unfair_lock gFcWarmLock = OS_UNFAIR_LOCK_INIT;
static NSMutableSet<NSString *> *gFcWarmRecorded;          // "<airhex> <base64 key>" lines in the file
static NSMutableSet<NSString *> *gFcWarmKicked;            // AIR digests this process has warmed
static NSMutableDictionary<NSString *, dispatch_group_t> *gFcWarmInFlight;   // cache path -> its background translation
static void nvmtl_fcwarm_load_locked(NSString *file) {
    if (gFcWarmRecorded) return;
    gFcWarmRecorded = [NSMutableSet set]; gFcWarmKicked = [NSMutableSet set]; gFcWarmInFlight = [NSMutableDictionary dictionary];
    NSString *text = file ? [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:NULL] : nil;
    for (NSString *line in [text componentsSeparatedByString:@"\n"])
        if (line.length > 65 && [line characterAtIndex:64] == ' ' && gFcWarmRecorded.count < NVMTL_FCWARM_MAX_RECORDS)
            [gFcWarmRecorded addObject:line];
}
// Remembers a slow set for the next process, once per set, appended on the cache-io queue.
static void nvmtl_fcwarm_record(NVMTLAirDigest *ad, NSData *key) {
    NSString *file = nvmtl_fcwarm_records_path();
    if (!file || !ad || !key) return;
    NSString *line = [NSString stringWithFormat:@"%@ %@", nvmtl_fcwarm_air_hex(ad), [key base64EncodedStringWithOptions:0]];
    os_unfair_lock_lock(&gFcWarmLock);
    nvmtl_fcwarm_load_locked(file);
    const BOOL fresh = ![gFcWarmRecorded containsObject:line] && gFcWarmRecorded.count < NVMTL_FCWARM_MAX_RECORDS;
    if (fresh) [gFcWarmRecorded addObject:line];
    os_unfair_lock_unlock(&gFcWarmLock);
    if (!fresh) return;
    NSData *append = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    nvmtl_cache_io(^{
        int fd = open(file.fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0644);
        if (fd < 0) return;
        if (write(fd, append.bytes, append.length) != (ssize_t)append.length) nvlog("fc warm-up: record write failed: %s", strerror(errno));
        close(fd);
    });
}
// The key bytes back to what nvmtl_translate_with_fc takes. NO for anything nvmtl_translate_with_fc_cached never wrote.
static BOOL nvmtl_fcwarm_unpack(NSData *key, NSString **stage, NSMutableData **packed, size_t *n) {
    NSDictionary *cfg = [NSJSONSerialization JSONObjectWithData:key options:0 error:NULL];
    NSDictionary *fc = [cfg isKindOfClass:[NSDictionary class]] ? cfg[@"constants"] : nil;
    NSString *st = [cfg isKindOfClass:[NSDictionary class]] ? cfg[@"stage"] : nil;
    if (![fc isKindOfClass:[NSDictionary class]] || ![st isKindOfClass:[NSString class]] || !fc.count || fc.count > 4096) return NO;
    if (!nvmtl_pack_air_constants(fc, packed, n)) return NO;
    *stage = st;
    return YES;
}
static dispatch_queue_t nvmtl_fcwarm_queue(void) {
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("nvmtl.fc-warm", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_CONCURRENT, QOS_CLASS_UTILITY, 0)); });
    return q;
}
// Two at a time: each translation of an uber-shader holds a few hundred MB, and WindowServer keeps the other cores. Sets
// not started yet wait in a list, not in blocks: a block waiting on a semaphore parked one GCD worker thread per queued
// set, and WindowServer records ~120 variants of fixed_frag (~60 parked threads were seen, near the worker pool's limit).
static NSMutableArray<NSString *> *gFcWarmPending;                     // cache paths not started yet, in order
static NSMutableDictionary<NSString *, dispatch_block_t> *gFcWarmJob;  // path -> its translation, while it waits
static unsigned gFcWarmWorkers;                                         // drain loops running (all three: gFcWarmLock)
static void nvmtl_fcwarm_drain(void) {
    for (;;) {
        os_unfair_lock_lock(&gFcWarmLock);
        NSString *path = gFcWarmPending.firstObject;
        dispatch_block_t job = path ? gFcWarmJob[path] : nil;
        if (path) { [gFcWarmPending removeObjectAtIndex:0]; [gFcWarmJob removeObjectForKey:path]; }
        else gFcWarmWorkers--;
        os_unfair_lock_unlock(&gFcWarmLock);
        if (!path) return;
        @autoreleasepool { if (job) job(); }
    }
}
// Queues one set with gFcWarmLock held. The group is entered here and left when the job ends or the set is taken back.
static void nvmtl_fcwarm_enqueue_locked(NSString *path, dispatch_group_t g, dispatch_block_t job) {
    if (!gFcWarmPending) { gFcWarmPending = [NSMutableArray array]; gFcWarmJob = [NSMutableDictionary dictionary]; }
    dispatch_group_enter(g);
    [gFcWarmPending addObject:path]; gFcWarmJob[path] = [job copy];
    if (gFcWarmWorkers < nvmtl_fcwarm_max_workers()) { gFcWarmWorkers++; dispatch_async(nvmtl_fcwarm_queue(), ^{ nvmtl_fcwarm_drain(); }); }
}
// First variant of this AIR text in this process: translate every recorded sibling whose cache file is missing. The
// caller's own set (mine) is left to the caller, which translates it at once instead of queueing behind the others.
static void nvmtl_fcwarm_kick(NSString *ll, NVMTLAirDigest *ad, NSString *mine) {
    NSString *file = nvmtl_fcwarm_records_path();
    if (!file || !ad || !nvmtl_fcwarm_on()) return;
    NSString *hex = nvmtl_fcwarm_air_hex(ad);
    NSMutableArray<NSData *> *keys = [NSMutableArray array];
    os_unfair_lock_lock(&gFcWarmLock);
    nvmtl_fcwarm_load_locked(file);
    const BOOL first = ![gFcWarmKicked containsObject:hex];
    if (first) {
        [gFcWarmKicked addObject:hex];
        for (NSString *line in gFcWarmRecorded) {
            if (![line hasPrefix:hex]) continue;
            NSData *key = [[NSData alloc] initWithBase64EncodedString:[line substringFromIndex:65] options:0];
            if (key) [keys addObject:key];
        }
    }
    os_unfair_lock_unlock(&gFcWarmLock);
    if (!keys.count) return;
    unsigned queued = 0;
    for (NSData *key in keys) {
        NSString *path = nvmtl_spvcache_path_air(ad, key, @"fc1");
        if (!path || [path isEqualToString:mine] || [[NSFileManager defaultManager] fileExistsAtPath:path]) continue;
        NSString *stage = nil; NSMutableData *packed = nil; size_t n = 0;
        if (!nvmtl_fcwarm_unpack(key, &stage, &packed, &n)) continue;
        dispatch_group_t g = dispatch_group_create();
        dispatch_block_t job = ^{
            const uint32_t *idx = packed.bytes, *sz = idx + n;
            const uint8_t *const *pay = (const uint8_t *const *)(sz + n);
            NSString *e = nil;
            NSData *spv = [[NSFileManager defaultManager] fileExistsAtPath:path] ? nil
                        : nvmtl_translate_with_fc(ll, stage, idx, sz, pay, n, &e);
            // written here, not on the cache-io queue, so the file is there when the group finishes
            if (spv && nvmtl_is_spirv(spv) && nvmtl_spvcache_store(path, spv) == 0) gFcStored++;   // same framed format the reader proves
            else if (!spv && e) nvlog("fc warm-up: a recorded set no longer translates: %s", e.UTF8String);
            os_unfair_lock_lock(&gFcWarmLock);
            if (gFcWarmInFlight[path] == g) [gFcWarmInFlight removeObjectForKey:path];
            os_unfair_lock_unlock(&gFcWarmLock);
            dispatch_group_leave(g);
        };
        os_unfair_lock_lock(&gFcWarmLock);
        const BOOL taken = gFcWarmInFlight[path] != nil;
        if (!taken) { gFcWarmInFlight[path] = g; nvmtl_fcwarm_enqueue_locked(path, g, job); }
        os_unfair_lock_unlock(&gFcWarmLock);
        if (taken) continue;
        queued++;
    }
    if (queued) nvlog("fc warm-up: %u recorded variant(s) of this function translating in the background", queued);
}
// A miss whose file a background translation is writing waits for it rather than translating again. A set still waiting
// in the list is taken back instead and translated by the caller at once: after a translator update WindowServer's main
// thread waited on a set ~50 deep in the queue, past its 40 s watchdog, and was killed.
static BOOL nvmtl_fcwarm_join(NSString *path) {
    if (!path || !nvmtl_fcwarm_on()) return NO;
    os_unfair_lock_lock(&gFcWarmLock);
    dispatch_group_t g = gFcWarmInFlight[path];
    const BOOL waiting = g && gFcWarmJob[path] != nil;
    if (waiting) { [gFcWarmPending removeObject:path]; [gFcWarmJob removeObjectForKey:path]; [gFcWarmInFlight removeObjectForKey:path]; }
    os_unfair_lock_unlock(&gFcWarmLock);
    if (!g) return NO;
    if (waiting) { dispatch_group_leave(g); nvlog("fc warm-up: TOOK BACK a set nobody had started; translating it here"); return NO; }
    const long timedOut = dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, nvmtl_fcwarm_join_sec() * NSEC_PER_SEC));
    nvlog("fc warm-up: JOINED the background translation%s", timedOut ? " - it did not finish in time, translating here" : "");
    return !timedOut;
}

static NSData *nvmtl_reflect_cached_by_fn(NVMTLFunction *function, char *e, size_t elen);
static NSData *nvmtl_translate_fc_fscache(NVMTLFunction *fn, const uint32_t *idx, const uint32_t *sizes,
                                          const uint8_t *const *payloads, size_t n, NSString **err) {
    nvmtl_fsc_t *fsc = nvmtl_fsc_global();
    uint8_t sk[32];
    if (!nvmtl_fn_stage_key(fn, sk)) return nil;
    if (fsc && !getenv("NVMTL_FCCACHE_OFF")) {
        nvmtl_fsc_slice_t sl = {0};
        if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, sk, &sl)) {
            NSData *hit = (sl.size >= 20 && (sl.size % 4) == 0 && *(const uint32_t *)sl.data == 0x07230203u)
                        ? [NSData dataWithBytes:sl.data length:sl.size] : nil;
            nvmtl_fsc_release(&sl);
            if (hit) { gFcHit++; return hit; }
        }
    }
    nvmtl_fsc_inflight_t *ift = fsc ? nvmtl_fsc_inflight_table(fsc) : NULL;
    nvmtl_fsc_inflight_token_t tok = {0};
    int peer_rc = 0; void *peer_ptr = NULL;
    if (ift) {
        nvmtl_fsc_inflight_status_t st = nvmtl_fsc_inflight_begin(ift, NVMTL_FSC_REC_STAGE_COMPILED, sk, &tok, &peer_rc, &peer_ptr);
        if (st != NVMTL_FSC_INFLIGHT_OWNER) {
            nvmtl_fsc_slice_t sl = {0};
            if (st == NVMTL_FSC_INFLIGHT_DONE && nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, sk, &sl)) {
                NSData *hit = (sl.size >= 20 && (sl.size % 4) == 0 && *(const uint32_t *)sl.data == 0x07230203u)
                            ? [NSData dataWithBytes:sl.data length:sl.size] : nil;
                nvmtl_fsc_release(&sl);
                if (hit) { gFcHit++; return hit; }
            }
            if (st == NVMTL_FSC_INFLIGHT_FAILED) {
                if (err) *err = @"fc specialization failed (coalesced)";
                return nil;
            }
        }
    }
    NSString *ll = nvmtl_fn_air(fn);
    if (!ll || !nvmtl_xlate_ready()) {
        if (ift && tok._node) nvmtl_fsc_inflight_end(ift, &tok, -1, NULL);
        if (err) *err = @"missing AIR or translator";
        return nil;
    }
    gFcMiss++;
    NSData *res = nvmtl_translate_with_fc(ll, fn->_stage, idx, sizes, payloads, n, err);
    if (res && fsc && !getenv("NVMTL_FCCACHE_OFF") && nvmtl_is_spirv(res)) {
        if (nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, sk, res.bytes, res.length, NVMTL_FSC_PUT_ASYNC) == NVMTL_FSC_OK)
            gFcStored++;
    }
    if (ift && tok._node) nvmtl_fsc_inflight_end(ift, &tok, res ? 0 : -1, NULL);
    return res;
}

BOOL nvmtl_fn_ensure_spirv(NVMTLFunction *fn, NSError **error) {
    if (!fn) return NO;
    if (fn->_spirv.length) return YES;
    @synchronized (fn) {
        if (fn->_spirv.length) return YES;
        if ([fn->_stage isEqualToString:@"visible"] || [fn->_stage isEqualToString:@"mesh"] || [fn->_stage isEqualToString:@"object"])
            return NO;
        if (fn->_fc.count) {
            NSUInteger capacity = fn->_fc.count;
            __attribute__((objc_precise_lifetime)) NSMutableData *packed = nvmtl_fc_storage(capacity);
            uint32_t *idx = packed.mutableBytes, *sz = idx ? idx + capacity : NULL;
            const uint8_t **pay = sz ? (const uint8_t **)(sz + capacity) : NULL;
            uint8_t (*bytes)[NVMTL_FC_BYTES] = pay ? (uint8_t (*)[NVMTL_FC_BYTES])(pay + capacity) : NULL;
            size_t n = 0;
            if (!packed) return NO;
            for (NSString *k in fn->_fc) {
                NSArray *a = fn->_fc[k];
                if (![k isKindOfClass:[NSString class]] || ![a isKindOfClass:[NSArray class]] || !a.count || a.count > NVMTL_FC_BYTES) {
                    if (error) *error = [NSError errorWithDomain:@"NVMTL" code:4 userInfo:@{NSLocalizedDescriptionKey:@"malformed function constant"}];
                    return NO;   /* never compile, or cache, a shader that is missing one of its constants */
                }
                idx[n] = (uint32_t)k.integerValue; sz[n] = (uint32_t)a.count;
                for (NSUInteger m = 0; m < a.count; m++) bytes[n][m] = (uint8_t)[a[m] unsignedCharValue];
                pay[n] = bytes[n]; n++;
            }
            NSString *why = nil;
            NSData *spec = nil;
            nvmtl_fc_expect_link(1);
            if (nvmtl_fscache_active()) {
                spec = nvmtl_translate_fc_fscache(fn, idx, sz, pay, n, &why);
            } else {
                NSString *ll = nvmtl_fn_air(fn);
                spec = nvmtl_translate_with_fc_cached(ll, fn->_stage, fn->_fname, fn->_fc, idx, sz, pay, n, &why);
            }
            nvmtl_fc_expect_link(0);
            if (!spec) {
                NSString *ll = nvmtl_fn_air(fn);
                if (ll && nvmtl_needs_visible_link(ll, why)) { fn->_needsLink = YES; return NO; }
                if (error) *error = [NSError errorWithDomain:@"NVMTL" code:3 userInfo:@{NSLocalizedDescriptionKey: why ?: @"specialization failed"}];
                return NO;
            }
            fn->_spirv = spec;
            return YES;
        }
        if (!fn->_stageInLayout && [fn->_lib isKindOfClass:[NVMTLLibrary class]] && fn->_fname.length) {
            NSError *te = nil;
            NSData *es = [(NVMTLLibrary *)fn->_lib nvmtlEntrySpirv:fn->_fname error:&te];
            if (!es) {
                NSString *ll = nvmtl_fn_air(fn);
                if (ll && nvmtl_needs_visible_link(ll, te.localizedDescription)) { fn->_needsLink = YES; return NO; }
                if (error) *error = te;
                return NO;
            }
            fn->_spirv = es;
            return YES;
        }
        if (fn->_airBitcode.length) {
            NSString *why = nil;
            NSData *es = nvmtl_compile_library_entry(fn->_airBitcode, fn->_air, fn->_stage, fn->_fname, &why);
            if (!es) {
                if (error) *error = [NSError errorWithDomain:@"NVMTL" code:3 userInfo:@{NSLocalizedDescriptionKey: why ?: @"entry translation failed"}];
                return NO;
            }
            fn->_spirv = es;
            return YES;
        }
    }
    return fn->_spirv.length > 0;
}

NSData *nvmtl_translate_with_fc_cached(NSString *ll, NSString *stage, NSString *name, NSDictionary *constants,
                                       const uint32_t *idx, const uint32_t *sizes,
                                       const uint8_t *const *payloads, size_t n, NSString **err)
{
    if (nvmtl_fscache_active()) {
        nvmtl_fsc_t *fsc = nvmtl_fsc_global();
        if (ll && constants.count && fsc && !getenv("NVMTL_FCCACHE_OFF")) {
            NVMTLAirDigest *airDigest = nvmtl_air_state(ll);
            NSDictionary *config = @{ @"stage": stage ?: @"", @"entry": name ?: @"", @"constants": constants };
            NSData *json = [NSJSONSerialization dataWithJSONObject:config options:NSJSONWritingSortedKeys error:NULL];
            if (airDigest && json) {
                CC_SHA256_CTX c = airDigest->_ctx;
                static const char tag[4] = {'F','C','T','1'};
                CC_SHA256_Update(&c, tag, 4);
                CC_SHA256_Update(&c, json.bytes, (CC_LONG)json.length);
                uint8_t fkey[32]; CC_SHA256_Final(fkey, &c);
                nvmtl_fsc_slice_t sl = {0};
                if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, fkey, &sl)) {
                    NSData *hit = (sl.size >= 20 && (sl.size % 4) == 0 && *(const uint32_t *)sl.data == 0x07230203u)
                                ? [NSData dataWithBytes:sl.data length:sl.size] : nil;
                    nvmtl_fsc_release(&sl);
                    if (hit) { gFcHit++; return hit; }
                }
                if (!nvmtl_xlate_ready()) return nil;
                gFcMiss++;
                NSData *res = nvmtl_translate_with_fc(ll, stage, idx, sizes, payloads, n, err);
                if (res && nvmtl_is_spirv(res)) {
                    if (nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, fkey, res.bytes, res.length, NVMTL_FSC_PUT_ASYNC) == NVMTL_FSC_OK)
                        gFcStored++;
                }
                return res;
            }
        }
        if (!nvmtl_xlate_ready()) return nil;
        return nvmtl_translate_with_fc(ll, stage, idx, sizes, payloads, n, err);
    }
    if (!ll || !constants.count || !nvmtl_xlate_ready())
        return nvmtl_translate_with_fc(ll, stage, idx, sizes, payloads, n, err);
    NSDictionary *config = @{ @"stage": stage ?: @"", @"entry": name ?: @"", @"constants": constants };
    NSData *json = [NSJSONSerialization dataWithJSONObject:config options:NSJSONWritingSortedKeys error:NULL];
    NVMTLAirDigest *airDigest = nvmtl_air_state(ll);
    if (!json || !airDigest) return nvmtl_translate_with_fc(ll, stage, idx, sizes, payloads, n, err);
    NSString *path = nvmtl_spvcache_path_air(airDigest, json, @"fc1");
    // <wtl>
    NSString *memoKey = path ?: nvmtl_spvcache_memo_key_air(airDigest, json, @"fc1");
    uint64_t t0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    const BOOL fcCacheOn = !getenv("NVMTL_FCCACHE_OFF");
    if (fcCacheOn) nvmtl_fcwarm_kick(ll, airDigest, path);
    NSData *hit = fcCacheOn ? [nvmtl_memo() objectForKey:memoKey] : nil;
    if (hit) { gFcHit++; gFcMemoHit++; nvmtl_cache_touch(path); nvmtl_fc_note_lookup(); return hit; }   // keep the trimmer's age order (<wtl> off the caller)
    if (fcCacheOn && path) hit = nvmtl_cache_read(path);
    if (fcCacheOn && path && !hit && nvmtl_fcwarm_join(path)) hit = nvmtl_cache_read(path);
    // </wtl>
    uint32_t magic = 0;
    if (hit.length >= 20 && hit.length % 4 == 0) {
        memcpy(&magic, hit.bytes, 4);
        if (magic == 0x07230203) {
            gFcHit++; nvmtl_cache_touch(path);   // <wtl>
            [nvmtl_memo() setObject:hit forKey:memoKey cost:hit.length];   // <wtl>
            nvlog("fc cache: HIT %s %lu B %.1f ms [%lu hit, %lu miss, %lu stored]", name.UTF8String,
                  (unsigned long)hit.length, (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6,
                  gFcHit, gFcMiss, gFcStored);
            nvmtl_fc_note_lookup();   // <wtl>
            return hit;
        }
    }
    gFcMiss++;
    NSData *result = nvmtl_translate_with_fc(ll, stage, idx, sizes, payloads, n, err);
    if (result && fcCacheOn && path && nvmtl_fcwarm_on() &&
        clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0 >= (uint64_t)NVMTL_FCWARM_RECORD_MS * 1000000ull)
        nvmtl_fcwarm_record(airDigest, json);
    if (result) {
        // <wtl>
        if (path) {
            NSData *stored = [result copy]; NSString *file = [path copy];
            nvmtl_cache_io(^{ if (nvmtl_spvcache_store(file, stored) == 0) gFcStored++; });
        }
        // </wtl>
        if (fcCacheOn && nvmtl_is_spirv(result)) [nvmtl_memo() setObject:result forKey:memoKey cost:result.length];   // <wtl>
        nvlog("fc cache: miss %s %lu B %.1f ms [%lu hit, %lu miss, %lu stored]", name.UTF8String,
              (unsigned long)result.length, (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6,
              gFcHit, gFcMiss, gFcStored);
    }
    nvmtl_fc_note_lookup();   // <wtl>
    return result;
}

static int nvmtl_reflect_air(NVMTLFunction *function, NSString *ll, NSString *stage,
                             uint8_t **j, size_t *jn, char *e, size_t elen)
{
    NSDictionary *fc = function ? function->_fc : nil;
    BOOL have = [fc isKindOfClass:[NSDictionary class]] && fc.count > 0;
    if (have && xlate_refl_fc) {
        NSUInteger capacity = fc.count;
        __attribute__((objc_precise_lifetime)) NSMutableData *packed = nvmtl_fc_storage(capacity);
        uint32_t *idx = packed.mutableBytes, *sz = idx ? idx + capacity : NULL;
        const uint8_t **pay = sz ? (const uint8_t **)(sz + capacity) : NULL;
        uint8_t (*bytes)[NVMTL_FC_BYTES] = pay ? (uint8_t (*)[NVMTL_FC_BYTES])(pay + capacity) : NULL; size_t n = 0, dropped = 0;
        if (!packed) { snprintf(e, elen, "function constant reflection allocation failed"); return -1; }
        for (NSString *k in fc) {
            NSArray *a = fc[k];
            if (![k isKindOfClass:[NSString class]] ||
                ![a isKindOfClass:[NSArray class]] || a.count == 0 || a.count > NVMTL_FC_BYTES) { dropped++; continue; }
            idx[n] = (uint32_t)k.integerValue; sz[n] = (uint32_t)a.count;
            for (NSUInteger m = 0; m < a.count; m++) bytes[n][m] = (uint8_t)[a[m] unsignedCharValue];
            pay[n] = bytes[n]; n++;
        }
        if (dropped) { snprintf(e, elen, "function constant reflection refused %lu malformed value(s)", (unsigned long)dropped); return -1; }
        if (n) {
            int rc = NVMTL_TRANSLATE(ll.UTF8String, idx, sz, pay, n, nil, NO, e, elen,
                    xlate_refl_fc(air_text_, stage.UTF8String, idx, sz, pay, n, j, jn, air_error_, air_capacity_));
            nvlog("reflection: %s carried %zu function constant(s) into reflection (rc %d)",
                  function->_fname.UTF8String ?: "?", n, rc);
            return rc;
        }
    }
    if (have && !xlate_refl_fc)
        nvlog("reflection: %s carries %lu function constant(s) but this translator exports no "
              "nvmtl_reflect_fc - any binding slot derived from a function constant WILL reflect at 0",
              function->_fname.UTF8String ?: "?", (unsigned long)fc.count);
    return NVMTL_TRANSLATE(ll.UTF8String, NULL, NULL, NULL, 0, nil, NO, e, elen,
            xlate_refl(air_text_, stage.UTF8String, j, jn, air_error_, air_capacity_));
}

static _Atomic unsigned long gRfHit, gRfMiss, gRfStored;
static NSData *nvmtl_reflect_air_cached(NVMTLFunction *function, NSString *ll, NSString *stage, char *e, size_t elen)
{
    NVMTLAirDigest *airDigest = nvmtl_air_state(ll);
    NSDictionary *fc = (function && [function->_fc isKindOfClass:[NSDictionary class]]) ? function->_fc : @{};
    NSDictionary *config = @{ @"stage": stage ?: @"", @"fc": fc, @"fcx": @(xlate_refl_fc != NULL) };
    NSData *json = [NSJSONSerialization isValidJSONObject:config]
                 ? [NSJSONSerialization dataWithJSONObject:config options:NSJSONWritingSortedKeys error:NULL] : nil;
    NSString *path = (airDigest && json) ? nvmtl_spvcache_path_air(airDigest, json, @"refl1") : nil;
    // <wtl>
    NSString *memoKey = path ?: ((airDigest && json) ? nvmtl_spvcache_memo_key_air(airDigest, json, @"refl1") : nil);
    const uint64_t t0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    const BOOL useCache = memoKey && !getenv("NVMTL_REFLCACHE_OFF") && !getenv("NVMTL_SPVCACHE_OFF");
    if (useCache) {
        NSData *mem = [nvmtl_memo() objectForKey:memoKey];
        if (mem) { ++gRfHit; nvmtl_cache_touch(path); return mem; }   // <wtl>
        NSData *hit = nvmtl_cache_read(path);
        id obj = hit.length ? [NSJSONSerialization JSONObjectWithData:hit options:0 error:NULL] : nil;
        if ([obj isKindOfClass:[NSDictionary class]] && [(NSDictionary *)obj count]) {
            unsigned long hn = ++gRfHit; nvmtl_cache_touch(path);   // <wtl>
            [nvmtl_memo() setObject:hit forKey:memoKey cost:hit.length];
            // </wtl>
            if (!(hn & (hn - 1))) nvlog("refl cache: HIT %s %lu B %.2f ms [%lu hit, %lu miss, %lu stored]", function ? function->_fname.UTF8String : "?",
                                        (unsigned long)hit.length, (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6, hn, (unsigned long)gRfMiss, (unsigned long)gRfStored);
            return hit;
        }
    }
    unsigned long mn = ++gRfMiss;
    uint8_t *j = NULL; size_t jn = 0;
    if (nvmtl_reflect_air(function, ll, stage, &j, &jn, e, elen) != 0) return nil;
    NSData *d = [NSData dataWithBytes:j length:jn];
    if (xlate_free) xlate_free(j, jn);
    id obj = d.length ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    // <wtl>
    if (path && [obj isKindOfClass:[NSDictionary class]] && [(NSDictionary *)obj count]) {
        NSData *stored = [d copy]; NSString *file = [path copy];
        nvmtl_cache_io(^{ if (nvmtl_spvcache_store(file, stored) == 0) gRfStored++; });
    }
    // </wtl>
    if (useCache && [obj isKindOfClass:[NSDictionary class]] && [(NSDictionary *)obj count]) [nvmtl_memo() setObject:d forKey:memoKey cost:d.length];   // <wtl>
    if (!(mn & (mn - 1))) nvlog("refl cache: miss %s %zu B %.2f ms [%lu hit, %lu miss, %lu stored]", function ? function->_fname.UTF8String : "?",
                                jn, (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6, (unsigned long)gRfHit, mn, (unsigned long)gRfStored);
    return d;
}

static _Atomic unsigned long gLkHit, gLkMiss, gLkStored;
static NSData *nvmtl_translate_link_cached(NSString *ll, NSString *stage, const uint32_t *idx, const uint32_t *sizes,
                                           const uint8_t *const *payloads, size_t n, NSString **err)
{
    NSData *air = [ll dataUsingEncoding:NSUTF8StringEncoding];
    NSData *st = [(stage ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    size_t *ord = calloc(n ? n : 1, sizeof *ord);
    if (!air || !st || !ord || !nvmtl_xlate_ready()) { free(ord); return nvmtl_translate_with_fc(ll, stage, idx, sizes, payloads, n, err); }
    for (size_t k = 0; k < n; k++) ord[k] = k;
    for (size_t a = 1; a < n; a++) for (size_t b = a; b > 0 && idx[ord[b - 1]] > idx[ord[b]]; b--) { size_t x = ord[b]; ord[b] = ord[b - 1]; ord[b - 1] = x; }
    NSMutableData *key = [NSMutableData data]; uint64_t size = air.length, sl = st.length, nn = n;
    [key appendBytes:&size length:sizeof size]; [key appendData:air];
    [key appendBytes:&sl length:sizeof sl]; [key appendData:st]; [key appendBytes:&nn length:sizeof nn];
    for (size_t k = 0; k < n; k++) { size_t q = ord[k];
        [key appendBytes:&idx[q] length:sizeof idx[q]]; [key appendBytes:&sizes[q] length:sizeof sizes[q]];
        if (sizes[q] && payloads[q]) [key appendBytes:payloads[q] length:sizes[q]]; }
    free(ord);
    const uint64_t t0 = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    const BOOL cacheOff = (getenv("NVMTL_LINKCACHE_OFF") || getenv("NVMTL_FCCACHE_OFF")) ? YES : NO;
    if (nvmtl_fscache_active()) {
        uint8_t lkKey[32] = {0};
        CC_SHA256_CTX lctx; CC_SHA256_Init(&lctx);
        static const char tag[4] = {'L','K','1','\0'};
        CC_SHA256_Update(&lctx, tag, sizeof tag);
        const char *xt = nvmtl_xlate_tag();
        CC_SHA256_Update(&lctx, xt, (CC_LONG)strlen(xt) + 1);
        CC_SHA256_Update(&lctx, key.bytes, (CC_LONG)key.length);
        CC_SHA256_Final(lkKey, &lctx);
        char hex[65];
        for (int i = 0; i < 32; i++) snprintf(hex + 2 * i, 3, "%02x", lkKey[i]);
        NSString *memoKey = cacheOff ? nil : [NSString stringWithFormat:@"fsc-lk1:%s", hex];
        NSData *hit = memoKey ? [nvmtl_memo() objectForKey:memoKey] : nil;
        nvmtl_fsc_t *fsc = cacheOff ? NULL : nvmtl_fsc_global();
        if (!hit && fsc) {
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, lkKey, &sl)) {
                if (sl.size) {
                    NSData *cand = [NSData dataWithBytes:sl.data length:sl.size];
                    if (nvmtl_is_spirv(cand)) hit = cand;
                }
                nvmtl_fsc_release(&sl);
                if (hit && memoKey) [nvmtl_memo() setObject:hit forKey:memoKey cost:hit.length];
            }
        }
        if (hit) {
            unsigned long hn = ++gLkHit;
            if (!(hn & (hn - 1))) nvlog("link cache: HIT %lu B %.2f ms [%lu hit, %lu miss, %lu stored]", (unsigned long)hit.length,
                                        (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6, hn, (unsigned long)gLkMiss, (unsigned long)gLkStored);
            return hit;
        }
        unsigned long mn = ++gLkMiss;
        NSData *result = nvmtl_translate_with_fc(ll, stage, idx, sizes, payloads, n, err);
        if (result && nvmtl_is_spirv(result)) {
            if (memoKey) [nvmtl_memo() setObject:result forKey:memoKey cost:result.length];
            if (fsc && nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, lkKey, result.bytes, result.length, NVMTL_FSC_PUT_ASYNC) == NVMTL_FSC_OK)
                gLkStored++;
        }
        if (!(mn & (mn - 1))) nvlog("link cache: miss %lu B %.2f ms [%lu hit, %lu miss, %lu stored]", (unsigned long)result.length,
                                    (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6, (unsigned long)gLkHit, mn, (unsigned long)gLkStored);
        return result;
    }
    NSString *path = nvmtl_spvcache_path(key, @"lk1");
    NSString *memoKey = cacheOff ? nil : path;
    NSData *hit = nvmtl_spv_cached(memoKey);
    if (hit) {
        unsigned long hn = ++gLkHit;
        if (!(hn & (hn - 1))) nvlog("link cache: HIT %lu B %.2f ms [%lu hit, %lu miss, %lu stored]", (unsigned long)hit.length,
                                    (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6, hn, (unsigned long)gLkMiss, (unsigned long)gLkStored);
        return hit;
    }
    unsigned long mn = ++gLkMiss;
    NSData *result = nvmtl_translate_with_fc(ll, stage, idx, sizes, payloads, n, err);
    // <wtl>
    if (result && path) {
        NSData *stored = [result copy]; NSString *file = [path copy];
        if (memoKey && nvmtl_is_spirv(stored)) [nvmtl_memo() setObject:stored forKey:memoKey cost:stored.length];
        nvmtl_cache_io(^{ if (nvmtl_spvcache_store(file, stored) == 0) gLkStored++; });
    }
    // </wtl>
    if (!(mn & (mn - 1))) nvlog("link cache: miss %lu B %.2f ms [%lu hit, %lu miss, %lu stored]", (unsigned long)result.length,
                                (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - t0) / 1e6, (unsigned long)gLkHit, mn, (unsigned long)gLkStored);
    return result;
}

static NSData *nvmtl_reflect_cached_by_fn(NVMTLFunction *function, char *e, size_t elen)
{
    if (!function || !function->_stage.length) return nil;
    if (nvmtl_fscache_active() && !getenv("NVMTL_REFLCACHE_OFF") && !getenv("NVMTL_SPVCACHE_OFF")) {
        nvmtl_fsc_t *fsc = nvmtl_fsc_global();
        uint8_t rkey[32];
        nvmtl_make_refl_fsc_key(function, rkey);
        if (fsc) {
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, rkey, &sl)) {
                NSData *hit = sl.size ? [NSData dataWithBytes:sl.data length:sl.size] : nil;
                nvmtl_fsc_release(&sl);
                if (hit.length) { ++gRfHit; return hit; }
            }
        }
        NSString *ll = nvmtl_fn_air(function);
        if (!ll || !nvmtl_xlate_ready() || !xlate_refl) return nil;
        ++gRfMiss;
        uint8_t *j = NULL; size_t jn = 0;
        if (nvmtl_reflect_air(function, ll, function->_stage, &j, &jn, e, elen) != 0) return nil;
        NSData *d = [NSData dataWithBytes:j length:jn];
        if (xlate_free) xlate_free(j, jn);
        if (fsc && d.length) {
            if (nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, rkey, d.bytes, d.length, NVMTL_FSC_PUT_ASYNC) == NVMTL_FSC_OK)
                ++gRfStored;
        }
        return d;
    }
    NSString *ll = nvmtl_fn_air(function);
    if (!ll || !nvmtl_xlate_ready() || !xlate_refl) return nil;
    return nvmtl_reflect_air_cached(function, ll, function->_stage, e, elen);
}

NSDictionary *nvmtl_function_reflection(NVMTLFunction *function)
{
    if (!function) return nil;
    @synchronized (function) {
        if (function->_refl) return function->_refl.count ? function->_refl : nil;
        function->_refl = @{};
        NSString *stage = function->_stage, *name = function->_fname;
        if (!stage.length) { nvlog("reflection: %s has no stage — cannot be reflected", name.UTF8String ?: "?"); return nil; }
        char e[512] = { 0 };
        NSData *d = nvmtl_reflect_cached_by_fn(function, e, sizeof e);
        if (!d) { nvlog("reflection for %s FAILED: %s", name.UTF8String, e); return nil; }
        size_t jn = d.length;
        NSDictionary *refl = [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL];
        if ([refl isKindOfClass:[NSDictionary class]] && refl.count) function->_refl = refl;
        else nvlog("reflection for %s: JSON did not parse (%zu bytes)", name.UTF8String, jn);
        return function->_refl.count ? function->_refl : nil;
    }
}

static NSString *nvmtl_air_quoted_after(NSString *line, NSString *key, NSUInteger from) {
    NSString *k = [NSString stringWithFormat:@"!\"%@\", !\"", key];
    NSRange r = [line rangeOfString:k options:0 range:NSMakeRange(from, line.length - from)];
    if (r.location == NSNotFound) return nil;
    NSUInteger s = r.location + r.length;
    NSRange q = [line rangeOfString:@"\"" options:0 range:NSMakeRange(s, line.length - s)];
    return q.location == NSNotFound ? nil : [line substringWithRange:NSMakeRange(s, q.location - s)];
}
static NSInteger nvmtl_air_i32_after(NSString *line, NSString *key) {
    NSString *k = [NSString stringWithFormat:@"!\"%@\", i32 ", key];
    NSRange r = [line rangeOfString:k];
    if (r.location == NSNotFound) return -1;
    return [[line substringFromIndex:r.location + r.length] integerValue];
}
static NSString *nvmtl_air_node_after(NSString *line, NSString *key, NSUInteger from, NSUInteger *end) {
    NSString *k = [NSString stringWithFormat:@"!\"%@\", !", key];
    NSRange r = [line rangeOfString:k options:0 range:NSMakeRange(from, line.length - from)];
    if (r.location == NSNotFound) return nil;
    NSUInteger s = r.location + r.length, e = s;
    while (e < line.length && isdigit([line characterAtIndex:e])) e++;
    if (end) *end = e;
    return e > s ? [@"!" stringByAppendingString:[line substringWithRange:NSMakeRange(s, e - s)]] : nil;
}
static NSString *nvmtl_air_quoted_before(NSString *line, NSUInteger at, NSUInteger *start) {
    if (at < 4 || [line characterAtIndex:at - 1] != '"') return nil;
    NSRange q = [line rangeOfString:@"!\"" options:NSBackwardsSearch range:NSMakeRange(0, at - 1)];
    if (q.location == NSNotFound) return nil;
    if (start) *start = q.location;
    return [line substringWithRange:NSMakeRange(q.location + 2, at - 1 - (q.location + 2))];
}
static void nvmtl_air_walk_struct(NSDictionary *nodes, NSString *node, NSString *bufKey, NSMutableDictionary *members, NSMutableDictionary *types, NSMutableSet *seen) {
    if (!node || [seen containsObject:node]) return;
    [seen addObject:node];
    NSString *line = nodes[node]; if (!line) return;
    NSString *tag = @"!\"air.indirect_argument\", ";
    NSRange r = [line rangeOfString:tag];
    while (r.location != NSNotFound) {
        NSUInteger nameStart = 0; NSString *name = r.location >= 2 ? nvmtl_air_quoted_before(line, r.location - 2, &nameStart) : nil;
        NSString *type = (name && nameStart >= 2) ? nvmtl_air_quoted_before(line, nameStart - 2, NULL) : nil;
        NSUInteger after = r.location + r.length;
        NSInteger id_ = -1;
        if ([line rangeOfString:@"i32 " options:NSAnchoredSearch range:NSMakeRange(after, line.length - after)].location != NSNotFound) {
            id_ = [[line substringFromIndex:after + 4] integerValue];
        } else if (after < line.length && [line characterAtIndex:after] == '!') {
            NSUInteger e = after + 1; while (e < line.length && isdigit([line characterAtIndex:e])) e++;
            NSString *ref = [line substringWithRange:NSMakeRange(after, e - after)];
            NSString *argLine = nodes[ref];
            if (argLine) {
                id_ = nvmtl_air_i32_after(argLine, @"air.location_index");
                if (id_ < 0) id_ = [[argLine substringFromIndex:MIN(argLine.length, (NSUInteger)[argLine rangeOfString:@"!{i32 "].location + 6)] integerValue];
            }
        }
        if (name && id_ >= 0) {
            NSString *k = [NSString stringWithFormat:@"%@:%ld", bufKey, (long)id_];
            if (!members[k]) { members[k] = name; if (type) types[k] = type; }
        }
        r = [line rangeOfString:tag options:0 range:NSMakeRange(after, line.length - after)];
    }
}
static void nvmtl_air_plain_struct(NSDictionary *nodes, NSString *node, NSInteger loc, NSMutableDictionary *plain) {
    NSString *line = node ? nodes[node] : nil; if (!line || loc < 0) return;
    if ([line rangeOfString:@"!\"air.indirect_argument\""].location != NSNotFound) return;
    NSRange br = [line rangeOfString:@"!{"]; if (br.location == NSNotFound) return;
    NSMutableArray *tok = [NSMutableArray array]; NSMutableString *cur = [NSMutableString string]; BOOL q = NO;
    for (NSUInteger i = br.location + 2; i < line.length; i++) {
        unichar c = [line characterAtIndex:i];
        if (c == '"') q = !q;
        if (!q && (c == ',' || c == '}')) { NSString *t = [cur stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]; if (t.length) [tok addObject:t]; [cur setString:@""]; if (c == '}') break; continue; }
        [cur appendFormat:@"%C", c];
    }
    NSMutableArray *ms = [NSMutableArray array];
    for (NSUInteger i = 0; i + 4 < tok.count; ) {
        NSString *a = tok[i], *b = tok[i + 1], *c = tok[i + 2], *t = tok[i + 3], *n = tok[i + 4];
        if ([a hasPrefix:@"i32 "] && [b hasPrefix:@"i32 "] && [c hasPrefix:@"i32 "] && [t hasPrefix:@"!\""] && [n hasPrefix:@"!\""] && t.length > 3 && n.length > 3) {
            [ms addObject:@{ @"off": @([[a substringFromIndex:4] integerValue]), @"size": @([[b substringFromIndex:4] integerValue]),
                             @"type": [t substringWithRange:NSMakeRange(2, t.length - 3)], @"name": [n substringWithRange:NSMakeRange(2, n.length - 3)] }];
            i += 5;
        } else i++;
    }
    if (ms.count) plain[@(loc)] = ms;
}
static NSData *nvmtl_encode_air_names(NSDictionary *anm) {
    if (![anm isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *plain = anm[@"plain"];
    NSMutableDictionary *plainStr = [NSMutableDictionary new];
    if ([plain isKindOfClass:[NSDictionary class]]) {
        for (id k in plain) plainStr[[k description]] = plain[k];
    }
    NSDictionary *wire = @{
        @"args": anm[@"args"] ?: @{},
        @"members": anm[@"members"] ?: @{},
        @"types": anm[@"types"] ?: @{},
        @"plain": plainStr,
    };
    return [NSPropertyListSerialization dataWithPropertyList:wire format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}

static NSDictionary *nvmtl_decode_air_names(NSData *pd) {
    if (!pd.length) return nil;
    id parsed = [NSPropertyListSerialization propertyListWithData:pd options:NSPropertyListImmutable format:NULL error:NULL];
    if (![parsed isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *p = (NSDictionary *)parsed;
    NSDictionary *plainStr = p[@"plain"];
    NSMutableDictionary *plainNum = [NSMutableDictionary new];
    if ([plainStr isKindOfClass:[NSDictionary class]]) {
        for (id k in plainStr) plainNum[@([k integerValue])] = plainStr[k];
    }
    return @{
        @"args": p[@"args"] ?: @{},
        @"members": p[@"members"] ?: @{},
        @"types": p[@"types"] ?: @{},
        @"plain": [plainNum copy],
    };
}

NSDictionary *nvmtl_air_names(NVMTLFunction *fn)
{
    if (!fn) return nil;
    @synchronized (fn) {
        if (fn->_airNames) return fn->_airNames;
        BOOL meshStage = [fn->_stage isEqual:@"object"] || [fn->_stage isEqual:@"mesh"];
        NSMutableArray *meshArgs = meshStage ? [NSMutableArray new] : nil;
        uint8_t anmKey[32] = {0};
        BOOL haveAnmKey = NO;
        nvmtl_fsc_t *fsc = nvmtl_fscache_active() ? nvmtl_fsc_global() : NULL;
        if (fsc && !meshStage) { // The cached name format lacks payload and threadgroup layout.
            uint8_t sk[32];
            if (nvmtl_fn_refl_key(fn, sk)) {
                CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
                static const char tag[4] = {'A','N','M','2'};
                CC_SHA256_Update(&ctx, tag, 4); CC_SHA256_Update(&ctx, sk, 32);
                CC_SHA256_Final(anmKey, &ctx);
                haveAnmKey = YES;
                nvmtl_fsc_slice_t sl = {0};
                if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_LIB_INDEX, anmKey, &sl)) {
                    NSData *pd = sl.size ? [NSData dataWithBytes:sl.data length:sl.size] : nil;
                    nvmtl_fsc_release(&sl);
                    NSDictionary *decoded = nvmtl_decode_air_names(pd);
                    if (decoded) {
                        fn->_airNames = decoded;
                        return fn->_airNames;
                    }
                }
            }
        }
        NSMutableDictionary *args = [NSMutableDictionary new], *members = [NSMutableDictionary new], *types = [NSMutableDictionary new];
        NSMutableDictionary *plain = [NSMutableDictionary new];
        NSString *ll = nvmtl_fn_argument_air(fn), *fname = fn->_fname;
        if (!ll.length || !fname.length) {
            fn->_airNames = @{ @"args": @{}, @"members": @{}, @"types": @{}, @"plain": @{} };
            return fn->_airNames;
        }
        NSMutableDictionary *nodes = [NSMutableDictionary new];
        NSString *entryLine = nil; NSString *entryNeedle = [NSString stringWithFormat:@"@%@, ", fname];
        NSArray *lines = [ll componentsSeparatedByString:@"\n"];
        for (NSString *line in lines) {
            if (![line hasPrefix:@"!"]) continue;
            NSRange eq = [line rangeOfString:@" = !{"]; if (eq.location == NSNotFound) continue;
            nodes[[line substringToIndex:eq.location]] = line;
            if (!entryLine && [line rangeOfString:entryNeedle].location != NSNotFound) entryLine = line;
        }
        if (!entryLine) {
            nvlog("air names: no entry node for %s", fname.UTF8String);
            fn->_airNames = @{ @"args": @{}, @"members": @{}, @"types": @{}, @"plain": @{} };
            return fn->_airNames;
        }
        NSRange nr = [entryLine rangeOfString:entryNeedle];
        NSArray *erefs = [[entryLine substringFromIndex:nr.location + nr.length] componentsSeparatedByString:@", "];
        if (erefs.count < 2) {
            nvlog("air names: the entry node for %s has %lu reference(s) after the function, no argument list — "
                  "nothing named", fname.UTF8String, (unsigned long)erefs.count);
            fn->_airNames = @{ @"args": @{}, @"members": @{}, @"types": @{}, @"plain": @{} };
            return fn->_airNames;
        }
        NSString *argsRef = [erefs[1] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"} "]];
        NSString *argsLine = nodes[argsRef];
        if (!argsLine) {
            fn->_airNames = @{ @"args": @{}, @"members": @{}, @"types": @{}, @"plain": @{} };
            return fn->_airNames;
        }
        NSRange br = [argsLine rangeOfString:@"!{"];
        if (br.location == NSNotFound) {
            fn->_airNames = @{ @"args": @{}, @"members": @{}, @"types": @{}, @"plain": @{} };
            return fn->_airNames;
        }
        NSArray *refs = [[[argsLine substringFromIndex:br.location + 2] stringByReplacingOccurrencesOfString:@"}" withString:@""] componentsSeparatedByString:@", "];
        for (NSString *ref0 in refs) {
            NSString *ref = [ref0 stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            NSString *line = nodes[ref]; if (!line) continue;
            if (meshStage && ([line containsString:@"!\"air.payload\""] || nvmtl_air_i32_after(line, @"air.address_space") == 3)) {
                [meshArgs addObject:line];
                continue;
            }
            NSString *kind = nil;
            if ([line rangeOfString:@"!\"air.buffer\""].location != NSNotFound || [line rangeOfString:@"!\"air.indirect_buffer\""].location != NSNotFound) kind = @"buffer";
            else if ([line rangeOfString:@"!\"air.texture\""].location != NSNotFound) kind = @"texture";
            else if ([line rangeOfString:@"!\"air.sampler\""].location != NSNotFound) kind = @"sampler";
            else continue;
            NSInteger loc = nvmtl_air_i32_after(line, @"air.location_index");
            NSString *name = nvmtl_air_quoted_after(line, @"air.arg_name", 0);
            if (loc < 0 || !name) continue;
            NSString *k = [NSString stringWithFormat:@"%@:%ld", kind, (long)loc];
            args[k] = name;
            NSString *tn = nvmtl_air_quoted_after(line, @"air.arg_type_name", 0); if (tn) types[k] = tn;
            if ([kind isEqualToString:@"buffer"]) {
                NSString *st = nvmtl_air_node_after(line, @"air.struct_type_info", 0, NULL);
                if (st) nvmtl_air_walk_struct(nodes, st, [NSString stringWithFormat:@"%ld", (long)loc], members, types, [NSMutableSet new]);
                if (st) nvmtl_air_plain_struct(nodes, st, loc, plain);
            }
        }
        NSUInteger np = 0; for (NSArray *pm in plain.allValues) np += pm.count;
        nvlog("air names: %s — %lu argument(s), %lu struct member(s) named, %lu plain-struct member(s)", fname.UTF8String, (unsigned long)args.count, (unsigned long)members.count, (unsigned long)np);
        /* Publish immutable snapshots only AFTER populating all four dictionaries. */
        fn->_airNames = @{ @"args": [args copy], @"members": [members copy], @"types": [types copy], @"plain": [plain copy], @"meshArgs": meshArgs.copy ?: @[] };
        if (haveAnmKey && fsc && !fn->_argsRaw) {
            NSData *pd = nvmtl_encode_air_names(fn->_airNames);
            if (pd.length)
                (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_LIB_INDEX, anmKey, pd.bytes, pd.length, NVMTL_FSC_PUT_ASYNC);
        }
        return fn->_airNames;
    }
}

static NSUInteger nvmtl_air_max_tg_scan(NSString *ll, NSString *fname, NSString *attribute);   // <wtl>
// Bytes of an LLVM type as AIR lays it out (a vector is aligned to its size rounded up to a power of two); *p moves past it.
// 0 = a type this does not know.
static NSUInteger nvmtl_air_type_size(const char **p, NSDictionary<NSString *, NSString *> *types, NSUInteger *align, int depth)
{
    const char *s = *p; while (*s == ' ') s++;
    NSUInteger size = 0, a = 1; char *end = NULL;
    if (depth > 32) return 0;
    if (*s == '[' || (*s == '<' && s[1] != '{')) {   // array, vector
        const BOOL vector = *s == '<';
        const unsigned long n = strtoul(s + 1, &end, 10);
        for (s = end; *s == ' ' || *s == 'x'; s++) {}
        size = n * nvmtl_air_type_size(&s, types, &a, depth + 1);
        if (*s != ']' && *s != '>') return 0;
        s++;
        if (vector) { for (a = 1; a < size; a *= 2) {} size = a; }
    } else if (*s == '{' || *s == '<') {   // struct, packed in <>
        const BOOL packed = *s == '<';
        for (s += packed ? 2 : 1; *s == ' '; s++) {}
        while (*s && *s != '}') {
            NSUInteger ma = 1; const NSUInteger m = nvmtl_air_type_size(&s, types, &ma, depth + 1);
            if (!m) return 0;
            if (!packed) { size = (size + ma - 1) / ma * ma; a = MAX(a, ma); }
            size += m;
            while (*s == ' ' || *s == ',') s++;
        }
        if (*s != '}') return 0;
        s += packed ? 2 : 1;
        size = (size + a - 1) / a * a;
    } else if (*s == '%') {
        const char *e = s + 1;
        if (*e == '"') { e = strchr(e + 1, '"'); if (!e) return 0; e++; }
        else while (isalnum((unsigned char)*e) || *e == '.' || *e == '_' || *e == '$' || *e == '-') e++;
        const char *body = types[[[NSString alloc] initWithBytes:s length:(NSUInteger)(e - s) encoding:NSUTF8StringEncoding]].UTF8String;
        if (!body) return 0;
        size = nvmtl_air_type_size(&body, types, &a, depth + 1); s = e;
    } else if (*s == 'i') { size = a = (strtoul(s + 1, &end, 10) + 7) / 8; s = end; }
    else if (!strncmp(s, "half", 4)) { size = a = 2; s += 4; }
    else if (!strncmp(s, "bfloat", 6)) { size = a = 2; s += 6; }
    else if (!strncmp(s, "float", 5)) { size = a = 4; s += 5; }
    else if (!strncmp(s, "double", 6)) { size = a = 8; s += 6; }
    else if (!strncmp(s, "ptr", 3)) { size = a = 8; s += 3; }
    else return 0;
    if (!strncmp(s, " addrspace(", 11)) { const char *close = strchr(s, ')'); if (close) s = close + 1; }
    while (*s == '*') { size = a = 8; s++; }   // the typed pointers of older AIR
    *p = s; *align = a; return size;
}
// The threadgroup variables a kernel declares itself are the module's addrspace(3) globals ([[threadgroup(n)]] memory is a
// pointer argument, not a global). Metal gives threadgroup lengths in multiples of 16 bytes.
static NSUInteger nvmtl_air_static_tg_scan(NSString *ll)
{
    NSMutableDictionary<NSString *, NSString *> *types = [NSMutableDictionary new];
    NSMutableArray<NSString *> *globals = [NSMutableArray new];
    [ll enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        if ([line hasPrefix:@"%"]) {
            const NSRange r = [line rangeOfString:@" = type "];
            if (r.location != NSNotFound) types[[line substringToIndex:r.location]] = [line substringFromIndex:NSMaxRange(r)];
        } else if ([line hasPrefix:@"@"] && [line containsString:@" addrspace(3) global "]) [globals addObject:line];
    }];
    NSUInteger total = 0;
    for (NSString *line in globals) {
        const char *s = strstr(line.UTF8String, " addrspace(3) global ") + strlen(" addrspace(3) global ");
        NSUInteger a = 1; const NSUInteger size = nvmtl_air_type_size(&s, types, &a, 0);
        if (!size) { nvlog("staticThreadgroupMemoryLength: unknown type, not counted: %s", line.UTF8String); continue; }
        const NSRange r = [line rangeOfString:@", align " options:NSBackwardsSearch];
        if (r.location != NSNotFound) a = MAX(a, (NSUInteger)[line substringFromIndex:NSMaxRange(r)].integerValue);
        total = (total + a - 1) / a * a + size;
    }
    return (total + 15) / 16 * 16;
}
NSUInteger nvmtl_air_static_tg(NVMTLFunction *fn)
{
    if (!fn) return 0;
    uint8_t key[32]; BOOL keyed = NO;
    nvmtl_fsc_t *fsc = nvmtl_fscache_active() ? nvmtl_fsc_global() : NULL;   // the module's text needs LLVM
    if (fsc && nvmtl_fn_stage_key(fn, key)) {
        CC_SHA256_CTX c; CC_SHA256_Init(&c); CC_SHA256_Update(&c, "STG1", 4); CC_SHA256_Update(&c, key, 32); CC_SHA256_Final(key, &c);
        keyed = YES;
        nvmtl_fsc_slice_t sl = {0};
        if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_LIB_INDEX, key, &sl)) {
            uint32_t v = 0; const BOOL ok = sl.size == sizeof v;
            if (ok) memcpy(&v, sl.data, sizeof v);
            nvmtl_fsc_release(&sl);
            if (ok) return v;
        }
    }
    NSString *ll = nvmtl_fn_air(fn);
    if (!ll.length) return 0;
    const uint32_t v = (uint32_t)nvmtl_air_static_tg_scan(ll);
    if (keyed) (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_LIB_INDEX, key, &v, sizeof v, NVMTL_FSC_PUT_ASYNC);
    return v;
}
NSUInteger nvmtl_air_max_tg(NVMTLFunction *fn)
{
    if (!fn || !fn->_fname.length) return 0;
    if (!fn->_air && fn->_airBitcode.length &&
        memmem(fn->_airBitcode.bytes, fn->_airBitcode.length, "air.max_work_group_size", 23) == NULL)
        return 0;
    uint8_t mtgKey[32] = {0};
    BOOL haveMtgKey = NO;
    nvmtl_fsc_t *fsc = nvmtl_fscache_active() ? nvmtl_fsc_global() : NULL;
    if (fsc) {
        uint8_t sk[32];
        if (nvmtl_fn_stage_key(fn, sk)) {
            CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
            static const char tag[4] = {'M','T','G','1'};
            CC_SHA256_Update(&ctx, tag, 4); CC_SHA256_Update(&ctx, sk, 32);
            CC_SHA256_Final(mtgKey, &ctx);
            haveMtgKey = YES;
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_LIB_INDEX, mtgKey, &sl)) {
                uint32_t v = 0;
                const BOOL ok = (sl.size == sizeof v);
                if (ok) memcpy(&v, sl.data, sizeof v);
                nvmtl_fsc_release(&sl);
                if (ok) return (NSUInteger)v;
            }
        }
    }
    NSString *ll = nvmtl_fn_air(fn), *fname = fn->_fname;
    if (!ll.length || !fname.length) return 0;
    // <wtl>
    // The scan walks the whole module; a pipeline state is made for the same function on every VideoToolbox transfer,
    // so the answer is kept on the module text by function name.
    NSMutableDictionary *memo = nil;
    if (ll.length >= 4096 && objc_getAssociatedObject(ll, NVMTL_AIRTEXT_KEY)) @synchronized (ll) {
        memo = objc_getAssociatedObject(ll, NVMTL_AIRTG_KEY);
        if (!memo) { memo = [NSMutableDictionary new]; objc_setAssociatedObject(ll, NVMTL_AIRTG_KEY, memo, OBJC_ASSOCIATION_RETAIN); }
        NSNumber *known = memo[fname];
        if (known) return known.unsignedIntegerValue;
    }
    const NSUInteger found = nvmtl_air_max_tg_scan(ll, fname, @"air.max_work_group_size");
    if (memo) @synchronized (ll) { memo[fname] = @(found); }
    if (haveMtgKey && fsc) {
        uint32_t v = (uint32_t)found;
        (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_LIB_INDEX, mtgKey, &v, sizeof v, NVMTL_FSC_PUT_ASYNC);
    }
    return found;
}
// </wtl>
/* The threadgroup size a kernel is compiled for, {0,0,0} when it states none. The compiler writes it as the function
 * attribute "work-group-size"="x,y,z", always together with the thread limit that nvmtl_air_max_tg finds quickly. */
MTLSize nvmtl_air_required_tg(NVMTLFunction *fn)
{
    const MTLSize none = MTLSizeMake(0, 0, 0);
    if (!nvmtl_air_max_tg(fn)) return none;
    NSString *ll = nvmtl_fn_air(fn);
    if ([ll rangeOfString:@"\"work-group-size\"=\"" options:NSLiteralSearch].location == NSNotFound) return none;
    for (NSString *name in @[[NSString stringWithFormat:@"@%@(", fn->_fname], [NSString stringWithFormat:@"@\"%@\"(", fn->_fname]])
    for (NSRange r = NSMakeRange(0, ll.length);;) {
        const NSRange m = [ll rangeOfString:name options:NSLiteralSearch range:r];
        if (m.location == NSNotFound) break;
        const NSRange ln = [ll lineRangeForRange:m];
        r = NSMakeRange(NSMaxRange(ln), ll.length - NSMaxRange(ln));
        NSString *line = [ll substringWithRange:ln];
        if (![line hasPrefix:@"define "]) continue;
        const NSRange group = [line rangeOfString:@" #" options:NSBackwardsSearch | NSLiteralSearch];
        if (group.location == NSNotFound) return none;
        const NSRange at = [ll rangeOfString:[NSString stringWithFormat:@"\nattributes #%ld = {", (long)[[line substringFromIndex:NSMaxRange(group)] integerValue]] options:NSLiteralSearch];
        if (at.location == NSNotFound) return none;
        NSString *text = [ll substringWithRange:[ll lineRangeForRange:NSMakeRange(at.location + 1, 0)]];
        const NSRange size = [text rangeOfString:@"\"work-group-size\"=\"" options:NSLiteralSearch];
        if (size.location == NSNotFound) return none;
        NSArray<NSString *> *v = [[text substringFromIndex:NSMaxRange(size)] componentsSeparatedByString:@","];
        return v.count < 3 ? none : MTLSizeMake((NSUInteger)v[0].integerValue, (NSUInteger)v[1].integerValue, (NSUInteger)v[2].integerValue);
    }
    return none;
}
static NSUInteger nvmtl_air_max_tg_scan(NSString *ll, NSString *fname, NSString *attribute)   // <wtl>
{
    for (NSString *needle in @[[NSString stringWithFormat:@"@%@, ", fname], [NSString stringWithFormat:@"@\"%@\", ", fname]])
    for (NSRange r = NSMakeRange(0, ll.length);;) {
        NSRange m = [ll rangeOfString:needle options:NSLiteralSearch range:r];
        if (m.location == NSNotFound) break;
        NSRange ln = [ll lineRangeForRange:m];
        r = NSMakeRange(NSMaxRange(ln), ll.length - NSMaxRange(ln));
        if ([ll characterAtIndex:ln.location] != '!' || [ll rangeOfString:@" = !{" options:NSLiteralSearch range:ln].location == NSNotFound) continue;
        NSString *tail = [ll substringWithRange:NSMakeRange(NSMaxRange(m), NSMaxRange(ln) - NSMaxRange(m))];
        NSArray *refs = [[tail stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"}\r\n "]] componentsSeparatedByString:@", "];
        for (NSUInteger k = 2; k < refs.count; k++) {
            NSString *want = [NSString stringWithFormat:@"\n%@ = !{!\"%@\", i32 ", refs[k], attribute];
            NSRange a = [ll rangeOfString:want options:NSLiteralSearch];
            if (a.location != NSNotFound)
                return (NSUInteger)MAX(0, [[ll substringWithRange:NSMakeRange(NSMaxRange(a), MIN((NSUInteger)12, ll.length - NSMaxRange(a)))] integerValue]);
        }
        return 0;
    }
    return 0;
}

NSArray<NSDictionary *> *nvmtl_argbuf_fields(NVMTLFunction *function, NSUInteger ownerBufferIndex)
{
    NSDictionary *refl = nvmtl_function_reflection(function);
    if (!refl) return nil;
    NSString *name = function->_fname;
    NSArray *all = refl[@"argument_buffer_fields"];
    if (![all isKindOfClass:[NSArray class]]) return nil;
    NSMutableArray *mine = [NSMutableArray new];
    for (NSDictionary *f in all)
        if ([f[@"buffer_index"] unsignedLongValue] == ownerBufferIndex) [mine addObject:f];
    nvlog("argument encoder: %s buffer(%lu) has %lu field(s)", name.UTF8String, (unsigned long)ownerBufferIndex, (unsigned long)mine.count);
    return mine;
}

// The tokens of one AIR metadata tuple `!N = !{a, b, ...}`, commas inside quoted strings kept
// (`!"texture2d<float, sample>"` is one token).
static NSArray<NSString *> *nvmtl_air_tuple_tokens(NSString *line)
{
    NSRange br = line ? [line rangeOfString:@"!{"] : NSMakeRange(NSNotFound, 0);
    if (br.location == NSNotFound) return @[];
    NSMutableArray *tok = [NSMutableArray array]; NSMutableString *cur = [NSMutableString string]; BOOL q = NO;
    for (NSUInteger i = br.location + 2; i < line.length; i++) {
        unichar c = [line characterAtIndex:i];
        if (c == '"') q = !q;
        if (!q && (c == ',' || c == '}')) {
            NSString *t = [cur stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (t.length) [tok addObject:t];
            [cur setString:@""];
            if (c == '}') break;
            continue;
        }
        [cur appendFormat:@"%C", c];
    }
    return tok;
}
// One `air.struct_type_info` tuple: members of `i32 offset, i32 size, i32 count, !"type", !"name",
// !"air.indirect_argument", leaf`. A leaf is either a node with the member's `air.location_index` (its [[id]] inside the
// struct), or, for a nested struct - whose member starts with `!"air.struct_type_info", !child` - `i32 id`, the
// struct's own [[id]]. An encoder addresses a nested member by its struct's id plus its id inside the struct, at the
// struct's offset plus its own (Metal numbers ImageIO's xdr::colorTransformIn trc.lut 11 at byte 64 this way).
enum { NVMTL_ARGBUF_MAX = 65536 };   // the most members nvmtl_argenc_prebuild indexes
static void nvmtl_air_argbuf_walk(NSDictionary *nodes, NSString *node, NSUInteger baseId, NSUInteger baseOff, NSUInteger depth,
                                  NSUInteger bufferIndex, NSMutableArray *out)
{
    if (depth > 16) return;
    NSArray<NSString *> *tok = nvmtl_air_tuple_tokens(nodes[node]);
    for (NSUInteger i = 0; i < tok.count; ) {
        NSString *child = nil; NSUInteger j = i;
        if ([tok[j] isEqualToString:@"!\"air.struct_type_info\""] && j + 1 < tok.count) { child = tok[j + 1]; j += 2; }
        if (j + 6 >= tok.count || ![tok[j] hasPrefix:@"i32 "] || ![tok[j + 1] hasPrefix:@"i32 "] || ![tok[j + 2] hasPrefix:@"i32 "]
            || ![tok[j + 3] hasPrefix:@"!\""] || ![tok[j + 4] hasPrefix:@"!\""] || tok[j + 4].length < 3 || ![tok[j + 4] hasSuffix:@"\""]
            || ![tok[j + 5] isEqualToString:@"!\"air.indirect_argument\""]) {
            i++; continue;
        }
        const NSUInteger off = (NSUInteger)[[tok[j] substringFromIndex:4] integerValue], size = (NSUInteger)[[tok[j + 1] substringFromIndex:4] integerValue];
        const NSUInteger many = MAX(1, [[tok[j + 2] substringFromIndex:4] integerValue]);   // T v[n]: each element follows the last in ids and in bytes
        NSString *ref = tok[j + 6], *name = [tok[j + 4] substringWithRange:NSMakeRange(2, tok[j + 4].length - 3)];
        if (child) {
            NSUInteger id0 = baseId + ([ref hasPrefix:@"i32 "] ? (NSUInteger)[[ref substringFromIndex:4] integerValue] : 0);
            if ([ref hasPrefix:@"i32 "]) for (NSUInteger k = 0; k < many && out.count < NVMTL_ARGBUF_MAX; k++) {
                const NSUInteger first = out.count;
                nvmtl_air_argbuf_walk(nodes, child, id0, baseOff + off + k * size, depth + 1, bufferIndex, out);
                if (out.count == first) break;
                for (NSUInteger m = first; m < out.count; m++) id0 = MAX(id0, [out[m][@"argument_index"] unsignedIntegerValue] + 1);
            }
        } else if ([ref hasPrefix:@"!"]) {
            NSString *leaf = nodes[ref]; NSInteger rel = leaf ? nvmtl_air_i32_after(leaf, @"air.location_index") : -1;
            NSString *kind = [leaf rangeOfString:@"!\"air.indirect_constant\""].location != NSNotFound ? @"constant"
                           : [leaf rangeOfString:@"!\"air.texture\""].location != NSNotFound ? @"texture"
                           : [leaf rangeOfString:@"!\"air.sampler\""].location != NSNotFound ? @"sampler" : @"other";
            // array<texture2d<float>, n> is one member of n * 8 bytes whose leaf holds the count: `!"air.location_index", i32 id, i32 n`
            NSArray<NSString *> *lt = rel >= 0 ? nvmtl_air_tuple_tokens(leaf) : nil; const NSUInteger li = lt ? [lt indexOfObject:@"!\"air.location_index\""] : NSNotFound;
            const NSUInteger packed = li != NSNotFound && li + 2 < lt.count && [lt[li + 2] hasPrefix:@"i32 "] ? MAX(1, [[lt[li + 2] substringFromIndex:4] integerValue]) : 1;
            const NSUInteger step = size / packed, count = many * packed;
            const BOOL nested = [leaf rangeOfString:@"!\"air.indirect_buffer\""].location != NSNotFound;
            if (rel >= 0) for (NSUInteger k = 0; k < count && out.count < NVMTL_ARGBUF_MAX; k++) {
                NSDictionary *f = @{ @"buffer_index": @(bufferIndex), @"argument_index": @(baseId + (NSUInteger)rel + k), @"field_offset": @(baseOff + off + k * step),
                                     @"size": @(step), @"kind": kind, @"name": name };
                if (nested) { NSMutableDictionary *g = [f mutableCopy]; g[@"leaf"] = leaf; g[@"nodes"] = nodes; f = g; }
                [out addObject:f];
            }
        }
        i = j + 7;
    }
}
// The members of the struct an `air.indirect_buffer` line points at, and its size and alignment.
NSArray<NSDictionary *> *nvmtl_air_argbuf_struct(NSDictionary *nodes, NSString *line, NSUInteger bufferIndex, NSUInteger *size, NSUInteger *align)
{
    if (size) *size = (NSUInteger)MAX(0, nvmtl_air_i32_after(line, @"air.arg_type_size"));
    if (align) *align = (NSUInteger)MAX(0, nvmtl_air_i32_after(line, @"air.arg_type_align_size"));
    NSMutableArray *out = [NSMutableArray array]; NSString *st = nvmtl_air_node_after(line, @"air.struct_type_info", 0, NULL);
    if (st) nvmtl_air_argbuf_walk(nodes, st, 0, 0, 0, bufferIndex, out);
    return out;
}
// Every member of the argument buffer at [[buffer(bufferIndex)]] as the function's AIR declares it, nested structs
// flattened, and the buffer's size and alignment. The translator's argument_buffer_fields carry only the resources
// a shader reaches; Metal's encoder also covers the constants and the nested structs (ImageIO's HDR converter sizes
// and fills xdr::colorTransformIn, which has no top-level resource, through it).
NSArray<NSDictionary *> *nvmtl_air_argbuf_layout(NVMTLFunction *fn, NSUInteger bufferIndex, NSUInteger *size, NSUInteger *align)
{
    if (size) *size = 0;
    if (align) *align = 0;
    if (fn && !fn->_air && fn->_airBitcode.length &&
        memmem(fn->_airBitcode.bytes, fn->_airBitcode.length, "air.indirect_buffer", 19) == NULL)
        return @[];
    NSString *ll = fn ? nvmtl_fn_argument_air(fn) : nil, *fname = fn ? fn->_fname : nil;
    if (!ll.length || !fname.length) return @[];
    NSMutableDictionary *nodes = [NSMutableDictionary new]; NSString *entryLine = nil; NSRange er = NSMakeRange(NSNotFound, 0);
    NSArray *needles = @[[NSString stringWithFormat:@"@%@, ", fname], [NSString stringWithFormat:@"@\"%@\", ", fname]];
    for (NSString *line in [ll componentsSeparatedByString:@"\n"]) {
        if (![line hasPrefix:@"!"]) continue;
        NSRange eq = [line rangeOfString:@" = !{"]; if (eq.location == NSNotFound) continue;
        nodes[[line substringToIndex:eq.location]] = line;
        if (!entryLine && [line rangeOfString:@"air."].location == NSNotFound)
            for (NSString *needle in needles) { NSRange r = [line rangeOfString:needle]; if (r.location != NSNotFound) { entryLine = line; er = r; break; } }
    }
    if (!entryLine) return @[];
    NSArray *erefs = [[entryLine substringFromIndex:NSMaxRange(er)] componentsSeparatedByString:@", "];
    if (erefs.count < 2) return @[];
    NSString *argsRef = [erefs[1] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"} "]];
    for (NSString *ref in nvmtl_air_tuple_tokens(nodes[argsRef])) {
        NSString *line = nodes[ref];
        if ([line rangeOfString:@"!\"air.indirect_buffer\""].location == NSNotFound) continue;
        if (nvmtl_air_i32_after(line, @"air.location_index") != (NSInteger)bufferIndex) continue;
        return nvmtl_air_argbuf_struct(nodes, line, bufferIndex, size, align);
    }
    return @[];
}

NSArray<NSDictionary *> *nvmtl_embedded_bindings(NVMTLFunction *function)
{
    if (!function) return nil;
    @synchronized (function) {
        if (function->_embedded) return function->_embedded;
        const char *who = function->_fname.UTF8String ?: "?";
        if (!function->_stage.length) {
            function->_embedded = @[];
            return function->_embedded;
        }
        /* Fast zero-dlopen exit: if raw bitcode has no indirect argument / argument buffer markers and we don't have refl yet. */
        if (!function->_air && !function->_refl && function->_airBitcode.length &&
            memmem(function->_airBitcode.bytes, function->_airBitcode.length, "air.indirect_argument", 21) == NULL) {
            function->_embedded = @[];
            return function->_embedded;
        }
        char e[512] = { 0 };
        NSData *d = nvmtl_reflect_cached_by_fn(function, e, sizeof e);
        if (!d) {
            nvlog("embedded: reflection for %s FAILED: %s — resources NOT resolved", who, e);
            function->_embedded = @[];
            return function->_embedded;
        }
        NSDictionary *refl = [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL];
        NSArray *all = refl[@"bindings"];
        NSMutableArray *mine = [NSMutableArray new];
        if ([all isKindOfClass:[NSArray class]]) {
            for (NSDictionary *b in all) {
                if (![b isKindOfClass:[NSDictionary class]]) continue;
                NSString *kind = b[@"kind"];
                if ([kind isEqualToString:@"EmbeddedArgBufferTexture"] ||
                    [kind isEqualToString:@"EmbeddedArgBufferSampler"]) [mine addObject:b];
            }
        } else {
            nvlog("embedded: reflection for %s has no bindings array — resources NOT resolved", who);
        }
        if (mine.count) nvlog("embedded: %s reaches %lu resource(s) through argument buffers", who, (unsigned long)mine.count);
        function->_embedded = mine;
        return function->_embedded;
    }
}

NSData *nvmtl_translate_variant_uncached(NVMTLFunction *fn, NSDictionary *states, NSDictionary *tgLen, NSString **err) {
    if (!states.count && !tgLen.count) { nvmtl_fn_ensure_spirv(fn, NULL); return fn->_spirv; }
    NSString *ll = nvmtl_fn_air(fn);
    if (!ll || !nvmtl_xlate_ready()) { if(err)*err=@"specialization has no AIR or translator";return nil; }
    if (states.count && !xlate_sampler) { if(err)*err=@"sampler specialization has no translator";return nil; }
    if (tgLen.count && !xlate_tglen) { if(err)*err=@"this translator cannot size threadgroup memory";return nil; }
    uint32_t lens[32] = {0}; uint32_t high = 0;
    for (NSString *k in tgLen) {
        NSInteger idx = k.integerValue; NSUInteger len = [tgLen[k] unsignedIntegerValue];
        if (idx < 0 || idx >= 32) { nvlog("threadgroup index %ld is outside 0..31 — IGNORED", (long)idx); continue; }
        lens[idx] = (uint32_t)len; if ((uint32_t)idx + 1 > high) high = (uint32_t)idx + 1;
    }
    if (high && xlate_tglen) xlate_tglen(lens, high);
    NSData *data = nil; uint8_t *out=NULL; size_t len=0; char e[1024]={0};
    if (states.count) {
        NSData *json=[NSJSONSerialization dataWithJSONObject:@{@"samplers":states,@"constants":fn->_fc ?: @{}} options:NSJSONWritingSortedKeys error:NULL];
        NSString *s=[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
        if(NVMTL_TRANSLATE(fn->_air.UTF8String, NULL, NULL, NULL, 0, fn->_fc, NO, e, sizeof e,
                xlate_sampler(air_text_, fn->_stage.UTF8String, s.UTF8String, &out, &len, air_error_, air_capacity_))) { if(err)*err=@(e); }
        else { data=[NSData dataWithBytes:out length:len]; xlate_free(out,len); }
    } else if (fn->_fc.count) {
        if (!xlate_fc) { if(err)*err=@"this translator has no nvmtl_translate_fc \u2014 rebuild nvmtl_translate"; return nil; }
        NSUInteger capacity = fn->_fc.count;
        __attribute__((objc_precise_lifetime)) NSMutableData *packed = nvmtl_fc_storage(capacity);
        uint32_t *idx = packed.mutableBytes, *sz = idx ? idx + capacity : NULL;
        const uint8_t **pay = sz ? (const uint8_t **)(sz + capacity) : NULL;
        uint8_t (*bytes)[NVMTL_FC_BYTES] = pay ? (uint8_t (*)[NVMTL_FC_BYTES])(pay + capacity) : NULL; size_t nfc = 0;
        if (!packed) { if(err)*err=@"function constant variant allocation failed"; if (high && xlate_tglen) xlate_tglen(NULL, 0); return nil; }
        for (NSString *k in fn->_fc) {
            NSArray *a = fn->_fc[k];
            if (![a isKindOfClass:[NSArray class]] || a.count == 0 || a.count > NVMTL_FC_BYTES) {
                if(err)*err=[NSString stringWithFormat:@"function constant %@ cannot be carried into the threadgroup variant", k];
                if (high && xlate_tglen) xlate_tglen(NULL, 0);
                return nil;
            }
            idx[nfc] = (uint32_t)k.integerValue; sz[nfc] = (uint32_t)a.count;
            for (NSUInteger j = 0; j < a.count; j++) bytes[nfc][j] = (uint8_t)[a[j] unsignedCharValue];
            pay[nfc] = bytes[nfc]; nfc++;
            if (getenv("NVMTL_ZPROBE")) {
                static const char *FH = "0123456789abcdef";
                char fx[40]; size_t fn2 = 0;
                for (uint32_t q = 0; q < sz[nfc-1] && q < 16; q++) {
                    fx[fn2++] = FH[bytes[nfc-1][q] >> 4]; fx[fn2++] = FH[bytes[nfc-1][q] & 15];
                }
                fx[fn2] = 0;
                nvlog("ZFC idx %-4u size %-2u bytes %s", idx[nfc-1], sz[nfc-1], fx);
            }
        }
        if(NVMTL_TRANSLATE(fn->_air.UTF8String, idx, sz, pay, nfc, nil, NO, e, sizeof e,
                xlate_fc(air_text_, fn->_stage.UTF8String, idx, sz, pay, nfc, &out, &len, air_error_, air_capacity_))) { if(err)*err=@(e); }
        else { data=[NSData dataWithBytes:out length:len]; xlate_free(out,len);
               nvlog("threadgroup variant: %s re-specialized with %zu constant(s) -> %lu B",
                     fn->_fname.UTF8String, nfc, (unsigned long)data.length); }
    } else {
        if(NVMTL_TRANSLATE(fn->_air.UTF8String, NULL, NULL, NULL, 0, nil, NO, e, sizeof e,
                xlate(air_text_, fn->_stage.UTF8String, &out, &len, air_error_, air_capacity_))) { if(err)*err=@(e); }
        else { data=[NSData dataWithBytes:out length:len]; xlate_free(out,len); }
    }
    if (high && xlate_tglen) xlate_tglen(NULL, 0);
    return data;
}

NSData *nvmtl_translate_variant(NVMTLFunction *fn, NSDictionary *states, NSDictionary *tgLen, NSString **err) {
    if (!states.count && !tgLen.count) { nvmtl_fn_ensure_spirv(fn, NULL); return fn->_spirv; }
    if (nvmtl_fscache_active()) {
        nvmtl_fsc_t *fsc = nvmtl_fsc_global();
        uint8_t sk[32];
        NSDictionary *config = @{@"stage":fn->_stage ?: @"",@"entry":fn->_fname ?: @"",
            @"constants":fn->_fc ?: @{},@"samplers":states ?: @{},@"threadgroup":tgLen ?: @{}};
        NSData *json = [NSJSONSerialization dataWithJSONObject:config options:NSJSONWritingSortedKeys error:NULL];
        if (fsc && json && nvmtl_fn_stage_key(fn, sk)) {
            CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
            static const char tag[4] = {'V','A','R','1'};
            CC_SHA256_Update(&ctx, tag, 4); CC_SHA256_Update(&ctx, sk, 32);
            CC_SHA256_Update(&ctx, json.bytes, (CC_LONG)json.length);
            uint8_t vkey[32]; CC_SHA256_Final(vkey, &ctx);
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, vkey, &sl)) {
                NSData *hit = (sl.size >= 20 && (sl.size % 4) == 0 && *(const uint32_t *)sl.data == 0x07230203u)
                            ? [NSData dataWithBytes:sl.data length:sl.size] : nil;
                nvmtl_fsc_release(&sl);
                if (hit) return hit;
            }
            NSData *res = nvmtl_translate_variant_uncached(fn, states, tgLen, err);
            if (res && nvmtl_is_spirv(res))
                (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, vkey, res.bytes, res.length, NVMTL_FSC_PUT_ASYNC);
            return res;
        }
        return nvmtl_translate_variant_uncached(fn, states, tgLen, err);
    }
    if (!nvmtl_fn_air(fn) || !nvmtl_xlate_ready()) return nvmtl_translate_variant_uncached(fn,states,tgLen,err);
    NSDictionary *config=@{@"stage":fn->_stage ?: @"",@"entry":fn->_fname ?: @"",
        @"constants":fn->_fc ?: @{},@"samplers":states ?: @{},@"threadgroup":tgLen ?: @{}};
    NSData *json=[NSJSONSerialization dataWithJSONObject:config options:NSJSONWritingSortedKeys error:NULL];
    NVMTLAirDigest *airDigest=nvmtl_air_state(fn->_air);
    if(!json || !airDigest)return nvmtl_translate_variant_uncached(fn,states,tgLen,err);
    NSString *path=nvmtl_spvcache_path_air(airDigest,json,@"variant1");
    // <wtl>
    NSString *memoKey=path ?: nvmtl_spvcache_memo_key_air(airDigest,json,@"variant1");   // no cache folder: the memo still serves this process
    NSData *mem=[nvmtl_memo() objectForKey:memoKey];
    if(mem){nvmtl_cache_touch(path);return mem;}
    NSData *hit=nvmtl_cache_read(path);uint32_t magic=0;
    if(hit.length>=20 && hit.length%4==0){memcpy(&magic,hit.bytes,4);if(magic==0x07230203){[nvmtl_memo() setObject:hit forKey:memoKey cost:hit.length];nvlog("variant cache: hit %s",fn->_fname.UTF8String);return hit;}}
    NSData *result=nvmtl_translate_variant_uncached(fn,states,tgLen,err);
    if(result){if(nvmtl_is_spirv(result))[nvmtl_memo() setObject:result forKey:memoKey cost:result.length];NSData *keep=[result copy];NSString *file=[path copy],*entry=[fn->_fname copy];
        nvmtl_cache_io(^{BOOL stored=file&&nvmtl_spvcache_store(file,keep)==0;nvlog("variant cache: miss %s stored=%d",entry.UTF8String,stored);});}
    // </wtl>
    return result;
}

// a8: Metal A8Unorm colour attachments (bit per location); the variant writes the output's alpha into the R8 lane.
NSData *nvmtl_translate_samplers(NVMTLFunction *fn, NSDictionary *states, uint32_t a8, NSString **err) {
    if (!states.count && !a8) { nvmtl_fn_ensure_spirv(fn, NULL); return fn->_spirv; }
    if (!fn->_air && !fn->_airBitcode.length && !fn->_lib && !states.count) return fn->_spirv;
    NSData *json=[NSJSONSerialization dataWithJSONObject:@{@"samplers":states ?: @{},@"constants":fn->_fc ?: @{},@"a8_targets":@(a8)} options:NSJSONWritingSortedKeys error:NULL];
    NSString *s=[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    if (nvmtl_fscache_active()) {
        nvmtl_fsc_t *fsc = nvmtl_fsc_global();
        uint8_t sk[32];
        if (fsc && json && nvmtl_fn_stage_key(fn, sk)) {
            CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
            static const char tag[4] = {'S','M','P','1'};
            CC_SHA256_Update(&ctx, tag, 4); CC_SHA256_Update(&ctx, sk, 32);
            CC_SHA256_Update(&ctx, json.bytes, (CC_LONG)json.length);
            uint8_t vkey[32]; CC_SHA256_Final(vkey, &ctx);
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_get(fsc, NVMTL_FSC_REC_STAGE_COMPILED, vkey, &sl)) {
                NSData *hit = (sl.size >= 20 && (sl.size % 4) == 0 && *(const uint32_t *)sl.data == 0x07230203u)
                            ? [NSData dataWithBytes:sl.data length:sl.size] : nil;
                nvmtl_fsc_release(&sl);
                if (hit) return hit;
            }
            NSString *ll = nvmtl_fn_air(fn);
            if (!ll || !nvmtl_xlate_ready() || !xlate_sampler) { if(err)*err=@"sampler specialization has no AIR or translator"; return nil; }
            uint8_t *out=NULL; size_t len=0; char e[1024]={0};
            if (NVMTL_TRANSLATE(ll.UTF8String, NULL, NULL, NULL, 0, fn->_fc, NO, e, sizeof e,
                    xlate_sampler(air_text_, fn->_stage.UTF8String, s.UTF8String, &out, &len, air_error_, air_capacity_))) { if(err)*err=@(e); return nil; }
            NSData *data = [NSData dataWithBytes:out length:len]; xlate_free(out, len);
            if (nvmtl_is_spirv(data))
                (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, vkey, data.bytes, data.length, NVMTL_FSC_PUT_ASYNC);
            return data;
        }
    }
    NSString *ll = nvmtl_fn_air(fn);
    if (!ll || !nvmtl_xlate_ready() || !xlate_sampler) { if(err)*err=@"sampler specialization has no AIR or translator";return nil; }
    // <wtl>
    // The same variant is asked for whenever a pipeline state is made again with these shaders and samplers (RenderBox
    // makes one for each icon it draws, in a fresh process per app). Kept like the compute variants.
    NSData *tail=[NSJSONSerialization dataWithJSONObject:@{@"stage":fn->_stage ?: @"",@"entry":fn->_fname ?: @"",@"key":s ?: @""} options:NSJSONWritingSortedKeys error:NULL];
    NVMTLAirDigest *airDigest=nvmtl_air_state(fn->_air);
    NSString *path=(airDigest && tail)?nvmtl_spvcache_path_air(airDigest,tail,@"sampler1"):nil;
    NSString *memoKey=path ?: ((airDigest && tail)?nvmtl_spvcache_memo_key_air(airDigest,tail,@"sampler1"):nil);
    if(memoKey){
        NSData *mem=[nvmtl_memo() objectForKey:memoKey];
        if(mem){nvmtl_cache_touch(path);return mem;}
        NSData *hit=nvmtl_cache_read(path);
        if(nvmtl_is_spirv(hit)){[nvmtl_memo() setObject:hit forKey:memoKey cost:hit.length];return hit;}
    }
    // </wtl>
    uint8_t *out=NULL;size_t len=0;char e[1024]={0};
    if(NVMTL_TRANSLATE(fn->_air.UTF8String, NULL, NULL, NULL, 0, fn->_fc, NO, e, sizeof e,
            xlate_sampler(air_text_, fn->_stage.UTF8String, s.UTF8String, &out, &len, air_error_, air_capacity_))) {if(err)*err=@(e);return nil;}
    // <wtl>
    NSData *data=[NSData dataWithBytes:out length:len];xlate_free(out,len);
    if(memoKey && nvmtl_is_spirv(data)){[nvmtl_memo() setObject:data forKey:memoKey cost:data.length];if(path){NSData *keep=[data copy];NSString *file=[path copy];nvmtl_cache_io(^{(void)nvmtl_spvcache_store(file,keep);});}}
    // </wtl>
    return data;
}

#pragma mark - batch 32: visible-function linking
static NSError *nvmtl_link_err(NSString *m) {
    /* "FAILED" keeps this line in the release syslog (nvmtl_log_failure): a refused link makes the caller's
     * pipeline nil, and RenderBox only reports that as a <private> "precondition failure". */
    nvlog("link FAILED: %s", m.UTF8String);
    return [NSError errorWithDomain:@"NVMTL" code:4 userInfo:@{NSLocalizedDescriptionKey: m}];
}

/* MTLFunctionDescriptor.specializedName renames the function it creates, and a linked caller then refers
 * to it by that new name. RenderBox does exactly this for every custom shader: it asks for IconRendering's
 * glassHighlight_v1 / glow_v1 / sdfFill_v1 / shapeAwareGradientMask_v1 / clampToEdges_v1 (and its own
 * distanceGradient_v1 ...) with specializedName "custom_fn" and links it as a privateFunction into
 * primitive_/accumulator_/filter_custom_fragment and custom_effect_fragment, whose AIR references
 * !"custom_fn". The AIR we keep still defines @glassHighlight_v1, and the translator's validate_linkage()
 * refuses any symbol its module does not define ("linked module does not define authored visible function
 * reference \"custom_fn\""), so every such pipeline failed and the icon effect was never drawn.
 * These helpers mirror linked_functions.rs llvm_global()/module_defines(). */
static BOOL nvmtl_llvm_plain_char(unsigned char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '.' || c == '$' || c == '-';
}
static NSString *nvmtl_llvm_global_name(NSString *sym) {
    const char *s = sym.UTF8String;
    if (!s || !*s) return nil;
    BOOL plain = YES;
    for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
        if (*p == '\n' || *p == '\r') return nil;
        if (!nvmtl_llvm_plain_char(*p)) plain = NO;
    }
    if (plain) return [@"@" stringByAppendingString:sym];
    NSString *q = [[sym stringByReplacingOccurrencesOfString:@"\\" withString:@"\\5C"] stringByReplacingOccurrencesOfString:@"\"" withString:@"\\22"];
    return [NSString stringWithFormat:@"@\"%@\"", q];
}
static BOOL nvmtl_air_defines(NSString *ll, NSString *sym) {
    NSString *g = nvmtl_llvm_global_name(sym);
    if (!g || !ll.length) return NO;
    NSString *call = [g stringByAppendingString:@"("];
    __block BOOL found = NO;
    [ll enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        NSUInteger i = 0, n = line.length;
        while (i < n && ([line characterAtIndex:i] == ' ' || [line characterAtIndex:i] == '\t')) i++;
        if (n - i > 7 && [line compare:@"define " options:NSLiteralSearch range:NSMakeRange(i, 7)] == NSOrderedSame &&
            [line rangeOfString:call options:NSLiteralSearch].location != NSNotFound) { found = YES; *stop = YES; }
    }];
    return found;
}
/* Every whole-token use of global `from` (definition, calls, metadata such as !air.visible) becomes `to`.
 * nil when `to` is already a global of this module (nothing is renamed then). */
static NSString *nvmtl_air_rename_global(NSString *ll, NSString *from, NSString *to) {
    NSString *gf = nvmtl_llvm_global_name(from), *gt = nvmtl_llvm_global_name(to);
    if (!gf || !gt || !ll.length) return nil;
    BOOL quoted = [gf hasPrefix:@"@\""];
    NSMutableString *outs = [NSMutableString stringWithCapacity:ll.length + 64];
    NSUInteger pos = 0, n = ll.length, hits = 0;
    for (;;) {
        NSRange r = [ll rangeOfString:gf options:NSLiteralSearch range:NSMakeRange(pos, n - pos)];
        if (r.location == NSNotFound) break;
        NSUInteger end = NSMaxRange(r);
        unichar next = end < n ? [ll characterAtIndex:end] : 0;
        BOOL whole = quoted || end >= n || next >= 128 || !nvmtl_llvm_plain_char((unsigned char)next);
        [outs appendString:[ll substringWithRange:NSMakeRange(pos, r.location - pos)]];
        [outs appendString:whole ? gt : gf];
        if (whole) hits++;
        pos = end;
    }
    if (!hits) return nil;
    [outs appendString:[ll substringFromIndex:pos]];
    if (nvmtl_air_defines(ll, to)) return nil;
    return outs;
}
/* The AIR a linked function contributes, under the name its callers use. */
static NSString *nvmtl_link_candidate_air(NVMTLFunction *cf, NSString **nameOut) {
    NSString *air = nvmtl_fn_air(cf), *name = cf->_fname;
    if (cf->_specName.length && cf->_fname.length && ![cf->_specName isEqualToString:cf->_fname]) {
        if (nvmtl_air_defines(air, cf->_specName)) name = cf->_specName;
        else {
            NSString *renamed = nvmtl_air_defines(air, cf->_fname) ? nvmtl_air_rename_global(air, cf->_fname, cf->_specName) : nil;
            if (renamed) { air = renamed; name = cf->_specName;
                nvlog("link: \"%s\" renamed to its specializedName \"%s\"", cf->_fname.UTF8String, cf->_specName.UTF8String); }
            else nvlog("link: specializedName \"%s\" of \"%s\" could not be applied - FAILED to rename its AIR", cf->_specName.UTF8String, cf->_fname.UTF8String);
        }
    }
    if (nameOut) *nameOut = name;
    return air;
}
id<MTLFunction> nvmtl_link_kernel(MTLComputePipelineDescriptor *d, NSError **err)
{
    return nvmtl_link_stage(d.computeFunction, d.linkedFunctions, d.preloadedLibraries, err);
}

#pragma mark - batch 41: dynamic libraries
@interface NVMTLDynamicLibrary : NSObject <MTLDynamicLibrary> { @public NVMTLLibrary *_lib; NSString *_installName, *_label; }
- (dispatch_data_t)airData NS_RETURNS_RETAINED;
@end
static char kNVMTLCompileDylibs;
static char kNVMTLRenderVert, kNVMTLRenderFrag;

static BOOL nvmtl_mtlb_dynamic(NSData *raw, NSString **nameOut, NSArray<NSString *> **importsOut)
{
    if (nameOut) *nameOut = nil;
    if (importsOut) *importsOut = @[];
    const uint8_t *b = raw.bytes; NSUInteger n = raw.length;
    if (n < 0x58 || memcmp(b, "MTLB", 4) != 0) return NO;
    uint64_t flo = 0, fls = 0; memcpy(&flo, b + 0x18, 8); memcpy(&fls, b + 0x20, 8);
    if (flo > n || fls > n - flo) return NO;
    NSUInteger pos = (NSUInteger)(flo + fls) + 4; uint64_t doff = 0, dsz = 0; BOOL have = NO;   // the size leaves out the entry count
    while (pos + 6 <= n && memcmp(b + pos, "ENDT", 4) != 0) {
        uint16_t len = 0; memcpy(&len, b + pos + 4, 2);
        if (pos + 6 + len > n) return NO;
        if (memcmp(b + pos, "HDYN", 4) == 0 && len == 16) { memcpy(&doff, b + pos + 6, 8); memcpy(&dsz, b + pos + 14, 8); have = YES; }
        pos += 6 + len;
    }
    if (!have) return YES;
    if (doff > n || dsz > n - doff) return NO;
    NSUInteger p = (NSUInteger)doff, end = (NSUInteger)(doff + dsz);
    NSMutableArray<NSString *> *imp = [NSMutableArray new];
    while (p + 6 <= end && memcmp(b + p, "ENDT", 4) != 0) {
        uint16_t len = 0; memcpy(&len, b + p + 4, 2);
        if (p + 6 + len > end) break;
        BOOL isName = memcmp(b + p, "NAME", 4) == 0, isDyn = memcmp(b + p, "DYNL", 4) == 0;
        if ((isName || isDyn) && len > 1 && b[p + 6 + len - 1] == 0) {
            NSString *s = [[NSString alloc] initWithBytes:b + p + 6 length:len - 1 encoding:NSUTF8StringEncoding];
            if (s && isName && nameOut) *nameOut = s;
            if (s && isDyn) [imp addObject:s];
        }
        p += 6 + len;
    }
    if (importsOut) *importsOut = [imp copy];
    return YES;
}

BOOL nvmtl_mtlb_imports_relative(NSData *raw) {
    NSArray<NSString *> *imports = nil; nvmtl_mtlb_dynamic(raw, NULL, &imports);
    for (NSString *name in imports) if ([name hasPrefix:@"@"]) return YES;
    return NO;
}

static NSError *nvmtl_b41_err(NSString *m) {
    nvlog("%s", m.UTF8String);
    return [NSError errorWithDomain:@"NVMTL" code:5 userInfo:@{NSLocalizedDescriptionKey: m}];
}

static NSError *nvmtl_dylib_err(MTLDynamicLibraryError code, NSString *m) {
    nvlog("%s", m.UTF8String);
    return [NSError errorWithDomain:MTLDynamicLibraryDomain code:code userInfo:@{NSLocalizedDescriptionKey: m}];
}
// Content hash and imports of an imported file, read once for as long as the file stays the same; nil when it cannot be read.
static NSArray *nvmtl_import_info(NSString *path)
{
    static NSCache<NSString *, NSArray *> *seen; static dispatch_once_t once;
    dispatch_once(&once, ^{ seen = [NSCache new]; });
    struct stat now;
    if (stat(path.fileSystemRepresentation, &now) != 0) return nil;
    NSArray *hit = [seen objectForKey:path];
    if (hit && nvmtl_stat_same([hit[0] bytes], &now)) return hit;
    NSData *raw = [NSData dataWithContentsOfFile:path], *key = raw ? nvmtl_lib_sha256(raw) : nil;
    if (!key) return nil;
    NSArray<NSString *> *imports = nil; nvmtl_mtlb_dynamic(nvmtl_extract_air64_mtlb(raw), NULL, &imports);
    hit = @[[NSData dataWithBytes:&now length:sizeof now], key, imports ?: @[]];
    [seen setObject:hit forKey:path];
    return hit;
}
// MTLCompileOptions.installName: @executable_path is the folder of the library that holds the entry point, @loader_path the
// folder of the library that names the import. A name that cannot be resolved stays as it is, and is then not on disk.
static NSString *nvmtl_install_path(NSString *name, NSString *entryFile, NSString *loaderFile)
{
    NSString *file = [name hasPrefix:@"@executable_path/"] ? entryFile : [name hasPrefix:@"@loader_path/"] ? loaderFile : nil;
    if (!file.length) return name;
    return [[[file stringByDeletingLastPathComponent] stringByAppendingPathComponent:
             [name substringFromIndex:[name rangeOfString:@"/"].location + 1]] stringByStandardizingPath];
}
// The dynamic libraries nvmtl_link_dylibs searches: the pipeline's, those the function's library was compiled with and those
// they were compiled with, and in `paths` the files any of them imports and none of them replaces.
static NSArray *nvmtl_dylibs_for(NVMTLFunction *fn, NSArray *dylibs, NSArray<NSString *> **paths)
{
    NSMutableArray *offered = [NSMutableArray arrayWithArray:dylibs ?: @[]], *files = [NSMutableArray new];
    NSMutableArray<NVMTLLibrary *> *libs = [NSMutableArray new];
    if ([fn->_lib isKindOfClass:[NVMTLLibrary class]]) [libs addObject:(NVMTLLibrary *)fn->_lib];
    for (id dl in offered) if ([dl isKindOfClass:[NVMTLDynamicLibrary class]]) [libs addObject:((NVMTLDynamicLibrary *)dl)->_lib];
    for (NSUInteger i = 0; i < libs.count; i++)
        for (id dl in objc_getAssociatedObject(libs[i], &kNVMTLCompileDylibs)) {
            if ([offered indexOfObjectIdenticalTo:dl] != NSNotFound) continue;
            [offered addObject:dl];
            if ([dl isKindOfClass:[NVMTLDynamicLibrary class]]) [libs addObject:((NVMTLDynamicLibrary *)dl)->_lib];
        }
    NSMutableSet<NSString *> *have = [NSMutableSet new];
    for (id dl in offered) if ([dl isKindOfClass:[NVMTLDynamicLibrary class]] && ((NVMTLDynamicLibrary *)dl)->_installName) [have addObject:((NVMTLDynamicLibrary *)dl)->_installName];
    NSString *entry = nvmtl_library_file(fn->_lib);
    void (^add)(NSArray<NSString *> *, NSString *) = ^(NSArray<NSString *> *imports, NSString *loader) {
        for (NSString *name in imports) {
            if ([have containsObject:name]) continue;
            NSString *path = nvmtl_install_path(name, entry, loader);
            if (![files containsObject:path]) [files addObject:path];
        }
    };
    for (NVMTLLibrary *l in libs) {
        NSArray<NSString *> *imports = nil; nvmtl_mtlb_dynamic(l->_raw, NULL, &imports);
        if (imports.count) add(imports, nvmtl_library_file(l));
    }
    for (NSUInteger i = 0; i < files.count; i++) add(nvmtl_import_info(files[i])[2], files[i]);
    *paths = files;
    return offered;
}
// A pipeline key covers the function and the pipeline's own dynamic libraries. Code from the two other sources goes in here;
// functions without them add nothing, so their keys stay as they were.
void nvmtl_hash_fn_dylibs(CC_SHA256_CTX *ctx, NVMTLFunction *fn, NSArray *dylibs)
{
    const BOOL table = (fn->_airFlags & NVMTL_AIRF_KNOWN) ? (fn->_airFlags & NVMTL_AIRF_DYLD_TABLE) != 0
                     : [fn->_air rangeOfString:@"@air.dyld_lib_table"].length != 0;
    if (!table && !dylibs.count) return;
    NSArray<NSString *> *paths = nil; NSArray *offered = nvmtl_dylibs_for(fn, dylibs, &paths);
    for (NSUInteger i = dylibs.count; i < offered.count; i++) {
        NSData *key = [offered[i] isKindOfClass:[NVMTLDynamicLibrary class]] ? nvmtl_library_content_key(((NVMTLDynamicLibrary *)offered[i])->_lib) : nil;
        CC_SHA256_Update(ctx, key ? "DYLC" : "DYL0", 4);
        if (key) CC_SHA256_Update(ctx, key.bytes, (CC_LONG)key.length);
    }
    for (NSString *path in paths) {
        NSData *key = nvmtl_import_info(path)[1];
        CC_SHA256_Update(ctx, key ? "DYLI" : "DYL0", 4);
        if (key) CC_SHA256_Update(ctx, key.bytes, (CC_LONG)key.length);
    }
}

// `fnAir` (the function's own code, or that of a function of the same library) with the code of its dynamic libraries;
// the same string when it needs none, nil with an error when a symbol stays open.
static NSString *nvmtl_link_dylib_air(NVMTLFunction *fn, NSString *fnAir, NSArray *dylibs, NSError **err)
{
    if (!fnAir.length) return fnAir;
    NSMutableSet<NSString *> *decl = [NSMutableSet new], *def = [NSMutableSet new];
    [fnAir enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        BOOL isDecl = [line hasPrefix:@"declare"];
        if (!isDecl && ![line hasPrefix:@"define"]) return;
        NSString *s = nvmtl_sym_at(line);
        if (!s.length || [s hasPrefix:@"air."] || [s hasPrefix:@"llvm."]) return;
        [(isDecl ? decl : def) addObject:s];
    }];
    [decl minusSet:def];
    if (!decl.count) return fnAir;
    if (!nvmtl_xlate_ready() || !xlate_link_ext) { if (err) *err = nvmtl_b41_err(@"dylib: this translator has no nvmtl_link_externs - rebuild nvmtl_translate-merge with patch_xl_extern.py"); return nil; }
    NSMutableArray<NVMTLLibrary *> *libs = [NSMutableArray new];
    NSMutableString *from = [NSMutableString new];
    MTLDynamicLibraryError code = MTLDynamicLibraryErrorCompilationFailure;
    NSArray<NSString *> *imports = nil; NSArray *offered = nvmtl_dylibs_for(fn, dylibs, &imports);
    for (id dl in offered) {
        if (![dl isKindOfClass:[NVMTLDynamicLibrary class]]) { [from appendFormat:@" [foreign %@ - skipped]", NSStringFromClass([dl class])]; continue; }
        NVMTLDynamicLibrary *x = dl;
        if (x->_lib && [libs indexOfObjectIdenticalTo:x->_lib] == NSNotFound) { [libs addObject:x->_lib]; [from appendFormat:@" [%@]", x->_installName ?: @"(no installName)"]; }
    }
    for (NSString *path in imports) {
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) { code = [path hasPrefix:@"@"] ? MTLDynamicLibraryErrorUnresolvedInstallName : MTLDynamicLibraryErrorDependencyLoadFailure;
            [from appendFormat:@" [installName %@ NOT ON DISK]", path]; continue; }
        NSError *le = nil;
        id l = [(id<MTLDevice>)gNVMTLMainDevice newLibraryWithURL:[NSURL fileURLWithPath:path] error:&le];
        if ([l isKindOfClass:[NVMTLLibrary class]]) { [libs addObject:l]; [from appendFormat:@" [disk %@]", path]; }
        else [from appendFormat:@" [disk %@ UNREADABLE: %@]", path, le.localizedDescription ?: @"?"];
    }
    NSMutableArray<NSString *> *mods = [NSMutableArray new];
    for (NVMTLLibrary *l in libs) for (NSString *k in l->_airs) { NSString *m = l->_airs[k]; if ([mods indexOfObjectIdenticalTo:m] == NSNotFound) [mods addObject:m]; }
    NSString *want = [[decl.allObjects sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","];
    size_t n = mods.count;
    const char **mls = calloc(n ? n : 1, sizeof *mls);
    if (!mls) { if (err) *err = nvmtl_b41_err(@"dylib: module table allocation failed"); return nil; }
    for (size_t i = 0; i < n; i++) mls[i] = mods[i].UTF8String;
    uint8_t *out = NULL; size_t len = 0; char e[1024] = {0};
    for (size_t i = 0; i < n; ++i) nvmtl_air_caps(mls[i]);
    int rc = NVMTL_AIR_CALL(fnAir.UTF8String, xlate_link_ext(fnAir.UTF8String, mls, n, &out, &len, e, sizeof e));
    free(mls);
    if (rc != 0 || !out) {
        if (err) *err = nvmtl_dylib_err(code, [NSString stringWithFormat:@"dylib: \"%@\" needs %@ - %s; searched%@", fn->_fname, want, e[0] ? e : "link failed", from.length ? from : @" nothing (no preloadedLibraries, no compile-time libraries, no DYNL)"]);
        return nil;
    }
    NSString *linked = nvmtl_air_text_from_bytes(out, (len && out[len-1] == 0) ? len - 1 : len);
    xlate_free(out, len);
    if (!linked) { if (err) *err = nvmtl_b41_err(@"dylib: linked AIR is not UTF-8"); return nil; }
    nvlog("dylib: \"%s\" extern(s) %s resolved from %zu module(s):%s (%lu -> %lu B AIR)", fn->_fname.UTF8String, want.UTF8String, n,
          from.UTF8String, (unsigned long)fnAir.length, (unsigned long)linked.length);
    return linked;
}
static NVMTLFunction *nvmtl_link_dylibs(NVMTLFunction *fn, NSArray *dylibs, NSError **err)
{
    NSString *air = nvmtl_fn_air(fn), *linked = nvmtl_link_dylib_air(fn, air, dylibs, err);
    if (linked == air) return linked || !air ? fn : nil;
    if (!linked) return nil;
    NVMTLFunction *df = [NVMTLFunction new];
    df->_spirv = nil; df->_fname = fn->_fname; df->_stage = fn->_stage; df->_air = linked; df->_fc = fn->_fc;
    df->_lib = fn->_lib; df->_fcv = fn->_fcv; df->_specName = fn->_specName; df->_needsLink = YES; df->_isLinked = YES;
    return df;
}

// Whether a function needs linking before it can be translated: it calls visible functions it does not define,
// so the pipeline's linked functions have to supply them. This used to be decided by reading the translator's
// error text, and when the translator stopped refusing every visible-function reference outright, its message for
// this case changed ("is called on a live path but no linked function supplies it"). Nothing matched the new text,
// so the function was never deferred to pipeline creation; it came back nil and the caller drew nothing. On macOS
// 26 that is the system's icon and Liquid Glass shaders: icons missing pieces, glass menus drawn as a flat tint.
// The translator lists the references itself, so ask it. The known messages stay as a fallback for a translator
// that cannot answer, so a query that cannot run never reads as "no references".
// <nullmoth-3.0 #567> Keep the definite translator/table scan answer per AIR string object.
static NSMapTable<NSString *, NSNumber *> *g_vlink_memo;
static os_unfair_lock g_vlink_memo_lock = OS_UNFAIR_LOCK_INIT;
static BOOL nvmtl_needs_visible_link_uncached(NSString *air, NSString *why, BOOL *definite);
BOOL nvmtl_needs_visible_link(NSString *air, NSString *why)
{
    if (!air.length) return nvmtl_needs_visible_link_uncached(air, why, NULL);
    os_unfair_lock_lock(&g_vlink_memo_lock);
    if (!g_vlink_memo) g_vlink_memo = [NSMapTable weakToStrongObjectsMapTable];
    NSNumber *hit = [g_vlink_memo objectForKey:air];
    os_unfair_lock_unlock(&g_vlink_memo_lock);
    if (hit) return hit.boolValue;
    BOOL definite = NO;
    const BOOL r = nvmtl_needs_visible_link_uncached(air, why, &definite);
    if (definite) {
        os_unfair_lock_lock(&g_vlink_memo_lock);
        [g_vlink_memo setObject:@(r) forKey:air];
        os_unfair_lock_unlock(&g_vlink_memo_lock);
    }
    return r;
}
static NSArray<NSString *> *nvmtl_visible_refs_in(NSString *air, char *error, size_t capacity)
{
    uint8_t *out = NULL; size_t len = 0;
    if (xlate_vrefs(air.UTF8String, &out, &len, error, capacity) != 0 || !out) return nil;
    id refs = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:out length:len] options:0 error:NULL];
    xlate_free(out, len);
    if (![refs isKindOfClass:[NSArray class]]) return nil;
    for (id ref in refs) if (![ref isKindOfClass:[NSString class]]) return nil;
    return refs;
}
static BOOL nvmtl_needs_visible_link_uncached(NSString *air, NSString *why, BOOL *definite)
{
    if (definite) *definite = NO;
    if (air.length && nvmtl_xlate_ready() && xlate_vrefs) {
        char e[256] = {0};
        NSArray *refs = nvmtl_visible_refs_in(air, e, sizeof e);
        if (refs) {
            if (definite) *definite = YES;
            return refs.count || (nvmtl_air_text_flags(air) & (NVMTL_AIRF_VFT_TABLE | NVMTL_AIRF_ISECT_TABLE));
        }
    }
    return why && ([why rangeOfString:@"visible function reference"].location != NSNotFound
                || [why rangeOfString:@"Metal visible function table"].location != NSNotFound
                || [why rangeOfString:@"no linked function supplies it"].location != NSNotFound
                || [why rangeOfString:@".MTL_UNRESOLVED_VISIBLE_FN"].location != NSNotFound);
}

// <wtl>
// A link that failed (the linker or the translation refused it) fails the same way for the same inputs. Since a refused
// visible-function module is deferred to the pipeline link (nvmtl_needs_visible_link), a module that really is broken would otherwise be
// linked and translated again for every pipeline that uses it. The key holds the inputs themselves: equal strings compare
// by pointer first, so a lookup costs no AIR comparison when the library hands out the same objects.
static NSCache *nvmtl_link_failures(void) {
    static NSCache *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [NSCache new]; c.countLimit = 256; });
    return c;
}
static id nvmtl_link_failure_key(NVMTLFunction *fn, NSDictionary *mods, NSArray *tc, NSDictionary *fc) {
    return @[fn->_air ?: @"", fn->_stage ?: @"", mods ?: @{}, tc ?: @[], fc ?: @{}];
}
// </wtl>
BOOL nvmtl_linked_functions_has_any(MTLLinkedFunctions *lf) {
    if (!lf) return NO;
    if (lf.functions.count || lf.binaryFunctions.count || lf.groups.count) return YES;
    if ([lf respondsToSelector:@selector(privateFunctions)]) {
        NSArray *pf = [(id)lf valueForKey:@"privateFunctions"];
        if ([pf isKindOfClass:[NSArray class]] && pf.count) return YES;
    }
    return NO;
}
NSArray *nvmtl_linked_all_table_fns(MTLLinkedFunctions *lf) {
    if (!lf) return nil;
    __block NSMutableArray *out = nil;
    __block NSMutableSet *seenNames = nil;
    void (^addList)(NSArray *) = ^(NSArray *arr) {
        if (![arr isKindOfClass:[NSArray class]] || !arr.count) return;
        for (id fn in arr) {
            if (!fn) continue;
            if (!out) { out = [NSMutableArray new]; seenNames = [NSMutableSet new]; }
            NSString *nm = [fn respondsToSelector:@selector(name)] ? ((id (*)(id, SEL))objc_msgSend)(fn, @selector(name)) : nil;
            if ([out containsObject:fn] || (nm.length && [seenNames containsObject:nm])) continue;
            [out addObject:fn];
            if (nm.length) [seenNames addObject:nm];
        }
    };
    addList(lf.functions);
    addList(lf.binaryFunctions);
    if ([lf respondsToSelector:@selector(privateFunctions)]) {
        NSArray *pf = [(id)lf valueForKey:@"privateFunctions"];
        addList(pf);
    }
    return out.count ? [out copy] : nil;
}
static MTLLinkedFunctions *nvmtl_linked_merge_additional(MTLLinkedFunctions *orig, NSArray *additional) {
    if (!additional.count && !orig) return nil;
    MTLLinkedFunctions *merged = [MTLLinkedFunctions linkedFunctions];
    if (orig.functions.count) merged.functions = [orig.functions copy];
    if (orig.groups.count) merged.groups = [orig.groups copy];
    if (orig && [orig respondsToSelector:@selector(privateFunctions)]) {
        NSArray *pf = [(id)orig valueForKey:@"privateFunctions"];
        if ([pf isKindOfClass:[NSArray class]] && pf.count && [merged respondsToSelector:sel_registerName("setPrivateFunctions:")]) {
            [(id)merged setValue:[pf copy] forKey:@"privateFunctions"];
        }
    }
    NSMutableArray *bins = [NSMutableArray new];
    NSMutableSet *seen = [NSMutableSet new];
    void (^appendBins)(NSArray *) = ^(NSArray *arr) {
        if (![arr isKindOfClass:[NSArray class]]) return;
        for (id fn in arr) {
            if (!fn) continue;
            NSString *nm = [fn respondsToSelector:@selector(name)] ? ((id (*)(id, SEL))objc_msgSend)(fn, @selector(name)) : nil;
            if ([bins containsObject:fn] || (nm.length && [seen containsObject:nm])) continue;
            [bins addObject:fn];
            if (nm.length) [seen addObject:nm];
        }
    };
    appendBins(orig.binaryFunctions);
    appendBins(additional);
    if (bins.count) merged.binaryFunctions = [bins copy];
    return merged;
}
/* A linked function's constants belong to it alone, but the linked module has one value per index. Where an index is
 * already taken with another value, this function's constant moves to a free index: the index is in the name of the
 * global (`x.MTL_FC_INIT_<index>_<type>`), which is where the translator reads it. */
static NSString *nvmtl_link_own_constants(NSString *air, NSDictionary *own, NSMutableDictionary *fc) {
    NSUInteger spare = 65536;   /* Metal's own indexes stop at 65535 */
    for (NSString *ki in [own.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *mark = [NSString stringWithFormat:@".MTL_FC_INIT_%@_", ki], *to = ki;
        if (fc[ki] && ![fc[ki] isEqual:own[ki]]) {
            if ([air rangeOfString:mark options:NSLiteralSearch].location == NSNotFound) continue;   /* it does not read this one */
            while (fc[to = [@(spare) stringValue]]) spare++;
            air = [air stringByReplacingOccurrencesOfString:mark withString:[NSString stringWithFormat:@".MTL_FC_INIT_%@_", to]
                                                    options:NSLiteralSearch range:NSMakeRange(0, air.length)];
        }
        fc[to] = own[ki];
    }
    return air;
}
id<MTLFunction> nvmtl_link_stage(id<MTLFunction> kIn, MTLLinkedFunctions *lfIn, NSArray *dylibs, NSError **err)
{
    if (err) *err = nil;
    id<MTLFunction> k = kIn;
    if (![(id)k isKindOfClass:[NVMTLFunction class]]) return k;
    NVMTLFunction *fn = (NVMTLFunction *)k;
    const BOOL needsDylib = dylibs.count > 0 || (fn->_airFlags & NVMTL_AIRF_DYLD_TABLE) ||
                            (fn->_air.length && [fn->_air rangeOfString:@"@air.dyld_lib_table"].location != NSNotFound);
    if (needsDylib && nvmtl_fn_air(fn).length) {
        NSError *de = nil; NVMTLFunction *df = nvmtl_link_dylibs(fn, dylibs, &de);
        if (!df) { if (err) *err = de; return nil; }
        fn = df;
    }
    const BOOL hasLinked = nvmtl_linked_functions_has_any(lfIn);
    if (!fn->_needsLink && !hasLinked) return fn;
    NSString *fnAir = nvmtl_fn_air(fn);
    if (!fnAir.length) {
        if (!fn->_needsLink) return fn;
        if (err) *err = nvmtl_link_err(@"cannot link a shader without its AIR");
        return nil;
    }
    BOOL usesTable = (nvmtl_air_text_flags(fnAir) & (NVMTL_AIRF_VFT_TABLE | NVMTL_AIRF_ISECT_TABLE)) != 0;
    if (!nvmtl_xlate_ready() || !xlate_vrefs || !xlate_link) {
        if (!fn->_needsLink && !usesTable) return fn;
        if (err) *err = nvmtl_link_err(@"this translator has no nvmtl_link_visible - rebuild nvmtl_translate-merge with patch_xl_link.py");
        return nil;
    }
    uint8_t *out = NULL; size_t len = 0; char e[1024] = {0};
    NSArray *refs = nvmtl_visible_refs_in(fnAir, e, sizeof e);
    if (!refs) {
        if (!fn->_needsLink && !usesTable) return fn;
        if (err) *err = nvmtl_link_err([NSString stringWithFormat:@"\"%@\": cannot read its visible references (%s)", fn->_fname, e]);
        return nil;
    }
    if (!fn->_needsLink && !refs.count && !usesTable) return fn;
    NSMutableArray *cands = [NSMutableArray new];
    MTLLinkedFunctions *lf = lfIn;
    if (lf.functions) [cands addObjectsFromArray:lf.functions];
    if (lf.binaryFunctions) [cands addObjectsFromArray:lf.binaryFunctions];
    if ([lf respondsToSelector:@selector(privateFunctions)]) { NSArray *pf = [(id)lf valueForKey:@"privateFunctions"]; if ([pf isKindOfClass:[NSArray class]]) [cands addObjectsFromArray:pf]; }
    for (NSArray *g in lf.groups.allValues) if ([g isKindOfClass:[NSArray class]]) [cands addObjectsFromArray:g];
    NSMutableDictionary<NSString *, NSString *> *mods = [NSMutableDictionary new];
    NSMutableDictionary *fc = [fn->_fc mutableCopy] ?: [NSMutableDictionary new];
    NSMapTable *candAir = [NSMapTable strongToStrongObjectsMapTable];   /* candidate -> its AIR with its own constants */
    NSMutableString *seen = [NSMutableString new];
    for (id c in cands) {
        if (![c isKindOfClass:[NVMTLFunction class]]) { [seen appendFormat:@" [foreign %@ %@]", NSStringFromClass([c class]), [c name]]; continue; }
        NVMTLFunction *cf = (NVMTLFunction *)c;
        NSString *cfAir = nvmtl_fn_air(cf);
        [seen appendFormat:@" [%@%@%@ air=%lu fc=%lu]", cf->_fname, cf->_specName ? @"/" : @"", cf->_specName ?: @"",
            (unsigned long)cfAir.length, (unsigned long)cf->_fc.count];
        if (!cfAir.length) continue;
        if ([candAir objectForKey:cf]) continue;
        NVMTLFunction *full = cf;   // with the code of the dynamic libraries it uses
        const BOOL named = (nvmtl_air_text_flags(cfAir) & NVMTL_AIRF_DYLD_TABLE) != 0;
        if (named || dylibs.count) {
            NSError *de = nil; full = nvmtl_link_dylibs(cf, dylibs, &de);
            if (!full && named) { if (err) *err = de; return nil; }
            full = full ?: cf;   // it names no library: what stays open may be on a path that is never taken
        }
        NSString *air = nvmtl_link_own_constants(nvmtl_link_candidate_air(full, NULL), cf->_fc, fc);
        [candAir setObject:air forKey:cf];
        /* Only names the module really defines: validate_linkage() refuses the whole link otherwise. */
        for (NSString *nm in @[cf->_specName ?: @"", cf.name ?: @"", cf->_fname ?: @""])
            if (nm.length && !mods[nm] && nvmtl_air_defines(air, nm)) mods[nm] = air;
    }
    nvlog("link: \"%s\" references %s; %lu linked function(s):%s", fn->_fname.UTF8String,
          [[refs componentsJoinedByString:@","] UTF8String], (unsigned long)cands.count, seen.UTF8String);
    // Follow each caller's own library lazily. Only explicit linked functions get table IDs.
    NSMutableDictionary<NSString *, NSString *> *followed = [NSMutableDictionary new];
    for (NVMTLFunction *caller in [@[fn] arrayByAddingObjectsFromArray:cands]) {
        if (![caller isKindOfClass:[NVMTLFunction class]] || ![caller->_lib isKindOfClass:[NVMTLLibrary class]]) continue;
        NVMTLLibrary *lib = caller->_lib;
        NSString *air = caller == fn ? fnAir : [candAir objectForKey:caller];
        if (!air) continue;
        NSMutableArray *pending = [NSMutableArray arrayWithObject:air];
        while (pending.count) {
            NSString *module = pending.lastObject;
            [pending removeLastObject];
            if (!usesTable && (nvmtl_air_text_flags(module) & NVMTL_AIRF_VFT_TABLE)) usesTable = YES;
            if ([module rangeOfString:@"air.visible_function_reference"].location == NSNotFound &&
                [module rangeOfString:@"@air.dyld_flat_table"].location == NSNotFound) continue;
            NSArray *names = module == fnAir ? refs : nvmtl_visible_refs_in(module, e, sizeof e);
            if (!names) {
                if (err) *err = nvmtl_link_err([NSString stringWithFormat:@"cannot read visible references in %@ (%s)", caller->_fname, e]);
                return nil;
            }
            for (NSString *name in names) {
                if (![lib->_stages[name] isEqualToString:@"visible"]) continue;
                NSString *body = lib->_airs[name];
                if (!nvmtl_air_defines(body, name)) continue;
                // one module per symbol: each caller must get its own library's function or none
                if (followed[name] && ![followed[name] isEqualToString:body]) {
                    if (err) *err = nvmtl_link_err([NSString stringWithFormat:@"\"%@\": two libraries call different visible functions named %@", fn->_fname, name]);
                    return nil;
                }
                if (mods[name]) continue;
                followed[name] = body;
                const BOOL named = (nvmtl_air_text_flags(body) & NVMTL_AIRF_DYLD_TABLE) != 0;
                if (named || dylibs.count) {
                    NSError *de = nil; NSString *full = nvmtl_link_dylib_air(caller, body, dylibs, &de);
                    if (!full && named) { if (err) *err = de; return nil; }
                    body = full ?: body;
                }
                mods[name] = nvmtl_link_own_constants(body, caller->_fc, fc);
                [pending addObject:body];
            }
        }
    }
    NSMutableArray *missing = [NSMutableArray new];
    for (NSString *s in refs) if (!mods[s]) [missing addObject:s];
    if (missing.count)
        nvlog("link: \"%s\": no linked function supplies %s - left unresolved; translation refuses it if a call survives the constants",
              fn->_fname.UTF8String, [[missing componentsJoinedByString:@", "] UTF8String]);
    __attribute__((objc_precise_lifetime)) NSArray *keys = mods.allKeys;
    size_t n = keys.count;
    const char **syms = calloc(n ? n : 1, sizeof *syms), **mls = calloc(n ? n : 1, sizeof *mls);
    if (!syms || !mls) { free(syms); free(mls); if (err) *err = nvmtl_link_err(@"link table allocation failed"); return nil; }
    for (size_t i = 0; i < n; i++) { syms[i] = [keys[i] UTF8String]; mls[i] = [mods[keys[i]] UTF8String]; }
    // <wtl>
    NSArray *tableAll = usesTable ? (nvmtl_linked_all_table_fns(lf) ?: @[]) : @[];
    id failKey = nvmtl_link_failure_key(fn, mods, tableAll, fc);
    NSString *known = [nvmtl_link_failures() objectForKey:failKey];
    if (known) {
        free(syms); free(mls);
        if (err) *err = nvmtl_link_err(known);
        return nil;
    }
    // </wtl>
    NSMutableArray *tc = [NSMutableArray new];
    int rc;
    if (usesTable) {
        for (id c in tableAll) {
            if (![c isKindOfClass:[NVMTLFunction class]] || !nvmtl_fn_air((NVMTLFunction *)c).length) {
                free(syms); free(mls);
                if (err) *err = nvmtl_link_err([NSString stringWithFormat:@"\"%@\": linked function %@ has no AIR this driver can link", fn->_fname, [c name]]);
                return nil;
            }
            [tc addObject:c];
        }
        if (!xlate_link_rt) { free(syms); free(mls); if (err) *err = nvmtl_link_err(@"this translator has no nvmtl_link_runtime - rebuild with patch_xl_vft_ffi.py"); return nil; }
        const char **cs = calloc(tc.count ? tc.count : 1, sizeof *cs), **cm = calloc(tc.count ? tc.count : 1, sizeof *cm);
        if (!cs || !cm) { free(syms); free(mls); free(cs); free(cm); if (err) *err = nvmtl_link_err(@"table candidate allocation failed"); return nil; }
        __attribute__((objc_precise_lifetime)) NSMutableArray *keep = [NSMutableArray arrayWithCapacity:tc.count * 2];
        for (NSUInteger i = 0; i < tc.count; i++) { NVMTLFunction *cf = tc[i]; NSString *cn = nil; NSString *ca = nvmtl_link_candidate_air(cf, &cn);
            ca = [candAir objectForKey:cf] ?: ca;
            [keep addObject:cn ?: @""]; [keep addObject:ca ?: @""];
            cs[i] = [keep[2 * i] UTF8String]; cm[i] = [keep[2 * i + 1] UTF8String]; }
        nvlog("link: \"%s\" reads a visible function table - %lu table candidate(s), %zu direct reference(s)", fn->_fname.UTF8String, (unsigned long)tc.count, n);
        for (size_t i = 0; i < n; ++i) nvmtl_air_caps(mls[i]);
        for (size_t i = 0; i < tc.count; ++i) nvmtl_air_caps(cm[i]);
        rc = NVMTL_AIR_CALL(fnAir.UTF8String, xlate_link_rt(fnAir.UTF8String, fn->_stage.UTF8String, syms, mls, n, cs, cm, tc.count, &out, &len, e, sizeof e));
        free(cs); free(cm);
    } else {
        for (size_t i = 0; i < n; ++i) nvmtl_air_caps(mls[i]);
        rc = NVMTL_AIR_CALL(fnAir.UTF8String, xlate_link(fnAir.UTF8String, fn->_stage.UTF8String, syms, mls, n, &out, &len, e, sizeof e));
    }
    free(syms); free(mls);
    if (rc != 0 || !out) {
        // <wtl>
        NSString *why = [NSString stringWithFormat:@"\"%@\": %s", fn->_fname, e[0] ? e : "link failed"];
        [nvmtl_link_failures() setObject:why forKey:failKey];
        if (err) *err = nvmtl_link_err(why);
        // </wtl>
        return nil;
    }
    NSString *linked = nvmtl_air_text_from_bytes(out, (len && out[len-1] == 0) ? len - 1 : len);
    xlate_free(out, len);
    if (!linked) { if (err) *err = nvmtl_link_err(@"linked AIR is not UTF-8"); return nil; }
    // LLVM linking drops the comment that supplies compute stage_in offsets and strides.
    NSString *layout = ((NVMTLFunction *)kIn)->_stageInLayout;
    if (layout && ![linked containsString:layout]) linked = [linked stringByAppendingString:layout];
    NSString *dumpDir = nvmtl_link_dump_dir();
    if (dumpDir) {
        NSString *dir = dumpDir;
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        [fn->_air writeToFile:[dir stringByAppendingFormat:@"/%@.kernel.ll", fn->_fname] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [linked writeToFile:[dir stringByAppendingFormat:@"/%@.linked.ll", fn->_fname] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        for (NSString *nm in mods) [mods[nm] writeToFile:[dir stringByAppendingFormat:@"/mod.%@.ll", nm] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        nvlog("link: dumped to %s", dir.UTF8String);
    }
    size_t nfc = fc.count, k2 = 0;
    uint32_t *idx = calloc(nfc ? nfc : 1, sizeof *idx), *sz = calloc(nfc ? nfc : 1, sizeof *sz);
    uint8_t (*bytes)[NVMTL_FC_BYTES] = calloc(nfc ? nfc : 1, sizeof *bytes); const uint8_t **pay = calloc(nfc ? nfc : 1, sizeof *pay);
    if (!idx || !sz || !bytes || !pay) { free(idx); free(sz); free(bytes); free(pay); if (err) *err = nvmtl_link_err(@"constant table allocation failed"); return nil; }
    for (NSString *ki in fc) {
        NSArray *a = fc[ki];
        if (![a isKindOfClass:[NSArray class]] || a.count == 0 || a.count > NVMTL_FC_BYTES) {
            free(idx); free(sz); free(bytes); free(pay);
            if (err) *err = nvmtl_link_err([NSString stringWithFormat:@"constant %@ cannot be carried into the linked kernel", ki]);
            return nil;
        }
        idx[k2] = (uint32_t)ki.integerValue; sz[k2] = (uint32_t)a.count;
        for (NSUInteger j = 0; j < a.count; j++) bytes[k2][j] = (uint8_t)[a[j] unsignedCharValue];
        pay[k2] = bytes[k2]; k2++;
    }
    if (dumpDir) {
        NSMutableString *t = [NSMutableString stringWithFormat:@"stage %@\n", fn->_stage ?: @""];
        for (size_t q = 0; q < k2; q++) {
            [t appendFormat:@"%u %u", idx[q], sz[q]];
            for (uint32_t j = 0; j < sz[q]; j++) [t appendFormat:@" %02x", pay[q][j]];
            [t appendString:@"\n"];
        }
        [t writeToFile:[dumpDir stringByAppendingFormat:@"/%@.fc.txt", fn->_fname] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
    // Machine code compiled ahead of time for exactly this link (kernel AIR, chosen bodies, constants) runs
    // instead of a translation: the kernels that have it are the ones the translator cannot express or
    // expresses slowly, and asking it first cost minutes on MPS's depthwise convolution.
    {
        id sass = nvmtl_sass_kernel_for_linked(fn, mods, fc);
        if (sass) {
            free(idx); free(sz); free(bytes); free(pay);
            NVMTLFunction *mf = [NVMTLFunction new];
            mf->_fname = fn->_fname; mf->_stage = fn->_stage; mf->_air = linked; mf->_fc = [fc copy];
            mf->_lib = fn->_lib; mf->_fcv = fn->_fcv; mf->_specName = fn->_specName; mf->_sassKernel = sass; mf->_isLinked = YES;
            nvlog("link: \"%s\" runs from its compiled machine code; no translation", fn->_fname.UTF8String);
            return mf;
        }
    }
    NSString *te = nil;
    NSData *spv = nvmtl_translate_link_cached(linked, fn->_stage, idx, sz, pay, k2, &te);
    free(idx); free(sz); free(bytes); free(pay);
    if (!spv && dumpDir)
        [(te ?: @"(no reason)") writeToFile:[dumpDir stringByAppendingFormat:@"/%@.err.txt", fn->_fname] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    // <wtl>
    if (!spv) {
        NSString *why = [NSString stringWithFormat:@"\"%@\" linked (%lu B AIR) but did not translate: %@", fn->_fname, (unsigned long)linked.length, te];
        [nvmtl_link_failures() setObject:why forKey:failKey];
        if (err) *err = nvmtl_link_err(why);
        return nil;
    }
    // </wtl>
    if (dumpDir)
        [spv writeToFile:[dumpDir stringByAppendingFormat:@"/%@.spv", fn->_fname] atomically:YES];
    nvlog("link: \"%s\" linked %lu -> %lu B AIR, %zu constant(s) -> %lu B SPIR-V", fn->_fname.UTF8String,
          (unsigned long)fn->_air.length, (unsigned long)linked.length, k2, (unsigned long)spv.length);
    NVMTLFunction *nf = [NVMTLFunction new];
    nf->_spirv = spv; nf->_fname = fn->_fname; nf->_stage = fn->_stage; nf->_air = linked; nf->_fc = [fc copy];
    nf->_lib = fn->_lib; nf->_fcv = fn->_fcv; nf->_specName = fn->_specName; nf->_isLinked = YES; nf->_linkedFrom = fn->_linkedFrom ?: fn;
    if (usesTable) objc_setAssociatedObject(nf, &kNVMTLTableFns, [tc copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return nf;
}

#pragma mark - batch 39: function pointers (compute)
@interface NVMTLFunctionHandle : NSObject <MTLFunctionHandle> { @public uint64_t _id; id<MTLFunction> _fn; } @end
@implementation NVMTLFunctionHandle
- (MTLFunctionType)functionType { return _fn.functionType; }
- (NSString *)name { return _fn.name; }
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (MTLResourceID)gpuResourceID { MTLResourceID r; r._impl = _id; return r; }
@end
@interface NVMTLVisibleFunctionTable : NSObject <MTLVisibleFunctionTable> { @public id<MTLBuffer> _buf; NSUInteger _n; } @end
@implementation NVMTLVisibleFunctionTable
- (void)setFunction:(id<MTLFunctionHandle>)f atIndex:(NSUInteger)i {
    if (i >= _n) { nvlog("visible function table: setFunction atIndex:%lu beyond %lu slots - IGNORED", (unsigned long)i, (unsigned long)_n); return; }
    if (f && ![(id)f isKindOfClass:[NVMTLFunctionHandle class]]) { nvlog("visible function table: foreign handle %s - slot %lu set NULL", NSStringFromClass([(id)f class]).UTF8String, (unsigned long)i); f = nil; }
    ((uint64_t *)_buf.contents)[1 + i] = f ? ((NVMTLFunctionHandle *)f)->_id : 0;
}
- (void)setFunctions:(const id<MTLFunctionHandle> __nullable [])fs withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setFunction:fs[k] atIndex:r.location + k];
}
- (MTLResourceID)gpuResourceID { MTLResourceID r; r._impl = _buf.gpuAddress; return r; }
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (NSString *)label { return _buf.label; }
- (void)setLabel:(NSString *)l { _buf.label = l; }
- (MTLStorageMode)storageMode { return _buf.storageMode; }
- (MTLCPUCacheMode)cpuCacheMode { return _buf.cpuCacheMode; }
- (MTLHazardTrackingMode)hazardTrackingMode { return _buf.hazardTrackingMode; }
- (MTLResourceOptions)resourceOptions { return _buf.resourceOptions; }
- (id<MTLHeap>)heap { return nil; }
- (NSUInteger)heapOffset { return 0; }
- (BOOL)isAliasable { return NO; }
- (void)makeAliasable {}
- (NSUInteger)allocatedSize { return _buf.allocatedSize; }
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)s { return MTLPurgeableStateNonVolatile; }
- (kern_return_t)setOwnerWithIdentity:(task_id_token_t)t { return nvmtl_owner_check(t); }
- (id)forwardingTargetForSelector:(SEL)s { return _buf; }
@end

static id<MTLVisibleFunctionTable> nvmtl_vft_new(MTLVisibleFunctionTableDescriptor *d, const char *what) {
    NSUInteger n = d.functionCount ? d.functionCount : 1;
    // the slot count (what size() reads in a shader), then the slots
    id<MTLBuffer> b = [(id<MTLDevice>)gNVMTLMainDevice newBufferWithLength:(n + 1) * sizeof(uint64_t) options:MTLResourceStorageModeShared];
    if (!b) { nvlog("%s newVisibleFunctionTableWithDescriptor: %lu slots - buffer allocation FAILED -> nil", what, (unsigned long)n); return nil; }
    memset(b.contents, 0, (n + 1) * sizeof(uint64_t));
    *(uint64_t *)b.contents = d.functionCount;
    NVMTLVisibleFunctionTable *t = [NVMTLVisibleFunctionTable new]; t->_buf = b; t->_n = n;
    nvlog("%s newVisibleFunctionTableWithDescriptor: %lu slot(s) -> %p", what, (unsigned long)n, t);
    return t;
}
#define NVMTL_IFT_BUFFERS 31
#define NVMTL_IFT_OPAQUE 0x8000000000000001ull
@interface NVMTLIntersectionFunctionTable : NSObject <MTLIntersectionFunctionTable> { @public id<MTLBuffer> _buf; NSUInteger _n; } @end
@implementation NVMTLIntersectionFunctionTable
- (uint64_t *)nvmtlWords { return (uint64_t *)_buf.contents; }
- (void)setFunction:(id<MTLFunctionHandle>)f atIndex:(NSUInteger)i {
    if (i >= _n) { nvlog("intersection function table: setFunction atIndex:%lu beyond %lu slots - IGNORED", (unsigned long)i, (unsigned long)_n); return; }
    if (f && ![(id)f isKindOfClass:[NVMTLFunctionHandle class]]) { nvlog("intersection function table: foreign handle %s - slot %lu set NULL", NSStringFromClass([(id)f class]).UTF8String, (unsigned long)i); f = nil; }
    [self nvmtlWords][NVMTL_IFT_BUFFERS + i] = f ? ((NVMTLFunctionHandle *)f)->_id : 0;
}
- (void)setFunctions:(const id<MTLFunctionHandle> __nullable [])fs withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setFunction:fs[k] atIndex:r.location + k];
}
- (void)setOpaqueTriangleIntersectionFunctionWithSignature:(MTLIntersectionFunctionSignature)s atIndex:(NSUInteger)i {
    if (i >= _n) { nvlog("intersection function table: opaque triangle atIndex:%lu beyond %lu slots - IGNORED", (unsigned long)i, (unsigned long)_n); return; }
    [self nvmtlWords][NVMTL_IFT_BUFFERS + i] = NVMTL_IFT_OPAQUE;
}
- (void)setOpaqueTriangleIntersectionFunctionWithSignature:(MTLIntersectionFunctionSignature)s withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setOpaqueTriangleIntersectionFunctionWithSignature:s atIndex:r.location + k];
}
- (void)setOpaqueCurveIntersectionFunctionWithSignature:(MTLIntersectionFunctionSignature)s atIndex:(NSUInteger)i {
    nvlog("intersection function table: opaque CURVE function at %lu is not carried (no curve geometry) - slot left as it was", (unsigned long)i);
}
- (void)setOpaqueCurveIntersectionFunctionWithSignature:(MTLIntersectionFunctionSignature)s withRange:(NSRange)r {
    nvlog("intersection function table: opaque CURVE functions %lu+%lu are not carried (no curve geometry)", (unsigned long)r.location, (unsigned long)r.length);
}
- (void)setBuffer:(id<MTLBuffer>)b offset:(NSUInteger)off atIndex:(NSUInteger)i {
    if (i >= NVMTL_IFT_BUFFERS) { nvlog("intersection function table: setBuffer atIndex:%lu beyond Metal's 31 - IGNORED", (unsigned long)i); return; }
    [self nvmtlWords][i] = b ? b.gpuAddress + off : 0;
}
- (void)setBuffers:(const id<MTLBuffer> __nullable [])bs offsets:(const NSUInteger [])offs withRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setBuffer:bs[k] offset:offs[k] atIndex:r.location + k];
}
- (void)setVisibleFunctionTable:(id<MTLVisibleFunctionTable>)t atBufferIndex:(NSUInteger)i {
    if (t && ![(id)t isKindOfClass:[NVMTLVisibleFunctionTable class]]) { nvlog("intersection function table: foreign visible table %s - REFUSED", NSStringFromClass([(id)t class]).UTF8String); return; }
    [self setBuffer:t ? ((NVMTLVisibleFunctionTable *)t)->_buf : nil offset:0 atIndex:i];
}
- (void)setVisibleFunctionTables:(const id<MTLVisibleFunctionTable> __nullable [])ts withBufferRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setVisibleFunctionTable:ts[k] atBufferIndex:r.location + k];
}
- (MTLResourceID)gpuResourceID { MTLResourceID r; r._impl = _buf.gpuAddress; return r; }
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (NSString *)label { return _buf.label; }
- (void)setLabel:(NSString *)l { _buf.label = l; }
- (MTLStorageMode)storageMode { return _buf.storageMode; }
- (MTLCPUCacheMode)cpuCacheMode { return _buf.cpuCacheMode; }
- (MTLHazardTrackingMode)hazardTrackingMode { return _buf.hazardTrackingMode; }
- (MTLResourceOptions)resourceOptions { return _buf.resourceOptions; }
- (id<MTLHeap>)heap { return nil; }
- (NSUInteger)heapOffset { return 0; }
- (BOOL)isAliasable { return NO; }
- (void)makeAliasable {}
- (NSUInteger)allocatedSize { return _buf.allocatedSize; }
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)s { return MTLPurgeableStateNonVolatile; }
- (kern_return_t)setOwnerWithIdentity:(task_id_token_t)t { return nvmtl_owner_check(t); }
- (id)forwardingTargetForSelector:(SEL)s { return _buf; }
@end
static id<MTLBuffer> nvmtl_function_table_buffer(id table, BOOL intersection) {
    if (intersection)
        return [table isKindOfClass:[NVMTLIntersectionFunctionTable class]] ? ((NVMTLIntersectionFunctionTable *)table)->_buf : nil;
    return [table isKindOfClass:[NVMTLVisibleFunctionTable class]] ? ((NVMTLVisibleFunctionTable *)table)->_buf : nil;
}
static id<MTLIntersectionFunctionTable> nvmtl_ift_new(MTLIntersectionFunctionTableDescriptor *d, const char *what) {
    const NSUInteger n = d.functionCount ? d.functionCount : 1, bytes = (NVMTL_IFT_BUFFERS + n) * sizeof(uint64_t);
    id<MTLBuffer> b = [(id<MTLDevice>)gNVMTLMainDevice newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    if (!b) { nvlog("%s: intersection function table of %lu slot(s) - buffer allocation FAILED -> nil", what, (unsigned long)n); return nil; }
    memset(b.contents, 0, bytes);
    NVMTLIntersectionFunctionTable *t = [NVMTLIntersectionFunctionTable new]; t->_buf = b; t->_n = n;
    nvlog("%s: intersection function table, %lu slot(s) -> %p", what, (unsigned long)n, t);
    return t;
}
@implementation NVMTLComputePipelineState (RT3IntersectionTables)
- (id<MTLIntersectionFunctionTable>)newIntersectionFunctionTableWithDescriptor:(MTLIntersectionFunctionTableDescriptor *)d {
    return nvmtl_ift_new(d, "newIntersectionFunctionTableWithDescriptor");
}
@end
@implementation NVMTLComputeCommandEncoder (RT3IntersectionTables)
- (void)setIntersectionFunctionTable:(id<MTLIntersectionFunctionTable>)t atBufferIndex:(NSUInteger)i {
    if (t && ![(id)t isKindOfClass:[NVMTLIntersectionFunctionTable class]]) { nvlog("setIntersectionFunctionTable: foreign %s - REFUSED", NSStringFromClass([(id)t class]).UTF8String); return; }
    [self setBuffer:t ? ((NVMTLIntersectionFunctionTable *)t)->_buf : nil offset:0 atIndex:i];
}
- (void)setIntersectionFunctionTables:(const id<MTLIntersectionFunctionTable> __nullable [])ts withBufferRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setIntersectionFunctionTable:ts[k] atBufferIndex:r.location + k];
}
@end
@implementation NVMTLComputePipelineState (B39FunctionPointers)
- (NSArray *)nvmtlComputeTableFns {
    NSArray *c = _function ? objc_getAssociatedObject(_function, &kNVMTLTableFns) : nil;
    if (c.count) return c;
    if (_tableFns.count) return _tableFns;
    return nvmtl_linked_all_table_fns(_linkedFunctions);
}
- (id<MTLFunctionHandle>)functionHandleWithFunction:(id<MTLFunction>)f {
    if (!f) return nil;
    NSArray *c = [self nvmtlComputeTableFns];
    for (NSUInteger k = 0; k < c.count; k++) {
        NVMTLFunction *cf = c[k];
        if (cf == (id)f || [cf.name isEqualToString:f.name]) {
            NVMTLFunctionHandle *h = [NVMTLFunctionHandle new]; h->_id = k + 1; h->_fn = f; return h;
        }
    }
    NSArray *all = nvmtl_linked_all_table_fns(_linkedFunctions);
    if (all && all != c) {
        for (NSUInteger k = 0; k < all.count; k++) {
            NVMTLFunction *cf = all[k];
            if (cf == (id)f || [cf.name isEqualToString:f.name]) {
                NVMTLFunctionHandle *h = [NVMTLFunctionHandle new]; h->_id = k + 1; h->_fn = f; return h;
            }
        }
    }
    nvlog("functionHandleWithFunction: \"%s\" is not a linked function of this pipeline (%lu linked) -> nil", f.name.UTF8String, (unsigned long)c.count);
    return nil;
}
- (id<MTLFunctionHandle>)functionHandleWithBinaryFunction:(id<MTLFunction>)f {
    return [self functionHandleWithFunction:f];
}
- (id<MTLFunctionHandle>)functionHandleWithName:(NSString *)name {
    if (!name.length) return nil;
    NSArray *c = [self nvmtlComputeTableFns];
    for (NSUInteger k = 0; k < c.count; k++) {
        id<MTLFunction> cf = c[k];
        if ([cf.name isEqualToString:name]) {
            NVMTLFunctionHandle *h = [NVMTLFunctionHandle new]; h->_id = k + 1; h->_fn = cf; return h;
        }
    }
    NSArray *all = nvmtl_linked_all_table_fns(_linkedFunctions);
    if (all && all != c) {
        for (NSUInteger k = 0; k < all.count; k++) {
            id<MTLFunction> cf = all[k];
            if ([cf.name isEqualToString:name]) {
                NVMTLFunctionHandle *h = [NVMTLFunctionHandle new]; h->_id = k + 1; h->_fn = cf; return h;
            }
        }
    }
    return nil;
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithAdditionalBinaryFunctions:(NSArray<id<MTLFunction>> *)functions error:(NSError **)err {
    if (err) *err = nil;
    NVMTLFunction *baseFn = _origFunction ?: _function;
    if (!baseFn) {
        if (err) *err = nvmtl_b41_err(@"newComputePipelineStateWithAdditionalBinaryFunctions: pipeline has no base compute function");
        return nil;
    }
    MTLComputePipelineDescriptor *d = [MTLComputePipelineDescriptor new];
    d.computeFunction = baseFn;
    d.supportIndirectCommandBuffers = _icb;
    if (_askT) d.maxTotalThreadsPerThreadgroup = _askT;
    if (_label) d.label = _label;
    if (_preloadedLibraries.count) d.preloadedLibraries = _preloadedLibraries;
    if (_archives.count) d.binaryArchives = _archives;
    d.linkedFunctions = nvmtl_linked_merge_additional(_linkedFunctions, functions);
    return [(id<MTLDevice>)gNVMTLMainDevice newComputePipelineStateWithDescriptor:d options:MTLPipelineOptionNone reflection:nil error:err];
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithBinaryFunctions:(NSArray<id<MTLFunction>> *)functions error:(NSError **)err {
    return [self newComputePipelineStateWithAdditionalBinaryFunctions:functions error:err];
}
- (id<MTLVisibleFunctionTable>)newVisibleFunctionTableWithDescriptor:(MTLVisibleFunctionTableDescriptor *)d {
    return nvmtl_vft_new(d, "compute");
}
@end
@implementation NVMTLComputeCommandEncoder (B39FunctionPointers)
- (void)setVisibleFunctionTable:(id<MTLVisibleFunctionTable>)t atBufferIndex:(NSUInteger)i {
    if (t && ![(id)t isKindOfClass:[NVMTLVisibleFunctionTable class]]) { nvlog("setVisibleFunctionTable: foreign %s - REFUSED", NSStringFromClass([(id)t class]).UTF8String); return; }
    [self setBuffer:t ? ((NVMTLVisibleFunctionTable *)t)->_buf : nil offset:0 atIndex:i];
}
- (void)setVisibleFunctionTables:(const id<MTLVisibleFunctionTable> __nullable [])ts withBufferRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setVisibleFunctionTable:ts[k] atBufferIndex:r.location + k];
}
@end

#pragma mark - batch 41: dynamic libraries (objects), render-stage function tables, binary archives
@implementation NVMTLDynamicLibrary
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (NSString *)installName { return _installName; }
- (BOOL)serializeToURL:(NSURL *)url error:(NSError **)err {
    NSError *we = nil;
    if (_lib->_raw.length && [_lib->_raw writeToURL:url options:NSDataWritingAtomic error:&we]) return YES;
    if (err) *err = nvmtl_b41_err([NSString stringWithFormat:@"dylib serializeToURL: %@ - %@", url.path, we.localizedDescription ?: @"no container bytes"]);
    return NO;
}
- (dispatch_data_t)airData {
    NSData *r = _lib->_raw;
    return dispatch_data_create(r.bytes, r.length, NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
}
@end

id nvmtl_new_dylib(id<MTLLibrary> lib, NSError **err) {
    if (err) *err = nil;
    if (![(id)lib isKindOfClass:[NVMTLLibrary class]]) {
        if (err) *err = nvmtl_b41_err([NSString stringWithFormat:@"newDynamicLibrary: %s is not a library this driver made", object_getClassName(lib)]);
        return nil;
    }
    NVMTLLibrary *l = (NVMTLLibrary *)lib; const uint8_t *b = l->_raw.bytes;
    if (l->_raw.length < 0x58 || memcmp(b, "MTLB", 4) != 0 || b[0x0A] != 2) {
        if (err) *err = nvmtl_dylib_err(MTLDynamicLibraryErrorInvalidFile, [NSString stringWithFormat:@"newDynamicLibrary: not a dynamic library (MTLB file type %d) - compile it with MTLLibraryTypeDynamic",
                                       l->_raw.length > 0x0A ? (int)b[0x0A] : -1]);
        return nil;
    }
    NSString *nm = nil; nvmtl_mtlb_dynamic(l->_raw, &nm, NULL);
    NVMTLDynamicLibrary *d = [NVMTLDynamicLibrary new]; d->_lib = l; d->_installName = nm;
    nvlog("newDynamicLibrary: %lu exported function(s), installName %s", (unsigned long)l->_airs.count, nm.UTF8String ?: "(none)");
    return d;
}
id nvmtl_new_dylib_url(NSURL *url, NSError **err) {
    id<MTLLibrary> l = [(id<MTLDevice>)gNVMTLMainDevice newLibraryWithURL:url error:err];
    return l ? nvmtl_new_dylib(l, err) : nil;
}
void nvmtl_note_compile_dylibs(id lib, NSArray *libraries) {
    if (![lib isKindOfClass:[NVMTLLibrary class]] || !libraries.count) return;
    objc_setAssociatedObject(lib, &kNVMTLCompileDylibs, [libraries copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void nvmtl_render_keep_linked(id ps, id<MTLFunction> vf, id<MTLFunction> ff) {
    if (vf && objc_getAssociatedObject(vf, &kNVMTLTableFns)) objc_setAssociatedObject(ps, &kNVMTLRenderVert, vf, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (ff && objc_getAssociatedObject(ff, &kNVMTLTableFns)) objc_setAssociatedObject(ps, &kNVMTLRenderFrag, ff, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static char kNVMTLMeshInfo;
// The object and mesh stages of a pipeline that was built again from its lowered vertex stage.
void nvmtl_render_keep_mesh(id ps, id from) {
    id mesh = objc_getAssociatedObject(from, &kNVMTLMeshInfo);
    if (mesh) objc_setAssociatedObject(ps, &kNVMTLMeshInfo, mesh, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
@implementation NVMTLRenderPipelineState (B41FunctionPointers)
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithAdditionalBinaryFunctions:(MTLRenderPipelineFunctionsDescriptor *)desc error:(NSError **)err {
    if (err) *err = nil;
    if (!_descriptor) {
        if (err) *err = nvmtl_b41_err(@"newRenderPipelineStateWithAdditionalBinaryFunctions: pipeline has no stored descriptor");
        return nil;
    }
    if (objc_getAssociatedObject(self, &kNVMTLMeshInfo)) {   // _descriptor is that of the lowered vertex stage
        nvlog("newRenderPipelineStateWithAdditionalBinaryFunctions: a mesh pipeline - REFUSED");
        if (err) *err = nvmtl_b41_err(@"newRenderPipelineStateWithAdditionalBinaryFunctions: not supported for a mesh pipeline");
        return nil;
    }
    MTLRenderPipelineDescriptor *nd = [_descriptor copy];
    NSArray *vAdd = desc ? desc.vertexAdditionalBinaryFunctions : nil;
    NSArray *fAdd = desc ? desc.fragmentAdditionalBinaryFunctions : nil;
    if (vAdd.count) nd.vertexLinkedFunctions = nvmtl_linked_merge_additional(nd.vertexLinkedFunctions, vAdd);
    if (fAdd.count) nd.fragmentLinkedFunctions = nvmtl_linked_merge_additional(nd.fragmentLinkedFunctions, fAdd);
    return [(id<MTLDevice>)gNVMTLMainDevice newRenderPipelineStateWithDescriptor:nd error:err];
}
- (id<MTLFunctionHandle>)functionHandleWithFunction:(id<MTLFunction>)f stage:(MTLRenderStages)st {
    if (!f) return nil;
    const void *key = (st & MTLRenderStageFragment) ? &kNVMTLRenderFrag : (st & MTLRenderStageVertex) ? &kNVMTLRenderVert : NULL;
    id lf = key ? objc_getAssociatedObject(self, key) : nil;
    NSArray *c = lf ? objc_getAssociatedObject(lf, &kNVMTLTableFns) : nil;
    for (NSUInteger k = 0; k < c.count; k++) {
        NVMTLFunction *cf = c[k];
        if (cf == (id)f || [cf.name isEqualToString:f.name]) {
            NVMTLFunctionHandle *h = [NVMTLFunctionHandle new]; h->_id = k + 1; h->_fn = f; return h;
        }
    }
    MTLLinkedFunctions *dlf = _descriptor ? ((st & MTLRenderStageFragment) ? _descriptor.fragmentLinkedFunctions
                                           : (st & MTLRenderStageVertex) ? _descriptor.vertexLinkedFunctions : nil) : nil;
    NSArray *all = nvmtl_linked_all_table_fns(dlf);
    for (NSUInteger k = 0; k < all.count; k++) {
        NVMTLFunction *cf = all[k];
        if (cf == (id)f || [cf.name isEqualToString:f.name]) {
            NVMTLFunctionHandle *h = [NVMTLFunctionHandle new]; h->_id = k + 1; h->_fn = f; return h;
        }
    }
    nvlog("render functionHandleWithFunction: \"%s\" stage %lu is not a linked function of this pipeline (%lu/%lu linked) -> nil",
          f.name.UTF8String, (unsigned long)st, (unsigned long)c.count, (unsigned long)all.count);
    return nil;
}
- (id<MTLFunctionHandle>)functionHandleWithName:(NSString *)name stage:(MTLRenderStages)st {
    if (!name.length) return nil;
    const BOOL frag = (st & MTLRenderStageFragment) != 0; if (!frag && !(st & MTLRenderStageVertex)) return nil;
    id lf = objc_getAssociatedObject(self, frag ? &kNVMTLRenderFrag : &kNVMTLRenderVert);
    NSArray *live = lf ? objc_getAssociatedObject(lf, &kNVMTLTableFns) : nil;
    NSArray *all = nvmtl_linked_all_table_fns(frag ? _descriptor.fragmentLinkedFunctions : _descriptor.vertexLinkedFunctions);
    for (NSArray *c in @[live ?: @[], all ?: @[]]) for (id<MTLFunction> f in c) if ([f.name isEqualToString:name]) return [self functionHandleWithFunction:f stage:st];
    return nil;
}
- (id<MTLFunctionHandle>)functionHandleWithBinaryFunction:(id<MTL4BinaryFunction>)f stage:(MTLRenderStages)st { return [self functionHandleWithName:f.name stage:st]; }
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithBinaryFunctions:(MTL4RenderPipelineBinaryFunctionsDescriptor *)desc error:(NSError **)err {
    if (desc.tileAdditionalBinaryFunctions.count || desc.objectAdditionalBinaryFunctions.count || desc.meshAdditionalBinaryFunctions.count) {
        nvlog("newRenderPipelineStateWithBinaryFunctions: binary functions of a tile, object or mesh stage - REFUSED");
        if (err) *err = nvmtl_b41_err(@"newRenderPipelineStateWithBinaryFunctions: binary functions of a tile, object or mesh stage are not supported");
        return nil;
    }
    MTLRenderPipelineFunctionsDescriptor *d = [MTLRenderPipelineFunctionsDescriptor new];
    d.vertexAdditionalBinaryFunctions = (NSArray *)desc.vertexAdditionalBinaryFunctions;
    d.fragmentAdditionalBinaryFunctions = (NSArray *)desc.fragmentAdditionalBinaryFunctions;
    return [self newRenderPipelineStateWithAdditionalBinaryFunctions:d error:err];
}
// Every pipeline of this driver is fully specialized: the descriptor holds what the pipeline has and leaves nothing open.
- (MTL4PipelineDescriptor *)newRenderPipelineDescriptorForSpecialization {
    const BOOL mesh = objc_getAssociatedObject(self, &kNVMTLMeshInfo) != nil;
    MTL4RenderPipelineDescriptor *d = mesh ? (id)[MTL4MeshRenderPipelineDescriptor new] : [MTL4RenderPipelineDescriptor new];
    d.label = _descriptor.label; d.rasterSampleCount = _descriptor.rasterSampleCount; d.rasterizationEnabled = _descriptor.rasterizationEnabled;
    if (!mesh) { d.inputPrimitiveTopology = _descriptor.inputPrimitiveTopology; d.vertexDescriptor = _descriptor.vertexDescriptor; }
    for (NSUInteger i = 0; i < NVMTL_NCOL; i++) {
        MTLRenderPipelineColorAttachmentDescriptor *a = _descriptor.colorAttachments[i]; MTL4RenderPipelineColorAttachmentDescriptor *b = d.colorAttachments[i];
        b.pixelFormat = a.pixelFormat; b.writeMask = a.writeMask; b.blendingState = a.blendingEnabled ? MTL4BlendStateEnabled : MTL4BlendStateDisabled;
        b.sourceRGBBlendFactor = a.sourceRGBBlendFactor; b.destinationRGBBlendFactor = a.destinationRGBBlendFactor; b.rgbBlendOperation = a.rgbBlendOperation;
        b.sourceAlphaBlendFactor = a.sourceAlphaBlendFactor; b.destinationAlphaBlendFactor = a.destinationAlphaBlendFactor; b.alphaBlendOperation = a.alphaBlendOperation;
    }
    return d;
}
- (MTLSize)requiredThreadsPerTileThreadgroup { return MTLSizeMake(0, 0, 0); }
- (id<MTLVisibleFunctionTable>)newVisibleFunctionTableWithDescriptor:(MTLVisibleFunctionTableDescriptor *)d stage:(MTLRenderStages)st {
    return nvmtl_vft_new(d, (st & MTLRenderStageFragment) ? "fragment" : "vertex");
}
@end
@implementation NVMTLRenderCommandEncoder (B41FunctionPointers)
- (void)setFragmentVisibleFunctionTable:(id<MTLVisibleFunctionTable>)t atBufferIndex:(NSUInteger)i {
    if (t && ![(id)t isKindOfClass:[NVMTLVisibleFunctionTable class]]) { nvlog("setFragmentVisibleFunctionTable: foreign %s - REFUSED", NSStringFromClass([(id)t class]).UTF8String); return; }
    [self setFragmentBuffer:t ? ((NVMTLVisibleFunctionTable *)t)->_buf : nil offset:0 atIndex:i];
}
- (void)setFragmentVisibleFunctionTables:(const id<MTLVisibleFunctionTable> __nullable [])ts withBufferRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setFragmentVisibleFunctionTable:ts[k] atBufferIndex:r.location + k];
}
- (void)setVertexVisibleFunctionTable:(id<MTLVisibleFunctionTable>)t atBufferIndex:(NSUInteger)i {
    if (t && ![(id)t isKindOfClass:[NVMTLVisibleFunctionTable class]]) { nvlog("setVertexVisibleFunctionTable: foreign %s - REFUSED", NSStringFromClass([(id)t class]).UTF8String); return; }
    [self setVertexBuffer:t ? ((NVMTLVisibleFunctionTable *)t)->_buf : nil offset:0 atIndex:i];
}
- (void)setVertexVisibleFunctionTables:(const id<MTLVisibleFunctionTable> __nullable [])ts withBufferRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setVertexVisibleFunctionTable:ts[k] atBufferIndex:r.location + k];
}
@end

@implementation NVMTLRenderPipelineState (RT3IntersectionTables)
- (id<MTLIntersectionFunctionTable>)newIntersectionFunctionTableWithDescriptor:(MTLIntersectionFunctionTableDescriptor *)d stage:(MTLRenderStages)st {
    return nvmtl_ift_new(d, "render newIntersectionFunctionTableWithDescriptor");
}
@end
@implementation NVMTLRenderCommandEncoder (RT3IntersectionTables)
- (void)setVertexIntersectionFunctionTable:(id<MTLIntersectionFunctionTable>)t atBufferIndex:(NSUInteger)i {
    if (t && ![(id)t isKindOfClass:[NVMTLIntersectionFunctionTable class]]) { nvlog("setVertexIntersectionFunctionTable: foreign %s - REFUSED", NSStringFromClass([(id)t class]).UTF8String); return; }
    [self setVertexBuffer:t ? ((NVMTLIntersectionFunctionTable *)t)->_buf : nil offset:0 atIndex:i];
}
- (void)setFragmentIntersectionFunctionTable:(id<MTLIntersectionFunctionTable>)t atBufferIndex:(NSUInteger)i {
    if (t && ![(id)t isKindOfClass:[NVMTLIntersectionFunctionTable class]]) { nvlog("setFragmentIntersectionFunctionTable: foreign %s - REFUSED", NSStringFromClass([(id)t class]).UTF8String); return; }
    [self setFragmentBuffer:t ? ((NVMTLIntersectionFunctionTable *)t)->_buf : nil offset:0 atIndex:i];
}
- (void)setVertexIntersectionFunctionTables:(const id<MTLIntersectionFunctionTable> __nullable [])ts withBufferRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setVertexIntersectionFunctionTable:ts[k] atBufferIndex:r.location + k];
}
- (void)setFragmentIntersectionFunctionTables:(const id<MTLIntersectionFunctionTable> __nullable [])ts withBufferRange:(NSRange)r {
    for (NSUInteger k = 0; k < r.length; k++) [self setFragmentIntersectionFunctionTable:ts[k] atBufferIndex:r.location + k];
}
@end
extern NSData *nvmtl_build_render_pso_blob_for_archive(id dev, MTLRenderPipelineDescriptor *d, uint8_t out_key[32], NSError **err);
extern NSData *nvmtl_build_compute_pso_blob_for_archive(id dev, MTLComputePipelineDescriptor *d, uint8_t out_key[32], NSError **err);

@interface NVMTLBinaryArchive : NSObject <MTLBinaryArchive> {
@public
    nvmtl_fsc_archive_t *_arc;
    NSMutableSet<NSString *> *_keys;
    NSString *_label;
    NSUInteger _options;
}
@end

static NSString *nvmtl_hex_of_key32(const uint8_t k[32]) {
    char hex[65];
    for (int i = 0; i < 32; i++) snprintf(hex + 2 * i, 3, "%02x", k[i]);
    return [NSString stringWithUTF8String:hex];
}

static uint64_t nvmtl_fnv64(const char *s) {
    uint64_t h = 1469598103934665603ull;
    for (; s && *s; s++) { h ^= (uint8_t)*s; h *= 1099511628211ull; }
    return h;
}
static NSString *nvmtl_fn_key(id<MTLFunction> f) {
    if (![(id)f isKindOfClass:[NVMTLFunction class]]) return nil;
    NVMTLFunction *fn = (NVMTLFunction *)f;
    uint8_t sk[32];
    if (nvmtl_fn_stage_key(fn, sk)) return [NSString stringWithFormat:@"%@#%@", fn->_fname, nvmtl_hex_of_key32(sk)];
    NSData *fc = fn->_fc.count ? [NSJSONSerialization dataWithJSONObject:fn->_fc options:NSJSONWritingSortedKeys error:NULL] : nil;
    NSString *fcs = fc ? [[NSString alloc] initWithData:fc encoding:NSUTF8StringEncoding] : @"";
    return [NSString stringWithFormat:@"%@#%016llx#%016llx", fn->_fname, nvmtl_fnv64(fn->_air.UTF8String), nvmtl_fnv64(fcs.UTF8String)];
}
NSString *nvmtl_archive_key_compute(id<MTLFunction> f) {
    NSString *k = nvmtl_fn_key(f); return k ? [@"compute:" stringByAppendingString:k] : nil;
}
NSString *nvmtl_archive_key_render(MTLRenderPipelineDescriptor *d) {
    NSString *v = nvmtl_fn_key(d.vertexFunction), *f = d.fragmentFunction ? nvmtl_fn_key(d.fragmentFunction) : @"no-fragment";
    return (v && f) ? [NSString stringWithFormat:@"render:%@|%@", v, f] : nil;
}

NSString *nvmtl_archive_function_key(id<MTLFunction> f) {
    uint8_t k[32];
    if (![(id)f isKindOfClass:[NVMTLFunction class]] || !nvmtl_fn_stage_key((NVMTLFunction *)f, k)) return nil;
    return [@"function " stringByAppendingString:nvmtl_hex_of_key32(k)];
}
// Every node once, in the order it is reached; a repeated one by its number.
static void nvmtl_stitch_node_key(id node, NSMapTable *seen, NSMutableString *out) {
    if (!node) { [out appendString:@"-"]; return; }
    NSNumber *n = [seen objectForKey:node];
    if (n) { [out appendFormat:@"#%@", n]; return; }
    [seen setObject:@(seen.count) forKey:node];
    [out appendFormat:@"(%s", object_getClassName(node)];
    if ([node respondsToSelector:@selector(name)]) [out appendFormat:@" %@", [node name]];
    if ([node respondsToSelector:@selector(argumentIndex)]) [out appendFormat:@" %lu", (unsigned long)[(MTLFunctionStitchingInputNode *)node argumentIndex]];
    if ([node respondsToSelector:@selector(arguments)]) for (id a in [(MTLFunctionStitchingFunctionNode *)node arguments]) nvmtl_stitch_node_key(a, seen, out);
    if ([node respondsToSelector:@selector(controlDependencies)]) { [out appendString:@" after "]; for (id a in [(MTLFunctionStitchingFunctionNode *)node controlDependencies]) nvmtl_stitch_node_key(a, seen, out); }
    [out appendString:@")"];
}
NSString *nvmtl_archive_stitched_key(MTLStitchedLibraryDescriptor *d) {
    NSMutableString *k = [NSMutableString stringWithString:@"stitched"];
    for (id<MTLFunction> f in d.functions) {
        NSString *fk = nvmtl_archive_function_key(f); if (!fk) return nil;
        [k appendFormat:@" %@ %@", f.name, fk];
    }
    for (MTLFunctionStitchingGraph *g in d.functionGraphs) {
        NSMapTable *seen = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:0];
        [k appendFormat:@" graph %@", g.functionName];
        for (id n in g.nodes) nvmtl_stitch_node_key(n, seen, k);
        [k appendString:@" out "]; nvmtl_stitch_node_key(g.outputNode, seen, k);
        for (id a in g.attributes) [k appendFormat:@" %s", object_getClassName(a)];
    }
    return k;
}
static NSString *nvmtl_archive_mesh_key(MTLMeshRenderPipelineDescriptor *d) {
    NSMutableString *k = [NSMutableString stringWithString:@"mesh"];
    for (id f in @[d.objectFunction ?: (id)NSNull.null, d.meshFunction ?: (id)NSNull.null, d.fragmentFunction ?: (id)NSNull.null]) {
        NSString *fk = f == (id)NSNull.null ? @"-" : nvmtl_archive_function_key(f); if (!fk) return nil;
        [k appendFormat:@" %@", fk];
    }
    for (MTLLinkedFunctions *lf in @[d.objectLinkedFunctions ?: (id)NSNull.null, d.meshLinkedFunctions ?: (id)NSNull.null, d.fragmentLinkedFunctions ?: (id)NSNull.null]) {
        [k appendString:@" with"];
        for (id<MTLFunction> f in lf == (id)NSNull.null ? nil : nvmtl_linked_all_table_fns(lf)) {
            NSString *fk = nvmtl_archive_function_key(f); if (!fk) return nil;
            [k appendFormat:@" %@", fk];
        }
    }
    [k appendFormat:@" s%lu d%lu t%lu r%d a%d,%d v%lu g%lu", (unsigned long)d.rasterSampleCount, (unsigned long)d.depthAttachmentPixelFormat, (unsigned long)d.stencilAttachmentPixelFormat,
        d.rasterizationEnabled, d.alphaToCoverageEnabled, d.alphaToOneEnabled, (unsigned long)d.maxVertexAmplificationCount, (unsigned long)d.maxTotalThreadgroupsPerMeshGrid];
    if (nvmtl_samples_off(d)) [k appendFormat:@" m%x", nvmtl_samples_off(d)];
    for (NSUInteger i = 0; i < 8; i++) {
        MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[i];
        if (c.pixelFormat == MTLPixelFormatInvalid) continue;
        [k appendFormat:@" c%lu:%lu,%lu,%d,%lu,%lu,%lu,%lu,%lu,%lu", (unsigned long)i, (unsigned long)c.pixelFormat, (unsigned long)c.writeMask, c.blendingEnabled,
            (unsigned long)c.sourceRGBBlendFactor, (unsigned long)c.destinationRGBBlendFactor, (unsigned long)c.rgbBlendOperation,
            (unsigned long)c.sourceAlphaBlendFactor, (unsigned long)c.destinationAlphaBlendFactor, (unsigned long)c.alphaBlendOperation];
    }
    return k;
}
@implementation NVMTLBinaryArchive
- (void)dealloc {
    if (_arc) { nvmtl_fsc_archive_destroy(_arc); _arc = NULL; }
}
- (id<MTLDevice>)device { return (id<MTLDevice>)gNVMTLMainDevice; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (NSUInteger)options { return _options; }
- (NSArray *)keys {
    @synchronized (self) {
        if (_arc) {
            size_t cnt = nvmtl_fsc_archive_count(_arc);
            if (!cnt) return @[];
            uint8_t (*ks)[32] = calloc(cnt, 32);
            if (!ks) return @[];
            size_t got = nvmtl_fsc_archive_copy_keys(_arc, NVMTL_FSC_REC_ANY, ks, cnt);
            NSMutableArray *arr = [NSMutableArray arrayWithCapacity:got];
            for (size_t i = 0; i < got && i < cnt; i++) [arr addObject:nvmtl_hex_of_key32(ks[i])];
            free(ks);
            return arr;
        }
        return _keys ? [_keys.allObjects sortedArrayUsingSelector:@selector(compare:)] : @[];
    }
}
- (NSArray *)archiveFunctionIds { return [self keys]; }
- (BOOL)nvmtlEnsureArc {
    if (!_arc) {
        uint8_t vk[32];
        nvmtl_fsc_version_key(vk);
        _arc = nvmtl_fsc_archive_create(vk);
    }
    return _arc != NULL;
}
- (BOOL)nvmtlList:(NSString *)key what:(const char *)what error:(NSError **)err {
    if (!key || !nvmtl_fscache_active()) return [self nvmtlAdd:key what:what error:err];
    uint8_t k[32]; const uint32_t listed = 1;
    CC_SHA256(key.UTF8String, (CC_LONG)strlen(key.UTF8String), k);
    @synchronized (self) {
        if ([self nvmtlEnsureArc] && nvmtl_fsc_archive_put(_arc, NVMTL_FSC_REC_ARCHIVE_META, k, &listed, sizeof listed) == NVMTL_FSC_OK)
            return [self nvmtlAdd:key what:what error:err];
    }
    if (err) *err = nvmtl_b41_err([NSString stringWithFormat:@"binary archive: %s could not be recorded", what]);
    return NO;
}
- (BOOL)nvmtlAdd:(NSString *)key what:(const char *)what error:(NSError **)err {
    if (!key) { if (err) *err = nvmtl_b41_err([NSString stringWithFormat:@"binary archive: %s names a function this driver did not make - not added", what]); return NO; }
    @synchronized (self) { [_keys addObject:key]; }
    nvlog("binary archive %p: added %s", self, key.UTF8String);
    return YES;
}
static BOOL nvmtl_archive_fetch_raw(NSArray *archives, uint32_t rec_type, const uint8_t key[32], NSData **outData) {
    if (outData) *outData = nil;
    if (!archives.count || !key) return NO;
    for (id obj in archives) {
        if (![obj isKindOfClass:[NVMTLBinaryArchive class]]) continue;
        NVMTLBinaryArchive *a = (NVMTLBinaryArchive *)obj;
        @synchronized (a) {
            if (!a->_arc) continue;
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_archive_get(a->_arc, rec_type, key, &sl)) {
                if (outData && sl.size) *outData = [NSData dataWithBytes:sl.data length:sl.size];
                nvmtl_fsc_release(&sl);
                return (outData == nil) || (*outData != nil);
            }
        }
    }
    return NO;
}

static void nvmtl_archive_bundle_refl(nvmtl_fsc_archive_t *arc, id<MTLFunction> f) {
    if (!arc || ![(id)f isKindOfClass:[NVMTLFunction class]]) return;
    NVMTLFunction *fn = (NVMTLFunction *)f;
    if (!fn->_stage.length) return;
    char e[128] = {0};
    NSData *rj = nvmtl_reflect_cached_by_fn(fn, e, sizeof e);
    if (rj.length) {
        uint8_t rkey[32];
        nvmtl_make_refl_fsc_key(fn, rkey);
        (void)nvmtl_fsc_archive_put(arc, NVMTL_FSC_REC_STAGE_COMPILED, rkey, rj.bytes, rj.length);
    }
    NSDictionary *anm = nvmtl_air_names(fn);
    if (anm) {
        uint8_t sk[32];
        if (nvmtl_fn_stage_key(fn, sk)) {
            uint8_t anmKey[32];
            CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
            static const char tag[4] = {'A','N','M','2'};
            CC_SHA256_Update(&ctx, tag, 4); CC_SHA256_Update(&ctx, sk, 32);
            CC_SHA256_Final(anmKey, &ctx);
            NSData *pd = nvmtl_encode_air_names(anm);
            if (pd.length) (void)nvmtl_fsc_archive_put(arc, NVMTL_FSC_REC_LIB_INDEX, anmKey, pd.bytes, pd.length);
        }
    }
}

void nvmtl_archive_seed_refl(NSArray *archives, NVMTLFunction *fn) {
    if (!archives.count || !fn || !fn->_stage.length) return;
    nvmtl_fsc_t *fsc = nvmtl_fsc_global();
    uint8_t rkey[32];
    nvmtl_make_refl_fsc_key(fn, rkey);
    NSData *rj = nil;
    if (nvmtl_archive_fetch_raw(archives, NVMTL_FSC_REC_STAGE_COMPILED, rkey, &rj) && rj.length) {
        if (fsc) (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_STAGE_COMPILED, rkey, rj.bytes, rj.length, NVMTL_FSC_PUT_ASYNC);
        @synchronized (fn) {
            if (!fn->_refl) {
                NSDictionary *refl = [NSJSONSerialization JSONObjectWithData:rj options:0 error:NULL];
                if ([refl isKindOfClass:[NSDictionary class]] && refl.count) fn->_refl = refl;
            }
        }
    }
    uint8_t sk[32];
    if (nvmtl_fn_stage_key(fn, sk)) {
        uint8_t anmKey[32];
        CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
        static const char tag[4] = {'A','N','M','2'};
        CC_SHA256_Update(&ctx, tag, 4); CC_SHA256_Update(&ctx, sk, 32);
        CC_SHA256_Final(anmKey, &ctx);
        NSData *aj = nil;
        if (nvmtl_archive_fetch_raw(archives, NVMTL_FSC_REC_LIB_INDEX, anmKey, &aj) && aj.length) {
            if (fsc) (void)nvmtl_fsc_put(fsc, NVMTL_FSC_REC_LIB_INDEX, anmKey, aj.bytes, aj.length, NVMTL_FSC_PUT_ASYNC);
            @synchronized (fn) {
                if (!fn->_airNames) {
                    NSDictionary *decoded = nvmtl_decode_air_names(aj);
                    if (decoded) fn->_airNames = decoded;
                }
            }
        }
    }
}

- (BOOL)addComputePipelineFunctionsWithDescriptor:(MTLComputePipelineDescriptor *)d options:(NSUInteger)opts error:(NSError **)err {
    (void)opts;
    if (!d || !d.computeFunction) {
        if (err) *err = nvmtl_b41_err(@"binary archive: addComputePipelineFunctions missing computeFunction");
        return NO;
    }
    if (nvmtl_fscache_active()) {
        uint8_t pkey[32];
        NSData *blob = nvmtl_build_compute_pso_blob_for_archive(gNVMTLMainDevice, d, pkey, err);
        if (!blob) return NO;
        if (!blob.length) return [self nvmtlList:nvmtl_hex_of_key32(pkey) what:"addComputePipelineFunctions" error:err];
        @synchronized (self) {
            if (![self nvmtlEnsureArc]) { if (err) *err = nvmtl_b41_err(@"binary archive: OOM"); return NO; }
            if (nvmtl_fsc_archive_put(_arc, NVMTL_FSC_REC_PSO_BINARY, pkey, blob.bytes, blob.length) != NVMTL_FSC_OK) {
                if (err) *err = nvmtl_b41_err(@"binary archive: archive_put failed");
                return NO;
            }
            /* Also bundle post-lowered compute SPIR-V (CSP1) so standalone archive replay in a fresh process
               with an empty fscache can still specialize arbitrary threadgroup sizes with 0 libLLVM/libxlate! */
            if ([(id)d.computeFunction isKindOfClass:[NVMTLFunction class]]) {
                uint8_t sk[32];
                if (nvmtl_fn_stage_key((NVMTLFunction *)d.computeFunction, sk) && nvmtl_fsc_global()) {
                    uint8_t csk[32];
                    CC_SHA256_CTX sctx; CC_SHA256_Init(&sctx);
                    static const char stag[4] = {'C','S','P','1'};
                    CC_SHA256_Update(&sctx, stag, 4); CC_SHA256_Update(&sctx, sk, 32);
                    CC_SHA256_Final(csk, &sctx);
                    nvmtl_fsc_slice_t csl = {0};
                    if (nvmtl_fsc_get(nvmtl_fsc_global(), NVMTL_FSC_REC_STAGE_COMPILED, csk, &csl)) {
                        (void)nvmtl_fsc_archive_put(_arc, NVMTL_FSC_REC_STAGE_COMPILED, csk, csl.data, csl.size);
                        nvmtl_fsc_release(&csl);
                    }
                }
            }
            nvmtl_archive_bundle_refl(_arc, d.computeFunction);
            NSString *legacyKey = nvmtl_archive_key_compute(d.computeFunction);
            if (legacyKey) [_keys addObject:legacyKey];
        }
        nvlog("binary archive %p: stored real compute PSO binary (%lu B)", self, (unsigned long)blob.length);
        return YES;
    }
    return [self nvmtlAdd:nvmtl_archive_key_compute(d.computeFunction) what:"addComputePipelineFunctions" error:err];
}
- (BOOL)addComputePipelineFunctionsWithDescriptor:(MTLComputePipelineDescriptor *)d error:(NSError **)err {
    return [self addComputePipelineFunctionsWithDescriptor:d options:0 error:err];
}
- (BOOL)storeComputePipelineDescriptor:(MTLComputePipelineDescriptor *)d {
    return [self addComputePipelineFunctionsWithDescriptor:d options:0 error:NULL];
}
- (BOOL)addRenderPipelineFunctionsWithDescriptor:(MTLRenderPipelineDescriptor *)d options:(NSUInteger)opts error:(NSError **)err {
    (void)opts;
    if (!d || !d.vertexFunction) {
        if (err) *err = nvmtl_b41_err(@"binary archive: addRenderPipelineFunctions missing vertexFunction");
        return NO;
    }
    if (nvmtl_fscache_active()) {
        uint8_t pkey[32];
        NSData *blob = nvmtl_build_render_pso_blob_for_archive(gNVMTLMainDevice, d, pkey, err);
        if (!blob) return NO;
        if (!blob.length) return [self nvmtlList:nvmtl_hex_of_key32(pkey) what:"addRenderPipelineFunctions" error:err];
        @synchronized (self) {
            if (![self nvmtlEnsureArc]) { if (err) *err = nvmtl_b41_err(@"binary archive: OOM"); return NO; }
            if (nvmtl_fsc_archive_put(_arc, NVMTL_FSC_REC_PSO_BINARY, pkey, blob.bytes, blob.length) != NVMTL_FSC_OK) {
                if (err) *err = nvmtl_b41_err(@"binary archive: archive_put failed");
                return NO;
            }
            nvmtl_archive_bundle_refl(_arc, d.vertexFunction);
            if (d.fragmentFunction) nvmtl_archive_bundle_refl(_arc, d.fragmentFunction);
            NSString *legacyKey = nvmtl_archive_key_render(d);
            if (legacyKey) [_keys addObject:legacyKey];
        }
        nvlog("binary archive %p: stored real render PSO binary (%lu B)", self, (unsigned long)blob.length);
        return YES;
    }
    return [self nvmtlAdd:nvmtl_archive_key_render(d) what:"addRenderPipelineFunctions" error:err];
}
- (BOOL)addRenderPipelineFunctionsWithDescriptor:(MTLRenderPipelineDescriptor *)d error:(NSError **)err {
    return [self addRenderPipelineFunctionsWithDescriptor:d options:0 error:err];
}
- (BOOL)storeRenderPipelineDescriptor:(MTLRenderPipelineDescriptor *)d {
    return [self addRenderPipelineFunctionsWithDescriptor:d options:0 error:NULL];
}
- (BOOL)addTileRenderPipelineFunctionsWithDescriptor:(MTLTileRenderPipelineDescriptor *)d options:(NSUInteger)opts error:(NSError **)err {
    (void)d; (void)opts;
    if (err) *err = nvmtl_b41_err(@"binary archive: tile render pipelines are not implemented by this driver - not added");
    return NO;
}
- (BOOL)addTileRenderPipelineFunctionsWithDescriptor:(MTLTileRenderPipelineDescriptor *)d error:(NSError **)err {
    return [self addTileRenderPipelineFunctionsWithDescriptor:d options:0 error:err];
}
- (BOOL)addMeshRenderPipelineFunctionsWithDescriptor:(MTLMeshRenderPipelineDescriptor *)d options:(NSUInteger)opts error:(NSError **)err {
    (void)opts;
    if (!d) { if (err) *err = nvmtl_b41_err(@"binary archive: addMeshRenderPipelineFunctions without a descriptor"); return NO; }
    if (![gNVMTLMainDevice newRenderPipelineStateWithMeshDescriptor:d options:MTLPipelineOptionNone reflection:nil error:err]) return NO;
    return [self nvmtlList:nvmtl_archive_mesh_key(d) what:"addMeshRenderPipelineFunctions" error:err];
}
- (BOOL)addMeshRenderPipelineFunctionsWithDescriptor:(MTLMeshRenderPipelineDescriptor *)d error:(NSError **)err {
    return [self addMeshRenderPipelineFunctionsWithDescriptor:d options:0 error:err];
}
- (BOOL)storeMeshRenderPipelineDescriptor:(MTLMeshRenderPipelineDescriptor *)d { return [self addMeshRenderPipelineFunctionsWithDescriptor:d options:0 error:NULL]; }
- (BOOL)storeTileRenderPipelineDescriptor:(MTLTileRenderPipelineDescriptor *)d { return [self addTileRenderPipelineFunctionsWithDescriptor:d options:0 error:NULL]; }
// Apple's stitcher keeps libraries under a key of its own. Ours are listed by addLibraryWithDescriptor:, so it finds none here.
- (id<MTLLibrary>)newStitchedLibraryWithKey:(const void *)key descriptors:(const void *)d { return nil; }
- (void)addStitchedLibraryWithKey:(const void *)key descriptors:(const void *)d inputFunctions:(id)f library:(id)l {}
- (BOOL)addLibraryWithDescriptor:(MTLStitchedLibraryDescriptor *)d error:(NSError **)err {
    MTLStitchedLibraryDescriptor *plain = [d copy];
    if (!plain) { if (err) *err = nvmtl_b41_err(@"binary archive: addLibraryWithDescriptor without a descriptor"); return NO; }
    if ([plain respondsToSelector:@selector(setBinaryArchives:)]) { plain.binaryArchives = @[]; plain.options = MTLStitchedLibraryOptionNone; }
    if (![gNVMTLMainDevice newLibraryWithStitchedDescriptor:plain error:err]) return NO;
    return [self nvmtlList:nvmtl_archive_stitched_key(plain) what:"addLibraryWithDescriptor" error:err];
}
- (BOOL)addFunctionWithDescriptor:(MTLFunctionDescriptor *)d library:(id<MTLLibrary>)lib error:(NSError **)err {
    if (!d || !d.name.length) {
        if (err) *err = nvmtl_b41_err(@"binary archive: addFunctionWithDescriptor missing name");
        return NO;
    }
    NSString *listed = nil;
    if ([(id)lib isKindOfClass:[NVMTLLibrary class]]) {
        NSError *fe = nil;
        MTLFunctionDescriptor *plain = [d copy];
        plain.binaryArchives = nil; plain.options &= ~(MTLFunctionOptions)(1u << 2);
        id<MTLFunction> fn = [lib newFunctionWithDescriptor:plain error:&fe];
        if (!fn) { if (err) *err = fe; return NO; }
        listed = nvmtl_archive_function_key(fn);
        if (nvmtl_fscache_active() && [fn isKindOfClass:[NVMTLFunction class]]) {
            NVMTLFunction *nf = (NVMTLFunction *)fn;
            if (nvmtl_fn_ensure_spirv(nf, &fe) && nf->_spirv.length) {
                uint8_t sk[32];
                if (nvmtl_fn_stage_key(nf, sk)) {
                    @synchronized (self) {
                        if ([self nvmtlEnsureArc])
                            (void)nvmtl_fsc_archive_put(_arc, NVMTL_FSC_REC_STAGE_COMPILED, sk, nf->_spirv.bytes, nf->_spirv.length);
                    }
                }
            }
        }
    }
    return [self nvmtlList:listed what:"addFunctionWithDescriptor" error:err];
}
- (BOOL)serializeToURL:(NSURL *)url options:(NSUInteger)opts error:(NSError **)err {
    (void)opts;
    if (!url || !url.path.length) {
        if (err) *err = nvmtl_b41_err(@"binary archive serializeToURL: invalid URL");
        return NO;
    }
    if (nvmtl_fscache_active()) {
        @synchronized (self) {
            if (![self nvmtlEnsureArc]) { if (err) *err = nvmtl_b41_err(@"binary archive: OOM"); return NO; }
            int rc = nvmtl_fsc_archive_save_file(_arc, url.fileSystemRepresentation);
            if (rc == NVMTL_FSC_OK) {
                nvlog("binary archive %p: serialized %zu binary record(s) to %s",
                      self, nvmtl_fsc_archive_count(_arc), url.path.UTF8String);
                return YES;
            }
            if (err) *err = nvmtl_b41_err([NSString stringWithFormat:@"binary archive serializeToURL: %@ failed (%d)", url.path, rc]);
            return NO;
        }
    }
    NSArray *keys; @synchronized (self) { keys = [_keys.allObjects sortedArrayUsingSelector:@selector(compare:)]; }
    NSError *pe = nil;
    NSData *pl = [NSPropertyListSerialization dataWithPropertyList:@{@"format": @"NVMTLBinaryArchive", @"version": @1, @"keys": keys}
                                                            format:NSPropertyListBinaryFormat_v1_0 options:0 error:&pe];
    if (pl && [pl writeToURL:url options:NSDataWritingAtomic error:&pe]) { nvlog("binary archive %p: serialized %lu key(s) to %s", self, (unsigned long)keys.count, url.path.UTF8String); return YES; }
    if (err) *err = nvmtl_b41_err([NSString stringWithFormat:@"binary archive serializeToURL: %@ - %@", url.path, pe.localizedDescription ?: @"?"]);
    return NO;
}
- (BOOL)serializeToURL:(NSURL *)url error:(NSError **)err {
    return [self serializeToURL:url options:0 error:err];
}
@end

id nvmtl_new_binary_archive(MTLBinaryArchiveDescriptor *d, NSError **err) {
    if (err) *err = nil;
    NVMTLBinaryArchive *a = [NVMTLBinaryArchive new];
    a->_keys = [NSMutableSet new];
    if ([d respondsToSelector:@selector(options)])
        a->_options = ((NSUInteger (*)(id, SEL))objc_msgSend)(d, @selector(options));
    uint8_t vk[32];
    nvmtl_fsc_version_key(vk);
    if (d.url) {
        const char *path = d.url.fileSystemRepresentation;
        if (!path || !*path) {
            if (err) *err = [NSError errorWithDomain:MTLBinaryArchiveDomain code:MTLBinaryArchiveErrorInvalidFile
                                            userInfo:@{NSLocalizedDescriptionKey: @"newBinaryArchiveWithDescriptor: invalid URL"}];
            return nil;
        }
        /* Allow non-existent URL to create a fresh empty writable archive; reject existing foreign/incompatible archives in O(1)! */
        struct stat st;
        if (stat(path, &st) != 0) {
            if (errno == ENOENT) {
                if (nvmtl_fscache_active() && !a->_arc) a->_arc = nvmtl_fsc_archive_create(vk);
                return a;
            }
            if (err) *err = [NSError errorWithDomain:MTLBinaryArchiveDomain code:MTLBinaryArchiveErrorInvalidFile
                                            userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"newBinaryArchiveWithDescriptor: cannot read %@", d.url.path ?: d.url.absoluteString]}];
            return nil;
        }
        /* O(1) 64-byte header probe: rejects 104.7 MB Apple AGX ubershader_archive_bin.metallib without reading file into RAM! */
        nvmtl_fsc_probe_info_t pi;
        int prc = nvmtl_fsc_archive_probe_file(path, vk, &pi);
        if (prc == NVMTL_FSC_OK && pi.is_nvmtl_archive && pi.version_matches) {
            int oerr = 0;
            a->_arc = nvmtl_fsc_archive_open_file(path, vk, 0, &oerr);
            nvlog("newBinaryArchiveWithDescriptor: mmap opened NVMTL archive %s (%zu records)",
                  path, a->_arc ? nvmtl_fsc_archive_count(a->_arc) : 0);
            return a;
        }
        if (!nvmtl_fscache_active() && pi.file_size > 0 && pi.file_size < (16u << 20)) {
            NSData *data = [NSData dataWithContentsOfURL:d.url options:NSDataReadingMappedIfSafe error:NULL];
            NSDictionary *pl = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
            if ([pl isKindOfClass:[NSDictionary class]] && [pl[@"format"] isEqual:@"NVMTLBinaryArchive"] && [pl[@"keys"] isKindOfClass:[NSArray class]]) {
                for (id k in pl[@"keys"]) if ([k isKindOfClass:[NSString class]]) [a->_keys addObject:k];
                return a;
            }
        }
        nvlog("newBinaryArchiveWithDescriptor: %s is foreign/incompatible (%llu B, magic=0x%08x, prc=%d) - rejected in O(1) (0 heap bloat)",
              path, (unsigned long long)pi.file_size, pi.magic, prc);
        if (err) *err = [NSError errorWithDomain:MTLBinaryArchiveDomain code:MTLBinaryArchiveErrorInvalidFile
                                        userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Binary archive %@ is incompatible with this device", d.url.path ?: d.url.absoluteString]}];
        return nil;
    }
    if (nvmtl_fscache_active() && !a->_arc) a->_arc = nvmtl_fsc_archive_create(vk);
    return a;
}

BOOL nvmtl_archive_fetch_pso_binary(NSArray *archives, const uint8_t key[32], NSData **outBlob) {
    if (outBlob) *outBlob = nil;
    if (!archives.count || !key) return NO;
    for (id obj in archives) {
        if (![obj isKindOfClass:[NVMTLBinaryArchive class]]) continue;
        NVMTLBinaryArchive *a = (NVMTLBinaryArchive *)obj;
        @synchronized (a) {
            if (!a->_arc) continue;
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_archive_get(a->_arc, NVMTL_FSC_REC_PSO_BINARY, key, &sl)) {
                if (outBlob && sl.size) *outBlob = [NSData dataWithBytes:sl.data length:sl.size];
                nvmtl_fsc_release(&sl);
                return YES;
            }
        }
    }
    return NO;
}

BOOL nvmtl_archive_fetch_function_spv(NSArray *archives, const uint8_t key[32], NSData **outSpv) {
    if (outSpv) *outSpv = nil;
    if (!archives.count || !key) return NO;
    for (id obj in archives) {
        if (![obj isKindOfClass:[NVMTLBinaryArchive class]]) continue;
        NVMTLBinaryArchive *a = (NVMTLBinaryArchive *)obj;
        @synchronized (a) {
            if (!a->_arc) continue;
            nvmtl_fsc_slice_t sl = {0};
            if (nvmtl_fsc_archive_get(a->_arc, NVMTL_FSC_REC_STAGE_COMPILED, key, &sl)) {
                if (outSpv && sl.size >= 20 && *(const uint32_t *)sl.data == 0x07230203u)
                    *outSpv = [NSData dataWithBytes:sl.data length:sl.size];
                nvmtl_fsc_release(&sl);
                return (outSpv == nil) || (*outSpv != nil);
            }
        }
    }
    return NO;
}

BOOL nvmtl_archive_lists(NSArray *archives, NSString *key) {
    if (!key) return NO;
    for (id a in archives) if ([a isKindOfClass:[NVMTLBinaryArchive class]]) @synchronized (a) { if ([((NVMTLBinaryArchive *)a)->_keys containsObject:key]) return YES; }
    uint8_t k[32]; CC_SHA256(key.UTF8String, (CC_LONG)strlen(key.UTF8String), k);
    return nvmtl_archive_fetch_raw(archives, NVMTL_FSC_REC_ARCHIVE_META, k, NULL);
}
NSError *nvmtl_archive_miss_error(NSString *what) {
    return [NSError errorWithDomain:MTLBinaryArchiveDomain code:MTLBinaryArchiveErrorCompilationFailure
        userInfo:@{ NSLocalizedDescriptionKey: [what stringByAppendingString:@" is not in the binary archives, and compiling it was ruled out (FailOnBinaryArchiveMiss)"] }];
}

NSString *nvmtl_archive_refusal(NSArray *archives, NSString *key) {
    if (!archives.count) return nil;
    for (id a in archives)
        if (![a isKindOfClass:[NVMTLBinaryArchive class]]) {
            nvlog("binary archive: fail-on-miss against a foreign %s - NOT enforced", NSStringFromClass([a class]).UTF8String);
            return nil;
        }
    if (!key) return nil;
    for (NVMTLBinaryArchive *a in archives) { @synchronized (a) { if ([a->_keys containsObject:key]) return nil; } }
    return [NSString stringWithFormat:@"Unable to find %@ in binary archives (MTLPipelineOptionFailOnBinaryArchiveMiss, %lu archive(s) searched)",
            key, (unsigned long)archives.count];
}

#pragma mark - batch 42a: mesh shaders (compute emulation - NVK has no VK_EXT_mesh_shader)
@interface NVMTLMeshPayloadArgument : NVMTLArgument <MTLObjectPayloadBinding> @end
@implementation NVMTLMeshPayloadArgument
- (NSUInteger)objectPayloadAlignment { return _bufAlign; }
- (NSUInteger)objectPayloadDataSize { return _bufSize; }
@end
@interface NVMTLMeshThreadgroupArgument : NVMTLArgument <MTLThreadgroupBinding> @end
@implementation NVMTLMeshThreadgroupArgument
- (NSUInteger)threadgroupMemoryAlignment { return _bufAlign; }
- (NSUInteger)threadgroupMemoryDataSize { return _bufSize; }
@end
static NSArray *nvmtl_lowered_stage_arguments(NVMTLComputePipelineState *kp, NVMTLFunction *stageFn, BOOL payload) {
    if (!kp || !kp->_function || !stageFn) return @[];
    NSDictionary *names = nvmtl_air_names(stageFn);
    NSMutableArray *out = [NSMutableArray new];
    for (NVMTLArgument *shared in nvmtl_arguments_for_function(kp->_function)) {
        // Pipelines with the same kernel share these objects, and each stage names its arguments itself.
        NVMTLArgument *a = [[shared class] new];
        a->_name = shared->_name; a->_type = shared->_type; a->_access = shared->_access; a->_index = shared->_index; a->_active = shared->_active;
        a->_arrayLength = shared->_arrayLength; a->_bufAlign = shared->_bufAlign; a->_bufSize = shared->_bufSize; a->_bufDataType = shared->_bufDataType;
        a->_bufStruct = shared->_bufStruct; a->_bufPtr = shared->_bufPtr; a->_texType = shared->_texType; a->_texDataType = shared->_texDataType; a->_depth = shared->_depth;
        if (a->_type == MTLArgumentTypeBuffer && ((payload && a->_index == 29) || a->_index == 30)) continue;
        NSString *k = [NSString stringWithFormat:@"%@:%lu", a->_type == MTLArgumentTypeBuffer ? @"buffer" : a->_type == MTLArgumentTypeTexture ? @"texture" : @"sampler", (unsigned long)a->_index];
        NSString *n = names[@"args"][k]; if ([n isKindOfClass:[NSString class]]) a->_name = n;
        [out addObject:a];
    }
    for (NSString *line in names[@"meshArgs"]) {
        BOOL isPayload = [line containsString:@"!\"air.payload\""];
        NSInteger index = isPayload ? 0 : nvmtl_air_i32_after(line, @"air.location_index");
        if (index < 0) continue;
        NVMTLArgument *a = isPayload ? (NVMTLArgument *)[NVMTLMeshPayloadArgument new] : [NVMTLMeshThreadgroupArgument new];
        a->_type = isPayload ? (MTLArgumentType)MTLBindingTypeObjectPayload : MTLArgumentTypeThreadgroupMemory;
        a->_index = index;
        a->_name = nvmtl_air_quoted_after(line, @"air.arg_name", 0) ?: @"";
        a->_bufSize = MAX(0, nvmtl_air_i32_after(line, @"air.arg_type_size"));
        a->_bufAlign = MAX(1, nvmtl_air_i32_after(line, @"air.arg_type_align_size"));
        a->_active = ![line containsString:@"!\"air.arg_unused\""];
        a->_access = isPayload && [stageFn->_stage isEqual:@"mesh"] ? MTLBindingAccessReadOnly : MTLBindingAccessReadWrite;
        [out addObject:a];
    }
    return out;
}
@interface NVMTLMeshInfo : NSObject { @public NVMTLComputePipelineState *_k, *_o, *_ki; NVMTLRenderPipelineState *_psi;
    uint32_t _lay[10], _layi[10], _cap, _capi; NSString *_name, *_indWhy;
    NSUInteger _tgMesh, _tgObj, _gridAsk;
    MTLSize _requiredMesh, _requiredObject;
    MTLRenderPipelineReflection *_reflection;
} @end
@implementation NVMTLMeshInfo @end
static char kNVMTLMeshInfo;
static NSUInteger nvmtl_mesh_stage_max(NVMTLMeshInfo *_Nonnull mi, NVMTLComputePipelineState *_Nullable k, NSUInteger rec, const char *_Nonnull stage) {
    if (rec) return rec;
    if (k) return [k maxTotalThreadsPerThreadgroup];
    uint32_t inv = 0; nvmtl_vk_limits(NULL, NULL, NULL, &inv, NULL);
    NSUInteger v = inv ?: nvmtl_compute_maxt();
    nvlog("mesh pipeline \"%s\": the %s stage's lowered kernel is out of reach - its limit answers the device's %lu", mi->_name.UTF8String, stage, (unsigned long)v);
    return v;
}
@implementation NVMTLRenderPipelineState (AppsPSOMesh)
- (MTLSize)requiredThreadsPerObjectThreadgroup {
    NVMTLMeshInfo *mi = objc_getAssociatedObject(self, &kNVMTLMeshInfo);
    return mi ? mi->_requiredObject : MTLSizeMake(0, 0, 0);
}
- (MTLSize)requiredThreadsPerMeshThreadgroup {
    NVMTLMeshInfo *mi = objc_getAssociatedObject(self, &kNVMTLMeshInfo);
    return mi ? mi->_requiredMesh : MTLSizeMake(0, 0, 0);
}
- (MTLRenderPipelineReflection *)reflection {
    NVMTLMeshInfo *mi = objc_getAssociatedObject(self, &kNVMTLMeshInfo);
    return mi ? mi->_reflection : nil;
}
- (NSUInteger)objectThreadExecutionWidth { NVMTLMeshInfo *mi = objc_getAssociatedObject(self, &kNVMTLMeshInfo);
    return mi && mi->_o ? [mi->_o threadExecutionWidth] : [self threadExecutionWidth]; }
- (NSUInteger)meshThreadExecutionWidth { NVMTLMeshInfo *mi = objc_getAssociatedObject(self, &kNVMTLMeshInfo);
    return mi && mi->_k ? [mi->_k threadExecutionWidth] : [self threadExecutionWidth]; }
- (NSUInteger)maxTotalThreadsPerObjectThreadgroup { NVMTLMeshInfo *mi = objc_getAssociatedObject(self, &kNVMTLMeshInfo);
    return mi && mi->_o ? nvmtl_mesh_stage_max(mi, mi->_o, mi->_tgObj, "object") : 0; }
- (NSUInteger)maxTotalThreadsPerMeshThreadgroup { NVMTLMeshInfo *mi = objc_getAssociatedObject(self, &kNVMTLMeshInfo);
    return mi ? nvmtl_mesh_stage_max(mi, mi->_k, mi->_tgMesh, "mesh") : 0; }
- (NSUInteger)maxTotalThreadgroupsPerMeshGrid { NVMTLMeshInfo *mi = objc_getAssociatedObject(self, &kNVMTLMeshInfo);
    return !mi ? 0 : mi->_o ? mi->_cap : (mi->_gridAsk ?: 1024); }
@end
@interface NVMTLMeshBinds : NSObject { @public NSMutableDictionary *_obj, *_mesh; } @end
@implementation NVMTLMeshBinds @end
static char kNVMTLMeshBinds, kNVMTLObjectMemory, kNVMTLMeshSamplers;

int nvmtl_mesh_primitive_id_location(NVMTLFunction *vf);
static id nvmtl_mesh_fail(NSError **err, NSString *why) {
    nvlog("mesh pipeline: %s", why.UTF8String);
    if (err) *err = [NSError errorWithDomain:@"NVMTL" code:42 userInfo:@{NSLocalizedDescriptionKey: why}];
    return nil;
}

static NSData *nvmtl_mesh_translate(NSString *ll, NSString *stage, NSString **why) {
    uint32_t idx0 = 0, sz0 = 0; const uint8_t *pay0 = NULL;
    return nvmtl_translate_with_fc(ll, stage, &idx0, &sz0, &pay0, 0, why);
}

static NSData *nvmtl_mesh_translate_fc(NSString *ll, NSString *stage, NSDictionary *fc, NSString **why) {
    size_t n = fc.count;
    if (!n) return nvmtl_mesh_translate(ll, stage, why);
    NSMutableData *st = [NSMutableData dataWithLength:n * (2 * sizeof(uint32_t) + sizeof(void *))];
    uint32_t *idx = st.mutableBytes, *sz = idx + n; const uint8_t **pay = (const uint8_t **)(sz + n);
    NSMutableArray *keep = [NSMutableArray new]; size_t k = 0;
    for (NSString *key in fc) {
        NSArray *b = fc[key];
        if (![b isKindOfClass:[NSArray class]] || !b.count) { if (why) *why = [NSString stringWithFormat:@"function constant %@ has no bytes", key]; return nil; }
        NSMutableData *d = [NSMutableData dataWithLength:b.count];
        for (NSUInteger j = 0; j < b.count; j++) ((uint8_t *)d.mutableBytes)[j] = [b[j] unsignedCharValue];
        [keep addObject:d];
        idx[k] = (uint32_t)key.integerValue; sz[k] = (uint32_t)b.count; pay[k] = d.bytes; k++;
    }
    NSData *r = nvmtl_translate_with_fc(ll, stage, idx, sz, pay, n, why);
    (void)keep;
    return r;
}

static NSString *nvmtl_mesh_text(uint8_t *p, size_t n) {
    if (!p) return nil;
    NSString *s = nvmtl_air_text_from_bytes(p, (n && p[n-1] == 0) ? n - 1 : n);
    xlate_free(p, n);
    return s;
}

@implementation NVMTLDevice (B42Mesh)
/* The SPIR-V of a lowered object or mesh kernel. Functions it calls come from privateFunctions, the only linking that Metal
 * has for mesh pipelines (feature set tables, note 6); *ll becomes the linked AIR then. */
static NSData *nvmtl_mesh_translate_linked(NSString **ll, NVMTLFunction *src, MTLLinkedFunctions *lf, NSString **why) {
    if (!lf.privateFunctions.count) return nvmtl_mesh_translate_fc(*ll, @"kernel", src->_fc, why);
    NVMTLFunction *k = [NVMTLFunction new];
    k->_air = *ll; k->_fname = src->_fname; k->_stage = @"kernel"; k->_fc = src->_fc; k->_fcv = src->_fcv; k->_lib = src->_lib;
    MTLLinkedFunctions *own = [MTLLinkedFunctions linkedFunctions]; own.privateFunctions = lf.privateFunctions;
    NSError *e = nil; NVMTLFunction *linked = (NVMTLFunction *)nvmtl_link_stage(k, own, nil, &e);
    if (!linked) { *why = e.localizedDescription ?: @"link failed"; return nil; }
    if (!linked->_spirv.length) return nvmtl_mesh_translate_fc(*ll, @"kernel", src->_fc, why);   // it calls none of them
    *ll = linked->_air; return linked->_spirv;
}
- (NVMTLRenderPipelineState *)nvmtlMeshVariant:(NVMTLFunction *)mf object:(NVMTLFunction *)of fragment:(id)ffn desc:(MTLMeshRenderPipelineDescriptor *)md
    mode:(uint32_t)mode cap:(uint32_t)cap layout:(uint32_t *)lay kernel:(NVMTLComputePipelineState **)kout object:(NVMTLComputePipelineState **)oout why:(NSString **)why {
    uint8_t *oo = NULL, *ko = NULL, *vo = NULL; size_t on = 0, kn = 0, vn = 0; char e[1024] = {0};
    NSString *oAir = of ? nvmtl_fn_air(of) : nil;
    NSString *mAir = nvmtl_fn_air(mf);
    nvmtl_air_caps(oAir.UTF8String);
    if (NVMTL_AIR_CALL(mAir.UTF8String, xlate_lower_mesh2(oAir.UTF8String, of ? of->_fname.UTF8String : NULL, mAir.UTF8String, mf->_fname.UTF8String,
                          mode, cap, &oo, &on, &ko, &kn, &vo, &vn, lay, e, sizeof e)) != 0 || !ko || !vo || (mode == 1 && !oo)) {
        if (oo) xlate_free(oo, on); if (ko) xlate_free(ko, kn); if (vo) xlate_free(vo, vn);
        *why = [NSString stringWithFormat:@"\"%@\"%@ did not lower (mode %u): %s", mf->_fname, of ? [NSString stringWithFormat:@" behind \"%@\"", of->_fname] : @"", mode, e[0] ? e : "no reason given"];
        return nil;
    }
    NSString *oll = nvmtl_mesh_text(oo, on), *kll = nvmtl_mesh_text(ko, kn), *vll = nvmtl_mesh_text(vo, vn);
    if (!kll || !vll || (mode == 1 && !oll)) { *why = @"lowered AIR is not UTF-8"; return nil; }
    if (getenv("NVMTL_MESH_DUMP")) {
        NSString *dir = @(getenv("NVMTL_MESH_DUMP"));
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        [kll writeToFile:[dir stringByAppendingFormat:@"/%@.m%u.kernel.ll", mf->_fname, mode] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [vll writeToFile:[dir stringByAppendingFormat:@"/%@.m%u.vertex.ll", mf->_fname, mode] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        if (oll) [oll writeToFile:[dir stringByAppendingFormat:@"/%@.object.ll", of->_fname] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
    NSString *w = nil; NSError *pe = nil;
    if (mode == 1) {
        NSData *ospv = nvmtl_mesh_translate_linked(&oll, of, md.objectLinkedFunctions, &w);
        if (!ospv) { *why = [NSString stringWithFormat:@"object \"%@\" lowered kernel did not translate: %@", of->_fname, w]; return nil; }
        NVMTLFunction *okf = [NVMTLFunction new];
        okf->_hashSpirv = YES; okf->_fc = of->_fc; okf->_spirv = ospv; okf->_fname = of->_fname; okf->_stage = @"kernel"; okf->_air = oll; okf->_lib = of->_lib;
        NVMTLComputePipelineState *op = (NVMTLComputePipelineState *)[self newComputePipelineStateWithFunction:okf error:&pe];
        if (!op) { *why = [NSString stringWithFormat:@"object \"%@\": no compute pipeline (%@)", of->_fname, pe.localizedDescription ?: @"?"]; return nil; }
        *oout = op;
    }
    NSData *kspv = nvmtl_mesh_translate_linked(&kll, mf, md.meshLinkedFunctions, &w);
    if (!kspv) { *why = [NSString stringWithFormat:@"\"%@\" lowered kernel (mode %u) did not translate: %@", mf->_fname, mode, w]; return nil; }
    NSData *vspv = nvmtl_mesh_translate(vll, @"vertex", &w);
    if (!vspv) { *why = [NSString stringWithFormat:@"\"%@\" generated vertex (mode %u) did not translate: %@", mf->_fname, mode, w]; return nil; }
    NVMTLFunction *kf = [NVMTLFunction new];
    kf->_hashSpirv = YES; kf->_fc = mf->_fc; kf->_spirv = kspv; kf->_fname = mf->_fname; kf->_stage = @"kernel"; kf->_air = kll; kf->_lib = mf->_lib;
    NVMTLComputePipelineState *kp = (NVMTLComputePipelineState *)[self newComputePipelineStateWithFunction:kf error:&pe];
    if (!kp) { *why = [NSString stringWithFormat:@"\"%@\" lowered kernel: no compute pipeline (%@)", mf->_fname, pe.localizedDescription ?: @"?"]; return nil; }
    NVMTLFunction *vf = [NVMTLFunction new];
    vf->_meshVertex = YES; vf->_spirv = vspv; vf->_fname = @"m2v_mesh_vs"; vf->_stage = @"vertex"; vf->_air = vll; vf->_lib = mf->_lib;
    if (lay[9] && nvmtl_mesh_primitive_id_location(vf) < 0 && [nvmtl_fn_air(ffn) containsString:@"!\"air.primitive_id\""]) {
        *why = @"Mesh writes [[primitive_id]] and fragment reads it. The generated vertex stage has no free location for the primitive ID.";
        return nil;
    }
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    if (md.label) d.label = md.label;
    d.vertexFunction = vf; d.fragmentFunction = ffn;
    for (NSUInteger i = 0; i < 8; i++) {
        MTLRenderPipelineColorAttachmentDescriptor *a = md.colorAttachments[i], *b = d.colorAttachments[i];
        b.pixelFormat = a.pixelFormat; b.blendingEnabled = a.blendingEnabled; b.writeMask = a.writeMask;
        b.sourceRGBBlendFactor = a.sourceRGBBlendFactor; b.destinationRGBBlendFactor = a.destinationRGBBlendFactor; b.rgbBlendOperation = a.rgbBlendOperation;
        b.sourceAlphaBlendFactor = a.sourceAlphaBlendFactor; b.destinationAlphaBlendFactor = a.destinationAlphaBlendFactor; b.alphaBlendOperation = a.alphaBlendOperation;
    }
    d.depthAttachmentPixelFormat = md.depthAttachmentPixelFormat; d.stencilAttachmentPixelFormat = md.stencilAttachmentPixelFormat;
    d.rasterSampleCount = md.rasterSampleCount ?: 1; d.alphaToCoverageEnabled = md.alphaToCoverageEnabled;
    d.alphaToOneEnabled = md.alphaToOneEnabled; nvmtl_set_samples_off(d, nvmtl_samples_off(md));
    d.rasterizationEnabled = md.rasterizationEnabled;
    d.fragmentLinkedFunctions = md.fragmentLinkedFunctions;
    d.supportIndirectCommandBuffers = md.supportIndirectCommandBuffers;
    NVMTLRenderPipelineState *ps = (NVMTLRenderPipelineState *)[self newRenderPipelineStateWithDescriptor:d error:&pe];
    if (!ps) { *why = [NSString stringWithFormat:@"\"%@\" + \"%@\": no render pipeline (%@)", mf->_fname, [ffn name], pe.localizedDescription ?: @"?"]; return nil; }
    *kout = kp;
    nvlog("mesh pipeline: \"%s\" mode %u -> %s%lu B kernel + %lu B vertex SPIR-V, block %u B (NV %u NP %u k %u) tr %u rs %u cap %u",
          mf->_fname.UTF8String, mode, of ? "object + " : "", (unsigned long)kspv.length, (unsigned long)vspv.length,
          lay[6], lay[0], lay[1], lay[2], lay[7], lay[8], cap);
    return ps;
}
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithMeshDescriptor:(MTLMeshRenderPipelineDescriptor *)md options:(MTLPipelineOption)o
    reflection:(MTLAutoreleasedRenderPipelineReflection *)r error:(NSError **)err {
    if (err) *err = nil;
    if (r) *r = nil;
    if (o & MTLPipelineOptionFailOnBinaryArchiveMiss) {
        NSArray *archives = [md respondsToSelector:@selector(binaryArchives)] ? md.binaryArchives : nil;
        if (!nvmtl_archive_lists(archives, nvmtl_archive_mesh_key(md))) {
            nvlog("mesh pipeline: not in the binary archives - REFUSED");
            if (err) *err = nvmtl_archive_miss_error(@"mesh pipeline");
            return nil;
        }
    }
    id ofn = md.objectFunction, mfn = md.meshFunction, ffn = md.fragmentFunction;
    if (![mfn isKindOfClass:[NVMTLFunction class]] || (ffn && ![ffn isKindOfClass:[NVMTLFunction class]]) || (ofn && ![ofn isKindOfClass:[NVMTLFunction class]]))
        return nvmtl_mesh_fail(err, [NSString stringWithFormat:@"REFUSED - these functions are not ours: object %s, mesh %s, fragment %s",
                                     ofn ? object_getClassName(ofn) : "-", object_getClassName(mfn), ffn ? object_getClassName(ffn) : "-"]);
    NVMTLFunction *mf = (NVMTLFunction *)mfn, *of = (NVMTLFunction *)ofn;
    NSString *mAir = nvmtl_fn_air(mf);
    if (![mf->_stage isEqualToString:@"mesh"] || !mAir.length)
        return nvmtl_mesh_fail(err, [NSString stringWithFormat:@"REFUSED - \"%@\" is a %@ function with %lu B of AIR, not a [[mesh]] function",
                                     mf->_fname, mf->_stage, (unsigned long)mAir.length]);
    NSString *oAir = of ? nvmtl_fn_air(of) : nil;
    if (of && (![of->_stage isEqualToString:@"object"] || !oAir.length))
        return nvmtl_mesh_fail(err, [NSString stringWithFormat:@"REFUSED - \"%@\" is a %@ function with %lu B of AIR, not an [[object]] function",
                                     of->_fname, of->_stage, (unsigned long)oAir.length]);
    { NSString *tw = nvmtl_tg_mismatch(mf, md.maxTotalThreadsPerMeshThreadgroup, "mesh pipeline");
      if (!tw && of) tw = nvmtl_tg_mismatch(of, md.maxTotalThreadsPerObjectThreadgroup, "object pipeline");
      if (tw) return nvmtl_fail(err, tw); }
    if (!nvmtl_xlate_ready() || !xlate_lower_mesh2)
        return nvmtl_mesh_fail(err, @"REFUSED - this translator has no nvmtl_lower_mesh2 (rebuild nvmtl_translate-merge with patch_xl_mesh2.py)");
    NSUInteger limit = of ? (md.maxTotalThreadgroupsPerMeshGrid ?: nvmtl_air_max_tg_scan(oAir, of->_fname, @"air.max_mesh_work_groups") ?: 1024) : 0;
    if (limit > UINT32_MAX) return nvmtl_mesh_fail(err, @"mesh grid limit exceeds the indirect dispatch field");
    uint32_t cap = (uint32_t)limit;
    NVMTLMeshInfo *mi = [NVMTLMeshInfo new]; mi->_name = mf->_fname; mi->_cap = cap;
    NSString *why = nil; NVMTLComputePipelineState *kp = nil, *op = nil;
    NVMTLRenderPipelineState *ps = [self nvmtlMeshVariant:mf object:of fragment:ffn desc:md mode:(of ? 1 : 0) cap:cap layout:mi->_lay kernel:&kp object:&op why:&why];
    if (!ps) return nvmtl_mesh_fail(err, why);
    mi->_k = kp; mi->_o = op;
    mi->_tgMesh = nvmtl_air_max_tg(mf) ?: md.maxTotalThreadsPerMeshThreadgroup;
    mi->_tgObj = of ? (nvmtl_air_max_tg(of) ?: md.maxTotalThreadsPerObjectThreadgroup) : 0;
    mi->_gridAsk = md.maxTotalThreadgroupsPerMeshGrid;
    if (@available(macOS 26.0, *)) {
        mi->_requiredMesh = md.requiredThreadsPerMeshThreadgroup;
        if (of) mi->_requiredObject = md.requiredThreadsPerObjectThreadgroup;
    }
    if (!of) {
        mi->_capi = 16384;
        NVMTLComputePipelineState *ki = nil, *unused = nil; NSString *w2 = nil;
        NVMTLRenderPipelineState *psi = [self nvmtlMeshVariant:mf object:nil fragment:ffn desc:md mode:2 cap:mi->_capi layout:mi->_layi kernel:&ki object:&unused why:&w2];
        if (psi) { mi->_psi = psi; mi->_ki = ki; }
        else { mi->_indWhy = w2; nvlog("mesh pipeline: \"%s\" has NO indirect variant (%s) - drawMeshThreadgroupsWithIndirectBuffer: will be refused; direct draws are unaffected",
                                       mf->_fname.UTF8String, w2.UTF8String); }
    }
    objc_setAssociatedObject(ps, &kNVMTLMeshInfo, mi, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    nvlog("mesh pipeline: \"%s\"%s%s / fragment %s -> %p (indirect variant %s, %lu+%lu constant(s))", mf->_fname.UTF8String, of ? " behind " : "",
          of ? of->_fname.UTF8String : "", [[ffn name] UTF8String] ?: "-", (__bridge void *)ps, of ? "n/a" : (mi->_psi ? "yes" : "NO"),
          (unsigned long)(of ? of->_fc.count : 0), (unsigned long)mf->_fc.count);
    if (r || (o & (MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo))) {
        NVMTLRenderPipelineReflection *rr = [NVMTLRenderPipelineReflection new];
        rr->_o = of ? nvmtl_lowered_stage_arguments(mi->_o, of, YES) : @[];
        rr->_m = nvmtl_lowered_stage_arguments(mi->_k, mf, of != nil);
        rr->_f = nvmtl_arguments_for_function((NVMTLFunction *)ffn);
        mi->_reflection = (MTLRenderPipelineReflection *)rr;
        if (r) *r = mi->_reflection;
    }
    return ps;
}
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithMeshDescriptor:(MTLMeshRenderPipelineDescriptor *)md error:(NSError **)err {
    return [self newRenderPipelineStateWithMeshDescriptor:md options:MTLPipelineOptionNone reflection:nil error:err]; }
- (void)newRenderPipelineStateWithMeshDescriptor:(MTLMeshRenderPipelineDescriptor *)md completionHandler:(MTLNewRenderPipelineStateCompletionHandler)h {
    [self newRenderPipelineStateWithMeshDescriptor:md options:MTLPipelineOptionNone completionHandler:^(id<MTLRenderPipelineState> p, MTLRenderPipelineReflection *r, NSError *e) { if (h) h(p, e); }]; }
- (void)newRenderPipelineStateWithMeshDescriptor:(MTLMeshRenderPipelineDescriptor *)md options:(MTLPipelineOption)o
    completionHandler:(MTLNewRenderPipelineStateWithReflectionCompletionHandler)h {
    MTLMeshRenderPipelineDescriptor *snapshot = [md copy];
    MTLNewRenderPipelineStateWithReflectionCompletionHandler handler = [h copy];
    [nvmtl_pipeline_compile_queue() addOperationWithBlock:^{ @autoreleasepool {
        NSError *e = nil; MTLRenderPipelineReflection *rf = nil;
        id<MTLRenderPipelineState> ps = [self newRenderPipelineStateWithMeshDescriptor:snapshot options:o reflection:&rf error:&e];
        if (handler) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ handler(ps, rf, e); });
    }}];
}
@end

// a mesh draw that cannot run must not pass as drawn: the command buffer ends with an error
static void nvmtl_mesh_refuse(NVMTLRenderCommandEncoder *e, NSString *why) {
    nvlog("mesh: %s - NOT drawn", why.UTF8String);
    [e->_cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
        userInfo:@{ NSLocalizedDescriptionKey: [@"mesh draw: " stringByAppendingString:why] }]];
}

@implementation NVMTLRenderCommandEncoder (B42Mesh)
static NSMutableDictionary *nvmtl_mesh_table(NVMTLRenderCommandEncoder *e, BOOL object) {
    NVMTLMeshBinds *mb = objc_getAssociatedObject(e, &kNVMTLMeshBinds);
    if (!mb) { mb = [NVMTLMeshBinds new]; mb->_obj = [NSMutableDictionary new]; mb->_mesh = [NSMutableDictionary new];
               objc_setAssociatedObject(e, &kNVMTLMeshBinds, mb, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return object ? mb->_obj : mb->_mesh;
}
static void nvmtl_mesh_note(NVMTLRenderCommandEncoder *e, BOOL object, char kind, NSUInteger i, NSArray *v) {
    NSString *k = [NSString stringWithFormat:@"%c%lu", kind, (unsigned long)i];
    NSMutableDictionary *t = nvmtl_mesh_table(e, object);
    t[k] = v ?: @[];   /* nil is replayed too: it empties the slot the last draw filled */
}
static void nvmtl_mesh_note_offset(NVMTLRenderCommandEncoder *e, BOOL object, NSUInteger i, NSUInteger off) {
    NSMutableDictionary *t = nvmtl_mesh_table(e, object); NSString *k = [NSString stringWithFormat:@"b%lu", (unsigned long)i];
    NSArray *v = t[k];
    if (v.count == 2) t[k] = @[v[0], @(off)];
    else nvlog("mesh: set%sBufferOffset at %lu with no buffer bound there - ignored", object ? "Object" : "Mesh", (unsigned long)i);
}
static NVMTLComputeCommandEncoder *nvmtl_mesh_compute(NVMTLRenderCommandEncoder *e, BOOL object) {
    char *key = object ? &kNVMTLObjectMemory : &kNVMTLMeshSamplers;
    NVMTLComputeCommandEncoder *stage = objc_getAssociatedObject(e, key);
    if (!stage) {
        stage = [NVMTLComputeCommandEncoder new];
        stage->_cb = e->_cb;
        objc_setAssociatedObject(e, key, stage, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return stage;
}
static NVMTLComputePipelineState *nvmtl_mesh_select(NVMTLRenderCommandEncoder *e, NVMTLComputePipelineState *base, BOOL object) {
    NVMTLComputeCommandEncoder *stage = objc_getAssociatedObject(e, object ? &kNVMTLObjectMemory : &kNVMTLMeshSamplers);
    if (!stage) return nvmtl_bind_embedded(e->_cb, NVMTL_SET_VERTEX, base->_function, e->_vbufAt, e->_vbufOff) ? base : nil;
    // Compute variant selection also binds embedded resources from the replayed arguments.
    stage->_ps = base;
    for (NSUInteger i = 0; i < NVMTL_NBUFAT; i++) {
        stage->_cBufAt[i] = e->_vbufAt[i];
        stage->_cBufOff[i] = e->_vbufOff[i];
    }
    NVMTLComputePipelineState *selected = [stage nvmtlSamplerPipeline];
    if (!selected) nvmtl_mesh_refuse(e, @"stage specialization failed");
    return selected;
}
static void nvmtl_mesh_clamp(NVMTLRenderCommandEncoder *e, BOOL object, NSUInteger i, NVMTLSamplerState *s, float lo, float hi) {
    lo = fminf(fmaxf(lo, 0), FLT_MAX); hi = fminf(fmaxf(hi, 0), FLT_MAX);   // INFINITY and NAN have no JSON form
    s = nvmtl_sampler_with_clamp(s, lo, hi);
    nvmtl_mesh_note(e, object, 's', i, s ? @[s, @(lo), @(hi)] : nil);
}
/* Gives a stage the vertex slots with its own bindings in them and nothing else; nvmtlMeshDraw: gives the app's back. */
static void nvmtl_mesh_replay(NVMTLRenderCommandEncoder *e, BOOL object) {
    nvmtl_vk_vertex_clear(&e->_cb->_c);
    for (NSUInteger i = 0; i < NVMTL_NBUFAT; i++) { e->_vbufAt[i] = nil; e->_vbufOff[i] = 0; e->_vbufBase[i] = 0; }
    NVMTLMeshBinds *mb = objc_getAssociatedObject(e, &kNVMTLMeshBinds);
    NSDictionary *t = mb ? (object ? mb->_obj : mb->_mesh) : nil;
    for (NSString *k in t) {
        NSArray *v = t[k]; if (!v.count) v = nil;
        unichar c = [k characterAtIndex:0]; NSUInteger i = (NSUInteger)[[k substringFromIndex:1] integerValue];
        if (c == 'b') {
            if ([v[0] isKindOfClass:[NSData class]]) {
                [e setVertexBytes:[v[0] bytes] length:[v[0] length] atIndex:i];
                if ([v[1] unsignedIntegerValue]) [e setVertexBufferOffset:[v[1] unsignedIntegerValue] atIndex:i];
            }
            else [e setVertexBuffer:v[0] offset:[v[1] unsignedIntegerValue] atIndex:i];
        } else if (c == 't') [e setVertexTexture:v[0] atIndex:i];
        else if (c == 's') {
            NVMTLComputeCommandEncoder *stage = nvmtl_mesh_compute(e, object);
            [stage setSamplerState:v[0] atIndex:i];
            if (i < 16 && v.count == 3 && stage->_cSampDict[i]) {
                NSMutableDictionary *state = [stage->_cSampDict[i] mutableCopy];
                state[@"lod_min_clamp"] = v[1]; state[@"lod_max_clamp"] = v[2];
                stage->_cSampDict[i] = state;
                stage->_e78Key = nil; stage->_e78VarSel = nil;
            }
        }
    }
}
void nvmtl_mesh_forget(NVMTLRenderCommandEncoder *e) {   // a parallel child's mesh state ends with the child
    objc_setAssociatedObject(e, &kNVMTLMeshBinds, nil, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(e, &kNVMTLObjectMemory, nil, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(e, &kNVMTLMeshSamplers, nil, OBJC_ASSOCIATION_ASSIGN);
}
extern id nvmtl_encoder_twin(id e);
void nvmtl_mesh_twin(NVMTLRenderCommandEncoder *from, NVMTLRenderCommandEncoder *to) {   // `to` records in a command buffer of its own
    NVMTLMeshBinds *mb = objc_getAssociatedObject(from, &kNVMTLMeshBinds);
    if (mb) { [nvmtl_mesh_table(to, YES) setDictionary:mb->_obj]; [nvmtl_mesh_table(to, NO) setDictionary:mb->_mesh]; }
    for (int k = 0; k < 2; k++) {
        char *key = k ? &kNVMTLObjectMemory : &kNVMTLMeshSamplers;
        NVMTLComputeCommandEncoder *stage = objc_getAssociatedObject(from, key);
        if (!stage) continue;
        stage = nvmtl_encoder_twin(stage); stage->_cb = to->_cb;
        objc_setAssociatedObject(to, key, stage, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
#define NVMTL_MESH_BINDERS(Stage, OBJ) \
- (void)set##Stage##Buffer:(id<MTLBuffer>)b offset:(NSUInteger)off atIndex:(NSUInteger)i { nvmtl_mesh_note(self, OBJ, 'b', i, b ? @[b, @(off)] : nil); } \
- (void)set##Stage##BufferOffset:(NSUInteger)off atIndex:(NSUInteger)i { nvmtl_mesh_note_offset(self, OBJ, i, off); } \
- (void)set##Stage##Buffers:(const id<MTLBuffer> __unsafe_unretained [])b offsets:(const NSUInteger *)o withRange:(NSRange)r { \
    for (NSUInteger k = 0; k < r.length; k++) [self set##Stage##Buffer:b[k] offset:o[k] atIndex:r.location + k]; } \
- (void)set##Stage##Bytes:(const void *)b length:(NSUInteger)l atIndex:(NSUInteger)i { \
    nvmtl_mesh_note(self, OBJ, 'b', i, b ? @[[NSData dataWithBytes:b length:l], @0] : nil); } \
- (void)set##Stage##Texture:(id<MTLTexture>)t atIndex:(NSUInteger)i { nvmtl_mesh_note(self, OBJ, 't', i, t ? @[t] : nil); } \
- (void)set##Stage##Textures:(const id<MTLTexture> __unsafe_unretained [])t withRange:(NSRange)r { \
    for (NSUInteger k = 0; k < r.length; k++) [self set##Stage##Texture:t[k] atIndex:r.location + k]; } \
- (void)set##Stage##SamplerState:(id<MTLSamplerState>)s atIndex:(NSUInteger)i { nvmtl_mesh_note(self, OBJ, 's', i, s ? @[s] : nil); } \
- (void)set##Stage##SamplerState:(id<MTLSamplerState>)s lodMinClamp:(float)lo lodMaxClamp:(float)hi atIndex:(NSUInteger)i { \
    nvmtl_mesh_clamp(self, OBJ, i, (NVMTLSamplerState *)s, lo, hi); } \
- (void)set##Stage##SamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s withRange:(NSRange)r { \
    for (NSUInteger k = 0; k < r.length; k++) [self set##Stage##SamplerState:s[k] atIndex:r.location + k]; } \
- (void)set##Stage##SamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s lodMinClamps:(const float *)lo lodMaxClamps:(const float *)hi withRange:(NSRange)r { \
    for (NSUInteger k = 0; k < r.length; k++) [self set##Stage##SamplerState:s[k] lodMinClamp:lo[k] lodMaxClamp:hi[k] atIndex:r.location + k]; }
NVMTL_MESH_BINDERS(Mesh, NO)
NVMTL_MESH_BINDERS(Object, YES)
- (void)setObjectThreadgroupMemoryLength:(NSUInteger)l atIndex:(NSUInteger)i {
    [nvmtl_mesh_compute(self, YES) setThreadgroupMemoryLength:l atIndex:i];
}
- (NVMTLBuffer *)nvmtlMeshScratch:(uint64_t)bytes header:(const uint32_t *)h {
    NVMTLBuffer *sb = (NVMTLBuffer *)[(id<MTLDevice>)gNVMTLMainDevice newBufferWithLength:(NSUInteger)bytes options:MTLResourceStorageModePrivate];
    if (!sb) { nvmtl_mesh_refuse(self, [NSString stringWithFormat:@"%llu B scratch buffer allocation failed", bytes]); return nil; }
    NVMTLBuffer *hb = [NVMTLBuffer new];
    if (nvmtl_vk_buffer_create(32, 1, &hb->_b) || !hb->_b.map) { nvlog("mesh: header staging buffer FAILED - NOT drawn"); return nil; }
    memcpy(hb->_b.map, h, 32);
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    if (!_cb->_scratch) _cb->_scratch = [NSMutableArray new];
    [_cb->_resources addObject:sb]; [_cb->_scratch addObject:hb];
    [self nvmtlAccumPassDirtyBounds];
    [self nvmtlSuspendPass];
    nvmtl_vk_cmd_barrier(&_cb->_c);
    if (nvmtl_vk_cmd_fill_buffer(&_cb->_c, &sb->_b, 0, (size_t)bytes, 0)) nvlog("mesh: scratch clear FAILED - counts may be stale");
    nvmtl_vk_cmd_barrier(&_cb->_c);
    if (nvmtl_vk_cmd_copy_buffer(&_cb->_c, &hb->_b, 0, &sb->_b, 0, 32)) nvlog("mesh: header copy FAILED - the draw reads zero args");
    nvmtl_vk_cmd_barrier(&_cb->_c);
    return sb;
}
- (BOOL)nvmtlMeshResume {
    [_cb nvmtlReportRefusedOffset];
    if (![self nvmtlBeginPassLoad:NVMTL_LOAD_ALL]) {
        _begun = NO; nvlog("mesh: render pass could not RESUME after the mesh stage - the rest of this encoder is not drawn"); return NO; }
    nvmtl_vk_cmd_set_cull(&_cb->_c, _cull);
    [self nvmtlApplyViewportScissor];
    [self nvmtlApplyDepthStencil];
    return YES;
}
- (void)nvmtlMeshObjectDraw:(MTLSize)g threads:(MTLSize)n object:(MTLSize)ot mesh:(MTLSize)mt info:(NVMTLMeshInfo *)mi {
    // Each object occupies one row of the indirect mesh dispatch.
    if (g.width > 65535 || g.height > 65535 || g.depth > 65535 || g.width * g.height * g.depth > 65535) {
        nvmtl_mesh_refuse(self, @"object count exceeds the indirect dispatch Y limit"); return;
    }
    uint64_t nobj = (uint64_t)g.width * g.height * g.depth;
    if (!nobj || !ot.width || !ot.height || !ot.depth || !mt.width || !mt.height || !mt.depth) return;
    uint32_t tr = mi->_lay[7], rs = mi->_lay[8], block = mi->_lay[6];
    if (tr > INT32_MAX || rs + (uint64_t)mi->_cap * block > (INT32_MAX - tr) / nobj) {
        nvmtl_mesh_refuse(self, [NSString stringWithFormat:@"%llu objects x (%u rec + %u x %u B) exceeds the scratch limit", nobj, rs, mi->_cap, block]); return;
    }
    uint64_t bytes = tr + nobj * (rs + (uint64_t)mi->_cap * block);
    uint32_t h[8] = { 0, (uint32_t)nobj, 1, 0,   0, (uint32_t)nobj, 0, 0 };
    NVMTLBuffer *sb = [self nvmtlMeshScratch:bytes header:h];
    if (!sb) return;
    [_cb->_resources addObject:mi->_k]; [_cb->_resources addObject:mi->_o]; [_cb->_resources addObject:_ps];
    nvmtl_mesh_replay(self, YES);
    nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, 29, &sb->_b, 0);
    nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, 30, &sb->_b, 0);
    NVMTLComputePipelineState *op = nvmtl_mesh_select(self, mi->_o, YES);
    if (!op) { [self nvmtlMeshResume]; return; }
    uint32_t ol[3] = { (uint32_t)ot.width, (uint32_t)ot.height, (uint32_t)ot.depth };
    uint32_t tt[3] = { (uint32_t)n.width, (uint32_t)n.height, (uint32_t)n.depth };
    nvmtl_vk_cmd_dispatch_threads(&_cb->_c, &op->_p, tt, ol);
    nvmtl_vk_cmd_barrier(&_cb->_c);
    nvmtl_mesh_replay(self, NO);
    nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, 29, &sb->_b, 0);
    nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, 30, &sb->_b, 0);
    NVMTLComputePipelineState *kp = nvmtl_mesh_select(self, mi->_k, NO);
    if (!kp) { [self nvmtlMeshResume]; return; }
    uint32_t ml[3] = { (uint32_t)mt.width, (uint32_t)mt.height, (uint32_t)mt.depth };
    nvmtl_vk_cmd_dispatch_indirect_tg(&_cb->_c, &kp->_p, &sb->_b, 0, ml);
    nvmtl_vk_cmd_barrier(&_cb->_c);
    if (![self nvmtlMeshResume]) return;
    MTLPrimitiveType pt = mi->_lay[2] == 3 ? MTLPrimitiveTypeTriangle : mi->_lay[2] == 2 ? MTLPrimitiveTypeLine : MTLPrimitiveTypePoint;
    static int told; if (told++ < 4) nvlog("mesh: \"%s\" %llu object threadgroup(s) x %ux%ux%u, mesh %ux%ux%u, cap %u -> %llu B scratch", mi->_name.UTF8String,
                                             nobj, ol[0], ol[1], ol[2], ml[0], ml[1], ml[2], mi->_cap, bytes);
    [self drawPrimitives:pt indirectBuffer:(id<MTLBuffer>)sb indirectBufferOffset:16];
}
static BOOL nvmtl_mesh_shape_matches(MTLSize required, MTLSize actual) {
    if (!required.width && !required.height && !required.depth) return YES;
    if (required.width == actual.width && required.height == actual.height && required.depth == actual.depth) return YES;
    nvlog("mesh: threadgroup size differs from required size - NOT drawn");
    return NO;
}
- (void)nvmtlDrawMesh:(MTLSize)size threads:(BOOL)threads object:(MTLSize)ot mesh:(MTLSize)mt {
    if (!_begun || !_ps) { nvlog("mesh: draw with no pipeline set"); return; }
    NVMTLMeshInfo *mi = objc_getAssociatedObject(_ps, &kNVMTLMeshInfo);
    if (!mi) { nvlog("mesh: drawMeshThreadgroups with a pipeline that has no mesh stage (%s) - NOT drawn", _ps->_fname.UTF8String); return; }
    if (!nvmtl_mesh_shape_matches(mi->_requiredMesh, mt) ||
        (mi->_o && !nvmtl_mesh_shape_matches(mi->_requiredObject, ot))) return;
    MTLSize local = mi->_o ? ot : mt;
    if (!size.width || !size.height || !size.depth || !local.width || !local.height || !local.depth ||
        !mt.width || !mt.height || !mt.depth) return;
    if (threads && !mi->_o) {   // MTLRenderCommandEncoder.h: a mesh grid is rounded down to whole threadgroups
        size = MTLSizeMake(size.width - size.width % mt.width, size.height - size.height % mt.height, size.depth - size.depth % mt.depth);
        if (!size.width || !size.height || !size.depth) return;
    }
    if (((mt.width | mt.height | mt.depth) >> 32) || local.width > UINT32_MAX || local.height > UINT32_MAX || local.depth > UINT32_MAX ||
        size.width > UINT32_MAX / (threads ? 1 : local.width) ||
        size.height > UINT32_MAX / (threads ? 1 : local.height) ||
        size.depth > UINT32_MAX / (threads ? 1 : local.depth)) {
        nvmtl_mesh_refuse(self, @"grid exceeds dispatch dimensions"); return;
    }
    MTLSize n = threads ? size : MTLSizeMake(size.width * local.width, size.height * local.height, size.depth * local.depth);
    MTLSize g = MTLSizeMake(1 + (n.width - 1) / local.width, 1 + (n.height - 1) / local.height, 1 + (n.depth - 1) / local.depth);
    if (mi->_o) { [self nvmtlMeshObjectDraw:g threads:n object:ot mesh:mt info:mi]; return; }
    if (!mi->_lay[6] || g.width * g.height > INT32_MAX / mi->_lay[6] / g.depth) {
        nvmtl_mesh_refuse(self, @"threadgroup grid exceeds the scratch limit"); return;
    }
    uint64_t T = (uint64_t)g.width * g.height * g.depth, bytes = T * mi->_lay[6], verts = T * mi->_lay[1] * mi->_lay[2];
    NVMTLBuffer *sb = (NVMTLBuffer *)[(id<MTLDevice>)gNVMTLMainDevice newBufferWithLength:(NSUInteger)bytes options:MTLResourceStorageModePrivate];
    if (!sb) { nvmtl_mesh_refuse(self, [NSString stringWithFormat:@"%llu B scratch buffer allocation failed", bytes]); return; }
    if (!_cb->_resources) _cb->_resources = [NVMTLResSet new];
    [_cb->_resources addObject:sb]; [_cb->_resources addObject:mi->_k]; [_cb->_resources addObject:_ps];
    [self nvmtlAccumPassDirtyBounds];
    [self nvmtlSuspendPass];
    nvmtl_vk_cmd_barrier(&_cb->_c);
    if (nvmtl_vk_cmd_fill_buffer(&_cb->_c, &sb->_b, 0, (size_t)bytes, 0)) nvlog("mesh: scratch clear FAILED - counts may be stale");
    nvmtl_vk_cmd_barrier(&_cb->_c);
    nvmtl_mesh_replay(self, NO);
    nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, 30, &sb->_b, 0);
    NVMTLComputePipelineState *kp = nvmtl_mesh_select(self, mi->_k, NO);
    if (!kp) { [self nvmtlMeshResume]; return; }
    uint32_t l[3] = { (uint32_t)mt.width, (uint32_t)mt.height, (uint32_t)mt.depth };
    uint32_t t[3] = { (uint32_t)n.width, (uint32_t)n.height, (uint32_t)n.depth };
    nvmtl_vk_cmd_dispatch_threads(&_cb->_c, &kp->_p, t, l);
    nvmtl_vk_cmd_barrier(&_cb->_c);
    if (![self nvmtlBeginPassLoad:NVMTL_LOAD_ALL]) {
        _begun = NO; nvlog("mesh: render pass could not RESUME after the mesh stage - the rest of this encoder is not drawn"); return; }
    nvmtl_vk_cmd_set_cull(&_cb->_c, _cull);
    [self nvmtlApplyViewportScissor];
    [self nvmtlApplyDepthStencil];
    MTLPrimitiveType pt = mi->_lay[2] == 3 ? MTLPrimitiveTypeTriangle : mi->_lay[2] == 2 ? MTLPrimitiveTypeLine : MTLPrimitiveTypePoint;
    static int told; if (told++ < 4) nvlog("mesh: \"%s\" %llu threadgroup(s) x %ux%ux%u -> %llu B scratch, %llu vertices", mi->_name.UTF8String,
                                             T, l[0], l[1], l[2], bytes, verts);
    [self drawPrimitives:pt vertexStart:0 vertexCount:(NSUInteger)verts instanceCount:1 baseInstance:0];
}
/* The stages bind over the vertex slots; the app finds its own bindings there again after the draw. */
- (void)nvmtlMeshDraw:(void (NS_NOESCAPE ^ _Nonnull)(void))draw {
    if (!_begun || !_ps) { draw(); return; }   // says why and binds nothing
    void *keep = nvmtl_vk_vertex_take(&_cb->_c);
    if (!keep) { nvlog("mesh: out of memory - NOT drawn"); return; }
    NVMTLBuffer *at[NVMTL_NBUFAT]; NSUInteger off[NVMTL_NBUFAT], base[NVMTL_NBUFAT];
    for (NSUInteger i = 0; i < NVMTL_NBUFAT; i++) { at[i] = _vbufAt[i]; off[i] = _vbufOff[i]; base[i] = _vbufBase[i]; }
    draw();
    for (NSUInteger i = 0; i < NVMTL_NBUFAT; i++) { _vbufAt[i] = at[i]; _vbufOff[i] = off[i]; _vbufBase[i] = base[i]; }
    nvmtl_vk_vertex_put(&_cb->_c, keep);
}
- (void)drawMeshThreadgroups:(MTLSize)g threadsPerObjectThreadgroup:(MTLSize)ot threadsPerMeshThreadgroup:(MTLSize)mt {
    [self nvmtlMeshDraw:^{ [self nvmtlDrawMesh:g threads:NO object:ot mesh:mt]; }];
}
- (void)drawMeshThreads:(MTLSize)n threadsPerObjectThreadgroup:(MTLSize)ot threadsPerMeshThreadgroup:(MTLSize)mt {
    [self nvmtlMeshDraw:^{ [self nvmtlDrawMesh:n threads:YES object:ot mesh:mt]; }];
}
- (void)drawMeshThreadgroupsWithIndirectBuffer:(id<MTLBuffer>)b indirectBufferOffset:(NSUInteger)off
    threadsPerObjectThreadgroup:(MTLSize)ot threadsPerMeshThreadgroup:(MTLSize)mt {
    [self nvmtlMeshDraw:^{ [self nvmtlDrawMeshIndirect:b offset:off object:ot mesh:mt]; }];
}
- (void)nvmtlDrawMeshIndirect:(id<MTLBuffer>)b offset:(NSUInteger)off object:(MTLSize)ot mesh:(MTLSize)mt {
    if (!_begun || !_ps) { nvlog("mesh: indirect draw with no pipeline set"); return; }
    NVMTLMeshInfo *mi = objc_getAssociatedObject(_ps, &kNVMTLMeshInfo);
    if (!mi) { nvlog("mesh: drawMeshThreadgroupsWithIndirectBuffer: with a pipeline that has no mesh stage (%s) - NOT drawn", _ps->_fname.UTF8String); return; }
    if (!nvmtl_mesh_shape_matches(mi->_requiredMesh, mt)) return;
    if (mi->_o) {   // the scratch buffer has a row for every object, so their number is needed now
        uint32_t g[3];
        if (off & 3) { nvmtl_mesh_refuse(self, @"the indirect buffer needs 12 bytes at a multiple of 4"); return; }
        if (![_cb nvmtlReadNow:b offset:off length:sizeof g into:g what:@"mesh draw: the object grid"]) return;
        [self nvmtlDrawMesh:MTLSizeMake(g[0], g[1], g[2]) threads:NO object:ot mesh:mt]; return;
    }
    if (!mi->_psi) { nvmtl_mesh_refuse(self, [NSString stringWithFormat:@"%@ has no indirect variant (%@)", mi->_name, mi->_indWhy ?: @"?"]); return; }
    NVMTLBuffer *ab = (NVMTLBuffer *)b;
    if (!ab || (off & 3) || off > ab->_b.size || ab->_b.size - off < 12) { nvmtl_mesh_refuse(self, @"the indirect buffer needs 12 bytes at a multiple of 4"); return; }
    if (!mt.width || !mt.height || !mt.depth || ((mt.width | mt.height | mt.depth) >> 32)) return;
    uint32_t tr = mi->_layi[7], block = mi->_layi[6];
    uint64_t bytes = tr + 16 + (uint64_t)mi->_capi * block;
    uint32_t h[8] = { 0, 1, 1, 0,   0, 1, 0, 0 };
    nvmtl_buffer_sync_in(ab);
    nvmtl_retain_resource(_cb, ab);
    NVMTLBuffer *sb = [self nvmtlMeshScratch:bytes header:h];
    if (!sb) return;
    if (nvmtl_vk_cmd_copy_buffer(&_cb->_c, &ab->_b, off, &sb->_b, tr, 12)) nvlog("mesh: indirect grid copy FAILED - the kernel reads a zero grid");
    nvmtl_vk_cmd_barrier(&_cb->_c);
    [_cb->_resources addObject:mi->_ki]; [_cb->_resources addObject:mi->_psi];
    nvmtl_mesh_replay(self, NO);
    nvmtl_vk_bind_buffer(&_cb->_c, NVMTL_SET_VERTEX, 30, &sb->_b, 0);
    NVMTLComputePipelineState *kp = nvmtl_mesh_select(self, mi->_ki, NO);
    if (!kp) { [self nvmtlMeshResume]; return; }
    uint32_t ml[3] = { (uint32_t)mt.width, (uint32_t)mt.height, (uint32_t)mt.depth };
    nvmtl_vk_cmd_dispatch_indirect_tg(&_cb->_c, &kp->_p, &ab->_b, off, ml);
    nvmtl_vk_cmd_barrier(&_cb->_c);
    if (![self nvmtlMeshResume]) return;
    MTLPrimitiveType pt = mi->_layi[2] == 3 ? MTLPrimitiveTypeTriangle : mi->_layi[2] == 2 ? MTLPrimitiveTypeLine : MTLPrimitiveTypePoint;
    static int told; if (told++ < 4) nvlog("mesh: \"%s\" INDIRECT from %p+%lu, mesh %ux%ux%u, cap %u -> %llu B scratch", mi->_name.UTF8String,
                                             (__bridge void *)b, (unsigned long)off, ml[0], ml[1], ml[2], mi->_capi, bytes);
    NVMTLRenderPipelineState *keep = _ps; _ps = [self nvmtlFitPipeline:mi->_psi];   // like the one it stands in for
    if (_ps) [self drawPrimitives:pt indirectBuffer:(id<MTLBuffer>)sb indirectBufferOffset:16];
    _ps = keep;
}
@end

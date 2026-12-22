/*
 * nvmtl_msl_cache.h -- Thread-safe MSL source + MTLCompileOptions -> AIR metallib
 * cache (in-memory LRU + sandbox-safe VCF1 disk cache) to eliminate repeated
 * Apple MTLCompilerService XPC roundtrips in Safari WebGL (com.apple.WebKit.GPU)
 * and Electron/Chrome ANGLE GPU helpers.
 *
 * Included by NVMTLDevice.m / NVMTLLibraryLoad.m and tools/test_r3_sandbox_webgl.m.
 */
#ifndef NVMTL_MSL_CACHE_H
#define NVMTL_MSL_CACHE_H

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/message.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <sys/sysctl.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <dirent.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "nvmtl_cache_file.h"

static inline void nvmtl_msl_hash_u8(CC_SHA256_CTX *ctx, uint8_t v)
{
    CC_SHA256_Update(ctx, &v, 1u);
}

static inline void nvmtl_msl_hash_u32(CC_SHA256_CTX *ctx, uint32_t v)
{
    CC_SHA256_Update(ctx, &v, (CC_LONG)sizeof(v));
}

static inline void nvmtl_msl_hash_u64(CC_SHA256_CTX *ctx, uint64_t v)
{
    CC_SHA256_Update(ctx, &v, (CC_LONG)sizeof(v));
}

static inline void nvmtl_msl_hash_bytes(CC_SHA256_CTX *ctx, const void *p, size_t len)
{
    nvmtl_msl_hash_u64(ctx, (uint64_t)len);
    const uint8_t *cur = (const uint8_t *)p;
    size_t rem = len;
    while (rem > 0u) {
        const CC_LONG chunk = (rem > (size_t)UINT32_MAX) ? UINT32_MAX : (CC_LONG)rem;
        CC_SHA256_Update(ctx, cur, chunk);
        cur += chunk;
        rem -= (size_t)chunk;
    }
}

static inline const char *nvmtl_msl_os_build(void)
{
    static char build[64];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        size_t n = sizeof(build) - 1u;
        if (sysctlbyname("kern.osversion", build, &n, NULL, 0) != 0 || n == 0u) {
            strlcpy(build, "unknown", sizeof(build));
        } else {
            build[n < sizeof(build) ? n : sizeof(build) - 1u] = '\0';
        }
    });
    return build;
}

static inline MTLCompileOptions *nvmtl_msl_default_options(void)
{
    static MTLCompileOptions *def;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ def = [MTLCompileOptions new]; });
    return def;
}

/* Compute a 32-byte SHA-256 key over (domain, OS build, target arch, every relevant
 * MTLCompileOptions field, canonicalized preprocessorMacros, and UTF-8 MSL source).
 * Returns nil when the compilation is uncacheable (empty source, compile-time dynamic
 * libraries attached, or non-primitive preprocessorMacro value). */
static inline NSData *nvmtl_msl_cache_key(NSString *src, MTLCompileOptions *opt, const char *osVersionOverride)
{
    if (![src isKindOfClass:[NSString class]] || src.length == 0u) return nil;
    if (opt && [opt respondsToSelector:@selector(libraries)] && opt.libraries.count > 0u) return nil;

    NSData *srcUtf8 = [src dataUsingEncoding:NSUTF8StringEncoding];
    if (!srcUtf8 || srcUtf8.length == 0u) return nil;

    MTLCompileOptions *eff = opt ?: nvmtl_msl_default_options();

    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);

    static const char kDomain[] = "NVMTL-MSLCACHE-v1";
    CC_SHA256_Update(&ctx, kDomain, (CC_LONG)sizeof(kDomain));

    const char *osBuild = (osVersionOverride && osVersionOverride[0]) ? osVersionOverride : nvmtl_msl_os_build();
    nvmtl_msl_hash_bytes(&ctx, osBuild, strlen(osBuild));

    /* Match -[NVMTLDevice targetDeviceArchitecture] (0x01000016:0) */
    nvmtl_msl_hash_u32(&ctx, 0x01000016u);
    nvmtl_msl_hash_u32(&ctx, 0u);

    nvmtl_msl_hash_u64(&ctx, (uint64_t)eff.languageVersion);

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    nvmtl_msl_hash_u8(&ctx, eff.fastMathEnabled ? 1u : 0u);
#pragma clang diagnostic pop

    SEL selMathMode = sel_registerName("mathMode");
    uint64_t mathMode = UINT64_MAX;
    if ([eff respondsToSelector:selMathMode]) {
        mathMode = (uint64_t)((NSInteger (*)(id, SEL))objc_msgSend)(eff, selMathMode);
    }
    nvmtl_msl_hash_u64(&ctx, mathMode);

    SEL selMathFP = sel_registerName("mathFloatingPointFunctions");
    uint64_t mathFP = UINT64_MAX;
    if ([eff respondsToSelector:selMathFP]) {
        mathFP = (uint64_t)((NSInteger (*)(id, SEL))objc_msgSend)(eff, selMathFP);
    }
    nvmtl_msl_hash_u64(&ctx, mathFP);

    nvmtl_msl_hash_u8(&ctx, eff.preserveInvariance ? 1u : 0u);
    nvmtl_msl_hash_u64(&ctx, (uint64_t)eff.libraryType);

    uint64_t optLevel = 0u;
    if ([eff respondsToSelector:@selector(optimizationLevel)]) {
        optLevel = (uint64_t)eff.optimizationLevel;
    }
    nvmtl_msl_hash_u64(&ctx, optLevel);

    uint8_t allowUndef = 0u;
    if ([eff respondsToSelector:@selector(allowReferencingUndefinedSymbols)]) {
        allowUndef = eff.allowReferencingUndefinedSymbols ? 1u : 0u;
    }
    nvmtl_msl_hash_u8(&ctx, allowUndef);

    uint64_t maxTG = 0u;
    if ([eff respondsToSelector:@selector(maxTotalThreadsPerThreadgroup)]) {
        maxTG = (uint64_t)eff.maxTotalThreadsPerThreadgroup;
    }
    nvmtl_msl_hash_u64(&ctx, maxTG);

    SEL selEnableLog = sel_registerName("enableLogging");
    uint8_t enableLog = 0u;
    if ([eff respondsToSelector:selEnableLog]) {
        enableLog = ((BOOL (*)(id, SEL))objc_msgSend)(eff, selEnableLog) ? 1u : 0u;
    }
    nvmtl_msl_hash_u8(&ctx, enableLog);

    SEL selSymVis = sel_registerName("compileSymbolVisibility");
    uint64_t symVis = 0u;
    if ([eff respondsToSelector:selSymVis]) {
        symVis = (uint64_t)((NSInteger (*)(id, SEL))objc_msgSend)(eff, selSymVis);
    }
    nvmtl_msl_hash_u64(&ctx, symVis);

    NSString *installName = [eff respondsToSelector:@selector(installName)] ? eff.installName : nil;
    if ([installName isKindOfClass:[NSString class]]) {
        NSData *inUtf8 = [installName dataUsingEncoding:NSUTF8StringEncoding];
        nvmtl_msl_hash_u8(&ctx, 1u);
        nvmtl_msl_hash_bytes(&ctx, inUtf8.bytes, inUtf8.length);
    } else {
        nvmtl_msl_hash_u8(&ctx, 0u);
    }

    NSDictionary *macros = eff.preprocessorMacros;
    if (macros.count > 0u) {
        for (id k in macros) {
            if (![k isKindOfClass:[NSString class]]) return nil;
        }
        NSArray<NSString *> *sortedKeys = [macros.allKeys sortedArrayUsingSelector:@selector(compare:)];
        nvmtl_msl_hash_u32(&ctx, (uint32_t)sortedKeys.count);
        for (NSString *k in sortedKeys) {
            NSData *kUtf8 = [k dataUsingEncoding:NSUTF8StringEncoding];
            if (!kUtf8) return nil;
            nvmtl_msl_hash_bytes(&ctx, kUtf8.bytes, kUtf8.length);
            id v = macros[k];
            if ([v isKindOfClass:[NSString class]]) {
                NSData *vUtf8 = [(NSString *)v dataUsingEncoding:NSUTF8StringEncoding];
                if (!vUtf8) return nil;
                nvmtl_msl_hash_u8(&ctx, 'S');
                nvmtl_msl_hash_bytes(&ctx, vUtf8.bytes, vUtf8.length);
            } else if ([v isKindOfClass:[NSNumber class]]) {
                const char *ot = [(NSNumber *)v objCType] ?: "?";
                NSString *sv = [(NSNumber *)v stringValue] ?: @"";
                NSData *svUtf8 = [sv dataUsingEncoding:NSUTF8StringEncoding];
                nvmtl_msl_hash_u8(&ctx, 'N');
                nvmtl_msl_hash_bytes(&ctx, ot, strlen(ot));
                nvmtl_msl_hash_bytes(&ctx, svUtf8.bytes, svUtf8.length);
            } else if (v == [NSNull null]) {
                nvmtl_msl_hash_u8(&ctx, '0');
            } else {
                return nil;
            }
        }
    } else {
        nvmtl_msl_hash_u32(&ctx, 0u);
    }

    nvmtl_msl_hash_bytes(&ctx, srcUtf8.bytes, srcUtf8.length);

    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    return [NSData dataWithBytes:digest length:sizeof(digest)];
}

typedef struct {
    long long mtime;
    unsigned long long size;
} nvmtl_msl_trim_ent;

static inline int nvmtl_msl_trim_cmp(const void *a, const void *b)
{
    const long long x = ((const nvmtl_msl_trim_ent *)a)->mtime;
    const long long y = ((const nvmtl_msl_trim_ent *)b)->mtime;
    return (x > y) - (x < y);
}

static inline void nvmtl_msl_trim_dir_now(const char *dirc, unsigned long long maxBytes)
{
    if (!dirc || !dirc[0] || !maxBytes) return;
    DIR *dh = opendir(dirc);
    if (!dh) return;
    size_t cap = 512u, n = 0u;
    nvmtl_msl_trim_ent *ents = (nvmtl_msl_trim_ent *)malloc(cap * sizeof(*ents));
    unsigned long long total = 0u;
    struct dirent *de;
    char p[PATH_MAX];
    while ((de = readdir(dh))) {
        const size_t nl = strlen(de->d_name);
        if (nl < 10u || strncmp(de->d_name, "msl1-", 5u) != 0 || strcmp(de->d_name + nl - 5u, ".mtlb") != 0) continue;
        if (snprintf(p, sizeof p, "%s/%s", dirc, de->d_name) >= (int)sizeof p) continue;
        struct stat st;
        if (stat(p, &st) != 0 || !S_ISREG(st.st_mode)) continue;
        total += (unsigned long long)st.st_size;
        if (!ents) continue;
        if (n == cap) {
            nvmtl_msl_trim_ent *r = (nvmtl_msl_trim_ent *)realloc(ents, cap * 2u * sizeof(*ents));
            if (!r) { free(ents); ents = NULL; continue; }
            ents = r; cap *= 2u;
        }
        ents[n].mtime = (long long)st.st_mtime;
        ents[n].size = (unsigned long long)st.st_size;
        n++;
    }
    closedir(dh);
    if (!ents) return;
    if (total <= maxBytes || n == 0u) { free(ents); return; }

    qsort(ents, n, sizeof(*ents), nvmtl_msl_trim_cmp);
    const unsigned long long target = (maxBytes / 100u) * 80u;
    const unsigned long long need = total - target;
    unsigned long long acc = 0u;
    long long cutoff = ents[0].mtime;
    for (size_t i = 0u; i < n; i++) {
        acc += ents[i].size;
        cutoff = ents[i].mtime;
        if (acc >= need) break;
    }
    free(ents);

    dh = opendir(dirc);
    if (!dh) return;
    unsigned long long freed = 0u;
    while ((de = readdir(dh))) {
        if (freed >= need) break;
        const size_t nl = strlen(de->d_name);
        if (nl < 10u || strncmp(de->d_name, "msl1-", 5u) != 0 || strcmp(de->d_name + nl - 5u, ".mtlb") != 0) continue;
        if (snprintf(p, sizeof p, "%s/%s", dirc, de->d_name) >= (int)sizeof p) continue;
        struct stat st;
        if (stat(p, &st) != 0 || !S_ISREG(st.st_mode)) continue;
        if ((long long)st.st_mtime > cutoff) continue;
        if (unlink(p) == 0) freed += (unsigned long long)st.st_size;
    }
    closedir(dh);
}

@interface NVMTLMSLCache : NSObject {
@public
    os_unfair_lock _lock;
    NSMutableDictionary<NSData *, NSData *> *_entries;
    NSMutableArray<NSData *> *_lru;
    NSUInteger _totalBytes;
    NSUInteger _maxEntries;
    NSUInteger _maxBytes;
    NSUInteger _maxEntryBytes;
    NSString *_diskDir;
    BOOL _allowDeniedSync;
    void (^_writeDispatch)(dispatch_block_t work);
    _Atomic uint64_t _memHits;
    _Atomic uint64_t _diskHits;
    _Atomic uint64_t _misses;
    _Atomic uint64_t _stores;
    _Atomic uint64_t _evictions;
    _Atomic uint64_t _diskAdded;
    _Atomic int _trimRunning;
    _Atomic int _trimArmed;
}
- (instancetype)initWithMaxEntries:(NSUInteger)maxEntries
                          maxBytes:(NSUInteger)maxBytes
                     maxEntryBytes:(NSUInteger)maxEntryBytes
                           diskDir:(NSString *)diskDir
                   allowDeniedSync:(BOOL)allowDeniedSync
                     writeDispatch:(void (^)(dispatch_block_t))writeDispatch;
- (NSString *)diskPathForKey:(NSData *)key;
- (NSData *)lookupKey:(NSData *)key diskHit:(BOOL *)outDiskHit;
- (void)storeData:(NSData *)mtlb forKey:(NSData *)key;
- (void)evictKey:(NSData *)key;
- (void)clearMemory;
@end

@implementation NVMTLMSLCache
- (instancetype)initWithMaxEntries:(NSUInteger)maxEntries
                          maxBytes:(NSUInteger)maxBytes
                     maxEntryBytes:(NSUInteger)maxEntryBytes
                           diskDir:(NSString *)diskDir
                   allowDeniedSync:(BOOL)allowDeniedSync
                     writeDispatch:(void (^)(dispatch_block_t))writeDispatch {
    if (!(self = [super init])) return nil;
    _lock = OS_UNFAIR_LOCK_INIT;
    _entries = [NSMutableDictionary new];
    _lru = [NSMutableArray new];
    _maxEntries = maxEntries ? maxEntries : 256u;
    _maxBytes = maxBytes ? maxBytes : (32u << 20);
    _maxEntryBytes = maxEntryBytes ? maxEntryBytes : (8u << 20);
    _diskDir = [diskDir copy];
    _allowDeniedSync = allowDeniedSync;
    _writeDispatch = [writeDispatch copy];
    atomic_store_explicit(&_trimArmed, 1, memory_order_relaxed);
    return self;
}

- (NSString *)diskPathForKey:(NSData *)key {
    if (!_diskDir.length || key.length != CC_SHA256_DIGEST_LENGTH) return nil;
    const uint8_t *d = (const uint8_t *)key.bytes;
    char name[80];
    memcpy(name, "msl1-", 5u);
    static const char hex[] = "0123456789abcdef";
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        name[5 + i * 2]     = hex[d[i] >> 4];
        name[5 + i * 2 + 1] = hex[d[i] & 0xf];
    }
    memcpy(name + 5 + CC_SHA256_DIGEST_LENGTH * 2, ".mtlb", 6u);
    return [_diskDir stringByAppendingPathComponent:@(name)];
}

- (void)nvmtlInsertLocked:(NSData *)copy forKey:(NSData *)key {
    NSData *prev = _entries[key];
    if (prev) {
        _totalBytes = (_totalBytes >= prev.length) ? (_totalBytes - prev.length) : 0u;
        [_lru removeObject:key];
    }
    while (_lru.count > 0u && (_lru.count >= _maxEntries || (_totalBytes + copy.length > _maxBytes))) {
        NSData *oldKey = _lru.firstObject;
        NSData *oldVal = _entries[oldKey];
        if (oldVal) _totalBytes = (_totalBytes >= oldVal.length) ? (_totalBytes - oldVal.length) : 0u;
        [_entries removeObjectForKey:oldKey];
        [_lru removeObjectAtIndex:0u];
        atomic_fetch_add_explicit(&_evictions, 1u, memory_order_relaxed);
    }
    if (copy.length <= _maxBytes) {
        _entries[key] = copy;
        [_lru addObject:key];
        _totalBytes += copy.length;
    }
}

- (NSData *)lookupKey:(NSData *)key diskHit:(BOOL *)outDiskHit {
    if (outDiskHit) *outDiskHit = NO;
    if (key.length != CC_SHA256_DIGEST_LENGTH) return nil;
    os_unfair_lock_lock(&_lock);
    NSData *hit = _entries[key];
    if (hit) {
        [_lru removeObject:key];
        [_lru addObject:key];
    }
    os_unfair_lock_unlock(&_lock);
    if (hit) {
        atomic_fetch_add_explicit(&_memHits, 1u, memory_order_relaxed);
        return hit;
    }

    NSString *path = [self diskPathForKey:key];
    if (path) {
        size_t len = 0u;
        nvmtl_cf_status st = NVMTL_CF_MISSING;
        uint8_t *buf = nvmtl_cf_read(path.fileSystemRepresentation, &len, &st);
        if (buf) {
            if (len >= 16u && len <= _maxEntryBytes && memcmp(buf, "MTLB", 4u) == 0) {
                NSData *data = [NSData dataWithBytesNoCopy:buf length:len freeWhenDone:YES];
                NSData *keyCopy = [key copy];
                os_unfair_lock_lock(&_lock);
                [self nvmtlInsertLocked:data forKey:keyCopy];
                os_unfair_lock_unlock(&_lock);
                if (outDiskHit) *outDiskHit = YES;
                atomic_fetch_add_explicit(&_diskHits, 1u, memory_order_relaxed);
                /* Best-effort touch for LRU trimming (latch EPERM/EACCES once to avoid Seatbelt spam) */
                static _Atomic int g_msl_utimes_denied;
                if (_writeDispatch && !atomic_load_explicit(&g_msl_utimes_denied, memory_order_relaxed)) {
                    NSString *touchPath = [path copy];
                    _writeDispatch(^{
                        if (atomic_load_explicit(&g_msl_utimes_denied, memory_order_relaxed)) return;
                        if (utimes(touchPath.fileSystemRepresentation, NULL) != 0 &&
                            (errno == EPERM || errno == EACCES)) {
                            atomic_store_explicit(&g_msl_utimes_denied, 1, memory_order_relaxed);
                        }
                    });
                }
                return data;
            }
            free(buf);
            unlink(path.fileSystemRepresentation);
        }
    }
    atomic_fetch_add_explicit(&_misses, 1u, memory_order_relaxed);
    return nil;
}

- (void)nvmtlMaybeTrimDisk {
    if (!_diskDir.length) return;
    const uint64_t rearmBytes = 64ull << 20;
    if (!atomic_load_explicit(&_trimArmed, memory_order_relaxed) &&
        atomic_load_explicit(&_diskAdded, memory_order_relaxed) < rearmBytes) return;
    if (atomic_exchange_explicit(&_trimRunning, 1, memory_order_acq_rel)) return;
    atomic_store_explicit(&_trimArmed, 0, memory_order_relaxed);
    atomic_store_explicit(&_diskAdded, 0, memory_order_relaxed);
    NSString *dirCopy = [_diskDir copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
        char dirc[PATH_MAX];
        if ([dirCopy getFileSystemRepresentation:dirc maxLength:sizeof dirc]) {
            nvmtl_msl_trim_dir_now(dirc, 256ull << 20);
        }
        atomic_store_explicit(&self->_trimRunning, 0, memory_order_release);
    });
}

- (void)storeData:(NSData *)mtlb forKey:(NSData *)key {
    if (key.length != CC_SHA256_DIGEST_LENGTH || !mtlb || mtlb.length < 16u || mtlb.length > _maxEntryBytes) return;
    if (memcmp(mtlb.bytes, "MTLB", 4u) != 0) return;
    NSData *keyCopy = [key copy];
    NSData *valCopy = [mtlb copy];
    os_unfair_lock_lock(&_lock);
    [self nvmtlInsertLocked:valCopy forKey:keyCopy];
    os_unfair_lock_unlock(&_lock);
    atomic_fetch_add_explicit(&_stores, 1u, memory_order_relaxed);

    NSString *path = [self diskPathForKey:keyCopy];
    if (path) {
        const BOOL allowDenied = _allowDeniedSync;
        dispatch_block_t work = ^{
            if (nvmtl_cf_write_latched(path.fileSystemRepresentation, valCopy.bytes, valCopy.length,
                                       allowDenied, nvmtl_cf_process_sync_latch()) == 0) {
                atomic_fetch_add_explicit(&self->_diskAdded, (uint64_t)(valCopy.length + NVMTL_CF_FOOTER), memory_order_relaxed);
                [self nvmtlMaybeTrimDisk];
            }
        };
        if (_writeDispatch) _writeDispatch(work);
        else work();
    }
}

- (void)evictKey:(NSData *)key {
    if (key.length != CC_SHA256_DIGEST_LENGTH) return;
    os_unfair_lock_lock(&_lock);
    NSData *prev = _entries[key];
    if (prev) {
        _totalBytes = (_totalBytes >= prev.length) ? (_totalBytes - prev.length) : 0u;
        [_entries removeObjectForKey:key];
        [_lru removeObject:key];
    }
    os_unfair_lock_unlock(&_lock);
    NSString *path = [self diskPathForKey:key];
    if (path) unlink(path.fileSystemRepresentation);
}

- (void)clearMemory {
    NSMutableDictionary<NSData *, NSData *> *oldEntries = nil;
    NSMutableArray<NSData *> *oldLru = nil;
    os_unfair_lock_lock(&_lock);
    if (_entries.count || _lru.count) {
        oldEntries = _entries;
        oldLru = _lru;
        _entries = [NSMutableDictionary new];
        _lru = [NSMutableArray new];
        _totalBytes = 0u;
    }
    os_unfair_lock_unlock(&_lock);
    (void)oldEntries;
    (void)oldLru;
}
@end

#endif /* __OBJC__ */
#endif /* NVMTL_MSL_CACHE_H */

/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
// Compiles the pipelines a program needed before, ahead of the program. The store of compiled shaders is emptied by every update
// of the driver, the translator or Mesa; after that each program compiled everything again at the moment it wanted to draw.
// A recipe (nvmtl_recipe.h) says how a pipeline was asked for. When its library is loaded and its result is not in the store, it is
// compiled on one utility thread through the normal path. Included by NVMTLDevice.m.
#include "nvmtl_recipe.h"
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/ps/IOPSKeys.h>
#include <pthread/qos.h>
#include <sys/sysctl.h>
#include <mach/mach.h>

static VkPipeline nvmtl_compute_variant(nvk_pipeline *p, const uint32_t l[3]);
enum { RCP_QUIET_MS = 400, RCP_START_S = 2 };

_Thread_local nvmtl_rcp_state tl_rcp;
_Atomic int g_rcp_fg;                    // compiles the program itself waits for
_Atomic uint64_t g_rcp_fg_last;          // when the last of them ended
_Atomic unsigned g_rcp_fg_count;

static struct {
    dispatch_queue_t q;                  // serial, utility; everything below without a note belongs to it
    os_unfair_lock lock;                 // libs, scan
    NSPointerArray *libs; NSUInteger trim; BOOL scan;   // libraries this process has loaded (weak); a scan is on its way
    _Atomic BOOL noFile;
    BOOL started;
    rcp_file file;
    rcp_entry *list; uint32_t *todo, ntodo, at;
    NSMapTable<NSData *, NVMTLLibrary *> *byKey;
    unsigned waits;
    pthread_mutex_t mu; pthread_cond_t cv;   // busy, worker, cur
    BOOL busy; pthread_t worker; pid_t pid; rcp_entry cur; uint32_t curAt;
    _Atomic int stop;
    _Atomic unsigned made, had, failed, stored, refused;
} g_rcp = { .lock = OS_UNFAIR_LOCK_INIT, .file = { "", -1, -1, {0} }, .mu = PTHREAD_MUTEX_INITIALIZER, .cv = PTHREAD_COND_INITIALIZER };

// ---- where, and whether at all ----
static BOOL nvmtl_rcp_wanted(void) {     // costs nothing and opens nothing
    static BOOL on; static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *e = getenv("NVMTL_RECIPES"), *me = getprogname() ?: "";
        on = !(e && *e == '0') && nvmtl_fscache_active() && strcmp(me, "WindowServer") != 0 &&
             strncmp(me, "VTDecoder", 9) != 0 && strncmp(me, "VTEncoder", 9) != 0;
        if (on) g_rcp.q = dispatch_queue_create("nvmtl.recipes", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    });
    return on;
}
// The folder of this program's own store and the store's identity: its version and its file, which is a new one after it was emptied.
static uint32_t nvmtl_rcp_place(char dir[1024]) {
    static uint32_t store; static char at[1024]; static dispatch_once_t once;
    dispatch_once(&once, ^{
        nvmtl_fsc_t *fsc = nvmtl_fsc_global();
        const char *list = fsc ? nvmtl_fsc_rw_list_path(fsc) : "", *cut = strrchr(list, '/');
        struct stat st;
        if (!cut || (size_t)(cut - list) >= sizeof at || stat(list, &st) != 0) return;
        memcpy(at, list, (size_t)(cut - list));
        struct { uint8_t key[32]; uint64_t ino; } id;
        nvmtl_fsc_version_key(id.key); id.ino = st.st_ino;
        store = nvmtl_fsc_crc32c(0, &id, sizeof id) | 1u;
    });
    if (dir) strlcpy(dir, at, 1024);
    return store;
}

// ---- a recipe and back ----
// Bytes: number of libraries, their content keys, JSON. The keys in front, so that a scan need not parse the text.
static NSDictionary *nvmtl_rcp_fn_json(NVMTLFunction *f, NSMutableArray *libs) {
    if (![(id)f isKindOfClass:[NVMTLFunction class]] || f->_hashSpirv || f->_isLinked || f->_meshVertex || f->_appleGL || f->_stageInLayout || !f->_fname.length ||
        ![f->_lib isKindOfClass:[NVMTLLibrary class]]) return nil;
    NVMTLLibrary *lib = (NVMTLLibrary *)f->_lib;
    if (!nvmtl_library_content_key(lib)) return nil;
    NSUInteger at = [libs indexOfObjectIdenticalTo:lib];
    if (at == NSNotFound) { at = libs.count; [libs addObject:lib]; }
    NSMutableDictionary *c = [NSMutableDictionary new];
    for (NSString *k in f->_fc) {
        NSMutableString *hex = [NSMutableString new];
        for (NSNumber *b in f->_fc[k]) [hex appendFormat:@"%02x", b.unsignedCharValue];
        c[k] = hex;
    }
    NSMutableDictionary *j = [@{ @"l": @(at), @"n": f->_fname } mutableCopy];
    if (c.count) j[@"c"] = c;
    if (f->_specName.length) j[@"s"] = f->_specName;
    return j;
}
static NSData *nvmtl_rcp_pack(NSMutableDictionary *j, NSArray<NVMTLLibrary *> *libs) {
    NSMutableArray *paths = [NSMutableArray new]; BOOL any = NO;
    uint8_t n = (uint8_t)libs.count;
    NSMutableData *d = [NSMutableData dataWithBytes:&n length:1];
    for (NVMTLLibrary *l in libs) {
        [d appendData:nvmtl_library_content_key(l)];
        // Only the system's own libraries are named by path, for filling the shared store; other paths would say something about the user.
        NSString *p = nvmtl_library_file(l);
        const BOOL sys = [p hasPrefix:@"/System/"];
        any |= sys; [paths addObject:sys ? p : @""];
    }
    if (any) j[@"p"] = paths;
    NSData *t = [NSJSONSerialization dataWithJSONObject:j options:NSJSONWritingSortedKeys error:NULL];
    if (!t) return nil;
    [d appendData:t];
    return d;
}
static NSData *nvmtl_rcp_of_render(MTLRenderPipelineDescriptor *d, BOOL multi, uint32_t unit, NSData *skey) {
    NSMutableArray *libs = [NSMutableArray new];
    NSDictionary *v = nvmtl_rcp_fn_json((NVMTLFunction *)d.vertexFunction, libs), *f = d.fragmentFunction ? nvmtl_rcp_fn_json((NVMTLFunction *)d.fragmentFunction, libs) : nil;
    if (!v || (d.fragmentFunction && !f)) return nil;
    NSMutableArray *c = [NSMutableArray new], *a = [NSMutableArray new], *l = [NSMutableArray new];
    for (NSUInteger i = 0; i < NVMTL_NCOL; i++) {
        MTLRenderPipelineColorAttachmentDescriptor *x = d.colorAttachments[i];
        if (x.pixelFormat == MTLPixelFormatInvalid) continue;
        [c addObject:@[@(i), @(x.pixelFormat), @(x.blendingEnabled ? 1 : 0), @(x.sourceRGBBlendFactor), @(x.destinationRGBBlendFactor), @(x.rgbBlendOperation),
                       @(x.sourceAlphaBlendFactor), @(x.destinationAlphaBlendFactor), @(x.alphaBlendOperation), @(x.writeMask)]];
    }
    MTLVertexDescriptor *vd = d.vertexDescriptor;
    uint32_t seen = 0;
    for (NSUInteger i = 0; vd && i < NVMTL_NVIN; i++) {
        MTLVertexAttributeDescriptor *x = vd.attributes[i];
        if (!x || x.format == MTLVertexFormatInvalid || x.bufferIndex >= NVMTL_NVIN) continue;
        [a addObject:@[@(i), @(x.format), @(x.offset), @(x.bufferIndex)]];
        if (seen & (1u << x.bufferIndex)) continue;
        seen |= 1u << x.bufferIndex;
        MTLVertexBufferLayoutDescriptor *y = vd.layouts[x.bufferIndex];
        [l addObject:@[@(x.bufferIndex), @(y.stride), @(y.stepFunction), @(y.stepRate)]];
    }
    NSMutableDictionary *j = [@{ @"k": @"r", @"v": v, @"c": c,
        @"d": @[@(d.depthAttachmentPixelFormat), @(d.stencilAttachmentPixelFormat), @(d.rasterSampleCount), @(d.alphaToCoverageEnabled ? 1 : 0),
                @(d.alphaToOneEnabled ? 1 : 0), @(d.rasterizationEnabled ? 1 : 0), @(multi ? 1 : 0), @(unit)],
        @"t": @[@(d.tessellationPartitionMode), @(d.tessellationOutputWindingOrder), @(d.tessellationFactorStepFunction), @(d.tessellationFactorScaleEnabled ? 1 : 0),
                @(d.tessellationControlPointIndexType), @(d.tessellationFactorFormat), @(d.maxTessellationFactor)] } mutableCopy];
    if (nvmtl_samples_off(d)) j[@"so"] = @(nvmtl_samples_off(d));
    if (f) j[@"f"] = f;
    if (nvmtl_logic_operation_enabled(d)) j[@"lo"] = @(d.logicOperation);
    if (a.count) { j[@"a"] = a; j[@"b"] = l; }
    if (skey) j[@"m"] = [[NSString alloc] initWithData:skey encoding:NSUTF8StringEncoding];
    return nvmtl_rcp_pack(j, libs);
}
static NSData *nvmtl_rcp_of_compute(NVMTLFunction *f, const uint32_t *group) {
    NSMutableArray *libs = [NSMutableArray new];
    NSDictionary *v = nvmtl_rcp_fn_json(f, libs);
    if (!v) return nil;
    NSMutableDictionary *j = [@{ @"k": @"c", @"v": v } mutableCopy];
    if (group) j[@"g"] = @[@(group[0]), @(group[1]), @(group[2])];
    return nvmtl_rcp_pack(j, libs);
}
// The function through the public way, so that everything the translator looks at is as it was. The width of a constant is all that counts.
static id<MTLFunction> nvmtl_rcp_fn(NSDictionary *j, NSArray<NVMTLLibrary *> *libs) {
    const NSUInteger at = [j[@"l"] unsignedIntegerValue];
    if (!j || at >= libs.count) return nil;
    MTLFunctionDescriptor *fd = [MTLFunctionDescriptor functionDescriptor];
    fd.name = j[@"n"];
    if (j[@"s"]) fd.specializedName = j[@"s"];
    NSDictionary<NSString *, NSString *> *c = j[@"c"];
    if (c.count) {
        MTLFunctionConstantValues *cv = [MTLFunctionConstantValues new];
        for (NSString *k in c) {
            uint8_t b[NVMTL_FC_BYTES]; const char *h = c[k].UTF8String; const size_t w = strlen(h) / 2;
            MTLDataType t = w == 1 ? MTLDataTypeUChar : w == 2 ? MTLDataTypeUShort : w == 3 ? MTLDataTypeUChar3 : w == 4 ? MTLDataTypeUInt : w == 6 ? MTLDataTypeUShort3 :
                w == 8 ? MTLDataTypeUInt2 : w == 12 ? MTLDataTypeUInt3 : w == 16 ? MTLDataTypeUInt4 : w == 24 ? MTLDataTypeULong3 : w == 32 ? MTLDataTypeULong4 : MTLDataTypeNone;
            if (t == MTLDataTypeNone) return nil;
            for (size_t i = 0; i < w; i++) { unsigned x = 0; if (sscanf(h + 2 * i, "%2x", &x) != 1) return nil; b[i] = (uint8_t)x; }
            [cv setConstantValue:b type:t atIndex:(NSUInteger)k.integerValue];
        }
        fd.constantValues = cv;
    }
    return [(id<MTLLibrary>)libs[at] newFunctionWithDescriptor:fd error:NULL];
}
static MTLRenderPipelineDescriptor *nvmtl_rcp_descriptor(NSDictionary *j, NSArray<NVMTLLibrary *> *libs) {
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    if (j[@"lo"]) {
        NSNumber *op = j[@"lo"];
        if (![op isKindOfClass:[NSNumber class]] || nvmtl_vk_logic_operation(op.unsignedLongLongValue) < 0 ||
            ![d respondsToSelector:@selector(setLogicOperation:)] || ![d respondsToSelector:@selector(setLogicOperationEnabled:)]) return nil;
        d.logicOperation = op.unsignedIntegerValue; d.logicOperationEnabled = YES;
    }
    d.vertexFunction = nvmtl_rcp_fn(j[@"v"], libs);
    if (j[@"f"]) d.fragmentFunction = nvmtl_rcp_fn(j[@"f"], libs);
    NSArray<NSNumber *> *s = j[@"d"], *t = j[@"t"];
    if (!d.vertexFunction || (j[@"f"] && !d.fragmentFunction) || s.count != 8 || t.count != 7) return nil;
    for (NSArray<NSNumber *> *x in j[@"c"]) {
        if (x.count != 10 || x[0].unsignedIntegerValue >= NVMTL_NCOL) return nil;
        MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[x[0].unsignedIntegerValue];
        c.pixelFormat = x[1].unsignedIntegerValue; c.blendingEnabled = x[2].boolValue;
        c.sourceRGBBlendFactor = x[3].unsignedIntegerValue; c.destinationRGBBlendFactor = x[4].unsignedIntegerValue; c.rgbBlendOperation = x[5].unsignedIntegerValue;
        c.sourceAlphaBlendFactor = x[6].unsignedIntegerValue; c.destinationAlphaBlendFactor = x[7].unsignedIntegerValue; c.alphaBlendOperation = x[8].unsignedIntegerValue;
        c.writeMask = x[9].unsignedIntegerValue;
    }
    if (j[@"a"]) {
        MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
        for (NSArray<NSNumber *> *x in j[@"a"]) {
            if (x.count != 4 || x[0].unsignedIntegerValue >= NVMTL_NVIN || x[3].unsignedIntegerValue >= NVMTL_NVIN) return nil;
            MTLVertexAttributeDescriptor *a = vd.attributes[x[0].unsignedIntegerValue];
            a.format = x[1].unsignedIntegerValue; a.offset = x[2].unsignedIntegerValue; a.bufferIndex = x[3].unsignedIntegerValue;
        }
        for (NSArray<NSNumber *> *x in j[@"b"]) {
            if (x.count != 4 || x[0].unsignedIntegerValue >= NVMTL_NVIN) return nil;
            MTLVertexBufferLayoutDescriptor *l = vd.layouts[x[0].unsignedIntegerValue];
            l.stride = x[1].unsignedIntegerValue; l.stepFunction = x[2].unsignedIntegerValue; l.stepRate = x[3].unsignedIntegerValue;
        }
        d.vertexDescriptor = vd;
    }
    d.depthAttachmentPixelFormat = s[0].unsignedIntegerValue; d.stencilAttachmentPixelFormat = s[1].unsignedIntegerValue; d.rasterSampleCount = s[2].unsignedIntegerValue;
    d.alphaToCoverageEnabled = s[3].boolValue; d.alphaToOneEnabled = s[4].boolValue; d.rasterizationEnabled = s[5].boolValue;
    nvmtl_set_samples_off(d, [j[@"so"] unsignedIntValue]);
    d.tessellationPartitionMode = t[0].unsignedIntegerValue; d.tessellationOutputWindingOrder = t[1].unsignedIntegerValue; d.tessellationFactorStepFunction = t[2].unsignedIntegerValue;
    d.tessellationFactorScaleEnabled = t[3].boolValue; d.tessellationControlPointIndexType = t[4].unsignedIntegerValue; d.tessellationFactorFormat = t[5].unsignedIntegerValue;
    d.maxTessellationFactor = t[6].unsignedIntegerValue;
    return d;
}
// The keys at the front of the recipe; nil when it is cut off.
static NSArray<NSData *> *nvmtl_rcp_keys(NSData *r) {
    const uint8_t *b = r.bytes;
    if (r.length < 34 || !b[0] || b[0] > 2 || r.length < 2 + 32u * b[0]) return nil;
    NSMutableArray *k = [NSMutableArray new];
    for (unsigned i = 0; i < b[0]; i++) [k addObject:[NSData dataWithBytes:b + 1 + 32 * i length:32]];
    return k;
}
// what = RCP_KEY: only the pipeline's key into tl_rcp.key (0 = there is none). RCP_SKIP: make sure the store has it.
// 1 = has it now, 2 = had it, 0 = cannot be made, -1 = nothing done, the process ends
static int nvmtl_rcp_make(NSData *r, NSArray<NVMTLLibrary *> *libs, uint8_t what) {
    const NSUInteger head = 1 + 32 * libs.count;
    if (!gNVMTLMainDevice || r.length <= head) return 0;
    NVMTLDevice *dev = (NVMTLDevice *)gNVMTLMainDevice;
    int ok = 0;
    @try {
        NSDictionary *j = [NSJSONSerialization JSONObjectWithData:[r subdataWithRange:NSMakeRange(head, r.length - head)] options:0 error:NULL];
        if (![j isKindOfClass:[NSDictionary class]]) return 0;
        NSError *e = nil;
        if (atomic_load(&g_rcp.stop)) return -1;
        if ([j[@"k"] isEqual:@"c"]) {
            NVMTLFunction *f = (NVMTLFunction *)nvmtl_rcp_fn(j[@"v"], libs);
            NSArray<NSNumber *> *g = j[@"g"];
            if (!f) return 0;
            tl_rcp = (nvmtl_rcp_state){ .mode = what == RCP_SKIP && g ? RCP_PLAIN : what };
            NVMTLComputePipelineState *ps = (NVMTLComputePipelineState *)[dev nvmtlBuildComputePSO:f archives:nil options:MTLPipelineOptionNone icb:NO askT:0 required:MTLSizeMake(0, 0, 0)
                                                 label:nil linkedFunctions:nil preloadedLibraries:nil captureBlob:NULL outKey:NULL error:&e];
            ok = what == RCP_KEY ? tl_rcp.have : tl_rcp.stored ? 2 : ps != nil;
            if (what != RCP_KEY && g.count == 3 && [ps isKindOfClass:[NVMTLComputePipelineState class]]) {
                const uint32_t l[3] = { g[0].unsignedIntValue, g[1].unsignedIntValue, g[2].unsignedIntValue };
                ok = nvmtl_compute_variant(&ps->_p, l) != VK_NULL_HANDLE;
            }
            if (ok == 1 && what != RCP_KEY) (void)nvmtl_function_reflection(f);
        } else {
            MTLRenderPipelineDescriptor *d = nvmtl_rcp_descriptor(j, libs);
            NSArray<NSNumber *> *s = j[@"d"];
            if (!d) return 0;
            const BOOL multi = s[6].boolValue; const uint32_t unit = s[7].unsignedIntValue;
            NSData *skey = [j[@"m"] dataUsingEncoding:NSUTF8StringEncoding];
            tl_rcp = (nvmtl_rcp_state){ .mode = what };
            if (skey) {
                NSArray<NSDictionary *> *st = [NSJSONSerialization JSONObjectWithData:skey options:0 error:NULL];
                if (![st isKindOfClass:[NSArray class]] || st.count != 2 ||
                    ![[NSJSONSerialization dataWithJSONObject:st options:NSJSONWritingSortedKeys error:NULL] isEqualToData:skey]) return 0;
                uint8_t key[32]; BOOL have = NO;
                (void)[dev nvmtlTryReplaySamplerVariant:d multiViewport:multi anyOffset:unit samplerKey:skey outKey:key hasKey:&have];
                ok = have ? (what == RCP_KEY ? 1 : tl_rcp.stored ? 2 : 0) : 0;
                if (have && what == RCP_SKIP && !ok) {
                    tl_rcp.mode = RCP_PLAIN;
                    NVMTLRenderPipelineState *base = (NVMTLRenderPipelineState *)[dev nvmtlBuildRenderPSO:d multiViewport:multi anyOffset:unit options:MTLPipelineOptionNone captureBlob:NULL outKey:NULL error:&e];
                    NSString *why = nil;
                    ok = [base isKindOfClass:[NVMTLRenderPipelineState class]] && nvmtl_sampler_variant_build(base, multi, st[0], st[1], key, skey, &why) != nil;
                }
            } else {
                id ps = [dev nvmtlBuildRenderPSO:d multiViewport:multi anyOffset:unit options:MTLPipelineOptionNone captureBlob:NULL outKey:NULL error:&e];
                ok = what == RCP_KEY ? tl_rcp.have : tl_rcp.stored ? 2 : ps != nil;
            }
            if (ok == 1 && what != RCP_KEY) {   // what a program asks for along with the pipeline
                (void)nvmtl_function_reflection((NVMTLFunction *)d.vertexFunction);
                if (d.fragmentFunction) (void)nvmtl_function_reflection((NVMTLFunction *)d.fragmentFunction);
            }
        }
        if (!ok && e) nvlog("recipe: cannot be made: %s", e.localizedDescription.UTF8String ?: "?");
    } @catch (NSException *x) { nvlog("recipe: refused: %s", x.reason.UTF8String ?: "?"); ok = 0;
        nvmtl_fsc_t *fsc = nvmtl_fsc_global(); if (fsc) nvmtl_fsc_inflight_drop_mine(nvmtl_fsc_inflight_table(fsc)); }
    @finally { tl_rcp.mode = RCP_NONE; }
    return ok;
}

// ---- writing: a pipeline was just compiled for the program ----
static NSArray *nvmtl_rcp_loaded(void) {
    os_unfair_lock_lock(&g_rcp.lock);
    NSArray *all = g_rcp.libs.allObjects;
    os_unfair_lock_unlock(&g_rcp.lock);
    return all;
}
static NVMTLLibrary *nvmtl_rcp_find(NSArray *all, NSData *key) {
    for (NVMTLLibrary *l in all) if ([nvmtl_library_content_key(l) isEqualToData:key]) return l;
    return nil;
}
// On the queue of the cache files. Kept only when the recipe leads to the same key: that refuses all that a recipe does not carry.
static void nvmtl_rcp_store(NSData *(^recipe)(void), const uint8_t *key) {
    NSData *want = [NSData dataWithBytes:key length:32];
    nvmtl_cache_io(^{
        static rcp_file f = { "", -1, -1, {0} }; static BOOL dead;
        if (dead) return;
        const uint32_t store = nvmtl_rcp_place(f.dir);
        NSData *r = store ? recipe() : nil;
        if (!r || r.length > RCP_ONE_MAX) return;
        NSArray *all = nvmtl_rcp_loaded(); NSMutableArray *libs = [NSMutableArray new];
        for (NSData *k in nvmtl_rcp_keys(r)) { NVMTLLibrary *l = nvmtl_rcp_find(all, k); if (!l) return; [libs addObject:l]; }
        if (nvmtl_rcp_make(r, libs, RCP_KEY) != 1 || memcmp(tl_rcp.key, want.bytes, 32) != 0) {
            const unsigned k = atomic_fetch_add(&g_rcp.refused, 1) + 1;
            if (!(k & (k - 1))) nvlog("recipe: %u pipelines cannot be described by a recipe", k);
            return;
        }
        static unsigned missed;   // once can be the lock: another process was stopped or slow while it held it
        if (rcp_add(&f, r.bytes, (uint32_t)r.length, store)) { atomic_fetch_add(&g_rcp.stored, 1); missed = 0; }
        else if (++missed == 3) { dead = YES; nvlog("recipe: cannot write %s/recipes.*, no more of them in this process", f.dir); }
    });
}
static void nvmtl_rcp_note_render(MTLRenderPipelineDescriptor *d, BOOL multi, uint32_t unit, NSData *skey, const uint8_t *key) {
    if (tl_rcp.mode || !nvmtl_rcp_wanted() || ((NVMTLFunction *)d.vertexFunction)->_hashSpirv) return;
    MTLRenderPipelineDescriptor *own = [d copy];   // its getters create objects on first use, and the encoders read the original
    nvmtl_rcp_store(^{ return nvmtl_rcp_of_render(own, multi, unit, skey); }, key);
}
static void nvmtl_rcp_note_compute(NVMTLFunction *f, const uint8_t *key) {
    if (tl_rcp.mode || !nvmtl_rcp_wanted()) return;
    nvmtl_rcp_store(^{ return nvmtl_rcp_of_compute(f, NULL); }, key);
}
static void nvmtl_rcp_note_group(nvk_pipeline *p, const uint32_t l[3]) {
    NVMTLComputePipelineState *ps = (__bridge NVMTLComputePipelineState *)p->ag_owner;
    if (!ps || ps->_variantMake || tl_rcp.mode || !p->has_pso_key || !nvmtl_rcp_wanted()) return;
    NVMTLFunction *f = ps->_origFunction ?: ps->_function;
    const uint32_t a = l[0], b = l[1], c = l[2];
    nvmtl_rcp_store(^{ return nvmtl_rcp_of_compute(f, (const uint32_t[3]){ a, b, c }); }, p->pso_key);
}

// ---- compiling ahead ----
static void nvmtl_rcp_after(double s, dispatch_block_t b) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(s * NSEC_PER_SEC)), g_rcp.q, b);
}
static BOOL nvmtl_rcp_on_battery(void) {     // no answer (a sandbox) = mains
    static BOOL bat; static uint64_t at;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (!at || now - at > 10 * NSEC_PER_SEC) {
        CFTypeRef i = IOPSCopyPowerSourcesInfo();
        CFStringRef t = i ? IOPSGetProvidingPowerSourceType(i) : NULL;
        bat = t && CFEqual(t, CFSTR(kIOPMBatteryPowerKey));
        if (i) CFRelease(i);
        at = now;
    }
    return bat;
}
// More than half of all cores in use since the last look. The load average lags by a minute, and right after an update many programs start at once.
static BOOL nvmtl_rcp_crowded(void) {
    static host_cpu_load_info_data_t was; static mach_port_t host; static BOOL crowded;
    host_cpu_load_info_data_t now; mach_msg_type_number_t n = HOST_CPU_LOAD_INFO_COUNT;
    if (!host) host = mach_host_self();
    if (host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&now, &n) != KERN_SUCCESS) return NO;
    natural_t all = 0;
    for (int i = 0; i < CPU_STATE_MAX; i++) all += now.cpu_ticks[i] - was.cpu_ticks[i];
    if (all < 20) return crowded;                            // the kernel answers with old numbers when it is asked often
    crowded = now.cpu_ticks[CPU_STATE_IDLE] - was.cpu_ticks[CPU_STATE_IDLE] < all / 2;
    was = now;
    return crowded;
}
// Seconds until the next look, 0 = go on now.
static double nvmtl_rcp_hold(void) {
    NSProcessInfo *p = NSProcessInfo.processInfo;
    if (p.lowPowerModeEnabled || p.thermalState >= NSProcessInfoThermalStateSerious) return 30;
    int level = 1; size_t n = sizeof level;
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &n, NULL, 0) == 0 && level > 1) return 30;
    const uint64_t last = atomic_load(&g_rcp_fg_last), now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (atomic_load(&g_rcp_fg) > 0 || (last && now - last < RCP_QUIET_MS * NSEC_PER_MSEC)) return RCP_QUIET_MS / 1e3;
    return 0;
}
// The program ends: nothing new, and what is being compiled may finish, with a real request's priority. The libraries clean up after
// themselves while the process exits, and a compiler that is still running then could crash.
static void nvmtl_rcp_exit(void) {
    if (atomic_exchange(&g_rcp.stop, 1)) return;             // registered twice
    if (g_rcp.pid != getpid()) return;                       // the child of a fork has no worker
    pthread_mutex_lock(&g_rcp.mu);
    // The compiler itself may have called exit(): its try stays as it is, like that of a crash.
    if (g_rcp.busy && !pthread_equal(g_rcp.worker, pthread_self())) {
        pthread_override_t o = pthread_override_qos_class_start_np(g_rcp.worker, QOS_CLASS_USER_INITIATED, 0);
        const uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 2 * NSEC_PER_SEC;
        for (uint64_t now; g_rcp.busy && (now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) < end; ) {
            struct timespec left = { (time_t)((end - now) / NSEC_PER_SEC), (long)((end - now) % NSEC_PER_SEC) };
            (void)pthread_cond_timedwait_relative_np(&g_rcp.cv, &g_rcp.mu, &left);
        }
        if (g_rcp.busy) { rcp_file f = { "", -1, -1, {0} }; if (nvmtl_rcp_place(f.dir)) rcp_done(&f, g_rcp.curAt, &g_rcp.cur, 0); rcp_close(&f); }   // counts: it may never end
        if (o) (void)pthread_override_qos_class_end_np(o);
    }
    pthread_mutex_unlock(&g_rcp.mu);
}
static void nvmtl_rcp_busy(BOOL on) {
    pthread_mutex_lock(&g_rcp.mu);
    g_rcp.busy = on; g_rcp.worker = pthread_self(); g_rcp.pid = getpid();
    if (!on) pthread_cond_broadcast(&g_rcp.cv);
    pthread_mutex_unlock(&g_rcp.mu);
}
static NSArray<NVMTLLibrary *> *nvmtl_rcp_libs(NSData *r) {
    NSMutableArray *libs = [NSMutableArray new];
    for (NSData *k in nvmtl_rcp_keys(r)) { NVMTLLibrary *l = [g_rcp.byKey objectForKey:k]; if (!l) return nil; [libs addObject:l]; }
    return libs.count ? libs : nil;
}
static void nvmtl_rcp_finish(void) {
    free(g_rcp.todo); free(g_rcp.list); g_rcp.todo = NULL; g_rcp.list = NULL; g_rcp.ntodo = g_rcp.at = 0;
    rcp_close(&g_rcp.file);
    g_rcp.started = NO;
    if (atomic_load(&g_rcp.made) && !atomic_load(&g_rcp.stop)) (void)nvmtl_fsc_flush(nvmtl_fsc_global());   // also reads what another process has compiled meanwhile
    nvlog("recipe: compiled ahead %u, present %u, failed %u", atomic_load(&g_rcp.made), atomic_load(&g_rcp.had), atomic_load(&g_rcp.failed));
}
static void nvmtl_rcp_step(void) {
    const uint32_t store = nvmtl_rcp_place(NULL);
    double pause = 0;
    @autoreleasepool {
        const uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        while (g_rcp.at < g_rcp.ntodo && !pause && !atomic_load(&g_rcp.stop)) {
            const double hold = nvmtl_rcp_hold();
            if (hold) {   // the big reasons are looked at ten times only: the next start of the program tries again
                if (hold < 1 || ++g_rcp.waits < 10) nvmtl_rcp_after(hold, ^{ nvmtl_rcp_step(); }); else nvmtl_rcp_finish();
                return;
            }
            const uint32_t i = g_rcp.todo[g_rcp.at++];
            const rcp_entry *e = &g_rcp.list[i];
            void *b = rcp_read(&g_rcp.file, e);
            NSData *r = b ? [NSData dataWithBytesNoCopy:b length:e->len freeWhenDone:YES] : nil;
            NSArray *libs = r ? nvmtl_rcp_libs(r) : nil;
            if (!libs || !rcp_claim(&g_rcp.file, i, e, store)) continue;
            static BOOL ready;
            if (!ready) { (void)nvmtl_xlate_ready(); atexit(nvmtl_rcp_exit); }   // runs before the clean-up of libraries loaded so far
            g_rcp.cur = *e; g_rcp.curAt = i;
            const uint64_t t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            nvmtl_rcp_busy(YES);
            const int how = nvmtl_rcp_make(r, libs, RCP_SKIP);
            rcp_done(&g_rcp.file, i, e, how);
            nvmtl_rcp_busy(NO);
            if (!ready) { ready = YES; atexit(nvmtl_rcp_exit); }                 // and of those the first compile loaded
            const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            atomic_fetch_add(how == 1 ? &g_rcp.made : how == 2 ? &g_rcp.had : &g_rcp.failed, 1);
            const BOOL crowded = nvmtl_rcp_crowded(), gentle = nvmtl_rcp_on_battery() || crowded;
            if (how != 2 || now - t0 > 5 * NSEC_PER_MSEC) pause = MAX(0.005, (double)(now - t) / 1e9 * (gentle ? 3 : 0.5));
        }
    }
    if (g_rcp.at < g_rcp.ntodo && !atomic_load(&g_rcp.stop)) nvmtl_rcp_after(pause, ^{ nvmtl_rcp_step(); });
    else nvmtl_rcp_finish();
}
// Which recipes belong to the libraries loaded by now and are not done for this store.
static void nvmtl_rcp_scan(void) {
    if (g_rcp.started) { nvmtl_rcp_after(RCP_START_S, ^{ nvmtl_rcp_scan(); }); return; }   // one round at a time
    os_unfair_lock_lock(&g_rcp.lock);
    g_rcp.scan = NO;
    NSArray *all = g_rcp.libs.allObjects;
    os_unfair_lock_unlock(&g_rcp.lock);
    if (g_rcp.noFile || atomic_load(&g_rcp.stop) || !nvmtl_fsc_global_if_init()) return;   // no store opened yet: nvmtl_rcp_kick comes with it
    const uint32_t store = nvmtl_rcp_place(g_rcp.file.dir);
    char path[1100];
    if (!store || !rcp_path(&g_rcp.file, "recipes.list", path) || access(path, F_OK) != 0) { g_rcp.noFile = YES; return; }
    if (!g_rcp.byKey) g_rcp.byKey = [NSMapTable strongToWeakObjectsMapTable];
    static NSMutableSet<NSData *> *seen;
    if (!seen) seen = [NSMutableSet new];
    const NSUInteger before = seen.count;
    for (NVMTLLibrary *l in all) { NSData *key = nvmtl_library_content_key(l); if (key) { [g_rcp.byKey setObject:l forKey:key]; [seen addObject:key]; } }
    if (seen.count == before || !rcp_begin(&g_rcp.file, false)) return;   // nothing new was loaded
    rcp_end(&g_rcp.file);
    uint32_t n = 0, k = 0;
    rcp_entry *e = rcp_list(&g_rcp.file, &n);
    uint32_t *todo = e ? malloc(n * sizeof *todo) : NULL;
    if (todo && rcp_unfinished(e, n, store) >= RCP_CRASHES) { nvlog("recipe: two compiles never came back, none ahead of time with this driver"); n = 0; g_rcp.noFile = YES; }
    for (uint32_t i = 0; todo && i < n; i++) {
        if (e[i].store == store && (!e[i].tries || e[i].tries >= RCP_TRIES)) continue;
        void *b = rcp_read(&g_rcp.file, &e[i]);
        if (b && nvmtl_rcp_libs([NSData dataWithBytesNoCopy:b length:e[i].len freeWhenDone:NO])) todo[k++] = i;
        free(b);
    }
    if (!k) { free(todo); free(e); rcp_close(&g_rcp.file); return; }
    nvlog("recipe: %u of %u to be compiled ahead", k, n);
    g_rcp.list = e; g_rcp.todo = todo; g_rcp.ntodo = k; g_rcp.at = 0; g_rcp.waits = 0; g_rcp.started = YES;
    nvmtl_rcp_step();
}
static void nvmtl_rcp_kick(void) {
    if (!nvmtl_rcp_wanted()) return;
    os_unfair_lock_lock(&g_rcp.lock);
    const BOOL go = !g_rcp.scan && !g_rcp.noFile && g_rcp.libs.count;
    if (go) g_rcp.scan = YES;
    os_unfair_lock_unlock(&g_rcp.lock);
    if (go) nvmtl_rcp_after(RCP_START_S, ^{ nvmtl_rcp_scan(); });
}
static void nvmtl_rcp_library(id lib) {
    if (!lib || !nvmtl_rcp_wanted()) return;
    os_unfair_lock_lock(&g_rcp.lock);
    if (!g_rcp.libs) g_rcp.libs = [NSPointerArray weakObjectsPointerArray];
    if (g_rcp.libs.count >= MAX(g_rcp.trim, 64u)) {   // some programs make the same library for every picture
        [g_rcp.libs addPointer:NULL]; [g_rcp.libs compact];   // compact does nothing unless a NULL was added
        g_rcp.trim = g_rcp.libs.count * 2;
    }
    [g_rcp.libs addPointer:(__bridge void *)lib];
    os_unfair_lock_unlock(&g_rcp.lock);
    nvmtl_rcp_kick();
}

// ---- for filling the shared store (gallery) and the tests ----
// One recipe on this thread; a system library that is not loaded yet is loaded. key != NULL: only its pipeline key.
// Same results as nvmtl_rcp_make; -2 = a library is not there or is another version.
__attribute__((visibility("default")))
int nvmtl_recipe_run(const void *recipe, size_t bytes, uint8_t *key) {
    @autoreleasepool {
        NSData *r = [NSData dataWithBytes:recipe length:bytes];
        NSArray<NSData *> *keys = nvmtl_rcp_keys(r);
        const NSUInteger head = 1 + 32 * keys.count;
        if (!keys || !gNVMTLMainDevice) return -2;
        NSArray *all = nvmtl_rcp_loaded(); NSMutableArray *libs = [NSMutableArray new];
        for (NSUInteger i = 0; i < keys.count; i++) {
            NVMTLLibrary *l = nvmtl_rcp_find(all, keys[i]);
            if (!l) {
                NSDictionary *j = [NSJSONSerialization JSONObjectWithData:[r subdataWithRange:NSMakeRange(head, r.length - head)] options:0 error:NULL];
                NSArray *paths = [j isKindOfClass:[NSDictionary class]] ? j[@"p"] : nil;
                NSString *p = i < paths.count ? paths[i] : nil;
                id x = [p hasPrefix:@"/System/"] ? [(id<MTLDevice>)gNVMTLMainDevice newLibraryWithURL:[NSURL fileURLWithPath:p] error:NULL] : nil;
                l = x ? nvmtl_rcp_find(@[x], keys[i]) : nil;
            }
            if (!l) return -2;
            [libs addObject:l];
        }
        const int ok = nvmtl_rcp_make(r, libs, key ? RCP_KEY : RCP_SKIP);
        if (key) memcpy(key, tl_rcp.key, 32);
        return ok;
    }
}
__attribute__((visibility("default")))
void nvmtl_recipe_stats(unsigned out[6]) {   // compiled ahead, present, failed, written, refused, compiles of the program itself
    out[0] = atomic_load(&g_rcp.made); out[1] = atomic_load(&g_rcp.had); out[2] = atomic_load(&g_rcp.failed);
    out[3] = atomic_load(&g_rcp.stored); out[4] = atomic_load(&g_rcp.refused); out[5] = atomic_load(&g_rcp_fg_count);
}

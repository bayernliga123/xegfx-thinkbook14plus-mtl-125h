/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

#pragma once
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <os/lock.h>
#include <pthread.h>
#include "nvmtl_vk.h"
#include "nvmtl_gfx_opt.h"

/* Fast recursive command-buffer state mutex replacing @synchronized([NVMTLCommandBuffer class]) (r56):
 * eliminates global ObjC sync-data hash-table lookup + exception unwinding on commit/advance/ahead paths. */
static inline pthread_mutex_t *nvmtl_cb_mutex(void) {
    static pthread_mutex_t mtx;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pthread_mutexattr_t attr;
        pthread_mutexattr_init(&attr);
        pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
        pthread_mutex_init(&mtx, &attr);
        pthread_mutexattr_destroy(&attr);
    });
    return &mtx;
}
static inline void nvmtl_cb_lock(void) { pthread_mutex_lock(nvmtl_cb_mutex()); }
static inline void nvmtl_cb_unlock(void) { pthread_mutex_unlock(nvmtl_cb_mutex()); }
#include "nvmtl_cmd_refusal.h"
#include "nvmtl_yuv422.h"

enum { NVMTL_FC_BYTES = 32 };   /* the widest function constant: long4, ulong4 */
static inline NSMutableData *nvmtl_fc_storage(NSUInteger count) {
    const NSUInteger stride = 2 * sizeof(uint32_t) + sizeof(void *) + NVMTL_FC_BYTES;
    if (!count || count > NSUIntegerMax / stride) return nil;
    return [NSMutableData dataWithLength:count * stride];
}
void nvmtl_track_surface(IOSurfaceRef surface);

/* Stack-packed 7-field IOSurface backing cache key: avoids NSArray's count-only hash collision. */
static inline NSData *nvmtl_surf_key_data(uint32_t sid, NSUInteger plane, size_t w, size_t h,
                                          uint32_t bpp, int a8, int wantStex) {
    const uint64_t k7[7] = {
        (uint64_t)sid,
        (uint64_t)plane,
        (uint64_t)w,
        (uint64_t)h,
        (uint64_t)bpp,
        (uint64_t)(uint32_t)a8,
        (uint64_t)(wantStex != 0),
    };
    return [NSData dataWithBytes:k7 length:sizeof k7];
}
/* Query MTLTextureDescriptorSPI.isDrawable so CoreImage flips CAMetalLayer drawables upright. */
static inline BOOL nvmtl_desc_is_drawable(MTLTextureDescriptor *d) {
    SEL s = sel_registerName("isDrawable");
    return d && [d respondsToSelector:s] && ((BOOL (*)(id, SEL))objc_msgSend)(d, s);
}
// Samples that a pipeline descriptor's sampleMask switches off. Metal's public headers leave the property out; WebKit sets it for WebGPU.
static inline uint32_t nvmtl_samples_off(id d) {
    const SEL s = NSSelectorFromString(@"sampleMask");
    return d && [d respondsToSelector:s] ? ~(uint32_t)((NSUInteger (*)(id, SEL))objc_msgSend)(d, s) : 0;
}
static inline void nvmtl_set_samples_off(id d, uint32_t off) {
    const SEL s = NSSelectorFromString(@"setSampleMask:");
    if (off && [d respondsToSelector:s]) ((void (*)(id, SEL, NSUInteger))objc_msgSend)(d, s, ~(NSUInteger)off);
}
/* A Vulkan 1D image supports both Metal 1D view types; non-array 1D views select one slice. */
static inline BOOL nvmtl_texture_view_type_supported(uint32_t srcType, MTLTextureType dstType, NSUInteger sliceCount) {
    if (!sliceCount) return NO;
    if (dstType == MTLTextureType1D || dstType == MTLTextureType1DArray)
        return srcType <= 1u && (dstType != MTLTextureType1D || sliceCount == 1);
    if (dstType == MTLTextureType2DMultisample) return srcType == 4u || srcType == 8u;
    if (dstType == MTLTextureType2DMultisampleArray) return srcType == 8u;
    if (srcType == 4u || srcType == 8u) return NO;
    if (dstType == MTLTextureType3D) return srcType == 7u;
    return YES;
}
/* Parse (and optionally memoize on immutable AIR text) MTL_FC_INIT_ metadata rows. */
static inline NSArray<NSDictionary *> *nvmtl_air_fc_rows_ex(NSString *air, BOOL cacheable, NSUInteger *rows) {
    static NSRegularExpression *row, *any; static dispatch_once_t once;
    dispatch_once(&once, ^{
        row = [NSRegularExpression regularExpressionWithPattern:@"^![0-9]+ = !\\{[^\\n]*\\.MTL_FC_INIT_[^\\n]*, !\"([^\"]+)\", !\"([^\"]+)\", i32 ([0-9]+), i1 (true|false)\\}$" options:NSRegularExpressionAnchorsMatchLines error:NULL];
        any = [NSRegularExpression regularExpressionWithPattern:@"^![0-9]+ = !\\{[^\\n]*\\.MTL_FC_INIT_" options:NSRegularExpressionAnchorsMatchLines error:NULL];
    });
    if (rows) *rows = 0;
    if (!air.length) return @[];
    static char kMemo;
    NSArray *memo = cacheable ? objc_getAssociatedObject(air, &kMemo) : nil;
    if (memo.count == 2) { if (rows) *rows = [memo[1] unsignedIntegerValue]; return memo[0]; }
    NSMutableArray *out = [NSMutableArray new];
    NSRange all = NSMakeRange(0, air.length);
    const NSUInteger nrows = [any numberOfMatchesInString:air options:0 range:all];
    if (rows) *rows = nrows;
    for (NSTextCheckingResult *r in [row matchesInString:air options:0 range:all])
        [out addObject:@{ @"type": [air substringWithRange:[r rangeAtIndex:1]], @"name": [air substringWithRange:[r rangeAtIndex:2]],
                          @"index": @([[air substringWithRange:[r rangeAtIndex:3]] longLongValue]),
                          @"required": @([[air substringWithRange:[r rangeAtIndex:4]] isEqualToString:@"true"]) }];
    NSArray *answer = [out copy];
    if (cacheable) objc_setAssociatedObject(air, &kMemo, @[answer, @(nrows)], OBJC_ASSOCIATION_RETAIN);
    return answer;
}
@class NVMTLHeap, NVMTLCommandBuffer;
@interface NVMTLBuffer : NSObject <MTLBuffer> { @public nvk_buffer _b; MTLStorageMode _storage; NVMTLHeap *_heap; NSUInteger _heapOffset;
    void *_hostPtr; size_t _hostLen; id _hostDealloc; id _bufferSurface;
    NVMTLBuffer *_rowSource; size_t _rowSourceOff, _rowHostPitch, _rowGPUPitch, _rowBytes, _rowCount;
    NVMTLHeap *_subHeap; NSUInteger _subCharge; BOOL _aliased;
    nvk_buffer _shadow; int _syncOut; int _zshadow;
    NSUInteger _dirtyLo, _dirtyHi; } @end
#include <sched.h>
static inline void nvmtl_buf_settle(NVMTLBuffer *b) {
    if (!__atomic_load_n(&b->_zshadow, __ATOMIC_ACQUIRE)) return;
    int owed = 1;
    if (__atomic_compare_exchange_n(&b->_zshadow, &owed, 2, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        if (b->_shadow.map) memset(b->_shadow.map, 0, b->_shadow.size);
        __atomic_store_n(&b->_zshadow, 0, __ATOMIC_RELEASE); return; }
    while (__atomic_load_n(&b->_zshadow, __ATOMIC_ACQUIRE) == 2) sched_yield();
}
static inline void *nvmtl_buf_cpu(NVMTLBuffer *b) { nvmtl_buf_settle(b); return b->_shadow.map ? b->_shadow.map : b->_b.map; }
@interface NVMTLHostBuf : NSObject {
  @public nvk_buffer _buf; uintptr_t _base; size_t _alloc; uint32_t _sid;
}
@end
@protocol MTLTextureImplementation <MTLTexture> @end   // Metal's own; render pass descriptors refuse a texture without it under API validation
@interface NVMTLTexture : NSObject <MTLTexture, MTLTextureImplementation> {
  @public nvk_image _i; nvk_queue *_q; IOSurfaceRef _surf; MTLPixelFormat _fmt; NSUInteger _plane;
  NVMTLHeap *_heap; NSUInteger _heapOffset;
  NVMTLHeap *_subHeap; NSUInteger _subCharge;
  BOOL _aliased;
  NVMTLTexture *_parent;
  void *_sampledDepthView, *_cubeFaces;
  void **_levelViews;   /* A8 also needs a distinct storage view at level zero */
  void *_ownView;
  uint32_t _mips;
  NVMTLTexture *_viewParent;
  uint32_t _viewType, _viewSlices, _relativeLevel, _relativeSlice;
  uint32_t _baseSlice, _baseLevel;
  uint32_t _surfSeed, _surfGen; BOOL _surfSynced, _surfOwned;
  nvk_buffer _vramBuf; BOOL _vramOn;
  NVMTLHostBuf *_hostBufOwner;
  nvk_buffer _hostBuf; int8_t _hostState;   // the surface's own pages imported (Intel/AMD); -1 refused
  BOOL _hostImg;   // the image itself lives in those pages: no copies in or out
  BOOL _xescaleTiled; // optimal-tiled (Tile4 + CCS) WindowServer scaled composite target; companion holds scanout pixels
  BOOL _xescaleNeedsReadback; // non-scanout _xescaleTiled surface whose host import was refused -> fall back to nvmtlSurfaceOut
  BOOL _wsInternalCompanion; // private WindowServer NVMTLScaleCompanion scanout backing (never seed-observed by macOS APIs)
  IOSurfaceRef _wsCompSurf; uint32_t _wsCompSid; // unprotected scanout companion for capture-protected WindowServer swapchain surfaces
  uint32_t _wsNativeFrames;
  BOOL _wsScanoutPinned;
  int8_t _wsShot;   // 0 not asked, 1 the IOSurface of a WindowServer window shot, -1 not
  nvmtl_ws_bg_state _wsBg;
  os_unfair_lock _wsBgLock;
  uint64_t _wsWakeEpoch;
  uint32_t _surfSid;
  nvmtl_iosurf_sig _surfSig;
  BOOL _surfSigValid;
  void *_pinPrev;
  void *_pinNext;
  uint8_t _pinInList;
  _Atomic uint64_t _selfWriteTag;
  _Atomic uint32_t _gpuWrites;   // parts that the GPU has and that write this image, which is a copy of a surface
  uint64_t _pinLastUseNs;
  _Atomic uint64_t _uniqueId;
  BOOL _stex;
  BOOL _rtPoolable; _Atomic BOOL _rtFresh; BOOL _isDepthPool; int _rtStale; uint32_t _rtLevels; size_t _rtBytes;   // see nvmtl_rt_claim
  uint32_t _depthAspect;
  uint64_t _resid;
  NSUInteger _usage;
  NVMTLBuffer *_backBuf; NSUInteger _backOff, _backBPR;
}
- (nvk_image *)nvi;
- (nvk_image *)nvimg;
- (void *)nvview;
- (void *)nvsampleview;
- (void *)nvCubeFaces;
- (void)nvmtlSurfaceIn;
- (void)nvmtlSurfaceInFor:(NVMTLCommandBuffer *)cb;   // nothing is copied over the write of an earlier committed buffer
- (BOOL)nvmtlSurfaceOut;
- (BOOL)nvmtlSurfaceOutDirtied:(BOOL)dirtied;
- (BOOL)nvmtlSurfaceOutDirtied:(BOOL)dirtied bumpSeed:(BOOL)bumpSeed outSeed:(uint32_t *)outSeed;
- (void)nvmtlSurfaceOutRecordSeed:(uint32_t)seed;
- (void *)nvLevelView:(uint32_t)level;
- (void)nvmtlDropLevelViews;
@end
static inline BOOL nvmtl_srgb8(MTLPixelFormat f) {
    return f == MTLPixelFormatRGBA8Unorm_sRGB || f == MTLPixelFormatBGRA8Unorm_sRGB;
}
// Goes with a storage view into the binding table: nvLevelView makes the views of the other levels from it.
static inline void *nvmtl_level_token(NVMTLTexture *nt) {
    return nt && (nt->_stex || nvmtl_srgb8(nt->_fmt)) && (nt->_parent ? nt->_mips : nt->_i.mips) > 1 ? (__bridge void *)nt : NULL;
}
static inline void *nvmtl_cube_token(NVMTLTexture *nt) {
    return (nt->_parent ? nt->_viewType : nt->_i.mtl_type) == MTLTextureTypeCube ? (__bridge void *)nt : NULL;
}
#define NVMTL_CTEX_SLOTS 128u
@interface NVMTLFunction : NSObject <MTLFunction> { @public NSData *_spirv; NSString *_fname; NSString *_stage; NSString *_air; NSDictionary *_fc; NSArray *_embedded; unsigned char _bcHash[32]; BOOL _bcHashed, _appleGL;
  NSData *_airBitcode; uint32_t _airFlags; uint8_t _stageKey[32], _codeHash[32]; BOOL _stageKeyValid, _codeHashed;
  NSDictionary *_refl; NSDictionary *_airNames; NSArray *_arguments;
  NSArray *_staticSamplersCached; NSArray *_embeddedPlanCached;
  uint64_t _writeTexMask[2]; int8_t _writeTexState;
  uint8_t _mtlbTypeTag; BOOL _isLinked, _hashSpirv, _emptyBindings, _meshVertex;
  BOOL _argsRaw;     // nvmtl_fn_argument_air could not apply the function constants
  NSData *_reflKey;   // 32 bytes, see nvmtl_fn_refl_key; nil = its own key
  id _lib; id _fcv; NSString *_specName, *_stageInLayout; BOOL _needsLink; } @end
NSString *nvmtl_fn_air(NVMTLFunction *fn);
NSString *nvmtl_fn_argument_air(NVMTLFunction *fn);
BOOL nvmtl_fn_bitcode_hash(NVMTLFunction *fn, uint8_t out[32]);
BOOL nvmtl_fn_stage_key(NVMTLFunction *fn, uint8_t out[32]);
BOOL nvmtl_fn_refl_key(NVMTLFunction *fn, uint8_t out[32]);
BOOL nvmtl_fn_ensure_spirv(NVMTLFunction *fn, NSError **error);
enum { NVMTL_AIRF_KNOWN = 1, NVMTL_AIRF_DYLD_TABLE = 2, NVMTL_AIRF_ISECT_TABLE = 4, NVMTL_AIRF_VFT_TABLE = 8 };
uint32_t nvmtl_air_bitcode_flags(NSData *air);
BOOL nvmtl_linked_functions_has_any(MTLLinkedFunctions *lf);
NSArray *nvmtl_linked_all_table_fns(MTLLinkedFunctions *lf);
void nvmtl_ram_caches_clear(void);
void nvmtl_ram_cache_stats(uint64_t *lib_hits, uint64_t *lib_misses, uint64_t *pso_hits, uint64_t *pso_misses);
BOOL nvmtl_archive_fetch_pso_binary(NSArray *archives, const uint8_t key[32], NSData **outBlob);
// Functions, stitched libraries and mesh pipelines are listed in an archive by key; their code comes from the shader store.
BOOL nvmtl_archive_lists(NSArray *archives, NSString *key);
NSString *nvmtl_archive_function_key(id<MTLFunction> f);
NSString *nvmtl_archive_stitched_key(MTLStitchedLibraryDescriptor *d);
NSError *nvmtl_archive_miss_error(NSString *what);
@class NVMTLComputePipelineState;
NVMTLComputePipelineState *nvmtl_compute_with_strides(NVMTLComputePipelineState *base, NSDictionary<NSNumber *, NSNumber *> *strides);
BOOL nvmtl_archive_fetch_function_spv(NSArray *archives, const uint8_t key[32], NSData **outSpv);
void nvmtl_archive_seed_refl(NSArray *archives, NVMTLFunction *fn);
BOOL nvmtl_compute_render_pso_key(MTLRenderPipelineDescriptor *d, NVMTLFunction *vf, NVMTLFunction *ff,
                                  const void *rt_, const void *vin_, uint32_t samples, uint32_t a8mask,
                                  const void *td_, uint8_t out_key[32]);
BOOL nvmtl_compute_compute_pso_key(NVMTLFunction *f, uint8_t out_key[32]);
// NVMTLRecipe.m. Its thread builds pipelines with a mode set: RCP_KEY stops when the key is known, RCP_SKIP also when the store has the
// pipeline, RCP_PLAIN builds. Such a build is no compile of the program: not noted, not counted, not kept in the RAM cache.
enum { RCP_NONE = 0, RCP_KEY, RCP_SKIP, RCP_PLAIN };
typedef struct { uint8_t mode; BOOL have, stored; uint8_t key[32]; } nvmtl_rcp_state;
extern _Thread_local nvmtl_rcp_state tl_rcp;
extern _Atomic int g_rcp_fg;
extern _Atomic unsigned g_rcp_fg_count;
extern _Atomic uint64_t g_rcp_fg_last;
static inline int nvmtl_rcp_fg_begin(void) {
    if (tl_rcp.mode) return 0;
    atomic_fetch_add_explicit(&g_rcp_fg, 1, memory_order_relaxed); atomic_fetch_add_explicit(&g_rcp_fg_count, 1, memory_order_relaxed);
    return 1;
}
static inline void nvmtl_rcp_fg_end(const int *on) {
    if (!*on) return;
    atomic_store_explicit(&g_rcp_fg_last, clock_gettime_nsec_np(CLOCK_UPTIME_RAW), memory_order_relaxed);
    atomic_fetch_sub_explicit(&g_rcp_fg, 1, memory_order_relaxed);
}
// From here to the end of the block the program waits for a compile: nothing is started ahead of time meanwhile.
#define NVMTL_COMPILE_OF_PROGRAM __attribute__((cleanup(nvmtl_rcp_fg_end), unused)) const int rcp_fg_here = nvmtl_rcp_fg_begin()
BOOL nvmtl_fn_must_link(NVMTLFunction *fn);
BOOL nvmtl_compute_compute_pso_key_ex(NVMTLFunction *f, MTLLinkedFunctions *lf, NSArray *dylibs, uint8_t out_key[32]);
NSDictionary *nvmtl_function_reflection(NVMTLFunction *function);
NSDictionary *nvmtl_air_names(NVMTLFunction *function);
uint64_t nvmtl_resid_for_texture(id t);
void nvmtl_resid_texture_gone(uint64_t token);
uint64_t nvmtl_resid_for_sampler(id s);
@interface NVMTLType : NSObject { @public MTLDataType _dataType; } @end
@interface NVMTLVertexAttribute : NSObject { @public NSString *_name; NSUInteger _index; MTLDataType _dataType; BOOL _patch, _controlPoint; } @end
// subclasses of the public reflection classes: apps tell them apart with isKindOfClass:
@interface NVMTLTextureReferenceType : MTLTextureReferenceType { @public MTLDataType _dataType; MTLDataType _texDataType; MTLTextureType _texType; MTLBindingAccess _access; BOOL _depth; } @end
@interface NVMTLStructType : MTLStructType { @public MTLDataType _dataType; NSArray *_members; NSUInteger _argSpan; } @end
@interface NVMTLPointerType : MTLPointerType { @public MTLDataType _dataType; MTLDataType _elem; MTLBindingAccess _access; NSUInteger _align, _size; BOOL _isArgBuf; NVMTLStructType *_elemStruct; } @end
@interface NVMTLArrayType : MTLArrayType { @public MTLDataType _dataType; NSUInteger _length, _stride; MTLDataType _elem; NVMTLStructType *_elemStruct; NVMTLArrayType *_elemArray;
  NSUInteger _argStride; NVMTLTextureReferenceType *_texRef; NVMTLPointerType *_ptr; } @end
@interface NVMTLStructMember : MTLStructMember { @public NSString *_name; NSUInteger _offset; MTLDataType _dataType; NSUInteger _argIndex; NVMTLArrayType *_array;
  NVMTLStructType *_struct; NVMTLTextureReferenceType *_texRef; NVMTLPointerType *_ptr; } @end
@interface NVMTLArgument : NSObject { @public NSString *_name; MTLArgumentType _type; MTLBindingAccess _access; NSUInteger _index; BOOL _active;
  NSUInteger _arrayLength, _bufAlign, _bufSize; MTLDataType _bufDataType; NVMTLStructType *_bufStruct; NVMTLPointerType *_bufPtr;
  MTLTextureType _texType; MTLDataType _texDataType; BOOL _depth; NVMTLFunction *_src; } @end
@interface NVMTLRenderPipelineReflection : NSObject { @public NSArray *_v, *_f, *_o, *_m; } @end
@interface NVMTLComputePipelineReflection : NSObject { @public NSArray *_a; } @end
NSArray<NVMTLArgument *> *nvmtl_arguments_for_function(NVMTLFunction *fn);
NVMTLArgument *nvmtl_argument_for_buffer(NVMTLFunction *fn, NSUInteger index);
id nvmtl_render_reflection(MTLRenderPipelineDescriptor *d);
id nvmtl_compute_reflection(id<MTLFunction> fn);
id<MTLFunction> nvmtl_link_kernel(MTLComputePipelineDescriptor *d, NSError **err);
id<MTLFunction> nvmtl_link_stage(id<MTLFunction> k, MTLLinkedFunctions *lf, NSArray *dylibs, NSError **err);
void nvmtl_render_keep_linked(id ps, id<MTLFunction> vf, id<MTLFunction> ff);
void nvmtl_render_keep_mesh(id ps, id from);
void nvmtl_note_compile_dylibs(id lib, NSArray *libraries);
struct CC_SHA256state_st;
NSString *nvmtl_library_file(id lib);
BOOL nvmtl_mtlb_imports_relative(NSData *raw);
void nvmtl_hash_fn_dylibs(struct CC_SHA256state_st *ctx, NVMTLFunction *fn, NSArray *dylibs);
id nvmtl_new_dylib(id<MTLLibrary> lib, NSError **err);
BOOL nvmtl_mtlb_is_dylib(NSData *raw);
id nvmtl_new_dylib_url(NSURL *url, NSError **err);
id nvmtl_new_binary_archive(MTLBinaryArchiveDescriptor *d, NSError **err);
NSString *nvmtl_archive_refusal(NSArray *archives, NSString *key);
NSString *nvmtl_archive_key_compute(id<MTLFunction> f);
NSString *nvmtl_archive_key_render(MTLRenderPipelineDescriptor *d);
static inline uint32_t nvmtl_vk_layers_for_desc(uint32_t t, uint32_t n, uint32_t depth) { return t == 7 ? (depth ? depth : 1u) : nvmtl_vk_layers_for_type(t, n); }

@interface NVMTLArgumentEncoder : NSObject <MTLArgumentEncoder> {
  @public NSArray<NSDictionary *> *_fields; NSDictionary *_fieldByIndex;
  int64_t *_offAt; NSUInteger _offN, _encodedLength;
  NVMTLBuffer *_dst; NSUInteger _dstOffset; NSString *_label;
  NSUInteger _airSize, _airAlign;
} @end
void nvmtl_argenc_prebuild(NVMTLArgumentEncoder *e);
extern id gNVMTLMainDevice;
void nvmtl_ws_on_display_wake(void);
BOOL nvmtl_ws_query_hdmi_online(void);
uint64_t nvmtl_display_wake_epoch(void);
@interface NVMTLLibrary : NSObject <MTLLibrary> { @public NSDictionary<NSString *, NSData *> *_fns; NSMutableDictionary<NSString *, NSData *> *_compiledFns; NSDictionary<NSString *, NSString *> *_stages, *_airs; NSArray<NSString *> *_externs;
  NSDictionary<NSString *, NSNumber *> *_airFlags; NSData *_libKey;
  NSData *_raw; id _appleTwin; BOOL _twinTried; NSString *_rawPath; } @end
typedef struct { uint16_t v[16], f[16]; __unsafe_unretained id sel; } nvmtl_sv_fast_t;
@interface NVMTLRenderPipelineState : NSObject <MTLRenderPipelineState> { @public nvk_pipeline _p;
  NVMTLRenderPipelineState *_multiViewportPSO, *_inputPSO[5];   // offset units 1, 2 and dynamic pull with units 0, 1, 2
  NSMutableDictionary *_passVariants;   // built for passes that bind something else than the pipeline names: nvmtlFitPipeline
  uint32_t _anyUnit;
  NSString *_vname, *_fname, *_blend, *_vdesc; MTLRenderPipelineDescriptor *_descriptor; NSMutableDictionary *_samplerVariants;
  NVMTLFunction *_linkedVert, *_linkedFrag; __unsafe_unretained NVMTLFunction *_vertFnCached, *_fragFnCached; /* owned by _descriptor; encoders on several threads fill them */ uint32_t _a8mask;
  nvmtl_sv_fast_t _svFast[4]; uint8_t _svFastN, _svFastNext; os_unfair_lock _svLock; } @end
@class NVMTLResSet;
@interface NVMTLCommandQueue : NSObject <MTLCommandQueue> {
  @public nvk_queue _q; id _dev; id _completionQueue; dispatch_queue_t _callbackOrderQueue; NSMutableArray *_reservations; dispatch_semaphore_t _capacity; NSUInteger _capacityCount;
  NSUInteger _gpuPriority, _bgGpuPriority; BOOL _hasGpuPriority, _hasBgGpuPriority;
  NSMutableArray *_heldBuffers;
  _Atomic int _presentInflight;
  _Atomic uint32_t _ewmaGpuUs;
  _Atomic int _holdTimerArmed;
} @end
void nvmtl_flush_held_queue(NVMTLCommandQueue *q);
void nvmtl_flush_all_held_queues(void);
BOOL nvmtl_has_held_queues(void);
/* Marks the IOSurfaces a command buffer reads as in use until its GPU work is done, as Apple's drivers do.
 * Without it a CVPixelBufferPool hands a frame back to the video decoder while the GPU still reads it. */
@interface NVMTLSurfaceUse : NSObject { @public NSMutableSet *_surfs; BOOL _armed; }
- (void)add:(IOSurfaceRef)surf;
- (void)arm;   // at commit: holding earlier deadlocks callers that wait for use count 0 before committing (GL flush)
@end
@interface NVMTLCommandBuffer : NSObject <MTLCommandBuffer> {
  NSMutableDictionary *_userDictionary;
  @public NSError *_cbError; nvk_cmdbuf _c; NVMTLCommandQueue *_queue; BOOL _committed, _commitMarking, _partsRetiring; BOOL _capacityHeld; MTLCommandBufferStatus _cbstatus;   // <wtl>
  BOOL _recordingUnavailable;
  NVMTLTexture *_present;
  NSMutableArray *_presentations;
  NSMutableArray *_handlers;
  NSMutableArray *_scratch;
  NSMutableSet *_resources;
  NVMTLResSet *_writeResources;
  NSMutableSet *_surfDirty, *_y422Outputs;
  NVMTLSurfaceUse *_surfUse;
  NSMutableSet *_surfOverwrites; // contents defined by writes recorded in this command buffer
  NSMutableSet<NVMTLTexture *> *_surfCopied; // what it uses of images that are copies of a surface: asked again before the GPU gets them
  BOOL _surfDeferred; // some of them were not copied while it was recorded, so nvmtl_images_submitting has to, even if the kernel has stopped taking jobs since
  unsigned _nEnc, _nEnd, _nHandlers, _nStatus, _nEnqueue, _nLabel, _nPresent, _nWait;
  unsigned _nEncSealed;
  CFTimeInterval _gpuStart, _gpuEnd;
  CFTimeInterval _legacyKernelStart, _legacyKernelEnd;
  nvmtl_gpu_interval _gpuTiming; BOOL _gpuTimingSeen, _gpuTimingInvalid; uint64_t _hostStartNs, _hostEndNs;
  uint64_t _wsCommitNs;   // <wsmark> commit time, CLOCK_UPTIME_RAW (WindowServer frame breakdown)
  NSMutableArray *_parts, *_scheduledHandlers, *_cgScheduledHandlers, *_rtPending;
  NSMutableIndexSet *_cgOrder;   // where the handlers of Core Graphics stand among all scheduled handlers
  NSUInteger _nextPart;
  NSUInteger _nextSubmit;
  id _reservation;
  NSCondition *_completionCondition;
  dispatch_group_t _callbackGroup, _scheduledGroup, _presentGroup;
  BOOL _wasScheduled, _executionDone, _completionReady, _deferPresent, _cgWait;
  BOOL _uncappedHostPresent, _earlyPresentInflight, _allPartsForeignMarked, _held;
  NSMutableArray *_signals;
  NSMutableArray *_waits;
  NSMutableArray *_icbRanges;   // [buffer, offset, the bytes used, what they are]: see nvmtlReadNow
  uint64_t _cbDirtyId, _writeOrder;
  nvmtl_cb_dirty_map _dirtyMap;
  os_unfair_lock _foreignLock;
  uint32_t _foreignMarked[NVMTL_FOREIGN_BUF_SIDS];
  uint32_t _nForeignMarked;
  uint32_t _sampledForeign[NVMTL_FOREIGN_BUF_SIDS];
  uint32_t _nSampledForeign;
  uint32_t _sampledForeignLast;
  uint64_t _sampledForeignBloom;
}
- (void)nvmtlReserveQueue;
- (void)nvmtlReleaseReservation;
- (void)nvmtlRecordWait:(id)event value:(uint64_t)value;
- (void)nvmtlRecordSignal:(id)event value:(uint64_t)value;
- (void)nvmtlSubmitWithEvents;
- (void)nvmtlSubmitInlineAndPump;
- (BOOL)nvmtlAdvancePart;
- (BOOL)nvmtlSubmitAhead;
- (void)nvmtlReleaseCapacity;
- (void)nvmtlRecordEncodingError:(NSError *)error;
- (BOOL)nvmtlReadNow:(id<MTLBuffer>)buf offset:(NSUInteger)off length:(NSUInteger)len into:(void *)out what:(NSString *)what;
- (void)nvmtlReportRefusedOffset;
- (void)nvmtlFinishCallbacks;
- (void)nvmtlCommitAndHold;
@end
@interface NVMTLDepthStencilState : NSObject <MTLDepthStencilState> { @public int _write; int _compare;
  int _stencil; uint32_t _sf[6], _sb[6]; } @end
@interface NVMTLSamplerState : NSObject <MTLSamplerState> { @public nvk_sampler _s, _argS; NSDictionary *_pixelState; uint64_t _resid; uint16_t _pixelId; } @end
@interface NVMTLFence : NSObject <MTLFence> { @public id<MTLDevice> _dev; NSString *_label; } @end
@interface NVMTLResidencySet : NSObject <MTLResidencySet> { @public id<MTLDevice> _dev; NSString *_label; NSMutableSet *_allocs; NSMutableArray *_heaps; } @end
@interface NVMTLEvent : NSObject <MTLEvent> { @public id<MTLDevice> _dev; NSString *_label; uint64_t _value; NSCondition *_condition; } @end
@interface NVMTLSharedEvent : NSObject <MTLSharedEvent> { @public id<MTLDevice> _dev; NSString *_label; uint64_t _value; NSCondition *_condition; NSMutableArray *_notifications;
  id _shared;                                // the system's event object that other processes see, once this event has a handle
  uint64_t _expected; BOOL _following; }     // the highest value somebody in this process waits for; a change by another process is reported
- (void)nvmtlExpect:(uint64_t)v;
@end
NVMTLSharedEvent *nvmtl_shared_event_import(id<MTLDevice> dev, id shared);
@interface NVMTLHeap : NSObject <MTLHeap> {
  @public id<MTLDevice> _dev; NSUInteger _size; NSUInteger _used;
  MTLStorageMode _storage; MTLCPUCacheMode _cache; NSString *_label;
  nvk_heap _hm; MTLHeapType _type;
}
- (void)nvmtlReleaseSubAllocation:(NSUInteger)bytes;
- (void)nvmtlGiveRange:(NSUInteger)off length:(NSUInteger)len;
@end
@interface NVMTLComputePipelineState : NSObject <MTLComputePipelineState> { @public nvk_pipeline _p; NVMTLFunction *_function; NSMutableDictionary *_samplerVariants;
    BOOL _icb;
} @end
#include "nvmtl_icb_record.h"
@class NVMTLIndirectCommandBuffer;
@interface NVMTLIndirectCommand : NSObject <MTLIndirectRenderCommand, MTLIndirectComputeCommand> {
  @public id _ps; NSMutableArray *_vbufs; NSMutableArray *_fbufs;
  MTLPrimitiveType _type; NSUInteger _start, _count, _instances, _baseInstance;
  id _ibuf; NSUInteger _ioff; MTLIndexType _itype; NSInteger _baseVertex;
  int _kind;   // NVI_PRIMITIVES...: what an armed render command draws
  NSUInteger _patchN; id _pib, _tfb; NSUInteger _pibOff, _tfbOff, _tfbStride;   // patches; _ibuf then holds the control point indices
  NSMutableArray *_obufs, *_mbufs; NSMutableDictionary *_otgLens; MTLSize _otg;   // mesh draws; _grid and _tg are the mesh grid and threadgroup
  BOOL _indexed, _armed;
  MTLCullMode _cull; BOOL _hasCull;
  MTLWinding _winding; BOOL _hasWinding;
  MTLTriangleFillMode _fill; BOOL _hasFill;
  MTLDepthClipMode _clip; BOOL _hasClip;
  id _ds; float _bias, _slope, _clamp; BOOL _hasBias;
  id _cps; NSMutableArray *_kbufs; MTLSize _grid, _tg; BOOL _isCompute; NSUInteger _ibW, _ibH; BOOL _hasIb;
  BOOL _exactThreads, _barrier; NSMutableDictionary *_tgLens;   // _exactThreads: _grid counts threads, not threadgroups
  MTLRegion _region; BOOL _hasRegion;
  nvmtl_icb_record *_rec;   // the command lives there: what is set here moves on at once (nvmtlEdited)
  uint64_t _stamp;          // of the last change by the CPU
  __unsafe_unretained NVMTLIndirectCommandBuffer *_owner;
} @end
@interface NVMTLIndirectCommandBuffer : NSObject <MTLIndirectCommandBuffer> {
  @public NSMutableArray<NVMTLIndirectCommand *> *_cmds; id<MTLDevice> _dev; NSString *_label;
  // Commands the GPU may write live in _mem, one nvmtl_icb_record each. _named: a shader can have the address, so that it
  // is never known when it writes. _held: what the CPU named in commands that live in memory, which holds addresses only.
  NVMTLBuffer *_mem; BOOL _named; NSMutableSet *_held; NSHashTable<NVMTLCommandBuffer *> *_writers; uint64_t _stamp;
}
- (NVMTLBuffer *)nvmtlMemory;
- (NVMTLBuffer *)nvmtlWrittenBy:(NVMTLCommandBuffer *)cb;
- (BOOL)nvmtlMustWait:(NSRange)r;
@end
#define NVMTL_NBUFAT 32   /* buffer argument indices an encoder tracks (Metal has 31) */
@interface NVMTLComputeCommandEncoder : NSObject <MTLComputeCommandEncoder> {
  @public NVMTLCommandBuffer *_cb; NVMTLComputePipelineState *_ps; NSMutableArray *_scratch; NSMutableDictionary *_samplers;
  NSMutableDictionary *_tgLen;
  NSMutableDictionary *_bufAt;
  NSMutableSet *_resources;
  NSMutableDictionary *_sassTextures, *_sassSamplers;   // by Metal index, for kernels run from machine code
  NVMTLTexture *_cSurfTex[NVMTL_CTEX_SLOTS];
  uint64_t _cSurfMask[2];
  NSMutableDictionary<NSNumber *, NVMTLTexture *> *_unwritten;   // The current kernel does not write these slots.
  NVMTLBuffer *_cBufAt[NVMTL_NBUFAT];
  NSUInteger _cBufOff[NVMTL_NBUFAT];
  NSUInteger _cBufInlineLen[NVMTL_NBUFAT];
  NSUInteger _cBufInlineBase[NVMTL_NBUFAT];
  uint32_t _cBufMask;
  uint32_t _cBufInlineMask;
  NSDictionary *_cSampDict[16];
  uint16_t _cSampMask;
  NSUInteger _cTgLen[32];
  uint32_t _cTgMask;
}
- (void)nvmtlSyncLegacyForSass;
@end
@interface NVMTLBlitCommandEncoder : NSObject <MTLBlitCommandEncoder, MTLResourceStateCommandEncoder> { @public NVMTLCommandBuffer *_cb; BOOL _didNoopSync, _didRealOp; } @end
@interface NVMTLAccelerationStructure : NVMTLBuffer <MTLAccelerationStructure> { @public nvk_accel _as; nvk_buffer _uid; uint32_t _iftAdd; } @end
@interface NVMTLAccelerationStructureCommandEncoder : NSObject <MTLAccelerationStructureCommandEncoder> { @public NVMTLCommandBuffer *_cb; } @end
uint32_t nvmtl_geoms_from_descriptor(id desc, nvmtl_geom *out, uint32_t max, int *instance, uint32_t *instance_count, NSMutableSet *track);
@interface NVMTLRenderCommandEncoder : NSObject <MTLRenderCommandEncoder> {
  @public NVMTLCommandBuffer *_cb; NVMTLTexture *_target; NVMTLTexture *_snap; double _clear[4]; BOOL _begun;
  BOOL _snapInitialLoad, _snapReady; uint64_t _selfTexSnapSlots[2]; uint32_t _segDraws, _snapMark, _barMark, _targetMark; BOOL _readsTarget;   // draws of this encoder; their number at the last copy into _snap, full barrier, target barrier that was put off
  BOOL _selfTexDirect; uint64_t _selfTexDirectSlots[2];
  void *_selfTexSnapOrigView[128];
  MTLRenderPassColorAttachmentDescriptor *_colorResolve[NVMTL_NCOL]; BOOL _passStarted;
  uint32_t _passSamples;
  int _cull; uint32_t _passFmt; int _passDepth;
  uint32_t _load; BOOL _hasVP, _hasSC; float _vp[6]; uint32_t _sc[4];
  uint8_t _vpCount, _scCount; BOOL _multiViewportDirty;
  nvk_viewport _vps[NVMTL_MAX_VIEWPORTS]; nvk_rect _scs[NVMTL_MAX_VIEWPORTS];
  NSMutableDictionary *_vertexSamplers, *_fragmentSamplers;
  NSData *_pixelSamplerKey; // sampler specialization depends on values, not the draw or pipeline
  NSMutableArray *_pixelSamplerKeys; // at most eight recent value snapshots, owned by this encoder
  NVMTLRenderPipelineState *_svFor; NSData *_svKey; id _svSel; // <wtl> the last sampler-variant choice of this encoder
  uint16_t _vPixId[16], _fPixId[16], _svFastV[16], _svFastF[16];
  uint16_t _vPixMask, _fPixMask;
  NSDictionary *_vPixDict[16], *_fPixDict[16];
  BOOL _pixClampCustom, _svFastValid;
  // the buffer and offset bound at each vertex/fragment index, read by embedded argument binding; plain arrays because
  // Apple's GL rebinds buffers for every draw, and a dictionary of (buffer, offset) arrays allocated on each one
  NVMTLBuffer *_vbufAt[NVMTL_NBUFAT], *_fbufAt[NVMTL_NBUFAT]; NSUInteger _vbufOff[NVMTL_NBUFAT], _fbufOff[NVMTL_NBUFAT], _vbufBase[NVMTL_NBUFAT], _fbufBase[NVMTL_NBUFAT];
  uint32_t _wtTex[16][3];   // surface id, width, height per fragment texture, filled only while tracing
  uint32_t _passTess;
  NVMTLRenderPipelineState *_ps;
  NSMutableArray *_scratch;
  NVMTLDepthStencilState *_ds;
  NVMTLBuffer *_tfb; NSUInteger _tfbOff, _tfbStride; float _tfScale; BOOL _tfScaleSet;
  NVMTLBuffer *_visBuf;
  uint32_t _visSlot; NSUInteger _visOffset;
  BOOL _visActive, _visPending, _visAccumulate;
  NSMutableArray *_visRecords;
  nvk_pass _pass; nvk_rtsig _passSig; BOOL _hasRef, _refused, _depthAttached, _stencilAttached;
  MTLRenderPassDepthAttachmentDescriptor *_depthResolve;
  MTLRenderPassStencilAttachmentDescriptor *_stencilResolve;
  BOOL _aspectCopy;   // _pass.ds is a pair that stands in for two textures
  NVMTLTexture *_colRoots[NVMTL_NCOL]; MTLPixelFormat _colPixfmt[NVMTL_NCOL]; NVMTLRenderPipelineState *_fitFor, *_fit;
} @end
@interface NVMTLRenderCommandEncoder ()
- (NVMTLRenderPipelineState *)nvmtlFitPipeline:(NVMTLRenderPipelineState *)p;
- (BOOL)nvmtlBuildPass:(MTLRenderPassDescriptor *)d;
- (void)nvmtlSuspendPass;
- (BOOL)nvmtlBeginPassLoad:(uint32_t)load;
- (void)nvmtlApplyDepthStencil;
- (void)nvmtlApplyViewportScissor;
- (void)nvmtlResetViewportScissor;
- (void)nvmtlStartChild;
- (void)nvmtlAccumPassDirtyBounds;
@end

NSArray<NSDictionary *> *nvmtl_embedded_bindings(NVMTLFunction *function);
BOOL nvmtl_bind_embedded(NVMTLCommandBuffer *cb, uint32_t set, NVMTLFunction *fn, NVMTLBuffer *__strong const *bufAt, const NSUInteger *offAt);
BOOL nvmtl_bind_embedded_dict(NVMTLCommandBuffer *cb, uint32_t set, NVMTLFunction *fn, NSDictionary *bufferAtIndex);
uint64_t nvmtl_resid_for_texture(id t);
uint64_t nvmtl_resid_for_sampler(id s);

@interface NVMTLParallelRenderCommandEncoder : NSObject <MTLParallelRenderCommandEncoder> { @public NVMTLCommandBuffer *_cb; MTLRenderPassDescriptor *_desc;
  NSMutableArray *_subs; NSLock *_lock; BOOL _ended; NSString *_label; } @end

@interface NVMTLCommandBuffer (EventSubmission)
- (void)nvmtlSealPartWithSignal:(id)event value:(uint64_t)value restart:(BOOL)restart;
@end
@interface NVMTLCounter : NSObject <MTLCounter> @end
@interface NVMTLCounterSet : NSObject <MTLCounterSet> { @public NSArray *_counters; } @end
@interface NVMTLCounterSampleBuffer : NSObject <MTLCounterSampleBuffer> {
  @public void *_pool; NSUInteger _count; MTLStorageMode _storage; NSString *_label; id<MTLDevice> _dev; } @end
id<MTLCounterSet> nvmtl_timestamp_counter_set(void);

@interface NVMTLBuffer () { @public NSString *_label; MTLResourceOptions _ropt;
  int _resRefs, _writeRefs, _rstate, _lruReg, _wantOn; uint64_t _lastUse;
  uint64_t _useEp;
  BOOL _texSeen;
} @end
static inline BOOL nvmtl_shared_host_copy(NVMTLBuffer *buffer) {
    return buffer && buffer->_hostPtr &&
           (buffer->_storage == MTLStorageModeShared || buffer->_storage == MTLStorageModeManaged) &&
           !buffer->_shadow.map;
}
static inline uint32_t nvmtl_compute_readonly_slots_for_resources(NSSet *resources, unsigned trackedCount) {
    /* Intersect read-only slot masks across all compute pipelines in this part.
     * A sampler or threadgroup-memory variant retains its own pipeline. */
    if (!trackedCount) return 0;
    uint32_t readonly = ~0u;
    BOOL seen = NO;
    for (id resource in resources) {
        if (![resource isKindOfClass:[NVMTLComputePipelineState class]]) continue;
        seen = YES;
        readonly &= ((NVMTLComputePipelineState *)resource)->_p.compute_readonly_slots;
        if (!readonly) return 0;
    }
    return seen ? readonly : 0;
}
static inline BOOL nvmtl_submission_needs_copyback(const nvmtl_host_copy_bindings *access, NVMTLBuffer *buffer,
                                                   uint32_t readonly) {
    if (!readonly || !access || !nvmtl_shared_host_copy(buffer) || __atomic_load_n(&buffer->_texSeen, __ATOMIC_ACQUIRE))
        return YES;
    for (unsigned i = 0; i < access->count; i++)
        if (access->buffers[i] == buffer->_b.buf) return (access->slots[i] & ~readonly) != 0;
    return YES;
}
@interface NVMTLTexture () { @public NSString *_label; MTLResourceOptions _ropt; BOOL _shareable; BOOL _fbo; BOOL _isDrawable; BOOL _noGpuOpt;
  MTLTextureSwizzleChannels _swz; BOOL _hasSwz; void *_swzView;
  void *_tbView, *_tbAlias; BOOL _tbStorage;
  int _resRefs, _writeRefs;
  int _nviews;
  int _rstate;
  uint64_t _lastUse;
  int _lruReg, _wantOn;
  uint64_t _useEp;
} @end
void nvmtl_texture_desc_swizzle(NVMTLTexture *t, MTLTextureDescriptor *d);
void nvmtl_rt_taken(NVMTLTexture *t, BOOL reused);
void nvmtl_tex_made(NVMTLTexture *t);
void nvmtl_rt_zero_pending(NVMTLCommandBuffer *cb);
#include <os/lock.h>
@interface NVMTLResSet : NSMutableSet { @public NSMutableSet *_s; os_unfair_lock _lk; const void *_mru[64]; unsigned _mruNext; BOOL _tracksWrites; }
- (NVMTLResSet *)nvmtlTakeAll;
@end
// Borrowed parameters: the caller keeps the object alive for the call, so ARC need not retain it on entry.
#define NVMTL_BORROWED __attribute__((objc_externally_retained))
__attribute__((visibility("hidden"))) void nvmtl_resset_add_slow(__unsafe_unretained NVMTLResSet *set, __unsafe_unretained id o);
static inline unsigned nvmtl_mru_slot(const void *p) { return (unsigned)((((uintptr_t)p >> 4) ^ ((uintptr_t)p >> 12)) & 63u); }
// A hit without the lock is the same as a locked hit just before any concurrent take or remove. The listed address
// cannot have been reused: every path that gives a member away clears its entry before the reference is dropped.
static inline void nvmtl_resset_add(__unsafe_unretained NVMTLResSet *set, __unsafe_unretained id o) {
    if (!set || !o) return;
    const void *p = (__bridge const void *)o;
    if (__atomic_load_n(&set->_mru[nvmtl_mru_slot(p)], __ATOMIC_RELAXED) == p) return;
    nvmtl_resset_add_slow(set, o);
}
@interface NVMTLFunction () { @public NSString *_label; } @end
// machine code compiled ahead of time for this function (NVMTLSass.m), nil otherwise
@interface NVMTLFunction () { @public id _sassKernel; MTLFunctionOptions _options; } @end
@interface NVMTLLibrary () { @public NSString *_label; } @end
@interface NVMTLCommandQueue () { @public NSString *_label; NSMutableArray<NVMTLResidencySet *> *_sets; } @end
@interface NVMTLCommandBuffer () { @public NSString *_label; uint64_t _rep; } @end
@interface NVMTLCommandBuffer () { @public NSMutableSet *_stTwins; MTLCommandBufferErrorOption _errorOptions; BOOL _unretained; } @end
@interface NVMTLTexture () { @public nvk_image _stTwin; BOOL _stTwinTried; _Atomic BOOL _mipsWritten; } @end   // _mipsWritten: a submitted command writes a level below level 0
void nvmtl_mips_owe(NVMTLTexture *t);
@interface NVMTLDepthStencilState () { @public NSString *_label; } @end
@interface NVMTLSamplerState () { @public NSString *_label; } @end
NVMTLSamplerState *nvmtl_sampler_with_clamp(id<MTLSamplerState> s, float lo, float hi);
@interface NVMTLComputePipelineState () { @public NSString *_label; } @end
@interface NVMTLComputePipelineState () { @public uint64_t _resid; uint64_t _uniqueId; NSUInteger _attrT, _askT; MTLSize _required; NSNumber *_tgStatic; } @end
// _sassKernel: machine code that runs before the Vulkan pipeline; _sassOnly: there is no Vulkan pipeline
@interface NVMTLComputePipelineState () { @public id _sassKernel; BOOL _sassOnly; NSArray *_tableFns;
    NVMTLFunction *_origFunction; MTLLinkedFunctions *_linkedFunctions; NSArray *_preloadedLibraries; NSArray *_archives; id _reflection;
    NSData *_variantSpirv; NSData *(^_variantMake)(void); MTLComputePipelineDescriptor *_dynDesc; BOOL _requiredKnown; } @end   // the SPIR-V of a sampler or threadgroup-length variant, which is not the function's
@interface NVMTLRenderPipelineState () { @public uint64_t _resid; uint64_t _uniqueId; } @end
@interface NVMTLDepthStencilState () { @public uint64_t _resid; } @end
@interface NVMTLHeap () { @public NSHashTable<NVMTLBuffer *> *_buffers; NSHashTable<NVMTLTexture *> *_heapTextures; os_unfair_lock _buffersLock; } @end   // not _fl: a buffer that dies inside takes that one
@interface NVMTLRenderCommandEncoder () { @public NSMutableSet *_visWritten; }   // offsets whose results nvmtlResolveVisibility wrote before the end
- (void)nvmtlResolveVisibility;
- (void)nvmtlEmptyPass;
- (void)nvmtlReplay:(NVMTLIndirectCommand *)c;
- (void)nvmtlExecuteLater:(NVMTLIndirectCommandBuffer *)b range:(NSRange)r from:(NVMTLBuffer *)buf offset:(NSUInteger)off;
- (void)nvmtlReplay:(NVMTLIndirectCommandBuffer *)b range:(NSRange)r;
@end
@interface NVMTLComputeCommandEncoder ()
- (void)nvmtlReplay:(NVMTLIndirectCommand *)c;
- (void)nvmtlExecuteLater:(NVMTLIndirectCommandBuffer *)b range:(NSRange)r from:(NVMTLBuffer *)buf offset:(NSUInteger)off;
- (void)nvmtlReplay:(NVMTLIndirectCommandBuffer *)b range:(NSRange)r;
@end
// _icbUses: [icb, stamp, location, length] of every indirect command buffer that was replayed while encoding.
// _icbRuns: some part waits for its commands (NVMTLIcbRun)
// _mipFills: textures whose levels below level 0 the driver makes after this part, _mipWrites: textures with such a level written in it
@interface NVMTLCommandBuffer () { @public NSMutableArray *_icbUses; BOOL _icbRuns; unsigned _icbBarriers; NSMutableSet<NVMTLTexture *> *_mipFills, *_mipWrites; }
- (void)nvmtlIcbCommit;
- (NSError *)nvmtlIcbDue;
@end
@interface NVMTLCommandQueue () { @public NSMutableArray *_foldedWaits; } @end   // [event, value] of waits the ahead pass did not wait for
NSUInteger nvmtl_air_max_tg(NVMTLFunction *fn);
MTLSize nvmtl_air_required_tg(NVMTLFunction *fn);
NSUInteger nvmtl_air_static_tg(NVMTLFunction *fn);
@interface NVMTLRenderCommandEncoder () { @public NSString *_label; } @end
@interface NVMTLRenderCommandEncoder () { @public uint32_t _vstride[NVMTL_NVIN]; uint32_t _vstrideSet, _vstrideLarge; } @end
@interface NVMTLComputeCommandEncoder () { @public NSString *_label; } @end
@interface NVMTLBlitCommandEncoder () { @public NSString *_label; } @end
@interface NVMTLAccelerationStructureCommandEncoder () { @public NSString *_label; } @end
@interface NVMTLHeap () { @public MTLHazardTrackingMode _hazard; } @end
@interface NVMTLIndirectCommandBuffer () { @public MTLResourceOptions _opts; } @end
@interface NVMTLBuffer () { @public uint32_t _purge; } @end
@interface NVMTLBuffer () { @public BOOL _hostGone; BOOL _hostImmutable; BOOL _isRingChunk; } @end   // the caller's pages behind _hostPtr were unmapped or proven immutable
@interface NVMTLBuffer () { @public uint64_t _hostAlias; uint64_t _hostAliasLen; int _hostAliasProt; void *_syncSnap; } @end   // our own mapping of the caller's pages (nvmtl_host_alias) + WB snapshot for fast diff
@interface NVMTLTexture () { @public uint32_t _purge; } @end
@interface NVMTLHeap () { @public uint32_t _purge; } @end
#include <os/lock.h>
@interface NVMTLHeap () { @public NSUInteger *_fr; uint32_t _nfr, _cfr; os_unfair_lock _fl; BOOL _backed; NSMutableIndexSet *_placed; } @end   // _placed: what resources of a placement heap ever had, see nvmtlPlace
@interface NVMTLBuffer () { @public BOOL _subPlaced; } @end
typedef struct { nvk_image img; uint32_t key[12]; NSUInteger off, len; } nvmtl_park_t;
@interface NVMTLTexture () { @public BOOL _subPlaced, _parkable; uint32_t _pkey[12]; NSUInteger _pkLen; } @end
@interface NVMTLHeap () { @public nvmtl_park_t *_pk; uint32_t _npk; } @end
@interface NVMTLBuffer () { @public nvmtl_park_t *_bpk; uint32_t _nbpk; os_unfair_lock _bpl; } @end
@interface NVMTLBuffer () { @public os_unfair_lock _hostSyncLock; uint32_t _aheadInflight; } @end
@interface NVMTLTexture () { @public BOOL _bparkable; } @end
@interface NVMTLTexture () { @public uint32_t _y422; nvk_buffer _y422Raw; IOSurfaceRef _y422Surf; NSUInteger _y422Plane; uint32_t _y422Seed; BOOL _y422Synced; }
- (BOOL)nvmtlY422SurfaceIn;
- (BOOL)nvmtlY422SurfaceCopy:(BOOL)out;
- (BOOL)nvmtlSurfaceRefresh;
- (BOOL)nvmtlY422Upload:(uint32_t)y0 rows:(uint32_t)n;
@end   // GBGR422 / BGRG422: _y422 is the Metal format, _y422Raw the packed bytes
/* Metal keeps what lives in a heap readable while a command buffer that declared the heap runs, even after the app has
 * released the texture or buffer itself. Every such command buffer holds an NVMTLHeapUse; a resource of the heap that is
 * freed meanwhile leaves its Vulkan objects in an NVMTLHeapLate, which goes with the last use alive at that moment. */
@interface NVMTLHeapLate : NSObject { @public void *_views[4], **_levelViews, *_tbView, *_tbAlias; uint64_t _resid; nvk_image _img[2]; nvk_buffer _buf[2]; } @end
@interface NVMTLHeapUse : NSObject { @public NVMTLHeap *_heap; NSMutableArray<NVMTLHeapLate *> *_late; } @end
@interface NVMTLHeap () { @public NSHashTable<NVMTLHeapUse *> *_uses; } @end
static NVMTLHeapLate *nvmtl_heap_late(NVMTLHeap *h);
static void nvmtl_heap_park(NVMTLHeap *h, nvk_image *img, const uint32_t *key, NSUInteger off, NSUInteger len);
void nvmtl_heap_back(NVMTLHeap *h, NSUInteger size, int shared);
@interface NVMTLIndirectCommandBuffer () { @public uint32_t _purge; } @end
static inline MTLPurgeableState nvmtl_purge(uint32_t *st, MTLPurgeableState s) {
    if (s < MTLPurgeableStateKeepCurrent || s > MTLPurgeableStateEmpty) {
        static int said; if (!said++) nvlog("setPurgeableState: %lu is no MTLPurgeableState - answered as KeepCurrent", (unsigned long)s);
        s = MTLPurgeableStateKeepCurrent;
    }
    uint32_t prev = s == MTLPurgeableStateKeepCurrent ? __atomic_load_n(st, __ATOMIC_ACQUIRE) : __atomic_exchange_n(st, (uint32_t)s, __ATOMIC_ACQ_REL);
    return prev ? (MTLPurgeableState)prev : MTLPurgeableStateNonVolatile;
}
static inline kern_return_t nvmtl_owner_check(task_id_token_t tok) {
    mach_port_t p = MACH_PORT_NULL;
    if (task_identity_token_get_task_port(tok, TASK_FLAVOR_NAME, &p) != KERN_SUCCESS) return kIOReturnBadArgument;
    mach_port_deallocate(mach_task_self(), p);
    return KERN_SUCCESS;
}
static inline MTLCPUCacheMode nvmtl_res_cache(NVMTLHeap *hp, MTLResourceOptions o) { return hp ? hp->_cache : (MTLCPUCacheMode)(o & 0xF); }
static inline MTLHazardTrackingMode nvmtl_res_hazard(NVMTLHeap *hp, MTLResourceOptions o) {
    if (hp) return hp->_hazard == MTLHazardTrackingModeTracked ? MTLHazardTrackingModeTracked : MTLHazardTrackingModeUntracked;
    return ((o >> MTLResourceHazardTrackingModeShift) & 0x3) == MTLHazardTrackingModeUntracked ? MTLHazardTrackingModeUntracked : MTLHazardTrackingModeTracked;
}
extern unsigned nvmtl_apps1_resolve_miss, nvmtl_apps1_resolve_extra, nvmtl_apps1_ds_resolve_miss;
@interface MTLSharedTextureHandle (NVMTLSPI)
- (instancetype)initWithIOSurface:(IOSurfaceRef)surface label:(NSString *)label;
- (IOSurfaceRef)ioSurface;
@end
@interface MTLIOAccelDevice (NVMTLApps1)
- (id<MTLTexture>)newSharedTextureWithHandle:(MTLSharedTextureHandle *)handle;
@end

NSDictionary *nvmtl_index_argument_fields(NSArray *fields);
// a blit that names a 4:2:2 texture is refused (its packed bytes are not the image's bytes); 1 = refused
@interface NVMTLRenderCommandEncoder () { @public BOOL _over; } @end   // after endEncoding: the encoder names no command buffer any more, as Apple's do
@interface NVMTLComputeCommandEncoder () { @public BOOL _over; } @end
@interface NVMTLIndirectCommandBuffer () { @public MTLIndirectCommandBufferDescriptor *_madeFrom; } @end   // read by getHeader:headerSize: only
@interface NVMTLFunction () { @public NVMTLFunction *_linkedFrom; } @end   // linking turns a function table into a buffer; the reflection names what the program wrote

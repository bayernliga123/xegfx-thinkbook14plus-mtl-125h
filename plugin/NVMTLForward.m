/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

#include <unistd.h>

#import <objc/runtime.h>
#import <objc/message.h>
#import <os/lock.h>

static os_unfair_lock  gFwdLock = OS_UNFAIR_LOCK_INIT;
static CFMutableDictionaryRef gEncCache;
static CFMutableDictionaryRef gSeen;
static int gIndexBuilt = 0;

typedef NSMethodSignature *(*nvfwd_msfs_fn)(id, SEL, SEL);
static struct { __unsafe_unretained Class cls; nvfwd_msfs_fn orig; } gOrig[48];
static int gNOrig = 0;

static nvfwd_msfs_fn nvfwd_original_for(Class c)
{
    for (Class k = c; k; k = class_getSuperclass(k))
        for (int i = 0; i < gNOrig; i++)
            if (gOrig[i].cls == k) return gOrig[i].orig;
    return NULL;
}

static const char *const kNVCounterpart[][2] = {
    {"NVMTLDevice",                 "MTLIOAccelDevice"},
    {"NVMTLCommandQueue",           "MTLIOAccelCommandQueue"},
    {"NVMTLCommandBuffer",          "MTLIOAccelCommandBuffer"},
    {"NVMTLBuffer",                 "MTLIOAccelBuffer"},
    {"NVMTLTexture",                "MTLIOAccelTexture"},
    {"NVMTLRenderCommandEncoder",   "MTLIOAccelRenderCommandEncoder"},
    {"NVMTLBlitCommandEncoder",     "MTLIOAccelBlitCommandEncoder"},
    {"NVMTLAccelerationStructureCommandEncoder", "_MTLAccelerationStructureCommandEncoder"},
    {"NVMTLAccelerationStructure",  "MTLIOAccelAccelerationStructure"},
    {"NVMTLComputeCommandEncoder",  "MTLIOAccelComputeCommandEncoder"},
    {"NVMTLHeap",                   "MTLIOAccelHeap"},
    {"NVMTLFence",                  "MTLIOAccelFence"},
    {"NVMTLSamplerState",           "MTLIOAccelSamplerState"},
    {"NVMTLDepthStencilState",      "MTLIOAccelDepthStencilState"},
    {"NVMTLLibrary",                "MTLLibrary"},
    {"NVMTLFunction",               "MTLFunction"},
    {"NVMTLArgumentEncoder",        "MTLArgumentEncoder"},
    {"NVMTLRenderPipelineState",    "MTLRenderPipelineState"},
    {"NVMTLComputePipelineState",   "MTLComputePipelineState"},
    {"NVMTLIndirectCommandBuffer",  "MTLIndirectCommandBuffer"},
    {NULL, NULL}
};

static const char *nvfwd_counterpart_encoding(Class c, SEL sel)
{
    const char *cn = class_getName(c);
    if (!cn) return NULL;
    for (int i = 0; kNVCounterpart[i][0]; i++) {
        if (strcmp(cn, kNVCounterpart[i][0])) continue;
        const char *an = kNVCounterpart[i][1];
        Class ac = objc_getClass(an);
        if (ac) {
            Method m = class_getInstanceMethod(ac, sel);
            if (m) return method_getTypeEncoding(m);
        }
        Protocol *p = objc_getProtocol(an);
        if (p) {
            for (int req = 0; req < 2; req++)
                for (int inst = 0; inst < 1; inst++) {
                    struct objc_method_description d =
                        protocol_getMethodDescription(p, sel, req == 0, YES);
                    if (d.name && d.types) return d.types;
                }
        }
        return NULL;
    }
    return NULL;
}

static void nvfwd_index_class(Class c)
{
    unsigned mc = 0;
    Method *ms = class_copyMethodList(c, &mc);
    for (unsigned j = 0; j < mc; j++) {
        const char *sn = sel_getName(method_getName(ms[j]));
        const char *te = method_getTypeEncoding(ms[j]);
        if (!sn || !te) continue;
        CFStringRef k = CFStringCreateWithCString(NULL, sn, kCFStringEncodingUTF8);
        if (k) {
            if (!CFDictionaryContainsKey(gEncCache, k)) {
                CFStringRef v = CFStringCreateWithCString(NULL, te, kCFStringEncodingUTF8);
                if (v) { CFDictionarySetValue(gEncCache, k, v); CFRelease(v); }
            }
            CFRelease(k);
        }
    }
    free(ms);
}

static void nvfwd_build_index(void)
{
    if (gIndexBuilt) return;
    gIndexBuilt = 1;
    int nclass = 0, nproto = 0;

    unsigned n = 0;
    Class *all = objc_copyClassList(&n);
    for (unsigned i = 0; i < n; i++) {
        const char *cn = class_getName(all[i]);
        if (!cn) continue;
        if (strncmp(cn, "MTL", 3) && strncmp(cn, "AGX", 3) && strncmp(cn, "AMD", 3) &&
            strncmp(cn, "IOAccel", 7) && strncmp(cn, "CA", 2) && strncmp(cn, "Apple", 5)) continue;
        nvfwd_index_class(all[i]);
        nclass++;
    }
    free(all);

    unsigned np = 0;
    Protocol *__unsafe_unretained *ps = objc_copyProtocolList(&np);
    for (unsigned i = 0; i < np; i++) {
        const char *pn = protocol_getName(ps[i]);
        if (!pn || strncmp(pn, "MTL", 3)) continue;
        nproto++;
        for (int req = 0; req < 2; req++) {
            unsigned dc = 0;
            struct objc_method_description *ds =
                protocol_copyMethodDescriptionList(ps[i], req == 0, YES, &dc);
            for (unsigned j = 0; j < dc; j++) {
                const char *sn = ds[j].name ? sel_getName(ds[j].name) : NULL;
                const char *te = ds[j].types;
                if (!sn || !te) continue;
                CFStringRef k = CFStringCreateWithCString(NULL, sn, kCFStringEncodingUTF8);
                if (k) {
                    if (!CFDictionaryContainsKey(gEncCache, k)) {
                        CFStringRef v = CFStringCreateWithCString(NULL, te, kCFStringEncodingUTF8);
                        if (v) { CFDictionarySetValue(gEncCache, k, v); CFRelease(v); }
                    }
                    CFRelease(k);
                }
            }
            free(ds);
        }
    }
    free(ps);

    nvlog("NVMTLForward: encoding index built from %d classes + %d protocols, %ld selectors",
          nclass, nproto, (long)CFDictionaryGetCount(gEncCache));
}

static NSMethodSignature *nvfwd_synthesize(SEL sel)
{
    const char *sn = sel_getName(sel);
    int colons = 0;
    for (const char *p = sn; *p; p++) if (*p == ':') colons++;
    char enc[80];
    if (colons > 60) return nil;
    int o = 0;
    enc[o++] = '@'; enc[o++] = '@'; enc[o++] = ':';
    for (int i = 0; i < colons; i++) enc[o++] = '@';
    enc[o] = 0;
    nvlog("NVMTLForward: SYNTHESIZED signature \"%s\" for %s — no class or protocol declares it", enc, sn);
    return [NSMethodSignature signatureWithObjCTypes:enc];
}

static NSMethodSignature *nvfwd_msfs(id self, SEL _cmd, SEL sel)
{
    nvfwd_msfs_fn orig = nvfwd_original_for(object_getClass(self));
    if (orig) {
        NSMethodSignature *s = orig(self, _cmd, sel);
        if (s) return s;
    }

    const char *cte = nvfwd_counterpart_encoding(object_getClass(self), sel);
    if (cte) return [NSMethodSignature signatureWithObjCTypes:cte];

    const char *sn = sel_getName(sel);
    CFStringRef key = CFStringCreateWithCString(NULL, sn, kCFStringEncodingUTF8);
    if (!key) return nil;

    os_unfair_lock_lock(&gFwdLock);
    nvfwd_build_index();
    CFStringRef enc = (CFStringRef)CFDictionaryGetValue(gEncCache, key);
    os_unfair_lock_unlock(&gFwdLock);
    CFRelease(key);

    if (enc) {
        char buf[512];
        if (CFStringGetCString(enc, buf, sizeof buf, kCFStringEncodingUTF8))
            return [NSMethodSignature signatureWithObjCTypes:buf];
    }
    return nvfwd_synthesize(sel);
}

static void nvfwd_forward(id self, SEL _cmd, NSInvocation *inv)
{
    SEL sel = [inv selector];
    const char *cn = class_getName(object_getClass(self));
    const char *sn = sel_getName(sel);

    char key[320];
    snprintf(key, sizeof key, "%s %s", cn, sn);
    long count = 0;
    CFStringRef k = CFStringCreateWithCString(NULL, key, kCFStringEncodingUTF8);
    if (k) {
        os_unfair_lock_lock(&gFwdLock);
        if (!gSeen) gSeen = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, NULL);
        count = (long)(intptr_t)CFDictionaryGetValue(gSeen, k) + 1;
        CFDictionarySetValue(gSeen, k, (const void *)(intptr_t)count);
        os_unfair_lock_unlock(&gFwdLock);
        CFRelease(k);
    }
    if (count == 1 && !strncmp(cn, "NVMTLIndirect", 13))   // a command recorded without this draws something else: say so in a release too
        nvlog("indirect command buffer: -[%s %s] is unsupported and was ignored", cn, sn);
    if (count <= 3 || (count % 1000) == 0) {
        const char *rt_ = [[inv methodSignature] methodReturnType];
        static const char *const kApple_[] = { "_MTLFunctionInternal", "_MTLFunction", "_MTLLibrary",
                                               "_MTLDevice", "_MTLCommandQueue", "_MTLCommandBuffer", NULL };
        for (int ci_ = 0; kApple_[ci_]; ci_++) {
            Class ac_ = objc_getClass(kApple_[ci_]);
            Method am_ = ac_ ? class_getInstanceMethod(ac_, [inv selector]) : NULL;
            const char *te_ = am_ ? method_getTypeEncoding(am_) : NULL;
            if (te_) { rt_ = te_; break; }
        }
        int deref_ = rt_ && (rt_[0] == '^' || (rt_[0] == 'r' && rt_[1] == '^'));
        FILE *lf = nvmtl_log_begin();
        if (lf) { fprintf(lf, "pid %d NVMTL: SPI-STUB -[%s %s]  (call #%ld, zero-returned — NOT IMPLEMENTED)%s\n", getpid(), cn, sn, count,
                          deref_ ? "  POINTER RETURN — a caller that dereferences this NULL will crash" : ""); nvmtl_log_end(lf); }
    }

    NSUInteger len = [[inv methodSignature] methodReturnLength];
    if (len) {
        void *z = calloc(1, len);
        if (z) { [inv setReturnValue:z]; free(z); }
    }
}

// Methods of the Metal protocols that nothing above answers. What this GPU family (Mac2, no Metal 4) cannot do is refused: a
// call that would change the picture ends the command buffer with an error, a constructor answers nil with an error.
static void nvmtl_encoder_refuse(NVMTLCommandBuffer *cb, const char *what) {
    nvlog("encoder: %s is unsupported on this GPU family - REFUSED", what);
    [cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
        userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%s is not supported on this GPU family", what] }]];
}
static void nvmtl_tile_binding(void) { nvlog("encoder: a tile stage argument was set; tile functions are unsupported here, the argument is ignored"); }
static id nvmtl_no_tensor(NSError **err) {
    nvlog("newTensorWithDescriptor:offset: tensors are unsupported on this GPU family - REFUSED");
    if (err) *err = [NSError errorWithDomain:MTLTensorDomain code:MTLTensorErrorInternalError userInfo:@{ NSLocalizedDescriptionKey: @"Tensors are not supported on this device" }];
    return nil;
}
@implementation NVMTLRenderCommandEncoder (NVMTLProtocolRest)
- (void)setTileBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o atIndex:(NSUInteger)i { nvmtl_tile_binding(); }
- (void)setTileBufferOffset:(NSUInteger)o atIndex:(NSUInteger)i { nvmtl_tile_binding(); }
- (void)setTileBytes:(const void *)p length:(NSUInteger)n atIndex:(NSUInteger)i { nvmtl_tile_binding(); }
- (void)setTileTexture:(id<MTLTexture>)t atIndex:(NSUInteger)i { nvmtl_tile_binding(); }
- (void)setTileSamplerState:(id<MTLSamplerState>)s atIndex:(NSUInteger)i { nvmtl_tile_binding(); }
- (void)setTileSamplerState:(id<MTLSamplerState>)s lodMinClamp:(float)a lodMaxClamp:(float)b atIndex:(NSUInteger)i { nvmtl_tile_binding(); }
- (void)setTileAccelerationStructure:(id)a atBufferIndex:(NSUInteger)i { nvmtl_tile_binding(); }
- (void)setTileVisibleFunctionTable:(id)t atBufferIndex:(NSUInteger)i { nvmtl_tile_binding(); }
- (void)setTileIntersectionFunctionTable:(id)t atBufferIndex:(NSUInteger)i { nvmtl_tile_binding(); }
- (void)setTileBuffers:(const id<MTLBuffer> __unsafe_unretained [])b offsets:(const NSUInteger *)o withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setTileBuffer:b ? b[k] : nil offset:o ? o[k] : 0 atIndex:r.location + k]; }
- (void)setTileTextures:(const id<MTLTexture> __unsafe_unretained [])t withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setTileTexture:t ? t[k] : nil atIndex:r.location + k]; }
- (void)setTileSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setTileSamplerState:s ? s[k] : nil atIndex:r.location + k]; }
- (void)setTileSamplerStates:(const id<MTLSamplerState> __unsafe_unretained [])s lodMinClamps:(const float *)lo lodMaxClamps:(const float *)hi withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setTileSamplerState:s ? s[k] : nil lodMinClamp:lo ? lo[k] : 0 lodMaxClamp:hi ? hi[k] : FLT_MAX atIndex:r.location + k]; }
- (void)setTileVisibleFunctionTables:(const id<MTLVisibleFunctionTable> __unsafe_unretained [])t withBufferRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setTileVisibleFunctionTable:t ? t[k] : nil atBufferIndex:r.location + k]; }
- (void)setTileIntersectionFunctionTables:(const id<MTLIntersectionFunctionTable> __unsafe_unretained [])t withBufferRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setTileIntersectionFunctionTable:t ? t[k] : nil atBufferIndex:r.location + k]; }
- (void)dispatchThreadsPerTile:(MTLSize)s { nvmtl_encoder_refuse(_cb, "dispatchThreadsPerTile"); }
- (void)setDepthTestMinBound:(float)lo maxBound:(float)hi { if (lo != 0 || hi != 1) nvmtl_encoder_refuse(_cb, "a depth bounds test"); }
- (void)setVertexAmplificationCount:(NSUInteger)n viewMappings:(const MTLVertexAmplificationViewMapping *)m { if (!nvmtl_amplification_off(n, m)) [self nvmtlRefuseAmplification:n]; }
- (void)nvmtlRefuseAmplification:(NSUInteger)n { nvmtl_encoder_refuse(_cb, n == 1 ? "a view mapping of vertex amplification" : "a vertex amplification count other than 1"); }
- (void)setColorAttachmentMap:(MTLLogicalToPhysicalColorAttachmentMap *)m { if (!nvmtl_color_map_identity(m)) [self nvmtlRefuseColorMap]; }
- (void)nvmtlRefuseColorMap { nvmtl_encoder_refuse(_cb, "a color attachment map that moves an output"); }
- (void)barrierAfterQueueStages:(MTLStages)a beforeStages:(MTLStages)b { [self waitForFence:nil beforeStages:MTLRenderStageVertex | MTLRenderStageFragment]; }
@end
// Vulkan's barrier covers everything submitted to the queue before it, not only this command buffer.
@implementation NVMTLParallelRenderCommandEncoder (NVMTLProtocolRest)
- (void)barrierAfterQueueStages:(MTLStages)a beforeStages:(MTLStages)b { nvmtl_vk_cmd_barrier(&_cb->_c); }   // the pass itself begins at endEncoding
@end
@implementation NVMTLComputeCommandEncoder (NVMTLProtocolRest)
- (void)barrierAfterQueueStages:(MTLStages)a beforeStages:(MTLStages)b { nvmtl_vk_cmd_barrier(&_cb->_c); }
@end
@implementation NVMTLBlitCommandEncoder (NVMTLProtocolRest)
- (void)barrierAfterQueueStages:(MTLStages)a beforeStages:(MTLStages)b { [self waitForFence:nil]; }
- (void)copyFromTensor:(id<MTLTensor>)s sourceOrigin:(MTLTensorExtents *)so sourceDimensions:(MTLTensorExtents *)sd
              toTensor:(id<MTLTensor>)d destinationOrigin:(MTLTensorExtents *)dof destinationDimensions:(MTLTensorExtents *)dd { nvmtl_encoder_refuse(_cb, "a tensor copy"); }
@end
@implementation NVMTLAccelerationStructureCommandEncoder (NVMTLProtocolRest)
- (void)barrierAfterQueueStages:(MTLStages)a beforeStages:(MTLStages)b { nvmtl_vk_cmd_barrier(&_cb->_c); }
@end
@implementation NVMTLBuffer (NVMTLProtocolRest)
- (MTLBufferSparseTier)sparseBufferTier { return MTLBufferSparseTierNone; }
- (id<MTLTensor>)newTensorWithDescriptor:(MTLTensorDescriptor *)d offset:(NSUInteger)o error:(NSError **)err { return nvmtl_no_tensor(err); }
@end
@interface NVMTLFunctionReflection : NSObject { @public NSArray *_bindings; NSString *_note; } @end
@implementation NVMTLFunctionReflection
- (NSArray *)bindings { return _bindings; }
- (NSString *)userAnnotation { return _note; }
@end
// The text of [[user_annotation("...")]]: a node of its own, named in the entry's node
static NSString *nvmtl_user_annotation(NVMTLFunction *f) {
    NSString *ll = nvmtl_fn_air(f), *entry = [NSString stringWithFormat:@"ptr @%@,", f->_fname], *mark = @", !\"";
    if ([ll rangeOfString:@"!\"air.user_annotation\""].location == NSNotFound) return nil;
    NSMutableDictionary *notes = [NSMutableDictionary new]; NSMutableArray *entries = [NSMutableArray new];
    [ll enumerateLinesUsingBlock:^(NSString *l, BOOL *stop) {
        if (![l hasPrefix:@"!"]) return;
        if ([l containsString:entry]) { [entries addObject:l]; return; }
        NSRange a = [l rangeOfString:@"!{!\"air.user_annotation\""]; if (a.location == NSNotFound) return;
        NSString *rest = [l substringFromIndex:NSMaxRange(a)];
        if ([rest hasPrefix:mark] && [rest hasSuffix:@"\"}"] && rest.length >= mark.length + 2)
            notes[[l componentsSeparatedByString:@" "][0]] = [rest substringWithRange:NSMakeRange(mark.length, rest.length - mark.length - 2)];
    }];
    for (NSString *l in entries) for (NSString *w in [l componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ,{}"]]) {
        const char *s = [notes[w] UTF8String]; if (!s) continue;
        NSMutableData *out = [NSMutableData new];   // LLVM writes quotes, backslashes and bytes outside ASCII as \XX
        for (; *s; s++) { unsigned x; char c = *s; if (c == '\\' && sscanf(s + 1, "%2x", &x) == 1) { c = (char)x; s += 2; } [out appendBytes:&c length:1]; }
        return [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding];
    }
    return nil;
}
@implementation NVMTLLibrary (NVMTLProtocolRest)
- (MTLFunctionReflection *)reflectionForFunctionWithName:(NSString *)name {
    if (![self.functionNames containsObject:name]) return nil;
    NVMTLFunction *f = (NVMTLFunction *)[self newFunctionWithName:name]; if (![(id)f isKindOfClass:[NVMTLFunction class]]) return nil;
    NVMTLFunctionReflection *r = [NVMTLFunctionReflection new]; r->_bindings = nvmtl_arguments_for_function(f); r->_note = nvmtl_user_annotation(f);
    return (MTLFunctionReflection *)r;
}
@end
// Apple's base class has these, but its version ends the process, raises, or never calls the handler
@implementation NVMTLDevice (NVMTLProtocolRest)
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferBinding:(id<MTLBufferBinding>)b {
    NVMTLFunction *f = [(id)b isKindOfClass:[NVMTLArgument class]] ? ((NVMTLArgument *)b)->_src : nil;
    if (!f) { nvlog("newArgumentEncoderWithBufferBinding: %s is not a buffer binding of this driver - REFUSED", object_getClassName(b)); return nil; }
    return [f newArgumentEncoderWithBufferIndex:b.index];
}
- (id<MTLFunctionHandle>)functionHandleWithFunction:(id<MTLFunction>)f { nvlog("device functionHandleWithFunction: pipeline-independent functions are unsupported - REFUSED"); return nil; }
- (id<MTLFunctionHandle>)functionHandleWithBinaryFunction:(id<MTL4BinaryFunction>)f { return [self functionHandleWithFunction:nil]; }
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithTileDescriptor:(MTLTileRenderPipelineDescriptor *)d error:(NSError **)err {
    return [self newRenderPipelineStateWithTileDescriptor:d options:MTLPipelineOptionNone reflection:nil error:err]; }
- (void)newRenderPipelineStateWithTileDescriptor:(MTLTileRenderPipelineDescriptor *)d completionHandler:(MTLNewRenderPipelineStateCompletionHandler)h {
    [self newRenderPipelineStateWithTileDescriptor:d options:MTLPipelineOptionNone completionHandler:^(id<MTLRenderPipelineState> p, MTLRenderPipelineReflection *r, NSError *e) { if (h) h(p, e); }]; }
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d iosurface:(IOSurfaceRef)s plane:(NSUInteger)p slice:(NSUInteger)n {
    if (!n) return [self newTextureWithDescriptor:d iosurface:s plane:p];
    nvlog("newTextureWithDescriptor:iosurface:plane:slice: slice %lu is unsupported - REFUSED", (unsigned long)n); return nil;
}
@end

static const char *const kNVFwdClasses[] = {
    "NVMTLDevice", "NVMTLCommandQueue", "NVMTLCommandBuffer", "NVMTLBuffer", "NVMTLTexture",
    "NVMTLLibrary", "NVMTLFunction", "NVMTLArgumentEncoder", "NVMTLRenderPipelineState",
    "NVMTLRenderCommandEncoder", "NVMTLBlitCommandEncoder", "NVMTLComputeCommandEncoder",
    "NVMTLAccelerationStructureCommandEncoder", "NVMTLAccelerationStructure",
    "NVMTLComputePipelineState", "NVMTLDepthStencilState", "NVMTLSamplerState", "NVMTLFence",
    "NVMTLHeap", "NVMTLIndirectCommand", "NVMTLIndirectCommandBuffer",
    "NVMTLParallelRenderCommandEncoder", "NVMTLRenderPipelineReflection", "NVMTLComputePipelineReflection", "NVMTLArgument",
    "NVMTLStructType", "NVMTLStructMember", "NVMTLPointerType", "NVMTLTextureReferenceType", "NVMTLVertexAttribute",
    "NVMTLDynamicLibrary", "NVMTLBinaryArchive", "NVMTLFunctionHandle", "NVMTLVisibleFunctionTable", "NVMTLIntersectionFunctionTable",
    "NVMTLEvent", "NVMTLSharedEvent", "NVMTLResidencySet", "NVMTLCounterSampleBuffer", "NVMTLFunctionReflection", "NVMTLType",
    NULL
};

@interface NVMTLForwardInstaller : NSObject @end
@implementation NVMTLForwardInstaller
+ (void)load
{
    gEncCache = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
                                                   &kCFTypeDictionaryValueCallBacks);
    int installed = 0;
    for (int i = 0; kNVFwdClasses[i]; i++) {
        Class c = objc_getClass(kNVFwdClasses[i]);
        if (!c) { nvlog("NVMTLForward: class %s not found — NOT protected", kNVFwdClasses[i]); continue; }

        if (gNOrig < (int)(sizeof gOrig / sizeof gOrig[0])) {
            nvfwd_msfs_fn prev = (nvfwd_msfs_fn)class_getMethodImplementation(
                                     c, @selector(methodSignatureForSelector:));
            if (prev == (nvfwd_msfs_fn)nvfwd_msfs) prev = NULL;
            gOrig[gNOrig].cls  = c;
            gOrig[gNOrig].orig = prev;
            gNOrig++;
        }
        class_replaceMethod(c, @selector(methodSignatureForSelector:), (IMP)nvfwd_msfs,    "@@::");
        class_replaceMethod(c, @selector(forwardInvocation:),          (IMP)nvfwd_forward, "v@:@");
        installed++;
    }
    nvlog("NVMTLForward: forwarding net installed on %d classes (was: log-then-abort on 20)", installed);
}
@end

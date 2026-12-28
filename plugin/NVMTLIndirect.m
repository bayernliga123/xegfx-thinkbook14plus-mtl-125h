/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */
// Indirect command buffers: the commands, as a list the CPU fills or as records in memory once the GPU can write them.
// NVMTLIndirectRun.m replays them.

static _Atomic uint64_t gIcbStamp = 1;   // counts the changes the CPU makes to indirect commands
static _Atomic int gIcbAlwaysLate;       // this process changes commands between encoding and commit
static os_unfair_lock gIcbHeldLock = OS_UNFAIR_LOCK_INIT;

static uint64_t nvmtl_icb_pipe_id(id ps) {
    return [ps isKindOfClass:[NVMTLComputePipelineState class]] ? nvmtl_resid_pipe(ps, &((NVMTLComputePipelineState *)ps)->_resid)
                                                                : nvmtl_resid_pipe(ps, &((NVMTLRenderPipelineState *)ps)->_resid);
}

// The buffers that addresses can name, sorted.
@interface NVMTLIcbScope : NSObject { @public NSMutableSet *_objects; NSArray<NVMTLBuffer *> *_sorted; uint64_t *_from, *_reach; }
- (void)add:(id)resource;
- (NVMTLBuffer *)bufferAt:(uint64_t)address offset:(NSUInteger *)off;
@end
@implementation NVMTLIcbScope
- (instancetype)init { if ((self = [super init])) _objects = [NSMutableSet new]; return self; }
- (void)dealloc { free(_from); free(_reach); }
- (void)add:(id)r {
    if (!r || [_objects containsObject:r]) return;
    if ([r isKindOfClass:[NVMTLBuffer class]]) { if (((NVMTLBuffer *)r)->_b.buf) { [_objects addObject:r]; _sorted = nil; } return; }
    NSArray *inside = nil;
    if ([r isKindOfClass:[NVMTLHeap class]]) {
        NVMTLHeap *h = r;
        os_unfair_lock_lock(&h->_buffersLock); inside = h->_buffers.allObjects; os_unfair_lock_unlock(&h->_buffersLock);
    } else if ([r isKindOfClass:[NVMTLResidencySet class]]) {
        NVMTLResidencySet *s = r;
        @synchronized (s) { inside = s->_allocs.allObjects; }
    }
    if (!inside) return;
    [_objects addObject:r];
    for (id o in inside) [self add:o];
}
- (NVMTLBuffer *)bufferAt:(uint64_t)a offset:(NSUInteger *)off {
    if (!_sorted) {
        NSMutableArray *l = [NSMutableArray new];
        for (id o in _objects) if ([o isKindOfClass:[NVMTLBuffer class]]) [l addObject:o];
        [l sortUsingComparator:^NSComparisonResult(NVMTLBuffer *x, NVMTLBuffer *y) {
            const uint64_t p = x.gpuAddress, q = y.gpuAddress;
            return p < q ? NSOrderedAscending : p > q ? NSOrderedDescending : NSOrderedSame; }];
        _sorted = l;
        _from = reallocf(_from, (l.count + 1) * 8); _reach = reallocf(_reach, (l.count + 1) * 8);
        uint64_t reach = 0;
        for (NSUInteger i = 0; i < l.count; i++) {
            NVMTLBuffer *b = l[i];
            _from[i] = b.gpuAddress; reach = MAX(reach, _from[i] + b->_b.size); _reach[i] = reach;
        }
    }
    NSUInteger lo = 0, hi = _sorted.count;
    while (lo < hi) { const NSUInteger m = (lo + hi) / 2; if (_from[m] <= a) lo = m + 1; else hi = m; }
    while (lo-- > 0 && _reach[lo] > a)   // buffers of one heap may overlap
        if (a - _from[lo] < _sorted[lo]->_b.size) { *off = (NSUInteger)(a - _from[lo]); return _sorted[lo]; }
    return nil;
}
@end

@implementation NVMTLIndirectCommand
// Every change by the CPU ends here.
static void nvmtl_icb_edited(NVMTLIndirectCommand *c) {
    c->_stamp = atomic_fetch_add_explicit(&gIcbStamp, 1, memory_order_relaxed) + 1;
    if (c->_owner) c->_owner->_stamp = c->_stamp;
    if (!c->_rec) return;
    [c nvmtlPut:c->_rec];
    os_unfair_lock_lock(&gIcbHeldLock); [c nvmtlHoldIn:c->_owner->_held]; os_unfair_lock_unlock(&gIcbHeldLock);
    [c nvmtlClear];
}
static void nvmtl_icb_put_buffers(NSArray *list, uint64_t *table, uint32_t *set, uint32_t *strides) {
    for (NSArray *e in list) {
        const NSUInteger i = [e[2] unsignedLongValue];
        if (i >= NVI_SLOTS) continue;
        table[i] = [(NVMTLBuffer *)e[0] gpuAddress] + [e[1] unsignedLongValue];
        if (strides) strides[i] = e.count > 3 ? [e[3] unsignedIntValue] : UINT32_MAX;
        *set |= 1u << i;
    }
}
static void nvmtl_icb_put_size(uint32_t out[3], MTLSize s) { out[0] = (uint32_t)s.width; out[1] = (uint32_t)s.height; out[2] = (uint32_t)s.depth; }
static MTLSize nvmtl_icb_size(const uint32_t s[3]) { return MTLSizeMake(s[0], s[1], s[2]); }
static uint64_t nvmtl_icb_address(id b, NSUInteger off) { return b ? [(NVMTLBuffer *)b gpuAddress] + off : 0; }
// Writes what has been set here, and nothing else, into a record.
- (void)nvmtlPut:(nvmtl_icb_record *)r {
    if (_ps) r->pipeline = nvmtl_icb_pipe_id(_ps);
    if (_cps) r->pipeline = nvmtl_icb_pipe_id(_cps);
    nvmtl_icb_put_buffers(_vbufs, r->buffers, &r->set_buffers, r->strides);
    nvmtl_icb_put_buffers(_kbufs, r->buffers, &r->set_buffers, r->strides);
    nvmtl_icb_put_buffers(_fbufs, r->fragment_buffers, &r->set_fragment_buffers, NULL);
    nvmtl_icb_put_buffers(_obufs, r->object_buffers, &r->set_object_buffers, NULL);
    nvmtl_icb_put_buffers(_mbufs, r->mesh_buffers, &r->set_mesh_buffers, NULL);
    for (NSDictionary *lens in @[_tgLens ?: @{}, _otgLens ?: @{}]) for (NSNumber *k in lens) {
        const NSUInteger i = k.unsignedLongValue;
        if (i < NVI_SLOTS) { r->threadgroup_memory[i] = [lens[k] unsignedIntValue]; r->set_threadgroup_memory |= 1u << i; }
    }
    if (_ds) r->depth_stencil = nvmtl_resid_pipe(_ds, &((NVMTLDepthStencilState *)_ds)->_resid);
    if (_hasCull) { r->cull = (uint32_t)_cull; r->state |= NVI_CULL; }
    if (_hasWinding) { r->winding = (uint32_t)_winding; r->state |= NVI_WINDING; }
    if (_hasFill) { r->fill = (uint32_t)_fill; r->state |= NVI_FILL; }
    if (_hasClip) { r->clip = (uint32_t)_clip; r->state |= NVI_CLIP; }
    if (_hasBias) { r->bias[0] = _bias; r->bias[1] = _slope; r->bias[2] = _clamp; r->state |= NVI_BIAS; }
    if (_hasRegion) {
        r->region[0] = (uint32_t)_region.origin.x; r->region[1] = (uint32_t)_region.origin.y; r->region[2] = (uint32_t)_region.origin.z;
        nvmtl_icb_put_size(r->region + 3, _region.size); r->state |= NVI_REGION;
    }
    if (_hasIb) { r->imageblock[0] = (uint32_t)_ibW; r->imageblock[1] = (uint32_t)_ibH; r->state |= NVI_IMAGEBLOCK; }
    if (_barrier) r->barrier = 1;
    if (!_armed) return;
    r->type = (uint32_t)_type; r->count = (uint32_t)_count; r->instances = (uint32_t)_instances; r->start = (uint32_t)_start;
    r->base_instance = (uint32_t)_baseInstance; r->base_vertex = (int32_t)_baseVertex; r->kind = (uint32_t)_kind;
    r->index = nvmtl_icb_address(_ibuf, _ioff); r->patch_index = nvmtl_icb_address(_pib, _pibOff); r->factors = nvmtl_icb_address(_tfb, _tfbOff);
    r->factor_stride = (uint32_t)_tfbStride; r->patch_points = (uint32_t)_patchN;
    nvmtl_icb_put_size(r->grid, _grid); nvmtl_icb_put_size(r->threadgroup, _tg); nvmtl_icb_put_size(r->object_threadgroup, _otg);
    r->flags = NVI_ARMED | (_isCompute ? NVI_COMPUTE : 0) | (_indexed ? NVI_INDEXED : 0) | (_itype == MTLIndexTypeUInt32 ? NVI_INDEX32 : 0)
             | (_exactThreads ? NVI_THREADS : 0);
}
- (void)nvmtlHoldIn:(NSMutableSet *)s {
    for (id o in @[_ps ?: s, _cps ?: s, _ds ?: s, _ibuf ?: s, _pib ?: s, _tfb ?: s]) if (o != s) [s addObject:o];
    for (NSArray *l in @[_vbufs ?: @[], _fbufs ?: @[], _kbufs ?: @[], _obufs ?: @[], _mbufs ?: @[]]) for (NSArray *e in l) [s addObject:e[0]];
}
static NSMutableArray *nvmtl_icb_take_buffers(const uint64_t *table, uint32_t set, const uint32_t *strides, NVMTLIcbScope *scope, uint64_t *lost) {
    if (!set) return nil;
    NSMutableArray *l = [NSMutableArray new];
    for (set &= 0x7fffffffu; set; set &= set - 1) {
        const unsigned i = (unsigned)__builtin_ctz(set);
        if (!table[i]) continue;
        NSUInteger off = 0; NVMTLBuffer *b = [scope bufferAt:table[i] offset:&off];
        if (!b) { *lost = table[i]; continue; }
        [l addObject:strides && strides[i] != UINT32_MAX ? @[b, @(off), @(i), @(strides[i])] : @[b, @(off), @(i)]];
    }
    return l;
}
// Becomes the command of a record. Returns what is wrong with it, or nil.
- (NSString *)nvmtlTake:(const nvmtl_icb_record *)m from:(NVMTLIcbScope *)scope {
    const nvmtl_icb_record r = *m;
    uint64_t lost = 0;
    NSUInteger off = 0;
    [self nvmtlClear];
    _isCompute = (r.flags & NVI_COMPUTE) != 0; _armed = r.flags & NVI_ARMED;
    if (r.pipeline) {
        id p = nvmtl_resid_object(r.pipeline);
        if ([p isKindOfClass:[NVMTLComputePipelineState class]]) _cps = p; else _ps = p;
        if (!p || (_armed && (_cps != nil) != _isCompute))
            return @"it names a pipeline that does not exist, or that was made without supportIndirectCommandBuffers";
    }
    if (r.depth_stencil && !(_ds = nvmtl_resid_object(r.depth_stencil))) return @"it names a depth stencil state that does not exist";
    NSMutableArray *bufs = nvmtl_icb_take_buffers(r.buffers, r.set_buffers, r.strides, scope, &lost);
    if (_isCompute || _cps) _kbufs = bufs; else _vbufs = bufs;
    _fbufs = nvmtl_icb_take_buffers(r.fragment_buffers, r.set_fragment_buffers, NULL, scope, &lost);
    _obufs = nvmtl_icb_take_buffers(r.object_buffers, r.set_object_buffers, NULL, scope, &lost);
    _mbufs = nvmtl_icb_take_buffers(r.mesh_buffers, r.set_mesh_buffers, NULL, scope, &lost);
    if (r.set_threadgroup_memory) {
        NSMutableDictionary *lens = [NSMutableDictionary new];
        for (unsigned i = 0; i < NVI_SLOTS; i++) if (r.set_threadgroup_memory & (1u << i)) lens[@(i)] = @(r.threadgroup_memory[i]);
        if (_isCompute || _cps) _tgLens = lens; else _otgLens = lens;
    }
    if ((_hasCull = (r.state & NVI_CULL) != 0)) _cull = (MTLCullMode)r.cull;
    if ((_hasWinding = (r.state & NVI_WINDING) != 0)) _winding = (MTLWinding)r.winding;
    if ((_hasFill = (r.state & NVI_FILL) != 0)) _fill = (MTLTriangleFillMode)r.fill;
    if ((_hasClip = (r.state & NVI_CLIP) != 0)) _clip = (MTLDepthClipMode)r.clip;
    if ((_hasBias = (r.state & NVI_BIAS) != 0)) { _bias = r.bias[0]; _slope = r.bias[1]; _clamp = r.bias[2]; }
    if ((_hasRegion = (r.state & NVI_REGION) != 0)) {
        _region.origin = MTLOriginMake(r.region[0], r.region[1], r.region[2]); _region.size = nvmtl_icb_size(r.region + 3); }
    if ((_hasIb = (r.state & NVI_IMAGEBLOCK) != 0)) { _ibW = r.imageblock[0]; _ibH = r.imageblock[1]; }
    _barrier = r.barrier != 0;
    _type = (MTLPrimitiveType)r.type; _count = r.count; _instances = r.instances; _start = r.start; _baseInstance = r.base_instance;
    _baseVertex = r.base_vertex; _kind = (int)r.kind; _indexed = (r.flags & NVI_INDEXED) != 0; _exactThreads = (r.flags & NVI_THREADS) != 0;
    _itype = r.flags & NVI_INDEX32 ? MTLIndexTypeUInt32 : MTLIndexTypeUInt16;
    _tfbStride = r.factor_stride; _patchN = r.patch_points;
    _grid = nvmtl_icb_size(r.grid); _tg = nvmtl_icb_size(r.threadgroup); _otg = nvmtl_icb_size(r.object_threadgroup);
    if (_armed && !_isCompute) {
        if (_indexed) { if (!(_ibuf = [scope bufferAt:r.index offset:&off])) lost = r.index ?: 1; _ioff = off; }
        if (_kind == NVI_PATCHES) {
            if (r.patch_index) { if (!(_pib = [scope bufferAt:r.patch_index offset:&off])) lost = r.patch_index; _pibOff = off; }
            if (!(_tfb = [scope bufferAt:r.factors offset:&off])) lost = r.factors ?: 1;
            _tfbOff = off;
        }
    }
    return lost ? [NSString stringWithFormat:@"no resource of the command buffer covers the address 0x%llx it names (useResource:, useHeap: or a residency set)",
                   (unsigned long long)lost] : nil;
}
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)ps { _ps = ps; nvmtl_icb_edited(self); }
static void nvmtl_icb_list(NVMTLIndirectCommand *c, NSMutableArray *__strong *list, NSArray *entry) {
    if (!*list) *list = [NSMutableArray new];
    [*list addObject:entry];
    nvmtl_icb_edited(c);
}
- (void)setVertexBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o atIndex:(NSUInteger)i { if (b) nvmtl_icb_list(self, &_vbufs, @[b, @(o), @(i)]); }
- (void)setVertexBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o attributeStride:(NSUInteger)st atIndex:(NSUInteger)i { if (b) nvmtl_icb_list(self, &_vbufs, @[b, @(o), @(i), @(st)]); }
- (void)setFragmentBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o atIndex:(NSUInteger)i { if (b) nvmtl_icb_list(self, &_fbufs, @[b, @(o), @(i)]); }
- (void)drawPrimitives:(MTLPrimitiveType)type vertexStart:(NSUInteger)s vertexCount:(NSUInteger)c
         instanceCount:(NSUInteger)n baseInstance:(NSUInteger)bi {
    _type = type; _start = s; _count = c; _instances = n; _baseInstance = bi; _indexed = NO; _kind = NVI_PRIMITIVES; _armed = YES;
    nvmtl_icb_edited(self);
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexCount:(NSUInteger)c indexType:(MTLIndexType)it
                  indexBuffer:(id<MTLBuffer>)ib indexBufferOffset:(NSUInteger)io
                instanceCount:(NSUInteger)n baseVertex:(NSInteger)bv baseInstance:(NSUInteger)bi {
    _type = type; _count = c; _itype = it; _ibuf = ib; _ioff = io;
    _instances = n; _baseVertex = bv; _baseInstance = bi; _indexed = YES; _kind = NVI_PRIMITIVES; _armed = YES;
    nvmtl_icb_edited(self);
}
- (void)nvmtlPatches:(NSUInteger)cp patchStart:(NSUInteger)s patchCount:(NSUInteger)c patchIndexBuffer:(id<MTLBuffer>)pib
    patchIndexBufferOffset:(NSUInteger)po points:(id<MTLBuffer>)ib offset:(NSUInteger)io indexed:(BOOL)indexed instanceCount:(NSUInteger)n
    baseInstance:(NSUInteger)bi factors:(id<MTLBuffer>)tf offset:(NSUInteger)to stride:(NSUInteger)ts {
    _patchN = cp; _start = s; _count = c; _pib = pib; _pibOff = po; _ibuf = ib; _ioff = io; _instances = n; _baseInstance = bi;
    _tfb = tf; _tfbOff = to; _tfbStride = ts; _indexed = indexed; _kind = NVI_PATCHES; _armed = YES;
    nvmtl_icb_edited(self);
}
- (void)drawPatches:(NSUInteger)cp patchStart:(NSUInteger)s patchCount:(NSUInteger)c patchIndexBuffer:(id<MTLBuffer>)pib
    patchIndexBufferOffset:(NSUInteger)po instanceCount:(NSUInteger)n baseInstance:(NSUInteger)bi
  tessellationFactorBuffer:(id<MTLBuffer>)tf tessellationFactorBufferOffset:(NSUInteger)to tessellationFactorBufferInstanceStride:(NSUInteger)ts {
    [self nvmtlPatches:cp patchStart:s patchCount:c patchIndexBuffer:pib patchIndexBufferOffset:po points:nil offset:0 indexed:NO
         instanceCount:n baseInstance:bi factors:tf offset:to stride:ts];
}
- (void)drawIndexedPatches:(NSUInteger)cp patchStart:(NSUInteger)s patchCount:(NSUInteger)c patchIndexBuffer:(id<MTLBuffer>)pib
    patchIndexBufferOffset:(NSUInteger)po controlPointIndexBuffer:(id<MTLBuffer>)ib controlPointIndexBufferOffset:(NSUInteger)io
             instanceCount:(NSUInteger)n baseInstance:(NSUInteger)bi tessellationFactorBuffer:(id<MTLBuffer>)tf
    tessellationFactorBufferOffset:(NSUInteger)to tessellationFactorBufferInstanceStride:(NSUInteger)ts {
    [self nvmtlPatches:cp patchStart:s patchCount:c patchIndexBuffer:pib patchIndexBufferOffset:po points:ib offset:io indexed:YES
         instanceCount:n baseInstance:bi factors:tf offset:to stride:ts];
}
- (void)setObjectBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o atIndex:(NSUInteger)i { if (b) nvmtl_icb_list(self, &_obufs, @[b, @(o), @(i)]); }
- (void)setMeshBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o atIndex:(NSUInteger)i { if (b) nvmtl_icb_list(self, &_mbufs, @[b, @(o), @(i)]); }
- (void)setObjectThreadgroupMemoryLength:(NSUInteger)len atIndex:(NSUInteger)i {
    if (!_otgLens) _otgLens = [NSMutableDictionary new];
    _otgLens[@(i)] = @(len); nvmtl_icb_edited(self);
}
- (void)drawMeshThreadgroups:(MTLSize)g threadsPerObjectThreadgroup:(MTLSize)ot threadsPerMeshThreadgroup:(MTLSize)mt {
    _grid = g; _otg = ot; _tg = mt; _kind = NVI_MESH_GROUPS; _indexed = NO; _armed = YES; nvmtl_icb_edited(self);
}
- (void)drawMeshThreads:(MTLSize)n threadsPerObjectThreadgroup:(MTLSize)ot threadsPerMeshThreadgroup:(MTLSize)mt {
    _grid = n; _otg = ot; _tg = mt; _kind = NVI_MESH_THREADS; _indexed = NO; _armed = YES; nvmtl_icb_edited(self);
}
- (void)setComputePipelineState:(id<MTLComputePipelineState>)ps { _cps = ps; _isCompute = YES; nvmtl_icb_edited(self); }
- (void)setKernelBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o atIndex:(NSUInteger)i { if (b) nvmtl_icb_list(self, &_kbufs, @[b, @(o), @(i)]); }
- (void)setKernelBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o attributeStride:(NSUInteger)st atIndex:(NSUInteger)i { if (b) nvmtl_icb_list(self, &_kbufs, @[b, @(o), @(i), @(st)]); }
- (void)setImageblockWidth:(NSUInteger)w height:(NSUInteger)h { _ibW = w; _ibH = h; _hasIb = YES; nvmtl_icb_edited(self); }
- (void)nvmtlDispatch:(MTLSize)grid threadsPerThreadgroup:(MTLSize)tg exact:(BOOL)exact {
    _grid = grid; _tg = tg; _isCompute = YES; _armed = YES; _exactThreads = exact; nvmtl_icb_edited(self);
}
- (void)concurrentDispatchThreadgroups:(MTLSize)grid threadsPerThreadgroup:(MTLSize)tg { [self nvmtlDispatch:grid threadsPerThreadgroup:tg exact:NO]; }
- (void)concurrentDispatchThreads:(MTLSize)threads threadsPerThreadgroup:(MTLSize)tg { [self nvmtlDispatch:threads threadsPerThreadgroup:tg exact:YES]; }
- (void)setBarrier { _barrier = YES; nvmtl_icb_edited(self); }
- (void)clearBarrier { _barrier = NO; if (_rec) _rec->barrier = 0; nvmtl_icb_edited(self); }
- (void)setThreadgroupMemoryLength:(NSUInteger)len atIndex:(NSUInteger)i {
    if (!_tgLens) _tgLens = [NSMutableDictionary new];
    _tgLens[@(i)] = @(len); nvmtl_icb_edited(self);
}
- (void)setStageInRegion:(MTLRegion)r { _region = r; _hasRegion = YES; nvmtl_icb_edited(self); }
- (void)setCullMode:(MTLCullMode)m { _cull = m; _hasCull = YES; nvmtl_icb_edited(self); }
- (void)setFrontFacingWinding:(MTLWinding)w { _winding = w; _hasWinding = YES; nvmtl_icb_edited(self); }
- (void)setTriangleFillMode:(MTLTriangleFillMode)f { _fill = f; _hasFill = YES; nvmtl_icb_edited(self); }
- (void)setDepthClipMode:(MTLDepthClipMode)c { _clip = c; _hasClip = YES; nvmtl_icb_edited(self); }
- (void)setDepthStencilState:(id<MTLDepthStencilState>)d { _ds = d; nvmtl_icb_edited(self); }
- (void)setDepthBias:(float)b slopeScale:(float)s clamp:(float)c { _bias = b; _slope = s; _clamp = c; _hasBias = YES; nvmtl_icb_edited(self); }
- (void)nvmtlClear {
    _ps = nil; [_vbufs removeAllObjects]; [_fbufs removeAllObjects]; _ibuf = _pib = _tfb = nil; _armed = NO; _kind = NVI_PRIMITIVES;
    [_obufs removeAllObjects]; [_mbufs removeAllObjects]; [_otgLens removeAllObjects]; _hasIb = NO;
    _hasCull = _hasWinding = _hasFill = _hasClip = _hasBias = NO; _ds = nil;
    _cps = nil; [_kbufs removeAllObjects]; _isCompute = NO; _barrier = NO; [_tgLens removeAllObjects]; _hasRegion = NO;
}
- (void)reset {
    [self nvmtlClear];
    if (_rec) memset(_rec, 0, sizeof *_rec);
    nvmtl_icb_edited(self);
}
@end

static void nvmtl_icb_error(NVMTLCommandBuffer *cb, NSString *what) {
    nvlog("%s", what.UTF8String);
    [cb nvmtlRecordEncodingError:[NSError errorWithDomain:MTLCommandBufferErrorDomain code:MTLCommandBufferErrorInternal
        userInfo:@{ NSLocalizedDescriptionKey: what }]];
}
// Two buffers with copied commands keep the same objects from here on.
static void nvmtl_icb_share_held(NVMTLIndirectCommandBuffer *a, NVMTLIndirectCommandBuffer *b) {
    os_unfair_lock_lock(&gIcbHeldLock);
    if (a->_held != b->_held) { [a->_held unionSet:b->_held]; b->_held = a->_held; }
    os_unfair_lock_unlock(&gIcbHeldLock);
}
static void nvmtl_icb_used(NVMTLCommandBuffer *cb, NVMTLIndirectCommandBuffer *b, NSRange r) {
    if (!cb->_icbUses) cb->_icbUses = [NSMutableArray new];
    [cb->_icbUses addObject:@[b, @(atomic_load_explicit(&gIcbStamp, memory_order_relaxed)), @(r.location), @(r.length)]];
}

@implementation NVMTLIndirectCommandBuffer
- (id<MTLDevice>)device { return _dev; }
- (NSString *)label { return _label; }
- (void)setLabel:(NSString *)l { _label = [l copy]; }
- (NSUInteger)size { return _cmds.count; }
- (void)dealloc { for (NVMTLIndirectCommand *c in _cmds) { c->_owner = nil; c->_rec = NULL; } }   // an app may keep a command
// The commands move to memory that the GPU can write, and the list stays empty.
- (NVMTLBuffer *)nvmtlMemory {
    @synchronized (self) {
        if (_mem) return _mem;
        NVMTLBuffer *m = [NVMTLBuffer new];
        const size_t bytes = _cmds.count * sizeof(nvmtl_icb_record);
        if (nvmtl_vk_buffer_create(bytes, 1, &m->_b) || !m->_b.map) { nvlog("indirect command buffer: no memory for %lu commands", (unsigned long)_cmds.count); return nil; }
        memset(m->_b.map, 0, bytes);
        NSMutableSet *held = [NSMutableSet new];
        nvmtl_icb_record *r = m->_b.map;
        for (NVMTLIndirectCommand *c in _cmds) {
            [c nvmtlPut:r]; [c nvmtlHoldIn:held]; [c nvmtlClear];
            c->_rec = r++;
        }
        _held = held; _mem = m;
        return m;
    }
}
- (NVMTLBuffer *)nvmtlWrittenBy:(NVMTLCommandBuffer *)cb {
    @synchronized (self) {
        NVMTLBuffer *m = [self nvmtlMemory];
        if (!m) { nvmtl_icb_error(cb, @"no memory for an indirect command buffer that the GPU writes"); return nil; }
        if (!_writers) _writers = [NSHashTable weakObjectsHashTable];
        [_writers addObject:cb];
        nvmtl_retain_resource(cb, self); nvmtl_retain_resource(cb, m);
        return m;
    }
}
// Back to the list, when only blits wrote and all of them are done.
- (BOOL)nvmtlSettle {
    @synchronized (self) {
        if (!_mem) return YES;
        if (_named) return NO;
        for (NVMTLCommandBuffer *w in _writers.allObjects) if (!__atomic_load_n(&w->_executionDone, __ATOMIC_ACQUIRE)) return NO;
        NVMTLIcbScope *scope = [NVMTLIcbScope new];
        os_unfair_lock_lock(&gIcbHeldLock); NSArray *held = _held.allObjects; os_unfair_lock_unlock(&gIcbHeldLock);
        for (id o in held) [scope add:o];
        const nvmtl_icb_record *r = _mem->_b.map;
        for (NVMTLIndirectCommand *c in _cmds) if ([c nvmtlTake:r++ from:scope]) {
            for (NVMTLIndirectCommand *d in _cmds) [d nvmtlClear];
            return NO;   // the replay names the error
        }
        for (NVMTLIndirectCommand *c in _cmds) c->_rec = NULL;
        _mem = nil; _held = nil; _writers = nil;
        return YES;
    }
}
// Whether the commands of the range are known only later than now.
- (BOOL)nvmtlMustWait:(NSRange)r {
    if (_mem && ![self nvmtlSettle]) return YES;
    if (atomic_load_explicit(&gIcbAlwaysLate, memory_order_relaxed)) return YES;
    const NSUInteger n = _cmds.count;
    if (r.location >= n) return NO;
    for (NSUInteger i = r.location; i < n && i - r.location < r.length; i++) if (_cmds[i]->_armed) return NO;
    return r.length > 0;   // nothing there yet: the app may encode the commands after this
}
- (MTLResourceID)gpuResourceID {
    MTLResourceID r; r._impl = 0;
    @synchronized (self) {
        NVMTLBuffer *m = [self nvmtlMemory];
        if (m) { _named = YES; r._impl = m.gpuAddress; }
    }
    return r;
}
- (MTLStorageMode)storageMode { return (MTLStorageMode)((_opts >> MTLResourceStorageModeShift) & 0xF); }
- (MTLCPUCacheMode)cpuCacheMode { return (MTLCPUCacheMode)(_opts & 0xF); }
- (MTLHazardTrackingMode)hazardTrackingMode { return nvmtl_res_hazard(nil, _opts); }
- (MTLResourceOptions)resourceOptions { return ((MTLResourceOptions)[self storageMode] << MTLResourceStorageModeShift) | (MTLResourceOptions)[self cpuCacheMode]
                                            | ((MTLResourceOptions)[self hazardTrackingMode] << MTLResourceHazardTrackingModeShift); }
- (id<MTLHeap>)heap { return nil; }
- (NSUInteger)heapOffset { return 0; }
- (BOOL)isAliasable { return NO; }
- (void)makeAliasable {}
- (NSUInteger)allocatedSize { return 0; }
- (kern_return_t)setOwnerWithIdentity:(task_id_token_t)t { return nvmtl_owner_check(t); }
- (id<MTLIndirectComputeCommand>)indirectComputeCommandAtIndex:(NSUInteger)i {
    if (i >= _cmds.count) { nvlog("indirectComputeCommandAtIndex:%lu — this buffer holds %lu", (unsigned long)i, (unsigned long)_cmds.count); return nil; }
    return _cmds[i];
}
- (id<MTLIndirectRenderCommand>)indirectRenderCommandAtIndex:(NSUInteger)i {
    if (i >= _cmds.count) { nvlog("indirectRenderCommandAtIndex:%lu — this buffer holds %lu", (unsigned long)i, (unsigned long)_cmds.count); return nil; }
    return _cmds[i];
}
- (void)resetWithRange:(NSRange)r {
    for (NSUInteger i = r.location; i < r.location + r.length && i < _cmds.count; i++) [_cmds[i] reset];
    if (_mem && !r.location && r.length >= _cmds.count) {   // nothing names the old objects any more
        NSMutableSet *old = nil;
        os_unfair_lock_lock(&gIcbHeldLock); old = _held; _held = [NSMutableSet new]; os_unfair_lock_unlock(&gIcbHeldLock);
        old = nil;
    }
}
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)s { return nvmtl_purge(&_purge, s); }
@end

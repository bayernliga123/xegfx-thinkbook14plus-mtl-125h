/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */
// executeCommandsInBuffer: of commands that are not known while encoding. The GPU of this driver cannot fetch them (a
// command may change the pipeline and the buffers of any stage), so the CPU replays them when they are final: the command
// buffer is cut there into the part before, a part without commands, and the part after. A twin of the encoder waits with
// the empty part. When all work before it is done, or at commit when only the CPU can have changed the commands, the twin
// replays them. Nothing waits before commit, so an uncommitted command buffer or an event cannot block the app.

// A second encoder in the same state. Containers are copied, so that each goes its own way.
id nvmtl_encoder_twin(id e) {
    Class k = object_getClass(e);
    id t = [k alloc];
    const size_t size = class_getInstanceSize(k);
    void **to = (__bridge void *)t, **from = (__bridge void *)e;
    memcpy(to + 1, from + 1, size - sizeof(void *));
    unsigned n = 0; ptrdiff_t start = (ptrdiff_t)size;
    Ivar *iv = class_copyIvarList(k, &n);
    for (unsigned i = 0; i < n; i++) start = MIN(start, ivar_getOffset(iv[i]));
    free(iv);
    size_t w = (size_t)start / sizeof(void *);
    for (const uint8_t *l = class_getIvarLayout(k); l && *l; l++) {   // each byte: words to skip, strong words
        w += *l >> 4;
        for (unsigned c = *l & 15; c; c--, w++) {
            if (!to[w]) continue;
            id o = (__bridge id)to[w];
            const BOOL own = [o isKindOfClass:[NSMutableDictionary class]] || [o isKindOfClass:[NSMutableArray class]] || [o isKindOfClass:[NSMutableSet class]];
            to[w] = own ? (void *)CFBridgingRetain([o mutableCopy]) : (void *)CFRetain(to[w]);
        }
    }
    return t;
}

@implementation NVMTLCommandBuffer (Indirect)
- (NVMTLIcbRun *)nvmtlCutFor:(NVMTLIndirectCommandBuffer *)b range:(NSRange)r from:(NVMTLBuffer *)buf offset:(NSUInteger)off {
    NVMTLIcbRun *run = [NVMTLIcbRun new];
    run->_icb = b; run->_range = r; run->_queue = _queue; run->_encoder = _nEnc; run->_barriers = _icbBarriers;
    if (buf) {
        NVMTLBuffer *m = [NVMTLBuffer new];
        nvmtl_retain_resource(self, buf);
        nvmtl_vk_cmd_barrier(&_c);
        if (nvmtl_vk_buffer_create(16, 1, &m->_b) || !m->_b.map || nvmtl_vk_cmd_copy_buffer(&_c, &buf->_b, off, &m->_b, 0, 8)) {
            nvmtl_icb_error(self, @"executeCommandsInBuffer: the range could not be read from its buffer"); return nil; }
        if (!_scratch) _scratch = [NSMutableArray new];
        [_scratch addObject:m];
        run->_rangeMem = m;
    }
    nvmtl_retain_resource(self, b);
    NVMTLCommandBuffer *cb = [NVMTLCommandBuffer new];
    cb->_queue = _queue; cb->_nEnc = 1;
    [self nvmtlSealPartWithSignal:nil value:0 restart:YES];
    if (_recordingUnavailable) return nil;
    NVMTLSubmissionPart *before = _parts.lastObject;
    if (nvmtl_vk_cmd_begin(&_queue->_q, &cb->_c) || nvmtl_vk_cmd_carry(&cb->_c, &before->commands) || nvmtl_vk_cmd_carry(&_c, &before->commands)) {
        nvmtl_icb_error(self, @"executeCommandsInBuffer: no memory for the commands of an indirect command buffer"); return nil; }
    // the binding tables name the setBytes memory of the part before by handle
    if (before->scratch.count) {
        if (!_scratch) _scratch = [NSMutableArray new];
        [_scratch addObjectsFromArray:before->scratch];
        cb->_scratch = [before->scratch mutableCopy];
    }
    run->_cb = cb;
    NVMTLSubmissionPart *part = [NVMTLSubmissionPart new];
    part->icbRun = run; part->encoders = 1;
    [_parts addObject:part];
    _icbRuns = YES;
    return run;
}
// Everything a command of part `index` can name by address: what this command buffer uses, and what the CPU put into the commands.
- (NVMTLIcbScope *)nvmtlIcbScope:(NSUInteger)index {
    NVMTLIcbScope *s = [NVMTLIcbScope new];
    for (NSUInteger i = index; i < _parts.count; i++) {
        NVMTLSubmissionPart *p = _parts[i];
        if ([p isKindOfClass:[NVMTLSubmissionPart class]]) for (id o in (NVMTLResSet *)p->resources) [s add:o];
    }
    for (id o in _resources) [s add:o];
    NSArray *sets = nil;
    @synchronized (_queue) { sets = [_queue->_sets copy]; }
    for (id o in sets) [s add:o];
    return s;
}
- (NSString *)nvmtlReplayRun:(NVMTLIcbRun *)run part:(NSUInteger)index scope:(NVMTLIcbScope *__strong *)scope {
    NSRange r = run->_range;
    if (run->_rangeMem) { const uint32_t *w = run->_rangeMem->_b.map; r = NSMakeRange(w[0], w[1]); }
    NVMTLIndirectCommandBuffer *b = run->_icb;
    const BOOL render = [run->_enc isKindOfClass:[NVMTLRenderCommandEncoder class]];
    if (render) { NVMTLRenderCommandEncoder *e = run->_enc; if (e->_ps) [e setRenderPipelineState:e->_ps]; }
    @synchronized (b) {
        const nvmtl_icb_record *m = b->_mem ? b->_mem->_b.map : NULL;
        NVMTLIndirectCommand *tmp = nil;
        if (m) {
            if (!*scope) *scope = [self nvmtlIcbScope:index];
            os_unfair_lock_lock(&gIcbHeldLock); NSArray *held = b->_held.allObjects; os_unfair_lock_unlock(&gIcbHeldLock);
            for (id o in held) [*scope add:o];
            tmp = [NVMTLIndirectCommand new];
        }
        for (NSUInteger i = r.location; i < r.location + r.length && i < b->_cmds.count; i++) @autoreleasepool {
            NVMTLIndirectCommand *c = b->_cmds[i];
            if (m) {
                const uint32_t flags = m[i].flags;
                if (!(flags & NVI_ARMED) || !(flags & NVI_COMPUTE) != render) continue;
                // draws nothing, so what it names does not matter: a multi-draw leaves such commands behind
                const BOOL grid = !render || m[i].kind == NVI_MESH_GROUPS || m[i].kind == NVI_MESH_THREADS;
                if (grid ? !m[i].grid[0] || !m[i].grid[1] || !m[i].grid[2] : !m[i].count || !m[i].instances) continue;
                NSString *why = [tmp nvmtlTake:&m[i] from:*scope];
                if (why) return [NSString stringWithFormat:@"indirect command %lu cannot run: %@", (unsigned long)i, why];
                c = tmp;
            } else if (!c->_armed || !c->_isCompute != render) continue;
            [run->_enc nvmtlReplay:c];
        }
    }
    return nil;
}
// Records the commands of part `index` and hands them to it.
- (NSError *)nvmtlRecordRun:(NSUInteger)index scope:(NVMTLIcbScope *__strong *)scope {
    NVMTLSubmissionPart *part = _parts[index];
    NVMTLIcbRun *run = part->icbRun;
    NSString *why = [self nvmtlReplayRun:run part:index scope:scope];
    [(id<MTLCommandEncoder>)run->_enc endEncoding];
    NVMTLCommandBuffer *cb = run->_cb;
    if (why) nvmtl_icb_error(cb, why);
    [cb->_surfDirty removeAllObjects];   // the part after this one publishes the surfaces of the pass
    [cb nvmtlSealPartWithSignal:nil value:0 restart:NO];
    NVMTLSubmissionPart *made = cb->_parts.lastObject;
    cb->_parts = nil;
    nvmtl_cb_lock();
    part->resources = made->resources; part->writeResources = made->writeResources; part->scratch = made->scratch; part->mipWrites = made->mipWrites;
    part->copyBindings = made->copyBindings;
    part->commands = made->commands;
    memset(&made->commands, 0, sizeof made->commands);
    part->icbRun = nil;
    nvmtl_cb_unlock();
    return cb->_cbError;
}
// Before commit: what the CPU alone can change is final now.
- (void)nvmtlIcbCommit {
    if (_committed || _recordingUnavailable) return;
    for (NSArray *u in _icbUses) {
        NVMTLIndirectCommandBuffer *b = u[0];
        const uint64_t stamp = [u[1] unsignedLongLongValue];
        const NSUInteger at = [u[2] unsignedLongValue], n = [u[3] unsignedLongValue];
        if (b->_stamp <= stamp) continue;
        for (NSUInteger i = at; i < b->_cmds.count && i - at < n; i++) if (b->_cmds[i]->_stamp > stamp) {
            atomic_store_explicit(&gIcbAlwaysLate, 1, memory_order_relaxed);
            nvmtl_icb_error(self, [NSString stringWithFormat:@"indirect command %lu was changed after executeCommandsInBuffer was encoded and before commit; "
                @"command buffers encoded from now on replay the commands at commit", (unsigned long)i]);
            break;
        }
    }
    _icbUses = nil;
    NVMTLIcbScope *scope = nil;
    for (NSUInteger i = 0; _icbRuns && !_cbError && i < _parts.count; i++) {
        NVMTLIcbRun *run = ((NVMTLSubmissionPart *)_parts[i])->icbRun;
        if (!run || run->_rangeMem || run->_icb->_mem) continue;
        NSError *e = [self nvmtlRecordRun:i scope:&scope];
        if (e) [self nvmtlRecordEncodingError:e];
    }
}
// All work before the next part is done: records its commands, and those of later parts that nothing in between can change.
- (NSError *)nvmtlIcbDue {
    NVMTLIcbScope *scope = nil;
    NVMTLIcbRun *first = ((NVMTLSubmissionPart *)_parts[_nextPart])->icbRun;
    for (NSUInteger i = _nextPart; i < _parts.count; i++) {
        NVMTLSubmissionPart *p = _parts[i];
        if (p->waitEvent) break;
        NVMTLIcbRun *run = p->icbRun;
        if (!run) continue;
        if (run != first && (run->_encoder != first->_encoder || run->_barriers != first->_barriers || run->_rangeMem
                             || ![run->_enc isKindOfClass:[NVMTLRenderCommandEncoder class]])) break;
        NSError *e = [self nvmtlRecordRun:i scope:&scope];
        if (e) return e;
    }
    return nil;
}
@end

extern void nvmtl_mesh_twin(NVMTLRenderCommandEncoder *from, NVMTLRenderCommandEncoder *to);
extern void nvmtl_mesh_forget(NVMTLRenderCommandEncoder *e);
static NSArray<NVMTLIndirectCommand *> *nvmtl_icb_armed(NVMTLIndirectCommandBuffer *b, NSRange r, BOOL compute) {
    NSMutableArray *l = [NSMutableArray new];
    for (NSUInteger i = r.location; i < b->_cmds.count && i - r.location < r.length; i++)
        if (b->_cmds[i]->_armed && !b->_cmds[i]->_isCompute == !compute) [l addObject:b->_cmds[i]];
    return l;
}
@implementation NVMTLRenderCommandEncoder (Indirect)
// What the commands of a range set is theirs alone: after it the encoder draws with its own state again. Apple's driver does the same
// (icb_random in tools/metal/compare); with the replay alone the last command's pipeline and buffers stayed.
- (void)nvmtlReplay:(NVMTLIndirectCommandBuffer *)b range:(NSRange)r {
    NSArray<NVMTLIndirectCommand *> *list = nvmtl_icb_armed(b, r, NO);
    BOOL state = NO, buffers = NO, mesh = NO, fill = NO, clip = NO, bias = NO;
    for (NVMTLIndirectCommand *c in list) {
        state |= c->_ps || c->_ds || c->_hasCull || c->_hasWinding; buffers |= c->_vbufs.count || c->_fbufs.count;
        mesh |= c->_obufs.count || c->_mbufs.count || c->_otgLens.count; fill |= c->_hasFill; clip |= c->_hasClip; bias |= c->_hasBias;
    }
    nvk_cmdbuf *c = &_cb->_c;
    const BOOL lines = c->poly_set && c->poly_line, clamp = c->depth_clip_set && !c->depth_clip_val;
    const float db[3] = { c->db_const, c->db_slope, c->db_clamp };
    NVMTLRenderCommandEncoder *own = state || buffers || mesh ? nvmtl_encoder_twin(self) : nil;
    if (mesh) nvmtl_mesh_twin(self, own);
    void *bound = buffers ? nvmtl_vk_buffers_keep(c) : NULL;
    for (NVMTLIndirectCommand *cmd in list) [self nvmtlReplay:cmd];
    if (fill) [self setTriangleFillMode:lines ? MTLTriangleFillModeLines : MTLTriangleFillModeFill];
    if (clip) [self setDepthClipMode:clamp ? MTLDepthClipModeClamp : MTLDepthClipModeClip];
    if (bias) [self setDepthBias:db[0] slopeScale:db[1] clamp:db[2]];
    if (buffers) {
        nvmtl_vk_buffers_back(c, bound);
        for (int i = 0; i < NVMTL_NBUFAT; i++) { _vbufAt[i] = own->_vbufAt[i]; _fbufAt[i] = own->_fbufAt[i]; }
        memcpy(_vbufOff, own->_vbufOff, sizeof _vbufOff); memcpy(_vbufBase, own->_vbufBase, sizeof _vbufBase);
        memcpy(_fbufOff, own->_fbufOff, sizeof _fbufOff); memcpy(_fbufBase, own->_fbufBase, sizeof _fbufBase);
        memcpy(_vstride, own->_vstride, sizeof _vstride); _vstrideSet = own->_vstrideSet; _vstrideLarge = own->_vstrideLarge;
    }
    if (mesh) { nvmtl_mesh_forget(self); nvmtl_mesh_twin(own, self); }
    if (!state) return;
    if (own->_ps && own->_ps != _ps) [self setRenderPipelineState:own->_ps];
    [self setDepthStencilState:own->_ds];
    if (_cull != own->_cull) { _cull = own->_cull; if (_begun) nvmtl_vk_cmd_set_cull(c, _cull); }
}
- (void)nvmtlExecuteLater:(NVMTLIndirectCommandBuffer *)b range:(NSRange)r from:(NVMTLBuffer *)buf offset:(NSUInteger)off {
    if (_refused) return;
    const BOOL counts = _visActive || _visPending;
    if (_begun) { [self nvmtlAccumPassDirtyBounds]; [self nvmtlSuspendPass]; _begun = NO; }
    else [self nvmtlEmptyPass];
    [self nvmtlCloseVisibility];
    if (_visRecords.count) {
        if (!_visWritten) _visWritten = [NSMutableSet new];
        NSMutableArray *offsets = [NSMutableArray new];
        for (NSArray *q in _visRecords) [offsets addObject:q[1]];
        [self nvmtlResolveVisibility];
        [_visWritten addObjectsFromArray:offsets];
    }
    _visPending = counts;
    _pass.load |= NVMTL_LOAD_ALL; _load |= NVMTL_LOAD_ALL; _snapInitialLoad = YES;
    for (uint32_t s = NVMTL_SET_VERTEX; s <= NVMTL_SET_FRAGMENT; s++) {
        nvmtl_vk_parked_textures_keep(&_cb->_c, s, NULL); nvmtl_vk_parked_samplers_keep(&_cb->_c, s, 0); }
    NVMTLIcbRun *run = [_cb nvmtlCutFor:b range:r from:buf offset:off];
    if (!run) { _refused = YES; return; }
    NVMTLRenderCommandEncoder *twin = nvmtl_encoder_twin(self);
    twin->_cb = run->_cb;
    twin->_aspectCopy = NO;   // Only the parent exports the final attachment contents, and only it resolves them.
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) twin->_colorResolve[i] = nil;
    twin->_depthResolve = nil; twin->_stencilResolve = nil;
    nvmtl_mesh_twin(self, twin);
    run->_enc = twin;
    for (uint32_t i = 0; i < NVMTL_NCOL; i++) if (_colRoots[i] && _colRoots[i]->_surf) nvmtl_surf_dirty_full(_cb, _colRoots[i]);
    _segDraws++;   // the twin draws somewhere
    if (_ps) {
        [self setRenderPipelineState:_ps];
        _cb->_c.dr_state = 2;
    }
}
@end

@implementation NVMTLComputeCommandEncoder (Indirect)
- (void)nvmtlReplay:(NVMTLIndirectCommandBuffer *)b range:(NSRange)r {   // as for draws: what the commands set ends with them
    NSArray<NVMTLIndirectCommand *> *list = nvmtl_icb_armed(b, r, YES);
    BOOL sets = NO;
    for (NVMTLIndirectCommand *c in list) sets |= c->_cps || c->_kbufs.count || c->_tgLens.count || c->_hasRegion;
    NVMTLComputeCommandEncoder *own = sets ? nvmtl_encoder_twin(self) : nil;
    nvk_cmdbuf *c = &_cb->_c;
    void *bound = sets ? nvmtl_vk_buffers_keep(c) : NULL;
    uint32_t region[6]; memcpy(region, c->si_region, sizeof region); const int hasRegion = c->si_set;
    for (NVMTLIndirectCommand *cmd in list) [self nvmtlReplay:cmd];
    if (!own) return;
    nvmtl_vk_buffers_back(c, bound);
    for (int i = 0; i < NVMTL_NBUFAT; i++) _cBufAt[i] = own->_cBufAt[i];
    memcpy(_cBufOff, own->_cBufOff, sizeof _cBufOff); _cBufMask = own->_cBufMask; _cBufInlineMask = own->_cBufInlineMask;
    memcpy(_cBufInlineLen, own->_cBufInlineLen, sizeof _cBufInlineLen); memcpy(_cBufInlineBase, own->_cBufInlineBase, sizeof _cBufInlineBase);
    _bufAt = own->_bufAt; _cStrides = own->_cStrides; _tgLen = own->_tgLen;
    memcpy(_cTgLen, own->_cTgLen, sizeof _cTgLen); _cTgMask = own->_cTgMask; _e78Key = nil; _e78VarSel = nil;
    memcpy(c->si_region, region, sizeof region); c->si_set = hasRegion;
    if (own->_psDyn) [self setComputePipelineState:own->_psDyn];
    else if (own->_ps && own->_ps != _ps) [self setComputePipelineState:own->_ps];
}
- (void)nvmtlExecuteLater:(NVMTLIndirectCommandBuffer *)b range:(NSRange)r from:(NVMTLBuffer *)buf offset:(NSUInteger)off {
    nvmtl_vk_parked_textures_keep(&_cb->_c, NVMTL_SET_VERTEX, NULL);
    nvmtl_vk_parked_samplers_keep(&_cb->_c, NVMTL_SET_VERTEX, 0);
    NVMTLIcbRun *run = [_cb nvmtlCutFor:b range:r from:buf offset:off];
    if (!run) return;
    run->_cb->_stTwins = [_cb->_stTwins mutableCopy];   // the slots still hold the storage copies: these commands and the later dispatches write them
    _e78NDisp = 0; _e78Loose = NO; _g79Bar = NO; _e78Key = nil;
    NVMTLComputeCommandEncoder *twin = nvmtl_encoder_twin(self);
    twin->_cb = run->_cb;
    run->_enc = twin;
    for (uint32_t w = 0; w < 2; w++) for (uint64_t m = _cSurfMask[w]; m; m &= m - 1)
        nvmtl_surf_dirty_full(_cb, _cSurfTex[(w << 6) | (uint32_t)__builtin_ctzll(m)]);
}
@end

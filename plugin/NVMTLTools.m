/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */
// What Metal's private protocols (MTL...SPI) ask of a driver's objects beyond the public ones. Metal's tool layers (API
// validation, frame capture) send these calls, Swift's "await commandBuffer.completed()" and Apple's frameworks send some.
// A call that no class knows answers 0 (NVMTLForward.m), so only those stand here where 0 is wrong; the others are listed
// with the reason in spi-zero-ok.txt of the selector test. Nothing here is on the path of a plain program.

static BOOL nvmtl_unsupported_call(NSError **err, NSString *what) {
    if (err) *err = [NSError errorWithDomain:MTLLibraryErrorDomain code:MTLLibraryErrorUnsupported userInfo:@{ NSLocalizedDescriptionKey: [what stringByAppendingString:@" is not supported by this driver"] }];
    return NO;
}
// Two resources share memory when they stand in the same heap on ranges that meet. Resources that the heap placed itself
// never do while both are in use.
static BOOL nvmtl_heap_place(id r, NVMTLHeap **h, NSUInteger *off) {
    if ([r isKindOfClass:[NVMTLBuffer class]]) { NVMTLBuffer *b = r; *h = b->_heap ?: b->_subPlaced ? b->_subHeap : nil; *off = b->_heapOffset; }
    else if ([r isKindOfClass:[NVMTLTexture class]]) { NVMTLTexture *t = ((NVMTLTexture *)r)->_parent ?: r; *h = t->_heap ?: t->_subPlaced ? t->_subHeap : nil; *off = t->_heapOffset; }
    else return NO;
    return *h != nil;
}
static BOOL nvmtl_aliases(id a, id b) {
    NVMTLHeap *ha = nil, *hb = nil; NSUInteger oa = 0, ob = 0;
    if (!nvmtl_heap_place(a, &ha, &oa) || !nvmtl_heap_place(b, &hb, &ob) || ha != hb) return NO;
    return oa < ob + [(id<MTLResource>)b allocatedSize] && ob < oa + [(id<MTLResource>)a allocatedSize];
}
static BOOL nvmtl_aliases_list(id a, const __unsafe_unretained id *l, NSUInteger n, BOOL all) {
    for (NSUInteger i = 0; i < n; i++) if (nvmtl_aliases(a, l[i]) != all) return !all;
    return all && n;
}
#define NVMTL_RESOURCE_SPI \
- (uint64_t)allocationID { return (uint64_t)(uintptr_t)self; } /* any number that no other living resource has */ \
- (int)responsibleProcess { return getpid(); } \
- (BOOL)isPurgeable { return [self setPurgeableState:MTLPurgeableStateKeepCurrent] != MTLPurgeableStateNonVolatile; } \
- (MTLResourceOptions)unfilteredResourceOptions { return self.resourceOptions; } \
- (BOOL)doesAliasResource:(id)r { return nvmtl_aliases(self, r); } \
- (BOOL)doesAliasAnyResources:(const __unsafe_unretained id *)r count:(NSUInteger)n { return nvmtl_aliases_list(self, r, n, NO); } \
- (BOOL)doesAliasAllResources:(const __unsafe_unretained id *)r count:(NSUInteger)n { return nvmtl_aliases_list(self, r, n, YES); }
#define NVMTL_TEXT_SPI - (NSString *)formattedDescription:(NSUInteger)indent { return self.description; }

@implementation NVMTLBuffer (NVMTLTools)
NVMTL_RESOURCE_SPI
- (uint64_t)parentGPUAddress { return self.gpuAddress; }
- (NSUInteger)parentGPUSize { return self.length; }
@end

@implementation NVMTLTexture (NVMTLTools)
NVMTL_RESOURCE_SPI
NVMTL_TEXT_SPI
- (NSUInteger)numFaces { MTLTextureType t = self.textureType; return t == MTLTextureTypeCube || t == MTLTextureTypeCubeArray ? 6 : 1; }
- (uint64_t)gpuHandle { return self.gpuResourceID._impl; }
// the resource index is a wish for the place in Apple's table, which this driver does not have
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)f resourceIndex:(NSUInteger)i { return [self newTextureViewWithPixelFormat:f]; }
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)f textureType:(MTLTextureType)t levels:(NSRange)l slices:(NSRange)s resourceIndex:(NSUInteger)i {
    return [self newTextureViewWithPixelFormat:f textureType:t levels:l slices:s]; }
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)f textureType:(MTLTextureType)t levels:(NSRange)l slices:(NSRange)s swizzle:(MTLTextureSwizzleChannels)w resourceIndex:(NSUInteger)i {
    return [self newTextureViewWithPixelFormat:f textureType:t levels:l slices:s swizzle:w]; }
@end

@implementation NVMTLHeap (NVMTLTools)
NVMTL_TEXT_SPI
- (MTLResourceOptions)unfilteredResourceOptions { return self.resourceOptions; }
- (id<MTLAccelerationStructure>)newAccelerationStructureWithSize:(NSUInteger)n resourceIndex:(NSUInteger)i { return [self newAccelerationStructureWithSize:n]; }
- (id<MTLAccelerationStructure>)newAccelerationStructureWithSize:(NSUInteger)n offset:(NSUInteger)o resourceIndex:(NSUInteger)i { return [self newAccelerationStructureWithSize:n offset:o]; }
@end

@implementation NVMTLCommandQueue (NVMTLTools)
- (BOOL)executionEnabled { return YES; }
@end

@implementation NVMTLCommandBuffer (NVMTLTools)
- (BOOL)isCommitted { return _committed; }
// The deadline is a hint to the scheduler; the work is not.
- (void)commitWithDeadline:(uint64_t)t { [self commit]; }
- (BOOL)commitAndWaitUntilSubmittedWithDeadline:(uint64_t)t { [self commit]; [self waitUntilScheduled]; return YES; }
// Swift's await: unlike a handler this may come after the end, and is then called at once.
- (void)__waitUntilCompletedAsync:(MTLCommandBufferHandler)h {
    [_completionCondition lock];
    const BOOL done = _completionReady;
    if (!done) { if (!_handlers) _handlers = [NSMutableArray new]; [_handlers addObject:[h copy]]; _nHandlers++; }
    [_completionCondition unlock];
    if (done) h(self);
}
- (void)__waitUntilScheduledAsync:(MTLCommandBufferHandler)h {
    [_completionCondition lock];
    const BOOL done = _wasScheduled;
    if (!done) { if (!_scheduledHandlers) _scheduledHandlers = [NSMutableArray new]; [_scheduledHandlers addObject:[h copy]]; }
    [_completionCondition unlock];
    if (done) h(self);
}
- (void)presentDrawable:(id<MTLDrawable>)d options:(NSDictionary *)o { [self presentDrawable:d]; }
// one GPU, one agent: the signal at the end of the work so far fulfils both
- (void)encodeSignalEvent:(id<MTLEvent>)e value:(uint64_t)v agentMask:(uint64_t)m { [self encodeSignalEvent:e value:v]; }
- (void)encodeSignalEventScheduled:(id<MTLEvent>)e value:(uint64_t)v { [self encodeSignalEvent:e value:v]; }
- (id<MTLComputeCommandEncoder>)computeCommandEncoderWithDispatchType:(MTLDispatchType)t substreamCount:(uint32_t)n { return [self computeCommandEncoderWithDispatchType:t]; }
@end

@implementation NVMTLComputeCommandEncoder (NVMTLTools)
- (id<MTLCommandBuffer>)commandBuffer { return _over ? nil : _cb; }
- (id)endEncodingAndRetrieveProgramAddressTable { [self endEncoding]; return nil; }
// GPU control flow of Apple's own encoders: without it the commands inside would run once and always
- (void)encodeStartIf:(id)b offset:(NSUInteger)o comparison:(NSUInteger)c referenceValue:(uint32_t)v { nvmtl_encoder_refuse(_cb, "a conditional block of commands"); }
- (void)encodeStartWhile:(id)b offset:(NSUInteger)o comparison:(NSUInteger)c referenceValue:(uint32_t)v { nvmtl_encoder_refuse(_cb, "a loop of commands"); }
- (void)encodeStartDoWhile { nvmtl_encoder_refuse(_cb, "a loop of commands"); }
- (void)dispatchThreadsWithIndirectBuffer:(id)b indirectBufferOffset:(NSUInteger)o { nvmtl_encoder_refuse(_cb, "an indirect dispatch by threads"); }
@end
@implementation NVMTLRenderCommandEncoder (NVMTLTools)
- (id<MTLCommandBuffer>)commandBuffer { return _over ? nil : _cb; }
- (id)endEncodingAndRetrieveProgramAddressTable { [self endEncoding]; return nil; }
- (void)setDepthClipModeSPI:(MTLDepthClipMode)m { [self setDepthClipMode:m]; }
- (void)setTriangleFrontFillMode:(MTLTriangleFillMode)f backFillMode:(MTLTriangleFillMode)b {
    if (f == b) [self setTriangleFillMode:f]; else nvmtl_encoder_refuse(_cb, "a fill mode for each side of a triangle"); }
- (void)setVertexSamplerState:(id<MTLSamplerState>)s lodMinClamp:(float)lo lodMaxClamp:(float)hi lodBias:(float)bias atIndex:(NSUInteger)i {
    if (bias != 0) nvmtl_encoder_refuse(_cb, "a level bias given with the sampler"); else [self setVertexSamplerState:s lodMinClamp:lo lodMaxClamp:hi atIndex:i]; }
- (void)setFragmentSamplerState:(id<MTLSamplerState>)s lodMinClamp:(float)lo lodMaxClamp:(float)hi lodBias:(float)bias atIndex:(NSUInteger)i {
    if (bias != 0) nvmtl_encoder_refuse(_cb, "a level bias given with the sampler"); else [self setFragmentSamplerState:s lodMinClamp:lo lodMaxClamp:hi atIndex:i]; }
- (void)setVertexAmplificationMode:(NSUInteger)m value:(NSUInteger)v { if (m) nvmtl_encoder_refuse(_cb, "vertex amplification"); }
- (void)dispatchThreadsPerTile:(MTLSize)s inRegion:(MTLRegion)r { [self dispatchThreadsPerTile:s]; }
- (void)dispatchThreadsPerTile:(MTLSize)s inRegion:(MTLRegion)r withRenderTargetArrayIndex:(uint32_t)i { [self dispatchThreadsPerTile:s]; }
- (void)dispatchThreadsPerTile:(MTLSize)s inRegion:(MTLRegion)r withRenderTargetArrayIndex:(uint32_t)i withCondition:(NSInteger)c { [self dispatchThreadsPerTile:s]; }
- (void)dispatchThreadsPerTile:(MTLSize)s withCondition:(NSInteger)c { [self dispatchThreadsPerTile:s]; }
// tables and acceleration structures of the object and mesh stages
- (void)nvmtlMeshStage:(id)x { if (x) nvmtl_encoder_refuse(_cb, "a function table or acceleration structure of the object or mesh stage"); }
- (void)setMeshVisibleFunctionTable:(id)t atBufferIndex:(NSUInteger)i { [self nvmtlMeshStage:t]; }
- (void)setObjectVisibleFunctionTable:(id)t atBufferIndex:(NSUInteger)i { [self nvmtlMeshStage:t]; }
- (void)setMeshIntersectionFunctionTable:(id)t atBufferIndex:(NSUInteger)i { [self nvmtlMeshStage:t]; }
- (void)setObjectIntersectionFunctionTable:(id)t atBufferIndex:(NSUInteger)i { [self nvmtlMeshStage:t]; }
- (void)setMeshAccelerationStructure:(id)t atBufferIndex:(NSUInteger)i { [self nvmtlMeshStage:t]; }
- (void)setObjectAccelerationStructure:(id)t atBufferIndex:(NSUInteger)i { [self nvmtlMeshStage:t]; }
- (void)setMeshVisibleFunctionTables:(const __unsafe_unretained id *)t withBufferRange:(NSRange)r { for (NSUInteger k = 0; t && k < r.length; k++) [self nvmtlMeshStage:t[k]]; }
- (void)setObjectVisibleFunctionTables:(const __unsafe_unretained id *)t withBufferRange:(NSRange)r { [self setMeshVisibleFunctionTables:t withBufferRange:r]; }
- (void)setMeshIntersectionFunctionTables:(const __unsafe_unretained id *)t withBufferRange:(NSRange)r { [self setMeshVisibleFunctionTables:t withBufferRange:r]; }
- (void)setObjectIntersectionFunctionTables:(const __unsafe_unretained id *)t withBufferRange:(NSRange)r { [self setMeshVisibleFunctionTables:t withBufferRange:r]; }
@end
@implementation NVMTLBlitCommandEncoder (NVMTLTools)
- (id<MTLCommandBuffer>)commandBuffer { return _cb; }
- (id)endEncodingAndRetrieveProgramAddressTable { [self endEncoding]; return nil; }
- (void)fillBuffer:(id<MTLBuffer>)buf range:(NSRange)r pattern4:(uint32_t)word {
    _didRealOp = YES;
    NVMTLBuffer *b = [(id)buf isKindOfClass:[NVMTLBuffer class]] ? (NVMTLBuffer *)buf : nil;
    if (b) { [_cb->_resources addObject:b]; nvmtl_retain_write(_cb, b); }
    if (!b || (r.location | r.length) & 3 || nvmtl_vk_cmd_fill_word(&_cb->_c, &b->_b, r.location, r.length, word)) nvmtl_encoder_refuse(_cb, "this fill of a buffer with a word");
}
- (void)copyFromTexture:(id<MTLTexture>)s sourceSlice:(NSUInteger)ss sourceLevel:(NSUInteger)sl sourceOrigin:(MTLOrigin)so sourceSize:(MTLSize)z toTexture:(id<MTLTexture>)d
       destinationSlice:(NSUInteger)ds destinationLevel:(NSUInteger)dl destinationOrigin:(MTLOrigin)o options:(MTLBlitOption)opt {
    if (opt) nvmtl_encoder_refuse(_cb, "a copy of one plane between textures");
    else [self copyFromTexture:s sourceSlice:ss sourceLevel:sl sourceOrigin:so sourceSize:z toTexture:d destinationSlice:ds destinationLevel:dl destinationOrigin:o];
}
- (void)fillTexture:(id)t level:(NSUInteger)l slice:(NSUInteger)s region:(MTLRegion)r bytes:(const void *)p length:(NSUInteger)n { nvmtl_encoder_refuse(_cb, "a fill of a texture region"); }
- (void)fillTexture:(id)t level:(NSUInteger)l slice:(NSUInteger)s region:(MTLRegion)r color:(MTLClearColor)c { nvmtl_encoder_refuse(_cb, "a fill of a texture region"); }
- (void)fillTexture:(id)t level:(NSUInteger)l slice:(NSUInteger)s region:(MTLRegion)r color:(MTLClearColor)c pixelFormat:(MTLPixelFormat)f { nvmtl_encoder_refuse(_cb, "a fill of a texture region"); }
@end
@implementation NVMTLParallelRenderCommandEncoder (NVMTLTools)
- (id<MTLCommandBuffer>)commandBuffer { return _ended ? nil : _cb; }
- (id)endEncodingAndRetrieveProgramAddressTable { [self endEncoding]; return nil; }
@end
@implementation NVMTLAccelerationStructureCommandEncoder (NVMTLTools)
- (id<MTLCommandBuffer>)commandBuffer { return _cb; }
- (id)endEncodingAndRetrieveProgramAddressTable { [self endEncoding]; return nil; }
@end

@implementation NVMTLAccelerationStructure (NVMTLTools)
- (uint64_t)gpuHandle { return self.gpuResourceID._impl; }
- (uint64_t)uniqueIdentifier { return self.gpuResourceID._impl; }
- (uint64_t)accelerationStructureUniqueIdentifier { return self.gpuResourceID._impl; }
@end
@implementation NVMTLVisibleFunctionTable (NVMTLTools)
- (uint64_t)gpuAddress { return self.gpuResourceID._impl; }
- (uint64_t)gpuHandle { return self.gpuResourceID._impl; }
- (uint64_t)uniqueIdentifier { return self.gpuResourceID._impl; }
@end
@implementation NVMTLIntersectionFunctionTable (NVMTLTools)
- (uint64_t)gpuHandle { return self.gpuResourceID._impl; }
- (uint64_t)uniqueIdentifier { return self.gpuResourceID._impl; }
@end
@implementation NVMTLSamplerState (NVMTLTools)
- (uint64_t)gpuHandle { return self.gpuResourceID._impl; }
- (uint64_t)uniqueIdentifier { return self.gpuResourceID._impl; }
@end
@implementation NVMTLDepthStencilState (NVMTLTools)
- (uint64_t)uniqueIdentifier { return self.gpuResourceID._impl; }
@end
@implementation NVMTLResidencySet (NVMTLTools)
- (NSArray *)allCommittedAllocations { return self.allAllocations; }
@end

// Frame capture reads the header through the pointer without a look at it
typedef struct { uint64_t headerSize; uint32_t commandTypes; uint8_t inheritPipelineState, inheritBuffers, vertexBuffers, fragmentBuffers, kernelBuffers, objectBuffers, meshBuffers,
    rayTracing, dynamicStride, kernelThreadgroupMemory, objectThreadgroupMemory, scissorRects, viewports, inheritDepthStencilState, inheritDepthBias, inheritStencilReference,
    inheritDepthClip, inheritCull, inheritWinding, inheritFill, inheritDepthBounds, inheritScissors, inheritViewports, inheritBlendColor; int64_t allowOverride; uint64_t size; } nvmtl_icb_header;
_Static_assert(sizeof(nvmtl_icb_header) == 56 && offsetof(nvmtl_icb_header, allowOverride) == 40, "MTLIndirectCommandBufferHeader of macOS 26");
@implementation NVMTLIndirectCommandBuffer (NVMTLTools)
- (uint64_t)gpuHandle { return self.gpuResourceID._impl; }
- (uint64_t)gpuAddress { return self.gpuResourceID._impl; }
- (uint64_t)uniqueIdentifier { return self.gpuResourceID._impl; }
- (void)getHeader:(void **)out headerSize:(NSUInteger *)n {
    static char kept;
    if (n) *n = sizeof(nvmtl_icb_header);
    if (!out) return;
    @synchronized (self) {
        NSMutableData *m = objc_getAssociatedObject(self, &kept);
        if (!m) {
            m = [NSMutableData dataWithLength:sizeof(nvmtl_icb_header)];
            nvmtl_icb_header *h = m.mutableBytes; MTLIndirectCommandBufferDescriptor *d = _madeFrom;
            h->headerSize = sizeof *h; h->commandTypes = (uint32_t)d.commandTypes;
            h->inheritPipelineState = d.inheritPipelineState; h->inheritBuffers = d.inheritBuffers;
            h->vertexBuffers = d.maxVertexBufferBindCount; h->fragmentBuffers = d.maxFragmentBufferBindCount; h->kernelBuffers = d.maxKernelBufferBindCount;
            h->objectBuffers = d.maxObjectBufferBindCount; h->meshBuffers = d.maxMeshBufferBindCount;
            h->rayTracing = d.supportRayTracing; h->dynamicStride = d.supportDynamicAttributeStride;
            h->kernelThreadgroupMemory = d.maxKernelThreadgroupMemoryBindCount; h->objectThreadgroupMemory = d.maxObjectThreadgroupMemoryBindCount;
            // the render states that a command of this driver cannot set come from the encoder
            memset(&h->inheritDepthStencilState, 1, offsetof(nvmtl_icb_header, allowOverride) - offsetof(nvmtl_icb_header, inheritDepthStencilState));
            h->size = self.size;
            objc_setAssociatedObject(self, &kept, m, OBJC_ASSOCIATION_RETAIN);
        }
        *out = m.mutableBytes;
    }
}
@end

@implementation NVMTLRenderPipelineState (NVMTLTools)
- (NSInteger)shaderValidationState { return MTLShaderValidationDisabled; }
- (uint64_t)gpuHandle { return self.gpuResourceID._impl; }
- (id)vertexFunctionHandleWithFunction:(id<MTLFunction>)f { return [self functionHandleWithFunction:f stage:MTLRenderStageVertex]; }
- (id)fragmentFunctionHandleWithFunction:(id<MTLFunction>)f { return [self functionHandleWithFunction:f stage:MTLRenderStageFragment]; }
- (id)objectFunctionHandleWithFunction:(id<MTLFunction>)f { return [self functionHandleWithFunction:f stage:MTLRenderStageObject]; }
- (id)meshFunctionHandleWithFunction:(id<MTLFunction>)f { return [self functionHandleWithFunction:f stage:MTLRenderStageMesh]; }
- (id)newVisibleFunctionTableFromVertexStageWithDescriptor:(id)d { return [self newVisibleFunctionTableWithDescriptor:d stage:MTLRenderStageVertex]; }
- (id)newVisibleFunctionTableFromFragmentStageWithDescriptor:(id)d { return [self newVisibleFunctionTableWithDescriptor:d stage:MTLRenderStageFragment]; }
- (id)newVisibleFunctionTableFromObjectStageWithDescriptor:(id)d { return [self newVisibleFunctionTableWithDescriptor:d stage:MTLRenderStageObject]; }
- (id)newVisibleFunctionTableFromMeshStageWithDescriptor:(id)d { return [self newVisibleFunctionTableWithDescriptor:d stage:MTLRenderStageMesh]; }
- (id)newVertexIntersectionFunctionTableWithDescriptor:(id)d { return [self newIntersectionFunctionTableWithDescriptor:d stage:MTLRenderStageVertex]; }
- (id)newFragmentIntersectionFunctionTableWithDescriptor:(id)d { return [self newIntersectionFunctionTableWithDescriptor:d stage:MTLRenderStageFragment]; }
- (id)newObjectIntersectionFunctionTableWithDescriptor:(id)d { return [self newIntersectionFunctionTableWithDescriptor:d stage:MTLRenderStageObject]; }
- (id)newMeshIntersectionFunctionTableWithDescriptor:(id)d { return [self newIntersectionFunctionTableWithDescriptor:d stage:MTLRenderStageMesh]; }
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithAdditionalBinaryFunctions:(NSArray *)v fragmentAdditionalBinaryFunctions:(NSArray *)f error:(NSError **)err {
    MTLRenderPipelineFunctionsDescriptor *d = [MTLRenderPipelineFunctionsDescriptor new];
    d.vertexAdditionalBinaryFunctions = v; d.fragmentAdditionalBinaryFunctions = f;
    return [self newRenderPipelineStateWithAdditionalBinaryFunctions:d error:err];
}
- (id<MTLRenderPipelineState>)newTileRenderPipelineStateWithAdditionalBinaryFunctions:(NSArray *)a error:(NSError **)err { nvmtl_unsupported_call(err, @"A tile pipeline"); return nil; }
@end
@implementation NVMTLComputePipelineState (NVMTLTools)
- (NSInteger)shaderValidationState { return MTLShaderValidationDisabled; }
- (uint64_t)gpuHandle { return self.gpuResourceID._impl; }
- (id<MTLComputePipelineState>)newComputePipelineStateWithAdditionalBinaryFunctions:(NSArray *)a resourceIndices:(NSUInteger *)i error:(NSError **)err {
    return [self newComputePipelineStateWithAdditionalBinaryFunctions:a error:err]; }
@end

// Reflection. dataTypeDescription is the one name for what bufferPointerType, bufferStructType and the texture answers describe.
@implementation NVMTLArgument (NVMTLTools)
NVMTL_TEXT_SPI
- (MTLType *)dataTypeDescription {
    if (_type != MTLArgumentTypeTexture) return _bufPtr ?: (id)_bufStruct;
    NVMTLTextureReferenceType *t = [NVMTLTextureReferenceType new];
    t->_dataType = MTLDataTypeTexture; t->_texDataType = _texDataType; t->_texType = _texType; t->_access = _access; t->_depth = _depth;
    return t;
}
@end
// The older names of these questions, which the tools use, and the one name for "what is it made of"
@implementation NVMTLStructMember (NVMTLTools)
- (NSUInteger)indirectArgumentIndex { return self.argumentIndex; }
- (MTLType *)dataTypeDescription { return _struct ?: _array ?: _ptr ?: (id)_texRef; }
@end
@implementation NVMTLArrayType (NVMTLTools)
- (NSUInteger)indirectArgumentIndexStride { return self.argumentIndexStride; }
- (MTLType *)elementTypeDescription { return _elemStruct ?: _elemArray ?: _ptr ?: (id)_texRef; }
@end
@implementation NVMTLPointerType (NVMTLTools)
- (MTLType *)elementTypeDescription { return _elemStruct; }
- (MTLStructType *)structType { return _elemStruct; }
@end
@implementation NVMTLStageInArgument (NVMTLTools)
- (BOOL)isVertexDescriptorBuffer { return YES; }
@end
@implementation NVMTLVertexAttribute (NVMTLTools)
NVMTL_TEXT_SPI
@end
@implementation NVMTLRenderPipelineReflection (NVMTLTools)
NVMTL_TEXT_SPI
- (NSArray *)objectArguments { return _o ?: @[]; }
- (NSArray *)meshArguments { return _m ?: @[]; }
- (NSArray *)vertexBuiltInArguments { return @[]; }
- (NSArray *)objectBuiltInArguments { return @[]; }
- (NSArray *)meshBuiltInArguments { return @[]; }
@end
@implementation NVMTLComputePipelineReflection (NVMTLTools)
NVMTL_TEXT_SPI
- (NSArray *)builtInArguments { return @[]; }
@end

@implementation NVMTLFunction (NVMTLTools)
- (NSArray *)bindings { return nvmtl_arguments_for_function(self); }
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferIndex:(NSUInteger)i pipelineLibrary:(id)l { return [self newArgumentEncoderWithBufferIndex:i]; }
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferIndex:(NSUInteger)i reflection:(MTLAutoreleasedArgument *)r pipelineLibrary:(id)l { return [self newArgumentEncoderWithBufferIndex:i reflection:r]; }
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferIndex:(NSUInteger)i reflection:(MTLAutoreleasedArgument *)r binaryArchives:(NSArray *)a { return [self newArgumentEncoderWithBufferIndex:i reflection:r]; }
- (id)reflectionWithOptions:(NSUInteger)o pipelineLibrary:(id)l { return [self reflectionWithOptions:o]; }
- (id)reflectionWithOptions:(NSUInteger)o binaryArchives:(NSArray *)a { return [self reflectionWithOptions:o]; }
- (void)reflectionWithOptions:(NSUInteger)o completionHandler:(void (^)(id))h { h([self reflectionWithOptions:o]); }
// The type in which a vertex or mesh function names the layer to draw into; 0 = it names none
- (MTLDataType)renderTargetArrayIndexType {
    NSString *air = nvmtl_fn_air(self), *mark = @"!\"air.arg_type_name\", !\"";
    NSRange a = [air rangeOfString:@"!\"air.render_target_array_index\""]; if (!air || a.location == NSNotFound) return MTLDataTypeNone;
    NSRange line = [air lineRangeForRange:a], t = [air rangeOfString:mark options:0 range:NSMakeRange(a.location, NSMaxRange(line) - a.location)];
    if (t.location == NSNotFound) return MTLDataTypeUInt;
    return nvmtl_datatype_for_air_name([[air substringWithRange:NSMakeRange(NSMaxRange(t), NSMaxRange(line) - NSMaxRange(t))] componentsSeparatedByString:@"\""][0]);
}
@end

@implementation NVMTLLibrary (NVMTLTools)
- (id<MTLFunction>)newFunctionWithDescriptor:(MTLFunctionDescriptor *)d destinationArchive:(id)a error:(NSError **)err { return [self newFunctionWithDescriptor:d error:err]; }
- (id<MTLFunction>)newFunctionWithName:(NSString *)n constantValues:(MTLFunctionConstantValues *)v functionCache:(id)c error:(NSError **)err { return [self newFunctionWithName:n constantValues:v error:err]; }
- (id<MTLFunction>)newFunctionWithName:(NSString *)n constantValues:(MTLFunctionConstantValues *)v pipelineLibrary:(id)l error:(NSError **)err { return [self newFunctionWithName:n constantValues:v error:err]; }
- (void)newFunctionWithName:(NSString *)n constantValues:(MTLFunctionConstantValues *)v pipelineLibrary:(id)l completionHandler:(void (^)(id<MTLFunction>, NSError *))h { [self newFunctionWithName:n constantValues:v completionHandler:h]; }
@end

@implementation NVMTLDynamicLibrary (NVMTLTools)
NVMTL_TEXT_SPI
- (BOOL)serializeToURL:(NSURL *)u options:(NSUInteger)o error:(NSError **)err { return [self serializeToURL:u error:err]; }
- (NSString *)libraryPath { return nvmtl_library_file(_lib); }
- (const void *)libraryUUID {   // 32 bytes, read through the pointer
    static char kept; NSData *k = objc_getAssociatedObject(self, &kept);
    if (!k) { NSMutableData *m = [NSMutableData dataWithData:nvmtl_library_content_key(_lib) ?: [NSData data]]; m.length = 32; k = m; objc_setAssociatedObject(self, &kept, k, OBJC_ASSOCIATION_RETAIN); }
    return k.bytes;
}
@end
@implementation NVMTLBinaryArchive (NVMTLTools)
NVMTL_TEXT_SPI
- (BOOL)recompileToArchiveWithURL:(NSURL *)u error:(NSError **)err { return nvmtl_unsupported_call(err, @"To compile a binary archive again"); }
@end

@interface NSObject (NVMTLTools)
- (instancetype)initWithBaseObject:(id)base parent:(id)parent;
@end
// Shader validation binds buffers through a table that only shaders instrumented by Apple's compiler read, and the code of
// this driver is not made by that compiler: such a program would compute with no buffers at all. Metal has no question
// "can this device do it": it asks the new device for _deviceWrapper and puts its layer around the device when the answer
// is the device itself; anything else is registered as it is. So with shader validation on, Metal's service gets this
// stand-in, whose answer is the real device, or that device inside the API validation layer when that is asked for too.
@interface NVMTLUnwrappedDevice : NSObject { @public id _real, _registered; } @end
@implementation NVMTLUnwrappedDevice
- (id)forwardingTargetForSelector:(SEL)s { return _real; }
- (BOOL)respondsToSelector:(SEL)s { return [super respondsToSelector:s] || [_real respondsToSelector:s]; }
- (BOOL)conformsToProtocol:(Protocol *)p { return [_real conformsToProtocol:p]; }   // Metal checks that it was given a device
- (id)_deviceWrapper { return _registered; }
@end
static id nvmtl_decline_shader_validation(NVMTLDevice *real) {
    BOOL (*sv)(void) = dlsym(RTLD_DEFAULT, "MTLGPUDebugEnabled"), (*api)(void) = dlsym(RTLD_DEFAULT, "MTLAPIDebugEnabled");
    if (!sv || !sv()) return real;
    NVMTLUnwrappedDevice *d = [NVMTLUnwrappedDevice new];
    d->_real = d->_registered = real;
    if (api && api()) d->_registered = [[NSClassFromString(@"MTLDebugDevice") alloc] initWithBaseObject:real parent:nil] ?: real;
    static char kept; objc_setAssociatedObject(real, &kept, d, OBJC_ASSOCIATION_RETAIN);   // the service refers to it weakly
    NSLog(@"Metal Shader Validation is not supported by this GPU driver; the program runs without it");
    return d;
}

// Apple's versions hand the function to MTLLoader, which reads it as an _MTLFunction of Apple's own and ends the process.
// The answer (the caller releases it) is the list the pipeline links with: the given libraries first, then those the
// function's library was compiled with or names as imports. A file that is missing is left to the link, which names it.
@implementation NVMTLDevice (NVMTLTools)
// Metal's own answer comes from a table of Apple's GPU families
- (BOOL)supportsMeshShaders { return [self supportsFamily:MTLGPUFamilyMetal3]; }
// Apple's base answers these longer names with a library of its own, which this driver cannot link
- (id<MTLDynamicLibrary>)newDynamicLibraryWithURL:(NSURL *)url options:(NSUInteger)o error:(NSError **)err { return [self newDynamicLibraryWithURL:url error:err]; }
- (id<MTLDynamicLibrary>)newDynamicLibrary:(id<MTLLibrary>)lib computeDescriptor:(id)d error:(NSError **)err { return [self newDynamicLibrary:lib error:err]; }
- (id<MTLDynamicLibrary>)newDynamicLibraryWithDescriptor:(id)d error:(NSError **)err { return [self newDynamicLibrary:[d valueForKey:@"library"] error:err]; }
- (id<MTLAccelerationStructure>)newAccelerationStructureWithSize:(NSUInteger)n withDescriptor:(id)d { return [self newAccelerationStructureWithSize:n]; }
- (BOOL)supportsMeshShadersInICB { return [self supportsMeshShaders]; }
- (id<MTLArgumentEncoder>)newIndirectArgumentEncoderWithArguments:(NSArray *)a { return [self newArgumentEncoderWithArguments:a]; }   // the older name
- (id)newLibraryWithCIFiltersForComputePipeline:(NSArray *)f imageFilterFunctionInfo:(const void *)i error:(NSError **)err { nvmtl_unsupported_call(err, @"A library of Core Image filters for a compute pipeline"); return nil; }
- (id)newLibraryWithGraphs:(id)g functions:(NSArray *)f error:(NSError **)err { nvmtl_unsupported_call(err, @"A library made from graphs"); return nil; }
- (id)newLibraryWithGraphsSPI:(id)g functions:(NSArray *)f error:(NSError **)err { return [self newLibraryWithGraphs:g functions:f error:err]; }
- (NSArray *)loadDynamicLibrariesForFunction:(id<MTLFunction>)f insertLibraries:(NSArray *)given options:(NSUInteger)o error:(NSError **)err NS_RETURNS_RETAINED {
    if (err) *err = nil;
    if (![(id)f isKindOfClass:[NVMTLFunction class]]) return given ? [given copy] : [NSArray new];
    NSArray<NSString *> *paths = nil;
    NSMutableArray *all = [nvmtl_dylibs_for((NVMTLFunction *)f, given, &paths) mutableCopy];
    for (NSString *p in paths) { id l = nvmtl_new_dylib_url([NSURL fileURLWithPath:p], NULL); if (l) [all addObject:l]; }
    return all;
}
- (NSArray *)loadDynamicLibrariesForFunction:(id<MTLFunction>)f insertLibraries:(NSArray *)given error:(NSError **)err NS_RETURNS_RETAINED {
    return [self loadDynamicLibrariesForFunction:f insertLibraries:given options:0 error:err];
}
@end

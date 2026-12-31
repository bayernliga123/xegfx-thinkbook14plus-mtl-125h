#import "common.h"

static id<MTLIndirectCommandBuffer> indirect(BOOL compute) {
    MTLIndirectCommandBufferDescriptor *d=[MTLIndirectCommandBufferDescriptor new];
    d.commandTypes=compute?MTLIndirectCommandTypeConcurrentDispatch:MTLIndirectCommandTypeDraw;
    d.inheritPipelineState=YES;
    d.inheritBuffers=YES;
    id<MTLIndirectCommandBuffer> icb=[gpu newIndirectCommandBufferWithDescriptor:d
        maxCommandCount:1 options:SHARED];
    REQUIRE(icb,@"ICB allocation failed");
    return icb;
}
static CP buildCompute(MTLComputePipelineDescriptor *d) {
    NSError *error=nil;
    CP ps=[gpu newComputePipelineStateWithDescriptor:d options:0 reflection:nil error:&error];
    REQUIRE(ps,@"compute pipeline %@",error);
    return ps;
}
static void renderIndirect(int kind) {
    Tex t=target(RGBA,8,8);
    MTLRenderPipelineDescriptor *pd=pipeline(@SCREEN WHITE,RGBA);
    pd.supportIndirectCommandBuffers=kind==2;
    Render e=beginRender(pass(t),renderPSO(pd));
    if(kind==2) {
        id<MTLIndirectCommandBuffer> icb=indirect(NO);
        [[icb indirectRenderCommandAtIndex:0] drawPrimitives:MTLPrimitiveTypeTriangle
            vertexStart:0 vertexCount:3 instanceCount:1 baseInstance:0];
        [e executeCommandsInBuffer:icb withRange:NSMakeRange(0,1)];
    } else if(kind==1) {
        MTLDrawIndexedPrimitivesIndirectArguments args={3,1,0,0,0};
        uint32_t indices[]={0,1,2};
        [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexType:MTLIndexTypeUInt32
            indexBuffer:bytes(indices,sizeof indices) indexBufferOffset:0
            indirectBuffer:bytes(&args,sizeof args) indirectBufferOffset:0];
    } else {
        MTLDrawPrimitivesIndirectArguments args={3,1,0,0};
        [e drawPrimitives:MTLPrimitiveTypeTriangle indirectBuffer:bytes(&args,sizeof args) indirectBufferOffset:0];
    }
    [e endEncoding];
    solid(t,UINT32_MAX);
}
static void grid(int kind) {
    Buf r=buffer(64*4);
    memset(r.contents,0,256);
    MTLComputePipelineDescriptor *d=[MTLComputePipelineDescriptor new];
    d.computeFunction=fn(library(@"kernel void k(device uint *out [[buffer(0)]],"
        "uint i [[thread_position_in_grid]]){out[i]=3*i+1;}"),@"k");
    d.supportIndirectCommandBuffers=kind==2;
    CP ps=buildCompute(d);
    Compute e=[cb computeCommandEncoder];
    [e setComputePipelineState:ps];
    [e setBuffer:r offset:0 atIndex:0];
    MTLSize group=MTLSizeMake(16,1,1);
    if(kind==2) {
        id<MTLIndirectCommandBuffer> icb=indirect(YES);
        [[icb indirectComputeCommandAtIndex:0] concurrentDispatchThreadgroups:MTLSizeMake(3,1,1)
            threadsPerThreadgroup:group];
        [e executeCommandsInBuffer:icb withRange:NSMakeRange(0,1)];
    } else if(kind==1) {
        MTLDispatchThreadgroupsIndirectArguments a={{3,1,1}};
        [e dispatchThreadgroupsWithIndirectBuffer:bytes(&a,sizeof a) indirectBufferOffset:0
            threadsPerThreadgroup:group];
    } else [e dispatchThreads:MTLSizeMake(37,1,1) threadsPerThreadgroup:group];
    [e endEncoding];
    finish();
    for(int i=0;i<64;i++) equal(i,0,((uint32_t *)r.contents)[i],i<(kind?48:37)?3*i+1:0);
}
static void visibility(BOOL counting) {
    Buf r=buffer(16);
    memset(r.contents,0,16);
    Tex t=target(RGBA,8,8);
    MTLRenderPassDescriptor *p=pass(t);
    p.visibilityResultBuffer=r;
    Render e=beginRender(p,renderPSO(pipeline(@SCREEN WHITE,RGBA)));
    MTLVisibilityResultMode mode=counting?MTLVisibilityResultModeCounting:MTLVisibilityResultModeBoolean;
    [e setVisibilityResultMode:mode offset:0];
    draw(e);
    [e setVisibilityResultMode:mode offset:8];
    [e setViewport:(MTLViewport){16,16,8,8,0,1}];
    draw(e);
    [e endEncoding];
    finish();
    uint64_t *v=r.contents;
    if(counting) equal(0,0,v[0],64);
    else REQUIRE(v[0]!=0,@"(0,0) got 0 want nonzero");
    equal(1,0,v[1],0);
}
static void cases(void) {
    test(@"draw",^{renderIndirect(0);});
    test(@"draw-indexed",^{renderIndirect(1);});
    test(@"icb-render",^{renderIndirect(2);});
    test(@"uneven",^{grid(0);});
    test(@"dispatch-indirect",^{grid(1);});
    test(@"icb-compute",^{grid(2);});
    test(@"visibility",^{visibility(NO);});
    test(@"counting",^{visibility(YES);});
    test(@"threadgroup",^{
        Buf r=buffer(128*4);
        Compute e=kernel(@"kernel void k(device uint *out [[buffer(0)]],threadgroup uint *a [[threadgroup(0)]],"
            "uint i [[thread_position_in_grid]],uint j [[thread_index_in_threadgroup]]){"
            "a[j]=i+17; threadgroup_barrier(mem_flags::mem_threadgroup); out[i]=a[63-j];}",r);
        [e setThreadgroupMemoryLength:256 atIndex:0];
        [e dispatchThreadgroups:MTLSizeMake(2,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
        [e endEncoding];
        finish();
        for(int i=0;i<128;i++) equal(i,0,((uint32_t *)r.contents)[i],(i^63)+17);
    });
    test(@"atomic",^{
        Buf r=buffer(8);
        memset(r.contents,0,8);
        Compute e=kernel(@"kernel void k(device atomic_uint *out [[buffer(0)]],uint i [[thread_position_in_grid]]){"
            "atomic_fetch_add_explicit(out,i+1,memory_order_relaxed);"
            "atomic_fetch_or_explicit(out+1,1u<<(i%32),memory_order_relaxed);}",r);
        [e dispatchThreadgroups:MTLSizeMake(8,1,1) threadsPerThreadgroup:MTLSizeMake(64,1,1)];
        [e endEncoding];
        finish();
        equal(0,0,((uint32_t *)r.contents)[0],512*513/2);
        equal(1,0,((uint32_t *)r.contents)[1],UINT32_MAX);
    });
    test(@"constant",^{
        Lib l=library(@"constant uint factor [[function_constant(3)]];"
            "kernel void k(device uint *out [[buffer(0)]]){out[0]=factor*7u;}");
        MTLFunctionConstantValues *vals=[MTLFunctionConstantValues new];
        uint32_t v=13;
        [vals setConstantValue:&v type:MTLDataTypeUInt atIndex:3];
        NSError *error=nil;
        id<MTLFunction> f=[l newFunctionWithName:@"k" constantValues:vals error:&error];
        REQUIRE(f,@"specialization %@",error);
        Buf r=buffer(4);
        Compute e=[cb computeCommandEncoder];
        [e setComputePipelineState:computePSO(f)];
        [e setBuffer:r offset:0 atIndex:0];
        dispatch(e,1);
        finish();
        equal(0,0,*(uint32_t *)r.contents,7*v);
    });
    test(@"linked",^{
        if(!gpu.supportsFunctionPointers) SKIP(@"no visible function pointers");
        Lib l=library(@"[[visible]] uint twice(uint x){return 2*x;}"
            "using Fn=uint(uint);"
            "kernel void k(device uint *out [[buffer(0)]],visible_function_table<Fn> ft [[buffer(1)]])"
            "{out[0]=ft[0](21u);}");
        id<MTLFunction> f=fn(l,@"twice");
        MTLLinkedFunctions *links=[MTLLinkedFunctions new];
        links.functions=@[f];
        MTLComputePipelineDescriptor *d=[MTLComputePipelineDescriptor new];
        d.computeFunction=fn(l,@"k");
        d.linkedFunctions=links;
        CP ps=buildCompute(d);
        MTLVisibleFunctionTableDescriptor *td=[MTLVisibleFunctionTableDescriptor new];
        td.functionCount=1;
        id<MTLVisibleFunctionTable> table=[ps newVisibleFunctionTableWithDescriptor:td];
        id<MTLFunctionHandle> handle=[ps functionHandleWithFunction:f];
        REQUIRE(table && handle,@"missing function table or handle");
        [table setFunction:handle atIndex:0];
        Buf r=buffer(4);
        Compute e=[cb computeCommandEncoder];
        [e setComputePipelineState:ps];
        [e setBuffer:r offset:0 atIndex:0];
        [e setVisibleFunctionTable:table atBufferIndex:1];
        dispatch(e,1);
        finish();
        equal(0,0,*(uint32_t *)r.contents,42);
    });
}

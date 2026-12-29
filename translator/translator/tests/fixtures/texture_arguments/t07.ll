; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.TexTriple = type { %"struct.metal::texture2d", %"struct.metal::texture2d", %"struct.metal::texture2d" }
%"struct.metal::texture2d" = type { ptr addrspace(1) }
%struct.BufPair = type { ptr addrspace(1), ptr addrspace(1) }

; Function Attrs: convergent mustprogress nofree nounwind willreturn
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) noundef "air-buffer-no-alias" %b, ptr addrspace(1) %t0.coerce, ptr addrspace(1) %t1.coerce, ptr addrspace(1) nocapture readnone %w.coerce, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %tp = alloca %struct.TexTriple, align 8
  %bp = alloca %struct.BufPair, align 8
  %0 = bitcast ptr %tp to ptr
  call void @llvm.lifetime.start.p0(i64 24, ptr nonnull %0) #6
  %t0.sroa.0.0..sroa_idx = getelementptr inbounds %struct.TexTriple, ptr %tp, i64 0, i32 0, i32 0
  store ptr addrspace(1) %t0.coerce, ptr %t0.sroa.0.0..sroa_idx, align 8
  %t0.sroa.0.0..sroa_idx27 = getelementptr inbounds %struct.TexTriple, ptr %tp, i64 0, i32 1, i32 0
  store ptr addrspace(1) %t0.coerce, ptr %t0.sroa.0.0..sroa_idx27, align 8
  %t1.sroa.0.0..sroa_idx = getelementptr inbounds %struct.TexTriple, ptr %tp, i64 0, i32 2, i32 0
  store ptr addrspace(1) %t1.coerce, ptr %t1.sroa.0.0..sroa_idx, align 8
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !24, !alias.scope !28, !noalias !31
  %and = and i32 %1, 2
  %cmp.not = icmp eq i32 %and, 0
  br i1 %cmp.not, label %if.end, label %if.then

if.then:                                          ; preds = %entry
  store ptr addrspace(1) %t1.coerce, ptr %t0.sroa.0.0..sroa_idx, align 8
  br label %if.end

if.end:                                           ; preds = %if.then, %entry
  %2 = bitcast ptr %bp to ptr
  call void @llvm.lifetime.start.p0(i64 16, ptr nonnull %2) #6
  %p = getelementptr inbounds %struct.BufPair, ptr %bp, i64 0, i32 0
  store ptr addrspace(1) %b, ptr %p, align 8, !tbaa !35
  %and4 = shl i32 %1, 2
  %3 = and i32 %and4, 4
  %4 = zext i32 %3 to i64
  %spec.select = getelementptr i32, ptr addrspace(1) %b, i64 %4
  %q = getelementptr inbounds %struct.BufPair, ptr %bp, i64 0, i32 1
  store ptr addrspace(1) %spec.select, ptr %q, align 8, !tbaa !38
  %and9 = and i32 %i, 7
  %vecinit = insertelement <2 x i32> undef, i32 %and9, i64 0
  %shr = lshr i32 %i, 3
  %vecinit10 = insertelement <2 x i32> %vecinit, i32 %shr, i64 1
  %add = add i32 %1, %i
  %rem = urem i32 %add, 3
  %call = call fastcc i32 @_ZL15read_tex_tripleRK9TexTriplejDv2_j(ptr noundef nonnull align 8 dereferenceable(24) %tp, i32 noundef %rem, <2 x i32> noundef %vecinit10) #7
  %call11 = call fastcc i32 @_ZL13read_buf_pairRK7BufPairj(ptr noundef nonnull align 8 dereferenceable(16) %bp, i32 noundef %i) #7
  %and12 = and i32 %call11, 65535
  %add13 = add i32 %and12, %call
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom
  store i32 %add13, ptr addrspace(1) %arrayidx, align 4, !tbaa !24, !alias.scope !39, !noalias !40
  call void @llvm.lifetime.end.p0(i64 16, ptr nonnull %2) #6
  call void @llvm.lifetime.end.p0(i64 24, ptr nonnull %0) #6
  ret void
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(read)
define internal fastcc i32 @_ZL13read_buf_pairRK7BufPairj(ptr nocapture noundef nonnull readonly align 8 dereferenceable(16) %bp, i32 noundef %idx) unnamed_addr #1 {
entry:
  %p = getelementptr inbounds %struct.BufPair, ptr %bp, i64 0, i32 0
  %0 = load ptr addrspace(1), ptr %p, align 8, !tbaa !35
  %idxprom = zext i32 %idx to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %0, i64 %idxprom
  %1 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !24
  %q = getelementptr inbounds %struct.BufPair, ptr %bp, i64 0, i32 1
  %2 = load ptr addrspace(1), ptr %q, align 8, !tbaa !38
  %arrayidx2 = getelementptr inbounds i32, ptr addrspace(1) %2, i64 %idxprom
  %3 = load i32, ptr addrspace(1) %arrayidx2, align 4, !tbaa !24
  %xor = xor i32 %3, %1
  ret i32 %xor
}

; Function Attrs: mustprogress nofree noinline nounwind willreturn memory(read)
define internal fastcc i32 @_ZL15read_tex_tripleRK9TexTriplejDv2_j(ptr nocapture noundef nonnull readonly align 8 dereferenceable(24) %tp, i32 noundef %sel, <2 x i32> noundef %coord) unnamed_addr #2 {
entry:
  switch i32 %sel, label %if.end5 [
    i32 0, label %if.then
    i32 1, label %if.then2
  ]

if.then:                                          ; preds = %entry
  %t.i14 = getelementptr inbounds %struct.TexTriple, ptr %tp, i64 0, i32 0, i32 0
  %0 = load ptr addrspace(1), ptr %t.i14, align 8, !tbaa !41
  %1 = tail call ptr addrspace(2) @air.get_read_sampler() #8
  %2 = tail call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly %0, ptr addrspace(2) %1, <2 x i32> %coord, <2 x i32> zeroinitializer, i32 0, i32 0) #9
  %3 = extractvalue { <4 x i32>, i8 } %2, 0
  %4 = extractelement <4 x i32> %3, i64 0
  br label %return

if.then2:                                         ; preds = %entry
  %t.i13 = getelementptr inbounds %struct.TexTriple, ptr %tp, i64 0, i32 1, i32 0
  %5 = load ptr addrspace(1), ptr %t.i13, align 8, !tbaa !41
  %6 = tail call ptr addrspace(2) @air.get_read_sampler() #8
  %7 = tail call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly %5, ptr addrspace(2) %6, <2 x i32> %coord, <2 x i32> zeroinitializer, i32 0, i32 0) #9
  %8 = extractvalue { <4 x i32>, i8 } %7, 0
  %9 = extractelement <4 x i32> %8, i64 0
  br label %return

if.end5:                                          ; preds = %entry
  %t.i = getelementptr inbounds %struct.TexTriple, ptr %tp, i64 0, i32 2, i32 0
  %10 = load ptr addrspace(1), ptr %t.i, align 8, !tbaa !41
  %11 = tail call ptr addrspace(2) @air.get_read_sampler() #8
  %12 = tail call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly %10, ptr addrspace(2) %11, <2 x i32> %coord, <2 x i32> zeroinitializer, i32 0, i32 0) #9
  %13 = extractvalue { <4 x i32>, i8 } %12, 0
  %14 = extractelement <4 x i32> %13, i64 0
  br label %return

return:                                           ; preds = %if.end5, %if.then2, %if.then
  %retval.0 = phi i32 [ %4, %if.then ], [ %9, %if.then2 ], [ %14, %if.end5 ]
  ret i32 %retval.0
}

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly, ptr addrspace(2), <2 x i32>, <2 x i32>, i32, i32) local_unnamed_addr #3

; Function Attrs: mustprogress nofree nounwind willreturn memory(inaccessiblemem: read)
declare ptr addrspace(2) @air.get_read_sampler() local_unnamed_addr #4

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #5

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #5

attributes #0 = { convergent mustprogress nofree nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="64" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(read) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { mustprogress nofree noinline nounwind willreturn memory(read) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #3 = { mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #4 = { mustprogress nofree nounwind willreturn memory(inaccessiblemem: read) }
attributes #5 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #6 = { nounwind }
attributes #7 = { nobuiltin "no-builtins" }
attributes #8 = { nounwind willreturn memory(inaccessiblemem: read) }
attributes #9 = { nounwind willreturn memory(argmem: read) }

!llvm.module.flags = !{!0, !1, !2, !3, !4, !5, !6, !7}
!llvm.ident = !{!8}
!air.version = !{!9}
!air.language_version = !{!10}
!air.compile_options = !{!11, !12, !13}
!air.kernel = !{!14}

!0 = !{i32 1, !"wchar_size", i32 4}
!1 = !{i32 7, !"frame-pointer", i32 2}
!2 = !{i32 7, !"air.max_device_buffers", i32 31}
!3 = !{i32 7, !"air.max_constant_buffers", i32 31}
!4 = !{i32 7, !"air.max_threadgroup_buffers", i32 31}
!5 = !{i32 7, !"air.max_textures", i32 128}
!6 = !{i32 7, !"air.max_read_write_textures", i32 8}
!7 = !{i32 7, !"air.max_samplers", i32 16}
!8 = !{!"Apple metal version 32023.886 (metalfe-32023.886.1)"}
!9 = !{i32 2, i32 8, i32 0}
!10 = !{!"Metal", i32 4, i32 0, i32 0}
!11 = !{!"air.compile.denorms_disable"}
!12 = !{!"air.compile.fast_math_enable"}
!13 = !{!"air.compile.framebuffer_fetch_enable"}
!14 = !{ptr @k, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21, !22, !23}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!18 = !{i32 1, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!20 = !{i32 3, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"t0"}
!21 = !{i32 4, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"t1"}
!22 = !{i32 5, !"air.texture", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.arg_type_name", !"texture2d<uint, read_write>", !"air.arg_name", !"w", !"air.arg_unused"}
!23 = !{i32 6, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!24 = !{!25, !25, i64 0}
!25 = !{!"int", !26, i64 0}
!26 = !{!"omnipotent char", !27, i64 0}
!27 = !{!"Simple C++ TBAA"}
!28 = !{!29}
!29 = distinct !{!29, !30, !"air-alias-scope-arg(1)"}
!30 = distinct !{!30, !"air-alias-scopes(k)"}
!31 = !{!32, !33, !34}
!32 = distinct !{!32, !30, !"air-alias-scope-arg(0)"}
!33 = distinct !{!33, !30, !"air-alias-scope-arg(2)"}
!34 = distinct !{!34, !30, !"air-alias-scope-textures"}
!35 = !{!36, !37, i64 0}
!36 = !{!"_ZTS7BufPair", !37, i64 0, !37, i64 8}
!37 = !{!"any pointer", !26, i64 0}
!38 = !{!36, !37, i64 8}
!39 = !{!32}
!40 = !{!29, !33, !34}
!41 = !{!42, !43, i64 0}
!42 = !{!"_ZTSN5metal9texture2dIjLNS_6accessE0ELNS_16memory_coherenceE0EvEE", !43, i64 0}
!43 = !{!"__metal_texture_2d_t", !26, i64 0}

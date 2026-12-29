; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.RWBox = type <{ %"struct.metal::texture2d.0", i32, [4 x i8] }>
%"struct.metal::texture2d.0" = type { ptr addrspace(1) }

; Function Attrs: convergent mustprogress nounwind willreturn
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture readnone %t0.coerce, ptr addrspace(1) nocapture readnone %t1.coerce, ptr addrspace(1) %w.coerce, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %arr = alloca [2 x %struct.RWBox], align 8
  %copy = alloca %struct.RWBox, align 8
  %0 = tail call ptr addrspace(1) @air.get_null_texture_2d() #8
  %1 = bitcast ptr %arr to ptr
  call void @llvm.lifetime.start.p0(i64 32, ptr nonnull %1) #9
  %2 = bitcast ptr %arr to ptr
  %3 = ptrtoint ptr addrspace(1) %w.coerce to i64
  store i64 %3, ptr %2, align 8
  %tag = getelementptr inbounds [2 x %struct.RWBox], ptr %arr, i64 0, i64 0, i32 1
  store i32 0, ptr %tag, align 8, !tbaa !24
  %arrayinit.element = getelementptr inbounds [2 x %struct.RWBox], ptr %arr, i64 0, i64 1
  %4 = bitcast ptr %arrayinit.element to ptr
  %5 = ptrtoint ptr addrspace(1) %0 to i64
  store i64 %5, ptr %4, align 8
  %tag4 = getelementptr inbounds [2 x %struct.RWBox], ptr %arr, i64 0, i64 1, i32 1
  store i32 1, ptr %tag4, align 8, !tbaa !24
  %6 = load i32, ptr addrspace(2) %c, align 4, !tbaa !31, !alias.scope !32, !noalias !35
  %add = add i32 %6, %i
  %and = and i32 %add, 1
  %7 = bitcast ptr %copy to ptr
  call void @llvm.lifetime.start.p0(i64 16, ptr nonnull %7) #9
  %idxprom = zext i32 %and to i64
  %arrayidx = getelementptr inbounds [2 x %struct.RWBox], ptr %arr, i64 0, i64 %idxprom
  %8 = bitcast ptr %arrayidx to ptr
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 8 dereferenceable(16) %7, ptr noundef nonnull align 8 dereferenceable(16) %8, i64 16, i1 false)
  %and5 = and i32 %i, 7
  %vecinit = insertelement <2 x i32> undef, i32 %and5, i64 0
  %shr = lshr i32 %i, 3
  %add6 = add nuw nsw i32 %shr, 4
  %vecinit7 = insertelement <2 x i32> %vecinit, i32 %add6, i64 1
  %add8 = add i32 %i, 7000
  %vecinit12 = insertelement <4 x i32> <i32 poison, i32 0, i32 0, i32 0>, i32 %add8, i64 0
  tail call void @air.write_texture_2d.u.v4i32(ptr addrspace(1) nocapture %w.coerce, <2 x i32> %vecinit7, <4 x i32> %vecinit12, i32 0, i32 3) #10, !alias.scope !38, !noalias !39
  tail call void @air.fence_texture_2d(ptr addrspace(1) nocapture %w.coerce) #11
  %mul = mul i32 %6, 100
  %add13 = add i32 %i, 9000
  %add14 = add i32 %add13, %mul
  call fastcc void @_ZL11maybe_writeRK5RWBoxDv2_jj(ptr noundef nonnull align 8 dereferenceable(12) %copy, <2 x i32> noundef %vecinit7, i32 noundef %add14) #12
  tail call void @air.fence_texture_2d(ptr addrspace(1) nocapture %w.coerce) #11
  %9 = tail call ptr addrspace(2) @air.get_read_sampler() #8
  %10 = tail call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly %w.coerce, ptr addrspace(2) %9, <2 x i32> %vecinit7, <2 x i32> zeroinitializer, i32 0, i32 3) #13
  %11 = extractvalue { <4 x i32>, i8 } %10, 0
  %12 = extractelement <4 x i32> %11, i64 0
  %idxprom15 = zext i32 %i to i64
  %arrayidx16 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom15
  store i32 %12, ptr addrspace(1) %arrayidx16, align 4, !tbaa !31, !alias.scope !40, !noalias !41
  call void @llvm.lifetime.end.p0(i64 16, ptr nonnull %7) #9
  call void @llvm.lifetime.end.p0(i64 32, ptr nonnull %1) #9
  ret void
}

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly, ptr addrspace(2), <2 x i32>, <2 x i32>, i32, i32) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nounwind willreturn memory(inaccessiblemem: read)
declare ptr addrspace(2) @air.get_read_sampler() local_unnamed_addr #2

; Function Attrs: mustprogress nounwind willreturn
declare void @air.fence_texture_2d(ptr addrspace(1) nocapture) local_unnamed_addr #3

; Function Attrs: mustprogress noinline nounwind willreturn
define internal fastcc void @_ZL11maybe_writeRK5RWBoxDv2_jj(ptr nocapture noundef nonnull readonly align 8 dereferenceable(12) %box, <2 x i32> noundef %dst, i32 noundef %val) unnamed_addr #4 {
entry:
  %vecinit3 = insertelement <4 x i32> <i32 poison, i32 0, i32 0, i32 0>, i32 %val, i64 0
  %t.i = getelementptr inbounds %struct.RWBox, ptr %box, i64 0, i32 0, i32 0
  %0 = load ptr addrspace(1), ptr %t.i, align 8, !tbaa !42
  tail call void @air.write_texture_2d.u.v4i32(ptr addrspace(1) nocapture %0, <2 x i32> %dst, <4 x i32> %vecinit3, i32 0, i32 3) #10
  ret void
}

; Function Attrs: mustprogress nounwind willreturn memory(argmem: readwrite)
declare void @air.write_texture_2d.u.v4i32(ptr addrspace(1) nocapture, <2 x i32>, <4 x i32>, i32, i32) local_unnamed_addr #5

; Function Attrs: mustprogress nofree nounwind willreturn memory(inaccessiblemem: read)
declare ptr addrspace(1) @air.get_null_texture_2d() local_unnamed_addr #2

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #6

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg) #7

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #6

attributes #0 = { convergent mustprogress nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #2 = { mustprogress nofree nounwind willreturn memory(inaccessiblemem: read) }
attributes #3 = { mustprogress nounwind willreturn }
attributes #4 = { mustprogress noinline nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #5 = { mustprogress nounwind willreturn memory(argmem: readwrite) }
attributes #6 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #7 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #8 = { nounwind willreturn memory(inaccessiblemem: read) }
attributes #9 = { nounwind }
attributes #10 = { nounwind willreturn memory(argmem: readwrite) }
attributes #11 = { nounwind willreturn }
attributes #12 = { nobuiltin "no-builtins" }
attributes #13 = { nounwind willreturn memory(argmem: read) }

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
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!20 = !{i32 3, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"t0", !"air.arg_unused"}
!21 = !{i32 4, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"t1", !"air.arg_unused"}
!22 = !{i32 5, !"air.texture", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.arg_type_name", !"texture2d<uint, read_write>", !"air.arg_name", !"w"}
!23 = !{i32 6, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!24 = !{!25, !30, i64 8}
!25 = !{!"_ZTS5RWBox", !26, i64 0, !30, i64 8}
!26 = !{!"_ZTSN5metal9texture2dIjLNS_6accessE3ELNS_16memory_coherenceE0EvEE", !27, i64 0}
!27 = !{!"__metal_texture_2d_t", !28, i64 0}
!28 = !{!"omnipotent char", !29, i64 0}
!29 = !{!"Simple C++ TBAA"}
!30 = !{!"int", !28, i64 0}
!31 = !{!30, !30, i64 0}
!32 = !{!33}
!33 = distinct !{!33, !34, !"air-alias-scope-arg(1)"}
!34 = distinct !{!34, !"air-alias-scopes(k)"}
!35 = !{!36, !37}
!36 = distinct !{!36, !34, !"air-alias-scope-arg(0)"}
!37 = distinct !{!37, !34, !"air-alias-scope-textures"}
!38 = !{!37}
!39 = !{!36, !33}
!40 = !{!36}
!41 = !{!33, !37}
!42 = !{!26, !27, i64 0}

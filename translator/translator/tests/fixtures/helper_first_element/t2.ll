; ModuleID = "threadgroup_argument"
source_filename = "threadgroup_argument.metal"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.S1 = type { i32, float, i32, i32 }

; Function Attrs: convergent mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: readwrite)
define void @t2(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(3) nocapture noundef "air-buffer-no-alias" %g) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(1) %b, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %sub = add i32 %0, -100
  %arrayidx1 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 1
  %1 = load i32, ptr addrspace(1) %arrayidx1, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %idxprom = zext i32 %sub to i64
  %arrayidx2 = getelementptr inbounds %struct.S1, ptr addrspace(3) %g, i64 %idxprom
  %m0 = getelementptr inbounds %struct.S1, ptr addrspace(3) %arrayidx2, i64 0, i32 0
  store i32 %1, ptr addrspace(3) %m0, align 4, !tbaa !33, !alias.scope !36, !noalias !37
  %m1 = getelementptr inbounds %struct.S1, ptr addrspace(3) %g, i64 %idxprom, i32 1
  store float 1.000000e+00, ptr addrspace(3) %m1, align 4, !tbaa !38, !alias.scope !36, !noalias !37
  %arrayidx5 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 2
  %2 = load i32, ptr addrspace(1) %arrayidx5, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %m2 = getelementptr inbounds %struct.S1, ptr addrspace(3) %g, i64 %idxprom, i32 2
  store i32 %2, ptr addrspace(3) %m2, align 4, !tbaa !39, !alias.scope !36, !noalias !37
  %arrayidx8 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 3
  %3 = load i32, ptr addrspace(1) %arrayidx8, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %m3 = getelementptr inbounds %struct.S1, ptr addrspace(3) %g, i64 %idxprom, i32 3
  store i32 %3, ptr addrspace(3) %m3, align 4, !tbaa !40, !alias.scope !36, !noalias !37
  %arrayidx11 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 4
  %4 = load i32, ptr addrspace(1) %arrayidx11, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %add = add i32 %0, -99
  %idxprom12 = zext i32 %add to i64
  %m014 = getelementptr inbounds %struct.S1, ptr addrspace(3) %g, i64 %idxprom12, i32 0
  store i32 %4, ptr addrspace(3) %m014, align 4, !tbaa !33, !alias.scope !36, !noalias !37
  %arrayidx15 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 5
  %5 = load i32, ptr addrspace(1) %arrayidx15, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %m219 = getelementptr inbounds %struct.S1, ptr addrspace(3) %g, i64 %idxprom12, i32 2
  store i32 %5, ptr addrspace(3) %m219, align 4, !tbaa !39, !alias.scope !36, !noalias !37
  %arrayidx20 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 6
  %6 = load i32, ptr addrspace(1) %arrayidx20, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %m324 = getelementptr inbounds %struct.S1, ptr addrspace(3) %g, i64 %idxprom12, i32 3
  store i32 %6, ptr addrspace(3) %m324, align 4, !tbaa !40, !alias.scope !36, !noalias !37
  %7 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !41, !noalias !42
  %call = tail call fastcc i32 @_ZL5firstPU14MTLthreadgroup2S1j(ptr addrspace(3) noundef %g, i32 noundef %7) #2, !alias.scope !36, !noalias !37
  store i32 %call, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !43, !noalias !44
  %8 = load i32, ptr addrspace(3) %m3, align 4, !tbaa !40, !alias.scope !36, !noalias !37
  %arrayidx29 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %8, ptr addrspace(1) %arrayidx29, align 4, !tbaa !22, !alias.scope !43, !noalias !44
  %call30 = tail call fastcc i32 @_ZL5firstPU14MTLthreadgroup2S1j(ptr addrspace(3) noundef %arrayidx2, i32 noundef %7) #2, !alias.scope !36, !noalias !37
  %arrayidx31 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 2
  store i32 %call30, ptr addrspace(1) %arrayidx31, align 4, !tbaa !22, !alias.scope !43, !noalias !44
  %m333 = getelementptr inbounds %struct.S1, ptr addrspace(3) %g, i64 0, i32 3
  %9 = load i32, ptr addrspace(3) %m333, align 4, !tbaa !40, !alias.scope !36, !noalias !37
  %arrayidx34 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 3
  store i32 %9, ptr addrspace(1) %arrayidx34, align 4, !tbaa !22, !alias.scope !43, !noalias !44
  ret void
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite)
define internal fastcc i32 @_ZL5firstPU14MTLthreadgroup2S1j(ptr addrspace(3) nocapture noundef %p, i32 noundef %c) unnamed_addr #1 {
entry:
  %m3 = getelementptr inbounds %struct.S1, ptr addrspace(3) %p, i64 0, i32 3
  %0 = load i32, ptr addrspace(3) %m3, align 4, !tbaa !40
  %add = add i32 %0, %c
  store i32 %add, ptr addrspace(3) %m3, align 4, !tbaa !40
  %m2 = getelementptr inbounds %struct.S1, ptr addrspace(3) %p, i64 0, i32 2
  %1 = load i32, ptr addrspace(3) %m2, align 4, !tbaa !39
  %mul = mul i32 %1, 3
  %m0 = getelementptr inbounds %struct.S1, ptr addrspace(3) %p, i64 1, i32 0
  %2 = load i32, ptr addrspace(3) %m0, align 4, !tbaa !33
  %add2 = add i32 %mul, %2
  ret i32 %add2
}

attributes #0 = { convergent mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { nobuiltin "no-builtins" }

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
!14 = !{ptr @t2, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!19 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!20 = !{i32 3, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 3, !"air.struct_type_info", !21, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"S1", !"air.arg_name", !"g"}
!21 = !{i32 0, i32 4, i32 0, !"uint", !"m0", i32 4, i32 4, i32 0, !"float", !"m1", i32 8, i32 4, i32 0, !"uint", !"m2", i32 12, i32 4, i32 0, !"uint", !"m3"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(0)"}
!28 = distinct !{!28, !"air-alias-scopes(t2)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(3)"}
!33 = !{!34, !23, i64 0}
!34 = !{!"_ZTS2S1", !23, i64 0, !35, i64 4, !23, i64 8, !23, i64 12}
!35 = !{!"float", !24, i64 0}
!36 = !{!32}
!37 = !{!27, !30, !31}
!38 = !{!34, !35, i64 4}
!39 = !{!34, !23, i64 8}
!40 = !{!34, !23, i64 12}
!41 = !{!31}
!42 = !{!27, !30, !32}
!43 = !{!30}
!44 = !{!27, !31, !32}

; ModuleID = 'nvmtl-air'
source_filename = "B_wdyn"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.B = type { [2 x i32], [2 x i32] }

; Function Attrs: mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite)
define void @B_wdyn(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %in, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(3) nocapture noundef "air-buffer-no-alias" %t) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(1) %in, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !33, !noalias !34
  %idxprom = zext i32 %1 to i64
  %arrayidx2 = getelementptr inbounds %struct.B, ptr addrspace(3) %t, i64 %idxprom, i32 0, i64 0
  store i32 %0, ptr addrspace(3) %arrayidx2, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  %arrayidx3 = getelementptr inbounds i32, ptr addrspace(1) %in, i64 1
  %2 = load i32, ptr addrspace(1) %arrayidx3, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %arrayidx7 = getelementptr inbounds %struct.B, ptr addrspace(3) %t, i64 %idxprom, i32 0, i64 1
  store i32 %2, ptr addrspace(3) %arrayidx7, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  %arrayidx8 = getelementptr inbounds i32, ptr addrspace(1) %in, i64 2
  %3 = load i32, ptr addrspace(1) %arrayidx8, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %arrayidx11 = getelementptr inbounds %struct.B, ptr addrspace(3) %t, i64 %idxprom, i32 1, i64 0
  store i32 %3, ptr addrspace(3) %arrayidx11, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  %arrayidx12 = getelementptr inbounds i32, ptr addrspace(1) %in, i64 3
  %4 = load i32, ptr addrspace(1) %arrayidx12, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %arrayidx16 = getelementptr inbounds %struct.B, ptr addrspace(3) %t, i64 %idxprom, i32 1, i64 1
  store i32 %4, ptr addrspace(3) %arrayidx16, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  %mul = shl i32 %1, 2
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  ret void

for.body:                                         ; preds = %for.body, %entry
  %k.039 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add = add i32 %k.039, %1
  %and = and i32 %add, 3
  %add17 = or i32 %and, %mul
  %idxprom18 = zext i32 %add17 to i64
  %arrayidx19 = getelementptr inbounds %struct.B, ptr addrspace(3) %t, i64 0, i32 0, i64 %idxprom18
  %5 = load i32, ptr addrspace(3) %arrayidx19, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  %idxprom20 = zext i32 %k.039 to i64
  %arrayidx21 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom20
  store i32 %5, ptr addrspace(1) %arrayidx21, align 4, !tbaa !22, !alias.scope !37, !noalias !38
  %inc = add nuw nsw i32 %k.039, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !39
}

attributes #0 = { mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }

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
!14 = !{ptr @B_wdyn, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"in"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!19 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!20 = !{i32 3, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 3, !"air.struct_type_info", !21, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"B", !"air.arg_name", !"t"}
!21 = !{i32 0, i32 4, i32 2, !"uint", !"a", i32 8, i32 4, i32 2, !"uint", !"b"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(0)"}
!28 = distinct !{!28, !"air-alias-scopes(B_wdyn)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(3)"}
!33 = !{!31}
!34 = !{!27, !30, !32}
!35 = !{!32}
!36 = !{!27, !30, !31}
!37 = !{!30}
!38 = !{!27, !31, !32}
!39 = distinct !{!39, !40}
!40 = !{!"llvm.loop.mustprogress"}

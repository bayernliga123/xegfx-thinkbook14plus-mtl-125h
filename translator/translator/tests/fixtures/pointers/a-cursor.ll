; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite)
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %c, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %d, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %a, i64 %idxprom
  %0 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !23, !alias.scope !27, !noalias !30
  %and = and i32 %0, 2
  %tobool.not = icmp eq i32 %and, 0
  %d.c = select i1 %tobool.not, ptr addrspace(2) %d, ptr addrspace(2) %c
  %cond = getelementptr inbounds i32, ptr addrspace(2) %d.c, i64 %idxprom
  %arrayidx4 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %1 = load i32, ptr addrspace(1) %arrayidx4, align 4, !tbaa !23, !alias.scope !35, !noalias !36
  %and5 = and i32 %1, 31
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %arrayidx8 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom
  store i32 %add6, ptr addrspace(1) %arrayidx8, align 4, !tbaa !23, !alias.scope !37, !noalias !38
  ret void

for.body:                                         ; preds = %for.body, %entry
  %j.020 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %v.019 = phi i32 [ 0, %entry ], [ %add6, %for.body ]
  %p.018 = phi ptr addrspace(2) [ %cond, %entry ], [ %incdec.ptr, %for.body ]
  %mul = mul i32 %v.019, 33
  %incdec.ptr = getelementptr inbounds i32, ptr addrspace(2) %p.018, i64 1
  %2 = load i32, ptr addrspace(2) %p.018, align 4, !tbaa !23, !alias.scope !39, !noalias !40
  %add6 = add i32 %2, %mul
  %inc = add nuw nsw i32 %j.020, 1
  %exitcond = icmp eq i32 %j.020, %and5
  br i1 %exitcond, label %for.cond.cleanup, label %for.body, !llvm.loop !41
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
!14 = !{ptr @k, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21, !22}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"a"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!20 = !{i32 3, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"d"}
!22 = !{i32 5, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!23 = !{!24, !24, i64 0}
!24 = !{!"int", !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(1)"}
!29 = distinct !{!29, !"air-alias-scopes(k)"}
!30 = !{!31, !32, !33, !34}
!31 = distinct !{!31, !29, !"air-alias-scope-arg(0)"}
!32 = distinct !{!32, !29, !"air-alias-scope-arg(2)"}
!33 = distinct !{!33, !29, !"air-alias-scope-arg(3)"}
!34 = distinct !{!34, !29, !"air-alias-scope-arg(4)"}
!35 = !{!32}
!36 = !{!31, !28, !33, !34}
!37 = !{!31}
!38 = !{!28, !32, !33, !34}
!39 = !{!33, !34}
!40 = !{!31, !28, !32}
!41 = distinct !{!41, !42}
!42 = !{!"llvm.loop.mustprogress"}

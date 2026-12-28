; ModuleID = 'nvmtl-air'
source_filename = "q01"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree norecurse nosync nounwind
define void @q01(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %idx.ext = zext i32 %0 to i64
  %add.ptr = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idx.ext
  %add.ptr1 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 10
  %add.ptr3 = getelementptr inbounds i8, ptr addrspace(1) %add.ptr1, i64 %idx.ext
  br label %for.body8

for.body:                                         ; preds = %for.body, %entry
  %i.052 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %1 = trunc i32 %i.052 to i8
  %2 = mul nsw i8 %1, -3
  %conv = add nsw i8 %2, -56
  %add = add nuw nsw i32 %i.052, 10
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %s, i64 %idxprom
  store i8 %conv, ptr addrspace(1) %arrayidx, align 1, !tbaa !33, !alias.scope !34, !noalias !35
  %inc = add nuw nsw i32 %i.052, 1
  %exitcond.not = icmp eq i32 %inc, 12
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !36

for.cond.cleanup7:                                ; preds = %for.body8
  store i32 %add13, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !38, !noalias !39
  %3 = load i8, ptr addrspace(1) %incdec.ptr16, align 1, !tbaa !33, !alias.scope !40, !noalias !41
  %conv26 = zext i8 %3 to i32
  %mul27 = shl nuw nsw i32 %conv26, 8
  %4 = load i8, ptr addrspace(1) %incdec.ptr, align 1, !tbaa !33, !alias.scope !40, !noalias !41
  %conv29 = zext i8 %4 to i32
  %add30 = or i32 %mul27, %conv29
  %arrayidx31 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add30, ptr addrspace(1) %arrayidx31, align 4, !tbaa !22, !alias.scope !38, !noalias !39
  ret void

for.body8:                                        ; preds = %for.body8, %for.cond.cleanup
  %i4.056 = phi i32 [ 0, %for.cond.cleanup ], [ %add11, %for.body8 ]
  %sum.055 = phi i32 [ 0, %for.cond.cleanup ], [ %add13, %for.body8 ]
  %pair.sroa.0.054 = phi ptr addrspace(1) [ %add.ptr, %for.cond.cleanup ], [ %incdec.ptr16, %for.body8 ]
  %pair.sroa.9.053 = phi ptr addrspace(1) [ %add.ptr3, %for.cond.cleanup ], [ %incdec.ptr, %for.body8 ]
  %5 = load i8, ptr addrspace(1) %pair.sroa.0.054, align 1, !tbaa !33, !alias.scope !40, !noalias !41
  %conv10 = zext i8 %5 to i32
  %add11 = add nuw nsw i32 %i4.056, 1
  %mul12 = mul nuw nsw i32 %add11, %conv10
  %add13 = add i32 %mul12, %sum.055
  %incdec.ptr = getelementptr inbounds i8, ptr addrspace(1) %pair.sroa.0.054, i64 1
  %incdec.ptr16 = getelementptr inbounds i8, ptr addrspace(1) %pair.sroa.9.053, i64 1
  %exitcond57.not = icmp eq i32 %add11, 8
  br i1 %exitcond57.not, label %for.cond.cleanup7, label %for.body8, !llvm.loop !42
}

attributes #0 = { mustprogress nofree norecurse nosync nounwind "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }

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
!14 = !{ptr @q01, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q01)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(4)"}
!33 = !{!24, !24, i64 0}
!34 = !{!32}
!35 = !{!30, !31, !27}
!36 = distinct !{!36, !37}
!37 = !{!"llvm.loop.mustprogress"}
!38 = !{!31}
!39 = !{!30, !27, !32}
!40 = !{!30, !32}
!41 = !{!31, !27}
!42 = distinct !{!42, !37}

; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree norecurse nosync nounwind memory(argmem: write)
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %c, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %d, i32 noundef %i) local_unnamed_addr #0 {
entry:
  br label %for.cond1.preheader

for.cond1.preheader:                              ; preds = %cleanup14, %entry
  %p.044 = phi ptr addrspace(2) [ %c, %entry ], [ %p.2, %cleanup14 ]
  %y.042 = phi i32 [ 0, %entry ], [ %inc16, %cleanup14 ]
  %idx.ext12 = zext i32 %y.042 to i64
  %add.ptr13 = getelementptr inbounds i32, ptr addrspace(2) %d, i64 %idx.ext12
  %add = add i32 %y.042, %i
  br label %for.body4

for.cond.cleanup:                                 ; preds = %cleanup14
  %idxprom19 = zext i32 %i to i64
  %arrayidx20 = getelementptr inbounds i32, ptr addrspace(2) %p.2, i64 %idxprom19
  %0 = load i32, ptr addrspace(2) %arrayidx20, align 4, !tbaa !23, !alias.scope !27, !noalias !31
  %arrayidx22 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom19
  store i32 %0, ptr addrspace(1) %arrayidx22, align 4, !tbaa !23, !alias.scope !31, !noalias !27
  ret void

for.body4:                                        ; preds = %for.inc, %for.cond1.preheader
  %p.141 = phi ptr addrspace(2) [ %p.044, %for.cond1.preheader ], [ %p.2, %for.inc ]
  %x.040 = phi i32 [ 0, %for.cond1.preheader ], [ %inc, %for.inc ]
  %add5 = add i32 %add, %x.040
  %idxprom = zext i32 %add5 to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(2) %p.141, i64 %idxprom
  %1 = load i32, ptr addrspace(2) %arrayidx, align 4, !tbaa !23, !alias.scope !27, !noalias !31
  %and = and i32 %1, 8
  %tobool.not = icmp eq i32 %and, 0
  br i1 %tobool.not, label %if.end, label %cleanup

if.end:                                           ; preds = %for.body4
  %and6 = and i32 %1, 16
  %tobool7.not = icmp eq i32 %and6, 0
  %and10 = and i32 %1, 32
  %tobool11.not = icmp eq i32 %and10, 0
  %idx.ext = zext i32 %x.040 to i64
  %add.ptr = getelementptr inbounds i32, ptr addrspace(2) %c, i64 %idx.ext
  %cond = select i1 %tobool11.not, ptr addrspace(2) %add.ptr13, ptr addrspace(2) %add.ptr
  %spec.select = select i1 %tobool7.not, i32 0, i32 5
  %spec.select39 = select i1 %tobool7.not, ptr addrspace(2) %cond, ptr addrspace(2) %p.141
  br label %cleanup

cleanup:                                          ; preds = %if.end, %for.body4
  %cleanup.dest.slot.0 = phi i32 [ 7, %for.body4 ], [ %spec.select, %if.end ]
  %p.2 = phi ptr addrspace(2) [ %p.141, %for.body4 ], [ %spec.select39, %if.end ]
  switch i32 %cleanup.dest.slot.0, label %cleanup14 [
    i32 0, label %for.inc
    i32 7, label %for.inc
  ]

for.inc:                                          ; preds = %cleanup, %cleanup
  %inc = add nuw nsw i32 %x.040, 1
  %exitcond.not = icmp eq i32 %inc, 7
  br i1 %exitcond.not, label %cleanup14, label %for.body4, !llvm.loop !33

cleanup14:                                        ; preds = %for.inc, %cleanup
  %inc16 = add nuw nsw i32 %y.042, 1
  %exitcond45.not = icmp eq i32 %inc16, 5
  br i1 %exitcond45.not, label %for.cond.cleanup, label %for.cond1.preheader, !llvm.loop !35
}

attributes #0 = { mustprogress nofree norecurse nosync nounwind memory(argmem: write) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }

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
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"a", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!20 = !{i32 3, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"d"}
!22 = !{i32 5, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!23 = !{!24, !24, i64 0}
!24 = !{!"int", !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28, !30}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(3)"}
!29 = distinct !{!29, !"air-alias-scopes(k)"}
!30 = distinct !{!30, !29, !"air-alias-scope-arg(4)"}
!31 = !{!32}
!32 = distinct !{!32, !29, !"air-alias-scope-arg(0)"}
!33 = distinct !{!33, !34}
!34 = !{!"llvm.loop.mustprogress"}
!35 = distinct !{!35, !34}

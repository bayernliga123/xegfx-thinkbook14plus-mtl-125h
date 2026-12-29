; ModuleID = "threadgroup_argument"
source_filename = "threadgroup_argument.metal"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: convergent mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite)
define void @t3(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(3) nocapture noundef "air-buffer-no-alias" %g) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(1) %b, align 4, !tbaa !21, !alias.scope !25, !noalias !28
  %sub = add i32 %0, -100
  %idxprom2 = zext i32 %sub to i64
  %add9 = add i32 %0, -99
  %idxprom10 = zext i32 %add9 to i64
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !21, !alias.scope !32, !noalias !33
  %call = tail call fastcc i32 @_ZL4rowsPA4_U14MTLthreadgroupjj(ptr addrspace(3) noundef %g, i32 noundef %1) #2, !alias.scope !34, !noalias !35
  store i32 %call, ptr addrspace(1) %o, align 4, !tbaa !21, !alias.scope !36, !noalias !37
  %arrayidx17 = getelementptr inbounds [4 x i32], ptr addrspace(3) %g, i64 %idxprom2, i64 2
  %2 = load i32, ptr addrspace(3) %arrayidx17, align 4, !tbaa !21, !alias.scope !34, !noalias !35
  %arrayidx18 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %2, ptr addrspace(1) %arrayidx18, align 4, !tbaa !21, !alias.scope !36, !noalias !37
  %arrayidx20 = getelementptr inbounds [4 x i32], ptr addrspace(3) %g, i64 1, i64 3
  %3 = load i32, ptr addrspace(3) %arrayidx20, align 4, !tbaa !21, !alias.scope !34, !noalias !35
  %arrayidx21 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 2
  store i32 %3, ptr addrspace(1) %arrayidx21, align 4, !tbaa !21, !alias.scope !36, !noalias !37
  %arrayidx25 = getelementptr inbounds [4 x i32], ptr addrspace(3) %g, i64 %idxprom10, i64 0
  %4 = load i32, ptr addrspace(3) %arrayidx25, align 4, !tbaa !21, !alias.scope !34, !noalias !35
  %arrayidx27 = getelementptr inbounds [4 x i32], ptr addrspace(3) %g, i64 0, i64 0
  %5 = load i32, ptr addrspace(3) %arrayidx27, align 4, !tbaa !21, !alias.scope !34, !noalias !35
  %add28 = add i32 %5, %4
  %arrayidx29 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 3
  store i32 %add28, ptr addrspace(1) %arrayidx29, align 4, !tbaa !21, !alias.scope !36, !noalias !37
  ret void

for.body:                                         ; preds = %for.body, %entry
  %i.051 = phi i32 [ 0, %entry ], [ %add, %for.body ]
  %add = add nuw nsw i32 %i.051, 1
  %idxprom = zext i32 %add to i64
  %arrayidx1 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %6 = load i32, ptr addrspace(1) %arrayidx1, align 4, !tbaa !21, !alias.scope !25, !noalias !28
  %idxprom4 = zext i32 %i.051 to i64
  %arrayidx5 = getelementptr inbounds [4 x i32], ptr addrspace(3) %g, i64 %idxprom2, i64 %idxprom4
  store i32 %6, ptr addrspace(3) %arrayidx5, align 4, !tbaa !21, !alias.scope !34, !noalias !35
  %add6 = add nuw nsw i32 %i.051, 5
  %idxprom7 = zext i32 %add6 to i64
  %arrayidx8 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom7
  %7 = load i32, ptr addrspace(1) %arrayidx8, align 4, !tbaa !21, !alias.scope !25, !noalias !28
  %arrayidx13 = getelementptr inbounds [4 x i32], ptr addrspace(3) %g, i64 %idxprom10, i64 %idxprom4
  store i32 %7, ptr addrspace(3) %arrayidx13, align 4, !tbaa !21, !alias.scope !34, !noalias !35
  %exitcond.not = icmp eq i32 %add, 4
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !38
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite)
define internal fastcc i32 @_ZL4rowsPA4_U14MTLthreadgroupjj(ptr addrspace(3) nocapture noundef %p, i32 noundef %c) unnamed_addr #1 {
entry:
  %add = add i32 %c, 11
  %arrayidx1 = getelementptr inbounds [4 x i32], ptr addrspace(3) %p, i64 0, i64 2
  store i32 %add, ptr addrspace(3) %arrayidx1, align 4, !tbaa !21
  %arrayidx3 = getelementptr inbounds [4 x i32], ptr addrspace(3) %p, i64 1, i64 3
  %0 = load i32, ptr addrspace(3) %arrayidx3, align 4, !tbaa !21
  %add4 = add i32 %0, %c
  store i32 %add4, ptr addrspace(3) %arrayidx3, align 4, !tbaa !21
  %arrayidx6 = getelementptr inbounds [4 x i32], ptr addrspace(3) %p, i64 0, i64 1
  %1 = load i32, ptr addrspace(3) %arrayidx6, align 4, !tbaa !21
  %mul = mul i32 %1, 5
  %arrayidx8 = getelementptr inbounds [4 x i32], ptr addrspace(3) %p, i64 1, i64 0
  %2 = load i32, ptr addrspace(3) %arrayidx8, align 4, !tbaa !21
  %add9 = add i32 %mul, %2
  ret i32 %add9
}

attributes #0 = { convergent mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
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
!14 = !{ptr @t3, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!19 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!20 = !{i32 3, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 3, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"g"}
!21 = !{!22, !22, i64 0}
!22 = !{!"int", !23, i64 0}
!23 = !{!"omnipotent char", !24, i64 0}
!24 = !{!"Simple C++ TBAA"}
!25 = !{!26}
!26 = distinct !{!26, !27, !"air-alias-scope-arg(0)"}
!27 = distinct !{!27, !"air-alias-scopes(t3)"}
!28 = !{!29, !30, !31}
!29 = distinct !{!29, !27, !"air-alias-scope-arg(1)"}
!30 = distinct !{!30, !27, !"air-alias-scope-arg(2)"}
!31 = distinct !{!31, !27, !"air-alias-scope-arg(3)"}
!32 = !{!30}
!33 = !{!26, !29, !31}
!34 = !{!31}
!35 = !{!26, !29, !30}
!36 = !{!29}
!37 = !{!26, !30, !31}
!38 = distinct !{!38, !39}
!39 = !{!"llvm.loop.mustprogress"}

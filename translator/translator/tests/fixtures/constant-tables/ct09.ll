; ModuleID = 'nvmtl-air'
source_filename = "q09"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZL3tab = internal addrspace(2) constant [8 x i32] [i32 3, i32 14, i32 15, i32 92, i32 65, i32 35, i32 89, i32 79], align 4

; Function Attrs: mustprogress nofree norecurse nosync nounwind memory(argmem: write)
define void @q09(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %add = add i32 %0, 3
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds [8 x i32], ptr addrspace(2) @_ZL3tab, i64 0, i64 %idxprom
  %cmp.not12 = icmp eq i32 %add, 0
  br i1 %cmp.not12, label %while.end, label %while.body

while.body:                                       ; preds = %while.body, %entry
  %sum.014 = phi i32 [ %add1, %while.body ], [ 0, %entry ]
  %p.013 = phi ptr addrspace(2) [ %incdec.ptr, %while.body ], [ @_ZL3tab, %entry ]
  %1 = load i32, ptr addrspace(2) %p.013, align 4, !tbaa !22
  %add1 = add i32 %1, %sum.014
  %incdec.ptr = getelementptr inbounds i32, ptr addrspace(2) %p.013, i64 1
  %cmp.not = icmp eq ptr addrspace(2) %incdec.ptr, %arrayidx
  br i1 %cmp.not, label %while.end, label %while.body, !llvm.loop !31

while.end:                                        ; preds = %while.body, %entry
  %p.0.lcssa = phi ptr addrspace(2) [ @_ZL3tab, %entry ], [ %arrayidx, %while.body ]
  %sum.0.lcssa = phi i32 [ 0, %entry ], [ %add1, %while.body ]
  store i32 %sum.0.lcssa, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !29, !noalias !26
  %sub.ptr.lhs.cast = ptrtoint ptr addrspace(2) %p.0.lcssa to i64
  %sub.ptr.sub = sub i64 %sub.ptr.lhs.cast, ptrtoint (ptr addrspace(2) @_ZL3tab to i64)
  %2 = lshr exact i64 %sub.ptr.sub, 2
  %conv = trunc i64 %2 to i32
  %arrayidx3 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %conv, ptr addrspace(1) %arrayidx3, align 4, !tbaa !22, !alias.scope !29, !noalias !26
  ret void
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
!14 = !{ptr @q09, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a", !"air.arg_unused"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s", !"air.arg_unused"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q09)"}
!29 = !{!30}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(2)"}
!31 = distinct !{!31, !32}
!32 = !{!"llvm.loop.mustprogress"}

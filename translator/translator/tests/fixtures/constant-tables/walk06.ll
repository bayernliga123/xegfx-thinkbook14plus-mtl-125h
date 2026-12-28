; ModuleID = 'nvmtl-air'
source_filename = "q06"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZL2UA = internal unnamed_addr addrspace(2) constant [12 x i32] [i32 11, i32 23, i32 37, i32 41, i32 53, i32 67, i32 71, i32 83, i32 97, i32 103, i32 113, i32 127], align 4
@_ZL2UB = internal unnamed_addr addrspace(2) constant [9 x i32] [i32 201, i32 211, i32 223, i32 227, i32 239, i32 251, i32 257, i32 263, i32 271], align 4
@_ZL2UC = internal unnamed_addr addrspace(2) constant [15 x i32] [i32 301, i32 307, i32 311, i32 313, i32 317, i32 331, i32 337, i32 347, i32 349, i32 353, i32 359, i32 367, i32 373, i32 379, i32 383], align 4

; Function Attrs: mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite)
define void @q06(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  switch i32 %0, label %cond.false3 [
    i32 0, label %cond.end6
    i32 1, label %cond.end6.fold.split
  ]

cond.false3:                                      ; preds = %entry
  %cmp4 = icmp eq i32 %0, 2
  %cond = select i1 %cmp4, ptr addrspace(2) @_ZL2UC, ptr addrspace(2) @_ZL2UB
  br label %cond.end6

cond.end6.fold.split:                             ; preds = %entry
  br label %cond.end6

cond.end6:                                        ; preds = %cond.end6.fold.split, %cond.false3, %entry
  %cond7 = phi ptr addrspace(2) [ @_ZL2UA, %entry ], [ %cond, %cond.false3 ], [ @_ZL2UB, %cond.end6.fold.split ]
  %mul = mul i32 %0, 7
  %add = add i32 %mul, 30
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %1 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !32, !alias.scope !33, !noalias !34
  %2 = and i8 %1, 3
  %idx.ext = zext i8 %2 to i64
  %add.ptr = getelementptr inbounds i32, ptr addrspace(2) %cond7, i64 %idx.ext
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  store i32 %add10, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  %add14 = add i32 %0, 100
  %idxprom15 = zext i32 %add14 to i64
  %arrayidx16 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom15
  %3 = load i8, ptr addrspace(1) %arrayidx16, align 1, !tbaa !32, !alias.scope !33, !noalias !34
  %conv17 = zext i8 %3 to i32
  %xor = xor i32 %add12, %conv17
  %arrayidx18 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %xor, ptr addrspace(1) %arrayidx18, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  ret void

for.body:                                         ; preds = %for.body, %cond.end6
  %p.039 = phi ptr addrspace(2) [ %add.ptr, %cond.end6 ], [ %add.ptr9, %for.body ]
  %i.038 = phi i32 [ 0, %cond.end6 ], [ %inc, %for.body ]
  %y.037 = phi i32 [ 0, %cond.end6 ], [ %add12, %for.body ]
  %x.036 = phi i32 [ 0, %cond.end6 ], [ %add10, %for.body ]
  %4 = load i32, ptr addrspace(2) %p.039, align 4, !tbaa !22
  %add.ptr9 = getelementptr inbounds i32, ptr addrspace(2) %p.039, i64 1
  %add10 = add i32 %4, %x.036
  %mul11 = mul i32 %y.037, 17
  %add12 = add i32 %4, %mul11
  %inc = add nuw nsw i32 %i.038, 1
  %exitcond.not = icmp eq i32 %inc, 5
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !37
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
!14 = !{ptr @q06, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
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
!28 = distinct !{!28, !"air-alias-scopes(q06)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!24, !24, i64 0}
!33 = !{!30}
!34 = !{!31, !27}
!35 = !{!31}
!36 = !{!30, !27}
!37 = distinct !{!37, !38}
!38 = !{!"llvm.loop.mustprogress"}

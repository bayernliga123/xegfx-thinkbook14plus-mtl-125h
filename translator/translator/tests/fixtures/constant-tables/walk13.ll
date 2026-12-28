; ModuleID = 'nvmtl-air'
source_filename = "q13"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZL2UC = internal unnamed_addr addrspace(2) constant [15 x i32] [i32 301, i32 307, i32 311, i32 313, i32 317, i32 331, i32 337, i32 347, i32 349, i32 353, i32 359, i32 367, i32 373, i32 379, i32 383], align 4
@_ZL2UB = internal unnamed_addr addrspace(2) constant [9 x i32] [i32 201, i32 211, i32 223, i32 227, i32 239, i32 251, i32 257, i32 263, i32 271], align 4
@_ZL2UA = internal unnamed_addr addrspace(2) constant [12 x i32] [i32 11, i32 23, i32 37, i32 41, i32 53, i32 67, i32 71, i32 83, i32 97, i32 103, i32 113, i32 127], align 4

; Function Attrs: mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite)
define void @q13(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  switch i32 %0, label %sw.epilog [
    i32 2, label %sw.bb2
    i32 1, label %sw.bb1
  ]

sw.bb1:                                           ; preds = %entry
  br label %sw.epilog

sw.bb2:                                           ; preds = %entry
  br label %sw.epilog

sw.epilog:                                        ; preds = %sw.bb2, %sw.bb1, %entry
  %p.0 = phi ptr addrspace(2) [ @_ZL2UC, %sw.bb2 ], [ @_ZL2UB, %sw.bb1 ], [ @_ZL2UA, %entry ]
  %idxprom = zext i32 %0 to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %1 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22, !alias.scope !32, !noalias !33
  %shr = lshr i32 %1, 4
  %and = and i32 %shr, 3
  %add = or i32 %and, 4
  %idx.ext = zext i32 %add to i64
  %add.ptr = getelementptr inbounds i32, ptr addrspace(2) %p.0, i64 %idx.ext
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  store i32 %add4, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !34, !noalias !35
  %arrayidx9 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %xor, ptr addrspace(1) %arrayidx9, align 4, !tbaa !22, !alias.scope !34, !noalias !35
  ret void

for.body:                                         ; preds = %for.body, %sw.epilog
  %p.128 = phi ptr addrspace(2) [ %add.ptr, %sw.epilog ], [ %spec.select, %for.body ]
  %i.027 = phi i32 [ 0, %sw.epilog ], [ %add3, %for.body ]
  %y.026 = phi i32 [ 0, %sw.epilog ], [ %xor, %for.body ]
  %x.025 = phi i32 [ 0, %sw.epilog ], [ %add4, %for.body ]
  %2 = load i32, ptr addrspace(2) %p.128, align 4, !tbaa !22
  %add3 = add nuw nsw i32 %i.027, 1
  %mul = mul i32 %2, %add3
  %add4 = add i32 %mul, %x.025
  %xor = xor i32 %2, %y.026
  %cmp6.not = icmp ne i32 %i.027, 4
  %spec.select.idx = sext i1 %cmp6.not to i64
  %spec.select = getelementptr i32, ptr addrspace(2) %p.128, i64 %spec.select.idx
  %exitcond.not = icmp eq i32 %add3, 5
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !36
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
!14 = !{ptr @q13, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a", !"air.arg_unused"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s", !"air.arg_unused"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q13)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!30}
!33 = !{!31, !27}
!34 = !{!31}
!35 = !{!30, !27}
!36 = distinct !{!36, !37}
!37 = !{!"llvm.loop.mustprogress"}

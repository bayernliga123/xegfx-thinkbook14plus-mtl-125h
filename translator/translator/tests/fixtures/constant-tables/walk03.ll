; ModuleID = 'nvmtl-air'
source_filename = "q03"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZL2CB = internal unnamed_addr addrspace(2) constant [8 x i8] c"\BF\C5\C7\D3\DF\E3\E5\E9", align 1
@_ZL2CC = internal unnamed_addr addrspace(2) constant [11 x i8] c"\EF\F1\FB\05\0D\17%5COY", align 1
@_ZL2CA = internal unnamed_addr addrspace(2) constant [14 x i8] c"\03\11\1D+;GSam\7F\8B\97\A3\B3", align 1

; Function Attrs: mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite)
define void @q03(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  switch i32 %0, label %sw.default [
    i32 0, label %sw.epilog
    i32 1, label %sw.bb1
    i32 2, label %sw.bb2
  ]

sw.bb1:                                           ; preds = %entry
  br label %sw.epilog

sw.bb2:                                           ; preds = %entry
  br label %sw.epilog

sw.default:                                       ; preds = %entry
  br label %sw.epilog

sw.epilog:                                        ; preds = %sw.default, %sw.bb2, %sw.bb1, %entry
  %p.0 = phi ptr addrspace(2) [ @_ZL2CB, %sw.default ], [ @_ZL2CC, %sw.bb2 ], [ @_ZL2CB, %sw.bb1 ], [ @_ZL2CA, %entry ]
  %add = add i32 %0, 20
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %1 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !33, !alias.scope !34, !noalias !35
  %2 = and i8 %1, 3
  %idx.ext = zext i8 %2 to i64
  %add.ptr = getelementptr inbounds i8, ptr addrspace(2) %p.0, i64 %idx.ext
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  store i32 %add4, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !36, !noalias !37
  %add9 = add i32 %0, 5
  %idxprom10 = zext i32 %add9 to i64
  %arrayidx11 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom10
  %3 = load i32, ptr addrspace(1) %arrayidx11, align 4, !tbaa !22, !alias.scope !38, !noalias !39
  %add12 = add i32 %3, %add7
  %arrayidx13 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add12, ptr addrspace(1) %arrayidx13, align 4, !tbaa !22, !alias.scope !36, !noalias !37
  ret void

for.body:                                         ; preds = %for.body, %sw.epilog
  %p.131 = phi ptr addrspace(2) [ %add.ptr, %sw.epilog ], [ %incdec.ptr, %for.body ]
  %i.030 = phi i32 [ 0, %sw.epilog ], [ %inc, %for.body ]
  %y.029 = phi i32 [ 0, %sw.epilog ], [ %add7, %for.body ]
  %x.028 = phi i32 [ 0, %sw.epilog ], [ %add4, %for.body ]
  %incdec.ptr = getelementptr inbounds i8, ptr addrspace(2) %p.131, i64 1
  %4 = load i8, ptr addrspace(2) %p.131, align 1, !tbaa !33
  %conv3 = zext i8 %4 to i32
  %mul = mul i32 %x.028, 33
  %add4 = add i32 %mul, %conv3
  %add5 = add nuw nsw i32 %i.030, 2
  %mul6 = mul nuw nsw i32 %add5, %conv3
  %add7 = add i32 %mul6, %y.029
  %inc = add nuw nsw i32 %i.030, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !40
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
!14 = !{ptr @q03, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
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
!28 = distinct !{!28, !"air-alias-scopes(q03)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(1)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(2)"}
!33 = !{!24, !24, i64 0}
!34 = !{!30}
!35 = !{!31, !32, !27}
!36 = !{!32}
!37 = !{!30, !31, !27}
!38 = !{!31}
!39 = !{!30, !32, !27}
!40 = distinct !{!40, !41}
!41 = !{!"llvm.loop.mustprogress"}

; ModuleID = 'nvmtl-air'
source_filename = "q11"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZL2FA = internal unnamed_addr addrspace(2) constant [10 x float] [float 1.250000e+00, float 2.500000e+00, float 3.750000e+00, float 5.000000e+00, float 6.250000e+00, float 7.500000e+00, float 8.750000e+00, float 1.000000e+01, float 1.125000e+01, float 1.250000e+01], align 4
@_ZL2FB = internal unnamed_addr addrspace(2) constant [7 x float] [float 2.050000e+01, float 2.125000e+01, float 2.275000e+01, float 2.400000e+01, float 2.550000e+01, float 2.625000e+01, float 2.775000e+01], align 4
@_ZL2CC = internal unnamed_addr addrspace(2) constant [11 x i8] c"\EF\F1\FB\05\0D\17%5COY", align 1
@_ZL2CB = internal unnamed_addr addrspace(2) constant [8 x i8] c"\BF\C5\C7\D3\DF\E3\E5\E9", align 1
@_ZL2CA = internal unnamed_addr addrspace(2) constant [14 x i8] c"\03\11\1D+;GSam\7F\8B\97\A3\B3", align 1

; Function Attrs: mustprogress nofree nosync nounwind memory(argmem: write)
define void @q11(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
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
  %p.0 = phi ptr addrspace(2) [ @_ZL2CC, %sw.bb2 ], [ @_ZL2CB, %sw.bb1 ], [ @_ZL2CA, %entry ]
  %and = and i32 %0, 1
  %tobool.not = icmp eq i32 %and, 0
  %cond = select i1 %tobool.not, ptr addrspace(2) @_ZL2FA, ptr addrspace(2) @_ZL2FB
  %idx.ext = zext i32 %and to i64
  %add.ptr = getelementptr inbounds i8, ptr addrspace(2) %p.0, i64 %idx.ext
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  store i32 %add, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !29, !noalias !26
  %arrayidx10 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add8, ptr addrspace(1) %arrayidx10, align 4, !tbaa !22, !alias.scope !29, !noalias !26
  ret void

for.body:                                         ; preds = %for.body, %sw.epilog
  %p.134 = phi ptr addrspace(2) [ %add.ptr, %sw.epilog ], [ %add.ptr9, %for.body ]
  %q.033 = phi ptr addrspace(2) [ %cond, %sw.epilog ], [ %incdec.ptr, %for.body ]
  %i.032 = phi i32 [ 0, %sw.epilog ], [ %inc, %for.body ]
  %y.031 = phi i32 [ 0, %sw.epilog ], [ %add8, %for.body ]
  %x.030 = phi i32 [ 0, %sw.epilog ], [ %add, %for.body ]
  %1 = load i8, ptr addrspace(2) %p.134, align 1, !tbaa !31
  %conv = zext i8 %1 to i32
  %2 = load float, ptr addrspace(2) %q.033, align 4, !tbaa !32
  %mul = fmul fast float %2, 8.000000e+00
  %3 = tail call i32 @air.convert.u.i32.f.f32(float %mul) #2
  %mul4 = mul i32 %3, %conv
  %add = add i32 %mul4, %x.030
  %add5 = add nuw nsw i32 %i.032, 3
  %mul6 = mul i32 %3, %add5
  %add7 = add i32 %y.031, %conv
  %add8 = add i32 %add7, %mul6
  %add.ptr9 = getelementptr inbounds i8, ptr addrspace(2) %p.134, i64 2
  %incdec.ptr = getelementptr inbounds float, ptr addrspace(2) %q.033, i64 1
  %inc = add nuw nsw i32 %i.032, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !34
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i32 @air.convert.u.i32.f.f32(float) local_unnamed_addr #1

attributes #0 = { mustprogress nofree nosync nounwind memory(argmem: write) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #2 = { nounwind willreturn memory(none) }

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
!14 = !{ptr @q11, !15, !16}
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
!28 = distinct !{!28, !"air-alias-scopes(q11)"}
!29 = !{!30}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(2)"}
!31 = !{!24, !24, i64 0}
!32 = !{!33, !33, i64 0}
!33 = !{!"float", !24, i64 0}
!34 = distinct !{!34, !35}
!35 = !{!"llvm.loop.mustprogress"}

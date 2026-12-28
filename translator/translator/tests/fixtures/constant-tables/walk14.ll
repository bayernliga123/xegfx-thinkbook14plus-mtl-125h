; ModuleID = 'nvmtl-air'
source_filename = "q14"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZL2FA = internal unnamed_addr addrspace(2) constant [10 x float] [float 1.250000e+00, float 2.500000e+00, float 3.750000e+00, float 5.000000e+00, float 6.250000e+00, float 7.500000e+00, float 8.750000e+00, float 1.000000e+01, float 1.125000e+01, float 1.250000e+01], align 4
@_ZL2FB = internal unnamed_addr addrspace(2) constant [7 x float] [float 2.050000e+01, float 2.125000e+01, float 2.275000e+01, float 2.400000e+01, float 2.550000e+01, float 2.625000e+01, float 2.775000e+01], align 4
@_ZL2FC = internal unnamed_addr addrspace(2) constant [12 x float] [float 3.025000e+01, float 3.150000e+01, float 3.275000e+01, float 3.400000e+01, float 3.525000e+01, float 3.650000e+01, float 3.775000e+01, float 3.900000e+01, float 4.025000e+01, float 4.150000e+01, float 4.275000e+01, float 4.400000e+01], align 4

; Function Attrs: mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @q14(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  switch i32 %0, label %cond.false3 [
    i32 0, label %cond.end6
    i32 1, label %cond.end6.fold.split
  ]

cond.false3:                                      ; preds = %entry
  %cmp4 = icmp eq i32 %0, 2
  %cond = select i1 %cmp4, ptr addrspace(2) @_ZL2FC, ptr addrspace(2) @_ZL2FA
  br label %cond.end6

cond.end6.fold.split:                             ; preds = %entry
  br label %cond.end6

cond.end6:                                        ; preds = %cond.end6.fold.split, %cond.false3, %entry
  %cond7 = phi ptr addrspace(2) [ @_ZL2FA, %entry ], [ %cond, %cond.false3 ], [ @_ZL2FB, %cond.end6.fold.split ]
  br label %for.body.i

for.body.i:                                       ; preds = %for.body.i, %cond.end6
  %p.addr.04.i = phi ptr addrspace(2) [ %cond7, %cond.end6 ], [ %add.ptr.i, %for.body.i ]
  %i.03.i = phi i32 [ 0, %cond.end6 ], [ %add.i, %for.body.i ]
  %y.02.i = phi i32 [ 0, %cond.end6 ], [ %xor.i, %for.body.i ]
  %x.01.i = phi i32 [ 0, %cond.end6 ], [ %add2.i, %for.body.i ]
  %1 = load float, ptr addrspace(2) %p.addr.04.i, align 4, !tbaa !32
  %mul.i = fmul fast float %1, 4.000000e+00
  %2 = tail call i32 @air.convert.u.i32.f.f32(float %mul.i) #2
  %add.i = add nuw nsw i32 %i.03.i, 1
  %mul1.i = mul i32 %2, %add.i
  %add2.i = add i32 %mul1.i, %x.01.i
  %mul3.i = mul nuw nsw i32 %i.03.i, 17
  %add4.i = add i32 %2, %mul3.i
  %xor.i = xor i32 %add4.i, %y.02.i
  %add.ptr.i = getelementptr inbounds float, ptr addrspace(2) %p.addr.04.i, i64 2
  %exitcond.not.i = icmp eq i32 %add.i, 3
  br i1 %exitcond.not.i, label %_ZL6walk_fPU11MTLconstantKfjj.exit, label %for.body.i, !llvm.loop !34

_ZL6walk_fPU11MTLconstantKfjj.exit:               ; preds = %for.body.i
  store i32 %add2.i, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !36, !noalias !37
  %add = add i32 %0, 200
  %idxprom = zext i32 %add to i64
  %arrayidx8 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %3 = load i8, ptr addrspace(1) %arrayidx8, align 1, !tbaa !38, !alias.scope !39, !noalias !40
  %conv = zext i8 %3 to i32
  %add9 = add i32 %xor.i, %conv
  %arrayidx10 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add9, ptr addrspace(1) %arrayidx10, align 4, !tbaa !22, !alias.scope !36, !noalias !37
  ret void
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i32 @air.convert.u.i32.f.f32(float) local_unnamed_addr #1

attributes #0 = { mustprogress nofree nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="64" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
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
!14 = !{ptr @q14, !15, !16}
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
!28 = distinct !{!28, !"air-alias-scopes(q14)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!33, !33, i64 0}
!33 = !{!"float", !24, i64 0}
!34 = distinct !{!34, !35}
!35 = !{!"llvm.loop.mustprogress"}
!36 = !{!31}
!37 = !{!30, !27}
!38 = !{!24, !24, i64 0}
!39 = !{!30}
!40 = !{!31, !27}

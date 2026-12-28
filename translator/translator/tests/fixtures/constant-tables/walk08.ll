; ModuleID = 'nvmtl-air'
source_filename = "q08"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZL2HC = internal unnamed_addr addrspace(2) constant [13 x i16] [i16 3001, i16 3011, i16 3019, i16 3023, i16 3037, i16 3041, i16 3049, i16 3061, i16 3067, i16 3079, i16 3083, i16 3089, i16 3109], align 2
@_ZL2HB = internal unnamed_addr addrspace(2) constant [7 x i16] [i16 2003, i16 2011, i16 2017, i16 2027, i16 2029, i16 2039, i16 2053], align 2
@_ZL2HA = internal unnamed_addr addrspace(2) constant [10 x i16] [i16 1009, i16 1013, i16 1019, i16 1021, i16 1031, i16 1033, i16 1039, i16 1049, i16 1051, i16 1061], align 2

; Function Attrs: mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite)
define void @q08(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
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
  %p.0 = phi ptr addrspace(2) [ @_ZL2HC, %sw.bb2 ], [ @_ZL2HB, %sw.bb1 ], [ @_ZL2HA, %entry ]
  br label %for.body.i

for.body.i:                                       ; preds = %for.body.i, %sw.epilog
  %p.addr.04.i = phi ptr addrspace(2) [ %p.0, %sw.epilog ], [ %add.ptr.i, %for.body.i ]
  %i.03.i = phi i32 [ 0, %sw.epilog ], [ %inc.i, %for.body.i ]
  %y.02.i = phi i32 [ 0, %sw.epilog ], [ %xor.i, %for.body.i ]
  %x.01.i = phi i32 [ 0, %sw.epilog ], [ %add1.i, %for.body.i ]
  %1 = load i16, ptr addrspace(2) %p.addr.04.i, align 2, !tbaa !32
  %conv.i = zext i16 %1 to i32
  %add.i = add nuw nsw i32 %i.03.i, 3
  %mul.i = mul nuw nsw i32 %add.i, %conv.i
  %add1.i = add i32 %mul.i, %x.01.i
  %add2.i = add i32 %y.02.i, %conv.i
  %mul3.i = mul nuw nsw i32 %i.03.i, 257
  %xor.i = xor i32 %add2.i, %mul3.i
  %add.ptr.i = getelementptr inbounds i16, ptr addrspace(2) %p.addr.04.i, i64 2
  %inc.i = add nuw nsw i32 %i.03.i, 1
  %exitcond.not.i = icmp eq i32 %inc.i, 3
  br i1 %exitcond.not.i, label %_ZL6walk_hPU11MTLconstantKtjj.exit, label %for.body.i, !llvm.loop !34

_ZL6walk_hPU11MTLconstantKtjj.exit:               ; preds = %for.body.i
  %idxprom = zext i32 %0 to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %2 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !36, !alias.scope !37, !noalias !38
  %conv = zext i8 %2 to i32
  %add = add i32 %add1.i, %conv
  store i32 %add, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !39, !noalias !40
  %arrayidx4 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %xor.i, ptr addrspace(1) %arrayidx4, align 4, !tbaa !22, !alias.scope !39, !noalias !40
  ret void
}

attributes #0 = { mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="64" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }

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
!14 = !{ptr @q08, !15, !16}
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
!28 = distinct !{!28, !"air-alias-scopes(q08)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!33, !33, i64 0}
!33 = !{!"short", !24, i64 0}
!34 = distinct !{!34, !35}
!35 = !{!"llvm.loop.mustprogress"}
!36 = !{!24, !24, i64 0}
!37 = !{!30}
!38 = !{!31, !27}
!39 = !{!31}
!40 = !{!30, !27}

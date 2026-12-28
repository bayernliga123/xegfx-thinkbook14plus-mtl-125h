; ModuleID = 'nvmtl-air'
source_filename = "q05"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.Entry = type { i32, i16, i8, i8 }

@_ZL2EC = internal unnamed_addr addrspace(2) constant [10 x %struct.Entry] [%struct.Entry { i32 301, i16 3001, i8 47, i8 59 }, %struct.Entry { i32 307, i16 3011, i8 53, i8 61 }, %struct.Entry { i32 311, i16 3019, i8 59, i8 67 }, %struct.Entry { i32 313, i16 3023, i8 61, i8 71 }, %struct.Entry { i32 317, i16 3037, i8 67, i8 73 }, %struct.Entry { i32 331, i16 3041, i8 71, i8 79 }, %struct.Entry { i32 337, i16 3049, i8 73, i8 83 }, %struct.Entry { i32 347, i16 3061, i8 79, i8 89 }, %struct.Entry { i32 349, i16 3067, i8 83, i8 97 }, %struct.Entry { i32 353, i16 3079, i8 89, i8 101 }], align 4
@_ZL2EB = internal unnamed_addr addrspace(2) constant [5 x %struct.Entry] [%struct.Entry { i32 201, i16 2003, i8 29, i8 37 }, %struct.Entry { i32 211, i16 2011, i8 31, i8 41 }, %struct.Entry { i32 223, i16 2017, i8 37, i8 43 }, %struct.Entry { i32 227, i16 2027, i8 41, i8 47 }, %struct.Entry { i32 229, i16 2029, i8 43, i8 53 }], align 4
@_ZL2EA = internal unnamed_addr addrspace(2) constant [8 x %struct.Entry] [%struct.Entry { i32 101, i16 1009, i8 3, i8 7 }, %struct.Entry { i32 103, i16 1013, i8 5, i8 11 }, %struct.Entry { i32 107, i16 1019, i8 7, i8 13 }, %struct.Entry { i32 109, i16 1021, i8 11, i8 17 }, %struct.Entry { i32 113, i16 1031, i8 13, i8 19 }, %struct.Entry { i32 127, i16 1033, i8 17, i8 23 }, %struct.Entry { i32 131, i16 1039, i8 19, i8 29 }, %struct.Entry { i32 137, i16 1049, i8 23, i8 31 }], align 4

; Function Attrs: mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite)
define void @q05(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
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
  %p.0 = phi ptr addrspace(2) [ @_ZL2EC, %sw.bb2 ], [ @_ZL2EB, %sw.bb1 ], [ @_ZL2EA, %entry ]
  %and = and i32 %0, 1
  %idx.ext = zext i32 %and to i64
  %add.ptr = getelementptr inbounds %struct.Entry, ptr addrspace(2) %p.0, i64 %idx.ext
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %idxprom = zext i32 %0 to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %1 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22, !alias.scope !32, !noalias !33
  %add11 = add i32 %1, %add4
  store i32 %add11, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !34, !noalias !35
  %arrayidx13 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add10, ptr addrspace(1) %arrayidx13, align 4, !tbaa !22, !alias.scope !34, !noalias !35
  ret void

for.body:                                         ; preds = %for.body, %sw.epilog
  %p.133 = phi ptr addrspace(2) [ %add.ptr, %sw.epilog ], [ %incdec.ptr, %for.body ]
  %x.032 = phi i32 [ 0, %sw.epilog ], [ %add4, %for.body ]
  %y.031 = phi i32 [ 0, %sw.epilog ], [ %add10, %for.body ]
  %i.030 = phi i32 [ 0, %sw.epilog ], [ %inc, %for.body ]
  %incdec.ptr = getelementptr inbounds %struct.Entry, ptr addrspace(2) %p.133, i64 1
  %e.sroa.0.0..sroa_idx = getelementptr inbounds %struct.Entry, ptr addrspace(2) %p.133, i64 0, i32 0
  %e.sroa.0.0.copyload = load i32, ptr addrspace(2) %e.sroa.0.0..sroa_idx, align 4, !tbaa.struct !36
  %e.sroa.4.0..sroa_idx15 = getelementptr inbounds %struct.Entry, ptr addrspace(2) %p.133, i64 0, i32 1
  %e.sroa.4.0.copyload = load i16, ptr addrspace(2) %e.sroa.4.0..sroa_idx15, align 4, !tbaa.struct !40
  %e.sroa.5.0..sroa_idx = getelementptr inbounds %struct.Entry, ptr addrspace(2) %p.133, i64 0, i32 2
  %e.sroa.5.0.copyload = load i8, ptr addrspace(2) %e.sroa.5.0..sroa_idx, align 2, !tbaa.struct !41
  %e.sroa.6.0..sroa_idx = getelementptr inbounds %struct.Entry, ptr addrspace(2) %p.133, i64 0, i32 3
  %e.sroa.6.0.copyload = load i8, ptr addrspace(2) %e.sroa.6.0..sroa_idx, align 1, !tbaa.struct !42
  %add = add nuw nsw i32 %i.030, 2
  %mul = mul i32 %e.sroa.0.0.copyload, %add
  %conv = zext i16 %e.sroa.4.0.copyload to i32
  %add3 = add i32 %mul, %x.032
  %add4 = add i32 %add3, %conv
  %conv5 = zext i8 %e.sroa.5.0.copyload to i32
  %add6 = add nuw nsw i32 %i.030, 5
  %mul7 = mul nuw nsw i32 %add6, %conv5
  %conv8 = zext i8 %e.sroa.6.0.copyload to i32
  %add9 = add i32 %y.031, %conv8
  %add10 = add i32 %add9, %mul7
  %inc = add nuw nsw i32 %i.030, 1
  %exitcond.not = icmp eq i32 %inc, 3
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !43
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
!14 = !{ptr @q05, !15, !16}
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
!28 = distinct !{!28, !"air-alias-scopes(q05)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!30}
!33 = !{!31, !27}
!34 = !{!31}
!35 = !{!30, !27}
!36 = !{i64 0, i64 4, !22, i64 4, i64 2, !37, i64 6, i64 1, !39, i64 7, i64 1, !39}
!37 = !{!38, !38, i64 0}
!38 = !{!"short", !24, i64 0}
!39 = !{!24, !24, i64 0}
!40 = !{i64 0, i64 2, !37, i64 2, i64 1, !39, i64 3, i64 1, !39}
!41 = !{i64 0, i64 1, !39, i64 1, i64 1, !39}
!42 = !{i64 0, i64 1, !39}
!43 = distinct !{!43, !44}
!44 = !{!"llvm.loop.mustprogress"}

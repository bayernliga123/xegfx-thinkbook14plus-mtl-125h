; ModuleID = 'nvmtl-air'
source_filename = "q02"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZL2HB = internal unnamed_addr addrspace(2) constant [7 x i16] [i16 2003, i16 2011, i16 2017, i16 2027, i16 2029, i16 2039, i16 2053], align 2
@_ZL2HC = internal unnamed_addr addrspace(2) constant [13 x i16] [i16 3001, i16 3011, i16 3019, i16 3023, i16 3037, i16 3041, i16 3049, i16 3061, i16 3067, i16 3079, i16 3083, i16 3089, i16 3109], align 2
@_ZL2HA = internal unnamed_addr addrspace(2) constant [10 x i16] [i16 1009, i16 1013, i16 1019, i16 1021, i16 1031, i16 1033, i16 1039, i16 1049, i16 1051, i16 1061], align 2

; Function Attrs: mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite)
define void @q02(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  switch i32 %0, label %if.end8 [
    i32 2, label %if.then5
    i32 1, label %if.then2
  ]

if.then2:                                         ; preds = %entry
  br label %if.end8

if.then5:                                         ; preds = %entry
  br label %if.end8

if.end8:                                          ; preds = %if.then5, %if.then2, %entry
  %p.0 = phi ptr addrspace(2) [ @_ZL2HB, %if.then2 ], [ @_ZL2HC, %if.then5 ], [ @_ZL2HA, %entry ]
  %idx.ext = zext i32 %0 to i64
  %add.ptr = getelementptr inbounds i16, ptr addrspace(2) %p.0, i64 %idx.ext
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %add13 = add i32 %0, 10
  %idxprom = zext i32 %add13 to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %1 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !33, !alias.scope !34, !noalias !35
  %conv14 = zext i8 %1 to i32
  %add15 = add i32 %add, %conv14
  store i32 %add15, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !36, !noalias !37
  %arrayidx18 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idx.ext
  %2 = load i32, ptr addrspace(1) %arrayidx18, align 4, !tbaa !22, !alias.scope !38, !noalias !39
  %xor = xor i32 %2, %add11
  %arrayidx19 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %xor, ptr addrspace(1) %arrayidx19, align 4, !tbaa !22, !alias.scope !36, !noalias !37
  ret void

for.body:                                         ; preds = %for.body, %if.end8
  %p.141 = phi ptr addrspace(2) [ %add.ptr, %if.end8 ], [ %add.ptr12, %for.body ]
  %i.040 = phi i32 [ 0, %if.end8 ], [ %add10, %for.body ]
  %y.039 = phi i32 [ 0, %if.end8 ], [ %add11, %for.body ]
  %x.038 = phi i32 [ 0, %if.end8 ], [ %add, %for.body ]
  %3 = load i16, ptr addrspace(2) %p.141, align 2, !tbaa !40
  %conv = zext i16 %3 to i32
  %add = add i32 %x.038, %conv
  %add10 = add nuw nsw i32 %i.040, 1
  %mul = mul nuw nsw i32 %add10, %conv
  %add11 = add i32 %mul, %y.039
  %add.ptr12 = getelementptr inbounds i16, ptr addrspace(2) %p.141, i64 2
  %exitcond.not = icmp eq i32 %add10, 3
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !42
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
!14 = !{ptr @q02, !15, !16}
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
!28 = distinct !{!28, !"air-alias-scopes(q02)"}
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
!40 = !{!41, !41, i64 0}
!41 = !{!"short", !24, i64 0}
!42 = distinct !{!42, !43}
!43 = !{!"llvm.loop.mustprogress"}

; ModuleID = 'nvmtl-air'
source_filename = "q02"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nounwind willreturn
define void @q02(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %add.ptr = getelementptr inbounds i8, ptr addrspace(1) %s, i64 4
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %mul = mul i32 %0, 10
  %add = add i32 %mul, 50
  %__s.i = bitcast ptr addrspace(1) %s to ptr addrspace(1)
  tail call void @air.atomic.global.store.i32(ptr addrspace(1) nocapture %__s.i, i32 %add, i32 0, i32 2, i1 true) #2
  %1 = tail call i32 @air.atomic.global.min.u.i32(ptr addrspace(1) nocapture %__s.i, i32 80, i32 0, i32 2, i1 true) #2
  %2 = tail call i32 @air.atomic.global.max.u.i32(ptr addrspace(1) nocapture %__s.i, i32 65, i32 0, i32 2, i1 true) #2
  %3 = tail call i32 @air.atomic.global.load.i32(ptr addrspace(1) nocapture %__s.i, i32 0, i32 2, i1 true) #2
  %mul3 = mul nsw i32 %0, 5
  %add4 = add nsw i32 %mul3, -20
  %__s.i40 = bitcast ptr addrspace(1) %add.ptr to ptr addrspace(1)
  tail call void @air.atomic.global.store.i32(ptr addrspace(1) nocapture %__s.i40, i32 %add4, i32 0, i32 2, i1 true) #2
  %4 = tail call i32 @air.atomic.global.min.s.i32(ptr addrspace(1) nocapture %__s.i40, i32 -12, i32 0, i32 2, i1 true) #2
  %5 = tail call i32 @air.atomic.global.max.s.i32(ptr addrspace(1) nocapture %__s.i40, i32 -18, i32 0, i32 2, i1 true) #2
  %6 = tail call i32 @air.atomic.global.load.i32(ptr addrspace(1) nocapture %__s.i40, i32 0, i32 2, i1 true) #2
  %mul8 = mul i32 %1, 10000
  %mul9 = mul i32 %2, 100
  %add10 = add i32 %mul9, %mul8
  %add11 = add i32 %add10, %3
  store i32 %add11, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !32, !noalias !33
  %7 = mul i32 %4, 10000
  %8 = mul i32 %5, 100
  %mul15 = add i32 %7, 1010100
  %add17 = add i32 %mul15, %8
  %add18 = add i32 %add17, %6
  %arrayidx19 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add18, ptr addrspace(1) %arrayidx19, align 4, !tbaa !22, !alias.scope !32, !noalias !33
  ret void
}

; Function Attrs: mustprogress nounwind willreturn
declare i32 @air.atomic.global.load.i32(ptr addrspace(1) nocapture, i32, i32, i1) local_unnamed_addr #1

; Function Attrs: mustprogress nounwind willreturn
declare i32 @air.atomic.global.max.s.i32(ptr addrspace(1) nocapture, i32, i32, i32, i1) local_unnamed_addr #1

; Function Attrs: mustprogress nounwind willreturn
declare i32 @air.atomic.global.min.s.i32(ptr addrspace(1) nocapture, i32, i32, i32, i1) local_unnamed_addr #1

; Function Attrs: mustprogress nounwind willreturn
declare void @air.atomic.global.store.i32(ptr addrspace(1) nocapture, i32, i32, i32, i1) local_unnamed_addr #1

; Function Attrs: mustprogress nounwind willreturn
declare i32 @air.atomic.global.max.u.i32(ptr addrspace(1) nocapture, i32, i32, i32, i1) local_unnamed_addr #1

; Function Attrs: mustprogress nounwind willreturn
declare i32 @air.atomic.global.min.u.i32(ptr addrspace(1) nocapture, i32, i32, i32, i1) local_unnamed_addr #1

attributes #0 = { mustprogress nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nounwind willreturn }
attributes #2 = { nounwind willreturn }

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
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a", !"air.arg_unused"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q02)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(2)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(4)"}
!32 = !{!30}
!33 = !{!27, !31}

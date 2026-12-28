; ModuleID = 'nvmtl-air'
source_filename = "fill8"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: write)
define void @fill8(ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %s, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %idx.ext = zext i32 %i to i64
  %add.ptr2 = getelementptr inbounds i32, ptr addrspace(2) %s, i64 %idx.ext
  %b.sroa.0.2..sroa_cast = bitcast ptr addrspace(2) %add.ptr2 to ptr addrspace(2)
  %b.sroa.4.0.b.sroa.4.2..sroa_raw_idx.sroa_idx = getelementptr inbounds i8, ptr addrspace(2) %b.sroa.0.2..sroa_cast, i64 1
  %b.sroa.4.0.b.sroa.4.2..sroa_raw_idx.sroa_cast = bitcast ptr addrspace(2) %b.sroa.4.0.b.sroa.4.2..sroa_raw_idx.sroa_idx to ptr addrspace(2)
  %b.sroa.4.0.copyload = load i24, ptr addrspace(2) %b.sroa.4.0.b.sroa.4.2..sroa_raw_idx.sroa_cast, align 1, !alias.scope !20, !noalias !23
  %b.sroa.4.0.insert.ext = zext i24 %b.sroa.4.0.copyload to i32
  %b.sroa.4.0.insert.insert = or i32 %b.sroa.4.0.insert.ext, 889192448
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idx.ext
  store i32 %b.sroa.4.0.insert.insert, ptr addrspace(1) %arrayidx, align 4, !tbaa !25, !alias.scope !23, !noalias !20
  ret void
}

attributes #0 = { mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: write) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }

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
!14 = !{ptr @fill8, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"s"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!19 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!20 = !{!21}
!21 = distinct !{!21, !22, !"air-alias-scope-arg(0)"}
!22 = distinct !{!22, !"air-alias-scopes(fill8)"}
!23 = !{!24}
!24 = distinct !{!24, !22, !"air-alias-scope-arg(1)"}
!25 = !{!26, !26, i64 0}
!26 = !{!"int", !27, i64 0}
!27 = !{!"omnipotent char", !28, i64 0}
!28 = !{!"Simple C++ TBAA"}

; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.Args = type { %"struct.metal::texture2d", %"struct.metal::texture2d" }
%"struct.metal::texture2d" = type { ptr addrspace(1) }

; Function Attrs: mustprogress nofree nounwind willreturn
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %r, ptr addrspace(2) nocapture noundef readonly align 8 dereferenceable(16) "air-buffer-no-alias" %a) local_unnamed_addr #0 {
entry:
  %agg.tmp.sroa.0.0..sroa_idx = getelementptr inbounds %struct.Args, ptr addrspace(2) %a, i64 0, i32 0, i32 0
  %agg.tmp.sroa.0.0.copyload = load ptr addrspace(1), ptr addrspace(2) %agg.tmp.sroa.0.0..sroa_idx, align 8, !alias.scope !22, !noalias !25
  %0 = tail call i1 @air.is_null_texture_2d(ptr addrspace(1) nocapture readonly %agg.tmp.sroa.0.0.copyload) #2
  %cond = select i1 %0, i32 3, i32 5
  store i32 %cond, ptr addrspace(1) %r, align 4, !tbaa !27, !alias.scope !25, !noalias !22
  %agg.tmp1.sroa.0.0..sroa_idx = getelementptr inbounds %struct.Args, ptr addrspace(2) %a, i64 0, i32 1, i32 0
  %agg.tmp1.sroa.0.0.copyload = load ptr addrspace(1), ptr addrspace(2) %agg.tmp1.sroa.0.0..sroa_idx, align 8, !alias.scope !22, !noalias !25
  %1 = tail call i1 @air.is_null_texture_2d(ptr addrspace(1) nocapture readonly %agg.tmp1.sroa.0.0.copyload) #2
  %cond3 = select i1 %1, i32 3, i32 5
  %arrayidx4 = getelementptr inbounds i32, ptr addrspace(1) %r, i64 1
  store i32 %cond3, ptr addrspace(1) %arrayidx4, align 4, !tbaa !27, !alias.scope !25, !noalias !22
  ret void
}

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare i1 @air.is_null_texture_2d(ptr addrspace(1) nocapture readonly) local_unnamed_addr #1

attributes #0 = { mustprogress nofree nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #2 = { nounwind willreturn memory(argmem: read) }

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
!14 = !{ptr @k, !15, !16}
!15 = !{}
!16 = !{!17, !18}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"r"}
!18 = !{i32 1, !"air.indirect_buffer", !"air.buffer_size", i32 16, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !19, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"Args", !"air.arg_name", !"a"}
!19 = !{i32 0, i32 8, i32 0, !"texture2d<float, sample>", !"empty", !"air.indirect_argument", !20, i32 8, i32 8, i32 0, !"texture2d<float, sample>", !"live", !"air.indirect_argument", !21}
!20 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"empty"}
!21 = !{i32 1, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"live"}
!22 = !{!23}
!23 = distinct !{!23, !24, !"air-alias-scope-arg(1)"}
!24 = distinct !{!24, !"air-alias-scopes(k)"}
!25 = !{!26}
!26 = distinct !{!26, !24, !"air-alias-scope-arg(0)"}
!27 = !{!28, !28, i64 0}
!28 = !{!"int", !29, i64 0}
!29 = !{!"omnipotent char", !30, i64 0}
!30 = !{!"Simple C++ TBAA"}

; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%"struct.metal::sampler" = type { ptr addrspace(2) }
%"struct.metal::texture2d" = type { ptr addrspace(1) }

; Function Attrs: convergent mustprogress nofree nounwind willreturn
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %r, ptr nocapture readonly byval([3 x ptr addrspace(1)]) %t, ptr nocapture readonly byval([2 x ptr addrspace(2)]) %s, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %rem = urem i32 %i, 3
  %conv = zext i32 %rem to i64
  %__elems.i = bitcast ptr %t to ptr
  %div = udiv i32 %i, 3
  %conv3 = zext i32 %div to i64
  %__elems.i9 = bitcast ptr %s to ptr
  %agg.tmp.sroa.0.0..sroa_idx = getelementptr inbounds [2 x %"struct.metal::sampler"], ptr %__elems.i9, i64 0, i64 %conv3, i32 0
  %agg.tmp.sroa.0.0.copyload = load ptr addrspace(2), ptr %agg.tmp.sroa.0.0..sroa_idx, align 8, !tbaa.struct !21, !alias.scope !26, !noalias !29
  %t.i = getelementptr inbounds [3 x %"struct.metal::texture2d"], ptr %__elems.i, i64 0, i64 %conv, i32 0
  %0 = load ptr addrspace(1), ptr %t.i, align 8, !tbaa !32, !alias.scope !35, !noalias !36
  %1 = tail call { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) nocapture readonly %0, ptr addrspace(2) nocapture readonly %agg.tmp.sroa.0.0.copyload, <2 x float> <float 1.375000e+00, float 5.000000e-01>, i1 true, <2 x i32> zeroinitializer, i1 true, float 0.000000e+00, float 0.000000e+00, i32 0) #2
  %2 = extractvalue { <4 x float>, i8 } %1, 0
  %3 = extractelement <4 x float> %2, i64 0
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds float, ptr addrspace(1) %r, i64 %idxprom
  store float %3, ptr addrspace(1) %arrayidx, align 4, !tbaa !37, !alias.scope !39, !noalias !40
  ret void
}

; Function Attrs: convergent mustprogress nofree nounwind willreturn memory(argmem: read)
declare { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) nocapture readonly, ptr addrspace(2) nocapture readonly, <2 x float>, i1, <2 x i32>, i1, float, float, i32) local_unnamed_addr #1

attributes #0 = { convergent mustprogress nofree nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { convergent mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #2 = { convergent nounwind willreturn memory(argmem: read) }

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
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"r"}
!18 = !{i32 1, !"air.texture", !"air.location_index", i32 4, i32 3, !"air.sample", !"air.arg_type_name", !"array<texture2d<float, sample>, 3>", !"air.arg_name", !"t"}
!19 = !{i32 2, !"air.sampler", !"air.location_index", i32 1, i32 2, !"air.arg_type_name", !"array<sampler, 2>", !"air.arg_name", !"s"}
!20 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!21 = !{i64 0, i64 8, !22}
!22 = !{!23, !23, i64 0}
!23 = !{!"__metal_sampler_t", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-samplers"}
!28 = distinct !{!28, !"air-alias-scopes(k)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-textures"}
!32 = !{!33, !34, i64 0}
!33 = !{!"_ZTSN5metal9texture2dIfLNS_6accessE0ELNS_16memory_coherenceE0EvEE", !34, i64 0}
!34 = !{!"__metal_texture_2d_t", !24, i64 0}
!35 = !{!31}
!36 = !{!30, !27}
!37 = !{!38, !38, i64 0}
!38 = !{!"float", !24, i64 0}
!39 = !{!30}
!40 = !{!31, !27}

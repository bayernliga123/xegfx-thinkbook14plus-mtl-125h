; ModuleID = 'nvmtl-air'
source_filename = "sampleConst"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.S2 = type <{ %"struct.metal::texture2d", %"struct.metal::sampler", i32, [4 x i8] }>
%"struct.metal::texture2d" = type { ptr addrspace(1) }
%"struct.metal::sampler" = type { ptr addrspace(2) }

; Function Attrs: convergent mustprogress nofree nounwind willreturn
define void @sampleConst(ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %args, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, <2 x i32> noundef %p) local_unnamed_addr #0 {
entry:
  %agg.tmp.sroa.0.0..sroa_idx = getelementptr inbounds %struct.S2, ptr addrspace(2) %args, i64 1, i32 1, i32 0
  %agg.tmp.sroa.0.0.copyload = load ptr addrspace(2), ptr addrspace(2) %agg.tmp.sroa.0.0..sroa_idx, align 8, !tbaa.struct !24, !alias.scope !29, !noalias !32
  %0 = tail call fast <2 x float> @air.convert.f.v2f32.u.v2i32(<2 x i32> %p) #3
  %add = fadd fast <2 x float> %0, splat (float 5.000000e-01)
  %div = fmul fast <2 x float> %add, splat (float 1.250000e-01)
  %t.i = getelementptr inbounds %struct.S2, ptr addrspace(2) %args, i64 1, i32 0, i32 0
  %1 = load ptr addrspace(1), ptr addrspace(2) %t.i, align 8, !tbaa !34, !alias.scope !29, !noalias !32
  %2 = tail call { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) nocapture readonly %1, ptr addrspace(2) nocapture readonly %agg.tmp.sroa.0.0.copyload, <2 x float> %div, i1 true, <2 x i32> zeroinitializer, i1 true, float 0.000000e+00, float 0.000000e+00, i32 0) #4
  %3 = extractvalue { <4 x float>, i8 } %2, 0
  %tag = getelementptr inbounds %struct.S2, ptr addrspace(2) %args, i64 1, i32 2
  %4 = load i32, ptr addrspace(2) %tag, align 8, !tbaa !37, !alias.scope !29, !noalias !32
  %5 = tail call fast float @air.convert.f.f32.u.i32(i32 %4) #3
  %splat.splatinsert = insertelement <4 x float> poison, float %5, i64 0
  %splat.splat = shufflevector <4 x float> %splat.splatinsert, <4 x float> poison, <4 x i32> zeroinitializer
  %add4 = fadd fast <4 x float> %splat.splat, %3
  %6 = extractelement <2 x i32> %p, i64 1
  %mul = shl i32 %6, 3
  %7 = extractelement <2 x i32> %p, i64 0
  %add5 = add i32 %mul, %7
  %idxprom = zext i32 %add5 to i64
  %arrayidx6 = getelementptr inbounds <4 x float>, ptr addrspace(1) %o, i64 %idxprom
  store <4 x float> %add4, ptr addrspace(1) %arrayidx6, align 16, !tbaa !41, !alias.scope !32, !noalias !29
  ret void
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare float @air.convert.f.f32.u.i32(i32) local_unnamed_addr #1

; Function Attrs: convergent mustprogress nofree nounwind willreturn memory(argmem: read)
declare { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) nocapture readonly, ptr addrspace(2) nocapture readonly, <2 x float>, i1, <2 x i32>, i1, float, float, i32) local_unnamed_addr #2

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare <2 x float> @air.convert.f.v2f32.u.v2i32(<2 x i32>) local_unnamed_addr #1

attributes #0 = { convergent mustprogress nofree nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #2 = { convergent mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #3 = { nounwind willreturn memory(none) }
attributes #4 = { convergent nounwind willreturn memory(argmem: read) }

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
!14 = !{ptr @sampleConst, !15, !16}
!15 = !{}
!16 = !{!17, !22, !23}
!17 = !{i32 0, !"air.indirect_buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !18, !"air.arg_type_size", i32 24, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"S2", !"air.arg_name", !"args"}
!18 = !{i32 0, i32 8, i32 0, !"texture2d<float, sample>", !"tex", !"air.indirect_argument", !19, i32 8, i32 8, i32 0, !"sampler", !"smp", !"air.indirect_argument", !20, i32 16, i32 4, i32 0, !"uint", !"tag", !"air.indirect_argument", !21}
!19 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"tex"}
!20 = !{i32 1, !"air.sampler", !"air.location_index", i32 1, i32 1, !"air.arg_type_name", !"sampler", !"air.arg_name", !"smp"}
!21 = !{i32 2, !"air.indirect_constant", !"air.location_index", i32 2, i32 1, !"air.arg_type_name", !"uint", !"air.arg_name", !"tag"}
!22 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"float4", !"air.arg_name", !"o"}
!23 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint2", !"air.arg_name", !"p"}
!24 = !{i64 0, i64 8, !25}
!25 = !{!26, !26, i64 0}
!26 = !{!"__metal_sampler_t", !27, i64 0}
!27 = !{!"omnipotent char", !28, i64 0}
!28 = !{!"Simple C++ TBAA"}
!29 = !{!30}
!30 = distinct !{!30, !31, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !"air-alias-scopes(sampleConst)"}
!32 = !{!33}
!33 = distinct !{!33, !31, !"air-alias-scope-arg(1)"}
!34 = !{!35, !36, i64 0}
!35 = !{!"_ZTSN5metal9texture2dIfLNS_6accessE0ELNS_16memory_coherenceE0EvEE", !36, i64 0}
!36 = !{!"__metal_texture_2d_t", !27, i64 0}
!37 = !{!38, !40, i64 16}
!38 = !{!"_ZTS2S2", !35, i64 0, !39, i64 8, !40, i64 16}
!39 = !{!"_ZTSN5metal7samplerE", !26, i64 0}
!40 = !{!"int", !27, i64 0}
!41 = !{!27, !27, i64 0}

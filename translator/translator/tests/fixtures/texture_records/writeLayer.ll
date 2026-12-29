; ModuleID = 'nvmtl-air'
source_filename = "writeLayer"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.WA = type { %"struct.metal::texture2d_array" }
%"struct.metal::texture2d_array" = type { ptr addrspace(1) }

; Function Attrs: mustprogress nounwind willreturn
define void @writeLayer(ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %args, <3 x i32> noundef %p) local_unnamed_addr #0 {
entry:
  %0 = extractelement <3 x i32> %p, i64 0
  %1 = tail call fast float @air.convert.f.f32.u.i32(i32 %0) #3
  %2 = extractelement <3 x i32> %p, i64 1
  %3 = tail call fast float @air.convert.f.f32.u.i32(i32 %2) #3
  %4 = extractelement <3 x i32> %p, i64 2
  %5 = tail call fast float @air.convert.f.f32.u.i32(i32 %4) #3
  %6 = insertelement <4 x float> <float poison, float poison, float poison, float 1.000000e+00>, float %1, i64 0
  %7 = insertelement <4 x float> %6, float %3, i64 1
  %vecinit3 = insertelement <4 x float> %7, float %5, i64 2
  %div = fmul fast <4 x float> %vecinit3, splat (float 0x3F70101020000000)
  %8 = shufflevector <3 x i32> %p, <3 x i32> poison, <2 x i32> <i32 0, i32 1>
  %t.i = getelementptr inbounds %struct.WA, ptr addrspace(2) %args, i64 1, i32 0, i32 0
  %9 = load ptr addrspace(1), ptr addrspace(2) %t.i, align 8, !tbaa !21, !alias.scope !26
  tail call void @air.write_texture_2d_array.v4f32(ptr addrspace(1) nocapture %9, <2 x i32> %8, i32 %4, <4 x float> %div, i32 0, i32 2) #4
  ret void
}

; Function Attrs: mustprogress nounwind willreturn memory(argmem: readwrite)
declare void @air.write_texture_2d_array.v4f32(ptr addrspace(1) nocapture, <2 x i32>, i32, <4 x float>, i32, i32) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare float @air.convert.f.f32.u.i32(i32) local_unnamed_addr #2

attributes #0 = { mustprogress nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nounwind willreturn memory(argmem: readwrite) }
attributes #2 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #3 = { nounwind willreturn memory(none) }
attributes #4 = { nounwind willreturn memory(argmem: readwrite) }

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
!14 = !{ptr @writeLayer, !15, !16}
!15 = !{}
!16 = !{!17, !20}
!17 = !{i32 0, !"air.indirect_buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !18, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"WA", !"air.arg_name", !"args"}
!18 = !{i32 0, i32 8, i32 0, !"texture2d_array<float, write>", !"tex", !"air.indirect_argument", !19}
!19 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.write", !"air.arg_type_name", !"texture2d_array<float, write>", !"air.arg_name", !"tex"}
!20 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint3", !"air.arg_name", !"p"}
!21 = !{!22, !23, i64 0}
!22 = !{!"_ZTSN5metal15texture2d_arrayIfLNS_6accessE2ELNS_16memory_coherenceE0EvEE", !23, i64 0}
!23 = !{!"__metal_texture_2d_array_t", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(0)"}
!28 = distinct !{!28, !"air-alias-scopes(writeLayer)"}

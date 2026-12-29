; ModuleID = 'nvmtl-air'
source_filename = "writeUniform"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.W2 = type { %"struct.metal::texture2d" }
%"struct.metal::texture2d" = type { ptr addrspace(1) }

; Function Attrs: mustprogress nounwind willreturn
define void @writeUniform(ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %args, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %k, <2 x i32> noundef %p) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %k, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %idxprom = zext i32 %0 to i64
  %1 = extractelement <2 x i32> %p, i64 0
  %2 = tail call fast float @air.convert.f.f32.u.i32(i32 %1) #3
  %3 = extractelement <2 x i32> %p, i64 1
  %4 = tail call fast float @air.convert.f.f32.u.i32(i32 %3) #3
  %5 = insertelement <4 x float> <float poison, float poison, float 0.000000e+00, float 1.000000e+00>, float %2, i64 0
  %vecinit3 = insertelement <4 x float> %5, float %4, i64 1
  %div = fmul fast <4 x float> %vecinit3, splat (float 0x3F70101020000000)
  %t.i = getelementptr inbounds %struct.W2, ptr addrspace(2) %args, i64 %idxprom, i32 0, i32 0
  %6 = load ptr addrspace(1), ptr addrspace(2) %t.i, align 8, !tbaa !31, !alias.scope !29, !noalias !26
  tail call void @air.write_texture_2d.v4f32(ptr addrspace(1) nocapture %6, <2 x i32> %p, <4 x float> %div, i32 0, i32 2) #4
  ret void
}

; Function Attrs: mustprogress nounwind willreturn memory(argmem: readwrite)
declare void @air.write_texture_2d.v4f32(ptr addrspace(1) nocapture, <2 x i32>, <4 x float>, i32, i32) local_unnamed_addr #1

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
!14 = !{ptr @writeUniform, !15, !16}
!15 = !{}
!16 = !{!17, !20, !21}
!17 = !{i32 0, !"air.indirect_buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !18, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"W2", !"air.arg_name", !"args"}
!18 = !{i32 0, i32 8, i32 0, !"texture2d<float, write>", !"tex", !"air.indirect_argument", !19}
!19 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.write", !"air.arg_type_name", !"texture2d<float, write>", !"air.arg_name", !"tex"}
!20 = !{i32 1, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"k"}
!21 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint2", !"air.arg_name", !"p"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(1)"}
!28 = distinct !{!28, !"air-alias-scopes(writeUniform)"}
!29 = !{!30}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = !{!32, !33, i64 0}
!32 = !{!"_ZTSN5metal9texture2dIfLNS_6accessE2ELNS_16memory_coherenceE0EvEE", !33, i64 0}
!33 = !{!"__metal_texture_2d_t", !24, i64 0}

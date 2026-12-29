; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%"struct.metal::texture2d" = type { ptr addrspace(1) }

; Function Attrs: mustprogress nounwind willreturn
define void @k(ptr nocapture readonly byval([4 x ptr addrspace(1)]) %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, <2 x i32> noundef %p) local_unnamed_addr #0 {
entry:
  %0 = extractelement <2 x i32> %p, i64 0
  %1 = extractelement <2 x i32> %p, i64 1
  %add = add i32 %0, %1
  %and = and i32 %add, 3
  %conv = zext i32 %and to i64
  %__elems.i = bitcast ptr %b to ptr
  %t.i = getelementptr inbounds [4 x %"struct.metal::texture2d"], ptr %__elems.i, i64 0, i64 %conv, i32 0
  %2 = load ptr addrspace(1), ptr %t.i, align 8, !tbaa !20, !alias.scope !25, !noalias !28
  %3 = tail call <4 x i32> @air.atomic_fetch_add_explicit_texture_2d.u.v4i32(ptr addrspace(1) nocapture %2, <2 x i32> %p, <2 x i32> zeroinitializer, <4 x i32> splat (i32 1000), i32 0, i32 3) #2
  %4 = extractelement <4 x i32> %3, i64 0
  %mul = shl i32 %1, 4
  %add3 = add i32 %mul, %0
  %idxprom = zext i32 %add3 to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom
  store i32 %4, ptr addrspace(1) %arrayidx, align 4, !tbaa !30, !alias.scope !28, !noalias !25
  ret void
}

; Function Attrs: mustprogress nounwind willreturn
declare <4 x i32> @air.atomic_fetch_add_explicit_texture_2d.u.v4i32(ptr addrspace(1) nocapture, <2 x i32>, <2 x i32>, <4 x i32>, i32, i32) local_unnamed_addr #1

attributes #0 = { mustprogress nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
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
!14 = !{ptr @k, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19}
!17 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 4, !"air.read_write", !"air.arg_type_name", !"array<texture2d<uint, read_write>, 4>", !"air.arg_name", !"b"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!19 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint2", !"air.arg_name", !"p"}
!20 = !{!21, !22, i64 0}
!21 = !{!"_ZTSN5metal9texture2dIjLNS_6accessE3ELNS_16memory_coherenceE0EvEE", !22, i64 0}
!22 = !{!"__metal_texture_2d_t", !23, i64 0}
!23 = !{!"omnipotent char", !24, i64 0}
!24 = !{!"Simple C++ TBAA"}
!25 = !{!26}
!26 = distinct !{!26, !27, !"air-alias-scope-textures"}
!27 = distinct !{!27, !"air-alias-scopes(k)"}
!28 = !{!29}
!29 = distinct !{!29, !27, !"air-alias-scope-arg(1)"}
!30 = !{!31, !31, i64 0}
!31 = !{!"int", !23, i64 0}

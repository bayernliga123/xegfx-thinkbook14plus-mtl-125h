; ModuleID = 'nvmtl-air'
source_filename = "buffer_array"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%"struct.metal::texture_buffer" = type { ptr addrspace(1) }

; Function Attrs: mustprogress nofree nounwind willreturn
define void @buffer_array(ptr nocapture readonly byval([3 x ptr addrspace(1)]) %t, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %out, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %pick, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %rem = urem i32 %i, 3
  %conv = zext i32 %rem to i64
  %__elems.i14 = bitcast ptr %t to ptr
  %t.i = getelementptr inbounds [3 x %"struct.metal::texture_buffer"], ptr %__elems.i14, i64 0, i64 %conv, i32 0
  %0 = load ptr addrspace(1), ptr %t.i, align 8, !tbaa !21, !alias.scope !26, !noalias !29
  %1 = tail call ptr addrspace(2) @air.get_read_sampler() #4
  %2 = tail call { <4 x float>, i8 } @air.read_texture_buffer_1d.v4f32(ptr addrspace(1) nocapture readonly %0, ptr addrspace(2) %1, i32 %i, i32 1) #5
  %3 = extractvalue { <4 x float>, i8 } %2, 0
  %mul = shl i32 %i, 1
  %idxprom = zext i32 %mul to i64
  %arrayidx = getelementptr inbounds <4 x float>, ptr addrspace(1) %out, i64 %idxprom
  store <4 x float> %3, ptr addrspace(1) %arrayidx, align 16, !tbaa !32, !alias.scope !33, !noalias !34
  %4 = load i32, ptr addrspace(2) %pick, align 4, !tbaa !35, !alias.scope !37, !noalias !38
  %conv4 = zext i32 %4 to i64
  %t.i16 = getelementptr inbounds [3 x %"struct.metal::texture_buffer"], ptr %__elems.i14, i64 0, i64 %conv4, i32 0
  %5 = load ptr addrspace(1), ptr %t.i16, align 8, !tbaa !21, !alias.scope !26, !noalias !29
  %6 = tail call i32 @air.get_width_texture_buffer_1d(ptr addrspace(1) nocapture readonly %5) #5
  %7 = tail call fast float @air.convert.f.f32.u.i32(i32 %6) #6
  %splat.splatinsert = insertelement <4 x float> poison, float %7, i64 0
  %splat.splat = shufflevector <4 x float> %splat.splatinsert, <4 x float> poison, <4 x i32> zeroinitializer
  %add = or i32 %mul, 1
  %idxprom8 = zext i32 %add to i64
  %arrayidx9 = getelementptr inbounds <4 x float>, ptr addrspace(1) %out, i64 %idxprom8
  store <4 x float> %splat.splat, ptr addrspace(1) %arrayidx9, align 16, !tbaa !32, !alias.scope !33, !noalias !34
  ret void
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare float @air.convert.f.f32.u.i32(i32) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare i32 @air.get_width_texture_buffer_1d(ptr addrspace(1) nocapture readonly) local_unnamed_addr #2

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare { <4 x float>, i8 } @air.read_texture_buffer_1d.v4f32(ptr addrspace(1) nocapture readonly, ptr addrspace(2), i32, i32) local_unnamed_addr #2

; Function Attrs: mustprogress nofree nounwind willreturn memory(inaccessiblemem: read)
declare ptr addrspace(2) @air.get_read_sampler() local_unnamed_addr #3

attributes #0 = { mustprogress nofree nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #2 = { mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #3 = { mustprogress nofree nounwind willreturn memory(inaccessiblemem: read) }
attributes #4 = { nounwind willreturn memory(inaccessiblemem: read) }
attributes #5 = { nounwind willreturn memory(argmem: read) }
attributes #6 = { nounwind willreturn memory(none) }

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
!14 = !{ptr @buffer_array, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.texture", !"air.location_index", i32 2, i32 3, !"air.read", !"air.arg_type_name", !"array<texture_buffer<float, read>, 3>", !"air.arg_name", !"t"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"float4", !"air.arg_name", !"out"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"pick"}
!20 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!21 = !{!22, !23, i64 0}
!22 = !{!"_ZTSN5metal14texture_bufferIfLNS_6accessE1ELNS_16memory_coherenceE0EvEE", !23, i64 0}
!23 = !{!"__metal_texture_buffer_1d_t", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-textures"}
!28 = distinct !{!28, !"air-alias-scopes(buffer_array)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!24, !24, i64 0}
!33 = !{!30}
!34 = !{!27, !31}
!35 = !{!36, !36, i64 0}
!36 = !{!"int", !24, i64 0}
!37 = !{!31}
!38 = !{!27, !30}

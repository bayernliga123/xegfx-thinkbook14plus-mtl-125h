; ModuleID = 'nvmtl-air'
source_filename = "readConst"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.W2 = type { %"struct.metal::texture2d" }
%"struct.metal::texture2d" = type { ptr addrspace(1) }

; Function Attrs: mustprogress nofree nounwind willreturn
define void @readConst(ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %args, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, <2 x i32> noundef %p) local_unnamed_addr #0 {
entry:
  %t.i = getelementptr inbounds %struct.W2, ptr addrspace(2) %args, i64 1, i32 0, i32 0
  %0 = load ptr addrspace(1), ptr addrspace(2) %t.i, align 8, !tbaa !22, !alias.scope !27, !noalias !30
  %1 = tail call ptr addrspace(2) @air.get_read_sampler() #3
  %2 = tail call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly %0, ptr addrspace(2) %1, <2 x i32> %p, <2 x i32> zeroinitializer, i32 0, i32 1) #4
  %3 = extractvalue { <4 x i32>, i8 } %2, 0
  %4 = extractelement <4 x i32> %3, i64 0
  %5 = extractelement <2 x i32> %p, i64 1
  %mul = shl i32 %5, 3
  %6 = extractelement <2 x i32> %p, i64 0
  %add = add i32 %mul, %6
  %idxprom = zext i32 %add to i64
  %arrayidx1 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom
  store i32 %4, ptr addrspace(1) %arrayidx1, align 4, !tbaa !32, !alias.scope !30, !noalias !27
  ret void
}

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly, ptr addrspace(2), <2 x i32>, <2 x i32>, i32, i32) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nounwind willreturn memory(inaccessiblemem: read)
declare ptr addrspace(2) @air.get_read_sampler() local_unnamed_addr #2

attributes #0 = { mustprogress nofree nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #2 = { mustprogress nofree nounwind willreturn memory(inaccessiblemem: read) }
attributes #3 = { nounwind willreturn memory(inaccessiblemem: read) }
attributes #4 = { nounwind willreturn memory(argmem: read) }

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
!14 = !{ptr @readConst, !15, !16}
!15 = !{}
!16 = !{!17, !20, !21}
!17 = !{i32 0, !"air.indirect_buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !18, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"R2", !"air.arg_name", !"args"}
!18 = !{i32 0, i32 8, i32 0, !"texture2d<uint, read>", !"tex", !"air.indirect_argument", !19}
!19 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_type_name", !"texture2d<uint, read>", !"air.arg_name", !"tex"}
!20 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!21 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint2", !"air.arg_name", !"p"}
!22 = !{!23, !24, i64 0}
!23 = !{!"_ZTSN5metal9texture2dIjLNS_6accessE1ELNS_16memory_coherenceE0EvEE", !24, i64 0}
!24 = !{!"__metal_texture_2d_t", !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(0)"}
!29 = distinct !{!29, !"air-alias-scopes(readConst)"}
!30 = !{!31}
!31 = distinct !{!31, !29, !"air-alias-scope-arg(1)"}
!32 = !{!33, !33, i64 0}
!33 = !{!"int", !25, i64 0}

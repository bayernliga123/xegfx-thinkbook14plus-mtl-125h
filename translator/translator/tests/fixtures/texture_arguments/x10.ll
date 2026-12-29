; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nounwind willreturn
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %g, ptr addrspace(1) %w.coerce, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !26, !alias.scope !30, !noalias !33
  %cmp = icmp eq i32 %0, 0
  br i1 %cmp, label %cond.end, label %cond.false

cond.false:                                       ; preds = %entry
  %1 = bitcast ptr addrspace(1) %g to ptr addrspace(1)
  %2 = load i64, ptr addrspace(1) %1, align 8, !alias.scope !37, !noalias !38
  %3 = inttoptr i64 %2 to ptr addrspace(1)
  br label %cond.end

cond.end:                                         ; preds = %cond.false, %entry
  %t.sroa.0.0 = phi ptr addrspace(1) [ %3, %cond.false ], [ %w.coerce, %entry ]
  %mul = mul i32 %0, 50
  %add = add i32 %mul, %i
  %splat.splatinsert = insertelement <4 x i32> poison, i32 %add, i64 0
  %splat.splat = shufflevector <4 x i32> %splat.splatinsert, <4 x i32> poison, <4 x i32> zeroinitializer
  %and = and i32 %i, 7
  %vecinit1 = insertelement <2 x i32> undef, i32 %and, i64 0
  %shr = lshr i32 %i, 3
  %vecinit2 = insertelement <2 x i32> %vecinit1, i32 %shr, i64 1
  tail call void @air.write_texture_2d.u.v4i32(ptr addrspace(1) nocapture %t.sroa.0.0, <2 x i32> %vecinit2, <4 x i32> %splat.splat, i32 0, i32 3) #5
  tail call void @air.fence_texture_2d(ptr addrspace(1) nocapture %t.sroa.0.0) #6
  %4 = tail call ptr addrspace(2) @air.get_read_sampler() #7
  %5 = tail call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly %t.sroa.0.0, ptr addrspace(2) %4, <2 x i32> %vecinit2, <2 x i32> zeroinitializer, i32 0, i32 3) #8
  %6 = extractvalue { <4 x i32>, i8 } %5, 0
  %7 = extractelement <4 x i32> %6, i64 0
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom
  store i32 %7, ptr addrspace(1) %arrayidx, align 4, !tbaa !26, !alias.scope !39, !noalias !40
  ret void
}

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly, ptr addrspace(2), <2 x i32>, <2 x i32>, i32, i32) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nounwind willreturn memory(inaccessiblemem: read)
declare ptr addrspace(2) @air.get_read_sampler() local_unnamed_addr #2

; Function Attrs: mustprogress nounwind willreturn
declare void @air.fence_texture_2d(ptr addrspace(1) nocapture) local_unnamed_addr #3

; Function Attrs: mustprogress nounwind willreturn memory(argmem: readwrite)
declare void @air.write_texture_2d.u.v4i32(ptr addrspace(1) nocapture, <2 x i32>, <4 x i32>, i32, i32) local_unnamed_addr #4

attributes #0 = { mustprogress nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #2 = { mustprogress nofree nounwind willreturn memory(inaccessiblemem: read) }
attributes #3 = { mustprogress nounwind willreturn }
attributes #4 = { mustprogress nounwind willreturn memory(argmem: readwrite) }
attributes #5 = { nounwind willreturn memory(argmem: readwrite) }
attributes #6 = { nounwind willreturn }
attributes #7 = { nounwind willreturn memory(inaccessiblemem: read) }
attributes #8 = { nounwind willreturn memory(argmem: read) }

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
!16 = !{!17, !18, !19, !24, !25}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!18 = !{i32 1, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!19 = !{i32 2, !"air.indirect_buffer", !"air.location_index", i32 3, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.struct_type_info", !20, !"air.arg_type_size", i32 24, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"G", !"air.arg_name", !"g"}
!20 = !{i32 0, i32 8, i32 0, !"texture2d<uint, read_write>", !"a", !"air.indirect_argument", !21, i32 8, i32 8, i32 0, !"texture2d<uint, read_write>", !"b", !"air.indirect_argument", !22, i32 16, i32 8, i32 0, !"texture2d<uint, read_write>", !"d", !"air.indirect_argument", !23}
!21 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.arg_type_name", !"texture2d<uint, read_write>", !"air.arg_name", !"a"}
!22 = !{i32 1, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.arg_type_name", !"texture2d<uint, read_write>", !"air.arg_name", !"b"}
!23 = !{i32 2, !"air.texture", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.arg_type_name", !"texture2d<uint, read_write>", !"air.arg_name", !"d"}
!24 = !{i32 3, !"air.texture", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.arg_type_name", !"texture2d<uint, read_write>", !"air.arg_name", !"w"}
!25 = !{i32 4, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!26 = !{!27, !27, i64 0}
!27 = !{!"int", !28, i64 0}
!28 = !{!"omnipotent char", !29, i64 0}
!29 = !{!"Simple C++ TBAA"}
!30 = !{!31}
!31 = distinct !{!31, !32, !"air-alias-scope-arg(1)"}
!32 = distinct !{!32, !"air-alias-scopes(k)"}
!33 = !{!34, !35, !36}
!34 = distinct !{!34, !32, !"air-alias-scope-arg(0)"}
!35 = distinct !{!35, !32, !"air-alias-scope-arg(2)"}
!36 = distinct !{!36, !32, !"air-alias-scope-textures"}
!37 = !{!35}
!38 = !{!34, !31, !36}
!39 = !{!34}
!40 = !{!31, !35, !36}

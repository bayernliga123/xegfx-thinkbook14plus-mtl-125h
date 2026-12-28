; ModuleID = 'nvmtl-air'
source_filename = "absel"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.A = type { %"struct.metal::texture2d", %"struct.metal::texture2d" }
%"struct.metal::texture2d" = type { ptr addrspace(1) }

; Function Attrs: mustprogress nofree nounwind willreturn
define void @absel(ptr addrspace(2) nocapture noundef readonly align 8 dereferenceable(16) "air-buffer-no-alias" %s, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !23, !alias.scope !27, !noalias !30
  %cmp = icmp eq i32 %0, 0
  %a = getelementptr inbounds %struct.A, ptr addrspace(2) %s, i64 0, i32 0
  %b = getelementptr inbounds %struct.A, ptr addrspace(2) %s, i64 0, i32 1
  %1 = select i1 %cmp, ptr addrspace(2) %a, ptr addrspace(2) %b
  %2 = bitcast ptr addrspace(2) %1 to ptr addrspace(2)
  %3 = load i64, ptr addrspace(2) %2, align 8, !alias.scope !33, !noalias !34
  %4 = inttoptr i64 %3 to ptr addrspace(1)
  %5 = tail call i1 @air.is_null_texture_2d(ptr addrspace(1) nocapture readonly %4) #2
  %conv = zext i1 %5 to i32
  store i32 %conv, ptr addrspace(1) %o, align 4, !tbaa !23, !alias.scope !35, !noalias !36
  %6 = tail call i1 @air.is_null_texture_2d(ptr addrspace(1) nocapture readonly %4) #2
  br i1 %6, label %cond.end6, label %cond.false4

cond.false4:                                      ; preds = %entry
  %7 = tail call i32 @air.get_width_texture_2d(ptr addrspace(1) nocapture readonly %4, i32 0) #2
  br label %cond.end6

cond.end6:                                        ; preds = %cond.false4, %entry
  %cond = phi i32 [ %7, %cond.false4 ], [ 0, %entry ]
  %arrayidx7 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %cond, ptr addrspace(1) %arrayidx7, align 4, !tbaa !23, !alias.scope !35, !noalias !36
  ret void
}

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare i32 @air.get_width_texture_2d(ptr addrspace(1) nocapture readonly, i32) local_unnamed_addr #1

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
!14 = !{ptr @absel, !15, !16}
!15 = !{}
!16 = !{!17, !21, !22}
!17 = !{i32 0, !"air.indirect_buffer", !"air.buffer_size", i32 16, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !18, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"A", !"air.arg_name", !"s"}
!18 = !{i32 0, i32 8, i32 0, !"texture2d<float, sample>", !"a", !"air.indirect_argument", !19, i32 8, i32 8, i32 0, !"texture2d<float, sample>", !"b", !"air.indirect_argument", !20}
!19 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"a"}
!20 = !{i32 1, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"b"}
!21 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!22 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!23 = !{!24, !24, i64 0}
!24 = !{!"int", !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(2)"}
!29 = distinct !{!29, !"air-alias-scopes(absel)"}
!30 = !{!31, !32}
!31 = distinct !{!31, !29, !"air-alias-scope-arg(0)"}
!32 = distinct !{!32, !29, !"air-alias-scope-arg(1)"}
!33 = !{!31}
!34 = !{!32, !28}
!35 = !{!32}
!36 = !{!31, !28}

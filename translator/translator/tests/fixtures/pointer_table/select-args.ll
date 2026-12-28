; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree nosync nounwind willreturn
define void @k(ptr addrspace(1) noundef "air-buffer-no-alias" %a, ptr addrspace(1) noundef "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %t = alloca [2 x ptr addrspace(1)], align 8
  %0 = bitcast ptr %t to ptr
  call void @llvm.lifetime.start.p0(i64 16, ptr nonnull %0) #2
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %add = add i32 %1, %i
  %and = and i32 %add, 1
  %tobool.not = icmp eq i32 %and, 0
  %b.a = select i1 %tobool.not, ptr addrspace(1) %b, ptr addrspace(1) %a
  %a.b = select i1 %tobool.not, ptr addrspace(1) %a, ptr addrspace(1) %b
  %2 = getelementptr inbounds [2 x ptr addrspace(1)], ptr %t, i64 0, i64 0
  store ptr addrspace(1) %b.a, ptr %2, align 8
  %3 = getelementptr inbounds [2 x ptr addrspace(1)], ptr %t, i64 0, i64 1
  store ptr addrspace(1) %a.b, ptr %3, align 8
  %shr = lshr i32 %i, 1
  %and4 = and i32 %shr, 1
  %idxprom = zext i32 %and4 to i64
  %arrayidx5 = getelementptr inbounds [2 x ptr addrspace(1)], ptr %t, i64 0, i64 %idxprom
  %4 = load ptr addrspace(1), ptr %arrayidx5, align 8, !tbaa !33
  %idxprom6 = zext i32 %i to i64
  %arrayidx7 = getelementptr inbounds float, ptr addrspace(1) %4, i64 %idxprom6
  %5 = load float, ptr addrspace(1) %arrayidx7, align 4, !tbaa !35
  %arrayidx9 = getelementptr inbounds float, ptr addrspace(1) %o, i64 %idxprom6
  store float %5, ptr addrspace(1) %arrayidx9, align 4, !tbaa !35, !alias.scope !37, !noalias !38
  call void @llvm.lifetime.end.p0(i64 16, ptr nonnull %0) #2
  ret void
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #1

attributes #0 = { mustprogress nofree nosync nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #2 = { nounwind }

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
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"b"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(k)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(1)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(2)"}
!33 = !{!34, !34, i64 0}
!34 = !{!"any pointer", !24, i64 0}
!35 = !{!36, !36, i64 0}
!36 = !{!"float", !24, i64 0}
!37 = !{!32}
!38 = !{!30, !31, !27}

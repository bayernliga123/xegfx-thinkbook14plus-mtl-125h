; ModuleID = 'nvmtl-air'
source_filename = "m5_tg_copy"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.S = type { [24 x i32] }

@llvm.global_ctors = appending global [0 x { i32, ptr, ptr }] zeroinitializer

; Function Attrs: convergent mustprogress nounwind willreturn
define void @m5_tg_copy(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %in, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %out, ptr addrspace(3) nocapture noundef "air-buffer-no-alias" %t1, ptr addrspace(3) nocapture noundef "air-buffer-no-alias" %t2, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %and = and i32 %i, 1
  %tobool.not = icmp eq i32 %and, 0
  %idxprom = zext i32 %i to i64
  %cond.v = select i1 %tobool.not, ptr addrspace(3) %t2, ptr addrspace(3) %t1
  %cond = getelementptr inbounds %struct.S, ptr addrspace(3) %cond.v, i64 %idxprom
  %arrayidx4 = getelementptr inbounds %struct.S, ptr addrspace(1) %in, i64 %idxprom
  %0 = bitcast ptr addrspace(3) %cond to ptr addrspace(3)
  %1 = bitcast ptr addrspace(1) %arrayidx4 to ptr addrspace(1)
  tail call void @llvm.memcpy.p3.p1.i64(ptr addrspace(3) noundef align 4 dereferenceable(96) %0, ptr addrspace(1) noundef align 4 dereferenceable(96) %1, i64 96, i1 false), !tbaa.struct !23, !alias.scope !27, !noalias !32
  tail call void @air.wg.barrier(i32 2, i32 1) #3
  %arrayidx6 = getelementptr inbounds %struct.S, ptr addrspace(1) %out, i64 %idxprom
  %2 = bitcast ptr addrspace(1) %arrayidx6 to ptr addrspace(1)
  tail call void @llvm.memcpy.p1.p3.i64(ptr addrspace(1) noundef align 4 dereferenceable(96) %2, ptr addrspace(3) noundef align 4 dereferenceable(96) %0, i64 96, i1 false), !tbaa.struct !23, !alias.scope !34, !noalias !35
  ret void
}

; Function Attrs: convergent mustprogress nounwind willreturn
declare void @air.wg.barrier(i32, i32) local_unnamed_addr #1

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p1.p3.i64(ptr addrspace(1) noalias nocapture writeonly, ptr addrspace(3) noalias nocapture readonly, i64, i1 immarg) #2

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p3.p1.i64(ptr addrspace(3) noalias nocapture writeonly, ptr addrspace(1) noalias nocapture readonly, i64, i1 immarg) #2

attributes #0 = { convergent mustprogress nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { convergent mustprogress nounwind willreturn }
attributes #2 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { convergent nounwind willreturn }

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
!14 = !{ptr @m5_tg_copy, !15, !16}
!15 = !{}
!16 = !{!17, !19, !20, !21, !22}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.struct_type_info", !18, !"air.arg_type_size", i32 96, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"S", !"air.arg_name", !"in"}
!18 = !{i32 0, i32 4, i32 24, !"uint", !"v"}
!19 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.struct_type_info", !18, !"air.arg_type_size", i32 96, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"S", !"air.arg_name", !"out"}
!20 = !{i32 2, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 3, !"air.struct_type_info", !18, !"air.arg_type_size", i32 96, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"S", !"air.arg_name", !"t1"}
!21 = !{i32 3, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 3, !"air.struct_type_info", !18, !"air.arg_type_size", i32 96, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"S", !"air.arg_name", !"t2"}
!22 = !{i32 4, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!23 = !{i64 0, i64 96, !24}
!24 = !{!25, !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28, !30, !31}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(0)"}
!29 = distinct !{!29, !"air-alias-scopes(m5_tg_copy)"}
!30 = distinct !{!30, !29, !"air-alias-scope-arg(2)"}
!31 = distinct !{!31, !29, !"air-alias-scope-arg(3)"}
!32 = !{!33}
!33 = distinct !{!33, !29, !"air-alias-scope-arg(1)"}
!34 = !{!33, !30, !31}
!35 = !{!28}

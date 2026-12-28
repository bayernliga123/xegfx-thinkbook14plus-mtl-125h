; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.R = type <{ i8, i16, i64, i8 }>

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: readwrite)
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %idxprom = zext i32 %i to i64
  %r.sroa.0.0..sroa_idx = getelementptr inbounds %struct.R, ptr addrspace(1) %a, i64 %idxprom, i32 0
  %r.sroa.0.0.copyload = load i8, ptr addrspace(1) %r.sroa.0.0..sroa_idx, align 1, !tbaa.struct !21, !alias.scope !29, !noalias !32
  %r.sroa.4.0..sroa_idx17 = getelementptr inbounds %struct.R, ptr addrspace(1) %a, i64 %idxprom, i32 1
  %r.sroa.4.0.copyload = load i16, ptr addrspace(1) %r.sroa.4.0..sroa_idx17, align 1, !tbaa.struct !34, !alias.scope !29, !noalias !32
  %r.sroa.5.0..sroa_idx19 = getelementptr inbounds %struct.R, ptr addrspace(1) %a, i64 %idxprom, i32 2
  %r.sroa.5.0.copyload = load i64, ptr addrspace(1) %r.sroa.5.0..sroa_idx19, align 1, !tbaa.struct !35, !alias.scope !29, !noalias !32
  %r.sroa.7.0..sroa_idx = getelementptr inbounds %struct.R, ptr addrspace(1) %a, i64 %idxprom, i32 3
  %r.sroa.7.0.copyload = load i8, ptr addrspace(1) %r.sroa.7.0..sroa_idx, align 1, !tbaa.struct !36, !alias.scope !29, !noalias !32
  %conv = zext i8 %r.sroa.0.0.copyload to i32
  %conv1 = zext i16 %r.sroa.4.0.copyload to i32
  %shl = shl nuw nsw i32 %conv1, 8
  %or = or i32 %shl, %conv
  %conv2 = zext i8 %r.sroa.7.0.copyload to i32
  %shl3 = shl nuw i32 %conv2, 24
  %or4 = or i32 %or, %shl3
  %mul = mul i32 %i, 3
  %idxprom5 = zext i32 %mul to i64
  %arrayidx6 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom5
  store i32 %or4, ptr addrspace(1) %arrayidx6, align 4, !tbaa !37, !alias.scope !32, !noalias !29
  %conv7 = trunc i64 %r.sroa.5.0.copyload to i32
  %add = add i32 %mul, 1
  %idxprom9 = zext i32 %add to i64
  %arrayidx10 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom9
  store i32 %conv7, ptr addrspace(1) %arrayidx10, align 4, !tbaa !37, !alias.scope !32, !noalias !29
  %shr = lshr i64 %r.sroa.5.0.copyload, 32
  %conv12 = trunc i64 %shr to i32
  %add14 = add i32 %mul, 2
  %idxprom15 = zext i32 %add14 to i64
  %arrayidx16 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom15
  store i32 %conv12, ptr addrspace(1) %arrayidx16, align 4, !tbaa !37, !alias.scope !32, !noalias !29
  ret void
}

attributes #0 = { mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }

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
!16 = !{!17, !18, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.struct_type_info", !19, !"air.arg_type_size", i32 12, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"R", !"air.arg_name", !"a"}
!19 = !{i32 0, i32 1, i32 0, !"uchar", !"id0", i32 1, i32 2, i32 0, !"ushort", !"n", i32 3, i32 8, i32 0, !"ulong", !"value", i32 11, i32 1, i32 0, !"uchar", !"id1"}
!20 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!21 = !{i64 0, i64 1, !22, i64 1, i64 2, !25, i64 3, i64 8, !27, i64 11, i64 1, !22}
!22 = !{!23, !23, i64 0}
!23 = !{!"omnipotent char", !24, i64 0}
!24 = !{!"Simple C++ TBAA"}
!25 = !{!26, !26, i64 0}
!26 = !{!"short", !23, i64 0}
!27 = !{!28, !28, i64 0}
!28 = !{!"long", !23, i64 0}
!29 = !{!30}
!30 = distinct !{!30, !31, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !"air-alias-scopes(k)"}
!32 = !{!33}
!33 = distinct !{!33, !31, !"air-alias-scope-arg(0)"}
!34 = !{i64 0, i64 2, !25, i64 2, i64 8, !27, i64 10, i64 1, !22}
!35 = !{i64 0, i64 8, !27, i64 8, i64 1, !22}
!36 = !{i64 0, i64 1, !22}
!37 = !{!38, !38, i64 0}
!38 = !{!"int", !23, i64 0}

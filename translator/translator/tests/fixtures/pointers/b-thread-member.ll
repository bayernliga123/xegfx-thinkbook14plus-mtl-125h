; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.V = type { i32, i32 }

; Function Attrs: mustprogress nofree nosync nounwind willreturn
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %c, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %d, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %v = alloca [2 x %struct.V], align 4
  %0 = bitcast ptr %v to ptr
  call void @llvm.lifetime.start.p0(i64 16, ptr nonnull %0) #2
  %lo = getelementptr inbounds [2 x %struct.V], ptr %v, i64 0, i64 0, i32 0
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %a, i64 %idxprom
  %1 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !23, !alias.scope !27, !noalias !30
  store i32 %1, ptr %lo, align 4, !tbaa !35
  %hi = getelementptr inbounds [2 x %struct.V], ptr %v, i64 0, i64 0, i32 1
  %arrayidx2 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %2 = load i32, ptr addrspace(1) %arrayidx2, align 4, !tbaa !23, !alias.scope !37, !noalias !38
  store i32 %2, ptr %hi, align 4, !tbaa !39
  %lo3 = getelementptr inbounds [2 x %struct.V], ptr %v, i64 0, i64 1, i32 0
  %arrayidx5 = getelementptr inbounds i32, ptr addrspace(2) %c, i64 %idxprom
  %3 = load i32, ptr addrspace(2) %arrayidx5, align 4, !tbaa !23, !alias.scope !40, !noalias !41
  store i32 %3, ptr %lo3, align 4, !tbaa !35
  %hi6 = getelementptr inbounds [2 x %struct.V], ptr %v, i64 0, i64 1, i32 1
  %arrayidx8 = getelementptr inbounds i32, ptr addrspace(2) %d, i64 %idxprom
  %4 = load i32, ptr addrspace(2) %arrayidx8, align 4, !tbaa !23, !alias.scope !42, !noalias !43
  store i32 %4, ptr %hi6, align 4, !tbaa !39
  %and = and i32 %i, 1
  %idxprom9 = zext i32 %and to i64
  %hi11 = getelementptr inbounds [2 x %struct.V], ptr %v, i64 0, i64 %idxprom9, i32 1
  %and12 = and i32 %i, 4
  %tobool.not = icmp eq i32 %and12, 0
  %and13 = xor i32 %and, 1
  %idxprom14 = zext i32 %and13 to i64
  %lo16 = getelementptr inbounds [2 x %struct.V], ptr %v, i64 0, i64 %idxprom14, i32 0
  %p.0 = select i1 %tobool.not, ptr %hi11, ptr %lo16
  %5 = load i32, ptr %p.0, align 4, !tbaa !23
  %add17 = add i32 %5, %i
  store i32 %add17, ptr %p.0, align 4, !tbaa !23
  %6 = load i32, ptr %lo, align 4, !tbaa !35
  %7 = load i32, ptr %hi, align 4, !tbaa !39
  %mul = mul i32 %7, 3
  %add22 = add i32 %mul, %6
  %8 = load i32, ptr %lo3, align 4, !tbaa !35
  %mul25 = mul i32 %8, 7
  %add26 = add i32 %add22, %mul25
  %9 = load i32, ptr %hi6, align 4, !tbaa !39
  %mul29 = mul i32 %9, 11
  %add30 = add i32 %add26, %mul29
  %arrayidx32 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom
  store i32 %add30, ptr addrspace(1) %arrayidx32, align 4, !tbaa !23, !alias.scope !44, !noalias !45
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
!16 = !{!17, !18, !19, !20, !21, !22}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"a"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!20 = !{i32 3, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"d"}
!22 = !{i32 5, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!23 = !{!24, !24, i64 0}
!24 = !{!"int", !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(1)"}
!29 = distinct !{!29, !"air-alias-scopes(k)"}
!30 = !{!31, !32, !33, !34}
!31 = distinct !{!31, !29, !"air-alias-scope-arg(0)"}
!32 = distinct !{!32, !29, !"air-alias-scope-arg(2)"}
!33 = distinct !{!33, !29, !"air-alias-scope-arg(3)"}
!34 = distinct !{!34, !29, !"air-alias-scope-arg(4)"}
!35 = !{!36, !24, i64 0}
!36 = !{!"_ZTS1V", !24, i64 0, !24, i64 4}
!37 = !{!32}
!38 = !{!31, !28, !33, !34}
!39 = !{!36, !24, i64 4}
!40 = !{!33}
!41 = !{!31, !28, !32, !34}
!42 = !{!34}
!43 = !{!31, !28, !32, !33}
!44 = !{!31}
!45 = !{!28, !32, !33, !34}

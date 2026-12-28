; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZZ1kPU9MTLdevicejPU9MTLdeviceKjS2_PU11MTLconstantKjS4_jE1t = internal addrspace(3) global [512 x i32] undef, align 4
@_ZZ1kPU9MTLdevicejPU9MTLdeviceKjS2_PU11MTLconstantKjS4_jE1s = internal addrspace(3) global [512 x i32] undef, align 4

; Function Attrs: convergent mustprogress nounwind willreturn
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %c, ptr addrspace(2) nocapture noundef readnone "air-buffer-no-alias" %d, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %a, i64 %idxprom
  %0 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !23, !alias.scope !27, !noalias !30
  %arrayidx2 = getelementptr inbounds [512 x i32], ptr addrspace(3) @_ZZ1kPU9MTLdevicejPU9MTLdeviceKjS2_PU11MTLconstantKjS4_jE1s, i64 0, i64 %idxprom
  store i32 %0, ptr addrspace(3) %arrayidx2, align 4, !tbaa !23
  %arrayidx4 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %1 = load i32, ptr addrspace(1) %arrayidx4, align 4, !tbaa !23, !alias.scope !34, !noalias !35
  %arrayidx6 = getelementptr inbounds [512 x i32], ptr addrspace(3) @_ZZ1kPU9MTLdevicejPU9MTLdeviceKjS2_PU11MTLconstantKjS4_jE1t, i64 0, i64 %idxprom
  store i32 %1, ptr addrspace(3) %arrayidx6, align 4, !tbaa !23
  %add = add i32 %i, 256
  %idxprom7 = zext i32 %add to i64
  %arrayidx8 = getelementptr inbounds i32, ptr addrspace(1) %a, i64 %idxprom7
  %2 = load i32, ptr addrspace(1) %arrayidx8, align 4, !tbaa !23, !alias.scope !27, !noalias !30
  %arrayidx11 = getelementptr inbounds [512 x i32], ptr addrspace(3) @_ZZ1kPU9MTLdevicejPU9MTLdeviceKjS2_PU11MTLconstantKjS4_jE1s, i64 0, i64 %idxprom7
  store i32 %2, ptr addrspace(3) %arrayidx11, align 4, !tbaa !23
  %arrayidx14 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom7
  %3 = load i32, ptr addrspace(1) %arrayidx14, align 4, !tbaa !23, !alias.scope !34, !noalias !35
  %arrayidx17 = getelementptr inbounds [512 x i32], ptr addrspace(3) @_ZZ1kPU9MTLdevicejPU9MTLdeviceKjS2_PU11MTLconstantKjS4_jE1t, i64 0, i64 %idxprom7
  store i32 %3, ptr addrspace(3) %arrayidx17, align 4, !tbaa !23
  tail call void @air.wg.barrier(i32 2, i32 1) #2
  %and = and i32 %i, 1
  %tobool.not = icmp eq i32 %and, 0
  %add.ptr20 = getelementptr inbounds i32, ptr addrspace(3) %arrayidx2, i64 2
  %add.ptr21 = getelementptr inbounds i32, ptr addrspace(3) %arrayidx6, i64 1
  %cond = select i1 %tobool.not, ptr addrspace(3) %add.ptr21, ptr addrspace(3) %add.ptr20
  %arrayidx23 = getelementptr inbounds i32, ptr addrspace(2) %c, i64 %idxprom
  %4 = load i32, ptr addrspace(2) %arrayidx23, align 4, !tbaa !23, !alias.scope !36, !noalias !37
  %and24 = and i32 %4, 8
  %tobool25.not = icmp eq i32 %and24, 0
  %cond31 = select i1 %tobool25.not, ptr addrspace(3) %add.ptr20, ptr addrspace(3) %add.ptr21
  %cmp = icmp eq ptr addrspace(3) %cond, %cond31
  %arrayidx33 = getelementptr inbounds i32, ptr addrspace(3) %cond, i64 4
  %arrayidx35 = getelementptr inbounds i32, ptr addrspace(3) %cond31, i64 1
  %cond37.in = select i1 %cmp, ptr addrspace(3) %arrayidx33, ptr addrspace(3) %arrayidx35
  %cond37 = load i32, ptr addrspace(3) %cond37.in, align 4, !tbaa !23
  %arrayidx39 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom
  store i32 %cond37, ptr addrspace(1) %arrayidx39, align 4, !tbaa !23, !alias.scope !38, !noalias !39
  ret void
}

; Function Attrs: convergent mustprogress nounwind willreturn
declare void @air.wg.barrier(i32, i32) local_unnamed_addr #1

attributes #0 = { convergent mustprogress nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { convergent mustprogress nounwind willreturn }
attributes #2 = { convergent nounwind willreturn }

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
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"d", !"air.arg_unused"}
!22 = !{i32 5, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!23 = !{!24, !24, i64 0}
!24 = !{!"int", !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(1)"}
!29 = distinct !{!29, !"air-alias-scopes(k)"}
!30 = !{!31, !32, !33}
!31 = distinct !{!31, !29, !"air-alias-scope-arg(0)"}
!32 = distinct !{!32, !29, !"air-alias-scope-arg(2)"}
!33 = distinct !{!33, !29, !"air-alias-scope-arg(3)"}
!34 = !{!32}
!35 = !{!31, !28, !33}
!36 = !{!33}
!37 = !{!31, !28, !32}
!38 = !{!31}
!39 = !{!28, !32, !33}

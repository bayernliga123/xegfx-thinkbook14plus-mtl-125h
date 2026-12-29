; ModuleID = "threadgroup_argument"
source_filename = "threadgroup_argument.metal"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.Bytes = type { i8, <4 x i8>, i16, i32 }

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: readwrite)
define void @t4(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(3) nocapture noundef "air-buffer-no-alias" %g) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(1) %b, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %sub = add i32 %0, -100
  %arrayidx1 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 1
  %1 = load i32, ptr addrspace(1) %arrayidx1, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %conv = trunc i32 %1 to i8
  %vecinit = insertelement <4 x i8> undef, i8 %conv, i64 0
  %arrayidx2 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 2
  %2 = load i32, ptr addrspace(1) %arrayidx2, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %conv3 = trunc i32 %2 to i8
  %vecinit4 = insertelement <4 x i8> %vecinit, i8 %conv3, i64 1
  %arrayidx5 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 3
  %3 = load i32, ptr addrspace(1) %arrayidx5, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %conv6 = trunc i32 %3 to i8
  %vecinit7 = insertelement <4 x i8> %vecinit4, i8 %conv6, i64 2
  %arrayidx8 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 4
  %4 = load i32, ptr addrspace(1) %arrayidx8, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %conv9 = trunc i32 %4 to i8
  %vecinit10 = insertelement <4 x i8> %vecinit7, i8 %conv9, i64 3
  %idxprom = zext i32 %sub to i64
  %v = getelementptr inbounds %struct.Bytes, ptr addrspace(3) %g, i64 %idxprom, i32 1
  store <4 x i8> %vecinit10, ptr addrspace(3) %v, align 4, !tbaa !33, !alias.scope !34, !noalias !35
  %arrayidx12 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 5
  %5 = load i32, ptr addrspace(1) %arrayidx12, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %conv13 = trunc i32 %5 to i16
  %b16 = getelementptr inbounds %struct.Bytes, ptr addrspace(3) %g, i64 %idxprom, i32 2
  store i16 %conv13, ptr addrspace(3) %b16, align 4, !tbaa !36, !alias.scope !34, !noalias !35
  %arrayidx17 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 6
  %6 = load i32, ptr addrspace(1) %arrayidx17, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %d = getelementptr inbounds %struct.Bytes, ptr addrspace(3) %g, i64 %idxprom, i32 3
  store i32 %6, ptr addrspace(3) %d, align 4, !tbaa !39, !alias.scope !34, !noalias !35
  %arrayidx20 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 7
  %7 = load i32, ptr addrspace(1) %arrayidx20, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %conv21 = trunc i32 %7 to i8
  %a = getelementptr inbounds %struct.Bytes, ptr addrspace(3) %g, i64 %idxprom, i32 0
  store i8 %conv21, ptr addrspace(3) %a, align 4, !tbaa !40, !alias.scope !34, !noalias !35
  %v24 = getelementptr inbounds %struct.Bytes, ptr addrspace(3) %g, i64 0, i32 1
  %8 = load <4 x i8>, ptr addrspace(3) %v24, align 4, !alias.scope !34, !noalias !35
  %9 = extractelement <4 x i8> %8, i64 3
  %conv25 = zext i8 %9 to i32
  store i32 %conv25, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !41, !noalias !42
  %b28 = getelementptr inbounds %struct.Bytes, ptr addrspace(3) %g, i64 0, i32 2
  %10 = load i16, ptr addrspace(3) %b28, align 4, !tbaa !36, !alias.scope !34, !noalias !35
  %conv29 = zext i16 %10 to i32
  %a30 = getelementptr inbounds %struct.Bytes, ptr addrspace(3) %g, i64 0, i32 0
  %11 = load i8, ptr addrspace(3) %a30, align 4, !tbaa !40, !alias.scope !34, !noalias !35
  %conv31 = zext i8 %11 to i32
  %add = add nuw nsw i32 %conv31, %conv29
  %arrayidx32 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add, ptr addrspace(1) %arrayidx32, align 4, !tbaa !22, !alias.scope !41, !noalias !42
  %12 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !43, !noalias !44
  %conv33 = trunc i32 %12 to i8
  %13 = insertelement <4 x i8> %8, i8 %conv33, i64 0
  store <4 x i8> %13, ptr addrspace(3) %v24, align 4, !alias.scope !34, !noalias !35
  %14 = load <4 x i8>, ptr addrspace(3) %v, align 4, !alias.scope !34, !noalias !35
  %15 = extractelement <4 x i8> %14, i64 0
  %conv38 = zext i8 %15 to i32
  %16 = extractelement <4 x i8> %14, i64 1
  %conv42 = zext i8 %16 to i32
  %add43 = add nuw nsw i32 %conv38, %conv42
  %arrayidx44 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 2
  store i32 %add43, ptr addrspace(1) %arrayidx44, align 4, !tbaa !22, !alias.scope !41, !noalias !42
  %arrayidx48 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 3
  store i32 %6, ptr addrspace(1) %arrayidx48, align 4, !tbaa !22, !alias.scope !41, !noalias !42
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
!14 = !{ptr @t4, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!19 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!20 = !{i32 3, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 3, !"air.struct_type_info", !21, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"Bytes", !"air.arg_name", !"g"}
!21 = !{i32 0, i32 1, i32 0, !"uchar", !"a", i32 4, i32 4, i32 0, !"uchar4", !"v", i32 8, i32 2, i32 0, !"ushort", !"b", i32 12, i32 4, i32 0, !"uint", !"d"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(0)"}
!28 = distinct !{!28, !"air-alias-scopes(t4)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(3)"}
!33 = !{!24, !24, i64 0}
!34 = !{!32}
!35 = !{!27, !30, !31}
!36 = !{!37, !38, i64 8}
!37 = !{!"_ZTS5Bytes", !24, i64 0, !24, i64 4, !38, i64 8, !23, i64 12}
!38 = !{!"short", !24, i64 0}
!39 = !{!37, !23, i64 12}
!40 = !{!37, !24, i64 0}
!41 = !{!30}
!42 = !{!27, !31, !32}
!43 = !{!31}
!44 = !{!27, !30, !32}

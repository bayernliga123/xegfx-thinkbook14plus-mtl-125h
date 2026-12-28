; ModuleID = 'nvmtl-air'
source_filename = "q12"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite)
define void @q12(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readnone align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 12
  call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) noundef align 4 dereferenceable(12) %s, ptr addrspace(1) noundef align 4 dereferenceable(12) %arrayidx, i64 12, i1 false)
  %c3 = bitcast ptr addrspace(1) %s to ptr addrspace(1)
  %0 = load <3 x i8>, ptr addrspace(1) %c3, align 4, !alias.scope !22, !noalias !25
  %1 = extractelement <3 x i8> %0, i64 0
  %conv = zext i8 %1 to i32
  %2 = extractelement <3 x i8> %0, i64 1
  %conv6 = zext i8 %2 to i32
  %shl = shl nuw nsw i32 %conv6, 8
  %or = or i32 %shl, %conv
  %3 = extractelement <3 x i8> %0, i64 2
  %conv9 = zext i8 %3 to i32
  %shl10 = shl nuw nsw i32 %conv9, 16
  %or11 = or i32 %or, %shl10
  %d = getelementptr inbounds i8, ptr addrspace(1) %s, i64 4
  %4 = load i8, ptr addrspace(1) %d, align 4, !alias.scope !22, !noalias !25
  %conv13 = zext i8 %4 to i32
  %shl14 = shl nuw i32 %conv13, 24
  %or15 = or i32 %or11, %shl14
  store i32 %or15, ptr addrspace(1) %o, align 4, !tbaa !28, !alias.scope !32, !noalias !33
  %5 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 5
  %6 = load i8, ptr addrspace(1) %5, align 1, !alias.scope !22, !noalias !25
  %conv19 = zext i8 %6 to i32
  %7 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 6
  %8 = load i8, ptr addrspace(1) %7, align 2, !alias.scope !22, !noalias !25
  %conv22 = zext i8 %8 to i32
  %shl23 = shl nuw nsw i32 %conv22, 8
  %or24 = or i32 %shl23, %conv19
  %e = getelementptr inbounds i8, ptr addrspace(1) %s, i64 8
  %9 = bitcast ptr addrspace(1) %e to ptr addrspace(1)
  %10 = load i16, ptr addrspace(1) %9, align 4, !tbaa !34, !alias.scope !22, !noalias !25
  %conv26 = zext i16 %10 to i32
  %shl27 = shl nuw i32 %conv26, 16
  %or28 = or i32 %or24, %shl27
  %arrayidx29 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %or28, ptr addrspace(1) %arrayidx29, align 4, !tbaa !28, !alias.scope !32, !noalias !33
  ret void
}

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memmove.p1.p1.i64(ptr addrspace(1) nocapture writeonly, ptr addrspace(1) nocapture readonly, i64, i1 immarg) #1

attributes #0 = { mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }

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
!14 = !{ptr @q12, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c", !"air.arg_unused"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!22 = !{!23}
!23 = distinct !{!23, !24, !"air-alias-scope-arg(4)"}
!24 = distinct !{!24, !"air-alias-scopes(q12)"}
!25 = !{!26, !27}
!26 = distinct !{!26, !24, !"air-alias-scope-arg(0)"}
!27 = distinct !{!27, !24, !"air-alias-scope-arg(2)"}
!28 = !{!29, !29, i64 0}
!29 = !{!"int", !30, i64 0}
!30 = !{!"omnipotent char", !31, i64 0}
!31 = !{!"Simple C++ TBAA"}
!32 = !{!27}
!33 = !{!26, !23}
!34 = !{!35, !36, i64 8}
!35 = !{!"_ZTS1T", !30, i64 0, !30, i64 4, !36, i64 8}
!36 = !{!"short", !30, i64 0}

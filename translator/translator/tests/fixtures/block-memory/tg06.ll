; ModuleID = 'nvmtl-air'
source_filename = "q06"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.B = type { [12 x i8], [2 x i16] }

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite)
define void @q06(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %t = alloca %struct.B, align 2
  %0 = getelementptr inbounds %struct.B, ptr %t, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 16, ptr nonnull %0) #3
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 32
  call void @llvm.memcpy.p0.p1.i64(ptr noundef nonnull align 2 dereferenceable(16) %0, ptr addrspace(1) noundef align 2 dereferenceable(16) %arrayidx, i64 16, i1 false), !tbaa.struct !22
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !26, !alias.scope !28, !noalias !31
  %2 = trunc i32 %1 to i8
  %conv = add i8 %2, -56
  %mul = shl i32 %1, 1
  %idxprom = zext i32 %mul to i64
  %arrayidx1 = getelementptr inbounds %struct.B, ptr %t, i64 0, i32 0, i64 %idxprom
  store i8 %conv, ptr %arrayidx1, align 2, !tbaa !23
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) noundef align 2 dereferenceable(16) %s, ptr noundef nonnull align 2 dereferenceable(16) %0, i64 16, i1 false), !tbaa.struct !22
  %arrayidx7 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 %idxprom
  %3 = load i8, ptr addrspace(1) %arrayidx7, align 1, !tbaa !23, !alias.scope !35, !noalias !36
  %conv8 = zext i8 %3 to i32
  %add12 = or i32 %mul, 1
  %idxprom13 = zext i32 %add12 to i64
  %arrayidx14 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 %idxprom13
  %4 = load i8, ptr addrspace(1) %arrayidx14, align 1, !tbaa !23, !alias.scope !35, !noalias !36
  %conv15 = zext i8 %4 to i32
  %shl = shl nuw nsw i32 %conv15, 8
  %or = or i32 %shl, %conv8
  store i32 %or, ptr addrspace(1) %o, align 4, !tbaa !26, !alias.scope !37, !noalias !38
  %h = getelementptr inbounds i8, ptr addrspace(1) %s, i64 12
  %arrayidx18 = bitcast ptr addrspace(1) %h to ptr addrspace(1)
  %5 = load i16, ptr addrspace(1) %arrayidx18, align 2, !tbaa !39, !alias.scope !35, !noalias !36
  %conv19 = zext i16 %5 to i32
  %arrayidx22 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 14
  %6 = bitcast ptr addrspace(1) %arrayidx22 to ptr addrspace(1)
  %7 = load i16, ptr addrspace(1) %6, align 2, !tbaa !39, !alias.scope !35, !noalias !36
  %conv23 = zext i16 %7 to i32
  %shl24 = shl nuw i32 %conv23, 16
  %or25 = or i32 %shl24, %conv19
  %arrayidx26 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %or25, ptr addrspace(1) %arrayidx26, align 4, !tbaa !26, !alias.scope !37, !noalias !38
  call void @llvm.lifetime.end.p0(i64 16, ptr nonnull %0) #3
  ret void
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg) #2

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p1.i64(ptr noalias nocapture writeonly, ptr addrspace(1) noalias nocapture readonly, i64, i1 immarg) #2

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #1

attributes #0 = { mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #2 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nounwind }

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
!14 = !{ptr @q06, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!22 = !{i64 0, i64 12, !23, i64 12, i64 4, !23}
!23 = !{!24, !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27, !27, i64 0}
!27 = !{!"int", !24, i64 0}
!28 = !{!29}
!29 = distinct !{!29, !30, !"air-alias-scope-arg(3)"}
!30 = distinct !{!30, !"air-alias-scopes(q06)"}
!31 = !{!32, !33, !34}
!32 = distinct !{!32, !30, !"air-alias-scope-arg(0)"}
!33 = distinct !{!33, !30, !"air-alias-scope-arg(2)"}
!34 = distinct !{!34, !30, !"air-alias-scope-arg(4)"}
!35 = !{!34}
!36 = !{!32, !33, !29}
!37 = !{!33}
!38 = !{!32, !29, !34}
!39 = !{!40, !40, i64 0}
!40 = !{!"short", !24, i64 0}

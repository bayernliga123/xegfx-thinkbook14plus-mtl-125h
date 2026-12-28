; ModuleID = 'nvmtl-air'
source_filename = "k26"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.B8 = type { [8 x i32] }

; Function Attrs: mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @k26(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %x = alloca %struct.B8, align 4
  %y = alloca %struct.B8, align 4
  %t = alloca %struct.B8, align 4
  %0 = bitcast ptr %x to ptr
  call void @llvm.lifetime.start.p0(i64 32, ptr nonnull %0) #3
  %1 = bitcast ptr addrspace(1) %b to ptr addrspace(1)
  call void @llvm.memcpy.p0.p1.i64(ptr noundef nonnull align 4 dereferenceable(32) %0, ptr addrspace(1) noundef align 4 dereferenceable(32) %1, i64 32, i1 false), !tbaa.struct !21
  %2 = bitcast ptr %y to ptr
  call void @llvm.lifetime.start.p0(i64 32, ptr nonnull %2) #3
  %add.ptr = getelementptr inbounds i32, ptr addrspace(1) %b, i64 8
  %3 = bitcast ptr addrspace(1) %add.ptr to ptr addrspace(1)
  call void @llvm.memcpy.p0.p1.i64(ptr noundef nonnull align 4 dereferenceable(32) %2, ptr addrspace(1) noundef align 4 dereferenceable(32) %3, i64 32, i1 false), !tbaa.struct !21
  %4 = load i32, ptr addrspace(2) %c, align 4, !tbaa !25, !alias.scope !27, !noalias !30
  %idxprom = zext i32 %4 to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %5 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !22, !alias.scope !34, !noalias !35
  %6 = and i8 %5, 1
  %cmp.not = icmp eq i8 %6, 0
  %x.y = select i1 %cmp.not, ptr %y, ptr %x
  %add.ptr3 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 16
  %add.ptr4 = getelementptr inbounds i32, ptr addrspace(1) %add.ptr3, i64 %idxprom
  %7 = bitcast ptr %x.y to ptr
  %8 = bitcast ptr addrspace(1) %add.ptr4 to ptr addrspace(1)
  call void @llvm.memcpy.p0.p1.i64(ptr noundef nonnull align 4 dereferenceable(32) %7, ptr addrspace(1) noundef align 4 dereferenceable(32) %8, i64 32, i1 false), !tbaa.struct !21
  %sub = sub i32 7, %4
  %idxprom6 = zext i32 %sub to i64
  %arrayidx7 = getelementptr inbounds %struct.B8, ptr %x.y, i64 0, i32 0, i64 %idxprom6
  %9 = load i32, ptr %arrayidx7, align 4, !tbaa !25
  %add8 = add i32 %9, 1
  store i32 %add8, ptr %arrayidx7, align 4, !tbaa !25
  %10 = bitcast ptr %t to ptr
  call void @llvm.lifetime.start.p0(i64 32, ptr nonnull %10) #3
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(32) %10, ptr noundef nonnull align 4 dereferenceable(32) %7, i64 32, i1 false), !tbaa.struct !21
  %cmp9 = icmp ugt i32 %4, 1
  %cond13 = select i1 %cmp9, ptr %x, ptr %y
  %arrayidx16 = getelementptr inbounds %struct.B8, ptr %t, i64 0, i32 0, i64 %idxprom
  %11 = load i32, ptr %arrayidx16, align 4, !tbaa !25
  %add18 = add i32 %4, 1
  %idxprom19 = zext i32 %add18 to i64
  %arrayidx20 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom19
  %12 = load i8, ptr addrspace(1) %arrayidx20, align 1, !tbaa !22, !alias.scope !34, !noalias !35
  %13 = and i8 %12, 7
  %idxprom23 = zext i8 %13 to i64
  %arrayidx24 = getelementptr inbounds %struct.B8, ptr %cond13, i64 0, i32 0, i64 %idxprom23
  %14 = load i32, ptr %arrayidx24, align 4, !tbaa !25
  %add25 = add i32 %14, %11
  store i32 %add25, ptr %arrayidx24, align 4, !tbaa !25
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  store i32 %add30, ptr addrspace(1) %o, align 4, !tbaa !25, !alias.scope !36, !noalias !37
  %arrayidx40 = getelementptr inbounds %struct.B8, ptr %t, i64 0, i32 0, i64 %idxprom6
  %15 = load i32, ptr %arrayidx40, align 4, !tbaa !25
  %add41 = add i32 %15, %add35
  %arrayidx42 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add41, ptr addrspace(1) %arrayidx42, align 4, !tbaa !25, !alias.scope !36, !noalias !37
  call void @llvm.lifetime.end.p0(i64 32, ptr nonnull %10) #3
  call void @llvm.lifetime.end.p0(i64 32, ptr nonnull %2) #3
  call void @llvm.lifetime.end.p0(i64 32, ptr nonnull %0) #3
  ret void

for.body:                                         ; preds = %for.body, %entry
  %i.069 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %g.068 = phi i32 [ 0, %entry ], [ %add35, %for.body ]
  %h.067 = phi i32 [ 0, %entry ], [ %add30, %for.body ]
  %mul = mul i32 %h.067, 31
  %idxprom28 = zext i32 %i.069 to i64
  %arrayidx29 = getelementptr inbounds %struct.B8, ptr %x, i64 0, i32 0, i64 %idxprom28
  %16 = load i32, ptr %arrayidx29, align 4, !tbaa !25
  %add30 = add i32 %mul, %16
  %mul31 = mul i32 %g.068, 31
  %arrayidx34 = getelementptr inbounds %struct.B8, ptr %y, i64 0, i32 0, i64 %idxprom28
  %17 = load i32, ptr %arrayidx34, align 4, !tbaa !25
  %add35 = add i32 %17, %mul31
  %inc = add nuw nsw i32 %i.069, 1
  %exitcond.not = icmp eq i32 %inc, 8
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !38
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg) #2

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p1.i64(ptr noalias nocapture writeonly, ptr addrspace(1) noalias nocapture readonly, i64, i1 immarg) #2

attributes #0 = { mustprogress nofree nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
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
!14 = !{ptr @k26, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i64 0, i64 32, !22}
!22 = !{!23, !23, i64 0}
!23 = !{!"omnipotent char", !24, i64 0}
!24 = !{!"Simple C++ TBAA"}
!25 = !{!26, !26, i64 0}
!26 = !{!"int", !23, i64 0}
!27 = !{!28}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(3)"}
!29 = distinct !{!29, !"air-alias-scopes(k26)"}
!30 = !{!31, !32, !33}
!31 = distinct !{!31, !29, !"air-alias-scope-arg(0)"}
!32 = distinct !{!32, !29, !"air-alias-scope-arg(1)"}
!33 = distinct !{!33, !29, !"air-alias-scope-arg(2)"}
!34 = !{!31}
!35 = !{!32, !33, !28}
!36 = !{!33}
!37 = !{!31, !32, !28}
!38 = distinct !{!38, !39}
!39 = !{!"llvm.loop.mustprogress"}

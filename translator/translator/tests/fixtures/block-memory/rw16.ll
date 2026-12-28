; ModuleID = 'nvmtl-air'
source_filename = "q16"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @q16(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %m = alloca [4 x [4 x i16]], align 2
  %0 = bitcast ptr %m to ptr
  call void @llvm.lifetime.start.p0(i64 32, ptr nonnull %0) #2
  br label %for.cond1.preheader

for.cond1.preheader:                              ; preds = %for.cond.cleanup3, %entry
  %r.046 = phi i32 [ 0, %entry ], [ %inc15, %for.cond.cleanup3 ]
  %mul = shl i32 %r.046, 2
  %idxprom10 = zext i32 %r.046 to i64
  br label %for.body4

for.cond.cleanup:                                 ; preds = %for.cond.cleanup3
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %rem = urem i32 %1, 3
  %2 = trunc i32 %rem to i8
  %rem19.lhs.trunc = add nuw nsw i8 %2, 1
  %rem1944 = urem i8 %rem19.lhs.trunc, 3
  %idxprom20 = zext i32 %rem to i64
  %arrayidx22 = getelementptr inbounds [4 x [4 x i16]], ptr %m, i64 0, i64 %idxprom20, i64 3
  %3 = bitcast ptr %arrayidx22 to ptr
  %4 = load i32, ptr %3, align 2, !tbaa !22
  store i32 %4, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !32, !noalias !33
  %idxprom24 = zext i8 %rem1944 to i64
  %arrayidx26 = getelementptr inbounds [4 x [4 x i16]], ptr %m, i64 0, i64 %idxprom24, i64 3
  %5 = bitcast ptr %arrayidx26 to ptr
  %6 = load i32, ptr %5, align 2, !tbaa !22
  %add27 = add i32 %6, %1
  %arrayidx28 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add27, ptr addrspace(1) %arrayidx28, align 4, !tbaa !22, !alias.scope !32, !noalias !33
  call void @llvm.lifetime.end.p0(i64 32, ptr nonnull %0) #2
  ret void

for.cond.cleanup3:                                ; preds = %for.body4
  %inc15 = add nuw nsw i32 %r.046, 1
  %exitcond47.not = icmp eq i32 %inc15, 4
  br i1 %exitcond47.not, label %for.cond.cleanup, label %for.cond1.preheader, !llvm.loop !34

for.body4:                                        ; preds = %for.body4, %for.cond1.preheader
  %j.045 = phi i32 [ 0, %for.cond1.preheader ], [ %inc, %for.body4 ]
  %add = add nuw nsw i32 %j.045, %mul
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %7 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !36, !alias.scope !37, !noalias !38
  %conv = zext i8 %7 to i32
  %mul7 = shl i32 %add, 8
  %add8 = or i32 %mul7, %conv
  %conv9 = trunc i32 %add8 to i16
  %idxprom12 = zext i32 %j.045 to i64
  %arrayidx13 = getelementptr inbounds [4 x [4 x i16]], ptr %m, i64 0, i64 %idxprom10, i64 %idxprom12
  store i16 %conv9, ptr %arrayidx13, align 2, !tbaa !39
  %inc = add nuw nsw i32 %j.045, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup3, label %for.body4, !llvm.loop !41
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #1

attributes #0 = { mustprogress nofree nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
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
!14 = !{ptr @q16, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s", !"air.arg_unused"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q16)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!31}
!33 = !{!30, !27}
!34 = distinct !{!34, !35}
!35 = !{!"llvm.loop.mustprogress"}
!36 = !{!24, !24, i64 0}
!37 = !{!30}
!38 = !{!31, !27}
!39 = !{!40, !40, i64 0}
!40 = !{!"short", !24, i64 0}
!41 = distinct !{!41, !35}

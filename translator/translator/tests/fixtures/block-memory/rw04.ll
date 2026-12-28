; ModuleID = 'nvmtl-air'
source_filename = "q04"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @q04(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %m = alloca [4 x [4 x float]], align 4
  %0 = bitcast ptr %m to ptr
  call void @llvm.lifetime.start.p0(i64 64, ptr nonnull %0) #3
  br label %for.cond1.preheader

for.cond1.preheader:                              ; preds = %for.cond.cleanup3, %entry
  %r.059 = phi i32 [ 0, %entry ], [ %inc10, %for.cond.cleanup3 ]
  %mul = shl i32 %r.059, 2
  %idxprom5 = zext i32 %r.059 to i64
  br label %for.body4

for.cond.cleanup:                                 ; preds = %for.cond.cleanup3
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %rem = urem i32 %1, 3
  %add13 = add i32 %1, 6
  %idxprom14 = zext i32 %rem to i64
  %cmp1860.not = icmp eq i32 %add13, 0
  br i1 %cmp1860.not, label %for.cond.cleanup19, label %for.body20

for.cond.cleanup3:                                ; preds = %for.body4
  %inc10 = add nuw nsw i32 %r.059, 1
  %exitcond63.not = icmp eq i32 %inc10, 4
  br i1 %exitcond63.not, label %for.cond.cleanup, label %for.cond1.preheader, !llvm.loop !32

for.body4:                                        ; preds = %for.body4, %for.cond1.preheader
  %j.058 = phi i32 [ 0, %for.cond1.preheader ], [ %inc, %for.body4 ]
  %add = add nuw nsw i32 %j.058, %mul
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %2 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22, !alias.scope !34, !noalias !35
  %3 = tail call fast float @air.convert.f.f32.u.i32(i32 %2) #4
  %idxprom7 = zext i32 %j.058 to i64
  %arrayidx8 = getelementptr inbounds [4 x [4 x float]], ptr %m, i64 0, i64 %idxprom5, i64 %idxprom7
  store float %3, ptr %arrayidx8, align 4, !tbaa !36
  %inc = add nuw nsw i32 %j.058, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup3, label %for.body4, !llvm.loop !38

for.cond.cleanup19:                               ; preds = %for.body20, %for.cond.cleanup
  %sum.0.lcssa = phi i32 [ 0, %for.cond.cleanup ], [ %add25, %for.body20 ]
  store i32 %sum.0.lcssa, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !39, !noalias !40
  %arrayidx30 = getelementptr inbounds [4 x [4 x float]], ptr %m, i64 0, i64 %idxprom14, i64 4
  %4 = load float, ptr %arrayidx30, align 4, !tbaa !36
  %5 = tail call i32 @air.convert.u.i32.f.f32(float %4) #4
  %sub = add i32 %1, 5
  %idxprom31 = zext i32 %sub to i64
  %arrayidx32 = getelementptr inbounds [4 x [4 x float]], ptr %m, i64 0, i64 %idxprom14, i64 %idxprom31
  %6 = load float, ptr %arrayidx32, align 4, !tbaa !36
  %7 = tail call i32 @air.convert.u.i32.f.f32(float %6) #4
  %mul33 = shl i32 %7, 1
  %add34 = add i32 %mul33, %5
  %arrayidx35 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add34, ptr addrspace(1) %arrayidx35, align 4, !tbaa !22, !alias.scope !39, !noalias !40
  call void @llvm.lifetime.end.p0(i64 64, ptr nonnull %0) #3
  ret void

for.body20:                                       ; preds = %for.body20, %for.cond.cleanup
  %i.062 = phi i32 [ %add23, %for.body20 ], [ 0, %for.cond.cleanup ]
  %sum.061 = phi i32 [ %add25, %for.body20 ], [ 0, %for.cond.cleanup ]
  %idxprom21 = zext i32 %i.062 to i64
  %arrayidx22 = getelementptr inbounds [4 x [4 x float]], ptr %m, i64 0, i64 %idxprom14, i64 %idxprom21
  %8 = load float, ptr %arrayidx22, align 4, !tbaa !36
  %9 = tail call i32 @air.convert.u.i32.f.f32(float %8) #4
  %add23 = add nuw i32 %i.062, 1
  %mul24 = mul i32 %9, %add23
  %add25 = add i32 %mul24, %sum.061
  %exitcond64.not = icmp eq i32 %add23, %add13
  br i1 %exitcond64.not, label %for.cond.cleanup19, label %for.body20, !llvm.loop !41
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i32 @air.convert.u.i32.f.f32(float) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare float @air.convert.f.f32.u.i32(i32) local_unnamed_addr #1

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #2

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #2

attributes #0 = { mustprogress nofree nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #2 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nounwind }
attributes #4 = { nounwind willreturn memory(none) }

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
!14 = !{ptr @q04, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a", !"air.arg_unused"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s", !"air.arg_unused"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q04)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = distinct !{!32, !33}
!33 = !{!"llvm.loop.mustprogress"}
!34 = !{!30}
!35 = !{!31, !27}
!36 = !{!37, !37, i64 0}
!37 = !{!"float", !24, i64 0}
!38 = distinct !{!38, !33}
!39 = !{!31}
!40 = !{!30, !27}
!41 = distinct !{!41, !33}

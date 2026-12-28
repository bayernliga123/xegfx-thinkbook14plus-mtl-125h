; ModuleID = 'nvmtl-air'
source_filename = "q10"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @q10(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %m = alloca [2 x [2 x [3 x float]]], align 4
  %0 = bitcast ptr %m to ptr
  call void @llvm.lifetime.start.p0(i64 48, ptr nonnull %0) #3
  br label %for.cond1.preheader

for.cond1.preheader:                              ; preds = %for.cond.cleanup3, %entry
  %i.073 = phi i32 [ 0, %entry ], [ %inc21, %for.cond.cleanup3 ]
  %mul = shl nuw i32 %i.073, 1
  %idxprom11 = zext i32 %i.073 to i64
  br label %for.cond5.preheader

for.cond26.preheader:                             ; preds = %for.cond.cleanup3
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  br label %for.body29

for.cond5.preheader:                              ; preds = %for.cond.cleanup7, %for.cond1.preheader
  %j.072 = phi i32 [ 0, %for.cond1.preheader ], [ %inc18, %for.cond.cleanup7 ]
  %add = add nuw nsw i32 %j.072, %mul
  %mul9 = mul nuw nsw i32 %add, 3
  %idxprom13 = zext i32 %j.072 to i64
  br label %for.body8

for.cond.cleanup3:                                ; preds = %for.cond.cleanup7
  %inc21 = add nuw nsw i32 %i.073, 1
  %exitcond77.not = icmp eq i32 %inc21, 2
  br i1 %exitcond77.not, label %for.cond26.preheader, label %for.cond1.preheader, !llvm.loop !32

for.cond.cleanup7:                                ; preds = %for.body8
  %inc18 = add nuw nsw i32 %j.072, 1
  %exitcond76.not = icmp eq i32 %inc18, 2
  br i1 %exitcond76.not, label %for.cond.cleanup3, label %for.cond5.preheader, !llvm.loop !34

for.body8:                                        ; preds = %for.body8, %for.cond5.preheader
  %k.071 = phi i32 [ 0, %for.cond5.preheader ], [ %inc, %for.body8 ]
  %add10 = add nuw nsw i32 %k.071, %mul9
  %idxprom = zext i32 %add10 to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %2 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  %3 = tail call fast float @air.convert.f.f32.u.i32(i32 %2) #4
  %idxprom15 = zext i32 %k.071 to i64
  %arrayidx16 = getelementptr inbounds [2 x [2 x [3 x float]]], ptr %m, i64 0, i64 %idxprom11, i64 %idxprom13, i64 %idxprom15
  store float %3, ptr %arrayidx16, align 4, !tbaa !37
  %inc = add nuw nsw i32 %k.071, 1
  %exitcond.not = icmp eq i32 %inc, 3
  br i1 %exitcond.not, label %for.cond.cleanup7, label %for.body8, !llvm.loop !39

for.cond.cleanup28:                               ; preds = %for.body29
  store i32 %add35, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !40, !noalias !41
  %sub40 = xor i32 %1, -1
  %idxprom41 = sext i32 %sub40 to i64
  %arrayidx42 = getelementptr inbounds [2 x [2 x [3 x float]]], ptr %m, i64 0, i64 1, i64 1, i64 %idxprom41
  %4 = load float, ptr %arrayidx42, align 4, !tbaa !37
  %5 = tail call i32 @air.convert.u.i32.f.f32(float %4) #4
  %arrayidx43 = getelementptr inbounds [2 x [2 x [3 x float]]], ptr %m, i64 0, i64 1, i64 1, i64 2
  %6 = load float, ptr %arrayidx43, align 4, !tbaa !37
  %7 = tail call i32 @air.convert.u.i32.f.f32(float %6) #4
  %mul44 = mul i32 %7, 3
  %add45 = add i32 %mul44, %5
  %arrayidx46 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add45, ptr addrspace(1) %arrayidx46, align 4, !tbaa !22, !alias.scope !40, !noalias !41
  call void @llvm.lifetime.end.p0(i64 48, ptr nonnull %0) #3
  ret void

for.body29:                                       ; preds = %for.body29, %for.cond26.preheader
  %t.075 = phi i32 [ 0, %for.cond26.preheader ], [ %inc37, %for.body29 ]
  %sum.074 = phi i32 [ 0, %for.cond26.preheader ], [ %add35, %for.body29 ]
  %sub = sub nsw i32 0, %t.075
  %idxprom30 = sext i32 %sub to i64
  %arrayidx31 = getelementptr inbounds [2 x [2 x [3 x float]]], ptr %m, i64 0, i64 1, i64 1, i64 %idxprom30
  %8 = load float, ptr %arrayidx31, align 4, !tbaa !37
  %9 = tail call i32 @air.convert.u.i32.f.f32(float %8) #4
  %add32 = add i32 %t.075, %1
  %rem = urem i32 %add32, 10
  %add33 = add nuw nsw i32 %rem, 1
  %mul34 = mul i32 %9, %add33
  %add35 = add i32 %mul34, %sum.074
  %inc37 = add nuw nsw i32 %t.075, 1
  %exitcond78.not = icmp eq i32 %inc37, 10
  br i1 %exitcond78.not, label %for.cond.cleanup28, label %for.body29, !llvm.loop !42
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
!14 = !{ptr @q10, !15, !16}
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
!28 = distinct !{!28, !"air-alias-scopes(q10)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = distinct !{!32, !33}
!33 = !{!"llvm.loop.mustprogress"}
!34 = distinct !{!34, !33}
!35 = !{!30}
!36 = !{!31, !27}
!37 = !{!38, !38, i64 0}
!38 = !{!"float", !24, i64 0}
!39 = distinct !{!39, !33}
!40 = !{!31}
!41 = !{!30, !27}
!42 = distinct !{!42, !33}

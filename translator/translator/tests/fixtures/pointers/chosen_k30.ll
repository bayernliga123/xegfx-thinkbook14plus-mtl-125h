; ModuleID = 'nvmtl-air'
source_filename = "k30"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree nosync nounwind
define void @k30(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %x = alloca i32, align 4
  %y = alloca i32, align 4
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !21, !alias.scope !25, !noalias !28
  %.pre = load i32, ptr addrspace(1) %b, align 4, !tbaa !21, !alias.scope !32, !noalias !33
  %x.0.sroa_cast = bitcast ptr %x to ptr
  %y.0.sroa_cast = bitcast ptr %y to ptr
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.cond.cleanup6
  store i32 %add16, ptr addrspace(1) %o, align 4, !tbaa !21, !alias.scope !34, !noalias !35
  %shr = lshr i32 %add16, 7
  %arrayidx21 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %shr, ptr addrspace(1) %arrayidx21, align 4, !tbaa !21, !alias.scope !34, !noalias !35
  ret void

for.body:                                         ; preds = %for.cond.cleanup6, %entry
  %1 = phi i32 [ %.pre, %entry ], [ %2, %for.cond.cleanup6 ]
  %s.054 = phi i32 [ 0, %entry ], [ %add16, %for.cond.cleanup6 ]
  %k.053 = phi i32 [ 0, %entry ], [ %add, %for.cond.cleanup6 ]
  call void @llvm.lifetime.start.p0(i64 4, ptr nonnull %x.0.sroa_cast)
  store i32 %1, ptr %x, align 4, !tbaa !21
  call void @llvm.lifetime.start.p0(i64 4, ptr nonnull %y.0.sroa_cast)
  %add = add nuw nsw i32 %k.053, 1
  %idxprom1 = zext i32 %add to i64
  %arrayidx2 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom1
  %2 = load i32, ptr addrspace(1) %arrayidx2, align 4, !tbaa !21, !alias.scope !32, !noalias !33
  %add3 = add i32 %2, %0
  store i32 %add3, ptr %y, align 4, !tbaa !21
  br label %for.body7

for.cond.cleanup6:                                ; preds = %for.body7
  %x.0.x.0.x.0. = load i32, ptr %x, align 4, !tbaa !21
  %mul14 = mul i32 %x.0.x.0.x.0., 3
  %y.0.y.0.y.0. = load i32, ptr %y, align 4, !tbaa !21
  %add15 = add i32 %y.0.y.0.y.0., %add13
  %add16 = add i32 %add15, %mul14
  call void @llvm.lifetime.end.p0(i64 4, ptr nonnull %y.0.sroa_cast)
  call void @llvm.lifetime.end.p0(i64 4, ptr nonnull %x.0.sroa_cast)
  %exitcond55.not = icmp eq i32 %add, 3
  br i1 %exitcond55.not, label %for.cond.cleanup, label %for.body, !llvm.loop !36

for.body7:                                        ; preds = %for.body7, %for.body
  %s.152 = phi i32 [ %s.054, %for.body ], [ %add13, %for.body7 ]
  %i.051 = phi i32 [ 0, %for.body ], [ %inc, %for.body7 ]
  %q.050 = phi ptr [ %y, %for.body ], [ %spec.select44, %for.body7 ]
  %p.049 = phi ptr [ %x, %for.body ], [ %spec.select, %for.body7 ]
  %add8 = add nuw nsw i32 %i.051, %k.053
  %idxprom9 = zext i32 %add8 to i64
  %arrayidx10 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom9
  %3 = load i8, ptr addrspace(1) %arrayidx10, align 1, !tbaa !38, !alias.scope !39, !noalias !40
  %4 = and i8 %3, 1
  %cmp11.not = icmp eq i8 %4, 0
  %spec.select = select i1 %cmp11.not, ptr %p.049, ptr %q.050
  %spec.select44 = select i1 %cmp11.not, ptr %q.050, ptr %p.049
  %5 = load i32, ptr %spec.select, align 4, !tbaa !21
  %add12 = add i32 %5, %i.051
  store i32 %add12, ptr %spec.select, align 4, !tbaa !21
  %mul = mul i32 %s.152, 5
  %6 = load i32, ptr %spec.select44, align 4, !tbaa !21
  %add13 = add i32 %6, %mul
  %inc = add nuw nsw i32 %i.051, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup6, label %for.body7, !llvm.loop !41
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #1

attributes #0 = { mustprogress nofree nosync nounwind "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }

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
!14 = !{ptr @k30, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{!22, !22, i64 0}
!22 = !{!"int", !23, i64 0}
!23 = !{!"omnipotent char", !24, i64 0}
!24 = !{!"Simple C++ TBAA"}
!25 = !{!26}
!26 = distinct !{!26, !27, !"air-alias-scope-arg(3)"}
!27 = distinct !{!27, !"air-alias-scopes(k30)"}
!28 = !{!29, !30, !31}
!29 = distinct !{!29, !27, !"air-alias-scope-arg(0)"}
!30 = distinct !{!30, !27, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !27, !"air-alias-scope-arg(2)"}
!32 = !{!30}
!33 = !{!29, !31, !26}
!34 = !{!31}
!35 = !{!29, !30, !26}
!36 = distinct !{!36, !37}
!37 = !{!"llvm.loop.mustprogress"}
!38 = !{!23, !23, i64 0}
!39 = !{!29}
!40 = !{!30, !31, !26}
!41 = distinct !{!41, !37}

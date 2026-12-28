; ModuleID = 'nvmtl-air'
source_filename = "m4_phi_member_or_element"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.R = type { i32, float, [6 x i32] }

@llvm.global_ctors = appending global [0 x { i32, ptr, ptr }] zeroinitializer

; Function Attrs: mustprogress nofree nosync nounwind
define void @m4_phi_member_or_element(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %in, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %out, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %r = alloca %struct.R, align 4
  %a = alloca [8 x i32], align 4
  %0 = bitcast ptr %r to ptr
  call void @llvm.lifetime.start.p0(i64 32, ptr nonnull %0) #2
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %in, i64 %idxprom
  %1 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !20, !alias.scope !24, !noalias !27
  %count = getelementptr inbounds %struct.R, ptr %r, i64 0, i32 0
  store i32 %1, ptr %count, align 4, !tbaa !29
  %weight = getelementptr inbounds %struct.R, ptr %r, i64 0, i32 1
  store float 1.000000e+00, ptr %weight, align 4, !tbaa !32
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %2 = bitcast ptr %a to ptr
  call void @llvm.lifetime.start.p0(i64 32, ptr nonnull %2) #2
  br label %for.body9

for.body:                                         ; preds = %for.body, %entry
  %k.076 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add = add nuw nsw i32 %k.076, 8
  %idxprom1 = zext i32 %add to i64
  %arrayidx2 = getelementptr inbounds i32, ptr addrspace(1) %in, i64 %idxprom1
  %3 = load i32, ptr addrspace(1) %arrayidx2, align 4, !tbaa !20, !alias.scope !24, !noalias !27
  %idxprom3 = zext i32 %k.076 to i64
  %arrayidx4 = getelementptr inbounds %struct.R, ptr %r, i64 0, i32 2, i64 %idxprom3
  store i32 %3, ptr %arrayidx4, align 4, !tbaa !20
  %inc = add nuw nsw i32 %k.076, 1
  %exitcond.not = icmp eq i32 %inc, 6
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !33

for.cond18.preheader:                             ; preds = %for.body9
  %arrayidx19 = getelementptr inbounds i32, ptr addrspace(1) %in, i64 63
  %4 = load i32, ptr addrspace(1) %arrayidx19, align 4, !tbaa !20, !alias.scope !24, !noalias !27
  %rem = and i32 %4, 7
  %5 = add nuw nsw i32 %rem, 3
  br label %for.body23

for.body9:                                        ; preds = %for.body9, %for.cond.cleanup
  %k5.077 = phi i32 [ 0, %for.cond.cleanup ], [ %inc16, %for.body9 ]
  %add10 = add nuw nsw i32 %k5.077, 16
  %idxprom11 = zext i32 %add10 to i64
  %arrayidx12 = getelementptr inbounds i32, ptr addrspace(1) %in, i64 %idxprom11
  %6 = load i32, ptr addrspace(1) %arrayidx12, align 4, !tbaa !20, !alias.scope !24, !noalias !27
  %idxprom13 = zext i32 %k5.077 to i64
  %arrayidx14 = getelementptr inbounds [8 x i32], ptr %a, i64 0, i64 %idxprom13
  store i32 %6, ptr %arrayidx14, align 4, !tbaa !20
  %inc16 = add nuw nsw i32 %k5.077, 1
  %exitcond81.not = icmp eq i32 %inc16, 8
  br i1 %exitcond81.not, label %for.cond18.preheader, label %for.body9, !llvm.loop !35

for.cond.cleanup22:                               ; preds = %cond.end40
  %7 = load i32, ptr %count, align 4, !tbaa !29
  %add48 = add i32 %7, %add42
  %arrayidx50 = getelementptr inbounds i32, ptr addrspace(1) %out, i64 %idxprom
  store i32 %add48, ptr addrspace(1) %arrayidx50, align 4, !tbaa !20, !alias.scope !27, !noalias !24
  call void @llvm.lifetime.end.p0(i64 32, ptr nonnull %2) #2
  call void @llvm.lifetime.end.p0(i64 32, ptr nonnull %0) #2
  ret void

for.body23:                                       ; preds = %cond.end40, %for.cond18.preheader
  %step.079 = phi i32 [ 0, %for.cond18.preheader ], [ %inc45, %cond.end40 ]
  %h.078 = phi i32 [ 0, %for.cond18.preheader ], [ %add42, %cond.end40 ]
  %idxprom24 = zext i32 %step.079 to i64
  %arrayidx25 = getelementptr inbounds i32, ptr addrspace(1) %in, i64 %idxprom24
  %8 = load i32, ptr addrspace(1) %arrayidx25, align 4, !tbaa !20, !alias.scope !24, !noalias !27
  %and = and i32 %8, 1
  %tobool.not = icmp eq i32 %and, 0
  br i1 %tobool.not, label %cond.false, label %cond.end40

cond.false:                                       ; preds = %for.body23
  %and29 = and i32 %8, 2
  %tobool30.not = icmp eq i32 %and29, 0
  br i1 %tobool30.not, label %cond.false36, label %cond.true31

cond.true31:                                      ; preds = %cond.false
  %rem33 = urem i32 %step.079, 6
  %idxprom34 = zext i32 %rem33 to i64
  %arrayidx35 = getelementptr inbounds %struct.R, ptr %r, i64 0, i32 2, i64 %idxprom34
  br label %cond.end40

cond.false36:                                     ; preds = %cond.false
  %rem37 = and i32 %step.079, 7
  %idxprom38 = zext i32 %rem37 to i64
  %arrayidx39 = getelementptr inbounds [8 x i32], ptr %a, i64 0, i64 %idxprom38
  br label %cond.end40

cond.end40:                                       ; preds = %cond.false36, %cond.true31, %for.body23
  %cond41 = phi ptr [ %arrayidx35, %cond.true31 ], [ %arrayidx39, %cond.false36 ], [ %count, %for.body23 ]
  %mul = mul i32 %h.078, 31
  %9 = load i32, ptr %cond41, align 4, !tbaa !20
  %add42 = add i32 %9, %mul
  %add43 = add i32 %9, %step.079
  store i32 %add43, ptr %cond41, align 4, !tbaa !20
  %inc45 = add nuw nsw i32 %step.079, 1
  %exitcond82.not = icmp eq i32 %step.079, %5
  br i1 %exitcond82.not, label %for.cond.cleanup22, label %for.body23, !llvm.loop !36
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #1

attributes #0 = { mustprogress nofree nosync nounwind "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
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
!14 = !{ptr @m4_phi_member_or_element, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"in"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
!19 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!20 = !{!21, !21, i64 0}
!21 = !{!"int", !22, i64 0}
!22 = !{!"omnipotent char", !23, i64 0}
!23 = !{!"Simple C++ TBAA"}
!24 = !{!25}
!25 = distinct !{!25, !26, !"air-alias-scope-arg(0)"}
!26 = distinct !{!26, !"air-alias-scopes(m4_phi_member_or_element)"}
!27 = !{!28}
!28 = distinct !{!28, !26, !"air-alias-scope-arg(1)"}
!29 = !{!30, !21, i64 0}
!30 = !{!"_ZTS1R", !21, i64 0, !31, i64 4, !22, i64 8}
!31 = !{!"float", !22, i64 0}
!32 = !{!30, !31, i64 4}
!33 = distinct !{!33, !34}
!34 = !{!"llvm.loop.mustprogress"}
!35 = distinct !{!35, !34}
!36 = distinct !{!36, !34}

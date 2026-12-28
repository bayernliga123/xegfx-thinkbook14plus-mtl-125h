; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree nosync nounwind
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(2) nocapture noundef readnone "air-buffer-no-alias" %c, ptr addrspace(2) nocapture noundef readnone "air-buffer-no-alias" %d, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %x = alloca [8 x i32], align 4
  %y = alloca [8 x i32], align 4
  %0 = bitcast ptr %x to ptr
  call void @llvm.lifetime.start.p0(i64 32, ptr nonnull %0) #2
  %1 = bitcast ptr %y to ptr
  call void @llvm.lifetime.start.p0(i64 32, ptr nonnull %1) #2
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %rem = urem i32 %i, 3
  switch i32 %rem, label %sw.default [
    i32 0, label %sw.bb
    i32 1, label %sw.bb8
  ]

for.body:                                         ; preds = %for.body, %entry
  %j.033 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add = add i32 %j.033, %i
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %a, i64 %idxprom
  %2 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !23, !alias.scope !27, !noalias !30
  %idxprom1 = zext i32 %j.033 to i64
  %arrayidx2 = getelementptr inbounds [8 x i32], ptr %x, i64 0, i64 %idxprom1
  store i32 %2, ptr %arrayidx2, align 4, !tbaa !23
  %arrayidx5 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %3 = load i32, ptr addrspace(1) %arrayidx5, align 4, !tbaa !23, !alias.scope !33, !noalias !34
  %arrayidx7 = getelementptr inbounds [8 x i32], ptr %y, i64 0, i64 %idxprom1
  store i32 %3, ptr %arrayidx7, align 4, !tbaa !23
  %inc = add nuw nsw i32 %j.033, 1
  %exitcond.not = icmp eq i32 %inc, 8
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !35

sw.bb:                                            ; preds = %for.cond.cleanup
  %arraydecay = getelementptr inbounds [8 x i32], ptr %x, i64 0, i64 0
  br label %sw.epilog

sw.bb8:                                           ; preds = %for.cond.cleanup
  %arraydecay9 = getelementptr inbounds [8 x i32], ptr %y, i64 0, i64 0
  br label %sw.epilog

sw.default:                                       ; preds = %for.cond.cleanup
  %add.ptr = getelementptr inbounds [8 x i32], ptr %x, i64 0, i64 1
  br label %sw.epilog

sw.epilog:                                        ; preds = %sw.default, %sw.bb8, %sw.bb
  %z.sroa.6.0 = phi i32 [ 2, %sw.default ], [ 5, %sw.bb8 ], [ 6, %sw.bb ]
  %z.sroa.0.0 = phi ptr [ %add.ptr, %sw.default ], [ %arraydecay9, %sw.bb8 ], [ %arraydecay, %sw.bb ]
  %idxprom17 = zext i32 %z.sroa.6.0 to i64
  %arrayidx18 = getelementptr inbounds i32, ptr %z.sroa.0.0, i64 %idxprom17
  %4 = load i32, ptr %arrayidx18, align 4, !tbaa !23
  %idxprom19 = zext i32 %i to i64
  %arrayidx20 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom19
  store i32 %4, ptr addrspace(1) %arrayidx20, align 4, !tbaa !23, !alias.scope !37, !noalias !38
  call void @llvm.lifetime.end.p0(i64 32, ptr nonnull %1) #2
  call void @llvm.lifetime.end.p0(i64 32, ptr nonnull %0) #2
  ret void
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
!14 = !{ptr @k, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21, !22}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"a"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!20 = !{i32 3, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c", !"air.arg_unused"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"d", !"air.arg_unused"}
!22 = !{i32 5, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!23 = !{!24, !24, i64 0}
!24 = !{!"int", !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(1)"}
!29 = distinct !{!29, !"air-alias-scopes(k)"}
!30 = !{!31, !32}
!31 = distinct !{!31, !29, !"air-alias-scope-arg(0)"}
!32 = distinct !{!32, !29, !"air-alias-scope-arg(2)"}
!33 = !{!32}
!34 = !{!31, !28}
!35 = distinct !{!35, !36}
!36 = !{!"llvm.loop.mustprogress"}
!37 = !{!31}
!38 = !{!28, !32}

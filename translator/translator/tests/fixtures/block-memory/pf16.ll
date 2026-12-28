; ModuleID = 'nvmtl-air'
source_filename = "q16"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.Pair = type { i32, i32 }

; Function Attrs: convergent mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite)
define void @q16(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %x = alloca %struct.Pair, align 4
  %y3 = alloca %struct.Pair, align 4
  %t = alloca [3 x i32], align 4
  %r = alloca [2 x i32], align 4
  %0 = bitcast ptr %x to ptr
  call void @llvm.lifetime.start.p0(i64 8, ptr nonnull %0) #5
  %x1 = getelementptr inbounds %struct.Pair, ptr %x, i64 0, i32 0
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %add = add i32 %1, 6
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %2 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22, !alias.scope !32, !noalias !33
  store i32 %2, ptr %x1, align 4, !tbaa !34
  %y = getelementptr inbounds %struct.Pair, ptr %x, i64 0, i32 1
  %add2 = add i32 %1, 100
  store i32 %add2, ptr %y, align 4, !tbaa !36
  %3 = bitcast ptr %y3 to ptr
  call void @llvm.lifetime.start.p0(i64 8, ptr nonnull %3) #5
  %x4 = getelementptr inbounds %struct.Pair, ptr %y3, i64 0, i32 0
  %add5 = add i32 %1, 9
  %idxprom6 = zext i32 %add5 to i64
  %arrayidx7 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom6
  %4 = load i32, ptr addrspace(1) %arrayidx7, align 4, !tbaa !22, !alias.scope !32, !noalias !33
  store i32 %4, ptr %x4, align 4, !tbaa !34
  %y8 = getelementptr inbounds %struct.Pair, ptr %y3, i64 0, i32 1
  %mul = shl i32 %1, 1
  %add9 = add i32 %mul, 200
  store i32 %add9, ptr %y8, align 4, !tbaa !36
  call fastcc void @_ZL9swap_pairP4PairS0_(ptr noundef nonnull %x, ptr noundef nonnull %y3) #6
  %5 = bitcast ptr %t to ptr
  call void @llvm.lifetime.start.p0(i64 12, ptr nonnull %5) #5
  %arrayinit.begin = getelementptr inbounds [3 x i32], ptr %t, i64 0, i64 0
  %6 = load i32, ptr %x1, align 4, !tbaa !34
  store i32 %6, ptr %arrayinit.begin, align 4, !tbaa !22
  %arrayinit.element = getelementptr inbounds [3 x i32], ptr %t, i64 0, i64 1
  %7 = load i32, ptr %x4, align 4, !tbaa !34
  store i32 %7, ptr %arrayinit.element, align 4, !tbaa !22
  %arrayinit.element12 = getelementptr inbounds [3 x i32], ptr %t, i64 0, i64 2
  %8 = load i32, ptr %y, align 4, !tbaa !36
  %9 = load i32, ptr %y8, align 4, !tbaa !36
  %add15 = add i32 %9, %8
  store i32 %add15, ptr %arrayinit.element12, align 4, !tbaa !22
  %10 = bitcast ptr %r to ptr
  call void @llvm.lifetime.start.p0(i64 8, ptr nonnull %10) #5
  %arraydecay = getelementptr inbounds [2 x i32], ptr %r, i64 0, i64 0
  %call = call fastcc i32 @_ZL7sum_anyIPjEjT_j(ptr noundef nonnull %arrayinit.begin, i32 noundef 3) #6
  %add.ptr = getelementptr inbounds i32, ptr addrspace(1) %b, i64 55
  %idx.ext = zext i32 %1 to i64
  %idx.neg = sub nsw i64 0, %idx.ext
  %add.ptr17 = getelementptr inbounds i32, ptr addrspace(1) %add.ptr, i64 %idx.neg
  %call18 = tail call fastcc i32 @_ZL7sum_devPU9MTLdeviceKjj(ptr addrspace(1) noundef %add.ptr17, i32 noundef 2) #6, !alias.scope !32, !noalias !33
  call fastcc void @_ZL11two_resultsPjjj(ptr noundef nonnull %arraydecay, i32 noundef %call, i32 noundef %call18) #6
  %11 = load i32, ptr %arraydecay, align 4, !tbaa !22
  store i32 %11, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !37, !noalias !38
  %arrayidx21 = getelementptr inbounds [2 x i32], ptr %r, i64 0, i64 1
  %12 = load i32, ptr %arrayidx21, align 4, !tbaa !22
  %arrayidx22 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %12, ptr addrspace(1) %arrayidx22, align 4, !tbaa !22, !alias.scope !37, !noalias !38
  call void @llvm.lifetime.end.p0(i64 8, ptr nonnull %10) #5
  call void @llvm.lifetime.end.p0(i64 12, ptr nonnull %5) #5
  call void @llvm.lifetime.end.p0(i64 8, ptr nonnull %3) #5
  call void @llvm.lifetime.end.p0(i64 8, ptr nonnull %0) #5
  ret void
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: write)
define internal fastcc void @_ZL11two_resultsPjjj(ptr nocapture noundef writeonly %out, i32 noundef %x, i32 noundef %y) unnamed_addr #1 {
entry:
  %add = add i32 %y, %x
  store i32 %add, ptr %out, align 4, !tbaa !22
  %mul = mul i32 %y, 3
  %add1 = add i32 %mul, %x
  %arrayidx2 = getelementptr inbounds i32, ptr %out, i64 1
  store i32 %add1, ptr %arrayidx2, align 4, !tbaa !22
  ret void
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: read)
define internal fastcc i32 @_ZL7sum_devPU9MTLdeviceKjj(ptr addrspace(1) nocapture noundef readonly %p, i32 noundef %n) unnamed_addr #2 {
entry:
  %cmp6.not = icmp eq i32 %n, 0
  br i1 %cmp6.not, label %for.cond.cleanup, label %for.body

for.cond.cleanup:                                 ; preds = %for.body, %entry
  %total.0.lcssa = phi i32 [ 0, %entry ], [ %add, %for.body ]
  ret i32 %total.0.lcssa

for.body:                                         ; preds = %for.body, %entry
  %i.08 = phi i32 [ %inc, %for.body ], [ 0, %entry ]
  %total.07 = phi i32 [ %add, %for.body ], [ 0, %entry ]
  %idxprom = zext i32 %i.08 to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %p, i64 %idxprom
  %0 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22
  %add = add i32 %0, %total.07
  %inc = add nuw i32 %i.08, 1
  %exitcond.not = icmp eq i32 %inc, %n
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !39
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: read)
define internal fastcc i32 @_ZL7sum_anyIPjEjT_j(ptr nocapture noundef readonly %p, i32 noundef %n) unnamed_addr #2 {
entry:
  %cmp6.not = icmp eq i32 %n, 0
  br i1 %cmp6.not, label %for.cond.cleanup, label %for.body

for.cond.cleanup:                                 ; preds = %for.body, %entry
  %total.0.lcssa = phi i32 [ 0, %entry ], [ %add, %for.body ]
  ret i32 %total.0.lcssa

for.body:                                         ; preds = %for.body, %entry
  %i.08 = phi i32 [ %inc, %for.body ], [ 0, %entry ]
  %total.07 = phi i32 [ %add, %for.body ], [ 0, %entry ]
  %idxprom = zext i32 %i.08 to i64
  %arrayidx = getelementptr inbounds i32, ptr %p, i64 %idxprom
  %0 = load i32, ptr %arrayidx, align 4, !tbaa !22
  %add = add i32 %0, %total.07
  %inc = add nuw i32 %i.08, 1
  %exitcond.not = icmp eq i32 %inc, %n
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !41
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite)
define internal fastcc void @_ZL9swap_pairP4PairS0_(ptr nocapture noundef %p, ptr nocapture noundef %q) unnamed_addr #3 {
entry:
  %0 = bitcast ptr %p to ptr
  %1 = load i64, ptr %0, align 4
  %2 = bitcast ptr %q to ptr
  %3 = load i64, ptr %2, align 4
  store i64 %3, ptr %0, align 4
  store i64 %1, ptr %2, align 4
  ret void
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #4

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #4

attributes #0 = { convergent mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: write) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: read) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #3 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #4 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #5 = { nounwind }
attributes #6 = { nobuiltin "no-builtins" }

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
!28 = distinct !{!28, !"air-alias-scopes(q16)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!30}
!33 = !{!31, !27}
!34 = !{!35, !23, i64 0}
!35 = !{!"_ZTS4Pair", !23, i64 0, !23, i64 4}
!36 = !{!35, !23, i64 4}
!37 = !{!31}
!38 = !{!30, !27}
!39 = distinct !{!39, !40}
!40 = !{!"llvm.loop.mustprogress"}
!41 = distinct !{!41, !40}

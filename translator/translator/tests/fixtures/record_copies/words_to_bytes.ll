; ModuleID = 'nvmtl-air'
source_filename = "q08"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.SS = type { [2 x %struct.Inner], i32 }
%struct.Inner = type { i32, i32 }

@_ZL2kS = internal unnamed_addr addrspace(2) constant [4 x %struct.SS] [%struct.SS { [2 x %struct.Inner] [%struct.Inner { i32 10, i32 20 }, %struct.Inner { i32 30, i32 40 }], i32 31 }, %struct.SS { [2 x %struct.Inner] [%struct.Inner { i32 100, i32 200 }, %struct.Inner { i32 300, i32 400 }], i32 32 }, %struct.SS { [2 x %struct.Inner] [%struct.Inner { i32 1000, i32 17 }, %struct.Inner { i32 2000, i32 34 }], i32 33 }, %struct.SS { [2 x %struct.Inner] [%struct.Inner { i32 7, i32 11 }, %struct.Inner { i32 13, i32 17 }], i32 34 }], align 4

; Function Attrs: convergent mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @q08(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %x.i = alloca %struct.SS, align 4
  %y.i = alloca %struct.SS, align 4
  %x = alloca %struct.SS, align 4
  %y = alloca %struct.SS, align 4
  %0 = bitcast ptr %x to ptr
  call void @llvm.lifetime.start.p0(i64 20, ptr nonnull %0) #4
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %idxprom = zext i32 %1 to i64
  %arrayidx = getelementptr inbounds [4 x %struct.SS], ptr addrspace(2) @_ZL2kS, i64 0, i64 %idxprom
  %2 = bitcast ptr addrspace(2) %arrayidx to ptr addrspace(2)
  call void @llvm.memcpy.p0.p2.i64(ptr noundef nonnull align 4 dereferenceable(20) %0, ptr addrspace(2) noundef align 4 dereferenceable(20) %2, i64 20, i1 false), !tbaa.struct !33
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %3 = bitcast ptr %y to ptr
  call void @llvm.lifetime.start.p0(i64 20, ptr nonnull %3) #4
  br label %for.body9

for.body:                                         ; preds = %for.body, %entry
  %i.099 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %idxprom1 = zext i32 %i.099 to i64
  %arrayidx2 = getelementptr inbounds i8, ptr %0, i64 %idxprom1
  %4 = load i8, ptr %arrayidx2, align 1, !tbaa !34
  %add = add nuw nsw i32 %i.099, 64
  %idxprom3 = zext i32 %add to i64
  %arrayidx4 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 %idxprom3
  store i8 %4, ptr addrspace(1) %arrayidx4, align 1, !tbaa !34, !alias.scope !35, !noalias !36
  %inc = add nuw nsw i32 %i.099, 1
  %exitcond.not = icmp eq i32 %inc, 20
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !37

for.cond.cleanup8:                                ; preds = %for.body9
  %agg.tmp.sroa.0.0..sroa_idx = getelementptr inbounds %struct.SS, ptr %y, i64 0, i32 0, i64 0, i32 0
  %agg.tmp.sroa.0.0.copyload = load i32, ptr %agg.tmp.sroa.0.0..sroa_idx, align 4, !tbaa.struct !33
  %agg.tmp.sroa.2.0..sroa_idx63 = getelementptr inbounds %struct.SS, ptr %y, i64 0, i32 0, i64 0, i32 1
  %agg.tmp.sroa.2.0.copyload = load i32, ptr %agg.tmp.sroa.2.0..sroa_idx63, align 4, !tbaa.struct !39
  %agg.tmp.sroa.3.0..sroa_idx64 = getelementptr inbounds %struct.SS, ptr %y, i64 0, i32 0, i64 1, i32 0
  %agg.tmp.sroa.3.0.copyload = load i32, ptr %agg.tmp.sroa.3.0..sroa_idx64, align 4, !tbaa.struct !40
  %agg.tmp.sroa.4.0..sroa_idx65 = getelementptr inbounds %struct.SS, ptr %y, i64 0, i32 0, i64 1, i32 1
  %agg.tmp.sroa.4.0.copyload = load i32, ptr %agg.tmp.sroa.4.0..sroa_idx65, align 4, !tbaa.struct !41
  %agg.tmp.sroa.5.0..sroa_idx66 = getelementptr inbounds %struct.SS, ptr %y, i64 0, i32 1
  %agg.tmp.sroa.5.0.copyload = load i32, ptr %agg.tmp.sroa.5.0..sroa_idx66, align 4, !tbaa.struct !42
  %add18 = add i32 %1, 40
  %idxprom19 = zext i32 %add18 to i64
  %arrayidx20 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom19
  %5 = load i8, ptr addrspace(1) %arrayidx20, align 1, !tbaa !34, !alias.scope !43, !noalias !44
  %6 = and i8 %5, 31
  %and = zext i8 %6 to i32
  %.fca.0.0.insert59 = insertvalue [2 x %struct.Inner] poison, i32 %agg.tmp.sroa.0.0.copyload, 0, 0
  %.fca.0.1.insert60 = insertvalue [2 x %struct.Inner] %.fca.0.0.insert59, i32 %agg.tmp.sroa.2.0.copyload, 0, 1
  %.fca.1.0.insert61 = insertvalue [2 x %struct.Inner] %.fca.0.1.insert60, i32 %agg.tmp.sroa.3.0.copyload, 1, 0
  %.fca.1.1.insert62 = insertvalue [2 x %struct.Inner] %.fca.1.0.insert61, i32 %agg.tmp.sroa.4.0.copyload, 1, 1
  %call = tail call fastcc { [2 x %struct.Inner], i32 } @_ZL5bumpS2SSj([2 x %struct.Inner] %.fca.1.1.insert62, i32 %agg.tmp.sroa.5.0.copyload, i32 noundef %and) #5
  %newret = extractvalue { [2 x %struct.Inner], i32 } %call, 0
  %newret89 = extractvalue { [2 x %struct.Inner], i32 } %call, 1
  %.fca.0.0.extract = extractvalue [2 x %struct.Inner] %newret, 0, 0
  %.fca.0.1.extract = extractvalue [2 x %struct.Inner] %newret, 0, 1
  %.fca.1.0.extract = extractvalue [2 x %struct.Inner] %newret, 1, 0
  %.fca.1.1.extract = extractvalue [2 x %struct.Inner] %newret, 1, 1
  %mul.i = shl i32 %.fca.0.1.extract, 1
  %mul7.i = mul i32 %.fca.1.0.extract, 3
  %mul12.i = shl i32 %.fca.1.1.extract, 2
  %add.i = add i32 %.fca.0.0.extract, %newret89
  %add8.i = add i32 %add.i, %mul.i
  %add13.i = add i32 %add8.i, %mul7.i
  %add14.i = add i32 %add13.i, %mul12.i
  store i32 %add14.i, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !45, !noalias !46
  %agg.tmp24.sroa.0.0..sroa_idx = getelementptr inbounds %struct.SS, ptr %x, i64 0, i32 0, i64 0, i32 0
  %agg.tmp24.sroa.0.0.copyload = load i32, ptr %agg.tmp24.sroa.0.0..sroa_idx, align 4, !tbaa.struct !33
  %agg.tmp24.sroa.2.0..sroa_idx47 = getelementptr inbounds %struct.SS, ptr %x, i64 0, i32 0, i64 0, i32 1
  %agg.tmp24.sroa.2.0.copyload = load i32, ptr %agg.tmp24.sroa.2.0..sroa_idx47, align 4, !tbaa.struct !39
  %agg.tmp24.sroa.3.0..sroa_idx48 = getelementptr inbounds %struct.SS, ptr %x, i64 0, i32 0, i64 1, i32 0
  %agg.tmp24.sroa.3.0.copyload = load i32, ptr %agg.tmp24.sroa.3.0..sroa_idx48, align 4, !tbaa.struct !40
  %agg.tmp24.sroa.4.0..sroa_idx49 = getelementptr inbounds %struct.SS, ptr %x, i64 0, i32 0, i64 1, i32 1
  %agg.tmp24.sroa.4.0.copyload = load i32, ptr %agg.tmp24.sroa.4.0..sroa_idx49, align 4, !tbaa.struct !41
  %agg.tmp24.sroa.5.0..sroa_idx50 = getelementptr inbounds %struct.SS, ptr %x, i64 0, i32 1
  %agg.tmp24.sroa.5.0.copyload = load i32, ptr %agg.tmp24.sroa.5.0..sroa_idx50, align 4, !tbaa.struct !42
  %7 = bitcast ptr %x.i to ptr
  call void @llvm.lifetime.start.p0(i64 20, ptr nonnull %7)
  %8 = bitcast ptr %y.i to ptr
  call void @llvm.lifetime.start.p0(i64 20, ptr nonnull %8)
  %x.coerce0.fca.0.0.gep.i = getelementptr inbounds %struct.SS, ptr %x.i, i64 0, i32 0, i64 0, i32 0
  store i32 %agg.tmp24.sroa.0.0.copyload, ptr %x.coerce0.fca.0.0.gep.i, align 4
  %x.coerce0.fca.0.1.gep.i = getelementptr inbounds %struct.SS, ptr %x.i, i64 0, i32 0, i64 0, i32 1
  store i32 %agg.tmp24.sroa.2.0.copyload, ptr %x.coerce0.fca.0.1.gep.i, align 4
  %x.coerce0.fca.1.0.gep.i = getelementptr inbounds %struct.SS, ptr %x.i, i64 0, i32 0, i64 1, i32 0
  store i32 %agg.tmp24.sroa.3.0.copyload, ptr %x.coerce0.fca.1.0.gep.i, align 4
  %x.coerce0.fca.1.1.gep.i = getelementptr inbounds %struct.SS, ptr %x.i, i64 0, i32 0, i64 1, i32 1
  store i32 %agg.tmp24.sroa.4.0.copyload, ptr %x.coerce0.fca.1.1.gep.i, align 4
  %y.coerce0.fca.0.0.gep.i = getelementptr inbounds %struct.SS, ptr %y.i, i64 0, i32 0, i64 0, i32 0
  store i32 %.fca.0.0.extract, ptr %y.coerce0.fca.0.0.gep.i, align 4
  %y.coerce0.fca.0.1.gep.i = getelementptr inbounds %struct.SS, ptr %y.i, i64 0, i32 0, i64 0, i32 1
  store i32 %.fca.0.1.extract, ptr %y.coerce0.fca.0.1.gep.i, align 4
  %y.coerce0.fca.1.0.gep.i = getelementptr inbounds %struct.SS, ptr %y.i, i64 0, i32 0, i64 1, i32 0
  store i32 %.fca.1.0.extract, ptr %y.coerce0.fca.1.0.gep.i, align 4
  %y.coerce0.fca.1.1.gep.i = getelementptr inbounds %struct.SS, ptr %y.i, i64 0, i32 0, i64 1, i32 1
  store i32 %.fca.1.1.extract, ptr %y.coerce0.fca.1.1.gep.i, align 4
  %cmp.i = icmp eq i32 %agg.tmp24.sroa.5.0.copyload, %newret89
  %cond.i = zext i1 %cmp.i to i32
  br label %for.body.i

for.body.i:                                       ; preds = %for.body.i, %for.cond.cleanup8
  %cmp2.i = phi i1 [ true, %for.cond.cleanup8 ], [ false, %for.body.i ]
  %i.031.i = phi i32 [ 0, %for.cond.cleanup8 ], [ 1, %for.body.i ]
  %r.030.i = phi i32 [ %cond.i, %for.cond.cleanup8 ], [ %add20.i, %for.body.i ]
  %idxprom.i = zext i32 %i.031.i to i64
  %x3.i = getelementptr inbounds %struct.SS, ptr %x.i, i64 0, i32 0, i64 %idxprom.i, i32 0
  %9 = load i32, ptr %x3.i, align 4, !tbaa !47
  %x7.i = getelementptr inbounds %struct.SS, ptr %y.i, i64 0, i32 0, i64 %idxprom.i, i32 0
  %10 = load i32, ptr %x7.i, align 4, !tbaa !47
  %cmp8.i = icmp eq i32 %9, %10
  %cond9.i = zext i1 %cmp8.i to i32
  %add.i91 = add i32 %r.030.i, %cond9.i
  %y13.i = getelementptr inbounds %struct.SS, ptr %x.i, i64 0, i32 0, i64 %idxprom.i, i32 1
  %11 = load i32, ptr %y13.i, align 4, !tbaa !49
  %y17.i = getelementptr inbounds %struct.SS, ptr %y.i, i64 0, i32 0, i64 %idxprom.i, i32 1
  %12 = load i32, ptr %y17.i, align 4, !tbaa !49
  %cmp18.i = icmp eq i32 %11, %12
  %cond19.i = zext i1 %cmp18.i to i32
  %add20.i = add i32 %add.i91, %cond19.i
  br i1 %cmp2.i, label %for.body.i, label %_ZL3eqS2SSS_.exit, !llvm.loop !50

_ZL3eqS2SSS_.exit:                                ; preds = %for.body.i
  call void @llvm.lifetime.end.p0(i64 20, ptr nonnull %7)
  call void @llvm.lifetime.end.p0(i64 20, ptr nonnull %8)
  %mul = mul i32 %add20.i, 1000
  %mul.i92 = shl i32 %agg.tmp24.sroa.2.0.copyload, 1
  %mul7.i93 = mul i32 %agg.tmp24.sroa.3.0.copyload, 3
  %mul12.i94 = shl i32 %agg.tmp24.sroa.4.0.copyload, 2
  %add.i95 = add i32 %mul.i92, %agg.tmp24.sroa.0.0.copyload
  %add8.i96 = add i32 %add.i95, %mul7.i93
  %add13.i97 = add i32 %add8.i96, %agg.tmp24.sroa.5.0.copyload
  %add14.i98 = add i32 %add13.i97, %mul12.i94
  %add29 = add i32 %add14.i98, %mul
  %arrayidx30 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add29, ptr addrspace(1) %arrayidx30, align 4, !tbaa !22, !alias.scope !45, !noalias !46
  call void @llvm.lifetime.end.p0(i64 20, ptr nonnull %3) #4
  call void @llvm.lifetime.end.p0(i64 20, ptr nonnull %0) #4
  ret void

for.body9:                                        ; preds = %for.body9, %for.cond.cleanup
  %i5.0100 = phi i32 [ 0, %for.cond.cleanup ], [ %inc16, %for.body9 ]
  %add10 = add nuw nsw i32 %i5.0100, 64
  %idxprom11 = zext i32 %add10 to i64
  %arrayidx12 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 %idxprom11
  %13 = load i8, ptr addrspace(1) %arrayidx12, align 1, !tbaa !34, !alias.scope !35, !noalias !36
  %idxprom13 = zext i32 %i5.0100 to i64
  %arrayidx14 = getelementptr inbounds i8, ptr %3, i64 %idxprom13
  store i8 %13, ptr %arrayidx14, align 1, !tbaa !34
  %inc16 = add nuw nsw i32 %i5.0100, 1
  %exitcond101.not = icmp eq i32 %inc16, 20
  br i1 %exitcond101.not, label %for.cond.cleanup8, label %for.body9, !llvm.loop !51
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(none)
define internal fastcc { [2 x %struct.Inner], i32 } @_ZL5bumpS2SSj([2 x %struct.Inner] %x.coerce0, i32 %x.coerce1, i32 noundef %d) unnamed_addr #1 {
entry:
  %x = alloca %struct.SS, align 4
  %x.coerce0.fca.0.0.extract = extractvalue [2 x %struct.Inner] %x.coerce0, 0, 0
  %x.coerce0.fca.0.0.gep = getelementptr inbounds %struct.SS, ptr %x, i64 0, i32 0, i64 0, i32 0
  store i32 %x.coerce0.fca.0.0.extract, ptr %x.coerce0.fca.0.0.gep, align 4
  %x.coerce0.fca.0.1.extract = extractvalue [2 x %struct.Inner] %x.coerce0, 0, 1
  %x.coerce0.fca.0.1.gep = getelementptr inbounds %struct.SS, ptr %x, i64 0, i32 0, i64 0, i32 1
  store i32 %x.coerce0.fca.0.1.extract, ptr %x.coerce0.fca.0.1.gep, align 4
  %x.coerce0.fca.1.0.extract = extractvalue [2 x %struct.Inner] %x.coerce0, 1, 0
  %x.coerce0.fca.1.0.gep = getelementptr inbounds %struct.SS, ptr %x, i64 0, i32 0, i64 1, i32 0
  store i32 %x.coerce0.fca.1.0.extract, ptr %x.coerce0.fca.1.0.gep, align 4
  %x.coerce0.fca.1.1.extract = extractvalue [2 x %struct.Inner] %x.coerce0, 1, 1
  %x.coerce0.fca.1.1.gep = getelementptr inbounds %struct.SS, ptr %x, i64 0, i32 0, i64 1, i32 1
  store i32 %x.coerce0.fca.1.1.extract, ptr %x.coerce0.fca.1.1.gep, align 4
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %add7 = add i32 %d, %x.coerce1
  %retval.sroa.0.0.copyload = load i32, ptr %x.coerce0.fca.0.0.gep, align 4, !tbaa.struct !33
  %retval.sroa.2.0.copyload = load i32, ptr %x.coerce0.fca.0.1.gep, align 4, !tbaa.struct !39
  %retval.sroa.3.0.copyload = load i32, ptr %x.coerce0.fca.1.0.gep, align 4, !tbaa.struct !40
  %retval.sroa.4.0.copyload = load i32, ptr %x.coerce0.fca.1.1.gep, align 4, !tbaa.struct !41
  %0 = insertvalue [2 x %struct.Inner] poison, i32 %retval.sroa.0.0.copyload, 0, 0
  %1 = insertvalue [2 x %struct.Inner] %0, i32 %retval.sroa.2.0.copyload, 0, 1
  %2 = insertvalue [2 x %struct.Inner] %1, i32 %retval.sroa.3.0.copyload, 1, 0
  %oldret = insertvalue [2 x %struct.Inner] %2, i32 %retval.sroa.4.0.copyload, 1, 1
  %newret = insertvalue { [2 x %struct.Inner], i32 } undef, [2 x %struct.Inner] %oldret, 0
  %newret2 = insertvalue { [2 x %struct.Inner], i32 } %newret, i32 %add7, 1
  ret { [2 x %struct.Inner], i32 } %newret2

for.body:                                         ; preds = %for.body, %entry
  %cmp = phi i1 [ true, %entry ], [ false, %for.body ]
  %i.03 = phi i32 [ 0, %entry ], [ 1, %for.body ]
  %add = add i32 %i.03, %d
  %idxprom = zext i32 %i.03 to i64
  %x1 = getelementptr inbounds %struct.SS, ptr %x, i64 0, i32 0, i64 %idxprom, i32 0
  %3 = load i32, ptr %x1, align 4, !tbaa !47
  %add2 = add i32 %add, %3
  store i32 %add2, ptr %x1, align 4, !tbaa !47
  %add3 = add nuw nsw i32 %i.03, 1
  %shl = shl i32 %d, %add3
  %y = getelementptr inbounds %struct.SS, ptr %x, i64 0, i32 0, i64 %idxprom, i32 1
  %4 = load i32, ptr %y, align 4, !tbaa !49
  %xor = xor i32 %4, %shl
  store i32 %xor, ptr %y, align 4, !tbaa !49
  br i1 %cmp, label %for.body, label %for.cond.cleanup, !llvm.loop !52
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #2

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #2

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p2.i64(ptr noalias nocapture writeonly, ptr addrspace(2) noalias nocapture readonly, i64, i1 immarg) #3

attributes #0 = { convergent mustprogress nofree nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(none) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #4 = { nounwind }
attributes #5 = { nobuiltin "no-builtins" }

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
!14 = !{ptr @q08, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q08)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(4)"}
!33 = !{i64 0, i64 16, !34, i64 16, i64 4, !22}
!34 = !{!24, !24, i64 0}
!35 = !{!32}
!36 = !{!30, !31, !27}
!37 = distinct !{!37, !38}
!38 = !{!"llvm.loop.mustprogress"}
!39 = !{i64 0, i64 12, !34, i64 12, i64 4, !22}
!40 = !{i64 0, i64 8, !34, i64 8, i64 4, !22}
!41 = !{i64 0, i64 4, !34, i64 4, i64 4, !22}
!42 = !{i64 0, i64 4, !22}
!43 = !{!30}
!44 = !{!31, !27, !32}
!45 = !{!31}
!46 = !{!30, !27, !32}
!47 = !{!48, !23, i64 0}
!48 = !{!"_ZTS5Inner", !23, i64 0, !23, i64 4}
!49 = !{!48, !23, i64 4}
!50 = distinct !{!50, !38}
!51 = distinct !{!51, !38}
!52 = distinct !{!52, !38}

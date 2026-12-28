; ModuleID = 'nvmtl-air'
source_filename = "q02"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.S1 = type { i32, [4 x i32], [4 x i8] }

; Function Attrs: convergent mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @q02(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %x = alloca [5 x %struct.S1], align 4
  %0 = bitcast ptr %x to ptr
  call void @llvm.lifetime.start.p0(i64 120, ptr nonnull %0) #5
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %idxprom1 = zext i32 %1 to i64
  %arrayidx2 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom1
  %add3 = add i32 %1, 3
  %rem = urem i32 %add3, 5
  %idxprom4 = zext i32 %rem to i64
  %arrayidx5 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom4
  %2 = bitcast ptr %arrayidx5 to ptr
  %3 = bitcast ptr %arrayidx2 to ptr
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(24) %2, ptr noundef nonnull align 4 dereferenceable(24) %3, i64 24, i1 false), !tbaa.struct !33
  %add10 = add i32 %1, 1
  %rem11 = urem i32 %add10, 5
  %idxprom12 = zext i32 %rem11 to i64
  %arrayidx13 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom12
  %4 = bitcast ptr %arrayidx13 to ptr
  call void @llvm.memmove.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(24) %4, ptr noundef nonnull align 4 dereferenceable(24) %3, i64 24, i1 false)
  %mul = mul i32 %1, 13
  %add14 = add i32 %mul, 70
  %and = and i32 %add14, 255
  %idxprom15 = zext i32 %and to i64
  %arrayidx16 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom15
  %5 = load i8, ptr addrspace(1) %arrayidx16, align 1, !tbaa !34, !alias.scope !35, !noalias !36
  %arrayidx22 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom12, i32 2, i64 0
  store i8 %5, ptr %arrayidx22, align 4, !tbaa !34
  br label %for.body27

for.body:                                         ; preds = %for.body, %entry
  %i.095 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add = add nuw nsw i32 %i.095, 10
  %call = tail call fastcc { i32, [4 x i32], [4 x i8] } @_ZL5make1PU9MTLdeviceKhPU9MTLdeviceKjjj(ptr addrspace(1) noundef %a, ptr addrspace(1) noundef %b, i32 noundef %add, i32 noundef %1) #6, !alias.scope !37, !noalias !38
  %newret = extractvalue { i32, [4 x i32], [4 x i8] } %call, 0
  %newret91 = extractvalue { i32, [4 x i32], [4 x i8] } %call, 1
  %newret93 = extractvalue { i32, [4 x i32], [4 x i8] } %call, 2
  %.fca.0.extract = extractvalue [4 x i32] %newret91, 0
  %.fca.1.extract = extractvalue [4 x i32] %newret91, 1
  %.fca.2.extract = extractvalue [4 x i32] %newret91, 2
  %.fca.3.extract = extractvalue [4 x i32] %newret91, 3
  %.fca.0.extract62 = extractvalue [4 x i8] %newret93, 0
  %.fca.1.extract64 = extractvalue [4 x i8] %newret93, 1
  %.fca.2.extract66 = extractvalue [4 x i8] %newret93, 2
  %.fca.3.extract68 = extractvalue [4 x i8] %newret93, 3
  %idxprom = zext i32 %i.095 to i64
  %ref.tmp.sroa.0.0..sroa_idx = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom, i32 0
  store i32 %newret, ptr %ref.tmp.sroa.0.0..sroa_idx, align 4, !tbaa.struct !33
  %ref.tmp.sroa.4.0..sroa_idx71 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom, i32 1, i64 0
  store i32 %.fca.0.extract, ptr %ref.tmp.sroa.4.0..sroa_idx71, align 4, !tbaa.struct !39
  %ref.tmp.sroa.5.0..sroa_idx73 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom, i32 1, i64 1
  store i32 %.fca.1.extract, ptr %ref.tmp.sroa.5.0..sroa_idx73, align 4, !tbaa.struct !40
  %ref.tmp.sroa.6.0..sroa_idx75 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom, i32 1, i64 2
  store i32 %.fca.2.extract, ptr %ref.tmp.sroa.6.0..sroa_idx75, align 4, !tbaa.struct !41
  %ref.tmp.sroa.7.0..sroa_idx77 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom, i32 1, i64 3
  store i32 %.fca.3.extract, ptr %ref.tmp.sroa.7.0..sroa_idx77, align 4, !tbaa.struct !42
  %ref.tmp.sroa.8.0..sroa_idx = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom, i32 2, i64 0
  store i8 %.fca.0.extract62, ptr %ref.tmp.sroa.8.0..sroa_idx, align 4, !tbaa.struct !43
  %ref.tmp.sroa.9.0..sroa_idx = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom, i32 2, i64 1
  store i8 %.fca.1.extract64, ptr %ref.tmp.sroa.9.0..sroa_idx, align 1, !tbaa.struct !44
  %ref.tmp.sroa.10.0..sroa_idx = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom, i32 2, i64 2
  store i8 %.fca.2.extract66, ptr %ref.tmp.sroa.10.0..sroa_idx, align 2, !tbaa.struct !45
  %ref.tmp.sroa.11.0..sroa_idx = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom, i32 2, i64 3
  store i8 %.fca.3.extract68, ptr %ref.tmp.sroa.11.0..sroa_idx, align 1, !tbaa.struct !46
  %inc = add nuw nsw i32 %i.095, 1
  %exitcond.not = icmp eq i32 %inc, 5
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !47

for.cond.cleanup26:                               ; preds = %for.body27
  %6 = extractelement <2 x i32> %add33, i64 0
  store i32 %6, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !49, !noalias !50
  %7 = extractelement <2 x i32> %add33, i64 1
  %arrayidx38 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %7, ptr addrspace(1) %arrayidx38, align 4, !tbaa !22, !alias.scope !49, !noalias !50
  call void @llvm.lifetime.end.p0(i64 120, ptr nonnull %0) #5
  ret void

for.body27:                                       ; preds = %for.body27, %for.cond.cleanup
  %acc.097 = phi <2 x i32> [ zeroinitializer, %for.cond.cleanup ], [ %add33, %for.body27 ]
  %i23.096 = phi i32 [ 0, %for.cond.cleanup ], [ %inc35, %for.body27 ]
  %idxprom28 = zext i32 %i23.096 to i64
  %agg.tmp.sroa.0.0..sroa_idx = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom28, i32 0
  %agg.tmp.sroa.0.0.copyload = load i32, ptr %agg.tmp.sroa.0.0..sroa_idx, align 4, !tbaa.struct !33
  %agg.tmp.sroa.2.0..sroa_idx51 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom28, i32 1, i64 0
  %agg.tmp.sroa.2.0.copyload = load i32, ptr %agg.tmp.sroa.2.0..sroa_idx51, align 4, !tbaa.struct !39
  %agg.tmp.sroa.3.0..sroa_idx52 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom28, i32 1, i64 1
  %agg.tmp.sroa.3.0.copyload = load i32, ptr %agg.tmp.sroa.3.0..sroa_idx52, align 4, !tbaa.struct !40
  %agg.tmp.sroa.4.0..sroa_idx53 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom28, i32 1, i64 2
  %agg.tmp.sroa.4.0.copyload = load i32, ptr %agg.tmp.sroa.4.0..sroa_idx53, align 4, !tbaa.struct !41
  %agg.tmp.sroa.5.0..sroa_idx54 = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom28, i32 1, i64 3
  %agg.tmp.sroa.5.0.copyload = load i32, ptr %agg.tmp.sroa.5.0..sroa_idx54, align 4, !tbaa.struct !42
  %agg.tmp.sroa.6.0..sroa_idx = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom28, i32 2, i64 0
  %agg.tmp.sroa.6.0.copyload = load i8, ptr %agg.tmp.sroa.6.0..sroa_idx, align 4, !tbaa.struct !43
  %agg.tmp.sroa.7.0..sroa_idx = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom28, i32 2, i64 1
  %agg.tmp.sroa.7.0.copyload = load i8, ptr %agg.tmp.sroa.7.0..sroa_idx, align 1, !tbaa.struct !44
  %agg.tmp.sroa.8.0..sroa_idx = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom28, i32 2, i64 2
  %agg.tmp.sroa.8.0.copyload = load i8, ptr %agg.tmp.sroa.8.0..sroa_idx, align 2, !tbaa.struct !45
  %agg.tmp.sroa.9.0..sroa_idx = getelementptr inbounds [5 x %struct.S1], ptr %x, i64 0, i64 %idxprom28, i32 2, i64 3
  %agg.tmp.sroa.9.0.copyload = load i8, ptr %agg.tmp.sroa.9.0..sroa_idx, align 1, !tbaa.struct !46
  %mul.i = mul i32 %agg.tmp.sroa.2.0.copyload, 3
  %add.i = add i32 %mul.i, %agg.tmp.sroa.0.0.copyload
  %mul3.i = mul i32 %agg.tmp.sroa.3.0.copyload, 5
  %add4.i = add i32 %add.i, %mul3.i
  %mul7.i = mul i32 %agg.tmp.sroa.4.0.copyload, 7
  %add8.i = add i32 %add4.i, %mul7.i
  %mul11.i = mul i32 %agg.tmp.sroa.5.0.copyload, 11
  %add12.i = add i32 %add8.i, %mul11.i
  %conv.i = zext i8 %agg.tmp.sroa.6.0.copyload to i32
  %mul14.i = mul nuw nsw i32 %conv.i, 13
  %add15.i = add i32 %add12.i, %mul14.i
  %conv18.i = zext i8 %agg.tmp.sroa.7.0.copyload to i32
  %mul19.i = mul nuw nsw i32 %conv18.i, 17
  %add20.i = add i32 %add15.i, %mul19.i
  %conv23.i = zext i8 %agg.tmp.sroa.8.0.copyload to i32
  %mul24.i = mul nuw nsw i32 %conv23.i, 19
  %add25.i = add i32 %add20.i, %mul24.i
  %conv28.i = zext i8 %agg.tmp.sroa.9.0.copyload to i32
  %mul29.i = mul nuw nsw i32 %conv28.i, 23
  %add30.i = add i32 %add25.i, %mul29.i
  %vecinit.i = insertelement <2 x i32> undef, i32 %add30.i, i64 0
  %mul32.i = mul i32 %agg.tmp.sroa.0.0.copyload, 101
  %mul35.i = mul i32 %agg.tmp.sroa.2.0.copyload, 103
  %add36.i = add i32 %mul35.i, %mul32.i
  %mul39.i = mul i32 %agg.tmp.sroa.3.0.copyload, 107
  %add40.i = add i32 %add36.i, %mul39.i
  %mul43.i = mul i32 %agg.tmp.sroa.4.0.copyload, 109
  %add44.i = add i32 %add40.i, %mul43.i
  %mul47.i = mul i32 %agg.tmp.sroa.5.0.copyload, 113
  %add48.i = add i32 %add44.i, %mul47.i
  %mul52.i = mul nuw nsw i32 %conv.i, 127
  %add53.i = add i32 %add48.i, %mul52.i
  %mul57.i = mul nuw nsw i32 %conv18.i, 131
  %add58.i = add i32 %add53.i, %mul57.i
  %mul62.i = mul nuw nsw i32 %conv23.i, 137
  %add63.i = add i32 %add58.i, %mul62.i
  %mul67.i = mul nuw nsw i32 %conv28.i, 139
  %add68.i = add i32 %add63.i, %mul67.i
  %vecinit69.i = insertelement <2 x i32> %vecinit.i, i32 %add68.i, i64 1
  %add31 = add nuw nsw i32 %i23.096, 2
  %splat.splatinsert = insertelement <2 x i32> poison, i32 %add31, i64 0
  %splat.splat = shufflevector <2 x i32> %splat.splatinsert, <2 x i32> poison, <2 x i32> zeroinitializer
  %mul32 = mul <2 x i32> %vecinit69.i, %splat.splat
  %add33 = add <2 x i32> %mul32, %acc.097
  %inc35 = add nuw nsw i32 %i23.096, 1
  %exitcond98.not = icmp eq i32 %inc35, 5
  br i1 %exitcond98.not, label %for.cond.cleanup26, label %for.body27, !llvm.loop !51
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(argmem: read)
define internal fastcc { i32, [4 x i32], [4 x i8] } @_ZL5make1PU9MTLdeviceKhPU9MTLdeviceKjjj(ptr addrspace(1) nocapture noundef readonly %a, ptr addrspace(1) nocapture noundef readonly %b, i32 noundef %seed, i32 noundef %c) unnamed_addr #1 {
entry:
  %retval = alloca %struct.S1, align 4
  %0 = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 1
  %1 = bitcast ptr %0 to ptr
  call void @llvm.memset.p0.i64(ptr noundef nonnull align 4 dereferenceable(24) %1, i8 0, i64 20, i1 false)
  %mul = mul i32 %seed, 5
  %mul1 = mul i32 %c, 3
  %add = add i32 %mul, 1
  %add2 = add i32 %add, %mul1
  %and = and i32 %add2, 63
  %idxprom = zext i32 %and to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %2 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22
  %mul3 = mul i32 %seed, 11
  %mul4 = mul i32 %c, 7
  %add5 = add i32 %mul4, %mul3
  %and6 = and i32 %add5, 255
  %idxprom7 = zext i32 %and6 to i64
  %arrayidx8 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom7
  %3 = load i8, ptr addrspace(1) %arrayidx8, align 1, !tbaa !34
  %conv = zext i8 %3 to i32
  %add9 = add i32 %2, %conv
  %k = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 0
  store i32 %add9, ptr %k, align 4, !tbaa !52
  %mul10 = mul i32 %seed, 7
  %mul13 = mul i32 %c, 5
  %mul19 = mul i32 %seed, 13
  %mul32 = mul i32 %seed, 19
  %mul35 = mul i32 %c, 29
  %add12 = add i32 %mul10, 2
  %add14 = add i32 %add12, %mul13
  %add21 = add i32 %mul19, %c
  %add34 = add i32 %mul35, %mul32
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %.fca.1.0.gep = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 1, i64 0
  %.fca.1.0.load = load i32, ptr %.fca.1.0.gep, align 4
  %.fca.1.1.gep = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 1, i64 1
  %.fca.1.1.load = load i32, ptr %.fca.1.1.gep, align 4
  %.fca.1.2.gep = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 1, i64 2
  %.fca.1.2.load = load i32, ptr %.fca.1.2.gep, align 4
  %.fca.1.3.gep = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 1, i64 3
  %.fca.1.3.load = load i32, ptr %.fca.1.3.gep, align 4
  %.fca.2.0.gep = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 2, i64 0
  %.fca.2.0.load = load i8, ptr %.fca.2.0.gep, align 4
  %.fca.2.1.gep = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 2, i64 1
  %.fca.2.1.load = load i8, ptr %.fca.2.1.gep, align 1
  %.fca.2.2.gep = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 2, i64 2
  %.fca.2.2.load = load i8, ptr %.fca.2.2.gep, align 2
  %.fca.2.3.gep = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 2, i64 3
  %.fca.2.3.load = load i8, ptr %.fca.2.3.gep, align 1
  %newret = insertvalue { i32, [4 x i32], [4 x i8] } undef, i32 %add9, 0
  %4 = insertvalue [4 x i32] poison, i32 %.fca.1.0.load, 0
  %5 = insertvalue [4 x i32] %4, i32 %.fca.1.1.load, 1
  %6 = insertvalue [4 x i32] %5, i32 %.fca.1.2.load, 2
  %oldret1 = insertvalue [4 x i32] %6, i32 %.fca.1.3.load, 3
  %newret2 = insertvalue { i32, [4 x i32], [4 x i8] } %newret, [4 x i32] %oldret1, 1
  %7 = insertvalue [4 x i8] poison, i8 %.fca.2.0.load, 0
  %8 = insertvalue [4 x i8] %7, i8 %.fca.2.1.load, 1
  %9 = insertvalue [4 x i8] %8, i8 %.fca.2.2.load, 2
  %oldret3 = insertvalue [4 x i8] %9, i8 %.fca.2.3.load, 3
  %newret4 = insertvalue { i32, [4 x i32], [4 x i8] } %newret2, [4 x i8] %oldret3, 2
  ret { i32, [4 x i32], [4 x i8] } %newret4

for.body:                                         ; preds = %for.body, %entry
  %i.05 = phi i32 [ 0, %entry ], [ %add27, %for.body ]
  %mul11 = mul nuw nsw i32 %i.05, 9
  %add15 = add i32 %add14, %mul11
  %and16 = and i32 %add15, 63
  %idxprom17 = zext i32 %and16 to i64
  %arrayidx18 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom17
  %10 = load i32, ptr addrspace(1) %arrayidx18, align 4, !tbaa !22
  %mul20 = mul nuw nsw i32 %i.05, 17
  %add22 = add i32 %add21, %mul20
  %and23 = and i32 %add22, 255
  %idxprom24 = zext i32 %and23 to i64
  %arrayidx25 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom24
  %11 = load i8, ptr addrspace(1) %arrayidx25, align 1, !tbaa !34
  %conv26 = zext i8 %11 to i32
  %add27 = add nuw nsw i32 %i.05, 1
  %mul28 = mul nuw nsw i32 %add27, %conv26
  %add29 = add i32 %mul28, %10
  %idxprom30 = zext i32 %i.05 to i64
  %arrayidx31 = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 1, i64 %idxprom30
  store i32 %add29, ptr %arrayidx31, align 4, !tbaa !22
  %mul33 = mul nuw nsw i32 %i.05, 23
  %add36 = add i32 %add34, %mul33
  %and37 = and i32 %add36, 255
  %idxprom38 = zext i32 %and37 to i64
  %arrayidx39 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom38
  %12 = load i8, ptr addrspace(1) %arrayidx39, align 1, !tbaa !34
  %arrayidx42 = getelementptr inbounds %struct.S1, ptr %retval, i64 0, i32 2, i64 %idxprom30
  store i8 %12, ptr %arrayidx42, align 1, !tbaa !34
  %exitcond.not = icmp eq i32 %add27, 4
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !54
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #2

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: write)
declare void @llvm.memset.p0.i64(ptr nocapture writeonly, i8, i64, i1 immarg) #3

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memmove.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg) #4

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg) #4

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #2

attributes #0 = { convergent mustprogress nofree nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="64" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nosync nounwind willreturn memory(argmem: read) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nocallback nofree nounwind willreturn memory(argmem: write) }
attributes #4 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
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
!14 = !{ptr @q02, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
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
!28 = distinct !{!28, !"air-alias-scopes(q02)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(1)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(2)"}
!33 = !{i64 0, i64 4, !22, i64 4, i64 16, !34, i64 20, i64 4, !34}
!34 = !{!24, !24, i64 0}
!35 = !{!30}
!36 = !{!31, !32, !27}
!37 = !{!30, !31}
!38 = !{!32, !27}
!39 = !{i64 0, i64 16, !34, i64 16, i64 4, !34}
!40 = !{i64 0, i64 12, !34, i64 12, i64 4, !34}
!41 = !{i64 0, i64 8, !34, i64 8, i64 4, !34}
!42 = !{i64 0, i64 4, !34, i64 4, i64 4, !34}
!43 = !{i64 0, i64 4, !34}
!44 = !{i64 0, i64 3, !34}
!45 = !{i64 0, i64 2, !34}
!46 = !{i64 0, i64 1, !34}
!47 = distinct !{!47, !48}
!48 = !{!"llvm.loop.mustprogress"}
!49 = !{!32}
!50 = !{!30, !31, !27}
!51 = distinct !{!51, !48}
!52 = !{!53, !23, i64 0}
!53 = !{!"_ZTS2S1", !23, i64 0, !24, i64 4, !24, i64 20}
!54 = distinct !{!54, !48}

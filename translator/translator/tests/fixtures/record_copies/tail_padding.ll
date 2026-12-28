; ModuleID = 'nvmtl-air'
source_filename = "q09"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.SC = type { [5 x i8], i32 }

@_ZL2kC = internal unnamed_addr addrspace(2) constant [4 x %struct.SC] [%struct.SC { [5 x i8] c"\0A\14\1E(2", i32 21 }, %struct.SC { [5 x i8] c"\C8\D2\DC\E6\F0", i32 22 }, %struct.SC { [5 x i8] c"\01\03\05\07\09", i32 23 }, %struct.SC { [5 x i8] c"\FF\00\80@ ", i32 24 }], align 4

; Function Attrs: convergent mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @q09(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %x.i135 = alloca %struct.SC, align 4
  %x.i119 = alloca %struct.SC, align 4
  %y.i = alloca %struct.SC, align 4
  %x.i = alloca %struct.SC, align 4
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %idxprom = zext i32 %0 to i64
  %x.sroa.0.0..sroa_idx = getelementptr inbounds [4 x %struct.SC], ptr addrspace(2) @_ZL2kC, i64 0, i64 %idxprom, i32 0, i64 0
  %x.sroa.0.0.copyload = load i8, ptr addrspace(2) %x.sroa.0.0..sroa_idx, align 4, !tbaa.struct !33
  %x.sroa.8.0..sroa_idx = getelementptr inbounds [4 x %struct.SC], ptr addrspace(2) @_ZL2kC, i64 0, i64 %idxprom, i32 0, i64 1
  %x.sroa.8.0.copyload = load i8, ptr addrspace(2) %x.sroa.8.0..sroa_idx, align 1, !tbaa.struct !35
  %x.sroa.12.0..sroa_idx = getelementptr inbounds [4 x %struct.SC], ptr addrspace(2) @_ZL2kC, i64 0, i64 %idxprom, i32 0, i64 2
  %x.sroa.12.0.copyload = load i8, ptr addrspace(2) %x.sroa.12.0..sroa_idx, align 2, !tbaa.struct !36
  %x.sroa.16.0..sroa_idx = getelementptr inbounds [4 x %struct.SC], ptr addrspace(2) @_ZL2kC, i64 0, i64 %idxprom, i32 0, i64 3
  %x.sroa.16.0.copyload = load i8, ptr addrspace(2) %x.sroa.16.0..sroa_idx, align 1, !tbaa.struct !37
  %x.sroa.20.0..sroa_idx = getelementptr inbounds [4 x %struct.SC], ptr addrspace(2) @_ZL2kC, i64 0, i64 %idxprom, i32 0, i64 4
  %x.sroa.20.0.copyload = load i8, ptr addrspace(2) %x.sroa.20.0..sroa_idx, align 4, !tbaa.struct !38
  %x.sroa.24.0..sroa_idx = getelementptr inbounds [4 x %struct.SC], ptr addrspace(2) @_ZL2kC, i64 0, i64 %idxprom, i32 0, i64 5
  %x.sroa.28.0..sroa_idx102 = getelementptr inbounds [4 x %struct.SC], ptr addrspace(2) @_ZL2kC, i64 0, i64 %idxprom, i32 1
  %x.sroa.28.0.copyload = load i32, ptr addrspace(2) %x.sroa.28.0..sroa_idx102, align 4, !tbaa.struct !39
  %add.ptr = getelementptr inbounds i8, ptr addrspace(1) %s, i64 96
  store i8 %x.sroa.0.0.copyload, ptr addrspace(1) %add.ptr, align 4, !tbaa.struct !33, !alias.scope !40, !noalias !41
  %1 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 97
  store i8 %x.sroa.8.0.copyload, ptr addrspace(1) %1, align 1, !tbaa.struct !35, !alias.scope !40, !noalias !41
  %2 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 98
  store i8 %x.sroa.12.0.copyload, ptr addrspace(1) %2, align 2, !tbaa.struct !36, !alias.scope !40, !noalias !41
  %3 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 99
  store i8 %x.sroa.16.0.copyload, ptr addrspace(1) %3, align 1, !tbaa.struct !37, !alias.scope !40, !noalias !41
  %4 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 100
  store i8 %x.sroa.20.0.copyload, ptr addrspace(1) %4, align 4, !tbaa.struct !38, !alias.scope !40, !noalias !41
  %5 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 101
  call void @llvm.memcpy.p1.p2.i64(ptr addrspace(1) noundef align 1 dereferenceable(3) %5, ptr addrspace(2) noundef align 1 dereferenceable(3) %x.sroa.24.0..sroa_idx, i64 3, i1 false)
  %x.sroa.28.0..sroa_idx103 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 104
  %6 = bitcast ptr addrspace(1) %x.sroa.28.0..sroa_idx103 to ptr addrspace(1)
  store i32 %x.sroa.28.0.copyload, ptr addrspace(1) %6, align 4, !tbaa.struct !39, !alias.scope !40, !noalias !41
  %arrayidx2 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %7 = load i8, ptr addrspace(1) %arrayidx2, align 1, !tbaa !34, !alias.scope !42, !noalias !43
  %conv = zext i8 %7 to i32
  %.fca.0.insert52 = insertvalue [5 x i8] poison, i8 %x.sroa.0.0.copyload, 0
  %.fca.1.insert53 = insertvalue [5 x i8] %.fca.0.insert52, i8 %x.sroa.8.0.copyload, 1
  %.fca.2.insert54 = insertvalue [5 x i8] %.fca.1.insert53, i8 %x.sroa.12.0.copyload, 2
  %.fca.3.insert55 = insertvalue [5 x i8] %.fca.2.insert54, i8 %x.sroa.16.0.copyload, 3
  %.fca.4.insert56 = insertvalue [5 x i8] %.fca.3.insert55, i8 %x.sroa.20.0.copyload, 4
  %call = tail call fastcc { [5 x i8], i32 } @_ZL5bumpC2SCj([5 x i8] %.fca.4.insert56, i32 %x.sroa.28.0.copyload, i32 noundef %conv) #4
  %newret115 = extractvalue { [5 x i8], i32 } %call, 0
  %newret117 = extractvalue { [5 x i8], i32 } %call, 1
  %call5 = tail call fastcc { [5 x i8], i32 } @_ZL5bumpC2SCj([5 x i8] %.fca.4.insert56, i32 %x.sroa.28.0.copyload, i32 noundef 1) #4
  %newret = extractvalue { [5 x i8], i32 } %call5, 0
  %8 = getelementptr inbounds %struct.SC, ptr %x.i, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 12, ptr nonnull %8)
  %x.coerce0.fca.0.extract.i = extractvalue [5 x i8] %newret115, 0
  store i8 %x.coerce0.fca.0.extract.i, ptr %8, align 4
  %x.coerce0.fca.1.extract.i = extractvalue [5 x i8] %newret115, 1
  %x.coerce0.fca.1.gep.i = getelementptr inbounds %struct.SC, ptr %x.i, i64 0, i32 0, i64 1
  store i8 %x.coerce0.fca.1.extract.i, ptr %x.coerce0.fca.1.gep.i, align 1
  %x.coerce0.fca.2.extract.i = extractvalue [5 x i8] %newret115, 2
  %x.coerce0.fca.2.gep.i = getelementptr inbounds %struct.SC, ptr %x.i, i64 0, i32 0, i64 2
  store i8 %x.coerce0.fca.2.extract.i, ptr %x.coerce0.fca.2.gep.i, align 2
  %x.coerce0.fca.3.extract.i = extractvalue [5 x i8] %newret115, 3
  %x.coerce0.fca.3.gep.i = getelementptr inbounds %struct.SC, ptr %x.i, i64 0, i32 0, i64 3
  store i8 %x.coerce0.fca.3.extract.i, ptr %x.coerce0.fca.3.gep.i, align 1
  %x.coerce0.fca.4.extract.i = extractvalue [5 x i8] %newret115, 4
  %x.coerce0.fca.4.gep.i = getelementptr inbounds %struct.SC, ptr %x.i, i64 0, i32 0, i64 4
  store i8 %x.coerce0.fca.4.extract.i, ptr %x.coerce0.fca.4.gep.i, align 4
  %9 = getelementptr inbounds %struct.SC, ptr %x.i, i64 0, i32 1
  store i32 %newret117, ptr %9, align 4
  br label %for.body.i

for.body.i:                                       ; preds = %for.body.i, %entry
  %i.09.i = phi i32 [ 0, %entry ], [ %add.i, %for.body.i ]
  %r.08.i = phi i32 [ %newret117, %entry ], [ %add1.i, %for.body.i ]
  %add.i = add nuw nsw i32 %i.09.i, 1
  %idxprom.i = zext i32 %i.09.i to i64
  %arrayidx.i = getelementptr inbounds %struct.SC, ptr %x.i, i64 0, i32 0, i64 %idxprom.i
  %10 = load i8, ptr %arrayidx.i, align 1, !tbaa !34
  %conv.i = zext i8 %10 to i32
  %mul.i = mul nuw nsw i32 %add.i, %conv.i
  %add1.i = add i32 %mul.i, %r.08.i
  %exitcond.not.i = icmp eq i32 %add.i, 5
  br i1 %exitcond.not.i, label %_ZL4sumC2SC.exit, label %for.body.i, !llvm.loop !44

_ZL4sumC2SC.exit:                                 ; preds = %for.body.i
  %newret113 = extractvalue { [5 x i8], i32 } %call5, 1
  call void @llvm.lifetime.end.p0(i64 12, ptr nonnull %8)
  store i32 %add1.i, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !46, !noalias !47
  %11 = getelementptr inbounds %struct.SC, ptr %x.i119, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 12, ptr nonnull %11)
  %12 = getelementptr inbounds %struct.SC, ptr %y.i, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 12, ptr nonnull %12)
  %x.coerce0.fca.0.extract.i120 = extractvalue [5 x i8] %newret, 0
  store i8 %x.coerce0.fca.0.extract.i120, ptr %11, align 4
  %x.coerce0.fca.1.extract.i122 = extractvalue [5 x i8] %newret, 1
  %x.coerce0.fca.1.gep.i123 = getelementptr inbounds %struct.SC, ptr %x.i119, i64 0, i32 0, i64 1
  store i8 %x.coerce0.fca.1.extract.i122, ptr %x.coerce0.fca.1.gep.i123, align 1
  %x.coerce0.fca.2.extract.i124 = extractvalue [5 x i8] %newret, 2
  %x.coerce0.fca.2.gep.i125 = getelementptr inbounds %struct.SC, ptr %x.i119, i64 0, i32 0, i64 2
  store i8 %x.coerce0.fca.2.extract.i124, ptr %x.coerce0.fca.2.gep.i125, align 2
  %x.coerce0.fca.3.extract.i126 = extractvalue [5 x i8] %newret, 3
  %x.coerce0.fca.3.gep.i127 = getelementptr inbounds %struct.SC, ptr %x.i119, i64 0, i32 0, i64 3
  store i8 %x.coerce0.fca.3.extract.i126, ptr %x.coerce0.fca.3.gep.i127, align 1
  %x.coerce0.fca.4.extract.i128 = extractvalue [5 x i8] %newret, 4
  %x.coerce0.fca.4.gep.i129 = getelementptr inbounds %struct.SC, ptr %x.i119, i64 0, i32 0, i64 4
  store i8 %x.coerce0.fca.4.extract.i128, ptr %x.coerce0.fca.4.gep.i129, align 4
  %13 = getelementptr inbounds %struct.SC, ptr %x.i119, i64 0, i32 1
  store i32 %newret113, ptr %13, align 4
  store i8 %x.coerce0.fca.0.extract.i, ptr %12, align 4
  %y.coerce0.fca.1.gep.i = getelementptr inbounds %struct.SC, ptr %y.i, i64 0, i32 0, i64 1
  store i8 %x.coerce0.fca.1.extract.i, ptr %y.coerce0.fca.1.gep.i, align 1
  %y.coerce0.fca.2.gep.i = getelementptr inbounds %struct.SC, ptr %y.i, i64 0, i32 0, i64 2
  store i8 %x.coerce0.fca.2.extract.i, ptr %y.coerce0.fca.2.gep.i, align 2
  %y.coerce0.fca.3.gep.i = getelementptr inbounds %struct.SC, ptr %y.i, i64 0, i32 0, i64 3
  store i8 %x.coerce0.fca.3.extract.i, ptr %y.coerce0.fca.3.gep.i, align 1
  %y.coerce0.fca.4.gep.i = getelementptr inbounds %struct.SC, ptr %y.i, i64 0, i32 0, i64 4
  store i8 %x.coerce0.fca.4.extract.i, ptr %y.coerce0.fca.4.gep.i, align 4
  %14 = getelementptr inbounds %struct.SC, ptr %y.i, i64 0, i32 1
  store i32 %newret117, ptr %14, align 4
  %cmp.i = icmp eq i32 %newret113, %newret117
  %cond.i = zext i1 %cmp.i to i32
  br label %for.body.i134

for.body.i134:                                    ; preds = %for.body.i134, %_ZL4sumC2SC.exit
  %i.016.i = phi i32 [ 0, %_ZL4sumC2SC.exit ], [ %inc.i, %for.body.i134 ]
  %r.015.i = phi i32 [ %cond.i, %_ZL4sumC2SC.exit ], [ %add.i132, %for.body.i134 ]
  %idxprom.i130 = zext i32 %i.016.i to i64
  %arrayidx.i131 = getelementptr inbounds %struct.SC, ptr %x.i119, i64 0, i32 0, i64 %idxprom.i130
  %15 = load i8, ptr %arrayidx.i131, align 1, !tbaa !34
  %arrayidx5.i = getelementptr inbounds %struct.SC, ptr %y.i, i64 0, i32 0, i64 %idxprom.i130
  %16 = load i8, ptr %arrayidx5.i, align 1, !tbaa !34
  %cmp7.i = icmp eq i8 %15, %16
  %cond8.i = zext i1 %cmp7.i to i32
  %add.i132 = add i32 %r.015.i, %cond8.i
  %inc.i = add nuw nsw i32 %i.016.i, 1
  %exitcond.not.i133 = icmp eq i32 %inc.i, 5
  br i1 %exitcond.not.i133, label %_ZL3eqC2SCS_.exit, label %for.body.i134, !llvm.loop !48

_ZL3eqC2SCS_.exit:                                ; preds = %for.body.i134
  call void @llvm.lifetime.end.p0(i64 12, ptr nonnull %11)
  call void @llvm.lifetime.end.p0(i64 12, ptr nonnull %12)
  %17 = getelementptr inbounds %struct.SC, ptr %x.i135, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 12, ptr nonnull %17)
  store i8 %x.coerce0.fca.0.extract.i120, ptr %17, align 4
  %x.coerce0.fca.1.gep.i139 = getelementptr inbounds %struct.SC, ptr %x.i135, i64 0, i32 0, i64 1
  store i8 %x.coerce0.fca.1.extract.i122, ptr %x.coerce0.fca.1.gep.i139, align 1
  %x.coerce0.fca.2.gep.i141 = getelementptr inbounds %struct.SC, ptr %x.i135, i64 0, i32 0, i64 2
  store i8 %x.coerce0.fca.2.extract.i124, ptr %x.coerce0.fca.2.gep.i141, align 2
  %x.coerce0.fca.3.gep.i143 = getelementptr inbounds %struct.SC, ptr %x.i135, i64 0, i32 0, i64 3
  store i8 %x.coerce0.fca.3.extract.i126, ptr %x.coerce0.fca.3.gep.i143, align 1
  %x.coerce0.fca.4.gep.i145 = getelementptr inbounds %struct.SC, ptr %x.i135, i64 0, i32 0, i64 4
  store i8 %x.coerce0.fca.4.extract.i128, ptr %x.coerce0.fca.4.gep.i145, align 4
  %18 = getelementptr inbounds %struct.SC, ptr %x.i135, i64 0, i32 1
  store i32 %newret113, ptr %18, align 4
  br label %for.body.i155

for.body.i155:                                    ; preds = %for.body.i155, %_ZL3eqC2SCS_.exit
  %i.09.i146 = phi i32 [ 0, %_ZL3eqC2SCS_.exit ], [ %add.i148, %for.body.i155 ]
  %r.08.i147 = phi i32 [ %newret113, %_ZL3eqC2SCS_.exit ], [ %add1.i153, %for.body.i155 ]
  %add.i148 = add nuw nsw i32 %i.09.i146, 1
  %idxprom.i149 = zext i32 %i.09.i146 to i64
  %arrayidx.i150 = getelementptr inbounds %struct.SC, ptr %x.i135, i64 0, i32 0, i64 %idxprom.i149
  %19 = load i8, ptr %arrayidx.i150, align 1, !tbaa !34
  %conv.i151 = zext i8 %19 to i32
  %mul.i152 = mul nuw nsw i32 %add.i148, %conv.i151
  %add1.i153 = add i32 %mul.i152, %r.08.i147
  %exitcond.not.i154 = icmp eq i32 %add.i148, 5
  br i1 %exitcond.not.i154, label %_ZL4sumC2SC.exit156, label %for.body.i155, !llvm.loop !44

_ZL4sumC2SC.exit156:                              ; preds = %for.body.i155
  %mul = mul i32 %add.i132, 100
  call void @llvm.lifetime.end.p0(i64 12, ptr nonnull %17)
  %add = add i32 %add1.i153, %mul
  %arrayidx14 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add, ptr addrspace(1) %arrayidx14, align 4, !tbaa !22, !alias.scope !46, !noalias !47
  ret void
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(none)
define internal fastcc { [5 x i8], i32 } @_ZL5bumpC2SCj([5 x i8] %x.coerce0, i32 %x.coerce1, i32 noundef %d) unnamed_addr #1 {
entry:
  %x = alloca %struct.SC, align 4
  %x.coerce0.fca.0.extract = extractvalue [5 x i8] %x.coerce0, 0
  %x.coerce0.fca.0.gep = getelementptr inbounds %struct.SC, ptr %x, i64 0, i32 0, i64 0
  store i8 %x.coerce0.fca.0.extract, ptr %x.coerce0.fca.0.gep, align 4
  %x.coerce0.fca.1.extract = extractvalue [5 x i8] %x.coerce0, 1
  %x.coerce0.fca.1.gep = getelementptr inbounds %struct.SC, ptr %x, i64 0, i32 0, i64 1
  store i8 %x.coerce0.fca.1.extract, ptr %x.coerce0.fca.1.gep, align 1
  %x.coerce0.fca.2.extract = extractvalue [5 x i8] %x.coerce0, 2
  %x.coerce0.fca.2.gep = getelementptr inbounds %struct.SC, ptr %x, i64 0, i32 0, i64 2
  store i8 %x.coerce0.fca.2.extract, ptr %x.coerce0.fca.2.gep, align 2
  %x.coerce0.fca.3.extract = extractvalue [5 x i8] %x.coerce0, 3
  %x.coerce0.fca.3.gep = getelementptr inbounds %struct.SC, ptr %x, i64 0, i32 0, i64 3
  store i8 %x.coerce0.fca.3.extract, ptr %x.coerce0.fca.3.gep, align 1
  %x.coerce0.fca.4.extract = extractvalue [5 x i8] %x.coerce0, 4
  %x.coerce0.fca.4.gep = getelementptr inbounds %struct.SC, ptr %x, i64 0, i32 0, i64 4
  store i8 %x.coerce0.fca.4.extract, ptr %x.coerce0.fca.4.gep, align 4
  %0 = getelementptr inbounds %struct.SC, ptr %x, i64 0, i32 1
  store i32 %x.coerce1, ptr %0, align 4
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %1 = load i32, ptr %0, align 4, !tbaa !49
  %xor = xor i32 %1, %d
  %retval.sroa.0.0.copyload = load i8, ptr %x.coerce0.fca.0.gep, align 4, !tbaa.struct !33
  %retval.sroa.2.0.copyload = load i8, ptr %x.coerce0.fca.1.gep, align 1, !tbaa.struct !35
  %retval.sroa.3.0.copyload = load i8, ptr %x.coerce0.fca.2.gep, align 2, !tbaa.struct !36
  %retval.sroa.4.0.copyload = load i8, ptr %x.coerce0.fca.3.gep, align 1, !tbaa.struct !37
  %retval.sroa.5.0.copyload = load i8, ptr %x.coerce0.fca.4.gep, align 4, !tbaa.struct !38
  %2 = insertvalue [5 x i8] poison, i8 %retval.sroa.0.0.copyload, 0
  %3 = insertvalue [5 x i8] %2, i8 %retval.sroa.2.0.copyload, 1
  %4 = insertvalue [5 x i8] %3, i8 %retval.sroa.3.0.copyload, 2
  %5 = insertvalue [5 x i8] %4, i8 %retval.sroa.4.0.copyload, 3
  %oldret = insertvalue [5 x i8] %5, i8 %retval.sroa.5.0.copyload, 4
  %newret = insertvalue { [5 x i8], i32 } undef, [5 x i8] %oldret, 0
  %newret2 = insertvalue { [5 x i8], i32 } %newret, i32 %xor, 1
  ret { [5 x i8], i32 } %newret2

for.body:                                         ; preds = %for.body, %entry
  %i.03 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %idxprom = zext i32 %i.03 to i64
  %arrayidx = getelementptr inbounds %struct.SC, ptr %x, i64 0, i32 0, i64 %idxprom
  %6 = load i8, ptr %arrayidx, align 1, !tbaa !34
  %add = add i32 %i.03, %d
  %7 = trunc i32 %add to i8
  %conv2 = add i8 %6, %7
  store i8 %conv2, ptr %arrayidx, align 1, !tbaa !34
  %inc = add nuw nsw i32 %i.03, 1
  %exitcond.not = icmp eq i32 %inc, 5
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !51
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #2

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #2

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p1.p2.i64(ptr addrspace(1) noalias nocapture writeonly, ptr addrspace(2) noalias nocapture readonly, i64, i1 immarg) #3

attributes #0 = { convergent mustprogress nofree nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(none) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #4 = { nobuiltin "no-builtins" }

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
!14 = !{ptr @q09, !15, !16}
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
!28 = distinct !{!28, !"air-alias-scopes(q09)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(4)"}
!33 = !{i64 0, i64 5, !34, i64 8, i64 4, !22}
!34 = !{!24, !24, i64 0}
!35 = !{i64 0, i64 4, !34, i64 7, i64 4, !22}
!36 = !{i64 0, i64 3, !34, i64 6, i64 4, !22}
!37 = !{i64 0, i64 2, !34, i64 5, i64 4, !22}
!38 = !{i64 0, i64 1, !34, i64 4, i64 4, !22}
!39 = !{i64 0, i64 4, !22}
!40 = !{!32}
!41 = !{!30, !31, !27}
!42 = !{!30}
!43 = !{!31, !27, !32}
!44 = distinct !{!44, !45}
!45 = !{!"llvm.loop.mustprogress"}
!46 = !{!31}
!47 = !{!30, !27, !32}
!48 = distinct !{!48, !45}
!49 = !{!50, !23, i64 8}
!50 = !{!"_ZTS2SC", !24, i64 0, !23, i64 8}
!51 = distinct !{!51, !45}

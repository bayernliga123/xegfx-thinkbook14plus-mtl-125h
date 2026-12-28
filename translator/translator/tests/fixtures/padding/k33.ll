; ModuleID = 'nvmtl-air'
source_filename = "k33"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.E = type { [5 x i8], i32, [3 x i16] }

; Function Attrs: mustprogress nofree nosync nounwind memory(argmem: write)
define void @k33(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %x = alloca [5 x %struct.E], align 4
  %y = alloca [5 x %struct.E], align 4
  %t0.sroa.20 = alloca [3 x i8], align 1
  %0 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 100, ptr nonnull %0) #3
  %1 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 100, ptr nonnull %1) #3
  %t0.sroa.20.0.sroa_idx796 = getelementptr inbounds [3 x i8], ptr %t0.sroa.20, i64 0, i64 0
  call void @llvm.lifetime.start.p0(i64 3, ptr nonnull %t0.sroa.20.0.sroa_idx796)
  %2 = load i32, ptr addrspace(2) %c, align 4, !tbaa !20, !alias.scope !24, !noalias !27
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %mul219 = mul i32 %2, 3
  %rem = urem i32 %mul219, 5
  %idxprom221 = zext i32 %rem to i64
  %t0.sroa.20.0..sroa_idx712 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom221, i32 0, i64 5
  %cmp223 = icmp eq i32 %2, 2
  br i1 %cmp223, label %if.then, label %if.else

for.body:                                         ; preds = %for.body, %entry
  %i.0850 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %mul = mul nuw nsw i32 %i.0850, 37
  %add = add i32 %mul, %2
  %3 = trunc i32 %add to i8
  %conv = add i8 %3, 100
  %idxprom = zext i32 %i.0850 to i64
  %arrayidx3 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 0, i64 0
  store i8 %conv, ptr %arrayidx3, align 4, !tbaa !29
  %4 = trunc i32 %add to i8
  %conv8 = add i8 %4, 105
  %arrayidx12 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 0, i64 1
  store i8 %conv8, ptr %arrayidx12, align 1, !tbaa !29
  %5 = trunc i32 %add to i8
  %conv17 = add i8 %5, 110
  %arrayidx21 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 0, i64 2
  store i8 %conv17, ptr %arrayidx21, align 2, !tbaa !29
  %6 = trunc i32 %add to i8
  %conv26 = add i8 %6, 115
  %arrayidx30 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 0, i64 3
  store i8 %conv26, ptr %arrayidx30, align 1, !tbaa !29
  %7 = trunc i32 %add to i8
  %conv35 = add i8 %7, 120
  %arrayidx39 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 0, i64 4
  store i8 %conv35, ptr %arrayidx39, align 4, !tbaa !29
  %add43 = add i32 %add, 125
  %k = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 1
  store i32 %add43, ptr %k, align 4, !tbaa !30
  %8 = trunc i32 %add to i16
  %conv50 = add i16 %8, 130
  %arrayidx53 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 2, i64 0
  store i16 %conv50, ptr %arrayidx53, align 4, !tbaa !32
  %9 = trunc i32 %add to i16
  %conv58 = add i16 %9, 135
  %arrayidx62 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 2, i64 1
  store i16 %conv58, ptr %arrayidx62, align 2, !tbaa !32
  %10 = trunc i32 %add to i16
  %conv67 = add i16 %10, 140
  %arrayidx71 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 2, i64 2
  store i16 %conv67, ptr %arrayidx71, align 4, !tbaa !32
  %11 = trunc i32 %add to i8
  %conv76 = add i8 %11, 40
  %arrayidx80 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 0, i64 0
  store i8 %conv76, ptr %arrayidx80, align 4, !tbaa !29
  %12 = trunc i32 %add to i8
  %conv85 = add i8 %12, 45
  %arrayidx89 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 0, i64 1
  store i8 %conv85, ptr %arrayidx89, align 1, !tbaa !29
  %13 = trunc i32 %add to i8
  %conv94 = add i8 %13, 50
  %arrayidx98 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 0, i64 2
  store i8 %conv94, ptr %arrayidx98, align 2, !tbaa !29
  %14 = trunc i32 %add to i8
  %conv103 = add i8 %14, 55
  %arrayidx107 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 0, i64 3
  store i8 %conv103, ptr %arrayidx107, align 1, !tbaa !29
  %15 = trunc i32 %add to i8
  %conv112 = add i8 %15, 60
  %arrayidx116 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 0, i64 4
  store i8 %conv112, ptr %arrayidx116, align 4, !tbaa !29
  %add120 = add i32 %add, 9025
  %k123 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 1
  store i32 %add120, ptr %k123, align 4, !tbaa !30
  %16 = trunc i32 %add to i16
  %conv128 = add i16 %16, 9030
  %arrayidx132 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 2, i64 0
  store i16 %conv128, ptr %arrayidx132, align 4, !tbaa !32
  %17 = trunc i32 %add to i16
  %conv137 = add i16 %17, 9035
  %arrayidx141 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 2, i64 1
  store i16 %conv137, ptr %arrayidx141, align 2, !tbaa !32
  %18 = trunc i32 %add to i16
  %conv146 = add i16 %18, 9040
  %arrayidx150 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 2, i64 2
  store i16 %conv146, ptr %arrayidx150, align 4, !tbaa !32
  %inc = add nuw nsw i32 %i.0850, 1
  %exitcond.not = icmp eq i32 %inc, 5
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !34

if.then:                                          ; preds = %for.cond.cleanup
  %19 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %19, ptr noundef nonnull align 4 dereferenceable(20) %0, i64 20, i1 false), !tbaa.struct !36
  br label %if.end250

if.else:                                          ; preds = %for.cond.cleanup
  %mul231 = shl i32 %2, 1
  %rem233 = urem i32 %mul231, 5
  %idxprom234 = zext i32 %rem233 to i64
  %t1.sroa.0.0..sroa_idx = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom234, i32 0, i64 0
  %t1.sroa.0.0.copyload = load i8, ptr %t1.sroa.0.0..sroa_idx, align 4, !tbaa.struct !36
  %t1.sroa.5.0..sroa_idx = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom234, i32 0, i64 1
  %t1.sroa.5.0.copyload = load i8, ptr %t1.sroa.5.0..sroa_idx, align 1, !tbaa.struct !37
  %t1.sroa.7.0..sroa_idx = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom234, i32 0, i64 2
  %t1.sroa.7.0.copyload = load i8, ptr %t1.sroa.7.0..sroa_idx, align 2, !tbaa.struct !38
  %t1.sroa.9.0..sroa_idx = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom234, i32 0, i64 3
  %t1.sroa.9.0.copyload = load i8, ptr %t1.sroa.9.0..sroa_idx, align 1, !tbaa.struct !39
  %t1.sroa.11.0..sroa_idx = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom234, i32 0, i64 4
  %t1.sroa.11.0.copyload = load i8, ptr %t1.sroa.11.0..sroa_idx, align 4, !tbaa.struct !40
  %t1.sroa.13615.0..sroa_idx616 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom234, i32 1
  %t1.sroa.13615.0.copyload = load i32, ptr %t1.sroa.13615.0..sroa_idx616, align 4, !tbaa.struct !41
  %t1.sroa.15.0..sroa_idx618 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom234, i32 2, i64 0
  %t1.sroa.15.0.copyload = load i16, ptr %t1.sroa.15.0..sroa_idx618, align 4, !tbaa.struct !42
  %t1.sroa.17.0..sroa_idx620 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom234, i32 2, i64 1
  %t1.sroa.17.0.copyload = load i16, ptr %t1.sroa.17.0..sroa_idx620, align 2, !tbaa.struct !43
  %t1.sroa.19.0..sroa_idx622 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom234, i32 2, i64 2
  %t1.sroa.19.0.copyload = load i16, ptr %t1.sroa.19.0..sroa_idx622, align 4, !tbaa.struct !44
  %t0.sroa.0.0..sroa_idx628 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 2, i32 0, i64 0
  %t0.sroa.0.0.copyload629 = load i8, ptr %t0.sroa.0.0..sroa_idx628, align 4, !tbaa.struct !36
  %t0.sroa.12.0..sroa_idx642 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 2, i32 0, i64 1
  %t0.sroa.12.0.copyload643 = load i8, ptr %t0.sroa.12.0..sroa_idx642, align 1, !tbaa.struct !37
  %t0.sroa.14.0..sroa_idx656 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 2, i32 0, i64 2
  %t0.sroa.14.0.copyload657 = load i8, ptr %t0.sroa.14.0..sroa_idx656, align 2, !tbaa.struct !38
  %t0.sroa.16.0..sroa_idx670 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 2, i32 0, i64 3
  %t0.sroa.16.0.copyload671 = load i8, ptr %t0.sroa.16.0..sroa_idx670, align 1, !tbaa.struct !39
  %t0.sroa.18.0..sroa_idx684 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 2, i32 0, i64 4
  %t0.sroa.18.0.copyload685 = load i8, ptr %t0.sroa.18.0..sroa_idx684, align 4, !tbaa.struct !40
  %t0.sroa.20714.0..sroa_idx716 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 2, i32 1
  %t0.sroa.20714.0.copyload717 = load i32, ptr %t0.sroa.20714.0..sroa_idx716, align 4, !tbaa.struct !41
  %t0.sroa.22.0..sroa_idx732 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 2, i32 2, i64 0
  %t0.sroa.22.0.copyload733 = load i16, ptr %t0.sroa.22.0..sroa_idx732, align 4, !tbaa.struct !42
  %t0.sroa.24.0..sroa_idx748 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 2, i32 2, i64 1
  %t0.sroa.24.0.copyload749 = load i16, ptr %t0.sroa.24.0..sroa_idx748, align 2, !tbaa.struct !43
  %t0.sroa.26.0..sroa_idx764 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 2, i32 2, i64 2
  %t0.sroa.26.0.copyload765 = load i16, ptr %t0.sroa.26.0..sroa_idx764, align 4, !tbaa.struct !44
  %cmp237 = icmp ugt i32 %2, 1
  br i1 %cmp237, label %for.body242, label %if.end

for.body242:                                      ; preds = %for.body242, %if.else
  %i1.0851 = phi i32 [ %sub, %for.body242 ], [ 3, %if.else ]
  %sub = add nsw i32 %i1.0851, -1
  %idxprom243 = zext i32 %sub to i64
  %idxprom245 = zext i32 %i1.0851 to i64
  %20 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom245, i32 0, i64 0
  %21 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom243, i32 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %20, ptr noundef nonnull align 4 dereferenceable(20) %21, i64 20, i1 false), !tbaa.struct !36
  %cmp240.not = icmp eq i32 %sub, 0
  br i1 %cmp240.not, label %if.end, label %for.body242, !llvm.loop !45

if.end:                                           ; preds = %for.body242, %if.else
  store i8 %t0.sroa.0.0.copyload629, ptr %1, align 4, !tbaa.struct !36
  %t0.sroa.12.0..sroa_idx644 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 0, i32 0, i64 1
  store i8 %t0.sroa.12.0.copyload643, ptr %t0.sroa.12.0..sroa_idx644, align 1, !tbaa.struct !37
  %t0.sroa.14.0..sroa_idx658 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 0, i32 0, i64 2
  store i8 %t0.sroa.14.0.copyload657, ptr %t0.sroa.14.0..sroa_idx658, align 2, !tbaa.struct !38
  %t0.sroa.16.0..sroa_idx672 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 0, i32 0, i64 3
  store i8 %t0.sroa.16.0.copyload671, ptr %t0.sroa.16.0..sroa_idx672, align 1, !tbaa.struct !39
  %t0.sroa.18.0..sroa_idx686 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 0, i32 0, i64 4
  store i8 %t0.sroa.18.0.copyload685, ptr %t0.sroa.18.0..sroa_idx686, align 4, !tbaa.struct !40
  %t0.sroa.20.0..sroa_idx700 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 0, i32 0, i64 5
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.20.0..sroa_idx700, ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.20.0..sroa_idx712, i64 3, i1 false)
  %t0.sroa.20714.0..sroa_idx718 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 0, i32 1
  store i32 %t0.sroa.20714.0.copyload717, ptr %t0.sroa.20714.0..sroa_idx718, align 4, !tbaa.struct !41
  %t0.sroa.22.0..sroa_idx734 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 0, i32 2, i64 0
  store i16 %t0.sroa.22.0.copyload733, ptr %t0.sroa.22.0..sroa_idx734, align 4, !tbaa.struct !42
  %t0.sroa.24.0..sroa_idx750 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 0, i32 2, i64 1
  store i16 %t0.sroa.24.0.copyload749, ptr %t0.sroa.24.0..sroa_idx750, align 2, !tbaa.struct !43
  %t0.sroa.26.0..sroa_idx766 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 0, i32 2, i64 2
  store i16 %t0.sroa.26.0.copyload765, ptr %t0.sroa.26.0..sroa_idx766, align 4, !tbaa.struct !44
  %phi.cast = zext i8 %t1.sroa.0.0.copyload to i32
  %phi.cast843 = zext i8 %t1.sroa.5.0.copyload to i32
  %phi.cast844 = zext i8 %t1.sroa.7.0.copyload to i32
  %phi.cast845 = zext i8 %t1.sroa.9.0.copyload to i32
  %phi.cast846 = zext i8 %t1.sroa.11.0.copyload to i32
  %phi.cast847 = zext i16 %t1.sroa.15.0.copyload to i32
  %phi.cast848 = zext i16 %t1.sroa.17.0.copyload to i32
  %phi.cast849 = zext i16 %t1.sroa.19.0.copyload to i32
  br label %if.end250

if.end250:                                        ; preds = %if.end, %if.then
  %t1.sroa.19.0 = phi i32 [ 779, %if.then ], [ %phi.cast849, %if.end ]
  %t1.sroa.17.0 = phi i32 [ 774, %if.then ], [ %phi.cast848, %if.end ]
  %t1.sroa.15.0 = phi i32 [ 769, %if.then ], [ %phi.cast847, %if.end ]
  %t1.sroa.13615.0 = phi i32 [ 764, %if.then ], [ %t1.sroa.13615.0.copyload, %if.end ]
  %t1.sroa.11.0 = phi i32 [ 247, %if.then ], [ %phi.cast846, %if.end ]
  %t1.sroa.9.0 = phi i32 [ 242, %if.then ], [ %phi.cast845, %if.end ]
  %t1.sroa.7.0 = phi i32 [ 237, %if.then ], [ %phi.cast844, %if.end ]
  %t1.sroa.5.0 = phi i32 [ 232, %if.then ], [ %phi.cast843, %if.end ]
  %t1.sroa.0.0 = phi i32 [ 227, %if.then ], [ %phi.cast, %if.end ]
  %add252 = add i32 %2, 2
  %rem253 = urem i32 %add252, 5
  %idxprom254 = zext i32 %rem253 to i64
  %t0.sroa.0.0..sroa_idx632 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom254, i32 0, i64 0
  %t0.sroa.0.0.copyload633 = load i8, ptr %t0.sroa.0.0..sroa_idx632, align 4, !tbaa.struct !36
  %t0.sroa.12.0..sroa_idx646 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom254, i32 0, i64 1
  %t0.sroa.12.0.copyload647 = load i8, ptr %t0.sroa.12.0..sroa_idx646, align 1, !tbaa.struct !37
  %t0.sroa.14.0..sroa_idx660 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom254, i32 0, i64 2
  %t0.sroa.14.0.copyload661 = load i8, ptr %t0.sroa.14.0..sroa_idx660, align 2, !tbaa.struct !38
  %t0.sroa.16.0..sroa_idx674 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom254, i32 0, i64 3
  %t0.sroa.16.0.copyload675 = load i8, ptr %t0.sroa.16.0..sroa_idx674, align 1, !tbaa.struct !39
  %t0.sroa.18.0..sroa_idx688 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom254, i32 0, i64 4
  %t0.sroa.18.0.copyload689 = load i8, ptr %t0.sroa.18.0..sroa_idx688, align 4, !tbaa.struct !40
  %t0.sroa.20.0..sroa_idx702 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom254, i32 0, i64 5
  %t0.sroa.20714.0..sroa_idx720 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom254, i32 1
  %t0.sroa.20714.0.copyload721 = load i32, ptr %t0.sroa.20714.0..sroa_idx720, align 4, !tbaa.struct !41
  %t0.sroa.22.0..sroa_idx736 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom254, i32 2, i64 0
  %t0.sroa.22.0.copyload737 = load i16, ptr %t0.sroa.22.0..sroa_idx736, align 4, !tbaa.struct !42
  %t0.sroa.24.0..sroa_idx752 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom254, i32 2, i64 1
  %t0.sroa.24.0.copyload753 = load i16, ptr %t0.sroa.24.0..sroa_idx752, align 2, !tbaa.struct !43
  %t0.sroa.26.0..sroa_idx768 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom254, i32 2, i64 2
  %t0.sroa.26.0.copyload769 = load i16, ptr %t0.sroa.26.0..sroa_idx768, align 4, !tbaa.struct !44
  %t0.sroa.28.0..sroa_idx784 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom254, i32 2, i64 3
  %t0.sroa.28.0.copyload785 = load i16, ptr %t0.sroa.28.0..sroa_idx784, align 2, !tbaa.struct !15
  %t0.sroa.0.0..sroa_idx634 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 0, i64 0
  store i8 %t0.sroa.0.0.copyload633, ptr %t0.sroa.0.0..sroa_idx634, align 4, !tbaa.struct !36
  %t0.sroa.12.0..sroa_idx648 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 0, i64 1
  store i8 %t0.sroa.12.0.copyload647, ptr %t0.sroa.12.0..sroa_idx648, align 1, !tbaa.struct !37
  %t0.sroa.14.0..sroa_idx662 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 0, i64 2
  store i8 %t0.sroa.14.0.copyload661, ptr %t0.sroa.14.0..sroa_idx662, align 2, !tbaa.struct !38
  %t0.sroa.16.0..sroa_idx676 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 0, i64 3
  store i8 %t0.sroa.16.0.copyload675, ptr %t0.sroa.16.0..sroa_idx676, align 1, !tbaa.struct !39
  %t0.sroa.18.0..sroa_idx690 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 0, i64 4
  store i8 %t0.sroa.18.0.copyload689, ptr %t0.sroa.18.0..sroa_idx690, align 4, !tbaa.struct !40
  %t0.sroa.20.0..sroa_idx704 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 0, i64 5
  call void @llvm.memmove.p0.p0.i64(ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.20.0..sroa_idx704, ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.20.0..sroa_idx702, i64 3, i1 false)
  %t0.sroa.20714.0..sroa_idx722 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 1
  store i32 %t0.sroa.20714.0.copyload721, ptr %t0.sroa.20714.0..sroa_idx722, align 4, !tbaa.struct !41
  %t0.sroa.22.0..sroa_idx738 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 2, i64 0
  store i16 %t0.sroa.22.0.copyload737, ptr %t0.sroa.22.0..sroa_idx738, align 4, !tbaa.struct !42
  %t0.sroa.24.0..sroa_idx754 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 2, i64 1
  store i16 %t0.sroa.24.0.copyload753, ptr %t0.sroa.24.0..sroa_idx754, align 2, !tbaa.struct !43
  %t0.sroa.26.0..sroa_idx770 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 2, i64 2
  store i16 %t0.sroa.26.0.copyload769, ptr %t0.sroa.26.0..sroa_idx770, align 4, !tbaa.struct !44
  %t0.sroa.28.0..sroa_idx786 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 2, i32 2, i64 3
  store i16 %t0.sroa.28.0.copyload785, ptr %t0.sroa.28.0..sroa_idx786, align 2, !tbaa.struct !15
  %mul257 = shl i32 %2, 1
  %add258 = add i32 %mul257, 3
  %rem259 = urem i32 %add258, 5
  %idxprom260 = zext i32 %rem259 to i64
  %t0.sroa.0.0..sroa_idx636 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom260, i32 0, i64 0
  %t0.sroa.0.0.copyload637 = load i8, ptr %t0.sroa.0.0..sroa_idx636, align 4, !tbaa.struct !36
  %t0.sroa.12.0..sroa_idx650 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom260, i32 0, i64 1
  %t0.sroa.12.0.copyload651 = load i8, ptr %t0.sroa.12.0..sroa_idx650, align 1, !tbaa.struct !37
  %t0.sroa.14.0..sroa_idx664 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom260, i32 0, i64 2
  %t0.sroa.14.0.copyload665 = load i8, ptr %t0.sroa.14.0..sroa_idx664, align 2, !tbaa.struct !38
  %t0.sroa.16.0..sroa_idx678 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom260, i32 0, i64 3
  %t0.sroa.16.0.copyload679 = load i8, ptr %t0.sroa.16.0..sroa_idx678, align 1, !tbaa.struct !39
  %t0.sroa.18.0..sroa_idx692 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom260, i32 0, i64 4
  %t0.sroa.18.0.copyload693 = load i8, ptr %t0.sroa.18.0..sroa_idx692, align 4, !tbaa.struct !40
  %t0.sroa.20.0..sroa_idx706 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom260, i32 0, i64 5
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.20.0.sroa_idx796, ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.20.0..sroa_idx706, i64 3, i1 false), !tbaa.struct !46
  %t0.sroa.20714.0..sroa_idx724 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom260, i32 1
  %t0.sroa.20714.0.copyload725 = load i32, ptr %t0.sroa.20714.0..sroa_idx724, align 4, !tbaa.struct !41
  %t0.sroa.22.0..sroa_idx740 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom260, i32 2, i64 0
  %t0.sroa.22.0.copyload741 = load i16, ptr %t0.sroa.22.0..sroa_idx740, align 4, !tbaa.struct !42
  %t0.sroa.24.0..sroa_idx756 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom260, i32 2, i64 1
  %t0.sroa.24.0.copyload757 = load i16, ptr %t0.sroa.24.0..sroa_idx756, align 2, !tbaa.struct !43
  %t0.sroa.26.0..sroa_idx772 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom260, i32 2, i64 2
  %t0.sroa.26.0.copyload773 = load i16, ptr %t0.sroa.26.0..sroa_idx772, align 4, !tbaa.struct !44
  %t0.sroa.28.0..sroa_idx788 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom260, i32 2, i64 3
  %t0.sroa.28.0.copyload789 = load i16, ptr %t0.sroa.28.0..sroa_idx788, align 2, !tbaa.struct !15
  br label %for.body265

for.body265:                                      ; preds = %for.body265, %if.end250
  %i2.0852 = phi i32 [ 1, %if.end250 ], [ %add266, %for.body265 ]
  %add266 = add nuw nsw i32 %i2.0852, 1
  %idxprom267 = zext i32 %add266 to i64
  %t0.sroa.0.0..sroa_idx638 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom267, i32 0, i64 0
  store i8 %t0.sroa.0.0.copyload637, ptr %t0.sroa.0.0..sroa_idx638, align 4, !tbaa.struct !36
  %t0.sroa.12.0..sroa_idx652 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom267, i32 0, i64 1
  store i8 %t0.sroa.12.0.copyload651, ptr %t0.sroa.12.0..sroa_idx652, align 1, !tbaa.struct !37
  %t0.sroa.14.0..sroa_idx666 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom267, i32 0, i64 2
  store i8 %t0.sroa.14.0.copyload665, ptr %t0.sroa.14.0..sroa_idx666, align 2, !tbaa.struct !38
  %t0.sroa.16.0..sroa_idx680 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom267, i32 0, i64 3
  store i8 %t0.sroa.16.0.copyload679, ptr %t0.sroa.16.0..sroa_idx680, align 1, !tbaa.struct !39
  %t0.sroa.18.0..sroa_idx694 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom267, i32 0, i64 4
  store i8 %t0.sroa.18.0.copyload693, ptr %t0.sroa.18.0..sroa_idx694, align 4, !tbaa.struct !40
  %t0.sroa.20.0..sroa_idx708 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom267, i32 0, i64 5
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.20.0..sroa_idx708, ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.20.0.sroa_idx796, i64 3, i1 false), !tbaa.struct !46
  %t0.sroa.20714.0..sroa_idx726 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom267, i32 1
  store i32 %t0.sroa.20714.0.copyload725, ptr %t0.sroa.20714.0..sroa_idx726, align 4, !tbaa.struct !41
  %t0.sroa.22.0..sroa_idx742 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom267, i32 2, i64 0
  store i16 %t0.sroa.22.0.copyload741, ptr %t0.sroa.22.0..sroa_idx742, align 4, !tbaa.struct !42
  %t0.sroa.24.0..sroa_idx758 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom267, i32 2, i64 1
  store i16 %t0.sroa.24.0.copyload757, ptr %t0.sroa.24.0..sroa_idx758, align 2, !tbaa.struct !43
  %t0.sroa.26.0..sroa_idx774 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom267, i32 2, i64 2
  store i16 %t0.sroa.26.0.copyload773, ptr %t0.sroa.26.0..sroa_idx774, align 4, !tbaa.struct !44
  %t0.sroa.28.0..sroa_idx790 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom267, i32 2, i64 3
  store i16 %t0.sroa.28.0.copyload789, ptr %t0.sroa.28.0..sroa_idx790, align 2, !tbaa.struct !15
  %sub274 = add nsw i32 %i2.0852, -1
  %idxprom275 = zext i32 %sub274 to i64
  %22 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom275, i32 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %22, ptr noundef nonnull align 4 dereferenceable(20) %t0.sroa.0.0..sroa_idx636, i64 20, i1 false), !tbaa.struct !36
  %exitcond857.not = icmp eq i32 %add266, 4
  br i1 %exitcond857.not, label %for.body285, label %for.body265, !llvm.loop !47

for.cond.cleanup284:                              ; preds = %for.body285
  store i32 %add346, ptr addrspace(1) %o, align 4, !tbaa !20, !alias.scope !27, !noalias !24
  br label %for.body355

for.body285:                                      ; preds = %for.body285, %for.body265
  %i281.0854 = phi i32 [ %inc348, %for.body285 ], [ 0, %for.body265 ]
  %h280.0853 = phi i32 [ %add346, %for.body285 ], [ 0, %for.body265 ]
  %mul286 = mul i32 %h280.0853, 31
  %idxprom287 = zext i32 %i281.0854 to i64
  %arrayidx290 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom287, i32 0, i64 0
  %23 = load i8, ptr %arrayidx290, align 4, !tbaa !29
  %conv291 = zext i8 %23 to i32
  %add292 = add i32 %mul286, %conv291
  %mul293 = mul i32 %add292, 31
  %arrayidx297 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom287, i32 0, i64 1
  %24 = load i8, ptr %arrayidx297, align 1, !tbaa !29
  %conv298 = zext i8 %24 to i32
  %add299 = add i32 %mul293, %conv298
  %mul300 = mul i32 %add299, 31
  %arrayidx304 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom287, i32 0, i64 2
  %25 = load i8, ptr %arrayidx304, align 2, !tbaa !29
  %conv305 = zext i8 %25 to i32
  %add306 = add i32 %mul300, %conv305
  %mul307 = mul i32 %add306, 31
  %arrayidx311 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom287, i32 0, i64 3
  %26 = load i8, ptr %arrayidx311, align 1, !tbaa !29
  %conv312 = zext i8 %26 to i32
  %add313 = add i32 %mul307, %conv312
  %mul314 = mul i32 %add313, 31
  %arrayidx318 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom287, i32 0, i64 4
  %27 = load i8, ptr %arrayidx318, align 4, !tbaa !29
  %conv319 = zext i8 %27 to i32
  %add320 = add i32 %mul314, %conv319
  %mul321 = mul i32 %add320, 31
  %k324 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom287, i32 1
  %28 = load i32, ptr %k324, align 4, !tbaa !30
  %add325 = add i32 %mul321, %28
  %mul326 = mul i32 %add325, 31
  %arrayidx330 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom287, i32 2, i64 0
  %29 = load i16, ptr %arrayidx330, align 4, !tbaa !32
  %conv331 = zext i16 %29 to i32
  %add332 = add i32 %mul326, %conv331
  %mul333 = mul i32 %add332, 31
  %arrayidx337 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom287, i32 2, i64 1
  %30 = load i16, ptr %arrayidx337, align 2, !tbaa !32
  %conv338 = zext i16 %30 to i32
  %add339 = add i32 %mul333, %conv338
  %mul340 = mul i32 %add339, 31
  %arrayidx344 = getelementptr inbounds [5 x %struct.E], ptr %x, i64 0, i64 %idxprom287, i32 2, i64 2
  %31 = load i16, ptr %arrayidx344, align 4, !tbaa !32
  %conv345 = zext i16 %31 to i32
  %add346 = add i32 %mul340, %conv345
  %inc348 = add nuw nsw i32 %i281.0854, 1
  %exitcond858.not = icmp eq i32 %inc348, 5
  br i1 %exitcond858.not, label %for.cond.cleanup284, label %for.body285, !llvm.loop !48

for.cond.cleanup354:                              ; preds = %for.body355
  %conv423 = zext i8 %t0.sroa.0.0.copyload637 to i32
  %add424 = add i32 %phi.bo, %conv423
  %mul425 = mul i32 %add424, 31
  %conv428 = zext i8 %t0.sroa.12.0.copyload651 to i32
  %add429 = add i32 %mul425, %conv428
  %mul430 = mul i32 %add429, 31
  %conv433 = zext i8 %t0.sroa.14.0.copyload665 to i32
  %add434 = add i32 %mul430, %conv433
  %mul435 = mul i32 %add434, 31
  %conv438 = zext i8 %t0.sroa.16.0.copyload679 to i32
  %add439 = add i32 %mul435, %conv438
  %mul440 = mul i32 %add439, 31
  %conv443 = zext i8 %t0.sroa.18.0.copyload693 to i32
  %add444 = add i32 %mul440, %conv443
  %mul445 = mul i32 %add444, 31
  %add447 = add i32 %mul445, %t0.sroa.20714.0.copyload725
  %mul448 = mul i32 %add447, 31
  %conv451 = zext i16 %t0.sroa.22.0.copyload741 to i32
  %add452 = add i32 %mul448, %conv451
  %mul453 = mul i32 %add452, 31
  %conv456 = zext i16 %t0.sroa.24.0.copyload757 to i32
  %add457 = add i32 %mul453, %conv456
  %mul458 = mul i32 %add457, 31
  %conv461 = zext i16 %t0.sroa.26.0.copyload773 to i32
  %add462 = add i32 %mul458, %conv461
  %mul463 = mul i32 %add462, 31
  %add467 = add i32 %mul463, %t1.sroa.0.0
  %mul468 = mul i32 %add467, 31
  %add472 = add i32 %mul468, %t1.sroa.5.0
  %mul473 = mul i32 %add472, 31
  %add477 = add i32 %mul473, %t1.sroa.7.0
  %mul478 = mul i32 %add477, 31
  %add482 = add i32 %mul478, %t1.sroa.9.0
  %mul483 = mul i32 %add482, 31
  %add487 = add i32 %mul483, %t1.sroa.11.0
  %mul488 = mul i32 %add487, 31
  %add490 = add i32 %mul488, %t1.sroa.13615.0
  %mul491 = mul i32 %add490, 31
  %add495 = add i32 %mul491, %t1.sroa.15.0
  %mul496 = mul i32 %add495, 31
  %add500 = add i32 %mul496, %t1.sroa.17.0
  %mul501 = mul i32 %add500, 31
  %add505 = add i32 %mul501, %t1.sroa.19.0
  %arrayidx506 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add505, ptr addrspace(1) %arrayidx506, align 4, !tbaa !20, !alias.scope !27, !noalias !24
  call void @llvm.lifetime.end.p0(i64 3, ptr nonnull %t0.sroa.20.0.sroa_idx796)
  call void @llvm.lifetime.end.p0(i64 100, ptr nonnull %1) #3
  call void @llvm.lifetime.end.p0(i64 100, ptr nonnull %0) #3
  ret void

for.body355:                                      ; preds = %for.body355, %for.cond.cleanup284
  %i351.0856 = phi i32 [ 0, %for.cond.cleanup284 ], [ %inc418, %for.body355 ]
  %h280.1855 = phi i32 [ 0, %for.cond.cleanup284 ], [ %phi.bo, %for.body355 ]
  %idxprom357 = zext i32 %i351.0856 to i64
  %arrayidx360 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom357, i32 0, i64 0
  %32 = load i8, ptr %arrayidx360, align 4, !tbaa !29
  %conv361 = zext i8 %32 to i32
  %add362 = add i32 %h280.1855, %conv361
  %mul363 = mul i32 %add362, 31
  %arrayidx367 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom357, i32 0, i64 1
  %33 = load i8, ptr %arrayidx367, align 1, !tbaa !29
  %conv368 = zext i8 %33 to i32
  %add369 = add i32 %mul363, %conv368
  %mul370 = mul i32 %add369, 31
  %arrayidx374 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom357, i32 0, i64 2
  %34 = load i8, ptr %arrayidx374, align 2, !tbaa !29
  %conv375 = zext i8 %34 to i32
  %add376 = add i32 %mul370, %conv375
  %mul377 = mul i32 %add376, 31
  %arrayidx381 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom357, i32 0, i64 3
  %35 = load i8, ptr %arrayidx381, align 1, !tbaa !29
  %conv382 = zext i8 %35 to i32
  %add383 = add i32 %mul377, %conv382
  %mul384 = mul i32 %add383, 31
  %arrayidx388 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom357, i32 0, i64 4
  %36 = load i8, ptr %arrayidx388, align 4, !tbaa !29
  %conv389 = zext i8 %36 to i32
  %add390 = add i32 %mul384, %conv389
  %mul391 = mul i32 %add390, 31
  %k394 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom357, i32 1
  %37 = load i32, ptr %k394, align 4, !tbaa !30
  %add395 = add i32 %mul391, %37
  %mul396 = mul i32 %add395, 31
  %arrayidx400 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom357, i32 2, i64 0
  %38 = load i16, ptr %arrayidx400, align 4, !tbaa !32
  %conv401 = zext i16 %38 to i32
  %add402 = add i32 %mul396, %conv401
  %mul403 = mul i32 %add402, 31
  %arrayidx407 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom357, i32 2, i64 1
  %39 = load i16, ptr %arrayidx407, align 2, !tbaa !32
  %conv408 = zext i16 %39 to i32
  %add409 = add i32 %mul403, %conv408
  %mul410 = mul i32 %add409, 31
  %arrayidx414 = getelementptr inbounds [5 x %struct.E], ptr %y, i64 0, i64 %idxprom357, i32 2, i64 2
  %40 = load i16, ptr %arrayidx414, align 4, !tbaa !32
  %conv415 = zext i16 %40 to i32
  %add416 = add i32 %mul410, %conv415
  %inc418 = add nuw nsw i32 %i351.0856, 1
  %phi.bo = mul i32 %add416, 31
  %exitcond859.not = icmp eq i32 %inc418, 5
  br i1 %exitcond859.not, label %for.cond.cleanup354, label %for.body355, !llvm.loop !49
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg) #2

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memmove.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg) #2

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #1

attributes #0 = { mustprogress nofree nosync nounwind memory(argmem: write) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #2 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nounwind }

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
!14 = !{ptr @k33, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a", !"air.arg_unused"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!19 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!20 = !{!21, !21, i64 0}
!21 = !{!"int", !22, i64 0}
!22 = !{!"omnipotent char", !23, i64 0}
!23 = !{!"Simple C++ TBAA"}
!24 = !{!25}
!25 = distinct !{!25, !26, !"air-alias-scope-arg(2)"}
!26 = distinct !{!26, !"air-alias-scopes(k33)"}
!27 = !{!28}
!28 = distinct !{!28, !26, !"air-alias-scope-arg(1)"}
!29 = !{!22, !22, i64 0}
!30 = !{!31, !21, i64 8}
!31 = !{!"_ZTS1E", !22, i64 0, !21, i64 8, !22, i64 12}
!32 = !{!33, !33, i64 0}
!33 = !{!"short", !22, i64 0}
!34 = distinct !{!34, !35}
!35 = !{!"llvm.loop.mustprogress"}
!36 = !{i64 0, i64 5, !29, i64 8, i64 4, !20, i64 12, i64 6, !29}
!37 = !{i64 0, i64 4, !29, i64 7, i64 4, !20, i64 11, i64 6, !29}
!38 = !{i64 0, i64 3, !29, i64 6, i64 4, !20, i64 10, i64 6, !29}
!39 = !{i64 0, i64 2, !29, i64 5, i64 4, !20, i64 9, i64 6, !29}
!40 = !{i64 0, i64 1, !29, i64 4, i64 4, !20, i64 8, i64 6, !29}
!41 = !{i64 0, i64 4, !20, i64 4, i64 6, !29}
!42 = !{i64 0, i64 6, !29}
!43 = !{i64 0, i64 4, !29}
!44 = !{i64 0, i64 2, !29}
!45 = distinct !{!45, !35}
!46 = !{i64 3, i64 4, !20, i64 7, i64 6, !29}
!47 = distinct !{!47, !35}
!48 = distinct !{!48, !35}
!49 = distinct !{!49, !35}

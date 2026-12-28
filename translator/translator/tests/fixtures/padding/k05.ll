; ModuleID = 'nvmtl-air'
source_filename = "k5"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.E = type { [5 x i8], i32, [3 x i16] }

; Function Attrs: mustprogress nofree nosync nounwind memory(argmem: write)
define void @k5(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %x = alloca [6 x %struct.E], align 4
  %y = alloca [6 x %struct.E], align 4
  %t0.sroa.24 = alloca [3 x i8], align 1
  %t1.sroa.16 = alloca [3 x i8], align 1
  %z.sroa.8 = alloca [3 x i8], align 1
  %z256 = alloca %struct.E, align 4
  %0 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 120, ptr nonnull %0) #3
  %1 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 120, ptr nonnull %1) #3
  %t0.sroa.24.0.sroa_idx734 = getelementptr inbounds [3 x i8], ptr %t0.sroa.24, i64 0, i64 0
  call void @llvm.lifetime.start.p0(i64 3, ptr nonnull %t0.sroa.24.0.sroa_idx734)
  %t1.sroa.16.0.sroa_idx719 = getelementptr inbounds [3 x i8], ptr %t1.sroa.16, i64 0, i64 0
  call void @llvm.lifetime.start.p0(i64 3, ptr nonnull %t1.sroa.16.0.sroa_idx719)
  %2 = load i32, ptr addrspace(2) %c, align 4, !tbaa !20, !alias.scope !24, !noalias !27
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %3 = trunc i32 %2 to i8
  %conv152 = add i8 %3, -12
  %conv156 = add i8 %3, -7
  %conv160 = add i8 %3, -2
  %conv164 = add i8 %3, 3
  %conv168 = add i8 %3, 8
  %add171 = add i32 %2, 525
  %4 = trunc i32 %2 to i16
  %conv174 = add i16 %4, 530
  %conv178 = add i16 %4, 535
  %conv182 = add i16 %4, 540
  %z.sroa.8.0.sroa_idx732 = getelementptr inbounds [3 x i8], ptr %z.sroa.8, i64 0, i64 0
  %t1.sroa.0.0..sroa_idx604 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 4, i32 0, i64 0
  %t1.sroa.8.0..sroa_idx610 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 4, i32 0, i64 1
  %t1.sroa.10.0..sroa_idx616 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 4, i32 0, i64 2
  %t1.sroa.12.0..sroa_idx622 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 4, i32 0, i64 3
  %t1.sroa.14.0..sroa_idx628 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 4, i32 0, i64 4
  %t1.sroa.16.0..sroa_idx636 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 4, i32 0, i64 5
  %t1.sroa.16638.0..sroa_idx645 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 4, i32 1
  %t1.sroa.18.0..sroa_idx653 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 4, i32 2, i64 0
  %t1.sroa.20.0..sroa_idx661 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 4, i32 2, i64 1
  %t1.sroa.22.0..sroa_idx669 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 4, i32 2, i64 2
  %t1.sroa.24.0..sroa_idx677 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 4, i32 2, i64 3
  %t1.sroa.0.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 3, i32 0, i64 0
  %t1.sroa.8.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 3, i32 0, i64 1
  %t1.sroa.10.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 3, i32 0, i64 2
  %t1.sroa.12.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 3, i32 0, i64 3
  %t1.sroa.14.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 3, i32 0, i64 4
  %t1.sroa.16.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 3, i32 0, i64 5
  %t1.sroa.16638.0..sroa_idx639 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 3, i32 1
  %t1.sroa.18.0..sroa_idx647 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 3, i32 2, i64 0
  %t1.sroa.20.0..sroa_idx655 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 3, i32 2, i64 1
  %t1.sroa.22.0..sroa_idx663 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 3, i32 2, i64 2
  %t1.sroa.24.0..sroa_idx671 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 3, i32 2, i64 3
  br label %for.body222

for.body:                                         ; preds = %for.body, %entry
  %i.0777 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %mul = mul nuw nsw i32 %i.0777, 37
  %add = add i32 %mul, %2
  %5 = trunc i32 %add to i8
  %conv = add i8 %5, 100
  %idxprom = zext i32 %i.0777 to i64
  %arrayidx3 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 0, i64 0
  store i8 %conv, ptr %arrayidx3, align 4, !tbaa !29
  %6 = trunc i32 %add to i8
  %conv8 = add i8 %6, 105
  %arrayidx12 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 0, i64 1
  store i8 %conv8, ptr %arrayidx12, align 1, !tbaa !29
  %7 = trunc i32 %add to i8
  %conv17 = add i8 %7, 110
  %arrayidx21 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 0, i64 2
  store i8 %conv17, ptr %arrayidx21, align 2, !tbaa !29
  %8 = trunc i32 %add to i8
  %conv26 = add i8 %8, 115
  %arrayidx30 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 0, i64 3
  store i8 %conv26, ptr %arrayidx30, align 1, !tbaa !29
  %9 = trunc i32 %add to i8
  %conv35 = add i8 %9, 120
  %arrayidx39 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 0, i64 4
  store i8 %conv35, ptr %arrayidx39, align 4, !tbaa !29
  %add43 = add i32 %add, 125
  %k = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 1
  store i32 %add43, ptr %k, align 4, !tbaa !30
  %10 = trunc i32 %add to i16
  %conv50 = add i16 %10, 130
  %arrayidx53 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 2, i64 0
  store i16 %conv50, ptr %arrayidx53, align 4, !tbaa !32
  %11 = trunc i32 %add to i16
  %conv58 = add i16 %11, 135
  %arrayidx62 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 2, i64 1
  store i16 %conv58, ptr %arrayidx62, align 2, !tbaa !32
  %12 = trunc i32 %add to i16
  %conv67 = add i16 %12, 140
  %arrayidx71 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom, i32 2, i64 2
  store i16 %conv67, ptr %arrayidx71, align 4, !tbaa !32
  %13 = trunc i32 %add to i8
  %conv76 = add i8 %13, 40
  %arrayidx80 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 0, i64 0
  store i8 %conv76, ptr %arrayidx80, align 4, !tbaa !29
  %14 = trunc i32 %add to i8
  %conv85 = add i8 %14, 45
  %arrayidx89 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 0, i64 1
  store i8 %conv85, ptr %arrayidx89, align 1, !tbaa !29
  %15 = trunc i32 %add to i8
  %conv94 = add i8 %15, 50
  %arrayidx98 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 0, i64 2
  store i8 %conv94, ptr %arrayidx98, align 2, !tbaa !29
  %16 = trunc i32 %add to i8
  %conv103 = add i8 %16, 55
  %arrayidx107 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 0, i64 3
  store i8 %conv103, ptr %arrayidx107, align 1, !tbaa !29
  %17 = trunc i32 %add to i8
  %conv112 = add i8 %17, 60
  %arrayidx116 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 0, i64 4
  store i8 %conv112, ptr %arrayidx116, align 4, !tbaa !29
  %add120 = add i32 %add, 9025
  %k123 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 1
  store i32 %add120, ptr %k123, align 4, !tbaa !30
  %18 = trunc i32 %add to i16
  %conv128 = add i16 %18, 9030
  %arrayidx132 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 2, i64 0
  store i16 %conv128, ptr %arrayidx132, align 4, !tbaa !32
  %19 = trunc i32 %add to i16
  %conv137 = add i16 %19, 9035
  %arrayidx141 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 2, i64 1
  store i16 %conv137, ptr %arrayidx141, align 2, !tbaa !32
  %20 = trunc i32 %add to i16
  %conv146 = add i16 %20, 9040
  %arrayidx150 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom, i32 2, i64 2
  store i16 %conv146, ptr %arrayidx150, align 4, !tbaa !32
  %inc = add nuw nsw i32 %i.0777, 1
  %exitcond.not = icmp eq i32 %inc, 6
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !34

for.cond.cleanup221:                              ; preds = %for.cond.cleanup232
  %21 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 2, i32 0, i64 0
  %22 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 2, i32 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %21, ptr noundef nonnull align 4 dereferenceable(20) %22, i64 20, i1 false), !tbaa.struct !36
  %23 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 1, i32 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %0, ptr noundef nonnull align 4 dereferenceable(20) %23, i64 20, i1 false), !tbaa.struct !36
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %t1.sroa.0.0..sroa_idx, ptr noundef nonnull align 4 dereferenceable(20) %23, i64 20, i1 false), !tbaa.struct !36
  %z256.0.sroa_idx772 = getelementptr inbounds %struct.E, ptr %z256, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 20, ptr nonnull %z256.0.sroa_idx772)
  %24 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 5, i32 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %z256.0.sroa_idx772, ptr noundef nonnull align 4 dereferenceable(20) %24, i64 20, i1 false), !tbaa.struct !36
  %25 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 3, i32 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %24, ptr noundef nonnull align 4 dereferenceable(20) %25, i64 20, i1 false), !tbaa.struct !36
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %25, ptr noundef nonnull align 4 dereferenceable(20) %z256.0.sroa_idx772, i64 20, i1 false), !tbaa.struct !36
  call void @llvm.lifetime.end.p0(i64 20, ptr nonnull %z256.0.sroa_idx772)
  %26 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 4, i32 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %26, ptr noundef nonnull align 4 dereferenceable(20) %22, i64 20, i1 false)
  br label %for.body268

for.body222:                                      ; preds = %for.cond.cleanup232, %for.cond.cleanup
  %i1.0789 = phi i32 [ 1, %for.cond.cleanup ], [ %add223, %for.cond.cleanup232 ]
  %t0.sroa.0.0788 = phi i8 [ %conv152, %for.cond.cleanup ], [ %t0.sroa.0.0.copyload, %for.cond.cleanup232 ]
  %t0.sroa.8.0787 = phi i8 [ %conv156, %for.cond.cleanup ], [ %t0.sroa.8.0.copyload, %for.cond.cleanup232 ]
  %t0.sroa.12.0786 = phi i8 [ %conv160, %for.cond.cleanup ], [ %t0.sroa.12.0.copyload, %for.cond.cleanup232 ]
  %t0.sroa.16.0785 = phi i8 [ %conv164, %for.cond.cleanup ], [ %t0.sroa.16.0.copyload, %for.cond.cleanup232 ]
  %t0.sroa.20.0784 = phi i8 [ %conv168, %for.cond.cleanup ], [ %t0.sroa.20.0.copyload, %for.cond.cleanup232 ]
  %t0.sroa.26.0783 = phi i32 [ %add171, %for.cond.cleanup ], [ %t0.sroa.26.0.copyload, %for.cond.cleanup232 ]
  %t0.sroa.30.0782 = phi i16 [ %conv174, %for.cond.cleanup ], [ %t0.sroa.30.0.copyload, %for.cond.cleanup232 ]
  %t0.sroa.34.0781 = phi i16 [ %conv178, %for.cond.cleanup ], [ %t0.sroa.34.0.copyload, %for.cond.cleanup232 ]
  %t0.sroa.38.0780 = phi i16 [ %conv182, %for.cond.cleanup ], [ %t0.sroa.38.0.copyload, %for.cond.cleanup232 ]
  %t0.sroa.42.0779 = phi i16 [ undef, %for.cond.cleanup ], [ %t0.sroa.42.0.copyload, %for.cond.cleanup232 ]
  call void @llvm.lifetime.start.p0(i64 3, ptr nonnull %z.sroa.8.0.sroa_idx732)
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 1 dereferenceable(3) %z.sroa.8.0.sroa_idx732, ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.24.0.sroa_idx734, i64 3, i1 false), !tbaa.struct !37
  %add223 = add nuw nsw i32 %i1.0789, 1
  %idxprom224 = zext i32 %add223 to i64
  %t0.sroa.0.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom224, i32 0, i64 0
  %t0.sroa.0.0.copyload = load i8, ptr %t0.sroa.0.0..sroa_idx, align 4, !tbaa.struct !36
  %t0.sroa.8.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom224, i32 0, i64 1
  %t0.sroa.8.0.copyload = load i8, ptr %t0.sroa.8.0..sroa_idx, align 1, !tbaa.struct !38
  %t0.sroa.12.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom224, i32 0, i64 2
  %t0.sroa.12.0.copyload = load i8, ptr %t0.sroa.12.0..sroa_idx, align 2, !tbaa.struct !39
  %t0.sroa.16.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom224, i32 0, i64 3
  %t0.sroa.16.0.copyload = load i8, ptr %t0.sroa.16.0..sroa_idx, align 1, !tbaa.struct !40
  %t0.sroa.20.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom224, i32 0, i64 4
  %t0.sroa.20.0.copyload = load i8, ptr %t0.sroa.20.0..sroa_idx, align 4, !tbaa.struct !41
  %t0.sroa.24.0..sroa_idx = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom224, i32 0, i64 5
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.24.0.sroa_idx734, ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.24.0..sroa_idx, i64 3, i1 false), !tbaa.struct !37
  %t0.sroa.26.0..sroa_idx696 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom224, i32 1
  %t0.sroa.26.0.copyload = load i32, ptr %t0.sroa.26.0..sroa_idx696, align 4, !tbaa.struct !42
  %t0.sroa.30.0..sroa_idx700 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom224, i32 2, i64 0
  %t0.sroa.30.0.copyload = load i16, ptr %t0.sroa.30.0..sroa_idx700, align 4, !tbaa.struct !43
  %t0.sroa.34.0..sroa_idx704 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom224, i32 2, i64 1
  %t0.sroa.34.0.copyload = load i16, ptr %t0.sroa.34.0..sroa_idx704, align 2, !tbaa.struct !44
  %t0.sroa.38.0..sroa_idx708 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom224, i32 2, i64 2
  %t0.sroa.38.0.copyload = load i16, ptr %t0.sroa.38.0..sroa_idx708, align 4, !tbaa.struct !45
  %t0.sroa.42.0..sroa_idx712 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom224, i32 2, i64 3
  %t0.sroa.42.0.copyload = load i16, ptr %t0.sroa.42.0..sroa_idx712, align 2, !tbaa.struct !15
  store i8 %t0.sroa.0.0788, ptr %t0.sroa.0.0..sroa_idx, align 4, !tbaa.struct !36
  store i8 %t0.sroa.8.0787, ptr %t0.sroa.8.0..sroa_idx, align 1, !tbaa.struct !38
  store i8 %t0.sroa.12.0786, ptr %t0.sroa.12.0..sroa_idx, align 2, !tbaa.struct !39
  store i8 %t0.sroa.16.0785, ptr %t0.sroa.16.0..sroa_idx, align 1, !tbaa.struct !40
  store i8 %t0.sroa.20.0784, ptr %t0.sroa.20.0..sroa_idx, align 4, !tbaa.struct !41
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 1 dereferenceable(3) %t0.sroa.24.0..sroa_idx, ptr noundef nonnull align 1 dereferenceable(3) %z.sroa.8.0.sroa_idx732, i64 3, i1 false), !tbaa.struct !37
  store i32 %t0.sroa.26.0783, ptr %t0.sroa.26.0..sroa_idx696, align 4, !tbaa.struct !42
  store i16 %t0.sroa.30.0782, ptr %t0.sroa.30.0..sroa_idx700, align 4, !tbaa.struct !43
  store i16 %t0.sroa.34.0781, ptr %t0.sroa.34.0..sroa_idx704, align 2, !tbaa.struct !44
  store i16 %t0.sroa.38.0780, ptr %t0.sroa.38.0..sroa_idx708, align 4, !tbaa.struct !45
  store i16 %t0.sroa.42.0779, ptr %t0.sroa.42.0..sroa_idx712, align 2, !tbaa.struct !15
  call void @llvm.lifetime.end.p0(i64 3, ptr nonnull %z.sroa.8.0.sroa_idx732)
  %t1.sroa.0.0.copyload605 = load i8, ptr %t1.sroa.0.0..sroa_idx604, align 4, !tbaa.struct !36
  %t1.sroa.8.0.copyload611 = load i8, ptr %t1.sroa.8.0..sroa_idx610, align 1, !tbaa.struct !38
  %t1.sroa.10.0.copyload617 = load i8, ptr %t1.sroa.10.0..sroa_idx616, align 2, !tbaa.struct !39
  %t1.sroa.12.0.copyload623 = load i8, ptr %t1.sroa.12.0..sroa_idx622, align 1, !tbaa.struct !40
  %t1.sroa.14.0.copyload629 = load i8, ptr %t1.sroa.14.0..sroa_idx628, align 4, !tbaa.struct !41
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 1 dereferenceable(3) %t1.sroa.16.0.sroa_idx719, ptr noundef nonnull align 1 dereferenceable(3) %t1.sroa.16.0..sroa_idx636, i64 3, i1 false), !tbaa.struct !37
  %t1.sroa.16638.0.copyload646 = load i32, ptr %t1.sroa.16638.0..sroa_idx645, align 4, !tbaa.struct !42
  %t1.sroa.18.0.copyload654 = load i16, ptr %t1.sroa.18.0..sroa_idx653, align 4, !tbaa.struct !43
  %t1.sroa.20.0.copyload662 = load i16, ptr %t1.sroa.20.0..sroa_idx661, align 2, !tbaa.struct !44
  %t1.sroa.22.0.copyload670 = load i16, ptr %t1.sroa.22.0..sroa_idx669, align 4, !tbaa.struct !45
  %t1.sroa.24.0.copyload678 = load i16, ptr %t1.sroa.24.0..sroa_idx677, align 2, !tbaa.struct !15
  br label %for.body233

for.cond.cleanup232:                              ; preds = %for.body233
  store i8 %t1.sroa.0.0.copyload605, ptr %t1.sroa.0.0..sroa_idx, align 4, !tbaa.struct !36
  store i8 %t1.sroa.8.0.copyload611, ptr %t1.sroa.8.0..sroa_idx, align 1, !tbaa.struct !38
  store i8 %t1.sroa.10.0.copyload617, ptr %t1.sroa.10.0..sroa_idx, align 2, !tbaa.struct !39
  store i8 %t1.sroa.12.0.copyload623, ptr %t1.sroa.12.0..sroa_idx, align 1, !tbaa.struct !40
  store i8 %t1.sroa.14.0.copyload629, ptr %t1.sroa.14.0..sroa_idx, align 4, !tbaa.struct !41
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 1 dereferenceable(3) %t1.sroa.16.0..sroa_idx, ptr noundef nonnull align 1 dereferenceable(3) %t1.sroa.16.0.sroa_idx719, i64 3, i1 false), !tbaa.struct !37
  store i32 %t1.sroa.16638.0.copyload646, ptr %t1.sroa.16638.0..sroa_idx639, align 4, !tbaa.struct !42
  store i16 %t1.sroa.18.0.copyload654, ptr %t1.sroa.18.0..sroa_idx647, align 4, !tbaa.struct !43
  store i16 %t1.sroa.20.0.copyload662, ptr %t1.sroa.20.0..sroa_idx655, align 2, !tbaa.struct !44
  store i16 %t1.sroa.22.0.copyload670, ptr %t1.sroa.22.0..sroa_idx663, align 4, !tbaa.struct !45
  store i16 %t1.sroa.24.0.copyload678, ptr %t1.sroa.24.0..sroa_idx671, align 2, !tbaa.struct !15
  %sub241 = add nsw i32 %i1.0789, -1
  %idxprom242 = zext i32 %sub241 to i64
  %27 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom242, i32 0, i64 0
  %28 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom242, i32 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %27, ptr noundef nonnull align 4 dereferenceable(20) %28, i64 20, i1 false), !tbaa.struct !36
  %exitcond794.not = icmp eq i32 %add223, 5
  br i1 %exitcond794.not, label %for.cond.cleanup221, label %for.body222, !llvm.loop !46

for.body233:                                      ; preds = %for.body233, %for.body222
  %i2.0778 = phi i32 [ 4, %for.body222 ], [ %sub, %for.body233 ]
  %sub = add nsw i32 %i2.0778, -1
  %idxprom234 = zext i32 %sub to i64
  %idxprom236 = zext i32 %i2.0778 to i64
  %29 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom236, i32 0, i64 0
  %30 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom234, i32 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(20) %29, ptr noundef nonnull align 4 dereferenceable(20) %30, i64 20, i1 false), !tbaa.struct !36
  %cmp231.not = icmp eq i32 %sub, 0
  br i1 %cmp231.not, label %for.cond.cleanup232, label %for.body233, !llvm.loop !47

for.cond.cleanup267:                              ; preds = %for.body268
  store i32 %add329, ptr addrspace(1) %o, align 4, !tbaa !20, !alias.scope !27, !noalias !24
  br label %for.body338

for.body268:                                      ; preds = %for.body268, %for.cond.cleanup221
  %i264.0791 = phi i32 [ 0, %for.cond.cleanup221 ], [ %inc331, %for.body268 ]
  %h263.0790 = phi i32 [ 0, %for.cond.cleanup221 ], [ %add329, %for.body268 ]
  %mul269 = mul i32 %h263.0790, 31
  %idxprom270 = zext i32 %i264.0791 to i64
  %arrayidx273 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom270, i32 0, i64 0
  %31 = load i8, ptr %arrayidx273, align 4, !tbaa !29
  %conv274 = zext i8 %31 to i32
  %add275 = add i32 %mul269, %conv274
  %mul276 = mul i32 %add275, 31
  %arrayidx280 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom270, i32 0, i64 1
  %32 = load i8, ptr %arrayidx280, align 1, !tbaa !29
  %conv281 = zext i8 %32 to i32
  %add282 = add i32 %mul276, %conv281
  %mul283 = mul i32 %add282, 31
  %arrayidx287 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom270, i32 0, i64 2
  %33 = load i8, ptr %arrayidx287, align 2, !tbaa !29
  %conv288 = zext i8 %33 to i32
  %add289 = add i32 %mul283, %conv288
  %mul290 = mul i32 %add289, 31
  %arrayidx294 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom270, i32 0, i64 3
  %34 = load i8, ptr %arrayidx294, align 1, !tbaa !29
  %conv295 = zext i8 %34 to i32
  %add296 = add i32 %mul290, %conv295
  %mul297 = mul i32 %add296, 31
  %arrayidx301 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom270, i32 0, i64 4
  %35 = load i8, ptr %arrayidx301, align 4, !tbaa !29
  %conv302 = zext i8 %35 to i32
  %add303 = add i32 %mul297, %conv302
  %mul304 = mul i32 %add303, 31
  %k307 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom270, i32 1
  %36 = load i32, ptr %k307, align 4, !tbaa !30
  %add308 = add i32 %mul304, %36
  %mul309 = mul i32 %add308, 31
  %arrayidx313 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom270, i32 2, i64 0
  %37 = load i16, ptr %arrayidx313, align 4, !tbaa !32
  %conv314 = zext i16 %37 to i32
  %add315 = add i32 %mul309, %conv314
  %mul316 = mul i32 %add315, 31
  %arrayidx320 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom270, i32 2, i64 1
  %38 = load i16, ptr %arrayidx320, align 2, !tbaa !32
  %conv321 = zext i16 %38 to i32
  %add322 = add i32 %mul316, %conv321
  %mul323 = mul i32 %add322, 31
  %arrayidx327 = getelementptr inbounds [6 x %struct.E], ptr %x, i64 0, i64 %idxprom270, i32 2, i64 2
  %39 = load i16, ptr %arrayidx327, align 4, !tbaa !32
  %conv328 = zext i16 %39 to i32
  %add329 = add i32 %mul323, %conv328
  %inc331 = add nuw nsw i32 %i264.0791, 1
  %exitcond795.not = icmp eq i32 %inc331, 6
  br i1 %exitcond795.not, label %for.cond.cleanup267, label %for.body268, !llvm.loop !48

for.cond.cleanup337:                              ; preds = %for.body338
  %conv406 = zext i8 %t1.sroa.0.0.copyload605 to i32
  %add407 = add i32 %phi.bo, %conv406
  %mul408 = mul i32 %add407, 31
  %conv411 = zext i8 %t1.sroa.8.0.copyload611 to i32
  %add412 = add i32 %mul408, %conv411
  %mul413 = mul i32 %add412, 31
  %conv416 = zext i8 %t1.sroa.10.0.copyload617 to i32
  %add417 = add i32 %mul413, %conv416
  %mul418 = mul i32 %add417, 31
  %conv421 = zext i8 %t1.sroa.12.0.copyload623 to i32
  %add422 = add i32 %mul418, %conv421
  %mul423 = mul i32 %add422, 31
  %conv426 = zext i8 %t1.sroa.14.0.copyload629 to i32
  %add427 = add i32 %mul423, %conv426
  %mul428 = mul i32 %add427, 31
  %add430 = add i32 %mul428, %t1.sroa.16638.0.copyload646
  %mul431 = mul i32 %add430, 31
  %conv434 = zext i16 %t1.sroa.18.0.copyload654 to i32
  %add435 = add i32 %mul431, %conv434
  %mul436 = mul i32 %add435, 31
  %conv439 = zext i16 %t1.sroa.20.0.copyload662 to i32
  %add440 = add i32 %mul436, %conv439
  %mul441 = mul i32 %add440, 31
  %conv444 = zext i16 %t1.sroa.22.0.copyload670 to i32
  %add445 = add i32 %mul441, %conv444
  %mul446 = mul i32 %add445, 31
  %add450 = add i32 %mul446, %conv406
  %mul451 = mul i32 %add450, 31
  %add455 = add i32 %mul451, %conv411
  %mul456 = mul i32 %add455, 31
  %add460 = add i32 %mul456, %conv416
  %mul461 = mul i32 %add460, 31
  %add465 = add i32 %mul461, %conv421
  %mul466 = mul i32 %add465, 31
  %add470 = add i32 %mul466, %conv426
  %mul471 = mul i32 %add470, 31
  %add473 = add i32 %mul471, %t1.sroa.16638.0.copyload646
  %mul474 = mul i32 %add473, 31
  %add478 = add i32 %mul474, %conv434
  %mul479 = mul i32 %add478, 31
  %add483 = add i32 %mul479, %conv439
  %mul484 = mul i32 %add483, 31
  %add488 = add i32 %mul484, %conv444
  %arrayidx489 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add488, ptr addrspace(1) %arrayidx489, align 4, !tbaa !20, !alias.scope !27, !noalias !24
  call void @llvm.lifetime.end.p0(i64 3, ptr nonnull %t1.sroa.16.0.sroa_idx719)
  call void @llvm.lifetime.end.p0(i64 3, ptr nonnull %t0.sroa.24.0.sroa_idx734)
  call void @llvm.lifetime.end.p0(i64 120, ptr nonnull %1) #3
  call void @llvm.lifetime.end.p0(i64 120, ptr nonnull %0) #3
  ret void

for.body338:                                      ; preds = %for.body338, %for.cond.cleanup267
  %i334.0793 = phi i32 [ 0, %for.cond.cleanup267 ], [ %inc401, %for.body338 ]
  %h263.1792 = phi i32 [ 0, %for.cond.cleanup267 ], [ %phi.bo, %for.body338 ]
  %idxprom340 = zext i32 %i334.0793 to i64
  %arrayidx343 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom340, i32 0, i64 0
  %40 = load i8, ptr %arrayidx343, align 4, !tbaa !29
  %conv344 = zext i8 %40 to i32
  %add345 = add i32 %h263.1792, %conv344
  %mul346 = mul i32 %add345, 31
  %arrayidx350 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom340, i32 0, i64 1
  %41 = load i8, ptr %arrayidx350, align 1, !tbaa !29
  %conv351 = zext i8 %41 to i32
  %add352 = add i32 %mul346, %conv351
  %mul353 = mul i32 %add352, 31
  %arrayidx357 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom340, i32 0, i64 2
  %42 = load i8, ptr %arrayidx357, align 2, !tbaa !29
  %conv358 = zext i8 %42 to i32
  %add359 = add i32 %mul353, %conv358
  %mul360 = mul i32 %add359, 31
  %arrayidx364 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom340, i32 0, i64 3
  %43 = load i8, ptr %arrayidx364, align 1, !tbaa !29
  %conv365 = zext i8 %43 to i32
  %add366 = add i32 %mul360, %conv365
  %mul367 = mul i32 %add366, 31
  %arrayidx371 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom340, i32 0, i64 4
  %44 = load i8, ptr %arrayidx371, align 4, !tbaa !29
  %conv372 = zext i8 %44 to i32
  %add373 = add i32 %mul367, %conv372
  %mul374 = mul i32 %add373, 31
  %k377 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom340, i32 1
  %45 = load i32, ptr %k377, align 4, !tbaa !30
  %add378 = add i32 %mul374, %45
  %mul379 = mul i32 %add378, 31
  %arrayidx383 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom340, i32 2, i64 0
  %46 = load i16, ptr %arrayidx383, align 4, !tbaa !32
  %conv384 = zext i16 %46 to i32
  %add385 = add i32 %mul379, %conv384
  %mul386 = mul i32 %add385, 31
  %arrayidx390 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom340, i32 2, i64 1
  %47 = load i16, ptr %arrayidx390, align 2, !tbaa !32
  %conv391 = zext i16 %47 to i32
  %add392 = add i32 %mul386, %conv391
  %mul393 = mul i32 %add392, 31
  %arrayidx397 = getelementptr inbounds [6 x %struct.E], ptr %y, i64 0, i64 %idxprom340, i32 2, i64 2
  %48 = load i16, ptr %arrayidx397, align 4, !tbaa !32
  %conv398 = zext i16 %48 to i32
  %add399 = add i32 %mul393, %conv398
  %inc401 = add nuw nsw i32 %i334.0793, 1
  %phi.bo = mul i32 %add399, 31
  %exitcond796.not = icmp eq i32 %inc401, 6
  br i1 %exitcond796.not, label %for.cond.cleanup337, label %for.body338, !llvm.loop !49
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg) #2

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
!14 = !{ptr @k5, !15, !16}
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
!26 = distinct !{!26, !"air-alias-scopes(k5)"}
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
!37 = !{i64 3, i64 4, !20, i64 7, i64 6, !29}
!38 = !{i64 0, i64 4, !29, i64 7, i64 4, !20, i64 11, i64 6, !29}
!39 = !{i64 0, i64 3, !29, i64 6, i64 4, !20, i64 10, i64 6, !29}
!40 = !{i64 0, i64 2, !29, i64 5, i64 4, !20, i64 9, i64 6, !29}
!41 = !{i64 0, i64 1, !29, i64 4, i64 4, !20, i64 8, i64 6, !29}
!42 = !{i64 0, i64 4, !20, i64 4, i64 6, !29}
!43 = !{i64 0, i64 6, !29}
!44 = !{i64 0, i64 4, !29}
!45 = !{i64 0, i64 2, !29}
!46 = distinct !{!46, !35}
!47 = distinct !{!47, !35}
!48 = distinct !{!48, !35}
!49 = distinct !{!49, !35}

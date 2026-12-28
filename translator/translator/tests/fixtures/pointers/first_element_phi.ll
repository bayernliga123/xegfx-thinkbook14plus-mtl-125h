; ModuleID = 'nvmtl-air'
source_filename = "k44"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.F = type { [2 x [3 x i32]], i32 }

@_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y = internal unnamed_addr addrspace(3) global [7 x %struct.F] zeroinitializer, align 4
@_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x = internal unnamed_addr addrspace(3) global [7 x %struct.F] zeroinitializer, align 4

; Function Attrs: mustprogress nofree nosync nounwind
define void @k44(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !20, !alias.scope !24, !noalias !27
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %add143 = add i32 %0, 737
  %add147 = add i32 %0, 742
  %add151 = add i32 %0, 747
  %add155 = add i32 %0, 752
  %add159 = add i32 %0, 757
  %add163 = add i32 %0, 762
  %add167 = add i32 %0, 767
  %add170 = add i32 %0, 2
  %1 = tail call i32 @air.min.u.i32(i32 %add170, i32 6) #3
  %cmp171611 = icmp ugt i32 %1, 1
  br i1 %cmp171611, label %for.body173, label %for.cond.cleanup172

for.body:                                         ; preds = %for.body, %entry
  %i.0610 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %mul = mul nuw nsw i32 %i.0610, 37
  %add = add i32 %mul, %0
  %add2 = add i32 %add, 100
  %idxprom = zext i32 %i.0610 to i64
  %arrayidx4 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom, i32 0, i64 0, i64 0
  store i32 %add2, ptr addrspace(3) %arrayidx4, align 4, !tbaa !20
  %add8 = add i32 %add, 105
  %arrayidx13 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom, i32 0, i64 0, i64 1
  store i32 %add8, ptr addrspace(3) %arrayidx13, align 4, !tbaa !20
  %add17 = add i32 %add, 110
  %arrayidx22 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom, i32 0, i64 0, i64 2
  store i32 %add17, ptr addrspace(3) %arrayidx22, align 4, !tbaa !20
  %add26 = add i32 %add, 115
  %arrayidx31 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom, i32 0, i64 1, i64 0
  store i32 %add26, ptr addrspace(3) %arrayidx31, align 4, !tbaa !20
  %add35 = add i32 %add, 120
  %arrayidx40 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom, i32 0, i64 1, i64 1
  store i32 %add35, ptr addrspace(3) %arrayidx40, align 4, !tbaa !20
  %add44 = add i32 %add, 125
  %arrayidx49 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom, i32 0, i64 1, i64 2
  store i32 %add44, ptr addrspace(3) %arrayidx49, align 4, !tbaa !20
  %add53 = add i32 %add, 130
  %k = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom, i32 1
  store i32 %add53, ptr addrspace(3) %k, align 4, !tbaa !29
  %add59 = add i32 %add, 9000
  %arrayidx64 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom, i32 0, i64 0, i64 0
  store i32 %add59, ptr addrspace(3) %arrayidx64, align 4, !tbaa !20
  %add68 = add i32 %add, 9005
  %arrayidx73 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom, i32 0, i64 0, i64 1
  store i32 %add68, ptr addrspace(3) %arrayidx73, align 4, !tbaa !20
  %add77 = add i32 %add, 9010
  %arrayidx82 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom, i32 0, i64 0, i64 2
  store i32 %add77, ptr addrspace(3) %arrayidx82, align 4, !tbaa !20
  %add86 = add i32 %add, 9015
  %arrayidx91 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom, i32 0, i64 1, i64 0
  store i32 %add86, ptr addrspace(3) %arrayidx91, align 4, !tbaa !20
  %add95 = add i32 %add, 9020
  %arrayidx100 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom, i32 0, i64 1, i64 1
  store i32 %add95, ptr addrspace(3) %arrayidx100, align 4, !tbaa !20
  %add104 = add i32 %add, 9025
  %arrayidx109 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom, i32 0, i64 1, i64 2
  store i32 %add104, ptr addrspace(3) %arrayidx109, align 4, !tbaa !20
  %add113 = add i32 %add, 9030
  %k116 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom, i32 1
  store i32 %add113, ptr addrspace(3) %k116, align 4, !tbaa !29
  %inc = add nuw nsw i32 %i.0610, 1
  %exitcond.not = icmp eq i32 %inc, 7
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !31

for.cond169.for.cond.cleanup172_crit_edge:        ; preds = %for.body173
  %idxprom174.le = zext i32 %i1.0612 to i64
  %t0.sroa.0.0..sroa_idx.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom174.le, i32 0, i64 0, i64 0
  %t0.sroa.10.0..sroa_idx523.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom174.le, i32 0, i64 0, i64 1
  %t0.sroa.12.0..sroa_idx531.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom174.le, i32 0, i64 0, i64 2
  %t0.sroa.14.0..sroa_idx539.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom174.le, i32 0, i64 1, i64 0
  %t0.sroa.16.0..sroa_idx547.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom174.le, i32 0, i64 1, i64 1
  %t0.sroa.18.0..sroa_idx555.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom174.le, i32 0, i64 1, i64 2
  br label %for.cond.cleanup172

for.cond.cleanup172:                              ; preds = %for.cond169.for.cond.cleanup172_crit_edge, %for.cond.cleanup
  %t0.sroa.18.0.lcssa.in = phi ptr addrspace(3) [ %t0.sroa.18.0..sroa_idx555.le, %for.cond169.for.cond.cleanup172_crit_edge ], [ getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 0, i32 0, i64 1, i64 2), %for.cond.cleanup ]
  %t0.sroa.16.0.lcssa.in = phi ptr addrspace(3) [ %t0.sroa.16.0..sroa_idx547.le, %for.cond169.for.cond.cleanup172_crit_edge ], [ getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 0, i32 0, i64 1, i64 1), %for.cond.cleanup ]
  %t0.sroa.14.0.lcssa.in = phi ptr addrspace(3) [ %t0.sroa.14.0..sroa_idx539.le, %for.cond169.for.cond.cleanup172_crit_edge ], [ getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 0, i32 0, i64 1, i64 0), %for.cond.cleanup ]
  %t0.sroa.12.0.lcssa.in = phi ptr addrspace(3) [ %t0.sroa.12.0..sroa_idx531.le, %for.cond169.for.cond.cleanup172_crit_edge ], [ getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 0, i32 0, i64 0, i64 2), %for.cond.cleanup ]
  %t0.sroa.10.0.lcssa.in = phi ptr addrspace(3) [ %t0.sroa.10.0..sroa_idx523.le, %for.cond169.for.cond.cleanup172_crit_edge ], [ getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 0, i32 0, i64 0, i64 1), %for.cond.cleanup ]
  %t0.sroa.0.0.lcssa.in = phi ptr addrspace(3) [ %t0.sroa.0.0..sroa_idx.le, %for.cond169.for.cond.cleanup172_crit_edge ], [ @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, %for.cond.cleanup ]
  %t0.sroa.0.0.lcssa = load i32, ptr addrspace(3) %t0.sroa.0.0.lcssa.in, align 4
  %t0.sroa.10.0.lcssa = load i32, ptr addrspace(3) %t0.sroa.10.0.lcssa.in, align 4
  %t0.sroa.12.0.lcssa = load i32, ptr addrspace(3) %t0.sroa.12.0.lcssa.in, align 4
  %t0.sroa.14.0.lcssa = load i32, ptr addrspace(3) %t0.sroa.14.0.lcssa.in, align 4
  %t0.sroa.16.0.lcssa = load i32, ptr addrspace(3) %t0.sroa.16.0.lcssa.in, align 4
  %t0.sroa.18.0.lcssa = load i32, ptr addrspace(3) %t0.sroa.18.0.lcssa.in, align 4
  %mul187 = mul i32 %t0.sroa.0.0.lcssa, 3
  %add188 = add i32 %mul187, 44
  store i32 %t0.sroa.0.0.lcssa, ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, align 4, !tbaa.struct !33
  store i32 %t0.sroa.10.0.lcssa, ptr addrspace(3) getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 0, i32 0, i64 0, i64 1), align 4, !tbaa.struct !35
  store i32 %t0.sroa.12.0.lcssa, ptr addrspace(3) getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 0, i32 0, i64 0, i64 2), align 4, !tbaa.struct !36
  store i32 %t0.sroa.14.0.lcssa, ptr addrspace(3) getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 0, i32 0, i64 1, i64 0), align 4, !tbaa.struct !37
  store i32 %t0.sroa.16.0.lcssa, ptr addrspace(3) getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 0, i32 0, i64 1, i64 1), align 4, !tbaa.struct !38
  store i32 %t0.sroa.18.0.lcssa, ptr addrspace(3) getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 0, i32 0, i64 1, i64 2), align 4, !tbaa.struct !39
  store i32 %add188, ptr addrspace(3) getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 0, i32 1), align 4, !tbaa.struct !40
  %add195 = add i32 %0, 3
  %rem = urem i32 %add195, 7
  %idxprom196 = zext i32 %rem to i64
  %t1.sroa.6.0..sroa_idx492 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom196, i32 0, i64 0, i64 1
  %t1.sroa.10.0..sroa_idx500 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom196, i32 0, i64 1, i64 0
  %t1.sroa.14.0..sroa_idx508 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom196, i32 0, i64 1, i64 2
  %t1.sroa.0.0..sroa_idx488 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom196, i32 0, i64 0, i64 0
  %t1.sroa.8.0..sroa_idx496 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom196, i32 0, i64 0, i64 2
  %t1.sroa.12.0..sroa_idx504 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom196, i32 0, i64 1, i64 1
  %t1.sroa.16.0..sroa_idx512 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom196, i32 1
  store i32 %add143, ptr addrspace(3) %t1.sroa.0.0..sroa_idx488, align 4, !tbaa.struct !33
  store i32 %add147, ptr addrspace(3) %t1.sroa.6.0..sroa_idx492, align 4, !tbaa.struct !35
  store i32 %add151, ptr addrspace(3) %t1.sroa.8.0..sroa_idx496, align 4, !tbaa.struct !36
  store i32 %add155, ptr addrspace(3) %t1.sroa.10.0..sroa_idx500, align 4, !tbaa.struct !37
  store i32 %add159, ptr addrspace(3) %t1.sroa.12.0..sroa_idx504, align 4, !tbaa.struct !38
  store i32 %add163, ptr addrspace(3) %t1.sroa.14.0..sroa_idx508, align 4, !tbaa.struct !39
  store i32 %add167, ptr addrspace(3) %t1.sroa.16.0..sroa_idx512, align 4, !tbaa.struct !40
  br i1 %cmp171611, label %for.body206.lr.ph, label %for.cond221.preheader

for.body173:                                      ; preds = %for.body173, %for.cond.cleanup
  %i1.0612 = phi i32 [ %add176, %for.body173 ], [ 1, %for.cond.cleanup ]
  %add176 = add nuw i32 %i1.0612, 1
  %idxprom177 = zext i32 %add176 to i64
  %arrayidx178 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom177
  %2 = bitcast ptr addrspace(3) %arrayidx178 to ptr addrspace(3)
  tail call void @llvm.memcpy.p3.p3.i64(ptr addrspace(3) noundef align 4 dereferenceable(28) %2, ptr addrspace(3) noundef align 4 dereferenceable(28) getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 3), i64 28, i1 false), !tbaa.struct !33
  %exitcond648.not = icmp eq i32 %add176, %1
  br i1 %exitcond648.not, label %for.cond169.for.cond.cleanup172_crit_edge, label %for.body173, !llvm.loop !41

for.body206.lr.ph:                                ; preds = %for.cond.cleanup172
  %mul209 = mul i32 %0, 3
  %add210 = add i32 %mul209, 3
  %rem211 = urem i32 %add210, 7
  %idxprom212 = zext i32 %rem211 to i64
  %arrayidx213 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom212
  %3 = bitcast ptr addrspace(3) %arrayidx213 to ptr addrspace(3)
  br label %for.body206

for.cond201.for.cond221.preheader_crit_edge:      ; preds = %for.body206
  %t1.sroa.0.0..sroa_idx.le = getelementptr inbounds %struct.F, ptr addrspace(3) %arrayidx208, i64 0, i32 0, i64 0, i64 0
  %t1.sroa.0.0.copyload.le = load i32, ptr addrspace(3) %t1.sroa.0.0..sroa_idx.le, align 4, !tbaa.struct !33
  %t1.sroa.6.0..sroa_idx491.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom207, i32 0, i64 0, i64 1
  %t1.sroa.6.0.copyload.le = load i32, ptr addrspace(3) %t1.sroa.6.0..sroa_idx491.le, align 4, !tbaa.struct !35
  %t1.sroa.8.0..sroa_idx495.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom207, i32 0, i64 0, i64 2
  %t1.sroa.8.0.copyload.le = load i32, ptr addrspace(3) %t1.sroa.8.0..sroa_idx495.le, align 4, !tbaa.struct !36
  %t1.sroa.10.0..sroa_idx499.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom207, i32 0, i64 1, i64 0
  %t1.sroa.10.0.copyload.le = load i32, ptr addrspace(3) %t1.sroa.10.0..sroa_idx499.le, align 4, !tbaa.struct !37
  %t1.sroa.12.0..sroa_idx503.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom207, i32 0, i64 1, i64 1
  %t1.sroa.12.0.copyload.le = load i32, ptr addrspace(3) %t1.sroa.12.0..sroa_idx503.le, align 4, !tbaa.struct !38
  %t1.sroa.14.0..sroa_idx507.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom207, i32 0, i64 1, i64 2
  %t1.sroa.14.0.copyload.le = load i32, ptr addrspace(3) %t1.sroa.14.0..sroa_idx507.le, align 4, !tbaa.struct !39
  %t1.sroa.16.0..sroa_idx511.le = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom207, i32 1
  %t1.sroa.16.0.copyload.le = load i32, ptr addrspace(3) %t1.sroa.16.0..sroa_idx511.le, align 4, !tbaa.struct !40
  br label %for.cond221.preheader

for.cond221.preheader:                            ; preds = %for.cond201.for.cond221.preheader_crit_edge, %for.cond.cleanup172
  %t1.sroa.16.0.lcssa = phi i32 [ %t1.sroa.16.0.copyload.le, %for.cond201.for.cond221.preheader_crit_edge ], [ %add167, %for.cond.cleanup172 ]
  %t1.sroa.14.0.lcssa = phi i32 [ %t1.sroa.14.0.copyload.le, %for.cond201.for.cond221.preheader_crit_edge ], [ %add163, %for.cond.cleanup172 ]
  %t1.sroa.12.0.lcssa = phi i32 [ %t1.sroa.12.0.copyload.le, %for.cond201.for.cond221.preheader_crit_edge ], [ %add159, %for.cond.cleanup172 ]
  %t1.sroa.10.0.lcssa = phi i32 [ %t1.sroa.10.0.copyload.le, %for.cond201.for.cond221.preheader_crit_edge ], [ %add155, %for.cond.cleanup172 ]
  %t1.sroa.8.0.lcssa = phi i32 [ %t1.sroa.8.0.copyload.le, %for.cond201.for.cond221.preheader_crit_edge ], [ %add151, %for.cond.cleanup172 ]
  %t1.sroa.6.0.lcssa = phi i32 [ %t1.sroa.6.0.copyload.le, %for.cond201.for.cond221.preheader_crit_edge ], [ %add147, %for.cond.cleanup172 ]
  %t1.sroa.0.0.lcssa = phi i32 [ %t1.sroa.0.0.copyload.le, %for.cond201.for.cond221.preheader_crit_edge ], [ %add143, %for.cond.cleanup172 ]
  br label %for.body224

for.body206:                                      ; preds = %for.body206, %for.body206.lr.ph
  %i3.0632 = phi i32 [ 1, %for.body206.lr.ph ], [ %inc218, %for.body206 ]
  %sub = add i32 %i3.0632, -1
  %idxprom207 = zext i32 %sub to i64
  %arrayidx208 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom207
  %4 = bitcast ptr addrspace(3) %arrayidx208 to ptr addrspace(3)
  tail call void @llvm.memcpy.p3.p3.i64(ptr addrspace(3) noundef align 4 dereferenceable(28) getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 2), ptr addrspace(3) noundef align 4 dereferenceable(28) %4, i64 28, i1 false), !tbaa.struct !33
  tail call void @llvm.memcpy.p3.p3.i64(ptr addrspace(3) noundef align 4 dereferenceable(28) %3, ptr addrspace(3) noundef align 4 dereferenceable(28) getelementptr inbounds ([7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 1), i64 28, i1 false), !tbaa.struct !33
  %inc218 = add nuw i32 %i3.0632, 1
  %exitcond649.not = icmp eq i32 %inc218, %1
  br i1 %exitcond649.not, label %for.cond201.for.cond221.preheader_crit_edge, label %for.body206, !llvm.loop !42

for.cond.cleanup223:                              ; preds = %for.body224
  store i32 %add271, ptr addrspace(1) %o, align 4, !tbaa !20, !alias.scope !27, !noalias !24
  br label %for.body280

for.body224:                                      ; preds = %for.body224, %for.cond221.preheader
  %i220.0645 = phi i32 [ 0, %for.cond221.preheader ], [ %inc273, %for.body224 ]
  %h.0644 = phi i32 [ 0, %for.cond221.preheader ], [ %add271, %for.body224 ]
  %mul225 = mul i32 %h.0644, 31
  %idxprom226 = zext i32 %i220.0645 to i64
  %arrayidx230 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom226, i32 0, i64 0, i64 0
  %5 = load i32, ptr addrspace(3) %arrayidx230, align 4, !tbaa !20
  %add231 = add i32 %mul225, %5
  %mul232 = mul i32 %add231, 31
  %arrayidx237 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom226, i32 0, i64 0, i64 1
  %6 = load i32, ptr addrspace(3) %arrayidx237, align 4, !tbaa !20
  %add238 = add i32 %mul232, %6
  %mul239 = mul i32 %add238, 31
  %arrayidx244 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom226, i32 0, i64 0, i64 2
  %7 = load i32, ptr addrspace(3) %arrayidx244, align 4, !tbaa !20
  %add245 = add i32 %mul239, %7
  %mul246 = mul i32 %add245, 31
  %arrayidx251 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom226, i32 0, i64 1, i64 0
  %8 = load i32, ptr addrspace(3) %arrayidx251, align 4, !tbaa !20
  %add252 = add i32 %mul246, %8
  %mul253 = mul i32 %add252, 31
  %arrayidx258 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom226, i32 0, i64 1, i64 1
  %9 = load i32, ptr addrspace(3) %arrayidx258, align 4, !tbaa !20
  %add259 = add i32 %mul253, %9
  %mul260 = mul i32 %add259, 31
  %arrayidx265 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom226, i32 0, i64 1, i64 2
  %10 = load i32, ptr addrspace(3) %arrayidx265, align 4, !tbaa !20
  %add266 = add i32 %mul260, %10
  %mul267 = mul i32 %add266, 31
  %k270 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1x, i64 0, i64 %idxprom226, i32 1
  %11 = load i32, ptr addrspace(3) %k270, align 4, !tbaa !29
  %add271 = add i32 %mul267, %11
  %inc273 = add nuw nsw i32 %i220.0645, 1
  %exitcond650.not = icmp eq i32 %inc273, 7
  br i1 %exitcond650.not, label %for.cond.cleanup223, label %for.body224, !llvm.loop !43

for.cond.cleanup279:                              ; preds = %for.body280
  %add335 = add i32 %phi.bo, %t0.sroa.0.0.lcssa
  %mul336 = mul i32 %add335, 31
  %add340 = add i32 %mul336, %t0.sroa.10.0.lcssa
  %mul341 = mul i32 %add340, 31
  %add345 = add i32 %mul341, %t0.sroa.12.0.lcssa
  %mul346 = mul i32 %add345, 31
  %add350 = add i32 %mul346, %t0.sroa.14.0.lcssa
  %mul351 = mul i32 %add350, 31
  %add355 = add i32 %mul351, %t0.sroa.16.0.lcssa
  %mul356 = mul i32 %add355, 31
  %add360 = add i32 %mul356, %t0.sroa.18.0.lcssa
  %mul361 = mul i32 %add360, 31
  %add363 = add i32 %mul361, %add188
  %mul364 = mul i32 %add363, 31
  %add368 = add i32 %mul364, %t1.sroa.0.0.lcssa
  %mul369 = mul i32 %add368, 31
  %add373 = add i32 %mul369, %t1.sroa.6.0.lcssa
  %mul374 = mul i32 %add373, 31
  %add378 = add i32 %mul374, %t1.sroa.8.0.lcssa
  %mul379 = mul i32 %add378, 31
  %add383 = add i32 %mul379, %t1.sroa.10.0.lcssa
  %mul384 = mul i32 %add383, 31
  %add388 = add i32 %mul384, %t1.sroa.12.0.lcssa
  %mul389 = mul i32 %add388, 31
  %add393 = add i32 %mul389, %t1.sroa.14.0.lcssa
  %mul394 = mul i32 %add393, 31
  %add396 = add i32 %mul394, %t1.sroa.16.0.lcssa
  %arrayidx397 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add396, ptr addrspace(1) %arrayidx397, align 4, !tbaa !20, !alias.scope !27, !noalias !24
  ret void

for.body280:                                      ; preds = %for.body280, %for.cond.cleanup223
  %i276.0647 = phi i32 [ 0, %for.cond.cleanup223 ], [ %inc329, %for.body280 ]
  %h.1646 = phi i32 [ 0, %for.cond.cleanup223 ], [ %phi.bo, %for.body280 ]
  %idxprom282 = zext i32 %i276.0647 to i64
  %arrayidx286 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom282, i32 0, i64 0, i64 0
  %12 = load i32, ptr addrspace(3) %arrayidx286, align 4, !tbaa !20
  %add287 = add i32 %12, %h.1646
  %mul288 = mul i32 %add287, 31
  %arrayidx293 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom282, i32 0, i64 0, i64 1
  %13 = load i32, ptr addrspace(3) %arrayidx293, align 4, !tbaa !20
  %add294 = add i32 %mul288, %13
  %mul295 = mul i32 %add294, 31
  %arrayidx300 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom282, i32 0, i64 0, i64 2
  %14 = load i32, ptr addrspace(3) %arrayidx300, align 4, !tbaa !20
  %add301 = add i32 %mul295, %14
  %mul302 = mul i32 %add301, 31
  %arrayidx307 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom282, i32 0, i64 1, i64 0
  %15 = load i32, ptr addrspace(3) %arrayidx307, align 4, !tbaa !20
  %add308 = add i32 %mul302, %15
  %mul309 = mul i32 %add308, 31
  %arrayidx314 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom282, i32 0, i64 1, i64 1
  %16 = load i32, ptr addrspace(3) %arrayidx314, align 4, !tbaa !20
  %add315 = add i32 %mul309, %16
  %mul316 = mul i32 %add315, 31
  %arrayidx321 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom282, i32 0, i64 1, i64 2
  %17 = load i32, ptr addrspace(3) %arrayidx321, align 4, !tbaa !20
  %add322 = add i32 %mul316, %17
  %mul323 = mul i32 %add322, 31
  %k326 = getelementptr inbounds [7 x %struct.F], ptr addrspace(3) @_ZZ3k44PU9MTLdeviceKhPU9MTLdevicejRU11MTLconstantKjE1y, i64 0, i64 %idxprom282, i32 1
  %18 = load i32, ptr addrspace(3) %k326, align 4, !tbaa !29
  %add327 = add i32 %mul323, %18
  %inc329 = add nuw nsw i32 %i276.0647, 1
  %phi.bo = mul i32 %add327, 31
  %exitcond651.not = icmp eq i32 %inc329, 7
  br i1 %exitcond651.not, label %for.cond.cleanup279, label %for.body280, !llvm.loop !44
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i32 @air.min.u.i32(i32, i32) local_unnamed_addr #1

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p3.p3.i64(ptr addrspace(3) noalias nocapture writeonly, ptr addrspace(3) noalias nocapture readonly, i64, i1 immarg) #2

attributes #0 = { mustprogress nofree nosync nounwind "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #2 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nounwind willreturn memory(none) }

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
!14 = !{ptr @k44, !15, !16}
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
!26 = distinct !{!26, !"air-alias-scopes(k44)"}
!27 = !{!28}
!28 = distinct !{!28, !26, !"air-alias-scope-arg(1)"}
!29 = !{!30, !21, i64 24}
!30 = !{!"_ZTS1F", !22, i64 0, !21, i64 24}
!31 = distinct !{!31, !32}
!32 = !{!"llvm.loop.mustprogress"}
!33 = !{i64 0, i64 24, !34, i64 24, i64 4, !20}
!34 = !{!22, !22, i64 0}
!35 = !{i64 0, i64 20, !34, i64 20, i64 4, !20}
!36 = !{i64 0, i64 16, !34, i64 16, i64 4, !20}
!37 = !{i64 0, i64 12, !34, i64 12, i64 4, !20}
!38 = !{i64 0, i64 8, !34, i64 8, i64 4, !20}
!39 = !{i64 0, i64 4, !34, i64 4, i64 4, !20}
!40 = !{i64 0, i64 4, !20}
!41 = distinct !{!41, !32}
!42 = distinct !{!42, !32}
!43 = distinct !{!43, !32}
!44 = distinct !{!44, !32}

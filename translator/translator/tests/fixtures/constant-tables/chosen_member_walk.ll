; ModuleID = 'nvmtl-air'
source_filename = "q11"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.Inner = type { i16, i8, <2 x float>, i32, i8 }
%struct.Rec = type { i8, <3 x float>, [2 x %struct.Inner], i16, i8, [13 x i8] }

@_ZL2TA = internal addrspace(2) constant [6 x { i8, <3 x float>, [2 x %struct.Inner], i16, i8 }] [{ i8, <3 x float>, [2 x %struct.Inner], i16, i8 } { i8 40, <3 x float> <float -1.750000e+00, float -1.000000e+00, float -2.500000e-01>, [2 x %struct.Inner] [%struct.Inner { i16 211, i8 94, <2 x float> <float 2.500000e-01, float -2.000000e+00>, i32 1333, i8 54 }, %struct.Inner { i16 248, i8 123, <2 x float> <float 1.000000e+00, float 5.000000e-01>, i32 1444, i8 71 }], i16 573, i8 18 }, { i8, <3 x float>, [2 x %struct.Inner], i16, i8 } { i8 71, <3 x float> <float -1.250000e+00, float -5.000000e-01, float 2.500000e-01>, [2 x %struct.Inner] [%struct.Inner { i16 285, i8 -104, <2 x float> <float 1.750000e+00, float 3.000000e+00>, i32 1555, i8 88 }, %struct.Inner { i16 322, i8 -75, <2 x float> <float -1.750000e+00, float -1.000000e+00>, i32 1666, i8 105 }], i16 646, i8 31 }, { i8, <3 x float>, [2 x %struct.Inner], i16, i8 } { i8 102, <3 x float> <float -7.500000e-01, float 0.000000e+00, float 7.500000e-01>, [2 x %struct.Inner] [%struct.Inner { i16 359, i8 -46, <2 x float> <float -1.000000e+00, float 1.500000e+00>, i32 1777, i8 122 }, %struct.Inner { i16 396, i8 -17, <2 x float> <float -2.500000e-01, float -2.500000e+00>, i32 1888, i8 -117 }], i16 719, i8 44 }, { i8, <3 x float>, [2 x %struct.Inner], i16, i8 } { i8 -123, <3 x float> <float -2.500000e-01, float 5.000000e-01, float 1.250000e+00>, [2 x %struct.Inner] [%struct.Inner { i16 433, i8 17, <2 x float> <float 5.000000e-01, float 0.000000e+00>, i32 1999, i8 -100 }, %struct.Inner { i16 470, i8 46, <2 x float> <float 1.250000e+00, float 2.500000e+00>, i32 2110, i8 -83 }], i16 792, i8 57 }, { i8, <3 x float>, [2 x %struct.Inner], i16, i8 } { i8 -92, <3 x float> <float 2.500000e-01, float 1.000000e+00, float 1.750000e+00>, [2 x %struct.Inner] [%struct.Inner { i16 507, i8 75, <2 x float> <float 2.000000e+00, float -1.500000e+00>, i32 2221, i8 -66 }, %struct.Inner { i16 544, i8 104, <2 x float> <float -1.500000e+00, float 1.000000e+00>, i32 2332, i8 -49 }], i16 865, i8 70 }, { i8, <3 x float>, [2 x %struct.Inner], i16, i8 } { i8 -61, <3 x float> <float 7.500000e-01, float 1.500000e+00, float 2.250000e+00>, [2 x %struct.Inner] [%struct.Inner { i16 581, i8 -123, <2 x float> <float -7.500000e-01, float -3.000000e+00>, i32 2443, i8 -32 }, %struct.Inner { i16 618, i8 -94, <2 x float> <float 0.000000e+00, float -5.000000e-01>, i32 2554, i8 0 }], i16 938, i8 83 }], align 16
@_ZL2TB = internal addrspace(2) constant [5 x { i8, <3 x float>, [2 x %struct.Inner], i16, i8 }] [{ i8, <3 x float>, [2 x %struct.Inner], i16, i8 } { i8 99, <3 x float> <float -1.500000e+00, float -7.500000e-01, float 0.000000e+00>, [2 x %struct.Inner] [%struct.Inner { i16 951, i8 -84, <2 x float> <float -1.750000e+00, float 2.500000e+00>, i32 3553, i8 -103 }, %struct.Inner { i16 988, i8 -55, <2 x float> <float -1.000000e+00, float -1.500000e+00>, i32 3664, i8 -86 }], i16 1303, i8 -108 }, { i8, <3 x float>, [2 x %struct.Inner], i16, i8 } { i8 -126, <3 x float> <float -1.000000e+00, float -2.500000e-01, float 5.000000e-01>, [2 x %struct.Inner] [%struct.Inner { i16 125, i8 -26, <2 x float> <float -2.500000e-01, float 1.000000e+00>, i32 3775, i8 -69 }, %struct.Inner { i16 162, i8 8, <2 x float> <float 5.000000e-01, float -3.000000e+00>, i32 3886, i8 -52 }], i16 1376, i8 -95 }, { i8, <3 x float>, [2 x %struct.Inner], i16, i8 } { i8 -95, <3 x float> <float -5.000000e-01, float 2.500000e-01, float 1.000000e+00>, [2 x %struct.Inner] [%struct.Inner { i16 199, i8 37, <2 x float> <float 1.250000e+00, float -5.000000e-01>, i32 3997, i8 -35 }, %struct.Inner { i16 236, i8 66, <2 x float> splat (float 2.000000e+00), i32 4108, i8 -18 }], i16 1449, i8 -82 }, { i8, <3 x float>, [2 x %struct.Inner], i16, i8 } { i8 -64, <3 x float> <float 0.000000e+00, float 7.500000e-01, float 1.500000e+00>, [2 x %struct.Inner] [%struct.Inner { i16 273, i8 95, <2 x float> <float -1.500000e+00, float -2.000000e+00>, i32 4219, i8 14 }, %struct.Inner { i16 310, i8 124, <2 x float> <float -7.500000e-01, float 5.000000e-01>, i32 4330, i8 31 }], i16 1522, i8 -69 }, { i8, <3 x float>, [2 x %struct.Inner], i16, i8 } { i8 -33, <3 x float> <float 5.000000e-01, float 1.250000e+00, float 2.000000e+00>, [2 x %struct.Inner] [%struct.Inner { i16 347, i8 -103, <2 x float> <float 0.000000e+00, float 3.000000e+00>, i32 4441, i8 48 }, %struct.Inner { i16 384, i8 -74, <2 x float> <float 7.500000e-01, float -1.000000e+00>, i32 4552, i8 65 }], i16 1595, i8 -56 }], align 16

; Function Attrs: convergent mustprogress nofree nosync nounwind memory(argmem: write)
define void @q11(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %and = and i32 %0, 1
  %tobool.not = icmp eq i32 %and, 0
  br i1 %tobool.not, label %cond.false, label %cond.true

cond.true:                                        ; preds = %entry
  %add = add i32 %0, 2
  %rem = urem i32 %add, 5
  %idxprom = zext i32 %rem to i64
  %arrayidx = getelementptr inbounds [5 x %struct.Rec], ptr addrspace(2) @_ZL2TB, i64 0, i64 %idxprom
  br label %cond.end

cond.false:                                       ; preds = %entry
  %add1 = add i32 %0, 3
  %rem2 = urem i32 %add1, 6
  %idxprom3 = zext i32 %rem2 to i64
  %arrayidx4 = getelementptr inbounds [6 x %struct.Rec], ptr addrspace(2) @_ZL2TA, i64 0, i64 %idxprom3
  br label %cond.end

cond.end:                                         ; preds = %cond.false, %cond.true
  %cond = phi ptr addrspace(2) [ %arrayidx, %cond.true ], [ %arrayidx4, %cond.false ]
  %call = tail call fastcc i32 @_ZL7rec_refRU11MTLconstantK3Rec(ptr addrspace(2) noundef align 16 dereferenceable(96) %cond) #3
  store i32 %call, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !29, !noalias !26
  %arrayidx6 = getelementptr inbounds %struct.Rec, ptr addrspace(2) %cond, i64 0, i32 2, i64 0
  br label %for.body.i

for.body.i:                                       ; preds = %for.body.i, %cond.end
  %p.addr.012.i = phi ptr addrspace(2) [ %incdec.ptr.i, %for.body.i ], [ %arrayidx6, %cond.end ]
  %acc.011.i = phi i32 [ %add.i, %for.body.i ], [ 7, %cond.end ]
  %i.010.i = phi i32 [ %inc.i, %for.body.i ], [ 0, %cond.end ]
  %agg.tmp.sroa.0.0..sroa_idx.i = getelementptr inbounds %struct.Inner, ptr addrspace(2) %p.addr.012.i, i64 0, i32 0
  %agg.tmp.sroa.0.0.copyload.i = load i16, ptr addrspace(2) %agg.tmp.sroa.0.0..sroa_idx.i, align 8, !tbaa.struct !31
  %agg.tmp.sroa.2.0..sroa_idx.i = getelementptr inbounds %struct.Inner, ptr addrspace(2) %p.addr.012.i, i64 0, i32 1
  %agg.tmp.sroa.2.0.copyload.i = load i8, ptr addrspace(2) %agg.tmp.sroa.2.0..sroa_idx.i, align 2, !tbaa.struct !35
  %agg.tmp.sroa.31.0..sroa_idx2.i = getelementptr inbounds %struct.Inner, ptr addrspace(2) %p.addr.012.i, i64 0, i32 2
  %agg.tmp.sroa.31.0.copyload.i = load <2 x float>, ptr addrspace(2) %agg.tmp.sroa.31.0..sroa_idx2.i, align 8, !tbaa.struct !36
  %agg.tmp.sroa.4.0..sroa_idx3.i = getelementptr inbounds %struct.Inner, ptr addrspace(2) %p.addr.012.i, i64 0, i32 3
  %agg.tmp.sroa.4.0.copyload.i = load i32, ptr addrspace(2) %agg.tmp.sroa.4.0..sroa_idx3.i, align 8, !tbaa.struct !37
  %agg.tmp.sroa.5.0..sroa_idx.i = getelementptr inbounds %struct.Inner, ptr addrspace(2) %p.addr.012.i, i64 0, i32 4
  %agg.tmp.sroa.5.0.copyload.i = load i8, ptr addrspace(2) %agg.tmp.sroa.5.0..sroa_idx.i, align 4, !tbaa.struct !38
  %conv.i.i = zext i16 %agg.tmp.sroa.0.0.copyload.i to i32
  %conv1.i.i = zext i8 %agg.tmp.sroa.2.0.copyload.i to i32
  %mul2.i.i = mul nuw nsw i32 %conv1.i.i, 5
  %1 = extractelement <2 x float> %agg.tmp.sroa.31.0.copyload.i, i64 0
  %mul.i.i.i = fmul fast float %1, 1.600000e+01
  %2 = tail call i32 @air.convert.s.i32.f.f32(float %mul.i.i.i) #4
  %3 = mul i32 %2, 7
  %4 = extractelement <2 x float> %agg.tmp.sroa.31.0.copyload.i, i64 1
  %mul.i14.i.i = fmul fast float %4, 1.600000e+01
  %5 = tail call i32 @air.convert.s.i32.f.f32(float %mul.i14.i.i) #4
  %6 = mul i32 %5, 11
  %conv10.i.i = zext i8 %agg.tmp.sroa.5.0.copyload.i to i32
  %mul11.i.i = mul nuw nsw i32 %conv10.i.i, 13
  %reass.add.i = add i32 %acc.011.i, %conv.i.i
  %reass.mul.i = mul i32 %reass.add.i, 3
  %add.i.i = or i32 %mul2.i.i, 73728
  %add4.i.i = add i32 %add.i.i, %agg.tmp.sroa.4.0.copyload.i
  %add8.i.i = add i32 %add4.i.i, %reass.mul.i
  %add9.i.i = add i32 %add8.i.i, %mul11.i.i
  %add12.i.i = add i32 %add9.i.i, %3
  %add.i = add i32 %add12.i.i, %6
  %incdec.ptr.i = getelementptr inbounds %struct.Inner, ptr addrspace(2) %p.addr.012.i, i64 1
  %inc.i = add nuw nsw i32 %i.010.i, 1
  %exitcond.not.i = icmp eq i32 %inc.i, 2
  br i1 %exitcond.not.i, label %_ZL15walk_inners_ptrPU11MTLconstantK5Innerj.exit, label %for.body.i, !llvm.loop !39

_ZL15walk_inners_ptrPU11MTLconstantK5Innerj.exit: ; preds = %for.body.i
  %tag = getelementptr inbounds %struct.Rec, ptr addrspace(2) %cond, i64 0, i32 0
  %7 = load i8, ptr addrspace(2) %tag, align 16, !tbaa !41
  %conv = zext i8 %7 to i32
  %mul = mul nuw nsw i32 %conv, 101
  %add8 = add i32 %mul, %add.i
  %arrayidx9 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add8, ptr addrspace(1) %arrayidx9, align 4, !tbaa !22, !alias.scope !29, !noalias !26
  ret void
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i32 @air.convert.s.i32.f.f32(float) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
define internal fastcc i32 @_ZL7rec_refRU11MTLconstantK3Rec(ptr addrspace(2) nocapture noundef readonly align 16 dereferenceable(96) %r) unnamed_addr #2 {
entry:
  %flag = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 4
  %0 = load i8, ptr addrspace(2) %flag, align 2, !tbaa !43
  %conv = zext i8 %0 to i32
  %mul = mul nuw nsw i32 %conv, 200000
  %v = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 1
  %1 = load <3 x float>, ptr addrspace(2) %v, align 16
  %2 = extractelement <3 x float> %1, i64 2
  %mul.i = fmul fast float %2, 1.600000e+01
  %3 = tail call i32 @air.convert.s.i32.f.f32(float %mul.i) #4
  %4 = extractelement <3 x float> %1, i64 0
  %mul.i37 = fmul fast float %4, 1.600000e+01
  %5 = tail call i32 @air.convert.s.i32.f.f32(float %mul.i37) #4
  %6 = extractelement <3 x float> %1, i64 1
  %mul.i39 = fmul fast float %6, 1.600000e+01
  %7 = tail call i32 @air.convert.s.i32.f.f32(float %mul.i39) #4
  %agg.tmp.sroa.0.0..sroa_idx = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 2, i64 1, i32 0
  %agg.tmp.sroa.0.0.copyload = load i16, ptr addrspace(2) %agg.tmp.sroa.0.0..sroa_idx, align 8, !tbaa.struct !31
  %agg.tmp.sroa.2.0..sroa_idx = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 2, i64 1, i32 1
  %agg.tmp.sroa.2.0.copyload = load i8, ptr addrspace(2) %agg.tmp.sroa.2.0..sroa_idx, align 2, !tbaa.struct !35
  %agg.tmp.sroa.327.0..sroa_idx28 = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 2, i64 1, i32 2
  %agg.tmp.sroa.327.0.copyload = load <2 x float>, ptr addrspace(2) %agg.tmp.sroa.327.0..sroa_idx28, align 16, !tbaa.struct !36
  %agg.tmp.sroa.4.0..sroa_idx29 = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 2, i64 1, i32 3
  %agg.tmp.sroa.4.0.copyload = load i32, ptr addrspace(2) %agg.tmp.sroa.4.0..sroa_idx29, align 8, !tbaa.struct !37
  %agg.tmp.sroa.5.0..sroa_idx = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 2, i64 1, i32 4
  %agg.tmp.sroa.5.0.copyload = load i8, ptr addrspace(2) %agg.tmp.sroa.5.0..sroa_idx, align 4, !tbaa.struct !38
  %conv.i = zext i16 %agg.tmp.sroa.0.0.copyload to i32
  %conv1.i = zext i8 %agg.tmp.sroa.2.0.copyload to i32
  %8 = extractelement <2 x float> %agg.tmp.sroa.327.0.copyload, i64 0
  %mul.i.i = fmul fast float %8, 1.600000e+01
  %9 = tail call i32 @air.convert.s.i32.f.f32(float %mul.i.i) #4
  %10 = extractelement <2 x float> %agg.tmp.sroa.327.0.copyload, i64 1
  %mul.i14.i = fmul fast float %10, 1.600000e+01
  %11 = tail call i32 @air.convert.s.i32.f.f32(float %mul.i14.i) #4
  %12 = mul i32 %11, 11
  %conv10.i = zext i8 %agg.tmp.sroa.5.0.copyload to i32
  %mul11.i = mul nuw nsw i32 %conv10.i, 13
  %agg.tmp12.sroa.0.0..sroa_idx = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 2, i64 0, i32 0
  %agg.tmp12.sroa.0.0.copyload = load i16, ptr addrspace(2) %agg.tmp12.sroa.0.0..sroa_idx, align 16, !tbaa.struct !31
  %agg.tmp12.sroa.2.0..sroa_idx = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 2, i64 0, i32 1
  %agg.tmp12.sroa.2.0.copyload = load i8, ptr addrspace(2) %agg.tmp12.sroa.2.0..sroa_idx, align 2, !tbaa.struct !35
  %agg.tmp12.sroa.324.0..sroa_idx25 = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 2, i64 0, i32 2
  %agg.tmp12.sroa.324.0.copyload = load <2 x float>, ptr addrspace(2) %agg.tmp12.sroa.324.0..sroa_idx25, align 8, !tbaa.struct !36
  %agg.tmp12.sroa.4.0..sroa_idx26 = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 2, i64 0, i32 3
  %agg.tmp12.sroa.4.0.copyload = load i32, ptr addrspace(2) %agg.tmp12.sroa.4.0..sroa_idx26, align 16, !tbaa.struct !37
  %agg.tmp12.sroa.5.0..sroa_idx = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 2, i64 0, i32 4
  %agg.tmp12.sroa.5.0.copyload = load i8, ptr addrspace(2) %agg.tmp12.sroa.5.0..sroa_idx, align 4, !tbaa.struct !38
  %conv.i43 = zext i16 %agg.tmp12.sroa.0.0.copyload to i32
  %mul.i44 = mul nuw nsw i32 %conv.i43, 3
  %conv1.i45 = zext i8 %agg.tmp12.sroa.2.0.copyload to i32
  %mul2.i46 = mul nuw nsw i32 %conv1.i45, 5
  %13 = extractelement <2 x float> %agg.tmp12.sroa.324.0.copyload, i64 0
  %mul.i.i47 = fmul fast float %13, 1.600000e+01
  %14 = tail call i32 @air.convert.s.i32.f.f32(float %mul.i.i47) #4
  %15 = mul i32 %14, 7
  %16 = extractelement <2 x float> %agg.tmp12.sroa.324.0.copyload, i64 1
  %mul.i14.i48 = fmul fast float %16, 1.600000e+01
  %17 = tail call i32 @air.convert.s.i32.f.f32(float %mul.i14.i48) #4
  %18 = mul i32 %17, 11
  %conv10.i49 = zext i8 %agg.tmp12.sroa.5.0.copyload to i32
  %mul11.i50 = mul nuw nsw i32 %conv10.i49, 13
  %code = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 3
  %19 = load i16, ptr addrspace(2) %code, align 16, !tbaa !44
  %conv18 = zext i16 %19 to i32
  %mul19 = mul nuw nsw i32 %conv18, 23
  %tag = getelementptr inbounds %struct.Rec, ptr addrspace(2) %r, i64 0, i32 0
  %20 = load i8, ptr addrspace(2) %tag, align 16, !tbaa !41
  %conv21 = zext i8 %20 to i32
  %mul22 = mul nuw nsw i32 %conv21, 29
  %mul3.i51 = add i32 %3, 73728
  %add.i52 = add i32 %mul3.i51, %conv.i
  %add4.i53 = add i32 %add.i52, %mul.i44
  %add8.i54 = add i32 %add4.i53, %mul2.i46
  %add9.i55 = add i32 %add8.i54, %agg.tmp12.sroa.4.0.copyload
  %add12.i56 = add i32 %add9.i55, %mul11.i50
  %reass.add = add i32 %add12.i56, %15
  %reass.add57 = add i32 %reass.add, %18
  %reass.mul = mul i32 %reass.add57, 3
  %reass.add58 = add i32 %9, %7
  %reass.mul59 = mul i32 %reass.add58, 7
  %reass.add60 = add i32 %5, %conv1.i
  %reass.mul61 = mul i32 %reass.add60, 5
  %mul4 = add nuw nsw i32 %mul, 135168
  %mul1 = add i32 %mul4, %agg.tmp.sroa.4.0.copyload
  %add = add i32 %mul1, %reass.mul61
  %add5 = add i32 %add, %mul11.i
  %add9 = add i32 %add5, %12
  %add11 = add i32 %add9, %reass.mul59
  %add17 = add i32 %add11, %mul19
  %add20 = add i32 %add17, %mul22
  %add23 = add i32 %add20, %reass.mul
  ret i32 %add23
}

attributes #0 = { convergent mustprogress nofree nosync nounwind memory(argmem: write) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="64" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #2 = { mustprogress nofree nosync nounwind willreturn memory(none) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="64" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #3 = { nobuiltin "no-builtins" }
attributes #4 = { nounwind willreturn memory(none) }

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
!14 = !{ptr @q11, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a", !"air.arg_unused"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s", !"air.arg_unused"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q11)"}
!29 = !{!30}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(2)"}
!31 = !{i64 0, i64 2, !32, i64 2, i64 1, !34, i64 8, i64 8, !34, i64 16, i64 4, !22, i64 20, i64 1, !34}
!32 = !{!33, !33, i64 0}
!33 = !{!"short", !24, i64 0}
!34 = !{!24, !24, i64 0}
!35 = !{i64 0, i64 1, !34, i64 6, i64 8, !34, i64 14, i64 4, !22, i64 18, i64 1, !34}
!36 = !{i64 0, i64 8, !34, i64 8, i64 4, !22, i64 12, i64 1, !34}
!37 = !{i64 0, i64 4, !22, i64 4, i64 1, !34}
!38 = !{i64 0, i64 1, !34}
!39 = distinct !{!39, !40}
!40 = !{!"llvm.loop.mustprogress"}
!41 = !{!42, !24, i64 0}
!42 = !{!"_ZTS3Rec", !24, i64 0, !24, i64 16, !24, i64 32, !33, i64 80, !24, i64 82}
!43 = !{!42, !24, i64 82}
!44 = !{!42, !33, i64 80}

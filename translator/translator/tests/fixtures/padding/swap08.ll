; ModuleID = 'nvmtl-air'
source_filename = "q08"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.Item = type { i32, [4 x i32], i32, [4 x i8] }

; Function Attrs: mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @q08(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %t.i94 = alloca %struct.Item, align 4
  %t.i = alloca %struct.Item, align 4
  %loc = alloca [6 x %struct.Item], align 4
  %tmp = alloca %struct.Item, align 4
  %0 = bitcast ptr addrspace(1) %s to ptr addrspace(1)
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  br label %for.body.i

for.body.i:                                       ; preds = %for.body.i, %entry
  %i.07.i = phi i32 [ 0, %entry ], [ %inc.i, %for.body.i ]
  %call.i = tail call fastcc { i32, [4 x i32], i32, [4 x i8] } @_ZL9make_itemPU9MTLdeviceKhPU9MTLdeviceKjjj(ptr addrspace(1) noundef %a, ptr addrspace(1) noundef %b, i32 noundef %i.07.i, i32 noundef %1) #4, !alias.scope !34, !noalias !35
  %newret.i = extractvalue { i32, [4 x i32], i32, [4 x i8] } %call.i, 0
  %newret1.i = extractvalue { i32, [4 x i32], i32, [4 x i8] } %call.i, 1
  %newret3.i = extractvalue { i32, [4 x i32], i32, [4 x i8] } %call.i, 2
  %newret5.i = extractvalue { i32, [4 x i32], i32, [4 x i8] } %call.i, 3
  %.fca.0.extract.i = extractvalue [4 x i32] %newret1.i, 0
  %.fca.1.extract.i = extractvalue [4 x i32] %newret1.i, 1
  %.fca.2.extract.i = extractvalue [4 x i32] %newret1.i, 2
  %.fca.3.extract.i = extractvalue [4 x i32] %newret1.i, 3
  %.fca.0.extract1.i = extractvalue [4 x i8] %newret5.i, 0
  %.fca.1.extract3.i = extractvalue [4 x i8] %newret5.i, 1
  %.fca.2.extract5.i = extractvalue [4 x i8] %newret5.i, 2
  %.fca.3.extract7.i = extractvalue [4 x i8] %newret5.i, 3
  %idxprom.i = zext i32 %i.07.i to i64
  %ref.tmp.sroa.0.0..sroa_idx.i = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom.i, i32 0
  store i32 %newret.i, ptr addrspace(1) %ref.tmp.sroa.0.0..sroa_idx.i, align 4, !tbaa.struct !36, !alias.scope !38, !noalias !39
  %ref.tmp.sroa.4.0..sroa_idx10.i = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom.i, i32 1, i64 0
  store i32 %.fca.0.extract.i, ptr addrspace(1) %ref.tmp.sroa.4.0..sroa_idx10.i, align 4, !tbaa.struct !40, !alias.scope !38, !noalias !39
  %ref.tmp.sroa.5.0..sroa_idx12.i = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom.i, i32 1, i64 1
  store i32 %.fca.1.extract.i, ptr addrspace(1) %ref.tmp.sroa.5.0..sroa_idx12.i, align 4, !tbaa.struct !41, !alias.scope !38, !noalias !39
  %ref.tmp.sroa.6.0..sroa_idx14.i = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom.i, i32 1, i64 2
  store i32 %.fca.2.extract.i, ptr addrspace(1) %ref.tmp.sroa.6.0..sroa_idx14.i, align 4, !tbaa.struct !42, !alias.scope !38, !noalias !39
  %ref.tmp.sroa.7.0..sroa_idx16.i = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom.i, i32 1, i64 3
  store i32 %.fca.3.extract.i, ptr addrspace(1) %ref.tmp.sroa.7.0..sroa_idx16.i, align 4, !tbaa.struct !43, !alias.scope !38, !noalias !39
  %ref.tmp.sroa.8.0..sroa_idx18.i = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom.i, i32 2
  store i32 %newret3.i, ptr addrspace(1) %ref.tmp.sroa.8.0..sroa_idx18.i, align 4, !tbaa.struct !44, !alias.scope !38, !noalias !39
  %ref.tmp.sroa.9.0..sroa_idx.i = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom.i, i32 3, i64 0
  store i8 %.fca.0.extract1.i, ptr addrspace(1) %ref.tmp.sroa.9.0..sroa_idx.i, align 4, !tbaa.struct !45, !alias.scope !38, !noalias !39
  %ref.tmp.sroa.10.0..sroa_idx.i = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom.i, i32 3, i64 1
  store i8 %.fca.1.extract3.i, ptr addrspace(1) %ref.tmp.sroa.10.0..sroa_idx.i, align 1, !tbaa.struct !46, !alias.scope !38, !noalias !39
  %ref.tmp.sroa.11.0..sroa_idx.i = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom.i, i32 3, i64 2
  store i8 %.fca.2.extract5.i, ptr addrspace(1) %ref.tmp.sroa.11.0..sroa_idx.i, align 2, !tbaa.struct !47, !alias.scope !38, !noalias !39
  %ref.tmp.sroa.12.0..sroa_idx.i = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom.i, i32 3, i64 3
  store i8 %.fca.3.extract7.i, ptr addrspace(1) %ref.tmp.sroa.12.0..sroa_idx.i, align 1, !tbaa.struct !48, !alias.scope !38, !noalias !39
  %inc.i = add nuw nsw i32 %i.07.i, 1
  %exitcond.not.i = icmp eq i32 %inc.i, 9
  br i1 %exitcond.not.i, label %_ZL10init_itemsPU9MTLdevice4ItemPU9MTLdeviceKhPU9MTLdeviceKjjj.exit, label %for.body.i, !llvm.loop !49

_ZL10init_itemsPU9MTLdevice4ItemPU9MTLdeviceKhPU9MTLdeviceKjjj.exit: ; preds = %for.body.i
  %2 = bitcast ptr %loc to ptr
  call void @llvm.lifetime.start.p0(i64 168, ptr nonnull %2) #5
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %tmp.0.sroa_cast = bitcast ptr %tmp to ptr
  call void @llvm.lifetime.start.p0(i64 28, ptr nonnull %tmp.0.sroa_cast)
  %idxprom3 = zext i32 %1 to i64
  %arrayidx4 = getelementptr inbounds [6 x %struct.Item], ptr %loc, i64 0, i64 %idxprom3
  %3 = bitcast ptr %arrayidx4 to ptr
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(28) %tmp.0.sroa_cast, ptr noundef nonnull align 4 dereferenceable(28) %3, i64 28, i1 false), !tbaa.struct !36
  %arrayidx5 = getelementptr inbounds [6 x %struct.Item], ptr %loc, i64 0, i64 5
  %4 = bitcast ptr %arrayidx5 to ptr
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(28) %3, ptr noundef nonnull align 4 dereferenceable(28) %4, i64 28, i1 false), !tbaa.struct !36
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 4 dereferenceable(28) %4, ptr noundef nonnull align 4 dereferenceable(28) %tmp.0.sroa_cast, i64 28, i1 false), !tbaa.struct !36
  %arrayidx10 = getelementptr inbounds [6 x %struct.Item], ptr %loc, i64 0, i64 5, i32 3, i64 0
  %5 = load i8, ptr %arrayidx10, align 4, !tbaa !37
  %add = add i8 %5, 3
  store i8 %add, ptr %arrayidx10, align 4, !tbaa !37
  br label %for.body19

for.body:                                         ; preds = %for.body, %_ZL10init_itemsPU9MTLdevice4ItemPU9MTLdeviceKhPU9MTLdeviceKjjj.exit
  %i.0130 = phi i32 [ 0, %_ZL10init_itemsPU9MTLdevice4ItemPU9MTLdeviceKhPU9MTLdeviceKjjj.exit ], [ %inc, %for.body ]
  %idxprom = zext i32 %i.0130 to i64
  %arrayidx = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom
  %arrayidx2 = getelementptr inbounds [6 x %struct.Item], ptr %loc, i64 0, i64 %idxprom
  %6 = bitcast ptr %arrayidx2 to ptr
  %7 = bitcast ptr addrspace(1) %arrayidx to ptr addrspace(1)
  call void @llvm.memcpy.p0.p1.i64(ptr noundef nonnull align 4 dereferenceable(28) %6, ptr addrspace(1) noundef align 4 dereferenceable(28) %7, i64 28, i1 false), !tbaa.struct !36
  %inc = add nuw nsw i32 %i.0130, 1
  %exitcond.not = icmp eq i32 %inc, 6
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !51

for.cond.cleanup18:                               ; preds = %for.body19
  %agg.tmp.sroa.0.0..sroa_idx = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom3, i32 0
  %agg.tmp.sroa.0.0.copyload = load i32, ptr addrspace(1) %agg.tmp.sroa.0.0..sroa_idx, align 4, !tbaa.struct !36, !alias.scope !38, !noalias !39
  %agg.tmp.sroa.2.0..sroa_idx67 = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom3, i32 1, i64 0
  %agg.tmp.sroa.2.0.copyload = load i32, ptr addrspace(1) %agg.tmp.sroa.2.0..sroa_idx67, align 4, !tbaa.struct !40, !alias.scope !38, !noalias !39
  %agg.tmp.sroa.3.0..sroa_idx68 = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom3, i32 1, i64 1
  %agg.tmp.sroa.3.0.copyload = load i32, ptr addrspace(1) %agg.tmp.sroa.3.0..sroa_idx68, align 4, !tbaa.struct !41, !alias.scope !38, !noalias !39
  %agg.tmp.sroa.4.0..sroa_idx69 = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom3, i32 1, i64 2
  %agg.tmp.sroa.4.0.copyload = load i32, ptr addrspace(1) %agg.tmp.sroa.4.0..sroa_idx69, align 4, !tbaa.struct !42, !alias.scope !38, !noalias !39
  %agg.tmp.sroa.5.0..sroa_idx70 = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom3, i32 1, i64 3
  %agg.tmp.sroa.5.0.copyload = load i32, ptr addrspace(1) %agg.tmp.sroa.5.0..sroa_idx70, align 4, !tbaa.struct !43, !alias.scope !38, !noalias !39
  %agg.tmp.sroa.6.0..sroa_idx71 = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom3, i32 2
  %agg.tmp.sroa.6.0.copyload = load i32, ptr addrspace(1) %agg.tmp.sroa.6.0..sroa_idx71, align 4, !tbaa.struct !44, !alias.scope !38, !noalias !39
  %agg.tmp.sroa.7.0..sroa_idx = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom3, i32 3, i64 0
  %agg.tmp.sroa.7.0.copyload = load i8, ptr addrspace(1) %agg.tmp.sroa.7.0..sroa_idx, align 4, !tbaa.struct !45, !alias.scope !38, !noalias !39
  %agg.tmp.sroa.8.0..sroa_idx = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom3, i32 3, i64 1
  %agg.tmp.sroa.8.0.copyload = load i8, ptr addrspace(1) %agg.tmp.sroa.8.0..sroa_idx, align 1, !tbaa.struct !46, !alias.scope !38, !noalias !39
  %agg.tmp.sroa.9.0..sroa_idx = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom3, i32 3, i64 2
  %agg.tmp.sroa.9.0.copyload = load i8, ptr addrspace(1) %agg.tmp.sroa.9.0..sroa_idx, align 2, !tbaa.struct !47, !alias.scope !38, !noalias !39
  %agg.tmp.sroa.10.0..sroa_idx = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom3, i32 3, i64 3
  %agg.tmp.sroa.10.0.copyload = load i8, ptr addrspace(1) %agg.tmp.sroa.10.0..sroa_idx, align 1, !tbaa.struct !48, !alias.scope !38, !noalias !39
  %8 = bitcast ptr %t.i to ptr
  call void @llvm.lifetime.start.p0(i64 28, ptr nonnull %8)
  %t.coerce1.fca.0.gep.i = getelementptr inbounds %struct.Item, ptr %t.i, i64 0, i32 1, i64 0
  store i32 %agg.tmp.sroa.2.0.copyload, ptr %t.coerce1.fca.0.gep.i, align 4
  %t.coerce1.fca.1.gep.i = getelementptr inbounds %struct.Item, ptr %t.i, i64 0, i32 1, i64 1
  store i32 %agg.tmp.sroa.3.0.copyload, ptr %t.coerce1.fca.1.gep.i, align 4
  %t.coerce1.fca.2.gep.i = getelementptr inbounds %struct.Item, ptr %t.i, i64 0, i32 1, i64 2
  store i32 %agg.tmp.sroa.4.0.copyload, ptr %t.coerce1.fca.2.gep.i, align 4
  %t.coerce1.fca.3.gep.i = getelementptr inbounds %struct.Item, ptr %t.i, i64 0, i32 1, i64 3
  store i32 %agg.tmp.sroa.5.0.copyload, ptr %t.coerce1.fca.3.gep.i, align 4
  %9 = getelementptr inbounds %struct.Item, ptr %t.i, i64 0, i32 2
  store i32 %agg.tmp.sroa.6.0.copyload, ptr %9, align 4
  %t.coerce3.fca.0.gep.i = getelementptr inbounds %struct.Item, ptr %t.i, i64 0, i32 3, i64 0
  store i8 %agg.tmp.sroa.7.0.copyload, ptr %t.coerce3.fca.0.gep.i, align 4
  %t.coerce3.fca.1.gep.i = getelementptr inbounds %struct.Item, ptr %t.i, i64 0, i32 3, i64 1
  store i8 %agg.tmp.sroa.8.0.copyload, ptr %t.coerce3.fca.1.gep.i, align 1
  %t.coerce3.fca.2.gep.i = getelementptr inbounds %struct.Item, ptr %t.i, i64 0, i32 3, i64 2
  store i8 %agg.tmp.sroa.9.0.copyload, ptr %t.coerce3.fca.2.gep.i, align 2
  %t.coerce3.fca.3.gep.i = getelementptr inbounds %struct.Item, ptr %t.i, i64 0, i32 3, i64 3
  store i8 %agg.tmp.sroa.10.0.copyload, ptr %t.coerce3.fca.3.gep.i, align 1
  %mul.i = mul i32 %agg.tmp.sroa.0.0.copyload, 3
  %mul1.i = mul i32 %agg.tmp.sroa.6.0.copyload, 5
  %add.i = add i32 %mul1.i, %mul.i
  br label %for.body.i93

for.body.i93:                                     ; preds = %for.body.i93, %for.cond.cleanup18
  %i.028.i = phi i32 [ 0, %for.cond.cleanup18 ], [ %inc.i91, %for.body.i93 ]
  %h.027.i = phi i32 [ %add.i, %for.cond.cleanup18 ], [ %add4.i, %for.body.i93 ]
  %idxprom.i90 = zext i32 %i.028.i to i64
  %arrayidx.i = getelementptr inbounds %struct.Item, ptr %t.i, i64 0, i32 1, i64 %idxprom.i90
  %10 = load i32, ptr %arrayidx.i, align 4, !tbaa !22
  %add2.i = add nuw nsw i32 %i.028.i, 7
  %mul3.i = mul i32 %10, %add2.i
  %add4.i = add i32 %mul3.i, %h.027.i
  %inc.i91 = add nuw nsw i32 %i.028.i, 1
  %exitcond.not.i92 = icmp eq i32 %inc.i91, 4
  br i1 %exitcond.not.i92, label %_ZL9hash_item4Item.exit, label %for.body.i93, !llvm.loop !52

_ZL9hash_item4Item.exit:                          ; preds = %for.body.i93
  %conv.i = zext i8 %agg.tmp.sroa.7.0.copyload to i32
  %conv8.i = zext i8 %agg.tmp.sroa.8.0.copyload to i32
  %shl.i = shl nuw nsw i32 %conv8.i, 8
  %or.i = or i32 %shl.i, %conv.i
  %conv11.i = zext i8 %agg.tmp.sroa.9.0.copyload to i32
  %shl12.i = shl nuw nsw i32 %conv11.i, 16
  %or13.i = or i32 %or.i, %shl12.i
  %conv16.i = zext i8 %agg.tmp.sroa.10.0.copyload to i32
  %shl17.i = shl nuw i32 %conv16.i, 24
  %or18.i = or i32 %or13.i, %shl17.i
  %add19.i = add i32 %add4.i, %or18.i
  call void @llvm.lifetime.end.p0(i64 28, ptr nonnull %8)
  store i32 %add19.i, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !53, !noalias !54
  %agg.tmp30.sroa.0.0..sroa_idx = getelementptr inbounds i8, ptr addrspace(1) %s, i64 140
  %11 = bitcast ptr addrspace(1) %agg.tmp30.sroa.0.0..sroa_idx to ptr addrspace(1)
  %agg.tmp30.sroa.0.0.copyload = load i32, ptr addrspace(1) %11, align 4, !tbaa.struct !36, !alias.scope !38, !noalias !39
  %agg.tmp30.sroa.2.0..sroa_idx46 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 144
  %12 = bitcast ptr addrspace(1) %agg.tmp30.sroa.2.0..sroa_idx46 to ptr addrspace(1)
  %agg.tmp30.sroa.2.0.copyload = load i32, ptr addrspace(1) %12, align 4, !tbaa.struct !40, !alias.scope !38, !noalias !39
  %agg.tmp30.sroa.3.0..sroa_idx47 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 148
  %13 = bitcast ptr addrspace(1) %agg.tmp30.sroa.3.0..sroa_idx47 to ptr addrspace(1)
  %agg.tmp30.sroa.3.0.copyload = load i32, ptr addrspace(1) %13, align 4, !tbaa.struct !41, !alias.scope !38, !noalias !39
  %agg.tmp30.sroa.4.0..sroa_idx48 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 152
  %14 = bitcast ptr addrspace(1) %agg.tmp30.sroa.4.0..sroa_idx48 to ptr addrspace(1)
  %agg.tmp30.sroa.4.0.copyload = load i32, ptr addrspace(1) %14, align 4, !tbaa.struct !42, !alias.scope !38, !noalias !39
  %agg.tmp30.sroa.5.0..sroa_idx49 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 156
  %15 = bitcast ptr addrspace(1) %agg.tmp30.sroa.5.0..sroa_idx49 to ptr addrspace(1)
  %agg.tmp30.sroa.5.0.copyload = load i32, ptr addrspace(1) %15, align 4, !tbaa.struct !43, !alias.scope !38, !noalias !39
  %agg.tmp30.sroa.6.0..sroa_idx50 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 160
  %16 = bitcast ptr addrspace(1) %agg.tmp30.sroa.6.0..sroa_idx50 to ptr addrspace(1)
  %agg.tmp30.sroa.6.0.copyload = load i32, ptr addrspace(1) %16, align 4, !tbaa.struct !44, !alias.scope !38, !noalias !39
  %17 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 164
  %agg.tmp30.sroa.7.0.copyload = load i8, ptr addrspace(1) %17, align 4, !tbaa.struct !45, !alias.scope !38, !noalias !39
  %18 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 165
  %agg.tmp30.sroa.8.0.copyload = load i8, ptr addrspace(1) %18, align 1, !tbaa.struct !46, !alias.scope !38, !noalias !39
  %19 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 166
  %agg.tmp30.sroa.9.0.copyload = load i8, ptr addrspace(1) %19, align 2, !tbaa.struct !47, !alias.scope !38, !noalias !39
  %20 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 167
  %agg.tmp30.sroa.10.0.copyload = load i8, ptr addrspace(1) %20, align 1, !tbaa.struct !48, !alias.scope !38, !noalias !39
  %21 = bitcast ptr %t.i94 to ptr
  call void @llvm.lifetime.start.p0(i64 28, ptr nonnull %21)
  %t.coerce1.fca.0.gep.i95 = getelementptr inbounds %struct.Item, ptr %t.i94, i64 0, i32 1, i64 0
  store i32 %agg.tmp30.sroa.2.0.copyload, ptr %t.coerce1.fca.0.gep.i95, align 4
  %t.coerce1.fca.1.gep.i96 = getelementptr inbounds %struct.Item, ptr %t.i94, i64 0, i32 1, i64 1
  store i32 %agg.tmp30.sroa.3.0.copyload, ptr %t.coerce1.fca.1.gep.i96, align 4
  %t.coerce1.fca.2.gep.i97 = getelementptr inbounds %struct.Item, ptr %t.i94, i64 0, i32 1, i64 2
  store i32 %agg.tmp30.sroa.4.0.copyload, ptr %t.coerce1.fca.2.gep.i97, align 4
  %t.coerce1.fca.3.gep.i98 = getelementptr inbounds %struct.Item, ptr %t.i94, i64 0, i32 1, i64 3
  store i32 %agg.tmp30.sroa.5.0.copyload, ptr %t.coerce1.fca.3.gep.i98, align 4
  %22 = getelementptr inbounds %struct.Item, ptr %t.i94, i64 0, i32 2
  store i32 %agg.tmp30.sroa.6.0.copyload, ptr %22, align 4
  %t.coerce3.fca.0.gep.i99 = getelementptr inbounds %struct.Item, ptr %t.i94, i64 0, i32 3, i64 0
  store i8 %agg.tmp30.sroa.7.0.copyload, ptr %t.coerce3.fca.0.gep.i99, align 4
  %t.coerce3.fca.1.gep.i100 = getelementptr inbounds %struct.Item, ptr %t.i94, i64 0, i32 3, i64 1
  store i8 %agg.tmp30.sroa.8.0.copyload, ptr %t.coerce3.fca.1.gep.i100, align 1
  %t.coerce3.fca.2.gep.i101 = getelementptr inbounds %struct.Item, ptr %t.i94, i64 0, i32 3, i64 2
  store i8 %agg.tmp30.sroa.9.0.copyload, ptr %t.coerce3.fca.2.gep.i101, align 2
  %t.coerce3.fca.3.gep.i102 = getelementptr inbounds %struct.Item, ptr %t.i94, i64 0, i32 3, i64 3
  store i8 %agg.tmp30.sroa.10.0.copyload, ptr %t.coerce3.fca.3.gep.i102, align 1
  %mul.i103 = mul i32 %agg.tmp30.sroa.0.0.copyload, 3
  %mul1.i104 = mul i32 %agg.tmp30.sroa.6.0.copyload, 5
  %add.i105 = add i32 %mul1.i104, %mul.i103
  br label %for.body.i126

for.body.i126:                                    ; preds = %for.body.i126, %_ZL9hash_item4Item.exit
  %i.028.i117 = phi i32 [ 0, %_ZL9hash_item4Item.exit ], [ %inc.i124, %for.body.i126 ]
  %h.027.i118 = phi i32 [ %add.i105, %_ZL9hash_item4Item.exit ], [ %add4.i123, %for.body.i126 ]
  %idxprom.i119 = zext i32 %i.028.i117 to i64
  %arrayidx.i120 = getelementptr inbounds %struct.Item, ptr %t.i94, i64 0, i32 1, i64 %idxprom.i119
  %23 = load i32, ptr %arrayidx.i120, align 4, !tbaa !22
  %add2.i121 = add nuw nsw i32 %i.028.i117, 7
  %mul3.i122 = mul i32 %23, %add2.i121
  %add4.i123 = add i32 %mul3.i122, %h.027.i118
  %inc.i124 = add nuw nsw i32 %i.028.i117, 1
  %exitcond.not.i125 = icmp eq i32 %inc.i124, 4
  br i1 %exitcond.not.i125, label %_ZL9hash_item4Item.exit127, label %for.body.i126, !llvm.loop !52

_ZL9hash_item4Item.exit127:                       ; preds = %for.body.i126
  %conv.i106 = zext i8 %agg.tmp30.sroa.7.0.copyload to i32
  %conv8.i107 = zext i8 %agg.tmp30.sroa.8.0.copyload to i32
  %shl.i108 = shl nuw nsw i32 %conv8.i107, 8
  %or.i109 = or i32 %shl.i108, %conv.i106
  %conv11.i110 = zext i8 %agg.tmp30.sroa.9.0.copyload to i32
  %shl12.i111 = shl nuw nsw i32 %conv11.i110, 16
  %or13.i112 = or i32 %or.i109, %shl12.i111
  %conv16.i113 = zext i8 %agg.tmp30.sroa.10.0.copyload to i32
  %shl17.i114 = shl nuw i32 %conv16.i113, 24
  %or18.i115 = or i32 %or13.i112, %shl17.i114
  %add19.i116 = add i32 %add4.i123, %or18.i115
  call void @llvm.lifetime.end.p0(i64 28, ptr nonnull %21)
  %arrayidx33 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add19.i116, ptr addrspace(1) %arrayidx33, align 4, !tbaa !22, !alias.scope !53, !noalias !54
  call void @llvm.lifetime.end.p0(i64 28, ptr nonnull %tmp.0.sroa_cast)
  call void @llvm.lifetime.end.p0(i64 168, ptr nonnull %2) #5
  ret void

for.body19:                                       ; preds = %for.body19, %for.cond.cleanup
  %i15.0131 = phi i32 [ 0, %for.cond.cleanup ], [ %inc25, %for.body19 ]
  %idxprom20 = zext i32 %i15.0131 to i64
  %arrayidx21 = getelementptr inbounds [6 x %struct.Item], ptr %loc, i64 0, i64 %idxprom20
  %arrayidx23 = getelementptr inbounds %struct.Item, ptr addrspace(1) %0, i64 %idxprom20
  %24 = bitcast ptr addrspace(1) %arrayidx23 to ptr addrspace(1)
  %25 = bitcast ptr %arrayidx21 to ptr
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) noundef align 4 dereferenceable(28) %24, ptr noundef nonnull align 4 dereferenceable(28) %25, i64 28, i1 false), !tbaa.struct !36
  %inc25 = add nuw nsw i32 %i15.0131, 1
  %exitcond132.not = icmp eq i32 %inc25, 6
  br i1 %exitcond132.not, label %for.cond.cleanup18, label %for.body19, !llvm.loop !55
}

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: read)
define internal fastcc { i32, [4 x i32], i32, [4 x i8] } @_ZL9make_itemPU9MTLdeviceKhPU9MTLdeviceKjjj(ptr addrspace(1) nocapture noundef readonly %a, ptr addrspace(1) nocapture noundef readonly %b, i32 noundef %seed, i32 noundef %c) unnamed_addr #1 {
entry:
  %retval = alloca %struct.Item, align 4
  %mul = mul i32 %seed, 3
  %add = add i32 %mul, %c
  %and = and i32 %add, 63
  %idxprom = zext i32 %and to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %0 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22
  %mul1 = mul i32 %seed, 101
  %add2 = add i32 %0, %mul1
  %x = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 0
  store i32 %add2, ptr %x, align 4, !tbaa !56
  %mul3 = mul i32 %seed, 17
  %mul6 = mul i32 %c, 11
  %mul11 = mul i32 %seed, 1000
  %add5 = add i32 %mul6, %mul3
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %add17 = add i32 %seed, 10
  %and18 = and i32 %add17, 63
  %idxprom19 = zext i32 %and18 to i64
  %arrayidx20 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom19
  %1 = load i32, ptr addrspace(1) %arrayidx20, align 4, !tbaa !22
  %mul21 = mul i32 %seed, 777
  %xor = xor i32 %1, %mul21
  %y = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 2
  store i32 %xor, ptr %y, align 4, !tbaa !58
  %mul27 = mul i32 %seed, 31
  %add29 = add i32 %mul27, %c
  br label %for.body26

for.body:                                         ; preds = %for.body, %entry
  %i.07 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %mul4 = mul nuw nsw i32 %i.07, 29
  %add7 = add i32 %add5, %mul4
  %and8 = and i32 %add7, 255
  %idxprom9 = zext i32 %and8 to i64
  %arrayidx10 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom9
  %2 = load i8, ptr addrspace(1) %arrayidx10, align 1, !tbaa !37
  %conv = zext i8 %2 to i32
  %mul13 = mul nuw nsw i32 %i.07, 100
  %add12 = add i32 %mul13, %mul11
  %add14 = add i32 %add12, %conv
  %idxprom15 = zext i32 %i.07 to i64
  %arrayidx16 = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 1, i64 %idxprom15
  store i32 %add14, ptr %arrayidx16, align 4, !tbaa !22
  %inc = add nuw nsw i32 %i.07, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !59

for.cond.cleanup25:                               ; preds = %for.body26
  %.fca.1.0.gep = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 1, i64 0
  %.fca.1.0.load = load i32, ptr %.fca.1.0.gep, align 4
  %.fca.1.1.gep = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 1, i64 1
  %.fca.1.1.load = load i32, ptr %.fca.1.1.gep, align 4
  %.fca.1.2.gep = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 1, i64 2
  %.fca.1.2.load = load i32, ptr %.fca.1.2.gep, align 4
  %.fca.1.3.gep = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 1, i64 3
  %.fca.1.3.load = load i32, ptr %.fca.1.3.gep, align 4
  %.fca.3.0.gep = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 3, i64 0
  %.fca.3.0.load = load i8, ptr %.fca.3.0.gep, align 4
  %.fca.3.1.gep = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 3, i64 1
  %.fca.3.1.load = load i8, ptr %.fca.3.1.gep, align 1
  %.fca.3.2.gep = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 3, i64 2
  %.fca.3.2.load = load i8, ptr %.fca.3.2.gep, align 2
  %.fca.3.3.gep = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 3, i64 3
  %.fca.3.3.load = load i8, ptr %.fca.3.3.gep, align 1
  %newret = insertvalue { i32, [4 x i32], i32, [4 x i8] } undef, i32 %add2, 0
  %3 = insertvalue [4 x i32] poison, i32 %.fca.1.0.load, 0
  %4 = insertvalue [4 x i32] %3, i32 %.fca.1.1.load, 1
  %5 = insertvalue [4 x i32] %4, i32 %.fca.1.2.load, 2
  %oldret1 = insertvalue [4 x i32] %5, i32 %.fca.1.3.load, 3
  %newret2 = insertvalue { i32, [4 x i32], i32, [4 x i8] } %newret, [4 x i32] %oldret1, 1
  %newret4 = insertvalue { i32, [4 x i32], i32, [4 x i8] } %newret2, i32 %xor, 2
  %6 = insertvalue [4 x i8] poison, i8 %.fca.3.0.load, 0
  %7 = insertvalue [4 x i8] %6, i8 %.fca.3.1.load, 1
  %8 = insertvalue [4 x i8] %7, i8 %.fca.3.2.load, 2
  %oldret5 = insertvalue [4 x i8] %8, i8 %.fca.3.3.load, 3
  %newret6 = insertvalue { i32, [4 x i32], i32, [4 x i8] } %newret4, [4 x i8] %oldret5, 3
  ret { i32, [4 x i32], i32, [4 x i8] } %newret6

for.body26:                                       ; preds = %for.body26, %for.cond.cleanup
  %i22.08 = phi i32 [ 0, %for.cond.cleanup ], [ %inc37, %for.body26 ]
  %mul28 = mul nuw nsw i32 %i22.08, 13
  %add30 = add i32 %add29, %mul28
  %and31 = and i32 %add30, 255
  %idxprom32 = zext i32 %and31 to i64
  %arrayidx33 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom32
  %9 = load i8, ptr addrspace(1) %arrayidx33, align 1, !tbaa !37
  %idxprom34 = zext i32 %i22.08 to i64
  %arrayidx35 = getelementptr inbounds %struct.Item, ptr %retval, i64 0, i32 3, i64 %idxprom34
  store i8 %9, ptr %arrayidx35, align 1, !tbaa !37
  %inc37 = add nuw nsw i32 %i22.08, 1
  %exitcond9.not = icmp eq i32 %inc37, 4
  br i1 %exitcond9.not, label %for.cond.cleanup25, label %for.body26, !llvm.loop !60
}

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg) #2

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #3

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #3

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p1.i64(ptr noalias nocapture writeonly, ptr addrspace(1) noalias nocapture readonly, i64, i1 immarg) #2

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg) #2

attributes #0 = { mustprogress nofree nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: read) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #4 = { nobuiltin nounwind "no-builtins" }
attributes #5 = { nounwind }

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
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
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
!29 = !{!30, !31, !32, !33}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(1)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(2)"}
!33 = distinct !{!33, !28, !"air-alias-scope-arg(4)"}
!34 = !{!30, !31}
!35 = !{!32, !27, !33}
!36 = !{i64 0, i64 4, !22, i64 4, i64 16, !37, i64 20, i64 4, !22, i64 24, i64 4, !37}
!37 = !{!24, !24, i64 0}
!38 = !{!33}
!39 = !{!30, !31, !32, !27}
!40 = !{i64 0, i64 16, !37, i64 16, i64 4, !22, i64 20, i64 4, !37}
!41 = !{i64 0, i64 12, !37, i64 12, i64 4, !22, i64 16, i64 4, !37}
!42 = !{i64 0, i64 8, !37, i64 8, i64 4, !22, i64 12, i64 4, !37}
!43 = !{i64 0, i64 4, !37, i64 4, i64 4, !22, i64 8, i64 4, !37}
!44 = !{i64 0, i64 4, !22, i64 4, i64 4, !37}
!45 = !{i64 0, i64 4, !37}
!46 = !{i64 0, i64 3, !37}
!47 = !{i64 0, i64 2, !37}
!48 = !{i64 0, i64 1, !37}
!49 = distinct !{!49, !50}
!50 = !{!"llvm.loop.mustprogress"}
!51 = distinct !{!51, !50}
!52 = distinct !{!52, !50}
!53 = !{!32}
!54 = !{!30, !31, !27, !33}
!55 = distinct !{!55, !50}
!56 = !{!57, !23, i64 0}
!57 = !{!"_ZTS4Item", !23, i64 0, !24, i64 4, !23, i64 20, !24, i64 24}
!58 = !{!57, !23, i64 20}
!59 = distinct !{!59, !50}
!60 = distinct !{!60, !50}

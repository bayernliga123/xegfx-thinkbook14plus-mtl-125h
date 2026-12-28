; ModuleID = 'nvmtl-air'
source_filename = "q16"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.Inner = type { i32, i32, [4 x i32] }

@_ZL7kInners = internal addrspace(2) constant [4 x %struct.Inner] [%struct.Inner { i32 11, i32 22, [4 x i32] [i32 3, i32 5, i32 7, i32 9] }, %struct.Inner { i32 31, i32 42, [4 x i32] [i32 13, i32 15, i32 17, i32 19] }, %struct.Inner { i32 51, i32 62, [4 x i32] [i32 23, i32 25, i32 27, i32 29] }, %struct.Inner { i32 71, i32 82, [4 x i32] [i32 33, i32 35, i32 37, i32 39] }], align 4

; Function Attrs: convergent mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @q16(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = bitcast ptr addrspace(1) %s to ptr addrspace(1)
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %mul = mul i32 %1, 5
  %add = add i32 %mul, 155
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %2 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !34, !alias.scope !35, !noalias !36
  %3 = urem i8 %2, 80
  %rem = zext i8 %3 to i32
  %add1 = add i32 %1, 36
  %idxprom2 = zext i32 %add1 to i64
  %arrayidx3 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom2
  %4 = load i32, ptr addrspace(1) %arrayidx3, align 4, !tbaa !22, !alias.scope !37, !noalias !38
  %rem4 = urem i32 %4, 40
  %add5 = add nuw nsw i32 %rem4, %rem
  tail call fastcc void @_ZL12init_inner_dRU9MTLdevice5Innerj(ptr addrspace(1) noundef align 4 dereferenceable(24) %0, i32 noundef %add5) #7, !alias.scope !39, !noalias !40
  %arrayidx7 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 24
  %5 = bitcast ptr addrspace(1) %arrayidx7 to ptr addrspace(1)
  %add8 = add nuw nsw i32 %add5, 40
  tail call fastcc void @_ZL12init_inner_dRU9MTLdevice5Innerj(ptr addrspace(1) noundef align 4 dereferenceable(24) %5, i32 noundef %add8) #7, !alias.scope !39, !noalias !40
  %arrayidx9 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 48
  %6 = bitcast ptr addrspace(1) %arrayidx9 to ptr addrspace(1)
  %add10 = add nuw nsw i32 %add5, 80
  tail call fastcc void @_ZL12init_inner_dRU9MTLdevice5Innerj(ptr addrspace(1) noundef align 4 dereferenceable(24) %6, i32 noundef %add10) #7, !alias.scope !39, !noalias !40
  %arrayidx11 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 72
  %7 = bitcast ptr addrspace(1) %arrayidx11 to ptr addrspace(1)
  %add12 = add nuw nsw i32 %add5, 120
  tail call fastcc void @_ZL12init_inner_dRU9MTLdevice5Innerj(ptr addrspace(1) noundef align 4 dereferenceable(24) %7, i32 noundef %add12) #7, !alias.scope !39, !noalias !40
  %idxprom13 = zext i32 %1 to i64
  %arrayidx14 = getelementptr inbounds %struct.Inner, ptr addrspace(1) %0, i64 %idxprom13
  %call = tail call fastcc i32 @_ZL7inner_dRU9MTLdevice5Innerj(ptr addrspace(1) noundef align 4 dereferenceable(24) %arrayidx14, i32 noundef %1) #7, !alias.scope !39, !noalias !40
  %add15 = add i32 %1, 1
  %and = and i32 %add15, 3
  %idxprom16 = zext i32 %and to i64
  %arrayidx19 = getelementptr inbounds %struct.Inner, ptr addrspace(1) %0, i64 %idxprom16, i32 2, i64 %idxprom13
  %add20 = add i32 %1, 13
  %call21 = tail call fastcc i32 @_ZL6bump_dRU9MTLdevicejj(ptr addrspace(1) noundef align 4 dereferenceable(4) %arrayidx19, i32 noundef %add20) #7, !alias.scope !39, !noalias !40
  %add22 = add i32 %call21, %call
  tail call fastcc void @_ZL12swap_inner_dRU9MTLdevice5InnerS1_(ptr addrspace(1) noundef align 4 dereferenceable(24) %0, ptr addrspace(1) noundef align 4 dereferenceable(24) %7) #7, !alias.scope !39, !noalias !40
  %arrayidx26 = getelementptr inbounds [4 x %struct.Inner], ptr addrspace(2) @_ZL7kInners, i64 0, i64 %idxprom13
  %add27 = add i32 %1, 2
  %and28 = and i32 %add27, 3
  %call29 = tail call fastcc i32 @_ZL7inner_kRU11MTLconstantK5Innerj(ptr addrspace(2) noundef align 4 dereferenceable(24) %arrayidx26, i32 noundef %and28) #7
  %add30 = add i32 %add22, %call29
  %x = bitcast ptr addrspace(1) %s to ptr addrspace(1)
  %8 = load i32, ptr addrspace(1) %x, align 4, !tbaa !41, !alias.scope !39, !noalias !40
  %add32 = add i32 %add30, %8
  %y = getelementptr inbounds i8, ptr addrspace(1) %s, i64 76
  %9 = bitcast ptr addrspace(1) %y to ptr addrspace(1)
  %10 = load i32, ptr addrspace(1) %9, align 4, !tbaa !43, !alias.scope !39, !noalias !40
  %add34 = add i32 %add32, %10
  store i32 %add34, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !44, !noalias !45
  %arrayidx40 = getelementptr inbounds %struct.Inner, ptr addrspace(1) %0, i64 %idxprom13, i32 2, i64 %idxprom13
  %11 = load i32, ptr addrspace(1) %arrayidx40, align 4, !tbaa !22, !alias.scope !39, !noalias !40
  %x43 = getelementptr inbounds [4 x %struct.Inner], ptr addrspace(2) @_ZL7kInners, i64 0, i64 %idxprom13, i32 0
  %12 = load i32, ptr addrspace(2) %x43, align 4, !tbaa !41
  %add44 = add i32 %12, %11
  %add45 = add i32 %1, 160
  %idxprom46 = zext i32 %add45 to i64
  %arrayidx47 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom46
  %13 = load i8, ptr addrspace(1) %arrayidx47, align 1, !tbaa !34, !alias.scope !35, !noalias !36
  %conv48 = zext i8 %13 to i32
  %add49 = add i32 %add44, %conv48
  %arrayidx50 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add49, ptr addrspace(1) %arrayidx50, align 4, !tbaa !22, !alias.scope !44, !noalias !45
  ret void
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(none)
define internal fastcc i32 @_ZL7inner_kRU11MTLconstantK5Innerj(ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(24) %inn, i32 noundef %idx) unnamed_addr #1 {
entry:
  %x = getelementptr inbounds %struct.Inner, ptr addrspace(2) %inn, i64 0, i32 0
  %0 = load i32, ptr addrspace(2) %x, align 4, !tbaa !41
  %mul = shl i32 %0, 1
  %y = getelementptr inbounds %struct.Inner, ptr addrspace(2) %inn, i64 0, i32 1
  %1 = load i32, ptr addrspace(2) %y, align 4, !tbaa !43
  %add = add i32 %mul, %1
  %idxprom = zext i32 %idx to i64
  %arrayidx = getelementptr inbounds %struct.Inner, ptr addrspace(2) %inn, i64 0, i32 2, i64 %idxprom
  %2 = load i32, ptr addrspace(2) %arrayidx, align 4, !tbaa !22
  %mul1 = mul i32 %2, 7
  %add2 = add i32 %add, %mul1
  ret i32 %add2
}

; Function Attrs: mustprogress nofree noinline nosync nounwind willreturn memory(argmem: readwrite)
define internal fastcc void @_ZL12swap_inner_dRU9MTLdevice5InnerS1_(ptr addrspace(1) nocapture noundef align 4 dereferenceable(24) %p, ptr addrspace(1) nocapture noundef align 4 dereferenceable(24) %q) unnamed_addr #2 {
entry:
  %t = alloca %struct.Inner, align 4
  %t.0.sroa_cast = bitcast ptr %t to ptr
  call void @llvm.lifetime.start.p0(i64 24, ptr nonnull %t.0.sroa_cast)
  %0 = bitcast ptr addrspace(1) %p to ptr addrspace(1)
  call void @llvm.memcpy.p0.p1.i64(ptr noundef nonnull align 4 dereferenceable(24) %t.0.sroa_cast, ptr addrspace(1) noundef align 4 dereferenceable(24) %0, i64 24, i1 false), !tbaa.struct !46
  %1 = bitcast ptr addrspace(1) %q to ptr addrspace(1)
  tail call void @llvm.memcpy.p1.p1.i64(ptr addrspace(1) noundef align 4 dereferenceable(24) %0, ptr addrspace(1) noundef align 4 dereferenceable(24) %1, i64 24, i1 false), !tbaa.struct !46
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) noundef align 4 dereferenceable(24) %1, ptr noundef nonnull align 4 dereferenceable(24) %t.0.sroa_cast, i64 24, i1 false), !tbaa.struct !46
  call void @llvm.lifetime.end.p0(i64 24, ptr nonnull %t.0.sroa_cast)
  ret void
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite)
define internal fastcc i32 @_ZL6bump_dRU9MTLdevicejj(ptr addrspace(1) nocapture noundef align 4 dereferenceable(4) %x, i32 noundef %d) unnamed_addr #3 {
entry:
  %0 = load i32, ptr addrspace(1) %x, align 4, !tbaa !22
  %add = add i32 %0, %d
  store i32 %add, ptr addrspace(1) %x, align 4, !tbaa !22
  ret i32 %add
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite)
define internal fastcc i32 @_ZL7inner_dRU9MTLdevice5Innerj(ptr addrspace(1) nocapture noundef align 4 dereferenceable(24) %inn, i32 noundef %idx) unnamed_addr #3 {
entry:
  %idxprom = zext i32 %idx to i64
  %arrayidx = getelementptr inbounds %struct.Inner, ptr addrspace(1) %inn, i64 0, i32 2, i64 %idxprom
  %0 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22
  %x = getelementptr inbounds %struct.Inner, ptr addrspace(1) %inn, i64 0, i32 0
  %1 = load i32, ptr addrspace(1) %x, align 4, !tbaa !41
  %add = add i32 %1, %0
  store i32 %add, ptr addrspace(1) %x, align 4, !tbaa !41
  %y = getelementptr inbounds %struct.Inner, ptr addrspace(1) %inn, i64 0, i32 1
  %2 = load i32, ptr addrspace(1) %y, align 4, !tbaa !43
  %add2 = add i32 %2, %add
  store i32 %add2, ptr addrspace(1) %y, align 4, !tbaa !43
  %add5 = add i32 %add2, %add
  ret i32 %add5
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind memory(argmem: write)
define internal fastcc void @_ZL12init_inner_dRU9MTLdevice5Innerj(ptr addrspace(1) nocapture noundef writeonly align 4 dereferenceable(24) %inn, i32 noundef %seed) unnamed_addr #4 {
entry:
  %x = getelementptr inbounds %struct.Inner, ptr addrspace(1) %inn, i64 0, i32 0
  store i32 %seed, ptr addrspace(1) %x, align 4, !tbaa !41
  %add = add i32 %seed, 1
  %y = getelementptr inbounds %struct.Inner, ptr addrspace(1) %inn, i64 0, i32 1
  store i32 %add, ptr addrspace(1) %y, align 4, !tbaa !43
  %add1 = add i32 %seed, 2
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  ret void

for.body:                                         ; preds = %for.body, %entry
  %i.011 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %mul = shl nuw nsw i32 %i.011, 2
  %add2 = add i32 %add1, %mul
  %idxprom = zext i32 %i.011 to i64
  %arrayidx = getelementptr inbounds %struct.Inner, ptr addrspace(1) %inn, i64 0, i32 2, i64 %idxprom
  store i32 %add2, ptr addrspace(1) %arrayidx, align 4, !tbaa !22
  %inc = add nuw nsw i32 %i.011, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !47
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #5

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg) #6

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p1.p1.i64(ptr addrspace(1) noalias nocapture writeonly, ptr addrspace(1) noalias nocapture readonly, i64, i1 immarg) #6

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p1.i64(ptr noalias nocapture writeonly, ptr addrspace(1) noalias nocapture readonly, i64, i1 immarg) #6

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #5

attributes #0 = { convergent mustprogress nofree nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(none) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { mustprogress nofree noinline nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #3 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #4 = { mustprogress nofree noinline norecurse nosync nounwind memory(argmem: write) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #5 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #6 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #7 = { nobuiltin "no-builtins" }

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
!28 = distinct !{!28, !"air-alias-scopes(q16)"}
!29 = !{!30, !31, !32, !33}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(1)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(2)"}
!33 = distinct !{!33, !28, !"air-alias-scope-arg(4)"}
!34 = !{!24, !24, i64 0}
!35 = !{!30}
!36 = !{!31, !32, !27, !33}
!37 = !{!31}
!38 = !{!30, !32, !27, !33}
!39 = !{!33}
!40 = !{!30, !31, !32, !27}
!41 = !{!42, !23, i64 0}
!42 = !{!"_ZTS5Inner", !23, i64 0, !23, i64 4, !24, i64 8}
!43 = !{!42, !23, i64 4}
!44 = !{!32}
!45 = !{!30, !31, !27, !33}
!46 = !{i64 0, i64 4, !22, i64 4, i64 4, !22, i64 8, i64 16, !34}
!47 = distinct !{!47, !48}
!48 = !{!"llvm.loop.mustprogress"}

; ModuleID = "helper_first_element"
source_filename = "helper_first_element.metal"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.W = type { %struct.S1, i32 }
%struct.S1 = type { i32, <2 x i32>, i32, i32 }

; Function Attrs: convergent mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @q4(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %w = alloca [2 x %struct.W], align 8
  %0 = bitcast ptr %w to ptr
  call void @llvm.lifetime.start.p0(i64 64, ptr nonnull %0) #3
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %s15 = getelementptr inbounds [2 x %struct.W], ptr %w, i64 0, i64 0, i32 0
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !20, !alias.scope !24, !noalias !27
  %call = call fastcc i32 @_Z1fP2S1jj(ptr noundef nonnull %w, i32 noundef 3, i32 noundef %1) #4
  store i32 %call, ptr addrspace(1) %o, align 4, !tbaa !20, !alias.scope !30, !noalias !31
  %m319 = getelementptr inbounds [2 x %struct.W], ptr %w, i64 0, i64 0, i32 0, i32 3
  %2 = load i32, ptr %m319, align 4, !tbaa !32
  %t21 = getelementptr inbounds [2 x %struct.W], ptr %w, i64 0, i64 1, i32 1
  %3 = load i32, ptr %t21, align 8, !tbaa !35
  %add22 = add i32 %3, %2
  %arrayidx23 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add22, ptr addrspace(1) %arrayidx23, align 4, !tbaa !20, !alias.scope !30, !noalias !31
  %m326 = getelementptr inbounds [2 x %struct.W], ptr %w, i64 0, i64 1, i32 0, i32 3
  %4 = load i32, ptr %m326, align 4, !tbaa !32
  %arrayidx27 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 2
  store i32 %4, ptr addrspace(1) %arrayidx27, align 4, !tbaa !20, !alias.scope !30, !noalias !31
  %t29 = getelementptr inbounds [2 x %struct.W], ptr %w, i64 0, i64 0, i32 1
  %5 = load i32, ptr %t29, align 8, !tbaa !35
  %arrayidx30 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 3
  store i32 %5, ptr addrspace(1) %arrayidx30, align 4, !tbaa !20, !alias.scope !30, !noalias !31
  call void @llvm.lifetime.end.p0(i64 64, ptr nonnull %0) #3
  ret void

for.body:                                         ; preds = %for.body, %entry
  %cmp = phi i1 [ true, %entry ], [ false, %for.body ]
  %i.058 = phi i32 [ 0, %entry ], [ 1, %for.body ]
  %idxprom = zext i32 %i.058 to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %6 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !20, !alias.scope !36, !noalias !37
  %add = or i32 %i.058, 2
  %idxprom1 = zext i32 %add to i64
  %arrayidx2 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom1
  %7 = load i32, ptr addrspace(1) %arrayidx2, align 4, !tbaa !20, !alias.scope !36, !noalias !37
  %splat.splatinsert = insertelement <2 x i32> poison, i32 %7, i64 0
  %splat.splat = shufflevector <2 x i32> %splat.splatinsert, <2 x i32> poison, <2 x i32> zeroinitializer
  %add3 = or i32 %i.058, 4
  %idxprom4 = zext i32 %add3 to i64
  %arrayidx5 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom4
  %8 = load i32, ptr addrspace(1) %arrayidx5, align 4, !tbaa !20, !alias.scope !36, !noalias !37
  %add6 = or i32 %i.058, 6
  %idxprom7 = zext i32 %add6 to i64
  %arrayidx8 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom7
  %9 = load i32, ptr addrspace(1) %arrayidx8, align 4, !tbaa !20, !alias.scope !36, !noalias !37
  %add9 = or i32 %i.058, 8
  %idxprom10 = zext i32 %add9 to i64
  %arrayidx11 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom10
  %10 = load i32, ptr addrspace(1) %arrayidx11, align 4, !tbaa !20, !alias.scope !36, !noalias !37
  %ref.tmp.sroa.0.0..sroa_idx = getelementptr inbounds [2 x %struct.W], ptr %w, i64 0, i64 %idxprom, i32 0, i32 0
  store i32 %6, ptr %ref.tmp.sroa.0.0..sroa_idx, align 8, !tbaa.struct !38
  %ref.tmp.sroa.433.0..sroa_idx34 = getelementptr inbounds [2 x %struct.W], ptr %w, i64 0, i64 %idxprom, i32 0, i32 1
  store <2 x i32> %splat.splat, ptr %ref.tmp.sroa.433.0..sroa_idx34, align 8, !tbaa.struct !40
  %ref.tmp.sroa.5.0..sroa_idx36 = getelementptr inbounds [2 x %struct.W], ptr %w, i64 0, i64 %idxprom, i32 0, i32 2
  store i32 %8, ptr %ref.tmp.sroa.5.0..sroa_idx36, align 8, !tbaa.struct !41
  %ref.tmp.sroa.6.0..sroa_idx38 = getelementptr inbounds [2 x %struct.W], ptr %w, i64 0, i64 %idxprom, i32 0, i32 3
  store i32 %9, ptr %ref.tmp.sroa.6.0..sroa_idx38, align 4, !tbaa.struct !42
  %ref.tmp.sroa.7.0..sroa_idx40 = getelementptr inbounds [2 x %struct.W], ptr %w, i64 0, i64 %idxprom, i32 1
  store i32 %10, ptr %ref.tmp.sroa.7.0..sroa_idx40, align 8, !tbaa.struct !43
  br i1 %cmp, label %for.body, label %for.cond.cleanup, !llvm.loop !44
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite)
define internal fastcc i32 @_Z1fP2S1jj(ptr nocapture noundef %p, i32 noundef %i, i32 noundef %c) unnamed_addr #1 {
entry:
  %mul = mul i32 %c, 257
  %add = add i32 %mul, 5
  %m3 = getelementptr inbounds %struct.S1, ptr %p, i64 0, i32 3
  store i32 %add, ptr %m3, align 4, !tbaa !46
  %m2 = getelementptr inbounds %struct.S1, ptr %p, i64 0, i32 2
  %0 = load i32, ptr %m2, align 8, !tbaa !47
  %xor = xor i32 %0, %i
  %mul1 = mul i32 %xor, 31
  %m0 = getelementptr inbounds %struct.S1, ptr %p, i64 0, i32 0
  %1 = load i32, ptr %m0, align 8, !tbaa !48
  %add2 = add i32 %mul1, %1
  ret i32 %add2
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #2

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #2

attributes #0 = { convergent mustprogress nofree nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nounwind }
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
!14 = !{ptr @q4, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!19 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!20 = !{!21, !21, i64 0}
!21 = !{!"int", !22, i64 0}
!22 = !{!"omnipotent char", !23, i64 0}
!23 = !{!"Simple C++ TBAA"}
!24 = !{!25}
!25 = distinct !{!25, !26, !"air-alias-scope-arg(2)"}
!26 = distinct !{!26, !"air-alias-scopes(q4)"}
!27 = !{!28, !29}
!28 = distinct !{!28, !26, !"air-alias-scope-arg(0)"}
!29 = distinct !{!29, !26, !"air-alias-scope-arg(1)"}
!30 = !{!29}
!31 = !{!28, !25}
!32 = !{!33, !21, i64 20}
!33 = !{!"_ZTS1W", !34, i64 0, !21, i64 24}
!34 = !{!"_ZTS2S1", !21, i64 0, !22, i64 8, !21, i64 16, !21, i64 20}
!35 = !{!33, !21, i64 24}
!36 = !{!28}
!37 = !{!29, !25}
!38 = !{i64 0, i64 4, !20, i64 8, i64 8, !39, i64 16, i64 4, !20, i64 20, i64 4, !20, i64 24, i64 4, !20}
!39 = !{!22, !22, i64 0}
!40 = !{i64 0, i64 8, !39, i64 8, i64 4, !20, i64 12, i64 4, !20, i64 16, i64 4, !20}
!41 = !{i64 0, i64 4, !20, i64 4, i64 4, !20, i64 8, i64 4, !20}
!42 = !{i64 0, i64 4, !20, i64 4, i64 4, !20}
!43 = !{i64 0, i64 4, !20}
!44 = distinct !{!44, !45}
!45 = !{!"llvm.loop.mustprogress"}
!46 = !{!34, !21, i64 20}
!47 = !{!34, !21, i64 16}
!48 = !{!34, !21, i64 0}

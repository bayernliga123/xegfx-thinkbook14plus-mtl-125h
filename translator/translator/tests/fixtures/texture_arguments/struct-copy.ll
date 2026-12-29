; ModuleID = 'nvmtl-air'
source_filename = "v3"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.Pair = type <{ %"struct.metal::texture2d", %"struct.metal::texture2d", i32, [4 x i8] }>
%"struct.metal::texture2d" = type { ptr addrspace(1) }

; Function Attrs: convergent mustprogress nofree nounwind willreturn
define void @v3(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) %t0.coerce, ptr addrspace(1) %t1.coerce, ptr addrspace(1) %t2.coerce, ptr addrspace(1) nocapture readnone %t3.coerce) local_unnamed_addr #0 {
entry:
  %a = alloca [2 x %struct.Pair], align 8
  %b = alloca %struct.Pair, align 8
  %0 = bitcast ptr %a to ptr
  call void @llvm.lifetime.start.p0(i64 48, ptr nonnull %0) #6
  %t0.sroa.0.0..sroa_idx = getelementptr inbounds [2 x %struct.Pair], ptr %a, i64 0, i64 0, i32 0, i32 0
  store ptr addrspace(1) %t0.coerce, ptr %t0.sroa.0.0..sroa_idx, align 8
  %t1.sroa.0.0..sroa_idx = getelementptr inbounds [2 x %struct.Pair], ptr %a, i64 0, i64 0, i32 1, i32 0
  store ptr addrspace(1) %t1.coerce, ptr %t1.sroa.0.0..sroa_idx, align 8
  %sel = getelementptr inbounds [2 x %struct.Pair], ptr %a, i64 0, i64 0, i32 2
  store i32 0, ptr %sel, align 8, !tbaa !23
  %t2.sroa.0.0..sroa_idx = getelementptr inbounds [2 x %struct.Pair], ptr %a, i64 0, i64 1, i32 0, i32 0
  store ptr addrspace(1) %t2.coerce, ptr %t2.sroa.0.0..sroa_idx, align 8
  %t1.sroa.0.0..sroa_idx16 = getelementptr inbounds [2 x %struct.Pair], ptr %a, i64 0, i64 1, i32 1, i32 0
  store ptr addrspace(1) %t1.coerce, ptr %t1.sroa.0.0..sroa_idx16, align 8
  %sel6 = getelementptr inbounds [2 x %struct.Pair], ptr %a, i64 0, i64 1, i32 2
  store i32 1, ptr %sel6, align 8, !tbaa !23
  %1 = bitcast ptr %b to ptr
  call void @llvm.lifetime.start.p0(i64 24, ptr nonnull %1) #6
  %2 = load i32, ptr addrspace(2) %c, align 4, !tbaa !31, !alias.scope !32, !noalias !35
  %and = and i32 %2, 1
  %idxprom = zext i32 %and to i64
  %arrayidx = getelementptr inbounds [2 x %struct.Pair], ptr %a, i64 0, i64 %idxprom
  %3 = bitcast ptr %arrayidx to ptr
  call void @llvm.memcpy.p0.p0.i64(ptr noundef nonnull align 8 dereferenceable(24) %1, ptr noundef nonnull align 8 dereferenceable(24) %3, i64 24, i1 false)
  %sel7 = getelementptr inbounds %struct.Pair, ptr %b, i64 0, i32 2
  %4 = load i32, ptr %sel7, align 8, !tbaa !23
  %xor = xor i32 %4, 1
  store i32 %xor, ptr %sel7, align 8, !tbaa !23
  %call = call fastcc i32 @_Z4pickRK4Pairj(ptr noundef nonnull align 8 dereferenceable(20) %b, i32 noundef %2) #7
  %call11 = call fastcc i32 @_Z4pickRK4Pairj(ptr noundef nonnull align 8 dereferenceable(20) %arrayidx, i32 noundef %2) #7
  %mul = mul i32 %call11, 5
  %add = add i32 %mul, %call
  store i32 %add, ptr addrspace(1) %o, align 4, !tbaa !31, !alias.scope !38, !noalias !39
  call void @llvm.lifetime.end.p0(i64 24, ptr nonnull %1) #6
  call void @llvm.lifetime.end.p0(i64 48, ptr nonnull %0) #6
  ret void
}

; Function Attrs: mustprogress nofree noinline nounwind willreturn memory(read)
define internal fastcc i32 @_Z4pickRK4Pairj(ptr nocapture noundef nonnull readonly align 8 dereferenceable(20) %s, i32 noundef %x) unnamed_addr #1 {
entry:
  %sel = getelementptr inbounds %struct.Pair, ptr %s, i64 0, i32 2
  %0 = load i32, ptr %sel, align 8, !tbaa !23
  %cmp = icmp eq i32 %0, 0
  br i1 %cmp, label %cond.true, label %cond.false

cond.true:                                        ; preds = %entry
  %vecinit1 = insertelement <2 x i32> <i32 poison, i32 0>, i32 %x, i64 0
  %t.i = getelementptr inbounds %struct.Pair, ptr %s, i64 0, i32 0, i32 0
  %1 = load ptr addrspace(1), ptr %t.i, align 8, !tbaa !40
  %2 = tail call ptr addrspace(2) @air.get_read_sampler() #8
  %3 = tail call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly %1, ptr addrspace(2) %2, <2 x i32> %vecinit1, <2 x i32> zeroinitializer, i32 0, i32 0) #9
  %4 = extractvalue { <4 x i32>, i8 } %3, 0
  %5 = extractelement <4 x i32> %4, i64 0
  br label %cond.end

cond.false:                                       ; preds = %entry
  %vecinit3 = insertelement <2 x i32> <i32 poison, i32 1>, i32 %x, i64 0
  %t.i9 = getelementptr inbounds %struct.Pair, ptr %s, i64 0, i32 1, i32 0
  %6 = load ptr addrspace(1), ptr %t.i9, align 8, !tbaa !41
  %7 = tail call ptr addrspace(2) @air.get_read_sampler() #8
  %8 = tail call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly %6, ptr addrspace(2) %7, <2 x i32> %vecinit3, <2 x i32> zeroinitializer, i32 0, i32 3) #9
  %9 = extractvalue { <4 x i32>, i8 } %8, 0
  %10 = extractelement <4 x i32> %9, i64 0
  br label %cond.end

cond.end:                                         ; preds = %cond.false, %cond.true
  %cond = phi i32 [ %5, %cond.true ], [ %10, %cond.false ]
  ret i32 %cond
}

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly, ptr addrspace(2), <2 x i32>, <2 x i32>, i32, i32) local_unnamed_addr #2

; Function Attrs: mustprogress nofree nounwind willreturn memory(inaccessiblemem: read)
declare ptr addrspace(2) @air.get_read_sampler() local_unnamed_addr #3

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #4

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg) #5

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #4

attributes #0 = { convergent mustprogress nofree nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline nounwind willreturn memory(read) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #3 = { mustprogress nofree nounwind willreturn memory(inaccessiblemem: read) }
attributes #4 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #5 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #6 = { nounwind }
attributes #7 = { nobuiltin "no-builtins" }
attributes #8 = { nounwind willreturn memory(inaccessiblemem: read) }
attributes #9 = { nounwind willreturn memory(argmem: read) }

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
!14 = !{ptr @v3, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21, !22}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!18 = !{i32 1, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!19 = !{i32 2, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"t0"}
!20 = !{i32 3, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.arg_type_name", !"texture2d<uint, read_write>", !"air.arg_name", !"t1"}
!21 = !{i32 4, !"air.texture", !"air.location_index", i32 2, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"t2"}
!22 = !{i32 5, !"air.texture", !"air.location_index", i32 3, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d_array<uint, sample>", !"air.arg_name", !"t3", !"air.arg_unused"}
!23 = !{!24, !30, i64 16}
!24 = !{!"_ZTS4Pair", !25, i64 0, !29, i64 8, !30, i64 16}
!25 = !{!"_ZTSN5metal9texture2dIjLNS_6accessE0ELNS_16memory_coherenceE0EvEE", !26, i64 0}
!26 = !{!"__metal_texture_2d_t", !27, i64 0}
!27 = !{!"omnipotent char", !28, i64 0}
!28 = !{!"Simple C++ TBAA"}
!29 = !{!"_ZTSN5metal9texture2dIjLNS_6accessE3ELNS_16memory_coherenceE0EvEE", !26, i64 0}
!30 = !{!"int", !27, i64 0}
!31 = !{!30, !30, i64 0}
!32 = !{!33}
!33 = distinct !{!33, !34, !"air-alias-scope-arg(1)"}
!34 = distinct !{!34, !"air-alias-scopes(v3)"}
!35 = !{!36, !37}
!36 = distinct !{!36, !34, !"air-alias-scope-arg(0)"}
!37 = distinct !{!37, !34, !"air-alias-scope-textures"}
!38 = !{!36}
!39 = !{!33, !37}
!40 = !{!25, !26, i64 0}
!41 = !{!29, !26, i64 0}

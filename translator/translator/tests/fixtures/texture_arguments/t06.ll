; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%"struct.metal::texture2d" = type { ptr addrspace(1) }
%struct.TexEnv = type { ptr, ptr }

; Function Attrs: convergent mustprogress nofree nounwind willreturn
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) %t0.coerce, ptr addrspace(1) %t1.coerce, ptr addrspace(1) nocapture readnone %w.coerce, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %v0 = alloca %"struct.metal::texture2d", align 8
  %v1 = alloca %"struct.metal::texture2d", align 8
  %env = alloca %struct.TexEnv, align 8
  %0 = bitcast ptr %v0 to ptr
  call void @llvm.lifetime.start.p0(i64 8, ptr nonnull %0) #5
  %t0.sroa.0.0..sroa_idx = getelementptr inbounds %"struct.metal::texture2d", ptr %v0, i64 0, i32 0
  store ptr addrspace(1) %t0.coerce, ptr %t0.sroa.0.0..sroa_idx, align 8
  %1 = bitcast ptr %v1 to ptr
  call void @llvm.lifetime.start.p0(i64 8, ptr nonnull %1) #5
  %t1.sroa.0.0..sroa_idx = getelementptr inbounds %"struct.metal::texture2d", ptr %v1, i64 0, i32 0
  store ptr addrspace(1) %t1.coerce, ptr %t1.sroa.0.0..sroa_idx, align 8
  %2 = bitcast ptr %env to ptr
  call void @llvm.lifetime.start.p0(i64 16, ptr nonnull %2) #5
  %p0 = getelementptr inbounds %struct.TexEnv, ptr %env, i64 0, i32 0
  store ptr %v0, ptr %p0, align 8, !tbaa !24
  %p1 = getelementptr inbounds %struct.TexEnv, ptr %env, i64 0, i32 1
  store ptr %v1, ptr %p1, align 8, !tbaa !29
  %3 = load i32, ptr addrspace(2) %c, align 4, !tbaa !30, !alias.scope !32, !noalias !35
  %add = add i32 %3, %i
  %and = and i32 %add, 1
  %cmp.not = icmp eq i32 %and, 0
  br i1 %cmp.not, label %if.end, label %if.then

if.then:                                          ; preds = %entry
  store ptr %v1, ptr %p0, align 8, !tbaa !24
  br label %if.end

if.end:                                           ; preds = %if.then, %entry
  %and4 = and i32 %3, 2
  %cmp5.not = icmp eq i32 %and4, 0
  br i1 %cmp5.not, label %if.end7, label %if.then6

if.then6:                                         ; preds = %if.end
  store ptr addrspace(1) %t1.coerce, ptr %t0.sroa.0.0..sroa_idx, align 8
  br label %if.end7

if.end7:                                          ; preds = %if.then6, %if.end
  %cmp8 = icmp eq i32 %3, 3
  br i1 %cmp8, label %if.then9, label %if.end10

if.then9:                                         ; preds = %if.end7
  store ptr addrspace(1) %t0.coerce, ptr %t1.sroa.0.0..sroa_idx, align 8
  br label %if.end10

if.end10:                                         ; preds = %if.then9, %if.end7
  %and11 = and i32 %i, 7
  %vecinit = insertelement <2 x i32> undef, i32 %and11, i64 0
  %shr = lshr i32 %i, 3
  %vecinit12 = insertelement <2 x i32> %vecinit, i32 %shr, i64 1
  %and13 = and i32 %i, 1
  %call = call fastcc i32 @_ZL8read_envRK6TexEnvjDv2_j(ptr noundef nonnull align 8 dereferenceable(16) %env, i32 noundef %and13, <2 x i32> noundef %vecinit12) #6
  %and14 = xor i32 %and13, 1
  %call15 = call fastcc i32 @_ZL8read_envRK6TexEnvjDv2_j(ptr noundef nonnull align 8 dereferenceable(16) %env, i32 noundef %and14, <2 x i32> noundef %vecinit12) #6
  %mul = mul i32 %call15, 10
  %add16 = add i32 %mul, %call
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom
  store i32 %add16, ptr addrspace(1) %arrayidx, align 4, !tbaa !30, !alias.scope !38, !noalias !39
  call void @llvm.lifetime.end.p0(i64 16, ptr nonnull %2) #5
  call void @llvm.lifetime.end.p0(i64 8, ptr nonnull %1) #5
  call void @llvm.lifetime.end.p0(i64 8, ptr nonnull %0) #5
  ret void
}

; Function Attrs: mustprogress nofree noinline nounwind willreturn memory(read)
define internal fastcc i32 @_ZL8read_envRK6TexEnvjDv2_j(ptr nocapture noundef nonnull readonly align 8 dereferenceable(16) %env, i32 noundef %sel, <2 x i32> noundef %coord) unnamed_addr #1 {
entry:
  %cmp = icmp eq i32 %sel, 0
  br i1 %cmp, label %if.then, label %if.end

if.then:                                          ; preds = %entry
  %p0 = getelementptr inbounds %struct.TexEnv, ptr %env, i64 0, i32 0
  %0 = load ptr, ptr %p0, align 8, !tbaa !24
  %t.i5 = getelementptr inbounds %"struct.metal::texture2d", ptr %0, i64 0, i32 0
  %1 = load ptr addrspace(1), ptr %t.i5, align 8, !tbaa !40
  %2 = tail call ptr addrspace(2) @air.get_read_sampler() #7
  %3 = tail call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly %1, ptr addrspace(2) %2, <2 x i32> %coord, <2 x i32> zeroinitializer, i32 0, i32 0) #8
  %4 = extractvalue { <4 x i32>, i8 } %3, 0
  %5 = extractelement <4 x i32> %4, i64 0
  br label %return

if.end:                                           ; preds = %entry
  %p1 = getelementptr inbounds %struct.TexEnv, ptr %env, i64 0, i32 1
  %6 = load ptr, ptr %p1, align 8, !tbaa !29
  %t.i = getelementptr inbounds %"struct.metal::texture2d", ptr %6, i64 0, i32 0
  %7 = load ptr addrspace(1), ptr %t.i, align 8, !tbaa !40
  %8 = tail call ptr addrspace(2) @air.get_read_sampler() #7
  %9 = tail call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly %7, ptr addrspace(2) %8, <2 x i32> %coord, <2 x i32> zeroinitializer, i32 0, i32 0) #8
  %10 = extractvalue { <4 x i32>, i8 } %9, 0
  %11 = extractelement <4 x i32> %10, i64 0
  br label %return

return:                                           ; preds = %if.end, %if.then
  %retval.0 = phi i32 [ %5, %if.then ], [ %11, %if.end ]
  ret i32 %retval.0
}

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) nocapture readonly, ptr addrspace(2), <2 x i32>, <2 x i32>, i32, i32) local_unnamed_addr #2

; Function Attrs: mustprogress nofree nounwind willreturn memory(inaccessiblemem: read)
declare ptr addrspace(2) @air.get_read_sampler() local_unnamed_addr #3

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #4

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #4

attributes #0 = { convergent mustprogress nofree nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="64" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline nounwind willreturn memory(read) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #3 = { mustprogress nofree nounwind willreturn memory(inaccessiblemem: read) }
attributes #4 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #5 = { nounwind }
attributes #6 = { nobuiltin "no-builtins" }
attributes #7 = { nounwind willreturn memory(inaccessiblemem: read) }
attributes #8 = { nounwind willreturn memory(argmem: read) }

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
!14 = !{ptr @k, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21, !22, !23}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!18 = !{i32 1, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!20 = !{i32 3, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"t0"}
!21 = !{i32 4, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"t1"}
!22 = !{i32 5, !"air.texture", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.arg_type_name", !"texture2d<uint, read_write>", !"air.arg_name", !"w", !"air.arg_unused"}
!23 = !{i32 6, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!24 = !{!25, !26, i64 0}
!25 = !{!"_ZTS6TexEnv", !26, i64 0, !26, i64 8}
!26 = !{!"any pointer", !27, i64 0}
!27 = !{!"omnipotent char", !28, i64 0}
!28 = !{!"Simple C++ TBAA"}
!29 = !{!25, !26, i64 8}
!30 = !{!31, !31, i64 0}
!31 = !{!"int", !27, i64 0}
!32 = !{!33}
!33 = distinct !{!33, !34, !"air-alias-scope-arg(1)"}
!34 = distinct !{!34, !"air-alias-scopes(k)"}
!35 = !{!36, !37}
!36 = distinct !{!36, !34, !"air-alias-scope-arg(0)"}
!37 = distinct !{!37, !34, !"air-alias-scope-textures"}
!38 = !{!36}
!39 = !{!33, !37}
!40 = !{!41, !42, i64 0}
!41 = !{!"_ZTSN5metal9texture2dIjLNS_6accessE0ELNS_16memory_coherenceE0EvEE", !42, i64 0}
!42 = !{!"__metal_texture_2d_t", !27, i64 0}

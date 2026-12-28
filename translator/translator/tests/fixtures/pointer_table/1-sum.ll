; ModuleID = 'nvmtl-air'
source_filename = "sum"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.P = type { i32, i32, [26 x i32] }

@__metal_implicit_fc_pred_0 = internal addrspace(2) global i8 0, align 1
@__metal_implicit_fc_pred_1 = internal addrspace(2) global i8 0, align 1
@llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @_GLOBAL__sub_I_program_source, ptr null }]
@_ZL3cnt = internal unnamed_addr addrspace(2) global i16 undef, align 2
@_Z3cnt.MTL_FC_INIT_2_t = internal unnamed_addr addrspace(2) externally_initialized constant i16 undef, section "air.fc_initializer", align 2
@_ZL3scl = internal unnamed_addr addrspace(2) global i8 undef, align 1
@_Z3scl.MTL_FC_INIT_1_b = internal unnamed_addr addrspace(2) externally_initialized constant i8 undef, section "air.fc_initializer", align 1
@_ZL3off = internal unnamed_addr addrspace(2) global i8 undef, align 1
@_Z3off.MTL_FC_INIT_0_b = internal unnamed_addr addrspace(2) externally_initialized constant i8 undef, section "air.fc_initializer", align 1
@llvm.compiler.used = appending global [2 x ptr] [ptr addrspacecast (ptr addrspace(2) @__metal_implicit_fc_pred_0 to ptr), ptr addrspacecast (ptr addrspace(2) @__metal_implicit_fc_pred_1 to ptr)], section "llvm.metadata"

; Function Attrs: mustprogress nofree nosync nounwind willreturn
define internal void @_GLOBAL__sub_I_program_source() #0 section "air.static_init" {
entry:
  %0 = load i8, ptr addrspace(2) @_Z3off.MTL_FC_INIT_0_b, align 1, !tbaa !31, !range !35
  store i8 %0, ptr addrspace(2) @_ZL3off, align 1, !tbaa !31
  %1 = load i8, ptr addrspace(2) @_Z3scl.MTL_FC_INIT_1_b, align 1, !tbaa !31, !range !35
  store i8 %1, ptr addrspace(2) @_ZL3scl, align 1, !tbaa !31
  %2 = load i16, ptr addrspace(2) @_Z3cnt.MTL_FC_INIT_2_t, align 2, !tbaa !36
  store i16 %2, ptr addrspace(2) @_ZL3cnt, align 2, !tbaa !36
  %3 = tail call i8 @air.normalize_function_constant_predicate.i8(i8 %0) #4
  store i8 %3, ptr addrspace(2) @__metal_implicit_fc_pred_0, align 1
  %4 = tail call i8 @air.normalize_function_constant_predicate.i8(i8 %1) #4
  store i8 %4, ptr addrspace(2) @__metal_implicit_fc_pred_1, align 1
  ret void
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i8 @air.normalize_function_constant_predicate.i8(i8) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind
define void @sum(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %o, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %s, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %d, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(112) "air-buffer-no-alias" %p, ptr addrspace(1) noundef "air-buffer-no-alias" %a, ptr addrspace(1) noundef "air-buffer-no-alias" %b, ptr addrspace(1) noundef "air-buffer-no-alias" %c, <2 x i32> noundef %g) local_unnamed_addr #2 {
entry:
  %t = alloca [26 x ptr addrspace(1)], align 8
  %0 = extractelement <2 x i32> %g, i64 0
  %cols = getelementptr inbounds %struct.P, ptr addrspace(2) %p, i64 0, i32 1
  %1 = load i32, ptr addrspace(2) %cols, align 4, !tbaa !38, !alias.scope !41, !noalias !44
  %cmp.not = icmp ult i32 %0, %1
  br i1 %cmp.not, label %lor.lhs.false, label %return

lor.lhs.false:                                    ; preds = %entry
  %2 = extractelement <2 x i32> %g, i64 1
  %rows = getelementptr inbounds %struct.P, ptr addrspace(2) %p, i64 0, i32 0
  %3 = load i32, ptr addrspace(2) %rows, align 4, !tbaa !51, !alias.scope !41, !noalias !44
  %cmp1.not = icmp ult i32 %2, %3
  br i1 %cmp1.not, label %if.end, label %return

if.end:                                           ; preds = %lor.lhs.false
  %4 = bitcast ptr %t to ptr
  call void @llvm.lifetime.start.p0(i64 208, ptr nonnull %4) #5
  %arrayidx = getelementptr inbounds [26 x ptr addrspace(1)], ptr %t, i64 0, i64 0
  store ptr addrspace(1) %a, ptr %arrayidx, align 8, !tbaa !52
  %5 = load i16, ptr addrspace(2) @_ZL3cnt, align 2, !tbaa !36
  %cmp2 = icmp ugt i16 %5, 1
  br i1 %cmp2, label %if.then3, label %if.end5

if.then3:                                         ; preds = %if.end
  %arrayidx4 = getelementptr inbounds [26 x ptr addrspace(1)], ptr %t, i64 0, i64 1
  store ptr addrspace(1) %b, ptr %arrayidx4, align 8, !tbaa !52
  br label %if.end5

if.end5:                                          ; preds = %if.then3, %if.end
  %cmp7 = icmp ugt i16 %5, 2
  br i1 %cmp7, label %if.then8, label %if.end10

if.then8:                                         ; preds = %if.end5
  %arrayidx9 = getelementptr inbounds [26 x ptr addrspace(1)], ptr %t, i64 0, i64 2
  store ptr addrspace(1) %c, ptr %arrayidx9, align 8, !tbaa !52
  br label %if.end10

if.end10:                                         ; preds = %if.then8, %if.end5
  %cmp1389.not = icmp eq i16 %5, 0
  br i1 %cmp1389.not, label %for.cond.cleanup, label %for.body.lr.ph

for.body.lr.ph:                                   ; preds = %if.end10
  %6 = load i8, ptr addrspace(2) @_ZL3off, align 1, !tbaa !31, !range !35
  %tobool.not = icmp eq i8 %6, 0
  %idx.ext = zext i32 %0 to i64
  %7 = load i8, ptr addrspace(2) @_ZL3scl, align 1, !tbaa !31, !range !35
  %tobool45.not = icmp eq i8 %7, 0
  br label %for.body

for.cond.cleanup:                                 ; preds = %cond.end, %if.end10
  %r.0.lcssa = phi float [ 0.000000e+00, %if.end10 ], [ %add53, %cond.end ]
  %mul55 = mul i32 %1, %2
  %add56 = add i32 %mul55, %0
  %idxprom57 = zext i32 %add56 to i64
  %arrayidx58 = getelementptr inbounds float, ptr addrspace(1) %d, i64 %idxprom57
  store float %r.0.lcssa, ptr addrspace(1) %arrayidx58, align 4, !tbaa !54, !alias.scope !56, !noalias !57
  call void @llvm.lifetime.end.p0(i64 208, ptr nonnull %4) #5
  br label %return

for.body:                                         ; preds = %cond.end, %for.body.lr.ph
  %i.091 = phi i16 [ 0, %for.body.lr.ph ], [ %inc, %cond.end ]
  %r.090 = phi float [ 0.000000e+00, %for.body.lr.ph ], [ %add53, %cond.end ]
  %idxprom32 = zext i16 %i.091 to i64
  %arrayidx33 = getelementptr inbounds [26 x ptr addrspace(1)], ptr %t, i64 0, i64 %idxprom32
  %8 = load ptr addrspace(1), ptr %arrayidx33, align 8, !tbaa !52
  %add.ptr35 = getelementptr inbounds float, ptr addrspace(1) %8, i64 %idx.ext
  br i1 %tobool.not, label %if.else, label %if.then14

if.then14:                                        ; preds = %for.body
  %arrayidx17 = getelementptr inbounds <2 x i32>, ptr addrspace(1) %o, i64 %idxprom32
  %9 = load <2 x i32>, ptr addrspace(1) %arrayidx17, align 8, !alias.scope !58, !noalias !59
  %10 = extractelement <2 x i32> %9, i64 1
  %idx.ext18 = zext i32 %10 to i64
  %add.ptr19 = getelementptr inbounds float, ptr addrspace(1) %add.ptr35, i64 %idx.ext18
  %11 = bitcast ptr addrspace(1) %add.ptr19 to ptr addrspace(1)
  %12 = extractelement <2 x i32> %9, i64 0
  %add = add i32 %12, %2
  %arrayidx27 = getelementptr inbounds %struct.P, ptr addrspace(2) %p, i64 0, i32 2, i64 %idxprom32
  %13 = load i32, ptr addrspace(2) %arrayidx27, align 4, !tbaa !60, !alias.scope !41, !noalias !44
  %mul = mul i32 %add, %13
  %idx.ext28 = zext i32 %mul to i64
  %add.ptr29 = getelementptr inbounds i8, ptr addrspace(1) %11, i64 %idx.ext28
  %14 = bitcast ptr %arrayidx33 to ptr
  store ptr addrspace(1) %add.ptr29, ptr %14, align 8, !tbaa !52
  br label %if.end44

if.else:                                          ; preds = %for.body
  %15 = bitcast ptr addrspace(1) %add.ptr35 to ptr addrspace(1)
  %arrayidx38 = getelementptr inbounds %struct.P, ptr addrspace(2) %p, i64 0, i32 2, i64 %idxprom32
  %16 = load i32, ptr addrspace(2) %arrayidx38, align 4, !tbaa !60, !alias.scope !41, !noalias !44
  %mul39 = mul i32 %16, %2
  %idx.ext40 = zext i32 %mul39 to i64
  %add.ptr41 = getelementptr inbounds i8, ptr addrspace(1) %15, i64 %idx.ext40
  %17 = bitcast ptr %arrayidx33 to ptr
  store ptr addrspace(1) %add.ptr41, ptr %17, align 8, !tbaa !52
  br label %if.end44

if.end44:                                         ; preds = %if.else, %if.then14
  %.in = phi ptr addrspace(1) [ %add.ptr41, %if.else ], [ %add.ptr29, %if.then14 ]
  %18 = bitcast ptr addrspace(1) %.in to ptr addrspace(1)
  br i1 %tobool45.not, label %cond.false, label %cond.true

cond.true:                                        ; preds = %if.end44
  %idxprom46 = zext i16 %i.091 to i64
  %19 = load float, ptr addrspace(1) %18, align 4, !tbaa !54
  %arrayidx49 = getelementptr inbounds float, ptr addrspace(1) %s, i64 %idxprom46
  %20 = load float, ptr addrspace(1) %arrayidx49, align 4, !tbaa !54, !alias.scope !61, !noalias !62
  %mul50 = fmul fast float %20, %19
  br label %cond.end

cond.false:                                       ; preds = %if.end44
  %21 = load float, ptr addrspace(1) %18, align 4, !tbaa !54
  br label %cond.end

cond.end:                                         ; preds = %cond.false, %cond.true
  %cond = phi fast float [ %mul50, %cond.true ], [ %21, %cond.false ]
  %add53 = fadd fast float %cond, %r.090
  %inc = add nuw i16 %i.091, 1
  %exitcond.not = icmp eq i16 %inc, %5
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !63

return:                                           ; preds = %for.cond.cleanup, %lor.lhs.false, %entry
  ret void
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #3

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #3

attributes #0 = { mustprogress nofree nosync nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #2 = { mustprogress nofree nosync nounwind "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="64" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #3 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #4 = { nounwind willreturn memory(none) }
attributes #5 = { nounwind }

!llvm.module.flags = !{!0, !1, !2, !3, !4, !5, !6, !7}
!llvm.ident = !{!8}
!air.version = !{!9}
!air.language_version = !{!10}
!air.compile_options = !{!11, !12, !13}
!air.kernel = !{!14}
!air.function_constants = !{!28, !29, !30}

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
!14 = !{ptr @sum, !15, !16}
!15 = !{}
!16 = !{!17, !19, !21, !22, !24, !25, !26, !27}
!17 = !{i32 0, !"air.function_constant", !18, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"uint2", !"air.arg_name", !"o"}
!18 = !{ptr addrspace(2) @__metal_implicit_fc_pred_0, !"bool", !"off"}
!19 = !{i32 1, !"air.function_constant", !20, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"s"}
!20 = !{ptr addrspace(2) @__metal_implicit_fc_pred_1, !"bool", !"scl"}
!21 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"d"}
!22 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 112, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !23, !"air.arg_type_size", i32 112, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"P", !"air.arg_name", !"p"}
!23 = !{i32 0, i32 4, i32 0, !"uint", !"rows", i32 4, i32 4, i32 0, !"uint", !"cols", i32 8, i32 4, i32 26, !"uint", !"rb"}
!24 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"a"}
!25 = !{i32 5, !"air.buffer", !"air.location_index", i32 5, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"b"}
!26 = !{i32 6, !"air.buffer", !"air.location_index", i32 6, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"c"}
!27 = !{i32 7, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint2", !"air.arg_name", !"g"}
!28 = !{ptr addrspace(2) @_Z3off.MTL_FC_INIT_0_b, !"bool", !"off", i32 0, i1 true}
!29 = !{ptr addrspace(2) @_Z3scl.MTL_FC_INIT_1_b, !"bool", !"scl", i32 1, i1 true}
!30 = !{ptr addrspace(2) @_Z3cnt.MTL_FC_INIT_2_t, !"ushort", !"cnt", i32 2, i1 true}
!31 = !{!32, !32, i64 0}
!32 = !{!"bool", !33, i64 0}
!33 = !{!"omnipotent char", !34, i64 0}
!34 = !{!"Simple C++ TBAA"}
!35 = !{i8 0, i8 2}
!36 = !{!37, !37, i64 0}
!37 = !{!"short", !33, i64 0}
!38 = !{!39, !40, i64 4}
!39 = !{!"_ZTS1P", !40, i64 0, !40, i64 4, !33, i64 8}
!40 = !{!"int", !33, i64 0}
!41 = !{!42}
!42 = distinct !{!42, !43, !"air-alias-scope-arg(3)"}
!43 = distinct !{!43, !"air-alias-scopes(sum)"}
!44 = !{!45, !46, !47, !48, !49, !50}
!45 = distinct !{!45, !43, !"air-alias-scope-arg(0)"}
!46 = distinct !{!46, !43, !"air-alias-scope-arg(1)"}
!47 = distinct !{!47, !43, !"air-alias-scope-arg(2)"}
!48 = distinct !{!48, !43, !"air-alias-scope-arg(4)"}
!49 = distinct !{!49, !43, !"air-alias-scope-arg(5)"}
!50 = distinct !{!50, !43, !"air-alias-scope-arg(6)"}
!51 = !{!39, !40, i64 0}
!52 = !{!53, !53, i64 0}
!53 = !{!"any pointer", !33, i64 0}
!54 = !{!55, !55, i64 0}
!55 = !{!"float", !33, i64 0}
!56 = !{!47}
!57 = !{!45, !46, !42, !48, !49, !50}
!58 = !{!45}
!59 = !{!46, !47, !42, !48, !49, !50}
!60 = !{!40, !40, i64 0}
!61 = !{!46}
!62 = !{!45, !47, !42, !48, !49, !50}
!63 = distinct !{!63, !64}
!64 = !{!"llvm.loop.mustprogress"}

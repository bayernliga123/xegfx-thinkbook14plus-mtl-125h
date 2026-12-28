target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@__metal_implicit_fc_pred_0 = internal addrspace(2) global i8 0, align 1
@llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @_GLOBAL__sub_I_program_source, ptr null }]
@_ZL9has_table = internal unnamed_addr addrspace(2) global i8 0, align 1
@_Z5state.MTL_FC_INIT_0_Dv4_j = internal unnamed_addr addrspace(2) externally_initialized constant <4 x i32> undef, section "air.fc_initializer", align 16
@llvm.compiler.used = appending global [1 x ptr] [ptr addrspacecast (ptr addrspace(2) @__metal_implicit_fc_pred_0 to ptr)], section "llvm.metadata"

define internal void @_GLOBAL__sub_I_program_source() #0 section "air.static_init" {
entry:
  %0 = load <4 x i32>, ptr addrspace(2) @_Z5state.MTL_FC_INIT_0_Dv4_j, align 16, !tbaa !25
  %1 = extractelement <4 x i32> %0, i64 2
  %2 = lshr i32 %1, 15
  %3 = trunc i32 %2 to i8
  %4 = and i8 %3, 1
  store i8 %4, ptr addrspace(2) @_ZL9has_table, align 1, !tbaa !28
  %5 = tail call i8 @air.normalize_function_constant_predicate.i8(i8 %4) #4
  store i8 %5, ptr addrspace(2) @__metal_implicit_fc_pred_0, align 1
  ret void
}

declare i8 @air.normalize_function_constant_predicate.i8(i8) local_unnamed_addr #1

define <4 x half> @f(<4 x float> %in.0, <2 x float> %in.1, ptr addrspace(2) nocapture noundef readonly align 8 dereferenceable(8) "air-buffer-no-alias" %g, ptr addrspace(1) noundef "air-buffer-no-alias" %data, ptr addrspace(1) %custom.coerce) local_unnamed_addr #2 {
entry:
  %0 = load <2 x i32>, ptr addrspace(2) %g, align 8, !alias.scope !30, !noalias !33
  %1 = extractelement <2 x i32> %0, i64 0
  %2 = tail call fast half @air.convert.f.f16.u.i32(i32 %1) #4
  %vecinit3 = insertelement <4 x half> <half poison, half 0xH0000, half 0xH0000, half 0xH3C00>, half %2, i64 0
  %3 = extractelement <2 x i32> %0, i64 1
  switch i32 %3, label %sw.epilog [
    i32 0, label %sw.bb
    i32 1, label %sw.bb4
    i32 2, label %sw.bb7
  ]

sw.bb:                                            ; preds = %entry
  %4 = insertelement <4 x half> %vecinit3, half 0xH3C00, i64 1
  br label %sw.epilog

sw.bb4:                                           ; preds = %entry
  %5 = load i8, ptr addrspace(2) @_ZL9has_table, align 1, !tbaa !28, !range !36
  %tobool.not = icmp eq i8 %5, 0
  br i1 %tobool.not, label %sw.epilog, label %if.then

if.then:                                          ; preds = %sw.bb4
  %idx.ext = zext i32 %1 to i64
  %add.ptr = getelementptr inbounds i8, ptr addrspace(1) %data, i64 %idx.ext
  %shl = shl i32 %1, 10
  %shr = ashr i32 %shl, 16
  %6 = tail call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) nocapture readonly %custom.coerce, i32 %shr) #5, !alias.scope !37, !noalias !38
  %7 = bitcast ptr %6 to ptr
  %call6 = tail call fast <4 x half> %7(<4 x half> noundef %vecinit3, <2 x float> noundef %in.1, ptr addrspace(1) noundef %add.ptr) #6
  br label %sw.epilog

sw.bb7:                                           ; preds = %entry
  %8 = insertelement <4 x half> %vecinit3, half 0xH3C00, i64 2
  br label %sw.epilog

sw.epilog:                                        ; preds = %sw.bb7, %if.then, %sw.bb4, %sw.bb, %entry
  %c.0 = phi <4 x half> [ %vecinit3, %entry ], [ %8, %sw.bb7 ], [ %call6, %if.then ], [ %vecinit3, %sw.bb4 ], [ %4, %sw.bb ]
  ret <4 x half> %c.0
}

declare ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) nocapture readonly, i32) local_unnamed_addr #3

declare half @air.convert.f.f16.u.i32(i32) local_unnamed_addr #1

attributes #0 = { mustprogress nofree nosync nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #2 = { convergent mustprogress nounwind "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #3 = { mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #4 = { nounwind willreturn memory(none) }
attributes #5 = { nounwind willreturn memory(argmem: read) }
attributes #6 = { convergent nobuiltin nounwind "no-builtins" }

!llvm.module.flags = !{!0, !1, !2, !3, !4, !5, !6, !7}
!llvm.ident = !{!8}
!air.version = !{!9}
!air.language_version = !{!10}
!air.compile_options = !{!11, !12, !13}
!air.fragment = !{!14}
!air.function_constants = !{!24}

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
!14 = !{ptr @f, !15, !17}
!15 = !{!16}
!16 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"half4"}
!17 = !{!18, !19, !20, !21, !22}
!18 = !{i32 0, !"air.position", !"air.center", !"air.no_perspective", !"air.arg_type_name", !"float4", !"air.arg_name", !"p", !"air.arg_unused"}
!19 = !{i32 1, !"air.fragment_input", !"generated(2uvDv2_f)", !"air.center", !"air.perspective", !"air.arg_type_name", !"float2", !"air.arg_name", !"uv"}
!20 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 8, !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"uint2", !"air.arg_name", !"g"}
!21 = !{i32 3, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"char", !"air.arg_name", !"data"}
!22 = !{i32 4, !"air.function_constant", !23, !"air.visible_function_table", !"air.location_index", i32 7, i32 1, !"air.read", !"air.arg_type_name", !"visible_function_table", !"air.arg_name", !"custom"}
!23 = !{ptr addrspace(2) @__metal_implicit_fc_pred_0, !"bool", !"has_table"}
!24 = !{ptr addrspace(2) @_Z5state.MTL_FC_INIT_0_Dv4_j, !"uint4", !"state", i32 0, i1 true}
!25 = !{!26, !26, i64 0}
!26 = !{!"omnipotent char", !27, i64 0}
!27 = !{!"Simple C++ TBAA"}
!28 = !{!29, !29, i64 0}
!29 = !{!"bool", !26, i64 0}
!30 = !{!31}
!31 = distinct !{!31, !32, !"air-alias-scope-arg(2)"}
!32 = distinct !{!32, !"air-alias-scopes(f)"}
!33 = !{!34, !35}
!34 = distinct !{!34, !32, !"air-alias-scope-arg(3)"}
!35 = distinct !{!35, !32, !"air-alias-scope-arg(4)"}
!36 = !{i8 0, i8 2}
!37 = !{!35}
!38 = !{!31, !34}

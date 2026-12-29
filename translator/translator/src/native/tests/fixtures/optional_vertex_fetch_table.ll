; ModuleID = 'nvmtl-air'
source_filename = "v"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.Entry = type { ptr addrspace(1), i32, i32, i32 }

@llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @_GLOBAL__sub_I_program_source, ptr null }]
@_ZL6manual = internal unnamed_addr addrspace(2) global i8 0, align 1
@_Z12manual_given.MTL_FC_INIT_0_b = internal addrspace(2) externally_initialized constant i8 undef, section "air.fc_initializer", align 1

; Function Attrs: mustprogress nofree nosync nounwind willreturn
define internal void @_GLOBAL__sub_I_program_source() #0 section "air.static_init" {
entry:
  %0 = load i8, ptr addrspace(2) @_Z12manual_given.MTL_FC_INIT_0_b, align 1, !tbaa !27, !range !31
  %1 = tail call i1 @air.is_function_constant_defined(ptr addrspace(2) nocapture @_Z12manual_given.MTL_FC_INIT_0_b) #4
  %tobool.i = icmp ne i8 %0, 0
  %cond.i = select i1 %1, i1 %tobool.i, i1 false
  %frombool.i = zext i1 %cond.i to i8
  store i8 %frombool.i, ptr addrspace(2) @_ZL6manual, align 1, !tbaa !27
  ret void
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i1 @air.is_function_constant_defined(ptr addrspace(2) nocapture) local_unnamed_addr #1

; Function Attrs: convergent mustprogress nounwind
define <4 x float> @v(i32 noundef %i, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %e, ptr addrspace(1) %fetch.coerce) local_unnamed_addr #2 {
entry:
  %0 = load i8, ptr addrspace(2) @_ZL6manual, align 1, !tbaa !27, !range !31
  %tobool.not = icmp eq i8 %0, 0
  br i1 %tobool.not, label %if.then, label %if.end

if.then:                                          ; preds = %entry
  %offset = getelementptr inbounds %struct.Entry, ptr addrspace(2) %e, i64 0, i32 1
  %1 = load i32, ptr addrspace(2) %offset, align 8, !tbaa !32, !alias.scope !36, !noalias !39
  %2 = tail call fast float @air.convert.f.f32.u.i32(i32 %1) #4
  %stride = getelementptr inbounds %struct.Entry, ptr addrspace(2) %e, i64 0, i32 2
  %3 = load i32, ptr addrspace(2) %stride, align 4, !tbaa !41, !alias.scope !36, !noalias !39
  %4 = tail call fast float @air.convert.f.f32.u.i32(i32 %3) #4
  %5 = tail call fast float @air.convert.f.f32.u.i32(i32 %i) #4
  %6 = insertelement <4 x float> <float poison, float poison, float poison, float 1.000000e+00>, float %2, i64 0
  %7 = insertelement <4 x float> %6, float %4, i64 1
  %vecinit3 = insertelement <4 x float> %7, float %5, i64 2
  br label %return

if.end:                                           ; preds = %entry
  %data = getelementptr inbounds %struct.Entry, ptr addrspace(2) %e, i64 0, i32 0
  %8 = load ptr addrspace(1), ptr addrspace(2) %data, align 8, !tbaa !42, !alias.scope !36, !noalias !39
  %tobool4.not = icmp eq ptr addrspace(1) %8, null
  br i1 %tobool4.not, label %return, label %cond.true

cond.true:                                        ; preds = %if.end
  %format = getelementptr inbounds %struct.Entry, ptr addrspace(2) %e, i64 0, i32 3
  %9 = load i32, ptr addrspace(2) %format, align 8, !tbaa !43, !alias.scope !36, !noalias !39
  %10 = tail call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) nocapture readonly %fetch.coerce, i32 %9) #5, !alias.scope !39, !noalias !36
  %11 = bitcast ptr %10 to ptr
  %offset6 = getelementptr inbounds %struct.Entry, ptr addrspace(2) %e, i64 0, i32 1
  %12 = load i32, ptr addrspace(2) %offset6, align 8, !tbaa !32, !alias.scope !36, !noalias !39
  %idx.ext = zext i32 %12 to i64
  %add.ptr = getelementptr inbounds i8, ptr addrspace(1) %8, i64 %idx.ext
  %stride7 = getelementptr inbounds %struct.Entry, ptr addrspace(2) %e, i64 0, i32 2
  %13 = load i32, ptr addrspace(2) %stride7, align 4, !tbaa !41, !alias.scope !36, !noalias !39
  %mul = mul i32 %13, %i
  %idx.ext8 = zext i32 %mul to i64
  %add.ptr9 = getelementptr inbounds i8, ptr addrspace(1) %add.ptr, i64 %idx.ext8
  %call10 = tail call fast <4 x float> %11(ptr addrspace(1) noundef %add.ptr9) #6
  br label %return

return:                                           ; preds = %cond.true, %if.end, %if.then
  %retval.0 = phi <4 x float> [ %vecinit3, %if.then ], [ %call10, %cond.true ], [ zeroinitializer, %if.end ]
  ret <4 x float> %retval.0
}

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) nocapture readonly, i32) local_unnamed_addr #3

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare float @air.convert.f.f32.u.i32(i32) local_unnamed_addr #1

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
!air.vertex = !{!14}
!air.function_constants = !{!26}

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
!14 = !{ptr @v, !15, !17}
!15 = !{!16}
!16 = !{!"air.position", !"air.arg_type_name", !"float4"}
!17 = !{!18, !19, !25}
!18 = !{i32 0, !"air.vertex_id", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!19 = !{i32 1, !"air.indirect_buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !20, !"air.arg_type_size", i32 24, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"Entry", !"air.arg_name", !"e"}
!20 = !{i32 0, i32 8, i32 0, !"uchar", !"data", !"air.indirect_argument", !21, i32 8, i32 4, i32 0, !"uint", !"offset", !"air.indirect_argument", !22, i32 12, i32 4, i32 0, !"uint", !"stride", !"air.indirect_argument", !23, i32 16, i32 4, i32 0, !"uint", !"format", !"air.indirect_argument", !24}
!21 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"data"}
!22 = !{i32 1, !"air.indirect_constant", !"air.location_index", i32 1, i32 1, !"air.arg_type_name", !"uint", !"air.arg_name", !"offset"}
!23 = !{i32 2, !"air.indirect_constant", !"air.location_index", i32 2, i32 1, !"air.arg_type_name", !"uint", !"air.arg_name", !"stride"}
!24 = !{i32 3, !"air.indirect_constant", !"air.location_index", i32 3, i32 1, !"air.arg_type_name", !"uint", !"air.arg_name", !"format"}
!25 = !{i32 2, !"air.visible_function_table", !"air.location_index", i32 1, i32 1, !"air.read", !"air.arg_type_name", !"visible_function_table", !"air.arg_name", !"fetch"}
!26 = !{ptr addrspace(2) @_Z12manual_given.MTL_FC_INIT_0_b, !"bool", !"manual_given", i32 0, i1 false}
!27 = !{!28, !28, i64 0}
!28 = !{!"bool", !29, i64 0}
!29 = !{!"omnipotent char", !30, i64 0}
!30 = !{!"Simple C++ TBAA"}
!31 = !{i8 0, i8 2}
!32 = !{!33, !35, i64 8}
!33 = !{!"_ZTS5Entry", !34, i64 0, !35, i64 8, !35, i64 12, !35, i64 16}
!34 = !{!"any pointer", !29, i64 0}
!35 = !{!"int", !29, i64 0}
!36 = !{!37}
!37 = distinct !{!37, !38, !"air-alias-scope-arg(1)"}
!38 = distinct !{!38, !"air-alias-scopes(v)"}
!39 = !{!40}
!40 = distinct !{!40, !38, !"air-alias-scope-arg(2)"}
!41 = !{!33, !35, i64 12}
!42 = !{!33, !34, i64 0}
!43 = !{!33, !35, i64 16}

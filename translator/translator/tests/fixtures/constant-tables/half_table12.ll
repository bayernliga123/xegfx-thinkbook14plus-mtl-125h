; ModuleID = 'nvmtl-air'
source_filename = "q12"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@llvm.global_ctors = appending global [0 x { i32, ptr, ptr }] zeroinitializer
@_ZL2TH = internal addrspace(2) constant [16 x <2 x half>] [<2 x half> <half 0xHBC00, half 0xHBE00>, <2 x half> <half 0xHB800, half 0xH0000>, <2 x half> <half 0xH0000, half 0xH3E00>, <2 x half> <half 0xH3800, half 0xHBE00>, <2 x half> <half 0xH3C00, half 0xH0000>, <2 x half> <half 0xHBC00, half 0xH3E00>, <2 x half> <half 0xHB800, half 0xHBE00>, <2 x half> zeroinitializer, <2 x half> <half 0xH3800, half 0xH3E00>, <2 x half> <half 0xH3C00, half 0xHBE00>, <2 x half> <half 0xHBC00, half 0xH0000>, <2 x half> <half 0xHB800, half 0xH3E00>, <2 x half> <half 0xH0000, half 0xHBE00>, <2 x half> <half 0xH3800, half 0xH0000>, <2 x half> <half 0xH3C00, half 0xH3E00>, <2 x half> <half 0xHBC00, half 0xHBE00>], align 4

; Function Attrs: convergent mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite)
define void @q12(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %add = add i32 %0, 25
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %1 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22, !alias.scope !32, !noalias !33
  %and = and i32 %1, 15
  %call = tail call fastcc i32 @_Z2hhPU11MTLconstantKDv2_Dhj(ptr addrspace(2) noundef @_ZL2TH, i32 noundef %and) #3
  store i32 %call, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !34, !noalias !35
  %add2 = add i32 %1, %0
  %and3 = and i32 %add2, 7
  %call4 = tail call fastcc i32 @_Z2hhPU11MTLconstantKDv2_Dhj(ptr addrspace(2) noundef getelementptr inbounds ([16 x <2 x half>], ptr addrspace(2) @_ZL2TH, i64 0, i64 8), i32 noundef %and3) #3
  %add6 = add i32 %add2, 1
  %and7 = and i32 %add6, 7
  %call8 = tail call fastcc i32 @_Z2hhPU11MTLconstantKDv2_Dhj(ptr addrspace(2) noundef getelementptr inbounds ([16 x <2 x half>], ptr addrspace(2) @_ZL2TH, i64 0, i64 4), i32 noundef %and7) #3
  %add9 = add i32 %call8, %call4
  %arrayidx10 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add9, ptr addrspace(1) %arrayidx10, align 4, !tbaa !22, !alias.scope !34, !noalias !35
  ret void
}

; Function Attrs: mustprogress nofree noinline nosync nounwind willreturn memory(argmem: read)
define internal fastcc i32 @_Z2hhPU11MTLconstantKDv2_Dhj(ptr addrspace(2) nocapture noundef readonly %p, i32 noundef %i) unnamed_addr #1 {
entry:
  %and = and i32 %i, 15
  %idxprom = zext i32 %and to i64
  %arrayidx = getelementptr inbounds <2 x half>, ptr addrspace(2) %p, i64 %idxprom
  %0 = load <2 x half>, ptr addrspace(2) %arrayidx, align 4, !tbaa !36
  %1 = extractelement <2 x half> %0, i64 0
  %conv = fpext half %1 to float
  %mul = fmul fast float %conv, 4.000000e+00
  %2 = extractelement <2 x half> %0, i64 1
  %conv1 = fpext half %2 to float
  %mul2 = fmul fast float %conv1, 2.000000e+00
  %add = fadd fast float %mul2, 1.000000e+02
  %add3 = fadd fast float %add, %mul
  %3 = tail call i32 @air.convert.u.i32.f.f32(float %add3) #4
  ret i32 %3
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i32 @air.convert.u.i32.f.f32(float) local_unnamed_addr #2

attributes #0 = { convergent mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline nosync nounwind willreturn memory(argmem: read) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { mustprogress nofree nosync nounwind willreturn memory(none) }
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
!14 = !{ptr @q12, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a", !"air.arg_unused"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s", !"air.arg_unused"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q12)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!30}
!33 = !{!31, !27}
!34 = !{!31}
!35 = !{!30, !27}
!36 = !{!24, !24, i64 0}

; ModuleID = 'nvmtl-air'
source_filename = "q14"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@llvm.global_ctors = appending global [0 x { i32, ptr, ptr }] zeroinitializer
@_ZL2TC = internal addrspace(2) constant [16 x <3 x i8>] [<3 x i8> <i8 -20, i8 15, i8 -8>, <3 x i8> <i8 -17, i8 13, i8 -4>, <3 x i8> <i8 -14, i8 11, i8 0>, <3 x i8> <i8 -11, i8 9, i8 4>, <3 x i8> <i8 -8, i8 7, i8 8>, <3 x i8> <i8 -5, i8 5, i8 -8>, <3 x i8> <i8 -2, i8 3, i8 -4>, <3 x i8> <i8 1, i8 1, i8 0>, <3 x i8> <i8 4, i8 -1, i8 4>, <3 x i8> <i8 7, i8 -3, i8 8>, <3 x i8> <i8 10, i8 -5, i8 -8>, <3 x i8> <i8 13, i8 -7, i8 -4>, <3 x i8> <i8 16, i8 -9, i8 0>, <3 x i8> <i8 19, i8 -11, i8 4>, <3 x i8> <i8 22, i8 -13, i8 8>, <3 x i8> <i8 25, i8 -15, i8 -8>], align 4

; Function Attrs: convergent mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: readwrite)
define void @q14(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %add = add i32 %0, 140
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %1 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !32, !alias.scope !33, !noalias !34
  %2 = and i8 %1, 15
  %and = zext i8 %2 to i32
  %mul = shl i32 %0, 1
  %add1 = add i32 %mul, 3
  %add2 = add i32 %add1, %and
  %and3 = and i32 %add2, 15
  %idxprom4 = zext i32 %and3 to i64
  %arrayidx5 = getelementptr inbounds [16 x <3 x i8>], ptr addrspace(2) @_ZL2TC, i64 0, i64 %idxprom4
  %call = tail call fastcc i32 @_Z2hcPU11MTLconstantKDv3_cj(ptr addrspace(2) noundef @_ZL2TC, i32 noundef %and) #2
  %and6 = and i32 %and, 7
  %call7 = tail call fastcc i32 @_Z2hcPU11MTLconstantKDv3_cj(ptr addrspace(2) noundef getelementptr inbounds ([16 x <3 x i8>], ptr addrspace(2) @_ZL2TC, i64 0, i64 8), i32 noundef %and6) #2
  %add8 = add i32 %call, 1000
  %add9 = add i32 %add8, %call7
  store i32 %add9, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  %3 = load <3 x i8>, ptr addrspace(2) %arrayidx5, align 4
  %4 = extractelement <3 x i8> %3, i64 0
  %conv11 = sext i8 %4 to i32
  %mul12 = shl nsw i32 %conv11, 1
  %5 = extractelement <3 x i8> %3, i64 1
  %conv13 = sext i8 %5 to i32
  %6 = extractelement <3 x i8> %3, i64 2
  %conv14 = sext i8 %6 to i32
  %sub = sub nsw i32 500, %conv13
  %add15 = add nsw i32 %sub, %conv14
  %add16 = add nsw i32 %add15, %mul12
  %arrayidx17 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add16, ptr addrspace(1) %arrayidx17, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  ret void
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: read)
define internal fastcc i32 @_Z2hcPU11MTLconstantKDv3_cj(ptr addrspace(2) nocapture noundef readonly %p, i32 noundef %i) unnamed_addr #1 {
entry:
  %and = and i32 %i, 15
  %idxprom = zext i32 %and to i64
  %arrayidx = getelementptr inbounds <3 x i8>, ptr addrspace(2) %p, i64 %idxprom
  %0 = load <3 x i8>, ptr addrspace(2) %arrayidx, align 4, !tbaa !32
  %1 = extractelement <3 x i8> %0, i64 0
  %conv = sext i8 %1 to i32
  %2 = extractelement <3 x i8> %0, i64 1
  %conv1 = sext i8 %2 to i32
  %mul = shl nsw i32 %conv1, 1
  %3 = extractelement <3 x i8> %0, i64 2
  %conv2 = sext i8 %3 to i32
  %add = sub nsw i32 %conv, %conv2
  %sub = add nsw i32 %add, %mul
  ret i32 %sub
}

attributes #0 = { convergent mustprogress nofree norecurse nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: read) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { nobuiltin "no-builtins" }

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
!14 = !{ptr @q14, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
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
!28 = distinct !{!28, !"air-alias-scopes(q14)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!24, !24, i64 0}
!33 = !{!30}
!34 = !{!31, !27}
!35 = !{!31}
!36 = !{!30, !27}

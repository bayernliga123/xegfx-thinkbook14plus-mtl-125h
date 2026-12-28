; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite)
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %c, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %d, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %a, i64 %idxprom
  %0 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !23, !alias.scope !27, !noalias !30
  %conv = zext i32 %0 to i64
  %shl = shl nuw i64 %conv, 32
  %arrayidx2 = getelementptr inbounds i32, ptr addrspace(2) %c, i64 %idxprom
  %1 = load i32, ptr addrspace(2) %arrayidx2, align 4, !tbaa !23, !alias.scope !35, !noalias !36
  %conv3 = zext i32 %1 to i64
  %or = or i64 %shl, %conv3
  %arrayidx5 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %2 = load i32, ptr addrspace(1) %arrayidx5, align 4, !tbaa !23, !alias.scope !37, !noalias !38
  %conv6 = zext i32 %2 to i64
  %shl7 = shl nuw i64 %conv6, 32
  %arrayidx9 = getelementptr inbounds i32, ptr addrspace(2) %d, i64 %idxprom
  %3 = load i32, ptr addrspace(2) %arrayidx9, align 4, !tbaa !23, !alias.scope !39, !noalias !40
  %conv10 = zext i32 %3 to i64
  %or11 = or i64 %shl7, %conv10
  %or12 = or i64 %conv6, 1
  %4 = and i32 %i, 63
  %shl.mask = zext i32 %4 to i64
  %shl13 = shl i64 %or, %shl.mask
  %mul = mul i32 %i, 7
  %idxprom14 = zext i32 %mul to i64
  %arrayidx15 = getelementptr inbounds i64, ptr addrspace(1) %o, i64 %idxprom14
  store i64 %shl13, ptr addrspace(1) %arrayidx15, align 8, !tbaa !41, !alias.scope !43, !noalias !44
  %shr17 = lshr i64 %or, %shl.mask
  %add = add i32 %mul, 1
  %idxprom19 = zext i32 %add to i64
  %arrayidx20 = getelementptr inbounds i64, ptr addrspace(1) %o, i64 %idxprom19
  store i64 %shr17, ptr addrspace(1) %arrayidx20, align 8, !tbaa !41, !alias.scope !43, !noalias !44
  %div = udiv i64 %or, %or12
  %add22 = add i32 %mul, 2
  %idxprom23 = zext i32 %add22 to i64
  %arrayidx24 = getelementptr inbounds i64, ptr addrspace(1) %o, i64 %idxprom23
  store i64 %div, ptr addrspace(1) %arrayidx24, align 8, !tbaa !41, !alias.scope !43, !noalias !44
  %5 = tail call i64 @air.popcount.i64(i64 %or) #2
  %add26 = add i32 %mul, 3
  %idxprom27 = zext i32 %add26 to i64
  %arrayidx28 = getelementptr inbounds i64, ptr addrspace(1) %o, i64 %idxprom27
  store i64 %5, ptr addrspace(1) %arrayidx28, align 8, !tbaa !41, !alias.scope !43, !noalias !44
  %or29 = or i64 %or, 1
  %6 = tail call i64 @air.clz.i64(i64 %or29, i1 false) #2
  %add32 = add i32 %mul, 4
  %idxprom33 = zext i32 %add32 to i64
  %arrayidx34 = getelementptr inbounds i64, ptr addrspace(1) %o, i64 %idxprom33
  store i64 %6, ptr addrspace(1) %arrayidx34, align 8, !tbaa !41, !alias.scope !43, !noalias !44
  %7 = tail call i64 @air.mul_hi.u.i64(i64 %or, i64 %or11) #2
  %add37 = add i32 %mul, 5
  %idxprom38 = zext i32 %add37 to i64
  %arrayidx39 = getelementptr inbounds i64, ptr addrspace(1) %o, i64 %idxprom38
  store i64 %7, ptr addrspace(1) %arrayidx39, align 8, !tbaa !41, !alias.scope !43, !noalias !44
  %8 = tail call i64 @air.add_sat.u.i64(i64 %or, i64 %or11) #2
  %add42 = add i32 %mul, 6
  %idxprom43 = zext i32 %add42 to i64
  %arrayidx44 = getelementptr inbounds i64, ptr addrspace(1) %o, i64 %idxprom43
  store i64 %8, ptr addrspace(1) %arrayidx44, align 8, !tbaa !41, !alias.scope !43, !noalias !44
  ret void
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i64 @air.add_sat.u.i64(i64, i64) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i64 @air.mul_hi.u.i64(i64, i64) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i64 @air.clz.i64(i64, i1) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i64 @air.popcount.i64(i64) local_unnamed_addr #1

attributes #0 = { mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #2 = { nounwind willreturn memory(none) }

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
!16 = !{!17, !18, !19, !20, !21, !22}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"ulong", !"air.arg_name", !"o"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"a"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!20 = !{i32 3, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"d"}
!22 = !{i32 5, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!23 = !{!24, !24, i64 0}
!24 = !{!"int", !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(1)"}
!29 = distinct !{!29, !"air-alias-scopes(k)"}
!30 = !{!31, !32, !33, !34}
!31 = distinct !{!31, !29, !"air-alias-scope-arg(0)"}
!32 = distinct !{!32, !29, !"air-alias-scope-arg(2)"}
!33 = distinct !{!33, !29, !"air-alias-scope-arg(3)"}
!34 = distinct !{!34, !29, !"air-alias-scope-arg(4)"}
!35 = !{!33}
!36 = !{!31, !28, !32, !34}
!37 = !{!32}
!38 = !{!31, !28, !33, !34}
!39 = !{!34}
!40 = !{!31, !28, !32, !33}
!41 = !{!42, !42, i64 0}
!42 = !{!"long", !25, i64 0}
!43 = !{!31}
!44 = !{!28, !32, !33, !34}

; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite)
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(2) nocapture noundef readnone "air-buffer-no-alias" %c, ptr addrspace(2) nocapture noundef readnone "air-buffer-no-alias" %d, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %a, i64 %idxprom
  %0 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !23, !alias.scope !27, !noalias !30
  %conv = trunc i32 %0 to i16
  %arrayidx2 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %1 = load i32, ptr addrspace(1) %arrayidx2, align 4, !tbaa !23, !alias.scope !33, !noalias !34
  %shr = lshr i32 %1, 16
  %conv3 = trunc i32 %shr to i16
  %rem = and i32 %i, 15
  %2 = lshr i32 %1, 24
  %conv6 = or i32 %2, 1
  %conv7 = and i32 %0, 65535
  %shl = shl i32 %0, %rem
  %conv8 = trunc i32 %shl to i16
  %mul = mul i32 %i, 7
  %idxprom9 = zext i32 %mul to i64
  %arrayidx10 = getelementptr inbounds i16, ptr addrspace(1) %o, i64 %idxprom9
  store i16 %conv8, ptr addrspace(1) %arrayidx10, align 2, !tbaa !35, !alias.scope !37, !noalias !38
  %shr12 = lshr i32 %conv7, %rem
  %conv13 = trunc i32 %shr12 to i16
  %add = add i32 %mul, 1
  %idxprom15 = zext i32 %add to i64
  %arrayidx16 = getelementptr inbounds i16, ptr addrspace(1) %o, i64 %idxprom15
  store i16 %conv13, ptr addrspace(1) %arrayidx16, align 2, !tbaa !35, !alias.scope !37, !noalias !38
  %div = udiv i32 %conv7, %conv6
  %conv19 = trunc i32 %div to i16
  %add21 = add i32 %mul, 2
  %idxprom22 = zext i32 %add21 to i64
  %arrayidx23 = getelementptr inbounds i16, ptr addrspace(1) %o, i64 %idxprom22
  store i16 %conv19, ptr addrspace(1) %arrayidx23, align 2, !tbaa !35, !alias.scope !37, !noalias !38
  %3 = tail call i16 @air.popcount.i16(i16 %conv) #2
  %add25 = add i32 %mul, 3
  %idxprom26 = zext i32 %add25 to i64
  %arrayidx27 = getelementptr inbounds i16, ptr addrspace(1) %o, i64 %idxprom26
  store i16 %3, ptr addrspace(1) %arrayidx27, align 2, !tbaa !35, !alias.scope !37, !noalias !38
  %conv30 = or i16 %conv, 1
  %4 = tail call i16 @air.clz.i16(i16 %conv30, i1 false) #2
  %add33 = add i32 %mul, 4
  %idxprom34 = zext i32 %add33 to i64
  %arrayidx35 = getelementptr inbounds i16, ptr addrspace(1) %o, i64 %idxprom34
  store i16 %4, ptr addrspace(1) %arrayidx35, align 2, !tbaa !35, !alias.scope !37, !noalias !38
  %5 = tail call i16 @air.mul_hi.u.i16(i16 %conv, i16 %conv3) #2
  %add38 = add i32 %mul, 5
  %idxprom39 = zext i32 %add38 to i64
  %arrayidx40 = getelementptr inbounds i16, ptr addrspace(1) %o, i64 %idxprom39
  store i16 %5, ptr addrspace(1) %arrayidx40, align 2, !tbaa !35, !alias.scope !37, !noalias !38
  %6 = tail call i16 @air.add_sat.u.i16(i16 %conv, i16 %conv3) #2
  %add43 = add i32 %mul, 6
  %idxprom44 = zext i32 %add43 to i64
  %arrayidx45 = getelementptr inbounds i16, ptr addrspace(1) %o, i64 %idxprom44
  store i16 %6, ptr addrspace(1) %arrayidx45, align 2, !tbaa !35, !alias.scope !37, !noalias !38
  ret void
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i16 @air.add_sat.u.i16(i16, i16) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i16 @air.mul_hi.u.i16(i16, i16) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i16 @air.clz.i16(i16, i1) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i16 @air.popcount.i16(i16) local_unnamed_addr #1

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
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 2, !"air.arg_type_align_size", i32 2, !"air.arg_type_name", !"ushort", !"air.arg_name", !"o"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"a"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!20 = !{i32 3, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c", !"air.arg_unused"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"d", !"air.arg_unused"}
!22 = !{i32 5, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!23 = !{!24, !24, i64 0}
!24 = !{!"int", !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(1)"}
!29 = distinct !{!29, !"air-alias-scopes(k)"}
!30 = !{!31, !32}
!31 = distinct !{!31, !29, !"air-alias-scope-arg(0)"}
!32 = distinct !{!32, !29, !"air-alias-scope-arg(2)"}
!33 = !{!32}
!34 = !{!31, !28}
!35 = !{!36, !36, i64 0}
!36 = !{!"short", !25, i64 0}
!37 = !{!31}
!38 = !{!28, !32}

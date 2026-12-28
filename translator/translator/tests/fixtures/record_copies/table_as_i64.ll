; ModuleID = 'nvmtl-air'
source_filename = "q02"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.S2 = type { <2 x i8>, i16, float }

@_ZL3kS2 = internal unnamed_addr addrspace(2) constant [4 x %struct.S2] [%struct.S2 { <2 x i8> <i8 -128, i8 127>, i16 -32768, float 5.000000e-01 }, %struct.S2 { <2 x i8> <i8 -1, i8 0>, i16 32767, float -1.500000e+00 }, %struct.S2 { <2 x i8> <i8 42, i8 -42>, i16 12345, float 2.750000e+00 }, %struct.S2 { <2 x i8> <i8 100, i8 -100>, i16 -12345, float -9.925000e+01 }], align 4

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite)
define void @q02(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %mul = mul i32 %0, 37
  %mul1 = mul i32 %0, 7
  %idxprom = zext i32 %0 to i64
  %1 = getelementptr inbounds [4 x %struct.S2], ptr addrspace(2) @_ZL3kS2, i64 0, i64 %idxprom, i32 0, i64 0
  %2 = bitcast ptr addrspace(2) %1 to ptr addrspace(2)
  %3 = load i64, ptr addrspace(2) %2, align 4
  %4 = bitcast ptr addrspace(1) %s to ptr addrspace(1)
  store i64 %3, ptr addrspace(1) %4, align 4, !alias.scope !34, !noalias !35
  %add.ptr = getelementptr inbounds i8, ptr addrspace(1) %s, i64 64
  %5 = bitcast ptr addrspace(1) %add.ptr to ptr addrspace(1)
  store i64 %3, ptr addrspace(1) %5, align 4, !alias.scope !34, !noalias !35
  %6 = trunc i64 %3 to i16
  %7 = bitcast i16 %6 to <2 x i8>
  %8 = trunc i64 %3 to i32
  %9 = lshr i64 %3, 32
  %10 = trunc i64 %9 to i32
  %11 = extractelement <2 x i8> %7, i64 0
  %conv = sext i8 %11 to i32
  %add6 = add nsw i32 %conv, 128
  %12 = mul nsw i32 %conv, 33
  %mul8 = add nsw i32 %12, 985349127
  %13 = extractelement <2 x i8> %7, i64 1
  %conv10 = sext i8 %13 to i32
  %add11 = add nsw i32 %conv10, 128
  %add12 = add nuw nsw i32 %mul8, %add11
  %mul13 = mul i32 %add12, 33
  %conv14 = ashr i32 %8, 16
  %add15 = add nsw i32 %conv14, 32768
  %add16 = add nuw nsw i32 %mul13, %add15
  %mul17 = mul i32 %add16, 33
  %add19 = add i32 %mul1, 5
  %and20 = and i32 %add19, 63
  %idxprom21 = zext i32 %and20 to i64
  %arrayidx22 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom21
  %14 = load i32, ptr addrspace(1) %arrayidx22, align 4, !tbaa !22, !alias.scope !36, !noalias !37
  %add18 = add i32 %14, %10
  %add23 = add i32 %add18, %mul17
  %xor = xor i32 %add6, -709376581
  %mul27 = mul i32 %xor, 16777619
  %or30 = tail call i32 @llvm.fshl.i32(i32 %mul27, i32 %mul27, i32 5)
  %xor34 = xor i32 %or30, %add11
  %mul35 = mul i32 %xor34, 16777619
  %or38 = tail call i32 @llvm.fshl.i32(i32 %mul35, i32 %mul35, i32 5)
  %xor42 = xor i32 %or38, %add15
  %mul43 = mul i32 %xor42, 16777619
  %or46 = tail call i32 @llvm.fshl.i32(i32 %mul43, i32 %mul43, i32 5)
  %xor49 = xor i32 %or46, %10
  %mul50 = mul i32 %xor49, 16777619
  %add51 = add i32 %mul, 46
  %and52 = and i32 %add51, 255
  %idxprom53 = zext i32 %and52 to i64
  %arrayidx54 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom53
  %15 = load i8, ptr addrspace(1) %arrayidx54, align 1, !tbaa !38, !alias.scope !39, !noalias !40
  %conv55 = zext i8 %15 to i32
  %mul56 = mul nuw nsw i32 %conv55, 257
  %add57 = add nuw nsw i32 %mul56, 2
  %xor58 = xor i32 %mul50, %add57
  store i32 %add23, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !41, !noalias !42
  %arrayidx60 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %xor58, ptr addrspace(1) %arrayidx60, align 4, !tbaa !22, !alias.scope !41, !noalias !42
  ret void
}

; Function Attrs: nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare i32 @llvm.fshl.i32(i32, i32, i32) #1

attributes #0 = { mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { nocallback nofree nosync nounwind speculatable willreturn memory(none) }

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
!14 = !{ptr @q02, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q02)"}
!29 = !{!30, !31, !32, !33}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(1)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(2)"}
!33 = distinct !{!33, !28, !"air-alias-scope-arg(4)"}
!34 = !{!33}
!35 = !{!30, !31, !32, !27}
!36 = !{!31}
!37 = !{!30, !32, !27, !33}
!38 = !{!24, !24, i64 0}
!39 = !{!30}
!40 = !{!31, !32, !27, !33}
!41 = !{!32}
!42 = !{!30, !31, !27, !33}

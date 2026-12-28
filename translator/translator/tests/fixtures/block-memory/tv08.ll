; ModuleID = 'nvmtl-air'
source_filename = "q08"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.Pair = type { i32, i32 }

@_ZZ3q08PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg = internal unnamed_addr addrspace(3) global [2 x %struct.Pair] zeroinitializer, align 8

; Function Attrs: mustprogress nofree norecurse nosync nounwind willreturn
define void @q08(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %add = add i32 %0, 10
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %1 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22, !alias.scope !33, !noalias !34
  store i32 %1, ptr addrspace(3) @_ZZ3q08PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, align 8, !tbaa !35
  %arrayidx3 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %2 = load i8, ptr addrspace(1) %arrayidx3, align 1, !tbaa !37, !alias.scope !38, !noalias !39
  %conv = zext i8 %2 to i32
  store i32 %conv, ptr addrspace(3) getelementptr inbounds ([2 x %struct.Pair], ptr addrspace(3) @_ZZ3q08PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 0, i32 1), align 4, !tbaa !40
  %add4 = add i32 %0, 20
  %idxprom5 = zext i32 %add4 to i64
  %arrayidx6 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom5
  %3 = load i32, ptr addrspace(1) %arrayidx6, align 4, !tbaa !22, !alias.scope !33, !noalias !34
  store i32 %3, ptr addrspace(3) getelementptr inbounds ([2 x %struct.Pair], ptr addrspace(3) @_ZZ3q08PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 1, i32 0), align 8, !tbaa !35
  %arrayidx9 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom5
  %4 = load i8, ptr addrspace(1) %arrayidx9, align 1, !tbaa !37, !alias.scope !38, !noalias !39
  %conv10 = zext i8 %4 to i32
  store i32 %conv10, ptr addrspace(3) getelementptr inbounds ([2 x %struct.Pair], ptr addrspace(3) @_ZZ3q08PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 1, i32 1), align 4, !tbaa !40
  %5 = load i64, ptr addrspace(3) @_ZZ3q08PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, align 8
  %6 = load i64, ptr addrspace(3) getelementptr inbounds ([2 x %struct.Pair], ptr addrspace(3) @_ZZ3q08PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 1), align 8
  store i64 %6, ptr addrspace(3) @_ZZ3q08PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, align 8
  store i64 %5, ptr addrspace(3) getelementptr inbounds ([2 x %struct.Pair], ptr addrspace(3) @_ZZ3q08PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 1), align 8
  %7 = trunc i64 %6 to i32
  %8 = lshr i64 %6, 32
  %9 = trunc i64 %8 to i32
  %add11 = add i32 %9, %7
  store i32 %add11, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !41, !noalias !42
  %10 = trunc i64 %5 to i32
  %11 = lshr i64 %5, 32
  %12 = trunc i64 %11 to i32
  %add13 = add i32 %12, %10
  %arrayidx14 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add13, ptr addrspace(1) %arrayidx14, align 4, !tbaa !22, !alias.scope !41, !noalias !42
  ret void
}

attributes #0 = { mustprogress nofree norecurse nosync nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }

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
!14 = !{ptr @q08, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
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
!28 = distinct !{!28, !"air-alias-scopes(q08)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(1)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(2)"}
!33 = !{!31}
!34 = !{!30, !32, !27}
!35 = !{!36, !23, i64 0}
!36 = !{!"_ZTS4Pair", !23, i64 0, !23, i64 4}
!37 = !{!24, !24, i64 0}
!38 = !{!30}
!39 = !{!31, !32, !27}
!40 = !{!36, !23, i64 4}
!41 = !{!32}
!42 = !{!30, !31, !27}

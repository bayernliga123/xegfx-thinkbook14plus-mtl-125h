; ModuleID = 'nvmtl-air'
source_filename = "q15"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZL2CC = internal addrspace(2) constant [11 x i8] c"\EF\F1\FB\05\0D\17%5COY", align 1
@_ZL2CA = internal addrspace(2) constant [14 x i8] c"\03\11\1D+;GSam\7F\8B\97\A3\B3", align 1
@_ZL2CB = internal addrspace(2) constant [8 x i8] c"\BF\C5\C7\D3\DF\E3\E5\E9", align 1

; Function Attrs: mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite)
define void @q15(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  switch i32 %0, label %if.end8 [
    i32 2, label %if.then5
    i32 1, label %if.then2
  ]

if.then2:                                         ; preds = %entry
  br label %if.end8

if.then5:                                         ; preds = %entry
  br label %if.end8

if.end8:                                          ; preds = %if.then5, %if.then2, %entry
  %n.0 = phi i32 [ 11, %if.then2 ], [ 14, %if.then5 ], [ 8, %entry ]
  %p.0 = phi ptr addrspace(2) [ @_ZL2CC, %if.then2 ], [ @_ZL2CA, %if.then5 ], [ @_ZL2CB, %entry ]
  %idx.ext = zext i32 %n.0 to i64
  %add.ptr = getelementptr inbounds i8, ptr addrspace(2) %p.0, i64 %idx.ext
  br label %while.body

while.body:                                       ; preds = %while.body, %if.end8
  %p.132 = phi ptr addrspace(2) [ %incdec.ptr, %while.body ], [ %p.0, %if.end8 ]
  %y.031 = phi i32 [ %add10, %while.body ], [ 0, %if.end8 ]
  %x.030 = phi i32 [ %add, %while.body ], [ 0, %if.end8 ]
  %incdec.ptr = getelementptr inbounds i8, ptr addrspace(2) %p.132, i64 1
  %1 = load i8, ptr addrspace(2) %p.132, align 1, !tbaa !32
  %conv = zext i8 %1 to i32
  %mul = mul i32 %x.030, 31
  %add = add i32 %mul, %conv
  %add10 = add i32 %y.031, %conv
  %cmp9.not = icmp eq ptr addrspace(2) %incdec.ptr, %add.ptr
  br i1 %cmp9.not, label %while.end, label %while.body, !llvm.loop !33

while.end:                                        ; preds = %while.body
  store i32 %add, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  %add11 = add i32 %0, 30
  %idxprom = zext i32 %add11 to i64
  %arrayidx12 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %2 = load i32, ptr addrspace(1) %arrayidx12, align 4, !tbaa !22, !alias.scope !37, !noalias !38
  %xor = xor i32 %2, %add10
  %arrayidx13 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %xor, ptr addrspace(1) %arrayidx13, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  ret void
}

attributes #0 = { mustprogress nofree norecurse nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }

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
!14 = !{ptr @q15, !15, !16}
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
!28 = distinct !{!28, !"air-alias-scopes(q15)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!24, !24, i64 0}
!33 = distinct !{!33, !34}
!34 = !{!"llvm.loop.mustprogress"}
!35 = !{!31}
!36 = !{!30, !27}
!37 = !{!30}
!38 = !{!31, !27}

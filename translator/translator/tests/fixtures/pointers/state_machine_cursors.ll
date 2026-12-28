; ModuleID = 'nvmtl-air'
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree norecurse nosync nounwind
define void @q08(ptr addrspace(1) noundef "air-buffer-no-alias" %a, ptr addrspace(1) noundef "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4
  %mul = mul i32 %0, 5
  %idx.ext = zext i32 %mul to i64
  %add.ptr.add = add nuw nsw i64 %idx.ext, 40
  %add.ptr2 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 160
  %add.ptr3 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 15
  %add64 = add i32 %0, 29
  br label %for.body

for.body:                                         ; preds = %for.inc, %entry
  %i.0170 = phi i32 [ 0, %entry ], [ %inc, %for.inc ]
  %state.0169 = phi i32 [ 0, %entry ], [ %state.1, %for.inc ]
  %acc2.0168 = phi i32 [ 0, %entry ], [ %acc2.1, %for.inc ]
  %acc.0167 = phi i32 [ 0, %entry ], [ %acc.1, %for.inc ]
  %r.0166 = phi ptr addrspace(1) [ %add.ptr3, %entry ], [ %r.1, %for.inc ]
  %q.0165 = phi ptr addrspace(1) [ %add.ptr2, %entry ], [ %q.1, %for.inc ]
  %p.0.idx164 = phi i64 [ %add.ptr.add, %entry ], [ %p.1.idx, %for.inc ]
  %p.0.ptr172 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %p.0.idx164
  switch i32 %state.0169, label %for.inc [
    i32 0, label %sw.bb
    i32 1, label %sw.bb12
    i32 2, label %sw.bb16
    i32 3, label %sw.bb19
    i32 4, label %sw.bb29
    i32 5, label %sw.bb32
    i32 6, label %sw.bb38
  ]

sw.bb:                                            ; preds = %for.body
  %1 = load i8, ptr addrspace(1) %p.0.ptr172, align 1
  %conv = zext i8 %1 to i32
  %add = add i32 %acc.0167, %conv
  %and = and i32 %conv, 3
  %add6 = add nuw nsw i32 %and, 1
  %2 = zext i32 %add6 to i64
  %p.0.add = add nsw i64 %p.0.idx164, %2
  %3 = load i8, ptr addrspace(1) %q.0165, align 1
  %4 = and i8 %3, 1
  %narrow = add nuw nsw i8 %4, 1
  %add11 = zext i8 %narrow to i32
  br label %for.inc

sw.bb12:                                          ; preds = %for.body
  %add.ptr13 = getelementptr inbounds i8, ptr addrspace(1) %q.0165, i64 -2
  %5 = load i8, ptr addrspace(1) %add.ptr13, align 1
  %conv14 = zext i8 %5 to i32
  %add15 = add i32 %acc.0167, %conv14
  br label %for.inc

sw.bb16:                                          ; preds = %for.body
  %add.ptr17 = getelementptr inbounds i32, ptr addrspace(1) %r.0166, i64 2
  %6 = load i32, ptr addrspace(1) %add.ptr17, align 4
  %div = udiv i32 %6, 100
  %add18 = add i32 %div, %acc.0167
  br label %for.inc

sw.bb19:                                          ; preds = %for.body
  %7 = load i8, ptr addrspace(1) %p.0.ptr172, align 1
  %cmp22.not = icmp sgt i8 %7, -1
  br i1 %cmp22.not, label %if.else, label %if.then

if.then:                                          ; preds = %sw.bb19
  %p.0.add154 = add nsw i64 %p.0.idx164, 5
  %add.ptr23.ptr = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %p.0.add154
  %8 = load i8, ptr addrspace(1) %add.ptr23.ptr, align 1
  %conv24 = zext i8 %8 to i32
  %add25 = add i32 %acc2.0168, %conv24
  br label %for.inc

if.else:                                          ; preds = %sw.bb19
  %add.ptr26 = getelementptr inbounds i8, ptr addrspace(1) %q.0165, i64 -5
  %9 = load i8, ptr addrspace(1) %add.ptr26, align 1
  %conv27 = zext i8 %9 to i32
  %add28 = add i32 %acc2.0168, %conv27
  br label %for.inc

sw.bb29:                                          ; preds = %for.body
  %add.ptr30 = getelementptr inbounds i32, ptr addrspace(1) %r.0166, i64 -1
  %10 = load i32, ptr addrspace(1) %add.ptr30, align 4
  %rem = urem i32 %10, 77
  %add31 = add i32 %rem, %acc2.0168
  br label %for.inc

sw.bb32:                                          ; preds = %for.body
  %p.0.add155 = add nsw i64 %p.0.idx164, 2
  %add.ptr33.ptr = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %p.0.add155
  %add.ptr34 = getelementptr inbounds i8, ptr addrspace(1) %q.0165, i64 2
  %11 = load i8, ptr addrspace(1) %add.ptr33.ptr, align 1
  %12 = load i8, ptr addrspace(1) %add.ptr34, align 1
  %xor156 = xor i8 %12, %11
  %xor = zext i8 %xor156 to i32
  %add37 = add i32 %acc2.0168, %xor
  br label %for.inc

sw.bb38:                                          ; preds = %for.body
  %cmp40.not = icmp slt i64 %p.0.idx164, 110
  br i1 %cmp40.not, label %if.end59, label %if.then41

if.then41:                                        ; preds = %sw.bb38
  %sub.ptr.rhs.cast = ptrtoint ptr addrspace(1) %a to i64
  %conv42 = trunc i64 %p.0.idx164 to i32
  %mul43 = mul i32 %conv42, 1000
  %add44 = add i32 %mul43, %acc.0167
  %sub.ptr.lhs.cast45 = ptrtoint ptr addrspace(1) %q.0165 to i64
  %sub.ptr.sub47 = sub i64 %sub.ptr.lhs.cast45, %sub.ptr.rhs.cast
  %conv48 = trunc i64 %sub.ptr.sub47 to i32
  %add49 = add i32 %add44, %conv48
  store i32 %add49, ptr addrspace(1) %o, align 4
  %sub.ptr.lhs.cast51 = ptrtoint ptr addrspace(1) %r.0166 to i64
  %sub.ptr.rhs.cast52 = ptrtoint ptr addrspace(1) %b to i64
  %sub.ptr.sub53 = sub i64 %sub.ptr.lhs.cast51, %sub.ptr.rhs.cast52
  %13 = lshr exact i64 %sub.ptr.sub53, 2
  %conv54 = trunc i64 %13 to i32
  %mul55 = mul i32 %conv54, 100
  %add50 = add nuw nsw i32 %i.0170, 400000
  %add56 = add i32 %add50, %acc2.0168
  %add57 = add i32 %add56, %mul55
  %arrayidx58 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add57, ptr addrspace(1) %arrayidx58, align 4
  br label %cleanup

if.end59:                                         ; preds = %sw.bb38
  %arrayidx60 = getelementptr inbounds i8, ptr addrspace(1) %q.0165, i64 -3
  %14 = load i8, ptr addrspace(1) %arrayidx60, align 1
  %conv61 = zext i8 %14 to i32
  %add62 = add i32 %acc.0167, %conv61
  %cmp65 = icmp eq i32 %i.0170, %add64
  %. = select i1 %cmp65, i32 99, i32 0
  br label %for.inc

for.inc:                                          ; preds = %if.end59, %sw.bb32, %sw.bb29, %if.else, %if.then, %sw.bb16, %sw.bb12, %sw.bb, %for.body
  %p.1.idx = phi i64 [ %p.0.add155, %sw.bb32 ], [ %p.0.idx164, %sw.bb29 ], [ %p.0.add154, %if.then ], [ %p.0.idx164, %if.else ], [ %p.0.idx164, %sw.bb16 ], [ %p.0.idx164, %sw.bb12 ], [ %p.0.add, %sw.bb ], [ %p.0.idx164, %if.end59 ], [ %p.0.idx164, %for.body ]
  %q.1 = phi ptr addrspace(1) [ %add.ptr34, %sw.bb32 ], [ %q.0165, %sw.bb29 ], [ %q.0165, %if.then ], [ %add.ptr26, %if.else ], [ %q.0165, %sw.bb16 ], [ %add.ptr13, %sw.bb12 ], [ %q.0165, %sw.bb ], [ %arrayidx60, %if.end59 ], [ %q.0165, %for.body ]
  %r.1 = phi ptr addrspace(1) [ %r.0166, %sw.bb32 ], [ %add.ptr30, %sw.bb29 ], [ %r.0166, %if.then ], [ %r.0166, %if.else ], [ %add.ptr17, %sw.bb16 ], [ %r.0166, %sw.bb12 ], [ %r.0166, %sw.bb ], [ %r.0166, %if.end59 ], [ %r.0166, %for.body ]
  %acc.1 = phi i32 [ %acc.0167, %sw.bb32 ], [ %acc.0167, %sw.bb29 ], [ %acc.0167, %if.then ], [ %acc.0167, %if.else ], [ %add18, %sw.bb16 ], [ %add15, %sw.bb12 ], [ %add, %sw.bb ], [ %add62, %if.end59 ], [ %acc.0167, %for.body ]
  %acc2.1 = phi i32 [ %add37, %sw.bb32 ], [ %add31, %sw.bb29 ], [ %add25, %if.then ], [ %add28, %if.else ], [ %acc2.0168, %sw.bb16 ], [ %acc2.0168, %sw.bb12 ], [ %acc2.0168, %sw.bb ], [ %acc2.0168, %if.end59 ], [ %acc2.0168, %for.body ]
  %state.1 = phi i32 [ 6, %sw.bb32 ], [ 6, %sw.bb29 ], [ 4, %if.then ], [ 5, %if.else ], [ 3, %sw.bb16 ], [ 3, %sw.bb12 ], [ %add11, %sw.bb ], [ %., %if.end59 ], [ 99, %for.body ]
  %inc = add nuw nsw i32 %i.0170, 1
  %cmp = icmp ult i32 %i.0170, 35
  %cmp4 = icmp ne i32 %state.1, 99
  %15 = select i1 %cmp, i1 %cmp4, i1 false
  br i1 %15, label %for.body, label %for.end

for.end:                                          ; preds = %for.inc
  %sub.ptr.rhs.cast69 = ptrtoint ptr addrspace(1) %a to i64
  %conv71 = trunc i64 %p.1.idx to i32
  %mul72 = mul i32 %conv71, 1000
  %add73 = add i32 %acc.1, %mul72
  %sub.ptr.lhs.cast74 = ptrtoint ptr addrspace(1) %q.1 to i64
  %sub.ptr.sub76 = sub i64 %sub.ptr.lhs.cast74, %sub.ptr.rhs.cast69
  %conv77 = trunc i64 %sub.ptr.sub76 to i32
  %add78 = add i32 %add73, %conv77
  store i32 %add78, ptr addrspace(1) %o, align 4
  %sub.ptr.lhs.cast80 = ptrtoint ptr addrspace(1) %r.1 to i64
  %sub.ptr.rhs.cast81 = ptrtoint ptr addrspace(1) %b to i64
  %sub.ptr.sub82 = sub i64 %sub.ptr.lhs.cast80, %sub.ptr.rhs.cast81
  %16 = lshr exact i64 %sub.ptr.sub82, 2
  %conv84 = trunc i64 %16 to i32
  %mul85 = mul i32 %conv84, 10000
  %add86 = add i32 %inc, %acc2.1
  %add87 = add i32 %add86, %mul85
  %arrayidx88 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add87, ptr addrspace(1) %arrayidx88, align 4
  br label %cleanup

cleanup:                                          ; preds = %for.end, %if.then41
  ret void
}

attributes #0 = { mustprogress nofree norecurse nosync nounwind "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }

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

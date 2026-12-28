; ModuleID = 'nvmtl-air'
source_filename = "k310"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.pad_uchar = type { <4 x i32>, [64 x i8] }

; Function Attrs: mustprogress nofree nosync nounwind
define void @k310(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %x = alloca %struct.pad_uchar, align 16
  %0 = bitcast ptr %x to ptr
  call void @llvm.lifetime.start.p0(i64 80, ptr nonnull %0) #2
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !21, !alias.scope !25, !noalias !28
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %arrayidx6 = getelementptr inbounds %struct.pad_uchar, ptr %x, i64 0, i32 1, i64 0
  %2 = bitcast ptr %arrayidx6 to ptr
  br label %for.body11

for.body:                                         ; preds = %for.body, %entry
  %k.043 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add = add i32 %k.043, %1
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %3 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !31, !alias.scope !32, !noalias !33
  %4 = trunc i32 %k.043 to i8
  %5 = mul nuw i8 %4, 3
  %conv2 = add i8 %5, %3
  %idxprom3 = zext i32 %k.043 to i64
  %arrayidx4 = getelementptr inbounds %struct.pad_uchar, ptr %x, i64 0, i32 1, i64 %idxprom3
  store i8 %conv2, ptr %arrayidx4, align 1, !tbaa !31
  %inc = add nuw nsw i32 %k.043, 1
  %exitcond.not = icmp eq i32 %inc, 64
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !34

for.cond.cleanup10:                               ; preds = %for.body11
  store i32 %add24, ptr addrspace(1) %o, align 4, !tbaa !21, !alias.scope !36, !noalias !37
  call void @llvm.lifetime.end.p0(i64 80, ptr nonnull %0) #2
  ret void

for.body11:                                       ; preds = %for.body11, %for.cond.cleanup
  %k7.046 = phi i32 [ 0, %for.cond.cleanup ], [ %inc26, %for.body11 ]
  %h.045 = phi i32 [ 0, %for.cond.cleanup ], [ %add24, %for.body11 ]
  %p.044 = phi ptr [ %2, %for.cond.cleanup ], [ %incdec.ptr, %for.body11 ]
  %incdec.ptr = getelementptr inbounds <4 x i8>, ptr %p.044, i64 1
  %6 = load <4 x i8>, ptr %p.044, align 4, !tbaa !31
  %mul13 = mul i32 %h.045, 31
  %7 = extractelement <4 x i8> %6, i64 0
  %conv14 = zext i8 %7 to i32
  %8 = extractelement <4 x i8> %6, i64 1
  %conv15 = zext i8 %8 to i32
  %mul16 = mul nuw nsw i32 %conv15, 3
  %9 = extractelement <4 x i8> %6, i64 2
  %conv18 = zext i8 %9 to i32
  %mul19 = mul nuw nsw i32 %conv18, 5
  %10 = extractelement <4 x i8> %6, i64 3
  %conv21 = zext i8 %10 to i32
  %mul22 = mul nuw nsw i32 %conv21, 7
  %add17 = add i32 %mul13, %conv14
  %add20 = add i32 %add17, %mul16
  %add23 = add i32 %add20, %mul19
  %add24 = add i32 %add23, %mul22
  %inc26 = add nuw nsw i32 %k7.046, 1
  %exitcond47.not = icmp eq i32 %inc26, 16
  br i1 %exitcond47.not, label %for.cond.cleanup10, label %for.body11, !llvm.loop !38
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #1

attributes #0 = { mustprogress nofree nosync nounwind "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #2 = { nounwind }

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
!14 = !{ptr @k310, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{!22, !22, i64 0}
!22 = !{!"int", !23, i64 0}
!23 = !{!"omnipotent char", !24, i64 0}
!24 = !{!"Simple C++ TBAA"}
!25 = !{!26}
!26 = distinct !{!26, !27, !"air-alias-scope-arg(3)"}
!27 = distinct !{!27, !"air-alias-scopes(k310)"}
!28 = !{!29, !30}
!29 = distinct !{!29, !27, !"air-alias-scope-arg(0)"}
!30 = distinct !{!30, !27, !"air-alias-scope-arg(2)"}
!31 = !{!23, !23, i64 0}
!32 = !{!29}
!33 = !{!30, !26}
!34 = distinct !{!34, !35}
!35 = !{!"llvm.loop.mustprogress"}
!36 = !{!30}
!37 = !{!29, !26}
!38 = distinct !{!38, !35}

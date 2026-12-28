; ModuleID = 'nvmtl-air'
source_filename = "k272"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.one_uchar = type { [64 x i8] }

; Function Attrs: mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @k272(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %x = alloca %struct.one_uchar, align 1
  %0 = getelementptr inbounds %struct.one_uchar, ptr %x, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 64, ptr nonnull %0) #2
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !21, !alias.scope !25, !noalias !28
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %rem = urem i32 %1, 14
  %mul6 = shl nuw nsw i32 %rem, 2
  %idx.ext = zext i32 %mul6 to i64
  %add.ptr = getelementptr inbounds %struct.one_uchar, ptr %x, i64 0, i32 0, i64 %idx.ext
  %2 = bitcast ptr %add.ptr to ptr
  %and = and i32 %1, 1
  %idxprom8 = zext i32 %and to i64
  %arrayidx9 = getelementptr inbounds <4 x i8>, ptr %2, i64 %idxprom8
  %3 = load <4 x i8>, ptr %arrayidx9, align 4, !tbaa !31
  %4 = extractelement <4 x i8> %3, i64 0
  %conv10 = zext i8 %4 to i32
  %5 = extractelement <4 x i8> %3, i64 1
  %conv11 = zext i8 %5 to i32
  %mul12 = mul nuw nsw i32 %conv11, 3
  %add13 = add nuw nsw i32 %mul12, %conv10
  %6 = extractelement <4 x i8> %3, i64 2
  %conv14 = zext i8 %6 to i32
  %mul15 = mul nuw nsw i32 %conv14, 5
  %add16 = add nuw nsw i32 %add13, %mul15
  %7 = extractelement <4 x i8> %3, i64 3
  %conv17 = zext i8 %7 to i32
  %mul18 = mul nuw nsw i32 %conv17, 7
  %add19 = add nuw nsw i32 %add16, %mul18
  store i32 %add19, ptr addrspace(1) %o, align 4, !tbaa !21, !alias.scope !32, !noalias !33
  call void @llvm.lifetime.end.p0(i64 64, ptr nonnull %0) #2
  ret void

for.body:                                         ; preds = %for.body, %entry
  %k.033 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add = add i32 %k.033, %1
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %8 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !31, !alias.scope !34, !noalias !35
  %9 = trunc i32 %k.033 to i8
  %10 = mul nuw i8 %9, 3
  %conv2 = add i8 %10, %8
  %idxprom3 = zext i32 %k.033 to i64
  %arrayidx4 = getelementptr inbounds %struct.one_uchar, ptr %x, i64 0, i32 0, i64 %idxprom3
  store i8 %conv2, ptr %arrayidx4, align 1, !tbaa !31
  %inc = add nuw nsw i32 %k.033, 1
  %exitcond.not = icmp eq i32 %inc, 64
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !36
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #1

attributes #0 = { mustprogress nofree nosync nounwind memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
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
!14 = !{ptr @k272, !15, !16}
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
!27 = distinct !{!27, !"air-alias-scopes(k272)"}
!28 = !{!29, !30}
!29 = distinct !{!29, !27, !"air-alias-scope-arg(0)"}
!30 = distinct !{!30, !27, !"air-alias-scope-arg(2)"}
!31 = !{!23, !23, i64 0}
!32 = !{!30}
!33 = !{!29, !26}
!34 = !{!29}
!35 = !{!30, !26}
!36 = distinct !{!36, !37}
!37 = !{!"llvm.loop.mustprogress"}

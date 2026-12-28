; ModuleID = 'nvmtl-air'
source_filename = "k279"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.one_uchar = type { [64 x i8] }

; Function Attrs: mustprogress nofree nosync nounwind memory(argmem: readwrite)
define void @k279(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %x = alloca %struct.one_uchar, align 1
  %0 = getelementptr inbounds %struct.one_uchar, ptr %x, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 64, ptr nonnull %0) #2
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !21, !alias.scope !25, !noalias !28
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %2 = bitcast ptr %x to ptr
  %add7 = shl i32 %1, 2
  %mul8 = add i32 %add7, 4
  %idx.ext = zext i32 %mul8 to i64
  %add.ptr = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idx.ext
  %3 = bitcast ptr addrspace(1) %add.ptr to ptr addrspace(1)
  %4 = load <4 x i32>, ptr addrspace(1) %3, align 16, !tbaa !32, !alias.scope !33, !noalias !34
  %mul9 = mul i32 %1, 3
  %rem = and i32 %mul9, 3
  %idxprom10 = zext i32 %rem to i64
  %arrayidx11 = getelementptr inbounds <4 x i32>, ptr %2, i64 %idxprom10
  store <4 x i32> %4, ptr %arrayidx11, align 16, !tbaa !32
  br label %for.body16

for.body:                                         ; preds = %for.body, %entry
  %k.041 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add = add i32 %k.041, %1
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %5 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !32, !alias.scope !35, !noalias !36
  %6 = trunc i32 %k.041 to i8
  %7 = mul nuw i8 %6, 3
  %conv2 = add i8 %7, %5
  %idxprom3 = zext i32 %k.041 to i64
  %arrayidx4 = getelementptr inbounds %struct.one_uchar, ptr %x, i64 0, i32 0, i64 %idxprom3
  store i8 %conv2, ptr %arrayidx4, align 1, !tbaa !32
  %inc = add nuw nsw i32 %k.041, 1
  %exitcond.not = icmp eq i32 %inc, 64
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !37

for.cond.cleanup15:                               ; preds = %for.body16
  store i32 %add22, ptr addrspace(1) %o, align 4, !tbaa !21, !alias.scope !39, !noalias !40
  call void @llvm.lifetime.end.p0(i64 64, ptr nonnull %0) #2
  ret void

for.body16:                                       ; preds = %for.body16, %for.cond.cleanup
  %k12.043 = phi i32 [ 0, %for.cond.cleanup ], [ %inc24, %for.body16 ]
  %h.042 = phi i32 [ 0, %for.cond.cleanup ], [ %add22, %for.body16 ]
  %mul17 = mul i32 %h.042, 31
  %idxprom19 = zext i32 %k12.043 to i64
  %arrayidx20 = getelementptr inbounds %struct.one_uchar, ptr %x, i64 0, i32 0, i64 %idxprom19
  %8 = load i8, ptr %arrayidx20, align 1, !tbaa !32
  %conv21 = zext i8 %8 to i32
  %add22 = add i32 %mul17, %conv21
  %inc24 = add nuw nsw i32 %k12.043, 1
  %exitcond44.not = icmp eq i32 %inc24, 64
  br i1 %exitcond44.not, label %for.cond.cleanup15, label %for.body16, !llvm.loop !41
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
!14 = !{ptr @k279, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{!22, !22, i64 0}
!22 = !{!"int", !23, i64 0}
!23 = !{!"omnipotent char", !24, i64 0}
!24 = !{!"Simple C++ TBAA"}
!25 = !{!26}
!26 = distinct !{!26, !27, !"air-alias-scope-arg(3)"}
!27 = distinct !{!27, !"air-alias-scopes(k279)"}
!28 = !{!29, !30, !31}
!29 = distinct !{!29, !27, !"air-alias-scope-arg(0)"}
!30 = distinct !{!30, !27, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !27, !"air-alias-scope-arg(2)"}
!32 = !{!23, !23, i64 0}
!33 = !{!30}
!34 = !{!29, !31, !26}
!35 = !{!29}
!36 = !{!30, !31, !26}
!37 = distinct !{!37, !38}
!38 = !{!"llvm.loop.mustprogress"}
!39 = !{!31}
!40 = !{!29, !30, !26}
!41 = distinct !{!41, !38}

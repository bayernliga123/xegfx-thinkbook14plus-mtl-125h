; ModuleID = 'nvmtl-air'
source_filename = "k74"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZZ3k74PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjE1t = internal unnamed_addr addrspace(3) global [16 x float] undef, align 4

; Function Attrs: mustprogress nofree nosync nounwind
define void @k74(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !21, !alias.scope !25, !noalias !28
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %add4 = shl i32 %0, 2
  %mul5 = add i32 %add4, 4
  %idx.ext = zext i32 %mul5 to i64
  %add.ptr = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idx.ext
  %1 = bitcast ptr addrspace(1) %add.ptr to ptr addrspace(1)
  %2 = load <2 x i32>, ptr addrspace(1) %1, align 8, !tbaa !32, !alias.scope !33, !noalias !34
  %mul6 = mul i32 %0, 3
  %rem = and i32 %mul6, 7
  %idxprom7 = zext i32 %rem to i64
  %arrayidx8 = getelementptr inbounds <2 x i32>, ptr addrspace(3) @_ZZ3k74PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjE1t, i64 %idxprom7
  store <2 x i32> %2, ptr addrspace(3) %arrayidx8, align 8, !tbaa !32
  br label %for.body13

for.body:                                         ; preds = %for.body, %entry
  %k.036 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add = add i32 %k.036, %0
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %3 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !32, !alias.scope !35, !noalias !36
  %conv = zext i8 %3 to i32
  %mul = mul nuw nsw i32 %k.036, 3
  %add1 = add nuw nsw i32 %mul, %conv
  %4 = tail call fast float @air.convert.f.f32.u.i32(i32 %add1) #2
  %idxprom2 = zext i32 %k.036 to i64
  %arrayidx3 = getelementptr inbounds [16 x float], ptr addrspace(3) @_ZZ3k74PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjE1t, i64 0, i64 %idxprom2
  store float %4, ptr addrspace(3) %arrayidx3, align 4, !tbaa !37
  %inc = add nuw nsw i32 %k.036, 1
  %exitcond.not = icmp eq i32 %inc, 16
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !39

for.cond.cleanup12:                               ; preds = %for.body13
  store i32 %add17, ptr addrspace(1) %o, align 4, !tbaa !21, !alias.scope !41, !noalias !42
  ret void

for.body13:                                       ; preds = %for.body13, %for.cond.cleanup
  %k9.038 = phi i32 [ 0, %for.cond.cleanup ], [ %inc19, %for.body13 ]
  %h.037 = phi i32 [ 0, %for.cond.cleanup ], [ %add17, %for.body13 ]
  %mul14 = mul i32 %h.037, 31
  %idxprom15 = zext i32 %k9.038 to i64
  %arrayidx16 = getelementptr inbounds [16 x float], ptr addrspace(3) @_ZZ3k74PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjE1t, i64 0, i64 %idxprom15
  %5 = bitcast ptr addrspace(3) %arrayidx16 to ptr addrspace(3)
  %6 = load i32, ptr addrspace(3) %5, align 4, !tbaa !37
  %add17 = add i32 %mul14, %6
  %inc19 = add nuw nsw i32 %k9.038, 1
  %exitcond39.not = icmp eq i32 %inc19, 16
  br i1 %exitcond39.not, label %for.cond.cleanup12, label %for.body13, !llvm.loop !43
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare float @air.convert.f.f32.u.i32(i32) local_unnamed_addr #1

attributes #0 = { mustprogress nofree nosync nounwind "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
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
!14 = !{ptr @k74, !15, !16}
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
!27 = distinct !{!27, !"air-alias-scopes(k74)"}
!28 = !{!29, !30, !31}
!29 = distinct !{!29, !27, !"air-alias-scope-arg(0)"}
!30 = distinct !{!30, !27, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !27, !"air-alias-scope-arg(2)"}
!32 = !{!23, !23, i64 0}
!33 = !{!30}
!34 = !{!29, !31, !26}
!35 = !{!29}
!36 = !{!30, !31, !26}
!37 = !{!38, !38, i64 0}
!38 = !{!"float", !23, i64 0}
!39 = distinct !{!39, !40}
!40 = !{!"llvm.loop.mustprogress"}
!41 = !{!31}
!42 = !{!29, !30, !26}
!43 = distinct !{!43, !40}

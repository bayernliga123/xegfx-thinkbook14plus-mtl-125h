; ModuleID = 'nvmtl-air'
source_filename = "k72"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZZ3k72PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjE1t = internal unnamed_addr addrspace(3) global [16 x float] undef, align 4

; Function Attrs: mustprogress nofree nosync nounwind
define void @k72(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !21, !alias.scope !25, !noalias !28
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %rem = urem i32 %0, 6
  %mul4 = shl nuw nsw i32 %rem, 1
  %idx.ext = zext i32 %mul4 to i64
  %add.ptr = getelementptr inbounds [16 x float], ptr addrspace(3) @_ZZ3k72PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjE1t, i64 0, i64 %idx.ext
  %1 = bitcast ptr addrspace(3) %add.ptr to ptr addrspace(3)
  %and = and i32 %0, 1
  %idxprom5 = zext i32 %and to i64
  %arrayidx6 = getelementptr inbounds <2 x i32>, ptr addrspace(3) %1, i64 %idxprom5
  %2 = load <2 x i32>, ptr addrspace(3) %arrayidx6, align 8, !tbaa !31
  %3 = extractelement <2 x i32> %2, i64 0
  %4 = extractelement <2 x i32> %2, i64 1
  %mul7 = mul i32 %4, 3
  %xor = xor i32 %mul7, %3
  store i32 %xor, ptr addrspace(1) %o, align 4, !tbaa !21, !alias.scope !32, !noalias !33
  ret void

for.body:                                         ; preds = %for.body, %entry
  %k.019 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add = add i32 %k.019, %0
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %5 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !31, !alias.scope !34, !noalias !35
  %conv = zext i8 %5 to i32
  %mul = mul nuw nsw i32 %k.019, 3
  %add1 = add nuw nsw i32 %mul, %conv
  %6 = tail call fast float @air.convert.f.f32.u.i32(i32 %add1) #2
  %idxprom2 = zext i32 %k.019 to i64
  %arrayidx3 = getelementptr inbounds [16 x float], ptr addrspace(3) @_ZZ3k72PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjE1t, i64 0, i64 %idxprom2
  store float %6, ptr addrspace(3) %arrayidx3, align 4, !tbaa !36
  %inc = add nuw nsw i32 %k.019, 1
  %exitcond.not = icmp eq i32 %inc, 16
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !38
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
!14 = !{ptr @k72, !15, !16}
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
!27 = distinct !{!27, !"air-alias-scopes(k72)"}
!28 = !{!29, !30}
!29 = distinct !{!29, !27, !"air-alias-scope-arg(0)"}
!30 = distinct !{!30, !27, !"air-alias-scope-arg(2)"}
!31 = !{!23, !23, i64 0}
!32 = !{!30}
!33 = !{!29, !26}
!34 = !{!29}
!35 = !{!30, !26}
!36 = !{!37, !37, i64 0}
!37 = !{!"float", !23, i64 0}
!38 = distinct !{!38, !39}
!39 = !{!"llvm.loop.mustprogress"}

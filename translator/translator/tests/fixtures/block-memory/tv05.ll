; ModuleID = 'nvmtl-air'
source_filename = "q05"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZZ3q05PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg = internal unnamed_addr addrspace(3) global [4 x <3 x float>] undef, align 16

; Function Attrs: mustprogress nofree nosync nounwind
define void @q05(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %mul13 = shl i32 %0, 2
  %idxprom14 = zext i32 %mul13 to i64
  %arrayidx15 = getelementptr inbounds [4 x <3 x float>], ptr addrspace(3) @_ZZ3q05PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 0, i64 %idxprom14
  %1 = load float, ptr addrspace(3) %arrayidx15, align 16, !tbaa !32
  %add17 = or i32 %mul13, 2
  %idxprom18 = zext i32 %add17 to i64
  %arrayidx19 = getelementptr inbounds [4 x <3 x float>], ptr addrspace(3) @_ZZ3q05PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 0, i64 %idxprom18
  %2 = load float, ptr addrspace(3) %arrayidx19, align 8, !tbaa !32
  %mul20 = fmul fast float %2, 4.000000e+00
  %add21 = fadd fast float %mul20, %1
  %3 = tail call i32 @air.convert.u.i32.f.f32(float %add21) #2
  store i32 %3, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !34, !noalias !35
  %.neg = mul i32 %0, -4
  %add24 = add i32 %.neg, 13
  %idxprom25 = zext i32 %add24 to i64
  %arrayidx26 = getelementptr inbounds [4 x <3 x float>], ptr addrspace(3) @_ZZ3q05PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 0, i64 %idxprom25
  %4 = load float, ptr addrspace(3) %arrayidx26, align 4, !tbaa !32
  %mul27 = fmul fast float %4, 2.000000e+00
  %add31 = fadd fast float %mul27, %1
  %5 = tail call i32 @air.convert.u.i32.f.f32(float %add31) #2
  %arrayidx32 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %5, ptr addrspace(1) %arrayidx32, align 4, !tbaa !22, !alias.scope !34, !noalias !35
  ret void

for.body:                                         ; preds = %for.body, %entry
  %i.051 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add = add i32 %i.051, %0
  %add1 = add i32 %add, 30
  %idxprom = zext i32 %add1 to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %6 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !36, !alias.scope !37, !noalias !38
  %7 = tail call fast float @air.convert.f.f32.u.i8(i8 %6) #2
  %vecinit = insertelement <3 x float> undef, float %7, i64 0
  %mul = mul nuw nsw i32 %i.051, 3
  %add2 = add i32 %mul, %0
  %8 = tail call fast float @air.convert.f.f32.u.i32(i32 %add2) #2
  %add3 = fadd fast float %8, 5.000000e-01
  %vecinit4 = insertelement <3 x float> %vecinit, float %add3, i64 1
  %add6 = add i32 %add, 50
  %idxprom7 = zext i32 %add6 to i64
  %arrayidx8 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom7
  %9 = load i8, ptr addrspace(1) %arrayidx8, align 1, !tbaa !36, !alias.scope !37, !noalias !38
  %10 = tail call fast float @air.convert.f.f32.u.i8(i8 %9) #2
  %mul9 = fmul fast float %10, 2.500000e-01
  %vecinit10 = insertelement <3 x float> %vecinit4, float %mul9, i64 2
  %idxprom11 = zext i32 %i.051 to i64
  %arrayidx12 = getelementptr inbounds [4 x <3 x float>], ptr addrspace(3) @_ZZ3q05PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 %idxprom11
  store <3 x float> %vecinit10, ptr addrspace(3) %arrayidx12, align 16, !tbaa !36
  %inc = add nuw nsw i32 %i.051, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !39
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare float @air.convert.f.f32.u.i8(i8) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare float @air.convert.f.f32.u.i32(i32) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i32 @air.convert.u.i32.f.f32(float) local_unnamed_addr #1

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
!14 = !{ptr @q05, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s", !"air.arg_unused"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q05)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = !{!33, !33, i64 0}
!33 = !{!"float", !24, i64 0}
!34 = !{!31}
!35 = !{!30, !27}
!36 = !{!24, !24, i64 0}
!37 = !{!30}
!38 = !{!31, !27}
!39 = distinct !{!39, !40}
!40 = !{!"llvm.loop.mustprogress"}

; ModuleID = 'nvmtl-air'
source_filename = "q04"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

@_ZZ3q04PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg = internal unnamed_addr addrspace(3) global [4 x <4 x float>] undef, align 16

; Function Attrs: mustprogress nofree nosync nounwind
define void @q04(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %mul15 = shl i32 %0, 2
  %add16 = or i32 %mul15, 1
  %idxprom17 = zext i32 %add16 to i64
  %arrayidx18 = getelementptr inbounds [4 x <4 x float>], ptr addrspace(3) @_ZZ3q04PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 0, i64 %idxprom17
  %1 = load float, ptr addrspace(3) %arrayidx18, align 4, !tbaa !33
  %mul19 = fmul fast float %1, 2.000000e+00
  %2 = tail call i32 @air.convert.u.i32.f.f32(float %mul19) #2
  store i32 %2, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  %.neg = mul i32 %0, -4
  %add22 = add i32 %.neg, 14
  %idxprom23 = zext i32 %add22 to i64
  %arrayidx24 = getelementptr inbounds [4 x <4 x float>], ptr addrspace(3) @_ZZ3q04PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 0, i64 %idxprom23
  %3 = load float, ptr addrspace(3) %arrayidx24, align 8, !tbaa !33
  %mul25 = fmul fast float %3, 2.000000e+00
  %idxprom27 = zext i32 %mul15 to i64
  %arrayidx28 = getelementptr inbounds [4 x <4 x float>], ptr addrspace(3) @_ZZ3q04PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 0, i64 %idxprom27
  %4 = load float, ptr addrspace(3) %arrayidx28, align 16, !tbaa !33
  %add29 = fadd fast float %mul25, %4
  %5 = tail call i32 @air.convert.u.i32.f.f32(float %add29) #2
  %arrayidx30 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %5, ptr addrspace(1) %arrayidx30, align 4, !tbaa !22, !alias.scope !35, !noalias !36
  ret void

for.body:                                         ; preds = %for.body, %entry
  %i.049 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add = add i32 %i.049, %0
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %6 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !37, !alias.scope !38, !noalias !39
  %7 = tail call fast float @air.convert.f.f32.u.i8(i8 %6) #2
  %vecinit = insertelement <4 x float> undef, float %7, i64 0
  %add2 = add i32 %add, 10
  %idxprom3 = zext i32 %add2 to i64
  %arrayidx4 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom3
  %8 = load i8, ptr addrspace(1) %arrayidx4, align 1, !tbaa !37, !alias.scope !38, !noalias !39
  %9 = tail call fast float @air.convert.f.f32.u.i8(i8 %8) #2
  %mul = fmul fast float %9, 5.000000e-01
  %vecinit5 = insertelement <4 x float> %vecinit, float %mul, i64 1
  %10 = tail call fast float @air.convert.f.f32.u.i32(i32 %add) #2
  %add7 = fadd fast float %10, 1.500000e+00
  %vecinit8 = insertelement <4 x float> %vecinit5, float %add7, i64 2
  %arrayidx11 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %11 = load i32, ptr addrspace(1) %arrayidx11, align 4, !tbaa !22, !alias.scope !40, !noalias !41
  %and = and i32 %11, 15
  %12 = tail call fast float @air.convert.f.f32.u.i32(i32 %and) #2
  %vecinit12 = insertelement <4 x float> %vecinit8, float %12, i64 3
  %idxprom13 = zext i32 %i.049 to i64
  %arrayidx14 = getelementptr inbounds [4 x <4 x float>], ptr addrspace(3) @_ZZ3q04PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 %idxprom13
  store <4 x float> %vecinit12, ptr addrspace(3) %arrayidx14, align 16, !tbaa !37
  %inc = add nuw nsw i32 %i.049, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !42
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare float @air.convert.f.f32.u.i32(i32) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare float @air.convert.f.f32.u.i8(i8) local_unnamed_addr #1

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
!14 = !{ptr @q04, !15, !16}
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
!28 = distinct !{!28, !"air-alias-scopes(q04)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(0)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(1)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(2)"}
!33 = !{!34, !34, i64 0}
!34 = !{!"float", !24, i64 0}
!35 = !{!32}
!36 = !{!30, !31, !27}
!37 = !{!24, !24, i64 0}
!38 = !{!30}
!39 = !{!31, !32, !27}
!40 = !{!31}
!41 = !{!30, !32, !27}
!42 = distinct !{!42, !43}
!43 = !{!"llvm.loop.mustprogress"}

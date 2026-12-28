; ModuleID = 'nvmtl-air'
source_filename = "q05"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%"struct.metal::array" = type { [4 x float] }

@_ZZ3q05PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE4rows = internal unnamed_addr addrspace(3) global [4 x %"struct.metal::array"] zeroinitializer, align 4

; Function Attrs: mustprogress nofree nosync nounwind
define void @q05(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  br label %for.cond1.preheader

for.cond1.preheader:                              ; preds = %for.cond.cleanup3, %entry
  %r.060 = phi i32 [ 0, %entry ], [ %inc13, %for.cond.cleanup3 ]
  %mul = shl i32 %r.060, 2
  %idxprom9 = zext i32 %r.060 to i64
  br label %for.body4

for.cond16.preheader:                             ; preds = %for.cond.cleanup3
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  br label %for.body19

for.cond.cleanup3:                                ; preds = %for.body4
  %inc13 = add nuw nsw i32 %r.060, 1
  %exitcond63.not = icmp eq i32 %inc13, 4
  br i1 %exitcond63.not, label %for.cond16.preheader, label %for.cond1.preheader, !llvm.loop !32

for.body4:                                        ; preds = %for.body4, %for.cond1.preheader
  %j.059 = phi i32 [ 0, %for.cond1.preheader ], [ %inc, %for.body4 ]
  %add = add nuw nsw i32 %j.059, %mul
  %idxprom = zext i32 %add to i64
  %arrayidx = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %idxprom
  %1 = load i8, ptr addrspace(1) %arrayidx, align 1, !tbaa !34, !alias.scope !35, !noalias !36
  %conv = zext i8 %1 to i32
  %mul7 = mul nuw nsw i32 %add, 100
  %add8 = add i32 %mul7, %conv
  %2 = tail call fast float @air.convert.f.f32.u.i32(i32 %add8) #2
  %conv11 = zext i32 %j.059 to i64
  %arrayidx.i = getelementptr inbounds [4 x %"struct.metal::array"], ptr addrspace(3) @_ZZ3q05PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE4rows, i64 0, i64 %idxprom9, i32 0, i64 %conv11
  store float %2, ptr addrspace(3) %arrayidx.i, align 4, !tbaa !37
  %inc = add nuw nsw i32 %j.059, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup3, label %for.body4, !llvm.loop !39

for.cond.cleanup18:                               ; preds = %for.body19
  store i32 %add25, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !40, !noalias !41
  %sub = sub i32 15, %0
  %idxprom30 = zext i32 %sub to i64
  %arrayidx31 = getelementptr inbounds [4 x %"struct.metal::array"], ptr addrspace(3) @_ZZ3q05PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE4rows, i64 0, i64 0, i32 0, i64 %idxprom30
  %3 = load float, ptr addrspace(3) %arrayidx31, align 4, !tbaa !37
  %4 = tail call i32 @air.convert.u.i32.f.f32(float %3) #2
  %mul32 = mul i32 %4, 5
  %idxprom33 = zext i32 %0 to i64
  %arrayidx34 = getelementptr inbounds [4 x %"struct.metal::array"], ptr addrspace(3) @_ZZ3q05PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE4rows, i64 0, i64 0, i32 0, i64 %idxprom33
  %5 = load float, ptr addrspace(3) %arrayidx34, align 4, !tbaa !37
  %6 = tail call i32 @air.convert.u.i32.f.f32(float %5) #2
  %add35 = add i32 %6, %mul32
  %arrayidx36 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add35, ptr addrspace(1) %arrayidx36, align 4, !tbaa !22, !alias.scope !40, !noalias !41
  ret void

for.body19:                                       ; preds = %for.body19, %for.cond16.preheader
  %i.062 = phi i32 [ 0, %for.cond16.preheader ], [ %add23, %for.body19 ]
  %sum.061 = phi i32 [ 0, %for.cond16.preheader ], [ %add25, %for.body19 ]
  %add20 = add i32 %i.062, %0
  %and = and i32 %add20, 15
  %idxprom21 = zext i32 %and to i64
  %arrayidx22 = getelementptr inbounds [4 x %"struct.metal::array"], ptr addrspace(3) @_ZZ3q05PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE4rows, i64 0, i64 0, i32 0, i64 %idxprom21
  %7 = load float, ptr addrspace(3) %arrayidx22, align 4, !tbaa !37
  %8 = tail call i32 @air.convert.u.i32.f.f32(float %7) #2
  %add23 = add nuw nsw i32 %i.062, 1
  %mul24 = mul i32 %8, %add23
  %add25 = add i32 %mul24, %sum.061
  %exitcond64.not = icmp eq i32 %add23, 16
  br i1 %exitcond64.not, label %for.cond.cleanup18, label %for.body19, !llvm.loop !42
}

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i32 @air.convert.u.i32.f.f32(float) local_unnamed_addr #1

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
!32 = distinct !{!32, !33}
!33 = !{!"llvm.loop.mustprogress"}
!34 = !{!24, !24, i64 0}
!35 = !{!30}
!36 = !{!31, !27}
!37 = !{!38, !38, i64 0}
!38 = !{!"float", !24, i64 0}
!39 = distinct !{!39, !33}
!40 = !{!31}
!41 = !{!30, !27}
!42 = distinct !{!42, !33}

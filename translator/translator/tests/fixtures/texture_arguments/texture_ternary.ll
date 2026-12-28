; ModuleID = 'nvmtl-air'
source_filename = "tern"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

; Function Attrs: mustprogress nofree nounwind willreturn
define void @tern(ptr addrspace(1) %a.coerce, ptr addrspace(1) %b.coerce, ptr addrspace(1) %c.coerce, ptr addrspace(1) %d.coerce, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %a.sroa.0 = alloca ptr addrspace(1), align 8
  %b.sroa.0 = alloca ptr addrspace(1), align 8
  %c.sroa.0 = alloca ptr addrspace(1), align 8
  %d.sroa.0 = alloca ptr addrspace(1), align 8
  store ptr addrspace(1) %a.coerce, ptr %a.sroa.0, align 8
  store ptr addrspace(1) %b.coerce, ptr %b.sroa.0, align 8
  store ptr addrspace(1) %c.coerce, ptr %c.sroa.0, align 8
  store ptr addrspace(1) %d.coerce, ptr %d.sroa.0, align 8
  %and = and i32 %i, 2
  %tobool.not = icmp eq i32 %and, 0
  %and8 = and i32 %i, 1
  %tobool9.not = icmp eq i32 %and8, 0
  %a.sroa.0.val = load ptr addrspace(1), ptr %a.sroa.0, align 8
  %b.sroa.0.val = load ptr addrspace(1), ptr %b.sroa.0, align 8
  %b.a.sroa.sel.val = select i1 %tobool9.not, ptr addrspace(1) %a.sroa.0.val, ptr addrspace(1) %b.sroa.0.val
  %c.sroa.0.val = load ptr addrspace(1), ptr %c.sroa.0, align 8
  %d.sroa.0.val = load ptr addrspace(1), ptr %d.sroa.0, align 8
  %d.c.sroa.sel.val = select i1 %tobool9.not, ptr addrspace(1) %c.sroa.0.val, ptr addrspace(1) %d.sroa.0.val
  %x.sroa.0.0.copyload = select i1 %tobool.not, ptr addrspace(1) %b.a.sroa.sel.val, ptr addrspace(1) %d.c.sroa.sel.val
  %vecinit = insertelement <2 x i32> undef, i32 %and8, i64 0
  %shr = lshr i32 %i, 2
  %and15 = and i32 %shr, 1
  %vecinit16 = insertelement <2 x i32> %vecinit, i32 %and15, i64 1
  %0 = tail call ptr addrspace(2) @air.get_read_sampler() #4
  %1 = tail call { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1) nocapture readonly %x.sroa.0.0.copyload, ptr addrspace(2) %0, <2 x i32> %vecinit16, <2 x i32> zeroinitializer, i32 0, i32 0) #5
  %2 = extractvalue { <4 x float>, i8 } %1, 0
  %3 = extractelement <4 x float> %2, i64 0
  %mul.i = fmul fast float %3, 2.550000e+02
  %add.i = fadd fast float %mul.i, 5.000000e-01
  %4 = tail call i32 @air.convert.u.i32.f.f32(float %add.i) #6
  %5 = tail call i32 @air.get_width_texture_2d(ptr addrspace(1) nocapture readonly %x.sroa.0.0.copyload, i32 0) #5
  %mul2.i = mul i32 %5, 1000
  %add3.i = add i32 %mul2.i, %4
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom
  store i32 %add3.i, ptr addrspace(1) %arrayidx, align 4, !tbaa !23, !alias.scope !27, !noalias !30
  ret void
}

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare i32 @air.get_width_texture_2d(ptr addrspace(1) nocapture readonly, i32) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(none)
declare i32 @air.convert.u.i32.f.f32(float) local_unnamed_addr #2

; Function Attrs: mustprogress nofree nounwind willreturn memory(argmem: read)
declare { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1) nocapture readonly, ptr addrspace(2), <2 x i32>, <2 x i32>, i32, i32) local_unnamed_addr #1

; Function Attrs: mustprogress nofree nounwind willreturn memory(inaccessiblemem: read)
declare ptr addrspace(2) @air.get_read_sampler() local_unnamed_addr #3

attributes #0 = { mustprogress nofree nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="128" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree nounwind willreturn memory(argmem: read) }
attributes #2 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #3 = { mustprogress nofree nounwind willreturn memory(inaccessiblemem: read) }
attributes #4 = { nounwind willreturn memory(inaccessiblemem: read) }
attributes #5 = { nounwind willreturn memory(argmem: read) }
attributes #6 = { nounwind willreturn memory(none) }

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
!14 = !{ptr @tern, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21, !22}
!17 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"b"}
!19 = !{i32 2, !"air.texture", !"air.location_index", i32 2, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"c"}
!20 = !{i32 3, !"air.texture", !"air.location_index", i32 3, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"d"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!22 = !{i32 5, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!23 = !{!24, !24, i64 0}
!24 = !{!"int", !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(4)"}
!29 = distinct !{!29, !"air-alias-scopes(tern)"}
!30 = !{!31}
!31 = distinct !{!31, !29, !"air-alias-scope-textures"}

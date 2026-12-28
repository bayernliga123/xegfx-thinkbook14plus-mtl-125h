; ModuleID = 'nvmtl-air'
source_filename = "thread_"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.A = type { i8, [2 x i8] }

@_ZL2TA = internal unnamed_addr addrspace(2) constant [4 x %struct.A] [%struct.A { i8 1, [2 x i8] c"\02\03" }, %struct.A { i8 4, [2 x i8] c"\05\06" }, %struct.A { i8 7, [2 x i8] c"\08\09" }, %struct.A { i8 10, [2 x i8] c"\0B\0C" }], align 1

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(argmem: write)
define void @thread_(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %x = alloca %struct.A, align 1
  %0 = getelementptr inbounds %struct.A, ptr %x, i64 0, i32 0
  call void @llvm.lifetime.start.p0(i64 3, ptr nonnull %0) #3
  %1 = load i32, ptr addrspace(2) %c, align 4, !tbaa !21, !alias.scope !25, !noalias !28
  %idxprom = zext i32 %1 to i64
  %2 = getelementptr inbounds [4 x %struct.A], ptr addrspace(2) @_ZL2TA, i64 0, i64 %idxprom, i32 0
  call void @llvm.memcpy.p0.p2.i64(ptr noundef nonnull align 1 dereferenceable(3) %0, ptr addrspace(2) noundef align 1 dereferenceable(3) %2, i64 3, i1 false), !tbaa.struct !30
  %and = and i32 %1, 1
  %idxprom1 = zext i32 %and to i64
  %arrayidx2 = getelementptr inbounds %struct.A, ptr %x, i64 0, i32 1, i64 %idxprom1
  store i8 99, ptr %arrayidx2, align 1, !tbaa !31
  %3 = load i8, ptr %0, align 1, !tbaa !32
  %conv = zext i8 %3 to i32
  %arrayidx4 = getelementptr inbounds %struct.A, ptr %x, i64 0, i32 1, i64 0
  %4 = load i8, ptr %arrayidx4, align 1, !tbaa !31
  %conv5 = zext i8 %4 to i32
  %mul = mul nuw nsw i32 %conv5, 1000
  %add = add nuw nsw i32 %mul, %conv
  %arrayidx7 = getelementptr inbounds %struct.A, ptr %x, i64 0, i32 1, i64 1
  %5 = load i8, ptr %arrayidx7, align 1, !tbaa !31
  %conv8 = zext i8 %5 to i32
  %mul9 = mul nuw nsw i32 %conv8, 1000000
  %add10 = add nuw nsw i32 %add, %mul9
  store i32 %add10, ptr addrspace(1) %o, align 4, !tbaa !21, !alias.scope !28, !noalias !25
  call void @llvm.lifetime.end.p0(i64 3, ptr nonnull %0) #3
  ret void
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #1

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p2.i64(ptr noalias nocapture writeonly, ptr addrspace(2) noalias nocapture readonly, i64, i1 immarg) #2

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #1

attributes #0 = { mustprogress nofree nosync nounwind willreturn memory(argmem: write) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #2 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nounwind }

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
!14 = !{ptr @thread_, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a", !"air.arg_unused"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{!22, !22, i64 0}
!22 = !{!"int", !23, i64 0}
!23 = !{!"omnipotent char", !24, i64 0}
!24 = !{!"Simple C++ TBAA"}
!25 = !{!26}
!26 = distinct !{!26, !27, !"air-alias-scope-arg(3)"}
!27 = distinct !{!27, !"air-alias-scopes(thread_)"}
!28 = !{!29}
!29 = distinct !{!29, !27, !"air-alias-scope-arg(2)"}
!30 = !{i64 0, i64 1, !31, i64 1, i64 2, !31}
!31 = !{!23, !23, i64 0}
!32 = !{!33, !23, i64 0}
!33 = !{!"_ZTS1A", !23, i64 0, !23, i64 1}

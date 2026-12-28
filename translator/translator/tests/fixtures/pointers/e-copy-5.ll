; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.R = type { [3 x i8], i8, i8 }

@_ZZ1kPU9MTLdevice1RPU9MTLdeviceKS_PU11MTLconstantKS_jE4tile = internal unnamed_addr addrspace(3) global [256 x %struct.R] zeroinitializer, align 1

; Function Attrs: convergent mustprogress nounwind willreturn
define void @k(ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %c, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %tmp = alloca %struct.R, align 1
  %tmp.0.sroa_idx18 = getelementptr inbounds %struct.R, ptr %tmp, i64 0, i32 0, i64 0
  call void @llvm.lifetime.start.p0(i64 5, ptr nonnull %tmp.0.sroa_idx18)
  %idxprom = zext i32 %i to i64
  %0 = getelementptr inbounds %struct.R, ptr addrspace(2) %c, i64 %idxprom, i32 0, i64 0
  call void @llvm.memcpy.p0.p2.i64(ptr noundef nonnull align 1 dereferenceable(5) %tmp.0.sroa_idx18, ptr addrspace(2) noundef align 1 dereferenceable(5) %0, i64 5, i1 false), !tbaa.struct !22
  %and = and i32 %i, 2
  %tobool.not = icmp eq i32 %and, 0
  br i1 %tobool.not, label %if.end, label %if.then

if.then:                                          ; preds = %entry
  %1 = getelementptr inbounds %struct.R, ptr addrspace(1) %a, i64 %idxprom, i32 0, i64 0
  call void @llvm.memcpy.p0.p1.i64(ptr noundef nonnull align 1 dereferenceable(5) %tmp.0.sroa_idx18, ptr addrspace(1) noundef align 1 dereferenceable(5) %1, i64 5, i1 false), !tbaa.struct !22
  br label %if.end

if.end:                                           ; preds = %if.then, %entry
  %2 = getelementptr inbounds [256 x %struct.R], ptr addrspace(3) @_ZZ1kPU9MTLdevice1RPU9MTLdeviceKS_PU11MTLconstantKS_jE4tile, i64 0, i64 %idxprom, i32 0, i64 0
  call void @llvm.memcpy.p3.p0.i64(ptr addrspace(3) noundef align 1 dereferenceable(5) %2, ptr noundef nonnull align 1 dereferenceable(5) %tmp.0.sroa_idx18, i64 5, i1 false), !tbaa.struct !22
  tail call void @air.wg.barrier(i32 2, i32 1) #4
  %xor = xor i32 %i, 37
  %idxprom5 = zext i32 %xor to i64
  %3 = getelementptr inbounds [256 x %struct.R], ptr addrspace(3) @_ZZ1kPU9MTLdevice1RPU9MTLdeviceKS_PU11MTLconstantKS_jE4tile, i64 0, i64 %idxprom5, i32 0, i64 0
  %4 = getelementptr inbounds %struct.R, ptr addrspace(1) %o, i64 %idxprom, i32 0, i64 0
  call void @llvm.memcpy.p1.p3.i64(ptr addrspace(1) noundef align 1 dereferenceable(5) %4, ptr addrspace(3) noundef align 1 dereferenceable(5) %3, i64 5, i1 false)
  call void @llvm.lifetime.end.p0(i64 5, ptr nonnull %tmp.0.sroa_idx18)
  ret void
}

; Function Attrs: convergent mustprogress nounwind willreturn
declare void @air.wg.barrier(i32, i32) local_unnamed_addr #1

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #2

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p1.p3.i64(ptr addrspace(1) noalias nocapture writeonly, ptr addrspace(3) noalias nocapture readonly, i64, i1 immarg) #3

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p3.p0.i64(ptr addrspace(3) noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg) #3

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p1.i64(ptr noalias nocapture writeonly, ptr addrspace(1) noalias nocapture readonly, i64, i1 immarg) #3

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p2.i64(ptr noalias nocapture writeonly, ptr addrspace(2) noalias nocapture readonly, i64, i1 immarg) #3

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #2

attributes #0 = { convergent mustprogress nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { convergent mustprogress nounwind willreturn }
attributes #2 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #4 = { convergent nounwind willreturn }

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
!14 = !{ptr @k, !15, !16}
!15 = !{}
!16 = !{!17, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.struct_type_info", !18, !"air.arg_type_size", i32 5, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"R", !"air.arg_name", !"o"}
!18 = !{i32 0, i32 1, i32 3, !"uchar", !"v", i32 3, i32 1, i32 0, !"uchar", !"x", i32 4, i32 1, i32 0, !"uchar", !"y"}
!19 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.struct_type_info", !18, !"air.arg_type_size", i32 5, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"R", !"air.arg_name", !"a"}
!20 = !{i32 2, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !18, !"air.arg_type_size", i32 5, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"R", !"air.arg_name", !"c"}
!21 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!22 = !{i64 0, i64 3, !23, i64 3, i64 1, !23, i64 4, i64 1, !23}
!23 = !{!24, !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}

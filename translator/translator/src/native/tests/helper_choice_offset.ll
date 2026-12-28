target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.A = type { ptr addrspace(1), ptr addrspace(1) }

; Function Attrs: convergent mustprogress nofree norecurse nosync nounwind willreturn
define void @k1(ptr addrspace(2) nocapture noundef readonly align 8 dereferenceable(16) "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %m, i32 noundef %i) local_unnamed_addr #0 {
entry:
  %idxprom = zext i32 %i to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %m, i64 %idxprom
  %0 = load i32, ptr addrspace(1) %arrayidx, align 4
  %tobool = icmp ne i32 %0, 0
  %p = getelementptr inbounds %struct.A, ptr addrspace(2) %a, i64 0, i32 0
  %1 = load ptr addrspace(1), ptr addrspace(2) %p, align 8
  %add.ptr = getelementptr inbounds i32, ptr addrspace(1) %1, i64 %idxprom
  %q = getelementptr inbounds %struct.A, ptr addrspace(2) %a, i64 0, i32 1
  %2 = load ptr addrspace(1), ptr addrspace(2) %q, align 8
  %call = tail call fastcc i32 @_ZL4pickbPU9MTLdeviceiS0_(i1 noundef zeroext %tobool, ptr addrspace(1) noundef %add.ptr, ptr addrspace(1) noundef %2) #2
  %arrayidx2 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %idxprom
  store i32 %call, ptr addrspace(1) %arrayidx2, align 4
  ret void
}

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(read)
define internal fastcc i32 @_ZL4pickbPU9MTLdeviceiS0_(i1 noundef zeroext %c, ptr addrspace(1) nocapture noundef readonly %x, ptr addrspace(1) nocapture noundef readonly %y) unnamed_addr #1 {
entry:
  %cond = select i1 %c, ptr addrspace(1) %x, ptr addrspace(1) %y
  %0 = load i32, ptr addrspace(1) %cond, align 4
  ret i32 %0
}

attributes #0 = { convergent mustprogress nofree norecurse nosync nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(read) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #2 = { nobuiltin "no-builtins" }

!llvm.module.flags = !{!0, !1, !2, !3, !4, !5, !6, !7}
!air.version = !{!9}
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
!14 = !{ptr @k1, !15, !16}
!15 = !{}
!16 = !{!17, !21, !22, !23}
!17 = !{i32 0, !"air.indirect_buffer", !"air.buffer_size", i32 16, !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !18, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"A", !"air.arg_name", !"a"}
!18 = !{i32 0, i32 8, i32 0, !"int", !"p", !"air.indirect_argument", !19, i32 8, i32 8, i32 0, !"int", !"q", !"air.indirect_argument", !20}
!19 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"p"}
!20 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"q"}
!21 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"o"}
!22 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"m"}
!23 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!24 = !{!25, !25, i64 0}
!25 = !{!"int", !26, i64 0}
!26 = !{!"omnipotent char", !27, i64 0}
!27 = !{!"Simple C++ TBAA"}
!28 = !{!29}
!29 = distinct !{!29, !30, !"air-alias-scope-arg(2)"}
!30 = distinct !{!30, !"air-alias-scopes(k1)"}
!31 = !{!32, !33}
!32 = distinct !{!32, !30, !"air-alias-scope-arg(0)"}
!33 = distinct !{!33, !30, !"air-alias-scope-arg(1)"}
!34 = !{!35, !36, i64 0}
!35 = !{!"_ZTS1A", !36, i64 0, !36, i64 8}
!36 = !{!"any pointer", !26, i64 0}
!37 = !{!32}
!38 = !{!33, !29}
!39 = !{!35, !36, i64 8}
!40 = !{!33}
!41 = !{!32, !29}

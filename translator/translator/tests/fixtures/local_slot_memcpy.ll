; case9: out[0] = a[13] + b[2]
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

%Pair = type { ptr addrspace(1), ptr addrspace(1) }

declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg)

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %s = alloca %Pair, align 8
  %sf0 = getelementptr inbounds %Pair, ptr %s, i64 0, i32 0
  store ptr addrspace(1) %a, ptr %sf0, align 8
  %sf1 = getelementptr inbounds %Pair, ptr %s, i64 0, i32 1
  store ptr addrspace(1) %b, ptr %sf1, align 8
  %t = alloca %Pair, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %t, ptr align 8 %s, i64 16, i1 false)
  store ptr addrspace(1) %b, ptr %sf0, align 8
  store ptr addrspace(1) %a, ptr %sf1, align 8
  %rf0 = getelementptr inbounds %Pair, ptr %t, i64 0, i32 0
  %q0 = load ptr addrspace(1), ptr %rf0, align 8
  %e0 = getelementptr inbounds i32, ptr addrspace(1) %q0, i64 13
  %v0 = load i32, ptr addrspace(1) %e0, align 4
  %rf1 = getelementptr inbounds %Pair, ptr %t, i64 0, i32 1
  %q1 = load ptr addrspace(1), ptr %rf1, align 8
  %e1 = getelementptr inbounds i32, ptr addrspace(1) %q1, i64 2
  %v1 = load i32, ptr addrspace(1) %e1, align 4
  %r = add i32 %v0, %v1
  store i32 %r, ptr addrspace(1) %out, align 4
  ret void
}

!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11, !12, !90}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!10 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"a"}
!11 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"b"}
!12 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!90 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %m = and i32 %i, 1
  %c0 = icmp eq i32 %m, 0
  %a0 = getelementptr inbounds i32, ptr addrspace(1) %a, i64 0
  %b0 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 0
  %a1 = getelementptr inbounds i32, ptr addrspace(1) %a0, i64 1
  %b1 = getelementptr inbounds i32, ptr addrspace(1) %b0, i64 1
  %p = select i1 %c0, ptr addrspace(1) %a1, ptr addrspace(1) %b1
  %m2 = and i32 %i, 2
  %c2 = icmp eq i32 %m2, 0
  %q = select i1 %c2, ptr addrspace(1) %a1, ptr addrspace(1) %b0
  %eq = icmp eq ptr addrspace(1) %p, %q
  %ne = icmp ne ptr addrspace(1) %p, %q
  %x = load i32, ptr addrspace(1) %p, align 4
  %y = load i32, ptr addrspace(1) %q, align 4
  %z1 = zext i1 %eq to i32
  %z2 = zext i1 %ne to i32
  %s3 = mul i32 %x, 31
  %s4 = add i32 %s3, %y
  %s5 = mul i32 %s4, 7
  %s6 = add i32 %s5, %z1
  %s7 = mul i32 %s6, 3
  %sn = add i32 %s7, %z2
  store i32 %sn, ptr addrspace(1) %out, align 4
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

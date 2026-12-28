target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %first = icmp eq i32 %i, 0
  br i1 %first, label %x, label %y

x:
  br label %j

y:
  br label %j

j:
  %merged = phi ptr addrspace(1) [ %a, %x ], [ %b, %y ]
  %second = icmp eq i32 %i, 1
  %chosen = select i1 %second, ptr addrspace(1) %merged, ptr addrspace(1) null
  %n0 = call i1 @air.is_null_texture_2d(ptr addrspace(1) %chosen)
  %z0 = zext i1 %n0 to i32
  store i32 %z0, ptr addrspace(1) %out, align 4
  %n1 = call i1 @air.is_null_texture_2d(ptr addrspace(1) null)
  %z1 = zext i1 %n1 to i32
  %g1 = getelementptr inbounds i32, ptr addrspace(1) %out, i64 1
  store i32 %z1, ptr addrspace(1) %g1, align 4
  ret void
}

declare i1 @air.is_null_texture_2d(ptr addrspace(1))

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!100, !101, !102, !103}
!100 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"t0"}
!101 = !{i32 1, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"t1"}
!102 = !{i32 2, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
!103 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

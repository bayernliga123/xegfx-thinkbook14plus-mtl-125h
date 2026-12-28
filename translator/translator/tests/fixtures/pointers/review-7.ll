target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"
define void @k(ptr addrspace(1) "air-buffer-no-alias" %o, ptr addrspace(1) readonly "air-buffer-no-alias" %a) {
entry:
  %v = call fastcc i32 @h(ptr addrspace(1) %a, ptr addrspace(1) %a)
  store i32 %v, ptr addrspace(1) %o, align 4
  ret void
}
define internal fastcc i32 @h(ptr addrspace(1) noalias readonly %p, ptr addrspace(1) noalias readonly %q) {
entry:
  %t = alloca i32, align 4
  %p1 = getelementptr inbounds i32, ptr addrspace(1) %p, i64 1
  %q1 = getelementptr inbounds i32, ptr addrspace(1) %q, i64 1
  %eq = icmp eq ptr addrspace(1) %p1, %q1
  %val = load i32, ptr addrspace(1) %p1, align 4
  %r = select i1 %eq, i32 %val, i32 0
  ret i32 %r
}
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"a"}

target triple = "spirv-unknown-vulkan1.2"
define void @k(ptr addrspace(1) %image, <2 x i32> %xy) {
entry:
  %expected = alloca <4 x i32>, align 16
  %old = call <4 x i32> @air.atomic_load_explicit_texture_2d.u.v4i32(ptr addrspace(1) %image, <2 x i32> %xy, <2 x i32> <i32 1, i32 0>, i32 0, i32 3)
  store <4 x i32> %old, ptr %expected, align 16
  %ok = call i1 @air.atomic_compare_exchange_weak_explicit_texture_2d.u.v4i32(ptr addrspace(1) %image, <2 x i32> %xy, <2 x i32> <i32 1, i32 0>, ptr %expected, <4 x i32> <i32 7, i32 8, i32 9, i32 10>, i32 0, i32 0, i32 3)
  call void @air.atomic_store_explicit_texture_2d.u.v4i32(ptr addrspace(1) %image, <4 x i32> %old, <2 x i32> %xy, <2 x i32> <i32 2, i32 0>, i32 0, i32 3)
  ret void
}
declare <4 x i32> @air.atomic_load_explicit_texture_2d.u.v4i32(ptr addrspace(1), <2 x i32>, <2 x i32>, i32, i32)
declare i1 @air.atomic_compare_exchange_weak_explicit_texture_2d.u.v4i32(ptr addrspace(1), <2 x i32>, <2 x i32>, ptr, <4 x i32>, i32, i32, i32)
declare void @air.atomic_store_explicit_texture_2d.u.v4i32(ptr addrspace(1), <4 x i32>, <2 x i32>, <2 x i32>, i32, i32)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.arg_type_name", !"texture2d<uint, read_write>", !"air.arg_name", !"image"}
!4 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint2", !"air.arg_name", !"xy"}

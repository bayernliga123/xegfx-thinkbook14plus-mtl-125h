target triple = "spirv-unknown-vulkan1.2"

%"struct.metal::_atomic" = type { float }

define void @k(ptr addrspace(1) %stats, ptr addrspace(1) %out) {
entry:
  %compare = alloca float, align 4
  store float -0.000000e+00, ptr %compare, align 4
  %slot = getelementptr inbounds %"struct.metal::_atomic", ptr addrspace(1) %stats, i64 1, i32 0
  %old = call float @air.atomic.global.cmpxchg.weak.f32(ptr addrspace(1) %slot, ptr %compare, float 1.250000e+00, i32 0, i32 0, i32 2, i1 true)
  %seen = load float, ptr %compare, align 4
  store float %old, ptr addrspace(1) %out, align 4
  %next = getelementptr inbounds float, ptr addrspace(1) %out, i64 1
  store float %seen, ptr addrspace(1) %next, align 4
  ret void
}

declare float @air.atomic.global.cmpxchg.weak.f32(ptr addrspace(1), ptr, float, i32, i32, i32, i1)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_name", !"float", !"air.arg_name", !"stats"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_name", !"float", !"air.arg_name", !"out"}

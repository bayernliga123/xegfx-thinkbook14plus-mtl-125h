target triple = "spirv-unknown-vulkan1.2"

%"struct.metal::_atomic" = type { float }

define void @addFloat(ptr addrspace(1) %out, ptr addrspace(1) %stats) {
entry:
  %slot = getelementptr inbounds %"struct.metal::_atomic", ptr addrspace(1) %stats, i64 0, i32 0
  tail call void @air.atomic.global.store.f32(ptr addrspace(1) %slot, float 1.250000e+00, i32 0, i32 2, i1 true)
  %old = tail call fast float @air.atomic.global.add.f32(ptr addrspace(1) %slot, float 5.000000e-01, i32 0, i32 2, i1 true)
  %final = tail call fast float @air.atomic.global.load.f32(ptr addrspace(1) %slot, i32 0, i32 2, i1 true)
  %a = bitcast float %old to i32
  %b = bitcast float %final to i32
  store i32 %a, ptr addrspace(1) %out, align 4
  %next = getelementptr inbounds i32, ptr addrspace(1) %out, i64 1
  store i32 %b, ptr addrspace(1) %next, align 4
  ret void
}

declare void @air.atomic.global.store.f32(ptr addrspace(1), float, i32, i32, i1)
declare float @air.atomic.global.add.f32(ptr addrspace(1), float, i32, i32, i1)
declare float @air.atomic.global.load.f32(ptr addrspace(1), i32, i32, i1)

!air.kernel = !{!0}
!0 = !{ptr @addFloat, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_name", !"float", !"air.arg_name", !"stats"}

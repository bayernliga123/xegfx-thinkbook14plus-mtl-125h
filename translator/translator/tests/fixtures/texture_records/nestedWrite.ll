%Args = type { i64, [2 x %Group] }
%Group = type { i64, [3 x %Inner] }
%Inner = type { ptr addrspace(1), ptr addrspace(1), i32, i32 }

define void @k(ptr addrspace(2) %args, ptr addrspace(2) %indices) {
entry:
  %v = load i32, ptr addrspace(2) %indices, align 4
  %i = urem i32 %v, 3
  %index = zext i32 %i to i64
  %group = getelementptr inbounds %Args, ptr addrspace(2) %args, i64 0, i32 1, i64 1
  call void @put(ptr addrspace(2) %group, i64 %index)
  call void @put(ptr addrspace(2) %group, i64 0)
  call void @put(ptr addrspace(2) %group, i64 %index)
  ret void
}

define internal void @put(ptr addrspace(2) %g, i64 %element) noinline {
entry:
  %field = getelementptr inbounds %Group, ptr addrspace(2) %g, i64 0, i32 1, i64 %element, i32 1
  %tex = load ptr addrspace(1), ptr addrspace(2) %field, align 8
  call void @air.write_texture_2d.v4f32(ptr addrspace(1) %tex, <2 x i32> zeroinitializer, <4 x float> zeroinitializer, i32 0, i32 2)
  ret void
}

declare void @air.write_texture_2d.v4f32(ptr addrspace(1), <2 x i32>, <4 x float>, i32, i32)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !9}
!3 = !{i32 0, !"air.indirect_buffer", !"air.buffer_size", i32 168, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !4, !"air.arg_type_size", i32 168, !"air.arg_type_name", !"Args", !"air.arg_name", !"args"}
!4 = !{i32 0, i32 8, i32 0, !"ulong", !"header", !"air.struct_type_info", !5, i32 8, i32 80, i32 2, !"Group", !"groups", !"air.indirect_argument", i32 3}
!5 = !{i32 0, i32 8, i32 0, !"ulong", !"key", !"air.struct_type_info", !6, i32 8, i32 24, i32 3, !"Inner", !"items", !"air.indirect_argument", i32 2}
!6 = !{i32 0, i32 8, i32 0, !"uint*", !"data", !"air.indirect_argument", !7, i32 8, i32 8, i32 0, !"texture2d<float, write>", !"tex", !"air.indirect_argument", !8, i32 16, i32 4, i32 0, !"uint", !"tag", i32 20, i32 4, i32 0, !"uint", !"padding"}
!7 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_name", !"uint", !"air.arg_name", !"data"}
!8 = !{i32 1, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.write", !"air.arg_type_name", !"texture2d<float, write>", !"air.arg_name", !"tex"}
!9 = !{i32 1, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"indices"}

%Args = type { [3 x %Inner] }
%Inner = type { ptr addrspace(1), i64 }

define void @k(ptr addrspace(2) %args, ptr addrspace(1) %out, i32 %tid) {
entry:
  %i = urem i32 %tid, 3
  %index = zext i32 %i to i64
  %field = getelementptr inbounds %Args, ptr addrspace(2) %args, i64 0, i32 0, i64 %index, i32 0
  %tex = load ptr addrspace(1), ptr addrspace(2) %field, align 8
  %old = call <4 x i32> @air.atomic_fetch_add_explicit_texture_2d.u.v4i32(ptr addrspace(1) %tex, <2 x i32> zeroinitializer, <2 x i32> zeroinitializer, <4 x i32> <i32 1, i32 1, i32 1, i32 1>, i32 0, i32 3)
  %v = extractelement <4 x i32> %old, i32 0
  store i32 %v, ptr addrspace(1) %out, align 4
  ret void
}

declare <4 x i32> @air.atomic_fetch_add_explicit_texture_2d.u.v4i32(ptr addrspace(1), <2 x i32>, <2 x i32>, <4 x i32>, i32, i32)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !7, !8}
!3 = !{i32 0, !"air.indirect_buffer", !"air.buffer_size", i32 48, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !4, !"air.arg_type_name", !"Args", !"air.arg_name", !"args"}
!4 = !{!"air.struct_type_info", !5, i32 0, i32 16, i32 3, !"Inner", !"items", !"air.indirect_argument", i32 0}
!5 = !{i32 0, i32 8, i32 0, !"texture2d<uint, read_write>", !"tex", !"air.indirect_argument", !6, i32 8, i32 8, i32 0, !"ulong", !"tag"}
!6 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.arg_type_name", !"texture2d<uint, read_write>", !"air.arg_name", !"tex"}
!7 = !{i32 1, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
!8 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"tid"}

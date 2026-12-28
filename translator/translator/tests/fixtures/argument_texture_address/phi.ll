%struct.Args = type { i64, [2 x ptr addrspace(1)], ptr addrspace(1) }

define void @field_phi(ptr addrspace(1) %s, ptr addrspace(1) %o, i32 %i) {
entry:
  %c = icmp ult i32 %i, 2
  br i1 %c, label %x, label %y
x:
  %a = getelementptr inbounds %struct.Args, ptr addrspace(1) %s, i64 0, i32 1, i32 %i
  br label %join
y:
  %b = getelementptr inbounds %struct.Args, ptr addrspace(1) %s, i64 0, i32 2
  br label %join
join:
  %p = phi ptr addrspace(1) [ %a, %x ], [ %b, %y ]
  %t = load ptr addrspace(1), ptr addrspace(1) %p, align 8
  %null = call i1 @air.is_null_texture_2d(ptr addrspace(1) %t)
  %z = zext i1 %null to i32
  store i32 %z, ptr addrspace(1) %o, align 4
  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %t, i32 0)
  %next = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %w, ptr addrspace(1) %next, align 4
  ret void
}

declare i1 @air.is_null_texture_2d(ptr addrspace(1))
declare i32 @air.get_width_texture_2d(ptr addrspace(1), i32)

!air.kernel = !{!0}
!0 = !{ptr @field_phi, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5}
!3 = !{i32 0, !"air.indirect_buffer", !"air.buffer_size", i32 32, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 1, !"air.struct_type_info", !6, !"air.arg_type_size", i32 32, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"Args", !"air.arg_name", !"s"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!5 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!6 = !{i32 0, i32 8, i32 0, !"ulong", !"prefix", i32 8, i32 16, i32 0, !"array<texture2d<float, sample>, 2>", !"a", !"air.indirect_argument", !7, i32 24, i32 8, i32 0, !"texture2d<float, sample>", !"b", !"air.indirect_argument", !8}
!7 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 2, !"air.sample", !"air.arg_type_name", !"array<texture2d<float, sample>, 2>", !"air.arg_name", !"a"}
!8 = !{i32 1, !"air.texture", !"air.location_index", i32 2, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"b"}

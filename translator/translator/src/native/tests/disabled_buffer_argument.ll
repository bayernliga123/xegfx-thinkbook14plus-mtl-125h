target triple = "air64_v28-apple-macosx26.5.0"

%Args = type { ptr addrspace(1) }

define internal fastcc void @add(ptr addrspace(1) noundef %p, ptr addrspace(1) noundef %out, i64 %i) #1 {
entry:
  %q = getelementptr inbounds float, ptr addrspace(1) %p, i64 %i
  br label %loop
loop:
  %cur = phi ptr addrspace(1) [ %q, %entry ], [ %next, %loop ]
  %n = phi i32 [ 0, %entry ], [ %n1, %loop ]
  %v = load float, ptr addrspace(1) %cur, align 4
  %o = getelementptr inbounds float, ptr addrspace(1) %out, i64 %i
  store float %v, ptr addrspace(1) %o, align 4
  %next = getelementptr inbounds float, ptr addrspace(1) %cur, i64 1
  %n1 = add i32 %n, 1
  %done = icmp eq i32 %n1, 4
  br i1 %done, label %end, label %loop
end:
  ret void
}

define void @k(ptr addrspace(1) noundef %on, ptr addrspace(1) noundef %off, ptr addrspace(2) %args, ptr addrspace(1) %out, i32 %i) #0 {
entry:
  %field = getelementptr inbounds %Args, ptr addrspace(2) %args, i64 0, i32 0
  %extra = load ptr addrspace(1), ptr addrspace(2) %field, align 8
  %wide = zext i32 %i to i64
  tail call fastcc void @add(ptr addrspace(1) noundef %extra, ptr addrspace(1) noundef %out, i64 %wide)
  tail call fastcc void @add(ptr addrspace(1) noundef %on, ptr addrspace(1) noundef %out, i64 %wide)
  %c = icmp eq i32 %i, 77
  br i1 %c, label %then, label %end
then:
  tail call fastcc void @add(ptr addrspace(1) noundef %off, ptr addrspace(1) noundef %out, i64 %wide)
  br label %end
end:
  ret void
}

attributes #0 = { convergent nounwind }
attributes #1 = { convergent noinline nounwind }

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6, !7}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"on"}
!4 = !{i32 1, !"air.function_constant_disabled", !8, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"off"}
!5 = !{i32 2, !"air.indirect_buffer", !"air.buffer_size", i32 8, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !9, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"Args", !"air.arg_name", !"args"}
!6 = !{i32 3, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"out"}
!7 = !{i32 4, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!8 = !{ptr addrspace(2) @gate, !"bool", !"gate"}
!9 = !{i32 0, i32 8, i32 0, !"float", !"extra", !"air.indirect_argument", !10}
!10 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"extra"}

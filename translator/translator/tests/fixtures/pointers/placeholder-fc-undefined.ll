@fc.MTL_FC_INIT_0_b = internal addrspace(2) externally_initialized constant i8 undef, section "air.fc_initializer"
declare i1 @air.is_function_constant_defined(ptr addrspace(2))
define void @k(ptr addrspace(1) %out, i32 %i) {
  %on = call i1 @air.is_function_constant_defined(ptr addrspace(2) @fc.MTL_FC_INIT_0_b)
  br i1 %on, label %dead, label %exit
dead:
  %p = inttoptr i64 0 to ptr addrspace(2)
  %v = load i32, ptr addrspace(2) %p, align 4
  store i32 %v, ptr addrspace(1) %out, align 4
  br label %exit
exit:
  store i32 3, ptr addrspace(1) %out, align 4
  ret void
}

!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!10 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!11 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!air.function_constants = !{!20}
!20 = !{ptr addrspace(2) @fc.MTL_FC_INIT_0_b, !"air.arg_type_name", !"bool", !"air.arg_name", !"on", i32 0}

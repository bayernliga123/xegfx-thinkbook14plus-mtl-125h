@flag.MTL_FC_INIT_0_b = internal addrspace(2) externally_initialized constant i8 undef, section "air.fc_initializer", align 1

declare i1 @air.is_function_constant_defined(ptr addrspace(2))

define void @k(ptr addrspace(1) %out, i32 %i) {
  %on = call i1 @air.is_function_constant_defined(ptr addrspace(2) @flag.MTL_FC_INIT_0_b)
  br i1 %on, label %write, label %exit
write:
  store i32 %i, ptr addrspace(1) %out, align 4
  br label %exit
exit:
  ret void
}

!air.kernel = !{!0}
!air.function_constants = !{!5}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
!4 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!5 = !{ptr addrspace(2) @flag.MTL_FC_INIT_0_b, !"bool", !"flag", i32 0, i1 false}

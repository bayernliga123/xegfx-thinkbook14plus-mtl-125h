; Only bytes 4..7 are touched. The declared array needs 512 * 36 bytes.
target triple = "air64-apple-macosx14.0.0"
%Rec = type { i32, [2 x [4 x i32]] }
define void @k(ptr addrspace(3) %tg, i32 %i) {
entry:
  %p = getelementptr inbounds %Rec, ptr addrspace(3) %tg, i32 0, i32 1, i32 0, i32 0
  store i32 %i, ptr addrspace(3) %p, align 4
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 3, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"tg"}
!4 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

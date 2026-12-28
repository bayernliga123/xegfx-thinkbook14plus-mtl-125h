%T = type { [2 x float], <3 x float>, [3 x i8], [13 x i8] }
@t = internal addrspace(2) constant [3 x { [2 x float], <3 x float>, [3 x i8] }] [{ [2 x float], <3 x float>, [3 x i8] } { [2 x float] [float 1.0, float 2.0], <3 x float> <float 3.0, float 4.0, float 5.0>, [3 x i8] c"\01\00\00" }, { [2 x float], <3 x float>, [3 x i8] } { [2 x float] [float 5.0, float 1.5], <3 x float> <float 6.0, float 7.0, float 8.0>, [3 x i8] c"\01\01\01" }, { [2 x float], <3 x float>, [3 x i8] } { [2 x float] [float 6.0, float 1.0], <3 x float> <float 4.0, float 6.0, float 5.0>, [3 x i8] zeroinitializer }], align 16
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %o, ptr addrspace(2) %c) {
entry:
  %i = load i32, ptr addrspace(2) %c, align 4
  %x = zext i32 %i to i64
  %q = getelementptr inbounds [3 x { [2 x float], <3 x float>, [3 x i8] }], ptr addrspace(2) @t, i64 0, i64 %x
  %v = call fastcc float @h(ptr addrspace(2) %q)
  %v2 = call fastcc float @h(ptr addrspace(2) %c)
  %w = fadd float %v, %v2
  store float %w, ptr addrspace(1) %o, align 4
  ret void
}
define internal fastcc float @h(ptr addrspace(2) %q) #0 {
entry:
  %g = load float, ptr addrspace(2) %q, align 4
  %cc = fcmp ogt float %g, 0.0
  br i1 %cc, label %yes, label %no
no:
  ret float 0.0
yes:
  %p = getelementptr inbounds %T, ptr addrspace(2) %q, i64 0, i32 1
  %d = load <3 x float>, ptr addrspace(2) %p, align 16
  %e = extractelement <3 x float> %d, i64 0
  ret float %e
}
attributes #0 = { noinline }
!air.kernel = !{!14}
!14 = !{ptr @k, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"o"}
!19 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"c"}

target triple = "air64_v28-apple-macosx26.7.0"

%struct.S = type { [2 x i32], i32, i32 }

define void @q5(ptr addrspace(1) %b, ptr addrspace(1) %o, ptr addrspace(2) %c) {
entry:
  %l = alloca [2 x %struct.S], align 4
  %s0 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 0
  %v0 = load i32, ptr addrspace(1) %s0, align 4
  %d0 = getelementptr inbounds [2 x %struct.S], ptr %l, i64 0, i64 0, i32 0, i64 0
  store i32 %v0, ptr %d0, align 4
  %s1 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 1
  %v1 = load i32, ptr addrspace(1) %s1, align 4
  %d1 = getelementptr inbounds [2 x %struct.S], ptr %l, i64 0, i64 0, i32 0, i64 1
  store i32 %v1, ptr %d1, align 4
  %s2 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 2
  %v2 = load i32, ptr addrspace(1) %s2, align 4
  %d2 = getelementptr inbounds [2 x %struct.S], ptr %l, i64 0, i64 0, i32 1
  store i32 %v2, ptr %d2, align 4
  %s3 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 3
  %v3 = load i32, ptr addrspace(1) %s3, align 4
  %d3 = getelementptr inbounds [2 x %struct.S], ptr %l, i64 0, i64 0, i32 2
  store i32 %v3, ptr %d3, align 4
  %s4 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 4
  %v4 = load i32, ptr addrspace(1) %s4, align 4
  %d4 = getelementptr inbounds [2 x %struct.S], ptr %l, i64 0, i64 1, i32 0, i64 0
  store i32 %v4, ptr %d4, align 4
  %s5 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 5
  %v5 = load i32, ptr addrspace(1) %s5, align 4
  %d5 = getelementptr inbounds [2 x %struct.S], ptr %l, i64 0, i64 1, i32 0, i64 1
  store i32 %v5, ptr %d5, align 4
  %s6 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 6
  %v6 = load i32, ptr addrspace(1) %s6, align 4
  %d6 = getelementptr inbounds [2 x %struct.S], ptr %l, i64 0, i64 1, i32 1
  store i32 %v6, ptr %d6, align 4
  %s7 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 7
  %v7 = load i32, ptr addrspace(1) %s7, align 4
  %d7 = getelementptr inbounds [2 x %struct.S], ptr %l, i64 0, i64 1, i32 2
  store i32 %v7, ptr %d7, align 4
  %call = call fastcc i32 @f(ptr %l)
  store i32 %call, ptr addrspace(1) %o, align 4
  %r1 = getelementptr inbounds [2 x %struct.S], ptr %l, i64 0, i64 0, i32 2
  %w1 = load i32, ptr %r1, align 4
  %o1 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %w1, ptr addrspace(1) %o1, align 4
  %r2 = getelementptr inbounds [2 x %struct.S], ptr %l, i64 0, i64 1, i32 2
  %w2 = load i32, ptr %r2, align 4
  %o2 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 2
  store i32 %w2, ptr addrspace(1) %o2, align 4
  %r3 = getelementptr inbounds [2 x %struct.S], ptr %l, i64 0, i64 0, i32 1
  %w3 = load i32, ptr %r3, align 4
  %o3 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 3
  store i32 %w3, ptr addrspace(1) %o3, align 4
  ret void
}

define internal fastcc i32 @f(ptr %p) noinline {
entry:
  %m0 = getelementptr inbounds [2 x i32], ptr %p, i64 0, i64 1
  %a = load i32, ptr %m0, align 4
  %n = add i32 %a, 9
  %m2 = getelementptr inbounds %struct.S, ptr %p, i64 0, i32 2
  store i32 %n, ptr %m2, align 4
  %q1 = getelementptr inbounds %struct.S, ptr %p, i64 0, i32 1
  %e = load i32, ptr %q1, align 4
  %t = shl i32 %a, 1
  %s = add i32 %t, %e
  ret i32 %s
}

!air.kernel = !{!0}
!0 = !{ptr @q5, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!5 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}

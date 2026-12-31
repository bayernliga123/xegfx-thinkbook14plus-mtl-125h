; A kernel made from a template: threadgroup records walked in bytes by a size from a constant table, written as a record
; that a private helper returns, read back as a vector and as words.
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.0.0"

@group = internal addrspace(3) global [32 x { <4 x i32> }] undef
@size = local_unnamed_addr addrspace(2) constant i32 16, align 4

define private { <4 x i32> } @"#record"(<4 x i32> %v) {
entry:
  %r = insertvalue { <4 x i32> } undef, <4 x i32> %v, 0
  ret { <4 x i32> } %r
}

define void @put(ptr addrspace(1) %b, i32 %from, i32 %last, ptr addrspace(3) %p) {
entry:
  %w = zext i32 %from to i64
  %b0 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %w
  %x = load i32, ptr addrspace(1) %b0, align 4
  %b1 = getelementptr inbounds i32, ptr addrspace(1) %b0, i64 1
  %y = load i32, ptr addrspace(1) %b1, align 4
  %b2 = getelementptr inbounds i32, ptr addrspace(1) %b0, i64 2
  %z = load i32, ptr addrspace(1) %b2, align 4
  %v0 = insertelement <4 x i32> undef, i32 %x, i32 0
  %v1 = insertelement <4 x i32> %v0, i32 %y, i32 1
  %v2 = insertelement <4 x i32> %v1, i32 %z, i32 2
  %v3 = insertelement <4 x i32> %v2, i32 %last, i32 3
  %r = call { <4 x i32> } @"#record"(<4 x i32> %v3)
  %q = getelementptr { <4 x i32> }, ptr addrspace(3) %p, i32 0
  store { <4 x i32> } %r, ptr addrspace(3) %q, align 16
  ret void
}

define void @body(ptr addrspace(1) %b, ptr addrspace(1) %o, ptr addrspace(2) %c, ptr addrspace(3) %g) {
entry:
  %first = load i32, ptr addrspace(1) %b, align 4
  %last = load i32, ptr addrspace(2) %c, align 4
  %i = add i32 %first, -99
  %s = load i32, ptr addrspace(2) @size, align 4
  %n1 = mul i32 %s, %i
  %w1 = zext i32 %n1 to i64
  %p1 = getelementptr inbounds i8, ptr addrspace(3) %g, i64 %w1
  call void @put(ptr addrspace(1) %b, i32 1, i32 %last, ptr addrspace(3) %p1)
  %j = add i32 %i, 1
  %n2 = mul i32 %s, %j
  %w2 = zext i32 %n2 to i64
  %p2 = getelementptr inbounds i8, ptr addrspace(3) %g, i64 %w2
  call void @put(ptr addrspace(1) %b, i32 4, i32 %last, ptr addrspace(3) %p2)
  %m = getelementptr { <4 x i32> }, ptr addrspace(3) %p1, i32 0, i32 0
  %v = load <4 x i32>, ptr addrspace(3) %m, align 16
  %vw = extractelement <4 x i32> %v, i32 3
  %vx = extractelement <4 x i32> %v, i32 0
  %t1 = getelementptr inbounds i32, ptr addrspace(3) %p2, i64 1
  %y = load i32, ptr addrspace(3) %t1, align 4
  %t2 = getelementptr inbounds i8, ptr addrspace(3) %p2, i64 8
  %z = load i32, ptr addrspace(3) %t2, align 4
  store i32 %vw, ptr addrspace(1) %o, align 4
  %o1 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %vx, ptr addrspace(1) %o1, align 4
  %o2 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 2
  store i32 %y, ptr addrspace(1) %o2, align 4
  %o3 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 3
  store i32 %z, ptr addrspace(1) %o3, align 4
  ret void
}

define void @t6(ptr addrspace(1) %b, ptr addrspace(1) %o, ptr addrspace(2) %c) {
entry:
  call void @body(ptr addrspace(1) %b, ptr addrspace(1) %o, ptr addrspace(2) %c, ptr addrspace(3) @group)
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @t6, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!5 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}

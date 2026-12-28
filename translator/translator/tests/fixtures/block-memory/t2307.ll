; t2307
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

define ptr addrspace(1) @get_t2307(ptr %x, ptr %y, i32 %c) {
  %z = icmp eq i32 %c, 0
  %s = select i1 %z, ptr %x, ptr %y
  %p = load ptr addrspace(1), ptr %s, align 8
  ret ptr addrspace(1) %p
}
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %m = and i32 %i, 7
  %z = zext i32 %m to i64
  %w1 = load i32, ptr addrspace(1) %b, align 4
  %bb = and i32 %w1, 1
  %cond = icmp eq i32 %bb, 0
  %b2v = and i32 %w1, 2
  %c2 = icmp eq i32 %b2v, 0
  %one = zext i32 %bb to i64
  %t = alloca [3 x ptr addrspace(1)], align 8
  %t0 = getelementptr [3 x ptr addrspace(1)], ptr %t, i64 0, i64 0
  %t1 = getelementptr [3 x ptr addrspace(1)], ptr %t, i64 0, i64 1
  %t2 = getelementptr [3 x ptr addrspace(1)], ptr %t, i64 0, i64 2
  %a2 = getelementptr i32, ptr addrspace(1) %a, i64 2
  %b2 = getelementptr i32, ptr addrspace(1) %b, i64 3
  %a5 = getelementptr i32, ptr addrspace(1) %a, i64 5
  store ptr addrspace(1) %a2, ptr %t0, align 8
  store ptr addrspace(1) %b2, ptr %t1, align 8
  store ptr addrspace(1) %a5, ptr %t2, align 8
  %r = call ptr addrspace(1) @get_t2307(ptr %t0, ptr %t1, i32 %bb)
  %v = load i32, ptr addrspace(1) %r, align 4
  %o0 = getelementptr i32, ptr addrspace(1) %out, i64 0
  store i32 %v, ptr addrspace(1) %o0, align 4

  ret void
}

!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11, !12, !90}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!10 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"a"}
!11 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"b"}
!12 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 64, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}
!90 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

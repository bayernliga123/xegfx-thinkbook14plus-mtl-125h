; t2801
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %arr = alloca [4 x i32], align 8
  %n0 = getelementptr [4 x i32], ptr %arr, i64 0, i64 0
  store i32 7, ptr %n0, align 4
  %n1 = getelementptr [4 x i32], ptr %arr, i64 0, i64 1
  store i32 7, ptr %n1, align 4
  %n2 = getelementptr [4 x i32], ptr %arr, i64 0, i64 2
  store i32 7, ptr %n2, align 4
  %n3 = getelementptr [4 x i32], ptr %arr, i64 0, i64 3
  store i32 7, ptr %n3, align 4
  call void @llvm.memcpy.p0.p1.i64(ptr %arr, ptr addrspace(1) %a, i64 6, i1 false)
  %r0 = getelementptr [4 x i32], ptr %arr, i64 0, i64 0
  %v0 = load i32, ptr %r0, align 4
  %o0 = getelementptr i32, ptr addrspace(1) %out, i64 0
  store i32 %v0, ptr addrspace(1) %o0, align 4
  %r1 = getelementptr [4 x i32], ptr %arr, i64 0, i64 1
  %v1 = load i32, ptr %r1, align 4
  %o1 = getelementptr i32, ptr addrspace(1) %out, i64 1
  store i32 %v1, ptr addrspace(1) %o1, align 4
  %r2 = getelementptr [4 x i32], ptr %arr, i64 0, i64 2
  %v2 = load i32, ptr %r2, align 4
  %o2 = getelementptr i32, ptr addrspace(1) %out, i64 2
  store i32 %v2, ptr addrspace(1) %o2, align 4
  %r3 = getelementptr [4 x i32], ptr %arr, i64 0, i64 3
  %v3 = load i32, ptr %r3, align 4
  %o3 = getelementptr i32, ptr addrspace(1) %out, i64 3
  store i32 %v3, ptr addrspace(1) %o3, align 4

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

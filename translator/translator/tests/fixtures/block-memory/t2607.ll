; t2607
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)
declare void @llvm.memset.p3.i64(ptr addrspace(3), i8, i64, i1)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %s = alloca [3 x [4 x i32]], align 4
  %aps0 = getelementptr i32, ptr addrspace(1) %a, i64 0
  %avs0 = load i32, ptr addrspace(1) %aps0, align 4
  %ips0 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 0, i64 0
  store i32 %avs0, ptr %ips0, align 4
  %aps1 = getelementptr i32, ptr addrspace(1) %a, i64 1
  %avs1 = load i32, ptr addrspace(1) %aps1, align 4
  %ips1 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 0, i64 1
  store i32 %avs1, ptr %ips1, align 4
  %aps2 = getelementptr i32, ptr addrspace(1) %a, i64 2
  %avs2 = load i32, ptr addrspace(1) %aps2, align 4
  %ips2 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 0, i64 2
  store i32 %avs2, ptr %ips2, align 4
  %aps3 = getelementptr i32, ptr addrspace(1) %a, i64 3
  %avs3 = load i32, ptr addrspace(1) %aps3, align 4
  %ips3 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 0, i64 3
  store i32 %avs3, ptr %ips3, align 4
  %aps4 = getelementptr i32, ptr addrspace(1) %a, i64 4
  %avs4 = load i32, ptr addrspace(1) %aps4, align 4
  %ips4 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 1, i64 0
  store i32 %avs4, ptr %ips4, align 4
  %aps5 = getelementptr i32, ptr addrspace(1) %a, i64 5
  %avs5 = load i32, ptr addrspace(1) %aps5, align 4
  %ips5 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 1, i64 1
  store i32 %avs5, ptr %ips5, align 4
  %aps6 = getelementptr i32, ptr addrspace(1) %a, i64 6
  %avs6 = load i32, ptr addrspace(1) %aps6, align 4
  %ips6 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 1, i64 2
  store i32 %avs6, ptr %ips6, align 4
  %aps7 = getelementptr i32, ptr addrspace(1) %a, i64 7
  %avs7 = load i32, ptr addrspace(1) %aps7, align 4
  %ips7 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 1, i64 3
  store i32 %avs7, ptr %ips7, align 4
  %aps8 = getelementptr i32, ptr addrspace(1) %a, i64 8
  %avs8 = load i32, ptr addrspace(1) %aps8, align 4
  %ips8 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 2, i64 0
  store i32 %avs8, ptr %ips8, align 4
  %aps9 = getelementptr i32, ptr addrspace(1) %a, i64 9
  %avs9 = load i32, ptr addrspace(1) %aps9, align 4
  %ips9 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 2, i64 1
  store i32 %avs9, ptr %ips9, align 4
  %aps10 = getelementptr i32, ptr addrspace(1) %a, i64 10
  %avs10 = load i32, ptr addrspace(1) %aps10, align 4
  %ips10 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 2, i64 2
  store i32 %avs10, ptr %ips10, align 4
  %aps11 = getelementptr i32, ptr addrspace(1) %a, i64 11
  %avs11 = load i32, ptr addrspace(1) %aps11, align 4
  %ips11 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 2, i64 3
  store i32 %avs11, ptr %ips11, align 4
  %p = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 1, i64 0
  call void @llvm.memcpy.p0.p1.i64(ptr %p, ptr addrspace(1) %b, i64 32, i1 false)
  %r0 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 0, i64 0
  %v0 = load i32, ptr %r0, align 4
  %o0 = getelementptr i32, ptr addrspace(1) %out, i64 0
  store i32 %v0, ptr addrspace(1) %o0, align 4
  %r1 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 0, i64 1
  %v1 = load i32, ptr %r1, align 4
  %o1 = getelementptr i32, ptr addrspace(1) %out, i64 1
  store i32 %v1, ptr addrspace(1) %o1, align 4
  %r2 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 0, i64 2
  %v2 = load i32, ptr %r2, align 4
  %o2 = getelementptr i32, ptr addrspace(1) %out, i64 2
  store i32 %v2, ptr addrspace(1) %o2, align 4
  %r3 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 0, i64 3
  %v3 = load i32, ptr %r3, align 4
  %o3 = getelementptr i32, ptr addrspace(1) %out, i64 3
  store i32 %v3, ptr addrspace(1) %o3, align 4
  %r4 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 1, i64 0
  %v4 = load i32, ptr %r4, align 4
  %o4 = getelementptr i32, ptr addrspace(1) %out, i64 4
  store i32 %v4, ptr addrspace(1) %o4, align 4
  %r5 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 1, i64 1
  %v5 = load i32, ptr %r5, align 4
  %o5 = getelementptr i32, ptr addrspace(1) %out, i64 5
  store i32 %v5, ptr addrspace(1) %o5, align 4
  %r6 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 1, i64 2
  %v6 = load i32, ptr %r6, align 4
  %o6 = getelementptr i32, ptr addrspace(1) %out, i64 6
  store i32 %v6, ptr addrspace(1) %o6, align 4
  %r7 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 1, i64 3
  %v7 = load i32, ptr %r7, align 4
  %o7 = getelementptr i32, ptr addrspace(1) %out, i64 7
  store i32 %v7, ptr addrspace(1) %o7, align 4
  %r8 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 2, i64 0
  %v8 = load i32, ptr %r8, align 4
  %o8 = getelementptr i32, ptr addrspace(1) %out, i64 8
  store i32 %v8, ptr addrspace(1) %o8, align 4
  %r9 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 2, i64 1
  %v9 = load i32, ptr %r9, align 4
  %o9 = getelementptr i32, ptr addrspace(1) %out, i64 9
  store i32 %v9, ptr addrspace(1) %o9, align 4
  %r10 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 2, i64 2
  %v10 = load i32, ptr %r10, align 4
  %o10 = getelementptr i32, ptr addrspace(1) %out, i64 10
  store i32 %v10, ptr addrspace(1) %o10, align 4
  %r11 = getelementptr [3 x [4 x i32]], ptr %s, i64 0, i64 2, i64 3
  %v11 = load i32, ptr %r11, align 4
  %o11 = getelementptr i32, ptr addrspace(1) %out, i64 11
  store i32 %v11, ptr addrspace(1) %o11, align 4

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

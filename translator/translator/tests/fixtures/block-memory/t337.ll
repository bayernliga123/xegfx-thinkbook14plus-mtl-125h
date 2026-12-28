; t337
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1)
declare void @llvm.memmove.p0.p0.i64(ptr, ptr, i64, i1)
declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %arr = alloca [8 x i32], align 8
  %sp0 = getelementptr i32, ptr addrspace(1) %a, i64 0
  %sv0 = load i32, ptr addrspace(1) %sp0, align 4
  %dp0 = getelementptr [8 x i32], ptr %arr, i64 0, i64 0
  store i32 %sv0, ptr %dp0, align 4
  %sp1 = getelementptr i32, ptr addrspace(1) %a, i64 1
  %sv1 = load i32, ptr addrspace(1) %sp1, align 4
  %dp1 = getelementptr [8 x i32], ptr %arr, i64 0, i64 1
  store i32 %sv1, ptr %dp1, align 4
  %sp2 = getelementptr i32, ptr addrspace(1) %a, i64 2
  %sv2 = load i32, ptr addrspace(1) %sp2, align 4
  %dp2 = getelementptr [8 x i32], ptr %arr, i64 0, i64 2
  store i32 %sv2, ptr %dp2, align 4
  %sp3 = getelementptr i32, ptr addrspace(1) %a, i64 3
  %sv3 = load i32, ptr addrspace(1) %sp3, align 4
  %dp3 = getelementptr [8 x i32], ptr %arr, i64 0, i64 3
  store i32 %sv3, ptr %dp3, align 4
  %sp4 = getelementptr i32, ptr addrspace(1) %a, i64 4
  %sv4 = load i32, ptr addrspace(1) %sp4, align 4
  %dp4 = getelementptr [8 x i32], ptr %arr, i64 0, i64 4
  store i32 %sv4, ptr %dp4, align 4
  %sp5 = getelementptr i32, ptr addrspace(1) %a, i64 5
  %sv5 = load i32, ptr addrspace(1) %sp5, align 4
  %dp5 = getelementptr [8 x i32], ptr %arr, i64 0, i64 5
  store i32 %sv5, ptr %dp5, align 4
  %sp6 = getelementptr i32, ptr addrspace(1) %a, i64 6
  %sv6 = load i32, ptr addrspace(1) %sp6, align 4
  %dp6 = getelementptr [8 x i32], ptr %arr, i64 0, i64 6
  store i32 %sv6, ptr %dp6, align 4
  %sp7 = getelementptr i32, ptr addrspace(1) %a, i64 7
  %sv7 = load i32, ptr addrspace(1) %sp7, align 4
  %dp7 = getelementptr [8 x i32], ptr %arr, i64 0, i64 7
  store i32 %sv7, ptr %dp7, align 4
  %m = and i32 %i, 3
  %z = zext i32 %m to i64
  %d = getelementptr [8 x i32], ptr %arr, i64 0, i64 %z
  call void @llvm.memcpy.p0.p1.i64(ptr %d, ptr addrspace(1) %b, i64 16, i1 false)
  %rp0 = getelementptr [8 x i32], ptr %arr, i64 0, i64 0
  %rv0 = load i32, ptr %rp0, align 4
  %o0 = getelementptr i32, ptr addrspace(1) %out, i64 0
  store i32 %rv0, ptr addrspace(1) %o0, align 4
  %rp1 = getelementptr [8 x i32], ptr %arr, i64 0, i64 1
  %rv1 = load i32, ptr %rp1, align 4
  %o1 = getelementptr i32, ptr addrspace(1) %out, i64 1
  store i32 %rv1, ptr addrspace(1) %o1, align 4
  %rp2 = getelementptr [8 x i32], ptr %arr, i64 0, i64 2
  %rv2 = load i32, ptr %rp2, align 4
  %o2 = getelementptr i32, ptr addrspace(1) %out, i64 2
  store i32 %rv2, ptr addrspace(1) %o2, align 4
  %rp3 = getelementptr [8 x i32], ptr %arr, i64 0, i64 3
  %rv3 = load i32, ptr %rp3, align 4
  %o3 = getelementptr i32, ptr addrspace(1) %out, i64 3
  store i32 %rv3, ptr addrspace(1) %o3, align 4
  %rp4 = getelementptr [8 x i32], ptr %arr, i64 0, i64 4
  %rv4 = load i32, ptr %rp4, align 4
  %o4 = getelementptr i32, ptr addrspace(1) %out, i64 4
  store i32 %rv4, ptr addrspace(1) %o4, align 4
  %rp5 = getelementptr [8 x i32], ptr %arr, i64 0, i64 5
  %rv5 = load i32, ptr %rp5, align 4
  %o5 = getelementptr i32, ptr addrspace(1) %out, i64 5
  store i32 %rv5, ptr addrspace(1) %o5, align 4
  %rp6 = getelementptr [8 x i32], ptr %arr, i64 0, i64 6
  %rv6 = load i32, ptr %rp6, align 4
  %o6 = getelementptr i32, ptr addrspace(1) %out, i64 6
  store i32 %rv6, ptr addrspace(1) %o6, align 4
  %rp7 = getelementptr [8 x i32], ptr %arr, i64 0, i64 7
  %rv7 = load i32, ptr %rp7, align 4
  %o7 = getelementptr i32, ptr addrspace(1) %out, i64 7
  store i32 %rv7, ptr addrspace(1) %o7, align 4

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

; t1640
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %s = alloca [4 x { i32, i16, i8 }], align 4
  %src = getelementptr i8, ptr addrspace(1) %a, i64 8
  call void @llvm.memcpy.p0.p1.i64(ptr %s, ptr addrspace(1) %src, i64 32, i1 false)
  %m = and i32 %i, 3
  %z = zext i32 %m to i64
  %f0 = getelementptr [4 x { i32, i16, i8 }], ptr %s, i64 0, i64 %z, i32 0
  %f1 = getelementptr [4 x { i32, i16, i8 }], ptr %s, i64 0, i64 %z, i32 1
  %f2 = getelementptr [4 x { i32, i16, i8 }], ptr %s, i64 0, i64 %z, i32 2
  %v0 = load i32, ptr %f0, align 4
  %v1 = load i16, ptr %f1, align 2
  %v2 = load i8, ptr %f2, align 1
  %z1 = zext i16 %v1 to i32
  %z2 = zext i8 %v2 to i32
  %o0 = getelementptr i32, ptr addrspace(1) %out, i64 0
  store i32 %v0, ptr addrspace(1) %o0, align 4
  %o1 = getelementptr i32, ptr addrspace(1) %out, i64 1
  store i32 %z1, ptr addrspace(1) %o1, align 4
  %o2 = getelementptr i32, ptr addrspace(1) %out, i64 2
  store i32 %z2, ptr addrspace(1) %o2, align 4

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

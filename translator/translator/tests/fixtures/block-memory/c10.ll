; c10: known local, memset 0x3c over first 10 bytes; out[0..2] = local[0..2], out[3] = untouched local[3] + local[0]
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)
declare void @llvm.memset.p3.i64(ptr addrspace(3), i8, i64, i1)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %s = alloca [4 x i32], align 4
  %pf0 = getelementptr [4 x i32], ptr %s, i64 0, i64 0
  store i32 1431654400, ptr %pf0, align 4
  %pf1 = getelementptr [4 x i32], ptr %s, i64 0, i64 1
  store i32 1448497409, ptr %pf1, align 4
  %pf2 = getelementptr [4 x i32], ptr %s, i64 0, i64 2
  store i32 1465340418, ptr %pf2, align 4
  %pf3 = getelementptr [4 x i32], ptr %s, i64 0, i64 3
  store i32 1492183427, ptr %pf3, align 4
  call void @llvm.memset.p0.i64(ptr %s, i8 60, i64 10, i1 false)
  %rp0 = getelementptr [4 x i32], ptr %s, i64 0, i64 0
  %rv0 = load i32, ptr %rp0, align 4
  %ro0 = getelementptr i32, ptr addrspace(1) %out, i64 0
  store i32 %rv0, ptr addrspace(1) %ro0, align 4
  %rp1 = getelementptr [4 x i32], ptr %s, i64 0, i64 1
  %rv1 = load i32, ptr %rp1, align 4
  %ro1 = getelementptr i32, ptr addrspace(1) %out, i64 1
  store i32 %rv1, ptr addrspace(1) %ro1, align 4
  %rp2 = getelementptr [4 x i32], ptr %s, i64 0, i64 2
  %rv2 = load i32, ptr %rp2, align 4
  %ro2 = getelementptr i32, ptr addrspace(1) %out, i64 2
  store i32 %rv2, ptr addrspace(1) %ro2, align 4
  %up = getelementptr [4 x i32], ptr %s, i64 0, i64 3
  %uv = load i32, ptr %up, align 4
  %us = add i32 %uv, %rv0
  %uo = getelementptr i32, ptr addrspace(1) %out, i64 3
  store i32 %us, ptr addrspace(1) %uo, align 4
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

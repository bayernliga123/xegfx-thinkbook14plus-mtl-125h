; case18: out[0] = a[(i&15)+(i&7)] + a[(i&15)+((i>>3)&7)] via memcpy to local array
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %arr = alloca [8 x i32], align 4
  %off = and i32 %i, 15
  %off64 = sext i32 %off to i64
  %src = getelementptr i32, ptr addrspace(1) %a, i64 %off64
  call void @llvm.memcpy.p0.p1.i64(ptr align 4 %arr, ptr addrspace(1) align 4 %src, i64 32, i1 false)
  %idx1 = and i32 %i, 7
  %idx164 = zext i32 %idx1 to i64
  %p1 = getelementptr [8 x i32], ptr %arr, i64 0, i64 %idx164
  %v1 = load i32, ptr %p1, align 4
  %sh = lshr i32 %i, 3
  %idx2 = and i32 %sh, 7
  %idx264 = zext i32 %idx2 to i64
  %p2 = getelementptr [8 x i32], ptr %arr, i64 0, i64 %idx264
  %v2 = load i32, ptr %p2, align 4
  %res = add i32 %v1, %v2
  store i32 %res, ptr addrspace(1) %out, align 4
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
!12 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}

!90 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

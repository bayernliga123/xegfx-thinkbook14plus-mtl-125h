; phi of two dynamic word-aligned workgroup i8 geps falls back to Private zero pointer and loads 0
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

@g = internal addrspace(3) global [16 x i32] undef, align 4
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %m = and i32 %i, 7
  %k = sub i32 %m, 3
  %b0 = and i32 %i, 1
  %cond = icmp eq i32 %b0, 0
  br label %fill
fill:
  %j = phi i32 [ 0, %entry ], [ %nj, %fill ]
  %jz = zext i32 %j to i64
  %src = getelementptr i32, ptr addrspace(1) %a, i64 %jz
  %sv = load i32, ptr addrspace(1) %src, align 4
  %dst = getelementptr [16 x i32], ptr addrspace(3) @g, i64 0, i64 %jz
  store i32 %sv, ptr addrspace(3) %dst, align 4
  %nj = add i32 %j, 1
  %c = icmp ult i32 %nj, 16
  br i1 %c, label %fill, label %done
done:
  %mid = getelementptr [16 x i32], ptr addrspace(3) @g, i64 0, i64 8
  %p = getelementptr i32, ptr addrspace(3) %mid, i32 %k
  br i1 %cond, label %L, label %R
L:
  %q1 = getelementptr i8, ptr addrspace(3) %p, i64 -4
  br label %merge
R:
  %q2 = getelementptr i8, ptr addrspace(3) %p, i64 4
  br label %merge
merge:
  %r = phi ptr addrspace(3) [ %q1, %L ], [ %q2, %R ]
  %w = load i8, ptr addrspace(3) %r, align 1
  %wz = zext i8 %w to i32
  %o0 = getelementptr i32, ptr addrspace(1) %out, i64 0
  store i32 %wz, ptr addrspace(1) %o0, align 4
  %v = load i32, ptr addrspace(3) %p, align 4
  %o1 = getelementptr i32, ptr addrspace(1) %out, i64 1
  store i32 %v, ptr addrspace(1) %o1, align 4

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

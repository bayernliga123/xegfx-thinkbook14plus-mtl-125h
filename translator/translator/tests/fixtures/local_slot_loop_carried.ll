; The address is computed again in every iteration and stored only in the first, so later loads see the first one.
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"
define internal void @setif(ptr %h, ptr addrspace(1) %v, i1 %c) {
entry:
  br i1 %c, label %st, label %done
st:
  %f = getelementptr inbounds { ptr addrspace(1) }, ptr %h, i64 0, i32 0
  store ptr addrspace(1) %v, ptr %f, align 8
  br label %done
done:
  ret void
}

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %h = alloca { ptr addrspace(1) }, align 8
  %f = getelementptr inbounds { ptr addrspace(1) }, ptr %h, i64 0, i32 0
  br label %loop
loop:
  %j = phi i32 [ 0, %entry ], [ %jn, %loop ]
  %s = phi i32 [ 0, %entry ], [ %sn, %loop ]
  %j64 = zext i32 %j to i64
  %v = getelementptr inbounds i32, ptr addrspace(1) %a, i64 %j64
  %c = icmp eq i32 %j, 0
  call void @setif(ptr %h, ptr addrspace(1) %v, i1 %c)
  %p = load ptr addrspace(1), ptr %f, align 8
  %x = load i32, ptr addrspace(1) %p, align 4
  %s3 = mul i32 %s, 31
  %sn = add i32 %s3, %x
  %jn = add i32 %j, 1
  %e = icmp eq i32 %jn, 4
  br i1 %e, label %exit, label %loop
exit:
  store i32 %sn, ptr addrspace(1) %out, align 4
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

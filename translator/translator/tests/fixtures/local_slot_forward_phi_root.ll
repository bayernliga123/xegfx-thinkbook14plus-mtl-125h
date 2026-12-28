; Three pointer phis over two arrays: a phi that reads a later one over the back edge cannot take its own root.
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %b, ptr addrspace(1) %out, i32 %i) {
entry:
  %u = alloca [8 x i32], align 4
  %w = alloca [8 x i32], align 4
  br label %init
init:
  %k = phi i64 [ 0, %entry ], [ %kn, %init ]
  %ga = getelementptr inbounds i32, ptr addrspace(1) %a, i64 %k
  %gb = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %k
  %va = load i32, ptr addrspace(1) %ga, align 4
  %vb = load i32, ptr addrspace(1) %gb, align 4
  %gu = getelementptr inbounds [8 x i32], ptr %u, i64 0, i64 %k
  %gw = getelementptr inbounds [8 x i32], ptr %w, i64 0, i64 %k
  store i32 %va, ptr %gu, align 4
  store i32 %vb, ptr %gw, align 4
  %kn = add i64 %k, 1
  %ke = icmp eq i64 %kn, 8
  br i1 %ke, label %go, label %init
go:
  %u1 = getelementptr inbounds [8 x i32], ptr %u, i64 0, i64 1
  %w2 = getelementptr inbounds [8 x i32], ptr %w, i64 0, i64 2
  %m = and i32 %i, 1
  %c = icmp eq i32 %m, 0
  br label %loop
loop:
  %j = phi i32 [ 0, %go ], [ %jn, %loop ]
  %p = phi ptr [ %u1, %go ], [ %q, %loop ]
  %q = phi ptr [ %w2, %go ], [ %r, %loop ]
  %r = phi ptr [ %u1, %go ], [ %p, %loop ]
  %s = phi i32 [ 0, %go ], [ %sn, %loop ]
  %x = load i32, ptr %p, align 4
  %x1 = add i32 %x, 5
  store i32 %x1, ptr %p, align 4
  %y = load i32, ptr %q, align 4
  %y1 = add i32 %y, 3
  store i32 %y1, ptr %r, align 4
  %s3 = mul i32 %s, 31
  %s4 = add i32 %s3, %x
  %s5 = mul i32 %s4, 7
  %sn = add i32 %s5, %y
  %jn = add i32 %j, 1
  %lim = and i32 %i, 7
  %e = icmp ugt i32 %jn, %lim
  br i1 %e, label %fin, label %loop
fin:
  %out1 = phi i32 [ %sn, %loop ]
  store i32 %out1, ptr addrspace(1) %out, align 4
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

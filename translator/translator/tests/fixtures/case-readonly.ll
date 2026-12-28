; A struct on the stack holds a buffer address. A helper only READS the struct; the address is loaded again after the call.
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

%Holder = type { ptr addrspace(1) }

define internal fastcc i32 @peek(ptr nocapture noundef readonly %h, i32 %i) {
entry:
  %f = getelementptr inbounds %Holder, ptr %h, i64 0, i32 0
  %p = load ptr addrspace(1), ptr %f, align 8
  %n = zext i32 %i to i64
  %e = getelementptr inbounds i32, ptr addrspace(1) %p, i64 %n
  %v = load i32, ptr addrspace(1) %e, align 4
  %c = icmp sgt i32 %v, 7
  br i1 %c, label %big, label %done

big:
  %e2 = getelementptr inbounds i32, ptr addrspace(1) %e, i64 1
  %v2 = load i32, ptr addrspace(1) %e2, align 4
  br label %done

done:
  %w = phi i32 [ %v, %entry ], [ %v2, %big ]
  ret i32 %w
}

define void @k(ptr addrspace(1) %a, ptr addrspace(1) %out) {
entry:
  %s = alloca %Holder, align 8
  %f = getelementptr inbounds %Holder, ptr %s, i64 0, i32 0
  store ptr addrspace(1) %a, ptr %f, align 8
  %x = call fastcc i32 @peek(ptr nocapture noundef nonnull readonly %s, i32 3)
  %p = load ptr addrspace(1), ptr %f, align 8
  %y = load i32, ptr addrspace(1) %p, align 4
  %z = call fastcc i32 @peek(ptr nocapture noundef nonnull readonly %s, i32 5)
  %x1 = add i32 %x, %z
  %r = add i32 %x1, %y
  store i32 %r, ptr addrspace(1) %out, align 4
  ret void
}

!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!10 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"a"}
!11 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"int", !"air.arg_name", !"out"}

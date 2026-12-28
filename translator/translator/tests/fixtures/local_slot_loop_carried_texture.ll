; The texture is selected again in every iteration and stored only in the first: the load has no single SSA value.
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"
declare { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1), <2 x i32>, i32, i32)
define internal void @setw(ptr %h, ptr addrspace(1) %x, ptr addrspace(1) %y, i1 %c) {
entry:
  %w = select i1 %c, ptr addrspace(1) %x, ptr addrspace(1) %y
  br i1 %c, label %st, label %done
st:
  %f = getelementptr inbounds { ptr addrspace(1) }, ptr %h, i64 0, i32 0
  store ptr addrspace(1) %w, ptr %f, align 8
  br label %done
done:
  ret void
}

define void @k(ptr addrspace(1) %ta, ptr addrspace(1) %tb, ptr addrspace(1) %out, i32 %i) {
entry:
  %h = alloca { ptr addrspace(1) }, align 8
  %f = getelementptr inbounds { ptr addrspace(1) }, ptr %h, i64 0, i32 0

  br label %loop
loop:
  %j = phi i32 [ 0, %entry ], [ %jn, %loop ]
  %s = phi float [ 0.0, %entry ], [ %sn, %loop ]
  %c = icmp eq i32 %j, 0

  call void @setw(ptr %h, ptr addrspace(1) %ta, ptr addrspace(1) %tb, i1 %c)
  %p = load ptr addrspace(1), ptr %f, align 8
  %r = call { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1) %p, <2 x i32> zeroinitializer, i32 0, i32 0)
  %c4 = extractvalue { <4 x float>, i8 } %r, 0
  %x = extractelement <4 x float> %c4, i32 0
  %sn = fadd float %s, %x
  %jn = add i32 %j, 1
  %e = icmp eq i32 %jn, 4
  br i1 %e, label %exit, label %loop
exit:
  store float %sn, ptr addrspace(1) %out, align 4
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_type_name", !"texture2d<float, read>", !"air.arg_name", !"ta"}
!4 = !{i32 1, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.read", !"air.arg_type_name", !"texture2d<float, read>", !"air.arg_name", !"tb"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"out"}
!6 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

%Ctx = type { ptr addrspace(1) }

define internal i32 @read_width(ptr %ctx) {
entry:
  %slot = getelementptr inbounds %Ctx, ptr %ctx, i64 0, i32 0
  %tex = load ptr addrspace(1), ptr %slot, align 8
  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %tex, i32 0)
  ret i32 %w
}

define void @k(ptr addrspace(1) %tex0, ptr addrspace(1) %tex1, ptr addrspace(1) %out, i32 %i) {
entry:
  %ctx = alloca %Ctx, align 8
  %slot = getelementptr inbounds %Ctx, ptr %ctx, i64 0, i32 0
  %w1 = call i32 @air.get_width_texture_2d(ptr addrspace(1) %tex1, i32 0)
  %cond = icmp ne i32 %i, 0
  br i1 %cond, label %init, label %skip
init:
  store ptr addrspace(1) %tex0, ptr %slot, align 8
  br label %join
skip:
  br label %join
join:
  br i1 %cond, label %use, label %done
use:
  %w0 = call i32 @read_width(ptr %ctx)
  %sum = add i32 %w0, %w1
  store i32 %sum, ptr addrspace(1) %out, align 4
  br label %done
done:
  ret void
}

declare i32 @air.get_width_texture_2d(ptr addrspace(1), i32)

!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11, !12, !13}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!10 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_type_name", !"texture2d<float, read>", !"air.arg_name", !"tex0"}
!11 = !{i32 1, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.read", !"air.arg_type_name", !"texture2d<float, read>", !"air.arg_name", !"tex1"}
!12 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint*", !"air.arg_name", !"out"}
!13 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

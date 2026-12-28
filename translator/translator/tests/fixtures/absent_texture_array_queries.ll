target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx14.0.0"

; An array of textures that its function constant switches off: every element is null and has width 0.
@loc = internal addrspace(2) global i32 0, align 4
@enabled = internal addrspace(2) global i8 0, align 1

define void @k(ptr %textures, ptr addrspace(1) %out, i32 %i) {
entry:
  %first = load ptr addrspace(1), ptr %textures, align 8
  %w0 = call i32 @air.get_width_texture_2d(ptr addrspace(1) %first, i32 0)
  store i32 %w0, ptr addrspace(1) %out, align 4
  %n0 = call i1 @air.is_null_texture_2d(ptr addrspace(1) %first)
  %z0 = zext i1 %n0 to i32
  %out1 = getelementptr inbounds i32, ptr addrspace(1) %out, i64 1
  store i32 %z0, ptr addrspace(1) %out1, align 4
  %index = zext i32 %i to i64
  %slot = getelementptr inbounds ptr addrspace(1), ptr %textures, i64 %index
  %element = load ptr addrspace(1), ptr %slot, align 8
  %w1 = call i32 @air.get_width_texture_2d(ptr addrspace(1) %element, i32 0)
  %out2 = getelementptr inbounds i32, ptr addrspace(1) %out, i64 2
  store i32 %w1, ptr addrspace(1) %out2, align 4
  %n1 = call i1 @air.is_null_texture_2d(ptr addrspace(1) %element)
  %z1 = zext i1 %n1 to i32
  %out3 = getelementptr inbounds i32, ptr addrspace(1) %out, i64 3
  store i32 %z1, ptr addrspace(1) %out3, align 4
  ret void
}

declare i32 @air.get_width_texture_2d(ptr addrspace(1), i32)
declare i1 @air.is_null_texture_2d(ptr addrspace(1))

!air.kernel = !{!0}
!air.version = !{!3}
!air.language_version = !{!4}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!10, !11, !12}
!3 = !{i32 2, i32 6, i32 0}
!4 = !{!"Metal", i32 3, i32 1, i32 0}
!5 = !{ptr addrspace(2) @enabled, !"bool", !"enabled"}
!10 = !{i32 0, !"air.function_constant", !5, !"air.texture", !"air.location_index", ptr addrspace(2) @loc, ptr addrspace(2) @loc, !"air.write", !"air.arg_type_name", !"array_ref<texture2d<float, write>>", !"air.arg_name", !"textures"}
!11 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
!12 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}

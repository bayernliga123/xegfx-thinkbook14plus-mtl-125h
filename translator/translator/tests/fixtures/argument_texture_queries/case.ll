; ModuleID = 'nvmtl-air'
source_filename = "k"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.Args = type { ptr addrspace(1), ptr addrspace(1) }

define void @k(ptr addrspace(1) %r, ptr addrspace(2) %a, i32 %i) {
entry:
  %q0 = getelementptr inbounds %struct.Args, ptr addrspace(2) %a, i64 0, i32 0
  %h0 = load ptr addrspace(1), ptr addrspace(2) %q0
  %q1 = getelementptr inbounds %struct.Args, ptr addrspace(2) %a, i64 0, i32 1
  %h1 = load ptr addrspace(1), ptr addrspace(2) %q1
  %first = icmp eq i32 %i, 0
  %chosen = select i1 %first, ptr addrspace(1) %h0, ptr addrspace(1) %h1
  %width = call i32 @air.get_width_texture_2d(ptr addrspace(1) %chosen, i32 0)
  store i32 %width, ptr addrspace(1) %r, align 4
  %n = call i1 @air.is_null_texture_2d(ptr addrspace(1) %chosen)
  %z = zext i1 %n to i32
  %g1 = getelementptr inbounds i32, ptr addrspace(1) %r, i64 1
  store i32 %z, ptr addrspace(1) %g1, align 4
  %other = call i32 @air.get_width_texture_2d(ptr addrspace(1) %h1, i32 0)
  %g2 = getelementptr inbounds i32, ptr addrspace(1) %r, i64 2
  store i32 %other, ptr addrspace(1) %g2, align 4
  ret void
}

declare i1 @air.is_null_texture_2d(ptr addrspace(1))
declare i32 @air.get_width_texture_2d(ptr addrspace(1), i32)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!100, !101, !102}
!100 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"r"}
!101 = !{i32 1, !"air.indirect_buffer", !"air.buffer_size", i32 16, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !20, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"Args", !"air.arg_name", !"a"}
!102 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
!20 = !{i32 0, i32 8, i32 0, !"texture2d<float, sample>", !"a", !"air.indirect_argument", !21, i32 8, i32 8, i32 0, !"texture2d<float, sample>", !"b", !"air.indirect_argument", !22}
!21 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"a"}
!22 = !{i32 1, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"b"}

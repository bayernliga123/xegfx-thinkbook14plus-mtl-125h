%Args = type { [3 x %Inner] }
%Inner = type { ptr addrspace(1), ptr addrspace(2), i64 }

define void @k(ptr addrspace(2) %args, ptr addrspace(1) %out, i32 %tid) {
entry:
  %i = urem i32 %tid, 3
  %index = zext i32 %i to i64
  %tp = getelementptr inbounds %Args, ptr addrspace(2) %args, i64 0, i32 0, i64 %index, i32 0
  %sp = getelementptr inbounds %Args, ptr addrspace(2) %args, i64 0, i32 0, i64 %index, i32 1
  %tex = load ptr addrspace(1), ptr addrspace(2) %tp, align 8
  %s = load ptr addrspace(2), ptr addrspace(2) %sp, align 8
  %a = call { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) %tex, ptr addrspace(2) %s, <2 x float> zeroinitializer, i1 true, <2 x i32> zeroinitializer, i1 false, float 0.000000e+00, float 0.000000e+00, i32 0)
  %b = call { <4 x float>, i8 } @air.gather_texture_2d.v4f32(ptr addrspace(1) %tex, ptr addrspace(2) %s, <2 x float> zeroinitializer, i1 true, <2 x i32> zeroinitializer, i32 0, i32 0)
  %av = extractvalue { <4 x float>, i8 } %a, 0
  %bv = extractvalue { <4 x float>, i8 } %b, 0
  %sum = fadd <4 x float> %av, %bv
  store <4 x float> %sum, ptr addrspace(1) %out, align 16
  ret void
}

declare { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i1, float, float, i32)
declare { <4 x float>, i8 } @air.gather_texture_2d.v4f32(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i32, i32)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !8, !9}
!3 = !{i32 0, !"air.indirect_buffer", !"air.buffer_size", i32 72, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !4, !"air.arg_type_name", !"Args", !"air.arg_name", !"args"}
!4 = !{!"air.struct_type_info", !5, i32 0, i32 24, i32 3, !"Inner", !"items", !"air.indirect_argument", i32 0}
!5 = !{i32 0, i32 8, i32 0, !"texture2d<float, sample>", !"tex", !"air.indirect_argument", !6, i32 8, i32 8, i32 0, !"sampler", !"s", !"air.indirect_argument", !7, i32 16, i32 8, i32 0, !"ulong", !"tag"}
!6 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"tex"}
!7 = !{i32 1, !"air.sampler", !"air.location_index", i32 1, i32 1, !"air.arg_type_name", !"sampler", !"air.arg_name", !"s"}
!8 = !{i32 1, !"air.buffer", !"air.buffer_size", i32 16, !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_name", !"float4", !"air.arg_name", !"out"}
!9 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"tid"}

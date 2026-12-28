; The compiler starts a copy at the padding lane of a 3-vector and runs it over the members after it.
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.T = type { [2 x <3 x half>], [5 x i16] }

@g = internal unnamed_addr addrspace(3) global [2 x %struct.T] zeroinitializer, align 8

define void @k(ptr addrspace(1) noundef "air-buffer-no-alias" %s, ptr addrspace(1) noundef "air-buffer-no-alias" %o) {
entry:
  %c = load i16, ptr addrspace(1) %o, align 2
  %i = zext i16 %c to i64
  %d = getelementptr inbounds [2 x %struct.T], ptr addrspace(3) @g, i64 0, i64 %i, i32 0, i64 1, i64 3
  call void @llvm.memcpy.p3.p1.i64(ptr addrspace(3) align 2 %d, ptr addrspace(1) align 2 %s, i64 18, i1 false)
  %p = getelementptr inbounds [2 x %struct.T], ptr addrspace(3) @g, i64 0, i64 %i, i32 1, i64 0
  %v = load i16, ptr addrspace(3) %p, align 2
  store i16 %v, ptr addrspace(1) %o, align 2
  ret void
}

declare void @llvm.memcpy.p3.p1.i64(ptr addrspace(3), ptr addrspace(1), i64, i1)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"o"}

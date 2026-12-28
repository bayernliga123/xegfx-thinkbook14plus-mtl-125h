; A record split into byte arrays by the compiler: a piece that runs over the padding goes on to a buffer.
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.T = type { [5 x i8], [3 x i16], i16, i64, i8 }

define void @k(ptr addrspace(1) noundef "air-buffer-no-alias" %s, ptr addrspace(1) noundef "air-buffer-no-alias" %o) {
entry:
  %a = alloca %struct.T, align 8
  %part = alloca [7 x i8], align 1
  %p = getelementptr inbounds %struct.T, ptr %a, i64 0, i32 0, i64 0
  call void @llvm.memcpy.p0.p1.i64(ptr align 8 %p, ptr addrspace(1) align 8 %s, i64 32, i1 false)
  %piece = getelementptr inbounds %struct.T, ptr %a, i64 0, i32 0, i64 5
  %q = getelementptr inbounds [7 x i8], ptr %part, i64 0, i64 0
  call void @llvm.memcpy.p0.p0.i64(ptr align 1 %q, ptr align 1 %piece, i64 7, i1 false)
  %b = load i8, ptr %q, align 1, !range !5
  store i8 %b, ptr addrspace(1) %o, align 1
  %d = getelementptr inbounds i8, ptr addrspace(1) %o, i64 5
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) align 1 %d, ptr align 1 %q, i64 7, i1 false)
  ret void
}

declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"o"}
!5 = !{i8 0, i8 2}

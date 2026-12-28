; A record of a constant program table copied to a buffer: the source is the bare table.
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.T = type { [3 x i8], i32 }

@T = internal addrspace(2) constant [2 x %struct.T] [%struct.T { [3 x i8] c"\01\02\03", i32 4 }, %struct.T { [3 x i8] c"\05\06\07", i32 8 }], align 4

define void @k(ptr addrspace(1) noundef "air-buffer-no-alias" %s, ptr addrspace(1) noundef "air-buffer-no-alias" %o) {
entry:
  %i = load i32, ptr addrspace(1) %s, align 4
  %x = zext i32 %i to i64
  %d = getelementptr inbounds %struct.T, ptr addrspace(1) %o, i64 %x
  call void @llvm.memcpy.p1.p2.i64(ptr addrspace(1) align 4 %d, ptr addrspace(2) align 4 @T, i64 16, i1 false)
  ret void
}

declare void @llvm.memcpy.p1.p2.i64(ptr addrspace(1), ptr addrspace(2), i64, i1)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"o"}
!5 = !{i8 0, i8 2}

; ModuleID = 'nvmtl-air'
source_filename = "q09"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.S = type { i32, i16, i8, i8, [3 x i32] }

@_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg = internal unnamed_addr addrspace(3) global [3 x %struct.S] zeroinitializer, align 4

; Function Attrs: mustprogress nofree nosync nounwind willreturn
define void @q09(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  tail call void @llvm.memcpy.p3.p1.i64(ptr addrspace(3) noundef align 4 dereferenceable(20) @_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, ptr addrspace(1) noundef align 4 dereferenceable(20) %a, i64 20, i1 false), !tbaa.struct !22
  %arrayidx1 = getelementptr inbounds i8, ptr addrspace(1) %a, i64 40
  tail call void @llvm.memcpy.p3.p1.i64(ptr addrspace(3) noundef align 4 dereferenceable(20) getelementptr inbounds ([3 x %struct.S], ptr addrspace(3) @_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 2), ptr addrspace(1) noundef align 4 dereferenceable(20) %arrayidx1, i64 20, i1 false), !tbaa.struct !22
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !23, !alias.scope !30, !noalias !33
  %add = add i32 %0, 5000
  %1 = trunc i32 %0 to i16
  %conv = add i16 %1, 700
  %2 = trunc i32 %0 to i8
  %conv4 = add i8 %2, 60
  %conv6 = add i8 %2, 70
  %arrayidx7 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 1
  %3 = load i32, ptr addrspace(1) %arrayidx7, align 4, !tbaa !23, !alias.scope !37, !noalias !38
  %arrayidx9 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 2
  %4 = load i32, ptr addrspace(1) %arrayidx9, align 4, !tbaa !23, !alias.scope !37, !noalias !38
  %arrayidx12 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 3
  %5 = load i32, ptr addrspace(1) %arrayidx12, align 4, !tbaa !23, !alias.scope !37, !noalias !38
  store i32 %add, ptr addrspace(3) getelementptr inbounds ([3 x %struct.S], ptr addrspace(3) @_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 1, i32 0), align 4, !tbaa.struct !22
  store i16 %conv, ptr addrspace(3) getelementptr inbounds ([3 x %struct.S], ptr addrspace(3) @_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 1, i32 1), align 4, !tbaa.struct !39
  store i8 %conv4, ptr addrspace(3) getelementptr inbounds ([3 x %struct.S], ptr addrspace(3) @_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 1, i32 2), align 2, !tbaa.struct !40
  store i8 %conv6, ptr addrspace(3) getelementptr inbounds ([3 x %struct.S], ptr addrspace(3) @_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 1, i32 3), align 1, !tbaa.struct !41
  store i32 %3, ptr addrspace(3) getelementptr inbounds ([3 x %struct.S], ptr addrspace(3) @_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 1, i32 4, i64 0), align 4, !tbaa.struct !42
  store i32 %4, ptr addrspace(3) getelementptr inbounds ([3 x %struct.S], ptr addrspace(3) @_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 1, i32 4, i64 1), align 4, !tbaa.struct !43
  store i32 %5, ptr addrspace(3) getelementptr inbounds ([3 x %struct.S], ptr addrspace(3) @_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 1, i32 4, i64 2), align 4, !tbaa.struct !44
  %6 = load i32, ptr addrspace(3) @_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, align 4, !tbaa !45
  store i32 %6, ptr addrspace(1) %o, align 4, !tbaa !23, !alias.scope !47, !noalias !48
  %7 = load i32, ptr addrspace(3) getelementptr inbounds ([3 x %struct.S], ptr addrspace(3) @_ZZ3q09PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 2, i32 0), align 4, !tbaa !45
  %conv16 = zext i16 %conv to i32
  %add17 = add i32 %7, %conv16
  %arrayidx18 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add17, ptr addrspace(1) %arrayidx18, align 4, !tbaa !23, !alias.scope !47, !noalias !48
  ret void
}

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p3.p1.i64(ptr addrspace(3) noalias nocapture writeonly, ptr addrspace(1) noalias nocapture readonly, i64, i1 immarg) #1

attributes #0 = { mustprogress nofree nosync nounwind willreturn "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }

!llvm.module.flags = !{!0, !1, !2, !3, !4, !5, !6, !7}
!llvm.ident = !{!8}
!air.version = !{!9}
!air.language_version = !{!10}
!air.compile_options = !{!11, !12, !13}
!air.kernel = !{!14}

!0 = !{i32 1, !"wchar_size", i32 4}
!1 = !{i32 7, !"frame-pointer", i32 2}
!2 = !{i32 7, !"air.max_device_buffers", i32 31}
!3 = !{i32 7, !"air.max_constant_buffers", i32 31}
!4 = !{i32 7, !"air.max_threadgroup_buffers", i32 31}
!5 = !{i32 7, !"air.max_textures", i32 128}
!6 = !{i32 7, !"air.max_read_write_textures", i32 8}
!7 = !{i32 7, !"air.max_samplers", i32 16}
!8 = !{!"Apple metal version 32023.886 (metalfe-32023.886.1)"}
!9 = !{i32 2, i32 8, i32 0}
!10 = !{!"Metal", i32 4, i32 0, i32 0}
!11 = !{!"air.compile.denorms_disable"}
!12 = !{!"air.compile.fast_math_enable"}
!13 = !{!"air.compile.framebuffer_fetch_enable"}
!14 = !{ptr @q09, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s", !"air.arg_unused"}
!22 = !{i64 0, i64 4, !23, i64 4, i64 2, !27, i64 6, i64 1, !29, i64 7, i64 1, !29, i64 8, i64 12, !29}
!23 = !{!24, !24, i64 0}
!24 = !{!"int", !25, i64 0}
!25 = !{!"omnipotent char", !26, i64 0}
!26 = !{!"Simple C++ TBAA"}
!27 = !{!28, !28, i64 0}
!28 = !{!"short", !25, i64 0}
!29 = !{!25, !25, i64 0}
!30 = !{!31}
!31 = distinct !{!31, !32, !"air-alias-scope-arg(3)"}
!32 = distinct !{!32, !"air-alias-scopes(q09)"}
!33 = !{!34, !35, !36}
!34 = distinct !{!34, !32, !"air-alias-scope-arg(0)"}
!35 = distinct !{!35, !32, !"air-alias-scope-arg(1)"}
!36 = distinct !{!36, !32, !"air-alias-scope-arg(2)"}
!37 = !{!35}
!38 = !{!34, !36, !31}
!39 = !{i64 0, i64 2, !27, i64 2, i64 1, !29, i64 3, i64 1, !29, i64 4, i64 12, !29}
!40 = !{i64 0, i64 1, !29, i64 1, i64 1, !29, i64 2, i64 12, !29}
!41 = !{i64 0, i64 1, !29, i64 1, i64 12, !29}
!42 = !{i64 0, i64 12, !29}
!43 = !{i64 0, i64 8, !29}
!44 = !{i64 0, i64 4, !29}
!45 = !{!46, !24, i64 0}
!46 = !{!"_ZTS1S", !24, i64 0, !28, i64 4, !25, i64 6, !25, i64 7, !25, i64 8}
!47 = !{!36}
!48 = !{!34, !35, !31}

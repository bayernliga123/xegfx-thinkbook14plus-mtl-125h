; ModuleID = 'nvmtl-air'
source_filename = "q07"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.B = type { [12 x i8], [2 x i16] }

@_ZZ3q07PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg = internal unnamed_addr addrspace(3) global %struct.B zeroinitializer, align 2

; Function Attrs: mustprogress nofree nosync nounwind
define void @q07(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %add = add i32 %0, 50
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %1 = trunc i32 %0 to i16
  %conv3 = add i16 %1, 300
  store i16 %conv3, ptr addrspace(3) getelementptr inbounds (%struct.B, ptr addrspace(3) @_ZZ3q07PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i32 1, i64 0), align 2, !tbaa !32
  %conv5 = add i16 %1, 400
  store i16 %conv5, ptr addrspace(3) getelementptr inbounds (%struct.B, ptr addrspace(3) @_ZZ3q07PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i32 1, i64 1), align 2, !tbaa !32
  tail call void @llvm.memcpy.p1.p3.i64(ptr addrspace(1) noundef align 2 dereferenceable(16) %s, ptr addrspace(3) noundef align 2 dereferenceable(16) @_ZZ3q07PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 16, i1 false), !tbaa.struct !34
  %arrayidx8 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 11
  %2 = load i8, ptr addrspace(1) %arrayidx8, align 1, !tbaa !35, !alias.scope !36, !noalias !37
  %conv9 = zext i8 %2 to i32
  %arrayidx11 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 14
  %3 = bitcast ptr addrspace(1) %arrayidx11 to ptr addrspace(1)
  %4 = load i16, ptr addrspace(1) %3, align 2, !tbaa !32, !alias.scope !36, !noalias !37
  %conv12 = zext i16 %4 to i32
  %shl = shl nuw nsw i32 %conv12, 8
  %add13 = or i32 %shl, %conv9
  store i32 %add13, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !38, !noalias !39
  %arrayidx15 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 16
  %5 = load i8, ptr addrspace(1) %arrayidx15, align 1, !tbaa !35, !alias.scope !36, !noalias !37
  %conv16 = zext i8 %5 to i32
  %arrayidx17 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %conv16, ptr addrspace(1) %arrayidx17, align 4, !tbaa !22, !alias.scope !38, !noalias !39
  ret void

for.body:                                         ; preds = %for.body, %entry
  %i.029 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %add1 = add i32 %add, %i.029
  %conv = trunc i32 %add1 to i8
  %idxprom = zext i32 %i.029 to i64
  %arrayidx = getelementptr inbounds %struct.B, ptr addrspace(3) @_ZZ3q07PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i32 0, i64 %idxprom
  store i8 %conv, ptr addrspace(3) %arrayidx, align 1, !tbaa !35
  %inc = add nuw nsw i32 %i.029, 1
  %exitcond.not = icmp eq i32 %inc, 12
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !40
}

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p1.p3.i64(ptr addrspace(1) noalias nocapture writeonly, ptr addrspace(3) noalias nocapture readonly, i64, i1 immarg) #1

attributes #0 = { mustprogress nofree nosync nounwind "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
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
!14 = !{ptr @q07, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a", !"air.arg_unused"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b", !"air.arg_unused"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q07)"}
!29 = !{!30, !31}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(2)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(4)"}
!32 = !{!33, !33, i64 0}
!33 = !{!"short", !24, i64 0}
!34 = !{i64 0, i64 12, !35, i64 12, i64 4, !35}
!35 = !{!24, !24, i64 0}
!36 = !{!31}
!37 = !{!30, !27}
!38 = !{!30}
!39 = !{!27, !31}
!40 = distinct !{!40, !41}
!41 = !{!"llvm.loop.mustprogress"}

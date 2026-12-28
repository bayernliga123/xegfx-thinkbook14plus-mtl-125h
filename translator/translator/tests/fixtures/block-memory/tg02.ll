; ModuleID = 'nvmtl-air'
source_filename = "q02"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.S = type { i32, i16, i8, i8, [3 x i32] }

@_ZZ3q02PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg = internal unnamed_addr addrspace(3) global [4 x %struct.S] zeroinitializer, align 4

; Function Attrs: mustprogress nofree nosync nounwind
define void @q02(ptr addrspace(1) nocapture noundef readnone "air-buffer-no-alias" %a, ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %b, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c, ptr addrspace(1) nocapture noundef "air-buffer-no-alias" %s) local_unnamed_addr #0 {
entry:
  br label %for.body

for.cond.cleanup:                                 ; preds = %for.body
  %0 = load i32, ptr addrspace(2) %c, align 4, !tbaa !22, !alias.scope !26, !noalias !29
  %idxprom33 = zext i32 %0 to i64
  %arrayidx34 = getelementptr inbounds [4 x %struct.S], ptr addrspace(3) @_ZZ3q02PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 %idxprom33
  %1 = bitcast ptr addrspace(3) %arrayidx34 to ptr addrspace(3)
  tail call void @llvm.memcpy.p1.p3.i64(ptr addrspace(1) noundef align 4 dereferenceable(20) %s, ptr addrspace(3) noundef align 4 dereferenceable(20) %1, i64 20, i1 false), !tbaa.struct !33
  %x37 = bitcast ptr addrspace(1) %s to ptr addrspace(1)
  %2 = load i32, ptr addrspace(1) %x37, align 4, !tbaa !37, !alias.scope !39, !noalias !40
  %y39 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 4
  %3 = bitcast ptr addrspace(1) %y39 to ptr addrspace(1)
  %4 = load i16, ptr addrspace(1) %3, align 4, !tbaa !41, !alias.scope !39, !noalias !40
  %conv40 = zext i16 %4 to i32
  %add41 = add i32 %2, %conv40
  store i32 %add41, ptr addrspace(1) %o, align 4, !tbaa !22, !alias.scope !42, !noalias !43
  %arrayidx45 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 16
  %5 = bitcast ptr addrspace(1) %arrayidx45 to ptr addrspace(1)
  %6 = load i32, ptr addrspace(1) %5, align 4, !tbaa !22, !alias.scope !39, !noalias !40
  %7 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 6
  %8 = load i8, ptr addrspace(1) %7, align 2, !tbaa !44, !alias.scope !39, !noalias !40
  %conv48 = zext i8 %8 to i32
  %add49 = add i32 %6, %conv48
  %9 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 7
  %10 = load i8, ptr addrspace(1) %9, align 1, !tbaa !45, !alias.scope !39, !noalias !40
  %conv52 = zext i8 %10 to i32
  %add53 = add i32 %add49, %conv52
  %arrayidx54 = getelementptr inbounds i32, ptr addrspace(1) %o, i64 1
  store i32 %add53, ptr addrspace(1) %arrayidx54, align 4, !tbaa !22, !alias.scope !42, !noalias !43
  ret void

for.body:                                         ; preds = %for.body, %entry
  %i.081 = phi i32 [ 0, %entry ], [ %inc, %for.body ]
  %idxprom = zext i32 %i.081 to i64
  %arrayidx = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom
  %11 = load i32, ptr addrspace(1) %arrayidx, align 4, !tbaa !22, !alias.scope !46, !noalias !47
  %x = getelementptr inbounds [4 x %struct.S], ptr addrspace(3) @_ZZ3q02PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 %idxprom, i32 0
  store i32 %11, ptr addrspace(3) %x, align 4, !tbaa !37
  %12 = trunc i32 %i.081 to i16
  %conv = add nuw nsw i16 %12, 100
  %y = getelementptr inbounds [4 x %struct.S], ptr addrspace(3) @_ZZ3q02PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 %idxprom, i32 1
  store i16 %conv, ptr addrspace(3) %y, align 4, !tbaa !41
  %13 = trunc i32 %i.081 to i8
  %conv6 = add nuw nsw i8 %13, 10
  %z = getelementptr inbounds [4 x %struct.S], ptr addrspace(3) @_ZZ3q02PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 %idxprom, i32 2
  store i8 %conv6, ptr addrspace(3) %z, align 2, !tbaa !44
  %conv10 = add nuw nsw i8 %13, 20
  %w = getelementptr inbounds [4 x %struct.S], ptr addrspace(3) @_ZZ3q02PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 %idxprom, i32 3
  store i8 %conv10, ptr addrspace(3) %w, align 1, !tbaa !45
  %add13 = add nuw nsw i32 %i.081, 4
  %idxprom14 = zext i32 %add13 to i64
  %arrayidx15 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom14
  %14 = load i32, ptr addrspace(1) %arrayidx15, align 4, !tbaa !22, !alias.scope !46, !noalias !47
  %arrayidx18 = getelementptr inbounds [4 x %struct.S], ptr addrspace(3) @_ZZ3q02PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 %idxprom, i32 4, i64 0
  store i32 %14, ptr addrspace(3) %arrayidx18, align 4, !tbaa !22
  %add19 = add nuw nsw i32 %i.081, 8
  %idxprom20 = zext i32 %add19 to i64
  %arrayidx21 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom20
  %15 = load i32, ptr addrspace(1) %arrayidx21, align 4, !tbaa !22, !alias.scope !46, !noalias !47
  %arrayidx25 = getelementptr inbounds [4 x %struct.S], ptr addrspace(3) @_ZZ3q02PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 %idxprom, i32 4, i64 1
  store i32 %15, ptr addrspace(3) %arrayidx25, align 4, !tbaa !22
  %add26 = add nuw nsw i32 %i.081, 12
  %idxprom27 = zext i32 %add26 to i64
  %arrayidx28 = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %idxprom27
  %16 = load i32, ptr addrspace(1) %arrayidx28, align 4, !tbaa !22, !alias.scope !46, !noalias !47
  %arrayidx32 = getelementptr inbounds [4 x %struct.S], ptr addrspace(3) @_ZZ3q02PU9MTLdeviceKhPU9MTLdeviceKjPU9MTLdevicejRU11MTLconstantKjPU9MTLdevicehE2tg, i64 0, i64 %idxprom, i32 4, i64 2
  store i32 %16, ptr addrspace(3) %arrayidx32, align 4, !tbaa !22
  %inc = add nuw nsw i32 %i.081, 1
  %exitcond.not = icmp eq i32 %inc, 4
  br i1 %exitcond.not, label %for.cond.cleanup, label %for.body, !llvm.loop !48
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
!14 = !{ptr @q02, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20, !21}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a", !"air.arg_unused"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!22 = !{!23, !23, i64 0}
!23 = !{!"int", !24, i64 0}
!24 = !{!"omnipotent char", !25, i64 0}
!25 = !{!"Simple C++ TBAA"}
!26 = !{!27}
!27 = distinct !{!27, !28, !"air-alias-scope-arg(3)"}
!28 = distinct !{!28, !"air-alias-scopes(q02)"}
!29 = !{!30, !31, !32}
!30 = distinct !{!30, !28, !"air-alias-scope-arg(1)"}
!31 = distinct !{!31, !28, !"air-alias-scope-arg(2)"}
!32 = distinct !{!32, !28, !"air-alias-scope-arg(4)"}
!33 = !{i64 0, i64 4, !22, i64 4, i64 2, !34, i64 6, i64 1, !36, i64 7, i64 1, !36, i64 8, i64 12, !36}
!34 = !{!35, !35, i64 0}
!35 = !{!"short", !24, i64 0}
!36 = !{!24, !24, i64 0}
!37 = !{!38, !23, i64 0}
!38 = !{!"_ZTS1S", !23, i64 0, !35, i64 4, !24, i64 6, !24, i64 7, !24, i64 8}
!39 = !{!32}
!40 = !{!30, !31, !27}
!41 = !{!38, !35, i64 4}
!42 = !{!31}
!43 = !{!30, !27, !32}
!44 = !{!38, !24, i64 6}
!45 = !{!38, !24, i64 7}
!46 = !{!30}
!47 = !{!31, !27, !32}
!48 = distinct !{!48, !49}
!49 = !{!"llvm.loop.mustprogress"}

; ModuleID = 'nvmtl-air'
source_filename = "z0"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64_v28-apple-macosx26.7.0"

%struct.T100_0 = type { [2 x i64], [5 x i16], [3 x i32], i32 }

; Function Attrs: mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite)
define void @z0(ptr addrspace(1) nocapture noundef readonly "air-buffer-no-alias" %s, ptr addrspace(2) nocapture noundef readonly "air-buffer-no-alias" %k, ptr addrspace(1) nocapture noundef writeonly "air-buffer-no-alias" %o, ptr addrspace(2) nocapture noundef readonly align 4 dereferenceable(4) "air-buffer-no-alias" %c) local_unnamed_addr #0 {
entry:
  %l0a = alloca %struct.T100_0, align 8
  %0 = bitcast ptr %l0a to ptr
  call void @llvm.lifetime.start.p0(i64 48, ptr nonnull %0) #4
  %l0b.sroa.0.0..sroa_idx = getelementptr inbounds i8, ptr addrspace(1) %s, i64 48
  %1 = bitcast ptr addrspace(1) %l0b.sroa.0.0..sroa_idx to ptr addrspace(1)
  %l0b.sroa.0.0.copyload = load i64, ptr addrspace(1) %1, align 8, !tbaa.struct !21, !alias.scope !27, !noalias !30
  %l0b.sroa.5.0..sroa_idx190 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 56
  %2 = bitcast ptr addrspace(1) %l0b.sroa.5.0..sroa_idx190 to ptr addrspace(1)
  %l0b.sroa.5.0.copyload = load i64, ptr addrspace(1) %2, align 8, !tbaa.struct !34, !alias.scope !27, !noalias !30
  %l0b.sroa.7.0..sroa_idx193 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 64
  %3 = bitcast ptr addrspace(1) %l0b.sroa.7.0..sroa_idx193 to ptr addrspace(1)
  %l0b.sroa.7.0.copyload = load i16, ptr addrspace(1) %3, align 8, !tbaa.struct !35, !alias.scope !27, !noalias !30
  %l0b.sroa.8.0..sroa_idx195 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 66
  %4 = bitcast ptr addrspace(1) %l0b.sroa.8.0..sroa_idx195 to ptr addrspace(1)
  %l0b.sroa.8.0.copyload = load i16, ptr addrspace(1) %4, align 2, !tbaa.struct !36, !alias.scope !27, !noalias !30
  %l0b.sroa.9.0..sroa_idx197 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 68
  %5 = bitcast ptr addrspace(1) %l0b.sroa.9.0..sroa_idx197 to ptr addrspace(1)
  %l0b.sroa.9.0.copyload = load i16, ptr addrspace(1) %5, align 4, !tbaa.struct !37, !alias.scope !27, !noalias !30
  %l0b.sroa.10.0..sroa_idx199 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 70
  %6 = bitcast ptr addrspace(1) %l0b.sroa.10.0..sroa_idx199 to ptr addrspace(1)
  %l0b.sroa.10.0.copyload = load i16, ptr addrspace(1) %6, align 2, !tbaa.struct !38, !alias.scope !27, !noalias !30
  %l0b.sroa.11.0..sroa_idx201 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 72
  %7 = bitcast ptr addrspace(1) %l0b.sroa.11.0..sroa_idx201 to ptr addrspace(1)
  %l0b.sroa.11.0.copyload = load i16, ptr addrspace(1) %7, align 8, !tbaa.struct !39, !alias.scope !27, !noalias !30
  %l0b.sroa.12205.0..sroa_idx206 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 76
  %8 = bitcast ptr addrspace(1) %l0b.sroa.12205.0..sroa_idx206 to ptr addrspace(1)
  %l0b.sroa.12205.0.copyload = load i32, ptr addrspace(1) %8, align 4, !tbaa.struct !40, !alias.scope !27, !noalias !30
  %l0b.sroa.13.0..sroa_idx208 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 80
  %9 = bitcast ptr addrspace(1) %l0b.sroa.13.0..sroa_idx208 to ptr addrspace(1)
  %l0b.sroa.13.0.copyload = load i32, ptr addrspace(1) %9, align 8, !tbaa.struct !41, !alias.scope !27, !noalias !30
  %l0b.sroa.14.0..sroa_idx210 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 84
  %10 = bitcast ptr addrspace(1) %l0b.sroa.14.0..sroa_idx210 to ptr addrspace(1)
  %l0b.sroa.14.0.copyload = load i32, ptr addrspace(1) %10, align 4, !tbaa.struct !42, !alias.scope !27, !noalias !30
  %l0b.sroa.15.0..sroa_idx212 = getelementptr inbounds i8, ptr addrspace(1) %s, i64 88
  %11 = bitcast ptr addrspace(1) %l0b.sroa.15.0..sroa_idx212 to ptr addrspace(1)
  %l0b.sroa.15.0.copyload = load i32, ptr addrspace(1) %11, align 8, !tbaa.struct !43, !alias.scope !27, !noalias !30
  %12 = load i32, ptr addrspace(2) %c, align 4, !tbaa !25, !alias.scope !44, !noalias !45
  %sub = sub i32 3, %12
  %arrayidx5 = getelementptr inbounds i8, ptr addrspace(2) %k, i64 48
  call void @llvm.memcpy.p0.p2.i64(ptr noundef nonnull align 8 dereferenceable(48) %0, ptr addrspace(2) noundef align 8 dereferenceable(48) %arrayidx5, i64 48, i1 false), !tbaa.struct !21
  %arrayidx7 = bitcast ptr addrspace(2) %arrayidx5 to ptr addrspace(2)
  %13 = load i64, ptr addrspace(2) %arrayidx7, align 8, !tbaa !46, !alias.scope !48, !noalias !49
  %conv = trunc i64 %13 to i32
  %arrayidx8 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 1, i64 3
  %14 = load i16, ptr %arrayidx8, align 2, !tbaa !50
  %conv9 = zext i16 %14 to i32
  %add10 = add i32 %sub, %conv
  %add11 = add i32 %add10, %conv9
  %conv12 = zext i32 %add11 to i64
  %or = tail call i64 @llvm.fshl.i64(i64 %conv12, i64 %l0b.sroa.5.0.copyload, i64 32)
  %rem = and i32 %sub, 1
  %idxprom = zext i32 %rem to i64
  %arrayidx19 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 0, i64 %idxprom
  store i64 %or, ptr %arrayidx19, align 8, !tbaa !46
  %15 = mul i32 %12, 5902028
  %mul28 = add i32 %15, 3220311
  %arrayidx30 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 0, i64 0
  %16 = load i64, ptr %arrayidx30, align 8, !tbaa !46
  %conv31 = trunc i64 %16 to i32
  %add32 = add i32 %mul28, %conv31
  %mul33 = mul i32 %add32, 31
  %shr36 = lshr i64 %16, 32
  %conv37 = trunc i64 %shr36 to i32
  %add38 = add i32 %mul33, %conv37
  %mul39 = mul i32 %add38, 31
  %arrayidx41 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 0, i64 1
  %17 = load i64, ptr %arrayidx41, align 8, !tbaa !46
  %conv42 = trunc i64 %17 to i32
  %add43 = add i32 %mul39, %conv42
  %mul44 = mul i32 %add43, 31
  %shr47 = lshr i64 %17, 32
  %conv48 = trunc i64 %shr47 to i32
  %add49 = add i32 %mul44, %conv48
  %mul50 = mul i32 %add49, 31
  %arrayidx52 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 1, i64 0
  %18 = load i16, ptr %arrayidx52, align 8, !tbaa !50
  %conv53 = zext i16 %18 to i32
  %add54 = add i32 %mul50, %conv53
  %mul55 = mul i32 %add54, 31
  %arrayidx57 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 1, i64 1
  %19 = load i16, ptr %arrayidx57, align 2, !tbaa !50
  %conv58 = zext i16 %19 to i32
  %add59 = add i32 %mul55, %conv58
  %mul60 = mul i32 %add59, 31
  %arrayidx62 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 1, i64 2
  %20 = load i16, ptr %arrayidx62, align 4, !tbaa !50
  %conv63 = zext i16 %20 to i32
  %add64 = add i32 %mul60, %conv63
  %mul65 = mul i32 %add64, 31
  %add69 = add i32 %mul65, %conv9
  %mul70 = mul i32 %add69, 31
  %arrayidx72 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 1, i64 4
  %21 = load i16, ptr %arrayidx72, align 8, !tbaa !50
  %conv73 = zext i16 %21 to i32
  %add74 = add i32 %mul70, %conv73
  %mul75 = mul i32 %add74, 31
  %arrayidx76 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 2, i64 0
  %22 = load i32, ptr %arrayidx76, align 4, !tbaa !25
  %add77 = add i32 %mul75, %22
  %mul78 = mul i32 %add77, 31
  %arrayidx80 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 2, i64 1
  %23 = load i32, ptr %arrayidx80, align 8, !tbaa !25
  %add81 = add i32 %mul78, %23
  %mul82 = mul i32 %add81, 31
  %arrayidx84 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 2, i64 2
  %24 = load i32, ptr %arrayidx84, align 4, !tbaa !25
  %add85 = add i32 %mul82, %24
  %mul86 = mul i32 %add85, 31
  %m3 = getelementptr inbounds %struct.T100_0, ptr %l0a, i64 0, i32 3
  %25 = load i32, ptr %m3, align 8, !tbaa !52
  %add87 = add i32 %mul86, %25
  %mul88 = mul i32 %add87, 31
  %conv91 = trunc i64 %l0b.sroa.0.0.copyload to i32
  %add92 = add i32 %mul88, %conv91
  %mul93 = mul i32 %add92, 31
  %shr96 = lshr i64 %l0b.sroa.0.0.copyload, 32
  %conv97 = trunc i64 %shr96 to i32
  %add98 = add i32 %mul93, %conv97
  %mul99 = mul i32 %add98, 31
  %conv102 = trunc i64 %l0b.sroa.5.0.copyload to i32
  %add103 = add i32 %mul99, %conv102
  %mul104 = mul i32 %add103, 31
  %shr107 = lshr i64 %l0b.sroa.5.0.copyload, 32
  %conv108 = trunc i64 %shr107 to i32
  %add109 = add i32 %mul104, %conv108
  %mul110 = mul i32 %add109, 31
  %conv113 = zext i16 %l0b.sroa.7.0.copyload to i32
  %add114 = add i32 %mul110, %conv113
  %mul115 = mul i32 %add114, 31
  %conv118 = zext i16 %l0b.sroa.8.0.copyload to i32
  %add119 = add i32 %mul115, %conv118
  %mul120 = mul i32 %add119, 31
  %conv123 = zext i16 %l0b.sroa.9.0.copyload to i32
  %add124 = add i32 %mul120, %conv123
  %mul125 = mul i32 %add124, 31
  %conv128 = zext i16 %l0b.sroa.10.0.copyload to i32
  %add129 = add i32 %mul125, %conv128
  %mul130 = mul i32 %add129, 31
  %conv133 = zext i16 %l0b.sroa.11.0.copyload to i32
  %add134 = add i32 %mul130, %conv133
  %mul135 = mul i32 %add134, 31
  %add138 = add i32 %mul135, %l0b.sroa.12205.0.copyload
  %mul139 = mul i32 %add138, 31
  %add142 = add i32 %mul139, %l0b.sroa.13.0.copyload
  %mul143 = mul i32 %add142, 31
  %add146 = add i32 %mul143, %l0b.sroa.14.0.copyload
  %mul147 = mul i32 %add146, 31
  %add149 = add i32 %mul147, %l0b.sroa.15.0.copyload
  store i32 %add149, ptr addrspace(1) %o, align 4, !tbaa !25, !alias.scope !54, !noalias !55
  call void @llvm.lifetime.end.p0(i64 48, ptr nonnull %0) #4
  ret void
}

; Function Attrs: nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare i64 @llvm.fshl.i64(i64, i64, i64) #1

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(i64 immarg, ptr nocapture) #2

; Function Attrs: nocallback nofree nounwind willreturn memory(argmem: readwrite)
declare void @llvm.memcpy.p0.p2.i64(ptr noalias nocapture writeonly, ptr addrspace(2) noalias nocapture readonly, i64, i1 immarg) #3

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(i64 immarg, ptr nocapture) #2

attributes #0 = { mustprogress nofree nosync nounwind willreturn memory(argmem: readwrite) "approx-func-fp-math"="true" "frame-pointer"="all" "min-legal-vector-width"="0" "no-builtins" "no-infs-fp-math"="true" "no-nans-fp-math"="true" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" "unsafe-fp-math"="true" }
attributes #1 = { nocallback nofree nosync nounwind speculatable willreturn memory(none) }
attributes #2 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #3 = { nocallback nofree nounwind willreturn memory(argmem: readwrite) }
attributes #4 = { nounwind }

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
!14 = !{ptr @z0, !15, !16}
!15 = !{}
!16 = !{!17, !18, !19, !20}
!17 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"s"}
!18 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"k"}
!19 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!20 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
!21 = !{i64 0, i64 16, !22, i64 16, i64 10, !22, i64 28, i64 12, !22, i64 40, i64 4, !25}
!22 = !{!23, !23, i64 0}
!23 = !{!"omnipotent char", !24, i64 0}
!24 = !{!"Simple C++ TBAA"}
!25 = !{!26, !26, i64 0}
!26 = !{!"int", !23, i64 0}
!27 = !{!28}
!28 = distinct !{!28, !29, !"air-alias-scope-arg(0)"}
!29 = distinct !{!29, !"air-alias-scopes(z0)"}
!30 = !{!31, !32, !33}
!31 = distinct !{!31, !29, !"air-alias-scope-arg(1)"}
!32 = distinct !{!32, !29, !"air-alias-scope-arg(2)"}
!33 = distinct !{!33, !29, !"air-alias-scope-arg(3)"}
!34 = !{i64 0, i64 8, !22, i64 8, i64 10, !22, i64 20, i64 12, !22, i64 32, i64 4, !25}
!35 = !{i64 0, i64 10, !22, i64 12, i64 12, !22, i64 24, i64 4, !25}
!36 = !{i64 0, i64 8, !22, i64 10, i64 12, !22, i64 22, i64 4, !25}
!37 = !{i64 0, i64 6, !22, i64 8, i64 12, !22, i64 20, i64 4, !25}
!38 = !{i64 0, i64 4, !22, i64 6, i64 12, !22, i64 18, i64 4, !25}
!39 = !{i64 0, i64 2, !22, i64 4, i64 12, !22, i64 16, i64 4, !25}
!40 = !{i64 0, i64 12, !22, i64 12, i64 4, !25}
!41 = !{i64 0, i64 8, !22, i64 8, i64 4, !25}
!42 = !{i64 0, i64 4, !22, i64 4, i64 4, !25}
!43 = !{i64 0, i64 4, !25}
!44 = !{!33}
!45 = !{!28, !31, !32}
!46 = !{!47, !47, i64 0}
!47 = !{!"long", !23, i64 0}
!48 = !{!31}
!49 = !{!28, !32, !33}
!50 = !{!51, !51, i64 0}
!51 = !{!"short", !23, i64 0}
!52 = !{!53, !26, i64 40}
!53 = !{!"_ZTS6T100_0", !23, i64 0, !23, i64 16, !23, i64 28, !26, i64 40}
!54 = !{!32}
!55 = !{!28, !31, !33}

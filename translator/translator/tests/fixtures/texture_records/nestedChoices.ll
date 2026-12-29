%Args = type { [3 x %Inner] }
%Inner = type { ptr addrspace(1), i64 }

define void @k(ptr addrspace(2) %args, ptr addrspace(1) %out, i32 %tid) {
entry:
  %i = urem i32 %tid, 3
  %index = zext i32 %i to i64
  %field = getelementptr inbounds %Args, ptr addrspace(2) %args, i64 0, i32 0, i64 %index, i32 0
  %tex = load ptr addrspace(1), ptr addrspace(2) %field, align 8
  %cond = icmp ult i32 %tid, 4
  br i1 %cond, label %left, label %right
left:
  %l = add i32 %tid, 1
  br label %join
right:
  %r = add i32 %tid, 2
  br label %join
join:
  %j = phi i32 [ %l, %left ], [ %r, %right ]
  switch i32 %i, label %merge [ i32 1, label %one
                                i32 2, label %two ]
one:
  %x = xor i32 %j, 1
  br label %merge
two:
  %y = xor i32 %j, 2
  br label %merge
merge:
  %seed = phi i32 [ %j, %join ], [ %x, %one ], [ %y, %two ]
  br label %loop
loop:
  %n = phi i32 [ 0, %merge ], [ %next, %loop ]
  %prior = phi ptr addrspace(1) [ %tex, %merge ], [ %picked, %loop ]
  %sum = add i32 %seed, %n
  %k = urem i32 %sum, 3
  %wide = zext i32 %k to i64
  %p = getelementptr inbounds %Args, ptr addrspace(2) %args, i64 0, i32 0, i64 %wide, i32 0
  %candidate = load ptr addrspace(1), ptr addrspace(2) %p, align 8
  %take = icmp eq i32 %k, 1
  %picked = select i1 %take, ptr addrspace(1) %candidate, ptr addrspace(1) %prior
  %next = add i32 %n, 1
  %more = icmp ult i32 %next, 2
  br i1 %more, label %loop, label %exit
exit:
  %width = call i32 @air.get_width_texture_2d(ptr addrspace(1) %picked, i32 0)
  store i32 %width, ptr addrspace(1) %out, align 4
  ret void
}

declare i32 @air.get_width_texture_2d(ptr addrspace(1), i32)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !7, !8}
!3 = !{i32 0, !"air.indirect_buffer", !"air.buffer_size", i32 48, !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !4, !"air.arg_type_name", !"Args", !"air.arg_name", !"args"}
!4 = !{!"air.struct_type_info", !5, i32 0, i32 16, i32 3, !"Inner", !"items", !"air.indirect_argument", i32 0}
!5 = !{i32 0, i32 8, i32 0, !"texture2d<float, read>", !"tex", !"air.indirect_argument", !6, i32 8, i32 8, i32 0, !"ulong", !"tag"}
!6 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_type_name", !"texture2d<float, read>", !"air.arg_name", !"tex"}
!7 = !{i32 1, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
!8 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"tid"}

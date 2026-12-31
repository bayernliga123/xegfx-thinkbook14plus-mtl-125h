use crate::native::ptr_table_offsets::offset_pointer_merges;

macro_rules! fixture {
    ($name:literal) => {
        include_str!(concat!("../../../tests/fixtures/pointers/", $name, ".ll"))
    };
}

fn validate(ll: &str) {
    let tmp = std::path::Path::new("");
    let (spv, _) = crate::translate_sanitized_native_reflected(
        ll, crate::passes::Stage::Kernel, tmp, super::whole_workgroup_options(),
    ).expect("translate original fixture through the native retry");
    crate::tools::spirv_val_bytes(&spv, tmp).expect("validate indexed accesses");
    // the entry the driver calls takes its own way to the same retry
    let spv = crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).expect("translate original fixture through the driver's entry");
    crate::tools::spirv_val_bytes(&spv, tmp).expect("validate the driver's module");

    // These two used to validate while returning zero. Follow the output back to both arrays.
    let cursor = ll == fixture!("b-thread-cursor");
    if !cursor && ll != fixture!("b-thread-ternary") { return; }
    use super::{load_bytes, Op, Operand, StorageClass};
    let module = load_bytes(&spv).unwrap();
    let def = |operand: &Operand| {
        let Operand::IdRef(id) = *operand else { panic!("expected reference") };
        module.all_inst_iter().find(|i| i.result_id == Some(id)).unwrap()
    };
    let store = module.all_inst_iter().filter(|i| i.class.opcode == Op::Store).last().unwrap();
    let mut result = def(&store.operands[1]);
    if cursor {
        assert_eq!(result.class.opcode, Op::IAdd);
        result = def(&result.operands[0]);
    }
    assert_eq!(result.class.opcode, Op::Phi);
    let [a, b] = [0, 2].map(|arm| {
        let load = def(&result.operands[arm]);
        assert_eq!(load.class.opcode, Op::Load);
        let path = def(&load.operands[0]);
        assert_eq!(path.class.opcode, Op::InBoundsAccessChain);
        assert_eq!(def(&path.operands[0]).operands[0], Operand::StorageClass(StorageClass::Function));
        path
    });
    assert_ne!(a.operands[0], b.operands[0]);
    assert_eq!(a.operands[1], b.operands[1]);
    let index = def(&a.operands[1]);
    assert_eq!(index.class.opcode, Op::IAdd);
    assert_eq!(def(&index.operands[0]).class.opcode, if cursor { Op::Phi } else { Op::Select });
}

// Match the actual load using the reconstructed address, not a dead input GEP.
fn check(ll: &str, expected: &[&str], paths: &[&str]) -> String {
    let out = offset_pointer_merges(ll).expect("integer pointer merge");
    for fragment in expected {
        assert!(out.contains(fragment), "missing {fragment} in {out}");
    }
    for path in paths {
        assert!(out.lines().any(|line| {
            let Some((id, gep)) = line.trim().split_once(" = getelementptr inbounds ") else {
                return false;
            };
            id.starts_with("%ptrtab.base.access.") && gep.ends_with(path)
                && out.lines().any(|use_line| use_line.contains(" = load i32, ")
                    && use_line.contains(&format!(" {id},")))
        }), "missing load through {path} in {out}");
    }
    validate(ll);
    out
}

#[test]
fn thread_ternary() {
    check(fixture!("b-thread-ternary"), &[
        "%ptrtab.base.cond = select i1 %tobool.not, i64 1, i64 0",
        "%cond = select i1 %tobool.not, i64 3, i64 2",
        "%arrayidx14 = add i64 %cond, %idxprom13",
        "icmp eq i64 %ptrtab.base.arrayidx14, 0",
        "%3 = phi i32 [ %ptrtab.base.access.", "store i32 %3, ptr addrspace(1) %arrayidx16",
    ], &["ptr %x, i64 0, i64 %arrayidx14", "ptr %y, i64 0, i64 %arrayidx14"]);
}

#[test]
fn thread_cursor() {
    check(fixture!("b-thread-cursor"), &[
        "%ptrtab.base..sroa.sel = select i1 %tobool.not, i64 1, i64 0",
        "%p.038 = phi i64 [ %.sroa.sel, %for.cond.cleanup ], [ %incdec.ptr, %ptrtab.base.access.",
        "%incdec.ptr = add i64 %p.038, 1", "%add17 = add i32 %4, %add13",
    ], &["ptr %x, i64 0, i64 %p.038", "ptr %y, i64 0, i64 %p.038",
         "ptr %x, i64 0, i64 %incdec.ptr", "ptr %y, i64 0, i64 %incdec.ptr"]);
}

#[test]
fn thread_ifelse() {
    check(fixture!("b-thread-ifelse"), &[
        "%add.ptr.sink = select i1 %tobool.not, i64 3, i64 1",
        "%add.ptr12.sink = select i1 %tobool.not, i64 4, i64 2",
        "store i64 %ptrtab.base.add.ptr.sink, ptr %ptrtab.base.4",
        "store i64 %add.ptr12.sink, ptr %5",
        "ptr %ptrtab.base.p, i64 0, i64 %idxprom21",
        "%ptrtab.base.6 = load i64, ptr %ptrtab.base.arrayidx22",
        "%6 = load i64, ptr %arrayidx22", "%arrayidx24 = add i64 %6, %idxprom23",
    ], &["ptr %x, i64 0, i64 %arrayidx24", "ptr %y, i64 0, i64 %arrayidx24"]);
}

#[test]
fn thread_switch() {
    check(fixture!("b-thread-switch"), &[
        "%ptrtab.base.z.sroa.0.0 = phi i64 [ 0, %sw.default ], [ 1, %sw.bb8 ], [ 0, %sw.bb ]",
        "%z.sroa.0.0 = phi i64 [ 1, %sw.default ], [ 0, %sw.bb8 ], [ 0, %sw.bb ]",
        "%arrayidx18 = add i64 %z.sroa.0.0, %idxprom17",
    ], &["ptr %x, i64 0, i64 %arrayidx18", "ptr %y, i64 0, i64 %arrayidx18"]);
}

#[test]
fn thread_loop() {
    check(fixture!("b-thread-loop"), &[
        "%ptrtab.base.p.039 = phi i64 [ 0, %for.body12.lr.ph ], [ %ptrtab.base.x.y.sroa.sel,",
        "%ptrtab.base.x.y.sroa.sel = select i1 %tobool.not, i64 1, i64 0",
        "%arrayidx14 = add i64 %p.039, %idxprom13", "%arrayidx20 = add i64 %p.0.lcssa, 7",
    ], &["ptr %x, i64 0, i64 %arrayidx20", "ptr %y, i64 0, i64 %arrayidx20"]);
}

#[test]
fn thread_nested() {
    check(fixture!("b-thread-nested"), &[
        "%cond = select i1 %tobool27.not, i64 %idxprom16, i64 %idx.ext",
        "%p.1.lcssa = phi i64 [ %p.166, %if.end ], [ %p.2, %for.inc32 ]",
        "%arrayidx40 = add i64 %p.1.lcssa, %idxprom39",
    ], &["ptr %x, i64 0, i64 %arrayidx40", "ptr %y, i64 0, i64 %arrayidx40"]);
}

#[test]
fn tile_nested() {
    check(fixture!("b-tile-nested"), &[
        "%add.ptr37 = add i64 %idxprom, %idx.ext36", "%add.ptr39 = add i64 %idxprom, %idxprom24",
        "%cond = select i1 %tobool35.not, i64 %add.ptr39, i64 %add.ptr37",
        "%arrayidx45 = add i64 %p.1.lcssa, %idxprom44",
    ], &["E1s, i64 0, i64 %arrayidx45", "E1t, i64 0, i64 %arrayidx45"]);
}

#[test]
fn thread_member() {
    let paths = ["ptr %v, i64 0, i64 %p.0, i32 0", "ptr %v, i64 0, i64 %p.0, i32 1"];
    let out = check(fixture!("b-thread-member"), &[
        "%ptrtab.base.p.0 = select i1 %tobool.not, i64 1, i64 0",
        "%p.0 = select i1 %tobool.not, i64 %idxprom9, i64 %idxprom14",
    ], &paths);
    for path in paths {
        let store_ptr = out.lines().filter(|l| l.ends_with(path)).last().unwrap()
            .split_whitespace().next().unwrap();
        assert!(out.contains(&format!("store i32 %add17, ptr {store_ptr},")));
    }
}

#[test]
fn escaping_table_declines_the_whole_rewrite() {
    let ll = fixture!("b-thread-ifelse").replace("ret void", "call void @escape(ptr %p)\n  ret void");
    assert!(offset_pointer_merges(&ll).is_none());
}

#[test]
fn thread_compare() {
    let ll = fixture!("b-thread-compare");
    check(ll, &[
        ".object = icmp eq i64 %ptrtab.base.cond, %ptrtab.base.cond21",
        ".index = icmp eq i64 %cond, %cond21", "%cmp22 = and i1 ",
        "%cond = select i1 %tobool.not, i64 1, i64 2",
        "%cond21 = select i1 %tobool13.not, i64 2, i64 1",
        "[8 x i32], ptr %y, i64 0, i64 5", "[8 x i32], ptr %x, i64 0, i64 6",
        "%cond28 = select i1 %cmp22, i32 %cond.sroa.sel.val, i32 %cond21.sroa.sel.val",
        "store i32 %cond28, ptr addrspace(1) %arrayidx30",
    ], &[]);
    let ne = ll.replace("icmp eq ptr %cond", "icmp ne ptr %cond");
    check(&ne, &[".object = icmp ne i64", ".index = icmp ne i64", "%cmp22 = or i1 "], &[]);
}

#[test]
fn tile_compare() {
    check(fixture!("b-tile-compare"), &[
        "%add.ptr20 = add i64 %idxprom, 2", "%add.ptr21 = add i64 %idxprom, 1",
        ".object = icmp eq i64 %ptrtab.base.cond, %ptrtab.base.cond31",
        ".index = icmp eq i64 %cond, %cond31", "%arrayidx33 = add i64 %cond, 4",
        "%arrayidx35 = add i64 %cond31, 1",
        "%cond37.in = select i1 %cmp, i64 %arrayidx33, i64 %arrayidx35",
    ], &["E1s, i64 0, i64 %cond37.in", "E1t, i64 0, i64 %cond37.in"]);
}

#[test]
fn device_compare() {
    check(fixture!("a-compare"), &[
        ".object = icmp eq i64 %ptrtab.base.cond.v, %ptrtab.base.a.pn",
        ".index = icmp eq i64 %cond.v, %a.pn", "%cond = add i64 %cond.v, %idx.ext",
        "%arrayidx14 = add i64 %cond, 1", "%arrayidx16 = add i64 %cond12, 23",
        "%cond18.in = select i1 %cmp, i64 %arrayidx14, i64 %arrayidx16",
    ], &["ptr addrspace(1) %a, i64 %cond18.in", "ptr addrspace(1) %b, i64 %cond18.in"]);
}

#[test]
fn index_order_is_only_defined_within_one_logical_array() {
    let ll = r#"define i1 @test(i64 %i, i64 %j) {
entry:
  %x = alloca [8 x i32], align 4
  %y = alloca [8 x i32], align 4
  %a = getelementptr inbounds [8 x i32], ptr %x, i64 0, i64 %i
  %b = getelementptr inbounds [8 x i32], ptr %x, i64 0, i64 %j
  %cmp = icmp ult ptr %a, %b
  ret i1 %cmp
}
"#;
    for (pred, signed) in [("ult", "slt"), ("ule", "sle"), ("ugt", "sgt"), ("uge", "sge")] {
        let ordered = ll.replace("ult", pred);
        let out = offset_pointer_merges(&ordered).unwrap();
        assert!(out.contains(&format!("%cmp = icmp {signed} i64 %i, %j")));
    }
    let other = ll.replace("ptr %x, i64 0, i64 %j", "ptr %y, i64 0, i64 %j");
    assert!(offset_pointer_merges(&other).is_none());
    let out = offset_pointer_merges(&other.replace("ult", "eq")).unwrap();
    assert!(out.contains(".object = icmp eq i64 0, 1"));
    assert!(out.contains("%cmp = and i1 "));
}

#[test]
fn constant_cursor() {
    check(fixture!("a-cursor"), &[
        "%ptrtab.base.d.c = select i1 %tobool.not, i64 1, i64 0",
        "%cond = add i64 %d.c, %idxprom",
        "%p.018 = phi i64 [ %cond, %entry ], [ %incdec.ptr, %ptrtab.base.access.",
        "%incdec.ptr = add i64 %p.018, 1", "%add6 = add i32 %2, %mul",
    ], &["ptr addrspace(2) %c, i64 %p.018", "ptr addrspace(2) %d, i64 %p.018"]);
}

#[test]
fn constant_nested() {
    let out = check(fixture!("a-nested"), &[
        "%ptrtab.base.p.044 = phi i64 [ 0, %entry ], [ %ptrtab.base.p.2, %cleanup14 ]",
        "%p.141 = phi i64 [ %p.044, %for.cond1.preheader ], [ %p.2, %for.inc ]",
        "%add.ptr13 = add i64 0, %idx.ext12", "%add.ptr = add i64 0, %idx.ext",
        "%cond = select i1 %tobool11.not, i64 %add.ptr13, i64 %add.ptr",
        "%spec.select39 = select i1 %tobool7.not, i64 %cond, i64 %p.141",
        "%arrayidx20 = add i64 %p.2, %idxprom19",
    ], &["ptr addrspace(2) %c, i64 %arrayidx20", "ptr addrspace(2) %d, i64 %arrayidx20"]);
    assert!(!out.contains("phi ptr"));
}

#[test]
fn span_reference() {
    let out = check(fixture!("c-span-ref"), &[
        "%ptrtab.base.add.ptr.sink.v = select i1 %tobool.not, i64 1, i64 0",
        "%add.ptr.sink = add i64 %add.ptr.sink.v, %idx.ext1",
        "%.sink = select i1 %tobool.not, i32 23, i32 37", "store i32 %.sink, ptr %2",
        "%.inl0.1 = load i32, ptr %.inl0.n", "%.inl0.rem = urem i32 %3, %.inl0.1",
        "%.inl0.arrayidx = add i64 %add.ptr.sink, %.inl0.idxprom",
        "store i32 %.inl0.2, ptr addrspace(1) %arrayidx6",
    ], &["ptr addrspace(1) %a, i64 %.inl0.arrayidx", "ptr addrspace(1) %b, i64 %.inl0.arrayidx"]);
    assert!(!out.contains("store ptr addrspace(1)"));
    assert!(!out.contains("load ptr addrspace(1)"));
}

#[test]
fn span_does_not_forward_a_conditional_store() {
    let ll = fixture!("c-span-ref")
        .replace("  store ptr addrspace(1)", "  br i1 %tobool.not, label %write, label %join\nwrite:\n  store ptr addrspace(1)")
        .replace("  %2 = getelementptr inbounds %struct.Span", "  br label %join\njoin:\n  %2 = getelementptr inbounds %struct.Span");
    assert!(offset_pointer_merges(&ll).is_none());
}

#[test]
fn merge_follows_a_chain_of_pointer_steps() {
    let mut ll = String::from("define void @k(i1 %c) {
entry:
  %a = alloca [8 x i32], align 4
  %x = getelementptr inbounds [8 x i32], ptr %a, i64 0, i64 1
  %y = getelementptr inbounds [8 x i32], ptr %a, i64 0, i64 2
  %p0 = select i1 %c, ptr %x, ptr %y
");
    for i in 0..256 {
        ll.push_str(&format!("  %p{} = getelementptr inbounds i32, ptr %p{i}, i64 0\n", i + 1));
    }
    ll.push_str("  %v = load i32, ptr %p256, align 4\n  ret void\n}\n");
    let out = offset_pointer_merges(&ll).unwrap();
    assert!(out.contains("%p256 = add i64 %p255, 0"));
    assert!(out.contains("ptr %a, i64 0, i64 %p256"));
}

#[test]
fn text_errors_skip_indexed_pointer_merges() {
    let ll = format!("{}\ndefine void @unfinished() {{\n", fixture!("b-thread-ternary"));
    let error = crate::native::ir::LlModule::parse(&ll).unwrap_err();
    assert!(error.contains("unterminated function unfinished"));
    // The complete first function is rewritable even with the truncated function after it.
    let rewritten = crate::indexed_merge_retry(&ll, Err("owned pointer phi".into()), |s| {
        Ok(s.contains("%ptrtab.base.cond = select"))
    });
    assert_eq!(rewritten, Ok(true));
    for message in [
        error.as_str(),
        "unresolved external shader function: missing",
        "unresolved external function @missing",
        "native emitter: unknown callee @missing",
        "unknown metadata !123",
    ] {
        let first: Result<(), String> = Err(message.into());
        let result = crate::indexed_merge_retry(&ll, first.clone(), |_| panic!("retried {message}"));
        assert_eq!(result, first);
    }
}

// The size limit is for the inliner only: a large module without helpers still gets its merges rewritten.
#[test]
fn large_module_without_helpers_is_rewritten() {
    let ll = fixture!("b-thread-cursor");
    let want = offset_pointer_merges(ll).expect("small module");
    for size in [256 * 1024, 256 * 1024 + 1] {
        let padded = format!(";{}\n{ll}", "x".repeat(size - ll.len() - 2));
        assert_eq!(padded.len(), size);
        let got = offset_pointer_merges(&padded).expect("padded module");
        assert_eq!(got.split_once('\n').unwrap().1.trim_end(), want.trim_end());
    }
}

#[test]
fn review_1_local_select_null_check() {
    use super::{load_bytes, Op, Operand};
    let ll = fixture!("review-1");
    let spv = crate::native::emit_vulkan_spirv(ll).unwrap();
    let module = load_bytes(&spv).unwrap();
    let def = |operand: &Operand| {
        let Operand::IdRef(id) = *operand else { panic!("expected reference") };
        module.all_inst_iter().find(|i| i.result_id == Some(id)).unwrap()
    };
    let store = module.all_inst_iter().find(|i| i.class.opcode == Op::Store).unwrap();
    let zext = def(&store.operands[1]);
    assert_eq!(zext.class.opcode, Op::Select);
    let cmp = def(&zext.operands[0]);
    assert_eq!(cmp.class.opcode, Op::CopyObject);
    assert_eq!(def(&cmp.operands[0]).class.opcode, Op::ConstantFalse);
    validate(ll);
}

#[test]
fn review_2_orders_negative_index() {
    use super::{load_bytes, Op};
    for (pred, signed, unsigned) in [
        ("ult", Op::SLessThan, Op::ULessThan),
        ("ule", Op::SLessThanEqual, Op::ULessThanEqual),
        ("ugt", Op::SGreaterThan, Op::UGreaterThan),
        ("uge", Op::SGreaterThanEqual, Op::UGreaterThanEqual),
    ] {
        let ll = fixture!("review-2").replace("icmp ult", &format!("icmp {pred}"));
        let spv = crate::native::emit_vulkan_spirv(&ll).unwrap();
        let module = load_bytes(&spv).unwrap();
        assert!(module.all_inst_iter().any(|i| i.class.opcode == signed));
        assert!(!module.all_inst_iter().any(|i| i.class.opcode == unsigned));
    }
}

fn check_byte_compare(spv: &[u8], op: super::Op, limit: u64) {
    use super::{load_bytes, Op, Operand};
    let module = load_bytes(spv).unwrap();
    let def = |operand: &Operand| {
        let Operand::IdRef(id) = *operand else { panic!("expected reference") };
        module.all_inst_iter().find(|i| i.result_id == Some(id)).unwrap()
    };
    let cmp = module.all_inst_iter().find(|i| i.class.opcode == op).unwrap();
    let limit_id = def(&cmp.operands[1]);
    assert_eq!(limit_id.operands, [Operand::LiteralBit64(limit)]);
    let sum = def(&cmp.operands[0]);
    assert_eq!(sum.class.opcode, Op::IAdd);
    let scaled = def(&sum.operands[1]);
    assert_eq!(scaled.class.opcode, Op::IMul);
    assert_eq!(scaled.result_type, limit_id.result_type);
    assert_eq!(def(&scaled.operands[1]).operands, [Operand::LiteralBit64(4)]);
}

#[test]
fn review_3_flattens_cross_row_indices() {
    use super::Op;
    for (pred, op) in [("ult", Op::SLessThan), ("eq", Op::IEqual), ("ne", Op::INotEqual)] {
        let ll = fixture!("review-3").replace("icmp ult", &format!("icmp {pred}"));
        let spv = crate::native::emit_vulkan_spirv(&ll).unwrap();
        check_byte_compare(&spv, op, 16);
    }
}

#[test]
fn review_4_scales_raw_offsets_in_i64() {
    let spv = crate::native::emit_vulkan_spirv_all_buffers_raw(fixture!("review-4")).unwrap();
    check_byte_compare(&spv, super::Op::SGreaterThan, 4);
}

#[test]
fn review_5_first_member_shares_address() {
    let ll = fixture!("review-5");
    let out = offset_pointer_merges(ll).unwrap();
    assert!(out.contains(".object = icmp eq i64 0, 0"));
    assert!(out.contains(".index = icmp eq i64 0, 0"));
    assert!(out.contains("%cmp = and i1 "));

    let selected = ll.replace("  %cmp = icmp eq ptr %p0, %p1",
        "  %c = icmp eq i32 %i, 0\n  %s = select i1 %c, ptr %p0, ptr %p1\n  %cmp = icmp ne ptr %s, %p0");
    let out = offset_pointer_merges(&selected).unwrap();
    assert!(out.contains(".match = icmp eq i64 %ptrtab.base.s, 1"));
    assert!(out.contains(".match, i64 0, i64 %ptrtab.base.s"));
    assert!(out.contains("%cmp = or i1 "));
}

#[test]
fn review_6_orders_negative_helper_index() {
    let out = offset_pointer_merges(fixture!("review-6")).unwrap();
    assert!(out.contains("%prev = add i64 0, -1"));
    assert!(out.contains("%cmp = icmp slt i64 %prev, 0"));
    assert!(out.contains("getelementptr inbounds i32, ptr addrspace(1) %p, i64 %prev"));
    assert!(out.contains("%r = select i1 %cmp, i32 %val, i32 0"));
}

#[test]
fn review_7_resolves_readonly_helper_aliases() {
    let ll = fixture!("review-7");
    let out = offset_pointer_merges(ll).unwrap();
    assert!(out.contains("%ptrtab.base..inl0.p1 = add i64 0, 0"));
    assert!(out.contains("%ptrtab.base..inl0.q1 = add i64 0, 0"));
    assert!(out.contains(".index = icmp eq i64 %.inl0.p1, %.inl0.q1"));
    assert!(out.contains("getelementptr inbounds i32, ptr addrspace(1) %a, i64 %.inl0.p1"));

    let helper = &ll[ll.find("define internal").unwrap()..];
    assert!(offset_pointer_merges(helper).is_none());
    let separate = helper.replace("%p1, %q1", "%p1, %p\n  %other = icmp eq ptr addrspace(1) %q1, %q");
    assert!(offset_pointer_merges(&separate).is_some());
    let constant = helper.replace("addrspace(1)", "addrspace(2)").replace("icmp eq", "icmp ne");
    assert!(offset_pointer_merges(&constant).is_none());
}

#[test]
fn a_merge_of_two_steps_in_threadgroup_words_reads_the_word_of_its_arm() {
    let spv = crate::translate_native_no_retry(fixture!("lost-phi-workgroup-steps"), crate::passes::Stage::Kernel).unwrap();
    let asm = crate::disassemble(&spv).unwrap();
    let m = crate::spirv_module::load_bytes(&spv).unwrap();
    use crate::spirv_module::Operand;
    let word = |id: &Operand| m.types_global_values.iter().find(|i| i.result_id.map(Operand::IdRef).as_ref() == Some(id))
        .and_then(|i| match i.operands.first() { Some(Operand::LiteralBit32(n)) => Some(*n as i32), _ => None });
    // Bytes -4 and 4 of an address that is a whole number of words: one word before it or behind it.
    let steps: Vec<i32> = m.all_inst_iter().filter(|i| i.class.opcode == super::Op::IAdd).filter_map(|i| word(&i.operands[0]))
        .filter(|n| n.abs() == 1).collect();
    assert_eq!(steps, [-1, 1], "{asm}");
}

#[test]
fn a_read_through_a_merge_with_no_lowering_is_refused() {
    for (name, ll) in [
        ("select of two buffers", fixture!("lost-select-two-buffers")),
        ("three way phi of two buffers", fixture!("lost-phi-three-ways")),
    ] {
        let err = crate::translate_native_no_retry(ll, crate::passes::Stage::Kernel).expect_err(name);
        assert!(err.contains("from a pointer merge") || err.contains("an unmodeled pointer placeholder"), "{name}: {err}");
    }
}

fn indexed_locals(ll: &str) -> String {
    let rewritten = crate::native::join_chosen_locals(ll, true).expect("lower choices to indices");
    validate(ll);
    rewritten
}

fn refused_choice(ll: &str, original: &str) {
    assert!(crate::native::join_chosen_locals(ll, true).is_none());
    let error = crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).expect_err("an escaping pointer must not be lowered");
    assert!(error.contains("escape") || error.contains(original), "{error}");
}

const CONDITIONAL_SWAP: &str = include_str!("../../../tests/fixtures/pointers/chosen_k30.ll");

#[test]
fn conditional_swap_carries_both_indices() {
    let out = indexed_locals(CONDITIONAL_SWAP);
    assert!(out.contains("%q.050 = phi i64 [ 1, %for.body ], [ %spec.select44, %for.body7 ]"));
    assert!(out.contains("%p.049 = phi i64 [ 0, %for.body ], [ %spec.select, %for.body7 ]"));
    assert!(out.contains("%spec.select = select i1 %cmp11.not, i64 %p.049, i64 %q.050"));
    assert!(!out.contains("phi ptr"));
}

#[test]
fn conditional_swap_cannot_escape_on_a_backedge() {
    let ll = CONDITIONAL_SWAP.replace("  %mul = ", "  call void @escape(ptr %spec.select)\n  %mul = ");
    refused_choice(&ll, "differing structural sources");
}

const NULL_ARM: &str = include_str!("../../../tests/fixtures/pointers/chosen_k16.ll");

#[test]
fn null_is_distinct_from_both_locals() {
    let out = indexed_locals(NULL_ARM);
    assert!(out.contains("alloca [3 x i32]"));
    assert!(out.contains("%x. = select i1 %cmp, i64 0, i64 2"));
    assert!(out.contains("%cond5 = select i1 %cmp1.not, i64 0, i64 1"));
    assert!(out.contains("%cmp9 = icmp eq i64 %x., %cond5"));

    let nested = NULL_ARM.replace("  %and =", "\
  %maybe = phi ptr [ %x., %if.then ], [ null, %entry ]
  %test = icmp ne ptr null, %maybe
  %and =");
    let out = crate::native::join_chosen_locals(&nested, true).unwrap();
    assert!(out.contains("%maybe = phi i64 [ %x., %if.then ], [ 2, %entry ]"));
    assert!(out.contains("%test = icmp ne i64 2, %maybe"));
}

#[test]
fn nullable_address_cannot_escape() {
    let ll = NULL_ARM.replace("  br i1 %cmp,", "  call void @escape(ptr %x.)\n  br i1 %cmp,");
    refused_choice(&ll, "pointer placeholder");
    let stored = NULL_ARM.replace("  br i1 %cmp,", "  %slot = alloca ptr\n  store ptr %x., ptr %slot\n  br i1 %cmp,");
    assert!(crate::native::join_chosen_locals(&stored, true).is_none());
}

const LOCAL_TABLE: &str = include_str!("../../../tests/fixtures/pointers/chosen_k28.ll");

#[test]
fn local_table_holds_indices_and_reloads_them_at_runtime() {
    let out = indexed_locals(LOCAL_TABLE);
    assert!(out.contains("%tbl = alloca [2 x i64]"));
    assert!(out.contains("store i64 0, ptr %arrayinit.begin"));
    assert!(out.contains("store i64 1, ptr %arrayinit.element"));
    assert!(out.contains("%8 = load i64, ptr %arrayidx6"));
    assert!(out.contains("ptr %metal2vulkan.pick.locals, i64 0, i64 %8"));
    assert!(!out.contains(" x ptr]"));
}

#[test]
fn an_escaping_slot_stops_the_table_rewrite() {
    let ll = LOCAL_TABLE.replace("  store ptr %x", "  call void @escape(ptr %arrayinit.begin)\n  store ptr %x");
    refused_choice(&ll, "cannot reinterpret load");
    let foreign = LOCAL_TABLE.replace("store ptr %y", "store ptr @foreign");
    assert!(crate::native::join_chosen_locals(&foreign, true).is_none());
}

const MEMBER_OR_ELEMENT: &str = include_str!("../../../tests/fixtures/pointers/chosen_m4.ll");

#[test]
fn member_and_array_paths_share_one_scalar_index() {
    let out = indexed_locals(MEMBER_OR_ELEMENT);
    assert!(out.contains("alloca [15 x i32]"));
    assert!(out.contains("%arrayidx4 = add i64 1, %idxprom3"));
    assert!(out.contains("%arrayidx35 = add i64 1, %idxprom34"));
    assert!(out.contains("%arrayidx39 = add i64 7, %idxprom38"));
    assert!(out.contains("%cond41 = phi i64 [ %arrayidx35, %cond.true31 ], [ %arrayidx39, %cond.false36 ], [ 0, %for.body23 ]"));
    assert!(out.contains("store float 1.000000e+00, ptr %weight"));
}

#[test]
fn whole_object_use_prevents_field_splitting() {
    let ll = MEMBER_OR_ELEMENT.replace("  %count =", "  call void @escape(ptr %r)\n  %count =");
    refused_choice(&ll, "differing structural sources");
}

const ARRAY_COPY: &str = include_str!("../../../tests/fixtures/pointers/chosen_k26.ll");

#[test]
fn selected_array_record_copy_uses_all_elements() {
    let out = indexed_locals(ARRAY_COPY);
    assert!(out.contains("alloca [24 x i32]"));
    assert!(out.contains("%x.y = select i1 %cmp.not, i64 8, i64 0"));
    assert!(out.contains("%arrayidx7 = add i64 %x.y, %idxprom6"));
    assert!(out.contains(".src.index = add i64 %x.y, 7"));
    assert!(out.contains(".dst.index = add i64 16, 7"));
    assert_eq!(out.matches("store i32 %metal2vulkan.pick.copy.").count(), 32);
    assert!(!out.contains("call void @llvm.memcpy."));
}

#[test]
fn array_copy_refuses_escaped_aliases_and_partial_copies() {
    let ll = ARRAY_COPY.replace("  %sub =", "  call void @escape(ptr %7)\n  %sub =");
    refused_choice(&ll, "word pointer requested for byte storage");
    for size in ["i64 31, i1 false", "i64 32, i1 true"] {
        let bad = ARRAY_COPY.replacen("i64 32, i1 false", size, 1);
        assert!(crate::native::join_chosen_locals(&bad, true).is_none());
    }
}

const GROUP_COPY: &str = include_str!("../../../tests/fixtures/pointers/chosen_m5.ll");

#[test]
fn threadgroup_copy_branches_rejoin_around_one_barrier() {
    let out = indexed_locals(GROUP_COPY);
    assert!(out.contains("%cond.v = select i1 %tobool.not, i64 1, i64 0"));
    assert_eq!(out.matches("call void @air.wg.barrier").count(), 1);
    let (before, after) = out.split_once("call void @air.wg.barrier").unwrap();
    for (side, op) in [(before, "p3.p1"), (after, "p1.p3")] {
        assert_eq!(side.matches(&format!("call void @llvm.memcpy.{op}")).count(), 2);
        assert!(side.contains("ptr addrspace(3) %t1, i64 %metal2vulkan.pick.offset."));
        assert!(side.contains("ptr addrspace(3) %t2, i64 %metal2vulkan.pick.offset."));
        assert_eq!(side.matches("br i1 %metal2vulkan.pick.copy.").count(), 1);
    }
}

#[test]
fn threadgroup_copy_into_a_one_array_struct_reaches_every_word() {
    validate(&GROUP_COPY.replace("ptr addrspace(3) %cond.v, i64", "ptr addrspace(3) %t1, i64"));
}

#[test]
fn threadgroup_copy_cannot_duplicate_an_unknown_call() {
    let ll = GROUP_COPY.replace("  %1 =", "  call void @escape(ptr addrspace(3) %0)\n  %1 =");
    refused_choice(&ll, "access-chain contract");
}

#[test]
fn threadgroup_phi_keeps_matching_vector_offsets_and_relabels_the_backedge() {
    let ll = "define void @k(ptr addrspace(3) %a, ptr addrspace(3) %b, ptr addrspace(1) %src, i1 %c) {
entry:
  %left = getelementptr inbounds <4 x float>, ptr addrspace(3) %a, i64 2
  %right = getelementptr inbounds <4 x float>, ptr addrspace(3) %b, i64 3
  br label %loop
loop:
  %cursor = phi ptr addrspace(3) [ %left, %entry ], [ %next, %loop ]
  %next = select i1 %c, ptr addrspace(3) %cursor, ptr addrspace(3) %right
  call void @llvm.memcpy.p3.p1.i64(ptr addrspace(3) %cursor, ptr addrspace(1) %src, i64 16, i1 false)
  br label %loop
}
";
    let out = crate::native::join_chosen_locals(ll, true).unwrap();
    assert_eq!(out.matches(" = phi i64 ").count(), 2);
    assert_eq!(out.matches(", %metal2vulkan.pick.copy.8.end ]").count(), 2);
    assert!(out.contains("add i64 0, 2") && out.contains("add i64 0, 3"));
}

#[test]
fn a_buffer_cursor_of_a_state_machine_is_made_from_its_index_at_every_merge() {
    // A cursor that is both stepped and read directly. A phi of buffer pointers reads a wrong address in Mesa.
    let ll = fixture!("state_machine_cursors");
    use super::{load_bytes, Op, StorageClass};
    let spv = crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).unwrap();
    let module = load_bytes(&spv).unwrap();
    let buffer_pointers: Vec<_> = module.all_inst_iter()
        .filter(|i| i.class.opcode == Op::TypePointer
            && matches!(i.operands[0], super::Operand::StorageClass(StorageClass::StorageBuffer)))
        .filter_map(|i| i.result_id)
        .collect();
    assert!(!buffer_pointers.is_empty());
    assert!(!module.all_inst_iter()
        .any(|i| i.class.opcode == Op::Phi && i.result_type.is_some_and(|ty| buffer_pointers.contains(&ty))));
}

#[test]
fn a_bare_threadgroup_variable_in_a_phi_names_its_first_element() {
    let ll = include_str!("../../../tests/fixtures/pointers/first_element_phi.ll");
    crate::translate_native_no_retry(ll, crate::passes::Stage::Kernel).unwrap();
}

/// Two of the three edges bring the same element of %q, so they get a merge of their own first. The merge with the
/// element of %p took %p for that one too. The write before the read keeps the read out of the edges.
#[test]
fn a_merge_of_a_merge_keeps_both_arrays() {
    let ll = r#"define void @k(ptr addrspace(1) %o) {
entry:
  %p = alloca [8 x i32], align 4
  %q = alloca [8 x i32], align 4
  %z = alloca [4 x i32], align 4
  %c = load i32, ptr addrspace(1) %o, align 4
  %n = and i32 %c, 3
  %i = zext i32 %n to i64
  %pi = getelementptr inbounds [8 x i32], ptr %p, i64 0, i64 %i
  store i32 %c, ptr %pi, align 4
  %q5 = getelementptr inbounds [8 x i32], ptr %q, i64 0, i64 5
  store i32 7, ptr %q5, align 4
  %first = icmp eq i32 %c, 0
  br i1 %first, label %m, label %b
b:
  %second = icmp eq i32 %c, 1
  br i1 %second, label %m, label %d
d:
  store i32 77, ptr %q, align 4
  br label %m
m:
  %r = phi ptr [ %pi, %entry ], [ %q5, %b ], [ %q5, %d ]
  %w = getelementptr inbounds [4 x i32], ptr %z, i64 0, i64 %i
  store i32 5, ptr %w, align 4
  %x = load i32, ptr %r, align 4
  store i32 %x, ptr addrspace(1) %o, align 4
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
"#;
    use super::{load_bytes, Op, Operand, StorageClass};
    let spv = crate::translate_native_no_retry_constructed_with_options(
        ll, crate::passes::Stage::Kernel, super::whole_workgroup_options(),
    ).unwrap();
    crate::tools::spirv_val_bytes(&spv, std::path::Path::new("")).unwrap();
    let module = load_bytes(&spv).unwrap();
    let def = |id| module.all_inst_iter().find(|i| i.result_id == Some(id));
    let store = module.all_inst_iter().filter(|i| i.class.opcode == Op::Store).last().unwrap();
    // every local array that the value written last can come from
    let (mut open, mut seen, mut arrays) = (vec![store.operands[1].clone()], Vec::new(), Vec::new());
    while let Some(operand) = open.pop() {
        let Operand::IdRef(id) = operand else { continue };
        if seen.contains(&id) { continue; }
        seen.push(id);
        match def(id) {
            Some(i) if i.class.opcode == Op::Variable => {
                if i.operands[0] == Operand::StorageClass(StorageClass::Function) { arrays.push(id); }
            }
            // of a pointer only its variable counts, not the numbers that index it
            Some(i) if matches!(i.class.opcode, Op::Load | Op::AccessChain | Op::InBoundsAccessChain) => open.push(i.operands[0].clone()),
            Some(i) => open.extend(i.operands.iter().cloned()),
            None => {}
        }
    }
    assert_eq!(arrays.len(), 2, "{}", crate::disassemble(&spv).unwrap());
}

/// Null tests beside a pointer that comes and goes (`if (p) p += 2` in a loop): the flag follows a choice between null and
/// a step, and where the choice is only known at the end of the loop, the pointers become addresses.
#[test]
fn a_null_test_sees_the_null_of_a_choice() {
    let kernel = |body: &str| format!(r#"
target triple = "spirv-unknown-vulkan1.2"
define void @k(ptr addrspace(1) %a, ptr addrspace(1) %o, i32 %c) {{
entry:
  br label %loop
{body}}}
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4, !5}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"a"}}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}}
!5 = !{{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}}
"#);
    let translate = |ll: &str| crate::translate_sanitized_native(ll, crate::passes::Stage::Kernel, std::path::Path::new(""));
    let merged = kernel(r#"loop:
  %i = phi i32 [ 0, %entry ], [ %next, %join ]
  %p = phi ptr addrspace(1) [ null, %entry ], [ %q, %join ]
  %s = add i32 %i, %c
  %way = and i32 %s, 3
  switch i32 %way, label %step [
    i32 0, label %set
    i32 2, label %join
  ]
set:
  %z = zext i32 %i to i64
  %fresh = getelementptr inbounds i8, ptr addrspace(1) %a, i64 %z
  br label %join
step:
  %none = icmp eq ptr addrspace(1) %p, null
  %far = getelementptr inbounds i8, ptr addrspace(1) %p, i64 2
  %kept = select i1 %none, ptr addrspace(1) null, ptr addrspace(1) %far
  br label %join
join:
  %q = phi ptr addrspace(1) [ %fresh, %set ], [ null, %loop ], [ %kept, %step ]
  %empty = icmp eq ptr addrspace(1) %q, null
  %one = zext i1 %empty to i32
  %place = zext i32 %i to i64
  %out = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %place
  store i32 %one, ptr addrspace(1) %out, align 4
  %next = add i32 %i, 1
  %end = icmp eq i32 %next, 24
  br i1 %end, label %done, label %loop
done:
  ret void
"#);
    use super::{load_bytes, Op, Operand};
    let module = load_bytes(&translate(&merged).expect("translate")).unwrap();
    let opcode = |operand: &Operand| {
        let Operand::IdRef(id) = *operand else { panic!("expected reference") };
        module.all_inst_iter().find(|i| i.result_id == Some(id)).unwrap().class.opcode
    };
    let bools = module.all_inst_iter().find(|i| i.class.opcode == Op::TypeBool).unwrap().result_id;
    let flag = module.all_inst_iter().find(|i| i.class.opcode == Op::Phi && i.result_type == bools && i.operands.len() == 6).expect("a flag of three arms");
    let arms = flag.operands.iter().step_by(2).map(opcode).collect::<Vec<_>>();
    assert_eq!(arms, [Op::ConstantFalse, Op::ConstantTrue, Op::Select]);

    let back_edge = kernel(r#"loop:
  %i = phi i32 [ 0, %entry ], [ %next, %join ]
  %p = phi ptr addrspace(1) [ %a, %entry ], [ %kept, %join ]
  %none = icmp eq ptr addrspace(1) %p, null
  br i1 %none, label %join, label %read
read:
  %v = load i8, ptr addrspace(1) %p, align 1
  br label %join
join:
  %x = phi i8 [ 77, %loop ], [ %v, %read ]
  %hit = icmp eq i8 %x, 24
  %far = getelementptr inbounds i8, ptr addrspace(1) %p, i64 3
  %kept = select i1 %hit, ptr addrspace(1) null, ptr addrspace(1) %far
  %wide = zext i8 %x to i32
  %place = zext i32 %i to i64
  %out = getelementptr inbounds i32, ptr addrspace(1) %o, i64 %place
  store i32 %wide, ptr addrspace(1) %out, align 4
  %next = add i32 %i, 1
  %end = icmp eq i32 %next, 24
  br i1 %end, label %done, label %loop
done:
  ret void
"#);
    // The flag of the back edge is made after the loop's merge needs it.
    let spv = translate(&back_edge).expect("translate");
    crate::tools::spirv_val_bytes(&spv, std::path::Path::new("")).expect("validate");
    let module = crate::spirv_module::load_bytes(&spv).expect("load");
    let opcode = |operand: &Operand| {
        let Operand::IdRef(id) = *operand else { panic!("expected reference") };
        module.all_inst_iter().find(|i| i.result_id == Some(id)).map(|i| i.class.opcode)
    };
    let bools = module.types_global_values.iter().find(|i| i.class.opcode == Op::TypeBool).and_then(|i| i.result_id);
    let flags = module.all_inst_iter().filter(|i| i.class.opcode == Op::Phi && i.result_type == bools);
    let arms = flags.map(|flag| flag.operands.iter().step_by(2).map(opcode).collect::<Vec<_>>()).collect::<Vec<_>>();
    assert!(arms.contains(&vec![Some(Op::ConstantFalse), Some(Op::Select)]), "{arms:?}");
}

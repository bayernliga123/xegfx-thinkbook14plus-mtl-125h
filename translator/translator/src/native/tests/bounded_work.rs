use crate::native::psb_value_select::{rewrite_cross_binding_pointer_merges_to_values, tests::build_two_buffer_select};
use crate::spirv_module::{Block, Function, Instruction, Module, ModuleHeader, Operand::IdRef};
use spirv::{Op, Word};
use crate::fxhash::HashMap;
use crate::native::emitter::{pointer_network, Emitter};
use crate::native::ir::{LlModule, LlValue};
use std::collections::{BTreeMap, BTreeSet};
use crate::native::cfg::graph::cfg_builds_during;
use crate::passes::Stage;

fn loop_exit_selection_chain(groups: usize) -> String {
    let mut out = String::from(
        r#"target triple = "air64_v28-apple-macosx26.5.0"

%Words = type { [1024 x i32] }

define void @k(ptr addrspace(1) %out) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %inext, %latch ]
  br label %h0
"#,
    );
    for group in 0..groups {
        let word = group % 1024;
        out.push_str(&format!(
            "h{group}:
  %p{group} = getelementptr inbounds %Words, ptr addrspace(1) %out, i64 0, i32 0, i64 {word}
  %v{group} = load i32, ptr addrspace(1) %p{group}
  %c{group} = icmp sgt i32 %v{group}, 0
  br i1 %c{group}, label %t{group}, label %h{next}
t{group}:
  %tv{group} = add i32 %v{group}, 1
  %tc{group} = icmp sgt i32 %tv{group}, 3
  br i1 %tc{group}, label %exit, label %h{next}
",
            next = group + 1
        ));
    }
    out.push_str(&format!(
        r#"h{groups}:
  br label %latch

latch:
  %inext = add i32 %i, 1
  %done = icmp slt i32 %inext, 16
  br i1 %done, label %loop, label %exit

exit:
  ret void
}}

!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3}}
!3 = !{{i32 0, !"air.buffer", !"air.buffer_size", i32 4096, !"air.struct_type_info", !4, !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.arg_type_name", !"Words", !"air.arg_name", !"out"}}
!4 = !{{i32 0, i32 4096, i32 0, !"uint", !"v0"}}
"#
    ));
    out
}

const GROUPS: usize = 6;

const MAX_CFG_BUILDS: usize = 1400;

#[test]
fn a_shared_loop_exit_is_not_re_analyzed_once_per_split() {
    let scratch = std::env::temp_dir().join(format!(
        "m2v_bounded_work_{}_{:?}",
        std::process::id(),
        std::thread::current().id()
    ));
    std::fs::create_dir_all(&scratch).expect("scratch directory");
    let source = loop_exit_selection_chain(GROUPS);
    let (translated, builds) =
        cfg_builds_during(|| crate::translate_sanitized_native(&source, Stage::Kernel, &scratch));
    let _ = std::fs::remove_dir_all(&scratch);

    translated.expect("the generated kernel translates");
    assert!(
        builds <= MAX_CFG_BUILDS,
        "translating a {GROUPS}-selection kernel built {builds} source CFGs (bound {MAX_CFG_BUILDS}); \
         some pass is deriving the whole function again after a graph edit instead of maintaining \
         what it already had, which is how the 20-second per-attempt ceiling gets broken"
    );
}

#[test]
fn swapped_memcpy_destinations_clobber_both_shadows() {
    let ir = LlModule::parse(r#"define void @k(ptr addrspace(1) %src, ptr addrspace(1) %dst, i1 %again) {
entry:
  %a = alloca i32
  %b = alloca i32
  call void @llvm.memcpy.p0.p1.i64(ptr %a, ptr addrspace(1) %src, i64 4, i1 false)
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %a, i64 4, i1 false)
  call void @llvm.memcpy.p0.p1.i64(ptr %b, ptr addrspace(1) %src, i64 4, i1 false)
  br label %loop
loop:
  %x = phi ptr [ %y, %loop ], [ %a, %entry ]
  %y = phi ptr [ %z, %loop ], [ %b, %entry ]
  %z = freeze ptr %x
  store i32 7, ptr %x
  br i1 %again, label %loop, label %exit
exit:
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %a, i64 4, i1 false)
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %b, i64 4, i1 false)
  ret void
}
"#).unwrap();
    let blocks: Vec<_> = ir.functions[0].blocks.iter().map(|b| b.typed.as_deref().unwrap()).collect();
    let empty = HashMap::default();
    let shadows = crate::native::tir::analyze_tir_raw_memcpy_shadows(&blocks, &empty, &empty, &empty);
    assert_eq!(shadows, crate::fxhash::map_from([((0, 3), (0, 2))]));
}

#[test]
fn swapped_local_roots_leave_a_prior_load_forwardable() {
    // The text pass recognizes lifetime markers by substring, including in comments.
    let source = r#"define void @k(ptr addrspace(1) %in, i1 %again) {
entry:
  %a = alloca { ptr addrspace(1) }
  %b = alloca { ptr addrspace(1) }
  %fa = getelementptr inbounds { ptr addrspace(1) }, ptr %a, i64 0, i32 0
  %fb = getelementptr inbounds { ptr addrspace(1) }, ptr %b, i64 0, i32 0
  store ptr addrspace(1) %in, ptr %fa
  store ptr addrspace(1) %in, ptr %fb
  %v = load ptr addrspace(1), ptr %fa
  store i32 1, ptr addrspace(1) %v
  br label %loop
loop:
  %x = phi ptr [ %y, %loop ], [ %a, %entry ] ; @llvm.lifetime.start
  %y = phi ptr [ %z, %loop ], [ %b, %entry ] ; @llvm.lifetime.start
  %z = bitcast ptr %x to ptr
  br i1 %again, label %loop, label %exit
exit:
  ret void
}
"#;
    let out = crate::native::local_field_forward::forward_local_pointer_fields(source).unwrap();
    assert!(out.contains("store i32 1, ptr addrspace(1) %in"));
}

fn shared_selects() -> String {
    let mut lines = String::new();
    for i in 1..=36 {
        let previous = i - 1;
        lines.push_str(&format!(
            "%s{i} = select i1 %c, ptr addrspace(2) %s{previous}, ptr addrspace(2) %s{previous}\n"
        ));
    }
    lines
}

fn pointer_block(body: &str) -> crate::native::cfg::BodyBlock {
    let mut lines: Vec<_> = body.lines().collect();
    lines.push("ret void");
    let typed = crate::native::tir::lower_block_carrier("entry", &lines, &HashMap::default()).unwrap();
    crate::native::cfg::BodyBlock {
        name: "entry".into(),
        role: crate::native::cfg::BlockRole::Normal,
        typed: Some(typed.into()),
    }
}

#[test]
fn shared_selects_keep_both_reinterpreted_roots() {
    let block = pointer_block(&format!("%a = getelementptr float, ptr addrspace(2) %x, i64 0
%b = getelementptr half, ptr addrspace(2) %y, i64 0
%s0 = select i1 %c, ptr addrspace(2) %a, ptr addrspace(2) %b
{}%p = phi ptr addrspace(2) [ %s36, %left ], [ %a, %right ]
%v = load float, ptr addrspace(2) %p", shared_selects()));
    let buffers = BTreeMap::from([("%x".into(), 0), ("%y".into(), 0)]);
    assert_eq!(pointer_network::reinterpret_mix_buffer_params(&[block], &buffers),
        BTreeSet::from(["%x".into(), "%y".into()]));
}

#[test]
fn widening_load_finds_the_root_under_shared_selects() {
    let block = pointer_block(&format!("%s0 = getelementptr {{ float, float }}, ptr addrspace(2) %x, i64 0, i32 0
{}%v = load <2 x float>, ptr addrspace(2) %s36", shared_selects()));
    let buffers = crate::fxhash::set_from(["%x".into()]);
    assert_eq!(pointer_network::cross_member_widening_load_roots(&[block], &buffers, &HashMap::default()),
        BTreeSet::from(["%x".into()]));
}

#[test]
fn shared_phi_arms_still_require_every_address() {
    let mut emitter = Emitter::new(LlModule::parse("define void @k() {\nentry:\n  ret void\n}\n").unwrap());
    let lines = (1..=36).map(|i| {
        let previous = i - 1;
        format!("%p{i} = phi ptr addrspace(1) [ %p{previous}, %left ], [ %p{previous}, %right ]\n")
    }).collect::<String>();
    let block = pointer_block(&lines);
    for inst in &block.typed.as_ref().unwrap().insts {
        let (_, arms) = inst.phi_incoming().as_ref().unwrap();
        emitter.tir_phi_incomings.insert(inst.result.clone().unwrap(), arms.clone());
    }
    let root = LlValue::Local("%p36".into());
    assert!(!emitter.bda_phi_value_is_addressable(&root));
    emitter.tir_phi_incomings.insert("%p0".into(), vec![(LlValue::Zero, "%entry".into())]);
    assert!(emitter.bda_phi_value_is_addressable(&root));
}

fn op(code: Op, ty: Word, result: Word, operands: &[Word]) -> Instruction {
    Instruction::new(code, Some(ty), Some(result), operands.iter().copied().map(IdRef).collect::<Vec<_>>())
}

#[test]
fn a_slot_path_growing_through_a_backedge_is_unknown() {
    use crate::slot_reaching::{analyze_spirv_function_slots, SlotLoadResult, SpirvSlotQuery};
    let mut function = Function::new();
    let mut block = Block::new();
    block.instructions = vec![
        op(Op::Phi, 1, 10, &[12, 5, 20, 6]),
        op(Op::AccessChain, 2, 11, &[10, 7]),
        op(Op::Bitcast, 1, 12, &[11]),
        Instruction::new(Op::Store, None, None, vec![IdRef(11), IdRef(8)]),
        op(Op::Load, 3, 13, &[10]),
    ];
    function.blocks.push(block);
    let queries = crate::fxhash::map_from([(13, SpirvSlotQuery::Const { root: 10, slot: vec![0] })]);
    let analysis = analyze_spirv_function_slots(&function, |_| Some(0),
        |_, value, key| Some((key?.clone(), value)), &queries);
    assert_eq!(analysis.loads[&13], SlotLoadResult::Ambiguous);
}

#[test]
fn pointer_step_around_a_phi_declines_value_replay() {
    let mut module = build_two_buffer_select();
    let mut body = Block::new();
    body.label = Some(Instruction::new(Op::Label, None, Some(32), vec![]));
    let entry = &mut module.functions[0].blocks[0].instructions;
    entry.truncate(3);
    entry.push(Instruction::new(Op::Branch, None, None, vec![IdRef(32)]));
    body.instructions = vec![
        op(Op::Phi, 8, 44, &[42, 31, 45, 32]),
        op(Op::Load, 4, 43, &[44]),
        op(Op::PtrAccessChain, 8, 45, &[44, 12]),
        Instruction::new(Op::Branch, None, None, vec![IdRef(32)]),
    ];
    module.functions[0].blocks.push(body);
    let before = module.functions[0].blocks[1].instructions.clone();
    assert!(!rewrite_cross_binding_pointer_merges_to_values(&mut module));
    assert_eq!(module.functions[0].blocks[1].instructions, before);
}

#[test]
fn repeated_buffer_selects_replay_once_per_load() {
    let mut module = build_two_buffer_select();
    module.header = Some(ModuleHeader::new(100));
    let body = &mut module.functions[0].blocks[0].instructions;
    body.truncate(3);
    for id in 43..=78 {
        body.push(op(Op::Select, 8, id, &[11, id - 1, id - 1]));
    }
    body.push(op(Op::Load, 4, 79, &[78]));
    body.push(Instruction::new(Op::Return, None, None, vec![]));
    assert!(rewrite_cross_binding_pointer_merges_to_values(&mut module));
    let body = &module.functions[0].blocks[0].instructions;
    assert_eq!(body.iter().filter(|i| i.class.opcode == Op::Load).count(), 2);
    assert_eq!(body.iter().filter(|i| i.class.opcode == Op::Select).count(), 37);
}

fn image_selects() -> Module {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(Op::TypeImage, None, Some(1), vec![]),
        Instruction::new(Op::TypeSampledImage, None, Some(2), vec![IdRef(1)]),
        op(Op::ConstantTrue, 3, 4, &[]),
        op(Op::Undef, 5, 6, &[]),
    ];
    let mut block = Block::new();
    block.label = Some(Instruction::new(Op::Label, None, Some(7), vec![]));
    block.instructions = vec![
        op(Op::Load, 1, 10, &[8]),
        op(Op::Load, 1, 11, &[9]),
        op(Op::Select, 1, 12, &[4, 10, 11]),
    ];
    for id in 13..=48 {
        block.instructions.push(op(Op::Select, 1, id, &[4, id - 1, id - 1]));
    }
    let mut function = Function::new();
    function.blocks.push(block);
    module.functions.push(function);
    module
}

#[test]
fn shared_image_queries_replay_only_the_two_leaves() {
    let mut module = image_selects();
    module.functions[0].blocks[0].instructions.push(op(Op::ImageQuerySize, 50, 51, &[48]));
    assert!(crate::native::opaque_image_select::construct_opaque_image_selects(&mut module));
    assert_eq!(module.all_inst_iter().filter(|i| i.class.opcode == Op::ImageQuerySize).count(), 2);
}

#[test]
fn shared_image_samples_replay_only_the_two_leaves() {
    let mut module = image_selects();
    module.functions[0].blocks[0].instructions.extend([
        op(Op::SampledImage, 2, 49, &[48, 6]),
        op(Op::ImageSampleImplicitLod, 50, 51, &[49, 52]),
    ]);
    assert!(crate::native::opaque_image_select::construct_opaque_image_selects(&mut module));
    assert_eq!(module.all_inst_iter().filter(|i| i.class.opcode == Op::ImageSampleImplicitLod).count(), 2);
}

#[test]
fn shared_array_image_indices_are_folded_once() {
    let mut module = image_selects();
    module.types_global_values.extend([
        Instruction::new(Op::TypeBool, None, Some(3), vec![]),
        op(Op::Variable, 50, 51, &[]),
        op(Op::Constant, 52, 53, &[]),
        op(Op::Constant, 52, 54, &[]),
    ]);
    let body = &mut module.functions[0].blocks[0].instructions;
    body.splice(..0, [op(Op::AccessChain, 55, 8, &[51, 53]), op(Op::AccessChain, 55, 9, &[51, 54])]);
    // Block order need not be dominance order. Visit the outer select before its operands.
    body[4..].reverse();
    body.push(op(Op::ImageQuerySize, 56, 57, &[48]));
    assert!(crate::native::opaque_image_select::construct_opaque_image_selects(&mut module));
    let body = &module.functions[0].blocks[0].instructions;
    let indices: Vec<_> = body.iter().filter(|i| i.class.opcode == Op::Select).collect();
    assert_eq!(indices.len(), 1);
    assert_eq!(indices[0].result_type, Some(52));
    assert!(body.iter().any(|i| i.class.opcode == Op::Load && i.result_id == Some(48)));
}

#[test]
fn a_merge_name_collision_keeps_the_two_arrays() {
    let source = r#"@metal2vulkan.tgmerge.0 = internal addrspace(3) global [4 x i32] undef, align 4
@b = internal addrspace(3) global [4 x i32] undef, align 4
define void @k() {
entry:
  br label %loop
loop:
  %x = phi ptr addrspace(3) [ @metal2vulkan.tgmerge.0, %entry ], [ %y, %loop ]
  %y = phi ptr addrspace(3) [ @b, %entry ], [ %x, %loop ]
  br label %loop
}
"#;
    assert_eq!(crate::native::tg_merge::merge_swapped_threadgroup_arrays(source), source);
}

#[test]
fn a_forward_gep_cannot_make_its_own_phi_the_root() {
    let mut emitter = Emitter::new(LlModule::parse("define void @k() {\nentry:\n  ret void\n}\n").unwrap());
    let body = pointer_block("%p = phi ptr addrspace(1) [ %step, %loop ], [ %a, %entry ]
%step = getelementptr [2 x i32], ptr addrspace(1) %p, i64 0, i64 1");
    assert_eq!(emitter.test_forward_phi_root(body.typed.as_deref().unwrap(), "%p"), None);
}

fn deferred_selects(access: &str) -> Result<Module, String> {
    let source = format!(r#"@a = internal addrspace(1) global i32 7
define i32 @main(i1 %c, ptr addrspace(1) %buf) {{
entry:
  %s0 = select i1 %c, ptr addrspace(1) @a, ptr addrspace(1) %buf
{}  {access}
  ret i32 %v
}}
"#, shared_selects().replace("addrspace(2)", "addrspace(1)"));
    Emitter::new(LlModule::parse(&source)?).emit_with_sidecar(None).map(|(m, _)| m).map_err(|e| e.error)
}

#[test]
fn a_shared_deferred_pointer_loads_each_arm_once() {
    let module = deferred_selects("%v = load i32, ptr addrspace(1) %s36").unwrap();
    assert_eq!(module.all_inst_iter().filter(|i| i.class.opcode == Op::Load).count(), 2);
    assert_eq!(module.all_inst_iter().filter(|i| i.class.opcode == Op::Select).count(), 37);
}

#[test]
fn a_distributed_gep_refuses_excessive_guarded_paths() {
    let error = deferred_selects("%p = getelementptr i32, ptr addrspace(1) %s36, i64 0
  %v = load i32, ptr addrspace(1) %p").err().unwrap();
    assert!(error.contains("selected access tree too large"), "{error}");
}

#[test]
fn a_shared_table_tree_refuses_excessive_paths() {
    // Different member paths still require a tree. Whole tables now share one numeric selector.
    let source = format!(r#"%E = type {{ i16, i16 }}
@a = internal addrspace(2) constant [2 x %E] zeroinitializer
define i16 @main(i1 %c) {{
entry:
  %l = getelementptr [2 x %E], ptr addrspace(2) @a, i64 0, i64 0, i32 0
  %r = getelementptr [2 x %E], ptr addrspace(2) @a, i64 0, i64 0, i32 1
  %s0 = select i1 %c, ptr addrspace(2) %l, ptr addrspace(2) %r
{}  %v = load i16, ptr addrspace(2) %s36
  ret i16 %v
}}
"#, shared_selects());
    let error = Emitter::new(LlModule::parse(&source).unwrap()).emit_with_sidecar(None).err().unwrap();
    assert!(error.error.contains("selected access tree too large"), "{}", error.error);
}

#[test]
fn shared_sampler_selects_sample_each_candidate_once() {
    // An already normalized name bypasses the earlier text expansion.
    let ll = r#"
target triple = "spirv-unknown-vulkan1.2"
define void @k(ptr addrspace(1) %tex, ptr addrspace(2) %sampler0, ptr addrspace(2) %sampler1, ptr addrspace(1) %out, i32 %lane) {
entry:
  %xsmp.c = icmp eq i32 %lane, 0
  %s0 = select i1 %xsmp.c, ptr addrspace(2) %sampler0, ptr addrspace(2) %sampler1
SHARED  %sample = tail call { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) %tex, ptr addrspace(2) %s36, <2 x float> <float 2.500000e+00, float -5.000000e-01>, i1 true, <2 x i32> zeroinitializer, i1 false, float 0.000000e+00, float 0.000000e+00, i32 0)
  %color = extractvalue { <4 x float>, i8 } %sample, 0
  store <4 x float> %color, ptr addrspace(1) %out, align 16
  ret void
}

declare { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i1, float, float, i32)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6, !7}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>"}
!4 = !{i32 1, !"air.sampler", !"air.location_index", i32 0, i32 1}
!5 = !{i32 2, !"air.sampler", !"air.location_index", i32 1, i32 1}
!6 = !{i32 3, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"float4*"}
!7 = !{i32 4, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint"}
"#.replace("SHARED", &shared_selects().replace("%c,", "%xsmp.c,"));
    let scratch = std::env::temp_dir().join(format!("m2v_shared_sampler_{}", std::process::id()));
    std::fs::create_dir_all(&scratch).unwrap();
    let translated = crate::translate_sanitized_native(&ll, Stage::Kernel, &scratch);
    let _ = std::fs::remove_dir_all(&scratch);
    let asm = crate::disassemble(&translated.unwrap()).unwrap();
    assert_eq!(asm.lines().filter(|l| l.contains("OpImageSample") || l.contains("OpImageFetch")).count(), 2);
}

#[test]
fn only_the_extracted_path_of_a_shared_resource_wrapper_matters() {
    use crate::spirv_module::Operand::LiteralBit32;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    let mut block = Block::new();
    block.instructions.push(op(Op::CompositeConstruct, 1, 11, &[9, 10]));
    for id in 12..=47 {
        block.instructions.push(op(Op::CompositeConstruct, 1, id, &[id - 1, id - 1]));
    }
    for index in 0..=1 {
        let mut path = vec![IdRef(47)];
        path.extend((0..36).map(|_| LiteralBit32(0)));
        path.push(LiteralBit32(index));
        block.instructions.push(Instruction::new(Op::CompositeExtract, Some(2), Some(48 + index), path));
    }
    let mut function = Function::new();
    function.blocks.push(block);
    module.functions.push(function);
    let (aliases, roots) = crate::passes::test_resource_fields(module, 10);
    assert_eq!(aliases, crate::fxhash::set_from([10, 49]));
    assert_eq!(roots, vec![10]);
}

#[test]
fn an_extracted_table_in_shared_aggregates_still_needs_addresses() {
    let mut module = LlModule::parse("define void @k(i64 %i) {\nentry:\n  ret void\n}\n").unwrap();
    let ir = std::rc::Rc::make_mut(&mut module);
    let mut body = String::from("%v0 = alloca [2 x ptr addrspace(1)]\n");
    let mut ty = String::from("ptr");
    for i in 1..=36 {
        let prev = i - 1;
        ir.types.insert(format!("%T{i}"), crate::native::parse::parse_type(&format!("{{ {ty}, {ty} }}")).unwrap());
        body.push_str(&format!("%a{i} = insertvalue %T{i} undef, {ty} %v{prev}, 0
%v{i} = insertvalue %T{i} %a{i}, {ty} %v{prev}, 1\n"));
        ty = format!("%T{i}");
    }
    body.push_str(&format!("%t = extractvalue %T36 %v36{}
%p = getelementptr [2 x ptr addrspace(1)], ptr %t, i64 0, i64 %i
%addr = load ptr addrspace(1), ptr %p", ", 0".repeat(36)));
    ir.functions[0].blocks = vec![pointer_block(&body)];
    assert!(crate::native::emit_tiers::local_pointer_table_requires_bda(ir));
}

#[test]
fn repeated_named_fields_do_not_hide_a_later_table() {
    use crate::native::ir::LlType;
    let mut module = LlModule::parse("define void @k() {\nentry:\n  ret void\n}\n").unwrap();
    let ir = std::rc::Rc::make_mut(&mut module);
    let mut ty = LlType::Int(32);
    for i in 0..36 {
        let name = format!("%T{i}");
        ir.types.insert(name.clone(), LlType::Struct(vec![ty.clone(), ty]));
        ty = LlType::Named(name);
    }
    ir.functions[0].blocks = vec![pointer_block("%x = alloca %T35
%y = alloca [2 x %T35]
%z = alloca [2 x ptr addrspace(1)]")];
    assert!(crate::native::emit_tiers::has_local_device_pointer_table(ir));
}

#[test]
fn repeated_inline_sites_share_the_expansion_budget() {
    use crate::native::inline::try_inline_budgeted;
    let source = r#"define void @k() {
entry:
  call void @twice()
  ret void
}
define internal void @twice() {
entry:
  call void @leaf()
  call void @leaf()
  ret void
}
define internal void @leaf() {
entry:
  call void @effect()
  ret void
}
"#;
    let mut budget = 100;
    let expanded = try_inline_budgeted(source, &mut budget, None).unwrap();
    assert_eq!(expanded.matches("call void @effect()").count(), 2);
    let mut budget = 9;
    assert!(try_inline_budgeted(source, &mut budget, None).is_none());
}

#[test]
fn a_backedge_to_entry_does_not_prove_an_initializer() {
    let mut module = LlModule::parse(r#"@g = internal addrspace(2) global i8 0
define void @main() {
entry:
  store i8 1, ptr addrspace(2) @g
  %v = load i8, ptr addrspace(2) @g
  br label %entry
}
"#).unwrap();
    module.remove_dead_branches(false);
    assert!(module.functions[0].carrier_insts().any(|i| i.result.as_deref() == Some("%v")));
}

#[test]
fn cyclic_builder_does_not_supply_a_pointer_field() {
    let source = "%T = type { ptr }
define internal %T @build(ptr %p) {
  %v = insertvalue %T %v, ptr %p, 0
  ret %T %v
}
define ptr @k(ptr %p) {
  %x = call %T @build(ptr %p)
  %r = extractvalue %T %x, 0
  ret ptr %r
}
";
    assert_eq!(crate::native::inline::forward_builder_pointer_fields(source), source);
}

#[test]
fn recursive_or_explosive_named_layouts_are_refused_before_gep_inference() {
    let mut pairs = String::from("%T0 = type { i32 }\n");
    for i in 1..=36 {
        let p = i - 1;
        pairs.push_str(&format!("%T{i} = type {{ %T{p}, %T{p} }}\n"));
    }
    for types in ["%T36 = type { %T36 }\n", pairs.as_str()] {
        let source = format!("{types}define void @k(ptr %p) {{\nentry:\n  %slot = alloca %T36\n  %v = getelementptr %T36, ptr %p, i64 1\n  ret void\n}}\n");
        assert!(crate::chosen_pointer::choose_between_addresses(&source).unwrap_err().contains("named type expansion"));
        assert!(crate::native::byte_addressed_locals(&source).is_none());
        assert!(crate::native::inline::inline_and_forward_object_fields(&source).is_none());
        assert!(LlModule::parse(&source).unwrap_err().contains("named type expansion"));
    }
}

#[test]
fn inline_capabilities_visit_shared_types_once() {
    use crate::native::ir::{LlType, LlTypeCapability};
    let mut module = LlModule::parse_with_stage_meta("define void @main() {
  call void @leaf()
  ret void
}
define internal void @leaf() {
  %v = freeze %T35 undef
  ret void
}
", None, Some("main")).unwrap();
    let mut ty = LlType::Half;
    for i in 0..36 {
        let name = format!("%T{i}");
        std::rc::Rc::make_mut(&mut module).types.insert(name.clone(), LlType::Struct(vec![ty.clone(), ty]));
        ty = LlType::Named(name);
    }
    assert_eq!(module.inline_ordinary_leaf_helpers().splices, 1);
    assert!(module.preinlined_helper_type_capabilities.contains(&LlTypeCapability::Float16));
}

#[test]
fn duplicate_subarrays_cannot_expand_the_pointer_sidecar_without_bound() {
    let mut source = String::from("define void @main(ptr addrspace(1) %v0) {\nentry:\n");
    let mut ty = String::from("ptr addrspace(1)");
    for i in 1..=14 {
        let p = i - 1;
        source.push_str(&format!("  %a{i} = insertvalue [2 x {ty}] undef, {ty} %v{p}, 0
  %v{i} = insertvalue [2 x {ty}] %a{i}, {ty} %v{p}, 1\n"));
        ty = format!("[2 x {ty}]");
    }
    source.push_str("  ret void\n}\n");
    let error = Emitter::new(LlModule::parse(&source).unwrap()).emit_with_sidecar(None).err().unwrap();
    assert!(error.error.contains("aggregate pointer paths"), "{}", error.error);
}

#[test]
fn shared_matrix_indices_preserve_offset_and_alignment() {
    let mut insts = vec![Instruction::new(Op::Constant, Some(1), Some(2),
        vec![crate::spirv_module::Operand::LiteralBit64(8)])];
    for id in 3..=32 {
        insts.push(op(Op::IAdd, 1, id, &[id - 1, id - 1]));
    }
    assert_eq!(crate::passes::matrix_index_for_test(&insts, 32), (8i64 << 30, 3));
}

#[test]
fn shared_imageblock_coordinates_count_both_operands() {
    let mut source = String::from("define void @main(<2 x i16> %p0) {\nentry:\n");
    for i in 1..=14 {
        let p = i - 1;
        source.push_str(&format!("  %p{i} = add <2 x i16> %p{p}, %p{p}\n"));
    }
    source.push_str("  %ptr = tail call ptr addrspace(4) @air.imageblock_data(<2 x i16> %p14, i32 0, i16 0)
  ret void
}
declare ptr addrspace(4) @air.imageblock_data(<2 x i16>, i32, i16)
");
    let ir = LlModule::parse_with_stage_meta(&source, None, Some("main")).unwrap();
    assert_eq!(ir.imageblock_cell_scale, Some(1 << 14));
    assert_eq!(ir.imageblock_cell_scale_xy, Some([1 << 14; 2]));
}

#[test]
fn static_initializer_skips_a_shared_layout_to_find_the_last_field() {
    let mut source = String::from("%T0 = type { i8 }\n");
    for i in 1..=11 {
        let fields = vec![format!("%T{}", i - 1); 6].join(", ");
        source.push_str(&format!("%T{i} = type {{ {fields} }}\n"));
    }
    source.push_str(r#"%S = type { %T11, i8 }
@config = internal addrspace(2) global %S zeroinitializer, align 1
define internal void @init() section "air.static_init" {
  store i8 7, ptr addrspace(2) getelementptr inbounds (%S, ptr addrspace(2) @config, i64 0, i32 1), align 1
  ret void
}
define i8 @main() {
  %p = getelementptr inbounds %S, ptr addrspace(2) @config, i64 0, i32 1
  %v = load i8, ptr addrspace(2) %p, align 1
  ret i8 %v
}
"#);
    let folded = crate::meta::fold_static_init_struct_fields(&source).unwrap();
    assert!(folded.contains("ret i8 7"));
}

#[test]
fn cloned_selection_routes_share_the_original_growth_allowance() {
    use crate::native::cfg::{loopforest::analyze, structured_emit::*, BlockRole};
    let source = "define void @k(i1 %a, i1 %b) {
outer:
  br i1 %a, label %route, label %sibling
route:
  br i1 %b, label %shared, label %private
private:
  %x = phi i32 [ 1, %route ]
  br label %end
sibling:
  br label %shared
shared:
  br label %end
end:
  ret void
}
";
    let mut blocks = LlModule::parse(source).unwrap().functions[0].blocks.clone();
    blocks.iter_mut().find(|b| b.name == "%private").unwrap().role = BlockRole::LMerge;
    let mut merges = crate::fxhash::map_from([
        ("%outer".to_string(), "%end".to_string()),
        ("%route".to_string(), "%private".to_string()),
    ]);
    let owners = pure_enclosing_selection_owners(&blocks, &analyze(&blocks), &merges);
    // Earlier owners have already spent the plan's growth allowance.
    for i in 0..SELECTION_SYNTH_GROWTH_MAX_BLOCKS {
        let mut extra = blocks.last().unwrap().clone();
        extra.name = format!("%exit{i}");
        blocks.push(extra);
    }
    let before = merges.clone();
    let mut counter = 0;
    assert!(!materialize_pure_enclosing_selection_routes_for_owner(
        &mut blocks, &HashMap::default(), &mut merges, &owners, "%outer", &mut counter,
    ));
    assert_eq!(merges, before);
    assert_eq!(counter, 0);
}

#[test]
fn oversized_nested_memcpy_discards_even_the_first_copied_slot() {
    use crate::slot_reaching::SlotLoadResult;
    let mut tail = String::from("ptr addrspace(1)");
    for _ in 0..25 {
        tail = format!("[2 x {tail}]");
    }
    let ll = include_str!("../../../tests/fixtures/local_slot_memcpy.ll")
        .replace("%Pair = type { ptr addrspace(1), ptr addrspace(1) }",
            &format!("%Pair = type {{ ptr addrspace(1), ptr addrspace(1), {tail} }}"))
        .replace("i64 16, i1 false", "i64 268435472, i1 false");
    let ir = LlModule::parse(&ll).unwrap();
    let f = &ir.functions[0];
    let blocks: Vec<_> = f.blocks.iter().map(|b| b.typed.as_deref().unwrap()).collect();
    let slots = crate::native::tir::analyze_tir_local_pointer_slots(
        &blocks, &f.params, Some(&ir), &ir.types,
        &Default::default(), &Default::default(), &Default::default(), false,
    );
    assert_eq!(slots.load("%q0"), Some(&SlotLoadResult::Ambiguous));
    assert_eq!(slots.load("%q1"), Some(&SlotLoadResult::Ambiguous));
}

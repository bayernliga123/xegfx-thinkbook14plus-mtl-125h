//! `[[raster_order_group(n)]]`: one ordered section per fragment around the accesses.
use super::*;
use crate::passes::Stage;

const GROUP: &str = r#"!"air.raster_order_group", i32 0, "#;
const BUFFER: &str = r#"!3 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.raster_order_group", i32 0, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"b"}"#;
const TEXTURE: &str = r#"!3 = !{i32 1, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.raster_order_group", i32 0, !"air.arg_type_name", !"texture2d<uint, read_write>", !"air.arg_name", !"a"}"#;
const MEMBER: &str = r#"!3 = !{i32 1, !"air.indirect_buffer", !"air.buffer_size", i32 8, !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !6, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"Args", !"air.arg_name", !"ab"}
!6 = !{i32 0, i32 8, i32 0, !"uint", !"values", !"air.indirect_argument", !7}
!7 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.raster_order_group", i32 0, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"values"}"#;

fn fragment(resource: &str, body: &str, argument: &str) -> String {
    format!(
        r#"
%struct.Args = type {{ ptr addrspace(1) }}
declare i32 @air.convert.u.i32.f.f32(float)
declare void @air.discard_fragment()
declare ptr addrspace(2) @air.get_read_sampler()
declare {{ <4 x i32>, i8 }} @air.read_texture_2d.u.v4i32(ptr addrspace(1), ptr addrspace(2), <2 x i32>, <2 x i32>, i32, i32)
declare void @air.write_texture_2d.u.v4i32(ptr addrspace(1), <2 x i32>, <4 x i32>, i32, i32)

define i32 @f(<4 x float> %p, {resource}) {{
entry:
  %x = extractelement <4 x float> %p, i64 0
  %y = extractelement <4 x float> %p, i64 1
  %k = tail call i32 @air.convert.u.i32.f.f32(float %x)
  %at = zext i32 %k to i64
  %low = fcmp ogt float %y, 8.0
{body}
}}

!air.fragment = !{{!0}}
!0 = !{{ptr @f, !1, !2}}
!1 = !{{!5}}
!2 = !{{!4, !3}}
{argument}
!4 = !{{i32 0, !"air.position", !"air.center", !"air.no_perspective", !"air.arg_type_name", !"float4", !"air.arg_name", !"p"}}
!5 = !{{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"uint"}}
"#
    )
}

fn translate(ll: &str) -> Module {
    let bytes = crate::translate_sanitized_native(ll, Stage::Fragment, &std::env::temp_dir()).expect("translate");
    load_bytes(&bytes).expect("load")
}

fn count(module: &Module, op: Op) -> usize {
    module.all_inst_iter().filter(|i| i.class.opcode == op).count()
}

/// One section: begun in the entry block before every access, ended before every return; none without the attribute.
fn check(ll: &str, accesses: &[Op]) -> Module {
    let module = translate(ll);
    let asm = module.disassemble();
    assert!(asm.contains("PixelInterlockOrderedEXT"), "{asm}");
    let entry_id = match module.entry_points[0].operands[1] {
        Operand::IdRef(id) => id,
        _ => panic!("{asm}"),
    };
    let entry = module
        .functions
        .iter()
        .find(|f| f.def.as_ref().and_then(|d| d.result_id) == Some(entry_id))
        .expect("entry function");
    assert_eq!(count(&module, Op::BeginInvocationInterlockEXT), 1, "{asm}");
    let first = &entry.blocks[0].instructions;
    let begin = first
        .iter()
        .position(|i| i.class.opcode == Op::BeginInvocationInterlockEXT)
        .expect("the section begins in the entry block");
    // The only store of these programs in the entry block before the access would be the access itself.
    assert!(!first[..begin].iter().any(|i| accesses.contains(&i.class.opcode)), "{asm}");
    for op in accesses {
        assert!(count(&module, *op) > 0, "{op:?} is missing: {asm}");
    }
    let mut returns = 0;
    for block in &entry.blocks {
        for (at, i) in block.instructions.iter().enumerate() {
            if i.class.opcode == Op::Return {
                assert_eq!(block.instructions[at - 1].class.opcode, Op::EndInvocationInterlockEXT, "{asm}");
                returns += 1;
            }
        }
    }
    assert!(returns > 0, "{asm}");
    assert_eq!(count(&module, Op::EndInvocationInterlockEXT), returns, "{asm}");

    let plain = translate(&ll.replace(GROUP, "")).disassemble();
    assert!(!plain.contains("nterlock") && !plain.contains("OpMemoryBarrier"), "{plain}");
    module
}

const UPDATE: &str = "  %q = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %at
  %old = load i32, ptr addrspace(1) %q, align 4
  %new = mul i32 %old, 3
  store i32 %new, ptr addrspace(1) %q, align 4
";

#[test]
fn a_texture_with_a_raster_order_group_is_accessed_in_order() {
    let body = "  %y2 = tail call i32 @air.convert.u.i32.f.f32(float %y)
  %c0 = insertelement <2 x i32> poison, i32 %k, i64 0
  %c = insertelement <2 x i32> %c0, i32 %y2, i64 1
  %s = tail call ptr addrspace(2) @air.get_read_sampler()
  %r = tail call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) %a, ptr addrspace(2) %s, <2 x i32> %c, <2 x i32> zeroinitializer, i32 0, i32 3)
  %v = extractvalue { <4 x i32>, i8 } %r, 0
  %w = mul <4 x i32> %v, <i32 3, i32 3, i32 3, i32 3>
  tail call void @air.write_texture_2d.u.v4i32(ptr addrspace(1) %a, <2 x i32> %c, <4 x i32> %w, i32 0, i32 3)
  ret i32 %k";
    check(&fragment("ptr addrspace(1) %a", body, TEXTURE), &[Op::ImageRead, Op::ImageWrite]);
}

#[test]
fn a_buffer_with_a_raster_order_group_is_accessed_in_order() {
    check(&fragment("ptr addrspace(1) %b", &format!("{UPDATE}  ret i32 %k"), BUFFER), &[Op::Store]);
}

#[test]
fn an_argument_buffer_member_with_a_raster_order_group_is_accessed_in_order() {
    let body = format!(
        "  %slot = getelementptr inbounds %struct.Args, ptr addrspace(2) %ab, i64 0, i32 0
  %b = load ptr addrspace(1), ptr addrspace(2) %slot, align 8
{UPDATE}  ret i32 %k"
    );
    check(&fragment("ptr addrspace(2) %ab", &body, MEMBER), &[Op::Store]);
}

#[test]
fn the_ordered_section_begins_before_a_branch_with_the_access() {
    let body = format!("  br i1 %low, label %then, label %end\nthen:\n{UPDATE}  br label %end\nend:\n  ret i32 %k");
    let module = check(&fragment("ptr addrspace(1) %b", &body, BUFFER), &[Op::Store]);
    assert!(count(&module, Op::SelectionMerge) > 0);
}

#[test]
fn the_ordered_section_is_entered_once_around_a_loop() {
    let body = "  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %more ]
  %q = getelementptr inbounds i32, ptr addrspace(1) %b, i64 %i
  %old = load i32, ptr addrspace(1) %q, align 4
  %new = mul i32 %old, 3
  store i32 %new, ptr addrspace(1) %q, align 4
  %stop = icmp eq i32 %new, 77
  br i1 %stop, label %early, label %more
more:
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 9
  br i1 %done, label %end, label %loop
early:
  ret i32 5
end:
  ret i32 %k";
    let module = check(&fragment("ptr addrspace(1) %b", body, BUFFER), &[Op::Store]);
    assert_eq!(count(&module, Op::LoopMerge), 1);
}

#[test]
fn a_discard_in_the_ordered_section_waits_for_the_writes_before_it() {
    let body = format!(
        "{UPDATE}  br i1 %low, label %then, label %end
then:
  tail call void @air.discard_fragment()
  br label %end
end:
  ret i32 %k"
    );
    let module = check(&fragment("ptr addrspace(1) %b", &body, BUFFER), &[Op::Store]);
    let ops: Vec<Op> = module.all_inst_iter().map(|i| i.class.opcode).collect();
    let demote = ops.iter().position(|op| *op == Op::DemoteToHelperInvocation).expect("discard");
    assert_eq!(ops[demote - 1], Op::MemoryBarrier);
}

#[test]
fn a_colour_input_with_a_raster_order_group_needs_no_section() {
    let ll = r#"
define <4 x float> @f(<4 x float> %c) {
  ret <4 x float> %c
}
!air.fragment = !{!0}
!0 = !{ptr @f, !1, !2}
!1 = !{!3}
!2 = !{!4}
!3 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
!4 = !{i32 0, !"air.render_target", i32 0, !"air.raster_order_group", i32 0, !"air.arg_type_name", !"float4", !"air.arg_name", !"c"}
"#;
    assert_eq!(count(&translate(ll), Op::BeginInvocationInterlockEXT), 0);
}

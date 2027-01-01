use super::{load_bytes, variable_pointee_type, Decoration, Module, Op, Operand, Word};
use crate::passes::Stage;
use crate::spirv_module::Instruction;
use spirv::{Capability, ImageFormat, ImageOperands, Scope};

fn translate(air: &str, stage: Stage) -> Module {
    let (ll, _) = crate::tools::sanitize_ll_text_with_datalayout(air);
    let bytes = crate::translate_sanitized_native(&ll, stage, std::path::Path::new("")).unwrap();
    load_bytes(bytes).unwrap()
}

#[test]
fn integer_copy_of_a_selected_texture_is_a_pointer_load() {
    let ll = r#"
%T = type { ptr addrspace(1) }
%A = type { [3 x %T] }
define void @k(ptr addrspace(1) %x, ptr addrspace(1) %y, ptr addrspace(1) %z, ptr addrspace(1) %out) {
entry:
  %a = alloca %A, align 8
  %p = getelementptr inbounds %A, ptr %a, i64 0, i32 0, i64 0, i32 0
  %q = getelementptr inbounds %A, ptr %a, i64 0, i32 0, i64 1, i32 0
  %r = getelementptr inbounds %A, ptr %a, i64 0, i32 0, i64 2, i32 0
  store ptr addrspace(1) %x, ptr %p, align 8
  store ptr addrspace(1) %y, ptr %q, align 8
  store ptr addrspace(1) %z, ptr %r, align 8
  %input = load i32, ptr addrspace(1) %out, align 4
  %idx = urem i32 %input, 3
  %at = getelementptr inbounds %A, ptr %a, i64 0, i32 0, i32 %idx
  %slot = bitcast ptr %at to ptr
  %bits = load i64, ptr %slot, align 8
  %h = inttoptr i64 %bits to ptr addrspace(1)
  %s = call ptr addrspace(2) @air.get_read_sampler()
  %v = call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) %h, ptr addrspace(2) %s, <2 x i32> zeroinitializer, <2 x i32> zeroinitializer, i32 0, i32 0)
  %color = extractvalue { <4 x i32>, i8 } %v, 0
  %red = extractelement <4 x i32> %color, i32 0
  store i32 %red, ptr addrspace(1) %out, align 4
  ret void
}
declare ptr addrspace(2) @air.get_read_sampler()
declare { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1), ptr addrspace(2), <2 x i32>, <2 x i32>, i32, i32)
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"x"}
!4 = !{i32 1, !"air.texture", !"air.location_index", i32 4, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"y"}
!5 = !{i32 2, !"air.texture", !"air.location_index", i32 5, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"z"}
!6 = !{i32 3, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
"#;
    let fixed = crate::native::texture_slots::canonical_handle_loads(ll).unwrap().unwrap();
    assert!(fixed.contains("%h = load ptr addrspace(1), ptr %slot, align 8"));
    assert!(!fixed.contains("%bits"));
    let m = translate(ll, Stage::Kernel);
    assert_eq!(m.all_inst_iter().filter(|i| i.class.opcode == Op::ImageFetch).count(), 3);
    assert!(crate::native::texture_slots::canonical_handle_loads(&ll.replace("  %h = inttoptr", "  %raw = add i64 %bits, 1\n  %h = inttoptr")).is_err());
}

fn find(m: &Module, op: Op) -> &Instruction {
    m.all_inst_iter().find(|i| i.class.opcode == op)
        .unwrap_or_else(|| panic!("missing {op:?}\n{}", m.disassemble()))
}

fn def<'a>(m: &'a Module, arg: &Operand, op: Op) -> &'a [Operand] {
    let id = match arg {
        Operand::IdRef(id) | Operand::IdScope(id) | Operand::IdMemorySemantics(id) => *id,
        _ => panic!("expected an id, got {arg:?}"),
    };
    let i = m.all_inst_iter().find(|i| i.result_id == Some(id)).unwrap();
    assert_eq!(i.class.opcode, op, "{i:?}");
    &i.operands
}

fn constant(m: &Module, arg: &Operand, bits: u32) {
    assert_eq!(def(m, arg, Op::Constant), &[Operand::LiteralBit32(bits)]);
}

fn decorated(m: &Module, id: &Operand, d: Decoration, value: Word) {
    assert!(m.annotations.iter().any(|i| i.class.opcode == Op::Decorate
        && i.operands == [id.clone(), Operand::Decoration(d), Operand::LiteralBit32(value)]));
}

#[test]
fn texture_atomic_offsets_and_formats() {
    let air = include_str!("../../../tests/fixtures/texture_arguments/texture-atomic.ll");
    for (operation, signed, op) in [
        ("fetch_add", false, Op::AtomicIAdd),
        ("fetch_sub", true, Op::AtomicISub),
        ("fetch_and", false, Op::AtomicAnd),
        ("fetch_or", false, Op::AtomicOr),
        ("fetch_xor", false, Op::AtomicXor),
        ("fetch_min", false, Op::AtomicUMin),
        ("fetch_min", true, Op::AtomicSMin),
        ("fetch_max", false, Op::AtomicUMax),
        ("fetch_max", true, Op::AtomicSMax),
        ("exchange", true, Op::AtomicExchange),
    ] {
        let mut ll = air.replace("fetch_add", operation);
        if signed {
            ll = ll.replace(".u.v4i32", ".s.v4i32").replace("texture2d<uint", "texture2d<int");
        }
        let m = translate(&ll, Stage::Kernel);
        let args = &find(&m, op).operands;
        assert_eq!(args.len(), 4);
        constant(&m, &args[1], Scope::Device as u32);
        constant(&m, &args[2], 0);
        let address = def(&m, &args[0], Op::ImageTexelPointer);
        assert_eq!(address.len(), 3);
        constant(&m, &address[2], 0);
        let sum = def(&m, &address[1], Op::IAdd);
        assert_eq!(sum.len(), 2);
        let format = if signed { ImageFormat::R32i } else { ImageFormat::R32ui };
        let Operand::IdRef(var) = address[0] else { panic!("missing image pointer") };
        let image = Operand::IdRef(variable_pointee_type(&m, var).unwrap());
        assert_eq!(def(&m, &image, Op::TypeImage)[6], Operand::ImageFormat(format));
        let lane = if signed { &def(&m, &args[3], Op::Bitcast)[0] } else { &args[3] };
        assert_eq!(def(&m, lane, Op::CompositeExtract)[1], Operand::LiteralBit32(0));
    }
}

#[test]
fn implicit_lod_uses_dynamic_clamp() {
    let air = include_str!("../../../tests/fixtures/texture_arguments/min-lod.ll");
    let m = translate(air, Stage::Fragment);
    assert_eq!(Capability::MinLod as u32, 42);
    let requires_min = |m: &Module| m.capabilities.iter().any(|i|
        i.operands == [Operand::Capability(Capability::MinLod)]);
    assert!(requires_min(&m));
    let sample = &find(&m, Op::ImageSampleImplicitLod).operands;
    assert_eq!(sample.len(), 4);
    assert_eq!(sample[2], Operand::ImageOperands(ImageOperands::MIN_LOD));
    let choice = def(&m, &sample[3], Op::Select);
    constant(&m, &choice[1], 1.0f32.to_bits());
    constant(&m, &choice[2], 2.0f32.to_bits());

    let biased = air.replace("float 0.000000e+00, float %clamp", "float 5.000000e-01, float %clamp")
        .replace("<2 x i32> zeroinitializer", "<2 x i32> <i32 1, i32 0>");
    let m = translate(&biased, Stage::Fragment);
    let sample = &find(&m, Op::ImageSampleImplicitLod).operands;
    assert_eq!(sample.len(), 6);
    assert_eq!(sample[2], Operand::ImageOperands(
        ImageOperands::BIAS | ImageOperands::CONST_OFFSET | ImageOperands::MIN_LOD));
    constant(&m, &sample[3], 0.5f32.to_bits());
    let offset = def(&m, &sample[4], Op::ConstantComposite);
    assert_eq!(offset.len(), 2);
    constant(&m, &offset[0], 1);
    constant(&m, &offset[1], 0);
    def(&m, &sample[5], Op::Select);

    let explicit = translate(&air.replace("i1 false, float", "i1 true, float"), Stage::Fragment);
    assert!(!requires_min(&explicit));
    let sample = &find(&explicit, Op::ImageSampleExplicitLod).operands;
    assert_eq!(sample.len(), 4);
    assert_eq!(sample[2], Operand::ImageOperands(ImageOperands::LOD));
    constant(&explicit, &sample[3], 0);

    let plain = translate(&air.replace("float %clamp", "float 0.000000e+00"), Stage::Fragment);
    assert!(!requires_min(&plain));
    assert_eq!(find(&plain, Op::ImageSampleImplicitLod).operands.len(), 2);
}

fn table_cell<'a>(m: &'a Module, value: &Operand, lane: u32) -> &'a Operand {
    let load = def(m, value, Op::Load);
    let path = def(m, &load[0], Op::AccessChain);
    assert_eq!(path.len(), 4);
    decorated(m, &path[0], Decoration::Binding, 640);
    constant(m, &path[1], 0);
    constant(m, &path[3], lane);
    &path[2]
}

fn check_index(m: &Module, cell: &Operand, first: u32, last: u32) {
    let sum = def(m, cell, Op::IAdd);
    constant(m, &sum[0], first);
    let clamp = def(m, &sum[1], Op::ExtInst);
    assert_eq!(clamp[1], Operand::LiteralExtInstInteger(spirv::GlslStd450Op::UMin as u32));
    constant(m, &clamp[3], last);
}

fn sampler_array(air: &str, base: u32, count: u32) -> Module {
    let m = translate(air, Stage::Kernel);
    assert_eq!(Op::ModuleProcessed as u32, 330);
    assert_eq!(find(&m, Op::ModuleProcessed).operands,
        [Operand::LiteralString("nvmtl.sampler-array".into())]);
    let sample = &find(&m, Op::ImageSampleExplicitLod).operands;
    assert_eq!(sample[2], Operand::ImageOperands(ImageOperands::LOD));
    assert_eq!(sample.len(), 4);
    constant(&m, &sample[3], 0);
    let pair = def(&m, &sample[0], Op::SampledImage);
    let sampler = def(&m, &pair[1], Op::Load);
    let path = def(&m, &sampler[0], Op::AccessChain);
    assert_eq!(path.len(), 2);
    decorated(&m, &path[0], Decoration::DescriptorSet, 2);
    decorated(&m, &path[0], Decoration::Binding, 1);
    check_index(&m, table_cell(&m, &path[1], 1), 64 + base, count - 1);
    assert!(m.annotations.iter().any(|i| i.operands ==
        [pair[1].clone(), Operand::Decoration(Decoration::NonUniform)]));
    m
}

#[test]
fn all_sampler_slots_use_heap() {
    sampler_array(include_str!("../../../tests/fixtures/texture_arguments/samplers-16.ll"), 0, 16);
}

#[test]
fn texture_and_sampler_bases_are_independent() {
    let m = sampler_array(include_str!("../../../tests/fixtures/texture_arguments/texture-sampler-arrays.ll"), 1, 2);
    let pair = &find(&m, Op::SampledImage).operands;
    let image = def(&m, &pair[0], Op::Load);
    let path = def(&m, &image[0], Op::AccessChain);
    decorated(&m, &path[0], Decoration::DescriptorSet, 2);
    decorated(&m, &path[0], Decoration::Binding, 0);
    let slot = def(&m, &path[1], Op::BitwiseAnd);
    constant(&m, &slot[1], crate::reflect::BINDLESS_HEAP_SLOTS - 1);
    check_index(&m, table_cell(&m, &slot[0], 0), 68, 2);
}

#[test]
fn texture_nil_uses_presence_bit() {
    // Both single and range binding tests compile this same kernel.
    let air = include_str!("../../../tests/fixtures/texture_arguments/texture-nil.ll");
    for slot in [6u32, 31, 32, 127] {
        let ll = air.replace("i32 6, i32 1, !\"air.read\"", &format!("i32 {slot}, i32 1, !\"air.read\""));
        let m = translate(&ll, Stage::Kernel);
        assert_eq!(find(&m, Op::ModuleProcessed).operands, [Operand::LiteralString("nvmtl.texture-presence".into())]);
        let branch = find(&m, Op::BranchConditional);
        let test = def(&m, &branch.operands[0], Op::IEqual);
        constant(&m, &test[1], 0);
        let masked = def(&m, &test[0], Op::BitwiseAnd);
        constant(&m, &masked[1], 1 << (slot % 32));
        constant(&m, table_cell(&m, &masked[0], 1), 80 + slot / 32);
    }
}

#[test]
fn unread_argument_buffer_texture_tests_its_handle() {
    let m = translate(include_str!("../../../tests/fixtures/texture_arguments/argument-nil-only.ll"), Stage::Kernel);
    let mut words = Vec::new();
    for choice in m.all_inst_iter().filter(|i| i.class.opcode == Op::Select) {
        let test = def(&m, &choice.operands[0], Op::IEqual);
        constant(&m, &test[1], 0);
        let handle = def(&m, &test[0], Op::BitwiseAnd);
        constant(&m, &handle[1], crate::reflect::BINDLESS_HEAP_SLOTS - 1);
        let path = def(&m, &def(&m, &handle[0], Op::Load)[0], Op::InBoundsAccessChain);
        let Operand::LiteralBit32(word) = def(&m, path.last().unwrap(), Op::Constant)[0] else { panic!() };
        words.push(word);
    }
    assert_eq!(words, [0, 2]);
}

#[test]
fn atomic_load_compare_and_store_offsets() {
    let m = translate(include_str!("../../../tests/fixtures/texture_arguments/atomic-state.ll"), Stage::Kernel);
    for (op, n, offset) in [(Op::AtomicLoad, 3, 1), (Op::AtomicCompareExchange, 6, 1), (Op::AtomicStore, 4, 2)] {
        let args = &find(&m, op).operands;
        assert_eq!(args.len(), n);
        constant(&m, &args[1], Scope::Device as u32);
        constant(&m, &args[2], 0);
        let addr = def(&m, &args[0], Op::ImageTexelPointer);
        constant(&m, &addr[2], 0);
        let coord = def(&m, &addr[1], Op::IAdd);
        let delta = def(&m, &coord[1], Op::ConstantComposite);
        constant(&m, &delta[0], offset);
        constant(&m, &delta[1], 0);
    }
    let stored = def(&m, &find(&m, Op::AtomicStore).operands[3], Op::CompositeExtract);
    assert_eq!(stored[1], Operand::LiteralBit32(0));
    let old = def(&m, &stored[0], Op::CompositeInsert);
    assert_eq!(old[0], Operand::IdRef(find(&m, Op::AtomicLoad).result_id.unwrap()));
    assert_eq!(old[2], Operand::LiteralBit32(0));
    let cas = &find(&m, Op::AtomicCompareExchange).operands;
    constant(&m, &cas[3], 0);
    let desired = def(&m, &cas[4], Op::CompositeExtract);
    assert_eq!(desired[1], Operand::LiteralBit32(0));
    constant(&m, &def(&m, &desired[0], Op::ConstantComposite)[0], 7);
    let expected = def(&m, &cas[5], Op::CompositeExtract);
    def(&m, &expected[0], Op::Load);
    assert_eq!(expected[1], Operand::LiteralBit32(0));
}

#[test]
fn a_texture_chosen_among_four_reads_its_own_size() {
    let m = translate(include_str!("../../../tests/fixtures/texture_arguments/texture_ternary.ll"), Stage::Kernel);
    let fetch = find(&m, Op::ImageFetch);
    let size = find(&m, Op::ImageQuerySizeLod);
    assert_eq!(fetch.operands[0], size.operands[0], "both use the chosen texture");
}

pub(super) fn record_translation(
    air: &str,
    no_bindless_storage: bool,
) -> Result<(Module, crate::reflect::ShaderReflection), String> {
    let (ll, _) = crate::tools::sanitize_ll_text_with_datalayout(air);
    let options = crate::passes::TransformOptions { no_bindless_storage, ..Default::default() };
    let (bytes, reflected) = crate::translate_sanitized_native_reflected(
        &ll, Stage::Kernel, std::path::Path::new(""), options,
    )?;
    let standalone = crate::reflect_sanitized(&ll, Stage::Kernel, options)?;
    let sources = |r: &crate::reflect::ShaderReflection| {
        r.bindings.iter().filter_map(|b| Some((b.metal_index, b.descriptor, b.embedded_source?))).collect::<Vec<_>>()
    };
    assert_eq!(sources(&standalone), sources(&reflected));
    Ok((load_bytes(bytes).unwrap(), reflected))
}

fn record_source(r: &crate::reflect::ShaderReflection, index: u32, buffer: u32, offset: u32, binding: u32, count: u32) {
    use crate::reflect::{DescriptorLocation, ResourceKind};
    let b = r.binding_at(ResourceKind::EmbeddedArgBufferTexture, index).unwrap();
    let src = b.embedded_source.unwrap();
    assert_eq!((src.buffer_index, src.field_offset, src.argument_index), (buffer, offset, 0));
    assert_eq!(b.descriptor, Some(DescriptorLocation { set: 0, binding, count }));
    assert_eq!(b.texture_shape.unwrap().writable, binding >= 480);
}

/// An atomic on a texture that differs per thread: the pointer the atomic works on carries the mark, not only the
/// descriptor. Without it the GPU took the texture of the first thread for the whole group.
#[test]
fn an_atomic_on_a_texture_chosen_per_thread_is_marked() {
    let m = translate(include_str!("../../../tests/fixtures/texture_arguments/atomic-array.ll"), Stage::Kernel);
    let pointers: Vec<Word> = m
        .functions
        .iter()
        .flat_map(|function| &function.blocks)
        .flat_map(|block| &block.instructions)
        .filter(|inst| inst.class.opcode == Op::ImageTexelPointer)
        .filter_map(|inst| inst.result_id)
        .collect();
    assert_eq!(pointers.len(), 1);
    assert!(m.annotations.iter().any(|inst| {
        inst.operands == [Operand::IdRef(pointers[0]), Operand::Decoration(Decoration::NonUniform)]
    }));
}

/// Every texture index is a binding of its own in the driver's layout, so only the heap reaches element `i` of a bound
/// array when `i` is known at run time. Arrays of texture buffers were left out: every thread read one element.
#[test]
fn a_bound_array_of_texture_buffers_goes_through_the_heap() {
    let (m, _) = record_translation(include_str!("../../../tests/fixtures/texture_arguments/buffer-array.ll"), false).unwrap();
    let decorated = |id: Word, what: &[Operand]| {
        m.annotations.iter().any(|inst| inst.operands[0] == Operand::IdRef(id) && inst.operands[1..] == *what)
    };
    let body: Vec<&Instruction> =
        m.functions.iter().flat_map(|function| &function.blocks).flat_map(|block| &block.instructions).collect();
    let def = |operand: &Operand| {
        let Operand::IdRef(id) = operand else { panic!("{operand:?}") };
        *body.iter().find(|inst| inst.result_id == Some(*id)).unwrap()
    };
    let mut seen = Vec::new();
    for inst in &body {
        if !matches!(inst.class.opcode, Op::ImageFetch | Op::ImageQuerySize) {
            continue;
        }
        let image = def(&inst.operands[0]);
        let chain = def(&image.operands[0]);
        let Operand::IdRef(root) = chain.operands[0] else { panic!("{chain:?}") };
        assert!(decorated(root, &[Operand::Decoration(Decoration::DescriptorSet), Operand::LiteralBit32(2)]));
        assert!(decorated(root, &[Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(3)]));
        assert!(decorated(image.result_id.unwrap(), &[Operand::Decoration(Decoration::NonUniform)]));
        seen.push(inst.class.opcode);
    }
    assert!(seen.contains(&Op::ImageFetch) && seen.contains(&Op::ImageQuerySize), "{seen:?}");
}

/// The helper gets one element of a local array of structs with textures. Beside a third texture its reads had found no
/// image and answered zero without an error.
#[test]
fn a_helper_reads_the_textures_of_a_local_struct() {
    let m = translate(include_str!("../../../tests/fixtures/texture_arguments/helper-element.ll"), Stage::Kernel);
    let count = |op| m.all_inst_iter().filter(|inst| inst.class.opcode == op).count();
    assert_eq!((count(Op::ImageFetch), count(Op::ImageRead)), (2, 1));
}

/// Both calls to pick must read the sampled and storage fields, including those copied by memcpy.
#[test]
fn a_copied_struct_with_textures_is_never_read_as_zero() {
    let air = include_str!("../../../tests/fixtures/texture_arguments/struct-copy.ll");
    let (ll, _) = crate::tools::sanitize_ll_text_with_datalayout(air);
    let (bytes, reflection) = crate::translate_sanitized_native_reflected(
        &ll, Stage::Kernel, std::path::Path::new(""), Default::default(),
    ).unwrap();
    let module = load_bytes(bytes).unwrap();
    let count = |op| module.all_inst_iter().filter(|inst| inst.class.opcode == op).count();
    assert_eq!((count(Op::ImageFetch), count(Op::ImageRead)), (2, 2));
    assert!(!reflection.bindings.iter().any(|b| b.kind == crate::reflect::ResourceKind::TextureArray));
    assert!(crate::spirv_module::descriptor_bindings_in_set(&module, crate::reflect::BINDLESS_HEAP_SET)
        .contains(&crate::reflect::BINDLESS_HEAP_BINDING));
}

#[test]
fn texture_records_fixed() {
    use crate::meta::TextureDimension::{Buffer, D2, D3};
    let buffer = include_str!("../../../tests/fixtures/texture_records/write_buffer.ll").replace("i64 %n,", "i64 5,");
    for (air, offset, dim, arrayed) in [
        (include_str!("../../../tests/fixtures/texture_records/writeConst.ll"), 8, D2, false),
        (include_str!("../../../tests/fixtures/texture_records/writeConstUint.ll"), 16, D2, false),
        (include_str!("../../../tests/fixtures/texture_records/rwConst.ll"), 8, D2, false),
        (include_str!("../../../tests/fixtures/texture_records/write3d.ll"), 8, D3, false),
        (include_str!("../../../tests/fixtures/texture_records/writeLayer.ll"), 8, D2, true),
        (buffer.as_str(), 40, Buffer, false),
    ] {
        for off in [false, true] {
            let (m, r) = record_translation(air, off).unwrap();
            record_source(&r, 0, 0, 0, 480, 1);
            record_source(&r, 1, 0, offset, 481, 1);
            let shape = r.binding_at(crate::reflect::ResourceKind::EmbeddedArgBufferTexture, 1).unwrap().texture_shape.unwrap();
            assert_eq!((shape.dimension, shape.arrayed), (dim, arrayed));
            assert!(!crate::spirv_module::descriptor_bindings_in_set(&m, 2).contains(&2));
            let image = &find(&m, Op::ImageWrite).operands[0];
            let var = &def(&m, image, Op::Load)[0];
            decorated(&m, var, Decoration::DescriptorSet, 0);
            decorated(&m, var, Decoration::Binding, 481);
            if air.contains("@air.read_texture") {
                assert_eq!(&find(&m, Op::ImageRead).operands[0], image);
            }
        }
    }
}

#[test]
fn texture_records_multiple() {
    for (air, buffer, first, last) in [
        (include_str!("../../../tests/fixtures/texture_records/writeHelper.ll"), 0, 1, 16),
        (include_str!("../../../tests/fixtures/texture_records/copyBetween.ll"), 1, 2, 24),
    ] {
        for off in [false, true] {
            let (m, r) = record_translation(air, off).unwrap();
            let writes = m.all_inst_iter().filter(|i| i.class.opcode == Op::ImageWrite).collect::<Vec<_>>();
            assert_eq!(writes.len(), 2);
            for (i, offset) in [8, last].into_iter().enumerate() {
                let index = first + i as u32;
                record_source(&r, index, buffer, offset, 480 + index, 1);
                let var = &def(&m, &writes[i].operands[0], Op::Load)[0];
                decorated(&m, var, Decoration::Binding, 480 + index);
            }
            let heap = crate::spirv_module::descriptor_bindings_in_set(&m, 2);
            assert_eq!(heap.contains(&0), buffer == 1);
            assert!(!heap.contains(&2));
        }
    }
}

#[test]
fn texture_records_member() {
    for off in [false, true] {
        let (m, r) = record_translation(include_str!("../../../tests/fixtures/texture_records/writeMember.ll"), off).unwrap();
        record_source(&r, 0, 0, 0, 480, 4);
        record_source(&r, 4, 0, 40, 484, 4);
        let ptr = &def(&m, &find(&m, Op::ImageWrite).operands[0], Op::Load)[0];
        let chain = def(&m, ptr, Op::AccessChain);
        decorated(&m, &chain[0], Decoration::Binding, 480);
        // Storage arrays share binding 480. The second range starts at 4 and the member is 2.
        if m.all_inst_iter().any(|i| i.class.opcode == Op::IAdd && i.result_id.map(Operand::IdRef).as_ref() == Some(&chain[1])) {
            let sum = def(&m, &chain[1], Op::IAdd);
            constant(&m, &sum[0], 4);
            constant(&m, &sum[1], 2);
        } else {
            constant(&m, &chain[1], 6);
        }
    }
}

#[test]
fn texture_records_reads() {
    // sampleConst.ll needs the sampler steps of the full entry point: see the wrapper
    for air in [include_str!("../../../tests/fixtures/texture_records/readConst.ll")] {
        for off in [false, true] {
            let (m, r) = record_translation(air, off).unwrap();
            record_source(&r, 0, 0, 0, 32, 1);
            assert!(r.binding_at(crate::reflect::ResourceKind::EmbeddedArgBufferTexture, 1).is_none());
            assert!(crate::spirv_module::descriptor_bindings_in_set(&m, 2).contains(&0));
        }
    }
}

#[test]
fn texture_records_dynamic() {
    for (air, binding) in [
        (include_str!("../../../tests/fixtures/texture_records/writeUniform.ll"), 2),
        (include_str!("../../../tests/fixtures/texture_records/writeVarying.ll"), 2),
        (include_str!("../../../tests/fixtures/texture_records/write_buffer.ll"), 4),
    ] {
        let (m, r) = record_translation(air, false).unwrap();
        record_source(&r, 0, 0, 0, 480, 1);
        assert!(r.binding_at(crate::reflect::ResourceKind::EmbeddedArgBufferTexture, 1).is_none());
        let ptr = &def(&m, &find(&m, Op::ImageWrite).operands[0], Op::Load)[0];
        let var = &def(&m, ptr, Op::AccessChain)[0];
        decorated(&m, var, Decoration::DescriptorSet, 2);
        decorated(&m, var, Decoration::Binding, binding);
        assert_eq!(record_translation(air, true).unwrap_err(), crate::missing_heap_binding(binding));
    }
}

fn check_record_pointer(m: &Module, pointer: &Operand, set: u32, binding: u32) {
    let var = if set == 2 { &def(m, pointer, Op::AccessChain)[0] } else { pointer };
    def(m, var, Op::Variable);
    decorated(m, var, Decoration::DescriptorSet, set);
    decorated(m, var, Decoration::Binding, binding);
}

// Dereferencing A.b forces device addressing even though the other two fields are opaque.
const MIXED_SAMPLERS: &str = r#"
%A = type { ptr addrspace(1), %T, %S }
%T = type { ptr addrspace(1) }
%S = type { ptr addrspace(2) }
define <4 x float> @f(ptr addrspace(1) %tex, ptr addrspace(2) %sm, ptr addrspace(2) %arg) {
entry:
  %bp = getelementptr inbounds %A, ptr addrspace(2) %arg, i64 0, i32 0
  %b = load ptr addrspace(1), ptr addrspace(2) %bp, align 8
  %n = load i32, ptr addrspace(1) %b, align 4
  %lod = uitofp i32 %n to float
  %tp = getelementptr inbounds %A, ptr addrspace(2) %arg, i64 0, i32 1, i32 0
  %t = load ptr addrspace(1), ptr addrspace(2) %tp, align 8
  %read = call ptr addrspace(2) @air.get_read_sampler()
  %r = call { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1) %t, ptr addrspace(2) %read, <2 x i32> zeroinitializer, <2 x i32> zeroinitializer, i32 0, i32 0)
  %d = call { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) %tex, ptr addrspace(2) %sm, <2 x float> zeroinitializer, i1 true, <2 x i32> zeroinitializer, i1 true, float %lod, float 0.0, i32 0)
  %sp = getelementptr inbounds %A, ptr addrspace(2) %arg, i64 0, i32 2, i32 0
  %s = load ptr addrspace(2), ptr addrspace(2) %sp, align 8
  %a = call { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) %t, ptr addrspace(2) %s, <2 x float> zeroinitializer, i1 true, <2 x i32> zeroinitializer, i1 true, float 0.0, float 0.0, i32 0)
  %field = extractvalue { <4 x float>, i8 } %a, 0
  %direct = extractvalue { <4 x float>, i8 } %d, 0
  %fetch = extractvalue { <4 x float>, i8 } %r, 0
  %sum = fadd <4 x float> %direct, %field
  %color = fadd <4 x float> %sum, %fetch
  ret <4 x float> %color
}
declare ptr addrspace(2) @air.get_read_sampler()
declare { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1), ptr addrspace(2), <2 x i32>, <2 x i32>, i32, i32)
declare { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i1, float, float, i32)
!air.fragment = !{!0}
!0 = !{ptr @f, !1, !2}
!1 = !{!3}
!2 = !{!4, !5, !6}
!3 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
!4 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>"}
!5 = !{i32 1, !"air.sampler", !"air.location_index", i32 0, i32 1, !"air.arg_type_name", !"sampler"}
!6 = !{i32 2, !"air.indirect_buffer", !"air.buffer_size", i32 24, !"air.location_index", i32 27, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !7, !"air.arg_type_size", i32 24, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"A"}
!7 = !{i32 0, i32 8, i32 0, !"uint", !"b", !"air.indirect_argument", !8, i32 8, i32 8, i32 0, !"texture2d<float, sample>", !"t", !"air.indirect_argument", !9, i32 16, i32 8, i32 0, !"sampler", !"sm", !"air.indirect_argument", !10}
!8 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint"}
!9 = !{i32 1, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>"}
!10 = !{i32 2, !"air.sampler", !"air.location_index", i32 2, i32 1, !"air.arg_type_name", !"sampler"}
"#;

fn with_heap(air: &str, stage: Stage) -> Module {
    crate::with_argument_buffer_samplers(|| translate(air, stage))
}

// The table can be filled after encoding, so the pass with fixed bindings has to refuse this shader and leave it to the heap.
#[test]
fn mixed_samplers_wait_for_the_heap() {
    assert!(std::panic::catch_unwind(|| translate(MIXED_SAMPLERS, Stage::Fragment)).is_err());
}

#[test]
fn direct_read_and_heap_argument_samplers() {
    let m = with_heap(MIXED_SAMPLERS, Stage::Fragment);
    find(&m, Op::ImageFetch);
    let mut samples = m.all_inst_iter().filter(|i| i.class.opcode == Op::ImageSampleExplicitLod);
    for (set, binding) in [(0, 160), (2, 1)] {
        let sample = samples.next().unwrap();
        let pair = def(&m, &sample.operands[0], Op::SampledImage);
        check_record_pointer(&m, &def(&m, &pair[1], Op::Load)[0], set, binding);
    }
    assert!(samples.next().is_none());
}

#[test]
fn vertex_argument_sampler_level() {
    let air = MIXED_SAMPLERS.replace("!air.fragment", "!air.vertex")
        .replace(r#"!"air.render_target", i32 0, i32 0"#, r#"!"air.position""#);
    let m = with_heap(&air, Stage::Vertex);
    assert_eq!(m.all_inst_iter().filter(|i| i.class.opcode == Op::ImageSampleExplicitLod).count(), 2);
}

#[test]
fn fragment_argument_sampler_bias() {
    let air = MIXED_SAMPLERS.replace("i1 true, float 0.0,", "i1 false, float 0.5,");
    let m = with_heap(&air, Stage::Fragment);
    assert_eq!(find(&m, Op::ImageSampleImplicitLod).operands[2], Operand::ImageOperands(ImageOperands::BIAS));
}

fn replace_field_sample(body: &str, declaration: &str) -> String {
    let (before, rest) = MIXED_SAMPLERS.split_once("  %a = call").unwrap();
    let (_, after) = rest.split_once("  %direct =").unwrap();
    format!("{before}{body}\n  %direct ={after}{declaration}\n")
}

#[test]
fn fragment_argument_sampler_gradient() {
    let air = replace_field_sample(
        r#"  %a = call { <4 x float>, i8 } @air.sample_texture_2d_grad.v4f32(ptr addrspace(1) %t, ptr addrspace(2) %s, <2 x float> zeroinitializer, <2 x float> <float 1.0, float 0.0>, <2 x float> <float 0.0, float 1.0>, float 0.0, i1 true, <2 x i32> zeroinitializer, i32 0)
  %field = extractvalue { <4 x float>, i8 } %a, 0"#,
        "declare { <4 x float>, i8 } @air.sample_texture_2d_grad.v4f32(ptr addrspace(1), ptr addrspace(2), <2 x float>, <2 x float>, <2 x float>, float, i1, <2 x i32>, i32)",
    );
    let m = with_heap(&air, Stage::Fragment);
    assert!(m.all_inst_iter().any(|i| i.class.opcode == Op::ImageSampleExplicitLod
        && i.operands[2] == Operand::ImageOperands(ImageOperands::GRAD)));
}

#[test]
fn fragment_argument_sampler_depth_compare() {
    let air = replace_field_sample(
        r#"  %a = call { float, i8 } @air.sample_compare_depth_2d.f32(ptr addrspace(1) %tex, ptr addrspace(2) %s, i32 1, <2 x float> zeroinitializer, float 0.5, i1 true, <2 x i32> zeroinitializer, i1 true, float 0.0, float 0.0, i32 0)
  %shadow = extractvalue { float, i8 } %a, 0
  %field = insertelement <4 x float> zeroinitializer, float %shadow, i32 0"#,
        "declare { float, i8 } @air.sample_compare_depth_2d.f32(ptr addrspace(1), ptr addrspace(2), i32, <2 x float>, float, i1, <2 x i32>, i1, float, float, i32)",
    )
    .replacen("texture2d<float", "depth2d<float", 1)
    .replace("%tex, ptr addrspace(2) %sm, <2 x float>", "%t, ptr addrspace(2) %sm, <2 x float>");
    let m = with_heap(&air, Stage::Fragment);
    find(&m, Op::ImageSampleDrefExplicitLod);
}

#[test]
fn kernel_argument_sampler_gather() {
    let air = replace_field_sample(
        r#"  %a = call { <4 x float>, i8 } @air.gather_texture_2d.v4f32(ptr addrspace(1) %t, ptr addrspace(2) %s, <2 x float> zeroinitializer, i1 true, <2 x i32> zeroinitializer, i32 0, i32 0)
  %field = extractvalue { <4 x float>, i8 } %a, 0"#,
        "declare { <4 x float>, i8 } @air.gather_texture_2d.v4f32(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i32, i32)",
    )
    .replace("!air.fragment", "!air.kernel")
    .replace("!1 = !{!3}", "!1 = !{}")
    .replace("define <4 x float>", "define void")
    .replace("%arg) {", "%arg, ptr addrspace(1) %out) {")
    .replace("ret <4 x float> %color", "store <4 x float> %color, ptr addrspace(1) %out, align 16\n  ret void")
    .replace("!2 = !{!4, !5, !6}", "!2 = !{!4, !5, !6, !11}");
    let air = air + r#"!11 = !{i32 3, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"float4"}
"#;
    let m = with_heap(&air, Stage::Kernel);
    find(&m, Op::ImageGather);
}

#[test]
fn texture_records_nested_helpers() {
    use crate::reflect::ResourceKind::EmbeddedArgBufferTexture;
    let air = include_str!("../../../tests/fixtures/texture_records/nestedWrite.ll");
    // The helper sees a Group pointer. Its caller supplies the outer displacement.
    let fixed = air.replace("i64 %index)", "i64 2)");
    for off in [false, true] {
        let (m, r) = record_translation(&fixed, off).unwrap();
        let fields = r.bindings.iter().filter(|b| b.kind == EmbeddedArgBufferTexture).collect::<Vec<_>>();
        assert_eq!(fields.len(), 2);
        for (index, offset) in [(0, 104), (1, 152)] {
            let b = r.binding_at(EmbeddedArgBufferTexture, index).unwrap();
            let src = b.embedded_source.unwrap();
            assert_eq!((src.buffer_index, src.field_ordinal, src.argument_index), (1, 1, 6));
            assert_eq!(src.field_offset, offset);
            assert_eq!(b.descriptor, Some(crate::reflect::DescriptorLocation {
                set: 0, binding: 480 + index, count: 1,
            }));
        }
        let writes = m.all_inst_iter().filter(|i| i.class.opcode == Op::ImageWrite).collect::<Vec<_>>();
        assert_eq!(writes.len(), 3);
        for (write, binding) in writes.iter().zip([481, 480, 481]) {
            check_record_pointer(&m, &def(&m, &write.operands[0], Op::Load)[0], 0, binding);
        }
    }
    let (m, r) = record_translation(air, false).unwrap();
    assert_eq!(r.bindings.iter().filter(|b| b.kind == EmbeddedArgBufferTexture).count(), 1);
    assert_eq!(r.binding_at(EmbeddedArgBufferTexture, 0).unwrap().embedded_source.unwrap().field_offset, 104);
    let write = find(&m, Op::ImageWrite);
    check_record_pointer(&m, &def(&m, &write.operands[0], Op::Load)[0], 2, 2);
    assert_eq!(record_translation(air, true).unwrap_err(), crate::missing_heap_binding(2));
}

#[test]
fn texture_records_nested_reads() {
    use crate::reflect::ResourceKind::EmbeddedArgBufferTexture;
    let air = include_str!("../../../tests/fixtures/texture_records/nestedRead.ll");
    let fixed = air.replace("i64 %index,", "i64 1,");
    for (source, set, binding) in [(air, 2, 0), (fixed.as_str(), 0, 32)] {
        let (m, r) = record_translation(source, true).unwrap();
        if set == 0 {
            record_source(&r, 0, 1, 16, 32, 1);
        }
        assert_eq!(r.bindings.iter().filter(|b| b.kind == EmbeddedArgBufferTexture).count(), usize::from(set == 0));
        for op in [Op::ImageFetch, Op::ImageQuerySizeLod, Op::ImageQueryLevels] {
            let image = &find(&m, op).operands[0];
            check_record_pointer(&m, &def(&m, image, Op::Load)[0], set, binding);
        }
    }
}

#[test]
fn texture_records_nested_samplers() {
    use crate::reflect::ResourceKind::{EmbeddedArgBufferSampler, EmbeddedArgBufferTexture};
    let air = include_str!("../../../tests/fixtures/texture_records/nestedSample.ll");
    let direct = air.replace("  %s = load ptr addrspace(2), ptr addrspace(2) %sp, align 8\n", "")
        .replace("ptr addrspace(2) %s,", "ptr addrspace(2) %sp,");
    for source in [air, direct.as_str()] {
        let fixed = source.replace("i64 %index,", "i64 2,");
        for (text, set) in [(source, 2), (fixed.as_str(), 0)] {
            let (m, r) = record_translation(text, true).unwrap();
            for (kind, offset, binding) in [(EmbeddedArgBufferTexture, 48, 32), (EmbeddedArgBufferSampler, 56, 160)] {
                let field = r.binding_at(kind, 0);
                if set == 2 {
                    assert!(field.is_none());
                } else {
                    let b = field.unwrap();
                    assert_eq!(b.embedded_source.unwrap().field_offset, offset);
                    assert_eq!(b.descriptor.unwrap().binding, binding);
                }
            }
            for op in [Op::ImageSampleExplicitLod, Op::ImageGather] {
                let pair = def(&m, &find(&m, op).operands[0], Op::SampledImage);
                for (i, value) in pair.iter().enumerate() {
                    let binding = if set == 2 { i as u32 } else { [32, 160][i] };
                    check_record_pointer(&m, &def(&m, value, Op::Load)[0], set, binding);
                }
            }
        }
    }
}

#[test]
fn texture_records_nested_atomics() {
    let air = include_str!("../../../tests/fixtures/texture_records/nestedAtomic.ll");
    let fixed = air.replace("i64 %index,", "i64 2,");
    for (text, set, binding) in [(air, 2, 2), (fixed.as_str(), 0, 480)] {
        let (m, r) = record_translation(text, set == 0).unwrap();
        if set == 0 {
            record_source(&r, 0, 1, 32, 480, 1);
        } else {
            assert!(r.binding_at(crate::reflect::ResourceKind::EmbeddedArgBufferTexture, 0).is_none());
        }
        let pointer = def(&m, &find(&m, Op::AtomicIAdd).operands[0], Op::ImageTexelPointer);
        check_record_pointer(&m, &pointer[0], set, binding);
    }
    assert_eq!(record_translation(air, true).unwrap_err(), crate::missing_heap_binding(2));
}

#[test]
fn texture_records_nested_texels() {
    let read = include_str!("../../../tests/fixtures/texture_records/nestedTexel.ll");
    let write = include_str!("../../../tests/fixtures/texture_records/nestedTexelWrite.ll");
    for (text, op, binding) in [(read, Op::ImageFetch, 3), (write, Op::ImageWrite, 4)] {
        let (m, r) = record_translation(text, binding == 3).unwrap();
        assert!(r.binding_at(crate::reflect::ResourceKind::EmbeddedArgBufferTexture, 0).is_none());
        check_record_pointer(&m, &def(&m, &find(&m, op).operands[0], Op::Load)[0], 2, binding);
    }
    assert_eq!(record_translation(write, true).unwrap_err(), crate::missing_heap_binding(4));
}

#[test]
fn nested_slot_choices_do_not_reserve_fixed_descriptors() {
    let air = r#"
target triple = "spirv-unknown-vulkan1.2"
%S = type { ptr addrspace(1) }
define void @k(ptr addrspace(1) %tex, ptr addrspace(2) %nested, ptr addrspace(1) %out, i32 %i) {
entry:
  %ap = getelementptr [2 x %S], ptr addrspace(2) %nested, i64 0, i64 0, i32 0
  %a = load ptr addrspace(1), ptr addrspace(2) %ap, align 8
  %bp = getelementptr [2 x %S], ptr addrspace(2) %nested, i64 0, i64 1, i32 0
  %b = load ptr addrspace(1), ptr addrspace(2) %bp, align 8
  %c = icmp eq i32 %i, 0
  %t = select i1 %c, ptr addrspace(1) %a, ptr addrspace(1) %b
  %x = call i32 @air.get_width_texture_2d(ptr addrspace(1) %t, i32 0)
  %y = call i32 @air.get_width_texture_2d(ptr addrspace(1) %tex, i32 0)
  %w = add i32 %x, %y
  %dst = getelementptr i32, ptr addrspace(1) %out, i32 %i
  store i32 %w, ptr addrspace(1) %dst, align 4
  ret void
}
declare i32 @air.get_width_texture_2d(ptr addrspace(1), i32)
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 127, i32 1, !"air.read", !"air.arg_type_name", !"texture2d<float, read>", !"air.arg_name", !"tex"}
!4 = !{i32 1, !"air.indirect_buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !7, !"air.arg_type_size", i32 16, !"air.arg_type_name", !"Rows"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_name", !"uint"}
!6 = !{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint"}
!7 = !{!"air.struct_type_info", !8, i32 0, i32 8, i32 2, !"S", !"row", !"air.indirect_argument", i32 0}
!8 = !{i32 0, i32 8, i32 0, !"texture2d<float, read>", !"t", !"air.indirect_argument", !9}
!9 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_type_name", !"texture2d<float, read>", !"air.arg_name", !"t"}
"#;
    let (m, r) = record_translation(air, false).unwrap();
    assert!(r.bindings.iter().all(|b| b.embedded_source.is_none()));
    let image = &find(&m, Op::ImageQuerySizeLod).operands[0];
    check_record_pointer(&m, &def(&m, image, Op::Load)[0], 2, 0);

    // Leave one fixed binding for the second field, now also queried directly.
    let mixed = air.replace("i32 127,", "i32 126,").replace("%tex, i32 0)", "%b, i32 0)");
    let (_, r) = record_translation(&mixed, false).unwrap();
    record_source(&r, 127, 1, 8, 159, 1);
}

#[test]
fn texture_records_nested_choices() {
    let air = include_str!("../../../tests/fixtures/texture_records/nestedChoices.ll");
    let (m, r) = record_translation(air, true).unwrap();
    assert!(r.binding_at(crate::reflect::ResourceKind::EmbeddedArgBufferTexture, 0).is_none());
    let img = &find(&m, Op::ImageQuerySizeLod).operands[0];
    check_record_pointer(&m, &def(&m, img, Op::Load)[0], 2, 0);
}

#[test]
fn short_heap_bindings_redirect_out_of_range_slots() {
    for (air, op, binding) in [
        (include_str!("../../../tests/fixtures/texture_records/writeVarying.ll"), Op::ImageWrite, 2),
        (include_str!("../../../tests/fixtures/texture_records/nestedAtomic.ll"), Op::ImageTexelPointer, 2),
        (include_str!("../../../tests/fixtures/texture_records/nestedTexel.ll"), Op::ImageFetch, 3),
        (include_str!("../../../tests/fixtures/texture_records/nestedTexelWrite.ll"), Op::ImageWrite, 4),
    ] {
        let m = translate(air, Stage::Kernel);
        let image = &find(&m, op).operands[0];
        let ptr = if op == Op::ImageTexelPointer { image } else { &def(&m, image, Op::Load)[0] };
        check_record_pointer(&m, ptr, 2, binding);
        let safe = def(&m, &def(&m, ptr, Op::AccessChain)[1], Op::Select);
        let test = def(&m, &safe[0], Op::UGreaterThanEqual);
        assert_eq!(test[0], safe[2]);
        constant(&m, &test[1], crate::reflect::BINDLESS_STORAGE_TEXEL_SLOTS);
        constant(&m, &safe[1], 0);
    }
}

#[test]
fn sampled_heap_has_no_slot_compare() {
    let m = translate(include_str!("../../../tests/fixtures/texture_records/nestedRead.ll"), Stage::Kernel);
    let ptr = &def(&m, &find(&m, Op::ImageFetch).operands[0], Op::Load)[0];
    check_record_pointer(&m, ptr, 2, 0);
    def(&m, &def(&m, ptr, Op::AccessChain)[1], Op::BitwiseAnd);
    assert!(!m.all_inst_iter().any(|i| i.class.opcode == Op::UGreaterThanEqual));
}

fn image_accesses(air: &str, fetches: usize, reads: usize, writes: usize) -> Module {
    let m = translate(air, Stage::Kernel);
    let count = |op| m.all_inst_iter().filter(|i| i.class.opcode == op).count();
    assert_eq!((count(Op::ImageFetch), count(Op::ImageRead), count(Op::ImageWrite)),
        (fetches, reads, writes), "{}", m.disassemble());
    m
}

#[test]
fn copied_null_texture_skips_the_write() {
    let air = include_str!("../../../tests/fixtures/texture_arguments/t02.ll");
    let lowered = crate::native::texture_slots::rewrite_indirect(air).unwrap();
    assert!(lowered.contains(&format!("store i64 {},", crate::reflect::TEXTURE_ARGUMENT_COUNT)));
    assert!(!lowered.contains("%view.ptr."));
    let m = image_accesses(air, 0, 1, 2);
    for inst in m.all_inst_iter().filter(|i| matches!(i.class.opcode, Op::ImageWrite | Op::ImageRead)) {
        check_record_pointer(&m, &def(&m, &inst.operands[0], Op::Load)[0], 0, 482);
    }
    let guard = def(&m, &find(&m, Op::BranchConditional).operands[0], Op::IEqual);
    assert_eq!(def(&m, &guard[1], Op::Constant), &[Operand::LiteralBit64(2)]);
}

#[test]
fn local_texture_references_follow_reassignments() {
    let air = include_str!("../../../tests/fixtures/texture_arguments/t06.ll");
    let lowered = crate::native::texture_slots::rewrite_indirect(air).unwrap();
    assert!(lowered.contains("store i64 0, ptr %p0"));
    assert!(lowered.contains("store i64 1, ptr %p0"));
    assert!(lowered.contains("ptr %view.objects, i64 0, i64 %view.object."));
    assert!(!lowered.contains("store ptr %"));
    let m = image_accesses(air, 4, 0, 0);
    for fetch in m.all_inst_iter().filter(|i| i.class.opcode == Op::ImageFetch) {
        check_record_pointer(&m, &def(&m, &fetch.operands[0], Op::Load)[0], 2, 0);
    }
}

#[test]
fn texture_and_buffer_fields_keep_separate_sources() {
    let air = include_str!("../../../tests/fixtures/texture_arguments/t07.ll");
    let lowered = crate::native::texture_slots::rewrite_indirect(air).unwrap();
    assert!(!lowered.contains("store ptr addrspace(1)"));
    assert!(lowered.contains("getelementptr inbounds i32, ptr addrspace(1) %spec.select,"));
    assert!(lowered.contains("getelementptr inbounds i32, ptr addrspace(1) %b,"));
    let m = image_accesses(air, 3, 0, 0);
    find(&m, Op::BitwiseXor);
    assert!(crate::spirv_module::descriptor_bindings_in_set(&m, 0).contains(&2));
    for fetch in m.all_inst_iter().filter(|i| i.class.opcode == Op::ImageFetch) {
        check_record_pointer(&m, &def(&m, &fetch.operands[0], Op::Load)[0], 2, 0);
    }
}

#[test]
fn device_and_bound_texture_share_the_read_write_choice() {
    let air = include_str!("../../../tests/fixtures/texture_arguments/x10.ll");
    let lowered = crate::native::retry_device_texture_choices(air).unwrap();
    assert_eq!(lowered.matches(" = load i64, ptr addrspace(1) ").count(), 1);
    assert_eq!(lowered.matches(" = inttoptr i64 ").count(), 1);
    assert!(lowered.contains(" = phi i64 [ %2, %cond.false ], [ 0, %entry ]"));
    assert!(!lowered.contains(" = phi ptr addrspace(1)"));
    for op in ["write_texture", "fence_texture", "read_texture"] {
        let callee = format!("@air.{op}");
        let calls: Vec<_> = lowered.lines().filter(|line| line.contains("call ") && line.contains(&callee)).collect();
        assert_eq!(calls.len(), 2);
        assert!(calls[0].contains("%xtex.op.device."));
        assert!(calls[1].contains("%w.coerce"));
    }
    let extra_phi = air.replace("  %mul = mul", "  %extra = phi i32 [ 1, %cond.false ], [ 0, %entry ]\n  %mul = mul");
    let extra = crate::native::retry_device_texture_choices(&extra_phi).unwrap();
    assert!(extra.find("%extra = phi").unwrap() < extra.find(" = inttoptr").unwrap());
    let m = image_accesses(air, 0, 2, 2);
    for op in [Op::ImageRead, Op::ImageWrite] {
        let mut heap = 0;
        for inst in m.all_inst_iter().filter(|i| i.class.opcode == op) {
            let ptr = &def(&m, &inst.operands[0], Op::Load)[0];
            if m.all_inst_iter().any(|i| i.class.opcode == Op::AccessChain && i.result_id.map(Operand::IdRef).as_ref() == Some(ptr)) {
                check_record_pointer(&m, ptr, 2, 2);
                heap += 1;
            } else {
                check_record_pointer(&m, ptr, 0, 482);
            }
        }
        assert_eq!(heap, 1);
    }
}

fn helper_array_kernel(argument_buffer: bool) -> String {
    let field = |i: u32| if argument_buffer {
        format!("getelementptr inbounds %Args, ptr addrspace(2) %a, i64 0, i32 0, i64 {i}, i32 0")
    } else {
        format!("getelementptr inbounds [3 x %T], ptr %a, i64 0, i64 {i}, i32 0")
    };
    let (space, parameter, metadata) = if argument_buffer {
        ("ptr addrspace(2)", "ptr addrspace(2) %a", r#"!3 = !{i32 0, !"air.indirect_buffer", !"air.buffer_size", i32 24, !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !6, !"air.arg_type_name", !"Args", !"air.arg_name", !"a"}
!6 = !{i32 0, i32 24, i32 0, !"array<texture2d<float, sample>, 3>", !"t", !"air.indirect_argument", !7}
!7 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 3, !"air.sample", !"air.arg_type_name", !"array<texture2d<float, sample>, 3>", !"air.arg_name", !"t"}"#)
    } else {
        ("ptr", "ptr readonly byval([3 x %T]) %a", r#"!3 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 3, !"air.sample", !"air.arg_type_name", !"array<texture2d<float, sample>, 3>", !"air.arg_name", !"a"}"#)
    };
    let reads = (0..3).map(|i| format!(
        "  %p{i} = {}\n  %h{i} = load ptr addrspace(1), {space} %p{i}, align 8\n  \
%r{i} = call {{ <4 x float>, i8 }} @air.read_texture_2d.v4f32(ptr addrspace(1) %h{i}, <2 x i32> %c, i32 0)\n  \
%v{i} = extractvalue {{ <4 x float>, i8 }} %r{i}, 0\n", field(i))).collect::<String>();
    format!(r#"
target triple = "spirv-unknown-vulkan1.2"
%T = type {{ ptr addrspace(1) }}
%Args = type {{ [3 x %T] }}
define void @k({parameter}, ptr addrspace(1) %out, i32 %x) {{
entry:
  %c0 = insertelement <2 x i32> zeroinitializer, i32 %x, i64 0
  %c1 = insertelement <2 x i32> zeroinitializer, i32 %x, i64 1
  %a0 = call fastcc <4 x float> @all({space} %a, <2 x i32> %c0)
  %a1 = call fastcc <4 x float> @all({space} %a, <2 x i32> %c1)
  %s = fadd <4 x float> %a0, %a1
  store <4 x float> %s, ptr addrspace(1) %out, align 16
  ret void
}}
define internal fastcc <4 x float> @all({space} %a, <2 x i32> %c) unnamed_addr {{
entry:
{reads}  %s0 = fadd <4 x float> %v0, %v1
  %s1 = fsub <4 x float> %s0, %v2
  ret <4 x float> %s1
}}
declare {{ <4 x float>, i8 }} @air.read_texture_2d.v4f32(ptr addrspace(1), <2 x i32>, i32)
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4, !5}}
{metadata}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"float4", !"air.arg_name", !"out"}}
!5 = !{{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"x"}}
"#)
}

// A helper that is called twice stays a function of its own until the module is emitted. The heap slots of the textures it
// reads were not copied with its body, so the array became ten descriptors at a binding where the driver has one.
#[test]
fn a_shared_helper_reads_every_texture_of_an_array_through_the_heap() {
    for argument_buffer in [true, false] {
        let ll = helper_array_kernel(argument_buffer);
        let bytes = crate::translate_sanitized_native(&ll, crate::passes::Stage::Kernel, &std::env::temp_dir()).unwrap();
        let module = load_bytes(bytes).unwrap();
        assert_eq!(module.all_inst_iter().filter(|i| i.class.opcode == Op::ImageFetch).count(), 6);
        assert!(crate::spirv_module::descriptor_bindings_in_set(&module, 2).contains(&0));
        let fixed = crate::spirv_module::descriptor_bindings_in_set(&module, 0);
        assert!(!fixed.iter().any(|b| (32..160).contains(b)), "{argument_buffer} {fixed:?}");
    }
}

#[test]
fn an_array_of_texture_buffers_without_a_heap_reads_fixed_elements_only() {
    let kernel = |index: &str| format!(r#"
target triple = "spirv-unknown-vulkan1.2"
%T = type {{ ptr addrspace(1) }}
define void @k(ptr readonly byval([10 x %T]) %a, ptr addrspace(1) %out, i32 %x) {{
entry:
  %wide = zext i32 %x to i64
  %p = getelementptr inbounds [10 x %T], ptr %a, i64 0, i64 {index}, i32 0
  %h = load ptr addrspace(1), ptr %p, align 8
  %r = call {{ <4 x i32>, i8 }} @air.read_texture_buffer_1d.u.v4i32(ptr addrspace(1) %h, i32 %x)
  %v = extractvalue {{ <4 x i32>, i8 }} %r, 0
  store <4 x i32> %v, ptr addrspace(1) %out, align 16
  ret void
}}
declare {{ <4 x i32>, i8 }} @air.read_texture_buffer_1d.u.v4i32(ptr addrspace(1), i32)
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4, !5}}
!3 = !{{i32 0, !"air.texture", !"air.location_index", i32 4, i32 10, !"air.read", !"air.arg_type_name", !"array<texture_buffer<uint, read>, 10>", !"air.arg_name", !"a"}}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"uint4", !"air.arg_name", !"out"}}
!5 = !{{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"x"}}
"#);
    let translate = |index: &str, no_bindless_storage: bool| {
        let options = crate::passes::TransformOptions { no_bindless_storage, ..Default::default() };
        crate::translate_sanitized_native_with_options(&kernel(index), crate::passes::Stage::Kernel, &std::env::temp_dir(), options)
            .map(|bytes| crate::spirv_module::descriptor_bindings_in_set(&load_bytes(bytes).unwrap(), 0))
    };
    assert!(translate("3", true).unwrap().contains(&39));
    let error = translate("%wide", true).unwrap_err();
    assert!(error.contains("indexed at run time"), "{error}");
    assert!(!translate("%wide", false).unwrap().iter().any(|b| (32..160).contains(b)));
}

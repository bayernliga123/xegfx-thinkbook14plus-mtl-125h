use super::{load_bytes, variable_pointee_type, Decoration, Module, Op, Operand, Word};
use crate::passes::Stage;
use crate::spirv_module::Instruction;
use spirv::{Capability, ImageFormat, ImageOperands, Scope};

fn translate(air: &str, stage: Stage) -> Module {
    let (ll, _) = crate::tools::sanitize_ll_text_with_datalayout(air);
    let bytes = crate::translate_sanitized_native(&ll, stage, std::path::Path::new("")).unwrap();
    load_bytes(bytes).unwrap()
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

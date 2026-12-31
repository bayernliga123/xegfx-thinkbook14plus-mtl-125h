//! `[[position]]` of a fragment function is the centre of the pixel, also in a function that runs once per sample: "Only the
//! inputs with sample access specified differ" (MSL 4.1, 5.4). SPIR-V's `FragCoord` is the place of the sample then.
use crate::fxhash::HashSet;
use crate::spirv_module::{Instruction, Module, Operand};
use spirv::{BuiltIn, Decoration, GlslStd450Op, Op, Word};

pub(crate) fn keep_position_at_pixel_centre(module: &mut Module) {
    let builtin = |a: &Instruction, b: BuiltIn| a.operands.get(1..) == Some(&[Operand::Decoration(Decoration::BuiltIn), Operand::BuiltIn(b)]);
    let per_sample = module.annotations.iter().any(|a| builtin(a, BuiltIn::SampleId) || builtin(a, BuiltIn::SamplePosition)
        || a.operands.get(1) == Some(&Operand::Decoration(Decoration::Sample)));
    let coords: HashSet<Word> = module.annotations.iter().filter(|a| builtin(a, BuiltIn::FragCoord))
        .filter_map(|a| match a.operands.first() { Some(Operand::IdRef(id)) => Some(*id), _ => None }).collect();
    let reads = |i: &Instruction| i.class.opcode == Op::Load && matches!(i.operands.first(), Some(Operand::IdRef(id)) if coords.contains(id));
    if !per_sample || !module.functions.iter().flat_map(|f| &f.blocks).flat_map(|b| &b.instructions).any(reads) {
        return;
    }
    let global = |module: &mut Module, op, ty: Option<Word>, operands: Vec<Operand>| {
        let same = |i: &&Instruction| i.class.opcode == op && i.result_type == ty && i.operands == operands;
        if let Some(id) = module.types_global_values.iter().find(same).and_then(|i| i.result_id) {
            return id;
        }
        let id = module.fresh_id();
        module.types_global_values.push(Instruction::new(op, ty, Some(id), operands));
        id
    };
    let float = global(module, Op::TypeFloat, None, vec![Operand::LiteralBit32(32)]);
    let pair = global(module, Op::TypeVector, None, vec![Operand::IdRef(float), Operand::LiteralBit32(2)]);
    let half = global(module, Op::Constant, Some(float), vec![Operand::LiteralBit32(0.5f32.to_bits())]);
    let halves = global(module, Op::ConstantComposite, Some(pair), vec![Operand::IdRef(half); 2]);
    let name = vec![Operand::LiteralString("GLSL.std.450".into())];
    let glsl = module.ext_inst_imports.iter().find(|i| i.operands == name).and_then(|i| i.result_id).unwrap_or_else(|| {
        let id = module.fresh_id();
        module.ext_inst_imports.push(Instruction::new(Op::ExtInstImport, None, Some(id), name));
        id
    });
    let mut functions = std::mem::take(&mut module.functions);
    for block in functions.iter_mut().flat_map(|f| &mut f.blocks) {
        for mut inst in std::mem::take(&mut block.instructions) {
            if !reads(&inst) {
                block.instructions.push(inst);
                continue;
            }
            let (whole, sample) = (inst.result_id, module.fresh_id());
            let position = inst.result_type;
            inst.result_id = Some(sample);
            block.instructions.push(inst);
            let mut push = |op, ty, id: Option<Word>, operands| {
                let id = id.unwrap_or_else(|| module.fresh_id());
                block.instructions.push(Instruction::new(op, ty, Some(id), operands));
                Operand::IdRef(id)
            };
            let sample = Operand::IdRef(sample);
            let lanes = |a: &Operand, b: &Operand, n: &[u32]| [a.clone(), b.clone()].into_iter().chain(n.iter().map(|&n| Operand::LiteralBit32(n))).collect::<Vec<_>>();
            let xy = push(Op::VectorShuffle, Some(pair), None, lanes(&sample, &sample, &[0, 1]));
            let corner = push(Op::ExtInst, Some(pair), None, vec![Operand::IdRef(glsl), Operand::LiteralExtInstInteger(GlslStd450Op::Floor as u32), xy]);
            let centre = push(Op::FAdd, Some(pair), None, vec![corner, Operand::IdRef(halves)]);
            push(Op::VectorShuffle, position, whole, lanes(&centre, &sample, &[0, 1, 4, 5]));
        }
    }
    module.functions = functions;
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::spirv_module::load_bytes;
    use spirv_tools::assembler::Assembler;

    #[test]
    fn only_a_shader_that_runs_per_sample_moves_its_position() {
        for (mark, moves) in [("OpDecorate %v Sample\n", true), ("OpDecorate %v Centroid\n", false), ("", false)] {
            let text = format!(
                "OpCapability Shader\nOpCapability SampleRateShading\nOpMemoryModel Logical GLSL450\nOpEntryPoint Fragment %main \"main\" %in %v %out\n\
OpExecutionMode %main OriginUpperLeft\nOpDecorate %in BuiltIn FragCoord\nOpDecorate %v Location 0\n{mark}OpDecorate %out Location 0\n\
%void = OpTypeVoid\n%fn = OpTypeFunction %void\n%float = OpTypeFloat 32\n%v4 = OpTypeVector %float 4\n%pin = OpTypePointer Input %v4\n\
%in = OpVariable %pin Input\n%v = OpVariable %pin Input\n%pout = OpTypePointer Output %v4\n%out = OpVariable %pout Output\n\
%main = OpFunction %void None %fn\n%l = OpLabel\n%pos = OpLoad %v4 %in\n%x = OpLoad %v4 %v\n%sum = OpFAdd %v4 %pos %x\nOpStore %out %sum\nOpReturn\nOpFunctionEnd\n");
            let bytes = spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).assemble(&text, Default::default()).unwrap().as_bytes().to_vec();
            let mut module = load_bytes(bytes).unwrap();
            keep_position_at_pixel_centre(&mut module);
            let count = |op| module.all_inst_iter().filter(|i| i.class.opcode == op).count();
            assert_eq!((count(Op::VectorShuffle), count(Op::ExtInst), count(Op::FAdd)), if moves { (2, 1, 2) } else { (0, 0, 1) }, "{mark}");
            let bytes = module.assemble().iter().flat_map(|w| w.to_le_bytes()).collect::<Vec<_>>();
            crate::tools::spirv_val_bytes(&bytes, &std::env::temp_dir()).unwrap_or_else(|e| panic!("{mark}: {e}"));
        }
    }
}

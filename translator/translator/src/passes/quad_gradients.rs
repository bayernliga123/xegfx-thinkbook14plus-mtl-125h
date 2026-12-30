//! A fragment that samples without a level takes the level from the coordinates of the four pixels of its quad. Vulkan
//! leaves it undefined when these pixels name different textures or samplers (quadDivergentImplicitLod; the GPU serves one
//! texture after the other, and a pixel that waits does not hand over its coordinates). Metal has no such limit. So a
//! sample whose texture may differ inside a quad gets the gradients of its coordinates as operands. They make a sample
//! slower: a texture that is the same for the whole quad, however it was chosen, keeps the short form.
use crate::fxhash::HashSet;
use crate::idmap::Defs;
use crate::spirv_module::{Instruction, Module, Operand};
use spirv::{BuiltIn, Decoration, Dim, GlslStd450Op, ImageOperands, Op, StorageClass, Word};

pub(crate) fn state_gradients_inside_quads(module: &mut Module) {
    let implicit = |i: &Instruction| matches!(i.class.opcode, Op::ImageSampleImplicitLod | Op::ImageSampleDrefImplicitLod);
    // A handle that is chosen at run time carries the mark somewhere on its way.
    if !module.annotations.iter().any(|a| a.operands.get(1) == Some(&Operand::Decoration(Decoration::NonUniform)))
        || !module.functions.iter().flat_map(|f| &f.blocks).flat_map(|b| &b.instructions).any(implicit)
    {
        return;
    }
    let differ = differing_values(module);
    let defs: Defs = module.all_inst_iter().filter_map(|i| Some((i.result_id?, i.clone()))).collect();
    let mut functions = std::mem::take(&mut module.functions);
    for block in functions.iter_mut().flat_map(|f| &mut f.blocks) {
        for inst in std::mem::take(&mut block.instructions) {
            let sampled = match inst.operands.first() {
                Some(Operand::IdRef(id)) if implicit(&inst) && differ.contains(id) => Some(*id),
                _ => None,
            };
            let stated = sampled.and_then(|id| with_gradients(module, &defs, &inst, id, &mut block.instructions));
            block.instructions.push(stated.unwrap_or(inst));
        }
    }
    module.functions = functions;
}

/// Values that may differ between the pixels of one quad. Memory at one address holds one value for all of them, and an
/// input without interpolation has one value for the primitive; what goes through a variable or a call is not followed.
fn differing_values(module: &Module) -> HashSet<Word> {
    let decorated = |id: Word, what: Decoration| module.annotations.iter().find(|a| {
        a.operands.first() == Some(&Operand::IdRef(id)) && a.operands.get(1) == Some(&Operand::Decoration(what))
    });
    let one_for_the_primitive = |id: Word| match decorated(id, Decoration::BuiltIn).and_then(|a| a.operands.get(2)) {
        Some(Operand::BuiltIn(b)) => matches!(b, BuiltIn::PrimitiveId | BuiltIn::Layer | BuiltIn::ViewportIndex
            | BuiltIn::ViewIndex | BuiltIn::FrontFacing | BuiltIn::SampleId),
        Some(_) => false,
        None => decorated(id, Decoration::Flat).is_some(),
    };
    let mut differ: HashSet<Word> = module.types_global_values.iter().filter(|i| i.class.opcode == Op::Variable)
        .filter_map(|i| Some((i.result_id?, i.operands.first()?)))
        .filter(|(id, class)| match class {
            Operand::StorageClass(StorageClass::Input) => !one_for_the_primitive(*id),
            Operand::StorageClass(class) => !matches!(class, StorageClass::Uniform | StorageClass::PushConstant
                | StorageClass::StorageBuffer | StorageClass::UniformConstant),
            _ => true,
        })
        .map(|(id, _)| id)
        .chain(module.functions.iter().flat_map(|f| &f.parameters).filter_map(|p| p.result_id))
        .collect();
    for function in &module.functions {
        // After a branch that may separate the pixels, a phi may take another value for each.
        let mut split = false;
        loop {
            let before = (differ.len(), split);
            for inst in function.blocks.iter().flat_map(|b| &b.instructions) {
                let op = inst.class.opcode;
                let reads = inst.operands.iter().any(|o| matches!(o, Operand::IdRef(id) if differ.contains(id)));
                split |= reads && matches!(op, Op::BranchConditional | Op::Switch);
                if let Some(id) = inst.result_id.filter(|_| reads || !follows_operands(op) || (split && op == Op::Phi)) {
                    differ.insert(id);
                }
            }
            if before == (differ.len(), split) {
                break;
            }
        }
    }
    differ
}

/// Instructions that give equal results for equal operands.
fn follows_operands(op: Op) -> bool {
    let within = |from: Op, to: Op| (from as u32..=to as u32).contains(&(op as u32));
    matches!(op, Op::Load | Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain | Op::InBoundsPtrAccessChain
        | Op::Phi | Op::Undef | Op::SampledImage | Op::Image | Op::ArrayLength | Op::ExtInst)
        || within(Op::VectorExtractDynamic, Op::Transpose)
        || within(Op::ConvertFToU, Op::Bitcast)
        || within(Op::SNegate, Op::SMulExtended)
        || within(Op::Any, Op::FUnordGreaterThanEqual)
        || within(Op::ShiftRightLogical, Op::BitCount)
}

fn with_gradients(module: &mut Module, defs: &Defs, sample: &Instruction, sampled: Word, out: &mut Vec<Instruction>) -> Option<Instruction> {
    let id = |operand: Option<&Operand>| match operand {
        Some(Operand::IdRef(id)) => Some(*id),
        _ => None,
    };
    let image = defs.get(&id(defs.get(&defs.get(&sampled)?.result_type?)?.operands.first())?)?;
    let lanes = match image.operands.get(1)? {
        Operand::Dim(Dim::Dim1D) => 1,
        Operand::Dim(Dim::Dim2D) => 2,
        Operand::Dim(Dim::Dim3D | Dim::DimCube) => 3,
        _ => return None,
    };
    let coord = id(sample.operands.get(1))?;
    let ty = defs.get(&coord)?.result_type?;
    let (float, have) = match defs.get(&ty)? {
        t if t.class.opcode == Op::TypeVector => (id(t.operands.first())?, match t.operands.get(1)? {
            Operand::LiteralBit32(n) => *n,
            _ => return None,
        }),
        _ => (ty, 1),
    };
    let mut push = |module: &mut Module, op: Op, ty: Word, operands: Vec<Operand>| {
        let id = module.fresh_id();
        out.push(Instruction::new(op, Some(ty), Some(id), operands));
        id
    };
    // The layer of an array is the last coordinate and has no gradient.
    let spatial_ty = if lanes == 1 { float } else {
        let operands = vec![Operand::IdRef(float), Operand::LiteralBit32(lanes)];
        let found = module.types_global_values.iter().find(|i| i.class.opcode == Op::TypeVector && i.operands == operands).and_then(|i| i.result_id);
        found.unwrap_or_else(|| {
            let id = module.fresh_id();
            module.types_global_values.push(Instruction::new(Op::TypeVector, None, Some(id), operands));
            id
        })
    };
    let spatial = match lanes {
        n if n == have => coord,
        1 => push(module, Op::CompositeExtract, float, vec![Operand::IdRef(coord), Operand::LiteralBit32(0)]),
        n => push(module, Op::VectorShuffle, spatial_ty, [Operand::IdRef(coord), Operand::IdRef(coord)].into_iter()
            .chain((0..n).map(Operand::LiteralBit32)).collect()),
    };
    let mut gradients = [Op::DPdx, Op::DPdy].map(|op| push(module, op, spatial_ty, vec![Operand::IdRef(spatial)]));

    let compares = sample.class.opcode == Op::ImageSampleDrefImplicitLod;
    let at = if compares { 3 } else { 2 };
    let (mut mask, mut rest) = match sample.operands.get(at) {
        Some(Operand::ImageOperands(mask)) => (*mask, sample.operands[at + 1..].to_vec()),
        _ => (ImageOperands::empty(), Vec::new()),
    };
    if mask.contains(ImageOperands::BIAS) {
        // A bias goes with the implicit level only: b levels more are gradients 2^b times as long.
        let bias = rest.remove(0);
        mask.remove(ImageOperands::BIAS);
        let glsl = Operand::LiteralString("GLSL.std.450".into());
        let found = module.ext_inst_imports.iter().find(|i| i.operands.first() == Some(&glsl)).and_then(|i| i.result_id);
        let set = found.unwrap_or_else(|| {
            let id = module.fresh_id();
            module.ext_inst_imports.push(Instruction::new(Op::ExtInstImport, None, Some(id), vec![glsl]));
            id
        });
        let scale = push(module, Op::ExtInst, float,
            vec![Operand::IdRef(set), Operand::LiteralExtInstInteger(GlslStd450Op::Exp2 as u32), bias]);
        let times = if lanes == 1 { Op::FMul } else { Op::VectorTimesScalar };
        gradients = gradients.map(|g| push(module, times, spatial_ty, vec![Operand::IdRef(g), Operand::IdRef(scale)]));
    }
    let operands: Vec<Operand> = sample.operands[..at].iter().cloned()
        .chain([Operand::ImageOperands(mask | ImageOperands::GRAD)])
        .chain(gradients.map(Operand::IdRef))
        .chain(rest)
        .collect();
    let op = if compares { Op::ImageSampleDrefExplicitLod } else { Op::ImageSampleExplicitLod };
    Some(Instruction::new(op, sample.result_type, sample.result_id, operands))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::spirv_module::load_bytes;

    fn count(module: &Module, op: Op) -> usize {
        module.all_inst_iter().filter(|i| i.class.opcode == op).count()
    }

    /// A fragment that samples one of two textures of an argument buffer, chosen by the bit `%n`.
    fn sampled_with(choice: &str, bias: &str) -> Module {
        let ll = format!(r#"
target triple = "spirv-unknown-vulkan1.2"
%T = type {{ ptr addrspace(1) }}
%Args = type {{ [2 x %T], i32 }}
@__air_sampler_state = internal addrspace(2) constant [2 x i64] [i64 34901797601036946, i64 0], align 8
define <4 x float> @f(<4 x float> %pos, ptr addrspace(2) %a, i32 %flat, i32 %primitive) {{
entry:
  %x = extractelement <4 x float> %pos, i64 0
  %pixel = call i32 @air.convert.u.i32.f.f32(float %x)
  %field = getelementptr inbounds %Args, ptr addrspace(2) %a, i64 0, i32 1
  %word = load i32, ptr addrspace(2) %field, align 4
  %uv = shufflevector <4 x float> %pos, <4 x float> undef, <2 x i32> <i32 0, i32 1>
{choice}
  %bit = and i32 %n, 1
  %w = zext i32 %bit to i64
  %p = getelementptr inbounds %Args, ptr addrspace(2) %a, i64 0, i32 0, i64 %w, i32 0
  %h = load ptr addrspace(1), ptr addrspace(2) %p, align 8
  %r = call {{ <4 x float>, i8 }} @air.sample_texture_2d.v4f32(ptr addrspace(1) %h, ptr addrspace(2) @__air_sampler_state, <2 x float> %uv, i1 true, <2 x i32> zeroinitializer, i1 false, float {bias}, float 0.000000e+00, i32 0)
  %v = extractvalue {{ <4 x float>, i8 }} %r, 0
  ret <4 x float> %v
}}
declare {{ <4 x float>, i8 }} @air.sample_texture_2d.v4f32(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i1, float, float, i32)
declare i32 @air.convert.u.i32.f.f32(float)
!air.fragment = !{{!0}}
!0 = !{{ptr @f, !1, !3}}
!1 = !{{!2}}
!2 = !{{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}}
!3 = !{{!4, !5, !8, !9}}
!4 = !{{i32 0, !"air.position", !"air.center", !"air.no_perspective", !"air.arg_type_name", !"float4", !"air.arg_name", !"pos"}}
!5 = !{{i32 1, !"air.indirect_buffer", !"air.buffer_size", i32 24, !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !6, !"air.arg_type_size", i32 24, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"Args", !"air.arg_name", !"a"}}
!6 = !{{i32 0, i32 16, i32 0, !"array<texture2d<float, sample>, 2>", !"t", !"air.indirect_argument", !7, i32 16, i32 4, i32 0, !"uint", !"word"}}
!7 = !{{i32 0, !"air.texture", !"air.location_index", i32 0, i32 2, !"air.sample", !"air.arg_type_name", !"array<texture2d<float, sample>, 2>", !"air.arg_name", !"t"}}
!8 = !{{i32 2, !"air.fragment_input", !"generated(flat)", !"air.flat", !"air.arg_type_name", !"uint", !"air.arg_name", !"flat"}}
!9 = !{{i32 3, !"air.primitive_id", !"air.arg_type_name", !"uint", !"air.arg_name", !"primitive"}}
!air.sampler_states = !{{!10}}
!10 = !{{!"air.sampler_state", ptr addrspace(2) @__air_sampler_state}}
"#);
        let bytes = crate::translate_sanitized_native(&ll, crate::passes::Stage::Fragment, &std::env::temp_dir()).unwrap();
        crate::tools::spirv_val_bytes(&bytes, &std::env::temp_dir()).unwrap();
        load_bytes(bytes).unwrap()
    }

    #[test]
    fn a_texture_that_changes_inside_a_quad_is_sampled_with_gradients() {
        for (choice, bias) in [
            ("  %n = add i32 %pixel, 0", "0.000000e+00"),
            ("  %n = add i32 %pixel, %word", "5.000000e-01"),
            // a branch that depends on the pixel
            ("  %c = icmp ugt i32 %pixel, 7\n  br i1 %c, label %yes, label %no\nyes:\n  %y = add i32 %word, 3\n  br label %end\nno:\n  br label %end\nend:\n  %n = phi i32 [ %y, %yes ], [ %word, %no ]", "0.000000e+00"),
        ] {
            let module = sampled_with(choice, bias);
            assert_eq!(count(&module, Op::ImageSampleImplicitLod), 0, "{choice}");
            assert_eq!((count(&module, Op::DPdx), count(&module, Op::DPdy)), (1, 1), "{choice}");
            let sample = module.all_inst_iter().find(|i| i.class.opcode == Op::ImageSampleExplicitLod).unwrap();
            assert_eq!(sample.operands.get(2), Some(&Operand::ImageOperands(ImageOperands::GRAD)), "{choice}");
            assert_eq!(count(&module, Op::VectorTimesScalar), if bias.starts_with("0") { 0 } else { 2 }, "{choice}");
        }
    }

    #[test]
    fn a_texture_that_is_the_same_for_a_whole_quad_keeps_the_implicit_level() {
        for choice in [
            "  %n = add i32 1, 0",
            "  %n = add i32 %word, 1",
            "  %n = add i32 %flat, %word",
            "  %n = mul i32 %primitive, %word",
            "  %c = icmp ugt i32 %word, 7\n  br i1 %c, label %yes, label %end\nyes:\n  %y = add i32 %word, 3\n  br label %end\nend:\n  %n = phi i32 [ %y, %yes ], [ %word, %entry ]",
        ] {
            let module = sampled_with(choice, "0.000000e+00");
            assert_eq!(count(&module, Op::ImageSampleImplicitLod), 1, "{choice}");
            assert_eq!(count(&module, Op::DPdx) + count(&module, Op::ImageSampleExplicitLod), 0, "{choice}");
        }
    }

    #[test]
    fn every_shape_gets_gradients_without_its_layer_and_keeps_its_other_operands() {
        use spirv_tools::assembler::Assembler;
        for (image, lanes, coord, sample, shuffles) in [
            ("1D 0 0", 1, "%float", "OpImageSampleImplicitLod %v4 %si %at", 0),
            ("1D 0 1", 1, "%v2", "OpImageSampleImplicitLod %v4 %si %at Bias|MinLod %half %half", 0),
            ("2D 0 1", 2, "%v3", "OpImageSampleImplicitLod %v4 %si %at Bias|ConstOffset|MinLod %half %offset %half", 1),
            ("3D 0 0", 3, "%v3", "OpImageSampleImplicitLod %v4 %si %at Bias %half", 0),
            ("Cube 0 1", 3, "%v4", "OpImageSampleImplicitLod %v4 %si %at", 1),
            ("2D 1 0", 2, "%v2", "OpImageSampleDrefImplicitLod %float %si %at %half ConstOffset %offset", 0),
            ("2D 1 1", 2, "%v3", "OpImageSampleDrefImplicitLod %float %si %at %half Bias %half", 1),
        ] {
            let at = if coord == "%float" { "%at = OpCompositeExtract %float %pos 0".into() }
                else if coord == "%v4" { "%at = OpCopyObject %v4 %pos".into() }
                else { format!("%at = OpVectorShuffle {coord} %pos %pos {}", if coord == "%v2" { "0 1" } else { "0 1 2" }) };
            let dim1 = if image.starts_with("1D") { "OpCapability Sampled1D\n" } else { "" };
            let cubes = if image.starts_with("Cube") { "OpCapability SampledCubeArray\n" } else { "" };
            let clamp = if sample.contains("MinLod") { "OpCapability MinLod\n" } else { "" };
            let text = format!(
                "OpCapability Shader\nOpCapability RuntimeDescriptorArray\nOpCapability SampledImageArrayNonUniformIndexing\n{dim1}{cubes}{clamp}\
OpExtension \"SPV_EXT_descriptor_indexing\"\nOpMemoryModel Logical GLSL450\nOpEntryPoint Fragment %main \"main\" %in %out %heap %smp\n\
OpExecutionMode %main OriginUpperLeft\nOpDecorate %in BuiltIn FragCoord\nOpDecorate %out Location 0\n\
OpDecorate %heap DescriptorSet 2\nOpDecorate %heap Binding 0\nOpDecorate %smp DescriptorSet 0\nOpDecorate %smp Binding 160\n\
OpDecorate %n NonUniform\nOpDecorate %p NonUniform\nOpDecorate %i NonUniform\nOpDecorate %si NonUniform\n\
%void = OpTypeVoid\n%fn = OpTypeFunction %void\n%float = OpTypeFloat 32\n%uint = OpTypeInt 32 0\n%int = OpTypeInt 32 1\n%iv2 = OpTypeVector %int 2\n\
%v2 = OpTypeVector %float 2\n%v3 = OpTypeVector %float 3\n%v4 = OpTypeVector %float 4\n%half = OpConstant %float 0.5\n%one = OpConstant %int 1\n\
%offset = OpConstantComposite %iv2 %one %one\n%image = OpTypeImage %float {image} 0 1 Unknown\n%images = OpTypeRuntimeArray %image\n\
%pimages = OpTypePointer UniformConstant %images\n%pimage = OpTypePointer UniformConstant %image\n%heap = OpVariable %pimages UniformConstant\n\
%sampler = OpTypeSampler\n%psampler = OpTypePointer UniformConstant %sampler\n%smp = OpVariable %psampler UniformConstant\n%simage = OpTypeSampledImage %image\n\
%pin = OpTypePointer Input %v4\n%in = OpVariable %pin Input\n%pout = OpTypePointer Output %v4\n%out = OpVariable %pout Output\n\
%main = OpFunction %void None %fn\n%l = OpLabel\n%pos = OpLoad %v4 %in\n%x = OpCompositeExtract %float %pos 0\n%n = OpConvertFToU %uint %x\n\
%p = OpAccessChain %pimage %heap %n\n%i = OpLoad %image %p\n%s = OpLoad %sampler %smp\n%si = OpSampledImage %simage %i %s\n{at}\n\
%r = {sample}\nOpStore %out %pos\nOpReturn\nOpFunctionEnd\n");
            let bytes = spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).assemble(&text, Default::default())
                .unwrap_or_else(|e| panic!("{image}: {e:?}")).as_bytes().to_vec();
            let mut module = load_bytes(bytes).unwrap();
            state_gradients_inside_quads(&mut module);
            assert_eq!(count(&module, Op::ImageSampleImplicitLod) + count(&module, Op::ImageSampleDrefImplicitLod), 0, "{image}");
            let shuffled = count(&module, Op::VectorShuffle) - at.contains("Shuffle") as usize;
            assert_eq!(shuffled, shuffles, "{image}");
            let dx = module.all_inst_iter().find(|i| i.class.opcode == Op::DPdx).unwrap().result_type;
            let vector = module.all_inst_iter().find(|i| i.result_id == dx).unwrap();
            assert_eq!(vector.class.opcode == Op::TypeFloat, lanes == 1, "{image}");
            assert!(lanes == 1 || vector.operands[1] == Operand::LiteralBit32(lanes), "{image}");
            let done = module.all_inst_iter().find(|i| matches!(i.class.opcode, Op::ImageSampleExplicitLod | Op::ImageSampleDrefExplicitLod)).unwrap();
            let mask = done.operands.iter().find_map(|o| match o { Operand::ImageOperands(mask) => Some(*mask), _ => None }).unwrap();
            assert!(mask.contains(ImageOperands::GRAD) && !mask.contains(ImageOperands::BIAS), "{image}");
            assert_eq!(mask.contains(ImageOperands::CONST_OFFSET), sample.contains("ConstOffset"), "{image}");
            assert_eq!(mask.contains(ImageOperands::MIN_LOD), sample.contains("MinLod"), "{image}");
            let bytes = module.assemble().iter().flat_map(|w| w.to_le_bytes()).collect::<Vec<_>>();
            crate::tools::spirv_val_bytes(&bytes, &std::env::temp_dir()).unwrap_or_else(|e| panic!("{image}: {e}"));
        }
    }
}

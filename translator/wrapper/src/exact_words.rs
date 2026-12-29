//! Metal claims the alignment of the whole vector for a load of `half4` or `uchar4`, but Apple's GPUs need only that of the
//! element, and MPS reads matrix rows that start at 2 mod 4. The translator reads such a vector as words, whose index is the
//! byte offset divided by 4, and marks every word whose offset it could not prove (mark_unproven_words there): Aligned 1 for
//! bytes, 2 for halves, 8 for halves when the next word belongs to the same vector. Here these words become one access at the
//! byte offset itself. Nontemporal stays on it: it asks our Mesa for a single message, which is right at any address and as
//! fast as before at an aligned one, where Mesa would split the access by its alignment.
use crate::any_offset::small_storage;
use crate::wide_loads::{div4_base, emit_wide_address, ensure_nw_wrapper, find_or_push, is_pure, nonwritable_member0_blocks, Defs, Route};
use metal2vulkan::fxhash::HashMap;
use rspirv::{dr::{Instruction, Module, Operand}, spirv::*};

const MARK: MemoryAccess = MemoryAccess::ALIGNED.union(MemoryAccess::NONTEMPORAL);

fn id(o: &Operand) -> Option<u32> { if let Operand::IdRef(v) = o { Some(*v) } else { None } }
fn ids(v: &[u32]) -> Vec<Operand> { v.iter().map(|&v| Operand::IdRef(v)).collect() }

fn mark(i: &Instruction) -> Option<u32> {
    let at = match i.class.opcode { Op::Load => 1, Op::Store => 2, _ => return None };
    match i.operands.get(at..)? { [Operand::MemoryAccess(MARK), Operand::LiteralBit32(a)] => Some(*a), _ => None }
}

pub fn any(m: &Module) -> bool { m.functions.iter().flat_map(|f| &f.blocks).flat_map(|b| &b.instructions).any(|i| mark(i).is_some()) }

fn require(m: &mut Module, cap: Capability) {
    if !m.capabilities.iter().any(|i| i.operands == [Operand::Capability(cap)]) { m.capabilities.push(Instruction::new(Op::Capability, None, None, vec![Operand::Capability(cap)])); }
}

struct Access { root: u32, member: u32, first_ptr: u32, byte: u32, mark: u32, second: Option<usize> }

/// `bias`: how many bytes past the start of its descriptor a buffer begins, for each function and variable (see any_offset).
pub fn apply(m: &mut Module, next: &mut u32, bias: &HashMap<(usize, u32), u32>) {
    if !any(m) { return; }
    let int = |width| vec![Operand::LiteralBit32(width), Operand::LiteralBit32(0)];
    let mut fresh = || { let n = *next; *next += 1; n };
    let uint = find_or_push(&mut m.types_global_values, Op::TypeInt, int(32), &mut fresh);
    let defs: HashMap<u32, Instruction> = m.types_global_values.iter().filter_map(|i| Some((i.result_id?, i.clone()))).collect();
    let consts: HashMap<u32, (u32, u32)> = defs.iter().filter(|(_, i)| i.class.opcode == Op::Constant)
        .filter_map(|(n, i)| match i.operands.as_slice() { [Operand::LiteralBit32(k)] => Some((*n, (i.result_type?, *k))), _ => None }).collect();
    let nonwritable = nonwritable_member0_blocks(m);
    let (mut nw_ptrs, mut untyped): (HashMap<u32, u32>, Option<[u32; 2]>) = (HashMap::default(), None);
    for fi in 0..m.functions.len() {
        if !m.functions[fi].blocks.iter().flat_map(|b| &b.instructions).any(|i| mark(i).is_some()) { continue; }
        let local: HashMap<u32, Instruction> = m.functions[fi].parameters.iter().chain(m.functions[fi].blocks.iter().flat_map(|b| &b.instructions))
            .filter_map(|i| Some((i.result_id?, i.clone()))).collect();
        let d = Defs { local: &local, consts: &consts, uint };
        // The storage class and the block of a buffer of words.
        let words = |root: u32| {
            let p = defs.get(&local.get(&root).or_else(|| defs.get(&root))?.result_type?)?;
            let [Operand::StorageClass(sc @ (StorageClass::StorageBuffer | StorageClass::PhysicalStorageBuffer)), Operand::IdRef(block)] = p.operands.as_slice() else { return None };
            let array = defs.get(&id(defs.get(block).filter(|b| b.class.opcode == Op::TypeStruct)?.operands.first()?)?)?;
            (matches!(array.class.opcode, Op::TypeArray | Op::TypeRuntimeArray) && id(array.operands.first()?)? == uint).then_some((*sc, *block))
        };
        for bi in 0..m.functions[fi].blocks.len() {
            let body = std::mem::take(&mut m.functions[fi].blocks[bi].instructions);
            let place = |i: &Instruction| {
                let first_ptr = i.operands.first().and_then(id)?;
                let (root, member, word) = d.word_ptr(first_ptr)?;
                words(root)?;
                Some((first_ptr, root, member, div4_base(&d, word)?))
            };
            let mut plan: HashMap<usize, Access> = HashMap::default();
            let mut joined = metal2vulkan::fxhash::HashSet::default();
            for (at, i) in body.iter().enumerate() {
                let Some(mark_here) = mark(i).filter(|_| !joined.contains(&at)) else { continue };
                let Some((first_ptr, root, member, byte)) = place(i) else { continue };
                let load = i.class.opcode == Op::Load;
                let second = body.iter().enumerate().skip(at + 1).take(if mark_here == 8 { 64 } else { 0 })
                    .take_while(|(_, n)| is_pure(n.class.opcode) && (load || n.class.opcode != Op::Load) || !load && n.class.opcode == Op::Store)
                    .find(|(_, n)| n.class.opcode == Op::Store || load && mark(n).is_some() && place(n).is_some_and(|p| p.1 == root && d.steps_by(byte, p.3, 4)))
                    .filter(|(_, n)| mark(n).is_some() && place(n).is_some_and(|p| p.1 == root && d.steps_by(byte, p.3, 4)))
                    .map(|(n, _)| n);
                joined.extend(second);
                plan.insert(at, Access { root, member, first_ptr, byte, mark: mark_here, second });
            }
            // Two stores are made where the second one was, when both values are known; two loads where the first one was.
            let moved: HashMap<usize, usize> = plan.iter().filter(|(at, _)| body[**at].class.opcode == Op::Store).filter_map(|(at, a)| Some((a.second?, *at))).collect();
            let mut out = Vec::with_capacity(body.len() + 8 * plan.len());
            for (at, i) in body.iter().enumerate() {
                let load = i.class.opcode == Op::Load;
                let here = moved.get(&at).copied().unwrap_or(at);
                let Some(a) = plan.get(&here) else {
                    if joined.contains(&at) { continue; }
                    let mut i = i.clone();
                    if mark(&i).is_some() {   // the index is no byte offset divided by 4: the word is one of the buffer's own
                        i.operands.truncate(if load { 1 } else { 2 });
                        i.operands.extend([Operand::MemoryAccess(MemoryAccess::ALIGNED), Operand::LiteralBit32(4)]);
                    }
                    out.push(i);
                    continue;
                };
                if !load && a.second.is_some() && here == at { continue; }
                let n = 1 + a.second.is_some() as u32;
                let unit = if a.mark == 1 { 1 } else { 2 };
                small_storage(m, unit);
                let mut global = |op, operands: Vec<Operand>| find_or_push(&mut m.types_global_values, op, operands, &mut fresh);
                let small = global(Op::TypeInt, int(8 * unit));
                let vector = global(Op::TypeVector, vec![Operand::IdRef(small), Operand::LiteralBit32(n * 4 / unit)]);
                let whole = if n == 1 { uint } else { global(Op::TypeVector, vec![Operand::IdRef(uint), Operand::LiteralBit32(n)]) };
                let (storage, block) = words(a.root).unwrap();
                let pointer = if storage == StorageClass::StorageBuffer {
                    if untyped.is_none() {
                        let byte = global(Op::TypeInt, int(8));
                        let ptr = global(Op::TypeUntypedPointerKHR, vec![Operand::StorageClass(storage)]);
                        let bytes = fresh();
                        m.types_global_values.push(Instruction::new(Op::TypeRuntimeArray, None, Some(bytes), ids(&[byte])));
                        m.annotations.push(Instruction::new(Op::Decorate, None, None, vec![Operand::IdRef(bytes), Operand::Decoration(Decoration::ArrayStride), Operand::LiteralBit32(1)]));
                        require(m, Capability::Int8);
                        require(m, Capability::UntypedPointersKHR);
                        m.extensions.push(Instruction::new(Op::Extension, None, None, vec![Operand::LiteralString("SPV_KHR_untyped_pointers".into())]));
                        untyped = Some([bytes, ptr]);
                    }
                    let [bytes, ptr] = untyped.unwrap();
                    let byte = bias.get(&(fi, a.root)).map_or(a.byte, |bias| {
                        let sum = fresh();
                        out.push(Instruction::new(Op::IAdd, Some(uint), Some(sum), ids(&[a.byte, *bias])));
                        sum
                    });
                    let p = fresh();
                    out.push(Instruction::new(Op::UntypedAccessChainKHR, Some(ptr), Some(p), ids(&[bytes, a.root, byte])));
                    p
                } else {
                    let ulong = global(Op::TypeInt, int(64));
                    let ptr = global(Op::TypePointer, vec![Operand::StorageClass(storage), Operand::IdRef(vector)]);
                    let address = emit_wide_address(&mut out, Route::Byte(a.byte), a.root, a.member, a.first_ptr, local[&a.first_ptr].result_type, ulong, &mut fresh);
                    let p = fresh();
                    if load && nonwritable.contains(&block) {
                        let wrapper = *nw_ptrs.entry(vector).or_insert_with(|| ensure_nw_wrapper(m, vector, &mut fresh));
                        let w = fresh();
                        out.push(Instruction::new(Op::ConvertUToPtr, Some(wrapper), Some(w), ids(&[address])));
                        out.push(Instruction::new(Op::AccessChain, Some(ptr), Some(p), ids(&[w, a.member])));
                    } else {
                        out.push(Instruction::new(Op::ConvertUToPtr, Some(ptr), Some(p), ids(&[address])));
                    }
                    p
                };
                let access = [Operand::MemoryAccess(MARK), Operand::LiteralBit32(unit)];
                let value = fresh();
                if load {
                    out.push(Instruction::new(Op::Load, Some(vector), Some(value), ids(&[pointer]).into_iter().chain(access).collect()));
                    let Some(second) = a.second else { out.push(Instruction::new(Op::Bitcast, Some(uint), i.result_id, ids(&[value]))); continue };
                    let pair = fresh();
                    out.push(Instruction::new(Op::Bitcast, Some(whole), Some(pair), ids(&[value])));
                    for (lane, word) in [i.result_id, body[second].result_id].into_iter().enumerate() {
                        out.push(Instruction::new(Op::CompositeExtract, Some(uint), word, vec![Operand::IdRef(pair), Operand::LiteralBit32(lane as u32)]));
                    }
                } else {
                    let stored = |at: usize| id(&body[at].operands[1]).unwrap();
                    let whole_value = match a.second {
                        None => stored(here),
                        Some(second) => {
                            let pair = fresh();
                            out.push(Instruction::new(Op::CompositeConstruct, Some(whole), Some(pair), ids(&[stored(here), stored(second)])));
                            pair
                        }
                    };
                    out.push(Instruction::new(Op::Bitcast, Some(vector), Some(value), ids(&[whole_value])));
                    out.push(Instruction::new(Op::Store, None, None, ids(&[pointer, value]).into_iter().chain(access).collect()));
                }
            }
            m.functions[fi].blocks[bi].instructions = out;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::buffer_addresses::{lower_module, Starts};

    // half4 v = *(device const half4 *)(in + c * 10); *(device half4 *)(out + c * 6) = v; with byte pointers; and the same with uchar4
    const KERNEL: &str = r#"
target triple = "spirv-unknown-vulkan1.2"

define void @k(ptr addrspace(1) %in, ptr addrspace(1) %out, ptr addrspace(2) %c) {
entry:
  %n = load i32, ptr addrspace(2) %c, align 4
  %i5 = mul i32 %n, 10
  %i = zext i32 %i5 to i64
  %from = getelementptr inbounds i8, ptr addrspace(1) %in, i64 %i
  %v = load <4 x half>, ptr addrspace(1) %from, align 8
  %i3 = mul i32 %n, 6
  %j = zext i32 %i3 to i64
  %to = getelementptr inbounds i8, ptr addrspace(1) %out, i64 %j
  store <4 x half> %v, ptr addrspace(1) %to, align 8
  ret void
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"in"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar", !"air.arg_name", !"out"}
!5 = !{i32 2, !"air.buffer", !"air.buffer_size", i32 4, !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
"#;

    /// (opcode, components, bits of a component, alignment) of every access that keeps the mark, and the module.
    fn lowered(ll: &str, unit: u32, edit: impl Fn(&mut Module)) -> (Vec<(Op, u32, u32, u32)>, Module) {
        let spv = crate::translate_one(ll, metal2vulkan::passes::Stage::Kernel).expect("translate");
        let mut m = rspirv::dr::load_bytes(&spv).unwrap();
        assert!(any(&m), "the translator marks the words");
        edit(&mut m);
        lower_module(&mut m, unit, &mut Starts::default()).unwrap();
        let types: HashMap<u32, Instruction> = m.types_global_values.iter().filter_map(|i| Some((i.result_id?, i.clone()))).collect();
        let values: HashMap<u32, u32> = m.all_inst_iter().filter_map(|i| Some((i.result_id?, i.result_type?))).collect();
        let lit = |o: &Operand| if let Operand::LiteralBit32(v) = o { *v } else { 0 };
        let found = m.functions.iter().flat_map(|f| &f.blocks).flat_map(|b| &b.instructions).filter_map(|i| {
            let align = mark(i)?;
            let ty = &types[&if i.class.opcode == Op::Load { i.result_type? } else { values[&id(&i.operands[1])?] }];
            assert_eq!(ty.class.opcode, Op::TypeVector, "a marked word is left");
            Some((i.class.opcode, lit(&ty.operands[1]), lit(&types[&id(&ty.operands[0])?].operands[0]), align))
        }).collect();
        (found, m)
    }
    fn count(m: &Module, op: Op) -> usize { m.all_inst_iter().filter(|i| i.class.opcode == op).count() }

    #[test]
    fn a_half4_at_an_unproven_offset_is_one_load_and_one_store_at_the_byte() {
        let (found, m) = lowered(KERNEL, 0, |_| ());
        assert_eq!(found, [(Op::Load, 4, 16, 2), (Op::Store, 4, 16, 2)]);
        let of = |ops: &[Op], from: &[u32]| -> Vec<u32> {
            m.all_inst_iter().filter(|i| ops.contains(&i.class.opcode) && (from.is_empty() || i.operands.iter().filter_map(id).any(|n| from.contains(&n)))).map(|i| i.result_id.unwrap_or(0)).collect()
        };
        let through_words = of(&[Op::AccessChain, Op::InBoundsAccessChain], &of(&[Op::UDiv], &[]));
        assert!(!through_words.is_empty() && of(&[Op::Load, Op::Store], &through_words).is_empty(), "nothing is read or written through the word index");
    }

    #[test]
    fn a_uchar4_at_an_unproven_offset_is_one_access_of_bytes() {
        let ll = KERNEL.replace("<4 x half>", "<4 x i8>").replace("align 8", "align 4");
        assert_eq!(lowered(&ll, 0, |_| ()).0, [(Op::Load, 4, 8, 1), (Op::Store, 4, 8, 1)]);
    }

    #[test]
    fn an_offset_that_is_a_multiple_of_four_bytes_keeps_its_words() {
        let ll = KERNEL.replace("i32 %n, 10", "i32 %n, 8").replace("i32 %n, 6", "i32 %n, 4");
        let m = rspirv::dr::load_bytes(&crate::translate_one(&ll, metal2vulkan::passes::Stage::Kernel).unwrap()).unwrap();
        assert!(!any(&m));
    }

    #[test]
    fn a_buffer_that_starts_off_a_word_is_still_read_at_the_byte() {
        for unit in [1, 2] {
            let (found, m) = lowered(KERNEL, unit, |_| ());
            assert_eq!(found, [(Op::Load, 4, 16, unit), (Op::Store, 4, 16, unit)], "unit {unit}");
            assert!(count(&m, Op::BitwiseAnd) >= 1, "the descriptor starts at the word before");
        }
    }

    // The driver keeps the descriptors of such a module; it returned before the marked words were looked at.
    #[test]
    fn a_module_whose_table_is_not_the_translators_is_repaired_too() {
        let (found, m) = lowered(KERNEL, 0, |m| {
            let c = m.types_global_values.iter().find(|i| i.class.opcode == Op::Variable && m.annotations.iter()
                .any(|a| a.operands == [Operand::IdRef(i.result_id.unwrap()), Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(2)])).unwrap().result_id.unwrap();
            for a in &mut m.annotations {
                if a.operands[..2] == [Operand::IdRef(c), Operand::Decoration(Decoration::Binding)] { a.operands[2] = Operand::LiteralBit32(crate::buffer_addresses::TABLE_BINDING); }
            }
        });
        assert_eq!(found, [(Op::Load, 4, 16, 2), (Op::Store, 4, 16, 2)]);
        assert_eq!(count(&m, Op::UntypedAccessChainKHR), 2);
    }
}

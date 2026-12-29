use metal2vulkan::fxhash::{HashMap, HashSet};
use rspirv::{binary::Assemble, dr::{Instruction, Operand}, spirv::*};

pub const TABLE_BINDING: u32 = metal2vulkan::reflect::SYNTHETIC_BINDING_BASE;

fn inst(op: Op, ty: Option<u32>, id: Option<u32>, args: Vec<Operand>) -> Instruction {
    Instruction::new(op, ty, id, args)
}
fn id(o: &Operand) -> Option<u32> { if let Operand::IdRef(v) = o { Some(*v) } else { None } }
fn lit(o: &Operand) -> Option<u32> { if let Operand::LiteralBit32(v) = o { Some(*v) } else { None } }
fn scalar_align(ty: u32, defs: &HashMap<u32, Instruction>, depth: usize) -> Result<u32, String> {
    if depth > 32 { return Err("recursive buffer type".into()); }
    let t = defs.get(&ty).ok_or("missing buffer type")?;
    match t.class.opcode {
        Op::TypeInt | Op::TypeFloat => {
            let width = t.operands.first().and_then(lit).ok_or("scalar width")?;
            if width < 8 || width % 8 != 0 {
                return Err(format!("unsupported scalar bit width {width}"));
            }
            Ok(width / 8)
        }
        Op::TypePointer => Ok(8),
        Op::TypeVector | Op::TypeMatrix | Op::TypeArray | Op::TypeRuntimeArray => scalar_align(t.operands.first().and_then(id).ok_or("element type")?, defs, depth+1),
        Op::TypeStruct => t.operands.iter().map(|o| scalar_align(id(o).ok_or("member type")?, defs, depth+1)).try_fold(1, |a,b| b.map(|b| a.max(b))),
        _ => Err(format!("unsupported buffer pointee {:?}", t.class.opcode)),
    }
}

fn holds_runtime_array(ty: u32, defs: &HashMap<u32, Instruction>, depth: usize) -> bool {
    let Some(t) = defs.get(&ty).filter(|_| depth < 32) else { return true };
    match t.class.opcode {
        Op::TypeRuntimeArray => true,
        Op::TypeArray | Op::TypeStruct => t.operands.iter().filter_map(id).any(|e| holds_runtime_array(e, defs, depth + 1)),
        _ => false,
    }
}
/// Whether a value depends on data read from memory or an image, as opposed to constants, built-ins, vertex inputs
/// and arithmetic on them.
fn data_dependent(v: u32, local: &HashMap<u32, &Instruction>, defs: &HashMap<u32, Instruction>, value_types: &HashMap<u32, u32>, seen: &mut HashSet<u32>, budget: &mut u32) -> bool {
    if !seen.insert(v) { return false; }
    if *budget == 0 { return true; }
    *budget -= 1;
    let Some(d) = local.get(&v) else { return false };
    match d.class.opcode {
        Op::Load => d.operands.first().and_then(id).and_then(|p| value_types.get(&p)).and_then(|t| defs.get(t))
            .and_then(|t| t.operands.first()) != Some(&Operand::StorageClass(StorageClass::Input)),
        Op::ImageRead | Op::ImageFetch | Op::ImageSampleImplicitLod | Op::ImageSampleExplicitLod | Op::ImageSampleDrefImplicitLod
        | Op::ImageSampleDrefExplicitLod | Op::ImageGather | Op::ImageDrefGather | Op::AtomicLoad | Op::FunctionCall => true,
        Op::Phi => d.operands.iter().step_by(2).filter_map(id).any(|o| data_dependent(o, local, defs, value_types, seen, budget)),
        _ => d.operands.iter().filter_map(id).any(|o| data_dependent(o, local, defs, value_types, seen, budget)),
    }
}
/// The buffers that stay descriptors: roots whose block holds a runtime array that an access chain indexes with a
/// data-dependent value, and whose pointers reach nothing but access chains, loads, stores and OpArrayLength (a call
/// or a pointer used as a value would need the pointer in both forms, so such a root is lowered as before). Returns
/// the kept roots and every pointer derived from them.
fn kept_roots(m: &rspirv::dr::Module, defs: &HashMap<u32, Instruction>, sb_types: &HashMap<u32, u32>, roots: &[(u32, u32, u32)], value_types: &HashMap<u32, u32>) -> (HashSet<u32>, HashSet<u32>) {
    let local: HashMap<u32, &Instruction> = m.functions.iter().flat_map(|f| f.blocks.iter()).flat_map(|b| b.instructions.iter()).filter_map(|i| Some((i.result_id?, i))).collect();
    let mut owner: HashMap<u32, u32> = roots.iter().filter(|r| sb_types.get(&r.1).is_some_and(|&p| holds_runtime_array(p, defs, 0))).map(|r| (r.0, r.0)).collect();
    let (mut needs, mut bad) = (HashSet::default(), HashSet::default());
    let mut seen = HashSet::default();
    for i in m.functions.iter().flat_map(|f| f.blocks.iter()).flat_map(|b| b.instructions.iter()) {
        let Some(&root) = i.operands.first().and_then(id).and_then(|v| owner.get(&v)) else {
            bad.extend(i.operands.iter().filter_map(id).filter_map(|v| owner.get(&v).copied())); continue };
        if i.operands.iter().skip(1).filter_map(id).any(|v| owner.contains_key(&v)) { bad.insert(root); }
        match i.class.opcode {
            Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain | Op::CopyObject => {
                if let Some(r) = i.result_id { owner.insert(r, root); }
                seen.clear();
                let mut budget = 96u32;
                if i.operands.iter().skip(1).filter_map(id).any(|x| data_dependent(x, &local, defs, value_types, &mut seen, &mut budget)) { needs.insert(root); }
            }
            Op::Load | Op::Store | Op::ArrayLength => {}
            _ => { bad.insert(root); }
        }
    }
    // the pointer a loop brings back to its phi is defined below it
    for i in m.functions.iter().flat_map(|f| f.blocks.iter()).flat_map(|b| b.instructions.iter()).filter(|i| i.class.opcode == Op::Phi) {
        bad.extend(i.operands.iter().filter_map(id).filter_map(|v| owner.get(&v).copied()));
    }
    let kept: HashSet<u32> = needs.difference(&bad).copied().collect();
    let derived = owner.into_iter().filter(|(_, o)| kept.contains(o)).map(|(v, _)| v).collect();
    (kept, derived)
}
/// Decorates every writable buffer whose address the module takes from the translator's table with Aliased. SPIR-V promises
/// that a variable without it shares its memory with no other pointer, and Mesa then moves accesses through the address
/// past those through the variable. Returns whether there was one.
fn mark_aliased(m: &mut rspirv::dr::Module, table: u32, roots: &[(u32, u32, u32)], nonwritable: &HashSet<u32>, defs: &HashMap<u32, Instruction>) -> bool {
    let (mut live, mut taken) = (HashSet::<u32>::default(), HashSet::default());
    for i in m.functions.iter().flat_map(|f| &f.blocks).flat_map(|b| &b.instructions).rev() {
        // most addresses the translator reads are never used; only a phi, which counts as used, takes a value defined further down
        if crate::wide_loads::is_pure(i.class.opcode) && !i.result_id.is_some_and(|r| live.contains(&r)) { continue; }
        live.extend(i.operands.iter().filter_map(id));
        if matches!(i.class.opcode, Op::AccessChain | Op::InBoundsAccessChain) && i.operands.first() == Some(&Operand::IdRef(table)) {
            taken.insert(i.operands.get(2).and_then(id).and_then(|n| defs.get(&n)).filter(|d| d.class.opcode == Op::Constant).and_then(|d| lit(&d.operands[0])));
        }
    }
    // the translator has marked the buffers that have a variable for each type; a decoration may stand only once
    let marked: HashSet<u32> = m.annotations.iter().filter(|a| a.operands.get(1) == Some(&Operand::Decoration(Decoration::Aliased))).filter_map(|a| id(&a.operands[0])).collect();
    let shared: Vec<_> = roots.iter().filter(|r| r.0 != table && !nonwritable.contains(&r.0) && (taken.contains(&Some(r.2)) || taken.contains(&None)))
        .filter(|r| !marked.contains(&r.0)).map(|r| inst(Op::Decorate, None, None, vec![Operand::IdRef(r.0), Operand::Decoration(Decoration::Aliased)])).collect();
    let any = !shared.is_empty();
    m.annotations.extend(shared);
    any
}
/// Gives the variables in `seeds`, which stay StorageBuffer, and every pointer derived from them their own pointer
/// types, so the types they shared with lowered buffers can become PhysicalStorageBuffer. Each new type is placed right
/// after the one it copies.
fn keep_on_storage_buffer(m: &mut rspirv::dr::Module, seeds: &[u32], sb_types: &HashMap<u32, u32>, value_types: &mut HashMap<u32, u32>, fresh: &mut dyn FnMut() -> u32) {
    let mut dup: HashMap<u32, u32> = HashMap::default(); let mut derived: HashSet<u32> = seeds.iter().copied().collect();
    for v in &mut m.types_global_values {
        if v.class.opcode == Op::Variable && v.result_id.is_some_and(|n| derived.contains(&n)) {
            if let Some(t) = v.result_type.filter(|t| sb_types.contains_key(t)) { let n = *dup.entry(t).or_insert_with(&mut *fresh); v.result_type = Some(n); value_types.insert(v.result_id.unwrap(), n); }
        }
    }
    for i in m.functions.iter_mut().flat_map(|f| f.blocks.iter_mut()).flat_map(|b| b.instructions.iter_mut()) {
        if !matches!(i.class.opcode, Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain | Op::CopyObject) { continue; }
        if !i.operands.first().and_then(id).is_some_and(|v| derived.contains(&v)) { continue; }
        let (Some(r), Some(t)) = (i.result_id, i.result_type) else { continue };
        derived.insert(r);
        if sb_types.contains_key(&t) { let n = *dup.entry(t).or_insert_with(&mut *fresh); i.result_type = Some(n); value_types.insert(r, n); }
    }
    let mut places: Vec<(usize, Instruction)> = dup.iter().map(|(&t, &n)| (m.types_global_values.iter().position(|i| i.result_id == Some(t)).unwrap() + 1,
        inst(Op::TypePointer, None, Some(n), vec![Operand::StorageClass(StorageClass::StorageBuffer), Operand::IdRef(sb_types[&t])]))).collect();
    places.sort_by(|a, b| b.0.cmp(&a.0));
    for (pos, t) in places { m.types_global_values.insert(pos, t); }
    // OpPtrAccessChain steps by the stride of its pointer type: without it every element lands on the first one.
    let strides: Vec<Instruction> = m.annotations.iter().filter_map(|a| {
        let n = *dup.get(&a.operands.first().and_then(id)?)?;
        (a.class.opcode == Op::Decorate && a.operands.get(1) == Some(&Operand::Decoration(Decoration::ArrayStride))).then(|| {
            let mut copy = a.clone(); copy.operands[0] = Operand::IdRef(n); copy
        })
    }).collect();
    m.annotations.extend(strides);
}

/// The alignment the translator stated for an access. It is less than that of the type only for a packed member, whose
/// address then really is not a multiple of its size: Mesa reads such a word in pieces, and only when it is told so.
/// spirv-val refuses the smaller value (VUID 06314), as in `any_offset::lower_alignments`.
fn keep_stated_align(scalar: u32, stated: Option<&Operand>, no_air_align: bool) -> u32 {
    match stated { Some(Operand::LiteralBit32(a)) if a.is_power_of_two() && *a <= if no_air_align { scalar } else { 16 } => *a, _ => scalar }
}

/// Buffer bindings (one bit each) that must start on a multiple of 2 and of 4 bytes for the lowered module to read them
/// right: the alignment of their type, or 4 for a buffer that stays a descriptor.
#[derive(Default, Debug, Clone, Copy, PartialEq, Eq)]
pub struct Starts { pub by2: u32, pub by4: u32 }

pub fn lower(bytes: &[u8]) -> Result<Vec<u8>, String> {
    let mut m = rspirv::dr::load_bytes(bytes).map_err(|e| e.to_string())?;
    if lower_module(&mut m, 0, &mut Starts::default())? {
        Ok(crate::words_to_le_bytes(&m.assemble()))
    } else {
        Ok(bytes.to_vec())
    }
}

/// `unit` 0 is the normal module. 1 and 2 give a slower one for buffers that start on any multiple of `unit` bytes.
pub(crate) fn lower_module(m: &mut rspirv::dr::Module, unit: u32, starts: &mut Starts) -> Result<bool, String> {
    #[cfg(test)]
    let valid_before = tests::check_words(&m.assemble()).is_ok();
    let linearized = crate::linearize::apply_module(m).is_ok();
    let before = (unit == 0 && crate::exact_words::any(m)).then(|| m.clone());
    let mut lowered = lower_addresses_module(m, unit, starts);
    if let Some(before) = before.filter(|_| lowered.is_err()) {   // a refused module keeps its descriptors
        *m = before;
        lowered = exact_words_of_descriptors(m);
    }
    let lowered = lowered?;
    // Every module the tests lower: a valid one stays valid.
    #[cfg(test)]
    if valid_before && lowered { tests::check_words(&m.assemble()).expect("the lowered module"); }
    Ok(linearized || lowered)
}

/// The marked words of a module in which every buffer starts at its descriptor.
fn exact_words_of_descriptors(m: &mut rspirv::dr::Module) -> Result<bool, String> {
    if !crate::exact_words::any(m) { return Ok(false); }
    let mut next = m.header.as_ref().ok_or("no SPIR-V header")?.bound;
    crate::exact_words::apply(m, &mut next, &HashMap::default());
    m.header.as_mut().unwrap().bound = next;
    canonicalize_rspirv_ids(m);
    Ok(true)
}

/// In-memory equivalent of `metal2vulkan::canonicalize_spirv_bytes`: renumbers all IDs densely
/// starting at 1 in exact instruction-stream order and updates `header.bound`, avoiding a full
/// assemble + reload + reassemble round-trip.
pub(crate) fn canonicalize_rspirv_ids(m: &mut rspirv::dr::Module) {
    let mut remap: HashMap<u32, u32> = HashMap::default();
    let mut next: u32 = 1;
    for inst in m.all_inst_iter() {
        if let Some(result_id) = inst.result_id {
            remap.entry(result_id).or_insert_with(|| {
                let id = next;
                next += 1;
                id
            });
        }
    }
    for inst in m.all_inst_iter() {
        for operand in &inst.operands {
            let (Operand::IdRef(id) | Operand::IdMemorySemantics(id) | Operand::IdScope(id)) = operand else {
                continue;
            };
            remap.entry(*id).or_insert_with(|| {
                let id = next;
                next += 1;
                id
            });
        }
        if let Some(id) = inst.result_type {
            remap.entry(id).or_insert_with(|| {
                let id = next;
                next += 1;
                id
            });
        }
    }
    let map = |w: u32| remap.get(&w).copied().unwrap_or(w);
    for inst in m.all_inst_iter_mut() {
        if let Some(result_type) = inst.result_type.as_mut() {
            *result_type = map(*result_type);
        }
        if let Some(result_id) = inst.result_id.as_mut() {
            *result_id = map(*result_id);
        }
        for operand in &mut inst.operands {
            match operand {
                Operand::IdRef(w) | Operand::IdMemorySemantics(w) | Operand::IdScope(w) => {
                    *w = map(*w);
                }
                _ => {}
            }
        }
    }
    if let Some(header) = m.header.as_mut() {
        header.bound = next;
    }
}
fn note_start(s: &mut Starts, binding: u32, align: u32) {
    if binding >= 32 { return; }
    if align >= 2 { s.by2 |= 1 << binding; }
    if align >= 4 { s.by4 |= 1 << binding; }
}
/// A table the translator declared at TABLE_BINDING that buffer addresses can be read from: a StorageBuffer variable
/// in the set of the buffers whose block holds one array of 8-byte entries, ulong or uvec2. Returns (block, entry type, entry is uvec2).
fn existing_table(defs: &HashMap<u32, Instruction>, m: &rspirv::dr::Module, tv: u32, in_set: bool) -> Option<(u32, u32, bool)> {
    let var = defs.get(&tv).filter(|i| i.class.opcode == Op::Variable && i.operands.first() == Some(&Operand::StorageClass(StorageClass::StorageBuffer)))?;
    if !in_set { return None; }
    let ptr = defs.get(&var.result_type?).filter(|p| p.class.opcode == Op::TypePointer)?;
    let block = id(ptr.operands.get(1)?)?;
    let s = defs.get(&block).filter(|s| s.class.opcode == Op::TypeStruct && s.operands.len() == 1)?;
    // An 8-byte array alone is not enough: address entry b must really be at byte 8*b in this block.
    if !m.annotations.iter().any(|a| a.class.opcode == Op::Decorate && a.operands == [Operand::IdRef(block), Operand::Decoration(Decoration::Block)])
        || !m.annotations.iter().any(|a| a.class.opcode == Op::MemberDecorate && a.operands == [Operand::IdRef(block), Operand::LiteralBit32(0), Operand::Decoration(Decoration::Offset), Operand::LiteralBit32(0)]) {
        return None;
    }
    let arr = id(&s.operands[0])?;
    let a = defs.get(&arr).filter(|a| matches!(a.class.opcode, Op::TypeRuntimeArray | Op::TypeArray))?;
    let stride = m.annotations.iter().find_map(|d| match d.operands.as_slice() {
        [Operand::IdRef(n), Operand::Decoration(Decoration::ArrayStride), Operand::LiteralBit32(v)] if *n == arr => Some(*v), _ => None })?;
    if stride != 8 { return None; }
    let elem = id(a.operands.first()?)?;
    let e = defs.get(&elem)?;
    let is_u32 = |t: u32| defs.get(&t).is_some_and(|i| i.class.opcode == Op::TypeInt && i.operands == vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)]);
    match e.class.opcode {
        Op::TypeInt if e.operands == vec![Operand::LiteralBit32(64), Operand::LiteralBit32(0)] => Some((block, elem, false)),
        Op::TypeVector if e.operands.len() == 2 && id(&e.operands[0]).is_some_and(is_u32) && e.operands[1] == Operand::LiteralBit32(2) => Some((block, elem, true)),
        _ => None,
    }
}

/// A copy between a buffer and a variable as a load and a store, which the module for any offset can split.
fn split_copies(m: &mut rspirv::dr::Module, sb_types: &HashMap<u32, u32>, defs: &HashMap<u32, Instruction>) -> Result<(), String> {
    let types: HashMap<u32, u32> = m.all_inst_iter().filter_map(|i| Some((i.result_id?, i.result_type?))).collect();
    let next = &mut m.header.as_mut().ok_or("no SPIR-V header")?.bound;
    for b in m.functions.iter_mut().flat_map(|f| &mut f.blocks) {
        for i in std::mem::take(&mut b.instructions) {
            let pointee = |o: &Operand| types.get(&id(o)?).and_then(|t| defs.get(t)?.operands.get(1).and_then(id));
            if let (Op::CopyMemory, [to, from]) = (i.class.opcode, i.operands.as_slice()) {
                let in_buffer = [to, from].into_iter().filter_map(id).any(|n| types.get(&n).is_some_and(|t| sb_types.contains_key(t)));
                if let Some(ty) = pointee(from).filter(|_| in_buffer && pointee(to) == pointee(from)) {
                    b.instructions.push(inst(Op::Load, Some(ty), Some(*next), vec![from.clone()]));
                    b.instructions.push(inst(Op::Store, None, None, vec![to.clone(), Operand::IdRef(*next)]));
                    *next += 1;
                    continue;
                }
            }
            b.instructions.push(i);
        }
    }
    Ok(())
}

pub(crate) fn lower_addresses_module(m: &mut rspirv::dr::Module, unit: u32, starts: &mut Starts) -> Result<bool, String> {
    let defs: HashMap<_,_> = m.types_global_values.iter().filter_map(|i| i.result_id.map(|n|(n,i.clone()))).collect();
    let sb_types: HashMap<u32,u32> = defs.iter().filter_map(|(&n,i)| {
        if i.class.opcode == Op::TypePointer && i.operands.first() == Some(&Operand::StorageClass(StorageClass::StorageBuffer)) {
            i.operands.get(1).and_then(id).map(|p| (n, p))
        } else { None }
    }).collect();
    if unit != 0 { split_copies(m, &sb_types, &defs)?; }
    let mut bindings = HashMap::default(); let mut sets = HashMap::default();
    let mut nonwritable_vars = HashSet::default();
    for a in &m.annotations {
        if a.class.opcode == Op::Decorate {
            if a.operands.len() >= 3 {
                if let (Some(n), Some(v)) = (id(&a.operands[0]), lit(&a.operands[2])) {
                    match a.operands[1] { Operand::Decoration(Decoration::Binding) => { bindings.insert(n,v); }, Operand::Decoration(Decoration::DescriptorSet) => { sets.insert(n,v); }, _ => {} }
                }
            } else if a.operands.len() == 2 && a.operands[1] == Operand::Decoration(Decoration::NonWritable) {
                if let Some(n) = id(&a.operands[0]) { nonwritable_vars.insert(n); }
            }
        }
    }
    let roots: Vec<(u32,u32,u32)> = m.types_global_values.iter().filter_map(|i| {
        if i.class.opcode == Op::Variable && i.operands.first() == Some(&Operand::StorageClass(StorageClass::StorageBuffer)) {
            let (rid, rty) = (i.result_id?, i.result_type?);
            Some((rid, rty, *bindings.get(&rid).unwrap_or(&u32::MAX)))
        } else { None }
    }).collect();
    // The translator may have made the table itself (texture sizes, argument buffers). Its buffers are still lowered,
    // through that table, when it is a storage buffer of 8-byte entries; any other table leaves the shader as it is.
    let table_var = bindings.iter().filter_map(|(&n, &b)| (b == TABLE_BINDING).then_some(n)).min();
    let aliased = table_var.is_some_and(|tv| mark_aliased(m, tv, &roots, &nonwritable_vars, &defs));
    // Fragment buffers are in set 1. They stay descriptors, unless the module is for buffers bound at any element.
    let set = if unit == 0 { 0 } else { roots.first().and_then(|r| sets.get(&r.0)).copied().unwrap_or(0) };
    let bound = roots.iter().filter(|r| r.2 < 32).fold(0, |a, r| a | 1u32 << r.2);
    *starts = Starts { by2: bound, by4: bound };   // when this module is left as it is
    let existing = match table_var {
        None => None,
        Some(tv) => match existing_table(&defs, m, tv, sets.get(&tv) == Some(&set)) {
            Some(t) => Some(t),
            None if unit != 0 => return Err("a buffer bound off a 4-byte boundary needs the address table".into()),
            None => return Ok(exact_words_of_descriptors(m)? || aliased),
        },
    };
    let roots: Vec<(u32,u32,u32)> = roots.into_iter().filter(|r| Some(r.0) != table_var).collect();
    // A buffer whose block holds a runtime array is read wherever its data points (a light list, a froxel grid) and
    // past its end whenever the data says so. Apple's GPUs return garbage for such a read; through a physical address
    // it is an MMU fault that takes the device away. These buffers keep their descriptor, which the device
    // bounds-checks with robustBufferAccess; fixed-size blocks still move to addresses.
    let mut value_types = HashMap::default();
    for i in m.all_inst_iter() { if let (Some(n),Some(t)) = (i.result_id,i.result_type) { value_types.insert(n,t); } }
    let (kept, kept_derived) = kept_roots(m, &defs, &sb_types, &roots, &value_types);
    let mut roots: Vec<(u32,u32,u32)> = roots.into_iter().filter(|r| !kept.contains(&r.0)).collect();
    let mut found = Starts::default();
    for &(_, ty, b) in &roots { note_start(&mut found, b, scalar_align(sb_types[&ty], &defs, 0).unwrap_or(4)); }
    for n in &kept { note_start(&mut found, *bindings.get(n).unwrap_or(&u32::MAX), 4); }
    // Addresses the translator itself reads from the table, for data of any type.
    if let Some(tv) = table_var {
        for i in m.functions.iter().flat_map(|f| &f.blocks).flat_map(|b| &b.instructions) {
            if !matches!(i.class.opcode, Op::AccessChain | Op::InBoundsAccessChain) || i.operands.first() != Some(&Operand::IdRef(tv)) { continue; }
            match i.operands.get(2).and_then(id).and_then(|n| defs.get(&n)).filter(|d| d.class.opcode == Op::Constant).and_then(|d| lit(&d.operands[0])) {
                Some(b) => note_start(&mut found, b, 4),
                None => found = Starts { by2: u32::MAX, by4: u32::MAX },
            }
        }
    }
    if roots.is_empty() && (unit == 0 || kept.is_empty()) {
        *starts = found;
        if unit != 0 {
            let mut next = m.header.as_ref().ok_or("no SPIR-V header")?.bound;
            crate::any_offset::split_word_atomics(m, &mut next);
            crate::any_offset::lower_alignments(m, unit);
            m.header.as_mut().unwrap().bound = next;
            canonicalize_rspirv_ids(m);
            return Ok(true);
        }
        return Ok(exact_words_of_descriptors(m)? || aliased);
    }
    if unit != 0 && kept.iter().any(|n| bindings.get(n).is_none_or(|b| *b >= 32) || sets.get(n) != Some(&set)) { return Err("unsupported source buffer descriptor".into()); }
    for &(n,_,b) in &roots {
        if b >= 32 || sets.get(&n) != Some(&set) { return Err(format!("unsupported source buffer descriptor {n}, binding {b}")); }
    }
    let root_ids: HashSet<_> = roots.iter().map(|r|r.0).collect();
    let mut writable_blocks: HashSet<u32> = HashSet::default();
    for &(rid, rty, _) in &roots {
        if !nonwritable_vars.contains(&rid) {
            if let Some(&bty) = sb_types.get(&rty) { writable_blocks.insert(bty); }
        }
    }
    for rid in kept.iter().copied().chain(table_var) {
        if !nonwritable_vars.contains(&rid) {
            if let Some(bty) = defs.get(&rid).and_then(|i| i.result_type).and_then(|t| sb_types.get(&t)).copied() {
                writable_blocks.insert(bty);
            }
        }
    }
    for param in m.functions.iter().flat_map(|f| f.parameters.iter()) {
        if let Some(bty) = param.result_type.and_then(|t| sb_types.get(&t)).copied() {
            writable_blocks.insert(bty);
        }
    }
    for i in defs.values() {
        if i.class.opcode == Op::TypePointer
            && i.operands.first() == Some(&Operand::StorageClass(StorageClass::PhysicalStorageBuffer))
        {
            if let Some(bty) = i.operands.get(1).and_then(id) {
                writable_blocks.insert(bty);
            }
        }
    }
    let mut non_chain_roots: HashSet<u32> = HashSet::default();
    for inst in m.functions.iter().flat_map(|f| f.blocks.iter()).flat_map(|b| b.instructions.iter()) {
        let is_member_chain = match inst.class.opcode {
            Op::AccessChain | Op::InBoundsAccessChain => inst.operands.len() >= 2,
            Op::PtrAccessChain => inst.operands.len() >= 3,
            _ => false,
        };
        for (oi, o) in inst.operands.iter().enumerate() {
            if let Some(n) = id(o) {
                if root_ids.contains(&n) && !(oi == 0 && is_member_chain) {
                    non_chain_roots.insert(n);
                }
            }
        }
    }
    for i in m.all_inst_iter() {
        if matches!(i.class.opcode, Op::ArrayLength | Op::PtrEqual | Op::PtrNotEqual | Op::PtrDiff | Op::CopyMemory | Op::CopyMemorySized) && i.operands.iter().filter_map(id).any(|n| !kept_derived.contains(&n) && value_types.get(&n).is_some_and(|t|sb_types.contains_key(t))) {
            return Err(format!("buffer address lowering does not yet support {:?}",i.class.opcode));
        }
        if i.class.opcode == Op::ConstantNull && i.result_type.is_some_and(|t|sb_types.contains_key(&t)) { return Err("logical null buffer pointer requires explicit lowering".into()); }
    }
    let mut next = m.header.as_ref().ok_or("no SPIR-V header")?.bound;
    let mut fresh = || { let n=next; next+=1; n };
    let uint = m.types_global_values.iter().find_map(|i| (i.class.opcode == Op::TypeInt && i.operands == [Operand::LiteralBit32(32),Operand::LiteralBit32(0)]).then(|| i.result_id).flatten()).unwrap_or_else(|| { let n=fresh(); m.types_global_values.push(inst(Op::TypeInt,None,Some(n),vec![Operand::LiteralBit32(32),Operand::LiteralBit32(0)])); n });
    let ulong = m.types_global_values.iter().find_map(|i| (i.class.opcode == Op::TypeInt && i.operands == [Operand::LiteralBit32(64),Operand::LiteralBit32(0)]).then(|| i.result_id).flatten()).unwrap_or_else(|| { let n=fresh(); m.types_global_values.push(inst(Op::TypeInt,None,Some(n),vec![Operand::LiteralBit32(64),Operand::LiteralBit32(0)])); n });
    for t in &mut m.types_global_values {
        if t.result_id.is_some_and(|n|sb_types.contains_key(&n)) { t.operands[0]=Operand::StorageClass(StorageClass::PhysicalStorageBuffer); }
    }
    let seeds: Vec<u32> = kept.iter().copied().chain(table_var).collect();
    keep_on_storage_buffer(m, &seeds, &sb_types, &mut value_types, &mut fresh);
    let no_air_align = std::env::var_os("NVMTL_NO_AIR_ALIGN").is_some();
    let wide_hints = if no_air_align {
        HashMap::default()
    } else {
        crate::wide_loads::hints(m, &defs, &sb_types, &value_types)
    };
    // Preserve NonWritable from lowered read-only/constant StorageBuffer variables onto Block struct
    // members so Mesa NIR receives ACCESS_NON_WRITEABLE on PhysicalStorageBuffer loads. If a Block
    // struct is shared with a writable root/kept root/parameter, clone it for read-only roots.
    let mut ro_block_clones: HashMap<u32, (u32, u32)> = HashMap::default();
    let mut direct_nw_blocks: HashSet<u32> = HashSet::default();
    for (rid, rty, _) in &mut roots {
        if !nonwritable_vars.contains(rid) { continue; }
        let Some(&block_ty) = sb_types.get(rty) else { continue };
        let Some(block_def) = defs.get(&block_ty).filter(|s| s.class.opcode == Op::TypeStruct) else { continue };
        let num_members = block_def.operands.len() as u32;
        if !writable_blocks.contains(&block_ty) {
            if direct_nw_blocks.insert(block_ty) {
                for member in 0..num_members {
                    let deco = vec![Operand::IdRef(block_ty), Operand::LiteralBit32(member), Operand::Decoration(Decoration::NonWritable)];
                    if !m.annotations.iter().any(|a| a.class.opcode == Op::MemberDecorate && a.operands == deco) {
                        m.annotations.push(inst(Op::MemberDecorate, None, None, deco));
                    }
                }
            }
        } else if !non_chain_roots.contains(rid) {
            let (_, ro_ptr) = *ro_block_clones.entry(block_ty).or_insert_with(|| {
                let ro_block = fresh();
                let ro_ptr = fresh();
                m.types_global_values.push(inst(Op::TypeStruct, None, Some(ro_block), block_def.operands.clone()));
                m.types_global_values.push(inst(Op::TypePointer, None, Some(ro_ptr), vec![Operand::StorageClass(StorageClass::PhysicalStorageBuffer), Operand::IdRef(ro_block)]));
                let mut extra_anns = Vec::new();
                for a in &m.annotations {
                    if matches!(a.class.opcode, Op::Decorate | Op::MemberDecorate) && a.operands.first() == Some(&Operand::IdRef(block_ty)) {
                        let mut cloned = a.clone();
                        cloned.operands[0] = Operand::IdRef(ro_block);
                        extra_anns.push(cloned);
                    }
                }
                for member in 0..num_members {
                    let deco = vec![Operand::IdRef(ro_block), Operand::LiteralBit32(member), Operand::Decoration(Decoration::NonWritable)];
                    if !extra_anns.iter().any(|a| a.class.opcode == Op::MemberDecorate && a.operands == deco) {
                        extra_anns.push(inst(Op::MemberDecorate, None, None, deco));
                    }
                }
                m.annotations.extend(extra_anns);
                (ro_block, ro_ptr)
            });
            *rty = ro_ptr;
            value_types.insert(*rid, ro_ptr);
        }
    }
    m.types_global_values.retain(|i|!i.result_id.is_some_and(|n|root_ids.contains(&n)));
    m.annotations.retain(|i| !i.operands.first().and_then(id).is_some_and(|n|root_ids.contains(&n)));
    m.debug_names.retain(|i| !i.operands.first().and_then(id).is_some_and(|n|root_ids.contains(&n)));
    let (table, ptr_ulong, elem_uvec2) = if let (Some(tv), Some((_, elem, uvec2))) = (table_var, existing) {
        // the table keeps its StorageBuffer types (keep_on_storage_buffer above); its entries are read through this one
        let ptr_elem = fresh();
        m.types_global_values.push(inst(Op::TypePointer,None,Some(ptr_elem),vec![Operand::StorageClass(StorageClass::StorageBuffer),Operand::IdRef(elem)]));
        (tv, ptr_elem, uvec2)
    } else {
    let arr=fresh(); let block=fresh(); let ptr_block=fresh(); let ptr_ulong=fresh(); let table=fresh();
    m.types_global_values.extend([
        inst(Op::TypeRuntimeArray,None,Some(arr),vec![Operand::IdRef(ulong)]),
        inst(Op::TypeStruct,None,Some(block),vec![Operand::IdRef(arr)]),
        inst(Op::TypePointer,None,Some(ptr_block),vec![Operand::StorageClass(StorageClass::StorageBuffer),Operand::IdRef(block)]),
        inst(Op::TypePointer,None,Some(ptr_ulong),vec![Operand::StorageClass(StorageClass::StorageBuffer),Operand::IdRef(ulong)]),
        inst(Op::Variable,Some(ptr_block),Some(table),vec![Operand::StorageClass(StorageClass::StorageBuffer)]),
    ]);
    m.annotations.extend([
        inst(Op::Decorate,None,None,vec![Operand::IdRef(arr),Operand::Decoration(Decoration::ArrayStride),Operand::LiteralBit32(8)]),
        inst(Op::Decorate,None,None,vec![Operand::IdRef(block),Operand::Decoration(Decoration::Block)]),
        inst(Op::MemberDecorate,None,None,vec![Operand::IdRef(block),Operand::LiteralBit32(0),Operand::Decoration(Decoration::Offset),Operand::LiteralBit32(0)]),
        inst(Op::Decorate,None,None,vec![Operand::IdRef(table),Operand::Decoration(Decoration::DescriptorSet),Operand::LiteralBit32(set)]),
        inst(Op::Decorate,None,None,vec![Operand::IdRef(table),Operand::Decoration(Decoration::Binding),Operand::LiteralBit32(TABLE_BINDING)]),
        inst(Op::Decorate,None,None,vec![Operand::IdRef(table),Operand::Decoration(Decoration::NonWritable)]),
    ]);
    (table, ptr_ulong, false)
    };
    let mut kept: Vec<(u32, u32)> = if unit == 0 { Vec::new() } else { kept.iter().map(|n| (*n, bindings[n])).collect() };
    kept.sort_unstable();
    let mut constants=HashMap::default();
    for b in std::iter::once(0).chain((!kept.is_empty()).then_some(3)).chain(roots.iter().map(|r|r.2)).chain(kept.iter().map(|k| k.1)) {
        constants.entry(b).or_insert_with(|| { let n=fresh(); m.types_global_values.push(inst(Op::Constant,Some(uint),Some(n),vec![Operand::LiteralBit32(b)])); n });
    }
    for e in &mut m.entry_points {
        e.operands.retain(|o|!id(o).is_some_and(|n|root_ids.contains(&n)));
        if m.header.as_ref().unwrap().version >= 0x00010400 && !e.operands.contains(&Operand::IdRef(table)) { e.operands.push(Operand::IdRef(table)); }
    }
    for cap in [Capability::Int64,Capability::PhysicalStorageBufferAddresses] {
        if !m.capabilities.iter().any(|i|i.operands==vec![Operand::Capability(cap)]) { m.capabilities.push(inst(Op::Capability,None,None,vec![Operand::Capability(cap)])); }
    }
    let ext=Operand::LiteralString("SPV_KHR_physical_storage_buffer".into());
    if !m.extensions.iter().any(|i|i.operands==vec![ext.clone()]) { m.extensions.push(inst(Op::Extension,None,None,vec![ext])); }
    m.memory_model.as_mut().ok_or("missing memory model")?.operands[0]=Operand::AddressingModel(AddressingModel::PhysicalStorageBuffer64);
    let mut bias = HashMap::default();
    for (fi, f) in m.functions.iter_mut().enumerate() {
        if f.blocks.is_empty() { continue; }
        let mut replace=HashMap::default(); let mut prelude=Vec::new();
        for (root,ty,b) in roots.iter().copied().chain(kept.iter().map(|k| (k.0, 0, k.1))) {
            let p=fresh(); let addr=fresh(); let physical=fresh();
            if elem_uvec2 {   // the translator's table holds uvec2 entries: the same 8 bytes, read as one 64-bit address
                let (pair, uvec2) = (fresh(), m.types_global_values.iter().find_map(|i| (i.result_id.is_some() && i.class.opcode == Op::TypeVector
                    && i.operands == vec![Operand::IdRef(uint), Operand::LiteralBit32(2)]).then(|| i.result_id.unwrap())).ok_or("table uvec2 type missing")?);
                prelude.extend([
                    inst(Op::AccessChain,Some(ptr_ulong),Some(p),vec![Operand::IdRef(table),Operand::IdRef(constants[&0]),Operand::IdRef(constants[&b])]),
                    inst(Op::Load,Some(uvec2),Some(pair),vec![Operand::IdRef(p)]),
                    inst(Op::Bitcast,Some(ulong),Some(addr),vec![Operand::IdRef(pair)]),
                ]);
            } else {
                prelude.extend([
                    inst(Op::AccessChain,Some(ptr_ulong),Some(p),vec![Operand::IdRef(table),Operand::IdRef(constants[&0]),Operand::IdRef(constants[&b])]),
                    inst(Op::Load,Some(ulong),Some(addr),vec![Operand::IdRef(p)]),
                ]);
            }
            if ty == 0 {
                let low = fresh();
                prelude.push(inst(Op::UConvert, Some(uint), Some(low), vec![Operand::IdRef(addr)]));
                prelude.push(inst(Op::BitwiseAnd, Some(uint), Some(physical), vec![Operand::IdRef(low), Operand::IdRef(constants[&3])]));
                bias.insert((fi, root), physical);
                continue;
            }
            prelude.push(inst(Op::ConvertUToPtr, Some(ty), Some(physical), vec![Operand::IdRef(addr)]));
            replace.insert(root,physical);
        }
        for param in &f.parameters {
            if param.result_type.is_some_and(|t|sb_types.contains_key(&t)) {
                let n=param.result_id.unwrap();
                m.annotations.retain(|i| !(i.class.opcode==Op::Decorate && i.operands.first()==Some(&Operand::IdRef(n)) && matches!(i.operands.get(1),Some(Operand::Decoration(Decoration::Restrict|Decoration::Aliased)))));
                m.annotations.push(inst(Op::Decorate,None,None,vec![Operand::IdRef(n),Operand::Decoration(Decoration::Aliased)]));
            }
        }
        for b in &mut f.blocks { for i in &mut b.instructions {
            let mem = match i.class.opcode { Op::Load => Some(1),Op::Store => Some(2), _=>None };
            if let Some(at)=mem {
                if let Some(ty)=i.operands.first().and_then(id).and_then(|n|value_types.get(&n)).and_then(|t|sb_types.get(t)) {
                    let align=scalar_align(*ty,&defs,0)?;
                    if let Some(Operand::MemoryAccess(flags))=i.operands.get(at).cloned() {
                        if flags.contains(MemoryAccess::NONTEMPORAL) {   // for exact_words
                        } else if flags.contains(MemoryAccess::ALIGNED) {
                            let new_align = keep_stated_align(align, i.operands.get(at + 1), no_air_align);
                            if at + 1 < i.operands.len() {
                                i.operands[at + 1] = Operand::LiteralBit32(new_align);
                            } else {
                                i.operands.push(Operand::LiteralBit32(new_align));
                            }
                        } else {
                            i.operands[at] = Operand::MemoryAccess(flags | MemoryAccess::ALIGNED);
                            i.operands.insert(at + 1, Operand::LiteralBit32(align));
                        }
                    } else { i.operands.extend([Operand::MemoryAccess(MemoryAccess::ALIGNED),Operand::LiteralBit32(align)]); }
                }
            }
            for o in &mut i.operands { if let Operand::IdRef(n)=o { if let Some(r)=replace.get(n) { *n=*r; } } }
        }}
        let at=f.blocks[0].instructions.iter().position(|i|i.class.opcode!=Op::Variable).unwrap_or(f.blocks[0].instructions.len());
        f.blocks[0].instructions.splice(at..at,prelude);
    }
    crate::exact_words::apply(m, &mut next, &bias);
    if unit != 0 {
        crate::any_offset::split_descriptors(m, &bias, unit, uint, ulong, &value_types, &mut next)?;
        crate::any_offset::split_word_atomics(m, &mut next);
        crate::any_offset::lower_alignments(m, unit);
        m.header.as_mut().unwrap().bound=next;
        canonicalize_rspirv_ids(m);
        *starts = found;
        return Ok(true);
    }
    if std::env::var_os("NVMTL_NO_WIDE_WORD_LOAD").is_none() { crate::wide_loads::fuse(m, &mut next, uint, ulong, &wide_hints); }
    if std::env::var_os("NVMTL_NO_WIDE_WORD_STORE").is_none() { crate::wide_loads::fuse_stores(m, &mut next, uint, ulong); }
    m.header.as_mut().unwrap().bound=next;
    canonicalize_rspirv_ids(m);
    *starts = found;
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use spirv_tools::{assembler::Assembler, val::Validator};
    const FIXTURE: &str = r#"
OpCapability Shader
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %buf
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %buf DescriptorSet 0
OpDecorate %buf Binding 0
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%zero = OpConstant %uint 0
%one = OpConstant %uint 1
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%buf = OpVariable %pb StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%p = OpAccessChain %pu %buf %zero %one
%x = OpLoad %uint %p
%y = OpIAdd %uint %x %one
OpStore %p %y
OpReturn
OpFunctionEnd
"#;
    fn source(text: &str) -> Vec<u8> {
        spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).assemble(text,Default::default()).unwrap().as_bytes().to_vec()
    }
    fn validate(b: &[u8]) {
        let w:Vec<u32>=b.chunks_exact(4).map(|w|u32::from_le_bytes(w.try_into().unwrap())).collect();
        spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&w,None).unwrap();
    }
    /// The driver turns scalar block layout on.
    pub(super) fn check_words(w: &[u32]) -> Result<(), String> {
        let mut o=spirv_tools::val::ValidatorOptions::default(); o.scalar_block_layout=true;
        spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(w,Some(o)).map_err(|e|e.to_string())
    }
    // A kept buffer shares its element pointer type with a lowered one and steps through it with OpPtrAccessChain.
    const KEPT_STEP: &str = r#"
OpCapability Shader
OpCapability VariablePointersStorageBuffer
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %buf %data
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %pu ArrayStride 4
OpDecorate %buf DescriptorSet 0
OpDecorate %buf Binding 0
OpDecorate %data DescriptorSet 0
OpDecorate %data Binding 1
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%zero = OpConstant %uint 0
%one = OpConstant %uint 1
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%buf = OpVariable %pb StorageBuffer
%data = OpVariable %pb StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%ip = OpAccessChain %pu %buf %zero %zero
%i = OpLoad %uint %ip
%p = OpAccessChain %pu %data %zero %i
%q = OpPtrAccessChain %pu %p %one
OpStore %q %i
OpReturn
OpFunctionEnd
"#;
    #[test] fn a_kept_buffer_keeps_the_stride_of_its_pointer_types() {
        let input=source(KEPT_STEP); validate(&input); let out=lower(&input).unwrap(); validate(&out);
        let m=rspirv::dr::load_bytes(&out).unwrap();
        let step=m.all_inst_iter().find(|i|i.class.opcode==Op::PtrAccessChain).expect("the step stays on the descriptor");
        let ty=Operand::IdRef(step.result_type.unwrap());
        assert!(m.annotations.iter().any(|a|a.operands.starts_with(&[ty.clone(),Operand::Decoration(Decoration::ArrayStride),Operand::LiteralBit32(4)])),
            "without a stride every element lands on the first one");
    }
    #[test] fn loads_and_stores_use_exact_address_table() {
        let input=source(FIXTURE); validate(&input); let output=lower(&input).unwrap(); validate(&output);
        let m=rspirv::dr::load_bytes(&output).unwrap();
        assert!(m.all_inst_iter().any(|i|i.class.opcode==Op::ConvertUToPtr));
        assert!(m.annotations.iter().any(|i|i.operands.ends_with(&[Operand::Decoration(Decoration::Binding),Operand::LiteralBit32(640)])));
    }
    #[test] fn keeps_memory_access_flags() {
        let input=source(&FIXTURE.replace("%x = OpLoad %uint %p","%x = OpLoad %uint %p Volatile|Aligned 16").replace("OpStore %p %y","OpStore %p %y Volatile"));
        let output=lower(&input).unwrap(); validate(&output);
        let m=rspirv::dr::load_bytes(&output).unwrap();
        assert!(m.all_inst_iter().any(|i|i.operands.contains(&Operand::MemoryAccess(MemoryAccess::VOLATILE|MemoryAccess::ALIGNED))));
    }
    #[test] fn a_packed_member_keeps_its_smaller_alignment() {
        for stated in [1, 2, 8] {
            let output=lower(&source(&FIXTURE.replace("%x = OpLoad %uint %p",&format!("%x = OpLoad %uint %p Aligned {stated}")))).unwrap();
            let m=rspirv::dr::load_bytes(&output).unwrap();
            assert!(m.all_inst_iter().any(|i|i.class.opcode==Op::Load && i.operands.get(2)==Some(&Operand::LiteralBit32(stated))), "Aligned {stated} was changed");
        }
    }
    #[test] fn a_module_that_already_has_the_translators_table_is_left_byte_identical() {
        let input=source(&FIXTURE.replace("Binding 0","Binding 640")); assert_eq!(lower(&input).unwrap(), input);
    }
    // A fragment shader of Apple's GL reads a texture size from the translator's own table (uvec2 entries) and a
    // uniform buffer at binding 0. The buffer is lowered through that table; the table's reads keep their own
    // StorageBuffer pointer types although the buffer shares %pu with them, and the module still converts to the
    // Uniform-block table.
    const WITH_TABLE: &str = r#"
OpCapability Shader
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %buf %tab
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %buf DescriptorSet 0
OpDecorate %buf Binding 0
OpDecorate %tarr ArrayStride 8
OpDecorate %tblock Block
OpMemberDecorate %tblock 0 Offset 0
OpDecorate %tab DescriptorSet 0
OpDecorate %tab Binding 640
OpDecorate %tab NonWritable
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%v2uint = OpTypeVector %uint 2
%zero = OpConstant %uint 0
%one = OpConstant %uint 1
%c64 = OpConstant %uint 64
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%buf = OpVariable %pb StorageBuffer
%tarr = OpTypeRuntimeArray %v2uint
%tblock = OpTypeStruct %tarr
%pt = OpTypePointer StorageBuffer %tblock
%tab = OpVariable %pt StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%size_p = OpAccessChain %pu %tab %zero %c64 %zero
%size = OpLoad %uint %size_p
%src = OpAccessChain %pu %buf %zero %one
%v = OpLoad %uint %src
%sum = OpIAdd %uint %size %v
%dst = OpAccessChain %pu %buf %zero %zero
OpStore %dst %sum
OpReturn
OpFunctionEnd
"#;
    #[test] fn buffers_are_lowered_through_a_table_the_translator_made() {
        let input=source(WITH_TABLE); let out=lower(&input).unwrap();
        assert_ne!(out, input); validate(&out);
        let m=rspirv::dr::load_bytes(&out).unwrap();
        let bindings: Vec<u32>=m.annotations.iter().filter_map(|a| match a.operands.as_slice() {
            [_, Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(b)] => Some(*b), _ => None }).collect();
        assert_eq!(bindings, vec![TABLE_BINDING], "only the table keeps a descriptor");
        assert!(m.all_inst_iter().any(|i| i.class.opcode == Op::Bitcast), "the uvec2 entry is read as one 64-bit address");
        // the Uniform-block table is laid out like the translator's (scalar), as table_ubo's own tests check it
        let ubo=crate::table_ubo::convert(&out).unwrap();
        let w: Vec<u32>=ubo.chunks_exact(4).map(|w| u32::from_le_bytes(w.try_into().unwrap())).collect();
        let mut o=spirv_tools::val::ValidatorOptions::default(); o.scalar_block_layout=true;
        spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&w, Some(o)).unwrap();
    }
    #[test] fn a_table_with_a_nonzero_block_offset_is_not_an_address_table() {
        let input=source(&WITH_TABLE.replace("OpMemberDecorate %tblock 0 Offset 0", "OpMemberDecorate %tblock 0 Offset 16"));
        assert_eq!(lower(&input).unwrap(), input, "a different table layout must keep the descriptor path");
    }
    #[test] #[ignore] fn corpus_lowered_shaders_still_validate() {
        use metal2vulkan::passes::Stage; use std::collections::BTreeMap;
        let check=|b:&[u8]|->Result<(),String>{ let w:Vec<u32>=b.chunks_exact(4).map(|w|u32::from_le_bytes(w.try_into().unwrap())).collect();
            spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&w,None).map_err(|e|e.to_string()) };
        let mut files:Vec<_>=std::fs::read_dir("/Library/GPUBundles/nvmtl/aircache").unwrap().filter_map(|e|e.ok()).map(|e|e.path()).collect(); files.sort();
        let t0=std::time::Instant::now();
        let (mut units,mut lowered,mut refused,mut passthrough,mut ok_ok,mut bad_bad,mut fixed,mut broke)=(0,0,0,0,0,0,0,0);
        let mut broke_why:BTreeMap<String,(u32,String)>=BTreeMap::new();
        for f in files.iter().step_by(4) {
            if t0.elapsed().as_secs()>480 { println!("STOPPED EARLY at the 480 s cap"); break; }
            let ll=match std::fs::read_to_string(f){Ok(s)=>s,Err(_)=>continue};
            for (tag,st) in [("!air.vertex =",Stage::Vertex),("!air.fragment =",Stage::Fragment),("!air.kernel =",Stage::Kernel)] {
                if !ll.contains(tag) { continue; }
                let Ok(spv)=metal2vulkan::translate_native_no_retry(&ll,st) else { continue };
                units+=1;
                let out=match lower(&spv){Ok(o)=>o,Err(_)=>{refused+=1;continue}};
                if out==spv { passthrough+=1; continue; }
                lowered+=1;
                match (check(&spv).is_ok(),check(&out)) {
                    (true,Ok(()))=>ok_ok+=1, (false,Err(_))=>bad_bad+=1, (false,Ok(()))=>fixed+=1,
                    (true,Err(e))=>{ broke+=1; let k:String=e.chars().filter(|c|!c.is_ascii_digit()).take(140).collect();
                        let v=broke_why.entry(k).or_insert((0,f.file_name().unwrap().to_string_lossy().into())); v.0+=1; }
                }
            }
        }
        println!("CORPUS stride 4: units {units}  lowered {lowered}  refused {refused}  passthrough {passthrough}  in {} s",t0.elapsed().as_secs());
        println!("  valid->valid {ok_ok}   invalid->invalid {bad_bad} (translator baseline)   invalid->valid {fixed}   valid->INVALID {broke}");
        for (k,(n,eg)) in &broke_why { println!("    {n:5}  {k}   e.g. {eg}"); }
        assert!(lowered>100,"the corpus arm lowered only {lowered} shaders — it measured nothing");
        assert_eq!(broke,0,"{broke} shaders were valid before lowering and INVALID after");
    }
    #[test] fn rejects_unknown_descriptor_abi() {
        assert!(lower(&source(&FIXTURE.replace("Binding 0","Binding 32"))).unwrap_err().contains("unsupported source buffer"));
    }
    #[test] fn zero_index_chain_on_shared_block_stays_spirv_valid() {
        let src = r#"
OpCapability Shader
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %ro %rw
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %ro DescriptorSet 0
OpDecorate %ro Binding 0
OpDecorate %ro NonWritable
OpDecorate %rw DescriptorSet 0
OpDecorate %rw Binding 1
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%zero = OpConstant %uint 0
%one = OpConstant %uint 1
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%ro = OpVariable %pb StorageBuffer
%rw = OpVariable %pb StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%ro0 = OpAccessChain %pb %ro
%p0 = OpAccessChain %pu %ro0 %zero %zero
%x = OpLoad %uint %p0
%p1 = OpAccessChain %pu %rw %zero %one
OpStore %p1 %x
OpReturn
OpFunctionEnd
"#;
        let input = source(src); validate(&input);
        let output = lower(&input).unwrap(); validate(&output);
    }
    #[test] fn preexisting_psb_pointer_prevents_inplace_nonwritable_mutation() {
        let src = r#"
OpCapability Shader
OpCapability Int64
OpCapability PhysicalStorageBufferAddresses
OpExtension "SPV_KHR_physical_storage_buffer"
OpMemoryModel PhysicalStorageBuffer64 GLSL450
OpEntryPoint GLCompute %main "main" %ro %addr_buf
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %ablock Block
OpMemberDecorate %ablock 0 Offset 0
OpDecorate %ro DescriptorSet 0
OpDecorate %ro Binding 0
OpDecorate %ro NonWritable
OpDecorate %addr_buf DescriptorSet 0
OpDecorate %addr_buf Binding 1
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%ulong = OpTypeInt 64 0
%zero = OpConstant %uint 0
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb_sb = OpTypePointer StorageBuffer %block
%pu_sb = OpTypePointer StorageBuffer %uint
%pb_psb = OpTypePointer PhysicalStorageBuffer %block
%pu_psb = OpTypePointer PhysicalStorageBuffer %uint
%ablock = OpTypeStruct %ulong
%pab = OpTypePointer StorageBuffer %ablock
%pul = OpTypePointer StorageBuffer %ulong
%ro = OpVariable %pb_sb StorageBuffer
%addr_buf = OpVariable %pab StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%p0 = OpAccessChain %pu_sb %ro %zero %zero
%x = OpLoad %uint %p0
%pa = OpAccessChain %pul %addr_buf %zero
%raw = OpLoad %ulong %pa
%dst_blk = OpConvertUToPtr %pb_psb %raw
%dst = OpAccessChain %pu_psb %dst_blk %zero %zero
OpStore %dst %x Aligned 4
OpReturn
OpFunctionEnd
"#;
        let input = source(src); validate(&input);
        let output = lower(&input).unwrap(); validate(&output);
    }
    #[test] fn a_buffer_reached_through_its_address_too_is_aliased() {
        // %buf keeps its descriptor (the index is loaded data) and is also written through its entry of the table
        let text = WITH_TABLE.replace("OpDecorate %tab NonWritable", "OpDecorate %tab NonWritable\nOpDecorate %other DescriptorSet 0\nOpDecorate %other Binding 1")
            .replace("OpEntryPoint GLCompute %main \"main\" %buf %tab", "OpEntryPoint GLCompute %main \"main\" %buf %tab %other");
        let head = text.split("%fn = OpTypeFunction").next().unwrap().replace("OpCapability Shader", "OpCapability Shader\nOpCapability Int64\nOpCapability PhysicalStorageBufferAddresses")
            .replace("Logical GLSL450", "PhysicalStorageBuffer64 GLSL450");
        let source_of = |used: &str, set: &str| source(&format!("{head}%ulong = OpTypeInt 64 0\n%pp = OpTypePointer PhysicalStorageBuffer %uint\n%ptv = OpTypePointer StorageBuffer %v2uint\n%other = OpVariable %pb StorageBuffer
%fn = OpTypeFunction %void\n%main = OpFunction %void None %fn\n%label = OpLabel\n%p = OpAccessChain %pu %buf %zero %one\n%i = OpLoad %uint %p\n%q = OpAccessChain %pu %buf %zero %i
%q2 = OpAccessChain %pu %other %zero %i\nOpStore %q %one\nOpStore %q2 %one\n%ta = OpAccessChain %ptv %tab %zero %zero\n%pair = OpLoad %v2uint %ta\n%a = OpBitcast %ulong %pair\n%dst = OpConvertUToPtr %pp %a
{used}\n%x = OpLoad %uint %q\nOpStore %q2 %x\nOpReturn\nOpFunctionEnd\n").replace("DescriptorSet 0", set));
        let aliased = |used: &str, set: &str| {
            let output = lower(&source_of(used, set)).unwrap(); validate(&output);
            let m = rspirv::dr::load_bytes(&output).unwrap();
            let binding = |n: &Operand| m.annotations.iter().find_map(|a| match a.operands.as_slice() { [v, Operand::Decoration(Decoration::Binding), Operand::LiteralBit32(b)] if v == n => Some(*b), _ => None });
            m.annotations.iter().filter(|a| a.operands.get(1) == Some(&Operand::Decoration(Decoration::Aliased))).filter_map(|a| binding(&a.operands[0])).collect::<Vec<_>>()
        };
        assert_eq!(aliased("OpStore %dst %one Aligned 4", "DescriptorSet 0"), [0]);
        assert_eq!(aliased("OpStore %dst %one Aligned 4", "DescriptorSet 1"), [0], "a fragment's buffers all keep their descriptors");
        assert!(aliased("", "DescriptorSet 0").is_empty(), "an address nobody uses");
    }
    #[test] fn a_buffer_whose_pointer_a_loop_brings_back_is_lowered() {
        // %p is %buf at first and %other, at a loaded index, from the second round on
        let input = source(&FIXTURE.replace("OpCapability Shader", "OpCapability Shader\nOpCapability VariablePointers").replace("\"main\" %buf", "\"main\" %buf %other")
            .replace("%void = OpTypeVoid", "OpDecorate %other DescriptorSet 0\nOpDecorate %other Binding 1\n%void = OpTypeVoid\n%bool = OpTypeBool").replace("%fn = OpTypeFunction", "%other = OpVariable %pb StorageBuffer\n%fn = OpTypeFunction")
            .replace("%x = OpLoad %uint %p\n%y = OpIAdd %uint %x %one\nOpStore %p %y\nOpReturn", "%n = OpLoad %uint %p\nOpBranch %head\n%head = OpLabel\n%i = OpPhi %uint %zero %label %k %cont\n%at = OpPhi %pu %p %label %next %cont
%x = OpLoad %uint %at\n%y = OpIAdd %uint %x %one\nOpStore %at %y\n%next = OpAccessChain %pu %other %zero %n\n%k = OpIAdd %uint %i %one\n%go = OpULessThan %bool %k %n\nOpLoopMerge %end %cont None\nOpBranchConditional %go %cont %end
%cont = OpLabel\nOpBranch %head\n%end = OpLabel\nOpReturn"));
        validate(&input);
        validate(&lower(&input).unwrap());
    }
}

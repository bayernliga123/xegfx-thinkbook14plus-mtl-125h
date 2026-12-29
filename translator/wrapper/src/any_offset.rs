//! Buffers bound off a 4-byte boundary, which Metal allows for `half` and `uchar` data. A descriptor cannot start there:
//! the driver binds it at the word before, and every access through it is made here in pieces of `unit` bytes (2 when all
//! such offsets are even, else 1) at the exact byte. The descriptor keeps checking the bounds.
use crate::wide_loads::find_or_push;
use metal2vulkan::fxhash::HashMap;
use rspirv::{dr::{Instruction, Module, Operand}, spirv::*};

fn id(o: &Operand) -> Option<u32> { if let Operand::IdRef(v) = o { Some(*v) } else { None } }
fn lit(o: &Operand) -> Option<u32> { if let Operand::LiteralBit32(v) = o { Some(*v) } else { None } }

/// No access through a device address may assume more than `unit`, not even the alignment of its own type: two halves are
/// often read as one word. spirv-val refuses such an alignment (VUID 06314); Mesa splits the access by it.
pub fn lower_alignments(m: &mut Module, unit: u32) {
    for i in m.functions.iter_mut().flat_map(|f| &mut f.blocks).flat_map(|b| &mut b.instructions) {
        let at = match i.class.opcode { Op::Load => 1, Op::Store => 2, _ => continue };
        if !matches!(i.operands.get(at), Some(Operand::MemoryAccess(f)) if f.contains(MemoryAccess::ALIGNED)) { continue; }
        if let Some(Operand::LiteralBit32(a)) = i.operands.get_mut(at + 1) { *a = unit.min(*a); }
    }
}

/// A memory type with the MatrixStride of the struct member it lies in.
type Place = (u32, u32);

struct Types { defs: HashMap<u32, Instruction>, consts: HashMap<u32, u32>, strides: HashMap<u32, u32>, members: HashMap<(u32, u32), [u32; 2]> }

impl Types {
    fn new(m: &Module) -> Result<Self, String> {
        let (mut strides, mut members) = (HashMap::default(), HashMap::default());
        for a in &m.annotations {
            match a.operands.as_slice() {
                [Operand::IdRef(n), Operand::Decoration(Decoration::ArrayStride), Operand::LiteralBit32(v)] => { strides.insert(*n, *v); }
                [Operand::IdRef(n), Operand::LiteralBit32(i), Operand::Decoration(Decoration::Offset), Operand::LiteralBit32(v)] => members.entry((*n, *i)).or_insert([0; 2])[0] = *v,
                [Operand::IdRef(n), Operand::LiteralBit32(i), Operand::Decoration(Decoration::MatrixStride), Operand::LiteralBit32(v)] => members.entry((*n, *i)).or_insert([0; 2])[1] = *v,
                [_, _, Operand::Decoration(Decoration::RowMajor)] => return Err("row-major matrix in a buffer bound off a 4-byte boundary".into()),
                _ => {}
            }
        }
        let defs: HashMap<u32, Instruction> = m.types_global_values.iter().filter_map(|i| Some((i.result_id?, i.clone()))).collect();
        let consts = defs.iter().filter_map(|(n, i)| match i.class.opcode {
            Op::Constant if i.operands.len() == 1 => Some((*n, lit(&i.operands[0])?)),
            Op::ConstantNull => Some((*n, 0)),
            _ => None,
        }).collect();
        Ok(Types { defs, consts, strides, members })
    }
    fn def(&self, ty: u32) -> Result<&Instruction, String> { self.defs.get(&ty).ok_or_else(|| "missing buffer type".into()) }
    /// Bytes of a scalar, None for a composite.
    fn scalar(&self, ty: u32) -> Result<Option<u32>, String> {
        let d = self.def(ty)?;
        Ok(match d.class.opcode {
            Op::TypeInt | Op::TypeFloat => Some(lit(&d.operands[0]).ok_or("scalar width")? / 8),
            Op::TypePointer => Some(8),
            _ => None,
        })
    }
    /// The type of element `i` (needed only for a struct) and the distance between two elements.
    fn element(&self, (ty, ms): Place, i: u32) -> Result<(Place, u32), String> {
        let d = self.def(ty)?;
        let of = |k: usize| d.operands.get(k).and_then(id).ok_or_else(|| "element type".to_string());
        Ok(match d.class.opcode {
            Op::TypeVector => ((of(0)?, 0), self.scalar(of(0)?)?.ok_or("vector element")?),
            Op::TypeMatrix if ms != 0 => ((of(0)?, 0), ms),
            Op::TypeArray | Op::TypeRuntimeArray => ((of(0)?, ms), *self.strides.get(&ty).ok_or("array without a stride")?),
            Op::TypeStruct => ((of(i as usize)?, self.members.get(&(ty, i)).ok_or("member without an offset")?[1]), 0),
            o => return Err(format!("unsupported buffer type {o:?}")),
        })
    }
    fn offset(&self, p: Place, i: u32) -> Result<(Place, u32), String> {
        let (e, stride) = self.element(p, i)?;
        Ok((e, self.members.get(&(p.0, i)).filter(|_| stride == 0).map_or(i.wrapping_mul(stride), |m| m[0])))
    }
    fn count(&self, ty: u32) -> Result<u32, String> {
        let d = self.def(ty)?;
        match d.class.opcode {
            Op::TypeVector | Op::TypeMatrix => lit(&d.operands[1]),
            Op::TypeArray => id(&d.operands[1]).and_then(|n| self.consts.get(&n).copied()),
            Op::TypeStruct => Some(d.operands.len() as u32),
            _ => None,
        }.ok_or_else(|| "a buffer type without a size".into())
    }
    fn holds_bytes(&self, ty: u32) -> bool {
        self.defs.get(&ty).is_some_and(|d| match d.class.opcode {
            Op::TypeInt => d.operands[0] == Operand::LiteralBit32(8),
            Op::TypeStruct => d.operands.iter().filter_map(id).any(|t| self.holds_bytes(t)),
            Op::TypeArray | Op::TypeRuntimeArray | Op::TypeVector => id(&d.operands[0]).is_some_and(|t| self.holds_bytes(t)),
            _ => false,
        })
    }
}

/// A buffer as an array of `unit`-byte integers of type `int`; `ptr` points to one of them.
#[derive(Clone, Copy)]
struct Units { var: u32, unit: u32, int: u32, ptr: u32 }
#[derive(Clone, Copy)]
struct Pointer { units: Units, place: Place, at: u32, k: u32 }

struct Emit<'a> { t: Types, globals: &'a mut Vec<Instruction>, next: &'a mut u32, uint: u32, ulong: u32, code: Vec<Instruction> }

impl Emit<'_> {
    fn fresh(&mut self) -> u32 { let n = *self.next; *self.next += 1; n }
    fn global(&mut self, op: Op, operands: Vec<Operand>) -> u32 {
        let next = &mut *self.next;
        find_or_push(self.globals, op, operands, &mut || { let n = *next; *next += 1; n })
    }
    fn int(&mut self, bytes: u32) -> u32 { self.global(Op::TypeInt, vec![Operand::LiteralBit32(bytes * 8), Operand::LiteralBit32(0)]) }
    fn vector(&mut self, of: u32, n: u32) -> u32 { self.global(Op::TypeVector, vec![Operand::IdRef(of), Operand::LiteralBit32(n)]) }
    fn constant(&mut self, v: u32) -> u32 {
        if let Some(n) = self.globals.iter().find(|i| i.class.opcode == Op::Constant && i.result_type == Some(self.uint) && i.operands == [Operand::LiteralBit32(v)]) { return n.result_id.unwrap(); }
        let n = self.fresh();
        self.globals.push(Instruction::new(Op::Constant, Some(self.uint), Some(n), vec![Operand::LiteralBit32(v)]));
        n
    }
    fn op(&mut self, op: Op, ty: u32, ids: &[u32]) -> u32 {
        let n = self.fresh();
        self.code.push(Instruction::new(op, Some(ty), Some(n), ids.iter().map(|i| Operand::IdRef(*i)).collect()));
        n
    }
    fn uint_op(&mut self, op: Op, a: u32, k: u32) -> u32 { let k = self.constant(k); self.op(op, self.uint, &[a, k]) }
    fn piece(&mut self, u: Units, first: u32, i: u32) -> u32 {
        let zero = self.constant(0);
        let at = if i == 0 { first } else { self.uint_op(Op::IAdd, first, i) };
        self.op(Op::AccessChain, u.ptr, &[u.var, zero, at])
    }
    fn first_unit(&mut self, p: Pointer) -> u32 {
        let at = if p.k == 0 { p.at } else { self.uint_op(Op::IAdd, p.at, p.k) };
        if p.units.unit == 1 { at } else { self.uint_op(Op::ShiftRightLogical, at, p.units.unit.trailing_zeros()) }
    }
    fn load(&mut self, p: Pointer, flags: MemoryAccess) -> Result<u32, String> {
        let (ty, u) = (p.place.0, p.units);
        let Some(bytes) = self.t.scalar(ty)? else {
            let parts = (0..self.t.count(ty)?).map(|i| {
                let (place, k) = self.t.offset(p.place, i)?;
                self.load(Pointer { place, k: p.k + k, ..p }, flags)
            }).collect::<Result<Vec<_>, _>>()?;
            return Ok(self.op(Op::CompositeConstruct, ty, &parts));
        };
        let first = self.first_unit(p);
        let mut v: Vec<u32> = (0..bytes / u.unit).map(|i| {
            let at = self.piece(u, first, i);
            let v = self.op(Op::Load, u.int, &[at]);
            if !flags.is_empty() { self.code.last_mut().unwrap().operands.push(Operand::MemoryAccess(flags)); }
            v
        }).collect();
        let (mut have, mut size) = (u.int, u.unit);
        while v.len() > 1 {   // a vector has at most four parts, so 8 bytes go through two words
            let n = if size == 4 { 2 } else { (v.len() as u32).min(4 / size) };
            let (vec, whole) = (self.vector(have, n), self.int(size * n));
            v = v.chunks(n as usize).map(|c| { let x = self.op(Op::CompositeConstruct, vec, c); self.op(Op::Bitcast, whole, &[x]) }).collect();
            (have, size) = (whole, size * n);
        }
        Ok(match self.t.def(ty)?.class.opcode {
            _ if ty == have => v[0],
            Op::TypePointer => self.op(Op::ConvertUToPtr, ty, &v),
            _ => self.op(Op::Bitcast, ty, &v),
        })
    }
    fn store(&mut self, p: Pointer, value: u32, flags: MemoryAccess) -> Result<(), String> {
        let (ty, u) = (p.place.0, p.units);
        let Some(bytes) = self.t.scalar(ty)? else {
            for i in 0..self.t.count(ty)? {
                let (place, k) = self.t.offset(p.place, i)?;
                let part = self.op(Op::CompositeExtract, place.0, &[value]);
                self.code.last_mut().unwrap().operands.push(Operand::LiteralBit32(i));
                self.store(Pointer { place, k: p.k + k, ..p }, part, flags)?;
            }
            return Ok(());
        };
        let (mut size, mut have) = (bytes, self.int(bytes));
        let whole = match self.t.def(ty)?.class.opcode {
            _ if ty == have => value,
            Op::TypePointer => self.op(Op::ConvertPtrToU, self.ulong, &[value]),
            _ => self.op(Op::Bitcast, have, &[value]),
        };
        let mut v = vec![whole];
        while size > u.unit {
            let n = if size == 8 { 2 } else { size / u.unit };
            have = self.int(size / n);
            let vec = self.vector(have, n);
            v = v.into_iter().flat_map(|x| {
                let x = self.op(Op::Bitcast, vec, &[x]);
                (0..n).map(|i| { let e = self.op(Op::CompositeExtract, have, &[x]); self.code.last_mut().unwrap().operands.push(Operand::LiteralBit32(i)); e }).collect::<Vec<_>>()
            }).collect();
            size /= n;
        }
        let first = self.first_unit(p);
        for (i, x) in v.into_iter().enumerate() {
            let at = self.piece(u, first, i as u32);
            let mut s = Instruction::new(Op::Store, None, None, vec![Operand::IdRef(at), Operand::IdRef(x)]);
            if !flags.is_empty() { s.operands.push(Operand::MemoryAccess(flags)); }
            self.code.push(s);
        }
        Ok(())
    }
    fn step(&mut self, p: &mut Pointer, i: u32, stride: u32, value_types: &HashMap<u32, u32>) -> Result<(), String> {
        let ty = *value_types.get(&i).ok_or("index type")?;
        let d = self.t.def(ty)?;
        let i = match d.operands.as_slice() {
            _ if ty == self.uint => i,
            [Operand::LiteralBit32(32), _] => self.op(Op::Bitcast, self.uint, &[i]),
            [Operand::LiteralBit32(w), Operand::LiteralBit32(1)] if *w < 32 => self.op(Op::SConvert, self.uint, &[i]),
            _ => self.op(Op::UConvert, self.uint, &[i]),
        };
        let bytes = if stride == 1 { i } else { self.uint_op(Op::IMul, i, stride) };
        p.at = self.op(Op::IAdd, self.uint, &[p.at, bytes]);
        Ok(())
    }
    fn chain(&mut self, mut p: Pointer, indices: &[Operand], value_types: &HashMap<u32, u32>) -> Result<Pointer, String> {
        for i in indices.iter().filter_map(id) {
            if let Some(&k) = self.t.consts.get(&i).filter(|_| value_types.get(&i) == Some(&self.uint)) {
                let (place, off) = self.t.offset(p.place, k)?;
                (p.place, p.k) = (place, p.k.wrapping_add(off));
                continue;
            }
            // A struct takes constant indices only, and they may be signed.
            if self.t.def(p.place.0)?.class.opcode == Op::TypeStruct {
                let (place, off) = self.t.offset(p.place, *self.t.consts.get(&i).ok_or("struct index")?)?;
                (p.place, p.k) = (place, p.k + off);
                continue;
            }
            let (place, stride) = self.t.element(p.place, 0)?;
            self.step(&mut p, i, stride, value_types)?;
            p.place = place;
        }
        Ok(p)
    }
}

/// The translator writes a byte or a half into a buffer of words with an atomic And and an atomic Or. Such a word may now lie
/// across two aligned ones, and an atomic takes only an aligned address: each half goes to its own word. A half that changes
/// nothing goes to the first word, as the second may be past the end of the buffer.
pub fn split_word_atomics(m: &mut Module, next: &mut u32) {
    let int = |width| vec![Operand::LiteralBit32(width), Operand::LiteralBit32(0)];
    let Some(uint) = m.types_global_values.iter().find(|i| i.class.opcode == Op::TypeInt && i.operands == int(32)).and_then(|i| i.result_id) else { return };
    let physical: HashMap<u32, ()> = m.types_global_values.iter().filter(|i| i.class.opcode == Op::TypePointer
        && i.operands == [Operand::StorageClass(StorageClass::PhysicalStorageBuffer), Operand::IdRef(uint)]).filter_map(|i| Some((i.result_id?, ()))).collect();
    let mut used = metal2vulkan::fxhash::HashSet::default();
    let mut types = HashMap::default();
    for i in m.functions.iter().flat_map(|f| &f.blocks).flat_map(|b| &b.instructions) {
        used.extend(i.operands.iter().filter_map(id));
        if let (Some(n), Some(t)) = (i.result_id, i.result_type) { types.insert(n, t); }
    }
    let is_part = |i: &Instruction| matches!(i.class.opcode, Op::AtomicAnd | Op::AtomicOr) && !used.contains(&i.result_id.unwrap())
        && i.operands.first().and_then(id).and_then(|p| types.get(&p)).is_some_and(|t| physical.contains_key(t));
    if !m.functions.iter().flat_map(|f| &f.blocks).flat_map(|b| &b.instructions).any(is_part) { return; }
    let ulong = find_or_push(&mut m.types_global_values, Op::TypeInt, int(64), &mut || { let n = *next; *next += 1; n });
    let mut globals = std::mem::take(&mut m.types_global_values);
    let t = Types { defs: HashMap::default(), consts: HashMap::default(), strides: HashMap::default(), members: HashMap::default() };
    let mut e = Emit { t, globals: &mut globals, next, uint, ulong, code: Vec::new() };
    let boolean = e.global(Op::TypeBool, vec![]);
    for b in m.functions.iter_mut().flat_map(|f| &mut f.blocks) {
        for i in std::mem::take(&mut b.instructions) {
            if !is_part(&i) { e.code.push(i); continue; }
            let and = i.class.opcode == Op::AtomicAnd;
            let (ptr, value) = (id(&i.operands[0]).unwrap(), id(&i.operands[3]).unwrap());
            let bits = if and { e.op(Op::Not, uint, &[value]) } else { value };
            let addr = e.op(Op::ConvertPtrToU, ulong, &[ptr]);
            let low = e.op(Op::UConvert, uint, &[addr]);
            let past = e.uint_op(Op::BitwiseAnd, low, 3);
            let back = e.op(Op::UConvert, ulong, &[past]);
            let first = e.op(Op::ISub, ulong, &[addr, back]);
            let shift = e.uint_op(Op::ShiftLeftLogical, past, 3);
            let (k31, zero) = (e.constant(31), e.constant(0));
            let lo = e.op(Op::ShiftLeftLogical, uint, &[bits, shift]);
            let rest = e.op(Op::ISub, uint, &[k31, shift]);
            let hi = e.uint_op(Op::ShiftRightLogical, bits, 1);   // two shifts, as one by 32 is undefined
            let hi = e.op(Op::ShiftRightLogical, uint, &[hi, rest]);
            let any = e.op(Op::INotEqual, boolean, &[hi, zero]);
            let four = e.constant(4);
            let step = e.op(Op::Select, uint, &[any, four, zero]);
            let step = e.op(Op::UConvert, ulong, &[step]);
            let second = e.op(Op::IAdd, ulong, &[first, step]);
            for (at, part) in [(first, lo), (second, hi)] {
                let part = if and { e.op(Op::Not, uint, &[part]) } else { part };
                let at = e.op(Op::ConvertUToPtr, types[&ptr], &[at]);
                let mut half = i.clone();
                half.result_id = Some(e.fresh());
                half.operands[0] = Operand::IdRef(at);
                half.operands[3] = Operand::IdRef(part);
                e.code.push(half);
            }
        }
        b.instructions = std::mem::take(&mut e.code);
    }
    m.types_global_values = globals;
}

/// Allows storage buffers of 1-byte or 2-byte integers.
pub(crate) fn small_storage(m: &mut Module, unit: u32) {
    let (int_cap, cap) = if unit == 1 { (Capability::Int8, Capability::StorageBuffer8BitAccess) } else { (Capability::Int16, Capability::StorageBuffer16BitAccess) };
    for c in [int_cap, cap] {
        if !m.capabilities.iter().any(|i| i.operands == [Operand::Capability(c)]) { m.capabilities.push(Instruction::new(Op::Capability, None, None, vec![Operand::Capability(c)])); }
    }
    let ext = vec![Operand::LiteralString("SPV_KHR_8bit_storage".into())];
    if unit == 1 && !m.extensions.iter().any(|i| i.operands == ext) { m.extensions.push(Instruction::new(Op::Extension, None, None, ext)); }
}

/// `bias` holds, for each function and each buffer that stays a descriptor, how many bytes past the bound word it starts.
pub fn split_descriptors(m: &mut Module, bias: &HashMap<(usize, u32), u32>, unit: u32, uint: u32, ulong: u32, value_types: &HashMap<u32, u32>, next: &mut u32) -> Result<(), String> {
    if bias.is_empty() { return Ok(()); }
    let t = Types::new(m)?;
    let mut globals = std::mem::take(&mut m.types_global_values);
    let mut e = Emit { t, globals: &mut globals, next, uint, ulong, code: Vec::new() };
    let mut views: HashMap<u32, (Units, u32)> = HashMap::default();
    let mut blocks: HashMap<u32, (u32, u32, u32)> = HashMap::default();
    for var in bias.keys().map(|&(_, var)| var).collect::<std::collections::BTreeSet<_>>() {
        let pos = e.globals.iter().position(|i| i.result_id == Some(var)).ok_or("missing buffer variable")?;
        let mut v = e.globals.remove(pos);
        let block = v.result_type.and_then(|p| e.t.defs.get(&p)).and_then(|p| p.operands.get(1)).and_then(id).ok_or("buffer type")?;
        let unit = if e.t.holds_bytes(block) { 1 } else { unit };
        let (int, ptr, whole) = if let Some(b) = blocks.get(&unit) { *b } else {
            let sb = Operand::StorageClass(StorageClass::StorageBuffer);
            let int = e.int(unit);
            let (arr, st) = (e.fresh(), e.fresh());
            e.globals.push(Instruction::new(Op::TypeRuntimeArray, None, Some(arr), vec![Operand::IdRef(int)]));
            e.globals.push(Instruction::new(Op::TypeStruct, None, Some(st), vec![Operand::IdRef(arr)]));
            m.annotations.extend([
                vec![Operand::IdRef(arr), Operand::Decoration(Decoration::ArrayStride), Operand::LiteralBit32(unit)],
                vec![Operand::IdRef(st), Operand::Decoration(Decoration::Block)],
            ].map(|o| Instruction::new(Op::Decorate, None, None, o)));
            m.annotations.push(Instruction::new(Op::MemberDecorate, None, None, vec![Operand::IdRef(st), Operand::LiteralBit32(0), Operand::Decoration(Decoration::Offset), Operand::LiteralBit32(0)]));
            small_storage(m, unit);
            let b = (int, e.global(Op::TypePointer, vec![sb.clone(), Operand::IdRef(int)]), e.global(Op::TypePointer, vec![sb, Operand::IdRef(st)]));
            blocks.insert(unit, b);
            b
        };
        v.result_type = Some(whole);
        e.globals.push(v);
        views.insert(var, (Units { var, unit, int, ptr }, block));
    }
    let mut gone = metal2vulkan::fxhash::HashSet::default();
    for (fi, f) in m.functions.iter_mut().enumerate() {
        let mut pointers: HashMap<u32, Pointer> = views.iter().filter_map(|(var, (units, block))| Some((*var, Pointer { units: *units, place: (*block, 0), at: *bias.get(&(fi, *var))?, k: 0 }))).collect();
        for b in &mut f.blocks {
            for i in std::mem::take(&mut b.instructions) {
                let Some(&p) = i.operands.first().and_then(id).and_then(|v| pointers.get(&v)) else { e.code.push(i); continue };
                let access = |at: usize| match i.operands.get(at) { Some(Operand::MemoryAccess(f)) => *f & (MemoryAccess::VOLATILE | MemoryAccess::NONTEMPORAL), _ => MemoryAccess::NONE };
                match i.class.opcode {
                    Op::AccessChain | Op::InBoundsAccessChain | Op::CopyObject => {
                        let q = e.chain(p, &i.operands[1..], value_types)?;
                        pointers.insert(i.result_id.unwrap(), q);
                        gone.insert(i.result_id.unwrap());
                    }
                    Op::PtrAccessChain => {   // the first index counts whole objects, a stride of the pointer's type apart
                        let stride = value_types.get(&id(&i.operands[0]).unwrap()).and_then(|t| e.t.strides.get(t)).copied().ok_or("a pointer step without a stride")?;
                        let mut q = p;
                        e.step(&mut q, id(&i.operands[1]).ok_or("pointer step")?, stride, value_types)?;
                        let q = e.chain(q, &i.operands[2..], value_types)?;
                        pointers.insert(i.result_id.unwrap(), q);
                        gone.insert(i.result_id.unwrap());
                    }
                    Op::Load => { e.load(p, access(1))?; e.code.last_mut().unwrap().result_id = i.result_id; }
                    Op::Store => e.store(p, id(&i.operands[1]).ok_or("stored value")?, access(2))?,
                    Op::ArrayLength => {
                        let member = lit(&i.operands[1]).ok_or("array member")?;
                        let (array, off) = e.t.offset(p.place, member)?;
                        let (_, stride) = e.t.element(array, 0)?;
                        let n = e.op(Op::ArrayLength, uint, &[p.units.var]);
                        e.code.last_mut().unwrap().operands.push(Operand::LiteralBit32(0));
                        let n = e.uint_op(Op::IMul, n, p.units.unit);
                        let n = e.op(Op::ISub, uint, &[n, p.at]);
                        let n = e.uint_op(Op::ISub, n, off);
                        e.uint_op(Op::UDiv, n, stride);
                        e.code.last_mut().unwrap().result_id = i.result_id;
                    }
                    o => return Err(format!("{o:?} on a buffer bound off a 4-byte boundary")),
                }
            }
            b.instructions = std::mem::take(&mut e.code);
        }
    }
    m.types_global_values = globals;
    // A half put together from two bytes is a 16-bit integer on the way.
    let short = m.types_global_values.iter().any(|i| i.class.opcode == Op::TypeInt && i.operands[0] == Operand::LiteralBit32(16));
    let int16 = vec![Operand::Capability(Capability::Int16)];
    if short && !m.capabilities.iter().any(|i| i.operands == int16) { m.capabilities.push(Instruction::new(Op::Capability, None, None, int16)); }
    let names_gone = |i: &Instruction| i.operands.first().and_then(id).is_some_and(|n| gone.contains(&n));
    m.annotations.retain(|i| !names_gone(i));
    m.debug_names.retain(|i| !names_gone(i));
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::buffer_addresses::{lower_module, Starts};
    use spirv_tools::{assembler::Assembler, val::{Validator, ValidatorOptions}};

    // o[a[a[gid]]] as words, and one byte written into the words of binding 2 with And and Or
    const WORDS: &str = r#"
OpCapability Shader
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %a %o %w %gid
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %gid BuiltIn GlobalInvocationId
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %a DescriptorSet 0
OpDecorate %a Binding 0
OpDecorate %o DescriptorSet 0
OpDecorate %o Binding 1
OpDecorate %w DescriptorSet 0
OpDecorate %w Binding 2
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%v3 = OpTypeVector %uint 3
%pin = OpTypePointer Input %v3
%gid = OpVariable %pin Input
%zero = OpConstant %uint 0
%one = OpConstant %uint 1
%mask = OpConstant %uint 4294902015
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%a = OpVariable %pb StorageBuffer
%o = OpVariable %pb StorageBuffer
%w = OpVariable %pb StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%g3 = OpLoad %v3 %gid
%g = OpCompositeExtract %uint %g3 0
%p0 = OpAccessChain %pu %a %zero %g
%i = OpLoad %uint %p0
%p1 = OpAccessChain %pu %a %zero %i
%x = OpLoad %uint %p1
%p2 = OpAccessChain %pu %o %zero %x
OpStore %p2 %x
%p3 = OpAccessChain %pu %w %zero %g
%r0 = OpAtomicAnd %uint %p3 %one %zero %mask
%r1 = OpAtomicOr %uint %p3 %one %zero %one
OpReturn
OpFunctionEnd
"#;
    fn lowered(text: &str, unit: u32) -> (Result<Module, String>, Starts) {
        let words = spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).assemble(text, Default::default()).unwrap();
        let (mut m, mut starts) = (rspirv::dr::load_words(words.as_words()).unwrap(), Starts::default());
        let r = lower_module(&mut m, unit, &mut starts);
        (r.map(|_| m), starts)
    }
    fn count(m: &Module, op: Op) -> usize { m.all_inst_iter().filter(|i| i.class.opcode == op).count() }

    #[test] fn word_buffers_ask_for_another_module_at_any_offset_that_is_not_a_multiple_of_4() {
        assert_eq!(lowered(WORDS, 0).1, Starts { by2: 7, by4: 7 });
        // a fragment's buffers are in set 1 and stay descriptors: the module is refused, but its offsets matter all the same
        let (refused, starts) = lowered(&WORDS.replace("DescriptorSet 0", "DescriptorSet 1"), 0);
        assert_eq!((refused.is_err(), starts), (true, Starts { by2: 7, by4: 7 }));
    }
    #[test] fn halves_made_of_bytes_and_a_null_index() {
        use rspirv::binary::Assemble;
        // o[..].member 0 = a[a[gid]] as halves; the struct member and the first index are null constants
        let text = WORDS.replace("OpCapability Shader", "OpCapability Shader\nOpCapability Float16\nOpCapability StorageBuffer16BitAccess")
            .replace("OpDecorate %arr ArrayStride 4", "OpDecorate %arr ArrayStride 4\nOpDecorate %harr ArrayStride 2\nOpDecorate %hblock Block\nOpMemberDecorate %hblock 0 Offset 0\nOpDecorate %h DescriptorSet 0\nOpDecorate %h Binding 3")
            .replace("%zero = OpConstant %uint 0", "%zero = OpConstantNull %uint\n%half = OpTypeFloat 16\n%harr = OpTypeRuntimeArray %half\n%hblock = OpTypeStruct %harr\n%phb = OpTypePointer StorageBuffer %hblock\n%ph = OpTypePointer StorageBuffer %half\n%h = OpVariable %phb StorageBuffer")
            .replace("%w %gid\n", "%w %h %gid\n")
            .replace("OpReturn\n", "%hp = OpAccessChain %ph %h %zero %x\n%hv = OpLoad %half %hp\n%hq = OpAccessChain %ph %h %zero %i\nOpStore %hq %hv\nOpReturn\n");
        for unit in [1, 2] {
            let m = lowered(&text, unit).0.unwrap();
            assert!(m.capabilities.iter().any(|i| i.operands == [Operand::Capability(Capability::Int16)]));
            let mut o = ValidatorOptions::default();
            o.scalar_block_layout = true;
            spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&m.assemble(), Some(o)).unwrap();
        }
    }
    #[test] fn a_copy_out_of_a_buffer_is_a_load_and_a_store() {
        let text = WORDS.replace("%fn = OpTypeFunction %void", "%fn = OpTypeFunction %void\n%pf = OpTypePointer Function %uint")
            .replace("%label = OpLabel", "%label = OpLabel\n%l = OpVariable %pf Function").replace("OpReturn\n", "OpCopyMemory %l %p1\nOpReturn\n");
        assert!(lowered(&text, 0).0.is_err());
        for unit in [1, 2] {
            assert_eq!(count(&lowered(&text, unit).0.unwrap(), Op::CopyMemory), 0);
        }
    }
    #[test] fn a_descriptor_is_read_in_pieces_and_a_word_atomic_is_split() {
        use rspirv::binary::Assemble;
        for (text, unit) in [(WORDS.to_string(), 1), (WORDS.to_string(), 2), (WORDS.replace("DescriptorSet 0", "DescriptorSet 1"), 1)] {
            let (m, _) = lowered(&text, unit);
            let m = m.unwrap();
            let mut o = ValidatorOptions::default();
            o.scalar_block_layout = true;
            spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&m.assemble(), Some(o)).unwrap();
            assert_eq!((count(&m, Op::AtomicAnd), count(&m, Op::AtomicOr)), (2, 2));
            // the pieces of the stored word
            assert_eq!(count(&m, Op::Store), 4 / unit as usize);
        }
    }
    #[test] fn a_pointer_step_on_a_descriptor_counts_in_the_stride_of_its_type() {
        use rspirv::binary::Assemble;
        let text = WORDS.replace("OpCapability Shader", "OpCapability Shader\nOpCapability VariablePointersStorageBuffer").replace("OpDecorate %arr ArrayStride 4", "OpDecorate %arr ArrayStride 4\nOpDecorate %pu ArrayStride 4")
            .replace("OpStore %p2 %x", "%s2 = OpPtrAccessChain %pu %p2 %i\nOpStore %s2 %x");
        for unit in [1, 2] {
            let m = lowered(&text, unit).0.unwrap();
            let mut o = ValidatorOptions::default();
            o.scalar_block_layout = true;
            spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&m.assemble(), Some(o)).unwrap();
            // a[g], a[i], o[x] and the step: each index times 4
            assert_eq!((count(&m, Op::PtrAccessChain), count(&m, Op::IMul)), (0, 4));
        }
    }
    #[test] fn a_module_without_word_atomics_gets_no_64_bit_type() {
        let text = WORDS.replace("%r0 = OpAtomicAnd %uint %p3 %one %zero %mask\n%r1 = OpAtomicOr %uint %p3 %one %zero %one\n", "").replace("%p0 = OpAccessChain %pu %a %zero %g", "%p0 = OpAccessChain %pu %a %zero %one");
        let words = spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).assemble(&text, Default::default()).unwrap();
        let mut m = rspirv::dr::load_words(words.as_words()).unwrap();
        let mut next = m.header.as_ref().unwrap().bound;
        let before = m.types_global_values.len();
        split_word_atomics(&mut m, &mut next);
        assert_eq!(m.types_global_values.len(), before);
    }
}

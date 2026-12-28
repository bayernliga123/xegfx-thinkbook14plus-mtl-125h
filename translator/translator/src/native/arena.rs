//! The last resort for pointers the emitter has no model for: thread variables, threadgroup variables and constant tables
//! become byte ranges of one array of words each, and a pointer to them becomes a number. A thread or threadgroup pointer
//! is an `i32` byte offset, a constant pointer an `i64`: either the device address of a buffer or a table offset under
//! `TABLE`, which no device address has. Choices, slots, nulls and differences are then plain integers. Device pointers
//! stay pointers and only cross thread memory as their 64-bit address.
//!
//! A variable that some instruction needs as a real variable (an out argument of a library function) keeps its
//! declaration, as long as its address never meets another one.

use super::air_text::call_arguments;
use super::byte_locals::names;
use super::inline::{block_label_id, relabel_phi_preds};
use super::ir::{LlType, LlValue, TypedValue};
use super::lex::{instruction_without_attachments, split_top_level, strip_comment};
use super::parse::{parse_call, parse_function_header, parse_gep, parse_global, parse_load, parse_memory_alignment, parse_phi, parse_type, parse_typed_value};
use crate::fxhash::{HashMap, HashSet};
use crate::layout::{self, AirDataLayout};
use std::collections::BTreeSet;

const PREFIX: &str = "nvmtl.arena.";
/// The high word of a pointer into the constant tables: not the start of any canonical 64-bit address.
const TABLE: u64 = 0x7fff_0000;
/// Threadgroup arguments are told apart from the array by the top byte of the offset.
const ARGUMENT_SHIFT: u32 = 24;
/// Bytes at the start of an array that belong to no variable, so that no pointer is null.
const RESERVED: u64 = 16;
const MAX_THREAD: u64 = 256 << 10;
const MAX_THREADGROUP: u64 = 32 << 10;
const MAX_TABLES: u64 = 1 << 20;
/// Members or words one instruction may expand to.
const MAX_PARTS: u64 = 1024;

/// What a pointer may point into.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
enum Root {
    Var(usize),
    /// A threadgroup argument of the entry point.
    Argument(usize),
    /// A device or constant buffer.
    Buffer,
    /// Loaded from this variable: if it turns out to be a texture or sampler, the variable has to stay.
    Slot(usize),
    Other,
}
type Roots = BTreeSet<Root>;

struct Var {
    name: String,
    space: u32,
    size: u64,
    align: u64,
    at: u64,
    init: Option<TypedValue>,
    /// Why the variable keeps its declaration.
    kept: Option<String>,
}

/// An instruction that cannot be written; `vars` are the variables that would have to stay for it.
struct Refusal {
    why: String,
    vars: Vec<usize>,
}

impl From<String> for Refusal {
    fn from(why: String) -> Self {
        Refusal { why, vars: vec![] }
    }
}

impl From<&str> for Refusal {
    fn from(why: &str) -> Self {
        why.to_string().into()
    }
}

type Res<T> = Result<T, Refusal>;

fn refuse<T>(why: impl Into<String>) -> Res<T> {
    Err(why.into().into())
}

/// Memory an access goes to once its region is known.
#[derive(Clone)]
enum Place {
    /// The word array of a space and a byte offset into it.
    Words(u32, String),
    /// `ptr addrspace(n) %p`.
    Pointer(String),
}

struct Leaf {
    at: u64,
    ty: LlType,
    path: Vec<u32>,
    lane: Option<u32>,
}

fn space_name(space: u32) -> &'static str {
    match space {
        0 => "ptr",
        1 => "ptr addrspace(1)",
        2 => "ptr addrspace(2)",
        _ => "ptr addrspace(3)",
    }
}

fn number(value: &LlValue) -> Option<u64> {
    match value {
        LlValue::Int(n) => Some(*n),
        LlValue::SignedInt(n) => Some(*n as u64),
        LlValue::Bool(b) => Some(u64::from(*b)),
        LlValue::Zero | LlValue::Undef => Some(0),
        _ => None,
    }
}

fn mask(bits: u32) -> u64 {
    u64::MAX >> (64 - bits)
}

fn scalar_name(ty: &LlType) -> Option<String> {
    Some(match ty {
        LlType::Bool | LlType::Int(1) => "i1".into(),
        LlType::Int(bits @ (8 | 16 | 32 | 64)) => format!("i{bits}"),
        LlType::Half => "half".into(),
        LlType::BFloat => "bfloat".into(),
        LlType::Float => "float".into(),
        _ => return None,
    })
}

/// `%r = rhs`, or no result.
fn parts(line: &str) -> (&str, &str) {
    let code = instruction_without_attachments(line).trim();
    match code.split_once(" = ") {
        Some((name, rhs)) if name.starts_with('%') => (name, rhs),
        _ => ("", code),
    }
}

struct Types {
    named: HashMap<String, LlType>,
    layout: Option<AirDataLayout>,
}

impl Types {
    fn resolve<'a>(&'a self, mut ty: &'a LlType) -> Result<&'a LlType, String> {
        for _ in 0..=self.named.len() {
            let LlType::Named(name) = ty else { return Ok(ty) };
            ty = self.named.get(name).ok_or_else(|| format!("unknown type {name}"))?;
        }
        Err("cyclic type".into())
    }

    fn size_align(&self, ty: &LlType) -> Result<(u64, u64), String> {
        let (size, align) = layout::type_size_align_in(ty, &self.named, self.layout.as_ref(), 0)
            .ok_or_else(|| format!("no layout for {ty:?}"))?;
        Ok((size.next_multiple_of(align), align))
    }

    fn offsets(&self, ty: &LlType, fields: &[LlType]) -> Result<Vec<u64>, String> {
        let packed = matches!(ty, LlType::PackedStruct(_));
        Ok(layout::struct_layout_in(fields, packed, &self.named, self.layout.as_ref(), 0).ok_or("no layout for a struct")?.0)
    }

    /// Bytes a scalar takes in memory.
    fn scalar(&self, ty: &LlType) -> Result<u64, String> {
        match ty {
            LlType::Bool => Ok(1),
            // Bit fields: the bytes that are read and written, without the padding.
            LlType::Int(bits @ (24 | 40 | 48 | 56)) => Ok(u64::from(*bits) / 8),
            LlType::Int(1 | 8 | 16 | 32 | 64) | LlType::Half | LlType::BFloat | LlType::Float | LlType::Ptr(0..=3) => {
                Ok(self.size_align(ty)?.0)
            }
            _ => Err(format!("an access of type {ty:?}")),
        }
    }

    fn leaves(&self, ty: &LlType, at: u64, path: &mut Vec<u32>, out: &mut Vec<Leaf>) -> Result<(), String> {
        let ty = self.resolve(ty)?;
        match ty {
            LlType::Vector(elem, lanes) => {
                if matches!(**elem, LlType::Bool | LlType::Int(1) | LlType::Ptr(_)) {
                    return Err(format!("an access of type {ty:?}"));
                }
                let size = self.scalar(elem)?;
                for lane in 0..*lanes {
                    out.push(Leaf { at: at + u64::from(lane) * size, ty: (**elem).clone(), path: path.clone(), lane: Some(lane) });
                }
            }
            LlType::Array(elem, len) => {
                let stride = self.size_align(elem)?.0;
                if u64::from(*len) > MAX_PARTS {
                    return Err("an access of a large array".into());
                }
                for i in 0..*len {
                    path.push(i);
                    self.leaves(elem, at + u64::from(i) * stride, path, out)?;
                    path.pop();
                }
            }
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                for (i, (field, offset)) in fields.iter().zip(self.offsets(ty, fields)?).enumerate() {
                    path.push(i as u32);
                    self.leaves(field, at + offset, path, out)?;
                    path.pop();
                }
            }
            _ => {
                self.scalar(ty)?;
                out.push(Leaf { at, ty: ty.clone(), path: path.clone(), lane: None });
            }
        }
        if out.len() as u64 > MAX_PARTS {
            return Err("an access of a large object".into());
        }
        Ok(())
    }

    /// The byte offset and the strides of an address computation.
    fn steps<'a>(&self, source: &LlType, indices: &'a [TypedValue]) -> Result<(u64, Vec<(&'a str, u32, u64)>), String> {
        let (mut fixed, mut terms, mut ty) = (0u64, Vec::new(), source);
        for (i, index) in indices.iter().enumerate() {
            if i != 0 {
                let actual = self.resolve(ty)?;
                match actual {
                    LlType::Array(elem, _) => ty = elem,
                    LlType::Vector(elem, _) => {
                        // The lanes of a vector have no padding between them.
                        self.scalar(elem)?;
                        ty = elem;
                    }
                    LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                        let member = number(&index.value).ok_or("a chosen struct member")? as usize;
                        fixed = fixed.wrapping_add(*self.offsets(actual, fields)?.get(member).ok_or("no such struct member")?);
                        ty = &fields[member];
                        continue;
                    }
                    _ => return Err("an index into a scalar".into()),
                }
            }
            let stride = self.size_align(ty)?.0;
            let LlType::Int(bits @ (8 | 16 | 32 | 64)) = index.ty else { return Err("an index that is no integer".into()) };
            match &index.value {
                LlValue::Local(name) => terms.push((name.as_str(), bits, stride)),
                value => {
                    let n = number(value).ok_or("an index expression")?;
                    let n = ((n << (64 - bits)) as i64 >> (64 - bits)) as u64;
                    fixed = fixed.wrapping_add(n.wrapping_mul(stride));
                }
            }
        }
        Ok((fixed, terms))
    }
}

struct Module<'a> {
    types: Types,
    vars: Vec<Var>,
    index: HashMap<String, usize>,
    /// Threadgroup arguments of the entry point.
    arguments: Vec<String>,
    body: Vec<&'a str>,
}

/// What every pointer of the function may point into, and which of them have a fixed address.
#[derive(Default)]
struct Flow {
    roots: HashMap<String, Roots>,
    fixed: HashMap<String, u64>,
    /// Pointers that memory holds, per space.
    memory: [Roots; 4],
    /// Threadgroup arguments that are numbers.
    arguments: BTreeSet<usize>,
}

impl Module<'_> {
    fn is_kept(&self, root: &Root) -> bool {
        matches!(root, Root::Var(v) if self.vars[*v].kept.is_some())
    }

    /// Whether pointers with these roots are numbers.
    fn numeric(&self, flow: &Flow, space: u32, roots: &Roots) -> bool {
        let any = |f: &dyn Fn(&Root) -> bool| roots.iter().any(f);
        let var = |r: &Root| matches!(r, Root::Var(_)) && !self.is_kept(r);
        match space {
            0 => roots.is_empty() || any(&var),
            2 => any(&var),
            3 => roots.is_empty() || any(&var) || any(&|r| matches!(r, Root::Argument(k) if flow.arguments.contains(k))),
            _ => false,
        }
    }

    fn base(&self, var: usize) -> u64 {
        let var = &self.vars[var];
        if var.space == 2 { TABLE << 32 | var.at } else { var.at }
    }

    /// The roots of a pointer operand, its fixed byte address if it has one.
    fn source(&self, flow: &Flow, space: u32, value: &LlValue) -> (Roots, Option<u64>) {
        let one = |root| Roots::from([root]);
        match value {
            LlValue::Zero | LlValue::Undef => (Roots::new(), Some(0)),
            LlValue::Local(name) | LlValue::Global(name) => {
                if let Some(&var) = self.index.get(name) {
                    (one(Root::Var(var)), Some(self.base(var)))
                } else if let Some(k) = self.arguments.iter().position(|a| a == name) {
                    (one(Root::Argument(k)), Some((k as u64 + 1) << ARGUMENT_SHIFT))
                } else if let Some(roots) = flow.roots.get(name) {
                    (roots.clone(), flow.fixed.get(name).copied())
                } else if name.starts_with('@') || !matches!(space, 1 | 2) {
                    (one(Root::Other), None)
                } else {
                    (one(Root::Buffer), None)
                }
            }
            LlValue::Gep(gep) => {
                let (roots, base) = self.source(flow, space, &gep.base.value);
                let fixed = self.types.steps(&gep.source_ty, &gep.indices).ok().filter(|(_, terms)| terms.is_empty());
                (roots, base.zip(fixed).map(|(base, (offset, _))| base.wrapping_add(offset)))
            }
            _ => (one(Root::Other), None),
        }
    }

    fn flow(&self) -> Res<Flow> {
        let mut flow = Flow::default();
        for var in self.vars.iter().filter(|v| v.space == 2 && v.kept.is_none()) {
            if let Some(init) = &var.init {
                self.table_pointers(init, &mut flow.memory[2]);
            }
        }
        // A pointer used before its definition has no roots yet; one that is not defined here comes from a buffer.
        for line in &self.body {
            let (result, rhs) = parts(line);
            let (word, rest) = rhs.split_once(' ').unwrap_or((rhs, ""));
            let rest = rest.strip_prefix("volatile ").unwrap_or(rest);
            let pointer = match word {
                "getelementptr" => true,
                "select" => split_top_level(rest, ',').get(1).is_some_and(|arm| arm.trim().starts_with("ptr")),
                "inttoptr" => rest.contains(" to ptr"),
                "bitcast" | "freeze" | "phi" | "load" => rest.starts_with("ptr"),
                _ => false,
            };
            if pointer {
                flow.roots.insert(result.into(), Roots::new());
            }
        }
        loop {
            let before = (flow.memory.clone(), flow.arguments.len());
            let mut changed = false;
            for line in &self.body {
                changed |= self.flow_line(&mut flow, line)?;
            }
            let mut mixed = |roots: &Roots| {
                if roots.len() > 1 {
                    flow.arguments.extend(roots.iter().filter_map(|r| match r { Root::Argument(k) => Some(*k), _ => None }));
                }
            };
            flow.roots.values().for_each(&mut mixed);
            let held: Vec<usize> = flow.memory[3].iter().filter_map(|r| match r { Root::Argument(k) => Some(*k), _ => None }).collect();
            flow.arguments.extend(held);
            if !changed && before == (flow.memory.clone(), flow.arguments.len()) {
                return Ok(flow);
            }
        }
    }

    fn table_pointers(&self, value: &TypedValue, out: &mut Roots) {
        match &value.value {
            LlValue::Struct(items) | LlValue::Array(items) | LlValue::Vector(items) => {
                items.iter().for_each(|item| self.table_pointers(item, out));
            }
            LlValue::Global(_) | LlValue::Gep(_) => out.extend(self.source(&Flow::default(), 2, &value.value).0),
            _ => {}
        }
    }

    fn flow_line(&self, flow: &mut Flow, line: &str) -> Res<bool> {
        let (result, rhs) = parts(line);
        if !line.contains("ptr") && !line.contains("i64") {
            return Ok(false);
        }
        for (_, value, _) in constant_addresses(rhs) {
            if self.keep(flow, &value) {
                return Ok(true);
            }
        }
        let word = rhs.split(' ').next().unwrap_or("");
        let (mut roots, mut fixed) = (Roots::new(), None);
        let space = match word {
            "getelementptr" => {
                let gep = parse_gep(&rhs[word.len()..])?;
                let LlType::Ptr(space) = gep.base.ty else { return Ok(false) };
                (roots, fixed) = self.source(flow, space, &LlValue::Gep(Box::new(gep)));
                space
            }
            "bitcast" | "freeze" => {
                let from = rhs[word.len()..].rsplit_once(" to ").map_or(&rhs[word.len()..], |(from, _)| from);
                if !from.trim_start().starts_with("ptr") {
                    return Ok(false);
                }
                let from = parse_typed_value(from)?;
                let LlType::Ptr(space) = from.ty else { return Ok(false) };
                (roots, fixed) = self.source(flow, space, &from.value);
                space
            }
            "select" => {
                let arms: Vec<_> = split_top_level(&rhs[word.len()..], ',');
                if arms.len() < 3 || !arms[1].trim().starts_with("ptr") {
                    return Ok(false);
                }
                let mut space = 0;
                for arm in &arms[1..3] {
                    let arm = parse_typed_value(arm)?;
                    let LlType::Ptr(s) = arm.ty else { return Ok(false) };
                    space = s;
                    roots.extend(self.source(flow, s, &arm.value).0);
                }
                space
            }
            "phi" if rhs.starts_with("phi ptr") => {
                let (ty, incoming) = parse_phi(&rhs[4..])?;
                let LlType::Ptr(space) = ty else { return Ok(false) };
                for (value, _) in incoming {
                    roots.extend(self.source(flow, space, &value).0);
                }
                space
            }
            "load" => {
                let text = rhs[word.len()..].trim_start();
                let load = parse_load(text.strip_prefix("volatile ").unwrap_or(text))?;
                let (LlType::Ptr(space), LlType::Ptr(from)) = (load.result_ty, load.ptr.ty) else { return Ok(false) };
                let from_roots = self.source(flow, from, &load.ptr.value).0;
                if self.numeric(flow, from, &from_roots) {
                    if let Some(memory) = flow.memory.get(space as usize) {
                        roots.extend(memory);
                    }
                    if matches!(space, 1 | 2) {
                        roots.extend(from_roots.iter().filter_map(|r| match r { Root::Var(v) => Some(Root::Slot(*v)), _ => None }));
                        if roots.iter().all(|r| matches!(r, Root::Slot(_))) {
                            roots.insert(Root::Buffer);
                        }
                    }
                } else {
                    roots.insert(if matches!(space, 1 | 2) { Root::Buffer } else { Root::Other });
                }
                space
            }
            "inttoptr" => {
                let Some(LlType::Ptr(space)) = rhs.rsplit_once(" to ").and_then(|(_, ty)| parse_type(ty).ok()) else { return Ok(false) };
                match space {
                    0 | 3 => {
                        roots.extend(self.vars.iter().enumerate().filter(|(_, v)| v.space == space && v.kept.is_none()).map(|(i, _)| Root::Var(i)));
                        roots.extend(&flow.memory[space as usize]);
                    }
                    2 => {
                        roots.extend(&flow.memory[2]);
                        roots.insert(Root::Buffer);
                    }
                    _ => {
                        roots.insert(Root::Buffer);
                    }
                }
                space
            }
            "ptrtoint" => {
                let from = parse_typed_value(rhs[word.len()..].rsplit_once(" to ").ok_or_else(|| "ptrtoint without a type".to_string())?.0)?;
                return Ok(self.keep(flow, &from));
            }
            "store" => {
                let text = rhs[word.len()..].trim_start();
                let operands = split_top_level(text.strip_prefix("volatile ").unwrap_or(text), ',');
                if operands.len() < 2 {
                    return refuse(format!("cannot read `{rhs}`"));
                }
                let to = parse_typed_value(operands[1])?;
                let LlType::Ptr(space) = to.ty else { return Ok(false) };
                if !self.numeric(flow, space, &self.source(flow, space, &to.value).0) {
                    return Ok(false);
                }
                if operands[0].starts_with("ptr") {
                    return Ok(self.keep(flow, &parse_typed_value(operands[0])?));
                }
                // The words of a buffer's address, copied as an integer.
                return Ok(operands[0].contains("i64") && flow.memory[2].insert(Root::Buffer));
            }
            _ if rhs.contains("@llvm.mem") => {
                let call = parse_call(rhs)?;
                let [to, from, ..] = &call.args[..] else { return Ok(false) };
                let (LlType::Ptr(to_space), LlType::Ptr(space @ (1 | 2))) = (&to.ty, &from.ty) else { return Ok(false) };
                let numbers = |flow: &Flow, space: u32, value| self.numeric(flow, space, &self.source(flow, space, value).0);
                return Ok(numbers(flow, *to_space, &to.value) && !numbers(flow, *space, &from.value) && flow.memory[2].insert(Root::Buffer));
            }
            _ => return Ok(false),
        };
        if result.is_empty() || space > 3 {
            return Ok(false);
        }
        let newly_fixed = fixed.is_some_and(|fixed| flow.fixed.insert(result.into(), fixed).is_none());
        let known = flow.roots.entry(result.into()).or_default();
        let count = known.len();
        known.extend(roots);
        Ok(known.len() != count || newly_fixed)
    }

    /// The address leaves the SSA values.
    fn keep(&self, flow: &mut Flow, value: &TypedValue) -> bool {
        let LlType::Ptr(space @ 0..=3) = value.ty else { return false };
        let roots = self.source(flow, space, &value.value).0;
        let memory = &mut flow.memory[space as usize];
        let count = memory.len();
        memory.extend(roots.into_iter().filter(|r| !matches!(r, Root::Slot(_))));
        memory.len() != count
    }
}

struct Writer<'a> {
    m: &'a Module<'a>,
    flow: Flow,
    out: Vec<String>,
    next: usize,
    /// The label of the block being written.
    block: String,
    words: [u64; 4],
    /// Reserved words the threadgroup array has no room for.
    missing: u64,
    /// A buffer pointer became a number or came from one.
    addresses: bool,
    atomics: bool,
}

impl<'a> Writer<'a> {
    fn def(&mut self, rhs: impl std::fmt::Display) -> String {
        let name = format!("%{PREFIX}{}", self.next);
        self.next += 1;
        self.out.push(format!("  {name} = {rhs}"));
        name
    }

    /// Gives the value the name the module knows it by.
    fn finish(&mut self, result: &str, value: &str, ty: &str) {
        if value.starts_with(&format!("%{PREFIX}")) {
            if let Some(last) = self.out.last_mut() {
                if let Some(rhs) = last.strip_prefix(&format!("  {value} = ")) {
                    *last = format!("  {result} = {rhs}");
                    return;
                }
            }
        }
        self.out.push(match ty {
            "i32" | "i64" => format!("  {result} = add {ty} {value}, 0"),
            _ => format!("  {result} = bitcast {ty} {value} to {ty}"),
        });
    }

    fn bin(&mut self, op: &str, bits: u32, a: &str, b: &str) -> String {
        if let (Ok(x), Ok(y)) = (a.parse::<u64>(), b.parse::<u64>()) {
            let v = match op {
                "add" => x.wrapping_add(y),
                "mul" => x.wrapping_mul(y),
                "and" => x & y,
                "or" => x | y,
                "xor" => x ^ y,
                "shl" => x << y,
                "lshr" => x >> y,
                _ => unreachable!("{op}"),
            };
            return (v & mask(bits)).to_string();
        }
        match (op, a, b) {
            ("add" | "or" | "shl" | "lshr", a, "0") | ("add" | "or", "0", a) | ("mul", a, "1") => return a.into(),
            ("mul" | "and", "0", _) | ("mul" | "and", _, "0") | ("shl" | "lshr", "0", _) => return "0".into(),
            _ => {}
        }
        self.def(format_args!("{op} i{bits} {a}, {b}"))
    }

    /// An integer of another width; the sign is lost.
    fn resize(&mut self, a: &str, from: u32, to: u32) -> String {
        if from == to {
            return a.into();
        }
        let literal = a.parse::<i64>().map(|n| n as u64).or_else(|_| a.parse::<u64>());
        if let Ok(n) = literal {
            return (n & mask(from.min(to))).to_string();
        }
        let op = if from < to { "zext" } else { "trunc" };
        self.def(format_args!("{op} i{from} {a} to i{to}"))
    }

    fn join(&mut self, low: &str, high: &str) -> String {
        let low = self.resize(low, 32, 64);
        let high = self.resize(high, 32, 64);
        let high = self.bin("shl", 64, &high, "32");
        self.bin("or", 64, &low, &high)
    }

    fn bits(space: u32) -> u32 {
        if space == 2 { 64 } else { 32 }
    }

    /// A pointer operand as a number.
    fn address(&mut self, value: &TypedValue) -> Res<String> {
        let LlType::Ptr(space) = value.ty else { return refuse("an address that is no pointer") };
        let (roots, fixed) = self.m.source(&self.flow, space, &value.value);
        if roots.is_empty() {
            return match (&value.value, fixed) {
                (_, Some(fixed)) => Ok((fixed & mask(Self::bits(space))).to_string()),
                (LlValue::Local(name), None) if matches!(space, 0 | 3) => Ok(name.clone()),
                _ => refuse("a constant pointer that points to nothing"),
            };
        }
        if self.m.numeric(&self.flow, space, &roots) {
            self.check(space, &roots)?;
            if let Some(fixed) = fixed {
                return Ok((fixed & mask(Self::bits(space))).to_string());
            }
            return match &value.value {
                LlValue::Local(name) => Ok(name.clone()),
                LlValue::Gep(gep) => self.step(&gep.base, &gep.source_ty, &gep.indices),
                _ => refuse("an address expression"),
            };
        }
        if !matches!(space, 1 | 2) || roots.contains(&Root::Other) || roots.iter().any(|r| self.m.is_kept(r)) {
            return refuse(self.meets(&roots));
        }
        self.addresses = true;
        match &value.value {
            LlValue::Local(name) => Ok(self.def(format_args!("ptrtoint {} {name} to i64", space_name(space)))),
            _ => refuse("an address expression"),
        }
    }

    fn meets(&self, roots: &Roots) -> String {
        let kept = roots.iter().find_map(|r| match r {
            Root::Var(v) => self.m.vars[*v].kept.as_ref().map(|why| format!("{} ({why})", self.m.vars[*v].name)),
            _ => None,
        });
        format!("the address of {} is used as a number", kept.as_deref().unwrap_or("an object outside of this function's memory"))
    }

    /// A pointer that is a number may not also point to memory without one.
    fn check(&self, space: u32, roots: &Roots) -> Res<()> {
        let bad = roots.iter().any(|r| self.m.is_kept(r) || matches!(r, Root::Other)) || space != 2 && roots.contains(&Root::Buffer);
        if bad { refuse(self.meets(roots)) } else { Ok(()) }
    }

    fn step(&mut self, base: &TypedValue, source: &LlType, indices: &[TypedValue]) -> Res<String> {
        let LlType::Ptr(space) = base.ty else { return refuse("an address that is no pointer") };
        let bits = Self::bits(space);
        let mut at = self.address(base)?;
        let (fixed, terms) = self.m.types.steps(source, indices)?;
        for (name, width, stride) in terms {
            let index = match width.cmp(&bits) {
                std::cmp::Ordering::Equal => name.to_string(),
                std::cmp::Ordering::Less => self.def(format_args!("sext i{width} {name} to i{bits}")),
                std::cmp::Ordering::Greater => self.def(format_args!("trunc i{width} {name} to i{bits}")),
            };
            let bytes = self.bin("mul", bits, &index, &(stride & mask(bits)).to_string());
            at = self.bin("add", bits, &at, &bytes);
        }
        Ok(self.bin("add", bits, &at, &(fixed & mask(bits)).to_string()))
    }

    fn label(&mut self) -> String {
        self.next += 1;
        format!("{PREFIX}b{}", self.next - 1)
    }

    fn open(&mut self, label: &str) {
        self.out.push(format!("{label}:"));
        self.block = label.into();
    }

    /// Runs `body` for the memory the pointer is in: once if that is known, else behind a test of the address for each
    /// place it can be. Gives the value of each and the block it comes from.
    fn each_place(
        &mut self, space: u32, pointer: &TypedValue, body: &mut dyn FnMut(&mut Self, Place) -> Res<String>,
    ) -> Res<Vec<(String, String)>> {
        let roots = self.m.source(&self.flow, space, &pointer.value).0;
        if !self.m.numeric(&self.flow, space, &roots) {
            let LlValue::Local(name) = &pointer.value else { return refuse("an address expression into a buffer") };
            let value = body(self, Place::Pointer(format!("{} {name}", space_name(space))))?;
            return Ok(vec![(value, self.block.clone())]);
        }
        let at = self.address(pointer)?;
        let arguments: Vec<usize> = roots.iter().filter_map(|r| match r { Root::Argument(k) => Some(*k), _ => None }).collect();
        let own = roots.iter().any(|r| matches!(r, Root::Var(_))) || arguments.is_empty();
        let buffer = roots.contains(&Root::Buffer);
        let count = usize::from(own) + arguments.len() + usize::from(buffer);
        let join = self.label();
        let mut done = Vec::new();
        for i in 0..count {
            let argument = (i >= usize::from(own)).then(|| arguments.get(i - usize::from(own))).flatten();
            let mut next = None;
            if i + 1 < count {
                let (shift, tag) = match argument {
                    Some(k) => (ARGUMENT_SHIFT, *k as u64 + 1),
                    None if space == 2 => (32, TABLE),
                    None => (ARGUMENT_SHIFT, 0),
                };
                let bits = Self::bits(space);
                let high = self.bin("lshr", bits, &at, &shift.to_string());
                let high = self.resize(&high, bits, 32);
                let test = self.def(format_args!("icmp eq i32 {high}, {tag}"));
                let (here, other) = (self.label(), self.label());
                self.out.push(format!("  br i1 {test}, label %{here}, label %{other}"));
                self.open(&here);
                next = Some(other);
            }
            let place = match argument {
                Some(k) => {
                    let offset = self.bin("and", 32, &at, &mask(ARGUMENT_SHIFT).to_string());
                    let name = &self.m.arguments[*k];
                    let p = self.def(format_args!("getelementptr i8, ptr addrspace(3) {name}, i32 {offset}"));
                    Place::Pointer(format!("ptr addrspace(3) {p}"))
                }
                None if i == 0 && own => {
                    let offset = self.resize(&at, Self::bits(space), 32);
                    Place::Words(space, offset)
                }
                None => {
                    self.addresses = true;
                    let p = self.def(format_args!("inttoptr i64 {at} to ptr addrspace(2)"));
                    Place::Pointer(format!("ptr addrspace(2) {p}"))
                }
            };
            let value = body(self, place)?;
            done.push((value, self.block.clone()));
            if count > 1 {
                self.out.push(format!("  br label %{join}"));
            }
            if let Some(next) = next {
                self.open(&next);
            }
        }
        if count > 1 {
            self.open(&join);
        }
        Ok(done)
    }

    /// Only a null pointer is a number without a variable to point to. Code that would follow it never runs.
    fn nowhere(&self, place: &Place) -> bool {
        matches!(place, Place::Words(space, _) if self.words[*space as usize] == 0)
    }

    fn word(&mut self, space: u32, at: &str) -> String {
        let mut index = self.bin("lshr", 32, at, "2");
        if space == 3 && self.missing != 0 {
            index = self.bin("add", 32, &index, &(self.missing.wrapping_neg() & mask(32)).to_string());
        }
        let (array, words) = (Self::array(space), self.words[space as usize]);
        self.def(format_args!("getelementptr inbounds [{words} x i32], {} {array}, i64 0, i32 {index}", space_name(space)))
    }

    fn array(space: u32) -> String {
        match space {
            0 => format!("%{PREFIX}thread"),
            2 => format!("@{PREFIX}tables"),
            _ => format!("@{PREFIX}group"),
        }
    }

    /// `unit` bytes (1, 2 or 4) at a multiple of `unit`, as an i32 without other bits.
    fn read(&mut self, place: &Place, offset: u64, unit: u64, volatile: &str) -> String {
        if self.nowhere(place) {
            return "0".into();
        }
        match place {
            Place::Pointer(p) => {
                let at = self.def(format_args!("getelementptr i8, {p}, i64 {offset}"));
                let ptr = p.rsplit_once(' ').unwrap().0;
                let value = self.def(format_args!("load {volatile}i{}, {ptr} {at}, align {unit}", unit * 8));
                self.resize(&value, unit as u32 * 8, 32)
            }
            Place::Words(space, at) => {
                let at = self.bin("add", 32, at, &offset.to_string());
                let p = self.word(*space, &at);
                let value = self.def(format_args!("load {volatile}i32, {} {p}, align 4", space_name(*space)));
                if unit == 4 {
                    return value;
                }
                let shift = self.shift(&at, unit);
                let value = self.bin("lshr", 32, &value, &shift);
                self.bin("and", 32, &value, &mask(unit as u32 * 8).to_string())
            }
        }
    }

    /// The bit position of a narrow unit in its word.
    fn shift(&mut self, at: &str, unit: u64) -> String {
        let byte = self.bin("and", 32, at, &(4 - unit).to_string());
        self.bin("shl", 32, &byte, "3")
    }

    /// Writes the bytes of `mask` in the unit at `offset`. The other bytes of a threadgroup word may be written by other
    /// threads at the same time.
    fn write(&mut self, place: &Place, offset: u64, unit: u64, bytes: u64, value: &str, volatile: &str) -> Res<()> {
        if self.nowhere(place) {
            return Ok(());
        }
        let all = mask(unit as u32 * 8);
        match place {
            Place::Pointer(p) => {
                let ptr = p.rsplit_once(' ').unwrap().0;
                if bytes == all {
                    let at = self.def(format_args!("getelementptr i8, {p}, i64 {offset}"));
                    let value = self.resize(value, 32, unit as u32 * 8);
                    self.out.push(format!("  store {volatile}i{} {value}, {ptr} {at}, align {unit}", unit * 8));
                    return Ok(());
                }
                for byte in (0..unit).filter(|b| bytes >> (b * 8) & 0xff != 0) {
                    let at = self.def(format_args!("getelementptr i8, {p}, i64 {}", offset + byte));
                    let value = self.bin("lshr", 32, value, &(byte * 8).to_string());
                    let value = self.resize(&value, 32, 8);
                    self.out.push(format!("  store {volatile}i8 {value}, {ptr} {at}, align 1"));
                }
            }
            Place::Words(2, _) => return refuse("a store into a constant table"),
            Place::Words(space, at) => {
                let at = self.bin("add", 32, at, &offset.to_string());
                let p = self.word(*space, &at);
                let ptr = space_name(*space);
                if unit == 4 && bytes == all {
                    self.out.push(format!("  store {volatile}i32 {value}, {ptr} {p}, align 4"));
                    return Ok(());
                }
                let shift = if unit == 4 { "0".into() } else { self.shift(&at, unit) };
                let value = self.bin("shl", 32, value, &shift);
                let covered = self.bin("shl", 32, &bytes.to_string(), &shift);
                let others = self.bin("xor", 32, &covered, &mask(32).to_string());
                if *space == 3 {
                    self.atomics = true;
                    // Bits that are set already stay set: a second thread that stores the same value shows no other one.
                    let kept = self.bin("or", 32, &others, &value);
                    for (op, value) in [("and", &kept), ("or", &value)] {
                        self.def(format_args!("call i32 @air.atomic.local.{op}.u.i32(ptr addrspace(3) {p}, i32 {value}, i32 0, i32 1, i1 true)"));
                    }
                } else {
                    let old = self.def(format_args!("load {volatile}i32, {ptr} {p}, align 4"));
                    let old = self.bin("and", 32, &old, &others);
                    let new = self.bin("or", 32, &old, &value);
                    self.out.push(format!("  store {volatile}i32 {new}, {ptr} {p}, align 4"));
                }
            }
        }
        Ok(())
    }

    /// The members of a type and the unit all of them can be moved in.
    fn layout(&self, ty: &LlType, align: Option<u64>) -> Res<(Vec<Leaf>, u64)> {
        let mut leaves = Vec::new();
        self.m.types.leaves(ty, 0, &mut Vec::new(), &mut leaves)?;
        // Apple's compiler states the alignment of a whole packed vector for a store to a chosen lane of it, so nothing
        // above the alignment of the type itself is believed.
        let natural = self.m.types.size_align(ty)?.1;
        let mut unit = align.map_or(natural, |align| align.min(natural)).min(4);
        for leaf in &leaves {
            if leaf.at % self.m.types.scalar(&leaf.ty)?.next_power_of_two().min(4) != 0 {
                unit = unit.min(1 << leaf.at.trailing_zeros());
            }
        }
        Ok((leaves, unit))
    }

    /// The type a loaded value has in the new text.
    fn value_type(&self, ty: &LlType, text: &str, numeric: bool) -> String {
        match ty {
            LlType::Ptr(space) if numeric => format!("i{}", Self::bits(*space)),
            _ => text.into(),
        }
    }

    fn load(&mut self, place: &Place, ty: &LlType, text: &str, align: Option<u64>, numeric: bool, volatile: &str) -> Res<String> {
        if let Place::Pointer(p) = place {
            let (ptr, name) = p.rsplit_once(' ').unwrap();
            let text = match ty {
                LlType::Ptr(2) if numeric => "i64",
                LlType::Ptr(0 | 3) => return refuse("a thread or threadgroup pointer read from a buffer"),
                _ => text,
            };
            let align = align.map_or(String::new(), |a| format!(", align {a}"));
            return Ok(self.def(format_args!("load {volatile}{text}, {ptr} {name}{align}")));
        }
        let (leaves, unit) = self.layout(ty, align)?;
        let mut units: HashMap<u64, String> = HashMap::default();
        let mut object = "undef".to_string();
        let mut vectors: Vec<(Vec<u32>, String, String)> = Vec::new();
        for leaf in &leaves {
            let size = self.m.types.scalar(&leaf.ty)?;
            let mut halves = Vec::new();
            for at in (leaf.at..leaf.at + size).step_by(4) {
                let mut word = "0".to_string();
                let bytes = (leaf.at + size - at).min(4);
                for piece in (at / unit..(at + bytes).div_ceil(unit)).map(|k| k * unit) {
                    let part = match units.get(&piece) {
                        Some(part) => part.clone(),
                        None => {
                            let part = self.read(place, piece, unit, volatile);
                            units.insert(piece, part.clone());
                            part
                        }
                    };
                    word = if piece <= at {
                        self.bin("lshr", 32, &part, &((at - piece) * 8).to_string())
                    } else {
                        let part = self.bin("shl", 32, &part, &((piece - at) * 8).to_string());
                        self.bin("or", 32, &word, &part)
                    };
                }
                halves.push(word);
            }
            let bits = size as u32 * 8;
            let value = match &leaf.ty {
                LlType::Bool | LlType::Int(1) => {
                    let bit = self.bin("and", 32, &halves[0], "1");
                    self.def(format_args!("icmp ne i32 {bit}, 0"))
                }
                LlType::Int(33..) => {
                    let whole = self.join(&halves[0], &halves[1]);
                    self.resize(&whole, 64, bits)
                }
                LlType::Int(_) => self.resize(&halves[0], 32, bits),
                LlType::Ptr(_) if leaf.lane.is_some() || !leaf.path.is_empty() => return refuse("a pointer loaded as part of an object"),
                LlType::Ptr(0 | 3) => halves[0].clone(),
                LlType::Ptr(space) => {
                    let whole = self.join(&halves[0], &halves[1]);
                    if numeric {
                        whole
                    } else {
                        self.addresses = true;
                        self.def(format_args!("inttoptr i64 {whole} to {}", space_name(*space)))
                    }
                }
                float => {
                    let whole = self.resize(&halves[0], 32, bits);
                    self.def(format_args!("bitcast i{bits} {whole} to {}", scalar_name(float).ok_or("a float type")?))
                }
            };
            if leaves.len() == 1 && leaf.lane.is_none() && leaf.path.is_empty() {
                return Ok(value);
            }
            let scalar = scalar_name(&leaf.ty).ok_or("a member type")?;
            if let Some(lane) = leaf.lane {
                if lane == 0 {
                    let lanes = leaves.iter().filter(|l| l.path == leaf.path).count();
                    vectors.push((leaf.path.clone(), format!("<{lanes} x {scalar}>"), "undef".into()));
                }
                let (_, ty, so_far) = vectors.last().unwrap();
                let rhs = format!("insertelement {ty} {so_far}, {scalar} {value}, i32 {lane}");
                vectors.last_mut().unwrap().2 = self.def(rhs);
                continue;
            }
            vectors.push((leaf.path.clone(), scalar, value));
        }
        if let [(path, _, vector)] = &vectors[..] {
            if path.is_empty() {
                return Ok(vector.clone());
            }
        }
        for (path, ty, value) in vectors {
            let path = path.iter().map(u32::to_string).collect::<Vec<_>>().join(", ");
            object = self.def(format_args!("insertvalue {text} {object}, {ty} {value}, {path}"));
        }
        Ok(object)
    }

    /// The members of a stored value as 32-bit words: offset, bytes, value.
    fn words_of(&mut self, value: &TypedValue, ty_text: &str, text: &str, leaves: &[Leaf]) -> Res<Vec<(u64, u64, String)>> {
        let mut out = Vec::new();
        if matches!(value.value, LlValue::Undef) {
            return Ok(out);
        }
        let mut vector: Option<(&[u32], String)> = None;
        for leaf in leaves {
            let size = self.m.types.scalar(&leaf.ty)?;
            let high = |at: u64| at + 4;
            if matches!(value.value, LlValue::Zero) {
                out.push((leaf.at, size.min(4), "0".into()));
                if size > 4 {
                    out.push((high(leaf.at), size - 4, "0".into()));
                }
                continue;
            }
            let mut scalar = text.to_string();
            if !leaf.path.is_empty() {
                if !vector.as_ref().is_some_and(|(path, _)| *path == leaf.path) {
                    let path = leaf.path.iter().map(u32::to_string).collect::<Vec<_>>().join(", ");
                    vector = Some((&leaf.path, self.def(format_args!("extractvalue {ty_text} {text}, {path}"))));
                }
                scalar = vector.as_ref().unwrap().1.clone();
            }
            if let Some(lane) = leaf.lane {
                let name = scalar_name(&leaf.ty).ok_or("a member type")?;
                let lanes = leaves.iter().filter(|l| l.path == leaf.path).count();
                scalar = self.def(format_args!("extractelement <{lanes} x {name}> {scalar}, i32 {lane}"));
            }
            let bits = size as u32 * 8;
            match &leaf.ty {
                LlType::Bool | LlType::Int(1) => {
                    let word = match scalar.as_str() {
                        "true" => "1".into(),
                        "false" => "0".into(),
                        _ => self.resize(&scalar, 1, 32),
                    };
                    out.push((leaf.at, 1, word));
                }
                LlType::Int(33..) | LlType::Ptr(_) => {
                    let whole = match &leaf.ty {
                        LlType::Ptr(_) if !leaf.path.is_empty() => return refuse("a pointer stored as part of an object"),
                        LlType::Ptr(space) => {
                            let at = self.address(value)?;
                            let roots = self.m.source(&self.flow, *space, &value.value).0;
                            let bits = if self.m.numeric(&self.flow, *space, &roots) { Self::bits(*space) } else { 64 };
                            self.resize(&at, bits, 64)
                        }
                        _ => self.resize(&scalar, bits, 64),
                    };
                    let whole = whole.parse::<i64>().map_or(whole, |n| (n as u64).to_string());
                    let low = self.resize(&whole, 64, 32);
                    let top = self.bin("lshr", 64, &whole, "32");
                    let top = self.resize(&top, 64, 32);
                    out.push((leaf.at, 4, low));
                    out.push((high(leaf.at), size - 4, top));
                }
                LlType::Int(_) => {
                    let word = scalar.parse::<i64>().map_or(scalar, |n| (n as u64 & mask(bits)).to_string());
                    out.push((leaf.at, size, self.resize(&word, bits, 32)));
                }
                float => {
                    let word = self.def(format_args!("bitcast {} {scalar} to i{bits}", scalar_name(float).ok_or("a float type")?));
                    out.push((leaf.at, size, self.resize(&word, bits, 32)));
                }
            }
        }
        Ok(out)
    }

    fn store(&mut self, place: &Place, words: &[(u64, u64, String)], unit: u64, volatile: &str) -> Res<()> {
        let mut units: std::collections::BTreeMap<u64, (u64, String)> = Default::default();
        for (at, size, word) in words {
            for k in at / unit..(at + size).div_ceil(unit) {
                let start = k * unit;
                let (bytes, value) = units.remove(&start).unwrap_or((0, "0".into()));
                let (part, covered) = if start <= *at {
                    let shift = (at - start) * 8;
                    (self.bin("shl", 32, word, &shift.to_string()), mask(*size as u32 * 8) << shift)
                } else {
                    let shift = (start - at) * 8;
                    (self.bin("lshr", 32, word, &shift.to_string()), mask(*size as u32 * 8) >> shift)
                };
                let covered = covered & mask(unit as u32 * 8);
                let part = if unit < 4 && *size > unit { self.bin("and", 32, &part, &mask(unit as u32 * 8).to_string()) } else { part };
                let value = self.bin("or", 32, &value, &part);
                units.insert(start, (bytes | covered, value));
            }
        }
        for (at, (bytes, value)) in units {
            self.write(place, at, unit, bytes, &value, volatile)?;
        }
        Ok(())
    }

    fn copy(&mut self, to: &Place, from: &Place, len: u64, unit: u64, overlap: bool) -> Res<()> {
        let mut parts = Vec::new();
        let mut at = 0;
        while at < len {
            let size = if len - at >= unit { unit } else { 1 << (len - at).ilog2() };
            parts.push((at, size));
            at += size;
        }
        if parts.len() as u64 > MAX_PARTS {
            return refuse(format!("a copy of {len} bytes"));
        }
        let mut values = Vec::new();
        for &(at, size) in &parts {
            let value = self.read(from, at, size, "");
            if overlap {
                values.push(value);
            } else {
                self.write(to, at, size, mask(size as u32 * 8), &value, "")?;
            }
        }
        for (value, (at, size)) in values.iter().zip(parts) {
            self.write(to, at, size, mask(size as u32 * 8), value, "")?;
        }
        Ok(())
    }

    /// Variables the instruction would need as they were declared.
    fn vars_in(&self, rhs: &str) -> Vec<usize> {
        let mut vars = BTreeSet::new();
        for name in names(rhs) {
            let value = if name.starts_with('%') { LlValue::Local(name.into()) } else { LlValue::Global(name.into()) };
            if self.flow.roots.contains_key(name) || self.m.index.contains_key(name) || self.m.arguments.iter().any(|a| a == name) {
                let roots = self.m.source(&self.flow, 0, &value).0;
                vars.extend(roots.iter().filter_map(|r| match r {
                    Root::Var(v) | Root::Slot(v) if self.m.vars[*v].kept.is_none() => Some(*v),
                    _ => None,
                }));
            }
        }
        vars.into_iter().collect()
    }

    /// The instruction cannot take a number for one of its pointers.
    fn keep_line(&mut self, line: &str, rhs: &str, handles: bool) -> Res<()> {
        for name in names(rhs) {
            let argument = self.m.arguments.iter().position(|a| a == name);
            let roots = match (self.m.index.get(name), argument) {
                (Some(var), _) => Roots::from([Root::Var(*var)]),
                (_, Some(k)) => Roots::from([Root::Argument(k)]),
                _ => self.flow.roots.get(name).cloned().unwrap_or_default(),
            };
            let space = match self.m.index.get(name) {
                Some(var) => self.m.vars[*var].space,
                None => 3,
            };
            let number = roots.iter().any(|r| matches!(r, Root::Var(_)) && !self.m.is_kept(r))
                || space == 3 && !roots.is_empty() && self.m.numeric(&self.flow, 3, &roots)
                || self.flow.roots.get(name).is_some_and(|r| r.is_empty());
            if number || handles && roots.iter().any(|r| matches!(r, Root::Slot(_))) {
                return Err(Refusal { why: format!("no way to give a number for a pointer to `{}`", rhs.chars().take(90).collect::<String>()), vars: self.vars_in(rhs) });
            }
        }
        self.out.push(line.to_string());
        Ok(())
    }

    fn numeric_value(&self, value: &TypedValue) -> bool {
        let LlType::Ptr(space) = value.ty else { return false };
        self.m.numeric(&self.flow, space, &self.m.source(&self.flow, space, &value.value).0)
    }

    fn call(&mut self, line: &str, result: &str, rhs: &str) -> Res<()> {
        let Ok(call) = parse_call(rhs) else { return self.keep_line(line, rhs, true) };
        let callee = call.callee.trim_start_matches('@');
        let numbers = call.args.iter().any(|arg| self.numeric_value(arg));
        if callee.starts_with("llvm.lifetime.") || callee.starts_with("llvm.dbg.") || callee.starts_with("llvm.assume") {
            if !numbers {
                self.out.push(line.to_string());
            }
            return Ok(());
        }
        let copies = callee.starts_with("llvm.memcpy.") || callee.starts_with("llvm.memmove.");
        if copies || callee.starts_with("llvm.memset.") && numbers {
            let [to, from, len, ..] = &call.args[..] else { return refuse("a memory intrinsic without a length") };
            let LlValue::Int(len) = len.value else { return refuse("a copy of a chosen length") };
            let LlType::Ptr(space) = to.ty else { return refuse("a copy to no pointer") };
            // The address says more than the type when it is known.
            let align = [0, 1].map(|i| {
                let LlType::Ptr(space) = call.args[i].ty else { return 1 };
                let (roots, fixed) = self.m.source(&self.flow, space, &call.args[i].value);
                let known = fixed.filter(|_| self.m.numeric(&self.flow, space, &roots)).map_or(1, |at| 1 << (at | 4).trailing_zeros());
                call.arg_aligns[i].unwrap_or(1).max(known).min(4)
            });
            if copies {
                let LlType::Ptr(from_space) = from.ty else { return refuse("a copy from no pointer") };
                let declared = |space, value| self.m.source(&self.flow, space, value).0.iter().any(|r| self.m.is_kept(r) || *r == Root::Other);
                if !numbers && (declared(space, &to.value) || declared(from_space, &from.value)) {
                    self.out.push(line.to_string());
                    return Ok(());
                }
                let unit = align[0].min(align[1]);
                let overlap = callee.starts_with("llvm.memmove.");
                self.each_place(space, to, &mut |w, to| {
                    w.each_place(from_space, from, &mut |w, from| w.copy(&to, &from, len, unit, overlap).map(|()| String::new()))?;
                    Ok(String::new())
                })?;
                return Ok(());
            }
            let text = match &from.value {
                LlValue::Local(name) => name.clone(),
                value => (number(value).ok_or("a memset value")? & 0xff).to_string(),
            };
            let byte = self.resize(&text, 8, 32);
            let value = self.bin("mul", 32, &byte, &0x0101_0101u32.to_string());
            let unit = align[0];
            if len.div_ceil(unit) > MAX_PARTS {
                return refuse(format!("a memset of {len} bytes"));
            }
            self.each_place(space, to, &mut |w, to| {
                let mut at = 0;
                while at < len {
                    let size = if len - at >= unit { unit } else { 1 << (len - at).ilog2() };
                    let value = w.bin("and", 32, &value, &mask(size as u32 * 8).to_string());
                    w.write(&to, at, size, mask(size as u32 * 8), &value, "")?;
                    at += size;
                }
                Ok(String::new())
            })?;
            return Ok(());
        }
        if numbers && callee.starts_with("air.atomic.local.") && callee.ends_with(".i32") {
            // An atomic takes the word itself, in the array or in the argument.
            let mut args: Vec<String> = split_top_level(call_arguments(rhs).ok_or("a call without arguments")?, ',')
                .into_iter().map(|a| a.trim().to_string()).collect();
            for (i, arg) in call.args.iter().enumerate().skip(1) {
                if self.numeric_value(arg) {
                    let at = self.address(arg)?;
                    let p = self.word(0, &at);
                    args[i] = format!("ptr {p}");
                }
            }
            let open = rhs.find('(').ok_or("a call without arguments")?;
            let ret = if result.is_empty() { None } else { Some("i32") };
            if ret.is_some() && !rhs[..open].contains(" i32 @") {
                return refuse("an atomic that returns no word");
            }
            let done = self.each_place(3, &call.args[0], &mut |w, place| {
                if w.nowhere(&place) {
                    return Ok("0".into());
                }
                args[0] = match place {
                    Place::Pointer(p) => p,
                    Place::Words(space, at) => format!("ptr addrspace(3) {}", w.word(space, &at)),
                };
                let text = format!("{}({})", &rhs[..open], args.join(", "));
                if ret.is_some() {
                    return Ok(w.def(text));
                }
                w.out.push(format!("  {text}"));
                Ok(String::new())
            })?;
            if ret.is_some() {
                self.merge(result, "i32", done);
            }
            return Ok(());
        }
        let global = callee.starts_with("air.atomic.global.");
        self.keep_line(line, rhs, !global)
    }

    /// One value out of the ones the places gave.
    fn merge(&mut self, result: &str, ty: &str, values: Vec<(String, String)>) {
        if let [(value, _)] = &values[..] {
            return self.finish(result, value, ty);
        }
        let arms: Vec<_> = values.iter().map(|(value, block)| format!("[ {value}, %{block} ]")).collect();
        self.out.push(format!("  {result} = phi {ty} {}", arms.join(", ")));
    }

    /// Whether the pointer `result` is a number.
    fn is_number(&self, result: &str, space: u32) -> bool {
        self.flow.roots.get(result).is_some_and(|roots| self.m.numeric(&self.flow, space, roots))
    }

    fn line(&mut self, line: &str) -> Res<()> {
        let mut plain = line.to_string();
        for (at, value, bits) in constant_addresses(line).into_iter().rev() {
            if self.numeric_value(&value) {
                let LlType::Ptr(space) = value.ty else { continue };
                let number = self.address(&value)?;
                plain.replace_range(at, &self.resize(&number, Self::bits(space), bits));
            }
        }
        let line = plain.as_str();
        let (result, rhs) = parts(line);
        let word = rhs.split(' ').next().unwrap_or("");
        let rest = rhs[word.len()..].trim_start();
        match word {
            "alloca" => {
                if !self.m.index.get(result).is_some_and(|v| self.m.vars[*v].kept.is_none()) {
                    self.out.push(line.to_string());
                }
                Ok(())
            }
            "getelementptr" => {
                let gep = parse_gep(rest)?;
                let LlType::Ptr(space) = gep.base.ty else { return self.keep_line(line, rhs, true) };
                if !self.is_number(result, space) {
                    self.out.push(line.to_string());
                } else if !self.flow.fixed.contains_key(result) {
                    let at = self.step(&gep.base, &gep.source_ty, &gep.indices)?;
                    self.finish(result, &at, &format!("i{}", Self::bits(space)));
                } else {
                    self.address(&TypedValue { ty: LlType::Ptr(space), value: LlValue::Local(result.into()) })?;
                }
                Ok(())
            }
            "bitcast" | "freeze" if rest.starts_with("ptr") => {
                let from = parse_typed_value(rest.rsplit_once(" to ").map_or(rest, |(from, _)| from))?;
                let LlType::Ptr(space) = from.ty else { return refuse("a cast of no pointer") };
                if !self.is_number(result, space) {
                    self.out.push(line.to_string());
                } else if !self.flow.fixed.contains_key(result) {
                    let at = self.address(&from)?;
                    self.finish(result, &at, &format!("i{}", Self::bits(space)));
                }
                Ok(())
            }
            "select" => {
                let operands = split_top_level(rest, ',');
                if operands.len() < 3 || !operands[1].trim().starts_with("ptr") {
                    return self.keep_line(line, rhs, true);
                }
                let arms = [parse_typed_value(operands[1])?, parse_typed_value(operands[2])?];
                let LlType::Ptr(space) = arms[0].ty else { return refuse("a choice of no pointer") };
                if !self.is_number(result, space) {
                    return self.same_variable(line, result);
                }
                let (a, b) = (self.address(&arms[0])?, self.address(&arms[1])?);
                let bits = Self::bits(space);
                self.out.push(format!("  {result} = select {}, i{bits} {a}, i{bits} {b}", operands[0].trim()));
                Ok(())
            }
            "phi" if rest.starts_with("ptr") => {
                let (ty, incoming) = parse_phi(rest)?;
                let LlType::Ptr(space) = ty else { return refuse("a phi of no pointer") };
                if !self.is_number(result, space) {
                    return self.same_variable(line, result);
                }
                self.check(space, &self.flow.roots[result].clone())?;
                let mut arms = Vec::new();
                let blocks: Vec<_> = incoming.iter().map(|(_, block)| block.clone()).collect();
                for (value, block) in incoming {
                    // A switch can name a block twice; both arms are one value.
                    let k = blocks.iter().position(|b| *b == block).unwrap();
                    let value = TypedValue { ty: LlType::Ptr(space), value };
                    // A cast is written at the end of the block the value comes from.
                    let at = if self.needs_cast(&value) { cast_name(result, k) } else { self.address(&value)? };
                    arms.push(format!("[ {at}, {block} ]"));
                }
                self.out.push(format!("  {result} = phi i{} {}", Self::bits(space), arms.join(", ")));
                Ok(())
            }
            "icmp" => {
                let (predicate, operands) = rest.split_once(' ').unwrap_or((rest, ""));
                let operands = split_top_level(operands, ',');
                if operands.len() < 2 || !operands[0].trim().starts_with("ptr") {
                    return self.keep_line(line, rhs, true);
                }
                let left = parse_typed_value(operands[0])?;
                let LlType::Ptr(space) = left.ty else { return refuse("a comparison of no pointer") };
                let right = parse_typed_value(&format!("{} {}", space_name(space), operands[1].trim()))?;
                let number = |v: &TypedValue| self.numeric_value(v) && !matches!(v.value, LlValue::Zero | LlValue::Undef);
                if !number(&left) && !number(&right) {
                    self.out.push(line.to_string());
                    return Ok(());
                }
                let (a, b) = (self.address(&left)?, self.address(&right)?);
                self.out.push(format!("  {result} = icmp {predicate} i{} {a}, {b}", Self::bits(space)));
                Ok(())
            }
            "ptrtoint" => {
                let (from, to) = rest.rsplit_once(" to ").ok_or("ptrtoint without a type")?;
                let (from, LlType::Int(to)) = (parse_typed_value(from)?, parse_type(to)?) else { return refuse("ptrtoint to a vector") };
                if !self.numeric_value(&from) {
                    self.addresses |= matches!(from.ty, LlType::Ptr(1 | 2));
                    self.out.push(line.to_string());
                    return Ok(());
                }
                let LlType::Ptr(space) = from.ty else { return refuse("ptrtoint of no pointer") };
                let at = self.address(&from)?;
                let at = self.resize(&at, Self::bits(space), to);
                self.finish(result, &at, &format!("i{to}"));
                Ok(())
            }
            "inttoptr" => {
                let (from, to) = rest.rsplit_once(" to ").ok_or("inttoptr without a type")?;
                let from = parse_typed_value(from)?;
                let (LlType::Int(bits), LlType::Ptr(space)) = (&from.ty, parse_type(to)?) else { return refuse("inttoptr of a vector") };
                if !self.is_number(result, space) {
                    self.out.push(line.to_string());
                    return Ok(());
                }
                self.check(space, &self.flow.roots[result].clone())?;
                let value = match &from.value {
                    LlValue::Local(name) => name.clone(),
                    value => number(value).ok_or("an address expression")?.to_string(),
                };
                let at = self.resize(&value, *bits, Self::bits(space));
                self.finish(result, &at, &format!("i{}", Self::bits(space)));
                Ok(())
            }
            "load" => {
                let (volatile, rest) = rest.strip_prefix("volatile ").map_or(("", rest), |rest| ("volatile ", rest));
                let load = parse_load(rest)?;
                let LlType::Ptr(space) = load.ptr.ty else { return self.keep_line(line, rhs, true) };
                let numeric = matches!(load.result_ty, LlType::Ptr(s) if self.is_number(result, s));
                if !self.numeric_value(&load.ptr) {
                    self.out.push(line.to_string());
                    return Ok(());
                }
                let text = split_top_level(rest, ',')[0].trim();
                let vars = |w: &Self, mut e: Refusal| { e.vars = w.vars_in(rhs); e };
                let done = self.each_place(space, &load.ptr, &mut |w, place| w.load(&place, &load.result_ty, text, load.align, numeric, volatile))
                    .map_err(|e| vars(self, e))?;
                let ty = self.value_type(&load.result_ty, text, numeric);
                self.merge(result, &ty, done);
                Ok(())
            }
            "store" => {
                let (volatile, rest) = rest.strip_prefix("volatile ").map_or(("", rest), |rest| ("volatile ", rest));
                let operands = split_top_level(rest, ',');
                let (value, to) = (parse_typed_value(operands[0])?, parse_typed_value(operands[1])?);
                let LlType::Ptr(space) = to.ty else { return self.keep_line(line, rhs, true) };
                if !self.numeric_value(&to) {
                    if self.numeric_value(&value) && !matches!(value.value, LlValue::Zero | LlValue::Undef) {
                        return refuse("a pointer to this function's memory stored outside of it");
                    }
                    self.out.push(line.to_string());
                    return Ok(());
                }
                let align = parse_memory_alignment(&operands[2..])?;
                let mut run = |w: &mut Self| {
                    let (leaves, unit) = w.layout(&value.ty, align)?;
                    let (ty, text) = split_value(operands[0]);
                    let words = w.words_of(&value, ty, text, &leaves)?;
                    w.each_place(space, &to, &mut |w, place| w.store(&place, &words, unit, volatile).map(|()| String::new()))
                };
                match run(self) {
                    Ok(_) => Ok(()),
                    Err(mut e) => {
                        if e.vars.is_empty() {
                            e.vars = self.vars_in(operands[1]);
                        }
                        Err(e)
                    }
                }
            }
            "call" | "tail" | "musttail" | "notail" => self.call(line, result, rhs),
            _ => self.keep_line(line, rhs, true),
        }
    }

    /// A choice between addresses that stay pointers: all must be of one variable, as before.
    fn same_variable(&mut self, line: &str, result: &str) -> Res<()> {
        let roots = &self.flow.roots[result];
        if roots.len() > 1 && roots.iter().any(|r| self.m.is_kept(r)) {
            return refuse(self.meets(roots));
        }
        self.out.push(line.to_string());
        Ok(())
    }

    /// A buffer pointer that joins numbers.
    fn needs_cast(&self, value: &TypedValue) -> bool {
        value.ty == LlType::Ptr(2) && !self.numeric_value(value) && !self.m.source(&self.flow, 2, &value.value).0.is_empty()
    }
}

fn cast_name(phi: &str, incoming: usize) -> String {
    format!("%{PREFIX}{}.{incoming}", phi.trim_start_matches('%').replace('"', ""))
}

/// The address expressions a line uses as integers: where they stand, the pointer, the width.
fn constant_addresses(line: &str) -> Vec<(std::ops::Range<usize>, TypedValue, u32)> {
    line.match_indices("ptrtoint (").filter_map(|(start, word)| {
        let inner = call_arguments(&line[start..])?;
        let (pointer, to) = inner.rsplit_once(" to ")?;
        let (value, LlType::Int(bits)) = (parse_typed_value(pointer).ok()?, parse_type(to).ok()?) else { return None };
        Some((start..start + word.len() + inner.len() + 1, value, bits))
    }).collect()
}

/// `<type> <value>` without attributes.
fn split_value(text: &str) -> (&str, &str) {
    let text = text.trim();
    // The value is the last word, or the last bracketed constant.
    let words = super::lex::split_top_level_whitespace(text);
    let mut at = words.len() - 1;
    if words[at].starts_with('(') && at > 1 {
        at -= 1;
    }
    let start = words[at].as_ptr() as usize - text.as_ptr() as usize;
    (text[..start].trim_end(), &text[start..])
}

fn is_terminator(rhs: &str) -> bool {
    ["br ", "switch ", "ret ", "unreachable", "indirectbr "].iter().any(|word| rhs.starts_with(word))
}

/// The byte ranges of the variables that move: the words of each array, and the reserved words that are left out of a
/// threadgroup array without room for them. The offsets count them all the same, so that no pointer is null.
fn place(vars: &mut [Var]) -> Result<([u64; 4], u64), String> {
    let (mut words, mut missing) = ([0; 4], 0);
    for (space, limit) in [(0, MAX_THREAD), (2, MAX_TABLES), (3, MAX_THREADGROUP)] {
        let mut end = if space == 2 { 0 } else { RESERVED };
        for var in vars.iter_mut().filter(|v| v.space == space && v.kept.is_none()) {
            var.at = end.next_multiple_of(var.align.max(4));
            end = var.at + var.size;
            words[space as usize] = end.div_ceil(4);
        }
        if space == 3 && words[3] * 4 > limit {
            missing = RESERVED / 4;
            words[3] -= missing;
        }
        if words[space as usize] * 4 > limit {
            return Err(format!("{end} bytes of variables in address space {space}"));
        }
    }
    Ok((words, missing))
}

/// The bytes of a constant table.
fn fill(m: &Module<'_>, ty: &LlType, value: &TypedValue, at: u64, out: &mut [u8]) -> Result<(), String> {
    let ty = m.types.resolve(ty)?;
    let mut put = |n: u64, size: u64| {
        out[at as usize..(at + size) as usize].copy_from_slice(&n.to_le_bytes()[..size as usize]);
        Ok(())
    };
    match (&value.value, ty) {
        (LlValue::Zero | LlValue::Undef, _) => Ok(()),
        (LlValue::Splat(item), LlType::Vector(elem, lanes) | LlType::Array(elem, lanes)) => {
            let stride = if matches!(ty, LlType::Vector(..)) { m.types.scalar(elem)? } else { m.types.size_align(elem)?.0 };
            (0..u64::from(*lanes)).try_for_each(|i| fill(m, elem, item, at + i * stride, out))
        }
        (LlValue::Vector(items) | LlValue::Array(items), LlType::Vector(elem, _) | LlType::Array(elem, _)) => {
            let stride = if matches!(ty, LlType::Vector(..)) { m.types.scalar(elem)? } else { m.types.size_align(elem)?.0 };
            items.iter().zip(0..).try_for_each(|(item, i)| fill(m, elem, item, at + i * stride, out))
        }
        (LlValue::Struct(items), LlType::Struct(fields) | LlType::PackedStruct(fields)) => {
            let offsets = m.types.offsets(ty, fields)?;
            items.iter().zip(fields).zip(offsets).try_for_each(|((item, field), offset)| fill(m, field, item, at + offset, out))
        }
        (value, LlType::Bool | LlType::Int(_)) => put(number(value).ok_or("a constant expression in a table")?, m.types.scalar(ty)?),
        (LlValue::Float(f), LlType::Float) => put(u64::from((*f as f32).to_bits()), 4),
        // LLVM writes a float as the bits of the double of the same value.
        (LlValue::Hex(bits), LlType::Float) => put(u64::from((f64::from_bits(*bits) as f32).to_bits()), 4),
        (LlValue::Float32Bits(bits), LlType::Float) => put(u64::from(*bits), 4),
        (LlValue::HalfBits(bits), LlType::Half) | (LlValue::BFloatBits(bits), LlType::BFloat) => put(u64::from(*bits), 2),
        (pointer, LlType::Ptr(2)) => {
            let (roots, fixed) = m.source(&Flow::default(), 2, pointer);
            match fixed {
                Some(address) if roots.iter().all(|r| matches!(r, Root::Var(_)) && !m.is_kept(r)) => put(address, 8),
                _ => Err("a pointer in a constant table".into()),
            }
        }
        _ => Err(format!("a constant of type {ty:?}")),
    }
}

fn alloca(line: &str, types: &Types) -> Option<Var> {
    let (name, rhs) = parts(line);
    let operands = split_top_level(rhs.strip_prefix("alloca ")?, ',');
    let ty = parse_type(operands[0]).ok()?;
    let (size, natural) = types.size_align(&ty).ok()?;
    let mut var = Var { name: name.into(), space: 0, size, align: natural, at: 0, init: None, kept: None };
    for operand in &operands[1..] {
        let operand = operand.trim();
        if let Some(align) = operand.strip_prefix("align ") {
            var.align = align.parse().ok()?;
        } else if let Ok(TypedValue { ty: LlType::Int(_), value: LlValue::Int(count) }) = parse_typed_value(operand) {
            var.size = size.checked_mul(count)?;
        } else {
            return None;
        }
    }
    (var.size != 0).then_some(var)
}

/// The new text, and whether it needs the device addresses of buffers. `None`: the module has nothing to move.
pub(crate) fn number_pointers(ll: &str) -> Result<Option<(String, bool)>, String> {
    if ll.contains(PREFIX) {
        return Ok(None);
    }
    let lines: Vec<&str> = ll.lines().collect();
    let mut defines = lines.iter().enumerate().filter(|(_, l)| l.starts_with("define "));
    let Some((define, header)) = defines.next() else { return Ok(None) };
    if defines.next().is_some() {
        return Err("a helper that cannot be inlined".into());
    }
    let end = lines[define..].iter().position(|l| strip_comment(l).trim() == "}").ok_or("unterminated function")? + define;
    let types = Types {
        layout: AirDataLayout::from_ir(ll)?,
        named: lines.iter().filter_map(|line| {
            let (name, ty) = strip_comment(line).trim().split_once(" = type ")?;
            Some((name.to_string(), parse_type(ty).ok()?))
        }).collect(),
    };
    layout::check_type_expansion(&types.named)?;
    let body = lines[define + 1..end].to_vec();

    // Globals the metadata names are the driver's: samplers, function constants.
    let described: HashSet<&str> = lines.iter().filter(|l| l.starts_with('!')).flat_map(|l| names(l)).collect();
    let globals: HashMap<&str, &str> = lines.iter().filter(|l| l.starts_with('@'))
        .filter_map(|l| Some((l.split_once(" = ")?.0, *l))).filter(|(name, _)| !described.contains(name)).collect();
    let mut vars: Vec<Var> = body.iter().filter_map(|line| alloca(line, &types)).collect();
    let mut wanted: Vec<&str> = body.iter().flat_map(|l| names(strip_comment(l))).filter(|n| globals.contains_key(n)).collect();
    let mut seen = HashSet::default();
    while let Some(name) = wanted.pop() {
        if !seen.insert(name) {
            continue;
        }
        let line = strip_comment(globals[name]);
        let Ok(global) = parse_global(line) else { continue };
        if !matches!((global.addrspace, global.is_constant), (2, true) | (3, false)) {
            continue;
        }
        let Ok((size, natural)) = types.size_align(&global.ty) else { continue };
        let align = split_top_level(line, ',').iter().find_map(|p| p.trim().strip_prefix("align ")?.parse().ok()).unwrap_or(natural);
        vars.push(Var { name: name.into(), space: global.addrspace, size, align, at: 0, init: global.initializer, kept: None });
        wanted.extend(names(line).filter(|n| *n != name && globals.contains_key(n)));
    }
    if vars.is_empty() {
        return Ok(None);
    }
    let head = strip_comment(header).trim();
    let function = parse_function_header(head)?;
    let arguments = function.params.iter().filter(|(_, ty)| *ty == LlType::Ptr(3)).map(|(name, _)| name.clone()).collect();
    let index = vars.iter().enumerate().map(|(i, v)| (v.name.clone(), i)).collect();
    let mut m = Module { types, vars, index, arguments, body };

    loop {
        let (words, missing) = place(&mut m.vars)?;
        if words.iter().all(|w| *w == 0) {
            return Ok(None);
        }
        let mut table = vec![0u8; words[2] as usize * 4];
        let bad = m.vars.iter().position(|v| {
            v.space == 2 && v.kept.is_none() && v.init.as_ref().is_none_or(|init| fill(&m, &init.ty, init, v.at, &mut table).is_err())
        });
        if let Some(bad) = bad {
            m.vars[bad].kept = Some("a table with other contents than numbers".into());
            continue;
        }
        let refusal = match write(&m, words, missing) {
            Ok((text, addresses, atomics)) => {
                return Ok(Some((assemble(&lines, define, end, &text, &m, words, &table, atomics), addresses)));
            }
            Err(refusal) => refusal,
        };
        if refusal.vars.is_empty() {
            return Err(refusal.why);
        }
        for var in refusal.vars {
            m.vars[var].kept = Some(refusal.why.clone());
        }
    }
}

fn write(m: &Module<'_>, words: [u64; 4], missing: u64) -> Res<(Vec<String>, bool, bool)> {
    let flow = m.flow()?;
    let mut w = Writer { m, flow, out: Vec::new(), next: 0, block: String::new(), words, missing, addresses: false, atomics: false };
    let labels: HashSet<&str> = m.body.iter().filter_map(|l| block_label_id(l)).collect();
    // Casts at the end of the blocks that phis take buffer pointers from.
    let mut casts: HashMap<String, Vec<String>> = HashMap::default();
    for line in &m.body {
        let (result, rhs) = parts(line);
        if rhs.starts_with("phi ptr addrspace(2)") && w.is_number(result, 2) {
            let mut done = HashSet::default();
            for (k, (value, block)) in parse_phi(&rhs[4..])?.1.into_iter().enumerate() {
                if !done.insert(block.clone()) {
                    continue;
                }
                let value = TypedValue { ty: LlType::Ptr(2), value };
                if w.needs_cast(&value) {
                    let LlValue::Local(name) = &value.value else { return refuse("an address expression into a buffer") };
                    let block = block.trim_start_matches('%');
                    let block = if labels.contains(block) { block } else { "" };
                    casts.entry(block.into()).or_default().push(format!("  {} = ptrtoint ptr addrspace(2) {name} to i64", cast_name(result, k)));
                }
            }
        }
    }
    // The number an entry block without a label goes by.
    let phis = m.body.iter().filter_map(|l| parse_phi(parts(l).1.strip_prefix("phi ")?).ok());
    let implicit = phis.flat_map(|(_, arms)| arms).map(|(_, block)| block.trim_start_matches('%').to_string())
        .find(|block| !labels.contains(block.as_str())).unwrap_or_default();
    let mut original = "";
    let mut ends: Vec<(&str, String)> = Vec::new();
    let mut entry = words[0] != 0;
    for line in &m.body {
        if let Some(label) = block_label_id(line) {
            original = label;
            w.block = label.into();
            w.out.push(line.to_string());
            continue;
        }
        let code = strip_comment(line).trim();
        if code.is_empty() {
            w.out.push(line.to_string());
            continue;
        }
        if std::mem::take(&mut entry) {
            w.out.push(format!("  {} = alloca [{} x i32], align 16", Writer::array(0), words[0]));
        }
        if is_terminator(code) {
            if let Some(lines) = casts.remove(original) {
                w.addresses = true;
                w.out.extend(lines);
            }
            if w.block != original {
                ends.push((original, w.block.clone()));
            }
        }
        w.line(line)?;
    }
    for (from, to) in ends {
        let from = if from.is_empty() { implicit.as_str() } else { from };
        for line in &mut w.out {
            if !from.is_empty() && line.contains(" = phi ") && line.contains(from) {
                *line = relabel_phi_preds(line, Some(from), &to);
            }
        }
    }
    Ok((w.out, w.addresses, w.atomics))
}

fn assemble(
    lines: &[&str], define: usize, end: usize, body: &[String], m: &Module<'_>, words: [u64; 4], table: &[u8], atomics: bool,
) -> String {
    // A moved variable goes, unless a global that stays has its address.
    let moved = |line: &str| line.split_once(" = ").and_then(|(name, _)| m.index.get(name)).is_some_and(|v| m.vars[*v].kept.is_none());
    let globals = || lines.iter().filter(|l| l.starts_with('@'));
    let mut needed: Vec<&str> = globals().filter(|l| !moved(l)).flat_map(|l| names(l)).collect();
    let mut stays = HashSet::default();
    while let Some(name) = needed.pop() {
        if stays.insert(name) {
            needed.extend(globals().filter(|l| moved(l) && l.split_once(" = ").is_some_and(|(n, _)| n == name)).flat_map(|l| names(l)));
        }
    }
    let gone = |line: &str| line.starts_with('@') && moved(line) && !names(line).next().is_some_and(|name| stays.contains(name));
    let mut out: Vec<String> = lines[..define].iter().filter(|l| !gone(l)).map(|l| l.to_string()).collect();
    if words[3] != 0 {
        let zero = m.vars.iter().any(|v| v.space == 3 && v.kept.is_none() && matches!(&v.init, Some(TypedValue { value: LlValue::Zero, .. })));
        let init = if zero { "zeroinitializer" } else { "undef" };
        out.push(format!("{} = internal addrspace(3) global [{} x i32] {init}, align 16", Writer::array(3), words[3]));
    }
    if words[2] != 0 {
        let items: Vec<_> = table.chunks_exact(4).map(|w| format!("i32 {}", u32::from_le_bytes(w.try_into().unwrap()))).collect();
        out.push(format!("{} = internal addrspace(2) constant [{} x i32] [{}], align 16", Writer::array(2), words[2], items.join(", ")));
    }
    out.push(lines[define].to_string());
    out.extend(body.iter().cloned());
    out.extend(lines[end..].iter().map(|l| l.to_string()));
    if atomics {
        for op in ["and", "or"] {
            let name = format!("declare i32 @air.atomic.local.{op}.u.i32(");
            if !lines.iter().any(|l| l.contains(&name[8..])  && l.starts_with("declare")) {
                out.push(format!("{name}ptr addrspace(3), i32, i32, i32, i1)"));
            }
        }
    }
    out.join("\n") + "\n"
}

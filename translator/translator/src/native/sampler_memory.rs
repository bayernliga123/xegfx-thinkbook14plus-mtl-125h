//! Samplers read from memory that holds `constexpr` samplers: a program-scope struct, table or `array<sampler, N>`, a
//! local array, and a choice between those, arguments and samplers of an argument buffer.
//!
//! ```llvm
//! @cfg = addrspace(2) constant [2 x %struct.Cfg] [%struct.Cfg { %sampler { ptr addrspace(2) @a }, float 1.0 }, ...]
//! %p = getelementptr [2 x %struct.Cfg], ptr addrspace(2) @cfg, i64 0, i64 %i, i32 0, i32 0
//! %s = load ptr addrspace(2), ptr addrspace(2) %p
//! ```
//!
//! Every sampler of a function gets a number. An address in such memory becomes a number too: the byte offset in all of
//! this memory laid end to end, whatever steps, choices and turns of a loop lead to it. The sampler at a run-time place
//! is read from a table of numbers; in a local variable it is the one stored last on the way (`Body::reaching`).
//! The sampling call is then made once with each candidate (`chosen_sampler::rewrite_call`).
//!
//! A candidate in an argument buffer whose load does not reach the call is loaded again there. Its run-time indices are
//! 0 when another sampler was chosen, so that the load stays inside the buffer the shader names.
//!
//! Numbers next to the samplers stay where they are when the address names a member of the table's own type. Others are
//! read from the bytes of the table (`Body::members`).
//!
//! All or nothing: `None` when one sampler is not understood, and the module keeps its refusal.

use super::air_text::{call_arguments, last_token};
use super::byte_locals::{access_size, names, replace_name, Types};
use super::chosen_sampler::{parse_choice, rewrite_call, Choice, CALLS};
use super::ir::{LlGep, LlType, LlValue, TypedValue};
use super::lex::{split_instruction_operands, split_top_level, strip_comment};
use super::parse::{parse_gep, parse_global, parse_load, parse_type, parse_typed_value, parse_value};
use super::render::render_type;
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::ops::Range;
use std::rc::Rc;

const PREFIX: &str = "xtab.";
const SAMPLER: &str = "ptr addrspace(2) ";
/// The samplers one call may choose from.
const MAX_SAMPLERS: usize = 16;
const MAX_DEPTH: usize = 200;

/// The places one load may read, in all the variables it may read from.
const MAX_PLACES: usize = 64;

/// A constant or a local variable.
#[derive(Clone)]
struct Memory {
    ty: LlType,
    size: u64,
    /// Where its samplers are. Those of a constant are known.
    slots: BTreeMap<u64, Option<String>>,
    /// The bytes of a constant, and which of them are numbers.
    data: Option<Rc<Vec<Option<u8>>>>,
}

/// A store of a sampler: `rel` bytes after the address.
struct Write {
    line: usize,
    to: TypedValue,
    rel: i64,
    held: Held,
}

#[derive(Clone)]
enum Held {
    Value(String),
    /// An `i64`: a record of one sampler is copied as a number.
    Word(String),
    /// Copied from this address and so many bytes on.
    From(TypedValue, i64),
}

/// What an address can be in one variable: an offset, and the distance to the next one when a step is not known.
type Offsets = Vec<(i64, i64)>;

/// A run-time index, its stride, and how many elements it chooses from; 0 when that is not known.
type Step = (TypedValue, i64, u32);

/// A number known at compile time, a choice between numbers, or one computed at run time with what it can be.
#[derive(Clone, PartialEq)]
enum Num {
    Const(usize),
    Node(usize),
    Read { name: String, of: BTreeSet<usize> },
    Any,
}

enum Pick {
    /// The labels.
    Phi(Vec<String>),
    /// The condition.
    Select(String),
}

struct Node {
    line: usize,
    name: String,
    pick: Pick,
    arms: Vec<Num>,
}

#[derive(Clone, PartialEq)]
enum Sampler {
    /// A static sampler, an argument, or a value loaded where every call can read it.
    Value(String),
    /// Loaded again at the call: the address type, the instructions from the parameter to the address, a last step in
    /// bytes, and the run-time indices.
    Load { ptr: String, chain: Vec<usize>, delta: i64, holes: Vec<(String, String)> },
}

pub(crate) fn resolve_sampler_memory(ll: &str) -> Option<String> {
    if ll.contains(PREFIX) || !["!\"air.sampler_state\"", "!\"air.sampler\""].iter().any(|kind| ll.contains(kind)) {
        return None;
    }
    let statics: HashSet<&str> = ll
        .lines()
        .filter(|line| line.contains("!\"air.sampler_state\""))
        .filter_map(|line| line[line.find(SAMPLER)? + SAMPLER.len()..].split(['}', ',', ' ']).next())
        .collect();
    let types = Types::new(ll, None)?;
    let lines: Vec<&str> = ll.lines().collect();
    let mut globals = HashMap::new();
    for line in lines.iter().filter(|line| line.starts_with('@')) {
        let Some((name, rhs)) = line.split_once(" = ") else { continue };
        if !rhs.contains(" constant ") || !names(rhs).any(|name| statics.contains(name)) {
            continue;
        }
        let global = parse_global(strip_comment(line)).ok()?;
        let (size, value) = (types.size_align(&global.ty)?.0, global.initializer?.value);
        let mut memory = Memory { ty: global.ty.clone(), size, slots: BTreeMap::new(), data: None };
        place(&types, &statics, &global.ty, &value, 0, &mut memory.slots)?;
        let mut data = vec![None; size as usize];
        memory.data = fill(&types, &global.ty, &value, 0, &mut data).map(|()| Rc::new(data));
        globals.insert(name.to_string(), memory);
    }
    let mut out: Vec<String> = Vec::with_capacity(lines.len() + 64);
    // `rewrite_call` names its values as the pass did that may have run before.
    let taken = names(ll).filter_map(|name| name.strip_prefix("%xsmp.")?.parse::<usize>().ok()).max();
    let (mut next, mut changed) = (taken.unwrap_or(0), false);
    let mut start = 0;
    while start < lines.len() {
        if !lines[start].starts_with("define ") {
            out.push(lines[start].to_string());
            start += 1;
            continue;
        }
        let end = (start + 1..lines.len()).find(|&i| lines[i].starts_with('}'))?;
        match Body::new(&lines, start..end, &types, &statics, &globals).rewrite(&mut next)? {
            Some(text) => {
                out.extend(text);
                changed = true;
            }
            None => out.extend(lines[start..end].iter().map(|line| line.to_string())),
        }
        start = end;
    }
    if !changed {
        return None;
    }
    // What still reads a table reads its other members (`Body::dead`): the samplers in it are not needed.
    let used: HashSet<String> = out
        .iter()
        .filter(|line| !line.starts_with('!'))
        .flat_map(|line| names(if line.starts_with('@') { line.split_once(" = ").map_or("", |(_, rhs)| rhs) } else { line }))
        .filter(|name| globals.contains_key(*name))
        .map(str::to_string)
        .collect();
    let mut text = String::with_capacity(ll.len() + 1024);
    for line in out {
        let global = line.split_once(" = ").map(|(name, _)| name).filter(|name| globals.contains_key(*name));
        match global {
            Some(name) if !used.contains(name) => continue,
            Some(name) => {
                let mut null = line.clone();
                for sampler in globals[name].slots.values().flatten() {
                    null = null.replace(&format!("{{ {SAMPLER}{sampler} }}"), "zeroinitializer");
                }
                text.push_str(&null);
            }
            None => text.push_str(&line),
        }
        text.push('\n');
    }
    Some(text)
}

/// The static samplers in an initializer.
fn place(
    types: &Types, statics: &HashSet<&str>, ty: &LlType, value: &LlValue, at: u64, out: &mut BTreeMap<u64, Option<String>>,
) -> Option<()> {
    match (types.resolve(ty)?, value) {
        (LlType::Ptr(2), LlValue::Global(name)) if statics.contains(name.as_str()) => {
            out.insert(at, Some(name.clone()));
        }
        (LlType::Array(elem, _), LlValue::Array(values)) => {
            let stride = types.size_align(elem)?.0;
            for (i, value) in values.iter().enumerate() {
                place(types, statics, elem, &value.value, at + i as u64 * stride, out)?;
            }
        }
        (record @ (LlType::Struct(fields) | LlType::PackedStruct(fields)), LlValue::Struct(values)) => {
            for ((field, value), offset) in fields.iter().zip(values).zip(types.offsets(record, fields)?) {
                place(types, statics, field, &value.value, at + offset, out)?;
            }
        }
        _ => {}
    }
    Some(())
}

/// The bytes of an initializer; those of samplers and of padding stay `None`.
fn fill(types: &Types, ty: &LlType, value: &LlValue, at: u64, out: &mut [Option<u8>]) -> Option<()> {
    let ty = types.resolve(ty)?;
    let bits = match (value, ty) {
        (_, LlType::Ptr(_)) => return Some(()),
        (LlValue::Undef, _) => return Some(()),
        (LlValue::Zero, _) => {
            let size = types.size_align(ty)?.0;
            out.get_mut(at as usize..(at + size) as usize)?.fill(Some(0));
            return Some(());
        }
        (LlValue::Splat(item), LlType::Vector(elem, lanes)) => {
            return (0..u64::from(*lanes)).try_for_each(|i| fill(types, elem, &item.value, at + i * access_size(elem)?, out));
        }
        (LlValue::Vector(items), LlType::Vector(elem, _)) => {
            return items.iter().zip(0..).try_for_each(|(item, i)| fill(types, elem, &item.value, at + i * access_size(elem)?, out));
        }
        (LlValue::Array(items), LlType::Array(elem, _)) => {
            let stride = types.size_align(elem)?.0;
            return items.iter().zip(0..).try_for_each(|(item, i)| fill(types, elem, &item.value, at + i * stride, out));
        }
        (LlValue::Struct(items), LlType::Struct(fields) | LlType::PackedStruct(fields)) => {
            let offsets = types.offsets(ty, fields)?;
            return items.iter().zip(fields).zip(offsets).try_for_each(|((item, field), offset)| fill(types, field, &item.value, at + offset, out));
        }
        (LlValue::Bool(value), LlType::Bool) => u64::from(*value),
        (LlValue::Int(value) | LlValue::Hex(value), LlType::Int(_)) => *value,
        (LlValue::SignedInt(value), LlType::Int(_)) => *value as u64,
        (LlValue::Float(value), LlType::Float) => u64::from((*value as f32).to_bits()),
        // LLVM writes a float as the bits of the double of the same value.
        (LlValue::Hex(value), LlType::Float) => u64::from((f64::from_bits(*value) as f32).to_bits()),
        (LlValue::Float32Bits(value), LlType::Float) => u64::from(*value),
        (LlValue::HalfBits(value), LlType::Half) | (LlValue::BFloatBits(value), LlType::BFloat) => u64::from(*value),
        _ => return None,
    };
    let bytes = bits.to_le_bytes().map(Some);
    let bytes = bytes.get(..access_size(ty)? as usize)?;
    out.get_mut(at as usize..at as usize + bytes.len())?.copy_from_slice(bytes);
    Some(())
}

/// Whether an access of `size` bytes at one of `offsets` touches the 8 bytes at `slot`.
fn touches(offsets: &Offsets, size: u64, slot: u64) -> bool {
    let (size, slot) = (size as i64, slot as i64);
    offsets.iter().any(|&(at, stride)| match stride {
        0 => at < slot + 8 && slot < at + size,
        _ => {
            let behind = (slot - at).rem_euclid(stride);
            behind < size || stride - behind < 8
        }
    })
}

fn covers(offsets: &Offsets, slot: u64) -> bool {
    offsets.iter().any(|&(at, stride)| if stride == 0 { slot as i64 == at } else { (slot as i64 - at) % stride == 0 })
}

/// The instruction behind `%name = `, and the name.
fn definition(line: &str) -> Option<(&str, &str)> {
    line.trim_start().split_once(" = ").filter(|(name, _)| name.starts_with('%'))
}

/// A choice of pointers.
fn pointer_choice(line: &str) -> Option<Choice<'_>> {
    ["ptr addrspace(2) ", "ptr addrspace(1) ", "ptr "].into_iter().find_map(|ty| {
        let (_, choice) = parse_choice(line, ty)?;
        (ty != "ptr " || !choice.values().iter().any(|value| value.starts_with("addrspace"))).then_some(choice)
    })
}

/// `<type> %record, 0, 1` of an `extractvalue`: the record and the path.
fn aggregate(rest: &str) -> Option<(&str, Vec<&str>)> {
    let parts = split_top_level(rest, ',');
    Some((operand(parts[0])?, parts[1..].iter().map(|index| index.trim()).collect()))
}

/// The value of `<type> <value>`, also of a record written out.
fn operand(text: &str) -> Option<&str> {
    let text = text.trim();
    if !text.ends_with(['}', ']']) {
        return Some(last_token(text));
    }
    let (ty, _) = text.split_once(" {").filter(|(ty, _)| ty.starts_with('%'))?;
    Some(text[ty.len()..].trim())
}

fn constant(value: &LlValue) -> Option<i64> {
    match value {
        LlValue::Int(value) => i64::try_from(*value).ok(),
        LlValue::SignedInt(value) => Some(*value),
        LlValue::Zero => Some(0),
        _ => None,
    }
}

/// A value of this type does not carry a sampler's address from one place to another.
fn plain(ty: &LlType) -> bool {
    match ty {
        LlType::Bool | LlType::Float | LlType::Half | LlType::BFloat => true,
        LlType::Int(bits) => *bits <= 32,
        LlType::Vector(elem, _) => plain(elem),
        _ => false,
    }
}

/// The type of a table as text; `render_type` leaves records out.
fn table_type(ty: &LlType) -> Option<String> {
    let list = |fields: &[LlType]| Some(fields.iter().map(table_type).collect::<Option<Vec<_>>>()?.join(", "));
    Some(match ty {
        LlType::Array(elem, n) => format!("[{n} x {}]", table_type(elem)?),
        LlType::Struct(fields) => format!("{{ {} }}", list(fields)?),
        LlType::PackedStruct(fields) => format!("<{{ {} }}>", list(fields)?),
        other => render_type(other)?,
    })
}

struct Body<'a> {
    lines: &'a [&'a str],
    span: Range<usize>,
    types: &'a Types,
    statics: &'a HashSet<&'a str>,
    /// The arguments; whether one can be a sampler; whether what it points to does not change.
    params: HashMap<&'a str, (bool, bool)>,
    defs: HashMap<&'a str, usize>,
    memory: HashMap<String, Memory>,
    /// The addresses computed from those of `memory`.
    inside: HashSet<&'a str>,
    /// The stores of samplers into local variables of `memory`, and the copies into them.
    writes: Vec<Write>,
    stores: HashSet<usize>,
    copies: HashMap<usize, String>,
    /// The first line and the label of every block; the entry block has no way in.
    blocks: Vec<(usize, &'a str)>,
    samplers: Vec<Sampler>,
    nodes: Vec<Node>,
    seen: HashMap<(bool, String, i64, bool), Num>,
    /// The samplers read in a line, by the bytes added to the address.
    read: HashMap<(usize, i64), Option<Num>>,
    /// The addresses that are numbers: a variable and a constant to add.
    places: HashMap<String, (Option<String>, i64)>,
    /// Where each memory begins when all are laid end to end, and the samplers in it by eighth byte.
    starts: Vec<(String, u64)>,
    numbers: BTreeMap<u64, usize>,
    after: BTreeMap<usize, Vec<String>>,
    next: usize,
}

impl<'a> Body<'a> {
    fn new(
        lines: &'a [&'a str], span: Range<usize>, types: &'a Types, statics: &'a HashSet<&'a str>,
        globals: &HashMap<String, Memory>,
    ) -> Self {
        let params = split_top_level(call_arguments(lines[span.start]).unwrap_or(""), ',')
            .into_iter()
            .map(|param| {
                let device = param.contains("ptr addrspace(1)") && !param.contains(" readonly ");
                (last_token(param), (param.trim().starts_with(SAMPLER), !device))
            })
            .collect();
        let defs: HashMap<&str, usize> =
            span.clone().skip(1).filter_map(|i| Some((definition(lines[i])?.0, i))).collect();
        let label = |i: usize| strip_comment(lines[i]).trim_end().strip_suffix(':').filter(|label| !label.starts_with(' '));
        let blocks = std::iter::once((span.start, ""))
            .chain(span.clone().skip(2).filter_map(|i| Some((i, label(i)?))))
            .collect();
        let mut body = Body {
            blocks, lines, span, types, statics, params, defs,
            memory: globals.clone(),
            inside: HashSet::new(),
            stores: HashSet::new(),
            copies: HashMap::new(),
            writes: Vec::new(),
            read: HashMap::new(),
            places: HashMap::new(),
            samplers: Vec::new(),
            nodes: Vec::new(),
            seen: HashMap::new(),
            starts: Vec::new(),
            numbers: BTreeMap::new(),
            after: BTreeMap::new(),
            next: 0,
        };
        body.inside = body.reached(&body.memory.keys().map(String::as_str).collect());
        // A copy of a copy is found in the next turn.
        loop {
            let before = body.memory.len();
            for i in body.span.clone().skip(1) {
                body.local(i);
            }
            if body.memory.len() == before {
                return body;
            }
            body.inside = body.reached(&body.memory.keys().map(String::as_str).collect());
        }
    }

    fn fresh(&mut self) -> String {
        self.next += 1;
        format!("%{PREFIX}{}", self.next)
    }

    fn rhs(&self, name: &str) -> Option<(usize, &'a str)> {
        let line = *self.defs.get(name)?;
        Some((line, definition(strip_comment(self.lines[line]))?.1.trim_end()))
    }

    /// Everything that is an address computed from `roots`.
    fn reached(&self, roots: &HashSet<&str>) -> HashSet<&'a str> {
        let mut out: HashSet<&'a str> = HashSet::new();
        loop {
            let before = out.len();
            for i in self.span.clone().skip(1) {
                let Some((name, rhs)) = definition(self.lines[i]) else { continue };
                let address = rhs.starts_with("getelementptr ") || rhs.starts_with("bitcast ptr ")
                    || pointer_choice(self.lines[i]).is_some();
                if address && names(rhs).any(|name| roots.contains(name) || out.contains(name)) {
                    out.insert(name);
                }
            }
            if out.len() == before {
                return out;
            }
        }
    }

    /// A local variable is memory when everything that can write a sampler into it is understood.
    fn local(&mut self, i: usize) {
        let Some((name, rhs)) = definition(self.lines[i]).filter(|(name, _)| !self.memory.contains_key(*name)) else { return };
        let Some(ty) = rhs.strip_prefix("alloca ").and_then(|rest| parse_type(split_top_level(rest, ',')[0]).ok()) else { return };
        if !self.holds_sampler(&ty) {
            return;
        }
        let mut slots = BTreeMap::new();
        let Some(size) = self.types.size_align(&ty).map(|(size, _)| size) else { return };
        if self.slots(&ty, 0, &mut slots).is_none() {
            return;
        }
        let reached = self.reached(&HashSet::from([name]));
        let (mut writes, mut copies) = (Vec::new(), Vec::new());
        for i in self.span.clone().skip(1) {
            let line = self.lines[i];
            let rhs = definition(line).map_or(line.trim_start(), |(_, rhs)| rhs);
            let own = |text: &str| names(text).any(|used| used == name || reached.contains(used));
            if !own(rhs) || line.contains("@llvm.lifetime.") {
                continue;
            }
            if definition(line).is_some_and(|(result, _)| reached.contains(result)) || rhs.starts_with("load ") {
                continue;
            }
            // The offsets in this variable that an access of so many bytes may begin at.
            let offsets = |to: &TypedValue, size: u64, number: bool| {
                let offsets = self.offsets(to, 0, number)?.remove(name)?;
                Some((slots.keys().copied().filter(|slot| touches(&offsets, size, *slot)).collect::<Vec<_>>(), offsets))
            };
            if rhs.contains("call void @llvm.memcpy.") {
                let Some((to, from, size)) = self.copy(rhs) else { return };
                if !own(&to.1) {
                    continue;
                }
                let Some((slots, offsets)) = offsets(&to.0, size, false) else { return };
                let mut rels = BTreeSet::new();
                for slot in slots {
                    for &(at, stride) in &offsets {
                        let rel = if stride == 0 { slot as i64 - at } else { (slot as i64 - at).rem_euclid(stride) };
                        if (0..size as i64).contains(&rel) {
                            rels.insert(rel);
                        }
                    }
                }
                if rels.iter().any(|rel| rel + 8 > size as i64) {
                    return;
                }
                writes.extend(rels.into_iter().map(|rel| Write { line: i, to: to.0.clone(), rel, held: Held::From(from.clone(), rel) }));
                copies.push(i);
                continue;
            }
            let parts = split_top_level(strip_comment(rhs), ',');
            let Some(value) = parts[0].strip_prefix("store ").filter(|value| !own(value)) else { return };
            let Some(to) = parts.get(1).and_then(|to| parse_typed_value(to.trim()).ok()) else { return };
            let held = value.strip_prefix(SAMPLER).map(|value| Held::Value(value.trim().to_string()))
                .or_else(|| value.strip_prefix("i64 ").map(|value| Held::Word(value.trim().to_string())));
            let size = if held.is_some() { Some(8) } else { parse_typed_value(value).ok().and_then(|value| access_size(&value.ty)) };
            let Some((slots, offsets)) = size.and_then(|size| offsets(&to, size, held.is_none())) else { return };
            match held {
                _ if slots.is_empty() => {}
                Some(held) if slots.iter().all(|slot| covers(&offsets, *slot)) => writes.push(Write { line: i, to, rel: 0, held }),
                _ => return,
            }
        }
        self.memory.insert(name.to_string(), Memory { ty, size, slots, data: None });
        self.stores.extend(writes.iter().map(|write| write.line));
        self.writes.extend(writes);
        self.copies.extend(copies.into_iter().map(|i| (i, name.to_string())));
    }

    /// Where the samplers of a type are.
    fn slots(&self, ty: &LlType, at: u64, out: &mut BTreeMap<u64, Option<String>>) -> Option<()> {
        match self.types.resolve(ty)? {
            LlType::Ptr(2) => drop(out.insert(at, None)),
            LlType::Array(elem, n) if self.holds_sampler(elem) => {
                let stride = self.types.size_align(elem)?.0;
                for i in 0..u64::from(*n) {
                    self.slots(elem, at + i * stride, out)?;
                }
            }
            record @ (LlType::Struct(fields) | LlType::PackedStruct(fields)) => {
                for (field, offset) in fields.iter().zip(self.types.offsets(record, fields)?) {
                    self.slots(field, at + offset, out)?;
                }
            }
            _ => {}
        }
        (out.len() <= MAX_PLACES).then_some(())
    }

    fn holds_sampler(&self, ty: &LlType) -> bool {
        match self.types.resolve(ty) {
            Some(LlType::Ptr(2)) => true,
            Some(LlType::Array(elem, _)) => self.holds_sampler(elem),
            Some(LlType::Struct(fields) | LlType::PackedStruct(fields)) => fields.iter().any(|field| self.holds_sampler(field)),
            _ => false,
        }
    }

    /// The number of a sampler that is held as an `i64`.
    fn word(&mut self, value: &str, here: bool, depth: usize) -> Option<Num> {
        if matches!(value, "undef" | "poison") {
            return Some(Num::Any);
        }
        if let Some(sampler) = value.strip_prefix("ptrtoint (").and_then(|value| value.strip_suffix(" to i64)")) {
            return self.value(sampler.strip_prefix(SAMPLER)?, false, depth + 1);
        }
        let (line, rhs) = self.rhs(value)?;
        if let Some(sampler) = rhs.strip_prefix("ptrtoint ") {
            return self.value(sampler.strip_prefix(SAMPLER)?.strip_suffix(" to i64")?, here, depth + 1);
        }
        if let Some((_, choice)) = parse_choice(self.lines[line], "i64 ") {
            let here = here && matches!(choice, Choice::Select { .. });
            return self.choose((true, value.to_string(), 0, here), line, choice, depth, |body, arm| {
                body.word(arm, here, depth + 1)
            });
        }
        let load = parse_load(rhs.strip_prefix("load ")?).ok().filter(|load| load.result_ty == LlType::Int(64))?;
        self.read(line, &load.ptr, 0, false, depth + 1)
    }

    /// `memcpy`: where to, also as text, the source and the size.
    #[allow(clippy::type_complexity)]
    fn copy(&self, rhs: &str) -> Option<((TypedValue, String), TypedValue, u64)> {
        let args = split_top_level(call_arguments(rhs)?, ',');
        let pointer = |arg: &str| {
            let value = arg.find("getelementptr ").map_or(last_token(arg), |at| &arg[at..]);
            let ty = if arg.trim().starts_with(SAMPLER) { LlType::Ptr(2) } else { LlType::Ptr(0) };
            Some(TypedValue { ty, value: parse_value(value).ok()? })
        };
        let to = args.first()?;
        let size = args.get(2)?.trim().strip_prefix("i64 ")?.parse().ok()?;
        Some(((pointer(to)?, to.to_string()), pointer(args.get(1)?)?, size))
    }

    /// The variables that `delta` bytes after an address can be in, and where. An index into an inner array may leave it:
    /// the compiler folds a walk over a whole table into one. Only a `number` cannot be read there, as there is a sampler.
    fn offsets(&self, address: &TypedValue, delta: i64, number: bool) -> Option<BTreeMap<String, Offsets>> {
        let mut known: BTreeMap<String, Offsets> = BTreeMap::new();
        let mut roots = BTreeSet::new();
        let mut work = vec![(address.value.clone(), delta, 0i64)];
        while let Some((value, at, stride)) = work.pop() {
            let name = match value {
                LlValue::Undef => continue,
                LlValue::Gep(gep) => {
                    let (offset, steps) = self.offset(&gep)?;
                    if !steps.is_empty() {
                        return None;
                    }
                    work.push((gep.base.value, at.checked_add(offset)?, stride));
                    continue;
                }
                LlValue::Local(name) | LlValue::Global(name) => name,
                _ => return None,
            };
            let old = known.entry(name.clone()).or_default();
            let within = |&(from, step): &(i64, i64)| match step {
                0 => from == at && stride == 0,
                _ => (at - from) % step == 0 && stride % step == 0,
            };
            if old.iter().any(within) {
                continue;
            }
            old.push((at, stride));
            let (mut at, mut stride) = (at, stride);
            // The turns of a loop: from here on only the distance between them counts.
            if old.len() > MAX_PLACES {
                let first = old[0].0;
                stride = old.iter().fold(0, |a, (at, step)| gcd(gcd(a, *step), at - first));
                at = first;
                *old = vec![(at, stride)];
            }
            if name.starts_with('@') {
                roots.insert(name);
                continue;
            }
            let (line, rhs) = self.rhs(&name)?;
            if rhs.starts_with("alloca ") {
                roots.insert(name);
            } else if let Some(gep) = rhs.strip_prefix("getelementptr ") {
                let gep = parse_gep(gep).ok()?;
                let (offset, steps) = self.offset(&gep)?;
                // One past the end is an address too, when the way goes back from it.
                let past = i64::from(at < 0 || stride != 0);
                at = at.checked_add(offset)?;
                let mut starts = vec![at];
                for (_, step, count) in &steps {
                    if number && (1..=8).contains(count) && starts.len() <= 8 {
                        starts = starts.iter().flat_map(|at| (0..i64::from(*count) + past).map(move |i| at + i * step)).collect();
                    } else {
                        stride = gcd(stride, *step);
                    }
                }
                work.extend(starts.into_iter().map(|at| (gep.base.value.clone(), at, stride)));
            } else if let Some(source) = rhs.strip_prefix("bitcast ") {
                work.push((parse_typed_value(source.rsplit_once(" to ")?.0).ok()?.value, at, stride));
            } else {
                for arm in pointer_choice(self.lines[line])?.values() {
                    work.push((parse_value(arm).ok()?, at, stride));
                }
            }
        }
        known.retain(|name, _| roots.contains(name));
        Some(known)
    }

    /// The constant part of a step in bytes, and each run-time index with its stride.
    fn offset(&self, gep: &LlGep) -> Option<(i64, Vec<Step>)> {
        let mut ty = &gep.source_ty;
        let (mut at, mut steps) = (0i64, Vec::new());
        for (n, index) in gep.indices.iter().enumerate() {
            let mut count = 0;
            if n > 0 {
                let whole = self.types.resolve(ty)?;
                if let LlType::Struct(fields) | LlType::PackedStruct(fields) = whole {
                    let field = usize::try_from(constant(&index.value)?).ok()?;
                    at += *self.types.offsets(whole, fields)?.get(field)? as i64;
                    ty = fields.get(field)?;
                    continue;
                }
                let (LlType::Array(elem, n) | LlType::Vector(elem, n)) = whole else { return None };
                (ty, count) = (elem, *n);
            }
            let stride = self.types.size_align(ty)?.0 as i64;
            let count = if gep.inbounds { count } else { 0 };
            match constant(&index.value) {
                Some(index) => at += index.checked_mul(stride)?,
                None => steps.push((index.clone(), stride, count)),
            }
        }
        Some((at, steps))
    }

    fn sampler(&mut self, sampler: Sampler) -> Num {
        let known = self.samplers.iter().position(|known| *known == sampler);
        Num::Const(known.unwrap_or_else(|| {
            self.samplers.push(sampler);
            self.samplers.len() - 1
        }))
    }

    /// The number of a sampler. `here`: the value is computed on every way to the call that asks.
    fn value(&mut self, value: &str, here: bool, depth: usize) -> Option<Num> {
        if matches!(value, "undef" | "poison") {
            return Some(Num::Any);
        }
        if self.statics.contains(value) || self.params.get(value).is_some_and(|param| param.0) {
            return Some(self.sampler(Sampler::Value(value.to_string())));
        }
        let (line, rhs) = self.rhs(value)?;
        if let Some((_, choice)) = parse_choice(self.lines[line], SAMPLER) {
            let here = here && matches!(choice, Choice::Select { .. });
            return self.choose((true, value.to_string(), 0, here), line, choice, depth, |body, arm| {
                body.value(arm, here, depth + 1)
            });
        }
        if let Some(rest) = rhs.strip_prefix("extractvalue ") {
            let (from, path) = aggregate(rest)?;
            return self.field(from, path, here, depth + 1);
        }
        if let Some(word) = rhs.strip_prefix("inttoptr i64 ") {
            return self.word(word.split_once(" to ")?.0, here, depth + 1);
        }
        let load = parse_load(rhs.strip_prefix("load ")?).ok()?;
        if load.result_ty != LlType::Ptr(2) {
            return None;
        }
        let in_memory = names(rhs).any(|name| self.inside.contains(name) || self.memory.contains_key(name));
        if here && !in_memory && !self.is_followed(&load.ptr.value) {
            return Some(self.sampler(Sampler::Value(value.to_string())));
        }
        self.read(line, &load.ptr, 0, false, depth + 1)
    }

    /// The number of the sampler `delta` bytes after `address`, as `line` reads it. `moved`: another line does.
    fn read(&mut self, line: usize, address: &TypedValue, delta: i64, moved: bool, depth: usize) -> Option<Num> {
        if depth > MAX_DEPTH {
            return None;
        }
        if moved {
            return self.look(line, address, delta, true, depth);
        }
        if let Some(num) = self.read.get(&(line, delta)) {
            return num.clone();
        }
        let num = self.look(line, address, delta, false, depth);
        self.read.insert((line, delta), num.clone());
        num
    }

    fn look(&mut self, line: usize, address: &TypedValue, delta: i64, moved: bool, depth: usize) -> Option<Num> {
        let name = match &address.value {
            LlValue::Local(name) => name.as_str(),
            LlValue::Undef => return Some(Num::Any),
            _ => "",
        };
        if let Some((chain, holes)) = self.chain(name) {
            let ptr = render_type(&address.ty)?;
            return Some(self.sampler(Sampler::Load { ptr, chain, delta, holes }));
        }
        let Some(places) = self.offsets(address, delta, false) else {
            // An argument buffer or a table, by a condition.
            let (at, rhs) = self.rhs(name)?;
            if let Some(gep) = rhs.strip_prefix("getelementptr ") {
                let gep = parse_gep(gep).ok()?;
                let (offset, steps) = self.offset(&gep)?;
                return if steps.is_empty() { self.read(line, &gep.base, delta.checked_add(offset)?, true, depth + 1) } else { None };
            }
            if let Some(source) = rhs.strip_prefix("bitcast ") {
                return self.read(line, &parse_typed_value(source.rsplit_once(" to ")?.0).ok()?, delta, true, depth + 1);
            }
            let choice = pointer_choice(self.lines[at])?;
            return self.choose((false, name.to_string(), delta, false), at, choice, depth, |body, arm| {
                let line = body.defs.get(arm).copied().unwrap_or(body.span.start);
                body.read(line, &TypedValue { ty: address.ty.clone(), value: parse_value(arm).ok()? }, delta, true, depth + 1)
            });
        };
        let mut found: Vec<(u64, Num)> = Vec::new();
        for (root, offsets) in &places {
            let memory = self.memory.get(root)?.clone();
            let start = self.start(root);
            for (slot, sampler) in memory.slots.iter().filter(|(slot, _)| covers(offsets, **slot)) {
                let num = match sampler {
                    Some(sampler) => self.value(sampler, false, depth + 1)?,
                    // what a variable holds depends on when it is read
                    None if moved => return None,
                    None => self.reaching(root, *slot, line, depth + 1)?,
                };
                found.push((start + slot, num));
            }
        }
        if found.is_empty() || found.len() > MAX_PLACES {
            return None;
        }
        found.retain(|(_, num)| *num != Num::Any);
        let Some((_, first)) = found.first().cloned() else { return Some(Num::Any) };
        if found.iter().all(|(_, num)| *num == first) && !self.has_holes(&first) || found.len() == 1 {
            return Some(first);
        }
        let place = self.place(address)?;
        let place = self.sum(line, place, delta);
        let numbered = found.iter().all(|(place, num)| match num {
            Num::Const(k) => !self.has_holes(num) && self.numbers.get(&(place / 8)).is_none_or(|known| known == k),
            _ => false,
        });
        if !numbered {
            let mut num = found.pop()?.1;
            while let Some((at, other)) = found.pop() {
                num = self.choose_place(line, &place, at, other, num);
            }
            return Some(num);
        }
        let mut of = BTreeSet::new();
        for (place, num) in found {
            let Num::Const(sampler) = num else { return None };
            self.numbers.insert(place / 8, sampler);
            of.insert(sampler);
        }
        let (eighth, inside, index, at, name) = (self.fresh(), self.fresh(), self.fresh(), self.fresh(), self.fresh());
        // The load may be made where another sampler is chosen, with an index outside the table.
        self.after.entry(line).or_default().extend([
            format!("  {eighth} = lshr i32 {place}, 3"),
            format!("  {inside} = icmp ult i32 {eighth}, @N@"),
            format!("  {index} = select i1 {inside}, i32 {eighth}, i32 0"),
            format!("  {at} = getelementptr inbounds [@N@ x i32], ptr addrspace(2) @T@, i32 0, i32 {index}"),
            format!("  {name} = load i32, ptr addrspace(2) {at}, align 4"),
        ]);
        Some(Num::Read { name, of })
    }

    fn has_holes(&self, num: &Num) -> bool {
        matches!(num, Num::Const(k) if matches!(&self.samplers[*k], Sampler::Load { holes, .. } if !holes.is_empty()))
    }

    /// `yes` where `place` is `at`, and `no` elsewhere.
    fn choose_place(&mut self, line: usize, place: &str, at: u64, yes: Num, no: Num) -> Num {
        let (cond, name) = (self.fresh(), self.fresh());
        self.after.entry(line).or_default().push(format!("  {cond} = icmp eq i32 {place}, {at}"));
        self.nodes.push(Node { line, name, pick: Pick::Select(cond), arms: vec![yes, no] });
        Num::Node(self.nodes.len() - 1)
    }

    /// The sampler that is in `slot` of the local variable `root` when control comes to `line`.
    fn reaching(&mut self, root: &str, slot: u64, line: usize, depth: usize) -> Option<Num> {
        if depth > MAX_DEPTH {
            return None;
        }
        let mut block = self.blocks.iter().rposition(|(start, _)| *start <= line)?;
        let mut end = line;
        // Stores that may have hit another place, the last one first.
        let mut maybe = Vec::new();
        let mut num = None;
        for _ in 0..=self.blocks.len() {
            let start = self.blocks[block].0;
            'lines: for i in (start..end).rev() {
                if self.lines[i].contains("@llvm.lifetime.start") && self.marked(i) == Some(root) {
                    num = Some(Num::Any);
                    break;
                }
                if !self.stores.contains(&i) {
                    continue;
                }
                for w in (0..self.writes.len()).filter(|w| self.writes[*w].line == i) {
                    let places = self.offsets(&self.writes[w].to, self.writes[w].rel, false)?;
                    let Some(offsets) = places.get(root).filter(|offsets| covers(offsets, slot)) else { continue };
                    if places.len() == 1 && offsets.len() == 1 && offsets[0].1 == 0 {
                        num = Some(self.held(w, depth)?);
                        break 'lines;
                    }
                    maybe.push(w);
                }
            }
            if num.is_some() {
                break;
            }
            let ways = self.ways(block);
            match ways.as_slice() {
                [] => num = Some(Num::Any),
                [only] => {
                    block = *only;
                    end = self.end(block);
                    continue;
                }
                _ => {
                    let key = (false, format!("{root} {block}"), slot as i64, true);
                    if let Some(known) = self.seen.get(&key) {
                        num = Some(known.clone());
                        break;
                    }
                    let labels = ways.iter().map(|way| self.label(*way)).collect::<Option<Vec<_>>>()?;
                    let (name, node) = (self.fresh(), self.nodes.len());
                    self.nodes.push(Node { line: start, name, pick: Pick::Phi(labels), arms: Vec::new() });
                    self.seen.insert(key, Num::Node(node));
                    for way in ways {
                        let arm = self.reaching(root, slot, self.end(way) - 1, depth + 1)?;
                        self.nodes[node].arms.push(arm);
                    }
                    num = Some(Num::Node(node));
                }
            }
            break;
        }
        let mut num = num?;
        while let Some(w) = maybe.pop() {
            let held = self.held(w, depth)?;
            let Write { line, to, rel, .. } = &self.writes[w];
            let (line, to, rel) = (*line, to.clone(), *rel);
            let place = self.place(&to)?;
            let place = self.sum(line, place, rel);
            let at = self.start(root) + slot;
            num = self.choose_place(line, &place, at, held, num);
        }
        Some(num)
    }

    /// The number of the sampler that a store writes.
    fn held(&mut self, write: usize, depth: usize) -> Option<Num> {
        let line = self.writes[write].line;
        match self.writes[write].held.clone() {
            Held::Value(value) => self.value(&value, false, depth + 1),
            Held::Word(value) => self.word(&value, false, depth + 1),
            Held::From(from, rel) => self.read(line, &from, rel, false, depth + 1),
        }
    }

    /// The variable a lifetime marker is about.
    fn marked(&self, line: usize) -> Option<&'a str> {
        let name = names(self.lines[line].rsplit("ptr ").next()?).next()?;
        let cast = self.rhs(name).and_then(|(_, rhs)| rhs.strip_prefix("bitcast ptr "));
        cast.map_or(Some(name), |cast| names(cast).next())
    }

    fn end(&self, block: usize) -> usize {
        self.blocks.get(block + 1).map_or(self.span.end, |(start, _)| *start)
    }

    /// The label of a block as a phi names it.
    fn label(&self, block: usize) -> Option<String> {
        let label = match self.blocks[block].1 {
            "" => strip_comment(self.lines[self.span.start + 1]).trim_end().strip_suffix(':').filter(|label| !label.starts_with(' '))?,
            label => label,
        };
        Some(format!("%{label}"))
    }

    /// The blocks that lead to `block`, one for every edge.
    fn ways(&self, block: usize) -> Vec<usize> {
        let label = self.blocks[block].1;
        let edges = |line: &str| {
            line.match_indices("label %").filter(|(place, _)| names(&line[*place..]).next().is_some_and(|name| name[1..] == *label)).count()
        };
        if label.is_empty() {
            return Vec::new();
        }
        (0..self.blocks.len())
            .flat_map(|way| {
                let n = (self.blocks[way].0..self.end(way)).map(|i| edges(self.lines[i])).sum();
                std::iter::repeat_n(way, n)
            })
            .collect()
    }

    /// The number of the sampler in a record that is a value.
    fn field(&mut self, value: &'a str, path: Vec<&'a str>, here: bool, depth: usize) -> Option<Num> {
        if depth > MAX_DEPTH {
            return None;
        }
        if matches!(value, "undef" | "poison") {
            return Some(Num::Any);
        }
        if let Some(members) = value.strip_prefix('{').and_then(|value| value.strip_suffix('}')) {
            let (first, rest) = path.split_first()?;
            let member = operand(split_top_level(members, ',').get(first.parse::<usize>().ok()?)?)?;
            return match rest {
                [] => self.value(member, here, depth + 1),
                rest => self.field(member, rest.to_vec(), here, depth + 1),
            };
        }
        let (line, rhs) = self.rhs(value)?;
        if let Some(rest) = rhs.strip_prefix("insertvalue ") {
            let parts = split_top_level(rest, ',');
            let (into, inserted) = (operand(parts[0])?, operand(parts.get(1)?)?);
            let at: Vec<&str> = parts[2..].iter().map(|index| index.trim()).collect();
            return match path.strip_prefix(at.as_slice()) {
                Some([]) => self.value(inserted, here, depth + 1),
                Some(rest) => self.field(inserted, rest.to_vec(), here, depth + 1),
                None => self.field(into, path, here, depth + 1),
            };
        }
        if let Some(rest) = rhs.strip_prefix("extractvalue ") {
            let (from, mut outer) = aggregate(rest)?;
            outer.extend(path);
            return self.field(from, outer, here, depth + 1);
        }
        if let Some(load) = rhs.strip_prefix("load ") {
            let load = parse_load(load).ok()?;
            let mut indices = vec![TypedValue { ty: LlType::Int(32), value: LlValue::Zero }];
            for index in &path {
                indices.push(TypedValue { ty: LlType::Int(32), value: parse_value(index).ok()? });
            }
            let (delta, _) = self.offset(&LlGep { inbounds: true, source_ty: load.result_ty, base: load.ptr.clone(), indices })?;
            return self.read(line, &load.ptr, delta, false, depth + 1);
        }
        let ty = match rhs.strip_prefix("select i1 ") {
            Some(rest) => split_top_level(rest, ',').get(1)?.trim().rsplit_once(' ')?.0,
            None => rhs.strip_prefix("phi ")?.split_once(" [ ")?.0,
        };
        let (_, choice) = parse_choice(self.lines[line], &format!("{ty} "))?;
        let here = here && matches!(choice, Choice::Select { .. });
        self.choose((true, format!("{value} {}", path.join(",")), 0, here), line, choice, depth, |body, arm| {
            body.field(arm, path.clone(), here, depth + 1)
        })
    }

    /// Whether an address lies in a local variable that is not `memory`, or is one of several in the arguments.
    fn is_followed(&self, address: &LlValue) -> bool {
        let (mut work, mut seen) = (vec![address.clone()], HashSet::new());
        let (mut chosen, mut loaded) = (false, false);
        while let Some(value) = work.pop() {
            let LlValue::Local(name) = &value else { continue };
            if !seen.insert(name.clone()) {
                continue;
            }
            let Some((line, rhs)) = self.rhs(name) else { continue };
            if rhs.starts_with("alloca ") {
                return true;
            }
            if rhs.starts_with("load ") {
                loaded = true;
            } else if let Some(choice) = pointer_choice(self.lines[line]) {
                chosen = true;
                work.extend(choice.values().into_iter().filter_map(|value| parse_value(value).ok()));
            } else if let Some(gep) = rhs.strip_prefix("getelementptr ").and_then(|gep| parse_gep(gep).ok()) {
                work.push(gep.base.value);
            } else {
                work.extend(names(rhs).filter(|name| name.starts_with('%')).map(|name| LlValue::Local(name.to_string())));
            }
        }
        chosen && !loaded
    }

    fn choose(
        &mut self, key: (bool, String, i64, bool), line: usize, choice: Choice<'a>, depth: usize,
        mut arm: impl FnMut(&mut Self, &'a str) -> Option<Num>,
    ) -> Option<Num> {
        if let Some(num) = self.seen.get(&key) {
            return Some(num.clone());
        }
        if depth > MAX_DEPTH {
            return None;
        }
        let name = self.fresh();
        let node = self.nodes.len();
        let values = choice.values();
        let pick = match &choice {
            Choice::Phi(incoming) => Pick::Phi(incoming.iter().map(|(_, label)| label.to_string()).collect()),
            Choice::Select { cond, .. } => Pick::Select(cond.to_string()),
            Choice::Alias(_) => return None,
        };
        self.nodes.push(Node { line, name, pick, arms: Vec::new() });
        self.seen.insert(key, Num::Node(node));
        for value in values {
            let num = arm(self, value)?;
            self.nodes[node].arms.push(num);
        }
        Some(Num::Node(node))
    }

    /// An address as a number: a variable of this function and a constant to add.
    fn place(&mut self, address: &TypedValue) -> Option<(Option<String>, i64)> {
        let name = match &address.value {
            LlValue::Undef => return Some((None, 0)),
            LlValue::Gep(gep) => {
                let (offset, steps) = self.offset(gep)?;
                let (value, at) = self.place(&gep.base)?;
                return steps.is_empty().then_some((value, at + offset));
            }
            LlValue::Local(name) | LlValue::Global(name) => name,
            _ => return None,
        };
        if self.memory.contains_key(name) {
            return Some((None, self.start(name) as i64));
        }
        if let Some(place) = self.places.get(name) {
            return Some(place.clone());
        }
        let (line, rhs) = self.rhs(name)?;
        let place = if let Some(gep) = rhs.strip_prefix("getelementptr ") {
            let gep = parse_gep(gep).ok()?;
            let (offset, steps) = self.offset(&gep)?;
            let (mut value, at) = self.place(&gep.base)?;
            for (index, stride, _) in &steps {
                let (LlValue::Local(index), LlType::Int(bits)) = (&index.value, &index.ty) else { return None };
                let mut code = Vec::new();
                let mut index = index.clone();
                if *bits != 32 {
                    let name = self.fresh();
                    code.push(format!("  {name} = {} i{bits} {index} to i32", if *bits > 32 { "trunc" } else { "sext" }));
                    index = name;
                }
                let scaled = self.fresh();
                code.push(format!("  {scaled} = mul i32 {index}, {stride}"));
                value = Some(match value {
                    Some(value) => {
                        let sum = self.fresh();
                        code.push(format!("  {sum} = add i32 {value}, {scaled}"));
                        sum
                    }
                    None => scaled,
                });
                self.after.entry(line).or_default().extend(code);
            }
            (value, at + offset)
        } else if let Some(source) = rhs.strip_prefix("bitcast ") {
            self.place(&parse_typed_value(source.rsplit_once(" to ")?.0).ok()?)?
        } else {
            let choice = pointer_choice(self.lines[line])?;
            let chosen = self.fresh();
            self.places.insert(name.clone(), (Some(chosen.clone()), 0));
            let mut arms = Vec::new();
            for arm in choice.values() {
                let place = self.place(&TypedValue { ty: address.ty.clone(), value: parse_value(arm).ok()? })?;
                // Only a step has a constant to add, so this is not between two phis.
                arms.push(self.sum(self.defs.get(arm).copied().unwrap_or(self.span.start), place, 0));
            }
            let text = match choice {
                Choice::Phi(incoming) => {
                    let arms: Vec<String> = incoming.iter().zip(arms).map(|((_, label), arm)| format!("[ {arm}, {label} ]")).collect();
                    format!("  {chosen} = phi i32 {}", arms.join(", "))
                }
                Choice::Select { cond, .. } => format!("  {chosen} = select i1 {cond}, i32 {}, i32 {}", arms[0], arms[1]),
                Choice::Alias(_) => return None,
            };
            self.after.entry(line).or_default().push(text);
            (Some(chosen), 0)
        };
        self.places.insert(name.clone(), place.clone());
        Some(place)
    }

    /// A place and `more` bytes as an operand; the addition is made behind `line`.
    fn sum(&mut self, line: usize, (value, at): (Option<String>, i64), more: i64) -> String {
        match (value, at + more) {
            (None, at) => (at as i32).to_string(),
            (Some(value), 0) => value,
            (Some(value), at) => {
                let sum = self.fresh();
                self.after.entry(line).or_default().push(format!("  {sum} = add i32 {value}, {at}"));
                sum
            }
        }
    }

    fn start(&mut self, name: &str) -> u64 {
        if let Some((_, start)) = self.starts.iter().find(|(known, _)| known == name) {
            return *start;
        }
        let start = self.len();
        self.starts.push((name.to_string(), start));
        start
    }

    /// The bytes of all memories in use.
    fn len(&self) -> u64 {
        self.starts.last().map_or(0, |(last, start)| (start + self.memory[last].size).next_multiple_of(8))
    }

    /// The address steps from a parameter to `name`, and their run-time indices.
    fn chain(&self, name: &str) -> Option<(Vec<usize>, Vec<(String, String)>)> {
        let (mut chain, mut holes) = (Vec::new(), Vec::new());
        let mut name = name.to_string();
        while !self.params.contains_key(name.as_str()) {
            let (line, rhs) = self.rhs(&name)?;
            chain.push(line);
            let base = if let Some(gep) = rhs.strip_prefix("getelementptr ") {
                let gep = parse_gep(gep).ok()?;
                for index in &gep.indices {
                    match &index.value {
                        LlValue::Local(value) => {
                            let hole = (render_type(&index.ty)?, value.clone());
                            if !holes.contains(&hole) {
                                holes.push(hole);
                            }
                        }
                        value => drop(constant(value)?),
                    }
                }
                gep.base.value
            } else {
                parse_typed_value(rhs.strip_prefix("bitcast ")?.rsplit_once(" to ")?.0).ok()?.value
            };
            let LlValue::Local(base) = base else { return None };
            name = base;
        }
        chain.reverse();
        (!chain.is_empty() && self.params[name.as_str()].1).then_some((chain, holes))
    }

    fn text(&self, num: &Num) -> String {
        match num {
            Num::Const(value) => value.to_string(),
            Num::Node(node) => self.nodes[*node].name.clone(),
            Num::Read { name, .. } => name.clone(),
            Num::Any => "0".to_string(),
        }
    }

    /// What a number can be.
    fn reach(&self, num: &Num) -> BTreeSet<usize> {
        let (mut out, mut seen, mut work) = (BTreeSet::new(), HashSet::new(), vec![num]);
        while let Some(num) = work.pop() {
            match num {
                Num::Const(value) => drop(out.insert(*value)),
                Num::Read { of, .. } => out.extend(of),
                Num::Node(node) if seen.insert(*node) => work.extend(&self.nodes[*node].arms),
                Num::Node(_) | Num::Any => {}
            }
        }
        out
    }

    /// The run-time index `hole` of `sampler` where `num` chose it, and 0 elsewhere.
    fn index(
        &mut self, num: &Num, sampler: usize, hole: &(String, String), made: &mut HashMap<(usize, usize, String), String>,
    ) -> String {
        match num {
            Num::Const(chosen) if *chosen == sampler => hole.1.clone(),
            Num::Node(node) => {
                let key = (*node, sampler, hole.1.clone());
                if let Some(name) = made.get(&key) {
                    return name.clone();
                }
                let name = self.fresh();
                made.insert(key, name.clone());
                let arms = self.nodes[*node].arms.clone();
                let arms = arms.iter().map(|arm| self.index(arm, sampler, hole, made)).collect();
                self.choice(*node, &name, &hole.0, arms);
                name
            }
            _ => "0".to_string(),
        }
    }

    /// The choice of `node`, made between `arms`.
    fn choice(&mut self, node: usize, name: &str, ty: &str, arms: Vec<String>) {
        let Node { line, pick, .. } = &self.nodes[node];
        let text = match pick {
            Pick::Phi(labels) => {
                let arms: Vec<String> = labels.iter().zip(arms).map(|(label, arm)| format!("[ {arm}, {label} ]")).collect();
                format!("  {name} = phi {ty} {}", arms.join(", "))
            }
            Pick::Select(cond) => format!("  {name} = select i1 {cond}, {ty} {}, {ty} {}", arms[0], arms[1]),
        };
        self.after.entry(*line).or_default().push(text);
    }

    /// `Some(None)`: nothing to do here. `None`: a sampler that is not understood.
    fn rewrite(mut self, next: &mut usize) -> Option<Option<Vec<String>>> {
        self.next = *next;
        let mut calls = Vec::new();
        for i in self.span.clone().skip(1) {
            let line = self.lines[i];
            if !CALLS.iter().any(|call| line.contains(call)) {
                continue;
            }
            let args = split_top_level(call_arguments(line)?, ',');
            let Some(sampler) = args.into_iter().find(|arg| arg.trim().starts_with(SAMPLER)).map(last_token) else { continue };
            if !self.defs.contains_key(sampler) {
                continue;
            }
            let num = self.value(sampler, true, 0)?;
            let own = |only: usize| self.samplers[only] == Sampler::Value(sampler.to_string());
            if !matches!(num, Num::Const(only) if own(only)) {
                calls.push((i, sampler, num));
            }
        }
        if calls.is_empty() && self.inside.is_empty() {
            return Some(None);
        }
        for node in 0..self.nodes.len() {
            let arms = self.nodes[node].arms.iter().map(|arm| self.text(arm)).collect();
            let name = self.nodes[node].name.clone();
            self.choice(node, &name, "i32", arms);
        }
        let mut replaced: HashMap<usize, Vec<String>> = HashMap::new();
        let mut made = HashMap::new();
        for (i, sampler, num) in &calls {
            let reach = self.reach(num);
            if reach.is_empty() || reach.len() > MAX_SAMPLERS {
                return None;
            }
            let mut code = Vec::new();
            let mut leaves = Vec::new();
            for k in reach {
                let leaf = match self.samplers[k].clone() {
                    Sampler::Value(value) => value,
                    Sampler::Load { ptr, chain, delta, holes } => {
                        let indices: Vec<(String, String)> =
                            holes.iter().map(|hole| (hole.1.clone(), self.index(num, k, hole, &mut made))).collect();
                        self.load(&ptr, &chain, delta, &indices, &mut code)?
                    }
                };
                leaves.push((leaf, k));
            }
            let chosen = self.text(num);
            let number = |value: &str| {
                leaves.iter().find(|(leaf, _)| leaf == value).map_or_else(|| chosen.clone(), |(_, k)| k.to_string())
            };
            let texts: Vec<&str> = leaves.iter().map(|(leaf, _)| leaf.as_str()).collect();
            code.extend(rewrite_call(self.lines[*i], sampler, &texts, &number, &mut self.next)?);
            replaced.insert(*i, code);
        }
        self.members(&mut replaced)?;
        let dropped = self.dead(&replaced)?;
        if (self.span.start + 1..self.span.end).any(|i| !dropped.contains(&i) && self.other_view(i)) {
            return None;
        }
        *next = self.next;
        Some(Some(self.render(&replaced, &dropped)))
    }

    /// The numbers next to samplers. The compiler reads a table through a record with its padding written out, which the
    /// type of the table does not have: member 3 there is member 2 here. Such a read is addressed again by its offset.
    /// What no list of members names, as behind a choice of addresses, is read from the bytes of the table.
    fn members(&mut self, replaced: &mut HashMap<usize, Vec<String>>) -> Option<()> {
        for i in self.span.clone().skip(1) {
            let line = strip_comment(self.lines[i]);
            if line.contains("call void @llvm.memcpy.") && self.copies.contains_key(&i) {
                if let Some(code) = self.copy_members(line) {
                    replaced.insert(i, code);
                }
                continue;
            }
            let Some((result, rhs)) = definition(line) else { continue };
            let Some(load) = rhs.strip_prefix("load ").and_then(|load| parse_load(load).ok()) else { continue };
            let place = self.table_place(&load.ptr.value);
            if place.as_ref().is_some_and(|place| place.3.is_empty() || !place.0.starts_with('@')) {
                continue;
            }
            let path = place.and_then(|(root, at, steps, _)| {
                let ty = self.memory[&root].ty.clone();
                let path = self.path(&ty, u64::try_from(at).ok()?, steps, &load.result_ty)?;
                Some(format!("{}, ptr addrspace(2) {root}, i64 0{path}", table_type(&ty)?))
            });
            let code = if let Some(path) = path {
                let address = self.fresh();
                let mut parts: Vec<String> = split_top_level(rhs, ',').into_iter().map(str::to_string).collect();
                *parts.get_mut(1)? = format!(" ptr addrspace(2) {address}");
                vec![format!("  {address} = getelementptr inbounds {path}"), format!("  {result} = {}", parts.join(","))]
            } else {
                let Some(places) = access_size(&load.result_ty).and_then(|size| self.table_bytes(&load.ptr, 0, size)) else { continue };
                let mut code = Vec::new();
                self.bytes(places, &load.result_ty, Some(result), &mut code)?;
                code
            };
            replaced.insert(i, code);
        }
        Some(())
    }

    /// The place of `size` bytes in constants, when no sampler is among them.
    fn table_bytes(&mut self, address: &TypedValue, delta: i64, size: u64) -> Option<(Option<String>, i64)> {
        let places = self.offsets(address, delta, true)?;
        let known = !places.is_empty() && places.iter().all(|(root, offsets)| {
            self.memory.get(root).is_some_and(|memory| {
                memory.data.is_some() && !memory.slots.keys().any(|slot| touches(offsets, size, *slot))
            })
        });
        let (value, at) = known.then(|| self.place(address))??;
        Some((value, at + delta))
    }

    /// Reads a value of type `ty` at a place in the bytes of the constants.
    fn bytes(&mut self, (value, at): (Option<String>, i64), ty: &LlType, result: Option<&str>, code: &mut Vec<String>) -> Option<String> {
        let result = result.map_or_else(|| self.fresh(), str::to_string);
        if let LlType::Vector(elem, lanes) = ty {
            let (elem_text, text) = (render_type(elem)?, render_type(ty)?);
            let mut whole = "undef".to_string();
            for lane in 0..*lanes {
                let item = self.bytes((value.clone(), at + i64::from(lane) * access_size(elem)? as i64), elem, None, code)?;
                let next = if lane + 1 == *lanes { result.clone() } else { self.fresh() };
                code.push(format!("  {next} = insertelement {text} {whole}, {elem_text} {item}, i32 {lane}"));
                whole = next;
            }
            return Some(result);
        }
        let place = match &value {
            Some(value) if at != 0 => {
                let sum = self.fresh();
                code.push(format!("  {sum} = add i32 {value}, {at}"));
                sum
            }
            Some(value) => value.clone(),
            None => at.to_string(),
        };
        let size = access_size(ty)?;
        if size == 8 {
            let halves = LlType::Vector(Box::new(LlType::Int(32)), 2);
            let pair = self.bytes((value, at), &halves, None, code)?;
            code.push(format!("  {result} = bitcast <2 x i32> {pair} to {}", render_type(ty)?));
            return Some(result);
        }
        let (index, inside, safe, address) = (self.fresh(), self.fresh(), self.fresh(), self.fresh());
        let word = if *ty == LlType::Int(32) { result.clone() } else { self.fresh() };
        code.extend([
            format!("  {index} = lshr i32 {place}, 2"),
            format!("  {inside} = icmp ult i32 {index}, @M@"),
            format!("  {safe} = select i1 {inside}, i32 {index}, i32 0"),
            format!("  {address} = getelementptr inbounds [@M@ x i32], ptr addrspace(2) @W@, i32 0, i32 {safe}"),
            format!("  {word} = load i32, ptr addrspace(2) {address}, align 4"),
        ]);
        if size == 4 {
            if *ty != LlType::Int(32) {
                code.push(format!("  {result} = bitcast i32 {word} to {}", render_type(ty)?));
            }
            return Some(result);
        }
        let (byte, shift, low) = (self.fresh(), self.fresh(), self.fresh());
        let bits = size * 8;
        let whole = *ty == LlType::Int(bits as u32);
        let short = if whole { result.clone() } else { self.fresh() };
        code.extend([
            format!("  {byte} = and i32 {place}, 3"),
            format!("  {shift} = shl i32 {byte}, 3"),
            format!("  {low} = lshr i32 {word}, {shift}"),
            format!("  {short} = trunc i32 {low} to i{bits}"),
        ]);
        match ty {
            _ if whole => {}
            LlType::Half | LlType::BFloat => code.push(format!("  {result} = bitcast i{bits} {short} to {}", render_type(ty)?)),
            LlType::Bool => code.push(format!("  {result} = icmp ne i{bits} {short}, 0")),
            _ => return None,
        }
        Some(result)
    }

    /// A record copied out of a constant, number by number: the samplers in it are followed on their own.
    fn copy_members(&mut self, text: &str) -> Option<Vec<String>> {
        let ((to, _), from, size) = self.copy(text)?;
        let sources = self.offsets(&from, 0, false)?;
        let (root, at, steps, _) = self.table_place(&to.value)?;
        let ty = self.memory.get(&root)?.ty.clone();
        let at = u64::try_from(at).ok()?;
        let text = table_type(&ty)?;
        let mut numbers = Vec::new();
        self.numbers_of(&ty, 0, &mut numbers)?;
        let mut code = Vec::new();
        // One element stands for all that a run-time index can name.
        let stride = steps.iter().fold(0, |a, (_, step, _)| gcd(a, *step));
        if stride != 0 && size as i64 > stride {
            return None;
        }
        for (offset, leaf) in numbers {
            let wide = access_size(&leaf)?;
            if offset < at || offset + wide > at + size {
                if offset < at + size && at < offset + wide {
                    return None;
                }
                continue;
            }
            let rel = (offset - at) as i64;
            // The padding of the table is no number.
            let is_number = sources.iter().any(|(root, offsets)| {
                let Some(data) = self.memory.get(root).and_then(|memory| memory.data.as_ref()) else { return true };
                offsets.iter().any(|(from, step)| {
                    let (first, turns) = match step {
                        0 => (from + rel, 1),
                        _ => ((from + rel).rem_euclid(*step), data.len() as i64 / step + 1),
                    };
                    (0..turns).any(|turn| data.get((first + turn * step) as usize).is_some_and(Option::is_some))
                })
            });
            if !is_number {
                continue;
            }
            let place = self.table_bytes(&from, rel, wide)?;
            let value = self.bytes(place, &leaf, None, &mut code)?;
            let path = self.path(&ty, offset, steps.clone(), &leaf)?;
            let address = self.fresh();
            let kind = render_type(&leaf)?;
            code.push(format!("  {address} = getelementptr inbounds {text}, ptr {root}, i64 0{path}"));
            code.push(format!("  store {kind} {value}, ptr {address}, align {}", 1 << offset.trailing_zeros().min(3)));
        }
        Some(code)
    }

    /// The numbers in a type, by offset.
    fn numbers_of(&self, ty: &LlType, at: u64, out: &mut Vec<(u64, LlType)>) -> Option<()> {
        match self.types.resolve(ty)? {
            LlType::Ptr(2) => {}
            LlType::Ptr(_) => return None,
            LlType::Array(elem, n) => {
                let stride = self.types.size_align(elem)?.0;
                for i in 0..u64::from(*n) {
                    self.numbers_of(elem, at + i * stride, out)?;
                }
            }
            record @ (LlType::Struct(fields) | LlType::PackedStruct(fields)) => {
                for (field, offset) in fields.iter().zip(self.types.offsets(record, fields)?) {
                    self.numbers_of(field, at + offset, out)?;
                }
            }
            number => out.push((at, number.clone())),
        }
        (out.len() <= 256).then_some(())
    }

    /// The table or local variable an address lies in, the offset, the run-time steps, and the records on the way that the table does not have.
    fn table_place(&self, address: &LlValue) -> Option<(String, i64, Vec<Step>, Vec<LlType>)> {
        let (mut value, mut at, mut steps, mut sources) = (address.clone(), 0i64, Vec::new(), Vec::new());
        for _ in 0..MAX_DEPTH {
            let gep = match value {
                LlValue::Global(name) => {
                    let mut own = Vec::new();
                    self.records(&self.memory.get(&name)?.ty, &mut own)?;
                    let mut read = Vec::new();
                    for ty in &sources {
                        self.records(ty, &mut read)?;
                    }
                    read.retain(|record| !own.contains(record));
                    return Some((name, at, steps, read));
                }
                LlValue::Gep(gep) => *gep,
                LlValue::Local(name) => {
                    let (_, rhs) = self.rhs(&name)?;
                    if rhs.starts_with("alloca ") {
                        value = LlValue::Global(name);
                        continue;
                    }
                    if let Some(source) = rhs.strip_prefix("bitcast ") {
                        value = parse_typed_value(source.rsplit_once(" to ")?.0).ok()?.value;
                        continue;
                    }
                    parse_gep(rhs.strip_prefix("getelementptr ")?).ok()?
                }
                _ => return None,
            };
            let (offset, more) = self.offset(&gep)?;
            at = at.checked_add(offset)?;
            steps.extend(more);
            sources.push(gep.source_ty);
            value = gep.base.value;
        }
        None
    }

    /// Whether the address computed in `line` goes into a table through a record that numbers its members in another way.
    /// Padding at the end alone leaves the numbers as they are.
    fn other_view(&self, line: usize) -> bool {
        let Some((name, _)) = definition(self.lines[line]).filter(|(name, rhs)| rhs.starts_with("getelementptr ") && self.inside.contains(name))
        else {
            return false;
        };
        let address = LlValue::Local(name.to_string());
        let Some((root, .., others)) = self.table_place(&address) else {
            // a choice: every read of a table through it has been written anew
            return self.lines[line].contains(SAMPLER);
        };
        if !root.starts_with('@') {
            return false;
        }
        let mut own = Vec::new();
        self.records(&self.memory[&root].ty, &mut own);
        let layout = |record: &LlType| {
            let (LlType::Struct(fields) | LlType::PackedStruct(fields)) = record else { return None };
            Some((fields.clone(), self.types.offsets(record, fields)?, self.types.size_align(record)?.0))
        };
        !others.iter().all(|other| {
            own.iter().any(|own| match (layout(own), layout(other)) {
                (Some((own, places, size)), Some((other, others, whole))) => {
                    size == whole && other.starts_with(&own) && others.starts_with(&places)
                }
                _ => false,
            })
        })
    }

    /// The records in a type, names resolved.
    fn records(&self, ty: &LlType, out: &mut Vec<LlType>) -> Option<LlType> {
        Some(match self.types.resolve(ty)? {
            LlType::Array(elem, n) => LlType::Array(Box::new(self.records(elem, out)?), *n),
            record @ (LlType::Struct(fields) | LlType::PackedStruct(fields)) => {
                let fields = fields.iter().map(|field| self.records(field, out)).collect::<Option<Vec<_>>>()?;
                let whole = if matches!(record, LlType::Struct(_)) { LlType::Struct(fields) } else { LlType::PackedStruct(fields) };
                out.push(whole.clone());
                whole
            }
            other => other.clone(),
        })
    }

    /// The indices that lead to the `leaf` at `at` bytes and the run-time `steps` in `ty`.
    fn path(&self, ty: &LlType, mut at: u64, mut steps: Vec<Step>, leaf: &LlType) -> Option<String> {
        let (mut ty, mut out) = (ty, String::new());
        loop {
            ty = self.types.resolve(ty)?;
            if at == 0 && steps.is_empty() && ty == leaf {
                return Some(out);
            }
            match ty {
                LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                    let offsets = self.types.offsets(ty, fields)?;
                    // an empty member shares its offset with the next one
                    let field = offsets.iter().rposition(|offset| *offset <= at)?;
                    at -= offsets[field];
                    ty = &fields[field];
                    out.push_str(&format!(", i32 {field}"));
                }
                LlType::Array(elem, n) => {
                    let stride = self.types.size_align(elem)?.0;
                    let index = at.checked_div(stride).filter(|index| *index < u64::from(*n))?;
                    at %= stride;
                    match steps.iter().position(|(_, step, _)| *step == stride as i64) {
                        Some(step) if index == 0 => {
                            let (index, ..) = steps.remove(step);
                            let LlValue::Local(name) = &index.value else { return None };
                            out.push_str(&format!(", {} {name}", render_type(&index.ty)?));
                        }
                        Some(_) => return None,
                        None => out.push_str(&format!(", i64 {index}")),
                    }
                    ty = elem;
                }
                _ => return None,
            }
        }
    }

    /// The load of an argument-buffer sampler, made again.
    fn load(
        &mut self, ptr: &str, chain: &[usize], delta: i64, indices: &[(String, String)], code: &mut Vec<String>,
    ) -> Option<String> {
        let mut last: Option<(String, String)> = None;
        for &line in chain {
            let (name, rhs) = definition(strip_comment(self.lines[line]))?;
            let mut rhs = split_instruction_operands(rhs).join(",");
            if let Some((old, new)) = &last {
                rhs = replace_name(&rhs, old, new);
            }
            for (old, new) in indices {
                rhs = replace_name(&rhs, old, new);
            }
            let new = self.fresh();
            code.push(format!("  {new} = {rhs}"));
            last = Some((name.to_string(), new));
        }
        let mut address = last?.1;
        if delta != 0 {
            let new = self.fresh();
            code.push(format!("  {new} = getelementptr inbounds i8, {ptr} {address}, i64 {delta}"));
            address = new;
        }
        let name = self.fresh();
        code.push(format!("  {name} = load ptr addrspace(2), {ptr} {address}, align 8"));
        Some(name)
    }

    /// The pointer code nothing reads any more. `None` when a sampler is still read from memory, or its address leaves.
    fn dead(&self, replaced: &HashMap<usize, Vec<String>>) -> Option<HashSet<usize>> {
        let body = || self.span.clone().skip(1);
        let pure = |i: usize| {
            definition(self.lines[i]).is_some_and(|(_, rhs)| {
                ["getelementptr ", "bitcast ", "load ", "select ", "phi ", "insertvalue ", "extractvalue ", "inttoptr ", "ptrtoint "]
                    .iter()
                    .any(|op| rhs.starts_with(op))
            })
        };
        let marker = |i: usize| self.lines[i].contains("@llvm.lifetime.");
        let local = |i: usize| {
            definition(self.lines[i]).is_some_and(|(name, rhs)| rhs.starts_with("alloca ") && self.memory.contains_key(name))
        };
        let mut live: HashSet<usize> =
            body().filter(|i| !pure(*i) && !local(*i) && !marker(*i) && !self.stores.contains(i) && !self.copies.contains_key(i)).collect();
        live.extend(self.after.values().flatten().flat_map(|line| names(line)).filter_map(|name| self.defs.get(name)));
        let mut work: Vec<usize> = live.iter().copied().collect();
        for markers in [false, true] {
            if markers {
                // A variable that is still used keeps its lifetime, and what is copied into it.
                for (&i, root) in &self.copies {
                    if live.contains(self.defs.get(root.as_str())?) && live.insert(i) {
                        work.push(i);
                    }
                }
                for i in body().filter(|i| marker(*i)) {
                    let name = names(self.lines[i].rsplit("ptr ").next()?).next()?;
                    let cast = self.rhs(name).and_then(|(_, rhs)| rhs.strip_prefix("bitcast ptr "));
                    let root = names(cast.unwrap_or(name)).next()?;
                    if !self.memory.contains_key(root) || live.contains(self.defs.get(root)?) {
                        live.insert(i);
                        work.push(i);
                    }
                }
            }
            while let Some(i) = work.pop() {
                let old = [self.lines[i].to_string()];
                let text = replaced.get(&i).map_or(&old[..], Vec::as_slice);
                for line in text.iter().chain(self.after.get(&i).into_iter().flatten()) {
                    for def in names(line).filter_map(|name| self.defs.get(name)) {
                        if live.insert(*def) {
                            work.push(*def);
                        }
                    }
                }
            }
        }
        let understood = body().filter(|i| live.contains(i)).all(|i| {
            let line = self.lines[i];
            let rhs = definition(line).map_or(line.trim_start(), |(_, rhs)| rhs);
            !names(rhs).any(|name| self.memory.contains_key(name) || self.inside.contains(name))
                || definition(line).is_some_and(|(name, _)| self.inside.contains(name))
                || marker(i)
                || self.copies.contains_key(&i)
                || rhs.strip_prefix("load ").and_then(|load| parse_load(load).ok()).is_some_and(|load| self.apart(&load.ptr, &load.result_ty))
                || rhs.strip_prefix("store ").and_then(|store| {
                    let parts = split_top_level(store, ',');
                    Some((parse_typed_value(parts[0]).ok()?, parse_typed_value(parts.get(1)?.trim()).ok()?))
                }).is_some_and(|(value, to)| {
                    !names(&line[..line.find(',').unwrap_or(0)]).any(|name| self.inside.contains(name)) && self.apart(&to, &value.ty)
                })
        });
        understood.then(|| body().filter(|i| !live.contains(i)).collect())
    }

    /// Whether an access does not touch a sampler.
    fn apart(&self, address: &TypedValue, ty: &LlType) -> bool {
        let size = if matches!(ty, LlType::Ptr(_)) { Some(8) } else { access_size(ty) };
        match size.and_then(|size| Some((size, self.offsets(address, 0, !matches!(ty, LlType::Ptr(_) | LlType::Int(64)))?))) {
            Some((size, places)) => places.iter().all(|(root, offsets)| {
                self.memory.get(root).is_some_and(|memory| !memory.slots.keys().any(|slot| touches(offsets, size, *slot)))
            }),
            None => plain(ty),
        }
    }

    fn render(&self, replaced: &HashMap<usize, Vec<String>>, dropped: &HashSet<usize>) -> Vec<String> {
        let mut out = Vec::with_capacity(self.span.len() + 32);
        let (eighths, words) = (self.len() / 8, self.len() / 4);
        let name = format!("@{PREFIX}{}", self.next);
        let table = |name: &str, numbers: Vec<String>| {
            format!("{name} = internal unnamed_addr addrspace(2) constant [{} x i32] [{}], align 4", numbers.len(), numbers.join(", "))
        };
        let code = || replaced.iter().filter(|(i, _)| !dropped.contains(i)).flat_map(|(_, code)| code).chain(self.after.values().flatten());
        if code().any(|line| line.contains("@T@")) {
            out.push(table(&name, (0..eighths).map(|at| format!("i32 {}", self.numbers.get(&at).copied().unwrap_or(0))).collect()));
        }
        if code().any(|line| line.contains("@W@")) {
            let mut all = vec![0u8; self.len() as usize];
            for (root, start) in &self.starts {
                for (at, byte) in self.memory[root].data.iter().flat_map(|data| data.iter().enumerate()) {
                    all[*start as usize + at] = byte.unwrap_or(0);
                }
            }
            let word = |four: &[u8]| format!("i32 {}", i32::from_le_bytes([four[0], four[1], four[2], four[3]]));
            out.push(table(&format!("{name}.bytes"), all.chunks_exact(4).map(word).collect()));
        }
        let finish = |line: &str| {
            line.replace("@N@", &eighths.to_string()).replace("@T@", &name)
                .replace("@M@", &words.to_string()).replace("@W@", &format!("{name}.bytes"))
        };
        let mut behind = Vec::new();
        for i in self.span.clone() {
            match replaced.get(&i) {
                _ if dropped.contains(&i) => {}
                Some(code) => out.extend(code.iter().map(|line| finish(line))),
                None => out.push(self.lines[i].to_string()),
            }
            // The phis of a block stay together.
            let (phis, rest): (Vec<_>, Vec<_>) = self.after.get(&i).into_iter().flatten().partition(|line| line.contains(" = phi "));
            out.extend(phis.into_iter().map(|line| finish(line)));
            behind.extend(rest.into_iter().map(|line| finish(line)));
            let next = self.lines.get(i + 1).and_then(|line| definition(line));
            if !next.is_some_and(|(_, rhs)| rhs.starts_with("phi ")) {
                out.append(&mut behind);
            }
        }
        out
    }
}

fn gcd(a: i64, b: i64) -> i64 {
    if b == 0 { a.abs() } else { gcd(b, a % b) }
}

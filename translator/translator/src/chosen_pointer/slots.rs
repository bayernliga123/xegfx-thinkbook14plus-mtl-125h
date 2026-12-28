//! Only addresses of buffers can become integers. Track the local objects and all
//! their uses separately, since opaque LLVM pointers do not identify a pointee.

use super::{address, after, type_word, value, ADDRESS, SPACES};
use crate::fxhash::{HashMap, HashSet};
use crate::layout::{struct_layout_in, type_size_align_in, AirDataLayout};
use crate::native::{
    ir::LlType, local_names, parse_llvm_type_prefix as parse, split_instruction_operands as operands,
    strip_comment,
};

fn instruction(line: &str) -> (&str, &str) {
    let line = strip_comment(line).trim();
    if let Some((name, tail)) = value(line) {
        if let Some(rhs) = after(tail, "=") {
            return (name, rhs.trim_start());
        }
    }
    ("", line)
}

// The emitter checks for a real device address. Diagnose a global hidden behind
// SSA names here too, without excluding table reads unrelated to an address.
pub(super) fn check_address_sources(lines: &[String]) -> Result<(), String> {
    if !lines.iter().any(|l| l.contains("addrspace(2) @") || l.contains("addrspacecast ")) {
        return Ok(());
    }
    let mut bases = HashMap::default();
    let mut casts = Vec::new();
    for line in lines {
        let (name, rhs) = instruction(line);
        if let Some(from) = rhs.strip_prefix("ptrtoint ").and_then(super::buffer_pointer) {
            if let Some((p, _)) = value(from.1) {
                casts.push(p);
            }
        } else if rhs.starts_with("getelementptr ") {
            let parts = operands(rhs);
            if let Some((_, from)) = parts.get(1).and_then(|s| type_word(s)) {
                bases.insert(name, from.trim());
            }
        } else if let Some(from) = rhs.strip_prefix("bitcast ").or_else(|| rhs.strip_prefix("addrspacecast ")) {
            if let Some((ty, rest)) = type_word(from) {
                if let Some((p, _)) = value(rest) {
                    bases.insert(name, if SPACES.contains(&ty) { p } else { ty });
                }
            }
        }
    }
    for mut p in casts {
        for _ in 0..=bases.len() {
            if p.starts_with('@') || p.starts_with("ptr") {
                return Err(format!("chosen pointer: {p} has no device address"));
            }
            let Some(base) = bases.get(p) else { break };
            p = base;
        }
    }
    Ok(())
}

fn allocation(rhs: &str) -> Option<(&str, &str)> {
    type_word(rhs.strip_prefix("alloca ")?)
}

#[derive(Default)]
pub(super) struct Types {
    named: HashMap<String, LlType>,
    copies: HashMap<String, String>,
    pub(super) definitions: Vec<String>,
    layout: Option<AirDataLayout>,
}

impl Types {
    pub(super) fn new(ll: &str) -> Result<Self, String> {
        let mut types = Self::default();
        if ll.contains("alloca ") {
            for line in ll.lines().filter(|l| l.contains("type ")) {
                let (name, rhs) = instruction(line);
                if let Some(body) = rhs.strip_prefix("type ") {
                    if let Ok(ty) = parse(body) {
                        types.named.insert(name.into(), ty);
                    }
                }
            }
        }
        crate::layout::check_type_expansion(&types.named)?;
        Ok(types)
    }

    fn has_pointer(&self, ty: &LlType, depth: usize) -> bool {
        match ty {
            LlType::Ptr(_) => true,
            LlType::Named(name) => depth > 64 || self.named.get(name).is_some_and(|t| self.has_pointer(t, depth + 1)),
            LlType::Array(t, _) | LlType::Vector(t, _) => self.has_pointer(t, depth + 1),
            LlType::Struct(fields) | LlType::PackedStruct(fields) => fields.iter().any(|t| self.has_pointer(t, depth + 1)),
            _ => false,
        }
    }

    pub(super) fn has_slots(&self, ll: &str) -> bool {
        ll.lines().filter(|l| l.contains("alloca ")).any(|line| {
            allocation(instruction(line).1).is_some_and(|(ty, _)| parse(ty).is_ok_and(|t| self.has_pointer(&t, 0)))
        })
    }

    pub(super) fn check_layout(&mut self, ll: &str) -> Result<(), String> {
        self.layout = AirDataLayout::from_ir(ll)?;
        if let Some(line) = ll.lines().find(|l| l.trim_start().starts_with("target datalayout")) {
            for part in line.split('"').nth(1).unwrap_or("").split('-') {
                let mut spec = part.split(':');
                let ok = match spec.next() {
                    Some("p" | "p0" | "p1" | "p2") => spec.next() == Some("64") && spec.next() == Some("64"),
                    Some("i64") => spec.next() == Some("64"),
                    Some("E") => false,
                    _ => true,
                };
                if !ok {
                    return Err(format!("chosen pointer: incompatible AIR64 slot layout `{part}`"));
                }
            }
        }
        Ok(())
    }

    fn resolve<'a>(&'a self, ty: &'a LlType) -> Result<&'a LlType, String> {
        match ty {
            LlType::Named(n) => self.named.get(n).ok_or_else(|| format!("chosen pointer: unknown slot type {n}")),
            _ => Ok(ty),
        }
    }

    // Only clone named types on a path from a rewritten alloca to a pointer.
    fn local(&mut self, ty: &LlType) -> Result<String, String> {
        Ok(match ty {
            LlType::Ptr(1 | 2) => "i64".into(),
            LlType::Ptr(space) => return Err(format!("chosen pointer: local or threadgroup pointer slot (addrspace {space}) has no device address")),
            LlType::Named(n) if !self.has_pointer(ty, 0) => n.clone(),
            LlType::Named(n) => {
                if let Some(copy) = self.copies.get(n) {
                    return Ok(copy.clone());
                }
                let copy = format!("{ADDRESS}type.{}", self.copies.len());
                self.copies.insert(n.clone(), copy.clone());
                let body = self.local(&self.resolve(ty)?.clone())?;
                self.definitions.push(format!("{copy} = type {body}"));
                copy
            }
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                let fields = fields.iter().map(|t| self.local(t)).collect::<Result<Vec<_>, _>>()?;
                let s = format!("{{ {} }}", fields.join(", "));
                if matches!(ty, LlType::PackedStruct(_)) { format!("<{s}>") } else { s }
            }
            LlType::Array(elem, n) => format!("[{n} x {}]", self.local(elem)?),
            LlType::Vector(elem, n) if !self.has_pointer(elem, 0) => format!("<{n} x {}>", self.local(elem)?),
            LlType::Int(n) => format!("i{n}"),
            LlType::Float => "float".into(),
            LlType::Half => "half".into(),
            LlType::BFloat => "bfloat".into(),
            _ => return Err(format!("chosen pointer: unsupported slot type {ty:?}")),
        })
    }

    fn size(&self, ty: &LlType) -> Result<u64, String> {
        type_size_align_in(ty, &self.named, self.layout.as_ref(), 0)
            .map(|(size, _)| size)
            .ok_or_else(|| format!("chosen pointer: unknown slot layout {ty:?}"))
    }

    fn member<'a>(&'a self, ty: &'a LlType, index: &str) -> Result<&'a LlType, String> {
        match self.resolve(ty)? {
            LlType::Array(elem, _) | LlType::Vector(elem, _) => Ok(elem),
            LlType::Struct(fields) | LlType::PackedStruct(fields) => index.parse::<usize>().ok()
                .and_then(|i| fields.get(i)).ok_or_else(|| format!("chosen pointer: invalid field {index}")),
            _ => Err(format!("chosen pointer: cannot index {ty:?}")),
        }
    }

    /// The bytes before a member; `None` when the index is not a constant.
    fn start(&self, ty: &LlType, index: &str) -> Result<Option<u64>, String> {
        let Ok(i) = index.parse::<u64>() else { return Ok(None) };
        let parent = self.resolve(ty)?;
        Ok(match parent {
            LlType::Array(_, n) if *n != 0 => (self.size(parent)? / u64::from(*n)).checked_mul(i),
            LlType::Struct(fields) | LlType::PackedStruct(fields) => self.offsets(parent, fields)?.get(i as usize).copied(),
            _ => None,
        })
    }

    fn offsets(&self, ty: &LlType, fields: &[LlType]) -> Result<Vec<u64>, String> {
        struct_layout_in(fields, matches!(ty, LlType::PackedStruct(_)), &self.named, self.layout.as_ref(), 0)
            .map(|(offsets, _, _)| offsets)
            .ok_or_else(|| "chosen pointer: unknown field layout".into())
    }

    // Recover a typed path only at a real subobject boundary. Padding has no SPIR-V field.
    fn at_byte<'a>(&'a self, mut ty: &'a LlType, mut offset: u64) -> Result<(&'a LlType, String), String> {
        let mut path = String::new();
        while offset != 0 {
            if offset >= self.size(ty)? {
                return Err("chosen pointer: byte offset outside slot or in padding".into());
            }
            let parent = self.resolve(ty)?;
            match parent {
                LlType::Array(elem, n) => {
                    let stride = self.size(parent)? / u64::from(*n);
                    path.push_str(&format!(", i64 {}", offset / stride));
                    offset %= stride;
                    ty = elem;
                }
                LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                    let offsets = self.offsets(parent, fields)?;
                    let i = offsets.iter().rposition(|&start| start <= offset)
                        .ok_or("chosen pointer: missing slot field")?;
                    path.push_str(&format!(", i32 {i}"));
                    offset -= offsets[i];
                    ty = &fields[i];
                }
                _ => return Err("chosen pointer: byte offset into a partial pointer or scalar".into()),
            }
        }
        Ok((ty, path))
    }

    // Check both ends against the actual field layout, including packed and padded structs.
    fn check_prefix(&self, ty: &LlType, len: u64) -> Result<(), String> {
        let size = self.size(ty)?;
        if len == 0 || len == size {
            return Ok(());
        }
        if len > size {
            return Err("chosen pointer: copy exceeds slot subobject".into());
        }
        let ty = self.resolve(ty)?;
        match ty {
            LlType::Ptr(_) => return Err("chosen pointer: partial pointer in memcpy or memset".into()),
            LlType::Array(elem, n) => self.check_prefix(elem, len % (size / u64::from(*n)))?,
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                let offsets = self.offsets(ty, fields)?;
                for (field, offset) in fields.iter().zip(offsets) {
                    if offset < len && len - offset < self.size(field)? {
                        return self.check_prefix(field, len - offset);
                    }
                }
            }
            _ => {}
        }
        Ok(())
    }
}

fn local_ptr(arg: &str) -> Option<&str> {
    let (ty, rest) = type_word(arg)?;
    matches!(ty, "ptr" | "ptr addrspace(0)").then(|| local_names(rest).next()).flatten()
}

/// The allocation a constant step leads to, and the bytes from its start.
type Origin<'a> = (&'a str, u64);

fn check_call(
    rhs: &str, slots: &HashMap<&str, LlType>, origins: &HashMap<&str, Origin>, types: &Types,
) -> Result<(), String> {
    let escaped = || format!("chosen pointer: pointer slot escapes to a call that was not inlined: {rhs}");
    let (_, call) = rhs.split_once("call void @llvm.").ok_or_else(escaped)?;
    let (name, args) = call.split_once('(').ok_or_else(escaped)?;
    if name.starts_with("lifetime.start.") || name.starts_with("lifetime.end.") {
        return Ok(());
    }
    let args = operands(args.rsplit_once(')').ok_or_else(escaped)?.0);
    let [dst, src, len, "i1 false"] = args.as_slice() else { return Err(escaped()) };
    let len = len.split_whitespace().last().and_then(|n| n.parse().ok())
        .ok_or("chosen pointer: unknown copy length may cover a partial pointer")?;
    let slot = |arg: &str| local_ptr(arg).and_then(|n| slots.get(n)).ok_or_else(escaped);
    let ty = slot(dst)?;
    // Zeroing may run over later members of the same allocation, as long as it ends between two pointers.
    let run = (len > types.size(ty)? && name.starts_with("memset."))
        .then(|| local_ptr(dst).and_then(|n| origins.get(n)))
        .flatten()
        .and_then(|&(root, at)| Some((slots.get(root)?, at.checked_add(len)?)));
    match run {
        Some((whole, end)) => types.check_prefix(whole, end)?,
        None => types.check_prefix(ty, len)?,
    }
    if name.starts_with("memcpy.") {
        let from = slot(src)?;
        types.check_prefix(from, len)?;
        if from != ty {
            return Err("chosen pointer: incompatible memcpy slot types".into());
        }
    } else if !name.starts_with("memset.") || *src != "i8 0" {
        return Err(escaped());
    }
    Ok(())
}

fn rewrite_access(
    result: &str, rhs: &str, slots: &HashMap<&str, LlType>, types: &mut Types, next: &mut usize,
) -> Result<String, String> {
    let bad = || format!("chosen pointer: invalid local slot access or address space: {rhs}");
    let text = rhs.strip_prefix(if result.is_empty() { "store " } else { "load " }).ok_or_else(bad)?;
    let (volatile, text) = text.strip_prefix("volatile ").map_or(("", text), |s| ("volatile ", s));
    let (ty, rest) = type_word(text).ok_or_else(bad)?;
    let (stored, tail) = rest.split_once(',').ok_or_else(bad)?;
    let ptr = local_ptr(tail.split(',').next().ok_or_else(bad)?).ok_or_else(bad)?;
    let slot = slots.get(ptr).ok_or_else(bad)?;
    let accessed = parse(ty)?;
    if !SPACES.contains(&ty) && &accessed == slot {
        if types.has_pointer(slot, 0) {
            return Err(bad());
        }
        return Ok(if result.is_empty() { format!("  {rhs}") } else { format!("  {result} = {rhs}") });
    }

    // With opaque pointers the address of the first field can be the alloca itself.
    let mut out = Vec::new();
    let mut tail = tail.to_string();
    if &accessed != slot {
        let mut member = slot;
        let mut path = String::new();
        while member != &accessed {
            match types.resolve(member)? {
                LlType::Array(_, n) if *n != 0 => path.push_str(", i64 0"),
                LlType::Struct(_) | LlType::PackedStruct(_) => path.push_str(", i32 0"),
                _ => return Err(bad()),
            }
            member = types.member(member, "0")?;
        }
        let local = types.local(slot)?;
        let field = format!("{ADDRESS}{next}");
        *next += 1;
        out.push(format!("  {field} = getelementptr {local}, ptr {ptr}, i64 0{path}"));
        tail = tail.replacen(ptr, &field, 1);
    }
    if !SPACES.contains(&ty) {
        let head = if result.is_empty() { format!("store {volatile}{ty} {}", stored.trim()) } else { format!("{result} = load {volatile}{ty}") };
        out.push(format!("  {head},{tail}"));
    } else if result.is_empty() {
        let addr = address(ty, stored.trim(), &HashMap::default(), next, &mut out)?;
        out.push(format!("  store {volatile}i64 {addr},{tail}"));
    } else {
        let addr = format!("{ADDRESS}{next}");
        *next += 1;
        out.push(format!("  {addr} = load {volatile}i64,{tail}"));
        out.push(format!("  {result} = inttoptr i64 {addr} to {ty}"));
    }
    Ok(out.join("\n"))
}

// AIR64 is little endian. A pair of adjacent half stores defines all 64 bits
// without reading an uninitialized destination or overwriting an intervening use.
fn rewrite_words(
    body: &[&str], lines: &mut [String], slots: &HashMap<&str, LlType>,
    high: &HashMap<&str, &str>, handled: &mut HashSet<usize>, next: &mut usize,
) -> Result<(), String> {
    let partial = "chosen pointer: partial pointer access";
    let mut low = None;
    for (i, line) in body.iter().enumerate() {
        let (result, rhs) = instruction(line);
        if lines[i].is_empty() || rhs.is_empty() {
            continue;
        }
        let previous = low.take();
        let halves = || {
            let text = rhs.strip_prefix("store i32 ").or_else(|| rhs.strip_prefix("load i32"))?;
            let (word, tail) = text.split_once(',')?;
            if !result.is_empty() && !word.trim().is_empty() {
                return None;
            }
            let ptr = local_ptr(tail.split(',').next()?)?;
            if let Some(&base) = high.get(ptr) {
                Some((base, true, word))
            } else {
                matches!(slots.get(ptr), Some(LlType::Ptr(_))).then_some((ptr, false, word))
            }
        };
        let Some((ptr, upper, word)) = halves() else {
            if previous.is_some() || local_names(rhs).any(|n| high.contains_key(n)) {
                return Err(partial.into());
            }
            continue;
        };
        let tmp = format!("{ADDRESS}{next}");
        *next += 1;
        lines[i] = if let Some((dst, lo)) = previous {
            if !result.is_empty() || !upper || ptr != dst {
                return Err(partial.into());
            }
            format!("  {tmp} = zext i32 {word} to i64\n  {tmp}.hi = shl i64 {tmp}, 32\n  {tmp}.both = or i64 {lo}, {tmp}.hi\n  store i64 {tmp}.both, ptr {ptr}, align 1")
        } else if result.is_empty() {
            if upper {
                return Err(partial.into());
            }
            low = Some((ptr, tmp.clone()));
            format!("  {tmp} = zext i32 {word} to i64")
        } else {
            let mut out = format!("  {tmp} = load i64, ptr {ptr}, align 1\n");
            let bits = if upper {
                out.push_str(&format!("  {tmp}.hi = lshr i64 {tmp}, 32\n"));
                format!("{tmp}.hi")
            } else {
                tmp
            };
            format!("{out}  {result} = trunc i64 {bits} to i32")
        };
        handled.insert(i);
    }
    if low.is_some() {
        return Err(partial.into());
    }
    Ok(())
}

// Follow only the insertvalue chains consumed by whole local stores. Sharing a
// type with a buffer is fine, sharing a rewritten SSA value with it is not.
fn aggregate_stores(
    body: &[&str], lines: &mut [String], slots: &HashMap<&str, LlType>, types: &mut Types,
    handled: &mut HashSet<usize>, next: &mut usize,
) -> Result<(), String> {
    let mut pending = Vec::new();
    for (i, line) in body.iter().enumerate() {
        let (_, rhs) = instruction(line);
        let Some(store) = rhs.strip_prefix("store ") else { continue };
        let Some((ty, rest)) = type_word(store.strip_prefix("volatile ").unwrap_or(store)) else { continue };
        let args = operands(rest);
        let [object, dst, ..] = args.as_slice() else { continue };
        let Some(slot) = local_ptr(dst).and_then(|n| slots.get(n)) else { continue };
        if matches!(slot, LlType::Ptr(_)) || !types.has_pointer(slot, 0) || parse(ty)? != *slot {
            continue;
        }
        pending.push((*object, slot));
        lines[i] = format!("  {}", rhs.replacen(ty, &types.local(slot)?, 1));
        handled.insert(i);
    }
    if pending.is_empty() {
        return Ok(());
    }
    let defs: HashMap<_, _> = body.iter().enumerate().map(|(i, l)| {
        let (name, rhs) = instruction(l);
        (name, (i, rhs))
    }).collect();
    let mut values = HashSet::default();
    while let Some((name, ty)) = pending.pop() {
        if matches!(name, "zeroinitializer" | "undef" | "poison") || !values.insert(name) {
            continue;
        }
        let bad = || format!("chosen pointer: unsupported local aggregate value {name}");
        let &(i, rhs) = defs.get(name).ok_or_else(bad)?;
        let args = operands(rhs.strip_prefix("insertvalue ").ok_or_else(bad)?);
        let [base, object, indices @ ..] = args.as_slice() else { return Err(bad()) };
        let (agg, parent) = type_word(base).ok_or_else(bad)?;
        let (field, stored) = type_word(object).ok_or_else(bad)?;
        if parse(agg)? != *ty || indices.is_empty() {
            return Err(bad());
        }
        let mut member = ty;
        for index in indices {
            member = types.member(member, index)?;
        }
        if parse(field)? != *member || (!SPACES.contains(&field) && types.has_pointer(member, 0)) {
            return Err(bad());
        }
        let mut out = Vec::new();
        let object = if SPACES.contains(&field) {
            let addr = address(field, stored.trim(), &HashMap::default(), next, &mut out)?;
            format!("i64 {addr}")
        } else {
            object.to_string()
        };
        pending.push((parent.trim(), ty));
        let local = types.local(ty)?;
        out.push(format!("  {name} = insertvalue {local}{parent}, {object}, {}", indices.join(", ")));
        lines[i] = out.join("\n");
        handled.insert(i);
    }
    for (i, line) in body.iter().enumerate() {
        if !handled.contains(&i) && local_names(instruction(line).1).any(|n| values.contains(n)) {
            return Err(format!("chosen pointer: local aggregate escapes its slot: {line}"));
        }
    }
    Ok(())
}

// The chosen object is a Function pointer. Carry its condition instead, then
// execute just one access at the original program point, even for stores.
fn guard_accesses(
    body: &[&str], slots: &HashMap<&str, LlType>, next: &mut usize,
) -> Result<Option<Vec<String>>, String> {
    let mut picks = HashMap::default();
    let mut changes = HashMap::default();
    let entry: HashSet<_> = body.iter().take_while(|l| !super::is_terminator(l))
        .map(|l| instruction(l).0).collect();
    for (i, line) in body.iter().enumerate() {
        let (name, rhs) = instruction(line);
        let (arms, test) = if let Some(rest) = rhs.strip_prefix("select i1 ") {
            let parts = operands(rest);
            let [cond, left, right] = parts.as_slice() else { continue };
            let (Some(a), Some(b)) = (local_ptr(left), local_ptr(right)) else { continue };
            ([a, b], format!("select i1 {cond}, i1 true, i1 false"))
        } else if let Some(rest) = rhs.strip_prefix("phi ptr ") {
            let parts = operands(rest);
            let [left, right] = parts.as_slice() else { continue };
            let arm = |text| {
                let (p, tail) = value(after(text, "[")?)?;
                let (label, _) = value(after(tail, ",")?)?;
                // An arm defined only on its incoming edge cannot be used in the join.
                entry.contains(p).then_some((p, label))
            };
            let (Some((a, x)), Some((b, y))) = (arm(*left), arm(*right)) else { continue };
            ([a, b], format!("phi i1 [ true, {x} ], [ false, {y} ]"))
        } else {
            continue;
        };
        if slots.contains_key(arms[0]) && slots.get(arms[0]) == slots.get(arms[1]) {
            changes.insert(i, format!("  {name} = {test}"));
            picks.insert(name, (name, arms.map(String::from)));
        }
    }
    if picks.is_empty() {
        return Ok(None);
    }

    let mut split = HashMap::default();
    let mut block = None;
    for (i, line) in body.iter().enumerate() {
        if let Some(label) = super::label(line) {
            block = Some(label);
        }
        let (name, rhs) = instruction(line);
        let mut uses = local_names(rhs).filter(|s| picks.contains_key(s));
        let Some(ptr) = uses.next() else { continue };
        let bad = || format!("chosen pointer: unsupported selected slot use: {rhs}");
        if uses.next().is_some() {
            return Err(bad());
        }
        let (cond, [a, b]) = &picks[ptr];
        let cond = *cond;
        let (op, tail) = rhs.rsplit_once(", ptr ").ok_or_else(bad)?;
        let suffix = tail.strip_prefix(ptr).filter(|s| s.is_empty() || s.starts_with(',')).ok_or_else(bad)?;
        let id = format!("{ADDRESS}{next}");
        *next += 1;
        let text = if op.starts_with("getelementptr ") {
            let both = format!("  {name} = {op}, ptr {a}{suffix}\n  {id} = {op}, ptr {b}{suffix}");
            picks.insert(name, (cond, [name.into(), id]));
            both
        } else {
            let (x, y, merge) = if let Some(ty) = op.strip_prefix("load ") {
                let ty = ty.strip_prefix("volatile ").unwrap_or(ty).trim_end();
                if !SPACES.contains(&ty) { return Err(bad()); }
                (format!("{id}.x = "), format!("{id}.y = "),
                    format!("\n  {name} = phi {ty} [ {id}.x, {id}.a ], [ {id}.y, {id}.b ]"))
            } else if let Some(stored) = op.strip_prefix("store ") {
                if super::buffer_pointer(stored.strip_prefix("volatile ").unwrap_or(stored)).is_none() {
                    return Err(bad());
                }
                (String::new(), String::new(), String::new())
            } else {
                return Err(bad());
            };
            let label = &id[1..];
            if let Some(block) = block {
                split.insert(block, format!("{label}.end"));
            } else if body.iter().any(|l| l.contains(" = phi ")) {
                return Err("chosen pointer: unnamed predecessor of guarded slot access".into());
            }
            format!("  br i1 {cond}, label {id}.a, label {id}.b
{label}.a:
  {x}{op}, ptr {a}{suffix}
  br label {id}.end
{label}.b:
  {y}{op}, ptr {b}{suffix}
  br label {id}.end
{label}.end:{merge}")
        };
        changes.insert(i, text);
    }
    let mut out = Vec::new();
    for (i, line) in body.iter().enumerate() {
        if !changes.contains_key(&i) && local_names(instruction(line).1).any(|n| picks.contains_key(n)) {
            return Err(format!("chosen pointer: unhandled selected slot use: {line}"));
        }
        let text = changes.get(&i).map_or(*line, String::as_str);
        for line in text.lines() {
            let mut line = line.to_string();
            if line.contains(" = phi ") {
                for (&before, after) in &split {
                    line = crate::native::relabel_phi_preds(&line, Some(before), after);
                }
            }
            out.push(line);
        }
    }
    Ok(Some(out))
}

pub(super) fn lower(body: &[&str], types: &mut Types, next: &mut usize) -> Result<Vec<String>, String> {
    let mut slots = HashMap::default();
    let mut origins: HashMap<&str, Origin> = HashMap::default();
    let mut lines: Vec<_> = body.iter().map(|line| line.to_string()).collect();
    for (i, line) in body.iter().enumerate() {
        let (name, rhs) = instruction(line);
        let Some((text, tail)) = allocation(rhs) else { continue };
        let ty = parse(text)?;
        if !types.has_pointer(&ty, 0) {
            continue;
        }
        if tail.contains("addrspace(") {
            return Err(format!("chosen pointer: non-local slot allocation {rhs}"));
        }
        let (ty, tail) = if let Some(count) = after(tail, ",").map(str::trim_start).filter(|s| s.starts_with('i')) {
            let (_, rest) = type_word(count).ok_or("chosen pointer: invalid slot count")?;
            let (n, tail) = value(rest).ok_or("chosen pointer: missing slot count")?;
            let n = n.parse::<u32>().ok().filter(|&n| n != 0)
                .ok_or("chosen pointer: unsupported variable or empty slot allocation")?;
            (LlType::Array(Box::new(ty), n), tail)
        } else {
            (ty, tail)
        };
        let local = types.local(&ty)?;
        lines[i] = format!("  {name} = alloca {local}{tail}");
        slots.insert(name, ty);
        origins.insert(name, (name, 0));
    }
    if slots.is_empty() {
        return Ok(lines);
    }

    // Discover aliases before checking escapes, even when a use precedes its definition in file order.
    let mut aliases = HashSet::default();
    let mut high = HashMap::default();
    loop {
        let before = slots.len();
        for (i, line) in body.iter().enumerate() {
            let (name, rhs) = instruction(line);
            if name.is_empty() || slots.contains_key(name) {
                continue;
            }
            if let Some(rest) = rhs.strip_prefix("getelementptr ") {
                let rest = rest.strip_prefix("inbounds ").unwrap_or(rest);
                let args = operands(rest);
                let [source, base, first, indices @ ..] = args.as_slice() else { continue };
                let Some(ptr) = local_ptr(base) else { continue };
                let Some(base) = slots.get(ptr) else { continue };
                let index = first.split_whitespace().last().unwrap_or("");
                if *source == "i8" && indices.is_empty() {
                    let offset = index.parse().map_err(|_| "chosen pointer: dynamic byte offset into a slot")?;
                    if matches!(base, LlType::Ptr(_)) && offset == 4 {
                        high.insert(name, ptr);
                        aliases.insert(i);
                        lines[i].clear();
                        continue;
                    }
                    let (field, path) = types.at_byte(base, offset)?;
                    let field = field.clone();
                    let local = types.local(base)?;
                    lines[i] = format!("  {name} = getelementptr {local}, ptr {ptr}, i64 0{path}");
                    slots.insert(name, field);
                    if let Some((root, at)) = origins.get(ptr).and_then(|&(root, at)| Some((root, at.checked_add(offset)?))) {
                        origins.insert(name, (root, at));
                    }
                    aliases.insert(i);
                    continue;
                }
                let source_ty = parse(source)?;
                if let LlType::Array(elem, _) = base {
                    if **elem == source_ty && indices.is_empty() {
                        let local = types.local(base)?;
                        lines[i] = format!("  {name} = getelementptr {local}, ptr {ptr}, i64 0, {first}");
                        slots.insert(name, source_ty);
                        aliases.insert(i);
                        continue;
                    }
                }
                if &source_ty != base || index != "0" {
                    return Err(format!("chosen pointer: unsupported slot GEP: {rhs}"));
                }
                let mut ty = base;
                let mut origin = origins.get(ptr).copied();
                for index in indices {
                    let index = index.split_whitespace().last().unwrap_or("");
                    let step = types.start(ty, index)?;
                    origin = origin.zip(step).and_then(|((root, at), step)| Some((root, at.checked_add(step)?)));
                    ty = types.member(ty, index)?;
                }
                let ty = ty.clone();
                let local = types.local(base)?;
                lines[i] = format!("  {name} = {}", rhs.replacen(*source, &local, 1));
                slots.insert(name, ty);
                if let Some(origin) = origin {
                    origins.insert(name, origin);
                }
            } else if let Some((from, "ptr")) = rhs.strip_prefix("bitcast ").and_then(|s| s.split_once(" to ")) {
                let Some(ty) = local_ptr(from).and_then(|n| slots.get(n)) else { continue };
                slots.insert(name, ty.clone());
                if let Some(&origin) = local_ptr(from).and_then(|n| origins.get(n)) {
                    origins.insert(name, origin);
                }
            } else {
                continue;
            }
            aliases.insert(i);
        }
        if before == slots.len() {
            break;
        }
    }
    if let Some(guarded) = guard_accesses(body, &slots, next)? {
        let guarded: Vec<_> = guarded.iter().map(String::as_str).collect();
        return lower(&guarded, types, next);
    }
    rewrite_words(body, &mut lines, &slots, &high, &mut aliases, next)?;
    aggregate_stores(body, &mut lines, &slots, types, &mut aliases, next)?;
    for (i, line) in body.iter().enumerate() {
        let (result, rhs) = instruction(line);
        if aliases.contains(&i) || !local_names(rhs).any(|n| slots.contains_key(n)) {
            continue;
        }
        if rhs.starts_with("store ") || rhs.starts_with("load ") {
            lines[i] = rewrite_access(result, rhs, &slots, types, next)?;
        } else if rhs.contains("call ") {
            check_call(rhs, &slots, &origins, types)?;
        } else {
            return Err(format!("chosen pointer: unsupported use of local slot: {rhs}"));
        }
    }
    Ok(lines)
}

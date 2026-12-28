//! Reads of constant record tables by byte offset, written as reads of their members.
//!
//! The compiler takes a record out of a constant table in slices: loads through `i8` steps, and copies that
//! start and end inside the record. A table holds zeros in its padding, so every such read is a set of member
//! loads and zeros. The destination of a copy is then written byte by byte.

use super::ir::{LlType, LlValue, TypedValue};
use super::lex::{instruction_without_attachments, split_top_level, strip_comment};
use super::parse::{parse_gep, parse_type, parse_typed_value};
use super::render::render_type;
use crate::fxhash::{HashMap, HashSet};
use crate::layout::{self, AirDataLayout};

struct Types {
    named: HashMap<String, LlType>,
    layout: Option<AirDataLayout>,
}

impl Types {
    fn resolve<'b>(&'b self, mut ty: &'b LlType) -> Option<&'b LlType> {
        for _ in 0..=self.named.len() {
            let LlType::Named(name) = ty else { return Some(ty) };
            ty = self.named.get(name)?;
        }
        None
    }

    fn size(&self, ty: &LlType) -> Option<u64> {
        let (size, align) = layout::type_size_align_in(ty, &self.named, self.layout.as_ref(), 0)?;
        size.checked_next_multiple_of(align)
    }

    /// The kinds of value a read or a write can be cut into bytes and put together again.
    fn plain(ty: &LlType) -> bool {
        matches!(ty, LlType::Int(8 | 16 | 32 | 64) | LlType::Float | LlType::Half)
    }

    fn members(&self, ty: &LlType, fields: &[LlType]) -> Option<Vec<u64>> {
        let packed = matches!(ty, LlType::PackedStruct(_));
        Some(layout::struct_layout_in(fields, packed, &self.named, self.layout.as_ref(), 0)?.0)
    }

    /// The offset and type one index further into `ty`; an index may run past an array, into padding.
    fn step(&self, ty: &LlType, index: u64) -> Option<(u64, LlType)> {
        match self.resolve(ty)? {
            record @ (LlType::Struct(fields) | LlType::PackedStruct(fields)) => {
                let at = usize::try_from(index).ok()?;
                Some((*self.members(record, fields)?.get(at)?, fields.get(at)?.clone()))
            }
            LlType::Array(elem, _) | LlType::Vector(elem, _) => {
                Some((index.checked_mul(self.size(elem)?)?, (**elem).clone()))
            }
            _ => None,
        }
    }

    /// The scalars of `ty` at `at` that lie in `lo..hi`, each with its offset and the indices that reach it.
    fn scalars(
        &self, ty: &LlType, at: u64, (lo, hi): (u64, u64), path: &mut Vec<String>,
        out: &mut Vec<(u64, u64, LlType, Vec<String>)>,
    ) -> Option<()> {
        let size = self.size(ty)?;
        if at >= hi || at + size <= lo {
            return Some(());
        }
        match self.resolve(ty)? {
            record @ (LlType::Struct(fields) | LlType::PackedStruct(fields)) => {
                for (index, (offset, field)) in self.members(record, fields)?.into_iter().zip(fields).enumerate() {
                    path.push(format!("i32 {index}"));
                    self.scalars(field, at + offset, (lo, hi), path, out)?;
                    path.pop();
                }
            }
            LlType::Array(elem, count) | LlType::Vector(elem, count) => {
                let stride = self.size(elem)?;
                if stride == 0 || *count > 4096 {
                    return None;
                }
                for index in 0..u64::from(*count) {
                    path.push(format!("i64 {index}"));
                    self.scalars(elem, at + index * stride, (lo, hi), path, out)?;
                    path.pop();
                }
            }
            leaf @ (LlType::Int(8 | 16 | 32 | 64) | LlType::Float | LlType::Half) => {
                // A read that cuts a scalar in two is left alone.
                if at < lo || at + size > hi {
                    return None;
                }
                out.push((at, size, leaf.clone(), path.clone()));
            }
            _ => return None,
        }
        Some(())
    }
}

/// One index from a table towards the address: how it was written, what it reaches, and how far into its
/// parent that is (unknown for a run-time number).
#[derive(Clone)]
struct Step {
    index: String,
    ty: LlType,
    offset: Option<u64>,
}

#[derive(Clone)]
struct Address {
    table: String,
    steps: Vec<Step>,
    /// Bytes past what the steps reach.
    offset: u64,
    by_bytes: bool,
}

struct Reads<'a> {
    types: &'a Types,
    tables: HashMap<String, LlType>,
    known: HashMap<String, Address>,
    out: Vec<String>,
    next: usize,
    /// Results of loads that lay wholly in a gap, and those of them that came from a local.
    gaps: HashSet<String>,
    unknown: HashSet<String>,
}

fn constant(value: &TypedValue) -> Option<i64> {
    match value.value {
        LlValue::Int(n) => i64::try_from(n).ok(),
        LlValue::SignedInt(n) => Some(n),
        LlValue::Zero => Some(0),
        _ => None,
    }
}

/// The last word of a call argument: its value, unless that is a constant expression.
fn operand(argument: &str) -> &str {
    match argument.find("getelementptr") {
        Some(at) => &argument[at..],
        None => argument.rsplit(' ').next().unwrap_or(argument),
    }
}

fn space(argument: &str) -> String {
    match argument.split_once("addrspace(") {
        Some((_, rest)) if argument.starts_with("ptr addrspace(") => {
            format!("ptr addrspace({})", rest.split(')').next().unwrap_or("0"))
        }
        _ => "ptr".to_string(),
    }
}

impl Reads<'_> {
    fn fresh(&mut self) -> String {
        self.next += 1;
        format!("%air.cread.{}", self.next)
    }

    fn emit(&mut self, text: String) -> String {
        let name = self.fresh();
        self.out.push(format!("  {name} = {text}"));
        name
    }

    fn declared(&self, address: &Address) -> Option<&LlType> {
        self.tables.get(&address.table)
    }

    fn reached<'b>(&'b self, address: &'b Address) -> Option<&'b LlType> {
        match address.steps.last() {
            Some(step) => Some(&step.ty),
            None => self.declared(address),
        }
    }

    fn push(&self, address: &mut Address, index: &TypedValue) -> Option<()> {
        let ty = self.types.resolve(self.reached(address)?)?;
        if let LlValue::Local(local) = &index.value {
            let LlType::Array(elem, _) = ty else { return None };
            if address.offset != 0 {
                return None;
            }
            let index = format!("{} {local}", render_type(&index.ty)?);
            let ty = (**elem).clone();
            address.steps.push(Step { index, ty, offset: None });
            return Some(());
        }
        let number = u64::try_from(constant(index)?).ok()?;
        let width = match ty {
            LlType::Struct(_) | LlType::PackedStruct(_) => 32,
            _ => 64,
        };
        let inside = match ty {
            LlType::Array(_, count) | LlType::Vector(_, count) => number < u64::from(*count),
            _ => true,
        };
        let (offset, ty) = self.types.step(ty, number)?;
        if inside && address.offset == 0 {
            address.steps.push(Step { index: format!("i{width} {number}"), ty, offset: Some(offset) });
        } else {
            address.offset = address.offset.checked_add(offset)?;
        }
        Some(())
    }

    /// The address a `getelementptr` computes, when it stays a known distance into a part of a table.
    fn gep(&self, text: &str) -> Option<Address> {
        let gep = parse_gep(text).ok()?;
        let (first, rest) = gep.indices.split_first()?;
        let mut address = match &gep.base.value {
            LlValue::Global(name) if gep.base.ty == LlType::Ptr(2) => {
                let declared = self.tables.get(name)?;
                if self.types.resolve(&gep.source_ty)? != self.types.resolve(declared)? || constant(first)? != 0 {
                    return None;
                }
                Address { table: name.clone(), steps: Vec::new(), offset: 0, by_bytes: false }
            }
            LlValue::Local(name) => {
                let mut address = self.known.get(name)?.clone();
                let stride = self.types.size(&gep.source_ty)?;
                address.offset = address.offset.checked_add(u64::try_from(constant(first)?).ok()?.checked_mul(stride)?)?;
                address.by_bytes |= gep.source_ty == LlType::Int(8);
                if !rest.is_empty() && (address.offset != 0 || self.types.resolve(self.reached(&address)?)? != self.types.resolve(&gep.source_ty)?) {
                    return None;
                }
                address
            }
            _ => return None,
        };
        for index in rest {
            self.push(&mut address, index)?;
        }
        Some(address)
    }

    fn address(&self, value: &str) -> Option<Address> {
        if value.starts_with("getelementptr") {
            return self.gep(value.trim_start_matches("getelementptr").trim_start());
        }
        if let Some(address) = self.known.get(value).filter(|_| !value.starts_with('@')) {
            return Some(address.clone());
        }
        self.tables.get(value)?;
        Some(Address { table: value.to_string(), steps: Vec::new(), offset: 0, by_bytes: false })
    }

    /// The same address seen from the smallest part that holds `len` bytes from it.
    fn holding(&self, address: &Address, len: u64) -> Option<Address> {
        let mut address = address.clone();
        while address.offset.checked_add(len)? > self.types.size(self.reached(&address)?)? {
            let step = address.steps.pop()?;
            address.offset = address.offset.checked_add(step.offset?)?;
        }
        Some(address)
    }

    /// A pointer to one scalar member of what `address` reaches, in a table or a local.
    fn pointer(&mut self, address: &Address, path: &[String]) -> Option<(&'static str, String)> {
        let source = render_type(self.declared(address)?)?;
        let mut indices = vec!["i64 0".to_string()];
        indices.extend(address.steps.iter().map(|step| step.index.clone()));
        indices.extend_from_slice(path);
        let space = if address.table.starts_with('@') { "ptr addrspace(2)" } else { "ptr" };
        let text = format!("getelementptr inbounds {source}, {space} {}, {}", address.table, indices.join(", "));
        Some((space, self.emit(text)))
    }

    fn member(&mut self, address: &Address, ty: &str, path: &[String]) -> Option<String> {
        let (space, pointer) = self.pointer(address, path)?;
        Some(self.emit(format!("load {ty}, {space} {pointer}, align 1")))
    }

    /// The value of a scalar read at `address`: its own member, or members and zeros put together.
    fn scalar(&mut self, address: &Address, ty: &LlType, skip: u64) -> Option<String> {
        let text = render_type(ty)?;
        let size = self.types.size(ty)?;
        let mut address = address.clone();
        address.offset = address.offset.checked_add(skip)?;
        let address = self.holding(&address, size)?;
        let (offset, record) = (address.offset, self.reached(&address)?.clone());
        let mut parts = Vec::new();
        self.types.scalars(&record, 0, (offset, offset + size), &mut Vec::new(), &mut parts)?;
        // A constant table holds zeros between its members; a local may hold anything there.
        let covered = parts.iter().map(|part| part.1).sum::<u64>();
        if !Types::plain(ty) || (!address.table.starts_with('@') && covered != size && covered != 0) {
            return None;
        }
        if let [(at, _, leaf, path)] = parts.as_slice() {
            if *at == offset && leaf == ty {
                return self.member(&address, &text, path);
            }
        }
        let wide = format!("i{}", size * 8);
        let mut total: Option<String> = None;
        for (at, part_size, leaf, path) in parts {
            let leaf_text = render_type(&leaf)?;
            let mut value = self.member(&address, &leaf_text, &path)?;
            let integer = format!("i{}", part_size * 8);
            if leaf_text != integer {
                value = self.emit(format!("bitcast {leaf_text} {value} to {integer}"));
            }
            if integer != wide {
                value = self.emit(format!("zext {integer} {value} to {wide}"));
            }
            if at != offset {
                value = self.emit(format!("shl {wide} {value}, {}", (at - offset) * 8));
            }
            total = Some(match total {
                Some(low) => self.emit(format!("or {wide} {low}, {value}")),
                None => value,
            });
        }
        let total = total.unwrap_or_else(|| "0".to_string());
        if text == wide {
            return Some(total);
        }
        Some(self.emit(format!("bitcast {wide} {total} to {text}")))
    }

    fn in_gap(&self, address: &Address, size: u64) -> Option<bool> {
        let address = self.holding(address, size)?;
        let mut parts = Vec::new();
        let range = (address.offset, address.offset + size);
        self.types.scalars(self.reached(&address)?, 0, range, &mut Vec::new(), &mut parts)?;
        Some(parts.is_empty())
    }

    fn load(&mut self, result: &str, ty: &LlType, address: &Address) -> Option<()> {
        let text = render_type(ty)?;
        let value = match ty {
            LlType::Vector(elem, lanes) => {
                let elem_text = render_type(elem)?;
                let stride = self.types.size(elem)?;
                let mut vector = "poison".to_string();
                for lane in 0..*lanes {
                    let value = self.scalar(address, elem, u64::from(lane) * stride)?;
                    vector = self.emit(format!("insertelement {text} {vector}, {elem_text} {value}, i32 {lane}"));
                }
                vector
            }
            _ => self.scalar(address, ty, 0)?,
        };
        if self.in_gap(address, self.types.size(ty)?)? {
            self.gaps.insert(result.to_string());
            if !address.table.starts_with('@') {
                self.unknown.insert(result.to_string());
            }
        }
        self.out.push(format!("  {result} = select i1 true, {text} {value}, {text} {value}"));
        Some(())
    }

    /// A scalar written `skip` bytes past `address`: into its own member, or cut up over members.
    fn put(&mut self, value: &str, ty: &LlType, address: &Address, skip: u64) -> Option<()> {
        let text = render_type(ty)?;
        let size = self.types.size(ty)?;
        let mut address = address.clone();
        address.offset = address.offset.checked_add(skip)?;
        let address = self.holding(&address, size)?;
        let (offset, record) = (address.offset, self.reached(&address)?.clone());
        let mut parts = Vec::new();
        self.types.scalars(&record, 0, (offset, offset + size), &mut Vec::new(), &mut parts)?;
        // Padding moved into padding is dropped.
        if parts.is_empty() && (value == "0" || self.gaps.contains(value)) {
            return Some(());
        }
        if !Types::plain(ty) || parts.iter().map(|part| part.1).sum::<u64>() != size {
            return None;
        }
        if let [(at, _, leaf, path)] = parts.as_slice() {
            if *at == offset && leaf == ty {
                let (space, pointer) = self.pointer(&address, path)?;
                self.out.push(format!("  store {text} {value}, {space} {pointer}, align 1"));
                return Some(());
            }
        }
        let wide = format!("i{}", size * 8);
        let whole = if text == wide { value.to_string() } else { self.emit(format!("bitcast {text} {value} to {wide}")) };
        for (at, part_size, leaf, path) in parts {
            let leaf_text = render_type(&leaf)?;
            let integer = format!("i{}", part_size * 8);
            let mut part = whole.clone();
            if at != offset {
                part = self.emit(format!("lshr {wide} {part}, {}", (at - offset) * 8));
            }
            if integer != wide {
                part = self.emit(format!("trunc {wide} {part} to {integer}"));
            }
            if leaf_text != integer {
                part = self.emit(format!("bitcast {integer} {part} to {leaf_text}"));
            }
            let (space, pointer) = self.pointer(&address, &path)?;
            self.out.push(format!("  store {leaf_text} {part}, {space} {pointer}, align 1"));
        }
        Some(())
    }

    fn store(&mut self, value: &str, ty: &LlType, address: &Address) -> Option<()> {
        match ty {
            LlType::Vector(elem, lanes) => {
                let text = render_type(ty)?;
                let stride = self.types.size(elem)?;
                for lane in 0..*lanes {
                    let item = self.emit(format!("extractelement {text} {value}, i32 {lane}"));
                    self.put(&item, elem, address, u64::from(lane) * stride)?;
                }
                Some(())
            }
            _ => self.put(value, ty, address, 0),
        }
    }

    fn copy(&mut self, destination: &str, from: &Address, len: u64) -> Option<()> {
        if len > 4096 {
            return None;
        }
        let from = &self.holding(from, len)?;
        let record = self.reached(from)?.clone();
        let end = from.offset.checked_add(len)?;
        let mut parts = Vec::new();
        self.types.scalars(&record, 0, (from.offset, end), &mut Vec::new(), &mut parts)?;
        // Into a local record laid out the same way, member by member.
        let local = self.known.get(operand(destination)).filter(|a| !a.table.starts_with('@')).cloned();
        if let Some(to) = local.and_then(|to| self.holding(&to, len)) {
            let mut into = Vec::new();
            let record = self.reached(&to)?.clone();
            let same = self.types.scalars(&record, 0, (to.offset, to.offset + len), &mut Vec::new(), &mut into).is_some()
                && into.len() == parts.len()
                && into.iter().zip(&parts).all(|(a, b)| a.0 - to.offset == b.0 - from.offset && a.2 == b.2);
            if same {
                for ((_, _, leaf, into_path), (_, _, _, path)) in into.into_iter().zip(parts) {
                    let leaf = render_type(&leaf)?;
                    let value = self.member(from, &leaf, &path)?;
                    let (space, pointer) = self.pointer(&to, &into_path)?;
                    self.out.push(format!("  store {leaf} {value}, {space} {pointer}, align 1"));
                }
                return Some(());
            }
        }
        let (to, space) = (operand(destination).to_string(), space(destination));
        let mut bytes = vec!["0".to_string(); usize::try_from(len).ok()?];
        for (at, part_size, leaf, path) in parts {
            let leaf_text = render_type(&leaf)?;
            let mut value = self.member(from, &leaf_text, &path)?;
            let integer = format!("i{}", part_size * 8);
            if leaf_text != integer {
                value = self.emit(format!("bitcast {leaf_text} {value} to {integer}"));
            }
            for byte in 0..part_size {
                let mut part = value.clone();
                if byte != 0 {
                    part = self.emit(format!("lshr {integer} {part}, {}", byte * 8));
                }
                if part_size != 1 {
                    part = self.emit(format!("trunc {integer} {part} to i8"));
                }
                bytes[(at - from.offset + byte) as usize] = part;
            }
        }
        for (at, value) in bytes.into_iter().enumerate() {
            let pointer = self.emit(format!("getelementptr inbounds i8, {space} {to}, i64 {at}"));
            self.out.push(format!("  store i8 {value}, {space} {pointer}, align 1"));
        }
        Some(())
    }

    /// One instruction: `true` when it was replaced.
    fn line(&mut self, code: &str) -> bool {
        let code = code.trim_start();
        if let Some((result, rest)) = code.split_once(" = ") {
            if let Some(ty) = rest.strip_prefix("alloca ") {
                if let Some(ty) = split_top_level(ty, ',').first().and_then(|ty| parse_type(ty).ok()) {
                    self.tables.insert(result.to_string(), ty);
                    let address = Address { table: result.to_string(), steps: Vec::new(), offset: 0, by_bytes: false };
                    self.known.insert(result.to_string(), address);
                }
            } else if let Some(gep) = rest.strip_prefix("getelementptr ") {
                if let Some(address) = self.gep(gep) {
                    self.known.insert(result.to_string(), address);
                }
            } else if let Some(cast) = rest.strip_prefix("bitcast ptr addrspace(2) ").or_else(|| rest.strip_prefix("bitcast ptr ")) {
                if let Some(address) = cast.split_once(" to ").and_then(|(from, _)| self.address(from)) {
                    self.known.insert(result.to_string(), address);
                }
            } else if let Some(load) = rest.strip_prefix("load ") {
                let parts = split_top_level(load, ',');
                let (Some(ty), Some(pointer)) = (parts.first(), parts.get(1)) else { return false };
                // Byte steps into a local record are the same slices, on the receiving side.
                let pointer = pointer.trim();
                let value = pointer.strip_prefix("ptr addrspace(2) ").or_else(|| pointer.strip_prefix("ptr %").map(|_| &pointer[4..]));
                let Some(value) = value else { return false };
                let Some(address) = self.known.get(value).filter(|a| a.by_bytes).cloned() else { return false };
                let Ok(ty) = parse_type(ty) else { return false };
                let mark = self.out.len();
                if self.load(result, &ty, &address).is_some() {
                    return true;
                }
                self.out.truncate(mark);
            }
            return false;
        }
        if let Some(store) = code.strip_prefix("store ") {
            let parts = split_top_level(store, ',');
            let (Some(value), Some(pointer)) = (parts.first(), parts.get(1)) else { return false };
            let Some(pointer) = pointer.trim().strip_prefix("ptr %").map(|_| &pointer.trim()[4..]) else { return false };
            let Some(address) = self.known.get(pointer).filter(|a| a.by_bytes).cloned() else { return false };
            let Ok(value) = parse_typed_value(value) else { return false };
            let written = operand(parts[0].trim()).to_string();
            let mark = self.out.len();
            if self.store(&written, &value.ty, &address).is_some() {
                return true;
            }
            self.out.truncate(mark);
            return false;
        }
        let Some(call) = code.strip_prefix("tail ").unwrap_or(code).strip_prefix("call void @llvm.memcpy.") else {
            return false;
        };
        let (Some(open), Some(close)) = (call.find('('), call.rfind(')')) else { return false };
        let arguments = split_top_level(&call[open + 1..close], ',');
        let [destination, source, length, volatile] = arguments.as_slice() else { return false };
        if !source.trim().starts_with("ptr addrspace(2)") || volatile.trim() != "i1 false" {
            return false;
        }
        let Some(len) = length.rsplit(' ').next().and_then(|n| n.parse::<u64>().ok()) else { return false };
        let Some(address) = self.address(operand(source.trim())) else { return false };
        // A whole record is copied as it stands.
        if !address.by_bytes && address.offset == 0 && self.reached(&address).and_then(|ty| self.types.size(ty)) == Some(len) {
            return false;
        }
        let mark = self.out.len();
        if self.copy(destination.trim(), &address, len).is_some() {
            return true;
        }
        self.out.truncate(mark);
        false
    }
}

/// The module with byte reads of constant record tables written as member reads, or `None` when there are none.
pub(crate) fn constant_reads(ll: &str) -> Option<String> {
    let types = Types {
        layout: AirDataLayout::from_ir(ll).ok()?,
        named: ll
            .lines()
            .filter_map(|line| {
                let (name, ty) = strip_comment(line).trim().split_once(" = type ")?;
                Some((name.to_string(), parse_type(ty).ok()?))
            })
            .collect(),
    };
    let tables: HashMap<String, LlType> = ll
        .lines()
        .filter_map(|line| {
            let (name, rest) = line.strip_prefix('@')?.split_once(" = ")?;
            let (_, rest) = rest.split_once("addrspace(2) constant ")?;
            // The declared type ends where its value begins.
            let end = if rest.starts_with(['[', '{', '<']) {
                let mut depth = 0i32;
                rest.bytes().position(|byte| {
                    depth += i32::from(matches!(byte, b'[' | b'{' | b'<')) - i32::from(matches!(byte, b']' | b'}' | b'>'));
                    depth == 0
                })? + 1
            } else {
                rest.find(' ')?
            };
            let ty = parse_type(&rest[..end]).ok()?;
            let record = match &ty {
                LlType::Array(elem, _) => elem,
                other => other,
            };
            matches!(types.resolve(record)?, LlType::Struct(_) | LlType::PackedStruct(_))
                .then(|| (format!("@{name}"), ty.clone()))
        })
        .collect();
    if tables.is_empty() {
        return None;
    }
    let mut reads = Reads { types: &types, tables, known: HashMap::default(), out: Vec::new(), next: 0, gaps: HashSet::default(), unknown: HashSet::default() };
    let mut changed = false;
    let mut body = 0;
    for line in ll.lines() {
        if line.starts_with("define ") {
            reads.known.clear();
            reads.gaps.clear();
            reads.unknown.clear();
            reads.tables.retain(|name, _| name.starts_with('@'));
            body = reads.out.len();
        }
        let code = instruction_without_attachments(line).trim_end();
        if line.starts_with(' ') && reads.line(code) {
            changed = true;
        } else {
            reads.out.push(line.to_string());
        }
        if line == "}" {
            let mut lines = reads.out.split_off(body);
            drop_unread_steps(&mut lines, &reads.known);
            // Unknown bytes of a local must not have been used for anything.
            if lines.iter().any(|line| {
                let line = instruction_without_attachments(line);
                let body = line.split_once(" = ").map_or(line, |(_, body)| body);
                words(body).any(|word| reads.unknown.contains(word))
            }) {
                return None;
            }
            reads.out.append(&mut lines);
        }
    }
    changed.then(|| reads.out.join("\n") + "\n")
}

fn words(line: &str) -> impl Iterator<Item = &str> {
    line.split(|c: char| !(c.is_ascii_alphanumeric() || "%._$".contains(c)))
}

/// Byte steps into a table that nothing reads any more would still be refused.
fn drop_unread_steps(lines: &mut Vec<String>, known: &HashMap<String, Address>) {
    let stale: HashSet<&str> = known.iter().filter(|(_, a)| a.by_bytes).map(|(name, _)| name.as_str()).collect();
    loop {
        let mut uses: HashMap<String, usize> = HashMap::default();
        for line in lines.iter() {
            for word in words(line) {
                if word.starts_with('%') {
                    *uses.entry(word.to_string()).or_default() += 1;
                }
            }
        }
        let before = lines.len();
        lines.retain(|line| {
            let Some((name, rest)) = line.trim_start().split_once(" = ") else { return true };
            !(stale.contains(name)
                && (rest.starts_with("getelementptr ") || rest.starts_with("bitcast "))
                && uses.get(name) == Some(&1))
        });
        if lines.len() == before {
            break;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const HEAD: &str = "%struct.S = type { [3 x i8], i32, [4 x i8] }\n@T = internal addrspace(2) constant [2 x %struct.S] zeroinitializer, align 4\n";

    #[test]
    fn byte_load_becomes_member_loads_and_zeros() {
        let ll = format!("{HEAD}define void @k(i64 %i, ptr %d) {{\n  %p = getelementptr inbounds [2 x %struct.S], ptr addrspace(2) @T, i64 0, i64 %i\n  %b = getelementptr inbounds i8, ptr addrspace(2) %p, i64 2\n  %v = load i16, ptr addrspace(2) %b, align 2\n  ret void\n}}\n");
        let out = constant_reads(&ll).unwrap();
        assert!(out.contains("getelementptr inbounds [2 x %struct.S], ptr addrspace(2) @T, i64 0, i64 %i, i32 0, i64 2\n"), "{out}");
        // Byte 3 is padding: one member only, and the old byte step is gone.
        assert_eq!(out.matches("load i8").count(), 1, "{out}");
        assert!(out.contains("%v = select i1 true, i16 ") && !out.contains("%b ="), "{out}");
    }

    #[test]
    fn copy_of_padding_writes_zeros() {
        let ll = format!("{HEAD}define void @k(i64 %i, ptr %d) {{\n  call void @llvm.memcpy.p0.p2.i64(ptr align 1 %d, ptr addrspace(2) align 4 getelementptr inbounds ([2 x %struct.S], ptr addrspace(2) @T, i64 0, i64 1, i32 0, i64 3), i64 1, i1 false)\n  ret void\n}}\n");
        let out = constant_reads(&ll).unwrap();
        assert_eq!(out.matches("store i8 0, ptr ").count(), 1, "{out}");
        assert!(!out.contains("llvm.memcpy"), "{out}");
    }

    #[test]
    fn byte_store_into_a_local_is_cut_over_its_members() {
        let ll = format!("{HEAD}define void @k(i32 %x) {{\n  %s = alloca %struct.S, align 4\n  %b = getelementptr inbounds i8, ptr %s, i64 4\n  %c = getelementptr inbounds i8, ptr %s, i64 8\n  store i32 %x, ptr %b, align 4\n  store i16 7, ptr %c, align 4\n  ret void\n}}\n");
        let out = constant_reads(&ll).unwrap();
        assert!(out.contains("getelementptr inbounds %struct.S, ptr %s, i64 0, i32 1\n"), "{out}");
        assert_eq!(out.matches("store i8 ").count(), 2, "{out}");
    }

    #[test]
    fn padding_of_a_local_moves_only_into_padding() {
        let body = |use_: &str| format!("{HEAD}define void @k(ptr addrspace(1) %o) {{\n  %s = alloca %struct.S, align 4\n  %b = getelementptr inbounds i8, ptr %s, i64 3\n  %v = load i8, ptr %b, align 1\n  {use_}\n  ret void\n}}\n");
        assert!(constant_reads(&body("store i8 %v, ptr %b, align 1")).is_some());
        assert!(constant_reads(&body("store i8 %v, ptr addrspace(1) %o, align 1")).is_none());
    }
}

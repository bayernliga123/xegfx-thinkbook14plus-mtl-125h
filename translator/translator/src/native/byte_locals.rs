//! Replace a reinterpreted thread or threadgroup allocation with one integer array.
//! Plan every use before changing any text. Pointer SSA names survive as element
//! numbers, including numbered locals and forward references on loop backedges.

use super::ir::parse_cache::rewrite_pass;
use super::ir::{LlType, LlValue, TypedValue};
use super::lex::{instruction_without_attachments, matching_paren, next_name, split_top_level, split_top_level_whitespace, strip_comment};
use super::parse::{parse_gep, parse_phi, parse_type, parse_typed_value, parse_value, strip_native_gep_flags};
use super::render::render_type;
use crate::fxhash::{HashMap, HashSet};
use crate::layout::{self, AirDataLayout};

pub(super) fn names(s: &str) -> impl Iterator<Item = &str> {
    let mut from = 0;
    std::iter::from_fn(move || {
        let (start, end) = next_name(s, from)?;
        from = end;
        Some(&s[start..end])
    })
}

pub(super) struct Types {
    named: HashMap<String, LlType>,
    layout: Option<AirDataLayout>,
    pub(super) member_walks: HashMap<String, HashSet<String>>,
    tables: HashMap<String, LlType>,
}

impl Types {
    pub(super) fn new(ll: &str, ir: Option<&super::ir::LlModule>) -> Option<Self> {
        let mut member_walks = HashMap::<String, HashSet<String>>::default();
        let mut tables = HashMap::default();
        if let Some(ir) = ir {
            tables = ir.globals.iter().filter(|global| global.addrspace == 2).map(|global| (global.name.clone(), global.ty.clone())).collect();
            for f in &ir.functions {
                for (name, ..) in super::emitter::functions::member_overruns(ir, f, false) {
                    member_walks.entry(f.name.clone()).or_default().insert(name.to_owned());
                }
            }
        }
        let types = Types {
            member_walks,
            tables,
            layout: AirDataLayout::from_ir(ll).ok()?,
            named: ll.lines().filter_map(|line| {
                let (name, ty) = strip_comment(line).trim().split_once(" = type ")?;
                Some((name.to_string(), parse_type(ty).ok()?))
            }).collect(),
        };
        layout::check_type_expansion(&types.named).ok()?;
        Some(types)
    }

    pub(super) fn resolve<'a>(&'a self, mut ty: &'a LlType) -> Option<&'a LlType> {
        for _ in 0..=self.named.len() {
            let LlType::Named(name) = ty else { return Some(ty) };
            ty = self.named.get(name)?;
        }
        None
    }

    pub(super) fn size_align(&self, ty: &LlType) -> Option<(u64, u64)> {
        let (size, align) = layout::type_size_align_in(ty, &self.named, self.layout.as_ref(), 0)?;
        Some((size.checked_next_multiple_of(align)?, align))
    }

    pub(super) fn offsets(&self, ty: &LlType, fields: &[LlType]) -> Option<Vec<u64>> {
        let packed = matches!(ty, LlType::PackedStruct(_));
        Some(layout::struct_layout_in(fields, packed, &self.named, self.layout.as_ref(), 0)?.0)
    }

    // AIR can omit the zero indices leading to the first element. A step by a run-time number cannot go through the
    // first member of a record: the next element is not of that member.
    fn natural<'a>(&'a self, mut ty: &'a LlType, (wanted, steps): (&LlType, bool)) -> bool {
        while let Some(actual) = self.resolve(ty) {
            if Some(actual) == self.resolve(wanted) {
                return true;
            }
            ty = match actual {
                LlType::Array(elem, _) => elem,
                LlType::Struct(fields) | LlType::PackedStruct(fields)
                    if !fields.is_empty() && (!steps || fields.len() == 1) => &fields[0],
                _ => return false,
            };
        }
        false
    }
}

pub(super) struct Variable<'a> {
    pub(super) name: &'a str,
    ptr: &'static str,
    pub(super) ty: LlType,
    text: &'a str,
    pub(super) size: u64,
    prefix: &'a str,
    suffix: &'a str,
    align: u64,
}

pub(super) fn variable<'a>(line: &'a str, types: &Types) -> Option<Variable<'a>> {
    let code = instruction_without_attachments(line).trim_end();
    let (name, rhs) = code.trim_start().split_once(" = ")?;
    let global = name.starts_with('@');
    let rest = if global {
        rhs.split_once("addrspace(3) global ")?.1
    } else {
        rhs.strip_prefix("alloca ")?
    };
    let parts = split_top_level(rest, ',');
    let mut count = 1;
    let mut end = parts[0].len();
    let text = if global {
        let (ty, init) = parts[0].rsplit_once(' ')?;
        if !matches!(init, "undef" | "zeroinitializer") {
            return None;
        }
        end = ty.len();
        ty
    } else {
        if let Some(arg) = parts.get(1).filter(|arg| arg.starts_with('i')) {
            let (width, value) = arg.split_once(' ')?;
            if !matches!(width, "i32" | "i64") {
                return None;
            }
            count = value.parse::<u64>().ok()?;
            end = rest.find(',')? + 1;
            end += rest[end..].find(*arg)? + arg.len();
        }
        parts[0]
    };
    let ty = parse_type(text).ok()?;
    let ptr = match parts.iter().find(|p| p.starts_with("addrspace(")).copied() {
        None if global => "ptr addrspace(3)",
        Some("addrspace(3)") => "ptr addrspace(3)",
        None | Some("addrspace(0)") => "ptr",
        _ => return None,
    };
    let (size, natural) = types.size_align(&ty)?;
    let size = size.checked_mul(count)?;
    if size == 0 || size > i64::MAX as u64 {
        return None;
    }
    let start = code.len() - rest.len();
    let explicit = parts.iter().find_map(|p| p.strip_prefix("align "));
    let align = match explicit {
        Some(a) => a.parse().ok()?,
        None => natural,
    };
    Some(Variable { name, ptr, ty, text, size, prefix: &line[..start], suffix: &line[start + end..], align })
}

impl Variable<'_> {
    fn declaration(&self, array: &str, unit: u64) -> String {
        let align = self.align.max(unit);
        let mut suffix = self.suffix.to_owned();
        if suffix.contains(", align ") {
            suffix = suffix.replacen(&format!(", align {}", self.align), &format!(", align {align}"), 1);
        } else {
            let pos = instruction_without_attachments(&suffix).trim_end().len();
            suffix.insert_str(pos, &format!(", align {align}"));
        }
        format!("{}{array}{suffix}", self.prefix)
    }
}

#[cfg(test)]
thread_local! {
    pub(super) static LINES_READ: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

/// Which lines of one function name a value outside its own definition, and which define it. A line that was replaced
/// keeps its old names: every answer is checked against the line itself.
#[derive(Default)]
struct Uses {
    named: HashMap<String, Vec<usize>>,
    defined: HashMap<String, Vec<usize>>,
}

impl Uses {
    fn new(lines: &[String], span: std::ops::Range<usize>) -> Self {
        let mut uses = Uses::default();
        for n in span {
            uses.add(n, &lines[n]);
        }
        uses
    }

    fn add(&mut self, n: usize, text: &str) {
        fn note(map: &mut HashMap<String, Vec<usize>>, name: &str, n: usize) {
            match map.get_mut(name) {
                Some(at) if at.last() == Some(&n) => {}
                Some(at) => at.push(n),
                None => {
                    map.insert(name.to_owned(), vec![n]);
                }
            }
        }
        for line in text.split_inclusive('\n') {
            let line = strip_comment(line).trim();
            let (name, rhs) = line.split_once(" = ").unwrap_or(("", line));
            if !name.is_empty() {
                note(&mut self.defined, name, n);
            }
            for name in names(rhs) {
                note(&mut self.named, name, n);
            }
        }
    }

    /// Lines that may use one of the values, in order.
    fn of<'n>(&self, names: impl IntoIterator<Item = &'n str>) -> Vec<usize> {
        let mut at: Vec<usize> = names.into_iter().filter_map(|name| self.named.get(name)).flatten().copied().collect();
        at.sort_unstable();
        at.dedup();
        #[cfg(test)]
        LINES_READ.with(|lines| lines.set(lines.get() + at.len()));
        at
    }

    /// The parts of the lines that may define the value, in order.
    fn defining<'l>(&self, lines: &'l [String], name: &str) -> impl Iterator<Item = &'l str> {
        let mut at = self.defined.get(name).cloned().unwrap_or_default();
        at.sort_unstable();
        at.dedup();
        at.into_iter().flat_map(|n| lines[n].split_inclusive('\n'))
    }
}

fn derived<'a>(root: &'a str, lines: &'a [String], uses: &Uses) -> HashSet<&'a str> {
    let mut found = HashSet::default();
    found.insert(root);
    let mut open = vec![root];
    while let Some(pointer) = open.pop() {
        for line in uses.of([pointer]).into_iter().flat_map(|n| lines[n].split_inclusive('\n')) {
            let Some((name, rhs)) = strip_comment(line).trim().split_once(" = ") else { continue };
            if ["getelementptr ", "bitcast ptr ", "phi ptr ", "select "].iter().any(|op| rhs.starts_with(op))
                && !found.contains(name) && names(rhs).any(|used| used == pointer)
            {
                found.insert(name);
                open.push(name);
            }
        }
    }
    found
}

/// `<pointer> to i32` or `to i64`, as `ptrtoint` has it.
fn address_as_number(text: &str) -> Option<(LlValue, u32)> {
    let (ptr, bits) = text.rsplit_once(" to i")?;
    Some((pointer(ptr)?, bits.parse().ok().filter(|bits| matches!(bits, 32 | 64))?))
}

struct Offset {
    base: String,
    bytes: i64,
    terms: Vec<(String, u32, u64)>,
    // A GEP specifies a new pointee. Casts and choices inherit their inputs' types.
    pointee: Option<LlType>,
}

struct Plan<'a> {
    types: &'a Types,
    lines: &'a [String],
    uses: &'a Uses,
    pointers: HashSet<&'a str>,
    sources: HashMap<String, Vec<(String, Option<LlType>)>>,
    wanted: Vec<(String, LlType, bool)>,
    mixed: bool,
    // A pointer that is chosen, walked by a loop or compared has no logical form, whatever its type.
    joined: bool,
    // OR preserves exactly the trailing zero bits shared by all byte quantities.
    divisors: u64,
}

impl Plan<'_> {
    fn check_type(&mut self, address: &Offset, ty: &LlType, steps: bool) {
        if let Some(actual) = &address.pointee {
            self.mixed |= !self.types.natural(actual, (ty, steps));
        } else {
            self.wanted.push((address.base.clone(), ty.clone(), steps));
        }
    }

    fn mixed_views(&self, var: &Variable<'_>) -> bool {
        self.mixed || self.wanted.iter().any(|(base, wanted, steps)| {
            let mut seen = HashSet::default();
            let mut stack = vec![base];
            while let Some(name) = stack.pop() {
                if !seen.insert(name) {
                    continue;
                }
                if name == var.name {
                    if !self.types.natural(&var.ty, (wanted, *steps)) {
                        return true;
                    }
                } else if let Some(parents) = self.sources.get(name) {
                    for (parent, ty) in parents {
                        match ty {
                            Some(actual) if !self.types.natural(actual, (wanted, *steps)) => return true,
                            Some(_) => {}
                            None => stack.push(parent),
                        }
                    }
                }
            }
            false
        })
    }

    fn address(&mut self, value: &LlValue) -> Option<Offset> {
        match value {
            LlValue::Local(name) | LlValue::Global(name) if self.pointers.contains(name.as_str()) => {
                Some(Offset { base: name.clone(), bytes: 0, terms: vec![], pointee: None })
            }
            LlValue::Gep(gep) => {
                let mut at = self.address(&gep.base.value)?;
                let steps = gep.indices.first().is_some_and(|index| matches!(index.value, LlValue::Local(_)));
                self.check_type(&at, &gep.source_ty, steps);
                let mut ty = &gep.source_ty;
                let mut at_member = false;
                for (i, index) in gep.indices.iter().enumerate() {
                    let in_member = std::mem::take(&mut at_member);
                    if i != 0 {
                        let actual = self.types.resolve(ty)?;
                        match actual {
                            LlType::Array(elem, _) | LlType::Vector(elem, _) => ty = elem,
                            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                                let LlValue::Int(member) = index.value else { return None };
                                let member = usize::try_from(member).ok()?;
                                let offsets = self.types.offsets(actual, fields)?;
                                ty = fields.get(member)?;
                                self.divisors |= offsets[member];
                                at.bytes = at.bytes.checked_add(i64::try_from(offsets[member]).ok()?)?;
                                at_member = fields.len() > 1 || in_member;
                                continue;
                            }
                            _ => return None,
                        }
                    }
                    let (stride, _) = self.types.size_align(ty)?;
                    self.divisors |= stride;
                    let LlType::Int(bits @ (8 | 16 | 32 | 64)) = index.ty else { return None };
                    let value = match &index.value {
                        LlValue::Local(n) => {
                            at.terms.push((n.clone(), bits, stride));
                            continue;
                        }
                        LlValue::Int(n) => *n as i64,
                        LlValue::SignedInt(n) => *n,
                        _ => return None,
                    };
                    let signed = (value << (64 - bits)) >> (64 - bits);
                    let bytes = signed.checked_mul(i64::try_from(stride).ok()?)?;
                    at.bytes = at.bytes.checked_add(bytes)?;
                }
                // Written as a record that starts with the member: a step from here leaves the member.
                at.pointee = Some(if at_member { LlType::Struct(vec![ty.clone(), LlType::Int(8)]) } else { ty.clone() });
                Some(at)
            }
            _ => None,
        }
    }

    fn input(&mut self, result: &str, value: &LlValue) -> Option<Offset> {
        let at = self.address(value)?;
        self.sources.entry(result.to_string()).or_default().push((at.base.clone(), at.pointee.clone()));
        Some(at)
    }
}

struct Member {
    gep: String,
    offset: u64,
    ty: LlType,
    bytes: u64,
}

/// Loads and stores one copy may expand to.
const MAX_COPY: usize = 256;

#[derive(Default)]
struct CopyLayout {
    flat_unit: Option<u64>,
    members: Vec<Member>,
}

enum Place {
    Here(Offset),
    Other { ptr: String, base: String, layout: CopyLayout },
    Fill(String),
}

enum Op<'a> {
    Number(Offset),
    // bytes from the start of the variable, as i32 or i64: right only in a difference, which `rewrite` checks
    Distance(Offset, u32),
    // such a difference with an address of the variable written inside it
    Difference(String),
    Phi(Vec<(Offset, String)>),
    Select(&'a str, Offset, Offset),
    Compare(&'a str, Offset, Offset),
    Access(Offset, LlType, u64, Option<&'a str>),
    // the last one: the two places may overlap
    Copy(Place, Place, u64, bool),
    Lifetime(Offset, &'a str, &'a str),
    // a call on one 32-bit word: the text before and after the address
    Atomic(Offset, &'a str, &'a str),
}

pub(super) fn pointer(text: &str) -> Option<LlValue> {
    let value = parse_typed_value(text).ok()?;
    matches!(value.ty, LlType::Ptr(_)).then_some(value.value)
}

pub(super) fn access_size(ty: &LlType) -> Option<u64> {
    match ty {
        LlType::Int(1 | 8) => Some(1),
        LlType::Int(16) | LlType::Half | LlType::BFloat => Some(2),
        LlType::Int(32) | LlType::Float => Some(4),
        LlType::Int(64) => Some(8),
        LlType::Vector(elem, n) if *n > 0 && !matches!(**elem, LlType::Int(1)) => {
            Some(access_size(elem)? * u64::from(*n))
        }
        _ => None,
    }
}

impl Types {
    fn members(&self, ty: &LlType, at: u64, range: &std::ops::Range<u64>, gep: String, out: &mut Vec<Member>) -> Option<()> {
        if at >= range.end || at.checked_add(self.size_align(ty)?.0)? <= range.start {
            return Some(());
        }
        let ty = self.resolve(ty)?;
        match ty {
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                let offsets = self.offsets(ty, fields)?;
                for (i, (field, offset)) in fields.iter().zip(offsets).enumerate() {
                    self.members(field, at.checked_add(offset)?, range, format!("{gep}, i32 {i}"), out)?;
                }
            }
            LlType::Array(elem, n) => {
                let stride = self.size_align(elem)?.0;
                let first = range.start.saturating_sub(at).checked_div(stride)?;
                let end = (range.end - at).div_ceil(stride).min(u64::from(*n));
                for i in first..end {
                    self.members(elem, at.checked_add(i.checked_mul(stride)?)?, range, format!("{gep}, i64 {i}"), out)?;
                }
            }
            // A range that cuts a vector takes its lanes; the padding lane of a 3-vector takes nothing.
            LlType::Vector(elem, n) if at < range.start || at.checked_add(access_size(ty)?)? > range.end => {
                let stride = self.size_align(elem)?.0;
                for i in 0..u64::from(*n) {
                    self.members(elem, at.checked_add(i.checked_mul(stride)?)?, range, format!("{gep}, i64 {i}"), out)?;
                }
            }
            _ => {
                let scalar = match ty {
                    LlType::Vector(elem, _) => elem.as_ref(),
                    _ => ty,
                };
                if !matches!(scalar, LlType::Int(8 | 16 | 32 | 64) | LlType::Half | LlType::Float) {
                    return None;
                }
                let bytes = access_size(ty)?;
                if at.checked_add(bytes)? > range.end || out.len() >= MAX_COPY {
                    return None;
                }
                out.push(Member { gep, offset: at.checked_sub(range.start)?, ty: ty.clone(), bytes });
            }
        }
        Some(())
    }

    fn copy_members(&self, text: &str, len: u64) -> Option<CopyLayout> {
        let gep = parse_gep(text).ok()?;
        let Some(mut ty) = self.resolve(&gep.source_ty) else { return Some(CopyLayout::default()) };
        if matches!(ty, LlType::Int(8 | 16 | 32)) {
            return Some(CopyLayout { flat_unit: access_size(ty), members: vec![] });
        }
        // Keep the original spelling of literal structs, the base and the outer indices.
        let args = strip_native_gep_flags(text);
        let args = args.strip_prefix('(').and_then(|s| s.strip_suffix(')')).unwrap_or(args);
        let parts = split_top_level(args, ',');
        let mut parents = Vec::new();
        for (i, index) in gep.indices.iter().enumerate().skip(1) {
            let (child, offset) = match ty {
                LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                    let LlValue::Int(n) = index.value else { return None };
                    let n = usize::try_from(n).ok()?;
                    let offsets = self.offsets(ty, fields)?;
                    (fields.get(n)?, Some(offsets[n]))
                }
                LlType::Array(elem, count) | LlType::Vector(elem, count) => {
                    let offset = match index.value {
                        // The padding after a member array is named as an element past its end; nothing is inside it.
                        LlValue::Int(n) if n < u64::from(*count) || i + 1 == gep.indices.len() => {
                            Some(n.checked_mul(self.size_align(elem)?.0)?)
                        }
                        LlValue::Local(_) => None,
                        _ => return None,
                    };
                    (elem.as_ref(), offset)
                }
                _ => return None,
            };
            parents.push((ty, i + 2, offset));
            ty = self.resolve(child)?;
        }
        parents.push((ty, parts.len(), Some(0)));
        // Climb only as far as needed. A dynamic index must stay in the prefix.
        let mut start = 0u64;
        for (parent, depth, offset) in parents.into_iter().rev() {
            start = start.checked_add(offset?)?;
            let end = start.checked_add(len)?;
            if !matches!(parent, LlType::Array(..) | LlType::Struct(_) | LlType::PackedStruct(_))
                || end > self.size_align(parent)?.0
            {
                continue;
            }
            let flag = if gep.inbounds { " inbounds" } else { "" };
            let path = format!("getelementptr{flag} {}", parts[..depth].join(", "));
            let mut members = Vec::new();
            self.members(parent, 0, &(start..end), path, &mut members)?;
            // Equal leaf types alone do not make a step across nested arrays valid.
            let flat_unit = match parent {
                LlType::Array(elem, _) if matches!(**elem, LlType::Int(_)) => access_size(elem),
                LlType::Struct(fields) | LlType::PackedStruct(fields)
                    if matches!(ty, LlType::Int(_)) && fields.iter().all(|f| f == ty) => access_size(ty),
                _ => None,
            };
            // Nothing but padding: the other side's bytes are copied as they are.
            return Some(if members.is_empty() { CopyLayout::default() } else { CopyLayout { flat_unit, members } });
        }
        None
    }
}

impl Plan<'_> {
    fn place(&mut self, arg: &str, len: u64) -> Option<Place> {
        let TypedValue { ty, value } = parse_typed_value(arg).ok()?;
        if !matches!(ty, LlType::Ptr(_)) {
            return None;
        }
        if names(arg).any(|n| self.pointers.contains(n)) {
            return Some(Place::Here(self.address(&value)?));
        }
        let raw: &str = match &value {
            LlValue::Local(name) | LlValue::Global(name) => name,
            LlValue::Gep(_) => &arg[arg.find("getelementptr ")?..],
            _ => return None,
        };
        let define = |raw: &str| self.uses.defining(self.lines, raw).find_map(|line| {
            let (name, rhs) = instruction_without_attachments(line).trim().split_once(" = ")?;
            (name == raw).then_some(rhs)
        });
        let mut root = raw;
        let mut definition = if raw.starts_with('%') { define(raw) } else { Some(raw) };
        while let Some(from) = definition.and_then(|s| {
            let (from, _) = s.strip_prefix("bitcast ptr ")?.split_once(" to ptr")?;
            Some(from.strip_prefix("addrspace(").and_then(|s| s.split_once(") ")).map_or(from, |(_, name)| name))
        }) {
            (root, definition) = (from, define(from));
        }
        let layout = match definition {
            Some(text) if len != 0 && text.starts_with("getelementptr ") => {
                self.types.copy_members(&text["getelementptr ".len()..], len)?
            }
            // a whole variable of its own type
            Some(text) if len != 0 && text.starts_with("alloca ") => {
                let ty = split_top_level(&text["alloca ".len()..], ',')[0];
                self.types.copy_members(&format!("{ty}, ptr {root}, i64 0"), len).unwrap_or_default()
            }
            // and a whole constant table
            Some(text) if len != 0 && self.types.tables.contains_key(text) => {
                let table = render_type(&self.types.tables[text])?;
                self.types.copy_members(&format!("{table}, {} {root}, i64 0", render_type(&ty)?), len).unwrap_or_default()
            }
            _ => CopyLayout::default(),
        };
        self.divisors |= layout.flat_unit.unwrap_or(0);
        for member in &layout.members {
            self.divisors |= member.offset | member.bytes;
        }
        Some(Place::Other { ptr: render_type(&ty)?, base: raw.to_owned(), layout })
    }

    fn intrinsic<'a>(&mut self, rhs: &'a str) -> Option<Op<'a>> {
        let call = rhs.strip_prefix("tail ").unwrap_or(rhs).strip_prefix("call void @llvm.")?;
        let (kind, _) = call.split_once('(')?;
        let open = rhs.find('(')?;
        let close = matching_paren(rhs, open)?;
        let args = split_top_level(&rhs[open + 1..close], ',');
        if names(&rhs[close + 1..]).any(|n| self.pointers.contains(n)) {
            return None;
        }
        if kind.starts_with("lifetime.") {
            let arg = *args.last()?;
            let value = pointer(arg)?;
            let raw = match &value {
                LlValue::Local(n) | LlValue::Global(n) => n.as_str(),
                LlValue::Gep(_) => &arg[arg.find("getelementptr ")?..],
                _ => return None,
            };
            let prefix = rhs[..close].trim_end().strip_suffix(raw)?;
            return Some(Op::Lifetime(self.address(&value)?, prefix, &rhs[close..]));
        }
        if args.len() != 4 || !matches!(args[3], "i1 false" | "i1 0") {
            return None;
        }
        let len = args[2].split_whitespace().last()?.parse::<u64>().ok()?;
        let dst = self.place(args[0], len)?;
        let src = if kind.starts_with("memcpy.") || kind.starts_with("memmove.") {
            self.place(args[1], len)?
        } else if kind.starts_with("memset.") {
            let byte = args[1].strip_prefix("i8 ")?.split_whitespace().last()?;
            if !byte.starts_with('%') && byte.parse::<i16>().is_err() {
                return None;
            }
            Place::Fill(byte.to_owned())
        } else {
            return None;
        };
        self.divisors |= len;
        Some(Op::Copy(dst, src, len, kind.starts_with("memmove.")))
    }

    /// An atomic on a word works on an element of the word array as well.
    fn atomic<'a>(&mut self, rhs: &'a str) -> Option<Op<'a>> {
        let (callee, _) = rhs.split_once("@air.atomic.local.")?.1.split_once('(')?;
        let open = rhs.find('(')?;
        let close = matching_paren(rhs, open)?;
        let arg = *split_top_level(&rhs[open + 1..close], ',').first()?;
        let value = pointer(arg)?;
        let raw = match &value {
            LlValue::Local(n) | LlValue::Global(n) => n.as_str(),
            LlValue::Gep(_) => &arg[arg.find("getelementptr ")?..],
            _ => return None,
        };
        let (before, after) = rhs.split_at(open + 1 + arg.len());
        if !callee.ends_with(".i32") || names(after).any(|n| self.pointers.contains(n)) {
            return None;
        }
        let at = self.address(&value)?;
        self.check_type(&at, &LlType::Int(32), false);
        self.divisors |= 4;
        Some(Op::Atomic(at, before.strip_suffix(raw)?, after))
    }

    fn instruction<'a>(&mut self, result: &str, rhs: &'a str) -> Option<Op<'a>> {
        if rhs.contains("@air.atomic.local.") {
            return self.atomic(rhs);
        }
        if rhs.starts_with("getelementptr ") {
            return Some(Op::Number(self.input(result, &parse_value(rhs).ok()?)?));
        }
        if let Some(rest) = rhs.strip_prefix("bitcast ") {
            let (src, dest) = rest.rsplit_once(" to ")?;
            if !dest.starts_with("ptr") {
                return None;
            }
            return Some(Op::Number(self.input(result, &pointer(src)?)?));
        }
        if let Some(rest) = rhs.strip_prefix("ptrtoint ") {
            self.joined = true;
            let (ptr, bits) = address_as_number(rest)?;
            return Some(Op::Distance(self.address(&ptr)?, bits));
        }
        if let Some(rest) = rhs.strip_prefix("sub ") {
            self.joined = true;
            let sides = split_top_level(rest, ',');
            let [left, right] = sides.as_slice() else { return None };
            let (kind, left) = left.split_at(left.find(['%', '@', 'p'])?);
            let mut side = |text: &str| {
                if let Some(inner) = text.strip_prefix("ptrtoint (").and_then(|t| t.strip_suffix(')')) {
                    let at = self.address(&address_as_number(inner)?.0)?;
                    return at.terms.is_empty().then(|| at.bytes.to_string());
                }
                let made = |line: &str| strip_comment(line).trim().split_once(" = ").is_some_and(|(name, rhs)| {
                    name == text && (rhs.starts_with("ptrtoint ptr") || rhs.starts_with("trunc i64 "))
                });
                self.uses.defining(self.lines, text).any(made).then(|| text.to_string())
            };
            return Some(Op::Difference(format!("sub {kind}{}, {}", side(left)?, side(right.trim())?)));
        }
        if let Some(rest) = rhs.strip_prefix("phi ") {
            self.joined = true;
            let (_, arms) = parse_phi(rest).ok()?;
            let mut inputs = Vec::new();
            for (value, label) in arms {
                inputs.push((self.input(result, &value)?, label));
            }
            return Some(Op::Phi(inputs));
        }
        if let Some(rest) = rhs.strip_prefix("select ") {
            self.joined = true;
            let args = split_top_level(rest, ',');
            if args.len() != 3 || !args[0].starts_with("i1 ")
                || names(args[0]).any(|n| self.pointers.contains(n))
            {
                return None;
            }
            return Some(Op::Select(args[0], self.input(result, &pointer(args[1])?)?, self.input(result, &pointer(args[2])?)?));
        }
        if let Some(rest) = rhs.strip_prefix("icmp ") {
            self.joined = true;
            let (pred, rest) = rest.split_once(' ')?;
            let args = split_top_level(rest, ',');
            if args.len() != 2 {
                return None;
            }
            return Some(Op::Compare(pred, self.address(&pointer(args[0])?)?, self.address(&parse_value(args[1]).ok()?)?));
        }
        if let Some(rest) = rhs.strip_prefix("load ").or_else(|| rhs.strip_prefix("store ")) {
            let args = split_top_level(rest, ',');
            let text = *split_top_level_whitespace(args[0]).first()?;
            let ty = parse_type(text).ok()?;
            let bytes = access_size(&ty)?;
            let value = if rhs.starts_with("store ") {
                let value = args[0].strip_prefix(text)?.trim_start();
                if names(value).any(|n| self.pointers.contains(n)) {
                    return None;
                }
                Some(value)
            } else {
                None
            };
            let at = self.address(&pointer(args.get(1)?)?)?;
            self.check_type(&at, &ty, false);
            self.divisors |= bytes;
            return Some(Op::Access(at, ty, bytes, value));
        }
        self.intrinsic(rhs)
    }
}

struct Writer<'a> {
    root: &'a str,
    ptr: &'a str,
    array: &'a str,
    unit: u64,
    int: String,
    prefix: &'a str,
    next: &'a mut usize,
    lines: Vec<String>,
}

impl Writer<'_> {
    fn emit(&mut self, rhs: String) -> String {
        let name = format!("%{}{}", self.prefix, self.next);
        *self.next += 1;
        self.lines.push(format!("  {name} = {rhs}"));
        name
    }

    fn add(&mut self, x: &str, y: i64) -> Option<String> {
        if y == 0 {
            Some(x.to_owned())
        } else if let Ok(x) = x.parse::<i64>() {
            Some(x.checked_add(y)?.to_string())
        } else {
            Some(self.emit(format!("add i64 {x}, {y}")))
        }
    }

    fn index(&mut self, at: &Offset) -> Option<String> {
        let mut sum = if at.base == self.root { "0".to_owned() } else { at.base.clone() };
        for (name, bits, stride) in &at.terms {
            let mut term = if *bits == 64 { name.clone() } else {
                self.emit(format!("sext i{bits} {name} to i64"))
            };
            let scale = stride / self.unit;
            if scale != 1 {
                term = self.emit(format!("mul i64 {term}, {scale}"));
            }
            sum = if sum == "0" { term } else { self.emit(format!("add i64 {sum}, {term}")) };
        }
        self.add(&sum, at.bytes / self.unit as i64)
    }

    fn element(&mut self, index: &str, delta: u64) -> Option<String> {
        let index = self.add(index, i64::try_from(delta).ok()?)?;
        Some(self.emit(format!("getelementptr inbounds {}, {} {}, i64 0, i64 {index}", self.array, self.ptr, self.root)))
    }

    fn read(&mut self, index: &str, start: u64, width: u64, meta: &str) -> Option<String> {
        let mut result = String::new();
        for i in 0..width / self.unit {
            let ptr = self.element(index, start + i)?;
            let mut part = self.emit(format!("load {}, {} {ptr}, align {}{meta}", self.int, self.ptr, self.unit));
            let bits = width * 8;
            if width > self.unit {
                part = self.emit(format!("zext {} {part} to i{bits}", self.int));
            }
            if i > 0 {
                part = self.emit(format!("shl i{bits} {part}, {}", i * self.unit * 8));
                part = self.emit(format!("or i{bits} {result}, {part}"));
            }
            result = part;
        }
        Some(result)
    }

    fn write(&mut self, index: &str, start: u64, width: u64, value: &str, meta: &str) -> Option<()> {
        for i in 0..width / self.unit {
            let mut part = value.to_owned();
            let bits = width * 8;
            if i > 0 {
                part = self.emit(format!("lshr i{bits} {part}, {}", i * self.unit * 8));
            }
            if width > self.unit {
                part = self.emit(format!("trunc i{bits} {part} to {}", self.int));
            }
            let ptr = self.element(index, start + i)?;
            self.lines.push(format!("  store {} {part}, {} {ptr}, align {}{meta}", self.int, self.ptr, self.unit));
        }
        Some(())
    }

    fn access(&mut self, index: &str, ty: &LlType, bytes: u64, value: Option<&str>, meta: &str) -> Option<String> {
        let text = render_type(ty)?;
        // Three-lane vectors have a padded stride but no fourth lane in memory.
        let width = if bytes <= 8 && bytes.is_power_of_two() {
            bytes
        } else if bytes % 8 == 0 && matches!(ty, LlType::Vector(e, _) if **e == LlType::Int(64)) {
            8
        } else {
            1 << bytes.trailing_zeros().min(2)
        };
        let count = bytes / width;
        let bits = width * 8;
        let integer = if count == 1 { format!("i{bits}") } else { format!("<{count} x i{bits}>") };
        if let Some(value) = value {
            let raw = if text == integer {
                value.to_string()
            } else {
                let cast = if text == "i1" { "zext" } else { "bitcast" };
                self.emit(format!("{cast} {text} {value} to {integer}"))
            };
            for lane in 0..count {
                let part = if count == 1 { raw.clone() } else {
                    self.emit(format!("extractelement {integer} {raw}, i32 {lane}"))
                };
                self.write(index, lane * width / self.unit, width, &part, meta)?;
            }
            Some(raw)
        } else {
            let mut raw = "undef".to_string();
            for lane in 0..count {
                let part = self.read(index, lane * width / self.unit, width, meta)?;
                raw = if count == 1 { part } else {
                    self.emit(format!("insertelement {integer} {raw}, i{bits} {part}, i32 {lane}"))
                };
            }
            if text != integer {
                let cast = if text == "i1" { "trunc" } else { "bitcast" };
                raw = self.emit(format!("{cast} {integer} {raw} to {text}"));
            }
            Some(raw)
        }
    }

    fn copy_ptr(&mut self, place: &Place, i: u64) -> Option<String> {
        match place {
            Place::Here(at) => {
                let index = self.index(at)?;
                let ptr = self.element(&index, i)?;
                Some(format!("{} {ptr}", self.ptr))
            }
            Place::Other { ptr, base, .. } => {
                let address = self.emit(format!("getelementptr inbounds {}, {ptr} {base}, i64 {i}", self.int));
                Some(format!("{ptr} {address}"))
            }
            Place::Fill(_) => None,
        }
    }

    fn copy(&mut self, dst: &Place, src: &Place, len: u64, moving: bool, meta: &str) -> Option<()> {
        if let (Place::Here(at), Place::Other { ptr, layout, .. })
            | (Place::Other { ptr, layout, .. }, Place::Here(at)) = (dst, src)
        {
            if layout.members.is_empty() {
                if layout.flat_unit.is_some_and(|unit| unit != self.unit) {
                    return None;
                }
            } else if layout.flat_unit != Some(self.unit) {
                let base = self.index(at)?;
                for member in &layout.members {
                    let index = self.add(&base, i64::try_from(member.offset / self.unit).ok()?)?;
                    let address = self.emit(member.gep.clone());
                    let ty = render_type(&member.ty)?;
                    if matches!(dst, Place::Here(_)) {
                        let value = self.emit(format!("load {ty}, {ptr} {address}, align 1{meta}"));
                        self.access(&index, &member.ty, member.bytes, Some(&value), meta)?;
                    } else {
                        let value = self.access(&index, &member.ty, member.bytes, None, meta)?;
                        self.lines.push(format!("  store {ty} {value}, {ptr} {address}, align 1{meta}"));
                    }
                }
                return Some(());
            }
        }
        let count = len / self.unit;
        if count > MAX_COPY as u64 {
            return None;
        }
        let fill = if let Place::Fill(byte) = src {
            let value = if self.unit == 1 {
                byte.clone()
            } else {
                let wide = self.emit(format!("zext i8 {byte} to {}", self.int));
                let repeat = if self.unit == 2 { 257 } else { 0x01010101 };
                self.emit(format!("mul {} {wide}, {repeat}", self.int))
            };
            Some(value)
        } else {
            None
        };
        let read = |writer: &mut Self, i: u64| {
            if let Some(value) = &fill {
                return Some(value.clone());
            }
            let ptr = writer.copy_ptr(src, i)?;
            Some(writer.emit(format!("load {}, {ptr}, align 1{meta}", writer.int)))
        };
        // Units that a store could change first are read before all stores.
        let first = if moving { (0..count).map(|i| read(self, i)).collect::<Option<Vec<_>>>()? } else { vec![] };
        for i in 0..count {
            let value = match first.get(i as usize) {
                Some(value) => value.clone(),
                None => read(self, i)?,
            };
            let ptr = self.copy_ptr(dst, i)?;
            self.lines.push(format!("  store {} {value}, {ptr}, align 1{meta}", self.int));
        }
        Some(())
    }

    fn render(&mut self, op: Op<'_>, result: &str, suffix: &str) -> Option<String> {
        let written = strip_comment(suffix).trim_end();
        // A range or nonnull fact belongs to the type that was loaded: the rewritten loads do without it.
        let kept: Vec<_> = written.split(", !").filter(|fact| !fact.starts_with("range ") && !fact.starts_with("nonnull ")).collect();
        let meta = kept.join(", !");
        let meta = meta.as_str();
        let mut tail = suffix;
        match op {
            Op::Number(at) => {
                let index = self.index(&at)?;
                if self.lines.is_empty() {
                    self.emit(format!("add i64 {index}, 0"));
                }
            }
            Op::Distance(at, bits) => {
                let index = self.index(&at)?;
                let bytes = self.emit(format!("mul i64 {index}, {}", self.unit));
                if bits != 64 {
                    self.emit(format!("trunc i64 {bytes} to i{bits}"));
                }
            }
            Op::Difference(text) => {
                self.emit(text);
            }
            Op::Phi(arms) => {
                let mut inputs = Vec::new();
                for (at, label) in arms {
                    inputs.push(format!("[ {}, {label} ]", self.index(&at)?));
                }
                // A constant expression on an incoming edge must fold completely.
                if !self.lines.is_empty() {
                    return None;
                }
                self.emit(format!("phi i64 {}", inputs.join(", ")));
            }
            Op::Select(condition, left, right) => {
                let a = self.index(&left)?;
                let b = self.index(&right)?;
                self.emit(format!("select {condition}, i64 {a}, i64 {b}"));
            }
            Op::Compare(pred, left, right) => {
                let a = self.index(&left)?;
                let b = self.index(&right)?;
                self.emit(format!("icmp {pred} i64 {a}, {b}"));
            }
            Op::Access(at, ty, bytes, value) => {
                let index = self.index(&at)?;
                self.access(&index, &ty, bytes, value, meta)?;
                tail = &suffix[written.len()..];
            }
            Op::Copy(dst, src, len, moving) => {
                self.copy(&dst, &src, len, moving, meta)?;
                tail = &suffix[written.len()..];
            }
            Op::Atomic(at, before, after) => {
                let index = self.index(&at).filter(|_| self.unit == 4)?;
                let ptr = self.element(&index, 0)?;
                let call = format!("{before}{ptr}{after}");
                if result.is_empty() {
                    self.lines.push(format!("  {call}"));
                } else {
                    self.emit(call);
                }
            }
            Op::Lifetime(at, before, after) => {
                let index = self.index(&at)?;
                let ptr = if index == "0" { self.root.to_owned() } else { self.element(&index, 0)? };
                self.lines.push(format!("  {before}{ptr}{after}"));
            }
        }
        if !result.is_empty() {
            let last = self.lines.last_mut()?;
            let (_, rhs) = last.split_once(" = ")?;
            *last = format!("  {result} = {rhs}");
        }
        let mut text = self.lines.join("\n");
        self.lines.clear();
        text.push_str(tail);
        Some(text)
    }
}

fn rewrite(
    lines: &[String], uses: &Uses, decl: usize, span: std::ops::Range<usize>, var: &Variable<'_>,
    types: &Types, prefix: &str, next: &mut usize, copies: bool,
) -> Option<Vec<(usize, String)>> {
    let pointers = derived(var.name, lines, uses);
    // A word walk can use the declared type for every GEP and still need a flat view.
    let walks_member = !types.member_walks.is_empty()
        && super::parse::parse_function_header(lines[span.start - 1].trim()).ok()
            .and_then(|f| types.member_walks.get(&f.name))
            .is_some_and(|walks| pointers.iter().any(|name| walks.contains(*name)));
    let mut plan = Plan {
        types, lines, uses, pointers, sources: HashMap::default(), wanted: Vec::new(),
        mixed: walks_member, joined: false, divisors: var.size,
    };
    let mut edits = Vec::new();
    let mut facts = false;
    let touched = uses.of(plan.pointers.iter().copied());
    for n in touched {
        if n == decl {
            continue;
        }
        // A previous allocation may have expanded the other end of a memcpy.
        for line in lines[n].split_inclusive('\n') {
            let code = instruction_without_attachments(line).trim_end();
            let (result, rhs) = code.trim_start().split_once(" = ").unwrap_or(("", code.trim_start()));
            if !names(rhs).any(|name| plan.pointers.contains(name)) {
                continue;
            }
            let suffix = &line[code.len()..];
            facts |= suffix.contains("!range ") || suffix.contains("!nonnull ");
            let op = plan.instruction(result, rhs)?;
            if matches!(op, Op::Distance(..)) {
                let mut numbers = vec![result];
                let mut at = 0;
                while let Some(&number) = numbers.get(at) {
                    at += 1;
                    for line in uses.of([number]).into_iter().flat_map(|n| lines[n].split_inclusive('\n')) {
                        let line = strip_comment(line).trim();
                        let (name, rhs) = line.split_once(" = ").unwrap_or(("", line));
                        if !names(rhs).any(|used| used == number) || rhs.starts_with("sub ") {
                            continue;
                        }
                        if !rhs.starts_with("trunc i64 ") {
                            return None;
                        }
                        numbers.push(name);
                    }
                }
            }
            plan.mixed |= copies && matches!(op, Op::Copy(..));
            edits.push((n, line, result, op, suffix));
        }
    }
    // Only a copied variable may lose them: the padding it carries has no other translation.
    let copied = copies && edits.iter().any(|edit| matches!(edit.3, Op::Copy(..)));
    if facts && !copied || !plan.joined && !plan.mixed_views(var) {
        return None;
    }
    let unit = 1u64 << plan.divisors.trailing_zeros().min(2);
    let count = u32::try_from(var.size / unit).ok()?;
    let int = format!("i{}", unit * 8);
    let array = format!("[{count} x {int}]");
    let mut writer = Writer {
        root: var.name, ptr: var.ptr,
        array: &array, int, unit, prefix, next, lines: Vec::new(),
    };
    let mut changes = vec![(decl, var.declaration(&array, unit))];
    for (n, old, result, op, suffix) in edits {
        let replacement = writer.render(op, result, suffix)?;
        if changes.last()?.0 != n {
            changes.push((n, lines[n].clone()));
        }
        let text = &mut changes.last_mut()?.1;
        *text = text.replacen(old, &replacement, 1);
    }
    Some(changes)
}

/// The lines that open and close function bodies.
pub(super) struct Bodies(Vec<(usize, bool)>);

impl Bodies {
    pub(super) fn new(lines: &[String]) -> Self {
        // The first character spares most lines the search for a comment.
        Bodies(lines.iter().enumerate().filter_map(|(n, line)| {
            let start = line.trim_start();
            let opens = start.starts_with('d') && strip_comment(line).trim().starts_with("define ");
            (opens || start.starts_with('}') && strip_comment(line).trim() == "}").then_some((n, opens))
        }).collect())
    }

    fn around(&self, at: usize) -> Option<std::ops::Range<usize>> {
        let next = self.0.partition_point(|(n, _)| *n < at);
        let (start, opens) = self.0[..next].last()?;
        let (end, _) = self.0[next..].iter().find(|(_, opens)| !opens)?;
        opens.then_some(start + 1..*end)
    }
}

/// Only one function may own a global. An alias or another module-level use
/// outside that function would still see the old storage type.
pub(super) fn owner(lines: &[String], bodies: &Bodies, decl: usize, name: &str) -> Option<std::ops::Range<usize>> {
    if name.starts_with('%') {
        return bodies.around(decl);
    }
    let mut owner: Option<std::ops::Range<usize>> = None;
    for (n, line) in lines.iter().enumerate() {
        if n == decl || !line.contains(name) || owner.as_ref().is_some_and(|body| body.contains(&n)) {
            continue;
        }
        if bodies.0.binary_search_by_key(&n, |(n, _)| *n).is_ok() || strip_comment(line).trim().starts_with('!')
            || !line.split_inclusive('\n').any(|s| names(strip_comment(s)).any(|v| v == name))
        {
            continue;
        }
        let here = bodies.around(n)?;
        if owner.is_some_and(|body| body != here) {
            return None;
        }
        owner = Some(here);
    }
    owner
}

pub(super) fn replace_name(line: &str, old: &str, new: &str) -> String {
    let mut out = String::new();
    let mut at = 0;
    for name in names(line).filter(|name| *name == old) {
        let start = name.as_ptr() as usize - line.as_ptr() as usize;
        out.push_str(&line[at..start]);
        out.push_str(new);
        at = start + name.len();
    }
    out + &line[at..]
}

/// Variables that one pointer may point to become members of one variable, so that the pointer is a number in it.
fn join_chosen(ll: &str, types: &Types) -> Option<String> {
    let mut lines: Vec<String> = ll.split_inclusive('\n').map(str::to_owned).collect();
    let bodies = Bodies::new(&lines);
    let mut uses = HashMap::<usize, Uses>::default();
    let mut found = Vec::new();
    // Variables that share a pointer belong together: `group[n]` leads to the last variable of the group of `n`.
    let mut group: Vec<usize> = Vec::new();
    fn last(group: &mut [usize], mut n: usize) -> usize {
        while group[n] != n {
            group[n] = group[group[n]];
            n = group[n];
        }
        n
    }
    let mut first = HashMap::<(usize, &str, &str), usize>::default();
    for decl in 0..lines.len() {
        let Some(var) = variable(&lines[decl], types) else { continue };
        let Some(span) = owner(&lines, &bodies, decl, var.name) else { continue };
        let uses = uses.entry(span.start).or_insert_with(|| Uses::new(&lines, span.clone()));
        let n = found.len();
        group.push(n);
        for pointer in derived(var.name, &lines, uses) {
            let other = last(&mut group, *first.entry((span.start, var.ptr, pointer)).or_insert(n));
            group[other] = n;
        }
        let each = types.size_align(&var.ty)?.0;
        let ty = var.text;
        let ty = if each == var.size { ty.to_owned() } else { format!("[{} x {ty}]", var.size / each) };
        found.push((decl, span, var.name.to_owned(), var.ptr, ty));
    }
    drop(first);
    let mut groups: Vec<Vec<_>> = found.iter().map(|_| Vec::new()).collect();
    for (n, var) in found.into_iter().enumerate() {
        groups[last(&mut group, n)].push(var);
    }
    let mut number = 0;
    while let Some(group) = groups.pop() {
        if group.len() < 2 {
            continue;
        }
        number += 1;
        let ty = format!("{{ {} }}", group.iter().map(|v| v.4.as_str()).collect::<Vec<_>>().join(", "));
        let (span, ptr, global) = (group[0].1.clone(), group[0].3, group[0].2.starts_with('@'));
        let root = format!("{}air.joined.{number}", if global { '@' } else { '%' });
        if global {
            // the old variables stay, unused: metadata may name them
            let decl = group[0].0;
            lines[decl] = format!("{root} = internal addrspace(3) global {ty} undef, align 16\n{}", lines[decl]);
        }
        let mut views = String::new();
        for (member, (decl, _, name, ..)) in group.iter().enumerate() {
            let view = if global { format!("%air.joined.{number}.{member}") } else { name.clone() };
            let text = format!("  {view} = getelementptr inbounds {ty}, {ptr} {root}, i64 0, i32 {member}\n");
            if global {
                views.push_str(&text);
                for line in lines[span.clone()].iter_mut().filter(|line| line.contains(name.as_str())) {
                    *line = replace_name(line, name, &view);
                }
            } else {
                lines[*decl] = text;
            }
        }
        if global {
            let entry = span.start + usize::from(strip_comment(&lines[span.start]).trim().ends_with(':'));
            lines[entry].insert_str(0, &views);
        } else {
            lines[group[0].0].insert_str(0, &format!("  {root} = alloca {ty}, align 16\n"));
        }
    }
    (number > 0).then(|| lines.concat())
}

pub(crate) fn byte_addressed_locals(ll: &str) -> Option<String> {
    rewrite_pass("byte_locals", ll, |ll| flatten(ll, false))
}

/// Variables that are copied to or from memory are flattened too, whatever the types of their views: a compiler splits
/// a record into byte arrays and scalars and copies those with the padding between members.
pub(crate) fn byte_addressed_copies(ll: &str) -> Option<String> {
    rewrite_pass("byte_copies", ll, |ll| flatten(ll, true))
}

fn flatten(ll: &str, copies: bool) -> Option<String> {
    let ir = super::ir::LlModule::parse(ll).ok();
    let mut types = Types::new(ll, ir.as_deref())?;
    for (ir, f) in ir.iter().flat_map(|ir| ir.functions.iter().map(move |f| (ir, f))) {
        for inst in f.carrier_insts() {
            let (Some(name), Some(gep)) = (&inst.result, inst.gep().as_deref()) else { continue };
            if matches!(gep.base.ty, super::ir::LlType::Ptr(0 | 3))
                && super::emitter::functions::constant_overrun(ir, &gep.source_ty, &gep.indices).is_some()
            {
                types.member_walks.entry(f.name.clone()).or_default().insert(name.clone());
            }
        }
    }
    let joined = join_chosen(ll, &types);
    let ll = joined.as_deref().unwrap_or(ll);
    let mut prefix = "air.bytes.".to_string();
    while ll.contains(&prefix) {
        prefix.push_str("x.");
    }
    let mut next = 0;
    let mut lines: Vec<String> = ll.split_inclusive('\n').map(str::to_owned).collect();
    let bodies = Bodies::new(&lines);
    let mut uses = HashMap::<usize, Uses>::default();
    let mut changed = false;
    // Expanding a copy can introduce the first differently typed access to
    // the other allocation, even when its declaration came first.
    loop {
        let mut copied = false;
        for decl in 0..lines.len() {
            let Some(var) = variable(&lines[decl], &types) else { continue };
            let Some(span) = owner(&lines, &bodies, decl, var.name) else { continue };
            let uses = uses.entry(span.start).or_insert_with(|| Uses::new(&lines, span.clone()));
            if let Some(edits) = rewrite(&lines, uses, decl, span.clone(), &var, &types, &prefix, &mut next, copies) {
                for (n, text) in edits {
                    copied |= ["call void @llvm.memcpy.", "call void @llvm.memmove."].iter().any(|copy| lines[n].contains(copy) && !text.contains(copy));
                    if span.contains(&n) {
                        uses.add(n, &text);
                    }
                    lines[n] = text;
                }
                changed = true;
            }
        }
        if !copied {
            break;
        }
    }
    changed.then(|| lines.concat())
}

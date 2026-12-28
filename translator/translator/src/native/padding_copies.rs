//! Drop the copies of padding inside thread and threadgroup variables.
//!
//! A compiler that splits the copy of a record copies the bytes between its members too: a memcpy of 3 bytes from byte
//! 21 of `{<3 x i8>, i16, [3 x i32], i8}`, or a load and a store of byte 6 with phis between them. No member has these
//! bytes, so the emitter refuses such an address, and `byte_locals` would turn the variable into an array of bytes.
//! Where nothing else reads what they carry, the copies go and the variable keeps its type.

use super::byte_locals::{access_size, names, Bodies, owner, pointer, replace_name, variable, Types};
use super::ir::{LlGep, LlModule, LlType, LlValue};
use super::lex::{instruction_without_attachments, matching_paren, split_top_level, split_top_level_whitespace};
use super::parse::{parse_function_header, parse_phi, parse_type, parse_value};
use crate::fxhash::{HashMap, HashSet};
use std::collections::BTreeSet;

/// The largest record whose bytes are followed one by one.
const MAX_ROW: u64 = 1024;

struct Var {
    /// One flag for each byte of a row: no member has it. All bytes of a byte array count as such.
    padding: Vec<bool>,
    /// Bytes of its padding may hold data that something reads.
    real: bool,
}

/// Variables and the bytes of their rows that a pointer may name.
type Place = BTreeSet<(usize, u64)>;

struct Body<'a> {
    types: &'a Types,
    /// (result or "", instruction)
    code: Vec<(&'a str, &'a str)>,
    defs: HashMap<&'a str, usize>,
    uses: HashMap<&'a str, Vec<usize>>,
    vars: Vec<Var>,
    places: HashMap<&'a str, Place>,
    /// GEPs whose run-time index leaves its member.
    walks: HashSet<String>,
}

fn has_union(ty: &LlType, types: &Types) -> bool {
    match ty {
        LlType::Named(name) => name.trim_start_matches(['%', '"']).starts_with("union.")
            || types.resolve(ty).is_none_or(|ty| has_union(ty, types)),
        LlType::Array(elem, _) => has_union(elem, types),
        LlType::Struct(fields) | LlType::PackedStruct(fields) => fields.iter().any(|ty| has_union(ty, types)),
        _ => false,
    }
}

fn mark_members(ty: &LlType, at: u64, types: &Types, padding: &mut [bool]) -> Option<()> {
    let actual = types.resolve(ty)?;
    match actual {
        LlType::Struct(fields) | LlType::PackedStruct(fields) => {
            for (field, offset) in fields.iter().zip(types.offsets(actual, fields)?) {
                mark_members(field, at + offset, types, padding)?;
            }
        }
        LlType::Array(elem, n) => {
            let (stride, _) = types.size_align(elem)?;
            for i in 0..u64::from(*n) {
                mark_members(elem, at + i * stride, types, padding)?;
            }
        }
        // the fourth lane of a three lane vector has an index of its own
        _ => {
            let (size, _) = types.size_align(actual)?;
            padding.get_mut(at as usize..(at + size) as usize)?.fill(false);
        }
    }
    Some(())
}

fn row(ty: &LlType, size: u64, types: &Types) -> Option<Var> {
    let mut ty = types.resolve(ty)?;
    if matches!(ty, LlType::Array(elem, _) if **elem == LlType::Int(8)) {
        return (size <= MAX_ROW).then(|| Var { padding: vec![true; size as usize], real: false });
    }
    while let LlType::Array(elem, _) = ty {
        ty = types.resolve(elem)?;
    }
    let (size, _) = types.size_align(ty)?;
    if size == 0 || size > MAX_ROW {
        return None;
    }
    let mut padding = vec![true; size as usize];
    mark_members(ty, 0, types, &mut padding)?;
    Some(Var { padding, real: false })
}

fn gcd(a: u64, b: u64) -> u64 {
    if b == 0 { a } else { gcd(b, a % b) }
}

/// `load T, ptr %p` and `store T %v, ptr %p` as type, stored value and pointer.
fn access(rhs: &str) -> Option<(LlType, Option<&str>, LlValue)> {
    let store = rhs.starts_with("store ");
    let args = split_top_level(rhs.strip_prefix("load ").or_else(|| rhs.strip_prefix("store "))?, ',');
    let text = *split_top_level_whitespace(args[0]).first()?;
    let value = args[0].strip_prefix(text)?.trim();
    Some((parse_type(text).ok()?, store.then_some(value), pointer(args.get(1)?)?))
}

enum Block<'a> {
    Lifetime,
    Copy(&'a str, &'a str, u64),
    Fill(&'a str),
}

fn block(rhs: &str) -> Option<Block<'_>> {
    let call = rhs.strip_prefix("tail ").unwrap_or(rhs).strip_prefix("call void @llvm.")?;
    if call.starts_with("lifetime.") {
        return Some(Block::Lifetime);
    }
    let open = rhs.find('(')?;
    let args = split_top_level(&rhs[open + 1..matching_paren(rhs, open)?], ',');
    let [dst, src, len, "i1 false"] = args[..] else { return None };
    if call.starts_with("memset.") {
        return Some(Block::Fill(src));
    }
    let len = len.split_whitespace().last()?.parse().ok()?;
    call.starts_with("memcpy.").then_some(Block::Copy(dst, src, len))
}

/// The values that a phi, a select or a cast passes on, and whether it is one of these.
fn passed_on(rhs: &str) -> Option<Vec<LlValue>> {
    if let Some(rest) = rhs.strip_prefix("phi ") {
        return Some(parse_phi(rest).ok()?.1.into_iter().map(|(value, _)| value).collect());
    }
    if let Some(rest) = rhs.strip_prefix("select ") {
        let value = |arg: &str| parse_value(split_top_level_whitespace(arg).last()?).ok();
        let args = split_top_level(rest, ',');
        return Some(vec![value(args.get(1)?)?, value(args.get(2)?)?]);
    }
    let rest = rhs.strip_prefix("bitcast ").or_else(|| rhs.strip_prefix("freeze "))?;
    let from = rest.rsplit_once(" to ").map_or(rest, |(from, _)| from);
    Some(vec![parse_value(split_top_level_whitespace(from).last()?).ok()?])
}

impl<'a> Body<'a> {
    fn new(lines: &'a [String], types: &'a Types, walks: HashSet<String>) -> Self {
        let mut body = Body {
            types, code: Vec::new(), defs: HashMap::default(), uses: HashMap::default(), vars: Vec::new(),
            places: HashMap::default(), walks,
        };
        for (n, line) in lines.iter().enumerate() {
            let code = instruction_without_attachments(line).trim();
            let (result, rhs) = code.split_once(" = ").filter(|(name, _)| name.starts_with('%')).unwrap_or(("", code));
            body.code.push((result, rhs));
            body.defs.insert(result, n);
            for name in names(rhs) {
                let uses = body.uses.entry(name).or_default();
                if uses.last() != Some(&n) {
                    uses.push(n);
                }
            }
        }
        body
    }

    fn add(&mut self, name: &'a str, ty: &LlType, size: u64) {
        if let Some(var) = row(ty, size, self.types) {
            self.places.insert(name, Place::from([(self.vars.len(), 0)]));
            self.vars.push(Var { real: has_union(ty, self.types), ..var });
        }
    }

    /// The bytes `value` may name, None for a pointer to something else.
    fn place(&self, value: &LlValue) -> Option<Place> {
        match value {
            LlValue::Local(name) | LlValue::Global(name) => self.places.get(name.as_str()).cloned(),
            LlValue::Gep(gep) => self.step(gep, false),
            _ => None,
        }
    }

    fn step(&self, gep: &LlGep, walks: bool) -> Option<Place> {
        let mut place = self.place(&gep.base.value)?;
        let mut ty = &gep.source_ty;
        for (i, index) in gep.indices.iter().enumerate() {
            let mut count = None;
            if i != 0 {
                let actual = self.types.resolve(ty)?;
                match actual {
                    LlType::Array(elem, n) | LlType::Vector(elem, n) => (ty, count) = (&**elem, Some(u64::from(*n))),
                    LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                        let LlValue::Int(member) = index.value else { return None };
                        let offset = *self.types.offsets(actual, fields)?.get(member as usize)?;
                        ty = &fields[member as usize];
                        place = self.moved(&place, i128::from(offset));
                        continue;
                    }
                    _ => return None,
                }
            }
            let (stride, _) = self.types.size_align(ty)?;
            let number = match index.value {
                LlValue::Int(n) => n as i64,
                LlValue::SignedInt(n) => n,
                LlValue::Zero => 0,
                LlValue::Local(_) => {
                    // A run-time number of an array inside the record stays in the array, unless it is known to leave it.
                    // The walk of a byte pointer is also written as one through the bytes of the first member.
                    let count = count.filter(|n| !walks && *ty != LlType::Int(8) && (1..=MAX_ROW).contains(n));
                    place = match count {
                        Some(n) => (0..n).flat_map(|k| self.moved(&place, i128::from(k * stride))).collect(),
                        None => self.anywhere(&place, stride),
                    };
                    continue;
                }
                _ => return None,
            };
            let LlType::Int(bits @ 8..=64) = index.ty else { return None };
            let number = (number << (64 - bits)) >> (64 - bits);
            place = self.moved(&place, i128::from(number) * i128::from(stride));
        }
        Some(place)
    }

    fn moved(&self, place: &Place, bytes: i128) -> Place {
        place.iter().map(|&(var, at)| {
            (var, (i128::from(at) + bytes).rem_euclid(self.vars[var].padding.len() as i128) as u64)
        }).collect()
    }

    fn anywhere(&self, place: &Place, stride: u64) -> Place {
        place.iter().flat_map(|&(var, at)| {
            let row = self.vars[var].padding.len() as u64;
            let step = gcd(row, stride);
            (0..row / step).map(move |k| (var, (at + k * step) % row))
        }).collect()
    }

    fn padding(&self, (var, at): (usize, u64), k: u64) -> bool {
        let padding = &self.vars[var].padding;
        padding[((at + k) % padding.len() as u64) as usize]
    }

    /// Whether all bytes of an access are padding.
    fn inside(&self, place: &Place, len: u64) -> bool {
        !place.is_empty() && place.iter().all(|&at| (0..len).all(|k| self.padding(at, k)))
    }

    /// The same, in variables whose padding nothing reads.
    fn unread(&self, place: &Place, len: u64) -> bool {
        self.inside(place, len) && place.iter().all(|&(var, _)| !self.vars[var].real)
    }

    fn refuse(&mut self, place: &Place) {
        for &(var, _) in place {
            self.vars[var].real = true;
        }
    }

    fn size(&self, ty: &LlType) -> Option<u64> {
        access_size(ty).or_else(|| self.types.size_align(ty).map(|(size, _)| size))
    }

    /// Follows pointers through GEPs, casts and choices. A choice of a pointer to something else is not followed.
    fn find_places(&mut self) {
        loop {
            let mut changed = false;
            for n in 0..self.code.len() {
                let (result, rhs) = self.code[n];
                if result.is_empty() || !names(rhs).any(|name| self.places.contains_key(name)) {
                    continue;
                }
                let mut place = Place::new();
                if rhs.starts_with("getelementptr ") {
                    if let Ok(LlValue::Gep(gep)) = parse_value(rhs) {
                        place = self.step(&gep, self.walks.contains(result)).unwrap_or_default();
                    }
                } else if ["phi ptr", "select ", "bitcast ptr", "freeze ptr"].iter().any(|op| rhs.starts_with(op)) {
                    for value in passed_on(rhs).unwrap_or_default() {
                        place.extend(self.place(&value).unwrap_or_default());
                    }
                }
                if !place.is_empty() && self.places.get(result).is_none_or(|old| old.len() < place.len()) {
                    self.places.insert(result, place);
                    changed = true;
                }
            }
            if !changed {
                return;
            }
        }
    }

    /// Whether a value is made only of padding, of zeros and of nothing.
    fn from_padding(&self, value: &LlValue, seen: &mut HashSet<String>) -> bool {
        let name = match value {
            LlValue::Undef | LlValue::Zero | LlValue::Int(0) => return true,
            LlValue::Local(name) => name,
            _ => return false,
        };
        if !seen.insert(name.clone()) {
            return true;
        }
        let Some(&n) = self.defs.get(name.as_str()) else { return false };
        let rhs = self.code[n].1;
        if rhs.starts_with("load ") {
            return access(rhs).is_some_and(|(ty, _, ptr)| self.dropped(&ptr, self.size(&ty)));
        }
        passed_on(rhs).is_some_and(|values| values.iter().all(|value| self.from_padding(value, seen)))
    }

    /// Whether a value goes nowhere but into padding.
    fn into_padding(&self, name: &str, seen: &mut HashSet<String>) -> bool {
        if !seen.insert(name.to_owned()) {
            return true;
        }
        self.uses.get(name).is_none_or(|uses| uses.iter().all(|&n| {
            let (result, rhs) = self.code[n];
            if rhs.starts_with("store ") {
                return access(rhs).is_some_and(|(ty, value, ptr)| value == Some(name) && self.dropped(&ptr, self.size(&ty)));
            }
            let chosen_by = rhs.starts_with("select ")
                && split_top_level(rhs, ',').first().is_some_and(|condition| names(condition).any(|used| used == name));
            !chosen_by && passed_on(rhs).is_some() && self.into_padding(result, seen)
        }))
    }

    fn dropped(&self, ptr: &LlValue, len: Option<u64>) -> bool {
        self.place(ptr).zip(len).is_some_and(|(place, len)| self.unread(&place, len))
    }

    fn check_copy(&mut self, dst: Option<Place>, src: Option<Place>, len: u64) {
        let Some(from) = src else { return };
        // Bytes that are padding in a record have no value after a copy of the whole record to a buffer.
        let Some(to) = dst else {
            if self.inside(&from, len) {
                self.refuse(&from);
            }
            return;
        };
        let steps = len.min(MAX_ROW);
        for &a in &from {
            for &b in &to {
                let (read, written) = (self.vars[a.0].real, self.vars[b.0].real);
                let (mut data, mut both) = (false, false);
                for k in 0..steps {
                    let padding = self.padding(a, k);
                    data |= padding && !self.padding(b, k);
                    both |= padding && self.padding(b, k);
                }
                self.vars[a.0].real |= data || both && written;
                self.vars[b.0].real |= both && read;
            }
        }
    }

    fn check(&mut self, n: usize) {
        let (result, rhs) = self.code[n];
        let used: Vec<Place> = names(rhs).filter_map(|name| self.places.get(name).cloned()).collect();
        if used.is_empty() || used.iter().flatten().all(|&(var, _)| self.vars[var].real) && !rhs.contains(" @llvm.memcpy.") {
            return;
        }
        if let Some((ty, value, ptr)) = access(rhs) {
            let stored = value.is_some_and(|value| names(value).any(|name| self.places.contains_key(name)));
            if let (false, Some(place), Some(len)) = (stored, self.place(&ptr), self.size(&ty)) {
                let inside = self.inside(&place, len);
                let touched = place.iter().any(|&at| (0..len).any(|k| self.padding(at, k)));
                let fits = match value {
                    None => !touched || inside && self.into_padding(result, &mut HashSet::default()),
                    Some(value) => !inside
                        || parse_value(value).is_ok_and(|value| self.from_padding(&value, &mut HashSet::default())),
                };
                if !fits {
                    self.refuse(&place);
                }
                return;
            }
        } else if let Some(block) = block(rhs) {
            match block {
                Block::Lifetime | Block::Fill("i8 0") => return,
                Block::Copy(dst, src, len) => {
                    let place = |arg| pointer(arg).and_then(|ptr| self.place(&ptr));
                    let (dst, src) = (place(dst), place(src));
                    return self.check_copy(dst, src, len);
                }
                Block::Fill(_) => {}
            }
        } else if self.places.contains_key(result)
            && passed_on(rhs).is_none_or(|values| values.iter().all(|value| self.place(value).is_some()))
        {
            return;
        }
        for place in used {
            self.refuse(&place);
        }
    }

    /// The lines that go, and the loaded values that become undefined.
    fn edits(&mut self) -> (HashSet<usize>, HashSet<&'a str>) {
        self.find_places();
        loop {
            let before = self.vars.iter().filter(|var| var.real).count();
            for n in 0..self.code.len() {
                self.check(n);
            }
            if self.vars.iter().filter(|var| var.real).count() == before {
                break;
            }
        }
        let (mut gone, mut undefined) = (HashSet::default(), HashSet::default());
        for (n, &(result, rhs)) in self.code.iter().enumerate() {
            let drop = if let Some((ty, _, ptr)) = access(rhs) {
                self.dropped(&ptr, self.size(&ty))
            } else if let Some(Block::Copy(dst, src, len)) = block(rhs) {
                [dst, src].iter().any(|arg| pointer(arg).is_some_and(|ptr| self.dropped(&ptr, Some(len))))
            } else {
                false
            };
            if drop {
                gone.insert(n);
                if !result.is_empty() {
                    undefined.insert(result);
                }
            }
        }
        // the addresses that only these used
        loop {
            let before = gone.len();
            if before == 0 {
                break;
            }
            for (n, &(result, rhs)) in self.code.iter().enumerate() {
                if self.places.contains_key(result) && (rhs.starts_with("getelementptr ") || rhs.starts_with("bitcast "))
                    && self.uses.get(result).is_some_and(|uses| uses.iter().all(|n| gone.contains(n)))
                {
                    gone.insert(n);
                }
            }
            if gone.len() == before {
                break;
            }
        }
        (gone, undefined)
    }
}

pub(crate) fn without_padding_copies(ll: &str) -> Option<String> {
    super::ir::parse_cache::rewrite_pass("padding_copies", ll, without_padding_copies_afresh)
}

fn without_padding_copies_afresh(ll: &str) -> Option<String> {
    let types = Types::new(ll, Some(&*LlModule::parse(ll).ok()?))?;
    let lines: Vec<String> = ll.split_inclusive('\n').map(str::to_owned).collect();
    let bodies = Bodies::new(&lines);
    let globals: Vec<_> = lines.iter().enumerate().filter(|(_, line)| line.starts_with('@')).filter_map(|(n, line)| {
        let var = variable(line, &types)?;
        Some((owner(&lines, &bodies, n, var.name)?.start, var))
    }).collect();
    let mut out = String::with_capacity(ll.len());
    let mut changed = false;
    let mut at = 0;
    while at < lines.len() {
        out.push_str(&lines[at]);
        at += 1;
        if !lines[at - 1].starts_with("define ") {
            continue;
        }
        let end = at + lines[at..].iter().position(|line| line.trim_end() == "}")?;
        let walks = parse_function_header(lines[at - 1].trim()).ok()
            .and_then(|f| types.member_walks.get(&f.name)).cloned().unwrap_or_default();
        let mut body = Body::new(&lines[at..end], &types, walks);
        for (_, var) in globals.iter().filter(|(start, _)| *start == at) {
            body.add(var.name, &var.ty, var.size);
        }
        for var in lines[at..end].iter().filter_map(|line| variable(line, &types)) {
            body.add(var.name, &var.ty, var.size);
        }
        let (gone, undefined) = body.edits();
        changed |= !gone.is_empty();
        for (n, line) in lines[at..end].iter().enumerate().filter(|(n, _)| !gone.contains(n)) {
            let dead: HashSet<&str> = names(body.code[n].1).filter(|name| undefined.contains(name)).collect();
            out.push_str(&dead.into_iter().fold(line.clone(), |line, name| replace_name(&line, name, "undef")));
        }
        at = end;
    }
    changed.then_some(out)
}

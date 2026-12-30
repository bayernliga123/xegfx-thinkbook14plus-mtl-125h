//! On the last retry, thread memory holds Metal indices. Only image users need handles.
use crate::fxhash::{HashMap, HashSet};
use crate::layout::{self, AirDataLayout};
use crate::native::ir::{parse_cache::rewrite_pass, LlType};
use crate::native::{
    inline_all_internal_calls_for_retry, local_names, matching_paren, parse_llvm_type_prefix,
    split_instruction_operands, split_top_level, strip_comment,
};
use crate::{meta, passes, reflect, spirv_module};

const HANDLE: &str = "ptr addrspace(1)";

// An integer load bypasses the emitter's local pointer-field sidecar.
// Recover the pointer before the first attempt, not after a successful emission.
pub(crate) fn canonical_handle_loads(ll: &str) -> Result<Option<String>, String> {
    if !ll.contains("alloca ") || !ll.contains("load i") || !ll.contains("store ptr addrspace(")
        || !(ll.contains("!\"air.texture\"") || ll.contains("!\"air.sampler\""))
    {
        return Ok(None);
    }
    let text = super::canonical_air_text(ll);
    let lines: Vec<_> = text.split_inclusive('\n').collect();
    let nodes: HashMap<_, _> = text.lines().filter_map(|line| {
        let (id, body) = line.trim().split_once(" = !{")?;
        Some((id, body.strip_suffix('}')?))
    }).collect();
    let types = Types {
        named: text.lines().filter_map(|line| {
            let (name, body) = line.split_once(" = type ")?;
            Some((name.to_owned(), parse_llvm_type_prefix(body).ok()?))
        }).collect(),
        layout: AirDataLayout::from_ir(&text)?,
    };
    let mut edits = HashMap::<usize, String>::default();
    for stage in ["!air.kernel", "!air.vertex", "!air.fragment"] {
        let Some(entries) = nodes.get(stage) else { continue };
        for id in split_top_level(entries, ',') {
            let Some(entry) = nodes.get(id.trim()) else { continue };
            let parts = split_top_level(entry, ',');
            let [function, _, list, ..] = parts.as_slice() else { continue };
            let Some(symbol) = function.trim().strip_prefix("ptr ") else { continue };
            let prefix = format!("{symbol}(");
            let Some(start) = lines.iter().position(|s| s.starts_with("define ") && s.contains(&prefix)) else { continue };
            let Some(end) = (start + 1..lines.len()).find(|&i| lines[i].trim() == "}") else { continue };
            let Some(params) = super::air_text::call_arguments(lines[start]) else { continue };
            let Some(list) = nodes.get(list.trim()) else { continue };
            let params = split_top_level(params, ',');
            let mut handles = HashMap::default();
            for id in split_top_level(list, ',') {
                let Some(arg) = nodes.get(id.trim()) else { continue };
                let fields = split_top_level(arg, ',');
                let [index, role, ..] = fields.as_slice() else { continue };
                let Some(index) = index.trim().strip_prefix("i32 ").and_then(|s| s.parse::<usize>().ok()) else { continue };
                let ty = match role.trim() {
                    "!\"air.texture\"" => HANDLE,
                    "!\"air.sampler\"" => "ptr addrspace(2)",
                    _ => continue,
                };
                if let Some(param) = params.get(index).filter(|p| p.trim().starts_with(ty)) {
                    handles.insert(super::air_text::last_token(param), ty);
                }
            }
            if handles.is_empty() { continue }
            let body: Vec<_> = lines[start + 1..end].iter().map(|s| s.trim()).collect();
            recover_handle_loads(&body, &types, &handles, start + 1, &mut edits)?;
        }
    }
    Ok((!edits.is_empty()).then(|| lines.iter().enumerate()
        .map(|(i, line)| edits.get(&i).map_or(*line, String::as_str)).collect()))
}

pub(crate) fn rewrite(ll: &str) -> Option<String> {
    if !ll.contains("!\"air.texture\"") || !ll.contains("alloca ") || ll.contains("%view.") {
        return None;
    }
    rewrite_pass("texture_slots", ll, |ll| {
        let inlined = inline_all_internal_calls_for_retry(ll);
        lower(inlined.as_deref().unwrap_or(ll), Mode::Views)
    })
}

// Keep additional transformations off the path of any successful slot rewrite.
pub(crate) fn rewrite_indirect(ll: &str) -> Option<String> {
    if !ll.contains("!\"air.texture\"") || !ll.contains("alloca ") || ll.contains("%view.") {
        return None;
    }
    rewrite_pass("indirect_texture_slots", ll, |ll| {
        let inlined = inline_all_internal_calls_for_retry(ll);
        let ll = inlined.as_deref().unwrap_or(ll);
        if ll.contains("@air.get_null_texture") || ll.contains("store ptr %") {
            return lower(ll, Mode::Indirect);
        }
        // Forward computed buffer addresses using dominance, then remove the
        // stores left without readers before inferring the remaining texture slots.
        let forwarded = crate::native::inline_and_forward_object_fields(ll)?;
        let cleaned = crate::native::forward_local_pointer_fields(&forwarded)?;
        lower(&cleaned, Mode::Indirect)
    })
}

#[derive(Clone, Copy, PartialEq)]
enum Mode {
    Views,
    Indirect,
    Fixed,
    Choices,
}

impl Mode {
    fn fixed(self) -> bool {
        matches!(self, Self::Fixed | Self::Choices)
    }
}

pub(crate) fn rewrite_choices(ll: &str) -> Option<String> {
    if !ll.contains("alloca ") && !ll.contains("phi ptr addrspace(1) ") && !ll.contains("phi i64 ") && !ll.contains("select i1 ") {
        return None;
    }
    fixed_slots(ll, Mode::Choices, "texture_choices")
}

pub(crate) fn rewrite_fixed(ll: &str) -> Option<String> {
    if !ll.contains("alloca ") { return None }
    fixed_slots(ll, Mode::Fixed, "fixed_texture_slots")
}

fn fixed_slots(ll: &str, mode: Mode, pass: &'static str) -> Option<String> {
    if !ll.contains("!\"air.texture\"") || ll.contains("%view.") || ll.contains("\nview.") {
        return None;
    }
    rewrite_pass(pass, ll, |ll| {
        // Keep all stores for the proof, including those an earlier forwarding pass could drop.
        let inlined = crate::native::inline_all_internal_calls_ungated(ll);
        let bound = lower(inlined.as_deref().unwrap_or(ll), mode)?;
        // Only now can the integer-local pass join the scalar fields of selected
        // records. Resolve adjacent samplers first, while their types are intact.
        let bound = crate::native::resolve_sampler_memory(&bound).unwrap_or(bound);
        if bound.contains(", ptr %") && (bound.contains("select i1 ") || bound.contains("phi ptr [")) {
            return Some(crate::native::byte_addressed_locals(&bound).unwrap_or(bound));
        }
        Some(bound)
    })
}

// A sampled array that missed heap routing would index past a single descriptor.
// Storage arrays have their own driver-backed array at the first storage binding.
pub(crate) fn routed(module: &spirv_module::Module, layout: reflect::DescriptorLayout) -> bool {
    use spirv::{Decoration, Op};
    use spirv_module::Operand::{Decoration as Deco, IdRef, LiteralBit32};
    let mut globals = crate::idmap::GlobalSites::default();
    for inst in &module.annotations {
        let [IdRef(id), Deco(Decoration::Binding), LiteralBit32(binding)] = inst.operands.as_slice() else { continue };
        if *binding != layout.sampled_textures.start { continue }
        let defs = &module.types_global_values;
        let Some(ptr) = globals.find(defs, *id).and_then(|v| v.result_type) else { continue };
        let Some(IdRef(ty)) = globals.find(defs, ptr).and_then(|p| p.operands.get(1)) else { continue };
        if globals.find(defs, *ty).is_some_and(|t| t.class.opcode == Op::TypeArray) {
            return false;
        }
    }
    true
}

// Expand only a complete, unit-stride walk with no effects except zero and null initialization.
// Keeping the original block and its exit preserves every successor phi.
fn expand_constructors(ll: &str, start: usize, body: &[&str], mode: Mode) -> Option<String> {
    let defs: HashMap<_, _> = body.iter().enumerate().filter_map(|(i, line)| {
        let (name, rhs) = line.split_once(" = ")?;
        Some((name, (i, rhs)))
    }).collect();
    let mut out: Vec<_> = ll.lines().map(str::to_owned).collect();
    let mut budget = 4096usize;
    for (i, line) in body.iter().enumerate() {
        let Some((cur, phi)) = line.split_once(" = phi ptr ") else { continue };
        let label = body[i.checked_sub(1)?].strip_suffix(':')?;
        let arms = split_instruction_operands(phi);
        let [first, back] = arms.as_slice() else { return None };
        let (begin, _) = first.strip_prefix('[')?.split_once(',')?;
        let (next, pred) = back.strip_prefix('[')?.split_once(',')?;
        let next = next.trim();
        if pred.trim().strip_suffix(']')?.trim() != format!("%{label}") { return None }
        let (step, advance) = *defs.get(next)?;
        let (element, stride) = gep(advance)?.split_once(", ptr ")?;
        if stride != format!("{cur}, i64 1") || step <= i { return None }
        let (done, cmp) = body.get(step + 1)?.split_once(" = icmp eq ptr ")?;
        let (lhs, end) = cmp.split_once(", ")?;
        let branch = split_instruction_operands(body.get(step + 2)?);
        let [test, exit, repeat] = branch.as_slice() else { return None };
        if lhs != next || *test != format!("br i1 {done}") || *repeat != format!("label %{label}") { return None }

        let (end_line, end_gep) = *defs.get(end)?;
        let (base, count) = gep(end_gep)?.rsplit_once(", i64 ")?;
        let count = count.parse::<usize>().ok()?;
        let (array, root) = base.split_once(", ptr ")?;
        let root = root.strip_suffix(", i64 0")?;
        if count == 0 || array != format!("[{count} x {element}]")
            || split_instruction_operands(defs.get(root)?.1.strip_prefix("alloca ")?)[0] != array
            || gep(defs.get(begin.trim())?.1)? != format!("{base}, i64 0") { return None }

        let mut removed = HashSet::default();
        removed.extend([cur, next, end, done]);
        let mut fields = HashMap::default();
        fields.insert(cur, "");
        let mut nulls = HashSet::default();
        let mut code = String::new();
        for &op in &body[i + 1..step] {
            if let Some((name, rhs)) = op.split_once(" = ") {
                if null_texture(rhs) {
                    nulls.insert(name);
                    code.push_str(&format!("  {op}\n"));
                } else {
                    let path = gep(rhs)?.strip_prefix(&format!("{element}, ptr {cur}, i64 0"))?;
                    if !path.starts_with(',') { return None }
                    fields.insert(name, path);
                    removed.insert(name);
                }
            } else {
                let parts = split_instruction_operands(op.strip_prefix("store ")?);
                if let Some(value) = parts.first()?.strip_prefix("ptr addrspace(1) ") {
                    // A second constructor may reuse the first one's null.
                    if !nulls.contains(value) {
                        let &(at, rhs) = defs.get(value)?;
                        if mode != Mode::Choices || at >= i || !null_texture(rhs) { return None }
                        nulls.insert(value);
                    }
                } else {
                    // Repeat scalar zero stores too. The normal memory proof checks overlap.
                    let (ty, value) = parts[0].split_once(' ')?;
                    if mode != Mode::Choices || value != "0" || !matches!(ty, "i8" | "i16" | "i32" | "i64") {
                        return None;
                    }
                }
                let field = parts.get(1)?.strip_prefix("ptr ")?;
                let path = fields.get(field)?;
                budget = budget.checked_sub(count)?;
                for j in 0..count {
                    let p = format!("%view.init.{i}.{budget}.{j}");
                    code.push_str(&format!("  {p} = getelementptr {base}, i64 {j}{path}\n  {}\n",
                        super::byte_locals::replace_name(op, field, &p)));
                }
            }
        }
        if nulls.is_empty() || body.iter().enumerate().any(|(k, s)| {
            k != end_line && !(i..=step + 2).contains(&k) && local_names(s).any(|v| removed.contains(v))
        }) { return None }
        out[start + end_line].clear();
        for s in &mut out[start + i..=start + step + 2] { s.clear(); }
        out[start + i] = format!("{code}  br {exit}");
    }
    Some(out.join("\n"))
}

fn gep(rhs: &str) -> Option<&str> {
    let rest = rhs.strip_prefix("getelementptr ")?;
    Some(rest.strip_prefix("inbounds ").unwrap_or(rest))
}

fn null_texture(rhs: &str) -> bool {
    super::lex::direct_call(rhs).is_some_and(|c| c.callee.starts_with("@air.get_null_texture_")
        && c.head == HANDLE && c.args.is_empty() && !c.tail.contains('['))
}

struct Types {
    named: HashMap<String, LlType>,
    layout: Option<AirDataLayout>,
}

impl Types {
    fn size(&self, ty: &LlType) -> Option<u64> {
        let (size, align) = layout::type_size_align_in(ty, &self.named, self.layout.as_ref(), 0)?;
        size.checked_next_multiple_of(align)
    }

    fn fields(&self, ty: &LlType, fields: &[LlType]) -> Option<Vec<u64>> {
        Some(layout::struct_layout_in(fields, matches!(ty, LlType::PackedStruct(_)), &self.named, self.layout.as_ref(), 0)?.0)
    }

    // Record the wrapper at each possible handle, including members reached by a cast to the aggregate's address.
    fn slots<'a>(&'a self, ty: &LlType, base: u64, out: &mut Vec<(u64, &'a str)>) -> Option<()> {
        match ty {
            LlType::Named(name) => {
                let (name, body) = self.named.get_key_value(name)?;
                let first = out.len();
                self.slots(body, base, out)?;
                for (_, owner) in &mut out[first..] {
                    if owner.is_empty() { *owner = name; }
                }
            }
            LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                for (field, offset) in fields.iter().zip(self.fields(ty, fields)?) {
                    self.slots(field, base.checked_add(offset)?, out)?;
                }
            }
            LlType::Array(elem, n) if *n != 0 => {
                let start = out.len();
                self.slots(elem, base, out)?;
                let end = out.len();
                if end > start {
                    let stride = self.size(elem)?;
                    if (end - start).checked_mul(*n as usize)? > 65536 { return None }
                    for i in 1..*n {
                        for j in start..end {
                            let (offset, name) = out[j];
                            out.push((offset.checked_add(stride.checked_mul(i.into())?)?, name));
                        }
                    }
                }
            }
            LlType::Ptr(1) => out.push((base, "")),
            _ => {}
        }
        Some(())
    }

    fn handle_owner<'a>(&'a self, record: &str, path: &[u32]) -> Option<&'a str> {
        let (mut owner, mut ty) = self.named.get_key_value(record)?;
        for &index in path {
            while let LlType::Named(name) = ty { (owner, ty) = self.named.get_key_value(name)?; }
            ty = match ty {
                LlType::Array(elem, len) if index < *len => elem,
                LlType::Struct(fields) | LlType::PackedStruct(fields) => fields.get(index as usize)?,
                _ => return None,
            };
        }
        matches!(ty, LlType::Ptr(1)).then_some(owner.as_str())
    }

    fn offsets(&self, source: &str, indices: &[&str], allocation: Option<(u64, &HashMap<&str, u32>)>) -> Option<Vec<u64>> {
        let source = parse_llvm_type_prefix(source).ok()?;
        let mut ty = &source;
        let mut offsets = vec![0u64];
        for (i, index) in indices.iter().enumerate() {
            let width = index.split_whitespace().next()?;
            let index = index.split_whitespace().last()?;
            if allocation.is_some() && !index.starts_with('%') {
                // GEP sign-extends short indices. An unsigned spelling can step backwards.
                let bits = width.strip_prefix('i')?.parse::<u32>().ok()?;
                if bits == 0 || bits > 64 || index.parse::<u64>().ok()? >> (bits - 1) != 0 { return None }
            }
            let (stride, count) = if i == 0 {
                (self.size(ty)?, 1)
            } else {
                while let LlType::Named(name) = ty { ty = self.named.get(name)?; }
                match ty {
                    LlType::Array(elem, n) => {
                        ty = elem;
                        (self.size(ty)?, *n)
                    }
                    LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                        let field = index.parse::<usize>().ok()?;
                        let delta = *self.fields(ty, fields)?.get(field)?;
                        ty = fields.get(field)?;
                        for at in &mut offsets { *at = at.checked_add(delta)?; }
                        continue;
                    }
                    _ => return None,
                }
            };
            if index.starts_with('%') {
                // LLVM permits a walk out of a member array into its neighbours.
                // Its declared length bounds the choices only for a full allocation.
                if let Some((bytes, bounds)) = allocation {
                    let entire = bytes != 0 && offsets == [0] && stride.checked_mul(count.into())? == bytes;
                    if !entire && bounds.get(index).is_none_or(|&limit| limit > count) { return None }
                }
                if i == 0 || offsets.len().checked_mul(count as usize)? > 65536 { return None }
                let len = offsets.len();
                for j in 1..count {
                    for k in 0..len {
                        offsets.push(offsets[k].checked_add(stride.checked_mul(j.into())?)?);
                    }
                }
            } else {
                let delta = stride.checked_mul(index.parse().ok()?)?;
                for at in &mut offsets { *at = at.checked_add(delta)?; }
            }
        }
        Some(offsets)
    }
}

type Place<'a> = (&'a str, u64);
type Choices<'a> = HashMap<&'a str, Vec<(u32, &'a str)>>;
type Addresses<'a> = HashMap<&'a str, HashSet<Place<'a>>>;

fn recover_handle_loads(
    body: &[&str], types: &Types, handles: &HashMap<&str, &str>,
    start: usize, edits: &mut HashMap<usize, String>,
) -> Result<(), String> {
    use super::lex::instruction_without_attachments;
    let mut stores = Vec::new();
    for &line in body {
        let Some(rest) = line.strip_prefix("store ") else { continue };
        let parts = split_instruction_operands(rest);
        let [value, dst, ..] = parts.as_slice() else { continue };
        let Some((ty, value)) = value.rsplit_once(' ') else { continue };
        let Some(&space) = handles.get(value) else { continue };
        if ty != space { continue }
        if let Some(dst) = dst.strip_prefix("ptr ") { stores.push((dst, space)); }
    }
    if stores.is_empty() { return Ok(()) }
    let Some((places, _, _)) = address_map(body, types, false, true) else {
        return Ok(());
    };
    let mut aliases = Vec::new();
    for (i, &line) in body.iter().enumerate() {
        let Some((name, rhs)) = line.split_once(" = ") else { continue };
        let Some(rest) = rhs.strip_prefix("load ") else { continue };
        let parts = split_instruction_operands(rest);
        let [ty, src, ..] = parts.as_slice() else { continue };
        let Some(bits) = ty.strip_prefix('i').and_then(|n| n.parse::<u32>().ok()) else { continue };
        let Some(reads) = src.strip_prefix("ptr ").and_then(|p| places.get(p)) else { continue };
        let bytes = u64::from(bits).div_ceil(8);
        let mut handle = None;
        for &(dst, space) in &stores {
            let Some(writes) = places.get(dst) else { continue };
            for &(root, at) in writes {
                for &(base, offset) in reads {
                    if root != base || offset >= at.saturating_add(8) || at >= offset.saturating_add(bytes) {
                        continue;
                    }
                    if bits != 64 || at != offset || handle.replace(space).is_some_and(|old| old != space) {
                        return Err(format!("native emitter: integer load {name} exposes opaque handle bytes"));
                    }
                }
            }
        }
        let Some(space) = handle else { continue };
        let mut casts = Vec::new();
        for (j, &user) in body.iter().enumerate() {
            let (result, op) = user.split_once(" = ").unwrap_or(("", user));
            if !local_names(op).any(|v| v == name) { continue }
            if result.is_empty() || instruction_without_attachments(op) != format!("inttoptr i64 {name} to {space}") {
                return Err(format!("native emitter: integer load {name} exposes opaque handle bytes"));
            }
            casts.push((j, result));
        }
        let Some(&(_, result)) = casts.first() else { continue };
        edits.insert(start + i, format!("  {result} = load {space},{}\n", rest.split_once(',').unwrap().1));
        for (j, cast) in casts {
            edits.insert(start + j, String::new());
            if cast != result { aliases.push((cast, result)); }
        }
    }
    for (old, new) in aliases {
        for (i, &line) in body.iter().enumerate() {
            if !local_names(line).any(|v| v == old) { continue }
            let s = edits.entry(start + i).or_insert_with(|| format!("  {line}\n"));
            *s = super::byte_locals::replace_name(s, old, new);
        }
    }
    Ok(())
}

fn operands(rhs: &str) -> Option<Vec<&str>> {
    if let Some(rest) = rhs.strip_prefix("phi ") {
        let (_, arms) = rest.split_once('[')?;
        return arms.split('[').map(|arm| Some(arm.split_once(',')?.0.trim())).collect();
    }
    let parts = split_instruction_operands(rhs.strip_prefix("select ")?);
    if parts.len() != 3 { return None }
    parts[1..].iter().map(|arm| arm.split_whitespace().last()).collect()
}

// A member's declared length alone is not a bound. Recognize a zero-based
// counter whose only backedge increments it and exits at the constant limit.
fn loop_bounds<'a>(body: &[&'a str]) -> HashMap<&'a str, u32> {
    let mut bounds = HashMap::default();
    let mut start = 0;
    for (i, &line) in body.iter().enumerate() {
        if line.ends_with(':') { start = i; }
        let Some(cond) = line.strip_prefix("br i1 ") else { continue };
        let parts = split_instruction_operands(cond);
        let [test, exit, back] = parts.as_slice() else { continue };
        let Some(latch) = back.strip_prefix("label %") else { continue };
        if exit == back || Some(latch) != body[start].strip_suffix(':') { continue }
        let defs: HashMap<_, _> = body[start..i].iter().filter_map(|s| s.split_once(" = ")).collect();
        let Some((next, limit)) = defs.get(test).and_then(|s| s.strip_prefix("icmp eq i32 ")).and_then(|s| s.split_once(", ")) else { continue };
        let Ok(limit @ 1..=2_147_483_647) = limit.parse::<u32>() else { continue };
        let Some(add) = defs.get(next).and_then(|s| s.strip_prefix("add ")) else { continue };
        let Some(counter) = add.strip_suffix(", 1").and_then(|s| s.split_whitespace().last()) else { continue };
        let Some(phi) = defs.get(counter).and_then(|s| s.strip_prefix("phi i32 ")) else { continue };
        let arms = split_instruction_operands(phi);
        if arms.len() == 2 && arms.iter().any(|s| s.starts_with("[ 0, "))
            && arms.contains(&format!("[ {next}, %{latch} ]").as_str()) {
            bounds.insert(counter, limit);
        }
    }
    for &line in body {
        if let Some((name, src)) = line.split_once(" = zext i32 ") {
            if let Some(&limit) = src.strip_suffix(" to i64").and_then(|v| bounds.get(v)) {
                bounds.insert(name, limit);
            }
        }
    }
    bounds
}

// A choice or a loop can refer to more than one alloca or offset.
fn addresses<'a>(body: &[&'a str], types: &'a Types, fixed: bool) -> Option<(Addresses<'a>, HashMap<Place<'a>, &'a str>, HashMap<&'a str, u64>)> {
    address_map(body, types, fixed, false)
}

fn address_map<'a>(body: &[&'a str], types: &'a Types, fixed: bool, all: bool) -> Option<(Addresses<'a>, HashMap<Place<'a>, &'a str>, HashMap<&'a str, u64>)> {
    let mut addresses = Addresses::default();
    let mut sizes = HashMap::default();
    let bounds = if fixed { loop_bounds(body) } else { HashMap::default() };
    let mut scratch = HashSet::default();
    let mut slots = HashMap::default();
    let mut steps = Vec::new();
    for &line in body {
        let Some((name, rhs)) = line.split_once(" = ") else { continue };
        if let Some(rest) = rhs.strip_prefix("alloca ") {
            let ty = parse_llvm_type_prefix(split_instruction_operands(rest).first()?).ok()?;
            let size = types.size(&ty)?;
            let mut fields = Vec::new();
            types.slots(&ty, 0, &mut fields)?;
            if fixed && matches!(&ty, LlType::Array(elem, _) if **elem == LlType::Int(8)) {
                scratch.insert(name);
            }
            if all || !fields.is_empty() || scratch.contains(name) {
                if fixed && split_instruction_operands(rest)[1..].iter().any(|p| !p.starts_with("align ")) {
                    return None;
                }
                sizes.insert(name, size);
                addresses.entry(name).or_default().insert((name, 0));
                for (at, wrapper) in fields { slots.insert((name, at), wrapper); }
            }
        } else if let Some(rest) = rhs.strip_prefix("getelementptr ") {
            let parts = split_instruction_operands(rest.strip_prefix("inbounds ").unwrap_or(rest));
            if let [source, base, indices @ ..] = parts.as_slice() {
                if let Some(base) = base.strip_prefix("ptr ").filter(|b| b.starts_with('%')) {
                    let allocation = fixed.then(|| (sizes.get(base).copied().unwrap_or(0), &bounds));
                    steps.push((name, base, types.offsets(source, indices, allocation)));
                }
            }
        } else if let Some(base) = rhs.strip_prefix("bitcast ptr ") {
            steps.push((name, base.split_whitespace().next()?, Some(vec![0])));
        } else if rhs.starts_with("phi ptr [") || rhs.starts_with("select i1 ") && rhs.contains(", ptr %") {
            for base in operands(rhs)? { steps.push((name, base, Some(vec![0]))); }
        }
    }
    // Bound cyclic pointer walks and products of dynamic array indices on the refusal path.
    let mut budget = 1_000_000usize;
    loop {
        let mut changed = false;
        for (name, base, deltas) in &steps {
            let Some(from) = addresses.get(base) else { continue };
            let deltas = deltas.as_ref()?;
            budget = budget.checked_sub(from.len().checked_mul(deltas.len())?)?;
            let from = from.clone();
            let dest = addresses.entry(*name).or_default();
            for (root, offset) in from {
                for delta in deltas {
                    let at = offset.checked_add(*delta)?;
                    if fixed && at >= sizes[root] { return None }
                    if at < sizes[root] { changed |= dest.insert((root, at)); }
                }
            }
        }
        if !changed { break }
    }
    for (name, base, _) in steps {
        if addresses.contains_key(name) && !addresses.contains_key(base) { return None }
    }
    if !scratch.is_empty() {
        scratch_slots(body, &addresses, &scratch, &sizes, &mut slots)?;
    }
    Some((addresses, slots, sizes))
}

// Derive byte-buffer fields from typed sources before checking any accesses,
// including earlier writes and uses on backedges.
fn scratch_slots<'a>(
    body: &[&str], addresses: &Addresses<'a>, scratch: &HashSet<&str>,
    sizes: &HashMap<&str, u64>, slots: &mut HashMap<Place<'a>, &'a str>,
) -> Option<()> {
    for line in body {
        let Some((_, tail)) = line.split_once("@llvm.memcpy.") else { continue };
        let args = copy_args(tail)?;
        let Some(dst) = addresses.get(local_names(args[0]).last()?) else { continue };
        if !dst.iter().any(|p| scratch.contains(p.0)) { continue }
        let src = addresses.get(local_names(args[1]).last()?)?;
        let len = args[2].split_whitespace().last()?.parse::<u64>().ok()?;
        if src.iter().any(|p| scratch.contains(p.0)) { return None }
        for &(d, base) in dst {
            if !scratch.contains(d) || base.checked_add(len)? > sizes[d] { return None }
        }
        for (_, to) in copied_fields(dst, src, len, slots)? {
            slots.insert(to, "");
        }
    }
    Some(())
}

// SSA names and memory locations share a graph. Only the former use this offset.
const SSA: u64 = u64::MAX;

#[derive(Default)]
struct Flow<'a> {
    sources: HashMap<Place<'a>, Vec<Place<'a>>>,
    stores: Vec<(usize, &'a str)>,
    loads: HashMap<&'a str, usize>,
    choices: HashMap<&'a str, usize>,
    casts: HashMap<&'a str, &'a str>,
    inserts: Vec<(usize, &'a str)>,
    nulls: HashSet<&'a str>,
    buffers: HashSet<&'a str>,
}

impl<'a> Flow<'a> {
    fn link(&mut self, dst: Place<'a>, src: Place<'a>) {
        self.sources.entry(dst).or_default().push(src);
    }

    fn copy(
        &mut self, slots: &HashMap<Place<'a>, &'a str>,
        dst: &HashSet<Place<'a>>, src: &HashSet<Place<'a>>, len: u64,
    ) -> Option<()> {
        for &(d, start) in dst {
            for &(root, at) in slots.keys() {
                if root != d || at >= start.checked_add(len)? || at + 8 <= start { continue }
                let delta = at.checked_sub(start)?;
                if delta + 8 > len || src.is_empty() { return None }
                for &(s, base) in src {
                    let from = (s, base.checked_add(delta)?);
                    slots.get(&from)?;
                    self.link((d, at), from);
                }
            }
        }
        Some(())
    }

    // Inlined returns can be assembled one leaf at a time and extracted a
    // record at a time. Keep complete index paths, including the wrapper field.
    fn returned_fields(&mut self, body: &[&'a str], types: &'a Types, wrappers: &mut HashSet<&'a str>, mode: Mode) -> Option<()> {
        type Fields<'a> = HashMap<Vec<u32>, &'a str>;
        let mut records = HashMap::<&str, Fields<'a>>::default();
        let mut budget = 1_000_000usize;
        for (i, &line) in body.iter().enumerate() {
            let Some((name, rhs)) = line.split_once(" = ") else { continue };
            let insert = rhs.starts_with("insertvalue ");
            if !insert && !rhs.starts_with("extractvalue ") { continue }
            let parts = split_instruction_operands(rhs);
            let base = parts[0].split_whitespace().last()?;
            let previous = records.get(base);
            let handle = insert && parts.get(1)?.starts_with("ptr addrspace(1) ");
            if previous.is_none() && !handle { continue }
            let path = parts.get(if insert { 2.. } else { 1.. })?.iter()
                .map(|p| p.parse::<u32>().ok()).collect::<Option<Vec<_>>>()?;
            if path.is_empty() { return None }
            let mut fields = Fields::default();
            if let Some(previous) = previous {
                for (at, &source) in previous {
                    budget = budget.checked_sub(at.len())?;
                    if insert {
                        // A whole member overwrite also kills every nested leaf.
                        if !at.starts_with(&path) { fields.insert(at.clone(), source); }
                    } else if at == &path {
                        self.link((name, SSA), (source, SSA));
                        self.loads.insert(name, i);
                    } else if let Some(rest) = at.strip_prefix(path.as_slice()) {
                        fields.insert(rest.to_vec(), source);
                    }
                }
            }
            if handle {
                let (mut record, _) = parts[0].strip_prefix("insertvalue ")?.rsplit_once(' ')?;
                let mut indices = path.as_slice();
                // An array passed by value can omit the outer named record.
                if mode == Mode::Choices {
                    while let Some(array) = record.strip_prefix('[') {
                        let (len, element) = super::parse::split_vector_type(array.strip_suffix(']')?).ok()?;
                        let (&index, rest) = indices.split_first()?;
                        if index >= len { return None }
                        record = element;
                        indices = rest;
                    }
                }
                wrappers.insert(types.handle_owner(record, indices)?);
                let source = parts[1].strip_prefix("ptr addrspace(1) ")?;
                self.inserts.push((i, source));
                fields.insert(path, source);
            }
            if !fields.is_empty() { records.insert(name, fields); }
        }
        // No changed aggregate can escape, including a use before its definition.
        for &line in body {
            let rhs = line.split_once(" = ").map_or(line, |(_, rhs)| rhs);
            for value in local_names(rhs).filter(|v| records.contains_key(v)) {
                if !(rhs.starts_with("insertvalue ") || rhs.starts_with("extractvalue "))
                    || rhs.split_once(',')?.0.split_whitespace().last()? != value {
                    return None;
                }
            }
        }
        Some(())
    }

    // Type inference joins uses in both directions. A later merge cannot
    // introduce a new argument into an earlier read of a separate field.
    fn reaching<'b>(&'b self, value: &'b str, budget: &mut usize) -> Option<HashSet<Place<'b>>> {
        let mut seen = HashSet::default();
        let mut stack = vec![(value, SSA)];
        while let Some(node) = stack.pop() {
            if !seen.insert(node) { continue }
            if let Some(inputs) = self.sources.get(&node) {
                *budget = budget.checked_sub(inputs.len())?;
                stack.extend(inputs);
            }
        }
        Some(seen)
    }

    // A component has one static type. Walk in both directions to include aliases and loop backedges.
    fn infer(
        &self, args: &HashMap<&'a str, (&'a str, u32)>, unique: &mut HashMap<Place<'a>, &'a str>,
        dynamic: &mut Choices<'a>, mode: Mode,
    ) -> Option<(HashMap<Place<'a>, &'a str>, HashSet<&'a str>)> {
        let fixed = mode.fixed();
        let mut adjacent = HashMap::<_, Vec<_>>::default();
        for (&dst, sources) in &self.sources {
            for &src in sources {
                if src.1 == SSA && (args.contains_key(src.0) || self.nulls.contains(src.0) || self.buffers.contains(src.0)) { continue }
                adjacent.entry(dst).or_default().push(src);
                adjacent.entry(src).or_default().push(dst);
            }
        }
        let mut seen = HashSet::default();
        let mut types = HashMap::default();
        let mut used = HashSet::default();
        for &slot in self.sources.keys() {
            // A handle passed directly to an image or returned by an inlined helper
            // may have no memory field to start the walk from.
            if (slot.1 == SSA && mode != Mode::Choices) || seen.contains(&slot) { continue }
            let mut stack = vec![slot];
            let mut component = Vec::new();
            let mut kind: Option<&'a str> = None;
            let mut buffer = None;
            let mut foreign = false;
            let mut may_be_null = false;
            let mut bound = HashSet::default();
            while let Some(node) = stack.pop() {
                if !seen.insert(node) { continue }
                component.push(node);
                if let Some(next) = adjacent.get(&node) { stack.extend(next.iter().copied()); }
                let Some(inputs) = self.sources.get(&node) else {
                    // Neither an argument nor a tracked definition, e.g. an argument-buffer load.
                    foreign = true;
                    continue;
                };
                for &(value, off) in inputs {
                    if off != SSA { continue }
                    may_be_null |= self.nulls.contains(value);
                    if self.buffers.contains(value) && buffer.replace(value).is_some_and(|old| old != value) {
                        return None;
                    }
                    if let Some(&(ty, _)) = args.get(value) {
                        if kind.replace(ty).is_some_and(|old| old != ty) { return None }
                        bound.insert(value);
                    }
                }
            }
            // A neighbouring device pointer can be forwarded only when every
            // copy has the same argument and all its reads are plain loads.
            if let Some(arg) = buffer {
                if kind.is_some() || foreign || may_be_null || component.iter().any(|&(v, off)|
                    off == SSA && !self.loads.contains_key(v)) { return None }
                unique.extend(component.iter().map(|&node| (node, arg)));
                types.extend(component.into_iter().map(|node| (node, "")));
            } else if let Some(ty) = kind {
                if foreign { return None }
                if fixed || may_be_null {
                    if component.iter().any(|&(name, off)| off == SSA
                        && !self.loads.contains_key(name) && !self.casts.contains_key(name)
                        && !self.choices.contains_key(name)) {
                        return None;
                    }
                    if fixed && (may_be_null || bound.len() > 1) {
                        if bound.len() > 8 { return None }
                        let mut targets: Vec<_> = bound.iter().map(|&arg| (args[arg].1, arg)).collect();
                        targets.sort_unstable();
                        if targets.windows(2).any(|w| w[0].0 == w[1].0) { return None }
                        for &(name, off) in &component {
                            if off == SSA { dynamic.insert(name, targets.clone()); }
                        }
                    } else {
                        if bound.len() != 1 { return None }
                        let arg = *bound.iter().next()?;
                        unique.extend(component.iter().map(|&node| (node, arg)));
                    }
                } else {
                    used.extend(bound);
                }
                types.extend(component.into_iter().map(|node| (node, ty)));
            }
        }
        Some((types, used))
    }
}

fn copy_args(tail: &str) -> Option<Vec<&str>> {
    let open = tail.find('(')?;
    let args = split_top_level(&tail[open + 1..matching_paren(tail, open)?], ',');
    (args.len() >= 3).then_some(args)
}

// A known source alone does not prove that a write precedes this read.
fn check_read<'a>(
    places: &HashSet<Place<'a>>, slots: &HashMap<Place<'a>, &str>, initialized: impl Fn(&Place<'a>) -> bool,
    whole_handle: bool, size: u64,
) -> Option<()> {
    for &(root, start) in places {
        let end = start.checked_add(size)?;
        for &(r, at) in slots.keys() {
            if r != root || at >= end || at + 8 <= start { continue }
            if !whole_handle || start != at || !initialized(&(r, at)) { return None }
        }
    }
    Some(())
}

// Flow::copy checks the destination. Also account for every source slot,
// so no handle bytes can become scalar data.
fn copied_fields<'a>(
    dst: &HashSet<Place<'a>>, src: &HashSet<Place<'a>>, len: u64, slots: &HashMap<Place<'a>, &str>,
) -> Option<Vec<(Place<'a>, Place<'a>)>> {
    let mut fields = Vec::new();
    if src.len().checked_mul(slots.len())? > 1_000_000 { return None }
    for &(root, start) in src {
        let end = start.checked_add(len)?;
        for &(r, at) in slots.keys() {
            if r != root || at >= end || at + 8 <= start { continue }
            if at + 8 > end || fields.len().checked_add(dst.len())? > 65536 { return None }
            for &(d, base) in dst {
                fields.push(((r, at), (d, base.checked_add(at.checked_sub(start)?)?)));
            }
        }
    }
    Some(fields)
}

// Switch cases can be on separate lines. Phi predecessors never use 'label'.
fn dominators(body: &[&str]) -> super::cfg::graph::Dominators {
    let mut order = Vec::new();
    let mut edges = HashMap::<String, Vec<String>>::default();
    let mut label = "";
    for &line in body.iter().filter(|s| !s.is_empty()) {
        if let Some(name) = line.strip_suffix(':') {
            label = name;
            order.push(name.to_owned());
        } else if order.is_empty() {
            order.push(String::new());
        }
        for (i, word) in line.match_indices("label") {
            let tail = line[i + word.len()..].trim_start();
            if !tail.starts_with('%') { continue }
            if let Some(target) = local_names(tail).next() {
                edges.entry(label.to_owned()).or_default().push(target[1..].to_owned());
            }
        }
    }
    super::cfg::graph::dominators_from_edges(&order, &edges)
}

fn memory<'a>(
    body: &[&'a str], types: &'a Types, addresses: &Addresses<'a>, slots: &HashMap<Place<'a>, &'a str>,
    sizes: &HashMap<&str, u64>, mode: Mode,
) -> Option<(Flow<'a>, HashSet<usize>)> {
    let mut flow = Flow::default();
    let mut nulls = HashSet::default();
    let mut dead = HashSet::default();
    let mut aggregates = Addresses::default();
    let mut pending = HashSet::<Place<'a>>::default();
    let fixed = mode.fixed();
    let fits = |places: &HashSet<Place<'_>>, len: u64| {
        places.iter().all(|&(root, at)| len <= sizes[root] - at)
    };
    let dom = fixed.then(|| dominators(body));
    let mut writes = HashMap::<Place<'a>, &str>::default();
    let mut exit: Option<&str> = None;
    let mut label = "";
    let mut block_start = 0;
    for (i, &line) in body.iter().enumerate() {
        let (name, rhs) = line.split_once(" = ").unwrap_or(("", line));
        if let Some(block) = line.strip_suffix(':') {
            if !pending.is_empty() && exit.take()? != block { return None }
            label = block;
            block_start = i + 1;
            continue;
        }
        if line.is_empty() { continue }
        // Only earlier singleton writes count, and their block must dominate this use.
        let initialized = |p: &Place<'a>| writes.get(p).is_some_and(|b| dom.as_ref().is_some_and(|d| d.dominates(b, label)));
        if fixed {
            if rhs.contains("@air.get_null_texture") && !null_texture(rhs) { return None }
            if local_names(rhs).any(|v| addresses.contains_key(v)) && !addresses.contains_key(name) {
                if let Some(call) = super::lex::direct_call(rhs) {
                    if call.tail.contains('[') { return None }
                    match call.callee {
                        "@llvm.lifetime.end.p0" => continue,
                        "@llvm.lifetime.start.p0" => {
                            let places = addresses.get(local_names(call.args).last()?)?;
                            if places.iter().any(|p| writes.keys().any(|q| q.0 == p.0)) {
                                // Reused scratch must be fully refilled before any read.
                                let &(root, at) = places.iter().next()?;
                                if mode != Mode::Choices || places.len() != 1 || at != 0 { return None }
                                let copy = super::lex::direct_call(body.get(i + 1)?)?;
                                let args = split_top_level(copy.args, ',');
                                if !matches!(copy.callee, "@llvm.memcpy.p0.p0.i64" | "@llvm.memcpy.p0.p0.i32")
                                    || addresses.get(local_names(args.first()?).last()?)? != places
                                    || args.get(2)?.split_whitespace().last()?.parse::<u64>().ok()? != sizes[root] {
                                    return None;
                                }
                                writes.retain(|p, _| p.0 != root);
                            }
                            continue;
                        }
                        "@llvm.memcpy.p0.p0.i64" | "@llvm.memcpy.p0.p0.i32" => {}
                        _ => return None,
                    }
                } else {
                    let op = rhs.strip_prefix("load ").or_else(|| rhs.strip_prefix("store "))?;
                    if op.starts_with("volatile ") || op.starts_with("atomic ") { return None }
                    let parts = split_instruction_operands(op);
                    let places = addresses.get(parts.get(1)?.strip_prefix("ptr ")?)?;
                    let size = types.size(&parse_llvm_type_prefix(parts[0]).ok()?)?;
                    if !fits(places, size) { return None }
                    if rhs.starts_with("load ") {
                        let whole = parts[0] == HANDLE || mode == Mode::Choices && parts[0] == "i64";
                        check_read(places, slots, initialized, whole, size)?;
                    }
                }
            }
        }
        if line.contains("@air.get_null_texture") {
            nulls.insert(name);
            continue;
        }
        // A default constructor may initialize an array in a loop. Ignore its null stores only
        // if every possible destination is definitely overwritten on exit before any read.
        if !pending.is_empty() && rhs.starts_with("br i1 ") && exit.is_none() {
            let targets: Vec<_> = rhs.split(", label %").skip(1).map(|s| s.split(',').next().unwrap()).collect();
            if targets.len() != 2 || !targets.contains(&label) { return None }
            if body[block_start..i].iter().any(|s| s.contains("load ") ||
                s.contains("call ") && !s.contains("@air.get_null_texture")) {
                return None;
            }
            exit = targets.into_iter().find(|&t| t != label);
            continue;
        }
        if rhs.starts_with("getelementptr ") || rhs.starts_with("bitcast ptr ") || rhs.starts_with("icmp ") ||
           rhs.starts_with("alloca ") || rhs.starts_with("phi ptr [") || rhs.starts_with("select i1 ") && rhs.contains(", ptr %") {
            continue;
        }
        if let Some(rest) = rhs.strip_prefix("store ") {
            if rest.starts_with("volatile ") || rest.starts_with("atomic ") { return None }
            let parts = split_instruction_operands(rest);
            let dst = parts.get(1)?.strip_prefix("ptr ").and_then(|p| addresses.get(p));
            if local_names(parts[0]).any(|v| addresses.contains_key(v) || dst.is_none() && aggregates.contains_key(v)) {
                return None;
            }
            let Some(dst) = dst else { continue };
            let value = parts[0].split_whitespace().last()?;
            if mode == Mode::Views && nulls.contains(value) && parts[0].starts_with(HANDLE) {
                if !dst.iter().any(|p| slots.contains_key(p)) { return None }
                pending.extend(dst.iter().filter(|p| slots.contains_key(*p)).copied());
                dead.insert(i);
                continue;
            }
            let ty = parse_llvm_type_prefix(parts[0]).ok()?;
            if let Some(src) = aggregates.get(value) {
                flow.copy(slots, dst, src, types.size(&ty)?)?;
                continue;
            }
            let size = types.size(&ty)?;
            for &(root, at) in dst {
                if slots.contains_key(&(root, at)) {
                    if !matches!(ty, LlType::Ptr(1) | LlType::Int(64)) { return None }
                    if dst.len() == 1 {
                        pending.remove(&(root, at));
                        if fixed { writes.entry((root, at)).or_insert(label); }
                    }
                    flow.link((root, at), (value, SSA));
                } else if slots.keys().any(|&(r, p)| r == root && p < at.saturating_add(size) && p + 8 > at) {
                    return None;
                }
            }
            if dst.iter().any(|p| slots.contains_key(p)) {
                if !dst.iter().all(|p| slots.contains_key(p)) { return None }
                flow.stores.push((i, value));
            }
            continue;
        }
        if !pending.is_empty() { return None }
        if let Some(rest) = rhs.strip_prefix("load ") {
            let parts = split_instruction_operands(rest);
            let Some(src) = parts.get(1)?.strip_prefix("ptr ").and_then(|p| addresses.get(p)) else { continue };
            if parts[0] == HANDLE || parts[0] == "i64" {
                if src.iter().any(|p| slots.contains_key(p)) {
                    for &p in src {
                        slots.get(&p)?;
                        flow.link((name, SSA), p);
                    }
                    if parts[0] == HANDLE || mode == Mode::Choices { flow.loads.insert(name, i); }
                }
            } else if matches!(parse_llvm_type_prefix(parts[0]).ok()?,
                LlType::Named(_) | LlType::Array(..) | LlType::Struct(_) | LlType::PackedStruct(_))
            {
                aggregates.insert(name, src.clone());
            }
        } else if let Some(rest) = rhs.strip_prefix("ptrtoint ptr addrspace(1) ") {
            let Some((src, _)) = rest.split_once(" to i64") else { continue };
            flow.casts.insert(name, src);
            flow.link((name, SSA), (src, SSA));
        } else if mode == Mode::Choices && rhs.starts_with("inttoptr i64 ") {
            let cast = super::lex::instruction_without_attachments(rhs);
            let Some(src) = cast.strip_prefix("inttoptr i64 ")?.strip_suffix(" to ptr addrspace(1)") else { continue };
            flow.link((name, SSA), (src, SSA));
            flow.choices.insert(name, i);
        } else if rhs.starts_with("phi ptr addrspace(1) ") || rhs.starts_with("select i1 ") && rhs.contains(", ptr addrspace(1) ")
            || mode == Mode::Choices && (rhs.starts_with("phi i64 ") || rhs.starts_with("select i1 ") && rhs.contains(", i64 ")) {
            for value in operands(rhs)? { flow.link((name, SSA), (value, SSA)); }
            flow.choices.insert(name, i);
        } else if let Some((_, tail)) = rhs.split_once("@llvm.memcpy.") {
            let args = copy_args(tail)?;
            let from = |s: &str| addresses.get(local_names(s).last()?);
            let dst = from(*args.first()?);
            let src = from(*args.get(1)?);
            if dst.is_some() || src.is_some() {
                let len = args.get(2)?.split_whitespace().last()?.parse().ok()?;
                let (dst, src) = (dst?, src?);
                if fixed {
                    if !fits(dst, len) || !fits(src, len) || !matches!(*args.get(3)?, "i1 false" | "i1 0") { return None }
                    let fields = copied_fields(dst, src, len, slots)?;
                    if fields.iter().any(|(from, to)| !initialized(from) || !slots.contains_key(to)) {
                        return None;
                    }
                    if dst.len() == 1 {
                        for (_, to) in fields {
                            writes.entry(to).or_insert(label);
                        }
                    }
                }
                flow.copy(slots, dst, src, len)?;
            }
        } else if !rhs.contains("@llvm.lifetime.") && local_names(rhs).any(|v| addresses.contains_key(v) || aggregates.contains_key(v)) {
            return None;
        }
    }
    if mode != Mode::Views { flow.nulls = nulls; }
    pending.is_empty().then_some((flow, dead))
}

// A closed local record can store addresses of mutable texture objects. Its fields
// hold object indices, distinct from the Metal indices read through them later.
fn index_local_references(ll: &str, start: usize, body: &[&str], types: &Types) -> Option<String> {
    let mut out: Vec<_> = ll.lines().map(str::to_owned).collect();
    let mut locals = HashMap::default();
    let mut fields = HashMap::default();
    let entry_end = body.iter().position(|s| s.starts_with("br ") || s.starts_with("switch ")).unwrap_or(body.len());
    for (i, &line) in body.iter().enumerate() {
        let Some((name, rhs)) = line.split_once(" = ") else { continue };
        if let Some(rest) = rhs.strip_prefix("alloca ").filter(|_| i < entry_end) {
            let parts = split_instruction_operands(rest);
            if parts[1..].iter().all(|p| p.starts_with("align ")) {
                locals.insert(name, (i, parts[0]));
            }
        } else if let Some(rest) = rhs.strip_prefix("getelementptr ") {
            let parts = split_instruction_operands(rest.strip_prefix("inbounds ").unwrap_or(rest));
            let [ty, base, indices @ ..] = parts.as_slice() else { continue };
            let Some(root) = base.strip_prefix("ptr ") else { continue };
            if let Some(offsets) = types.offsets(ty, indices, None) {
                if let [at] = offsets.as_slice() { fields.insert(name, (root, *at)); }
            }
        }
    }
    let mut objects = HashMap::default();
    let mut record = None;
    let mut element = None;
    for &line in body {
        if !line.starts_with("store ptr %") { continue }
        let (value, dst) = line.strip_prefix("store ptr ")?.split_once(", ptr ")?;
        let &(root, _) = fields.get(dst.split(',').next()?)?;
        if record.replace(root).is_some_and(|old| old != root) { return None }
        let &(i, ty) = locals.get(value)?;
        if element.replace(ty).is_some_and(|old| old != ty) { return None }
        let index = objects.len();
        objects.entry(value).or_insert((i, index));
    }
    let (root, ty) = (record?, element?);
    let item = parse_llvm_type_prefix(ty).ok()?;
    let mut slots = Vec::new();
    types.slots(&item, 0, &mut slots)?;
    if slots.is_empty() || objects.len() > 65536 / slots.len() || objects.contains_key(root) {
        return None;
    }
    let &(decl, record_ty) = locals.get(root)?;
    let bytes = types.size(&parse_llvm_type_prefix(record_ty).ok()?)?;
    if bytes % 8 != 0 || bytes == 0 || bytes / 8 > 65536 { return None }
    let table = format!("[{} x i64]", bytes / 8);
    out[start + decl] = format!("  {root} = alloca {table}, align 8");
    let pool = format!("[{} x {ty}]", objects.len());
    let first = objects.values().map(|&(i, _)| i).min()?;
    let stride = types.size(&item)?;
    let mut alignment = 1;
    for (&value, &(i, index)) in &objects {
        let align = body[i].split_once(", align ").map_or(Some(1), |(_, a)| a.parse::<u64>().ok())?;
        if !align.is_power_of_two() || stride % align != 0 { return None }
        alignment = alignment.max(align);
        out[start + i] = format!("  {value} = getelementptr inbounds {pool}, ptr %view.objects, i64 0, i64 {index}");
    }
    out[start + first].insert_str(0, &format!("  %view.objects = alloca {pool}, align {alignment}\n"));

    let mut aliases = HashSet::default();
    aliases.insert(root);
    for &line in body {
        if let Some((cast, base)) = line.split_once(" = bitcast ptr ") {
            if base.strip_suffix(" to ptr") == Some(root) { aliases.insert(cast); }
        }
    }
    let mut initialized = HashSet::default();
    let field = |v: &str| fields.get(v).filter(|(base, _)| *base == root).map(|&(_, at)| at);
    for (i, &line) in body.iter().enumerate() {
        let (name, rhs) = line.split_once(" = ").unwrap_or(("", line));
        if rhs.contains("@llvm.lifetime.") || aliases.contains(name) { continue }
        if let Some(at) = field(name) {
            if at >= bytes || at % 8 != 0 { return None }
            out[start + i] = format!("  {name} = getelementptr inbounds {table}, ptr {root}, i64 0, i64 {}", at / 8);
        } else if local_names(rhs).any(|v| aliases.contains(v) || field(v).is_some()) {
            let (op, ptr) = rhs.split_once(", ptr ")?;
            let ptr = ptr.split(',').next()?;
            let offset = field(ptr)?;
            out[start + i] = if let Some(src) = op.strip_prefix("store ptr ") {
                let &(_, index) = objects.get(src)?;
                if i < entry_end { initialized.insert(offset); }
                format!("  store i64 {index}, ptr {ptr}, align 8")
            } else if op == "load ptr" && initialized.contains(&offset) {
                format!("  %view.object.{i} = load i64, ptr {ptr}, align 8\n  {name} = getelementptr inbounds {pool}, ptr %view.objects, i64 0, i64 %view.object.{i}")
            } else { return None };
        }
    }
    Some(out.join("\n"))
}

// The default performs no image access. Only a constructor null can reach it.
fn dispatch(line: &str, value: &str, targets: &[(u32, &str)], index: usize, i: usize, join: &str) -> Option<String> {
    use super::byte_locals::replace_name;
    use super::lex::{direct_call, split_top_level_whitespace};
    use std::fmt::Write;

    let call = direct_call(line)?;
    let empty = format!("view.null.{i}");
    let mut code = if let [(slot, _)] = targets {
        format!("  %view.present.{i} = icmp eq i64 %view.index.{index}, {slot}
  br i1 %view.present.{i}, label %view.case.{i}.{slot}, label %{empty}\n")
    } else {
        let mut switch = format!("  %view.slot.{i} = trunc i64 %view.index.{index} to i32
  switch i32 %view.slot.{i}, label %{empty} [\n");
        for (slot, _) in targets {
            writeln!(switch, "    i32 {slot}, label %view.case.{i}.{slot}").ok()?;
        }
        switch + "  ]\n"
    };
    let mut incoming = Vec::new();
    for &(slot, arg) in targets {
        let case = format!("view.case.{i}.{slot}");
        let mut op = replace_name(line, value, arg);
        if let Some(result) = call.result {
            let tmp = format!("%view.value.{i}.{slot}");
            op = replace_name(&op, result, &tmp);
            incoming.push(format!("[ {tmp}, %{case} ]"));
        }
        writeln!(code, "{case}:\n  {op}\n  br label %{join}").ok()?;
    }
    write!(code, "{empty}:\n  br label %{join}\n{join}:").ok()?;
    if let Some(result) = call.result {
        let ty = split_top_level_whitespace(call.head).last().copied()?;
        let zero = if call.callee.starts_with("@air.is_null_texture") { "true" } else { "zeroinitializer" };
        incoming.push(format!("[ {zero}, %{empty} ]"));
        write!(code, "\n  {result} = phi {ty} {}", incoming.join(", ")).ok()?;
    }
    Some(code)
}

// Rewrite every consumer or abandon the candidate. Keep the last split of each original block.
fn bind_images(
    body: &[&str], out: &mut [String], flow: &Flow<'_>, bindings: &HashMap<Place<'_>, &str>,
    dynamic: &Choices<'_>, stage: passes::Stage, mode: Mode,
) -> Option<()> {
    use super::byte_locals::replace_name;
    use super::lex::direct_call;
    let mut changed = false;
    let mut budget = 1_000_000usize;
    let tracked = |v: &str| bindings.contains_key(&(v, SSA)) || dynamic.contains_key(v) || flow.nulls.contains(v);
    let mut block = None;
    let mut splits = HashMap::default();
    for (i, &line) in body.iter().enumerate() {
        if let Some(label) = line.strip_suffix(':') { block = Some(label); }
        if let Some((name, _)) = line.split_once(" = ") {
            if tracked(name) {
                if !dynamic.contains_key(name) || flow.casts.contains_key(name) { out[i].clear(); }
                continue;
            }
        }
        let mut uses = local_names(&out[i]).filter(|v| tracked(v));
        let Some(value) = uses.next() else { continue };
        if uses.next().is_some() || flow.casts.contains_key(value) { return None }
        if let Some(&arg) = bindings.get(&(value, SSA)).filter(|arg| flow.buffers.contains(**arg)) {
            let (_, rhs) = line.split_once(" = ")?;
            if !rhs.starts_with("getelementptr ") && !rhs.starts_with("load ") { return None }
            let forwarded = replace_name(line, value, arg);
            drop(uses);
            out[i] = format!("  {forwarded}");
            continue;
        }
        let call = direct_call(line)?;
        let op = call.callee.strip_prefix('@')?;
        if !crate::air_intrinsics::air_image_intrinsic(op) { return None }
        let first = call.args.strip_prefix(HANDLE)?.split(',').next()?;
        if first.split_whitespace().last()? != value { return None }
        changed = true;
        let code = if let Some(targets) = dynamic.get(value) {
            // Branching on a per-lane slot can invalidate implicit fragment derivatives.
            if stage == passes::Stage::Fragment { return None }
            let index = *flow.loads.get(value).or_else(|| flow.choices.get(value))?;
            let join = format!("view.join.{i}");
            let mut targets = targets.clone();
            if mode == Mode::Choices {
                let reaching = flow.reaching(value, &mut budget)?;
                targets.retain(|&(_, arg)| reaching.contains(&(arg, SSA)));
                if targets.is_empty() { return None }
            }
            let code = dispatch(line, value, &targets, index, i, &join)?;
            if let Some(before) = block {
                splits.insert(before, join);
            } else if mode != Mode::Choices || body.iter().any(|line| line.contains(" = phi ")) {
                // An unnamed entry is safe to split only when no phi needs its old label.
                return None;
            }
            code
        } else {
            format!("  {}", replace_name(line, value, bindings.get(&(value, SSA))?))
        };
        drop(uses);
        out[i] = code;
    }
    for (before, after) in splits {
        for line in out.iter_mut().filter(|s| s.contains(" = phi ")) {
            *line = line.split_inclusive('\n')
                .map(|s| crate::native::relabel_phi_preds(s, Some(before), &after)).collect();
        }
    }
    changed.then_some(())
}

fn lower(ll: &str, mode: Mode) -> Option<String> {
    let lines: Vec<_> = ll.lines().map(|s| strip_comment(s).trim()).collect();
    let mut nodes = HashMap::default();
    let mut next = 0u32;
    let mut named = HashMap::default();
    for (i, line) in lines.iter().enumerate() {
        if let Some((node, body)) = line.split_once(" = !{") {
            nodes.insert(node, (i, body.strip_suffix('}')?));
        }
        if let Some((node, _)) = line.split_once(" = ") {
            if let Some(id) = node.strip_prefix('!').and_then(|n| n.parse::<u32>().ok()) {
                next = next.max(id.checked_add(1)?);
            }
        }
        if let Some((name, ty)) = line.split_once(" = type ") {
            if let Ok(ty) = parse_llvm_type_prefix(ty) { named.insert(name.to_owned(), ty); }
        }
    }
    layout::check_type_expansion(&named).ok()?;
    let types = Types { named, layout: AirDataLayout::from_ir(ll).ok()? };
    let (stage, key) = [
        (passes::Stage::Kernel, "!air.kernel"),
        (passes::Stage::Fragment, "!air.fragment"),
        (passes::Stage::Vertex, "!air.vertex"),
    ]
        .into_iter().find(|(_, key)| nodes.contains_key(key))?;
    let root = nodes.get(nodes.get(key)?.1)?.1;
    let root = split_top_level(root, ',');
    let &(list, _) = nodes.get(root.get(2)?)?;
    let entry = root.first()?.strip_prefix("ptr ")?;
    let signature = format!("{entry}(");
    let header = lines.iter().position(|line| line.starts_with("define ") && line.contains(&signature))?;
    let open = lines[header].find(&signature)? + entry.len();
    let close = matching_paren(lines[header], open)?;
    let params = split_top_level(&lines[header][open + 1..close], ',');
    let metadata = crate::parse_stage_meta(ll, stage);
    let mut args = HashMap::default();
    let mut buffers = HashSet::default();
    for (i, param) in params.iter().enumerate() {
        let i = i as u32;
        let (slot, ty) = match (&metadata.kern, &metadata.frag, &metadata.vert) {
            (Some(m), _, _) => {
                if mode.fixed() && matches!(m.role_of(i), Some(meta::KernRole::Buffer(_))) && param.starts_with(HANDLE) {
                    buffers.insert(local_names(param).last()?);
                }
                let Some(meta::KernRole::Texture(t)) = m.role_of(i) else { continue };
                (*t, m.texture_type_name(i)?)
            }
            (_, Some(m), _) => {
                let Some(meta::FragRole::Texture(t)) = m.role_of(i) else { continue };
                (*t, m.texture_type_name(i)?)
            }
            (_, _, Some(m)) => {
                let Some(meta::VertRole::Texture(t)) = m.role_of(i) else { continue };
                (*t, m.texture_type_name(i)?)
            }
            _ => return None,
        };
        if param.starts_with(HANDLE) && slot < reflect::TEXTURE_ARGUMENT_COUNT && !meta::texture_shape_from_name(ty).array_ref {
            args.insert(local_names(param).last()?, (ty, slot));
        }
    }
    let start = header + 1;
    let body = &lines[start..start + lines[start..].iter().position(|line| *line == "}")?];
    if mode.fixed() && body.iter().any(|s| s.contains(" = phi ptr [")) && body.iter().any(|s| s.contains("@air.get_null_texture")) {
        return lower(&expand_constructors(ll, start, body, mode)?, mode);
    }
    if mode == Mode::Indirect && body.iter().any(|line| line.starts_with("store ptr %")) {
        if ll.contains("%view.objects") { return None }
        return lower(&index_local_references(ll, start, body, &types)?, Mode::Indirect);
    }
    let (addresses, slots, sizes) = addresses(body, &types, mode.fixed())?;
    let (mut flow, dead) = memory(body, &types, &addresses, &slots, &sizes, mode)?;
    let mut wrappers = HashSet::default();
    flow.buffers = buffers;
    if mode.fixed() { flow.returned_fields(body, &types, &mut wrappers, mode)?; }
    let mut unique = HashMap::default();
    let mut dynamic = Choices::default();
    let (inferred, used) = flow.infer(&args, &mut unique, &mut dynamic, mode)?;
    if mode.fixed() && (slots.keys().any(|p| !inferred.contains_key(p))
        || flow.loads.keys().any(|name| !inferred.contains_key(&(*name, SSA)))) { return None }
    if slots.keys().any(|p| p.0 == "%view.objects" && !inferred.contains_key(p)) { return None }
    if used.is_empty() && unique.is_empty() && dynamic.is_empty() { return None }
    let mut views = std::collections::BTreeMap::<_, (usize, u32)>::new();
    for arg in used {
        let &(ty, slot) = args.get(arg)?;
        let (_, count) = views.entry(ty).or_default();
        *count = (*count).max(slot + 1);
    }
    for (id, view) in views.values_mut().enumerate() { view.0 = id; }

    let mut out: Vec<_> = ll.lines().map(str::to_owned).collect();
    let mut extra = String::new();
    let mut refs = String::new();
    for (&ty, &(id, count)) in &views {
        let pos = params.len() + id;
        let node = next.checked_add(id as u32)?;
        extra.push_str(&format!(", ptr nocapture readonly byval([{count} x {HANDLE}]) %view.{id}"));
        refs.push_str(&format!(", !{node}"));
        out.push(format!(
            r#"!{node} = !{{i32 {pos}, !"air.texture", !"air.location_index", i32 0, i32 {count}, !"air.sample", !"air.arg_type_name", !"array<{ty}, {count}>", !"air.arg_name", !"view.{id}"}}"#
        ));
    }
    out[header] = format!("{}{extra}{}", &lines[header][..close], &lines[header][close..]);
    out[list] = format!("{}{refs}}}", lines[list].strip_suffix('}')?);
    let mut bare = HashSet::default();
    for (&place, &wrapper) in &slots {
        if !inferred.contains_key(&place) { continue }
        if wrapper.is_empty() {
            bare.insert(place.0);
        } else {
            wrappers.insert(wrapper);
        }
    }
    for (&place, &wrapper) in &slots {
        if (wrappers.contains(wrapper) || bare.contains(place.0)) && !inferred.contains_key(&place)
            && flow.sources.contains_key(&place) {
            return None;
        }
    }
    for (i, line) in lines.iter().enumerate() {
        if let Some((name, _)) = line.split_once(" = type ") {
            if wrappers.contains(name) {
                out[i] = out[i].replace(HANDLE, "i64");
            }
        }
    }
    for (i, line) in body.iter().enumerate() {
        let Some((name, rhs)) = line.split_once(" = ") else { continue };
        if bare.contains(name) || rhs.starts_with("getelementptr ") &&
            addresses.get(name).is_some_and(|a| a.iter().any(|(root, _)| bare.contains(root))) {
            out[start + i] = out[start + i].replace(HANDLE, "i64");
        }
    }
    for i in dead { out[start + i].clear(); }
    let number = |value: &str| {
        if mode.fixed() && !dynamic.contains_key(value) {
            // All consumers of a forwarded buffer use the argument directly.
            let arg = unique.get(&(value, SSA)).copied().unwrap_or(value);
            if flow.buffers.contains(arg) { return "0".to_owned() }
            if let Some((_, slot)) = args.get(arg) { return slot.to_string() }
        }
        let value = flow.casts.get(value).copied().unwrap_or(value);
        if flow.nulls.contains(value) { return reflect::TEXTURE_ARGUMENT_COUNT.to_string() }
        if let Some((_, slot)) = args.get(value) { return slot.to_string() }
        if let Some(i) = flow.loads.get(value).or_else(|| flow.choices.get(value)) {
            return format!("%view.index.{i}");
        }
        value.to_owned()
    };
    for &(i, value) in &flow.stores {
        if !args.contains_key(value) && !flow.buffers.contains(value) && !inferred.contains_key(&(value, SSA)) {
            if !flow.nulls.contains(value) { continue }
            let dst = split_instruction_operands(body[i])[1].strip_prefix("ptr ")?;
            if !mode.fixed() && !addresses.get(dst)?.iter().all(|p| unique.contains_key(p)) { return None }
        }
        let (_, tail) = body[i].split_once(',')?;
        out[start + i] = format!("  store i64 {},{tail}", number(value));
    }
    if mode.fixed() {
        for &(i, source) in &flow.inserts {
            if !args.contains_key(source) && !inferred.contains_key(&(source, SSA)) { return None }
            if unique.get(&(source, SSA)).is_some_and(|v| flow.buffers.contains(v)) { return None }
            let slot = number(source);
            let (base, rest) = body[i].split_once(", ptr addrspace(1) ")?;
            let path = rest.strip_prefix(source)?;
            out[start + i] = format!("  {base}, i64 {slot}{path}");
        }
    }
    let mut reads: Vec<_> = flow.loads.iter().chain(&flow.choices).collect();
    // Emit the final phi first so an earlier phi can append its handle after the group.
    reads.sort_unstable_by_key(|&(_, &i)| std::cmp::Reverse(i));
    for (&name, &i) in reads {
        let Some(ty) = inferred.get(&(name, SSA)) else { continue };
        if mode.fixed() && !dynamic.contains_key(name) { continue }
        let (_, rhs) = body[i].split_once(" = ")?;
        let index = number(name);
        let mut insert = i;
        let numeric = if flow.loads.contains_key(name) {
            rhs.replacen(HANDLE, "i64", 1)
        } else if rhs.starts_with("phi ") {
            while body.get(insert + 1).is_some_and(|s| s.contains(" = phi ")) { insert += 1; }
            let arms = split_instruction_operands(rhs.strip_prefix("phi ptr addrspace(1) ").or_else(|| rhs.strip_prefix("phi i64 "))?);
            let arms = arms.into_iter().map(|arm| {
                let (value, pred) = arm.strip_prefix('[')?.split_once(',')?;
                Some(format!("[ {},{pred}", number(value.trim())))
            }).collect::<Option<Vec<_>>>()?;
            format!("phi i64 {}", arms.join(", "))
        } else if let Some(rest) = rhs.strip_prefix("inttoptr i64 ") {
            // The integer is already a slot. Keep its SSA copy for backedges.
            format!("add i64 {}, 0", number(rest.split_once(" to ")?.0))
        } else {
            let arms = operands(rhs)?;
            format!("{}, i64 {}, i64 {}", rhs.split_once(',')?.0, number(arms[0]), number(arms[1]))
        };
        out[start + i] = format!("  {index} = {numeric}");
        if mode.fixed() || unique.contains_key(&(name, SSA)) { continue }
        let &(id, count) = views.get(ty)?;
        out[start + insert].push_str(&format!(
            "\n  %view.ptr.{i} = getelementptr inbounds [{count} x {HANDLE}], ptr %view.{id}, i64 0, i64 {index}\n  {name} = load {HANDLE}, ptr %view.ptr.{i}, align 8"
        ));
    }
    if mode.fixed() {
        bind_images(body, &mut out[start..start + body.len()], &flow, &unique, &dynamic, stage, mode)?;
        return Some(out.join("\n") + "\n");
    }
    if !unique.is_empty() {
        // Drop the original pointer conversions only when every use was rewritten.
        for (i, line) in body.iter().enumerate() {
            if let Some((name, _)) = line.split_once(" = ") {
                if flow.nulls.contains(name) || flow.casts.contains_key(name) && unique.contains_key(&(name, SSA)) {
                    out[start + i].clear();
                }
            }
        }
        let mut splits = HashMap::default();
        let mut block = None;
        for (i, &line) in body.iter().enumerate() {
            if let Some(label) = line.strip_suffix(':') { block = Some(label); }
            let rhs = out[start + i].split_once(" = ").map_or(out[start + i].as_str(), |(_, rhs)| rhs);
            let mut handles = local_names(rhs).filter(|v| flow.nulls.contains(v) || unique.contains_key(&(*v, SSA)));
            let Some(name) = handles.next() else { continue };
            if handles.next().is_some() || !rhs.contains("call void @air.write_texture_") { return None }
            drop(handles);
            if !flow.loads.contains_key(name) && !flow.choices.contains_key(name) { return None }
            let arg = unique[&(name, SSA)];
            let (head, tail) = line.split_once(',')?;
            let head = head.strip_suffix(name)?;
            let join = format!("view.join.{i}");
            splits.insert(block?, join.clone());
            let slot = args[arg].1;
            let index = number(name);
            out[start + i] = format!(
                "  %view.present.{i} = icmp eq i64 {index}, {slot}\n  br i1 %view.present.{i}, label %view.write.{i}, label %{join}\nview.write.{i}:\n  {head}{arg},{tail}\n  br label %{join}\n{join}:"
            );
        }
        for (before, after) in splits {
            for line in &mut out[start..start + body.len()] {
                if line.contains(" = phi ") {
                    *line = line.split_inclusive('\n')
                        .map(|s| crate::native::relabel_phi_preds(s, Some(before), &after)).collect();
                }
            }
        }
    }
    Some(out.join("\n") + "\n")
}

#[cfg(test)]
mod tests {
    use super::rewrite;

    fn kernel(body: &str) -> String {
        r#"
%"struct.metal::texture2d" = type { ptr addrspace(1) }
%Pair = type { %"struct.metal::texture2d", %"struct.metal::texture2d" }
%Outer = type { [2 x %Pair] }
define void @k(ptr addrspace(1) %x, ptr addrspace(1) %y, ptr addrspace(2) %ab) {
entry:
BODY
  ret void
}
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 2, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"x"}
!4 = !{i32 1, !"air.texture", !"air.location_index", i32 5, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"y"}
!5 = !{i32 2, !"air.indirect_buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_name", !"ab"}
"#.replace("BODY", body)
    }

    /// clang declares every AIR function it calls, and the emitter takes the types from there.
    fn declared(ll: &str) -> String {
        let mut out = ll.to_string();
        for line in ll.lines() {
            let Some((ret, rest)) = line.split_once("call ").and_then(|(_, call)| call.split_once(" @air.")) else { continue };
            let Some((name, args)) = rest.split_once('(') else { continue };
            if out.contains(&format!("declare {ret} @air.{name}(")) { continue }
            let args = args.rsplit_once(')').map_or(args, |a| a.0);
            let types = super::split_instruction_operands(args).iter()
                .map(|a| a.rsplit_once(' ').map_or(*a, |t| t.0)).collect::<Vec<_>>().join(", ");
            out.push_str(&format!("\ndeclare {ret} @air.{name}({types})\n"));
        }
        out
    }

    fn translate(ll: &str, no_bindless_storage: bool) -> Result<Vec<u8>, String> {
        let (ll, _) = crate::tools::sanitize_ll_text_with_datalayout(&declared(ll));
        let options = crate::passes::TransformOptions { no_bindless_storage, ..Default::default() };
        let stage = if ll.contains("!air.fragment") { crate::passes::Stage::Fragment } else { crate::passes::Stage::Kernel };
        crate::translate_sanitized_native_with_options(&ll, stage, std::path::Path::new(""), options)
    }

    fn refused(ll: &str) {
        assert!(super::rewrite_fixed(ll).is_none(), "{ll}");
        for disabled in [true, false] {
            // An earlier path (including the heap) can still succeed independently.
            if let Ok(bytes) = translate(ll, disabled) {
                crate::spirv_module::load_bytes(bytes).unwrap();
            }
        }
    }

    fn accepted(ll: &str) -> String {
        let out = super::rewrite_fixed(ll).expect("fixed texture retry");
        for disabled in [true, false] {
            for text in [ll, out.as_str()] {
                crate::spirv_module::load_bytes(translate(text, disabled).unwrap()).unwrap();
            }
        }
        out
    }

    fn output_kernel(body: &str) -> String {
        kernel(body).replace("ptr addrspace(2) %ab", "ptr addrspace(1) %ab")
            .replace("air.indirect_buffer", "air.buffer")
            .replace(r#"!"air.read", !"air.arg_name", !"ab""#,
                r#"!"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"ab""#)
    }

    fn checked_choices(ll: &str) -> String {
        let out = super::rewrite_choices(ll).expect("texture choice retry");
        for disabled in [true, false] {
            for text in [ll, out.as_str()] {
                let module = crate::spirv_module::load_bytes(translate(text, disabled).unwrap()).unwrap();
                // The first text may take an earlier path, such as the heap of sampled textures; the second reads each texture itself.
                if text != ll {
                    let reads = module.all_inst_iter().filter(|i| matches!(i.class.opcode,
                        spirv::Op::ImageFetch | spirv::Op::ImageRead | spirv::Op::ImageQuerySize | spirv::Op::ImageQuerySizeLod)).count();
                    assert!(reads >= 2, "no storage heap: {disabled}, {reads} reads");
                }
            }
        }
        out
    }

    fn direct_choice() -> String {
        output_kernel("  %input = load i32, ptr addrspace(1) %ab
  %flag = icmp eq i32 %input, 0
  %pick = select i1 %flag, ptr addrspace(1) %x, ptr addrspace(1) %y
  %other = icmp eq i32 %input, 1
  br i1 %other, label %join, label %alt
alt:
  br label %join
join:
  %h = phi ptr addrspace(1) [ %x, %entry ], [ %pick, %alt ]
  %w = call i32 @width(ptr addrspace(1) %h)
  %s = call ptr addrspace(2) @air.get_read_sampler()
  %r = call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) %h, ptr addrspace(2) %s, <2 x i32> zeroinitializer, <2 x i32> zeroinitializer, i32 0, i32 0)
  %v = extractvalue { <4 x i32>, i8 } %r, 0
  %red = extractelement <4 x i32> %v, i32 0
  %sum = add i32 %red, %w
  store i32 %sum, ptr addrspace(1) %ab") + "
define internal i32 @width(ptr addrspace(1) %t) {
entry:
  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %t, i32 0)
  ret i32 %w
}
declare i32 @air.get_width_texture_2d(ptr addrspace(1), i32)
declare ptr addrspace(2) @air.get_read_sampler()
declare { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1), ptr addrspace(2), <2 x i32>, <2 x i32>, i32, i32)
"
    }

    #[test]
    fn direct_and_inlined_reads_share_the_chosen_texture() {
        let ll = direct_choice();
        let out = checked_choices(&ll);
        assert!(out.contains("select i1 %flag, i64 2, i64 5"));
        assert!(out.contains("phi i64 [ 2, %entry ], [ %view.index."));
        for arg in ["%x", "%y"] {
            assert!(out.contains(&format!("read_texture_2d.u.v4i32(ptr addrspace(1) {arg},")));
            assert!(out.contains(&format!("get_width_texture_2d(ptr addrspace(1) {arg},")));
        }
        let first = crate::texture_choice_retry(&ll, |text| Ok(text.to_owned())).unwrap();
        assert_eq!(first, ll);
    }

    #[test]
    fn direct_choice_requires_known_matching_arguments() {
        let ll = direct_choice();
        for bad in [
            ll.replace("%flag, ptr addrspace(1) %x", "%flag, ptr addrspace(1) undef"),
            ll.replacen("texture2d<uint, sample>", "texture2d<float, sample>", 1),
            ll.replace("!air.kernel", "!air.fragment"),
        ] {
            reject_choice(&bad);
        }
    }

    fn choice_query(body: &str) -> String {
        output_kernel(&format!("  %input = load i32, ptr addrspace(1) %ab
  %flag = icmp eq i32 %input, 0
  {body}
  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %h, i32 0)
  store i32 %w, ptr addrspace(1) %ab")) + "
declare i32 @air.get_width_texture_2d(ptr addrspace(1), i32)
"
    }

    fn reject_choice(ll: &str) {
        assert!(super::rewrite_choices(ll).is_none());
        refused(ll);
    }

    #[test]
    fn integer_slot_copies_and_merges_keep_both_bindings() {
        let ll = choice_query("%a = alloca [2 x ptr addrspace(1)]
  %b = getelementptr [2 x ptr addrspace(1)], ptr %a, i64 0, i64 1
  store ptr addrspace(1) %x, ptr %a
  %bits = load i64, ptr %a
  %initial = inttoptr i64 %bits to ptr addrspace(1)
  %width = call i32 @air.get_width_texture_2d(ptr addrspace(1) %initial, i32 0)
  %other = ptrtoint ptr addrspace(1) %y to i64
  br i1 %flag, label %join, label %alt
alt:
  br label %join
join:
  %n = phi i64 [ %bits, %entry ], [ %other, %alt ]
  store i64 %n, ptr %b
  %copy = load i64, ptr %b
  %pick = select i1 %flag, i64 %copy, i64 %other
  %h = inttoptr i64 %pick to ptr addrspace(1)");
        assert!(super::canonical_handle_loads(&ll).is_err());
        let out = checked_choices(&ll);
        assert!(out.contains("store i64 2, ptr %a"));
        assert!(out.contains("phi i64 [ %view.index.") && out.contains("[ 5, %alt ]"));
        assert_eq!(out.matches("get_width_texture_2d(ptr addrspace(1) %x,").count(), 2);
        assert_eq!(out.matches("get_width_texture_2d(ptr addrspace(1) %y,").count(), 1);
        assert!(out.contains("store i64 %view.index."));
        assert!(out.lines().any(|s| s.contains("select i1 %flag, i64 %view.index.") && s.ends_with(", i64 5")));
        assert!(!out.contains("inttoptr") && !out.contains("ptrtoint"));
        reject_choice(&ll.replace("  %other =", "  %raw = add i64 %bits, 1\n  %other ="));
        reject_choice(&ll.replace("load i64, ptr %a", "load volatile i64, ptr %a"));
        reject_choice(&ll.replace("[ %other, %alt ]", "[ 5, %alt ]"));
    }

    #[test]
    fn array_values_keep_their_full_member_paths() {
        let ll = choice_query("%one = insertvalue [2 x %T] poison, ptr addrspace(1) %x, 0, 0
  %both = insertvalue [2 x %T] %one, ptr addrspace(1) %y, 1, 0
  %left = extractvalue [2 x %T] %both, 0, 0
  %right = extractvalue [2 x %T] %both, 1, 0
  %h = select i1 %flag, ptr addrspace(1) %left, ptr addrspace(1) %right")
            .replace("%T", r#"%"struct.metal::texture2d""#);
        let out = checked_choices(&ll);
        assert!(super::rewrite_choices(&ll.replace("entry:\n", "")).is_some());
        assert!(out.contains("poison, i64 2, 0, 0") && out.contains("%one, i64 5, 1, 0"));
        reject_choice(&ll.replace("%y, 1, 0", "%y, 0, 0"));
    }

    #[test]
    fn constructor_repeats_both_null_and_scalar_initialization() {
        let ll = choice_query("%a = alloca [2 x %R]
  %first = getelementptr [2 x %R], ptr %a, i64 0, i64 0
  %end = getelementptr [2 x %R], ptr %a, i64 0, i64 2
  %null = call ptr addrspace(1) @air.get_null_texture_2d()
  br label %init
init:
  %p = phi ptr [ %first, %entry ], [ %next, %init ]
  store ptr addrspace(1) %null, ptr %p
  %n = getelementptr %R, ptr %p, i64 0, i32 1
  store i32 0, ptr %n
  %next = getelementptr %R, ptr %p, i64 1
  %done = icmp eq ptr %next, %end
  br i1 %done, label %use, label %init
use:
  %pick = select i1 %flag, ptr addrspace(1) %x, ptr addrspace(1) %y
  store ptr addrspace(1) %pick, ptr %first
  %i = and i32 %input, 1
  %at = getelementptr [2 x %R], ptr %a, i64 0, i32 %i, i32 0
  %h = load ptr addrspace(1), ptr %at")
            .replace("define void", "%R = type { ptr addrspace(1), i32 }\ndefine void")
            + "declare ptr addrspace(1) @air.get_null_texture_2d()\n";
        let out = checked_choices(&ll);
        assert_eq!(out.matches("store i32 0, ptr %view.init.").count(), 2);
        assert_eq!(out.matches(&format!("store i64 {},", crate::reflect::TEXTURE_ARGUMENT_COUNT)).count(), 2);
        assert!(out.contains("[ zeroinitializer, %view.null."));
        reject_choice(&ll.replace("store i32 0, ptr %n", "store i32 0, ptr %p"));
    }

    #[test]
    fn restarted_scratch_requires_fresh_contents() {
        let ll = choice_query("%a = alloca ptr addrspace(1)
  %tmp = alloca [8 x i8]
  store ptr addrspace(1) %x, ptr %a
  call void @llvm.lifetime.start.p0(i64 8, ptr %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %tmp, ptr %a, i64 8, i1 false)
  call void @llvm.lifetime.end.p0(i64 8, ptr %tmp)
  %pick = select i1 %flag, ptr addrspace(1) %x, ptr addrspace(1) %y
  store ptr addrspace(1) %pick, ptr %a
  call void @llvm.lifetime.start.p0(i64 8, ptr %tmp)
  call void @llvm.memcpy.p0.p0.i64(ptr %tmp, ptr %a, i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %a, ptr %tmp, i64 8, i1 false)
  %h = load ptr addrspace(1), ptr %a") + "
declare void @llvm.lifetime.start.p0(i64, ptr)
declare void @llvm.lifetime.end.p0(i64, ptr)
";
        let out = checked_choices(&ll);
        assert!(out.contains("select i1 %flag, i64 2, i64 5"));
        let refill = "  call void @llvm.memcpy.p0.p0.i64(ptr %tmp, ptr %a, i64 8, i1 false)\n";
        let last = ll.rfind(refill).unwrap();
        reject_choice(&format!("{}{}", &ll[..last], &ll[last + refill.len()..]));
    }

    fn query(stores: &str) -> String {
        output_kernel(&format!("  %a = alloca [3 x ptr addrspace(1)]
  %b = getelementptr [3 x ptr addrspace(1)], ptr %a, i64 0, i64 1
  %d = getelementptr [3 x ptr addrspace(1)], ptr %a, i64 0, i64 2
  store ptr addrspace(1) %x, ptr %a
  store ptr addrspace(1) %x, ptr %d
  %input = load i32, ptr addrspace(2) %ab
  %flag = icmp ne i32 %input, 0
  {stores}
  %h = load ptr addrspace(1), ptr %b
  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %h, i32 0)
  store i32 %w, ptr addrspace(2) %ab"))
    }

    #[test]
    fn a_complete_prefix_preserves_the_other_field() {
        let ll = query("store ptr addrspace(1) %y, ptr %b
  call void @llvm.memcpy.p0.p0.i64(ptr %a, ptr %d, i64 8, i1 false)");
        assert!(accepted(&ll).contains("get_width_texture_2d(ptr addrspace(1) %y,"));
    }

    #[test]
    fn a_short_gep_index_can_step_back_into_a_different_field() {
        let ll = query("store ptr addrspace(1) %y, ptr %b
  %back = getelementptr ptr addrspace(1), ptr %b, i1 1").replace("%x, ptr %d", "%y, ptr %d");
        refused(&ll.replace("ptr %b\n  %w", "ptr %back\n  %w"));
    }

    #[test]
    fn selected_store_and_backedge_are_not_initializers() {
        refused(&query("%p = select i1 %flag, ptr %a, ptr %b
  store ptr addrspace(1) %x, ptr %p"));
        let loop_read = query("br label %again\nagain:").replace("  ret void", "  store ptr addrspace(1) %x, ptr %b
  br i1 %flag, label %again, label %end
end:
  ret void");
        refused(&loop_read);
    }

    #[test]
    fn overlapping_writes_partial_copies_and_escapes() {
        let ll = query("store ptr addrspace(1) %y, ptr %b");
        for extra in [
            "%mid = getelementptr i8, ptr %a, i64 6\n  store i32 0, ptr %mid, align 1",
            "call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %a, i64 4, i1 false)",
            "call void @llvm.memcpy.p0.p0.i64(ptr %d, ptr %a, i64 16, i1 false)",
            "call void @escape(ptr %b)",
            "call void @escape(ptr %b, ptr @llvm.lifetime.start.p0)",
            "store volatile ptr addrspace(1) %y, ptr %b",
            "store ptr addrspace(1) undef, ptr %b",
        ] {
            refused(&ll.replace("  %h =", &format!("  {extra}\n  %h =")));
        }
        refused(&ll.replace("load ptr addrspace(1)", "load volatile ptr addrspace(1)"));
    }

    #[test]
    fn a_shorter_array_view_does_not_bound_a_dynamic_index() {
        let ll = query("store ptr addrspace(1) %y, ptr %b
  %i = zext i1 %flag to i64
  %p = getelementptr [1 x ptr addrspace(1)], ptr %a, i64 0, i64 %i");
        refused(&ll.replace("ptr %b\n  %w", "ptr %p\n  %w"));
    }

    #[test]
    fn a_record_prefix_copy_does_not_overwrite_the_next_binding() {
        let ll = output_kernel(r#"  %a = alloca %"struct.metal::texture2d"
  %b = alloca %Pair
  %second = getelementptr %Pair, ptr %b, i64 0, i32 1, i32 0
  store ptr addrspace(1) %x, ptr %a
  store ptr addrspace(1) %y, ptr %second
  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %a, i64 8, i1 false)
  %h = load ptr addrspace(1), ptr %second
  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %h, i32 0)
  store i32 %w, ptr addrspace(1) %ab"#);
        assert!(accepted(&ll).contains("get_width_texture_2d(ptr addrspace(1) %y,"));
        refused(&ll.replace("i64 8, i1 false", "i64 16, i1 false"));
    }

    const CONSTRUCTOR: &str = r#"  %a = alloca [2 x %"struct.metal::texture2d"]
  %first = getelementptr [2 x %"struct.metal::texture2d"], ptr %a, i64 0, i64 0
  %end = getelementptr [2 x %"struct.metal::texture2d"], ptr %a, i64 0, i64 2
  br label %init
init:
  %p = phi ptr [ %first, %entry ], [ %next, %init ]
  %field = getelementptr %"struct.metal::texture2d", ptr %p, i64 0, i32 0
  %null = call ptr addrspace(1) @air.get_null_texture_2d()
  store ptr addrspace(1) %null, ptr %field
  %next = getelementptr %"struct.metal::texture2d", ptr %p, i64 1
  %done = icmp eq ptr %next, %end
  br i1 %done, label %use, label %init
use:
  store ptr addrspace(1) %y, ptr %first
  %input = load i32, ptr addrspace(1) %ab
  %idx = and i32 %input, 1
  %at = getelementptr [2 x %"struct.metal::texture2d"], ptr %a, i64 0, i32 %idx, i32 0
  %h = load ptr addrspace(1), ptr %at
  %sampler = call ptr addrspace(2) @air.get_read_sampler()
  %r = call { <4 x i32>, i8 } @air.read_texture_2d.u.v4i32(ptr addrspace(1) %h, ptr addrspace(2) %sampler, <2 x i32> zeroinitializer, <2 x i32> zeroinitializer, i32 0, i32 0)
  %v = extractvalue { <4 x i32>, i8 } %r, 0
  %w = extractelement <4 x i32> %v, i32 0
  store i32 %w, ptr addrspace(1) %ab"#;

    #[test]
    fn null_constructor_keeps_the_unwritten_element_zero() {
        let out = accepted(&output_kernel(CONSTRUCTOR));
        assert_eq!(out.matches(&format!("store i64 {},", crate::reflect::TEXTURE_ARGUMENT_COUNT)).count(), 2);
        assert!(!out.contains("phi ptr") && out.contains("store i64 5, ptr %first"));
        assert!(out.contains("read_texture_2d.u.v4i32(ptr addrspace(1) %y,"));
        assert!(out.contains("%r = phi { <4 x i32>, i8 }") && out.contains("[ zeroinitializer, %view.null."));
    }

    #[test]
    fn incomplete_or_observable_constructor_stays_refused() {
        for bad in [
            CONSTRUCTOR.replace("ptr %p, i64 1", "ptr %p, i64 2"),
            CONSTRUCTOR.replace("  %next =", "  call void @observe(ptr %field)\n  %next ="),
            CONSTRUCTOR.replace("  %h =", "  call void @observe(ptr %next)\n  %h ="),
            CONSTRUCTOR.replace("store ptr addrspace(1) %null", "store volatile ptr addrspace(1) %null"),
        ] { refused(&output_kernel(&bad)); }
    }

    #[test]
    fn a_null_and_two_arguments_share_one_switch() {
        let ll = output_kernel(&CONSTRUCTOR.replace("  %field = getelementptr %\"struct.metal::texture2d\", ptr %p, i64 0, i32 0\n", "")
            .replace("ptr %field", "ptr %p")
            .replace("[2 x ", "[3 x ").replace("i64 0, i64 2", "i64 0, i64 3")
            .replace("and i32 %input, 1", "urem i32 %input, 3")
            .replace("  %h =", "  %second = getelementptr [3 x %\"struct.metal::texture2d\"], ptr %a, i64 0, i64 1, i32 0
  store ptr addrspace(1) %x, ptr %second
  %h ="));
        let out = accepted(&ll);
        assert!(out.contains("switch i32") && out.contains("[ zeroinitializer, %view.null."));
        assert!(out.contains("read_texture_2d.u.v4i32(ptr addrspace(1) %x,"));
        assert!(out.contains("read_texture_2d.u.v4i32(ptr addrspace(1) %y,"));
    }

    fn indexed_query() -> String {
        query("store ptr addrspace(1) %y, ptr %b
  %i = zext i1 %flag to i64
  %p = getelementptr [3 x ptr addrspace(1)], ptr %a, i64 0, i64 %i")
            .replace("ptr %b\n  %w", "ptr %p\n  %w")
    }

    #[test]
    fn different_bindings_use_the_stored_slot_and_repair_successor_phis() {
        let ll = indexed_query().replace("  store i32 %w,", "  %m = call i32 @air.get_num_mip_levels_texture_2d(ptr addrspace(1) %h)
  %sum = add i32 %w, %m
  br label %end
end:
  %answer = phi i32 [ %sum, %entry ]
  store i32 %answer,");
        let out = accepted(&ll);
        assert!(out.contains("store i64 2, ptr %a") && out.contains("store i64 5, ptr %b"));
        assert_eq!(out.matches("switch i32 %view.slot.").count(), 2);
        for (slot, name) in [(2, "%x"), (5, "%y")] {
            assert_eq!(out.matches(&format!("i32 {slot}, label %view.case.")).count(), 2);
            assert!(out.contains(&format!("get_width_texture_2d(ptr addrspace(1) {name}, i32 0)")));
            assert!(out.contains(&format!("get_num_mip_levels_texture_2d(ptr addrspace(1) {name})")));
        }
        assert!(out.contains("%w = phi i32") && out.contains("%m = phi i32"));
        let last = out.lines().filter_map(|line| line.strip_suffix(':')).filter(|l| l.starts_with("view.join.")).last().unwrap();
        assert!(out.contains(&format!("[ %sum, %{last} ]")));
    }

    #[test]
    fn dynamic_dispatch_rejects_fragment_mixed_types_and_non_image_users() {
        let ll = indexed_query();
        refused(&ll.replace("!air.kernel", "!air.fragment"));
        refused(&ll.replacen("texture2d<uint, sample>", "texture2d<float, sample>", 1));
        refused(&ll.replace("  %w =", "  call void @observe(ptr addrspace(1) %h)\n  %w ="));
    }

    #[test]
    fn at_most_eight_real_arguments() {
        let mut ll = indexed_query();
        for n in 3..=9 {
            let id = n + 3;
            ll = ll.replacen(") {", &format!(", ptr addrspace(1) %t{n}) {{"), 1)
                .replace(&format!("!{}}}", id - 1), &format!("!{}, !{id}}}", id - 1))
                .replace("  %h =", &format!("  store ptr addrspace(1) %t{n}, ptr %b\n  %h ="));
            ll.push_str(&format!(r#"!{id} = !{{i32 {n}, !"air.texture", !"air.location_index", i32 {id}, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<uint, sample>", !"air.arg_name", !"t{n}"}}
"#));
            if n == 8 {
                assert_eq!(accepted(&ll).matches("label %view.case.").count(), 8);
            }
        }
        refused(&ll);
    }

    #[test]
    fn a_fence_and_an_atomic_follow_the_same_choice() {
        let ll = indexed_query().replace("air.sample", "air.read_write").replace("uint, sample", "uint, read_write")
            .replace("  %w =", &format!("  {}\n  %w =", INDEXED.split_once("ptr %p\n  ").unwrap().1));
        let out = accepted(&ll);
        assert_eq!(out.matches("switch i32 %view.slot.").count(), 3);
        for arg in ["%x", "%y"] {
            assert!(out.contains(&format!("fence_texture_2d(ptr addrspace(1) {arg})")));
            assert!(out.contains(&format!("v4i32(ptr addrspace(1) nocapture {arg},")));
        }
        assert!(out.contains("%old = phi <4 x i32>"));
    }

    #[test]
    fn stores_after_a_loop_must_dominate_the_load() {
        let ll = query("br label %spin
spin:
  %n = phi i32 [ 0, %entry ], [ %next, %spin ]
  %next = add i32 %n, 1
  %done = icmp eq i32 %next, 2
  br i1 %done, label %init, label %spin
init:
  store ptr addrspace(1) %y, ptr %b
  br i1 %flag, label %then, label %join
then:
  br label %join
join:");
        assert!(accepted(&ll).contains("get_width_texture_2d(ptr addrspace(1) %y,"));
        refused(&ll.replace("br i1 %done, label %init, label %spin", "br i1 %done, label %check, label %spin\ncheck:\n  br i1 %flag, label %init, label %join"));
    }

    #[test]
    fn a_bounded_member_counter_cannot_touch_the_next_texture() {
        let ll = output_kernel("  %r = alloca { [3 x i32], ptr addrspace(1) }
  %p = getelementptr { [3 x i32], ptr addrspace(1) }, ptr %r, i64 0, i32 1
  store ptr addrspace(1) %x, ptr %p
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %inc, %loop ]
  %inc = add nuw i32 %i, 1
  %z = zext i32 %i to i64
  %at = getelementptr { [3 x i32], ptr addrspace(1) }, ptr %r, i64 0, i32 0, i64 %z
  store i32 %inc, ptr %at
  %done = icmp eq i32 %inc, 3
  br i1 %done, label %use, label %loop
use:
  %h = load ptr addrspace(1), ptr %p
  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %h, i32 0)
  store i32 %w, ptr addrspace(1) %ab");
        assert!(accepted(&ll).contains("get_width_texture_2d(ptr addrspace(1) %x,"));
        refused(&ll.replace("eq i32 %inc, 3", "eq i32 %inc, 5"));
    }

    #[test]
    fn copied_buffer_field_keeps_its_own_base() {
        let ll = output_kernel("  %a = alloca %Pair
  %copy = alloca %Pair
  %p = getelementptr %Pair, ptr %a, i64 0, i32 1, i32 0
  store ptr addrspace(1) %x, ptr %a
  store ptr addrspace(1) %ab, ptr %p
  call void @llvm.memcpy.p0.p0.i64(ptr %copy, ptr %a, i64 16, i1 false)
  %h = load ptr addrspace(1), ptr %copy
  %q = getelementptr %Pair, ptr %copy, i64 0, i32 1, i32 0
  %buffer = load ptr addrspace(1), ptr %q
  %item = getelementptr i32, ptr addrspace(1) %buffer, i64 1
  %m = load i32, ptr addrspace(1) %item
  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %h, i32 %m)
  store i32 %w, ptr addrspace(1) %ab");
        let out = accepted(&ll);
        assert!(out.contains("getelementptr i32, ptr addrspace(1) %ab, i64 1"));
        assert!(out.contains("get_width_texture_2d(ptr addrspace(1) %x, i32 %m)"));
        refused(&ll.replace("  %buffer =", "  store ptr addrspace(1) %y, ptr %q\n  %buffer ="));
    }

    fn sampler_record() -> String {
        let ll = output_kernel("  %a = alloca %Record
  %p = getelementptr %Record, ptr %a, i64 0, i32 1
  store ptr addrspace(1) %x, ptr %a
  store ptr addrspace(2) @__air_sampler_state, ptr %p
  %h = load ptr addrspace(1), ptr %a
  %s = load ptr addrspace(2), ptr %p
  %r = call { <4 x i32>, i8 } @air.sample_texture_2d.u.v4i32(ptr addrspace(1) %h, ptr addrspace(2) %s, <2 x float> zeroinitializer, i1 true, <2 x i32> zeroinitializer, i1 true, float 0.000000e+00, float 0.000000e+00, i32 0)
  %v = extractvalue { <4 x i32>, i8 } %r, 0
  %w = extractelement <4 x i32> %v, i32 0
  store i32 %w, ptr addrspace(1) %ab");
        format!(r#"%Record = type {{ ptr addrspace(1), ptr addrspace(2) }}
@__air_sampler_state = internal addrspace(2) constant [2 x i64] [i64 34901797601017929, i64 0], align 8
{ll}
!air.sampler_states = !{{!6}}
!6 = !{{!"air.sampler_state", ptr addrspace(2) @__air_sampler_state}}
"#)
    }

    #[test]
    fn a_sampler_load_refusal_reaches_only_the_fixed_retry() {
        let ll = sampler_record();
        let out = accepted(&ll);
        assert!(out.contains("sample_texture_2d.u.v4i32(ptr addrspace(1) %x, ptr addrspace(2) @__air_sampler_state,"));
        for no_bindless_storage in [true, false] {
            let options = crate::passes::TransformOptions { no_bindless_storage, ..Default::default() };
            let actual = crate::texture_memory_retry(&ll, &options, |text, views| {
                assert!(!views);
                if text == ll { Err("cannot reinterpret load to non-bitcastable result Ptr(2)".to_string()) }
                else { Ok(text.to_owned()) }
            }, |_| true).unwrap();
            assert_eq!(actual, out);
        }
        refused(&ll.replace("%x, ptr %a", "undef, ptr %a"));
    }

    const INDEXED: &str = r#"  %a = alloca [2 x ptr addrspace(1)]
  %n = ptrtoint ptr addrspace(1) %x to i64
  store i64 %n, ptr %a
  %b = getelementptr [2 x ptr addrspace(1)], ptr %a, i64 0, i64 1
  store i64 %n, ptr %b
  %c = load i1, ptr addrspace(2) %ab
  %i = zext i1 %c to i64
  %p = getelementptr [2 x ptr addrspace(1)], ptr %a, i64 0, i64 %i
  %h = load ptr addrspace(1), ptr %p
  call void @air.fence_texture_2d(ptr addrspace(1) %h)
  %old = call <4 x i32> @air.atomic_fetch_add_explicit_texture_2d.u.v4i32(ptr addrspace(1) nocapture %h, <2 x i32> zeroinitializer, <2 x i32> zeroinitializer, <4 x i32> zeroinitializer, i32 0, i32 3)"#;

    #[test]
    fn repeated_slot_keeps_the_original_storage_binding() {
        let ll = kernel(INDEXED).replace("air.sample", "air.read_write").replace("uint, sample", "uint, read_write");
        let out = super::rewrite_fixed(&ll).unwrap();
        assert_eq!(out.matches("store i64 2,").count(), 2);
        assert!(out.contains("@air.fence_texture_2d(ptr addrspace(1) %x)"));
        assert!(out.contains("v4i32(ptr addrspace(1) nocapture %x,"));
        assert!(!out.contains("%view.") && !out.contains("ptrtoint"));
        let meta = crate::meta::parse_air_kernel_meta(&out).unwrap();
        let Some(crate::meta::KernRole::Texture(slot)) = meta.role_of(0) else { panic!() };
        assert_eq!(crate::reflect::storage_texture_resource_binding(*slot), Some(482));
    }

    #[test]
    fn an_existing_view_success_wins_before_fixed_bindings() {
        let ll = kernel(INDEXED);
        let expected = rewrite(&ll).unwrap();
        let actual = crate::texture_memory_retry(&ll, &Default::default(), |text, views| {
            if views { Ok(text.to_owned()) } else { Err("has no unique reaching store".to_owned()) }
        }, |_| true).unwrap();
        assert_eq!(actual, expected);
    }

    #[test]
    fn fixed_binding_requires_every_index_and_every_use() {
        for replacement in ["", "store i64 2, ptr %b",
            "store i64 %n, ptr %b\n  call void @escape(ptr %a)"] {
            assert!(super::rewrite_fixed(&kernel(&INDEXED.replace("store i64 %n, ptr %b", replacement))).is_none());
        }
        assert!(super::rewrite_fixed(&kernel(&INDEXED.replace("@air.fence_texture_2d", "@escape"))).is_none());
    }

    const CHOSEN: &str = r#"  %a = alloca %Record
  %b = alloca %Record
  store ptr addrspace(1) %y, ptr %a
  store ptr addrspace(1) %y, ptr %b
  %flag = load i1, ptr addrspace(2) %ab
  %which = select i1 %flag, ptr %a, ptr %b
  %field = getelementptr %Record, ptr %which, i64 0, i32 1
  store i32 17, ptr %field
  %h = load ptr addrspace(1), ptr %which
  %w = call i32 @air.get_width_texture_buffer_1d(ptr addrspace(1) %h)"#;

    fn chosen(body: &str) -> String {
        format!("%Record = type {{ ptr addrspace(1), i32 }}\n{}", kernel(body))
            .replace("texture2d<uint, sample>", "texture_buffer<uint, read>").replace("air.sample", "air.read")
    }

    #[test]
    fn a_selected_record_keeps_its_scalar_store_and_texel_binding() {
        let out = super::rewrite_fixed(&chosen(CHOSEN)).unwrap();
        assert!(out.contains("@air.get_width_texture_buffer_1d(ptr addrspace(1) %y)"));
        assert!(!out.contains("select i1 %flag, ptr"));
        assert!(out.contains("select i1 %flag, i64") && out.contains("store i32 17,"));
        let meta = crate::meta::parse_air_kernel_meta(&out).unwrap();
        let Some(crate::meta::KernRole::Texture(slot)) = meta.role_of(1) else { panic!() };
        assert_eq!(crate::reflect::texture_resource_binding(*slot), Some(37));
    }

    #[test]
    fn a_selected_foreign_record_is_not_a_local_slot() {
        let ll = chosen(&CHOSEN.replace("ptr %a, ptr %b", "ptr %a, ptr %external"))
            .replace("%ab) {", "%ab, ptr %external) {");
        assert!(super::rewrite_fixed(&ll).is_none());
    }

    const RETURNED: &str = r#"  %obj = alloca ptr addrspace(1)
  %first = insertvalue %Outer poison, ptr addrspace(1) %x, 0, 0, 0, 0
  %both = insertvalue %Outer %first, ptr addrspace(1) %y, 0, 1, 0, 0
  %inner = extractvalue %Outer %both, 0, 1
  %texture = extractvalue %Pair %inner, 0, 0
  store ptr addrspace(1) %texture, ptr %obj
  %h = load ptr addrspace(1), ptr %obj
  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %h, i32 0)"#;

    #[test]
    fn nested_return_uses_the_last_matching_field() {
        let out = super::rewrite_fixed(&kernel(RETURNED)).unwrap();
        assert!(out.contains("insertvalue %Outer %first, i64 5, 0, 1, 0, 0"));
        assert!(out.contains("store i64 5, ptr %obj"));
        assert!(out.contains("@air.get_width_texture_2d(ptr addrspace(1) %y,"));
    }

    #[test]
    fn returning_an_unknown_member_overwrites_the_known_leaf() {
        let body = RETURNED.replace("  %inner = extractvalue %Outer %both,",
            "  %other = insertvalue %Outer %both, %Pair undef, 0, 1\n  %inner = extractvalue %Outer %other,");
        assert!(super::rewrite_fixed(&kernel(&body)).is_none());
    }

    const SCRATCH: &str = r#"  %a = alloca %Pair
  %b = getelementptr %Pair, ptr %a, i64 0, i32 1
  store ptr addrspace(1) %x, ptr %a
  %tmp = alloca [12 x i8]
  %bytes = getelementptr [12 x i8], ptr %tmp, i64 0, i64 4
  call void @llvm.memcpy.p0.p0.i64(ptr %bytes, ptr %a, i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %bytes, i64 8, i1 false)
  %h = load ptr addrspace(1), ptr %b
  %w = call i32 @air.get_width_texture_2d(ptr addrspace(1) %h, i32 0)"#;

    #[test]
    fn whole_slot_round_trips_through_byte_storage() {
        let out = super::rewrite_fixed(&kernel(SCRATCH)).unwrap();
        assert!(out.contains("store i64 2, ptr %a"));
        assert!(out.contains("@air.get_width_texture_2d(ptr addrspace(1) %x,"));
    }

    #[test]
    fn a_partial_or_observed_scratch_slot_stays_refused() {
        for bad in [SCRATCH.replacen("i64 8, i1 false", "i64 7, i1 false", 1),
            SCRATCH.replace("  %h =", "  %byte = load i8, ptr %bytes\n  %h =")] {
            assert!(super::rewrite_fixed(&kernel(&bad)).is_none());
        }
    }

    #[test]
    fn store_load() {
        let ll = kernel(r#"  %s = alloca %"struct.metal::texture2d", align 8
  %p = bitcast ptr %s to ptr
  %n = ptrtoint ptr addrspace(1) %x to i64
  store i64 %n, ptr %p, align 8
  %h = load ptr addrspace(1), ptr %s, align 8"#);
        let out = rewrite(&ll).unwrap();
        assert!(out.contains(r#"%"struct.metal::texture2d" = type { i64 }"#));
        assert!(out.contains("store i64 2, ptr %p, align 8"));
        assert!(out.contains("byval([3 x ptr addrspace(1)]) %view.0"));
        assert!(out.contains("load i64, ptr %s, align 8"));
        assert!(out.contains("getelementptr inbounds [3 x ptr addrspace(1)], ptr %view.0, i64 0, i64 %view.index."));
        assert!(out.contains("%h = load ptr addrspace(1), ptr %view.ptr."));
        let meta = crate::meta::parse_air_kernel_meta(&out).unwrap();
        assert_eq!(meta.texture_type_name(3), Some("array<texture2d<uint, sample>, 3>"));
        assert!(matches!(meta.role_of(3), Some(crate::meta::KernRole::Texture(0))));
        assert!(rewrite(&out).is_none());

        let mut options = crate::passes::TransformOptions::default();
        options.no_bindless_storage = true;
        let refused = crate::texture_memory_retry(&ll, &options, |_, views| {
            assert!(!views);
            Err::<(), _>("index can reach any element".to_owned())
        }, |_| true);
        assert!(refused.is_err());
    }

    #[test]
    fn struct_copy() {
        let ll = kernel(r#"  %a = alloca %Outer
  %b = alloca %Pair
  %p = getelementptr %Outer, ptr %a, i64 0, i32 0, i64 0, i32 0, i32 0
  %q = getelementptr %Outer, ptr %a, i64 0, i32 0, i64 1, i32 0, i32 0
  %r = getelementptr %Outer, ptr %a, i64 0, i32 0, i64 0, i32 1, i32 0
  %s = getelementptr %Outer, ptr %a, i64 0, i32 0, i64 1, i32 1, i32 0
  store ptr addrspace(1) %x, ptr %p
  store ptr addrspace(1) %y, ptr %q
  store ptr addrspace(1) %y, ptr %r
  store ptr addrspace(1) %x, ptr %s
  %i = load i1, ptr addrspace(2) %ab
  %j = zext i1 %i to i64
  %src = getelementptr %Outer, ptr %a, i64 0, i32 0, i64 %j
  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %src, i64 16, i1 false)
  %h = load ptr addrspace(1), ptr %b"#);
        let out = rewrite(&ll).unwrap();
        assert!(out.contains("store i64 2, ptr %p"));
        assert!(out.contains("store i64 5, ptr %q"));
        assert!(out.contains("call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %src, i64 16, i1 false)"));
        assert!(out.contains("load i64, ptr %b"));
        assert!(out.contains("[6 x ptr addrspace(1)], ptr %view.0"));
    }

    #[test]
    fn loop_swap() {
        let ll = kernel(r#"  %a = alloca %Pair
  %b = getelementptr %Pair, ptr %a, i64 0, i32 1
  store ptr addrspace(1) %x, ptr %a
  store ptr addrspace(1) %y, ptr %b
  %c = load i1, ptr addrspace(2) %ab
  br i1 %c, label %loop, label %done
loop:
  %old = load ptr addrspace(1), ptr %a
  %other = load i64, ptr %b
  store i64 %other, ptr %a
  store ptr addrspace(1) %old, ptr %b
  %more = load i1, ptr addrspace(2) %ab
  br i1 %more, label %loop, label %done
done:
  %h = phi ptr addrspace(1) [ %y, %entry ], [ %old, %loop ]"#);
        let out = rewrite(&ll).unwrap();
        assert!(out.contains("store i64 %other, ptr %a"));
        assert!(out.contains("store i64 %view.index."));
        assert!(out.contains("phi i64 [ 5, %entry ], [ %view.index."));
        assert!(out.contains("%h = load ptr addrspace(1), ptr %view.ptr."));
        assert!(!out.contains("store ptr addrspace(1)"));
    }

    #[test]
    fn argument_buffer_refused() {
        let ll = kernel(r#"  %s = alloca ptr addrspace(1)
  store ptr addrspace(1) %x, ptr %s
  %p = bitcast ptr %s to ptr
  %foreign = load ptr addrspace(1), ptr addrspace(2) %ab
  store ptr addrspace(1) %foreign, ptr %p
  %h = load ptr addrspace(1), ptr %s"#);
        assert!(rewrite(&ll).is_none());
        assert!(rewrite(&ll.replace("load ptr addrspace(1), ptr addrspace(2) %ab", "call ptr addrspace(1) @other()")).is_none());
    }

    #[test]
    fn two_types() {
        let ll = kernel(r#"  %a = alloca %Pair
  %b = getelementptr %Pair, ptr %a, i64 0, i32 1
  store ptr addrspace(1) %x, ptr %a
  store ptr addrspace(1) %y, ptr %b
  %first = load ptr addrspace(1), ptr %a
  %second = load ptr addrspace(1), ptr %b"#)
            .replacen("texture2d<uint, sample>", "texture2d<float, sample>", 1);
        let out = rewrite(&ll).unwrap();
        assert_eq!(out.matches("byval(").count(), 2);
        assert!(out.contains("array<texture2d<float, sample>, 3>"));
        assert!(out.contains("array<texture2d<uint, sample>, 6>"));
        assert!(out.contains("[3 x ptr addrspace(1)], ptr %view.0"));
        assert!(out.contains("[6 x ptr addrspace(1)], ptr %view.1"));
        assert!(rewrite(&ll.replace("%y, ptr %b", "%y, ptr %a")).is_none());
    }

    #[test]
    fn unsupported_nullable_uses_stay_refused() {
        let ll = include_str!("../../tests/fixtures/texture_arguments/t02.ll")
            .replace("@air.write_texture_2d.u.v4i32", "@other");
        assert!(super::rewrite_indirect(&ll).is_none());
    }

    #[test]
    fn escaping_references_stay_refused() {
        let ll = include_str!("../../tests/fixtures/texture_arguments/t06.ll")
            .replace("  %p0 = getelementptr", "  call void @escape(ptr %env)\n  %p0 = getelementptr");
        assert!(super::rewrite_indirect(&ll).is_none());
    }

    #[test]
    fn no_store() {
        let ll = kernel("  %s = alloca i64\n  store i64 7, ptr %s");
        assert!(rewrite(&ll).is_none());
        let out = crate::texture_memory_retry(&ll, &Default::default(), |text, views| {
            assert!(!views);
            Ok(text.to_owned())
        }, |_| false).unwrap();
        assert_eq!(out, ll);
    }
}

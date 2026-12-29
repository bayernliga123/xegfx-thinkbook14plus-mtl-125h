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

pub(super) fn rewrite(ll: &str) -> Option<String> {
    if !ll.contains("!\"air.texture\"") || !ll.contains("alloca ") || ll.contains("%view.") {
        return None;
    }
    rewrite_pass("texture_slots", ll, |ll| {
        let inlined = inline_all_internal_calls_for_retry(ll);
        lower(inlined.as_deref().unwrap_or(ll), false)
    })
}

// Keep additional transformations off the path of any successful slot rewrite.
pub(super) fn rewrite_indirect(ll: &str) -> Option<String> {
    if !ll.contains("!\"air.texture\"") || !ll.contains("alloca ") || ll.contains("%view.") {
        return None;
    }
    rewrite_pass("indirect_texture_slots", ll, |ll| {
        let inlined = inline_all_internal_calls_for_retry(ll);
        let ll = inlined.as_deref().unwrap_or(ll);
        if ll.contains("@air.get_null_texture") || ll.contains("store ptr %") {
            return lower(ll, true);
        }
        // Forward computed buffer addresses using dominance, then remove the
        // stores left without readers before inferring the remaining texture slots.
        let forwarded = crate::native::inline_and_forward_object_fields(ll)?;
        let cleaned = crate::native::forward_local_pointer_fields(&forwarded)?;
        lower(&cleaned, true)
    })
}

// A sampled array that missed heap routing would index past a single descriptor.
// Storage arrays have their own driver-backed array at the first storage binding.
pub(super) fn routed(module: &spirv_module::Module, layout: reflect::DescriptorLayout) -> bool {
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

    fn offsets(&self, source: &str, indices: &[&str]) -> Option<Vec<u64>> {
        let source = parse_llvm_type_prefix(source).ok()?;
        let mut ty = &source;
        let mut offsets = vec![0u64];
        for (i, index) in indices.iter().enumerate() {
            let index = index.split_whitespace().last()?;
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
type Addresses<'a> = HashMap<&'a str, HashSet<Place<'a>>>;

fn operands(rhs: &str) -> Option<Vec<&str>> {
    if let Some(rest) = rhs.strip_prefix("phi ") {
        let (_, arms) = rest.split_once('[')?;
        return arms.split('[').map(|arm| Some(arm.split_once(',')?.0.trim())).collect();
    }
    let parts = split_instruction_operands(rhs.strip_prefix("select ")?);
    if parts.len() != 3 { return None }
    parts[1..].iter().map(|arm| arm.split_whitespace().last()).collect()
}

// A choice or a loop can refer to more than one alloca or offset.
fn addresses<'a>(body: &[&'a str], types: &'a Types) -> Option<(Addresses<'a>, HashMap<Place<'a>, &'a str>)> {
    let mut addresses = Addresses::default();
    let mut sizes = HashMap::default();
    let mut slots = HashMap::default();
    let mut steps = Vec::new();
    for &line in body {
        let Some((name, rhs)) = line.split_once(" = ") else { continue };
        if let Some(rest) = rhs.strip_prefix("alloca ") {
            let ty = parse_llvm_type_prefix(split_instruction_operands(rest).first()?).ok()?;
            let size = types.size(&ty)?;
            let mut fields = Vec::new();
            types.slots(&ty, 0, &mut fields)?;
            if !fields.is_empty() {
                sizes.insert(name, size);
                addresses.entry(name).or_default().insert((name, 0));
                for (at, wrapper) in fields { slots.insert((name, at), wrapper); }
            }
        } else if let Some(rest) = rhs.strip_prefix("getelementptr ") {
            let parts = split_instruction_operands(rest.strip_prefix("inbounds ").unwrap_or(rest));
            if let [source, base, indices @ ..] = parts.as_slice() {
                if let Some(base) = base.strip_prefix("ptr ").filter(|b| b.starts_with('%')) {
                    steps.push((name, base, types.offsets(source, indices)));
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
                    if at < sizes[root] { changed |= dest.insert((root, at)); }
                }
            }
        }
        if !changed { break }
    }
    for (name, base, _) in steps {
        if addresses.contains_key(name) && !addresses.contains_key(base) { return None }
    }
    Some((addresses, slots))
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
    nulls: HashSet<&'a str>,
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

    // A component has one static type. Walk in both directions to include aliases and loop backedges.
    fn infer(
        &self, args: &HashMap<&'a str, (&'a str, u32)>, nullable: &mut HashMap<Place<'a>, &'a str>,
    ) -> Option<(HashMap<Place<'a>, &'a str>, HashSet<&'a str>)> {
        let mut adjacent = HashMap::<_, Vec<_>>::default();
        for (&dst, sources) in &self.sources {
            for &src in sources {
                if src.1 == SSA && (args.contains_key(src.0) || self.nulls.contains(src.0)) { continue }
                adjacent.entry(dst).or_default().push(src);
                adjacent.entry(src).or_default().push(dst);
            }
        }
        let mut seen = HashSet::default();
        let mut types = HashMap::default();
        let mut used = HashSet::default();
        for &slot in self.sources.keys() {
            if slot.1 == SSA || seen.contains(&slot) { continue }
            let mut stack = vec![slot];
            let mut component = Vec::new();
            let mut kind: Option<&'a str> = None;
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
                    if let Some(&(ty, _)) = args.get(value) {
                        if kind.replace(ty).is_some_and(|old| old != ty) { return None }
                        bound.insert(value);
                    }
                }
            }
            if let Some(ty) = kind {
                if foreign { return None }
                if may_be_null {
                    // A null write is a no-op. Keep the only real binding and guard its use.
                    if bound.len() != 1 || component.iter().any(|&(name, off)| off == SSA
                        && !self.loads.contains_key(name) && !self.casts.contains_key(name)
                        && !self.choices.contains_key(name)) {
                        return None;
                    }
                    let arg = *bound.iter().next()?;
                    nullable.extend(component.iter().map(|&node| (node, arg)));
                } else {
                    used.extend(bound);
                }
                types.extend(component.into_iter().map(|node| (node, ty)));
            }
        }
        Some((types, used))
    }
}

fn memory<'a>(
    body: &[&'a str], types: &'a Types, addresses: &Addresses<'a>, slots: &HashMap<Place<'a>, &'a str>,
    indirect: bool,
) -> Option<(Flow<'a>, HashSet<usize>)> {
    let mut flow = Flow::default();
    let mut nulls = HashSet::default();
    let mut dead = HashSet::default();
    let mut aggregates = Addresses::default();
    let mut pending = HashSet::<Place<'a>>::default();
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
            if !indirect && nulls.contains(value) && parts[0].starts_with(HANDLE) {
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
                    if dst.len() == 1 { pending.remove(&(root, at)); }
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
                    if parts[0] == HANDLE { flow.loads.insert(name, i); }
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
        } else if rhs.starts_with("phi ptr addrspace(1) ") || rhs.starts_with("select i1 ") && rhs.contains(", ptr addrspace(1) ") {
            for value in operands(rhs)? { flow.link((name, SSA), (value, SSA)); }
            flow.choices.insert(name, i);
        } else if let Some((_, tail)) = rhs.split_once("@llvm.memcpy.") {
            let open = tail.find('(')?;
            let args = split_top_level(&tail[open + 1..matching_paren(tail, open)?], ',');
            let from = |s: &str| addresses.get(local_names(s).last()?);
            let dst = from(*args.first()?);
            let src = from(*args.get(1)?);
            if dst.is_some() || src.is_some() {
                flow.copy(slots, dst?, src?, args.get(2)?.split_whitespace().last()?.parse().ok()?)?;
            }
        } else if !rhs.contains("@llvm.lifetime.") && local_names(rhs).any(|v| addresses.contains_key(v) || aggregates.contains_key(v)) {
            return None;
        }
    }
    if indirect { flow.nulls = nulls; }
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
            if let Some(offsets) = types.offsets(ty, indices) {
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

fn lower(ll: &str, indirect: bool) -> Option<String> {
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
    for (i, param) in params.iter().enumerate() {
        let i = i as u32;
        let (slot, ty) = match (&metadata.kern, &metadata.frag, &metadata.vert) {
            (Some(m), _, _) => {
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
    if indirect && body.iter().any(|line| line.starts_with("store ptr %")) {
        if ll.contains("%view.objects") { return None }
        return lower(&index_local_references(ll, start, body, &types)?, true);
    }
    let (addresses, slots) = addresses(body, &types)?;
    let (flow, dead) = memory(body, &types, &addresses, &slots, indirect)?;
    let mut nullable = HashMap::default();
    let (inferred, used) = flow.infer(&args, &mut nullable)?;
    if slots.keys().any(|p| p.0 == "%view.objects" && !inferred.contains_key(p)) { return None }
    if used.is_empty() && nullable.is_empty() { return None }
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
    let mut wrappers = HashSet::default();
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
        let value = flow.casts.get(value).copied().unwrap_or(value);
        if flow.nulls.contains(value) { return reflect::TEXTURE_ARGUMENT_COUNT.to_string() }
        if let Some((_, slot)) = args.get(value) { return slot.to_string() }
        if let Some(i) = flow.loads.get(value).or_else(|| flow.choices.get(value)) {
            return format!("%view.index.{i}");
        }
        value.to_owned()
    };
    for &(i, value) in &flow.stores {
        if !args.contains_key(value) && !inferred.contains_key(&(value, SSA)) {
            if !flow.nulls.contains(value) { continue }
            let dst = split_instruction_operands(body[i])[1].strip_prefix("ptr ")?;
            if !addresses.get(dst)?.iter().all(|p| nullable.contains_key(p)) { return None }
        }
        let (_, tail) = body[i].split_once(',')?;
        out[start + i] = format!("  store i64 {},{tail}", number(value));
    }
    let mut reads: Vec<_> = flow.loads.iter().chain(&flow.choices).collect();
    // Emit the final phi first so an earlier phi can append its handle after the group.
    reads.sort_unstable_by_key(|&(_, &i)| std::cmp::Reverse(i));
    for (&name, &i) in reads {
        let Some(ty) = inferred.get(&(name, SSA)) else { continue };
        let (_, rhs) = body[i].split_once(" = ")?;
        let index = number(name);
        let mut insert = i;
        let numeric = if flow.loads.contains_key(name) {
            rhs.replacen(HANDLE, "i64", 1)
        } else if rhs.starts_with("phi ") {
            while body.get(insert + 1).is_some_and(|s| s.contains(" = phi ")) { insert += 1; }
            let arms = split_instruction_operands(rhs.strip_prefix("phi ptr addrspace(1) ")?);
            let arms = arms.into_iter().map(|arm| {
                let (value, pred) = arm.strip_prefix('[')?.split_once(',')?;
                Some(format!("[ {},{pred}", number(value.trim())))
            }).collect::<Option<Vec<_>>>()?;
            format!("phi i64 {}", arms.join(", "))
        } else {
            let arms = operands(rhs)?;
            format!("{}, i64 {}, i64 {}", rhs.split_once(',')?.0, number(arms[0]), number(arms[1]))
        };
        out[start + i] = format!("  {index} = {numeric}");
        if nullable.contains_key(&(name, SSA)) { continue }
        let &(id, count) = views.get(ty)?;
        out[start + insert].push_str(&format!(
            "\n  %view.ptr.{i} = getelementptr inbounds [{count} x {HANDLE}], ptr %view.{id}, i64 0, i64 {index}\n  {name} = load {HANDLE}, ptr %view.ptr.{i}, align 8"
        ));
    }
    if !nullable.is_empty() {
        // Drop the original pointer conversions only when every use was rewritten.
        for (i, line) in body.iter().enumerate() {
            if let Some((name, _)) = line.split_once(" = ") {
                if flow.nulls.contains(name) || flow.casts.contains_key(name) && nullable.contains_key(&(name, SSA)) {
                    out[start + i].clear();
                }
            }
        }
        let mut splits = HashMap::default();
        let mut block = None;
        for (i, &line) in body.iter().enumerate() {
            if let Some(label) = line.strip_suffix(':') { block = Some(label); }
            let rhs = out[start + i].split_once(" = ").map_or(out[start + i].as_str(), |(_, rhs)| rhs);
            let mut handles = local_names(rhs).filter(|v| flow.nulls.contains(v) || nullable.contains_key(&(*v, SSA)));
            let Some(name) = handles.next() else { continue };
            if handles.next().is_some() || !rhs.contains("call void @air.write_texture_") { return None }
            drop(handles);
            if !flow.loads.contains_key(name) && !flow.choices.contains_key(name) { return None }
            let arg = nullable[&(name, SSA)];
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

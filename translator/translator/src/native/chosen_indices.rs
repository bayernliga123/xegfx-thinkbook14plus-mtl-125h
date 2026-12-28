//! Last retry. Number the objects before translating any uses, so backedges
//! need neither pointer phis nor guesses about the order of their definitions.
use super::{local, names};
use crate::native::air_text::{call_arguments, last_token};
use crate::native::inline::{block_label_id, relabel_phi_preds};
use crate::native::ir::LlType;
use crate::native::lex::{instruction_without_attachments, split_instruction_operands};
use crate::native::parse::parse_type;
use std::collections::{BTreeMap, HashMap, HashSet};

fn instruction(line: &str) -> &str {
    instruction_without_attachments(line).trim()
}

struct Choice<'a> {
    name: &'a str,
    condition: Option<&'a str>,
    arms: Vec<(&'a str, &'a str)>, // value, predecessor (empty for select)
}

impl<'a> Choice<'a> {
    fn parse(line: &'a str, ptr: &str) -> Option<Self> {
        let (name, rhs) = instruction(line).split_once(" = ")?;
        if let Some(rest) = rhs.strip_prefix("select i1 ") {
            let parts = split_instruction_operands(rest);
            let [cond, a, b] = parts.as_slice() else { return None };
            let arm = |s: &'a str| {
                let value = s.strip_prefix(ptr)?.strip_prefix(' ')?;
                (!value.starts_with("addrspace(")).then_some(value)
            };
            return Some(Self { name, condition: Some(*cond), arms: vec![(arm(a)?, ""), (arm(b)?, "")] });
        }
        let rest = rhs.strip_prefix("phi ")?.strip_prefix(ptr)?.strip_prefix(' ')?;
        let mut arms = Vec::new();
        for arm in split_instruction_operands(rest) {
            let (value, label) = arm.strip_prefix('[')?.strip_suffix(']')?.split_once(',')?;
            arms.push((value.trim(), label.trim()));
        }
        Some(Self { name, condition: None, arms })
    }

    fn render(&self, name: &str, indices: &HashMap<&str, String>) -> Option<String> {
        if let Some(cond) = self.condition {
            let a = indices.get(self.arms[0].0)?;
            let b = indices.get(self.arms[1].0)?;
            return Some(format!("  {name} = select i1 {cond}, i64 {a}, i64 {b}"));
        }
        let mut arms = Vec::new();
        for &(value, label) in &self.arms {
            arms.push(format!("[ {}, {label} ]", indices.get(value)?));
        }
        Some(format!("  {name} = phi i64 {}", arms.join(", ")))
    }
}

fn leaf(ty: &str) -> bool {
    let scalar = |t: &LlType| matches!(t, LlType::Int(_) | LlType::Float | LlType::Half | LlType::BFloat);
    match parse_type(ty) {
        Ok(LlType::Vector(t, _)) => scalar(&t),
        Ok(t) => scalar(&t),
        Err(_) => false,
    }
}

fn array(ty: &str) -> Option<(u64, &str)> {
    let (n, elem) = ty.strip_prefix('[')?.strip_suffix(']')?.split_once(" x ")?;
    Some((n.parse().ok()?, elem))
}

fn fields<'a>(module: &'a str, ty: &str) -> Option<Vec<&'a str>> {
    let body = module.lines().find_map(|line| line.strip_prefix(ty)?.strip_prefix(" = type "))?;
    Some(split_instruction_operands(body.strip_prefix('{')?.strip_suffix('}')?))
}

struct Projection<'a> {
    name: &'a str,
    source: &'a str,
    root: &'a str,
    field: usize,
    index: Option<&'a str>,
}

fn projection(line: &str) -> Option<Projection<'_>> {
    let (name, rest) = instruction(line).split_once(" = getelementptr inbounds ")?;
    let parts = split_instruction_operands(rest);
    let [source, ptr, "i64 0" | "i32 0", path @ ..] = parts.as_slice() else { return None };
    let root = ptr.strip_prefix("ptr ")?;
    let (field, path) = if source.starts_with('[') {
        (0, path)
    } else {
        let (field, rest) = path.split_first()?;
        (field.strip_prefix("i32 ")?.parse().ok()?, rest)
    };
    let index = match path {
        [] => None,
        [idx] => Some(idx.strip_prefix("i64 ")?),
        _ => return None,
    };
    Some(Projection { name, source: *source, root, field, index })
}

pub(super) fn rewrite<'a>(lines: &[&'a str], module: &'a str) -> Option<Vec<String>> {
    if lines.iter().any(|line| line.contains("metal2vulkan.pick.")) { return None; }
    let mut choices = BTreeMap::new();
    let mut comparisons = BTreeMap::new();
    let mut required = HashSet::new();
    let mut indices = HashMap::new();
    for (i, line) in lines.iter().enumerate() {
        if let Some(choice) = Choice::parse(line, "ptr") {
            required.extend(choice.arms.iter().map(|arm| arm.0));
            indices.insert(choice.name, choice.name.to_string());
            choices.insert(i, choice);
        } else if let Some((name, cmp)) = instruction(line).split_once(" = icmp ") {
            let Some((pred @ ("eq" | "ne"), operands)) = cmp.split_once(" ptr ") else { continue };
            if operands.starts_with("addrspace(") { continue; }
            let (a, b) = operands.split_once(", ")?;
            required.extend([a, b]);
            comparisons.insert(i, (name, pred, a, b));
        }
    }
    let mut out: Vec<_> = lines.iter().map(|line| line.to_string()).collect();
    let mut slots = HashMap::new();
    let mut tables = HashMap::new();
    let mut handled = HashSet::new();
    for (i, line) in lines.iter().enumerate() {
        let Some(t) = local(i, line).filter(|t| t.ty.ends_with(" x ptr]")) else { continue };
        t.ty.strip_prefix('[')?.strip_suffix(" x ptr]")?.parse::<u32>().ok()?;
        tables.insert(t.name, t.ty);
        slots.insert(t.name, t.name);
        out[i] = line.replacen(" x ptr]", " x i64]", 1);
    }
    if choices.is_empty() && tables.is_empty() { return threadgroup(lines); }
    let mut stores = BTreeMap::new();
    if !tables.is_empty() {
        for (i, line) in lines.iter().enumerate() {
            let Some((slot, gep)) = instruction(line).split_once(" = getelementptr ") else { continue };
            let parts = split_instruction_operands(gep.strip_prefix("inbounds ").unwrap_or(gep));
            let [ty, ptr, "i64 0" | "i32 0", _] = parts.as_slice() else { continue };
            let Some(root) = ptr.strip_prefix("ptr ") else { continue };
            if tables.get(root) != Some(ty) { continue; }
            slots.insert(slot, root);
            out[i] = line.replacen(" x ptr]", " x i64]", 1);
            handled.insert(i);
        }
        // All stores must resolve, including stores after a load or in another block.
        let mut written = HashSet::new();
        for (i, line) in lines.iter().enumerate() {
            let text = instruction(line);
            let Some((op, tail)) = text.split_once(", ptr ") else { continue };
            let slot = tail.split(',').next()?;
            let Some(&root) = slots.get(slot) else { continue };
            if let Some(value) = op.strip_prefix("store ptr ") {
                required.insert(value);
                written.insert(root);
                stores.insert(i, (value, slot));
            } else if let Some(name) = op.strip_suffix(" = load ptr") {
                indices.insert(name, name.to_string());
                out[i] = format!("  {name} = load i64, ptr {slot}, align 1");
                handled.insert(i);
            }
        }
        if written.len() != tables.len() { return None; }
    }

    let paths: Vec<_> = lines.iter().enumerate()
        .filter_map(|(i, line)| Some((i, projection(line)?))).collect();
    let mut selected = HashSet::new();
    for (_, path) in &paths {
        if required.contains(path.name) {
            selected.insert((path.root, path.field));
        }
    }
    // A one-past element must not compare equal to the next packed field.
    if !selected.is_empty() && !comparisons.is_empty() { return None; }
    let record = lines.iter().enumerate().filter_map(|(i, line)| local(i, line))
        .find(|root| required.contains(root.name) && root.ty.starts_with('%'));
    let wrapper = if let Some(record) = record {
        if !selected.is_empty() || !tables.is_empty() || required.contains("null") { return None; }
        Some(Wrapper::parse(module, record.ty)?)
    } else {
        None
    };
    let mut views = HashSet::new();
    let mut separate = HashMap::new();
    let mut element = None;
    let mut align = 1;
    let mut first = None;
    let mut count = 0u64;
    for (i, line) in lines.iter().enumerate().skip(1) {
        if (i > 1 && block_label_id(line).is_some()) || instruction(line).starts_with("br ") { break; }
        let Some(root) = local(i, line) else { continue };
        if let Some(w) = &wrapper {
            if root.ty != w.ty { continue; }
            indices.insert(root.name, count.to_string());
            element = Some(w.elem);
            count = count.checked_add(w.len)?;
            out[i].clear();
        } else if required.contains(root.name) {
            if !leaf(root.ty) || element.replace(root.ty).is_some_and(|old| old != root.ty) { return None; }
            indices.insert(root.name, count.to_string());
            count = count.checked_add(1)?;
            out[i].clear();
        } else if selected.iter().any(|&(name, _)| name == root.name) {
            // Move every access to a selected field, including initialization.
            // Other fields remain in the original object, with only typed uses.
            let members = if root.ty.starts_with('[') { vec![root.ty] } else { fields(module, root.ty)? };
            views.insert(root.name);
            let mut keep = false;
            for (field, member) in members.into_iter().enumerate() {
                let range = array(member);
                let (len, ty) = range.unwrap_or((1, member));
                let move_field = selected.contains(&(root.name, field));
                for (at, path) in paths.iter().filter(|(_, p)| p.root == root.name && p.field == field) {
                    if path.source != root.ty || range.is_some() != path.index.is_some() || !leaf(ty) { return None; }
                    handled.insert(*at);
                    if !move_field {
                        separate.insert(path.name, ty);
                        keep = true;
                    } else if let Some(idx) = path.index {
                        out[*at] = format!("  {} = add i64 {count}, {idx}", path.name);
                        indices.insert(path.name, path.name.to_string());
                    } else {
                        out[*at].clear();
                        indices.insert(path.name, count.to_string());
                    }
                }
                if move_field {
                    if len == 0 || element.replace(ty).is_some_and(|old| old != ty) { return None; }
                    count = count.checked_add(len)?;
                }
            }
            if !keep { out[i].clear(); }
        } else {
            continue;
        }
        align = align.max(root.align);
        first.get_or_insert(i);
    }
    let ty = element?;
    // Null compares equal only to itself. Keep its address in bounds even
    // when the original dereference is guarded by a separate branch.
    if required.contains("null") {
        indices.insert("null", count.to_string());
        count = count.checked_add(1)?;
    }
    u32::try_from(count).ok()?;
    let pool = format!("[{count} x {ty}]");
    let base = "%metal2vulkan.pick.locals";
    let first = first?;
    out[first] = format!("  {base} = alloca {pool}, align {align}\n{}", out[first]);
    // Whole objects and their aliases are only valid as copy operands or
    // bases of member accesses. A leaf address cannot stand for a whole copy.
    let mut objects = HashMap::new();
    if let Some(w) = &wrapper {
        objects.clone_from(&indices);
        for (at, path) in &paths {
            let Some(start) = objects.get(path.root) else { continue };
            if path.source != w.ty || path.field != 0 { return None; }
            out[*at] = format!("  {} = add i64 {start}, {}", path.name, path.index?);
            indices.insert(path.name, path.name.to_string());
            handled.insert(*at);
        }
    }
    // Block order need not be dominance order. Check all uses of each cast,
    // even ones printed before the cast itself.
    for (i, line) in lines.iter().enumerate() {
        let Some((dest, cast)) = instruction(line).split_once(" = bitcast ptr ") else { continue };
        let Some(v) = cast.strip_suffix(" to ptr") else { continue };
        if indices.contains_key(v) || tables.contains_key(v) || views.contains(v) {
            if let Some(start) = objects.get(v).cloned() { objects.insert(dest, start); }
            views.insert(dest);
            out[i].clear();
        }
    }
    for (i, line) in lines.iter().enumerate() {
        if handled.contains(&i) { continue; }
        if let Some(&(value, slot)) = stores.get(&i) {
            out[i] = format!("  store i64 {}, ptr {slot}, align 1", indices.get(value)?);
            continue;
        }
        if let Some(choice) = choices.get(&i) {
            out[i] = choice.render(choice.name, &indices)?;
            continue;
        }
        if let Some(&(name, pred, a, b)) = comparisons.get(&i) {
            out[i] = format!("  {name} = icmp {pred} i64 {}, {}", indices.get(a)?, indices.get(b)?);
            continue;
        }
        let text = instruction(line);
        let (dest, rhs) = text.split_once(" = ").unwrap_or(("", text));
        if views.contains(dest) { continue; }
        let mut uses = names(rhs).filter(|v| indices.contains_key(v) || views.contains(v)
            || slots.contains_key(v) || separate.contains_key(v));
        let Some(value) = uses.next() else { continue };
        if let Some(w) = &wrapper {
            if rhs.contains("@llvm.memcpy.") {
                out[i] = w.copy_elements(i, rhs, &objects, &pool, base)?;
                continue;
            }
        }
        if uses.next().is_some() { return None; }
        if rhs.starts_with("call void @llvm.lifetime.start.p0(") || rhs.starts_with("call void @llvm.lifetime.end.p0(") {
            out[i].clear();
            continue;
        }
        if objects.contains_key(value) { return None; }
        // Only rebuild the address at a typed dereference. In particular a store
        // of the address, a call or a non-lifetime use of a cast stops the retry.
        let ty = separate.get(value).copied().unwrap_or(ty);
        let (op, addr) = rhs.split_once(", ptr ")?;
        if addr.split(',').next()? != value
            || !(op == format!("load {ty}") || op.starts_with(&format!("store {ty} "))) {
            return None;
        }
        if separate.contains_key(value) { continue; }
        let index = indices.get(value)?;
        let at = format!("%metal2vulkan.pick.at.{i}");
        let access = line.replacen(&format!(", ptr {value}"), &format!(", ptr {at}"), 1);
        out[i] = format!("  {at} = getelementptr inbounds {pool}, ptr {base}, i64 0, i64 {index}\n{access}");
    }
    Some(out)
}

struct Wrapper<'a> {
    ty: &'a str,
    elem: &'a str,
    len: u64,
    bytes: u64,
}

impl<'a> Wrapper<'a> {
    fn parse(module: &'a str, ty: &'a str) -> Option<Self> {
        let members = fields(module, ty)?;
        let [member] = members.as_slice() else { return None };
        let (len, elem) = array(*member)?;
        let parsed = parse_type(elem).ok()?;
        let (scalar, lanes) = match &parsed {
            LlType::Vector(s, n) => (s.as_ref(), u64::from(*n)),
            scalar => (scalar, 1),
        };
        // Match the emitter's bounded expansion. Typed accesses cannot copy padding.
        if len == 0 || !matches!(lanes, 1 | 2 | 4) || len.checked_mul(lanes)? > 256 { return None; }
        let width = crate::layout::scalar_storage_size(scalar, &LlType::clone)?;
        if !leaf(elem) || matches!(scalar, LlType::Int(1) | LlType::Ptr(_)) { return None; }
        let layout = crate::layout::AirDataLayout::from_ir(module).ok()?;
        let (stride, _) = crate::layout::type_size_align_in(&parsed, &Default::default(), layout.as_ref(), 0)?;
        if stride != lanes * width { return None; }
        Some(Self { ty, elem, len, bytes: stride * len })
    }

    fn copy_elements(&self, i: usize, call: &str, objects: &HashMap<&str, String>, pool: &str, base: &str) -> Option<String> {
        let call = call.strip_prefix("tail ").unwrap_or(call).strip_prefix("call void @llvm.memcpy.")?;
        let args = split_instruction_operands(call_arguments(call)?);
        let [dst, src, size, "i1 false"] = args.as_slice() else { return None };
        let (width, bytes) = size.split_once(' ')?;
        if !matches!(width, "i32" | "i64") || bytes.parse::<u64>().ok()? != self.bytes { return None; }
        let elem = self.elem;
        let mut lines = Vec::new();
        for j in 0..self.len {
            let id = format!("%metal2vulkan.pick.copy.{i}.{j}");
            let mut address = |arg: &str, side: &str| -> Option<String> {
                let root = last_token(arg);
                let at = format!("{id}.{side}");
                if arg.starts_with("ptr addrspace(1) ") && root.starts_with('%') {
                    lines.push(format!("  {at} = getelementptr inbounds {elem}, ptr addrspace(1) {root}, i64 {j}"));
                    Some(format!("ptr addrspace(1) {at}"))
                } else {
                    let start = objects.get(root)?;
                    lines.push(format!("  {at}.index = add i64 {start}, {j}"));
                    lines.push(format!("  {at} = getelementptr inbounds {pool}, ptr {base}, i64 0, i64 {at}.index"));
                    Some(format!("ptr {at}"))
                }
            };
            let from = address(src, "src")?;
            let to = address(dst, "dst")?;
            lines.push(format!("  {id} = load {elem}, {from}, align 1"));
            lines.push(format!("  store {elem} {id}, {to}, align 1"));
        }
        Some(lines.join("\n"))
    }
}

// A threadgroup parameter is a separate allocation. Carry its number and
// element offset together, then execute the copy under exactly one root.
fn threadgroup(lines: &[&str]) -> Option<Vec<String>> {
    const PTR: &str = "ptr addrspace(3)";
    let mut roots = Vec::new();
    let mut tags = HashMap::new();
    let mut offsets = HashMap::new();
    for arg in split_instruction_operands(call_arguments(lines[0])?) {
        if arg.starts_with(super::SPACE) {
            let root = last_token(arg);
            tags.insert(root, roots.len().to_string());
            offsets.insert(root, "0".to_string());
            roots.push(root);
        }
    }
    if !(2..=8).contains(&roots.len()) { return None; }
    let mut choices = BTreeMap::new();
    let mut steps = BTreeMap::new();
    let mut element = None;
    for (i, line) in lines.iter().enumerate().skip(1) {
        let Some((name, rhs)) = instruction(line).split_once(" = ") else { continue };
        if let Some(choice) = Choice::parse(line, PTR) {
            choices.insert(i, choice);
        } else if let Some(cast) = rhs.strip_prefix("bitcast ptr addrspace(3) ") {
            steps.insert(i, (name, cast.strip_suffix(" to ptr addrspace(3)")?, "0"));
        } else if let Some(gep) = rhs.strip_prefix("getelementptr inbounds ") {
            let parts = split_instruction_operands(gep);
            let [ty, ptr, idx] = parts.as_slice() else { continue };
            let Some(parent) = ptr.strip_prefix(super::SPACE) else { continue };
            if element.replace(*ty).is_some_and(|old| old != *ty) { return None; }
            steps.insert(i, (name, parent, idx.strip_prefix("i64 ")?));
        } else {
            continue;
        }
        tags.insert(name, name.to_string());
        offsets.insert(name, format!("%metal2vulkan.pick.offset.{i}"));
    }
    if choices.is_empty() { return None; }
    let ty = element?;
    let mut out: Vec<_> = lines.iter().map(|line| line.to_string()).collect();
    let mut splits = BTreeMap::new();
    let mut block = None;
    for (i, line) in lines.iter().enumerate().skip(1) {
        if let Some(label) = block_label_id(line) { block = Some(label); }
        if let Some(c) = choices.get(&i) {
            let tag = c.render(c.name, &tags)?;
            let index = c.render(offsets.get(c.name)?, &offsets)?;
            out[i] = format!("{tag}\n{index}");
            continue;
        }
        if let Some(&(name, parent, step)) = steps.get(&i) {
            let tag = tags.get(parent)?;
            let index = offsets.get(parent)?;
            out[i] = format!("  {name} = add i64 {tag}, 0\n  {} = add i64 {index}, {step}", offsets.get(name)?);
            continue;
        }
        let text = instruction(line);
        let mut used = names(text).filter(|v| tags.contains_key(v));
        let Some(p) = used.next() else { continue };
        if used.next().is_some() { return None; }
        let call = text.strip_prefix("tail ").unwrap_or(text);
        let args = split_instruction_operands(call_arguments(call.strip_prefix("call void @llvm.memcpy.")?)?);
        let [dst, src, _, "i1 false"] = args.as_slice() else { return None };
        let operand = format!(" {p},");
        if !call.contains(&operand)
            || ![dst, src].iter().any(|arg| arg.starts_with(super::SPACE) && last_token(arg) == p) {
            return None;
        }
        let label = format!("metal2vulkan.pick.copy.{i}");
        let mut arms = Vec::new();
        for (n, root) in roots.iter().enumerate() {
            let arm = format!("{label}.{n}");
            if n + 1 < roots.len() {
                if n > 0 { arms.push(format!("{arm}.test:")); }
                let suffix = if n + 2 == roots.len() { "" } else { ".test" };
                arms.push(format!("  %{arm}.pick = icmp eq i64 {}, {n}", tags.get(p)?));
                arms.push(format!("  br i1 %{arm}.pick, label %{arm}, label %{label}.{}{suffix}", n + 1));
            }
            arms.push(format!("{arm}:"));
            arms.push(format!("  %{arm}.at = getelementptr inbounds {ty}, {PTR} {root}, i64 {}", offsets.get(p)?));
            arms.push(format!("  {}", call.replacen(&operand, &format!(" %{arm}.at,"), 1)));
            arms.push(format!("  br label %{label}.end"));
        }
        arms.push(format!("{label}.end:"));
        splits.insert(block?, format!("{label}.end"));
        out[i] = arms.join("\n");
    }
    if splits.is_empty() { return None; }
    for line in out.iter_mut().filter(|l| l.contains(" = phi ")) {
        for (&before, after) in &splits {
            *line = relabel_phi_preds(line, Some(before), after);
        }
    }
    Some(out)
}

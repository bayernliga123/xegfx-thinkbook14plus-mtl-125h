//! Extend table offsets to merges with more than one base. Keep an object number
//! beside the element index, including on backedges and in private pointer slots.
//! Rebuild the access in the chosen arm only: even a discarded load can be invalid.
use super::{def, table_accesses};
use crate::native::inline::{block_label_id, for_each_simple_mention, is_simple_mention_name, relabel_phi_preds};
use crate::native::lex::{instruction_without_attachments, split_instruction_operands, split_top_level};
use std::collections::{BTreeMap, BTreeSet};

#[derive(Clone, Copy, Eq, PartialEq, Ord, PartialOrd)]
struct Base<'a> {
    root: &'a str,
    array: &'a str,
    member: &'a str,
}

enum Offset<'a> {
    Element(Base<'a>, &'a str),
    Step(&'a str, &'a str, &'a str),
    Select(&'a str, &'a str, &'a str),
    Phi(Vec<(&'a str, &'a str)>),
    Reload,
}

fn offset<'a>(rhs: &'a str, ptr: &str) -> Option<Offset<'a>> {
    let operand = |s: &'a str| {
        let value = s.strip_prefix(ptr)?.strip_prefix(' ')?;
        (!value.starts_with("addrspace(")).then_some(value)
    };
    if let Some(rest) = rhs.strip_prefix("select i1 ") {
        let parts = split_instruction_operands(rest);
        let [cond, a, b] = parts.as_slice() else { return None };
        return Some(Offset::Select(cond, operand(a)?, operand(b)?));
    }
    if let Some(rest) = rhs.strip_prefix("phi ").and_then(operand) {
        let mut arms = Vec::new();
        for arm in split_instruction_operands(rest) {
            let (v, label) = arm.strip_prefix('[')?.strip_suffix(']')?.split_once(',')?;
            arms.push((v.trim(), label.trim()));
        }
        return Some(Offset::Phi(arms));
    }
    let parts = split_instruction_operands(rhs.strip_prefix("getelementptr inbounds ")?);
    match parts.as_slice() {
        [ty, p, delta] => Some(Offset::Step(operand(p)?, ty, delta.strip_prefix("i64 ")?)),
        [array, p, "i64 0", idx, tail @ ..] if array.starts_with('[') => {
            let member = match tail {
                [] => "",
                [field] => field.strip_prefix("i32 ")?,
                _ => return None,
            };
            if !member.is_empty() { member.parse::<u32>().ok()?; }
            Some(Offset::Element(Base { root: operand(p)?, array, member }, idx.strip_prefix("i64 ")?))
        }
        _ => None,
    }
}

fn tag(name: &str) -> String {
    format!("%ptrtab.base.{}", &name[1..])
}

pub(crate) fn offset_pointer_merges(ll: &str) -> Option<String> {
    if ll.contains("ptrtab.base.") || !(ll.contains("phi ptr ")
        || ll.contains("select i1 ") && ll.contains(", ptr ")
        || ll.contains("icmp ") && ll.contains(" ptr ")) {
        return None;
    }
    // shortcut: inlining a module of 1 MB takes minutes and an app waits for it; raise this when the inliner is faster
    let can_inline = ll.len() <= 256 * 1024;
    // Expose a helper's field load to the existing reaching-store and escape checks.
    let forwarded = if ll.contains("store ptr addrspace(") && ll.contains(" = load ptr addrspace(") {
        can_inline.then(|| crate::native::inline_all_internal_calls_for_retry(ll)).flatten()
            .or_else(|| crate::native::local_field_forward::forward_local_pointer_fields(ll))
    } else {
        None
    };
    let ll = forwarded.as_deref().unwrap_or(ll);
    let lines: Vec<_> = ll.lines().collect();
    let mut out = Vec::new();
    let mut start = None;
    let mut last = 0;
    for (end, line) in lines.iter().enumerate() {
        if line.trim_start().starts_with("define ") {
            start = Some(end);
        } else if line.trim() == "}" {
            let Some(begin) = start.take() else { continue };
            let body = &lines[begin..=end];
            for ptr in ["ptr", "ptr addrspace(3)", "ptr addrspace(1)", "ptr addrspace(2)"] {
                let mut needs_caller = false;
                if let Some(rewritten) = lower_body(body, ptr, forwarded.is_some(), &mut needs_caller) {
                    out.extend(lines[last..begin].iter().map(|s| s.to_string()));
                    out.extend(rewritten);
                    last = end + 1;
                    break;
                }
                if needs_caller {
                    if !can_inline { return None; }
                    let inlined = crate::native::inline_all_internal_calls_ungated(ll)?;
                    return offset_pointer_merges(&inlined);
                }
            }
        }
    }
    if last == 0 { return None; }
    out.extend(lines[last..].iter().map(|s| s.to_string()));
    if ll.ends_with('\n') { out.push(String::new()); }
    Some(out.join("\n"))
}

fn lower_body(lines: &[&str], ptr: &str, forwarded: bool, needs_caller: &mut bool) -> Option<Vec<String>> {
    let mut nodes = BTreeMap::new();
    let mut work = Vec::new();
    let mut steps: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    let mut tables = Vec::new();
    let mut allocas = BTreeMap::new();
    let mut comparisons = BTreeMap::new();
    let mut plain_noalias = BTreeSet::new();
    let buffer = matches!(ptr, "ptr addrspace(1)" | "ptr addrspace(2)");
    if buffer {
        let args = lines[0].split_once('(')?.1.rsplit_once(')')?.0;
        for arg in split_top_level(args, ',') {
            let air_buffer = arg.contains("\"air-buffer-no-alias\"");
            if arg.starts_with(ptr) && (air_buffer || arg.contains(" noalias ")) {
                let root = arg.split_whitespace().last()?;
                if !air_buffer { plain_noalias.insert(root); }
                nodes.insert(root, Offset::Element(Base { root, array: "", member: "" }, "0"));
            }
        }
    }
    let mut entry = true;
    let mut seen_label = false;
    for (i, &line) in lines.iter().enumerate() {
        if block_label_id(line).is_some() {
            entry = !seen_label;
            seen_label = true;
        }
        let Some((name, rhs)) = def(line) else { continue };
        if let Some(ty) = rhs.strip_prefix("alloca ").filter(|_| entry) {
            // The final retry can also recognize arrays of literal structs. Keep earlier attempts byte-stable.
            let ty = if ptr == "ptr" && crate::all_bda_on() {
                *split_instruction_operands(ty).first()?
            } else {
                ty.split(',').next()?
            };
            allocas.insert(name, ty);
            if let Some(n) = ty.strip_prefix('[').and_then(|s| s.strip_suffix(" x ptr]")).filter(|_| ptr == "ptr") {
                n.parse::<u32>().ok()?;
                let t = table_accesses(lines, (0, lines.len()-1), i, n, ptr)?;
                tables.push(t);
            }
        }
        if let Some((pred, rest)) = rhs.strip_prefix("icmp ").and_then(|s| s.split_once(' ')) {
            if let Some(rest) = rest.strip_prefix(ptr).and_then(|s| s.strip_prefix(' ')) {
                let parts = split_instruction_operands(rest);
                if let [left, right] = parts.as_slice() {
                    if left.starts_with('%') && right.starts_with('%') {
                        comparisons.insert(i, (name, pred, *left, *right));
                        work.extend([*left, *right]);
                    }
                }
            }
        }
        if let Some(node) = offset(rhs, ptr) {
            match node {
                Offset::Select(..) | Offset::Phi(_) => work.push(name),
                Offset::Step(base, ..) => steps.entry(base).or_default().push(name),
                _ => {}
            }
            nodes.insert(name, node);
        }
    }
    if buffer && comparisons.is_empty() && !forwarded
        && !nodes.values().any(|n| matches!(n, Offset::Phi(_)))
    {
        return None;
    }
    for t in &tables {
        for (_, value) in &t.stores { work.push(value); }
        for (_, name, _) in &t.loads {
            nodes.insert(name, Offset::Reload);
            work.push(name);
        }
    }
    let mut active = BTreeSet::new();
    let mut bases = BTreeSet::new();
    let mut element = None;
    // A phi can name a later step and vice versa. Collect the complete set before emitting either.
    while let Some(name) = work.pop() {
        if !is_simple_mention_name(name) { return None; }
        if !active.insert(name) { continue; }
        match nodes.get(name)? {
            Offset::Element(base, _) => {
                if ptr == "ptr" {
                    if allocas.get(base.root) != Some(&base.array) { return None; }
                } else if buffer {
                    if !base.array.is_empty() { return None; }
                } else if !base.root.starts_with('@') { return None; }
                bases.insert(*base);
                continue;
            }
            Offset::Step(base, ty, _) => {
                if element.replace(*ty).is_some_and(|old| old != *ty) { return None; }
                work.push(base);
            }
            Offset::Select(_, a, b) => work.extend([*a, *b]),
            Offset::Phi(arms) => work.extend(arms.iter().map(|a| a.0)),
            Offset::Reload => {}
        }
        if let Some(users) = steps.remove(name) {
            work.extend(users);
        }
    }
    // Bound the number of guarded blocks created per memory operation.
    if bases.is_empty() || bases.len() > 32 { return None; }
    let bases: Vec<_> = bases.into_iter().collect();
    if let Some(ty) = element.filter(|_| !buffer) {
        for b in &bases {
            if !b.member.is_empty() || b.array.strip_suffix(']')?.split_once(" x ")?.1 != ty { return None; }
        }
    }
    let pair = |name: &str| -> Option<[String; 2]> {
        if !active.contains(name) { return None; }
        Some(match nodes.get(name)? {
            Offset::Element(base, index) => [bases.binary_search(base).ok()?.to_string(), index.to_string()],
            _ => [tag(name), name.to_string()],
        })
    };
    let mut out: Vec<_> = lines.iter().map(|l| l.to_string()).collect();
    let mut handled = BTreeSet::new();
    for (&i, &(name, pred, left, right)) in &comparisons {
        let [mut a, x] = pair(left)?;
        let [mut b, y] = pair(right)?;
        out[i] = match pred {
            "eq" | "ne" => {
                // LLVM noalias permits two read-only parameters to refer to the same buffer.
                if a != b && bases.len() > 1 && !plain_noalias.is_empty() {
                    let mut pending = vec![left, right];
                    let mut seen = BTreeSet::new();
                    let mut roots = BTreeSet::new();
                    while let Some(value) = pending.pop() {
                        if !seen.insert(value) { continue; }
                        match nodes.get(value)? {
                            Offset::Element(base, _) => { roots.insert(base.root); }
                            Offset::Step(parent, ..) => pending.push(*parent),
                            Offset::Select(_, x, y) => pending.extend([*x, *y]),
                            Offset::Phi(arms) => pending.extend(arms.iter().map(|arm| arm.0)),
                            Offset::Reload => return None,
                        }
                    }
                    if roots.len() > 1 && !roots.is_disjoint(&plain_noalias) {
                        *needs_caller = true;
                        return None;
                    }
                }
                let join = if pred == "eq" { "and" } else { "or" };
                let cmp = format!("%ptrtab.base.cmp.{i}");
                // Field zero shares the aggregate's address but needs its own path for loads and stores.
                let mut prefix = String::new();
                for (field, base) in bases.iter().enumerate() {
                    if base.member != "0" { continue; }
                    let Ok(whole) = bases.binary_search(&Base { member: "", ..*base }) else { continue };
                    for (side, tag) in [("lhs", &mut a), ("rhs", &mut b)] {
                        if tag.starts_with('%') {
                            let id = format!("{cmp}.{side}.{field}");
                            prefix.push_str(&format!("  {id}.match = icmp eq i64 {tag}, {field}\n  {id} = select i1 {id}.match, i64 {whole}, i64 {tag}\n"));
                            *tag = id;
                        } else if *tag == field.to_string() {
                            *tag = whole.to_string();
                        }
                    }
                }
                format!("{prefix}  {cmp}.object = icmp {pred} i64 {a}, {b}\n  {cmp}.index = icmp {pred} i64 {x}, {y}\n  {name} = {join} i1 {cmp}.object, {cmp}.index")
            }
            // A descriptor number has no ordering relationship to a device address.
            "ult" | "ule" | "ugt" | "uge" | "slt" | "sle" | "sgt" | "sge"
                if bases.len() == 1 || a == b => format!("  {name} = icmp s{} i64 {x}, {y}", &pred[1..]),
            _ => return None,
        };
        handled.insert(i);
    }
    for t in &tables {
        let root = &t.slots[0].1;
        for (i, slot) in &t.slots {
            if !is_simple_mention_name(slot) { return None; }
            let line = lines[*i].replacen(" x ptr]", " x i64]", 1);
            let shadow = line.replacen(slot, &tag(slot), 1)
                .replacen(&format!(", ptr {root},"), &format!(", ptr {},", tag(root)), 1);
            out[*i] = format!("{line}\n{shadow}");
            handled.insert(*i);
        }
        for (i, val) in &t.stores {
            let [base, idx] = pair(val)?;
            let slot = lines[*i].split_once(", ptr ")?.1.split(',').next()?.trim();
            out[*i] = format!("  store i64 {base}, ptr {}, align 1\n  store i64 {idx}, ptr {slot}, align 1", tag(slot));
            handled.insert(*i);
        }
        for (i, name, slot) in &t.loads {
            out[*i] = format!("  {} = load i64, ptr {}, align 1\n  {name} = load i64, ptr {slot}, align 1",tag(name),tag(slot));
            handled.insert(*i);
        }
    }
    let dynamic = |name: &str| active.contains(name) && !matches!(nodes.get(name), Some(Offset::Element(..)));
    let mut split = BTreeMap::new();
    let mut block = None;
    for (i, &line) in lines.iter().enumerate() {
        if handled.contains(&i) { continue; }
        if let Some(label) = block_label_id(line) { block = Some(label); }
        if let Some((name, _)) = def(line).filter(|(name,_)| dynamic(name)) {
            let [root, idx] = pair(name)?;
            out[i] = match nodes.get(name)? {
                Offset::Select(cond, a, b) => {
                    let [ra, ia] = pair(a)?;
                    let [rb, ib] = pair(b)?;
                    format!("  {root} = select i1 {cond}, i64 {ra}, i64 {rb}\n  {idx} = select i1 {cond}, i64 {ia}, i64 {ib}")
                }
                Offset::Step(p, _, delta) => {
                    let [r, ix] = pair(p)?;
                    format!("  {root} = add i64 {r}, 0\n  {idx} = add i64 {ix}, {delta}")
                }
                Offset::Phi(arms) => {
                    let mut tags = Vec::new();
                    let mut indices = Vec::new();
                    for &(v,l) in arms {
                        let [r,ix] = pair(v)?;
                        tags.push(format!("[ {r}, {l} ]"));
                        indices.push(format!("[ {ix}, {l} ]"));
                    }
                    format!("  {root} = phi i64 {}\n  {idx} = phi i64 {}",tags.join(", "),indices.join(", "))
                }
                _ => return None,
            };
            continue;
        }
        let text = instruction_without_attachments(line).trim();
        let mut used = Vec::new();
        for_each_simple_mention(text, |name| if dynamic(name) { used.push(name); });
        if used.is_empty() { continue; }
        let [name] = used.as_slice() else { return None };
        let (op, addr) = text.split_once(&format!(", {ptr} "))?;
        if addr.split(',').next()? != *name || op.contains("volatile") || op.contains("atomic") { return None; }
        let (dest, value) = match op.split_once(" = load ") {
            Some((d, ty)) => (Some(d), ty),
            None => (None, op.strip_prefix("store ")?),
        };
        if buffer && (dest.is_none() || element.is_some_and(|ty| ty != value)) { return None; }
        let label = format!("ptrtab.base.access.{i}");
        split.insert(block?, format!("{label}.end"));
        out[i] = access(&bases, &label, ptr, pair(name)?, dest, value, &addr[name.len()..]);
    }
    if split.is_empty() && comparisons.is_empty() { return None; }
    for line in &mut out {
        if line.contains(" = phi ") {
            for (&before, after) in &split {
                *line = relabel_phi_preds(line, Some(before), after);
            }
        }
    }
    Some(out)
}

fn access(
    bases: &[Base],
    label: &str,
    ptr: &str,
    [tag, index]: [String; 2],
    dest: Option<&str>,
    value: &str,
    tail: &str,
) -> String {
    let mut lines = Vec::new();
    let mut arms = Vec::new();
    for (n, base) in bases.iter().enumerate() {
        let path = format!("{label}.{n}");
        if n + 1 < bases.len() {
            if n > 0 { lines.push(format!("{path}.test:")); }
            let next = n + 1;
            let suffix = if next + 1 == bases.len() { "" } else { ".test" };
            lines.push(format!("  %{path}.pick = icmp eq i64 {tag}, {n}"));
            lines.push(format!("  br i1 %{path}.pick, label %{path}, label %{label}.{next}{suffix}"));
        } else if n == 0 {
            lines.push(format!("  br label %{path}"));
        }
        lines.push(format!("{path}:"));
        let field = if base.member.is_empty() { String::new() } else { format!(", i32 {}",base.member) };
        if base.array.is_empty() {
            lines.push(format!("  %{path}.p = getelementptr inbounds {value}, {ptr} {}, i64 {index}", base.root));
        } else {
            lines.push(format!("  %{path}.p = getelementptr inbounds {}, {ptr} {}, i64 0, i64 {index}{field}", base.array, base.root));
        }
        if dest.is_some() {
            lines.push(format!("  %{path}.v = load {value}, {ptr} %{path}.p{tail}"));
            arms.push(format!("[ %{path}.v, %{path} ]"));
        } else {
            lines.push(format!("  store {value}, {ptr} %{path}.p{tail}"));
        }
        lines.push(format!("  br label %{label}.end"));
    }
    lines.push(format!("{label}.end:"));
    if let Some(dest) = dest {
        lines.push(format!("  {dest} = phi {value} {}",arms.join(", ")));
    }
    lines.join("\n")
}

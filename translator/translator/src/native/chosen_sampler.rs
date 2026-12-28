//! A sampler chosen at run time.
//!
//! `sampler s = c ? a : b;` (or an `if`/`switch` around the choice) reaches a sample call as a select or phi of sampler
//! pointers, and the sampler pass needs to know exactly which state a call uses. Sampling has no side effects, so the
//! choice becomes a number, the call is made once with each candidate and the number selects the result:
//!
//! ```llvm
//! %s = select i1 %c, ptr addrspace(2) @a, ptr addrspace(2) @b
//! %r = call { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) %t, ptr addrspace(2) %s, ...)
//! ```
//!
//! The compiler may instead choose between the stack slots that hold the samplers and load from the chosen one; such a
//! slot (stored once, with a sampler) stands for that sampler.
//!
//! All calls stay in the block of the original one, so implicit derivatives do not change. A candidate is a static
//! sampler or a function argument; with anything else (an argument-buffer load) the call is left as it was.

use super::air_text::{call_arguments, last_token};
use super::lex::{split_instruction_operands, split_top_level};
use std::borrow::Cow;
use std::collections::{BTreeMap, HashMap, HashSet};

const POINTER: &str = "ptr addrspace(2) ";
const PREFIX: &str = "%xsmp.";
const MAX_SAMPLERS: usize = 8;
pub(super) const CALLS: [&str; 4] = [
    "@air.sample_",
    "@air.gather_",
    "@air.calculate_clamped_lod",
    "@air.calculate_unclamped_lod",
];

#[derive(Clone)]
pub(super) enum Choice<'a> {
    Select { cond: &'a str, arms: [&'a str; 2] },
    Phi(Vec<(&'a str, &'a str)>),
    /// A load from a sampler slot, or from a choice between slots.
    Alias(&'a str),
}

impl<'a> Choice<'a> {
    pub(super) fn values(&self) -> Vec<&'a str> {
        match self {
            Choice::Select { arms, .. } => arms.to_vec(),
            Choice::Phi(incoming) => incoming.iter().map(|(value, _)| *value).collect(),
            Choice::Alias(value) => vec![value],
        }
    }
}

pub(crate) fn lower_chosen_samplers(san_ll: &str) -> Cow<'_, str> {
    if !san_ll.contains(" ptr addrspace(2) ")
        || !CALLS.iter().any(|call| san_ll.contains(call))
        || san_ll.contains(PREFIX)
    {
        return Cow::Borrowed(san_ll);
    }
    let statics: HashSet<&str> = san_ll
        .lines()
        .filter(|line| line.contains("!\"air.sampler_state\""))
        .filter_map(|line| {
            let at = line.find(POINTER)? + POINTER.len();
            line[at..].split(['}', ',']).next()
        })
        .collect();
    let lines: Vec<&str> = san_ll.split('\n').collect();
    let mut edits: BTreeMap<usize, Vec<String>> = BTreeMap::new();
    let mut next = 0usize;
    let mut start = 0;
    while start < lines.len() {
        if !lines[start].starts_with("define ") {
            start += 1;
            continue;
        }
        let end = (start + 1..lines.len())
            .find(|&i| lines[i].starts_with('}'))
            .unwrap_or(lines.len());
        lower_function(&lines, start, end, &statics, &mut next, &mut edits);
        start = end + 1;
    }
    if edits.is_empty() {
        return Cow::Borrowed(san_ll);
    }
    let mut out: Vec<&str> = Vec::with_capacity(lines.len() + edits.len() * 8);
    for (index, line) in lines.iter().enumerate() {
        match edits.get(&index) {
            Some(replacement) => out.extend(replacement.iter().map(String::as_str)),
            None => out.push(line),
        }
    }
    Cow::Owned(out.join("\n"))
}

/// `%name = select i1 %c, <ty> a, <ty> b` or `%name = phi <ty> [ a, %p ], ...`; `ty` ends in a space.
pub(super) fn parse_choice<'a>(line: &'a str, ty: &str) -> Option<(&'a str, Choice<'a>)> {
    let (name, body) = line.trim_start().split_once(" = ")?;
    if let Some(rest) = body.strip_prefix("select i1 ") {
        let parts = split_instruction_operands(rest);
        let arm = |i: usize| parts.get(i)?.trim().strip_prefix(ty).map(str::trim);
        let arms = [arm(1)?, arm(2)?];
        return Some((name, Choice::Select { cond: parts.first()?.trim(), arms }));
    }
    let rest = body.strip_prefix("phi ")?.strip_prefix(ty)?;
    let mut incoming = Vec::new();
    for part in split_top_level(rest, ',') {
        let part = part.trim();
        if part.starts_with('!') {
            break;
        }
        let pair = part.strip_prefix('[')?.strip_suffix(']')?;
        let (value, label) = pair.rsplit_once(',')?;
        incoming.push((value.trim(), label.trim()));
    }
    Some((name, Choice::Phi(incoming)))
}

/// A stack slot that is stored once, with a sampler.
struct Slot<'a> {
    value: &'a str,
    /// The alloca, the store and the lifetime markers: what goes when nothing loads from the slot any more.
    own: Vec<usize>,
}

/// What a load through `address` gives: the slot's sampler, or the choice itself.
fn stored<'a>(slots: &HashMap<&'a str, Slot<'a>>, address: &'a str) -> &'a str {
    slots.get(address).map_or(address, |slot| slot.value)
}

/// The address a `load ptr addrspace(2), ptr %p` reads, and the loaded value's name.
fn parse_load(line: &str) -> Option<(&str, &str)> {
    let (name, body) = line.trim_start().split_once(" = ")?;
    let rest = body.strip_prefix("load ptr addrspace(2), ptr ")?;
    Some((name, rest.split(',').next()?.trim()))
}

/// The sampler slots of a function, and the choices between their addresses.
fn sampler_slots<'a>(
    lines: &[&'a str],
    body: std::ops::Range<usize>,
    known: &dyn Fn(&str) -> bool,
) -> (HashMap<&'a str, Slot<'a>>, HashMap<&'a str, (usize, Choice<'a>)>) {
    let mut slots: HashMap<&str, Slot> = body
        .clone()
        .filter_map(|i| {
            let (name, rest) = lines[i].trim_start().split_once(" = ")?;
            rest.starts_with("alloca ptr addrspace(2),")
                .then(|| (name, Slot { value: "", own: vec![i] }))
        })
        .collect();
    if slots.is_empty() {
        return Default::default();
    }
    let mut addresses: HashMap<&str, (usize, Choice)> = body
        .clone()
        .filter_map(|i| parse_choice(lines[i], "ptr ").map(|(name, choice)| (name, (i, choice))))
        .collect();
    for i in body.clone() {
        let Some(rest) = lines[i].trim_start().strip_prefix("store ptr addrspace(2) ") else {
            continue;
        };
        let parts = split_top_level(rest, ',');
        let (value, Some(address)) = (parts[0].trim(), parts.get(1)) else {
            continue;
        };
        let Some(address) = address.trim().strip_prefix("ptr ") else {
            continue;
        };
        if let Some(slot) = slots.get_mut(address) {
            // a second store leaves no value: the slot is then not one
            slot.value = if slot.value.is_empty() && known(value) { value } else { "?" };
            slot.own.push(i);
        }
    }
    slots.retain(|_, slot| !matches!(slot.value, "" | "?"));
    // A slot or a choice of slots may only be loaded from, chosen between and marked live.
    loop {
        let mut bad: Vec<&str> = Vec::new();
        for (&name, (_, choice)) in &addresses {
            let arms_ok = choice.values().iter().all(|value| {
                slots.contains_key(value)
                    || addresses.contains_key(value)
                    || matches!(*value, "undef" | "poison")
            });
            if !arms_ok {
                bad.push(name);
            }
        }
        let allowed = |i: usize| {
            parse_load(lines[i]).is_some()
                || parse_choice(lines[i], "ptr ").is_some_and(|(name, _)| addresses.contains_key(name))
        };
        for &name in addresses.keys() {
            if body.clone().any(|i| uses(lines[i], name) && !allowed(i)) {
                bad.push(name);
            }
        }
        for (&name, slot) in &mut slots {
            for i in body.clone() {
                if !uses(lines[i], name) || slot.own.contains(&i) || allowed(i) {
                    continue;
                }
                match lifetime_lines(lines, body.clone(), i, name) {
                    Some(marks) => slot.own.extend(marks),
                    None => bad.push(name),
                }
            }
        }
        if bad.is_empty() {
            return (slots, addresses);
        }
        for name in bad {
            slots.remove(name);
            addresses.remove(name);
        }
    }
}

/// Line `i` uses `slot`: the lines to drop with it if this is a lifetime marker or a cast that only feeds markers.
fn lifetime_lines(
    lines: &[&str],
    body: std::ops::Range<usize>,
    i: usize,
    slot: &str,
) -> Option<Vec<usize>> {
    let marker = |line: &str| line.contains("@llvm.lifetime.");
    if marker(lines[i]) {
        return Some(vec![i]);
    }
    let (cast, rest) = lines[i].trim_start().split_once(" = ")?;
    if !rest.starts_with(&format!("bitcast ptr {slot} to ")) {
        return None;
    }
    let mut out = vec![i];
    for j in body.filter(|&j| uses(lines[j], cast)) {
        if !marker(lines[j]) {
            return None;
        }
        out.push(j);
    }
    Some(out)
}

/// The distinct samplers `value` can stand for, or `None` when one of them is not a known sampler.
fn candidates<'a>(
    value: &'a str,
    choices: &HashMap<&'a str, (usize, Choice<'a>)>,
    known: &dyn Fn(&str) -> bool,
) -> Option<(Vec<&'a str>, Vec<&'a str>)> {
    let (mut leaves, mut nodes) = (Vec::new(), Vec::new());
    let mut seen = HashSet::new();
    let mut work = vec![value];
    while let Some(value) = work.pop() {
        if matches!(value, "undef" | "poison") || !seen.insert(value) {
            continue;
        }
        if let Some((_, choice)) = choices.get(value) {
            nodes.push(value);
            work.extend(choice.values().into_iter().rev());
        } else if known(value) {
            leaves.push(value);
        } else {
            return None;
        }
    }
    (!leaves.is_empty() && leaves.len() <= MAX_SAMPLERS).then_some((leaves, nodes))
}

fn lower_function<'a>(
    lines: &[&'a str],
    start: usize,
    end: usize,
    statics: &HashSet<&'a str>,
    next: &mut usize,
    edits: &mut BTreeMap<usize, Vec<String>>,
) {
    let body = start + 1..end;
    let choices: HashMap<&str, (usize, Choice)> = body
        .clone()
        .filter(|&i| lines[i].contains(POINTER))
        .filter_map(|i| parse_choice(lines[i], POINTER).map(|(name, choice)| (name, (i, choice))))
        .collect();
    let params: HashSet<&str> = call_arguments(lines[start])
        .map(|list| {
            split_top_level(list, ',')
                .into_iter()
                .filter(|param| param.trim().starts_with("ptr addrspace(2)"))
                .map(last_token)
                .collect()
        })
        .unwrap_or_default();
    let known = |value: &str| statics.contains(value) || params.contains(value);
    let mut choices = choices;
    let (slots, addresses) = sampler_slots(lines, body.clone(), &known);
    if !slots.is_empty() {
        for i in body.clone() {
            if let Some((name, address)) = parse_load(lines[i]) {
                if slots.contains_key(address) || addresses.contains_key(address) {
                    choices.insert(name, (i, Choice::Alias(stored(&slots, address))));
                }
            }
        }
        for (&name, (i, choice)) in &addresses {
            let choice = match choice {
                Choice::Select { cond, arms } => Choice::Select {
                    cond,
                    arms: [stored(&slots, arms[0]), stored(&slots, arms[1])],
                },
                Choice::Phi(incoming) => Choice::Phi(
                    incoming.iter().map(|&(value, label)| (stored(&slots, value), label)).collect(),
                ),
                Choice::Alias(value) => Choice::Alias(value),
            };
            choices.insert(name, (*i, choice));
        }
    }
    if choices.is_empty() {
        return;
    }

    let calls: Vec<(usize, &str, Vec<&str>)> = body
        .clone()
        .filter(|&i| CALLS.iter().any(|call| lines[i].contains(call)))
        .filter_map(|i| {
            let sampler = split_top_level(call_arguments(lines[i])?, ',')
                .into_iter()
                .find(|arg| arg.trim().starts_with("ptr addrspace(2)"))
                .map(last_token)?;
            choices.contains_key(sampler).then_some((i, sampler))
        })
        .filter_map(|(i, sampler)| {
            let (leaves, nodes) = candidates(sampler, &choices, &known)?;
            // A plain load from a slot is no choice: leave the shader as it is.
            nodes
                .iter()
                .any(|node| !matches!(choices[node].1, Choice::Alias(_)))
                .then_some((i, sampler, leaves))
        })
        .collect();
    if calls.is_empty() {
        return;
    }

    // One number for each distinct sampler of the function; a choice between samplers is then a choice between numbers.
    let mut samplers: Vec<&str> = Vec::new();
    let mut needed: Vec<&str> = Vec::new();
    for (_, sampler, leaves) in &calls {
        for leaf in leaves {
            if !samplers.contains(leaf) {
                samplers.push(leaf);
            }
        }
        for node in candidates(sampler, &choices, &known).map(|c| c.1).unwrap_or_default() {
            if !needed.contains(&node) {
                needed.push(node);
            }
        }
    }
    let numbers: HashMap<&str, String> = needed
        .iter()
        .filter(|&node| !matches!(choices[node].1, Choice::Alias(_)))
        .map(|&node| (node, fresh(next)))
        .collect();
    let number = |value: &str| {
        // a load stands for a sampler or a choice, never for another load
        let value = match choices.get(value) {
            Some((_, Choice::Alias(target))) => target,
            _ => value,
        };
        match numbers.get(value) {
            Some(name) => name.clone(),
            None => samplers.iter().position(|s| *s == value).unwrap_or(0).to_string(),
        }
    };

    let mut rewritten: HashSet<usize> = HashSet::new();
    for (i, sampler, leaves) in &calls {
        if let Some(replacement) = rewrite_call(lines[*i], sampler, leaves, &number, next) {
            edits.insert(*i, replacement);
            rewritten.insert(*i);
        }
    }

    // The sampler choices that nothing else reads are dropped: a dead phi of samplers is not valid downstream either.
    let users = |name: &str, skip: &HashSet<usize>| {
        body.clone()
            .any(|i| !skip.contains(&i) && uses(lines[i], name))
    };
    let mut live: HashSet<&str> = HashSet::new();
    let mut choice_lines: HashSet<usize> = needed.iter().map(|n| choices[n].0).collect();
    choice_lines.extend(&rewritten);
    let mut work: Vec<&str> = needed
        .iter()
        .copied()
        .filter(|node| users(node, &choice_lines))
        .collect();
    while let Some(node) = work.pop() {
        if live.insert(node) {
            work.extend(choices[node].1.values().into_iter().filter(|v| needed.contains(v)));
        }
    }

    for &node in &needed {
        let (i, choice) = &choices[node];
        let Some(name) = numbers.get(node) else {
            if !live.contains(node) {
                edits.insert(*i, Vec::new());
            }
            continue;
        };
        let index = match choice {
            Choice::Alias(_) => continue,
            Choice::Select { cond, arms } => format!(
                "  {name} = select i1 {cond}, i32 {}, i32 {}",
                number(arms[0]),
                number(arms[1])
            ),
            Choice::Phi(incoming) => {
                let pairs: Vec<String> = incoming
                    .iter()
                    .map(|(value, label)| format!("[ {}, {label} ]", number(value)))
                    .collect();
                format!("  {name} = phi i32 {}", pairs.join(", "))
            }
        };
        let replacement = if live.contains(node) {
            vec![lines[*i].to_string(), index]
        } else {
            vec![index]
        };
        edits.insert(*i, replacement);
    }

    // Slots that nothing loads from any more go too: a dead store of a sampler pointer is not wanted downstream.
    for (&name, slot) in &slots {
        let dropped = |i: usize| {
            edits
                .get(&i)
                .is_some_and(|new| !new.iter().any(|line| line == lines[i]))
        };
        let loaded = body
            .clone()
            .any(|i| uses(lines[i], name) && !slot.own.contains(&i) && !dropped(i));
        let chosen = needed.iter().any(|node| choices[node].1.values().contains(&slot.value));
        if !loaded && chosen {
            for &i in &slot.own {
                edits.insert(i, Vec::new());
            }
        }
    }
}

fn fresh(next: &mut usize) -> String {
    *next += 1;
    format!("{PREFIX}{next}")
}

/// Whether `line` reads the value `name` (its own definition does not count).
fn uses(line: &str, name: &str) -> bool {
    let text = match line.trim_start().split_once(" = ") {
        Some((_, body)) => body,
        None => line,
    };
    text.match_indices(name).any(|(at, _)| {
        !text[at + name.len()..]
            .chars()
            .next()
            .is_some_and(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '$' | '-'))
    })
}

/// The result type of a call line and the call with `%result = ` removed.
fn result_type(call: &str) -> Option<&str> {
    let at = call.find("call ")? + "call ".len();
    let mut rest = &call[at..call.find(" @air.")?];
    // fast-math flags and attributes precede the type
    while !rest.starts_with(['{', '<']) {
        match rest.split_once(' ') {
            Some((_, tail)) => rest = tail,
            None => break,
        }
    }
    Some(rest.trim())
}

pub(super) fn rewrite_call(
    line: &str,
    sampler: &str,
    leaves: &[&str],
    number: &dyn Fn(&str) -> String,
    next: &mut usize,
) -> Option<Vec<String>> {
    let (result, call) = line.trim_start().split_once(" = ")?;
    let operand = format!(" {sampler},");
    let with = |leaf: &str| call.replacen(&operand, &format!(" {leaf},"), 1);
    if !call.contains(&operand) {
        return None;
    }
    if let [only] = leaves {
        return Some(vec![format!("  {result} = {}", with(only))]);
    }
    let ty = result_type(call)?;
    let fields: Vec<&str> = match ty.strip_prefix('{').and_then(|t| t.strip_suffix('}')) {
        Some(inner) => split_top_level(inner, ',').into_iter().map(str::trim).collect(),
        None => Vec::new(),
    };
    let mut out = Vec::new();
    let calls: Vec<String> = leaves
        .iter()
        .map(|leaf| {
            let name = fresh(next);
            out.push(format!("  {name} = {}", with(leaf)));
            name
        })
        .collect();
    let chosen = number(sampler);
    let is: Vec<String> = leaves[1..]
        .iter()
        .map(|leaf| {
            let name = fresh(next);
            out.push(format!("  {name} = icmp eq i32 {chosen}, {}", number(leaf)));
            name
        })
        .collect();
    let choose = |out: &mut Vec<String>, ty: &str, values: &[String], last: Option<&str>, next: &mut usize| {
        let mut current = values[0].clone();
        for (k, (cond, value)) in is.iter().zip(&values[1..]).enumerate() {
            let name = match last {
                Some(last) if k + 1 == is.len() => last.to_string(),
                _ => fresh(next),
            };
            out.push(format!("  {name} = select i1 {cond}, {ty} {value}, {ty} {current}"));
            current = name;
        }
        current
    };
    if fields.is_empty() {
        choose(&mut out, ty, &calls, Some(result), next);
        return Some(out);
    }
    let mut aggregate = "undef".to_string();
    for (field, field_ty) in fields.iter().enumerate() {
        let values: Vec<String> = calls
            .iter()
            .map(|call| {
                let name = fresh(next);
                out.push(format!("  {name} = extractvalue {ty} {call}, {field}"));
                name
            })
            .collect();
        let value = choose(&mut out, field_ty, &values, None, next);
        let name = if field + 1 == fields.len() {
            result.to_string()
        } else {
            fresh(next)
        };
        out.push(format!("  {name} = insertvalue {ty} {aggregate}, {field_ty} {value}, {field}"));
        aggregate = name;
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    const STATES: &str = "!1 = !{!\"air.sampler_state\", ptr addrspace(2) @a}\n!2 = !{!\"air.sampler_state\", ptr addrspace(2) @b}\n";

    fn module(body: &str) -> String {
        format!("define void @k(ptr addrspace(1) %t, ptr addrspace(2) %s, i1 %c, i1 %d) {{\n{body}  ret void\n}}\n{STATES}")
    }

    fn sample(result: &str, sampler: &str) -> String {
        format!("  {result} = tail call fast {{ <4 x float>, i8 }} @air.sample_texture_2d.v4f32(ptr addrspace(1) %t, ptr addrspace(2) nocapture readonly {sampler}, <2 x float> zeroinitializer) #1\n")
    }

    #[test]
    fn chosen_sampler_select_samples_each_candidate_once() {
        let ll = module(&format!(
            "  %x = select i1 %c, ptr addrspace(2) @a, ptr addrspace(2) %s\n  %y = select i1 %d, ptr addrspace(2) %x, ptr addrspace(2) @b\n{}",
            sample("%r", "%y")
        ));
        let out = lower_chosen_samplers(&ll);
        assert_eq!(out.matches("@air.sample_texture_2d").count(), 3, "{out}");
        assert!(!out.contains("select i1 %c, ptr"), "{out}");
        assert!(out.contains("%r = insertvalue { <4 x float>, i8 }"), "{out}");
    }

    #[test]
    fn chosen_sampler_phi_becomes_a_number_phi() {
        let ll = module(&format!(
            "  br i1 %c, label %l, label %m\nl:\n  br label %m\nm:\n  %x = phi ptr addrspace(2) [ @a, %0 ], [ @b, %l ]\n{}",
            sample("%r", "%x")
        ));
        let out = lower_chosen_samplers(&ll);
        assert!(out.contains("phi i32 [ 0, %0 ], [ 1, %l ]"), "{out}");
        assert!(!out.contains("phi ptr"), "{out}");
    }

    #[test]
    fn chosen_sampler_reads_through_chosen_stack_slots() {
        let body = |sampler: &str| {
            format!(
                "  %p = alloca ptr addrspace(2), align 8\n  %q = alloca ptr addrspace(2), align 8\n  %qc = bitcast ptr %q to ptr\n  call void @llvm.lifetime.start.p0(i64 8, ptr %qc)\n  store ptr addrspace(2) %s, ptr %p, align 8\n  store ptr addrspace(2) @b, ptr %q, align 8\n{sampler}{}  call void @llvm.lifetime.end.p0(i64 8, ptr %qc)\n",
                sample("%r", "%v")
            )
        };
        let ll = module(&body(
            "  %x = select i1 %c, ptr %p, ptr %q\n  %v = load ptr addrspace(2), ptr %x, align 8\n",
        ));
        let out = lower_chosen_samplers(&ll);
        assert_eq!(out.matches("@air.sample_texture_2d").count(), 2, "{out}");
        assert!(!out.contains("alloca") && !out.contains("lifetime") && !out.contains("load ptr"), "{out}");
        // a plain load is no choice
        let plain = module(&body("  %v = load ptr addrspace(2), ptr %p, align 8\n"));
        assert!(matches!(lower_chosen_samplers(&plain), Cow::Borrowed(_)));
    }

    #[test]
    fn chosen_sampler_leaves_loaded_samplers_and_plain_shaders_alone() {
        let loaded = module(&format!(
            "  %l = load ptr addrspace(2), ptr addrspace(2) %s\n  %x = select i1 %c, ptr addrspace(2) @a, ptr addrspace(2) %l\n{}",
            sample("%r", "%x")
        ));
        assert!(matches!(lower_chosen_samplers(&loaded), Cow::Borrowed(_)));
        let plain = module(&sample("%r", "@a"));
        assert!(matches!(lower_chosen_samplers(&plain), Cow::Borrowed(_)));
    }
}

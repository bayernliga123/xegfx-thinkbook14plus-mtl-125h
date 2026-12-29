//! `(c ? ta[i] : ta[j])` of a texture array reaches the body as a select of two element pointers of the array argument,
//! which has no SPIR-V form. Choosing the index instead is the same program, and dynamic indexing exists.

mod operations;

use super::air_text::{call_arguments, last_token};
use super::lex::{split_instruction_operands, split_top_level};
use std::borrow::Cow;
use std::collections::{HashMap, HashSet};

const PREFIX: &str = "%xtex.";

pub(crate) fn index_chosen_texture_elements(san_ll: &str) -> Cow<'_, str> {
    if !san_ll.contains(" = select i1 ")
        || !(san_ll.contains("%\"struct.metal::texture") || san_ll.contains("%\"struct.metal::depth"))
        || san_ll.contains(PREFIX)
    {
        return Cow::Borrowed(san_ll);
    }
    let mut out = String::with_capacity(san_ll.len());
    let mut changed = false;
    let mut function: Vec<&str> = Vec::new();
    for line in san_ll.split_inclusive('\n') {
        if function.is_empty() && !line.starts_with("define ") {
            out.push_str(line);
            continue;
        }
        function.push(line);
        if line.trim_end() == "}" {
            changed |= rewrite_function(&function, &mut out);
            function.clear();
        }
    }
    out.extend(function);
    if changed { Cow::Owned(out) } else { Cow::Borrowed(san_ll) }
}

/// An element of an array: the array type (unknown for a bare pointer to the first one), the argument it lies in,
/// and the index (`i32`/`i64` and value).
#[derive(Clone)]
struct Element<'a> {
    array: Option<Cow<'a, str>>,
    base: &'a str,
    index: (&'a str, Cow<'a, str>),
}

fn definition(line: &str) -> Option<(&str, &str)> {
    line.trim().split_once(" = ").filter(|(name, _)| name.starts_with('%'))
}

fn element<'a>(
    mut value: &'a str,
    defs: &HashMap<&'a str, &'a str>,
    params: &HashSet<&str>,
) -> Option<Element<'a>> {
    let unbitcast = |mut value: &'a str| {
        while let Some(source) = defs
            .get(value)
            .and_then(|rhs| rhs.strip_prefix("bitcast ptr "))
            .and_then(|rest| rest.split_once(" to ptr"))
        {
            value = source.0;
        }
        value
    };
    value = unbitcast(value);
    if params.contains(value) {
        return Some(Element { array: None, base: value, index: ("i64", "0".into()) });
    }
    let rhs = defs.get(value)?.strip_prefix("getelementptr ")?;
    let operands = split_instruction_operands(rhs.strip_prefix("inbounds ").unwrap_or(rhs));
    let [array, base, first, index] = operands.as_slice() else {
        return None;
    };
    let base = unbitcast(base.trim().strip_prefix("ptr ")?);
    let (width, index) = index.trim().split_once(' ')?;
    if !array.starts_with('[') || !first.trim().ends_with(" 0") || !params.contains(base) {
        return None;
    }
    Some(Element { array: Some(array.trim().into()), base, index: (width, index.into()) })
}

/// Appends the function to `out`, rewritten when every use of each chosen pointer can follow its index.
fn rewrite_function<'a>(lines: &[&'a str], out: &mut String) -> bool {
    let params: HashSet<&str> = lines[0]
        .split(['(', ')', ',', ' '])
        .filter(|token| token.starts_with('%') && !token.starts_with("%\""))
        .collect();
    // the pointers that are used as a texture object, and the object's type
    let textures: HashMap<&str, &str> = lines
        .iter()
        .filter(|line| line.contains("getelementptr ") && line.contains("%\"struct.metal::"))
        .filter(|line| line.contains("struct.metal::texture") || line.contains("struct.metal::depth"))
        .filter_map(|line| {
            let object = &line[line.find("%\"struct.metal::")?..line.find(", ptr ")?];
            Some((line.split(", ptr ").nth(1)?.split(',').next()?, object))
        })
        .collect();
    let mut defs: HashMap<&str, &str> = HashMap::new();
    // the results of earlier choices, for a choice of choices
    let mut chosen_elements: HashMap<&str, Element> = HashMap::new();
    let mut body = String::new();
    for (number, &line) in lines.iter().enumerate() {
        let Some((name, rhs)) = definition(line) else {
            body.push_str(line);
            continue;
        };
        defs.insert(name, rhs);
        // the field of a chosen element: index the array in one step, as `ta[n]` does
        let field = rhs.strip_prefix("getelementptr ").and_then(|rest| {
            let (head, tail) = rest.split_once(", ptr ")?;
            let (pointer, tail) = tail.split_once(", i64 0, i32 0")?;
            let element = chosen_elements.get(pointer).filter(|_| head.contains("%\"struct.metal::"))?;
            Some((element.array.clone()?, element.index.1.clone(), tail))
        });
        if let Some((array, index, tail)) = field {
            body.push_str(&format!("  {name} = getelementptr inbounds {array}, ptr {index}.a, i64 0, i64 {index}, i32 0{tail}\n"));
            continue;
        }
        let choice = rhs.strip_prefix("select i1 ").zip(textures.get(name)).and_then(|(rest, object)| {
            let operands = split_instruction_operands(rest);
            let [cond, a, b] = operands.as_slice() else {
                return None;
            };
            let arm = |arm: &'a str| {
                let value = arm.trim().strip_prefix("ptr ")?;
                chosen_elements.get(value).cloned().or_else(|| element(value, &defs, &params))
            };
            let (a, b) = (arm(a)?, arm(b)?);
            let array = a.array.as_deref().or(b.array.as_deref()).filter(|_| a.base == b.base)?;
            let array = format!("{} x {object}]", array.split_once(" x ")?.0);
            Some((cond.trim(), array, a, b))
        });
        let Some((cond, array, a, b)) = choice else {
            body.push_str(line);
            continue;
        };
        let base = a.base;
        let mut arms = [String::new(), String::new()];
        for (slot, (width, index)) in [a.index, b.index].into_iter().enumerate() {
            arms[slot] = if width == "i64" || !index.starts_with('%') {
                index.to_string()
            } else {
                let wide = format!("{PREFIX}{number}.{slot}");
                body.push_str(&format!("  {wide} = sext {width} {index} to i64\n"));
                wide
            };
        }
        let chosen = format!("{PREFIX}{number}");
        body.push_str(&format!("  {chosen} = select i1 {cond}, i64 {}, i64 {}\n", arms[0], arms[1]));
        body.push_str(&format!("  {chosen}.a = bitcast ptr {base} to ptr\n"));
        chosen_elements.insert(name, Element { array: Some(array.into()), base, index: ("i64", chosen.into()) });
    }
    let used = |token: &str| chosen_elements.contains_key(token);
    if chosen_elements.is_empty() || body.split([' ', ',', '(', ')', '\n']).any(used) {
        out.extend(lines.iter().copied());
        return false;
    }
    out.push_str(&body);
    true
}

// Run the same planner before the option-independent text cache erases the choice.
pub(crate) fn validate_chosen_texture_heap(ll: &str, unavailable: bool) -> Result<(), String> {
    if unavailable && (ll.contains("@air.write_") || ll.contains("@air.atomic_"))
        && (ll.contains(" = phi ") || ll.contains(" = select "))
    {
        let canonical = super::canonical_air_text(ll);
        let mut required = None;
        let _ = plan_texture_pointers(&canonical, &mut required, false);
        if let Some(binding) = required {
            return Err(crate::missing_heap_binding(binding));
        }
    }
    Ok(())
}

/// Lower choices of whole textures at their image operations. For integer copies of
/// bound arguments the existing pointer rewrite can also recover the original textures.
pub(crate) fn choose_texture_pointers(san_ll: &str) -> Cow<'_, str> {
    let pointers = plan_texture_pointers(san_ll, &mut None, false);
    match operations::lower_bound_handles(&pointers) {
        Cow::Owned(lowered) => Cow::Owned(lowered),
        Cow::Borrowed(_) => pointers,
    }
}

pub(crate) fn retry_device_texture_choices(ll: &str) -> Option<String> {
    if !ll.contains("load i64, ptr addrspace(1) ") || !crate::reflect::bindless_fixed_fields_on() {
        return None;
    }
    let canonical = super::canonical_air_text(ll);
    match plan_texture_pointers(&canonical, &mut None, true) {
        Cow::Owned(text) => Some(text),
        Cow::Borrowed(_) => None,
    }
}

fn plan_texture_pointers<'a>(san_ll: &'a str, required: &mut Option<u32>, device_words: bool) -> Cow<'a, str> {
    let addresses = san_ll.contains(" = ptrtoint ptr addrspace(1) ") && san_ll.contains(" = inttoptr i64 %");
    let choices = (san_ll.contains(" = phi ") || san_ll.contains(" = select i1 "))
        && san_ll.contains(" @air.")
        && san_ll.contains("ptr addrspace(1)")
        && !san_ll.contains("xtex.op.");
    if !addresses && !choices {
        return Cow::Borrowed(san_ll);
    }
    let lines: Vec<&str> = san_ll.split_inclusive('\n').collect();
    let mut edits: HashMap<usize, String> = HashMap::new();
    let types = choices.then(|| super::byte_locals::Types::new(san_ll, None)).flatten();
    let mut start = 0;
    for (end, line) in lines.iter().enumerate() {
        if line.starts_with("define ") {
            start = end;
        } else if line.trim_end() == "}" {
            texture_choices(&lines, start..end, &mut edits, types.as_ref(), required, device_words);
        }
    }
    if edits.is_empty() {
        return Cow::Borrowed(san_ll);
    }
    Cow::Owned(lines.iter().enumerate().map(|(i, line)| edits.get(&i).map_or(*line, String::as_str)).collect())
}

fn texture_choices(
    lines: &[&str],
    body: std::ops::Range<usize>,
    edits: &mut HashMap<usize, String>,
    types: Option<&super::byte_locals::Types>,
    required: &mut Option<u32>,
    device_words: bool,
) {
    let mut defs: HashMap<&str, (usize, &str)> = HashMap::new();
    let mut textures: HashSet<&str> = HashSet::new();
    for i in body.clone() {
        let line = lines[i];
        if let Some((name, rhs)) = definition(line) {
            defs.insert(name, (i, rhs));
        }
        let callee = line.find(" @air.").map(|at| line[at + 2..].split('(').next().unwrap_or(""));
        if callee.is_some_and(crate::air_intrinsics::air_image_intrinsic) {
            let arguments = call_arguments(line).map(|list| split_top_level(list, ',')).unwrap_or_default();
            textures.extend(arguments.into_iter().filter(|arg| arg.trim().starts_with("ptr addrspace(1)")).map(last_token));
        }
    }
    if textures.is_empty() {
        return;
    }
    let mut operations = operations::Rewrites::default();
    // Convert integer copies of bound arguments before merging the operation edits.
    let mut nodes: HashMap<&str, String> = HashMap::new();
    if let Some(types) = types {
        operations.lower(lines, body.clone(), &defs, types, edits, required, device_words);
    }
    for name in textures {
        if operations.nodes.contains_key(name) {
            continue;
        }
        let Some(&(at, rhs)) = defs.get(name) else { continue };
        let Some(value) = rhs.strip_prefix("inttoptr i64 ").and_then(|rest| rest.split_once(" to ptr addrspace(1)")) else {
            continue;
        };
        let mut under = nodes.clone();
        let Some(pointer) = texture_pointer(value.0, &defs, &mut under) else { continue };
        nodes = under;
        edits.insert(at, format!("  {name} = bitcast ptr addrspace(1) {pointer} to ptr addrspace(1)\n"));
    }
    for (name, text) in operations.nodes {
        let previous = nodes.entry(name).or_default();
        if !previous.is_empty() && !text.is_empty() {
            previous.push('\n');
        }
        previous.push_str(&text);
    }
    replace_nodes(lines, body.clone(), &defs, edits, nodes);
    // Non-phi instructions must follow the entire phi group, including other choices.
    for (mut at, cast) in operations.casts {
        for i in at + 1..body.end {
            if lines[i].trim().is_empty() { continue }
            if !definition(lines[i]).is_some_and(|(_, rhs)| rhs.starts_with("phi ")) { break }
            at = i;
        }
        edits.entry(at).or_insert_with(|| lines[at].to_owned()).push_str(&cast);
    }
    for (before, after) in operations.splits {
        for i in body.clone().filter(|&i| lines[i].contains(" = phi ")) {
            let line = edits.get(&i).map_or(lines[i], String::as_str);
            let updated: String = line.split_inclusive('\n')
                .map(|line| super::relabel_phi_preds(line, Some(&before), &after))
                .collect();
            if updated != line {
                edits.insert(i, updated);
            }
        }
    }
}

fn replace_nodes<'a>(
    lines: &[&'a str],
    body: std::ops::Range<usize>,
    defs: &HashMap<&str, (usize, &str)>,
    edits: &mut HashMap<usize, String>,
    nodes: HashMap<&'a str, String>,
) {
    if nodes.is_empty() {
        return;
    }
    // Keep original definitions still used outside the rewritten calls, including shared GEPs.
    let node_lines: HashSet<usize> = nodes.keys().map(|node| defs[node].0).collect();
    let mut live = HashSet::new();
    let mut work: Vec<_> = body.clone().filter(|i| !node_lines.contains(i)).collect();
    while let Some(i) = work.pop() {
        let line = edits.get(&i).map_or(lines[i], String::as_str);
        for name in super::byte_locals::names(line) {
            if let Some((&node, _)) = nodes.get_key_value(name) {
                if live.insert(node) {
                    work.push(defs[node].0);
                }
            }
        }
    }
    for (node, mut text) in nodes {
        let (at, _) = defs[node];
        if !text.is_empty() {
            text.push('\n');
        }
        if live.contains(node) {
            text.insert_str(0, lines[at]);
        }
        edits.insert(at, text);
    }
}

/// The pointer that the integer `value` is the address of. `nodes`: the integer choices on the way and their pointer form.
fn texture_pointer<'a>(
    value: &'a str,
    defs: &HashMap<&'a str, (usize, &'a str)>,
    nodes: &mut HashMap<&'a str, String>,
) -> Option<String> {
    if matches!(value, "undef" | "poison") {
        return Some(value.to_string());
    }
    let rhs = defs.get(value).filter(|_| !value.contains('"'))?.1;
    if let Some(rest) = rhs.strip_prefix("ptrtoint ptr addrspace(1) ") {
        return Some(rest.split_once(" to i64")?.0.to_string());
    }
    let chosen = format!("%xtexptr.{}", &value[1..]);
    if nodes.contains_key(value) {
        return Some(chosen);
    }
    nodes.insert(value, String::new()); // a loop's phi names itself
    let text = if let Some(rest) = rhs.strip_prefix("select i1 ") {
        let operands = split_instruction_operands(rest);
        let mut arm = |i: usize| texture_pointer(operands.get(i)?.trim().strip_prefix("i64 ")?, defs, nodes);
        let (a, b) = (arm(1)?, arm(2)?);
        format!("  {chosen} = select i1 {}, ptr addrspace(1) {a}, ptr addrspace(1) {b}", operands[0].trim())
    } else {
        let mut incoming = Vec::new();
        for pair in split_top_level(rhs.strip_prefix("phi i64 ")?, ',') {
            let (value, label) = pair.trim().strip_prefix('[')?.strip_suffix(']')?.split_once(',')?;
            incoming.push(format!("[ {}, {} ]", texture_pointer(value.trim(), defs, nodes)?, label.trim()));
        }
        format!("  {chosen} = phi ptr addrspace(1) {}", incoming.join(", "))
    };
    nodes.insert(value, text);
    Some(chosen)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_choice_of_texture_array_elements_becomes_a_choice_of_the_index() {
        // (c ? ta[1] : ta[0]), then (d ? ta[i] : that)
        let ll = r#"define void @k(ptr %ta, i1 %c, i1 %d, i32 %i) {
entry:
  %a1 = getelementptr inbounds [3 x ptr addrspace(1)], ptr %ta, i64 0, i64 1
  %b1 = bitcast ptr %a1 to ptr
  %a0 = bitcast ptr %ta to ptr
  %s = select i1 %c, ptr %b1, ptr %a0
  %ai = getelementptr inbounds [3 x %"struct.metal::texture1d"], ptr %ta, i64 0, i32 %i
  %t = select i1 %d, ptr %ai, ptr %s
  %u = getelementptr inbounds %"struct.metal::texture1d", ptr %t, i64 0, i32 0
  %v = getelementptr inbounds %"struct.metal::texture1d", ptr %s, i64 0, i32 0
  ret void
}
"#;
        let out = index_chosen_texture_elements(ll);
        for line in [
            r#"  %u = getelementptr inbounds [3 x %"struct.metal::texture1d"], ptr %xtex.7.a, i64 0, i64 %xtex.7, i32 0"#,
            r#"  %v = getelementptr inbounds [3 x %"struct.metal::texture1d"], ptr %xtex.5.a, i64 0, i64 %xtex.5, i32 0"#,
            "  %xtex.5.a = bitcast ptr %ta to ptr",
            "  %xtex.5 = select i1 %c, i64 1, i64 0",
            "  %xtex.7.0 = sext i32 %i to i64",
            "  %xtex.7 = select i1 %d, i64 %xtex.7.0, i64 %xtex.5",
        ] {
            assert!(out.lines().any(|l| l == line), "{line}\n{out}");
        }
        // two arrays: left alone
        let two = ll.replace("%a0 = bitcast ptr %ta", "%a0 = bitcast ptr %tb").replace("ptr %ta, i1 %c", "ptr %ta, ptr %tb, i1 %c");
        assert!(matches!(index_chosen_texture_elements(&two), Cow::Borrowed(_)));
    }

    #[test]
    fn a_choice_of_texture_addresses_becomes_a_choice_of_the_textures() {
        let ll = r#"define void @k(ptr addrspace(1) %ta, ptr addrspace(1) %tb, ptr addrspace(1) %buf, i1 %c, i1 %d) {
entry:
  %a = ptrtoint ptr addrspace(1) %ta to i64
  %b = ptrtoint ptr addrspace(1) %tb to i64
  %s = select i1 %c, i64 %a, i64 %b
  br i1 %d, label %then, label %end
then:
  br label %end
end:
  %p = phi i64 [ %s, %entry ], [ %a, %then ]
  %t = inttoptr i64 %p to ptr addrspace(1)
  %r = tail call { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1) nocapture readonly %t, <2 x i32> zeroinitializer, i32 0)
  %n = ptrtoint ptr addrspace(1) %buf to i64
  %m = inttoptr i64 %n to ptr addrspace(1)
  store i32 1, ptr addrspace(1) %m, align 4
  ret void
}
"#;
        let out = choose_texture_pointers(ll);
        for line in [
            "  %xtexptr.s = select i1 %c, ptr addrspace(1) %ta, ptr addrspace(1) %tb",
            "  %xtexptr.p = phi ptr addrspace(1) [ %xtexptr.s, %entry ], [ %ta, %then ]",
            "  %t = bitcast ptr addrspace(1) %xtexptr.p to ptr addrspace(1)",
            "  %m = inttoptr i64 %n to ptr addrspace(1)",
        ] {
            assert!(out.lines().any(|l| l == line), "{line}\n{out}");
        }
        assert!(!out.contains("i64 [") && !out.contains("select i1 %c, i64"), "{out}");
        // an integer that something else reads stays
        let read = ll.replace("  store i32 1, ptr addrspace(1) %m", "  store i64 %p, ptr addrspace(1) %m");
        assert!(choose_texture_pointers(&read).contains("  %s = select i1 %c, i64 %a, i64 %b\n"));
        // an integer from elsewhere is a handle: left alone
        let handle = ll.replace("%b = ptrtoint ptr addrspace(1) %tb to i64", "%b = load i64, ptr addrspace(1) %buf, align 8");
        assert!(matches!(choose_texture_pointers(&handle), Cow::Borrowed(_)));
    }
}

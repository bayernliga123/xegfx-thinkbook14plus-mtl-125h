//! Threadgroup pointers that change places in a loop (`src` and `dst` of a blur, a sort, a prefix sum) name a
//! different array on each pass, so no one variable is their root. Arrays of one element type that such a loop joins
//! become one array, each at its own offset: the pointers then walk one variable, which the emitter carries as an
//! element number.
//!
//! The same for thread variables that a select or a phi chooses between (`c ? &x : &y`), for a module that is refused
//! as it stands (`join_chosen_locals`).

use super::byte_locals::names;
use std::borrow::Cow;
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

const SPACE: &str = "ptr addrspace(3) ";
const MERGED: &str = "@metal2vulkan.tgmerge.";

struct Array<'a> {
    line: usize,
    name: &'a str,
    count: u64,
    element: &'a str,
    align: u64,
    /// `undef` or `zeroinitializer`
    initial: &'a str,
}

/// `@x = <linkage> addrspace(3) global [N x T] undef, align A`, or `zeroinitializer` for `undef`
fn array_global(line: usize, text: &str) -> Option<Array<'_>> {
    let (name, rest) = text.split_once(" = ")?;
    let (_, rest) = rest.split_once("addrspace(3) global [")?;
    let (count, rest) = rest.split_once(" x ")?;
    let (element, initial, tail) = ["undef", "zeroinitializer"].into_iter().find_map(|initial| {
        let (element, tail) = rest.rsplit_once(&format!("] {initial}"))?;
        Some((element, initial, tail))
    })?;
    let align = tail.strip_prefix(", align ").and_then(|a| a.trim().parse().ok()).unwrap_or(1);
    (name.starts_with('@')).then_some(Array { line, name, count: count.parse().ok()?, element, align, initial })
}

/// Puts `members` and everything already grouped with one of them under one number.
fn union(group: &mut [usize], members: &BTreeSet<usize>) {
    let kept: Vec<usize> = members.iter().map(|&member| group[member]).collect();
    let Some(&first) = kept.iter().min() else { return };
    for slot in group.iter_mut() {
        if kept.contains(slot) {
            *slot = first;
        }
    }
}

/// The groups of arrays that a pointer phi which comes round to itself can name.
fn joined<'a>(function: &[&'a str], arrays: &HashMap<&str, usize>) -> Vec<BTreeSet<usize>> {
    // pointer value -> (is a phi, what it is made from)
    let mut values: HashMap<&'a str, (bool, Vec<&'a str>)> = HashMap::new();
    for line in function {
        let Some((name, rest)) = line.trim_start().split_once(" = ") else { continue };
        let made_from: Vec<&str> = if let Some(incoming) = rest.strip_prefix("phi ptr addrspace(3) ") {
            // of `[ value, %label ], ...`, all but the labels
            incoming
                .split("], ")
                .flat_map(|arm| names(arm.rsplit_once(", %").map_or(arm, |(value, _)| value)))
                .collect()
        } else if rest.starts_with("select ") && rest.contains(SPACE) || rest.starts_with("getelementptr ") {
            names(rest).collect()
        } else {
            continue;
        };
        values.insert(name, (rest.starts_with("phi "), made_from));
    }
    let mut groups = Vec::new();
    for (&phi, _) in values.iter().filter(|(_, (is_phi, _))| *is_phi) {
        let mut seen = HashSet::new();
        let mut roots = BTreeSet::new();
        let mut round = false;
        let mut stack = vec![phi];
        while let Some(value) = stack.pop() {
            for &source in values.get(value).map_or(&[][..], |(_, from)| from) {
                if let Some(&array) = arrays.get(source) {
                    roots.insert(array);
                }
                // a phi that only keeps its own value is not one that moves
                round |= source == phi && value != phi;
                if values.contains_key(source) && seen.insert(source) {
                    stack.push(source);
                }
            }
        }
        if round && roots.len() > 1 {
            groups.push(roots);
        }
    }
    groups
}

/// `line` with every use of `array` said as element `offset` onwards of `merged`. `None` for a use this cannot say.
/// `space` is how the module writes a pointer to the two.
fn moved(line: &str, array: &Array<'_>, space: &str, merged: &str, total: u64, offset: u64, fresh: &mut usize) -> Option<(Vec<String>, String)> {
    let old_type = format!("[{} x {}]", array.count, array.element);
    let new_type = format!("[{total} x {}]", array.element);
    let element = format!("getelementptr inbounds ({new_type}, {space}{merged}, i64 0, i64 {offset})");
    // A generated name or a named element type can reintroduce the token being replaced.
    if names(&element).any(|name| name == array.name) {
        return None;
    }
    let mut line = line.to_string();
    let mut before_lines = Vec::new();
    while let Some(at) = line.match_indices(array.name).map(|(at, _)| at).find(|&at| names(&line[at..]).next() == Some(array.name)) {
        let (head, tail) = (&line[..at], &line[at + array.name.len()..]);
        let as_base = format!("{old_type}, {space}");
        if let Some(head) = head.strip_suffix(&as_base) {
            // the base of a chain over the whole array: `[N x T], ptr @a, i64 0, i64 index, ...`
            let tail = tail.strip_prefix(", ")?;
            let (zero, tail) = tail.split_once(", ")?;
            if !zero.ends_with(" 0") {
                return None;
            }
            let end = tail.find([',', ')']).unwrap_or(tail.len());
            let (index, rest) = tail.split_at(end);
            let (width, index) = index.split_once(' ')?;
            let index = if let Ok(constant) = index.parse::<i64>() {
                (constant + offset as i64).to_string()
            } else if offset == 0 {
                index.to_string()
            } else if !head.ends_with('(') {
                let mut wide = index.to_string();
                if width != "i64" {
                    wide = format!("%metal2vulkan.tgmerge.{fresh}");
                    *fresh += 1;
                    before_lines.push(format!("  {wide} = sext {width} {index} to i64"));
                }
                let moved = format!("%metal2vulkan.tgmerge.{fresh}");
                *fresh += 1;
                before_lines.push(format!("  {moved} = add i64 {wide}, {offset}"));
                line = format!("{head}{new_type}, {space}{merged}, {zero}, i64 {moved}{rest}");
                continue;
            } else {
                return None;
            };
            // a constant moved past the range of a narrow index is written wide
            let width = if index.starts_with('%') { width } else { "i64" };
            line = format!("{head}{new_type}, {space}{merged}, {zero}, {width} {index}{rest}");
        } else {
            // the address of its first element
            // the whole array as one value, or its address seen as another type
            let whole = ["load ", "store "].iter().any(|op| line.contains(&format!("{op}{old_type}")));
            if whole || head.trim_end().ends_with("bitcast (") {
                return None;
            }
            let start = line.trim_start();
            let known = [" = phi ", " = select ", " = load ", " = icmp ", " = ptrtoint ", " call "]
                .iter()
                .any(|op| start.contains(op))
                || start.starts_with("store ")
                || start.starts_with("call ")
                || start.starts_with("tail call ")
                // a chain that counts in elements, or one where the array is not the base
                || (start.contains(" = getelementptr ")
                    && (!head.ends_with(space) || head.ends_with(&format!(" {}, {space}", array.element))));
            if !known {
                return None;
            }
            line = format!("{head}{element}{tail}");
        }
    }
    Some((before_lines, line))
}

pub(super) fn merge_swapped_threadgroup_arrays(ll: &str) -> Cow<'_, str> {
    if !ll.contains("phi ptr addrspace(3) ") {
        return Cow::Borrowed(ll);
    }
    let lines: Vec<&str> = ll.lines().collect();
    let arrays: Vec<Array> = lines.iter().enumerate().filter_map(|(n, line)| array_global(n, line)).collect();
    let by_name: HashMap<&str, usize> = arrays.iter().enumerate().map(|(n, array)| (array.name, n)).collect();
    // union of the groups of every function
    let mut group: Vec<usize> = (0..arrays.len()).collect();
    let mut start = 0;
    for (n, line) in lines.iter().enumerate() {
        if line.starts_with("define ") {
            start = n;
        } else if *line == "}" {
            for roots in joined(&lines[start..n], &by_name) {
                union(&mut group, &roots);
            }
        }
    }
    let mut groups: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
    for (array, &g) in group.iter().enumerate() {
        groups.entry(g).or_default().push(array);
    }
    let mut out: Vec<Cow<str>> = lines.iter().map(|&line| Cow::Borrowed(line)).collect();
    let mut changed = false;
    let mut fresh = 0;
    'groups: for (number, members) in groups.values().filter(|members| members.len() > 1).enumerate() {
        let element = arrays[members[0]].element;
        let initial = arrays[members[0]].initial;
        if members.iter().any(|&m| arrays[m].element != element || arrays[m].initial != initial) {
            continue;
        }
        let merged = format!("{MERGED}{number}");
        let total: u64 = members.iter().map(|&m| arrays[m].count).sum();
        let align = members.iter().map(|&m| arrays[m].align).max().unwrap_or(1);
        let mut edited = out.clone();
        let mut offset = 0;
        for &member in members {
            let array = &arrays[member];
            for n in 0..edited.len() {
                if n == array.line || !names(&edited[n]).any(|name| name == array.name) {
                    continue;
                }
                let Some((before, line)) = moved(&edited[n], array, SPACE, &merged, total, offset, &mut fresh) else {
                    continue 'groups;
                };
                // the lines added before stay in the same entry, so line numbers hold
                let mut whole = before.join("\n");
                if !whole.is_empty() {
                    whole.push('\n');
                }
                whole.push_str(&line);
                edited[n] = Cow::Owned(whole);
            }
            offset += array.count;
        }
        for &member in members {
            edited[arrays[member].line] = Cow::Borrowed("");
        }
        edited[arrays[members[0]].line] = Cow::Owned(format!(
            "{merged} = internal unnamed_addr addrspace(3) global [{total} x {element}] {initial}, align {align}"
        ));
        out = edited;
        changed = true;
    }
    if !changed {
        return Cow::Borrowed(ll);
    }
    let mut text = out.join("\n");
    text.push('\n');
    Cow::Owned(text)
}

struct Local<'a> {
    line: usize,
    name: &'a str,
    ty: &'a str,
    align: u64,
}

/// `%x = alloca T, align A`, of one object
fn local(line: usize, text: &str) -> Option<Local<'_>> {
    let (name, rest) = text.trim_start().split_once(" = alloca ")?;
    let (ty, align) = match rest.split_once(", align ") {
        Some((ty, tail)) => (ty, tail.split(',').next()?.trim().parse().ok()?),
        None => (rest, 1),
    };
    // `alloca T, i32 n` is a run of objects
    let counted = ty.rsplit_once(", ").is_some_and(|(_, last)| last.split_once(' ').is_some_and(|(width, _)| width.starts_with('i')));
    (!counted).then_some(Local { line, name, ty, align })
}

/// The pointers a thread pointer value is made from, and whether it chooses among them.
fn made_from(line: &str) -> Option<(&str, bool, Vec<&str>)> {
    let (name, rest) = line.trim_start().split_once(" = ")?;
    // a null or an undefined arm names nothing
    let pointer = |text| names(text).next();
    let (choice, from): (bool, Vec<&str>) = if let Some(incoming) = rest.strip_prefix("phi ptr ") {
        let arms = incoming.split("], ").filter_map(|arm| arm.rsplit_once(", %").map(|(value, _)| value));
        (true, arms.filter_map(|value| value.trim_start_matches([' ', '[']).split(' ').next()).filter(|v| v.starts_with(['%', '@'])).collect())
    } else if rest.starts_with("select ") {
        let arms: Vec<&str> = rest.split(", ").skip(1).filter_map(|arm| arm.strip_prefix("ptr ")).collect();
        (true, arms.into_iter().filter_map(pointer).collect())
    } else if rest.starts_with("getelementptr ") {
        (false, rest.split_once(", ptr ").and_then(|(_, base)| pointer(base)).into_iter().collect())
    } else if rest.starts_with("bitcast ptr ") || rest.starts_with("freeze ptr ") {
        (false, pointer(rest).into_iter().collect())
    } else {
        return None;
    };
    (!from.is_empty()).then_some((name, choice, from))
}

/// `lines` with the locals `members` made elements of the array `merged`, and that array's alloca. With `flat` an array
/// gives up its elements to it, otherwise each local is one element. `None` when a use cannot be said.
fn join_group(
    lines: &[String],
    locals: &[Local<'_>],
    members: &[usize],
    casts: &HashSet<&str>,
    flat: bool,
    merged: &str,
    fresh: &mut usize,
) -> Option<(Vec<String>, String)> {
    let shape = |ty: &str| -> (String, u64) {
        ty.strip_prefix('[')
            .and_then(|ty| ty.strip_suffix(']'))
            .and_then(|ty| ty.split_once(" x "))
            .and_then(|(count, element)| Some((element.to_string(), count.parse().ok()?)))
            .filter(|_| flat)
            .unwrap_or_else(|| (ty.to_string(), 1))
    };
    let element = shape(locals[members[0]].ty).0;
    if members.iter().any(|&m| shape(locals[m].ty).0 != element) {
        return None;
    }
    let total: u64 = members.iter().map(|&m| shape(locals[m].ty).1).sum();
    let align = members.iter().map(|&m| locals[m].align).max().unwrap_or(1);
    let mut edited = lines.to_vec();
    let mut offset = 0;
    for &member in members {
        let this = &locals[member];
        let count = shape(this.ty).1;
        if this.ty != element && flat {
            let array = Array { line: this.line, name: this.name, count, element: &element, align: 0, initial: "" };
            let whole = format!("{}, ptr {}", this.ty, this.name);
            for (n, line) in edited.iter_mut().enumerate() {
                if n == this.line || line.contains("@llvm.lifetime.") || !names(line).any(|name| name == this.name) {
                    continue;
                }
                if made_from(line).is_some_and(|(name, ..)| casts.contains(name)) {
                    continue;
                }
                if line.contains(&whole) {
                    let (before, moved) = moved(line, &array, "ptr ", merged, total, offset, fresh)?;
                    *line = before.into_iter().chain([moved]).collect::<Vec<_>>().join("\n");
                } else if line.contains(this.ty) || line.contains("call ") || line.contains(" = bitcast ") {
                    // anything that reaches over the whole array
                    return None;
                }
            }
        }
        edited[this.line] = format!("  {} = getelementptr inbounds [{total} x {element}], ptr {merged}, i64 0, i64 {offset}", this.name);
        offset += count;
    }
    Some((edited, format!("  {merged} = alloca [{total} x {element}], align {align}")))
}

/// The function in `lines` with each group of its locals that a pointer choice can name made one array. `None` when
/// there is no such group.
fn join_in_function(lines: &[&str], fresh: &mut usize) -> Option<Vec<String>> {
    let locals: Vec<Local> = lines.iter().enumerate().filter_map(|(n, line)| local(n, line)).collect();
    if locals.len() < 2 {
        return None;
    }
    let by_name: HashMap<&str, usize> = locals.iter().enumerate().map(|(n, local)| (local.name, n)).collect();
    let values: HashMap<&str, (bool, Vec<&str>)> =
        lines.iter().filter_map(|line| made_from(line)).map(|(name, choice, from)| (name, (choice, from))).collect();
    let mut group: Vec<usize> = (0..locals.len()).collect();
    for (&value, _) in values.iter().filter(|(_, (choice, _))| *choice) {
        let mut seen = HashSet::new();
        let mut roots = BTreeSet::new();
        let mut unknown = false;
        let mut stack = vec![value];
        while let Some(value) = stack.pop() {
            if let Some(&root) = by_name.get(value) {
                roots.insert(root);
            } else if let Some((_, from)) = values.get(value) {
                stack.extend(from.iter().copied().filter(|&source| seen.insert(source)));
            } else {
                unknown = true;
            }
        }
        if !unknown && roots.len() > 1 {
            union(&mut group, &roots);
        }
    }
    let mut groups: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
    for (local, &g) in group.iter().enumerate() {
        groups.entry(g).or_default().push(local);
    }
    let lifetime = |line: &str| line.contains("@llvm.lifetime.");
    // casts that only say where a lifetime starts and ends
    let casts: HashSet<&str> = lines
        .iter()
        .filter(|line| line.contains(" = bitcast ptr "))
        .filter_map(|line| made_from(line).map(|(name, ..)| name))
        .filter(|&cast| {
            lines.iter().all(|line| {
                lifetime(line) || line.trim_start().split_once(" = ").is_some_and(|(name, _)| name == cast) || !names(line).any(|name| name == cast)
            })
        })
        .collect();
    // the pointers that come out of a choice, and whether one of them is used as a whole array
    let mut chosen: HashSet<&str> = values.iter().filter(|(_, (choice, _))| *choice).map(|(&name, _)| name).collect();
    loop {
        let more: Vec<&str> = values
            .iter()
            .filter(|(name, (_, from))| !chosen.contains(*name) && from.iter().any(|source| chosen.contains(source)))
            .map(|(&name, _)| name)
            .collect();
        if more.is_empty() {
            break;
        }
        chosen.extend(more);
    }
    let chosen_as_array = |ty: &str| {
        lines.iter().any(|line| {
            let whole = line.split(&format!("{ty}, ptr ")).skip(1).any(|tail| names(tail).next().is_some_and(|name| chosen.contains(name)));
            whole || line.contains("@llvm.mem") && names(line).any(|name| chosen.contains(name))
        })
    };
    let mut out: Vec<String> = lines.iter().map(|&line| line.to_string()).collect();
    let mut allocas = Vec::new();
    for members in groups.values().filter(|members| members.len() > 1) {
        let first = locals[members[0]].ty;
        let same = members.iter().all(|&m| locals[m].ty == first);
        // Arrays and single values of one element type lie end to end. Where that cannot be said, locals of one type
        // become elements of that type and their uses stay as they are.
        let flat = first.starts_with('[') || !same;
        let merged = format!("%metal2vulkan.locmerge.{fresh}");
        let joined = (flat && !(same && chosen_as_array(first)))
            .then(|| join_group(&out, &locals, members, &casts, true, &merged, fresh))
            .flatten()
            .or_else(|| same.then(|| join_group(&out, &locals, members, &casts, false, &merged, fresh)).flatten());
        if let Some((edited, alloca)) = joined {
            *fresh += 1;
            out = edited;
            allocas.push(alloca);
        }
    }
    if allocas.is_empty() {
        return None;
    }
    // a lifetime of one variable is not a lifetime of the array
    let mut dead: HashSet<&str> = groups.values().filter(|members| members.len() > 1).flatten().map(|&m| locals[m].name).collect();
    for line in lines {
        if let Some((name, false, from)) = made_from(line) {
            if casts.contains(name) && from.iter().all(|source| dead.contains(source)) {
                dead.insert(name);
            }
        }
    }
    for line in out.iter_mut() {
        if lifetime(line) && names(line).any(|name| dead.contains(name)) {
            line.clear();
        }
    }
    // at the head of the first block, before every use
    let at = 1 + usize::from(out.get(1).is_some_and(|line| !line.starts_with(' ')));
    out.splice(at..at, allocas);
    Some(out)
}

#[path = "chosen_indices.rs"]
mod chosen_indices;

/// `ll` with the thread variables that a pointer choice names joined into arrays, or `None` when it has no such choice.
pub(crate) fn join_chosen_locals(ll: &str, indexed: bool) -> Option<String> {
    let lines: Vec<&str> = ll.lines().collect();
    let mut out = String::with_capacity(ll.len() + 256);
    let mut start = None;
    let mut changed = false;
    let mut fresh = 0;
    for (n, line) in lines.iter().enumerate() {
        if line.starts_with("define ") {
            start = Some(n);
        }
        match start {
            None => {
                out.push_str(line);
                out.push('\n');
            }
            Some(first) if *line == "}" => {
                let function = &lines[first..=n];
                let rewritten = if indexed {
                    chosen_indices::rewrite(function, ll)
                } else {
                    join_in_function(function, &mut fresh)
                };
                match rewritten {
                    Some(body) => {
                        changed = true;
                        body.iter().for_each(|line| {
                            out.push_str(line);
                            out.push('\n');
                        });
                    }
                    None => lines[first..=n].iter().for_each(|line| {
                        out.push_str(line);
                        out.push('\n');
                    }),
                }
                start = None;
            }
            Some(_) => {}
        }
    }
    changed.then_some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    const SWAP: &str = "\
@a = internal addrspace(3) global [4 x i32] undef, align 4
@b = internal addrspace(3) global [4 x i32] undef, align 4
define void @k(i32 %i) {
entry:
  %first = getelementptr inbounds [4 x i32], ptr addrspace(3) @b, i64 0, i64 1
  br label %loop
loop:
  %src = phi ptr addrspace(3) [ @a, %entry ], [ %dst, %loop ]
  %dst = phi ptr addrspace(3) [ @b, %entry ], [ %src, %loop ]
  %at = getelementptr inbounds [4 x i32], ptr addrspace(3) @b, i64 0, i32 %i
  br label %loop
}
";

    #[test]
    fn arrays_that_change_places_in_a_loop_become_one() {
        let out = merge_swapped_threadgroup_arrays(SWAP);
        let at = |offset| format!("getelementptr inbounds ([8 x i32], ptr addrspace(3) @metal2vulkan.tgmerge.0, i64 0, i64 {offset})");
        assert!(out.contains("@metal2vulkan.tgmerge.0 = internal unnamed_addr addrspace(3) global [8 x i32] undef, align 4"), "{out}");
        assert!(out.contains(&format!("[ {}, %entry ], [ %dst, %loop ]", at(0))), "{out}");
        assert!(out.contains(&format!("[ {}, %entry ], [ %src, %loop ]", at(4))), "{out}");
        assert!(out.contains("ptr addrspace(3) @metal2vulkan.tgmerge.0, i64 0, i64 5\n"), "{out}");
        assert!(out.contains("sext i32 %i to i64") && out.contains(", 4\n  %at = getelementptr inbounds [8 x i32]"), "{out}");
    }

    #[test]
    fn locals_that_a_choice_names_become_one_array_and_others_stay() {
        let ll = "\
define void @k(i1 %c) {
entry:
  %x = alloca i32, align 4
  %y = alloca i32, align 4
  %z = alloca i32, align 4
  %x.cast = bitcast ptr %x to ptr
  call void @llvm.lifetime.start.p0(i64 4, ptr nonnull %x.cast)
  %p = select i1 %c, ptr %y, ptr %x
  store i32 1, ptr %p, align 4
  ret void
}
";
        let out = join_chosen_locals(ll, false).expect("one choice");
        assert!(out.contains("%metal2vulkan.locmerge.0 = alloca [2 x i32], align 4"), "{out}");
        assert!(out.contains("%x = getelementptr inbounds [2 x i32], ptr %metal2vulkan.locmerge.0, i64 0, i64 0"), "{out}");
        assert!(out.contains("%y = getelementptr inbounds [2 x i32], ptr %metal2vulkan.locmerge.0, i64 0, i64 1"), "{out}");
        assert!(out.contains("%z = alloca i32") && !out.contains("@llvm.lifetime"), "{out}");
        assert!(join_chosen_locals(&ll.replace("ptr %y, ptr %x", "ptr null, ptr %x"), false).is_none());
    }

    #[test]
    fn an_array_and_a_value_of_its_element_type_lie_end_to_end() {
        let ll = "\
define void @k(i1 %c, i32 %i) {
  %x = alloca i32, align 4
  %a = alloca [4 x i32], align 4
  %a.cast = bitcast ptr %a to ptr
  call void @llvm.lifetime.start.p0(i64 16, ptr nonnull %a.cast)
  %at = getelementptr inbounds [4 x i32], ptr %a, i64 0, i32 %i
  %p = select i1 %c, ptr %at, ptr %x
  ret void
}
";
        let out = join_chosen_locals(ll, false).expect("one choice");
        assert!(out.contains("%a = getelementptr inbounds [5 x i32], ptr %metal2vulkan.locmerge.0, i64 0, i64 1"), "{out}");
        assert!(out.contains("sext i32 %i to i64") && out.contains("%at = getelementptr inbounds [5 x i32], ptr %metal2vulkan.locmerge.0, i64 0, i64 %metal2vulkan.tgmerge."), "{out}");
        // a copy of the whole array would reach over its neighbour
        let copied = ll.replace("  ret void", "  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 16, i1 false)\n  ret void");
        assert!(join_chosen_locals(&copied, false).is_none());
    }

    #[test]
    fn arrays_that_no_loop_joins_are_left_alone() {
        let ll = SWAP.replace("[ %dst, %loop ]", "[ %src, %loop ]").replace("[ %src, %loop ]\n  %at", "[ %dst, %loop ]\n  %at");
        assert!(matches!(merge_swapped_threadgroup_arrays(&ll), Cow::Borrowed(_)));
    }
}

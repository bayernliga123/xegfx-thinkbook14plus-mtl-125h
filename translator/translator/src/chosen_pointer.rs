//! For the device-address fallback: a choice between buffer pointers, written as the same choice between their
//! 64-bit addresses. `select`, `phi` and `icmp` then work on numbers, and every later step or access starts at an
//! `inttoptr`, whatever the pointers were. Accesses through addresses promise the alignment the module states.

mod slots;

use crate::fxhash::{HashMap, HashSet};

/// The pointers a choice is made between: into device and into constant buffers.
const SPACES: [&str; 2] = ["ptr addrspace(1)", "ptr addrspace(2)"];
/// Prefix of the names this rewrite adds.
const ADDRESS: &str = "%nvmtl.addr.";

/// A refused module can also need real addresses for a local slot or integer arithmetic.
pub(crate) fn chooses_between_buffer_pointers(ll: &str) -> bool {
    ll.lines().any(|line| {
        let line = line.trim_start();
        matches!(choice(line), Some((_, Choice::Select { .. } | Choice::Phi { .. })))
            || line.split_once(" = ptrtoint ").and_then(|(_, s)| buffer_pointer(s))
                .and_then(|(_, s)| value(s))
                .is_some_and(|(p, tail)| p.starts_with('%') && after(tail, "to i64").is_some())
    }) || slots::Types::new(ll).is_ok_and(|types| types.has_slots(ll))
        || (ll.contains("alloca [") && (ll.contains("icmp eq ptr %") || ll.contains("icmp ne ptr %")))
}

/// Splits a leading LLVM value (`%name`, `%"quoted name"`, `null`, `true`, ...) off `text`.
fn value(text: &str) -> Option<(&str, &str)> {
    let text = text.trim_start();
    let body = text.strip_prefix('%').or_else(|| text.strip_prefix('@')).unwrap_or(text);
    let prefix = text.len() - body.len();
    let len = if let Some(quoted) = body.strip_prefix('"') {
        quoted.find('"')? + 2
    } else {
        body.find(|c: char| !(c.is_ascii_alphanumeric() || "$._-".contains(c)))
            .unwrap_or(body.len())
    };
    (len > 0).then(|| text.split_at(prefix + len))
}

/// The text after `expected`, leading spaces skipped.
fn after<'a>(text: &'a str, expected: &str) -> Option<&'a str> {
    text.trim_start().strip_prefix(expected)
}

/// The buffer pointer type `text` starts with, and the text after it.
fn buffer_pointer(text: &str) -> Option<(&'static str, &str)> {
    SPACES.iter().find_map(|space| Some((*space, after(text, space)?)))
}

/// What the line does with buffer pointers that this rewrite replaces. `space` is their type.
enum Choice<'a> {
    Select { space: &'static str, cond: &'a str, arms: [&'a str; 2], rest: &'a str },
    Phi { space: &'static str, incoming: Vec<(&'a str, &'a str)>, rest: &'a str },
    Compare { space: &'static str, predicate: &'a str, arms: [&'a str; 2], rest: &'a str },
}

/// `%r = select|phi|icmp ...` on buffer pointers: the result name and the operands.
fn choice(line: &str) -> Option<(&str, Choice<'_>)> {
    let (result, text) = value(line)?;
    if !result.starts_with('%') {
        return None;
    }
    let text = after(text, "=")?.trim_start();
    if let Some(text) = text.strip_prefix("select i1 ") {
        let (cond, text) = value(text)?;
        let (space, text) = buffer_pointer(after(text, ",")?)?;
        let (on_true, text) = value(text)?;
        let (on_false, rest) = value(after(after(text, ",")?, space)?)?;
        return Some((result, Choice::Select { space, cond, arms: [on_true, on_false], rest }));
    }
    if let Some(text) = text.strip_prefix("phi ") {
        let (space, mut text) = buffer_pointer(text)?;
        let mut incoming = Vec::new();
        loop {
            let (from, tail) = value(after(text, "[")?)?;
            let (block, tail) = value(after(tail, ",")?)?;
            incoming.push((from, block));
            text = after(tail, "]")?;
            match after(text, ",") {
                Some(tail) if tail.trim_start().starts_with('[') => text = tail,
                _ => break,
            }
        }
        return Some((result, Choice::Phi { space, incoming, rest: text }));
    }
    let text = text.strip_prefix("icmp ")?;
    let (predicate, text) = value(text)?;
    let (space, text) = buffer_pointer(text)?;
    let (left, text) = value(text)?;
    let (right, rest) = value(after(text, ",")?)?;
    Some((result, Choice::Compare { space, predicate, arms: [left, right], rest }))
}

/// The bytes and lanes of a scalar or vector type written `i32` or `<4 x float>`, with the scalar's name.
fn scalar_type(ty: &str) -> Option<(&str, u64, Option<u32>)> {
    let (element, lanes) = match ty.strip_prefix('<').and_then(|ty| ty.strip_suffix('>')) {
        Some(vector) => {
            let (lanes, element) = vector.split_once(" x ")?;
            (element, Some(lanes.parse().ok()?))
        }
        None => (ty, None),
    };
    let bytes = match element {
        "i8" => 1,
        "i16" | "half" | "bfloat" => 2,
        "i32" | "float" => 4,
        "i64" => 8,
        _ => return None,
    };
    Some((element, bytes, lanes))
}

/// Splits a leading type off `text`: a word, `ptr addrspace(n)`, or a bracketed aggregate or vector.
fn type_word(text: &str) -> Option<(&str, &str)> {
    let text = text.trim_start();
    let end = if text.starts_with(['<', '{', '[']) {
        let (mut depth, mut quoted) = (0, false);
        text.find(|c: char| {
            quoted ^= c == '"';
            depth += match c {
                _ if quoted => 0,
                '<' | '{' | '[' => 1,
                '>' | '}' | ']' => -1,
                _ => 0,
            };
            depth == 0
        })? + 1
    } else if text.starts_with('%') {
        value(text)?.0.len()
    } else {
        let word = text.find([' ', ',']).unwrap_or(text.len());
        match text[word..].starts_with(" addrspace(") {
            true => word + text[word..].find(')')? + 1,
            false => word,
        }
    };
    Some(text.split_at(end))
}

/// A `load` or `store` through a buffer pointer with a stated alignment.
struct Access<'a> {
    /// The loaded value's name; a store has none.
    result: Option<&'a str>,
    /// The stored value; a load has none.
    stored: &'a str,
    volatile: &'static str,
    ty: &'a str,
    space: &'static str,
    pointer: &'a str,
    align: u64,
}

fn access(line: &str) -> Option<Access<'_>> {
    let text = crate::native::strip_comment(line).trim_start();
    let (result, text) = match text.starts_with('%') {
        true => {
            let (result, tail) = value(text)?;
            let tail = after(tail, "=")?.trim_start().strip_prefix("load ")?;
            (Some(result), tail)
        }
        false => (None, text.strip_prefix("store ")?),
    };
    let (volatile, text) = match text.strip_prefix("volatile ") {
        Some(text) => ("volatile ", text),
        None => ("", text),
    };
    let (ty, text) = type_word(text)?;
    let (stored, space, text) = SPACES.iter().find_map(|space| {
        let (stored, tail) = text.split_once(&format!(", {space} "))?;
        Some((stored, *space, tail))
    })?;
    let (pointer, text) = value(text)?;
    let align = after(text, ",")
        .and_then(|text| after(text, "align "))?
        .split(',')
        .next()?
        .trim()
        .parse()
        .ok()?;
    Some(Access { result, stored: stored.trim(), volatile, ty, space, pointer, align })
}

/// An access aligned below the size of the scalar it moves. An access through an address promises at least that size
/// (VUID-StandaloneSpirv-PhysicalStorageBuffer64-06314), which a packed struct does not give: it becomes accesses of
/// the aligned size, joined by shifts. `None`: the access stands as written.
fn split_underaligned(line: &str, next: &mut usize) -> Result<Option<Vec<String>>, String> {
    let Some(Access { result, stored, volatile, ty, space, pointer, align }) = access(line) else {
        return Ok(None);
    };
    let Some((element, size, lanes)) = scalar_type(ty) else {
        // an aggregate is moved in words, a pointer or a 64-bit member in one access of eight bytes
        let whole = if ["ptr", "i64", "double"].iter().any(|wide| ty.contains(wide)) { 8 } else { 4 };
        return match align < whole {
            true => Err(format!("chosen pointer: an access of `{ty}` aligned to {align} bytes")),
            false => Ok(None),
        };
    };
    if align >= size || !align.is_power_of_two() {
        return Ok(None);
    }
    let mut fresh = || {
        let name = format!("{ADDRESS}{next}");
        *next += 1;
        name
    };
    let mut out = Vec::new();
    let (whole, part) = (format!("i{}", size * 8), format!("i{}", align * 8));
    let mut vector = "undef".to_string();
    for lane in 0..lanes.unwrap_or(1) {
        // the scalar of this lane, as an integer
        let mut word = String::new();
        if result.is_none() {
            let mut scalar = stored.to_string();
            if lanes.is_some() {
                scalar = fresh();
                out.push(format!("  {scalar} = extractelement {ty} {stored}, i32 {lane}"));
            }
            word = scalar;
            if element != whole {
                let bits = fresh();
                out.push(format!("  {bits} = bitcast {element} {word} to {whole}"));
                word = bits;
            }
        }
        for piece in 0..size / align {
            let (at, offset) = (fresh(), u64::from(lane) * size + piece * align);
            out.push(format!("  {at} = getelementptr i8, {space} {pointer}, i64 {offset}"));
            let shift = piece * align * 8;
            if result.is_some() {
                let (loaded, wide) = (fresh(), fresh());
                out.push(format!("  {loaded} = load {volatile}{part}, {space} {at}, align {align}"));
                out.push(format!("  {wide} = zext {part} {loaded} to {whole}"));
                if piece == 0 {
                    word = wide;
                } else {
                    let (shifted, joined) = (fresh(), fresh());
                    out.push(format!("  {shifted} = shl {whole} {wide}, {shift}"));
                    out.push(format!("  {joined} = or {whole} {word}, {shifted}"));
                    word = joined;
                }
            } else {
                let mut bits = word.clone();
                if piece != 0 {
                    bits = fresh();
                    out.push(format!("  {bits} = lshr {whole} {word}, {shift}"));
                }
                let cut = fresh();
                out.push(format!("  {cut} = trunc {whole} {bits} to {part}"));
                out.push(format!("  store {volatile}{part} {cut}, {space} {at}, align {align}"));
            }
        }
        let Some(result) = result else { continue };
        if element != whole {
            let scalar = fresh();
            out.push(format!("  {scalar} = bitcast {whole} {word} to {element}"));
            word = scalar;
        }
        if lanes.is_some() {
            let joined = fresh();
            out.push(format!("  {joined} = insertelement {ty} {vector}, {element} {word}, i32 {lane}"));
            vector = joined;
        } else {
            out.push(format!("  {result} = bitcast {ty} {word} to {ty}"));
        }
    }
    if let (Some(result), Some(_)) = (result, lanes) {
        out.push(format!("  {result} = bitcast {ty} {vector} to {ty}"));
    }
    Ok(Some(out))
}

fn label(line: &str) -> Option<&str> {
    if line.starts_with(char::is_whitespace) || line.starts_with(';') {
        return None;
    }
    let end = match line.strip_prefix('"') {
        Some(quoted) => quoted.find('"')? + 2,
        None => line.find(':')?,
    };
    line[end..].starts_with(':').then(|| &line[..end])
}

fn is_terminator(line: &str) -> bool {
    let line = line.trim_start();
    ["br ", "switch ", "ret ", "indirectbr "]
        .iter()
        .any(|word| line.starts_with(word))
        || line == "unreachable"
}

/// The `i64` that stands for the pointer `name`: the address of an earlier choice, 0 for a null pointer, or a new
/// `ptrtoint` pushed to `casts`.
fn address(
    space: &str,
    name: &str,
    chosen: &HashMap<&str, String>,
    next: &mut usize,
    casts: &mut Vec<String>,
) -> Result<String, String> {
    if matches!(name, "null" | "zeroinitializer" | "undef" | "poison") {
        return Ok("0".into());
    }
    if let Some(address) = chosen.get(name) {
        return Ok(address.clone());
    }
    if !name.starts_with('%') {
        return Err(format!(
            "chosen pointer: the constant expression or global `{name}` has no device address"
        ));
    }
    let address = format!("{ADDRESS}{next}");
    *next += 1;
    casts.push(format!("  {address} = ptrtoint {space} {name} to i64"));
    Ok(address)
}

/// One function body (the lines between `define` and `}`).
fn rewrite_body(body: &[&str], next: &mut usize, out: &mut Vec<String>) -> Result<(), String> {
    // block of each line; the unnamed entry block is ""
    let mut blocks = Vec::with_capacity(body.len());
    let mut labels = HashSet::default();
    let mut current = "";
    for line in body {
        if let Some(name) = label(line) {
            current = name;
            labels.insert(name);
        }
        blocks.push(current);
    }
    let mut chosen = HashMap::default();
    for line in body {
        if let Some((result, Choice::Select { .. } | Choice::Phi { .. })) = choice(line.trim_start()) {
            chosen.insert(result, format!("{ADDRESS}{next}"));
            *next += 1;
        }
    }
    let mut lines: Vec<Vec<String>> = Vec::with_capacity(body.len());
    // casts a phi needs at the end of a predecessor, one per (block, pointer)
    let mut at_end = std::collections::BTreeMap::<&str, Vec<String>>::new();
    let mut at_end_names: HashMap<(&str, &str), String> = HashMap::default();
    // pointers to remake after the phis of their block
    let mut remade: Vec<String> = Vec::new();
    for line in body {
        let is_phi = line.contains(" = phi ");
        let mut new = Vec::new();
        if !is_phi && label(line).is_none() && !line.trim().is_empty() {
            new.append(&mut remade);
        }
        match choice(line.trim_start()) {
            Some((result, Choice::Select { space, cond, arms, rest })) => {
                let [on_true, on_false] = [
                    address(space, arms[0], &chosen, next, &mut new)?,
                    address(space, arms[1], &chosen, next, &mut new)?,
                ];
                let merged = &chosen[result];
                new.push(format!(
                    "  {merged} = select i1 {cond}, i64 {on_true}, i64 {on_false}{rest}"
                ));
                new.push(format!("  {result} = inttoptr i64 {merged} to {space}"));
            }
            Some((result, Choice::Phi { space, incoming, rest })) => {
                let mut pairs = Vec::with_capacity(incoming.len());
                for (from, block) in incoming {
                    let name = block.strip_prefix('%').unwrap_or(block);
                    let name = if labels.contains(name) { name } else { "" };
                    let merged = match at_end_names.get(&(name, from)) {
                        Some(known) => known.clone(),
                        None => {
                            let casts = at_end.entry(name).or_default();
                            let merged = address(space, from, &chosen, next, casts)?;
                            at_end_names.insert((name, from), merged.clone());
                            merged
                        }
                    };
                    pairs.push(format!("[ {merged}, {block} ]"));
                }
                let merged = &chosen[result];
                new.push(format!("  {merged} = phi i64 {}{rest}", pairs.join(", ")));
                remade.push(format!("  {result} = inttoptr i64 {merged} to {space}"));
            }
            Some((result, Choice::Compare { space, predicate, arms, rest })) => {
                let [left, right] = [
                    address(space, arms[0], &chosen, next, &mut new)?,
                    address(space, arms[1], &chosen, next, &mut new)?,
                ];
                new.push(format!("  {result} = icmp {predicate} i64 {left}, {right}{rest}"));
            }
            None => match split_underaligned(line, next)? {
                Some(split) => new.extend(split),
                None => new.push((*line).to_string()),
            },
        }
        lines.push(new);
    }
    let terminators: HashMap<&str, usize> = body
        .iter()
        .enumerate()
        .filter(|(_, line)| is_terminator(line))
        .map(|(index, _)| (blocks[index], index))
        .collect();
    for (block, casts) in at_end {
        let &index = terminators
            .get(block)
            .ok_or_else(|| format!("chosen pointer: block `{block}` of a phi has no terminator"))?;
        lines[index].splice(0..0, casts);
    }
    out.extend(lines.into_iter().flatten());
    Ok(())
}

/// Make buffer choices and local buffer-pointer storage operate on addresses.
pub(crate) fn choose_between_addresses(ll: &str) -> Result<String, String> {
    if ll.contains(ADDRESS) {
        return Err("chosen pointer: the module already uses the names of this rewrite".into());
    }
    let mut types = slots::Types::new(ll)?;
    let has_slots = types.has_slots(ll);
    if has_slots {
        types.check_layout(ll)?;
    }
    let lines: Vec<&str> = ll.lines().collect();
    let mut out = Vec::with_capacity(lines.len());
    let mut next = 0;
    let mut at = 0;
    while at < lines.len() {
        let line = lines[at];
        out.push(line.to_string());
        at += 1;
        if !line.trim_start().starts_with("define ") {
            continue;
        }
        if !crate::native::strip_comment(line).trim_end().ends_with('{') {
            return Err("chosen pointer: malformed or multiline function header".into());
        }
        let end = lines[at..]
            .iter()
            .position(|line| crate::native::strip_comment(line).trim() == "}")
            .map(|len| at + len)
            .ok_or("chosen pointer: unterminated function")?;
        let body = &lines[at..end];
        if has_slots {
            let lowered = slots::lower(body, &mut types, &mut next)?;
            let body: Vec<_> = lowered.iter().flat_map(|line| line.split('\n')).collect();
            let first = out.len();
            rewrite_body(&body, &mut next, &mut out)?;
            slots::check_address_sources(&out[first..])?;
        } else {
            rewrite_body(body, &mut next, &mut out)?;
        }
        at = end;
    }
    if !types.definitions.is_empty() {
        let first = out.iter().position(|l| l.trim_start().starts_with("define ")).unwrap_or(0);
        out.splice(first..first, types.definitions);
    }
    let mut text = out.join("\n");
    text.push('\n');
    Ok(text)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn body(lines: &str) -> String {
        choose_between_addresses(&format!("define void @f() {{\n{lines}\n}}")).unwrap()
    }

    #[test]
    fn a_pointer_member_needs_eight_byte_alignment() {
        let mut next = 0;
        for (ty, align, refused) in [
            ("ptr addrspace(1)", 4, true), ("ptr addrspace(1)", 8, false),
            ("{ i32, i64 }", 4, true), ("{ i32, i32 }", 4, false), ("{ i32, i32 }", 1, true),
        ] {
            let line = format!("  %v = load {ty}, ptr addrspace(1) %p, align {align}");
            assert_eq!(split_underaligned(&line, &mut next).is_err(), refused, "{line}");
        }
    }

    #[test]
    fn select_chooses_between_addresses() {
        let out = body("  %p = select i1 %c, ptr addrspace(1) %a, ptr addrspace(1) null, !dbg !1");
        assert!(out.contains("%nvmtl.addr.1 = ptrtoint ptr addrspace(1) %a to i64\n"));
        assert!(out.contains("%nvmtl.addr.0 = select i1 %c, i64 %nvmtl.addr.1, i64 0, !dbg !1\n"));
        assert!(out.contains("%p = inttoptr i64 %nvmtl.addr.0 to ptr addrspace(1)\n"));
    }

    #[test]
    fn phi_casts_end_the_predecessors_and_the_pointer_follows_the_phis() {
        let out = body(concat!(
            "  br i1 %c, label %\"a b\", label %loop\n",
            "\"a b\":\n",
            "  br label %loop\n",
            "loop:                ; preds = %0\n",
            "  %p = phi ptr addrspace(1) [ %x, %0 ], [ %y, %\"a b\" ], [ %q, %loop ]\n",
            "  %i = phi i32 [ 0, %0 ], [ 1, %\"a b\" ], [ %i, %loop ]\n",
            "  %q = getelementptr i8, ptr addrspace(1) %p, i64 4\n",
            "  br label %loop",
        ));
        let at = |needle: &str| out.find(needle).unwrap_or_else(|| panic!("{needle} in\n{out}"));
        assert!(at("ptrtoint ptr addrspace(1) %x") < at("br i1 %c"));
        assert!(at("ptrtoint ptr addrspace(1) %y") > at("\"a b\":"));
        assert!(at("%p = inttoptr") > at("%i = phi i32"));
        assert!(at("ptrtoint ptr addrspace(1) %q") > at("%q = getelementptr"));
        assert!(at("ptrtoint ptr addrspace(1) %q") < out.rfind("br label %loop").unwrap());
    }

    #[test]
    fn a_choice_of_a_choice_uses_its_address_and_compares_addresses() {
        let out = body(concat!(
            "  %p = select i1 %c, ptr addrspace(1) %a, ptr addrspace(1) %b\n",
            "  %q = select i1 %d, ptr addrspace(1) %p, ptr addrspace(1) %e\n",
            "  %r = icmp eq ptr addrspace(1) %q, %a",
        ));
        assert!(out.contains("%nvmtl.addr.1 = select i1 %d, i64 %nvmtl.addr.0, i64 "));
        assert!(out.contains("%r = icmp eq i64 %nvmtl.addr.1, %nvmtl.addr."));
    }

    #[test]
    fn constant_pointers_keep_their_space_and_underaligned_accesses_are_split() {
        let out = body(concat!(
            "  %p = select i1 %c, ptr addrspace(2) %a, ptr addrspace(2) %b\n",
            "  %v = load i16, ptr addrspace(2) %p, align 1",
        ));
        assert!(out.contains("%p = inttoptr i64 %nvmtl.addr.0 to ptr addrspace(2)\n"));
        assert_eq!(out.matches("load i8, ptr addrspace(2) ").count(), 2);
        assert!(out.contains("%v = bitcast i16 "));
        assert!(chooses_between_buffer_pointers("  %p = phi ptr addrspace(2) [ %a, %0 ], [ %b, %1 ]"));
        assert!(!chooses_between_buffer_pointers("  %p = select i1 %c, ptr addrspace(3) %a, ptr addrspace(3) %b"));
    }

    #[test]
    fn a_constant_expression_is_refused() {
        let ll = "define void @f() {\n  %p = select i1 %c, ptr addrspace(1) %a, ptr addrspace(1) getelementptr (i8, ptr addrspace(1) @g, i64 1)\n}";
        assert!(choose_between_addresses(ll).unwrap_err().contains("no device address"));
    }

    #[test]
    fn a_slot_preserves_null_volatile_alignment_and_space() {
        let out = body("  %s = alloca ptr addrspace(2), align 16
  store ptr addrspace(2) null, ptr %s, align 8
  store volatile ptr addrspace(2) %a, ptr %s, align 8
  %p = load volatile ptr addrspace(2), ptr %s, align 8, !dbg !9");
        assert!(out.contains("%s = alloca i64, align 16\n  store i64 0, ptr %s, align 8"));
        assert!(out.contains("%nvmtl.addr.0 = ptrtoint ptr addrspace(2) %a to i64\n  store volatile i64 %nvmtl.addr.0, ptr %s, align 8"));
        assert!(out.contains("%nvmtl.addr.1 = load volatile i64, ptr %s, align 8, !dbg !9\n  %p = inttoptr i64 %nvmtl.addr.1 to ptr addrspace(2)"));
    }

    #[test]
    fn only_local_uses_get_the_nested_address_types() {
        let ll = r#"%Box = type { i32, [3 x %"Inner type"] }
%"Inner type" = type <{ ptr addrspace(1), i16 }>
define void @f() {
  %x = alloca %Box, align 8
  %y = alloca %Box, align 8
  call void @llvm.lifetime.start.p0(i64 36, ptr %x)
  call void @llvm.memset.p0.i64(ptr %x, i8 0, i64 36, i1 false)
  %e = getelementptr inbounds %Box, ptr %x, i64 0, i32 1, i64 %k, i32 0
  store ptr addrspace(1) %v, ptr %e
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %y, ptr align 8 %x, i64 36, i1 false)
  %z = getelementptr %Box, ptr addrspace(1) %buf, i64 0, i32 1, i64 %k, i32 0
  %p = load ptr addrspace(1), ptr addrspace(1) %z, align 8
  call void @llvm.lifetime.end.p0(i64 36, ptr %x)
  ret void
}"#;
        let out = choose_between_addresses(ll).unwrap();
        assert!(out.starts_with(ll.split("define").next().unwrap()));
        assert!(out.contains("%nvmtl.addr.type.1 = type <{ i64, i16 }>"));
        assert!(out.contains("%nvmtl.addr.type.0 = type { i32, [3 x %nvmtl.addr.type.1] }"));
        assert_eq!(out.matches("alloca %nvmtl.addr.type.0, align 8").count(), 2);
        assert!(out.contains("getelementptr inbounds %nvmtl.addr.type.0, ptr %x, i64 0, i32 1, i64 %k, i32 0"));
        for line in ll.lines().filter(|s| s.contains("call void") || s.contains("ptr addrspace(1) %")) {
            if !line.contains("store ") {
                assert!(out.contains(line), "{line} in {out}");
            }
        }
    }

    fn refused(lines: &str, reason: &str) {
        let err = choose_between_addresses(&format!("define void @f() {{\n{lines}\n}}")).unwrap_err();
        assert!(err.contains(reason), "{err}");
    }

    #[test]
    fn slot_escapes_invalid_spaces_and_partial_copies_are_refused() {
        for ty in ["ptr", "ptr addrspace(0)", "ptr addrspace(3)"] {
            refused(&format!("  %s = alloca {{ ptr addrspace(1), [2 x {ty}] }}"), "no device address");
        }
        refused("  %s = alloca ptr addrspace(2)\n  store ptr addrspace(2) @table, ptr %s", "no device address");
        refused("  %s = alloca ptr addrspace(1)\n  store ptr %local, ptr %s", "invalid local slot");
        refused("  %s = alloca ptr addrspace(1)\n  store i32 9, ptr addrspace(1) %s", "address space");
        refused("  %s = alloca [2 x ptr addrspace(1)]
  %p = getelementptr [2 x ptr addrspace(1)], ptr %s, i64 0, i64 1
  call void @escape(ptr %p)", "not inlined");
        let copy = "  %x = alloca { i32, [2 x ptr addrspace(1)] }
  %y = alloca { i32, [2 x ptr addrspace(1)] }
  call void @llvm.memcpy.p0.p0.i64(ptr %y, ptr %x, i64 12, i1 false)";
        refused(copy, "partial pointer");
        assert!(body(&copy.replace("i64 12", "i64 16")).contains("i64 16, i1 false"));
        refused("  %s = alloca ptr addrspace(1)
  call void @llvm.memset.p0.i64(ptr %s, i8 1, i64 8, i1 false)", "slot");
    }

    #[test]
    fn zeroing_runs_over_members_but_not_into_half_a_pointer() {
        let zero = "  %x = alloca { ptr addrspace(1), i32, [3 x i32], [2 x ptr addrspace(1)], float }, align 8
  %z = getelementptr inbounds i8, ptr %x, i64 8
  call void @llvm.memset.p0.i64(ptr %z, i8 0, i64 LEN, i1 false)";
        for len in ["12", "16", "24", "32", "40"] {
            assert!(body(&zero.replace("LEN", len)).contains(&format!("i8 0, i64 {len}, i1 false")));
        }
        for len in ["20", "28"] {
            refused(&zero.replace("LEN", len), "partial pointer");
        }
        refused(&zero.replace("LEN", "48"), "exceeds");
        // The same start named by members, and one behind an index that is not known.
        let typed = zero.replace("inbounds i8, ptr %x, i64 8", "{ ptr addrspace(1), i32, [3 x i32], [2 x ptr addrspace(1)], float }, ptr %x, i64 0, i32 1");
        assert!(body(&typed.replace("LEN", "24")).contains("i8 0, i64 24, i1 false"));
        refused(&typed.replace("LEN", "28"), "partial pointer");
        refused(&typed.replace("i32 1\n", "i32 2, i64 %k\n").replace("LEN", "8"), "exceeds");
        // Every other fill byte would make a pointer of it.
        refused(&zero.replace("i8 0, i64 LEN", "i8 1, i64 24"), "slot");
    }

    #[test]
    fn a_number_at_the_start_of_a_record_is_read_through_the_record() {
        let out = body("  %x = alloca { { i32, float }, ptr addrspace(1) }, align 8
  store i32 %v, ptr %x, align 8
  %w = load volatile i32, ptr %x, align 8");
        assert!(out.contains("getelementptr { { i32, float }, i64 }, ptr %x, i64 0, i32 0, i32 0\n  store i32 %v, ptr %nvmtl.addr.0, align 8"));
        assert!(out.contains("%w = load volatile i32, ptr %nvmtl.addr.1, align 8"));
        // A float over an i32, or a number over a pointer, is no member of that type.
        refused("  %x = alloca { i32, ptr addrspace(1) }\n  %w = load float, ptr %x", "invalid local slot");
        refused("  %x = alloca { ptr addrspace(1), i32 }\n  %w = load i32, ptr %x", "invalid local slot");
    }

    #[test]
    fn the_retry_sees_slots_and_integer_addresses_without_a_buffer_select() {
        assert!(chooses_between_buffer_pointers("  %s = alloca ptr addrspace(2)"));
        assert!(chooses_between_buffer_pointers("%S = type { [2 x ptr addrspace(1)] }\n  %s = alloca %S"));
        assert!(chooses_between_buffer_pointers("  %bits = ptrtoint ptr addrspace(1) %p to i64"));
        assert!(!chooses_between_buffer_pointers("  %bits = ptrtoint ptr %p to i64"));
        assert!(!chooses_between_buffer_pointers("%S = type { ptr addrspace(1) }\n  %s = alloca [4 x i64]"));
    }

    #[test]
    fn byte_paths_respect_padding_and_half_stores_must_define_both_words() {
        let out = body("  %s = alloca { i32, [2 x ptr addrspace(1)] }, align 8
  %p = getelementptr i8, ptr %s, i64 16
  store ptr addrspace(1) %a, ptr %p");
        assert!(out.contains("getelementptr { i32, [2 x i64] }, ptr %s, i64 0, i32 1, i64 1"));
        refused("  %s = alloca { i32, ptr addrspace(1) }\n  %p = getelementptr i8, ptr %s, i64 5", "padding");
        let stores = "  %s = alloca ptr addrspace(1), align 8
  store i32 %lo, ptr %s, align 8
  %hi = getelementptr i8, ptr %s, i64 4
  store i32 %upper, ptr %hi, align 4";
        let out = body(stores);
        assert!(out.contains("shl i64 %nvmtl.addr.1, 32"));
        assert!(out.contains("or i64 %nvmtl.addr.0, %nvmtl.addr.1.hi"));
        assert_eq!(out.matches("store i64 ").count(), 1);
        refused(&stores.replace("  %hi =", "  %x = load ptr addrspace(1), ptr %s\n  %hi ="), "partial pointer");
    }

    #[test]
    fn selected_slot_accesses_execute_in_one_arm_and_fix_successor_phis() {
        let out = body("entry:
  %a = alloca ptr addrspace(1)
  %b = alloca ptr addrspace(1)
  %s = select i1 %c, ptr %a, ptr %b
  store ptr addrspace(1) %v, ptr %s
  %p = load ptr addrspace(1), ptr %s
  br label %exit
exit:
  %i = phi i32 [ 3, %entry ]
  ret void");
        assert!(!out.contains("ptr %s"));
        assert_eq!(out.matches("br i1 %s,").count(), 2);
        assert!(out.contains("%i = phi i32 [ 3, %nvmtl.addr.1.end ]"));
        assert!(out.contains(" = phi i64 "));
        assert!(out.contains("%p = inttoptr i64 "));
        assert!(out.contains("ptr %a\n  br label %nvmtl.addr.0.end"));
        assert!(out.contains("ptr %b\n  br label %nvmtl.addr.0.end"));
    }

    #[test]
    fn local_aggregate_construction_uses_addresses_but_must_not_escape() {
        let init = "  %s = alloca { i32, ptr addrspace(1) }, align 8
  %x = insertvalue { i32, ptr addrspace(1) } zeroinitializer, ptr addrspace(1) %p, 1
  %y = insertvalue { i32, ptr addrspace(1) } %x, i32 %n, 0
  store { i32, ptr addrspace(1) } %y, ptr %s, align 8";
        let out = body(init);
        assert!(out.contains("ptrtoint ptr addrspace(1) %p to i64"));
        assert!(out.contains("insertvalue { i32, i64 } zeroinitializer, i64 %nvmtl.addr.0, 1"));
        assert!(out.contains("insertvalue { i32, i64 } %x, i32 %n, 0"));
        assert!(out.contains("store { i32, i64 } %y, ptr %s, align 8"));
        refused(&format!("{init}\n  store {{ i32, ptr addrspace(1) }} %y, ptr addrspace(1) %o"), "escapes");
    }

    #[test]
    fn opaque_array_addresses_cover_slot_zero_and_an_element_index() {
        let out = body("  %a = alloca ptr addrspace(1), i64 3, align 16
  store ptr addrspace(1) %src, ptr %a, align 8
  %e = getelementptr ptr addrspace(1), ptr %a, i64 %index
  %v = load ptr addrspace(1), ptr %e, align 8");
        assert!(out.contains("%a = alloca [3 x i64], align 16"));
        assert!(out.contains("getelementptr [3 x i64], ptr %a, i64 0, i64 0"));
        assert!(out.contains("%e = getelementptr [3 x i64], ptr %a, i64 0, i64 %index"));
        assert!(out.contains("load i64, ptr %e, align 8"));
        refused("  %a = alloca ptr addrspace(1), i64 %n", "variable");
    }

    #[test]
    fn the_stated_alignment_is_found_after_comments_and_quoted_names() {
        let read = access("  %x = load i32, ptr addrspace(1) %p, align 1 ; note, align 4").unwrap();
        assert_eq!((read.ty, read.align), ("i32", 1));
        let write = access(r#"  store { %"a<b", i32 } %v, ptr addrspace(1) %p, align 1"#).unwrap();
        assert_eq!((write.ty, write.stored, write.align), (r#"{ %"a<b", i32 }"#, "%v", 1));
    }

    #[test]
    fn only_an_address_of_the_table_is_refused() {
        let init = "  %s = alloca ptr addrspace(2)
  %g = getelementptr [4 x i32], ptr addrspace(2) @table, i64 0, i64 1
  %e = getelementptr i32, ptr addrspace(2) %g, i64 1
  %v = load i32, ptr addrspace(2) %e";
        refused(&format!("{init}\n  store ptr addrspace(2) %e, ptr %s"), "@table has no device address");
        let out = body(&format!("{init}\n  store ptr addrspace(2) %a, ptr %s"));
        assert!(out.contains("ptrtoint ptr addrspace(2) %a to i64"));
        refused("  %s = alloca ptr addrspace(1)
  %p = addrspacecast ptr addrspace(3) %x to ptr addrspace(1)
  store ptr addrspace(1) %p, ptr %s", "no device address");
    }
}

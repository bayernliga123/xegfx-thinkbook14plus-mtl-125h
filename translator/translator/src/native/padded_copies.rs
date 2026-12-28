//! Second attempt for a refused module that copies whole records, two ways the compiler writes them.
//!
//! An integer load whose only use is the store right after it is a byte copy: written as `llvm.memcpy`,
//! the copy paths move the record member by member. A constant table of padded records has an unnamed type
//! without the tail padding, so an address into it through the record type does not fit; the table gets the
//! record type and zero padding.

fn words(line: &str) -> impl Iterator<Item = &str> {
    line.split(|c: char| !(c.is_ascii_alphanumeric() || "%._@$".contains(c)))
}

/// `%v = load iN, ptr S %p, align A` as (value, N, S as written, p, A).
fn integer_load(line: &str) -> Option<(&str, u64, &str, &str, &str)> {
    let (value, rest) = line.trim_start().split_once(" = load i")?;
    let (bits, rest) = rest.split_once(", ")?;
    let mut fields = rest.split(", ");
    let (space, pointer) = fields.next()?.rsplit_once(' ')?;
    let align = fields.next()?.strip_prefix("align ")?;
    Some((value, bits.parse().ok()?, space, pointer, align))
}

fn space_number(space: &str) -> &str {
    space.strip_prefix("ptr addrspace(").and_then(|s| s.strip_suffix(')')).unwrap_or("0")
}

fn integer_copies(ll: &str) -> Option<String> {
    let lines: Vec<&str> = ll.lines().collect();
    let mut out = Vec::with_capacity(lines.len());
    let mut declarations = std::collections::BTreeSet::new();
    let mut start = 0;
    let mut at = 0;
    while at < lines.len() {
        let line = lines[at];
        if line.starts_with("define ") {
            start = at;
        }
        let copy = integer_load(line).and_then(|(value, bits, src_space, src, src_align)| {
            // Only the widths a record is packed into; a plain int or short copy stays as it is.
            if bits != 64 && bits != 128 {
                return None;
            }
            let store = format!("store i{bits} {value}, ");
            let rest = lines.get(at + 1)?.trim_start().strip_prefix(&store)?;
            let mut fields = rest.split(", ");
            let (dst_space, dst) = fields.next()?.rsplit_once(' ')?;
            let dst_align = fields.next()?.strip_prefix("align ")?;
            let uses = lines[start..]
                .iter()
                .take_while(|line| **line != "}")
                .flat_map(|line| words(line))
                .filter(|word| *word == value)
                .count();
            if uses != 2 {
                return None;
            }
            let (to, from) = (space_number(dst_space), space_number(src_space));
            let name = format!("@llvm.memcpy.p{to}.p{from}.i64");
            declarations.insert((name.clone(), dst_space.to_string(), src_space.to_string()));
            Some(format!(
                "  call void {name}({dst_space} align {dst_align} {dst}, {src_space} align {src_align} {src}, i64 {}, i1 false)",
                bits / 8
            ))
        });
        match copy {
            Some(copy) => {
                out.push(copy);
                at += 2;
            }
            None => {
                out.push(line.to_string());
                at += 1;
            }
        }
    }
    if declarations.is_empty() {
        return None;
    }
    for (name, dst, src) in declarations {
        if !ll.contains(&format!("declare void {name}(")) {
            out.push(format!("declare void {name}({dst}, {src}, i64, i1)"));
        }
    }
    Some(out.join("\n") + "\n")
}

#[derive(Clone, PartialEq)]
enum Ty<'a> {
    /// A scalar, a vector or a record name, as written.
    Plain(&'a str),
    Array(u64, Box<Ty<'a>>),
    Record(Vec<Ty<'a>>, bool),
}

/// The index just past the bracket that closes the one `text` starts with, skipping quoted text.
fn closing(text: &str) -> Option<usize> {
    let (mut depth, mut quoted) = (0usize, false);
    for (at, byte) in text.bytes().enumerate() {
        match byte {
            b'"' => quoted = !quoted,
            b'{' | b'[' | b'<' | b'(' if !quoted => depth += 1,
            b'}' | b']' | b'>' | b')' if !quoted => {
                depth = depth.checked_sub(1)?;
                if depth == 0 {
                    return Some(at + 1);
                }
            }
            _ => {}
        }
    }
    None
}

/// The items between the commas of a list, commas inside brackets and quotes left alone.
fn items(text: &str) -> Vec<&str> {
    let (mut depth, mut quoted, mut from) = (0i32, false, 0);
    let mut out = Vec::new();
    for (at, byte) in text.bytes().enumerate() {
        match byte {
            b'"' => quoted = !quoted,
            b'{' | b'[' | b'<' | b'(' if !quoted => depth += 1,
            b'}' | b']' | b'>' | b')' if !quoted => depth -= 1,
            b',' if !quoted && depth == 0 => {
                out.push(text[from..at].trim());
                from = at + 1;
            }
            _ => {}
        }
    }
    if !text[from..].trim().is_empty() {
        out.push(text[from..].trim());
    }
    out
}

fn parse_fields(body: &str) -> Option<Vec<Ty<'_>>> {
    items(body).into_iter().map(|item| parse_type(item).filter(|(_, rest)| rest.is_empty()).map(|(ty, _)| ty)).collect()
}

/// The type at the start of `text`, and what follows it.
fn parse_type(text: &str) -> Option<(Ty<'_>, &str)> {
    let text = text.trim_start();
    if text.starts_with("<{") {
        let end = closing(text)?;
        return Some((Ty::Record(parse_fields(&text[2..end.checked_sub(2)?])?, true), &text[end..]));
    }
    if text.starts_with('{') {
        let end = closing(text)?;
        return Some((Ty::Record(parse_fields(&text[1..end - 1])?, false), &text[end..]));
    }
    if text.starts_with('[') {
        let end = closing(text)?;
        let (count, element) = text[1..end - 1].split_once(" x ")?;
        let (element, rest) = parse_type(element)?;
        return (rest.is_empty()).then_some((Ty::Array(count.trim().parse().ok()?, Box::new(element)), &text[end..]));
    }
    let end = if text.starts_with('<') {
        closing(text)?
    } else if let Some(quoted) = text.strip_prefix("%\"") {
        quoted.find('"')? + 3
    } else {
        text.find(' ').unwrap_or(text.len())
    };
    Some((Ty::Plain(&text[..end]), &text[end..]))
}

fn render(ty: &Ty<'_>) -> String {
    let list = |fields: &[Ty<'_>]| fields.iter().map(render).collect::<Vec<_>>().join(", ");
    match ty {
        Ty::Plain(name) => name.to_string(),
        Ty::Array(count, element) => format!("[{count} x {}]", render(element)),
        Ty::Record(fields, false) => format!("{{ {} }}", list(fields)),
        Ty::Record(fields, true) => format!("<{{ {} }}>", list(fields)),
    }
}

type Records<'a> = std::collections::HashMap<&'a str, Ty<'a>>;

/// `value` of type `from` written as type `to`, which may have `[K x i8]` padding members that `from` lacks.
/// `None` when the two types differ in anything else.
fn retype(value: &str, from: &Ty<'_>, to: &Ty<'_>, records: &Records<'_>, depth: usize) -> Option<String> {
    if from == to {
        return Some(value.to_string());
    }
    if depth > 32 {
        return None;
    }
    let shape = match to {
        Ty::Plain(name) => records.get(name)?,
        other => other,
    };
    let whole = matches!(value, "zeroinitializer" | "undef" | "poison");
    let element = |item: &str, to: &Ty<'_>, from: Option<&Ty<'_>>| -> Option<String> {
        let (written, rest) = parse_type(item)?;
        if from.is_some_and(|from| *from != written) {
            return None;
        }
        Some(format!("{} {}", render(to), retype(rest.trim(), &written, to, records, depth + 1)?))
    };
    match (from, shape) {
        (Ty::Array(n, from), Ty::Array(m, to)) if n == m => {
            // An empty walk of a zero table still has to prove the element types agree.
            if whole {
                retype("zeroinitializer", from, to, records, depth + 1)?;
                return Some(value.to_string());
            }
            let values = items(value.strip_prefix('[')?.strip_suffix(']')?);
            if values.len() as u64 != *n {
                return None;
            }
            let values: Option<Vec<_>> = values.into_iter().map(|item| element(item, to, Some(from))).collect();
            Some(format!("[{}]", values?.join(", ")))
        }
        (Ty::Record(from, packed), Ty::Record(to, to_packed)) if packed == to_packed => {
            let values = if whole {
                None
            } else {
                let (open, close) = if *packed { ("<{", "}>") } else { ("{", "}") };
                Some(items(value.strip_prefix(open)?.strip_suffix(close)?))
            };
            if values.as_ref().is_some_and(|values| values.len() != from.len()) {
                return None;
            }
            let mut next = 0;
            let mut out = Vec::new();
            for (index, field) in to.iter().enumerate() {
                let padding = matches!(field, Ty::Array(_, element) if **element == Ty::Plain("i8"));
                // Padding stands where `from` has run out, or has something else here.
                let own = from.get(next).filter(|own| {
                    !padding || (**own == *field && from.len() - next >= to.len() - index)
                });
                match own {
                    Some(own) => {
                        match &values {
                            Some(values) => out.push(element(values[next], field, Some(own))?),
                            None => {
                                retype("zeroinitializer", own, field, records, depth + 1)?;
                            }
                        }
                        next += 1;
                    }
                    None if padding => out.push(format!("{} zeroinitializer", render(field))),
                    None => return None,
                }
            }
            if next != from.len() {
                return None;
            }
            Some(match &values {
                None => value.to_string(),
                Some(_) if *packed => format!("<{{ {} }}>", out.join(", ")),
                Some(_) => format!("{{ {} }}", out.join(", ")),
            })
        }
        _ => None,
    }
}

/// One constant table line with the type that addresses read it through.
fn pad_global(line: &str, wanted: &str, records: &Records<'_>) -> Option<String> {
    let at = line.find(" constant ")? + " constant ".len();
    let (from, rest) = parse_type(&line[at..])?;
    let rest = rest.trim_start();
    let end = if rest.starts_with(['{', '[', '<']) { closing(rest)? } else { rest.find(',').unwrap_or(rest.len()) };
    let (to, extra) = parse_type(wanted)?;
    if !extra.is_empty() || from == to {
        return None;
    }
    let value = retype(&rest[..end], &from, &to, records, 0)?;
    Some(format!("{}{} {value}{}", &line[..at], render(&to), &rest[end..]))
}

fn padded_tables(ll: &str) -> Option<String> {
    let records: Records<'_> = ll
        .lines()
        .filter_map(|line| {
            let (name, body) = line.split_once(" = type ")?;
            let (ty, rest) = parse_type(body)?;
            (name.starts_with('%') && rest.is_empty()).then_some((name, ty))
        })
        .collect();
    let mut changed = false;
    let lines: Vec<String> = ll
        .lines()
        .map(|line| {
            let Some((global, _)) = line.split_once(" = ").filter(|(name, _)| name.starts_with('@')) else {
                return line.to_string();
            };
            // Only a table that some address reads through a record type: that is refused as it stands.
            let marker = format!(", ptr addrspace(2) {global},");
            let source_type = |at: usize| {
                let before = &ll[..at];
                let before = &before[before.rfind('\n').map_or(0, |n| n + 1)..];
                let (_, ty) = before.split_once("getelementptr ")?;
                Some(ty.strip_prefix("inbounds ").unwrap_or(ty))
            };
            let mut wanted: Vec<&str> = ll.match_indices(&marker).filter_map(|(at, _)| source_type(at)).collect();
            // A table that is only chosen or passed on: the record arrays that any constant address is stepped by.
            if wanted.is_empty() {
                wanted = ll
                    .match_indices(", ptr addrspace(2) %")
                    .filter_map(|(at, _)| source_type(at).filter(|ty| ty.starts_with('[')))
                    .collect();
            }
            for wanted in wanted {
                if let Some(padded) = pad_global(line, wanted, &records) {
                    changed = true;
                    return padded;
                }
            }
            line.to_string()
        })
        .collect();
    changed.then(|| lines.join("\n") + "\n")
}

/// The module with both rewrites, or `None` when neither applies.
pub(crate) fn padded_copies(ll: &str) -> Option<String> {
    let tables = padded_tables(ll);
    integer_copies(tables.as_deref().unwrap_or(ll)).or(tables)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn integer_record_copy_becomes_memcpy() {
        let ll = "define void @k(ptr addrspace(1) %s, ptr %x) {\n  %v = load i64, ptr addrspace(1) %s, align 2, !tbaa !1\n  store i64 %v, ptr %x, align 8\n  ret void\n}\n";
        let out = padded_copies(ll).unwrap();
        assert!(out.contains("call void @llvm.memcpy.p0.p1.i64(ptr align 8 %x, ptr addrspace(1) align 2 %s, i64 8, i1 false)"), "{out}");
        assert!(out.contains("declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)"), "{out}");
        let used_again = ll.replace("ret void", "%w = add i64 %v, 1\n  ret void");
        assert!(padded_copies(&used_again).is_none());
    }

    #[test]
    fn constant_table_gets_the_record_type() {
        let ll = "%struct.F = type { [2 x i32], i16, [14 x i8] }\n@T = internal addrspace(2) constant [2 x { [2 x i32], i16 }] [{ [2 x i32], i16 } { [2 x i32] [i32 1, i32 2], i16 9 }, { [2 x i32], i16 } zeroinitializer], align 16\n  %p = getelementptr inbounds [2 x %struct.F], ptr addrspace(2) @T, i64 0, i64 %i\n";
        let out = padded_copies(ll).unwrap();
        assert!(out.contains("constant [2 x %struct.F] [%struct.F { [2 x i32] [i32 1, i32 2], i16 9, [14 x i8] zeroinitializer }, %struct.F zeroinitializer], align 16"), "{out}");
        assert!(padded_copies(&ll.replace("x %struct.F], ptr", "x i8], ptr")).is_none());
    }

    #[test]
    fn a_chosen_table_gets_the_record_array_type() {
        let ll = "%struct.F = type { i16, [6 x i8] }\n@T = internal addrspace(2) constant [2 x { i16 }] [{ i16 } { i16 9 }, { i16 } zeroinitializer], align 8\n@U = internal addrspace(2) constant [2 x { i16 }] zeroinitializer, align 8\n  %t = select i1 %c, ptr addrspace(2) @T, ptr addrspace(2) @U\n  %p = getelementptr inbounds [2 x %struct.F], ptr addrspace(2) %t, i64 0, i64 %i\n";
        let out = padded_copies(ll).unwrap();
        assert_eq!(out.matches("constant [2 x %struct.F] ").count(), 2, "{out}");
    }

    #[test]
    fn nested_and_packed_tables_get_their_padding_at_every_level() {
        let ll = "%struct.T = type { [2 x %struct.M], i32, [4 x i8] }\n%struct.M = type { %struct.L, i8, [3 x i8] }\n%struct.L = type <{ i8, [2 x i8] }>\n@T = internal addrspace(2) constant [2 x { [2 x { <{ i8 }>, i8 }], i32 }] [{ [2 x { <{ i8 }>, i8 }], i32 } { [2 x { <{ i8 }>, i8 }] [{ <{ i8 }>, i8 } { <{ i8 }> <{ i8 1 }>, i8 2 }, { <{ i8 }>, i8 } zeroinitializer], i32 7 }, { [2 x { <{ i8 }>, i8 }], i32 } undef], align 4\n  %p = getelementptr inbounds [2 x %struct.T], ptr addrspace(2) @T, i64 0, i64 %i\n";
        let out = padded_copies(ll).unwrap();
        let wanted = "constant [2 x %struct.T] [%struct.T { [2 x %struct.M] [%struct.M { %struct.L <{ i8 1, [2 x i8] zeroinitializer }>, i8 2, [3 x i8] zeroinitializer }, %struct.M zeroinitializer], i32 7, [4 x i8] zeroinitializer }, %struct.T undef], align 4";
        assert!(out.contains(wanted), "{out}");
        assert!(padded_copies(&ll.replace("%struct.L = type <{ i8, [2 x i8] }>", "%struct.L = type <{ i16, [2 x i8] }>")).is_none());
    }
}

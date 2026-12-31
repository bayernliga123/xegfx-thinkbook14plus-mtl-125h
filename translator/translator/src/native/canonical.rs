//! LLVM prints one text for a module but reads many: a name in quotes that needs none, a comment behind an instruction, a step
//! of `i2 3` for `i2 -1`; and a type may have the name of a value (`%0`), which only its place tells apart. The passes on
//! the text compare words, so every module is brought to one form before they see it.

use super::lex::{next_name, split_top_level, strip_comment};
use crate::fxhash::{HashMap, HashSet};
use std::borrow::Cow;

/// The module with plain names for all values and blocks, none of them the name of a type, without comments behind
/// instructions and with signed steps. Quotes stay only around types and functions whose names need them.
pub(crate) fn canonical(ll: &str) -> Cow<'_, str> {
    if let Some(ll) = super::kernel_control_points::rewrite(ll) {
        return spelling(&ll).into_owned().into();
    }
    spelling(ll)
}

fn spelling(ll: &str) -> Cow<'_, str> {
    let names = Names::new(ll);
    let mut out = String::new();
    let mut kept = 0;
    let mut at = 0;
    for line in ll.split_inclusive('\n') {
        if let Cow::Owned(new) = names.line(line) {
            out.push_str(&ll[kept..at]);
            out.push_str(&new);
            kept = at + line.len();
        }
        at += line.len();
    }
    if kept == 0 {
        return ll.into();
    }
    out.push_str(&ll[kept..]);
    out.into()
}

struct Names<'a> {
    ll: &'a str,
    quotes: bool,
    types: HashSet<Cow<'a, str>>,
    /// New names of the types that share theirs with a value.
    shared: HashMap<Cow<'a, str>, String>,
}

impl<'a> Names<'a> {
    fn new(ll: &'a str) -> Self {
        let first = |line: &'a str| next_name(line, 0).map(|(start, end)| spelled(&line[start..end]));
        let types: HashSet<_> = ll.lines().filter(|line| line.starts_with('%') && line.contains(" = type ")).filter_map(first).collect();
        let quotes = ["%\"", "@\"", "\n\""].iter().any(|quote| ll.contains(quote));
        let mut names = Names { ll, quotes, types, shared: HashMap::default() };
        if names.types.is_empty() {
            return names;
        }
        for line in ll.lines() {
            if line.starts_with([' ', '\t']) {
                let code = line.trim_start();
                if let Some((start, end)) = next_name(code, 0).filter(|_| code.starts_with('%')) {
                    names.share(spelled(&code[start..end]));
                }
            } else if let Some(label) = label(line) {
                names.share(spelled(&format!("%{label}")).into_owned().into());
            } else if line.starts_with("define ") {
                let params = line.find('@').and_then(|at| next_name(line, at)).and_then(|(_, end)| {
                    super::lex::matching_paren(line, end).map(|close| &line[end + 1..close])
                });
                for param in params.map_or(Vec::new(), |params| split_top_level(params, ',')) {
                    let param = param.trim();
                    let mut last = None;
                    while let Some(name) = next_name(param, last.map_or(0, |(_, end)| end)) {
                        last = Some(name);
                    }
                    if let Some((start, end)) = last.filter(|&(start, end)| start > 0 && end == param.len()) {
                        names.share(spelled(&param[start..end]));
                    }
                }
            }
        }
        names
    }

    fn share(&mut self, name: Cow<'a, str>) {
        if self.types.contains(&name) && !self.shared.contains_key(&name) {
            // values never keep a name in quotes
            let new = if name[1..].starts_with('"') { name.to_string() } else { self.unused(format!("%type.{}", &name[1..])) };
            self.shared.insert(name, new);
        }
    }

    fn unused(&self, mut name: String) -> String {
        while self.ll.contains(&name) {
            name.push('.');
        }
        name
    }

    fn line(&self, line: &'a str) -> Cow<'a, str> {
        let body = line.starts_with([' ', '\t', 'd']);
        let mut line = Cow::Borrowed(line);
        if body && line.contains(';') && !line.trim_start().starts_with(';') && super::inline::block_label_id(&line).is_none() {
            let code = strip_comment(&line);
            if code.len() < line.len() {
                line = format!("{}\n", code.trim_end()).into();
            }
        }
        if !self.shared.is_empty() || self.quotes && line.contains('"') {
            if let Some(new) = self.renamed(&line) {
                line = new.into();
            }
        }
        if body && line.contains("getelementptr") {
            if let Some(new) = signed_steps(&line) {
                line = new.into();
            }
        }
        line
    }

    fn renamed(&self, line: &str) -> Option<String> {
        let mut out = String::new();
        let mut kept = 0;
        // a block in quotes stands without its sigil
        if let Some(label) = label(line).filter(|label| label.starts_with('"')) {
            out.push_str(&self.value(&format!("%{label}"))[1..]);
            kept = label.len();
        }
        let mut from = kept;
        while let Some((start, end)) = next_name(line, from) {
            from = end;
            let old = &line[start..end];
            let name = spelled(old);
            let new = match self.shared.get(&name) {
                Some(new) if stands_for_a_type(line, start, end) => new.into(),
                None if old.starts_with('@') || self.types.contains(&name) => name,
                _ => self.value(old),
            };
            if new != old {
                out.push_str(&line[kept..start]);
                out.push_str(&new);
                kept = end;
            }
        }
        out.push_str(&line[kept..]);
        (kept > 0).then_some(out)
    }

    /// The name of a value or a block without quotes.
    fn value<'b>(&self, name: &'b str) -> Cow<'b, str> {
        match spelled(name) {
            name if name[1..].starts_with('"') => self.unused(format!("%{}", plain(&name[1..]))).into(),
            name => name,
        }
    }
}

fn label(line: &str) -> Option<&str> {
    match line.strip_prefix('"') {
        Some(rest) => Some(&line[..rest.split_once("\":")?.0.len() + 2]),
        None if line.starts_with(['!', '%', '@']) => None,
        None => super::inline::block_label_id(line),
    }
}

/// The name without quotes that it does not need: `%"a"` and `%a` are one name, `%"1"` and `%1` are two.
fn spelled(name: &str) -> Cow<'_, str> {
    let Some(text) = name[1..].strip_prefix('"').and_then(|text| text.strip_suffix('"')) else { return name.into() };
    let text = unescaped(text);
    let bare = !text.is_empty() && !text[0].is_ascii_digit() && text.iter().all(|&b| b.is_ascii_alphanumeric() || b"._-".contains(&b));
    match bare {
        true => format!("{}{}", &name[..1], String::from_utf8_lossy(&text)).into(),
        false => name.into(),
    }
}

fn unescaped(text: &str) -> Vec<u8> {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        let code = (bytes[i] == b'\\').then(|| text.get(i + 1..i + 3).and_then(|hex| u8::from_str_radix(hex, 16).ok())).flatten();
        out.push(code.unwrap_or(bytes[i]));
        i += if code.is_some() { 3 } else { 1 };
    }
    out
}

/// A name in quotes as one that needs none.
fn plain(quoted: &str) -> String {
    let mut out = String::new();
    for (i, b) in unescaped(quoted.trim_matches('"')).into_iter().enumerate() {
        if b.is_ascii_alphanumeric() && (i > 0 || !b.is_ascii_digit()) || b"._-".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!(".x{b:x}."));
        }
    }
    out
}

/// Whether the name at `start..end` is read as a type: a value or a constant follows it, or its place takes a type alone.
fn stands_for_a_type(line: &str, start: usize, end: usize) -> bool {
    let (before, after) = (line[..start].trim_end(), line[end..].trim_start());
    let word = before.rsplit(|c: char| !c.is_ascii_alphanumeric()).next().unwrap_or("");
    if after.starts_with('=') {
        return before.is_empty() && start == 0;
    }
    if word == "label" {
        return false;
    }
    if !(after.is_empty() || after.starts_with([',', ')', ']', '}', '>'])) {
        let next = after.split(|c: char| !c.is_ascii_alphanumeric() && c != '_').next().unwrap_or("");
        return !matches!(next, "to" | "syncscope" | "unordered" | "monotonic" | "acquire" | "release" | "acq_rel" | "seq_cst");
    }
    match before.as_bytes().last() {
        None | Some(b'[') => false,
        Some(b'(' | b'{' | b'<') => true,
        Some(b',') => {
            // the members of a record or the parameters of a function type
            let mut depth = 0;
            let open = before.bytes().rev().find(|b| {
                depth += i32::from(b"([{<".contains(b)) - i32::from(b")]}>".contains(b));
                depth > 0
            });
            matches!(open, Some(b'(' | b'{'))
        }
        _ => matches!(word, "getelementptr" | "inbounds" | "nuw" | "nusw" | "alloca" | "load" | "atomic" | "volatile" | "to" | "x"
            | "global" | "constant"),
    }
}

/// The steps of an address with their signs: the largest numbers of a type are its negative ones.
fn signed_steps(line: &str) -> Option<String> {
    let bytes = line.as_bytes();
    let digits = |from: usize| from + bytes[from..].iter().take_while(|b| b.is_ascii_digit()).count();
    let mut out = String::new();
    let mut kept = 0;
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'"' {
            i += bytes[i + 1..].iter().position(|&b| b == b'"')? + 2;
            continue;
        }
        let end = digits(i + 1);
        i += 1;
        if bytes[i - 1] != b'i' || end == i || !matches!(bytes.get(i.wrapping_sub(2)), Some(b' ' | b'<' | b'(')) || bytes.get(end) != Some(&b' ') {
            continue;
        }
        let stop = digits(end + 1);
        if let (Ok(width @ 1..=64), Ok(step)) = (line[i..end].parse::<u32>(), line[end + 1..stop].parse::<i128>()) {
            if step >> (width - 1) == 1 {
                out.push_str(&line[kept..=end]);
                out.push_str(&(step - (1 << width)).to_string());
                kept = stop;
            }
        }
        i = stop;
    }
    out.push_str(&line[kept..]);
    (kept > 0).then_some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_type_and_a_value_of_one_name_are_told_apart() {
        let ll = "%0 = type { %1, [2 x %1] }\n%1 = type { ptr, i64 }\n%2 = type { i32 }\n\ndefine internal %1 @f(ptr sret(%1) %0, %2 %x) {\n  \
                  %3 = getelementptr inbounds %0, ptr %0, i64 0, i32 1\n  %4 = load %1, ptr %3, align 8\n  store %1 %4, ptr %0, align 8\n  \
                  %1 = alloca %0, align 8\n  %5 = phi ptr [ %0, %1 ], [ %1, %2 ]\n  %6 = icmp eq ptr %0, %1\n  \
                  %7 = getelementptr %1, ptr getelementptr (%0, ptr @g, i64 1), i64 0\n  br label %1\n}\n";
        let want = "%type.0 = type { %type.1, [2 x %type.1] }\n%type.1 = type { ptr, i64 }\n%2 = type { i32 }\n\ndefine internal %type.1 @f(ptr sret(%type.1) %0, %2 %x) {\n  \
                  %3 = getelementptr inbounds %type.0, ptr %0, i64 0, i32 1\n  %4 = load %type.1, ptr %3, align 8\n  store %type.1 %4, ptr %0, align 8\n  \
                  %1 = alloca %type.0, align 8\n  %5 = phi ptr [ %0, %1 ], [ %1, %2 ]\n  %6 = icmp eq ptr %0, %1\n  \
                  %7 = getelementptr %type.1, ptr getelementptr (%type.0, ptr @g, i64 1), i64 0\n  br label %1\n}\n";
        assert_eq!(canonical(ll), want);
        assert!(matches!(canonical(want), Cow::Borrowed(_)));
    }

    #[test]
    fn quotes_stay_only_where_a_type_or_a_function_needs_them() {
        let ll = "%\"a b\" = type { i32 }\n%\"c\" = type { i32 }\ndefine void @\"f\"(%\"a b\" %\"x y\", ptr %\"z\") {\n\"1 2\":\n  \
                  %\"3\" = load %\"c\", ptr %z ; from \"here\"\n  %\"\\71.w\" = add i32 1, 2, !note !{!\"%\\22x; y\"}\n  call void @\"g h\"(i32 %q.w)\n  br label %\"1 2\"\n}\n";
        let want = "%\"a b\" = type { i32 }\n%c = type { i32 }\ndefine void @f(%\"a b\" %x.x20.y, ptr %z) {\n.x31..x20.2:\n  \
                  %.x33. = load %c, ptr %z\n  %q.w = add i32 1, 2, !note !{!\"%\\22x; y\"}\n  call void @\"g h\"(i32 %q.w)\n  br label %.x31..x20.2\n}\n";
        assert_eq!(canonical(ll), want);
        assert!(matches!(canonical(want), Cow::Borrowed(_)));
    }

    #[test]
    fn a_step_with_its_highest_bit_set_is_negative() {
        for (step, signed) in [("i2 3", "i2 -1"), ("i8 128", "i8 -128"), ("i8 127", "i8 127"), ("i64 18446744073709551615", "i64 -1"), ("i32 5", "i32 5")] {
            let line = |step: &str| format!("  %z = getelementptr i8, ptr %a, {step}, !note !1\n");
            assert_eq!(canonical(&line(step)), line(signed));
        }
        let sum = "  %z = add i8 %a, 200\n";
        assert_eq!(canonical(sum), sum);
    }
}

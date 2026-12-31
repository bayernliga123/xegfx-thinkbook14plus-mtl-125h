//! `alloca T, iN C` reserves a run of C objects. Everything below reads one type per
//! allocation, so a run becomes `alloca [C x T]`: opaque pointers index both alike.

use super::air_text::split_args;
use std::borrow::Cow;

pub(crate) fn lower_counted_allocas(ll: &str) -> Cow<'_, str> {
    if !ll.lines().any(|line| lower(line).is_some()) {
        return Cow::Borrowed(ll);
    }
    let mut out = String::with_capacity(ll.len() + 64);
    for line in ll.lines() {
        out.push_str(lower(line).as_deref().unwrap_or(line));
        out.push('\n');
    }
    Cow::Owned(out)
}

fn lower(line: &str) -> Option<String> {
    let (name, rest) = line.split_once(" = alloca ")?;
    let parts = split_args(rest);
    let (width, count) = parts.get(1)?.trim().split_once(' ')?;
    if !width.starts_with('i') {
        return None;
    }
    let count: u64 = count.trim().parse().ok().filter(|count| *count > 0)?;
    let tail: String = parts[2..].iter().map(|part| format!(", {}", part.trim())).collect();
    let one = parts[0].trim();
    Some(if count == 1 { format!("{name} = alloca {one}{tail}") } else { format!("{name} = alloca [{count} x {one}]{tail}") })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_run_of_objects_becomes_an_array() {
        let ll = "  %p = alloca i32, i32 4, align 4\n  %q = alloca { i32, [2 x float] }, i64 3, align 8\n  %r = alloca %S, i64 1, align 8\n";
        let out = "  %p = alloca [4 x i32], align 4\n  %q = alloca [3 x { i32, [2 x float] }], align 8\n  %r = alloca %S, align 8\n";
        assert_eq!(lower_counted_allocas(ll), out);
        for same in ["  %p = alloca i32, align 4\n", "  %p = alloca i32, i32 %n, align 4\n", "  %p = alloca [4 x i32]\n"] {
            assert!(matches!(lower_counted_allocas(same), Cow::Borrowed(_)), "{same}");
        }
    }
}

pub(crate) fn split_top_level(s: &str, sep: char) -> Vec<&str> {
    let mut out = Vec::with_capacity(4);
    if sep.is_ascii() {
        let sep_b = sep as u8;
        let bytes = s.as_bytes();
        let mut depth = 0i32;
        let mut start = 0usize;
        let mut in_string = false;
        let mut escaped = false;
        for (i, &b) in bytes.iter().enumerate() {
            if in_string {
                if escaped {
                    escaped = false;
                } else if b == b'\\' {
                    escaped = true;
                } else if b == b'"' {
                    in_string = false;
                }
                continue;
            }
            if b == b'"' {
                in_string = true;
                continue;
            }
            match b {
                b'<' | b'[' | b'{' | b'(' => depth += 1,
                b'>' | b']' | b'}' | b')' => depth -= 1,
                _ if b == sep_b && depth == 0 => {
                    out.push(s[start..i].trim());
                    start = i + 1;
                }
                _ => {}
            }
        }
        out.push(s[start..].trim());
        return out;
    }
    let mut depth = 0i32;
    let mut start = 0usize;
    let mut in_string = false;
    let mut escaped = false;
    for (i, c) in s.char_indices() {
        if in_string {
            if escaped {
                escaped = false;
            } else if c == '\\' {
                escaped = true;
            } else if c == '"' {
                in_string = false;
            }
            continue;
        }
        if c == '"' {
            in_string = true;
            continue;
        }
        match c {
            '<' | '[' | '{' | '(' => depth += 1,
            '>' | ']' | '}' | ')' => depth -= 1,
            _ if c == sep && depth == 0 => {
                out.push(s[start..i].trim());
                start = i + c.len_utf8();
            }
            _ => {}
        }
    }
    out.push(s[start..].trim());
    out
}

#[inline]
fn is_metadata_attachment(part: &str) -> bool {
    let Some((kind, node)) = part.split_once(char::is_whitespace) else {
        return false;
    };
    kind.starts_with('!')
        && kind.len() > 1
        && kind[1..]
            .as_bytes()
            .iter()
            .all(|&b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'.' | b'-'))
        && node.trim_start().starts_with('!')
}

// Attachments are not operands. Leave the original instruction and all module
// metadata intact; only skip attachments in comma-separated operand parsers.
pub(crate) fn split_instruction_operands(s: &str) -> Vec<&str> {
    let s = strip_comment(s);
    let mut parts = split_top_level(s, ',');
    if !s.as_bytes().contains(&b'!') {
        return parts;
    }
    if let Some(idx) = parts.iter().position(|part| is_metadata_attachment(part)) {
        if idx == 0 {
            parts.clear();
            parts.push("");
        } else {
            parts.truncate(idx);
        }
    }
    parts
}

/// The next name from `from` on, `%a`, `@a` or `%"a b"`, as the place of its sigil and its end. Text in other quotes has none.
pub(super) fn next_name(s: &str, from: usize) -> Option<(usize, usize)> {
    let bytes = s.as_bytes();
    let quoted = |open: usize| bytes[open + 1..].iter().position(|&b| b == b'"').map_or(bytes.len(), |n| open + n + 2);
    let mut i = from;
    while i < bytes.len() {
        match bytes[i] {
            b'"' => i = quoted(i),
            b'%' | b'@' => {
                let end = match bytes.get(i + 1) {
                    Some(b'"') => quoted(i + 1),
                    _ => i + 1 + bytes[i + 1..].iter().take_while(|&&b| b.is_ascii_alphanumeric() || b"._-$".contains(&b)).count(),
                };
                if end > i + 1 {
                    return Some((i, end));
                }
                i += 1;
            }
            _ => i += 1,
        }
    }
    None
}

/// A call of a named function in an instruction.
pub(super) struct DirectCall<'a> {
    pub(super) result: Option<&'a str>,
    /// Flags, attributes and the type of the result.
    pub(super) head: &'a str,
    /// With its `@`.
    pub(super) callee: &'a str,
    pub(super) args: &'a str,
    /// Attributes and operand bundles.
    pub(super) tail: &'a str,
}

pub(super) fn direct_call(line: &str) -> Option<DirectCall<'_>> {
    let code = instruction_without_attachments(line).trim();
    let (result, code) = match next_name(code, 0) {
        Some((0, end)) if code.starts_with('%') => (Some(&code[..end]), code[end..].trim_start().strip_prefix('=')?.trim_start()),
        _ => (None, code),
    };
    let marker = ["tail ", "musttail ", "notail "].iter().find_map(|marker| code.strip_prefix(marker));
    let call = marker.unwrap_or(code).trim_start().strip_prefix("call ")?;
    let mut from = 0;
    let (start, end) = loop {
        let (start, end) = next_name(call, from)?;
        if call.as_bytes()[start] == b'@' {
            break (start, end);
        }
        from = end;
    };
    let head = call[..start].trim();
    // behind an open parenthesis the name is an argument of an indirect call
    if head.matches('(').count() != head.matches(')').count() {
        return None;
    }
    let close = matching_paren(call, end)?;
    Some(DirectCall { result, head, callee: &call[start..end], args: &call[end + 1..close], tail: call[close + 1..].trim() })
}

pub(super) fn instruction_without_attachments(s: &str) -> &str {
    let s = strip_comment(s);
    if !s.as_bytes().contains(&b'!') {
        return s;
    }
    for part in split_top_level(s, ',') {
        if is_metadata_attachment(part) {
            let offset = part.as_ptr() as usize - s.as_ptr() as usize;
            let prefix = s[..offset].trim_end();
            return prefix.strip_suffix(',').unwrap_or(prefix).trim_end();
        }
    }
    s
}

pub(crate) fn split_top_level_whitespace(s: &str) -> Vec<&str> {
    let mut out = Vec::with_capacity(4);
    if s.is_ascii() {
        let bytes = s.as_bytes();
        let mut depth = 0i32;
        let mut start = None;
        let mut in_string = false;
        let mut escaped = false;
        for (i, &b) in bytes.iter().enumerate() {
            if in_string {
                if escaped {
                    escaped = false;
                } else if b == b'\\' {
                    escaped = true;
                } else if b == b'"' {
                    in_string = false;
                }
                continue;
            }
            if b == b'"' {
                if start.is_none() {
                    start = Some(i);
                }
                in_string = true;
                continue;
            }
            match b {
                b'<' | b'[' | b'{' | b'(' => {
                    if start.is_none() {
                        start = Some(i);
                    }
                    depth += 1;
                }
                b'>' | b']' | b'}' | b')' => depth -= 1,
                b if b.is_ascii_whitespace() && depth == 0 => {
                    if let Some(st) = start.take() {
                        out.push(&s[st..i]);
                    }
                }
                _ => {
                    if start.is_none() {
                        start = Some(i);
                    }
                }
            }
        }
        if let Some(st) = start {
            out.push(&s[st..]);
        }
        return out;
    }
    let mut depth = 0i32;
    let mut start = None;
    let mut in_string = false;
    let mut escaped = false;
    for (i, c) in s.char_indices() {
        if in_string {
            if escaped {
                escaped = false;
            } else if c == '\\' {
                escaped = true;
            } else if c == '"' {
                in_string = false;
            }
            continue;
        }
        if c == '"' {
            if start.is_none() {
                start = Some(i);
            }
            in_string = true;
            continue;
        }
        match c {
            '<' | '[' | '{' | '(' => {
                if start.is_none() {
                    start = Some(i);
                }
                depth += 1;
            }
            '>' | ']' | '}' | ')' => depth -= 1,
            c if c.is_whitespace() && depth == 0 => {
                if let Some(st) = start.take() {
                    out.push(&s[st..i]);
                }
            }
            _ => {
                if start.is_none() {
                    start = Some(i);
                }
            }
        }
    }
    if let Some(st) = start {
        out.push(&s[st..]);
    }
    out
}

pub(crate) fn strip_comment(s: &str) -> &str {
    let bytes = s.as_bytes();
    let Some(first_semi) = s.find(';') else {
        return s;
    };
    if !bytes[..first_semi].contains(&b'"') {
        return &s[..first_semi];
    }
    let mut in_string = false;
    let mut escaped = false;
    for (i, &b) in bytes.iter().enumerate() {
        if in_string {
            if escaped {
                escaped = false;
            } else if b == b'\\' {
                escaped = true;
            } else if b == b'"' {
                in_string = false;
            }
            continue;
        }
        if b == b'"' {
            in_string = true;
            continue;
        }
        if b == b';' {
            return &s[..i];
        }
    }
    s
}

pub(crate) fn matching_paren(s: &str, open: usize) -> Option<usize> {
    matching_delim(s, open, '(', ')')
}

pub(super) fn matching_angle(s: &str, open: usize) -> Option<usize> {
    matching_delim(s, open, '<', '>')
}

pub(super) fn matching_delim(s: &str, open: usize, left: char, right: char) -> Option<usize> {
    let tail = s.get(open..)?;
    if left.is_ascii() && right.is_ascii() {
        let lb = left as u8;
        let rb = right as u8;
        let bytes = tail.as_bytes();
        if bytes.first() != Some(&lb) {
            return None;
        }
        let mut depth = 0i32;
        let mut in_string = false;
        for (rel, &b) in bytes.iter().enumerate() {
            if b == b'"' {
                in_string = !in_string;
            } else if in_string {
                continue;
            } else if b == lb {
                depth += 1;
            } else if b == rb {
                depth -= 1;
                if depth == 0 {
                    return Some(open + rel);
                }
            }
        }
        return None;
    }
    if tail.chars().next()? != left {
        return None;
    }
    let mut depth = 0i32;
    for (rel, c) in tail.char_indices() {
        if c == left {
            depth += 1;
        } else if c == right {
            depth -= 1;
            if depth == 0 {
                return Some(open + rel);
            }
        }
    }
    None
}

pub(super) fn parse_u32(s: &str) -> Result<u32, String> {
    s.parse()
        .map_err(|e| format!("native emitter: expected u32 integer `{s}`: {e}"))
}

pub(super) fn parse_float_literal(s: &str) -> Result<f64, String> {
    let looks_float = s.contains('.') || s.contains('e') || s.contains('E');
    if !looks_float {
        return Err(format!("native emitter: not a decimal float literal `{s}`"));
    }
    s.parse()
        .map_err(|e| format!("native emitter: expected float `{s}`: {e}"))
}

pub(super) fn parse_float32_hex_literal(s: &str) -> Option<u32> {
    let hex = s.strip_prefix("f0x")?;
    if hex.len() != 8 {
        return None;
    }
    u32::from_str_radix(hex, 16).ok()
}

pub(super) fn parse_half_literal(s: &str) -> Option<u16> {
    let hex = s.strip_prefix("0xH")?;
    u16::from_str_radix(hex, 16).ok()
}

pub(super) fn parse_bfloat_literal(s: &str) -> Option<u16> {
    let hex = s.strip_prefix("0xR")?;
    u16::from_str_radix(hex, 16).ok()
}

pub(super) fn parse_hex_literal(s: &str) -> Option<u64> {
    let hex = s.strip_prefix("0x")?;
    u64::from_str_radix(hex, 16).ok()
}

pub(super) fn parse_i64_literal(s: &str) -> Result<i64, String> {
    if !s.starts_with('-') {
        return Err(format!("native emitter: not a signed integer `{s}`"));
    }
    s.parse()
        .map_err(|e| format!("native emitter: expected signed integer `{s}`: {e}"))
}

pub(super) fn parse_u64_literal(s: &str) -> Result<u64, String> {
    if let Some(hex) = s.strip_prefix("0x") {
        u64::from_str_radix(hex, 16)
            .map_err(|e| format!("native emitter: expected hex integer `{s}`: {e}"))
    } else {
        s.parse()
            .map_err(|e| format!("native emitter: expected integer `{s}`: {e}"))
    }
}

pub(super) fn parse_float_special_literal(s: &str) -> Option<u32> {
    let s = s.trim();
    let s = s.strip_prefix('+').unwrap_or(s);
    match s {
        "qnan" => Some(0x7FC0_0000),
        "-qnan" => Some(0xFFC0_0000),
        "snan" => Some(0x7F80_0001),
        "-snan" => Some(0xFF80_0001),
        "inf" => Some(0x7F80_0000),
        "-inf" => Some(0xFF80_0000),
        "nan" => Some(0x7FC0_0000),
        "-nan" => Some(0xFFC0_0000),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn float32_bit_literal_requires_exact_width() {
        assert_eq!(parse_float32_hex_literal("f0x358637BD"), Some(0x3586_37bd));
        assert_eq!(parse_float32_hex_literal("f0x00000000"), Some(0));
        assert_eq!(parse_float32_hex_literal("f0x1234567"), None);
        assert_eq!(parse_float32_hex_literal("f0x123456789"), None);
        assert_eq!(parse_float32_hex_literal("f0x1234567g"), None);
    }

    #[test]
    fn instruction_operands_exclude_only_top_level_attachments() {
        assert_eq!(
            split_instruction_operands("[ %a, %entry ], [ %b, %loop ], !dbg !41, !custom !{i32 1}"),
            vec!["[ %a, %entry ]", "[ %b, %loop ]"]
        );
        assert_eq!(
            split_instruction_operands(r#"{ i32, i8 } %"v, !dbg !41", 1, !dbg !42 ; note"#),
            vec![r#"{ i32, i8 } %"v, !dbg !41""#, "1"]
        );
        assert_eq!(split_instruction_operands("i32 %v, not_an_index"), vec!["i32 %v", "not_an_index"]);
        assert_eq!(split_instruction_operands("i32 %v, !malformed"), vec!["i32 %v", "!malformed"]);
    }

    #[test]
    fn split_top_level_respects_nesting_and_strings() {
        assert_eq!(split_top_level("a, b, c", ','), vec!["a", "b", "c"]);
        assert_eq!(
            split_top_level("<2 x i32>, i8, [4 x i8]", ','),
            vec!["<2 x i32>", "i8", "[4 x i8]"]
        );
        assert_eq!(split_top_level("f(a, b), c", ','), vec!["f(a, b)", "c"]);
        assert_eq!(
            split_top_level(r#"%"a,b", i8"#, ','),
            vec![r#"%"a,b""#, "i8"]
        );
        assert_eq!(split_top_level(r#""a\",b""#, ','), vec![r#""a\",b""#]);
        assert_eq!(split_top_level("", ','), vec![""]);
        assert_eq!(split_top_level("  x  ", ','), vec!["x"]);
    }

    #[test]
    fn split_top_level_whitespace_groups_bracketed_and_quoted() {
        assert_eq!(split_top_level_whitespace("i32 %0"), vec!["i32", "%0"]);
        assert_eq!(
            split_top_level_whitespace("<2 x i32> %v"),
            vec!["<2 x i32>", "%v"]
        );
        assert_eq!(
            split_top_level_whitespace(r#"%"a b" %c"#),
            vec![r#"%"a b""#, "%c"]
        );
        assert_eq!(split_top_level_whitespace("   a   b   "), vec!["a", "b"]);
        assert!(split_top_level_whitespace("").is_empty());
    }

    #[test]
    fn strip_comment_ignores_semicolons_in_strings() {
        assert_eq!(strip_comment("add i32 %a ; a comment").trim(), "add i32 %a");
        assert_eq!(strip_comment(r#"call @"a;b"()"#), r#"call @"a;b"()"#);
        assert_eq!(strip_comment(r#""x\";y""#), r#""x\";y""#);
        assert_eq!(strip_comment("plain text"), "plain text");
    }

    #[test]
    fn matching_delim_finds_balanced_close_or_none() {
        assert_eq!(matching_paren("(a (b) c)", 0), Some(8));
        assert_eq!(matching_angle("<2 x <4 x i8>>", 0), Some(13));
        assert_eq!(matching_paren("(a (b)", 0), None);
        assert_eq!(matching_paren("[a]", 0), None);
        assert_eq!(matching_paren("ptr (x)", 4), Some(6));
    }

    #[test]
    fn literal_parsers_cover_prefixes_and_errors() {
        assert_eq!(parse_half_literal("0xH3C00"), Some(0x3C00));
        assert_eq!(parse_half_literal("3.0"), None);
        assert_eq!(parse_bfloat_literal("0xR3F80"), Some(0x3F80));
        assert_eq!(parse_bfloat_literal("0xH3C00"), None);
        assert_eq!(parse_hex_literal("0xFF"), Some(255));
        assert_eq!(parse_hex_literal("255"), None);
        assert_eq!(parse_u32("42").unwrap(), 42);
        assert!(parse_u32("-1").is_err());
        assert!(parse_u32("4.0").is_err());
        assert_eq!(parse_i64_literal("-7").unwrap(), -7);
        assert!(parse_i64_literal("7").is_err());
        assert_eq!(parse_u64_literal("0x10").unwrap(), 16);
        assert_eq!(parse_u64_literal("16").unwrap(), 16);
        assert!(parse_u64_literal("nope").is_err());
        assert_eq!(parse_float_literal("1.5").unwrap(), 1.5);
        assert_eq!(parse_float_literal("1e3").unwrap(), 1000.0);
        assert!(parse_float_literal("10").is_err());
    }
}

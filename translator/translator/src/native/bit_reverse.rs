//! SPIR-V for Vulkan reverses the bits of 32-bit integers only. Metal has `reverse_bits` for every width, and LLVM
//! makes narrow ones such as `llvm.bitreverse.i2` itself. Each becomes a reversal of 32 bits and a shift.

use std::borrow::Cow;
use std::fmt::Write;

/// `i16` -> (16, None); `<2 x i16>` -> (16, Some(2))
fn shape(ty: &str) -> Option<(u32, Option<u32>)> {
    let bits = |ty: &str| ty.strip_prefix('i')?.parse::<u32>().ok();
    match ty.strip_prefix('<').and_then(|ty| ty.strip_suffix('>')) {
        Some(vector) => {
            let (lanes, lane) = vector.split_once(" x ")?;
            Some((bits(lane)?, Some(lanes.parse().ok()?)))
        }
        None => Some((bits(ty)?, None)),
    }
}

/// The lines that replace `line`, and the type of the 32-bit reversal they call.
fn lowered(line: &str) -> Option<(String, String)> {
    let (name, call) = line.trim_start().split_once(" = ")?;
    let (head, arguments) = ["@llvm.bitreverse.", "@air.reverse_bits."].iter().find_map(|f| call.split_once(f))?;
    // the return type may carry attributes: `call noundef <2 x i8> @..`
    let ty = head.trim_end();
    let ty = match ty.rfind('<') {
        Some(start) if ty.ends_with('>') => &ty[start..],
        _ => ty.rsplit(' ').next()?,
    };
    let (bits, lanes) = shape(ty)?;
    let value = arguments.split_once('(')?.1.split_once(')')?.0.strip_prefix(ty)?.trim();
    let value = value.strip_prefix("noundef ").unwrap_or(value);
    let of = |bits: u32| lanes.map_or(format!("i{bits}"), |n| format!("<{n} x i{bits}>"));
    let splat = |value: u32, bits: u32| match lanes {
        Some(n) => format!("<{}>", vec![format!("i{bits} {value}"); n as usize].join(", ")),
        None => value.to_string(),
    };
    let word = of(32);
    let suffix = lanes.map_or("i32".to_string(), |n| format!("v{n}i32"));
    let mut out = String::new();
    match bits {
        1..=31 => {
            writeln!(out, "  {name}.air.word = zext {ty} {value} to {word}").ok()?;
            writeln!(out, "  {name}.air.turned = call {word} @llvm.bitreverse.{suffix}({word} {name}.air.word)").ok()?;
            writeln!(out, "  {name}.air.low = lshr {word} {name}.air.turned, {}", splat(32 - bits, 32)).ok()?;
            writeln!(out, "  {name} = trunc {word} {name}.air.low to {ty}").ok()?;
        }
        64 => {
            // the low word, reversed, is the high word of the result
            writeln!(out, "  {name}.air.upper = lshr {ty} {value}, {}", splat(32, 64)).ok()?;
            for (part, from) in [("lo", value.to_string()), ("hi", format!("{name}.air.upper"))] {
                writeln!(out, "  {name}.air.{part} = trunc {ty} {from} to {word}").ok()?;
                writeln!(out, "  {name}.air.{part}.turned = call {word} @llvm.bitreverse.{suffix}({word} {name}.air.{part})").ok()?;
                writeln!(out, "  {name}.air.{part}.wide = zext {word} {name}.air.{part}.turned to {ty}").ok()?;
            }
            writeln!(out, "  {name}.air.top = shl {ty} {name}.air.lo.wide, {}", splat(32, 64)).ok()?;
            writeln!(out, "  {name} = or {ty} {name}.air.top, {name}.air.hi.wide").ok()?;
        }
        _ => return None,
    }
    Some((out, format!("declare {word} @llvm.bitreverse.{suffix}({word})")))
}

pub(super) fn lower_bit_reversal(ll: &str) -> Cow<'_, str> {
    if !ll.contains("@llvm.bitreverse.") && !ll.contains("@air.reverse_bits.") {
        return Cow::Borrowed(ll);
    }
    let mut declarations = Vec::new();
    let mut out = String::with_capacity(ll.len() + 512);
    for line in ll.lines() {
        match lowered(line) {
            Some((lines, declaration)) => {
                out.push_str(&lines);
                if !ll.contains(&format!("@{}", declaration.split_once('@').map_or("", |(_, name)| name)))
                    && !declarations.contains(&declaration)
                {
                    declarations.push(declaration);
                }
            }
            None => {
                out.push_str(line);
                out.push('\n');
            }
        }
    }
    if out.len() == ll.len() + usize::from(!ll.ends_with('\n')) && declarations.is_empty() {
        return Cow::Borrowed(ll);
    }
    for declaration in declarations {
        out.push_str(&declaration);
        out.push('\n');
    }
    Cow::Owned(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_width_reverses_through_32_bits() {
        for (ty, suffix) in [("i2", "i2"), ("i8", "i8"), ("i16", "i16"), ("i64", "i64"), ("<2 x i16>", "v2i16"), ("<3 x i8>", "v3i8")] {
            let ll = format!(
                "target triple = \"spirv-unknown-vulkan1.2\"\ndeclare {ty} @llvm.bitreverse.{suffix}({ty})\n\
                 define {ty} @f({ty} %x) {{\nentry:\n  %r = tail call {ty} @llvm.bitreverse.{suffix}({ty} %x) #1\n  ret {ty} %r\n}}\n"
            );
            let out = lower_bit_reversal(&ll);
            assert!(!out.contains(&format!("call {ty}")), "{out}");
            assert!(out.contains("  %r = "), "{out}");
        }
        let out = lower_bit_reversal("  %r = tail call noundef <2 x i8> @air.reverse_bits.v2i8(<2 x i8> noundef %x)\n");
        assert!(!out.contains("air.reverse_bits") && out.contains("  %r = trunc <2 x i32> "), "{out}");
        let word = "  %r = call i32 @llvm.bitreverse.i32(i32 %x)\n";
        assert!(matches!(lower_bit_reversal(word), Cow::Borrowed(_)));
    }
}

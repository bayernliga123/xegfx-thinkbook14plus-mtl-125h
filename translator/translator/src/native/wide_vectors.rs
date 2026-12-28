//! SPIR-V vectors have at most four lanes, so a longer AIR vector is an array and each operation on it goes lane by lane.
//! The emitter does that for the operations in `kept`; every other one is taken apart here, before the text is parsed.

use super::lex::{direct_call, DirectCall, instruction_without_attachments, split_top_level, split_top_level_whitespace};
use std::borrow::Cow;
use std::collections::BTreeSet;
use std::fmt::Write;

/// Lanes and element type of `<N x T>`.
fn vector(ty: &str) -> Option<(usize, &str)> {
    let (count, elem) = ty.strip_prefix('<')?.strip_suffix('>')?.split_once(" x ")?;
    Some((count.parse().ok()?, elem))
}

/// A type and the value behind it.
fn typed(s: &str) -> Option<(&str, &str)> {
    let s = s.trim();
    let end = if s.starts_with('<') { s.find('>')? + 1 } else { s.find(' ')? };
    Some((&s[..end], s[end..].trim()))
}

/// What the emitter takes apart itself. Lanes of one bit are booleans there, which its integer operations do not take.
fn kept(op: &str, elem: &str) -> bool {
    match op {
        "add" | "sub" | "mul" | "and" | "or" | "xor" | "shl" | "lshr" | "ashr" | "udiv" | "urem" => elem != "i1",
        _ => false,
    }
}

#[derive(Default)]
struct Builder {
    text: String,
    next: usize,
    declarations: BTreeSet<String>,
}

impl Builder {
    fn emit(&mut self, rhs: &str) -> String {
        let id = format!("%air.lane.t{}", self.next);
        self.next += 1;
        writeln!(self.text, "  {id} = {rhs}").unwrap();
        id
    }

    fn lane(&mut self, ty: &str, value: &str, i: usize) -> Option<String> {
        let (_, elem) = vector(ty)?;
        if let Some(list) = value.strip_prefix('<') {
            let list = split_top_level(list.strip_suffix('>')?, ',');
            return Some(typed(list.get(i)?)?.1.to_owned());
        }
        if let Some(all) = value.strip_prefix("splat (") {
            return Some(typed(all.strip_suffix(')')?)?.1.to_owned());
        }
        Some(match value {
            "undef" | "poison" => value.to_owned(),
            "zeroinitializer" => match elem {
                "i1" => "false",
                "half" | "bfloat" | "float" | "double" => "0.0",
                _ => "0",
            }
            .to_owned(),
            _ if value.starts_with('%') => self.emit(&format!("extractelement {ty} {value}, i32 {i}")),
            _ => return None,
        })
    }

    fn gather(&mut self, dst: &str, ty: &str, lanes: &[String]) -> Option<()> {
        let (count, elem) = vector(ty)?;
        let mut whole = "poison".to_owned();
        for (i, lane) in lanes.iter().enumerate() {
            let rhs = format!("insertelement {ty} {whole}, {elem} {lane}, i32 {i}");
            if i + 1 == count {
                writeln!(self.text, "  {dst} = {rhs}").unwrap();
            } else {
                whole = self.emit(&rhs);
            }
        }
        (lanes.len() == count).then_some(())
    }

    /// A call of a function of LLVM.
    fn call(&mut self, call: &DirectCall) -> Option<()> {
        let (dst, head, name) = (call.result?, call.head, call.callee.strip_prefix("@llvm.")?);
        if call.tail.contains('[') {
            return None;
        }
        let args = split_top_level(call.args, ',')
            .into_iter()
            .map(|arg| typed(arg).map(|(ty, value)| (ty, value.strip_prefix("noundef ").unwrap_or(value).trim())))
            .collect::<Option<Vec<_>>>()?;
        let flags = head.split(' ').filter(|word| FLAGS.contains(word)).fold(String::new(), |all, word| all + word + " ");
        if let Some(name) = name.strip_prefix("vector.reduce.") {
            // a strict sum begins with its first operand and goes on from lane 0
            let (op, _) = name.rsplit_once('.')?;
            let &(ty, value) = args.last()?;
            let (n, elem) = vector(ty)?;
            // -1 is the smaller one of the two signed numbers of one bit
            let op = match (elem, op) {
                ("i1", "add") => "xor",
                ("i1", "mul" | "umin" | "smax") => "and",
                ("i1", "umax" | "smin") => "or",
                _ => op,
            };
            let mut next = 0;
            let mut whole = match (op, args.as_slice()) {
                ("fadd" | "fmul", [(_, first), _]) => (*first).to_owned(),
                ("fadd" | "fmul", _) => return None,
                (_, [_]) => {
                    next = 1;
                    self.lane(ty, value, 0)?
                }
                _ => return None,
            };
            for i in next..n {
                let lane = self.lane(ty, value, i)?;
                let rhs = match op {
                    "add" | "mul" | "and" | "or" | "xor" => format!("{op} {elem} {whole}, {lane}"),
                    "fadd" | "fmul" => format!("{op} {flags}{elem} {whole}, {lane}"),
                    "umin" | "umax" | "smin" | "smax" => {
                        self.scalar_call("", elem, op, &[(elem, whole), (elem, lane)])?
                    }
                    "fmin" => self.scalar_call(&flags, elem, "minnum", &[(elem, whole), (elem, lane)])?,
                    "fmax" => self.scalar_call(&flags, elem, "maxnum", &[(elem, whole), (elem, lane)])?,
                    _ => return None,
                };
                if i + 1 == n {
                    writeln!(self.text, "  {dst} = {rhs}").unwrap();
                    return Some(());
                }
                whole = self.emit(&rhs);
            }
            return None;
        }
        let ty = &head[if head.ends_with('>') { head.rfind('<')? } else { head.rfind(' ').map_or(0, |at| at + 1) }..];
        let (op, _) = name.rsplit_once('.')?;
        let Some((n, elem)) = vector(ty) else {
            // the emitter knows these under Metal's name only
            let args = args.iter().map(|&(ty, value)| (ty, value.to_owned())).collect::<Vec<_>>();
            let rhs = rounding(op).then(|| self.scalar_call(&flags, ty, op, &args))??;
            writeln!(self.text, "  {dst} = {rhs}").unwrap();
            return Some(());
        };
        if !(rounding(op) || n > 4 && per_lane(op)) {
            return None;
        }
        let mut out = Vec::new();
        for i in 0..n {
            let mut lanes = Vec::new();
            for &(ty, value) in &args {
                lanes.push(match vector(ty) {
                    Some((_, elem)) => (elem, self.lane(ty, value, i)?),
                    None => (ty, value.to_owned()),
                });
            }
            let rhs = self.scalar_call(&flags, elem, op, &lanes)?;
            out.push(self.emit(&rhs));
        }
        self.gather(dst, ty, &out)
    }

    /// The call of `op` for one lane; its declaration goes to the end of the text.
    fn scalar_call(&mut self, flags: &str, ty: &str, op: &str, args: &[(&str, String)]) -> Option<String> {
        let suffix = match ty {
            "half" => "f16",
            "bfloat" => "bf16",
            "float" => "f32",
            _ if ty.strip_prefix('i')?.bytes().all(|c| c.is_ascii_digit()) => ty,
            _ => return None,
        };
        let family = if rounding(op) { "air" } else { "llvm" };
        let types = args.iter().map(|(ty, _)| *ty).collect::<Vec<_>>().join(", ");
        self.declarations.insert(format!("declare {ty} @{family}.{op}.{suffix}({types})"));
        let args = args.iter().map(|(ty, value)| format!("{ty} {value}")).collect::<Vec<_>>().join(", ");
        Some(format!("call {flags}{ty} @{family}.{op}.{suffix}({args})"))
    }

    fn instruction(&mut self, line: &str) -> Option<()> {
        if let Some(call) = direct_call(line) {
            return self.call(&call);
        }
        let (dst, rhs) = line.split_once(" = ")?;
        let (op, _) = rhs.split_once(' ')?;
        let mut head = op.to_owned();
        let mut rest = rhs[op.len()..].trim_start();
        // flags and the condition of a comparison stay in front of the type
        while !rest.starts_with('<') && matches!(op, "icmp" | "fcmp" | "select" | "fneg" | "freeze") | arithmetic(op) | cast(op) {
            let (word, tail) = rest.split_once(' ')?;
            if word.starts_with(['i', '%', '{', '[', '@']) && word != "inexact" || matches!(word, "ptr" | "float" | "half" | "double" | "bfloat") {
                return None;
            }
            write!(head, " {word}").unwrap();
            rest = tail.trim_start();
        }
        let count = |ty: &str| vector(ty).map(|(n, _)| n).filter(|&n| n > 4);
        let mut out = Vec::new();
        if cast(op) {
            let args = split_top_level_whitespace(rest);
            let &[from, value, "to", to] = args.as_slice() else {
                return None;
            };
            let n = count(from)?;
            for i in 0..n {
                let v = self.lane(from, value, i)?;
                out.push(self.emit(&format!("{head} {} {v} to {}", vector(from)?.1, vector(to)?.1)));
            }
            return self.gather(dst, to, &out);
        }
        if op == "bitcast" {
            // the bits of a mask as a number
            let args = split_top_level_whitespace(rest);
            let &[from, value, "to", to] = args.as_slice() else {
                return None;
            };
            let n = count(from).filter(|n| to.strip_prefix('i').and_then(|w| w.parse().ok()) == Some(*n))?;
            if vector(from)?.1 != "i1" {
                return None;
            }
            let mut bits = "0".to_owned();
            for i in 0..n {
                let v = self.lane(from, value, i)?;
                let v = self.emit(&format!("zext i1 {v} to {to}"));
                let v = self.emit(&format!("shl {to} {v}, {i}"));
                bits = if i + 1 < n {
                    self.emit(&format!("or {to} {bits}, {v}"))
                } else {
                    writeln!(self.text, "  {dst} = or {to} {bits}, {v}").unwrap();
                    return Some(());
                };
            }
            return None;
        }
        let args = split_top_level(rest, ',');
        if op == "select" {
            let &[cond, left, right] = args.as_slice() else {
                return None;
            };
            let ((cond_ty, cond), (ty, x), (_, y)) = (typed(cond)?, typed(left)?, typed(right)?);
            let n = count(cond_ty)?;
            let elem = vector(ty)?.1;
            for i in 0..n {
                let (c, x, y) = (self.lane(cond_ty, cond, i)?, self.lane(ty, x, i)?, self.lane(ty, y, i)?);
                out.push(self.emit(&format!("{head} i1 {c}, {elem} {x}, {elem} {y}")));
            }
            return self.gather(dst, ty, &out);
        }
        if !(arithmetic(op) || matches!(op, "icmp" | "fcmp" | "fneg")) {
            return None;
        }
        let (ty, first) = typed(args.first()?)?;
        let n = count(ty)?;
        let elem = vector(ty)?.1;
        if kept(op, elem) {
            return None;
        }
        for i in 0..n {
            let x = self.lane(ty, first, i)?;
            let rhs = match args.get(1) {
                Some(second) => format!("{head} {elem} {x}, {}", self.lane(ty, second.trim(), i)?),
                None => format!("{head} {elem} {x}"),
            };
            out.push(self.emit(&rhs));
        }
        if matches!(op, "icmp" | "fcmp") {
            return self.gather(dst, &format!("<{n} x i1>"), &out);
        }
        self.gather(dst, ty, &out)
    }
}

fn arithmetic(op: &str) -> bool {
    matches!(op, "add" | "sub" | "mul" | "and" | "or" | "xor" | "shl" | "lshr" | "ashr" | "udiv" | "urem" | "sdiv" | "srem"
        | "fadd" | "fsub" | "fmul" | "fdiv" | "frem")
}

fn cast(op: &str) -> bool {
    matches!(op, "zext" | "sext" | "trunc" | "fpext" | "fptrunc" | "fptosi" | "fptoui" | "sitofp" | "uitofp")
}

const FLAGS: [&str; 8] = ["fast", "nnan", "ninf", "nsz", "arcp", "contract", "afn", "reassoc"];

/// Functions of LLVM whose result in a lane depends on the same lane of the operands alone.
fn per_lane(op: &str) -> bool {
    matches!(op, "umin" | "umax" | "smin" | "smax" | "uadd.sat" | "usub.sat" | "sadd.sat" | "ssub.sat" | "abs" | "ctpop"
        | "ctlz" | "cttz" | "bitreverse" | "bswap" | "fshl" | "fshr" | "fabs" | "minnum" | "maxnum" | "fmuladd")
}

/// Exact functions that Metal has under the same name; the emitter takes only that one.
fn rounding(op: &str) -> bool {
    matches!(op, "floor" | "ceil" | "trunc" | "rint" | "fma")
}

/// Whether the text calls a function that is taken apart at every number of lanes.
fn has_call(text: &str) -> bool {
    text.match_indices("@llvm.").any(|(at, prefix)| {
        let name = &text[at + prefix.len()..];
        name.starts_with("vector.reduce.") || name.split_once('.').is_some_and(|(op, _)| rounding(op))
    })
}

/// Whether the text names a vector of more than four lanes.
fn has_long(text: &str) -> bool {
    text.match_indices('<').any(|(at, _)| {
        let rest = &text[at + 1..];
        let digits = rest.bytes().take_while(u8::is_ascii_digit).count();
        rest[digits..].starts_with(" x ") && rest[..digits].parse::<usize>().is_ok_and(|n| n > 4)
    })
}

pub(super) fn lower(ll: &str) -> Cow<'_, str> {
    if !(has_long(ll) || has_call(ll)) || ll.contains("%air.lane.t") {
        return Cow::Borrowed(ll);
    }
    let mut b = Builder::default();
    let mut changed = false;
    for line in ll.split_inclusive('\n') {
        let before = b.text.len();
        if line.starts_with("  ") && (has_long(line) || has_call(line)) {
            let next = b.next;
            if b.instruction(instruction_without_attachments(line).trim()).is_some() {
                changed = true;
                continue;
            }
            b.text.truncate(before);
            b.next = next;
        }
        b.text.push_str(line);
    }
    if changed {
        let name = |line: &str| line.split_once('@').and_then(|(_, f)| f.split_once('(')).map(|(f, _)| f.to_owned());
        let declared = ll.lines().filter(|line| line.starts_with("declare ")).filter_map(name).collect::<BTreeSet<_>>();
        for line in b.declarations.iter().filter(|line| name(line).is_none_or(|f| !declared.contains(&f))) {
            writeln!(b.text, "{line}").unwrap();
        }
        Cow::Owned(b.text)
    } else {
        Cow::Borrowed(ll)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(body: &str) -> String {
        lower(&format!("define void @f(ptr %p) {{\n{body}\n  ret void\n}}\n")).into_owned()
    }

    #[test]
    fn operations_on_long_vectors_go_lane_by_lane() {
        for (n, e) in [(5, "i32"), (8, "i16"), (16, "i8"), (8, "i64"), (32, "i8")] {
            let v = format!("<{n} x {e}>");
            for (line, whole) in [
                (format!("icmp slt {v} %a, %b"), "icmp slt <"),
                (format!("select <{n} x i1> %a, {v} %b, {v} zeroinitializer"), "select <"),
                (format!("srem {v} %a, splat ({e} 3)"), "srem <"),
                (format!("sdiv exact {v} %a, %b"), "sdiv exact <"),
                (format!("or <{n} x i1> %a, %b"), "or <"),
                (format!("sitofp {v} %a to <{n} x float>"), "sitofp <"),
                (format!("fcmp nnan olt <{n} x float> %a, %b"), "fcmp nnan olt <"),
                (format!("fneg fast <{n} x half> %a"), "fneg fast <"),
            ] {
                let out = run(&format!("  %r = {line}, !tbaa !1"));
                let one = whole.trim_end_matches('<');
                assert!(!out.contains(whole), "{out}");
                assert_eq!(out.matches(&format!("= {one}")).count(), n, "{out}");
                assert_eq!(out.matches("  %r = insertelement <").count(), 1, "{out}");
            }
        }
    }

    #[test]
    fn calls_on_long_vectors_go_lane_by_lane() {
        let out = run("  %r = tail call <8 x i16> @llvm.ctlz.v8i16(<8 x i16> noundef %a, i1 false) #1");
        assert_eq!(out.matches("call i16 @llvm.ctlz.i16(i16 %air.lane.t").count(), 8, "{out}");
        assert!(out.contains(", i1 false)") && out.contains("declare i16 @llvm.ctlz.i16(i16, i1)\n"), "{out}");
        let out = run("  %r = call nnan <2 x half> @llvm.floor.v2f16(<2 x half> %a)");
        assert_eq!(out.matches("call nnan half @air.floor.f16(half %air.lane.t").count(), 2, "{out}");
        let out = run("  %r = call float @llvm.fma.f32(float %a, float 2.0, float %b)");
        assert!(out.contains("  %r = call float @air.fma.f32(float %a, float 2.0, float %b)\n"), "{out}");
        let short = "  %r = call <4 x i32> @llvm.umin.v4i32(<4 x i32> %a, <4 x i32> %b)";
        assert!(run(short).contains(short));
    }

    #[test]
    fn a_reduction_folds_the_lanes_from_the_first() {
        let out = run("  %r = call i32 @llvm.vector.reduce.add.v3i32(<3 x i32> %a)");
        assert!(out.contains("  %r = add i32 %air.lane.t2, %air.lane.t3\n"), "{out}");
        let out = run("  %r = call i8 @llvm.vector.reduce.smin.v2i8(<2 x i8> <i8 1, i8 %a>)");
        assert!(out.contains("  %r = call i8 @llvm.smin.i8(i8 1, i8 %a)\n"), "{out}");
        let out = run("  %r = call reassoc float @llvm.vector.reduce.fadd.v2f32(float %s, <2 x float> %a)");
        assert!(out.contains("= fadd reassoc float %s, %air.lane.t0\n"), "{out}");
        for (op, bool_op) in [("add", "xor"), ("mul", "and"), ("umin", "and"), ("smin", "or"), ("smax", "and"), ("or", "or")] {
            let out = run(&format!("  %r = call i1 @llvm.vector.reduce.{op}.v2i1(<2 x i1> %a)"));
            assert!(out.contains(&format!("  %r = {bool_op} i1 %air.lane.t0, %air.lane.t1\n")), "{out}");
        }
        let named = "  %r = add i32 %\"a @llvm.vector.reduce.add.v2i32(<2 x i32> <i32 3, i32 4>)\", 5";
        assert!(run(named).contains(named));
        let unknown = "  %r = call float @llvm.vector.reduce.fminimum.v2f32(<2 x float> %a)";
        assert!(run(unknown).contains(unknown));
    }

    #[test]
    fn a_mask_becomes_a_number_with_lane_zero_lowest() {
        let out = run("  %r = bitcast <8 x i1> %a to i8");
        assert!(out.contains("shl i8 %air.lane.t1, 0") && out.contains(", 7\n"), "{out}");
        assert!(out.contains("  %r = or i8 "), "{out}");
    }

    #[test]
    fn short_vectors_and_operations_of_the_emitter_stay() {
        for body in [
            "  %r = icmp slt <4 x i32> %a, %b",
            "  %r = add nsw <8 x i16> %a, %b",
            "  %r = shufflevector <8 x i16> %a, <8 x i16> %b, <4 x i32> <i32 1, i32 9, i32 3, i32 4>",
            "  %r = select i1 %c, <8 x i16> %a, <8 x i16> %b",
            "  %r = bitcast <8 x i16> %a to <4 x i32>",
        ] {
            assert!(run(body).contains(body), "{body}");
        }
    }
}

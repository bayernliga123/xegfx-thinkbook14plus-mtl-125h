//! Legalize AIR integers before native type resolution. Keep the original name for
//! the low piece so numbered values and forward references (including phis) survive.

use super::lex::{instruction_without_attachments, split_top_level, split_top_level_whitespace};
use std::borrow::Cow;
use std::fmt::Write;

type Pieces = Vec<(u32, String)>;

fn widths(bits: u32) -> Vec<u32> {
    let mut out = vec![32; (bits / 32) as usize];
    match bits % 32 {
        0 => {}
        24 => out.extend([16, 8]),
        tail => out.push(tail),
    }
    out
}

fn name(base: &str, i: usize) -> String {
    if i == 0 {
        base.to_owned()
    } else {
        format!("%air.wide.{i}.{}", &base[1..])
    }
}

fn local(s: &str) -> bool {
    s.starts_with('%')
        && s.len() > 1
        && s[1..]
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"._-$".contains(&b))
}

fn pieces(bits: u32, value: &str) -> Option<Pieces> {
    let sizes = widths(bits);
    if local(value) || matches!(value, "undef" | "poison") {
        return Some(
            sizes
                .into_iter()
                .enumerate()
                .map(|(i, n)| {
                    let v = if local(value) {
                        name(value, i)
                    } else {
                        value.into()
                    };
                    (n, v)
                })
                .collect(),
        );
    }
    if let Some(list) = value.strip_prefix('<') {
        let mut out = Pieces::new();
        for lane in split_top_level(list.strip_suffix('>')?, ',') {
            let (ty, value) = typed(lane)?;
            out.extend(pieces(wide(ty)?, value)?);
        }
        return (out.len() == sizes.len()).then_some(out);
    }
    let value = match value {
        "zeroinitializer" => "0",
        _ => value,
    };
    let digits = value.strip_prefix('-').unwrap_or(value);
    if digits.is_empty() {
        return None;
    }
    // Accumulate modulo 2^N directly in the destination radix, including short tails.
    let mut words = vec![0u64; sizes.len()];
    for digit in digits.chars() {
        let mut carry = u64::from(digit.to_digit(10)?);
        for (word, &n) in words.iter_mut().zip(&sizes) {
            let next = *word * 10 + carry;
            *word = next & ((1 << n) - 1);
            carry = next >> n;
        }
    }
    if value.starts_with('-') {
        let mut carry = 1;
        for (word, &n) in words.iter_mut().zip(&sizes) {
            let next = (1u64 << n) - 1 - *word + carry;
            *word = next & ((1 << n) - 1);
            carry = next >> n;
        }
    }
    Some(
        sizes
            .into_iter()
            .zip(words.iter().map(u64::to_string))
            .collect(),
    )
}

#[derive(Default)]
struct Builder {
    text: String,
    next: usize,
}

impl Builder {
    fn emit(&mut self, rhs: String) -> String {
        let id = format!("%air.wide.t{}", self.next);
        self.next += 1;
        writeln!(self.text, "  {id} = {rhs}").unwrap();
        id
    }

    // Read consecutive bit ranges. A negative start inserts low zeroes. Each
    // fragment ends at a source or destination boundary, so no mask is needed.
    fn repack(&mut self, src: &Pieces, sizes: &[u32], mut start: i64, signed: bool) -> Pieces {
        let mut at = 0;
        let mut sign = None;
        let mut out = Vec::new();
        for &n in sizes {
            let mut filled = 0;
            let mut result = None;
            while filled < n {
                if start < 0 {
                    let zeros = (n - filled).min((-start) as u32);
                    filled += zeros;
                    start += i64::from(zeros);
                    continue;
                }
                let (bits, value) = match src.get(at) {
                    Some((bits, v)) => (*bits, v),
                    None if signed => {
                        let v = sign.get_or_insert_with(|| {
                            let (b, last) = src.last().unwrap();
                            let top = if *b == 1 {
                                last.clone()
                            } else {
                                self.emit(format!("ashr i{b} {last}, {}", b - 1))
                            };
                            match *b {
                                32 => top,
                                64 => self.emit(format!("trunc i64 {top} to i32")),
                                _ => self.emit(format!("sext i{b} {top} to i32")),
                            }
                        });
                        (32, &*v)
                    }
                    None => break,
                };
                if start >= i64::from(bits) {
                    start -= i64::from(bits);
                    at += 1;
                    continue;
                }
                let take = (bits - start as u32).min(n - filled);
                let mut v = value.clone();
                if start != 0 {
                    v = self.emit(format!("lshr i{bits} {v}, {start}"));
                }
                if bits != n {
                    let op = if bits < n { "zext" } else { "trunc" };
                    v = self.emit(format!("{op} i{bits} {v} to i{n}"));
                }
                if filled != 0 {
                    v = self.emit(format!("shl i{n} {v}, {filled}"));
                }
                result = Some(match result {
                    None => v,
                    Some(prev) => self.emit(format!("or i{n} {prev}, {v}")),
                });
                start += i64::from(take);
                filled += take;
            }
            out.push((n, result.unwrap_or_else(|| "0".into())));
        }
        out
    }

    fn arithmetic(&mut self, op: &str, a: &Pieces, b: &Pieces) -> Pieces {
        let mut carry = None;
        let mut out = Vec::new();
        for (i, ((n, x), (_, y))) in a.iter().zip(b).enumerate() {
            let last = i + 1 == a.len();
            let partial = self.emit(format!("{op} i{n} {x}, {y}"));
            let overflow = |this: &mut Self, lhs: &str, rhs: &str, sum: &str| {
                let (l, r) = if op == "add" { (sum, lhs) } else { (lhs, rhs) };
                this.emit(format!("icmp ult i{n} {l}, {r}"))
            };
            let mut next = (!last).then(|| overflow(self, x, y, &partial));
            let mut result = partial;
            if let Some(c) = carry {
                let bit = self.emit(format!("zext i1 {c} to i{n}"));
                let sum = self.emit(format!("{op} i{n} {result}, {bit}"));
                if let Some(first) = next {
                    let second = overflow(self, &result, &bit, &sum);
                    next = Some(self.emit(format!("or i1 {first}, {second}")));
                }
                result = sum;
            }
            carry = next;
            out.push((*n, result));
        }
        out
    }

    fn compare(&mut self, pred: &str, a: &Pieces, b: &Pieces) -> String {
        let mut result = None;
        for (i, ((n, x), (_, y))) in a.iter().zip(b).enumerate() {
            // Only the highest piece holds the sign.
            let pred = match pred.strip_prefix('s') {
                Some(order) if i + 1 != a.len() => format!("u{order}"),
                _ => pred.to_owned(),
            };
            let here = self.emit(format!("icmp {pred} i{n} {x}, {y}"));
            result = Some(match result {
                None => here,
                Some(low) if pred == "eq" => self.emit(format!("and i1 {here}, {low}")),
                Some(low) if pred == "ne" => self.emit(format!("or i1 {here}, {low}")),
                Some(low) => {
                    let same = self.emit(format!("icmp eq i{n} {x}, {y}"));
                    self.emit(format!("select i1 {same}, i1 {low}, i1 {here}"))
                }
            });
        }
        result.unwrap()
    }

    fn select(&mut self, cond: &str, a: &Pieces, b: &Pieces) -> Pieces {
        a.iter()
            .zip(b)
            .map(|((n, x), (_, y))| {
                let v = self.emit(format!("select i1 {cond}, i{n} {x}, i{n} {y}"));
                (*n, v)
            })
            .collect()
    }

    // School multiplication in 32-bit words, modulo the width.
    fn product(&mut self, bits: u32, a: &Pieces, b: &Pieces) -> Pieces {
        let words = vec![32; bits.div_ceil(32) as usize];
        let extended = |this: &mut Self, v: &Pieces| {
            let v = this.repack(v, &words, 0, false);
            v.iter().map(|(_, v)| this.emit(format!("zext i32 {v} to i64"))).collect::<Vec<_>>()
        };
        let (a, b) = (extended(self, a), extended(self, b));
        let mut sum = vec!["0".to_owned(); words.len()];
        for (i, x) in a.iter().enumerate() {
            let mut carry = "0".to_owned();
            for (j, y) in b[..words.len() - i].iter().enumerate() {
                // (2^32 - 1)^2 + 2 * (2^32 - 1) still fits in 64 bits.
                let part = self.emit(format!("mul i64 {x}, {y}"));
                let part = self.emit(format!("add i64 {part}, {}", sum[i + j]));
                let part = self.emit(format!("add i64 {part}, {carry}"));
                sum[i + j] = self.emit(format!("and i64 {part}, 4294967295"));
                carry = self.emit(format!("lshr i64 {part}, 32"));
            }
        }
        let sum = sum
            .into_iter()
            .map(|v| (32, self.emit(format!("trunc i64 {v} to i32"))))
            .collect::<Pieces>();
        self.repack(&sum, &widths(bits), 0, false)
    }

    fn shift(&mut self, op: &str, bits: u32, mut a: Pieces, by: &str) -> Option<Pieces> {
        let sizes = widths(bits);
        let offset = |s: u32| {
            if op == "shl" {
                -i64::from(s)
            } else {
                i64::from(s)
            }
        };
        if let Ok(s) = by.parse::<u32>() {
            return (s < bits).then(|| self.repack(&a, &sizes, offset(s), op == "ashr"));
        }
        // A defined shift count fits the low word. Bound expansion of variable shifts.
        if !local(by) || bits > 256 {
            return None;
        }
        let count = self.emit(format!("freeze i32 {by}"));
        let mut step = 1;
        while step < bits {
            let bit = self.emit(format!("and i32 {count}, {step}"));
            let test = self.emit(format!("icmp ne i32 {bit}, 0"));
            let shifted = self.repack(&a, &sizes, offset(step), op == "ashr");
            a = self.select(&test, &shifted, &a);
            step *= 2;
        }
        Some(a)
    }
}

fn integer(ty: &str) -> Option<u32> {
    let n = ty.strip_prefix('i')?.parse().ok()?;
    (matches!(n, 1 | 8 | 16 | 32 | 64) || (65..=8_388_608).contains(&n) && n % 8 == 0)
        .then_some(n)
}

/// L and W of `<L x iW>` with W above 64. Such a vector is one integer of L * W bits with lane 0 lowest, as in memory.
/// W is a whole number of words, so each lane begins at a piece of its own.
fn lanes(ty: &str) -> Option<(usize, u32)> {
    let (count, elem) = ty.strip_prefix('<')?.strip_suffix('>')?.split_once(" x ")?;
    Some((count.parse().ok()?, integer(elem).filter(|&n| n > 64 && n % 32 == 0)?))
}

fn wide(ty: &str) -> Option<u32> {
    match lanes(ty) {
        Some((count, n)) => n.checked_mul(count as u32),
        None => integer(ty).filter(|&n| n > 64),
    }
}

/// A type and the value behind it.
fn typed(s: &str) -> Option<(&str, &str)> {
    let s = s.trim();
    let end = if s.starts_with('<') { s.find('>')? + 1 } else { s.find(' ')? };
    Some((&s[..end], s[end..].trim()))
}

fn vector(ty: &str, total: u32) -> Option<(&str, u32, usize)> {
    let (lanes, elem) = ty.strip_prefix('<')?.strip_suffix('>')?.split_once(" x ")?;
    let lanes = lanes.parse::<u32>().ok()?;
    let bits = match elem {
        "half" => 16,
        "float" => 32,
        "double" => 64,
        _ => integer(elem).filter(|&n| n <= 64)?,
    };
    (lanes.checked_mul(bits)? == total).then_some((elem, bits, lanes as usize))
}

impl Builder {
    fn bind(&mut self, dst: &str, values: Pieces) {
        for (i, (n, v)) in values.into_iter().enumerate() {
            let id = name(dst, i);
            writeln!(self.text, "  {id} = or i{n} {v}, 0").unwrap();
        }
    }

    fn cast(&mut self, dst: &str, op: &str, rest: &str) -> Option<()> {
        let args = split_top_level_whitespace(rest);
        let &[from, value, "to", to] = args.as_slice() else {
            return None;
        };
        if op != "bitcast" && from.starts_with('<') {
            let count = lanes(from).or_else(|| lanes(to))?.0;
            let elem = |ty: &str| {
                let (n, elem) = ty.strip_prefix('<')?.strip_suffix('>')?.split_once(" x ")?;
                integer(elem).filter(|&bits| n.parse() == Ok(count) && (bits <= 64 || bits % 32 == 0))
            };
            let (a, b) = (elem(from)?, elem(to)?);
            if a == b || (op == "trunc") != (a > b) {
                return None;
            }
            let mut out = Pieces::new();
            for i in 0..count {
                let src = if a > 64 {
                    pieces(wide(from)?, value)?.chunks(a as usize / 32).nth(i)?.to_vec()
                } else {
                    vec![(a, self.emit(format!("extractelement {from} {value}, i32 {i}")))]
                };
                let sizes = if b > 64 { widths(b) } else { vec![b] };
                out.extend(self.repack(&src, &sizes, 0, op == "sext"));
            }
            if b > 64 {
                self.bind(dst, out);
            } else {
                self.gather(dst, to, out);
            }
        } else if op != "bitcast" {
            let (a, b) = (integer(from)?, integer(to)?);
            if a.max(b) <= 64 || a == b || (op == "trunc") != (a > b) {
                return None;
            }
            let src = if a > 64 {
                pieces(a, value)?
            } else {
                vec![(a, value.to_owned())]
            };
            let sizes = if b > 64 { widths(b) } else { vec![b] };
            let values = self.repack(&src, &sizes, 0, op == "sext");
            self.bind(dst, values);
        } else if let (Some(a), Some(b)) = (wide(from), wide(to)) {
            if a != b {
                return None;
            }
            let values = self.repack(&pieces(a, value)?, &widths(b), 0, false);
            self.bind(dst, values);
        } else if let Some(bits) = wide(to) {
            let (elem, n, count) = vector(from, bits)?;
            let mut src = Vec::new();
            for i in 0..count {
                let mut v = self.emit(format!("extractelement {from} {value}, i32 {i}"));
                if !elem.starts_with('i') {
                    v = self.emit(format!("bitcast {elem} {v} to i{n}"));
                }
                src.push((n, v));
            }
            let values = self.repack(&src, &widths(bits), 0, false);
            self.bind(dst, values);
        } else {
            let bits = wide(from)?;
            let (_, n, count) = vector(to, bits)?;
            let src = pieces(bits, value)?;
            let lanes = self.repack(&src, &vec![n; count], 0, false);
            self.gather(dst, to, lanes);
        }
        Some(())
    }

    // A vector of narrow lanes out of their bits.
    fn gather(&mut self, dst: &str, ty: &str, values: Pieces) {
        let elem = ty.trim_end_matches('>').rsplit(' ').next().unwrap_or_default();
        let count = values.len();
        let mut prev = "poison".to_owned();
        for (i, (n, mut v)) in values.into_iter().enumerate() {
            if !elem.starts_with('i') {
                v = self.emit(format!("bitcast i{n} {v} to {elem}"));
            }
            let rhs = format!("insertelement {ty} {prev}, {elem} {v}, i32 {i}");
            if i + 1 == count {
                writeln!(self.text, "  {dst} = {rhs}").unwrap();
            } else {
                prev = self.emit(rhs);
            }
        }
    }

    // Lanes taken out of a vector of wide integers, put in, or put in another order.
    fn lane_access(&mut self, dst: &str, op: &str, rest: &str) -> Option<()> {
        let args = split_top_level(rest, ',');
        let (ty, value) = typed(args.first()?)?;
        let (count, bits) = lanes(ty)?;
        let words = bits as usize / 32;
        let value = pieces(wide(ty)?, value)?;
        let mut out = Pieces::new();
        if op == "shufflevector" {
            let &[_, other, mask] = args.as_slice() else {
                return None;
            };
            let (other_ty, other) = typed(other)?;
            let (mask_ty, mask) = typed(mask)?;
            let both = [value, pieces(wide(other_ty)?, other)?].concat();
            let picked = match mask.strip_prefix('<') {
                Some(mask) => split_top_level(mask.strip_suffix('>')?, ',')
                    .into_iter()
                    .map(|lane| match typed(lane)?.1 {
                        "undef" | "poison" => Some(0),
                        lane => lane.parse::<usize>().ok(),
                    })
                    .collect::<Option<Vec<_>>>()?,
                None if matches!(mask, "zeroinitializer" | "undef" | "poison") => {
                    vec![0; mask_ty.strip_prefix('<')?.split_once(" x ")?.0.parse().ok()?]
                }
                None => return None,
            };
            for lane in picked {
                out.extend_from_slice(both.chunks(words).nth(lane)?);
            }
            self.bind(dst, out);
            return Some(());
        }
        let (index_ty, index) = typed(args.last()?)?;
        let at = index.parse::<usize>().ok();
        if at.is_none() && !local(index) || at.is_some_and(|at| at >= count) {
            return None;
        }
        let chosen =
            |this: &mut Self, i: usize| this.emit(format!("icmp eq {index_ty} {index}, {i}"));
        if op == "extractelement" {
            out = value[at.unwrap_or(0) * words..][..words].to_vec();
            for i in 1..if at.is_none() { count } else { 0 } {
                let here = chosen(self, i);
                out = self.select(&here, &value[i * words..][..words].to_vec(), &out);
            }
        } else {
            let (lane_ty, lane) = typed(args.get(1)?)?;
            let lane = pieces(wide(lane_ty)?, lane)?;
            for (i, old) in value.chunks(words).enumerate() {
                match at {
                    Some(at) if at == i => out.extend_from_slice(&lane),
                    Some(_) => out.extend_from_slice(old),
                    None => {
                        let here = chosen(self, i);
                        out.extend(self.select(&here, &lane, &old.to_vec()));
                    }
                }
            }
        }
        self.bind(dst, out);
        Some(())
    }

    fn memory(&mut self, dst: Option<&str>, rest: &str) -> Option<()> {
        let args = split_top_level(rest, ',');
        let &[first, ptr, alignment] = args.as_slice() else {
            return None;
        };
        let align = alignment.strip_prefix("align ")?.parse::<u64>().ok()?;
        if !align.is_power_of_two() {
            return None;
        }
        let (space, base) = ptr.rsplit_once(' ')?;
        if space != "ptr" {
            space
                .strip_prefix("ptr addrspace(")?
                .strip_suffix(')')?
                .parse::<u32>()
                .ok()?;
        }
        let values = match dst {
            Some(id) => pieces(wide(first)?, id)?,
            None => {
                let (ty, value) = typed(first)?;
                pieces(wide(ty)?, value)?
            }
        };
        let mut offset = 0u64;
        for (n, v) in values {
            let (p, a) = if offset == 0 {
                (base.to_owned(), align)
            } else {
                let gep = self.emit(format!("getelementptr i8, {ptr}, i64 {offset}"));
                (gep, align.min(1 << offset.trailing_zeros()))
            };
            if dst.is_some() {
                writeln!(self.text, "  {v} = load i{n}, {space} {p}, align {a}").unwrap();
            } else {
                writeln!(self.text, "  store i{n} {v}, {space} {p}, align {a}").unwrap();
            }
            offset += u64::from(n / 8);
        }
        Some(())
    }

    fn phi(&mut self, dst: &str, bits: u32, rest: &str) -> Option<()> {
        let mut incoming = Vec::new();
        for arm in split_top_level(rest, ',') {
            let (v, label) = arm.strip_prefix('[')?.strip_suffix(']')?.split_once(',')?;
            incoming.push((pieces(bits, v.trim())?, label.trim()));
        }
        for (i, n) in widths(bits).into_iter().enumerate() {
            let id = name(dst, i);
            let pairs = incoming
                .iter()
                .map(|(v, label)| format!("[ {}, {label} ]", v[i].1))
                .collect::<Vec<_>>()
                .join(", ");
            writeln!(self.text, "  {id} = phi i{n} {pairs}").unwrap();
        }
        Some(())
    }

    fn instruction(&mut self, line: &str) -> Option<()> {
        if let Some(rest) = line.strip_prefix("store ") {
            return self.memory(None, rest);
        }
        let (dst, rhs) = line.split_once(" = ")?;
        if !local(dst) {
            return None;
        }
        let (op, mut rest) = rhs.split_once(' ')?;
        while let Some(("nuw" | "nsw" | "disjoint" | "exact" | "nneg", tail)) = rest.split_once(' ')
        {
            rest = tail;
        }
        match op {
            "load" => return self.memory(Some(dst), rest),
            "bitcast" | "zext" | "sext" | "trunc" => return self.cast(dst, op, rest),
            "extractelement" | "insertelement" | "shufflevector" => {
                return self.lane_access(dst, op, rest)
            }
            "select" => {
                let args = split_top_level(rest, ',');
                let &[cond, left, right] = args.as_slice() else {
                    return None;
                };
                let (cond_ty, cond) = typed(cond)?;
                let (ty, x) = typed(left)?;
                let y = right.strip_prefix(ty)?.strip_prefix(' ')?;
                let n = wide(ty)?;
                let (x, y) = (pieces(n, x)?, pieces(n, y)?);
                let mut values = Pieces::new();
                if cond_ty == "i1" {
                    let cond = self.emit(format!("freeze i1 {cond}"));
                    values = self.select(&cond, &x, &y);
                } else {
                    let words = lanes(ty)?.1 as usize / 32;
                    for (i, (x, y)) in x.chunks(words).zip(y.chunks(words)).enumerate() {
                        let bit = self.emit(format!("extractelement {cond_ty} {cond}, i32 {i}"));
                        let bit = self.emit(format!("freeze i1 {bit}"));
                        values.extend(self.select(&bit, &x.to_vec(), &y.to_vec()));
                    }
                }
                self.bind(dst, values);
                return Some(());
            }
            _ => {}
        }
        let mut pred = "";
        if op == "icmp" {
            (pred, rest) = rest.split_once(' ')?;
        }
        let (ty, args) = typed(rest)?;
        let bits = wide(ty)?;
        if op == "phi" {
            return self.phi(dst, bits, args);
        }
        if op == "freeze" {
            for (i, (n, v)) in pieces(bits, args)?.iter().enumerate() {
                let id = name(dst, i);
                writeln!(self.text, "  {id} = freeze i{n} {v}").unwrap();
            }
            return Some(());
        }
        let args = split_top_level(args, ',');
        let &[left, right] = args.as_slice() else {
            return None;
        };
        let a = pieces(bits, left)?;
        // Each lane of a vector is an operation of its own.
        let (count, width) = lanes(ty).unwrap_or((1, bits));
        let words = a.len() / count;
        let mut out = Pieces::new();
        if matches!(op, "lshr" | "ashr" | "shl") {
            if !ty.starts_with('<') {
                let result = self.shift(op, bits, a, right)?;
                self.bind(dst, result);
                return Some(());
            }
            let by = pieces(bits, right)?;
            for (a, by) in a.chunks(words).zip(by.chunks(words)) {
                // A count that needs more than the low word is poison.
                out.extend(self.shift(op, width, a.to_vec(), &by[0].1)?);
            }
            self.bind(dst, out);
            return Some(());
        }
        let b = pieces(bits, right)?;
        if matches!(op, "and" | "or" | "xor") {
            for (i, ((n, x), (_, y))) in a.iter().zip(b).enumerate() {
                let id = name(dst, i);
                writeln!(self.text, "  {id} = {op} i{n} {x}, {y}").unwrap();
            }
            return Some(());
        }
        for (a, b) in a.chunks(words).zip(b.chunks(words)) {
            let (a, b) = (a.to_vec(), b.to_vec());
            match op {
                "add" | "sub" => out.extend(self.arithmetic(op, &a, &b)),
                "mul" => out.extend(self.product(width, &a, &b)),
                "icmp" => {
                    let v = self.compare(pred, &a, &b);
                    out.push((1, v));
                }
                _ => return None,
            }
        }
        match op {
            "icmp" if ty.starts_with('<') => self.gather(dst, &format!("<{count} x i1>"), out),
            "icmp" => writeln!(self.text, "  {dst} = or i1 {}, false", out[0].1).unwrap(),
            _ => self.bind(dst, out),
        }
        Some(())
    }
}

fn has_wide(text: &str) -> bool {
    let bytes = text.as_bytes();
    text.match_indices('i').any(|(at, _)| {
        let tail = &bytes[at + 1..];
        if tail.len() < 2 || !tail[0].is_ascii_digit() || !tail[1].is_ascii_digit() {
            return false;
        }
        let ident = |b: &u8| b.is_ascii_alphanumeric() || b"%@._-$".contains(b);
        if at != 0 && ident(&bytes[at - 1]) {
            return false;
        }
        let len = tail.iter().take_while(|c| c.is_ascii_digit()).count();
        !tail.get(len).is_some_and(ident) && (len > 2 || &tail[..2] > b"64")
    })
}

// Keep a whole local record copy visible to emit_local_leaf_access. Splitting
// an i64 field in the middle would lose the typed access to that member.
fn local_record_copy(body: &str) -> Option<String> {
    let mut lines = body.lines().map(str::trim).filter(|s| has_wide(s));
    let load = lines.next()?;
    let store = lines.next()?;
    let (id, src) = load.split_once(" = load i128, ptr ")?;
    let dst = store
        .strip_prefix("store i128 ")?
        .strip_prefix(id)?
        .strip_prefix(", ptr ")?;
    if lines.next().is_some() || !local(id) {
        return None;
    }
    for ptr in [src, dst] {
        let (base, _) = ptr.split_once(", align ")?;
        let decl = format!("{base} = alloca ");
        let ty = body.lines().find_map(|s| s.trim().strip_prefix(&decl))?;
        if !ty.starts_with(['%', '{', '<']) {
            return None;
        }
    }
    let mut result = String::new();
    for line in body.split_inclusive('\n') {
        if line.trim() == load {
            result.push_str(&line.replacen("load i128,", "load <4 x i32>,", 1));
        } else if line.trim() == store {
            result.push_str(&line.replacen("store i128 ", "store <4 x i32> ", 1));
        } else {
            result.push_str(line);
        }
    }
    Some(result)
}

fn function(body: &str) -> Option<String> {
    if !has_wide(body) || body.contains("air.wide.") {
        return None;
    }
    if body.contains(" = load i128, ptr ") {
        if let Some(copy) = local_record_copy(body) {
            return Some(copy);
        }
    }
    let mut b = Builder::default();
    for line in body.split_inclusive('\n') {
        let code = instruction_without_attachments(line).trim();
        if has_wide(code) {
            let before = b.text.len();
            b.instruction(code)?;
            if has_wide(&b.text[before..]) {
                return None;
            }
        } else {
            b.text.push_str(line);
        }
    }
    Some(b.text)
}

pub(super) fn lower(ll: &str) -> Cow<'_, str> {
    if !has_wide(ll) || ll.contains("target datalayout = \"E") {
        return Cow::Borrowed(ll);
    }
    let mut out = String::new();
    let mut start = None;
    let mut at = 0;
    let mut copied = 0;
    for line in ll.split_inclusive('\n') {
        if line.trim_start().starts_with("define ") {
            start = Some(at);
        } else if super::lex::strip_comment(line).trim() == "}" {
            if let Some(begin) = start.take() {
                if let Some(body) = function(&ll[begin..at]) {
                    out.push_str(&ll[copied..begin]);
                    out.push_str(&body);
                    copied = at;
                }
            }
        }
        at += line.len();
    }
    if copied == 0 {
        Cow::Borrowed(ll)
    } else {
        out.push_str(&ll[copied..]);
        Cow::Owned(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(body: &str) -> String {
        let ll = format!("define void @f(ptr %p, i64 %x, i1 %c) {{\n{body}\n  ret void\n}}\n");
        let out = lower(&ll);
        assert!(!has_wide(&out), "{out}");
        assert_eq!(lower(&out), out);
        out.into_owned()
    }

    #[test]
    fn vectors_of_wide_integers_are_taken_apart() {
        for (count, bits) in [(2, 128), (3, 96), (4, 128), (2, 256)] {
            let (v, words) = (format!("<{count} x i{bits}>"), count * bits / 32);
            let mut body = format!(
                "  %w = load <{words} x i32>, ptr %p, align 4\n  %a = bitcast <{words} x i32> %w to {v}\n  %b = load {v}, ptr %p, align 4\n"
            );
            for (i, op) in ["add", "sub", "mul", "and", "or", "xor"].iter().enumerate() {
                body += &format!("  %o{i} = {op} {v} %a, %b\n");
            }
            for (i, pred) in ["eq", "ne", "ult", "ule", "ugt", "uge", "slt", "sle", "sgt", "sge"].iter().enumerate() {
                body += &format!("  %c{i} = icmp {pred} {v} %a, %b\n  %s{i} = select <{count} x i1> %c{i}, {v} %a, {v} zeroinitializer\n");
            }
            body += &format!(
                "  %e = extractelement {v} %a, i64 1\n  %n = trunc i64 %x to i32\n  %f = extractelement {v} %a, i32 %n\n  %g = insertelement {v} %b, i{bits} %e, i32 0\n  %h = insertelement {v} %g, i{bits} %f, i32 %n\n  %m = shufflevector {v} %h, {v} %a, <2 x i32> <i32 1, i32 {count}>\n  %t = trunc {v} %h to <{count} x i64>\n  %z = zext <{count} x i64> %t to {v}\n  store {v} %z, ptr %p, align 4\n  store <2 x i{bits}> %m, ptr %p, align 4"
            );
            run(&body);
        }
    }

    #[test]
    fn only_the_highest_piece_of_a_signed_comparison_is_signed() {
        let out = run("  %a = load i128, ptr %p, align 4\n  %r = icmp slt i128 %a, 5");
        assert_eq!(out.matches("icmp slt i32").count(), 1, "{out}");
        assert_eq!(out.matches("icmp ult i32").count(), 3, "{out}");
    }

    #[test]
    fn memory_bounds_offsets_and_alignment() {
        for space in [
            "ptr",
            "ptr addrspace(1)",
            "ptr addrspace(3)",
            "ptr addrspace(7)",
        ] {
            let ll = format!(
                "define void @f({space} %p) {{\n  %v = load i152, {space} %p, align 16, !tbaa !1\n  store i152 %v, {space} %p, align 16\n  ret void\n}}\n"
            );
            let out = lower(&ll);
            assert_eq!(out.matches(" = load ").count(), 6);
            assert_eq!(out.matches("  store ").count(), 6);
            assert_eq!(out.matches("align 16").count(), 4);
            assert_eq!(out.matches("align 4\n").count(), 4);
            assert_eq!(out.matches("align 2\n").count(), 2);
            assert!(out.contains(&format!("load i32, {space} %p, align 16")));
            for at in [4, 8, 12, 16, 18] {
                let address = format!("getelementptr i8, {space} %p, i64 {at}\n");
                assert_eq!(out.matches(&address).count(), 2);
            }
            assert!(out.contains("store i16 %air.wide.4.v,"));
            assert!(out.contains("store i8 %air.wide.5.v,"));
        }
    }

    #[test]
    fn constants_and_bitwise() {
        let out = run(
            "  %a = and i72 -1, 4294967296
  %b = or disjoint i72 %a, 1
  %d = xor i72 %b, -2361183241434822606848
  store i256 340282366920938463463374607431768211456, ptr %p, align 1",
        );
        assert!(out.contains("%a = and i32 4294967295, 0"));
        assert!(out.contains("and i32 4294967295, 1"));
        assert!(out.contains("or i8 %air.wide.2.a, 0"));
        assert!(out.contains("xor i8 %air.wide.2.b, 128"));
        assert_eq!(out.matches("store i32 1,").count(), 1);
        assert_eq!(out.matches("store i32 0,").count(), 7);
    }

    #[test]
    fn shifts_and_numeric_casts() {
        let out = run(
            "  %a = sext i64 %x to i88
  %b = shl i88 %a, 32
  %d = lshr i88 %b, 33
  %e = ashr i88 %d, 3
  %f = zext i88 %e to i128
  %g = shl i128 %f, %f
  %h = trunc i128 %g to i64
  %i = trunc i128 %g to i8
  %j = trunc i128 %g to i16
  %k = trunc i128 %g to i32",
        );
        assert!(out.contains("ashr i64 %x, 63"));
        assert!(out.contains("%air.wide.1.b = or i32 %a, 0"));
        assert!(out.contains("lshr i32 %air.wide.1.b, 1"));
        assert!(out.contains("ashr i8 %air.wide.3.d, 7"));
        assert!(out.contains("freeze i32 %f"));
        assert!(out.contains("shl i64"));
        for (id, n) in [("h", 64), ("i", 8), ("j", 16), ("k", 32)] {
            assert!(out.contains(&format!("%{id} = or i{n} ")));
        }
    }

    #[test]
    fn bitcast_uses_lane_width_not_vector_stride() {
        let out = run(
            "  %a = bitcast <3 x i64> zeroinitializer to i192
  %b = bitcast i192 %a to <12 x i16>
  %d = bitcast <12 x i16> %b to i192
  %e = bitcast i192 %d to <6 x float>",
        );
        assert_eq!(out.matches("extractelement <3 x i64>").count(), 3);
        assert_eq!(out.matches("insertelement <12 x i16>").count(), 12);
        assert_eq!(out.matches("extractelement <12 x i16>").count(), 12);
        assert_eq!(out.matches("to float").count(), 6);
        assert!(out.contains("%e = insertelement <6 x float>"));
    }

    #[test]
    fn carry_borrow_and_comparison() {
        for op in ["add", "sub"] {
            for pred in ["eq", "ne", "ult", "ugt"] {
                let out = run(&format!(
                    "  %a = zext i64 %x to i72\n  %b = {op} i72 %a, 1\n  %r = icmp {pred} i72 %a, %b"
                ));
                assert_eq!(out.matches(&format!(" = {op} i32 ")).count(), 3);
                assert_eq!(out.matches(&format!(" = {op} i8 ")).count(), 2);
                assert!(out.contains("or i1 "));
                assert!(out.contains(&format!("icmp {pred} i8 ")));
                assert!(out.contains("zext i1 "));
            }
        }
    }

    #[test]
    fn backedge_and_undefined_values() {
        let out = run(
            "entry:
  br label %loop
loop:
  %a = phi i80 [ undef, %entry ], [ %b, %loop ]
  %d = freeze i80 %a
  %b = select i1 %c, i80 %d, i80 poison
  br i1 %c, label %loop, label %exit
exit:",
        );
        assert_eq!(out.matches(" = phi i32 ").count(), 2);
        assert!(out.contains("phi i16 [ undef, %entry ], [ %air.wide.2.b, %loop ]"));
        assert!(out.contains("freeze i16 %air.wide.2.a"));
        assert_eq!(out.matches(" = select i1 ").count(), 3);
        assert!(out.contains(", i16 poison"));
    }

    #[test]
    fn preserve_typed_record_copy() {
        let out = run(
            "  %a = alloca { i64, float, i16 }, align 8
  %b = alloca { i64, float, i16 }, align 8
  %v = load i128, ptr %a, align 8
  store i128 %v, ptr %b, align 8",
        );
        assert!(out.contains("load <4 x i32>, ptr %a"));
        assert!(out.contains("store <4 x i32> %v, ptr %b"));
    }

    #[test]
    fn rollback_is_per_function() {
        for bad in [
            "store volatile i72 %v, ptr %p, align 1",
            "%a = load volatile i72, ptr %p, align 8",
            "store atomic i72 %v, ptr %p monotonic, align 16",
            "%a = load atomic i72, ptr %p acquire, align 16",
            "%a = udiv i72 %v, 3",
            "%a = trunc i72 %v to i67",
            "%a = lshr i72 %v, 72",
            "%a = srem i72 %v, 3",
            "call void @take(i72 %v)",
        ] {
            let f = format!(
                "define void @bad(ptr %p) {{\n  %v = load i72, ptr %p, align 1\n  {bad}\n  ret void\n}}\n"
            );
            let ll = format!("{f}define void @good() {{\n  %x = freeze i96 undef\n  ret void\n}}");
            let out = lower(&ll);
            assert!(out.starts_with(&f));
            assert!(out.contains("%x = freeze i32 undef"));
        }
        assert!(!has_wide("%a.i128 = add i32 %i96, 3"));
    }
}

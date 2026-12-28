//! The rewrite of native/arena.rs gives text, so the tests run that text: a small machine for the integer
//! instructions it is made of.

use super::super::arena::number_pointers;
use crate::fxhash::HashMap;

const HEAD: &str = r#"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-v96:128:128-v128:128:128"
declare i32 @air.atomic.local.and.u.i32(ptr addrspace(3), i32, i32, i32, i1)
declare i32 @air.atomic.local.or.u.i32(ptr addrspace(3), i32, i32, i32, i1)
"#;

fn rewritten(globals: &str, params: &str, body: &str) -> (String, bool) {
    let ll = format!("{HEAD}{globals}\ndefine void @k({params}) {{\n{body}\n}}\n");
    number_pointers(&ll).unwrap().expect("something to move")
}

fn split(text: &str) -> Vec<&str> {
    crate::native::split_instruction_operands(text).into_iter().map(str::trim).collect()
}

/// Memory by space; `%o` is device memory at 0x1000 and `%c` a constant buffer at 0x2000.
#[derive(Default)]
struct Machine {
    values: HashMap<String, u64>,
    memory: HashMap<(char, u64), u8>,
    /// Full-word stores and atomics into threadgroup memory.
    group_stores: usize,
    group_atomics: usize,
    branches: usize,
}

impl Machine {
    fn value(&self, text: &str) -> u64 {
        let word = text.rsplit(' ').next().unwrap();
        match word {
            "null" | "false" | "undef" => 0,
            "true" => 1,
            _ => self.values.get(word).copied().unwrap_or_else(|| {
                word.parse::<u64>().or_else(|_| word.parse::<i64>().map(|n| n as u64)).unwrap_or_else(|_| panic!("no value for `{text}`"))
            }),
        }
    }

    fn width(ty: &str) -> u64 {
        ty.trim_start_matches('i').split(' ').next().unwrap().parse().unwrap_or(64)
    }

    fn space(pointer: &str) -> char {
        pointer.strip_prefix("ptr addrspace(").map_or('0', |rest| if rest.starts_with(['1', '2']) && !pointer.contains("@") && !pointer.contains("%t.") { 'b' } else { rest.chars().next().unwrap() })
    }

    fn get(&self, space: char, at: u64, bytes: u64) -> u64 {
        (0..bytes).map(|i| u64::from(self.memory.get(&(space, at + i)).copied().unwrap_or(0xcd)) << (i * 8)).sum()
    }

    fn put(&mut self, space: char, at: u64, bytes: u64, value: u64) {
        for i in 0..bytes {
            self.memory.insert((space, at + i), (value >> (i * 8)) as u8);
        }
    }

    /// Table words live in their own space, so a pointer to them is marked by its high half.
    fn place(&self, pointer: &str) -> (char, u64) {
        let at = self.value(pointer);
        if at >> 60 == 8 { ('t', at & 0xffff_ffff) } else { (Self::space(pointer), at) }
    }

    fn run(&mut self, text: &str) {
        let mut lines: Vec<&str> = Vec::new();
        for line in text.lines() {
            if let Some((_, items)) = line.split_once("@nvmtl.arena.tables = internal addrspace(2) constant ") {
                let items = &items[items.find("] [").unwrap() + 3..items.rfind(']').unwrap()];
                for (i, item) in items.split(", ").enumerate() {
                    self.put('t', i as u64 * 4, 4, item[4..].parse().unwrap());
                }
            }
        }
        self.values.extend([("@nvmtl.arena.tables".into(), 8 << 60), ("@nvmtl.arena.group".into(), 0), ("%nvmtl.arena.thread".into(), 0)]);
        self.values.extend([("%o".into(), 0x1000), ("%c".into(), 0x2000)]);
        let start = text.lines().position(|l| l.starts_with("define ")).unwrap() + 1;
        lines.extend(text.lines().skip(start).take_while(|l| *l != "}").map(str::trim));
        let (mut at, mut block, mut from) = (0, "entry", "");
        for _ in 0..10_000 {
            let line = lines[at];
            at += 1;
            let go = |label: &str| lines.iter().position(|l| *l == format!("{}:", label.trim_start_matches("label %"))).unwrap();
            if let Some(label) = line.strip_suffix(':') {
                block = label;
                continue;
            }
            if line.starts_with("ret ") {
                return;
            }
            if let Some(target) = line.strip_prefix("br ") {
                let parts = split(target);
                from = block;
                at = go(if parts.len() == 1 { parts[0] } else {
                    self.branches += 1;
                    if self.value(parts[0]) & 1 != 0 { parts[1] } else { parts[2] }
                });
                continue;
            }
            if let Some(rest) = line.strip_prefix("store ") {
                let parts = split(rest);
                let (space, to) = self.place(parts[1]);
                self.group_stores += usize::from(space == '3');
                let value = self.value(parts[0]);
                self.put(space, to, Self::width(parts[0]) / 8, value);
                continue;
            }
            let (name, rhs) = line.split_once(" = ").unwrap_or_else(|| panic!("`{line}`"));
            let (op, rest) = rhs.split_once(' ').unwrap();
            let bits;
            let value = match op {
                "alloca" => continue,
                "phi" => {
                    bits = Self::width(rest);
                    let arm = rest.split('[').skip(1).find(|arm| arm.contains(&format!(" %{from} ")) || arm.contains(&format!(", %{from}]"))).unwrap_or_else(|| panic!("no arm of `{line}` for {from}"));
                    self.value(arm.split(',').next().unwrap().trim())
                }
                "getelementptr" => {
                    bits = 64;
                    let parts = split(rest.trim_start_matches("inbounds "));
                    let step = if parts[0] == "i8" { 1 } else { 4 };
                    self.value(parts[1]).wrapping_add(self.value(parts.last().unwrap()).wrapping_mul(step))
                }
                "load" => {
                    let parts = split(rest);
                    bits = Self::width(parts[0]);
                    let (space, at) = self.place(parts[1]);
                    self.get(space, at, bits / 8)
                }
                "call" => {
                    bits = 32;
                    self.group_atomics += 1;
                    let parts = split(&rest[rest.find('(').unwrap() + 1..rest.rfind(')').unwrap()]);
                    let (at, by) = (self.value(parts[0]), self.value(parts[1]));
                    let old = self.get('3', at, 4);
                    self.put('3', at, 4, if rest.contains(".and.") { old & by } else { old | by });
                    old
                }
                "zext" | "trunc" | "sext" | "ptrtoint" | "inttoptr" | "bitcast" => {
                    let (from, to) = rest.split_once(" to ").unwrap();
                    bits = Self::width(to);
                    let shift = 64 - Self::width(from);
                    if op == "sext" { ((self.value(from) << shift) as i64 >> shift) as u64 } else { self.value(from) }
                }
                "icmp" => {
                    bits = 1;
                    let parts = split(rest);
                    let (a, b) = (self.value(parts[0]), self.value(parts[1]));
                    u64::from(match rest.split(' ').next().unwrap() { "eq" => a == b, "ne" => a != b, "ult" => a < b, other => panic!("{other}") })
                }
                "select" => {
                    let parts = split(rest);
                    bits = Self::width(parts[1]);
                    self.value(parts[if self.value(parts[0]) & 1 != 0 { 1 } else { 2 }])
                }
                _ => {
                    let parts = split(rest);
                    bits = Self::width(parts[0]);
                    let (a, b) = (self.value(parts[0]), self.value(parts[1]));
                    match op {
                        "add" => a.wrapping_add(b),
                        "sub" => a.wrapping_sub(b),
                        "mul" => a.wrapping_mul(b),
                        "and" => a & b,
                        "or" => a | b,
                        "xor" => a ^ b,
                        "shl" => a << b,
                        "lshr" => a >> b,
                        _ => panic!("`{line}`"),
                    }
                }
            };
            self.values.insert(name.into(), value & (u64::MAX >> (64 - bits)));
        }
        panic!("the program does not end");
    }

    fn out(&self, word: u64) -> u64 {
        self.get('b', 0x1000 + word * 4, 4)
    }
}

fn run(globals: &str, params: &str, body: &str, c: u64) -> (Machine, String, bool) {
    let (text, addresses) = rewritten(globals, params, body);
    let mut m = Machine::default();
    m.put('b', 0x2000, 4, c);
    m.values.insert("%n".into(), c);
    m.run(&text);
    (m, text, addresses)
}

#[test]
fn variables_are_apart_and_aligned() {
    // A record with padding, a byte and a word: every member keeps its own bytes.
    let body = "entry:
  %b = alloca i8, align 1
  %r = alloca { i8, i32, i16 }, align 4
  %w = alloca <4 x i32>, align 16
  store i8 1, ptr %b, align 1
  %r1 = getelementptr inbounds { i8, i32, i16 }, ptr %r, i64 0, i32 1
  %r2 = getelementptr inbounds { i8, i32, i16 }, ptr %r, i64 0, i32 2
  store i8 2, ptr %r, align 4
  store i32 -3, ptr %r1, align 4
  store i16 4, ptr %r2, align 4
  %w3 = getelementptr inbounds <4 x i32>, ptr %w, i64 0, i32 %n
  store i32 5, ptr %w3, align 4
  %x = load i32, ptr %r1, align 4
  store i32 %x, ptr addrspace(1) %o, align 4
  %y = load i8, ptr %b, align 1
  %z = load i16, ptr %r2, align 4
  %y32 = zext i8 %y to i32
  %z32 = zext i16 %z to i32
  %yz = add i32 %y32, %z32
  %o1 = getelementptr i32, ptr addrspace(1) %o, i64 1
  store i32 %yz, ptr addrspace(1) %o1, align 4
  %o2 = getelementptr i32, ptr addrspace(1) %o, i64 2
  %a = ptrtoint ptr %w to i32
  store i32 %a, ptr addrspace(1) %o2, align 4
  ret void";
    let (m, text, addresses) = run("", "ptr addrspace(1) %o, i32 %n", body, 3);
    assert_eq!((m.out(0), m.out(1)), (0xffff_fffd, 5), "{text}");
    assert_eq!(m.out(2) % 16, 0, "{text}");
    assert!(!addresses, "no buffer address crosses memory");
}

#[test]
fn narrow_and_unaligned_accesses_leave_their_neighbours() {
    let body = "entry:
  %x = alloca [8 x i8], align 4
  %i = zext i32 %n to i64
  store i64 1234605616436508552, ptr %x, align 4
  %p = getelementptr inbounds [8 x i8], ptr %x, i64 0, i64 %i
  store i16 -21829, ptr %p, align 1
  %q = getelementptr inbounds i8, ptr %p, i64 -1
  %u = load i32, ptr %q, align 1
  store i32 %u, ptr addrspace(1) %o, align 4
  %o1 = getelementptr i32, ptr addrspace(1) %o, i64 1
  %h = getelementptr inbounds [8 x i8], ptr %x, i64 0, i64 4
  %v = load i32, ptr %h, align 4
  store i32 %v, ptr addrspace(1) %o1, align 4
  ret void";
    for n in 1..6u64 {
        let mut bytes = 0x1122_3344_5566_7788u64.to_le_bytes();
        bytes[n as usize] = 0xbb;
        bytes[n as usize + 1] = 0xaa;
        let word = |at: usize| u64::from(u32::from_le_bytes(bytes[at..at + 4].try_into().unwrap()));
        let (m, text, _) = run("", "ptr addrspace(1) %o, i32 %n", body, n);
        if n < 5 {
            assert_eq!(m.out(0), word(n as usize - 1), "{text}");
        }
        assert_eq!(m.out(1), word(4), "{text}");
    }
}

#[test]
fn a_stated_alignment_above_the_type_is_not_believed() {
    // `t.m1[i] = x` on a packed_uchar3 at offset 8 comes with `align 8`, whatever i is.
    let body = "entry:
  %x = alloca [4 x i8], align 8
  %i = zext i32 %n to i64
  store i32 0, ptr %x, align 8
  %p = getelementptr inbounds [4 x i8], ptr %x, i64 0, i64 %i
  store i8 -1, ptr %p, align 8
  %v = load i32, ptr %x, align 8
  store i32 %v, ptr addrspace(1) %o, align 4
  ret void";
    let (m, text, _) = run("", "ptr addrspace(1) %o, i32 %n", body, 2);
    assert_eq!(m.out(0), 0xff_0000, "{text}");
}

#[test]
fn a_narrow_threadgroup_store_touches_only_its_own_bits() {
    let globals = "@g = internal addrspace(3) global [8 x i8] undef, align 4\n@h = internal addrspace(3) global [2 x i32] undef, align 4";
    let body = "entry:
  %i = zext i32 %n to i64
  %p = getelementptr inbounds [8 x i8], ptr addrspace(3) @g, i64 0, i64 %i
  store i8 -86, ptr addrspace(3) %p, align 1
  store i32 7, ptr addrspace(3) @h, align 4
  %u = load i8, ptr addrspace(3) %p, align 1
  %v = zext i8 %u to i32
  store i32 %v, ptr addrspace(1) %o, align 4
  ret void";
    let (m, text, _) = run(globals, "ptr addrspace(1) %o, i32 %n", body, 6);
    assert_eq!(m.out(0), 0xaa, "{text}");
    assert_eq!((m.group_atomics, m.group_stores), (2, 1), "only the word may be stored as a word: {text}");
    let base = (0..64).find(|at| m.get('3', *at, 1) == 0xaa).unwrap();
    assert_eq!(m.get('3', base - 1, 1), 0xcd, "{text}");
    assert_eq!(m.get('3', base + 1, 1), 0xcd, "{text}");
}

#[test]
fn a_stored_pointer_and_a_null_walk_a_list() {
    let body = "entry:
  %a = alloca [3 x { i32, ptr }], align 8
  %a0n = getelementptr inbounds [3 x { i32, ptr }], ptr %a, i64 0, i64 0, i32 1
  %a1 = getelementptr inbounds [3 x { i32, ptr }], ptr %a, i64 0, i64 1
  %a1n = getelementptr inbounds { i32, ptr }, ptr %a1, i64 0, i32 1
  %a2 = getelementptr inbounds [3 x { i32, ptr }], ptr %a, i64 0, i64 2
  %a2n = getelementptr inbounds { i32, ptr }, ptr %a2, i64 0, i32 1
  store i32 100, ptr %a, align 8
  store i32 20, ptr %a1, align 8
  store i32 3, ptr %a2, align 8
  store ptr %a2, ptr %a0n, align 8
  store ptr null, ptr %a1n, align 8
  %last = icmp eq i32 %n, 0
  %rest = select i1 %last, ptr null, ptr %a1
  store ptr %rest, ptr %a2n, align 8
  br label %loop
loop:
  %p = phi ptr [ %a, %entry ], [ %next, %loop ]
  %s = phi i32 [ 0, %entry ], [ %s1, %loop ]
  %v = load i32, ptr %p, align 8
  %s1 = add i32 %s, %v
  %pn = getelementptr inbounds { i32, ptr }, ptr %p, i64 0, i32 1
  %next = load ptr, ptr %pn, align 8
  %end = icmp eq ptr %next, null
  br i1 %end, label %done, label %loop
done:
  store i32 %s1, ptr addrspace(1) %o, align 4
  ret void";
    for (n, want) in [(0, 103), (1, 123)] {
        let (m, text, _) = run("", "ptr addrspace(1) %o, i32 %n", body, n);
        assert_eq!(m.out(0), want, "{text}");
    }
}

const TABLES: &str = "@t = internal unnamed_addr addrspace(2) constant [4 x i32] [i32 13, i32 29, i32 43, i32 -67], align 4
@f = internal unnamed_addr addrspace(2) constant { float, i16, [2 x i8] } { float 1.500000e+00, i16 9, [2 x i8] c\"\\01\\02\" }, align 4";

#[test]
fn a_table_or_a_buffer_is_told_apart_by_the_address() {
    let body = "entry:
  %z = icmp eq i32 %n, 0
  %i = zext i32 %n to i64
  %p = getelementptr inbounds [4 x i32], ptr addrspace(2) @t, i64 0, i64 %i
  %q = select i1 %z, ptr addrspace(2) %c, ptr addrspace(2) %p
  %v = load i32, ptr addrspace(2) %q, align 4
  store i32 %v, ptr addrspace(1) %o, align 4
  ret void";
    for (n, want) in [(0, 0), (1, 29), (3, 0xffff_ffbd)] {
        let (m, text, addresses) = run(TABLES, "ptr addrspace(1) %o, ptr addrspace(2) %c, i32 %n", body, n);
        assert_eq!(m.out(0), want, "{text}");
        assert_eq!((m.branches, addresses), (1, true), "{text}");
    }
}

#[test]
fn a_choice_among_tables_needs_no_branch() {
    let body = "entry:
  %z = icmp eq i32 %n, 0
  %p = select i1 %z, ptr addrspace(2) @f, ptr addrspace(2) getelementptr inbounds ([4 x i32], ptr addrspace(2) @t, i64 0, i64 2)
  %v = load i32, ptr addrspace(2) %p, align 4
  store i32 %v, ptr addrspace(1) %o, align 4
  %q = getelementptr inbounds i8, ptr addrspace(2) %p, i64 4
  %w = load i32, ptr addrspace(2) %q, align 4
  %o1 = getelementptr i32, ptr addrspace(1) %o, i64 1
  store i32 %w, ptr addrspace(1) %o1, align 4
  ret void";
    for (n, want) in [(0, (0x3fc0_0000, 0x0201_0009)), (1, (43, 0xffff_ffbd))] {
        let (m, text, addresses) = run(TABLES, "ptr addrspace(1) %o, i32 %n", body, n);
        assert_eq!((m.out(0), m.out(1)), want, "{text}");
        assert_eq!((m.branches, addresses), (0, false), "{text}");
    }
}

#[test]
fn a_copy_moves_exactly_its_bytes() {
    let body = "entry:
  %x = alloca [12 x i8], align 4
  call void @llvm.memset.p0.i64(ptr align 4 %x, i8 17, i64 12, i1 false)
  call void @llvm.memcpy.p0.p2.i64(ptr align 4 %x, ptr addrspace(2) align 4 @f, i64 7, i1 false)
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) align 4 %o, ptr align 4 %x, i64 12, i1 false)
  ret void";
    let (m, text, _) = run(TABLES, "ptr addrspace(1) %o, i32 %n", body, 0);
    assert_eq!((m.out(0), m.out(1), m.out(2)), (0x3fc0_0000, 0x1101_0009, 0x1111_1111), "{text}");
}

#[test]
fn a_threadgroup_argument_joins_a_threadgroup_variable() {
    let globals = "@g = internal addrspace(3) global [4 x i32] undef, align 4";
    let body = "entry:
  %z = icmp eq i32 %n, 0
  store i32 5, ptr addrspace(3) %a, align 4
  store i32 6, ptr addrspace(3) @g, align 4
  %p = select i1 %z, ptr addrspace(3) %a, ptr addrspace(3) @g
  %v = load i32, ptr addrspace(3) %p, align 4
  store i32 %v, ptr addrspace(1) %o, align 4
  ret void";
    for (n, want) in [(0, 5), (1, 6)] {
        let (text, _) = rewritten(globals, "ptr addrspace(1) %o, ptr addrspace(3) %a, i32 %n", body);
        let mut m = Machine::default();
        m.values.extend([("%n".into(), n), ("%a".into(), 0x8000)]);
        m.run(&text);
        assert_eq!(m.out(0), want, "{text}");
    }
}

#[test]
fn a_variable_a_library_function_writes_stays_or_the_module_is_refused() {
    let simple = "entry:
  %x = alloca float, align 4
  %y = alloca [4 x i32], align 4
  %f = call float @air.modf.f32(float 1.500000e+00, ptr %x)
  %v = load float, ptr %x, align 4
  store i32 1, ptr %y, align 4
  ret void";
    let (text, _) = rewritten("", "i32 %n", simple);
    assert!(text.contains("%x = alloca float") && text.contains("float, ptr %x") && !text.contains("%y = alloca"), "{text}");
    let mixed = "entry:
  %x = alloca float, align 4
  %y = alloca float, align 4
  %z = icmp eq i32 %n, 0
  %p = select i1 %z, ptr %x, ptr %y
  %f = call float @air.modf.f32(float 1.500000e+00, ptr %x)
  store float 1.000000e+00, ptr %p, align 4
  ret void";
    let ll = format!("{HEAD}define void @k(i32 %n) {{\n{mixed}\n}}\n");
    let why = number_pointers(&ll).unwrap_err();
    assert!(why.contains("%x") && why.contains("air.modf"), "{why}");
}

#[test]
fn a_refused_list_translates_with_numbered_pointers() {
    let ll = r#"
target triple = "spirv-unknown-vulkan1.2"
define void @k(ptr addrspace(1) %o, ptr addrspace(2) %c) {
entry:
  %x = alloca [4 x i32], align 4
  %tab = alloca [4 x ptr], align 8
  %n = load i32, ptr addrspace(2) %c, align 4
  %i = zext i32 %n to i64
  %p = getelementptr inbounds [4 x i32], ptr %x, i64 0, i64 %i
  store i32 7, ptr %p, align 4
  %z = icmp eq i32 %n, 3
  %q = select i1 %z, ptr null, ptr %p
  %t = getelementptr inbounds [4 x ptr], ptr %tab, i64 0, i64 %i
  store ptr %q, ptr %t, align 8
  %r = load ptr, ptr %t, align 8
  %e = icmp eq ptr %r, null
  br i1 %e, label %done, label %some
some:
  %v = load i32, ptr %r, align 4
  store i32 %v, ptr addrspace(1) %o, align 4
  br label %done
done:
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_name", !"uint", !"air.arg_name", !"o"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_name", !"uint", !"air.arg_name", !"c"}
"#;
    let translate = |ll: &str| {
        crate::translate_native_no_retry_constructed_with_options(ll, crate::passes::Stage::Kernel, Default::default())
    };
    let first = translate(ll);
    assert!(first.is_err(), "the earlier retries take this now: use another program");
    crate::numbered_pointer_retry(ll, first, translate).expect("translates");
}

#[test]
fn a_null_threadgroup_pointer_is_no_variable_even_in_full_memory() {
    // The null comes out of a phi and out of a cleared table: neither is written `ptr addrspace(3) null`.
    let globals = "@g = internal addrspace(3) global [8192 x i32] undef, align 4";
    let body = "entry:
  %t = alloca [2 x ptr addrspace(3)], align 8
  store [2 x ptr addrspace(3)] zeroinitializer, ptr %t, align 8
  store i32 7, ptr addrspace(3) @g, align 4
  %last = getelementptr inbounds [8192 x i32], ptr addrspace(3) @g, i64 0, i64 8191
  store i32 9, ptr addrspace(3) %last, align 4
  %i = zext i32 %n to i64
  %s = getelementptr inbounds [2 x ptr addrspace(3)], ptr %t, i64 0, i64 %i
  store ptr addrspace(3) @g, ptr %t, align 8
  %p = load ptr addrspace(3), ptr %s, align 8
  %z = icmp eq ptr addrspace(3) %p, null
  br i1 %z, label %none, label %some
some:
  %v = load i32, ptr addrspace(3) %p, align 4
  br label %none
none:
  %q = phi ptr addrspace(3) [ null, %entry ], [ @g, %some ]
  %w = phi i32 [ 1, %entry ], [ %v, %some ]
  %y = icmp eq ptr addrspace(3) %q, null
  %y32 = zext i1 %y to i32
  %x = load i32, ptr addrspace(3) %last, align 4
  store i32 %w, ptr addrspace(1) %o, align 4
  %o1 = getelementptr i32, ptr addrspace(1) %o, i64 1
  store i32 %y32, ptr addrspace(1) %o1, align 4
  %o2 = getelementptr i32, ptr addrspace(1) %o, i64 2
  store i32 %x, ptr addrspace(1) %o2, align 4
  ret void";
    for (n, want) in [(0, (7, 0, 9)), (1, (1, 1, 9))] {
        let (m, text, _) = run(globals, "ptr addrspace(1) %o, i32 %n", body, n);
        assert_eq!((m.out(0), m.out(1), m.out(2)), want, "{text}");
        assert!(text.contains("[8192 x i32] undef"), "{text}");
        assert!((0..4).all(|byte| m.memory.contains_key(&('3', byte))) && m.memory.keys().all(|(s, at)| *s != '3' || *at < 32768), "{text}");
    }
}

#[test]
fn an_access_through_a_null_that_never_runs_needs_no_memory() {
    let body = "entry:
  %x = alloca [4 x i32], align 4
  store i32 5, ptr %x, align 4
  %z = icmp eq i32 %n, 77
  br i1 %z, label %never, label %done
never:
  %v = load i32, ptr addrspace(3) null, align 4
  %a = call i32 @air.atomic.local.or.u.i32(ptr addrspace(3) null, i32 1, i32 0, i32 1, i1 true)
  store i32 %v, ptr addrspace(3) null, align 4
  store i32 %a, ptr addrspace(1) %o, align 4
  br label %done
done:
  %w = load i32, ptr %x, align 4
  store i32 %w, ptr addrspace(1) %o, align 4
  ret void";
    let (m, text, _) = run("", "ptr addrspace(1) %o, i32 %n", body, 0);
    assert_eq!(m.out(0), 5, "{text}");
    assert!(!text.contains("arena.group"), "{text}");
}

#[test]
fn a_table_of_tables_leaves_nothing_behind() {
    let globals = "@a = internal addrspace(2) constant [2 x i32] [i32 5, i32 6], align 4
@b = internal addrspace(2) constant [2 x i32] [i32 7, i32 8], align 4
@t = internal addrspace(2) constant [2 x ptr addrspace(2)] [ptr addrspace(2) @a, ptr addrspace(2) @b], align 8";
    let body = "entry:
  %i = zext i32 %n to i64
  %s = getelementptr inbounds [2 x ptr addrspace(2)], ptr addrspace(2) @t, i64 0, i64 %i
  %p = load ptr addrspace(2), ptr addrspace(2) %s, align 8
  %q = getelementptr inbounds i32, ptr addrspace(2) %p, i64 1
  %v = load i32, ptr addrspace(2) %q, align 4
  store i32 %v, ptr addrspace(1) %o, align 4
  ret void";
    for (n, want) in [(0, 6), (1, 8)] {
        let (text, _) = rewritten(globals, "ptr addrspace(1) %o, i32 %n", body);
        assert!(text.lines().filter(|l| l.starts_with('@')).eq(text.lines().filter(|l| l.starts_with("@nvmtl.arena.tables"))), "{text}");
        let mut m = Machine::default();
        m.values.insert("%n".into(), n);
        m.run(&text);
        assert_eq!(m.out(0), want, "{text}");
    }
}

#[test]
fn a_bit_field_of_an_odd_width_keeps_the_bytes_around_it() {
    let body = "entry:
  %x = alloca [16 x i8], align 4
  call void @llvm.memset.p0.i64(ptr align 1 %x, i8 -1, i64 16, i1 false)
  %p = getelementptr inbounds i8, ptr %x, i32 %n
  store i24 1122867, ptr %p, align 1
  %q = getelementptr inbounds i8, ptr %p, i32 3
  store i40 73588229205, ptr %q, align 1
  %a = load i24, ptr %p, align 1
  %b = load i40, ptr %q, align 1
  %a32 = zext i24 %a to i32
  %bh = lshr i40 %b, 8
  %b32 = trunc i40 %bh to i32
  store i32 %a32, ptr addrspace(1) %o, align 4
  %o1 = getelementptr i32, ptr addrspace(1) %o, i64 1
  store i32 %b32, ptr addrspace(1) %o1, align 4
  %o2 = getelementptr i32, ptr addrspace(1) %o, i64 2
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) align 4 %o2, ptr align 1 %x, i64 16, i1 false)
  ret void";
    let n = 3;
    let (m, text, _) = run("", "ptr addrspace(1) %o, i32 %n", body, n);
    let mut bytes = [0xffu8; 16];
    bytes[3..6].copy_from_slice(&[0x33, 0x22, 0x11]);
    bytes[6..11].copy_from_slice(&73588229205u64.to_le_bytes()[..5]);
    assert_eq!((m.out(0), m.out(1)), (0x11_2233, 73588229205 >> 8), "{text}");
    assert!((0..16).all(|i| m.get('b', 0x1008 + i, 1) == u64::from(bytes[i as usize])), "{text}");
}

#[test]
fn a_table_address_in_an_expression_is_a_number_too() {
    let globals = "@t = internal addrspace(2) constant [3 x i8] c\"\\13)I\", align 1";
    let body = "entry:
  %i = zext i32 %n to i64
  %p = getelementptr inbounds [3 x i8], ptr addrspace(2) @t, i64 0, i64 %i
  %a = ptrtoint ptr addrspace(2) %p to i32
  %d = sub i32 ptrtoint (ptr addrspace(2) getelementptr inbounds ([3 x i8], ptr addrspace(2) @t, i64 1, i64 0) to i32), %a
  store i32 %d, ptr addrspace(1) %o, align 4
  ret void";
    let (m, text, _) = run(globals, "ptr addrspace(1) %o, i32 %n", body, 1);
    assert_eq!(m.out(0), 2, "{text}");
}

#[test]
fn a_null_may_go_to_memory_that_stays() {
    let body = "entry:
  %x = alloca i32, align 4
  store i32 5, ptr %x, align 4
  store ptr null, ptr addrspace(1) %o, align 8
  store ptr addrspace(3) null, ptr addrspace(1) %o, align 8
  ret void";
    let (text, _) = rewritten("", "ptr addrspace(1) %o, i32 %n", body);
    assert!(text.contains("store ptr null, ptr addrspace(1) %o"), "{text}");
}

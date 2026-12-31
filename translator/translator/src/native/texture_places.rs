//! Textures whose PLACE is chosen. `c ? x : bank[k]` reaches the body as a select or a phi of the addresses of local
//! variables and of elements of a texture array, and the places have different types: a bare handle, a record around one,
//! an element of an array of records. Logical SPIR-V has no pointer that chooses between variables, and no handles in
//! local memory. So the texture arguments are numbered, a variable holds the number of its texture and an address is the
//! number of its place. Only an image operation turns a number back into a texture: a choice between the arguments that
//! can reach it, which `chosen_texture` lowers. Only after a refusal; a use that is not understood keeps the refusal.
use super::byte_locals::{names, replace_name, Types};
use super::ir::parse_cache::rewrite_pass;
use super::ir::LlType;
use super::lex::{direct_call, instruction_without_attachments, matching_paren, split_instruction_operands, split_top_level};
use super::parse::{parse_type, strip_native_gep_flags};
use crate::fxhash::{HashMap, HashSet};
use std::collections::BTreeSet;

const HANDLE: &str = "ptr addrspace(1)";
const NEW: &str = "%nvmtl.place";

pub(crate) fn rewrite(ll: &str) -> Option<String> {
    if !ll.contains("!\"air.texture\"") || ll.contains(NEW)
        || !["alloca ", "phi ptr [", "select i1 ", "insertvalue "].iter().any(|s| ll.contains(s))
    {
        return None;
    }
    rewrite_pass("texture_places", ll, |ll| {
        let inlined = super::inline_all_internal_calls_ungated(ll);
        by_number(inlined.as_deref().unwrap_or(ll))
    })
}

fn by_number(ll: &str) -> Option<String> {
    let types = Types::new(ll, None)?;
    let arguments = texture_arguments(ll);
    let mut out = String::with_capacity(ll.len() + 1024);
    let mut lines = ll.lines();
    let mut changed = false;
    while let Some(line) = lines.next() {
        out.extend([line, "\n"]);
        let Some(textures) = line.strip_prefix("define ").and_then(|s| arguments.get(names(s).find(|n| n.starts_with('@'))?)) else {
            continue;
        };
        let body: Vec<&str> = lines.by_ref().take_while(|l| *l != "}").collect();
        match function(line, &body, &types, textures)? {
            Some(text) => {
                changed = true;
                out.push_str(&text);
            }
            None => body.iter().for_each(|l| out.extend([l, "\n"])),
        }
        out.push_str("}\n");
    }
    changed.then_some(out)
}

/// For each entry point the numbers of its texture parameters and the names of their types.
fn texture_arguments(ll: &str) -> HashMap<&str, HashMap<usize, &str>> {
    let nodes: HashMap<&str, &str> = ll.lines()
        .filter_map(|line| line.trim().split_once(" = !{").and_then(|(id, body)| Some((id, body.strip_suffix('}')?))))
        .collect();
    let list = |id: &str| nodes.get(id.trim()).map(|body| split_top_level(body, ',')).unwrap_or_default();
    let mut out = HashMap::default();
    for entry in ["!air.kernel", "!air.vertex", "!air.fragment"].into_iter().flat_map(list) {
        let entry = list(entry);
        let [function, _, arguments, ..] = entry.as_slice() else { continue };
        let Some(symbol) = function.trim().strip_prefix("ptr ") else { continue };
        let textures: &mut HashMap<usize, &str> = out.entry(symbol).or_default();
        for argument in list(arguments) {
            let fields: Vec<&str> = list(argument).into_iter().map(str::trim).collect();
            let [index, "!\"air.texture\"", ..] = fields.as_slice() else { continue };
            let Some(index) = index.strip_prefix("i32 ").and_then(|s| s.parse().ok()) else { continue };
            let ty = fields.iter().position(|f| *f == "!\"air.arg_type_name\"").and_then(|at| fields.get(at + 1));
            textures.insert(index, ty.map_or("", |ty| ty.trim_matches(['!', '"'])));
        }
    }
    out
}

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Texture,
    Array,
    Local,
}

/// What a number can stand for: a texture argument, an element of an array argument, a handle in a local variable.
struct Root<'a> {
    name: &'a str,
    kind: Kind,
    slots: u64,
    /// The type of its textures.
    ty: &'a str,
}

struct Step<'a> {
    base: &'a str,
    slots: i64,
    /// Index, its type and the handles that it steps over.
    by: Vec<(&'a str, &'a str, i64)>,
}

enum Op<'a> {
    /// A cast, a first member, or the one member of a record.
    Same(&'a str),
    Wrap(&'a str),
    Select { cond: &'a str, arms: [&'a str; 2], address: bool },
    Phi { arms: Vec<(&'a str, &'a str)>, address: bool },
    Step(Step<'a>),
    Load(&'a str),
    Store { value: &'a str, to: &'a str },
    Copy { to: &'a str, from: &'a str, slots: u64 },
    Lifetime(&'a str),
    Image(&'a str),
    Other,
}

/// The handles in a type that holds nothing else.
fn slots(types: &Types, ty: &LlType) -> Option<u64> {
    match types.resolve(ty)? {
        LlType::Ptr(1) => Some(1),
        LlType::Array(element, n) if *n != 0 => slots(types, element)?.checked_mul(u64::from(*n)).filter(|&n| n <= 4096),
        LlType::Struct(fields) | LlType::PackedStruct(fields) if !fields.is_empty() => {
            fields.iter().try_fold(0u64, |sum, field| Some(sum + slots(types, field)?))
        }
        _ => None,
    }
}

/// A type that is one handle, or the bits of one.
fn one(types: &Types, ty: &str) -> bool {
    ty == HANDLE || ty == "i64" || ty.starts_with(['%', '{', '[', '<']) && parse_type(ty).is_ok_and(|ty| slots(types, &ty) == Some(1))
}

fn step<'a>(types: &Types, rest: &'a str) -> Option<Step<'a>> {
    let parts = split_instruction_operands(strip_native_gep_flags(rest));
    let [source, base, indices @ ..] = parts.as_slice() else { return None };
    let source = parse_type(source).ok()?;
    let mut step = Step { base: base.strip_prefix("ptr ").filter(|b| b.starts_with('%'))?, slots: 0, by: Vec::new() };
    let of = |ty: &LlType| if *ty == LlType::Int(64) { Some(1) } else { i64::try_from(slots(types, ty)?).ok() };
    if source == LlType::Int(8) {
        let [index] = indices else { return None };
        let bytes = index.rsplit(' ').next()?.parse::<i64>().ok()?;
        step.slots = (bytes % 8 == 0).then_some(bytes / 8)?;
        return Some(step);
    }
    let mut ty = &source;
    for (n, index) in indices.iter().enumerate() {
        let (width, index) = index.split_once(' ')?;
        if n != 0 {
            match types.resolve(ty)? {
                LlType::Array(element, _) => ty = element,
                LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                    let field = index.parse::<usize>().ok()?;
                    for before in fields.get(..field)? { step.slots += of(before)?; }
                    ty = fields.get(field)?;
                    continue;
                }
                _ => return None,
            }
        }
        let over = of(ty)?;
        match index.parse::<i64>() {
            Ok(index) => step.slots = step.slots.checked_add(index.checked_mul(over)?)?,
            Err(_) if index.starts_with('%') => step.by.push((index, width, over)),
            Err(_) => return None,
        }
    }
    Some(step)
}

fn op<'a>(types: &Types, code: &'a str) -> Option<Op<'a>> {
    let rhs = code.split_once(" = ").filter(|(name, _)| name.starts_with('%')).map_or(code, |(_, rhs)| rhs);
    let typed = |s: &'a str| s.trim().rsplit_once(' ');
    let pointer = |s: &'a str| s.trim().strip_prefix("ptr ").filter(|p| p.starts_with('%'));
    let (word, rest) = rhs.split_once(' ')?;
    Some(match word {
        "bitcast" | "inttoptr" | "ptrtoint" => {
            let (from, to) = rest.rsplit_once(" to ")?;
            let (ty, value) = typed(from)?;
            (ty == "ptr" && to == "ptr" || one(types, ty) && one(types, to)).then_some(Op::Same(value))?
        }
        "freeze" => typed(rest).filter(|(ty, _)| *ty == "ptr" || one(types, ty)).map(|(_, value)| Op::Same(value))?,
        "extractvalue" => typed(split_instruction_operands(rest).first()?).filter(|(ty, _)| one(types, ty)).map(|(_, v)| Op::Same(v))?,
        "insertvalue" => {
            let parts = split_instruction_operands(rest);
            let ((record, _), (ty, value)) = (typed(parts.first()?)?, typed(parts.get(1)?)?);
            (one(types, record) && one(types, ty)).then_some(Op::Wrap(value))?
        }
        "select" => {
            let parts = split_instruction_operands(rest);
            let [cond, a, b] = parts.as_slice() else { return None };
            let ((ty, a), (_, b)) = (typed(a)?, typed(b)?);
            (cond.starts_with("i1 ") && (ty == "ptr" || one(types, ty))).then_some(Op::Select { cond, arms: [a, b], address: ty == "ptr" })?
        }
        "phi" => {
            let at = rest.find(" [ ")?;
            let ty = &rest[..at];
            if ty != "ptr" && !one(types, ty) { return None }
            let arms = split_instruction_operands(&rest[at + 1..]).into_iter()
                .map(|arm| Some(arm.trim().strip_prefix('[')?.strip_suffix(']')?.rsplit_once(',')?))
                .map(|arm| arm.map(|(value, block)| (value.trim(), block.trim()))).collect::<Option<_>>()?;
            Op::Phi { arms, address: ty == "ptr" }
        }
        "getelementptr" => {
            let step = step(types, rest)?;
            if step.slots == 0 && step.by.is_empty() { Op::Same(step.base) } else { Op::Step(step) }
        }
        "load" => {
            let parts = split_instruction_operands(rest);
            one(types, parts.first()?).then_some(Op::Load(pointer(parts.get(1)?)?))?
        }
        "store" => {
            let parts = split_instruction_operands(rest);
            let (ty, value) = typed(parts.first()?)?;
            one(types, ty).then_some(Op::Store { value, to: pointer(parts.get(1)?)? })?
        }
        _ => {
            let call = direct_call(code)?;
            let arguments = split_top_level(call.args, ',');
            let last = |n: usize| names(arguments.get(n)?).last();
            match call.callee {
                "@llvm.lifetime.start.p0" | "@llvm.lifetime.end.p0" => Op::Lifetime(last(1)?),
                "@llvm.memcpy.p0.p0.i64" | "@llvm.memcpy.p0.p0.i32" => {
                    let bytes = arguments.get(2)?.rsplit(' ').next()?.parse::<u64>().ok()?;
                    let whole = bytes != 0 && bytes % 8 == 0 && bytes <= 512 && arguments.get(3)?.trim() == "i1 false";
                    whole.then_some(Op::Copy { to: last(0)?, from: last(1)?, slots: bytes / 8 })?
                }
                callee if crate::air_intrinsics::air_image_intrinsic(&callee[1..]) => {
                    let handles = arguments.iter().filter(|a| a.trim().starts_with(HANDLE)).count();
                    (handles == 1 && arguments[0].trim().starts_with(HANDLE)).then_some(Op::Image(last(0)?))?
                }
                _ => return None,
            }
        }
    })
}

struct Function<'a> {
    roots: Vec<Root<'a>>,
    root: HashMap<&'a str, usize>,
    ops: Vec<(Option<&'a str>, Op<'a>)>,
    defs: HashMap<&'a str, usize>,
    /// The names that become numbers.
    web: HashSet<&'a str>,
    /// For an address the roots that it can point into, for a handle the arguments that it can be.
    reach: HashMap<&'a str, BTreeSet<usize>>,
    /// The number of the first handle of each root.
    first: Vec<u64>,
    /// The handles in local memory; their numbers come before those of the arguments.
    locals: u64,
}

impl<'a> Function<'a> {
    /// The name behind casts: a root, or the result of another instruction.
    fn base(&self, mut name: &'a str) -> &'a str {
        for _ in 0..=self.defs.len() {
            match self.defs.get(name).map(|&at| &self.ops[at].1) {
                Some(Op::Same(source) | Op::Wrap(source)) => name = source,
                _ => break,
            }
        }
        name
    }

    fn in_web(&self, name: &'a str) -> bool {
        self.web.contains(self.base(name))
    }

    fn sources(op: &Op<'a>) -> Vec<&'a str> {
        match op {
            Op::Same(v) | Op::Wrap(v) | Op::Load(v) => vec![v],
            Op::Select { arms, .. } => arms.to_vec(),
            Op::Phi { arms, .. } => arms.iter().map(|(value, _)| *value).collect(),
            Op::Step(step) => vec![step.base],
            Op::Store { value, to } => vec![value, to],
            Op::Copy { to, from, .. } => vec![to, from],
            Op::Lifetime(_) | Op::Image(_) | Op::Other => Vec::new(),
        }
    }

    /// Everything that is connected with a local variable, a chosen address or a returned record, where a texture
    /// argument is among it. The other textures and the variables that hold buffer addresses stay as they are.
    fn connect(&mut self) {
        let mut edges: HashMap<&str, Vec<&str>> = HashMap::default();
        let mut textures = HashSet::default();
        let mut seeds: Vec<&str> = self.roots.iter().filter(|r| r.kind == Kind::Local).map(|r| r.name).collect();
        for (name, op) in &self.ops {
            let mut nodes: Vec<&str> = Self::sources(op).into_iter().map(|v| self.base(v)).filter(|v| v.starts_with('%')).collect();
            nodes.extend(name.filter(|_| !matches!(op, Op::Same(_) | Op::Wrap(_) | Op::Image(_) | Op::Other)));
            let argument = |v: &&str| self.root.get(v).is_some_and(|&r| self.roots[r].kind != Kind::Local);
            let texture = nodes.iter().any(argument);
            nodes.retain(|v| !argument(v));
            if texture { textures.extend(nodes.iter().copied()); }
            for pair in nodes.windows(2) {
                edges.entry(pair[0]).or_default().push(pair[1]);
                edges.entry(pair[1]).or_default().push(pair[0]);
            }
            match op {
                Op::Select { address: true, .. } | Op::Phi { address: true, .. } => seeds.extend(*name),
                Op::Wrap(value) => seeds.push(self.base(value)),
                _ => {}
            }
        }
        let mut seen = HashSet::default();
        for seed in seeds {
            let mut part = Vec::new();
            let mut work = vec![seed];
            while let Some(name) = work.pop() {
                if seen.insert(name) {
                    part.push(name);
                    work.extend(edges.get(name).into_iter().flatten());
                }
            }
            if part.iter().any(|name| textures.contains(name)) { self.web.extend(part); }
        }
    }

    fn reaching(&self, name: &'a str) -> BTreeSet<usize> {
        let name = self.base(name);
        match self.root.get(name) {
            Some(&root) => BTreeSet::from([root]),
            None => self.reach.get(name).cloned().unwrap_or_default(),
        }
    }

    fn follow(&mut self) -> Option<()> {
        let mut memory = vec![BTreeSet::<usize>::new(); self.roots.len()];
        let mut budget = 1000;
        loop {
            let mut changed = false;
            for (name, op) in &self.ops {
                let read = |from: &'a str| -> BTreeSet<usize> {
                    self.reaching(from).into_iter()
                        .flat_map(|root| if self.roots[root].kind == Kind::Local { memory[root].clone() } else { BTreeSet::from([root]) })
                        .collect()
                };
                let (to, mut found) = match op {
                    Op::Store { value, to } if self.in_web(to) => (Some(*to), self.reaching(value)),
                    Op::Copy { to, from, .. } if self.in_web(to) => (Some(*to), read(from)),
                    Op::Load(from) if name.is_some_and(|n| self.web.contains(n)) => (None, read(from)),
                    Op::Select { .. } | Op::Phi { .. } | Op::Step(_) if name.is_some_and(|n| self.web.contains(n)) => {
                        (None, Self::sources(op).into_iter().flat_map(|v| self.reaching(v)).collect())
                    }
                    _ => continue,
                };
                if let Some(to) = to {
                    for root in self.reaching(to) {
                        // an argument is never written
                        if self.roots[root].kind != Kind::Local { return None }
                        let before = memory[root].len();
                        memory[root].extend(found.iter().copied());
                        changed |= memory[root].len() != before;
                    }
                } else {
                    let reach = self.reach.entry((*name)?).or_default();
                    let before = reach.len();
                    reach.append(&mut found);
                    changed |= reach.len() != before;
                }
            }
            if !changed { return Some(()) }
            budget -= 1;
            if budget == 0 { return None }
        }
    }

    /// A variable that only the first block writes, once and before every read, with an argument: it is that argument.
    fn constant(&self, local: usize, entry: usize) -> Option<usize> {
        let mut texture = None;
        for (at, (_, op)) in self.ops.iter().enumerate() {
            let reads = |from: &&'a str| self.reaching(from).contains(&local);
            match op {
                Op::Store { value, to } if self.reaching(to).contains(&local) => {
                    let value = *self.root.get(self.base(value))?;
                    let whole = self.base(to) == self.roots[local].name && self.roots[value].kind == Kind::Texture;
                    if !whole || at > entry || texture.replace(value).is_some() { return None }
                }
                Op::Copy { to, .. } if self.reaching(to).contains(&local) => return None,
                Op::Load(from) | Op::Copy { from, .. } if texture.is_none() && reads(from) => return None,
                _ => {}
            }
        }
        texture.filter(|_| self.roots[local].slots == 1)
    }

    fn number(&mut self, entry: usize) {
        let constants: Vec<Option<usize>> = (0..self.roots.len())
            .map(|r| self.constant(r, entry).filter(|_| self.roots[r].kind == Kind::Local)).collect();
        let mut next = 0;
        for (r, root) in self.roots.iter().enumerate() {
            if root.kind == Kind::Local && constants[r].is_none() && self.web.contains(root.name) {
                self.first[r] = next;
                next += root.slots;
            }
        }
        self.locals = next;
        for (r, root) in self.roots.iter().enumerate().filter(|(_, root)| root.kind != Kind::Local) {
            self.first[r] = next;
            next += root.slots;
        }
        for (r, texture) in constants.into_iter().enumerate() {
            if let Some(texture) = texture { self.first[r] = self.first[texture]; }
        }
    }

    fn operand(&self, name: &'a str) -> Option<String> {
        if matches!(name, "undef" | "poison") { return Some("0".into()) }
        let name = self.base(name);
        match self.root.get(name) {
            Some(&root) => Some(self.first[root].to_string()),
            None => self.web.contains(name).then(|| name.to_owned()),
        }
    }

    /// Whether an address can be in local memory and whether it can be elsewhere. Every root of it must have a number.
    fn sides(&self, address: &'a str) -> Option<(bool, bool)> {
        let roots = self.reaching(address);
        let local = |&r: &usize| self.roots[r].kind == Kind::Local && self.first[r] < self.locals;
        if roots.is_empty() { return None }
        Some((roots.iter().any(local), !roots.iter().all(local)))
    }

    fn at(&self, id: &str, number: &str, out: &mut Vec<String>) -> String {
        out.push(format!("  {id}.at = getelementptr inbounds [{} x i32], ptr {NEW}.locals, i64 0, i32 {number}", self.locals));
        format!("{id}.at")
    }

    /// Defines `name` as the number that is in the place `number`.
    fn read(&self, name: &str, id: &str, number: &str, sides: (bool, bool), out: &mut Vec<String>) {
        match sides {
            // the place of an argument has the number of the argument
            (false, _) => out.push(format!("  {name} = add i32 {number}, 0")),
            (true, false) => {
                let at = self.at(id, number, out);
                out.push(format!("  {name} = load i32, ptr {at}, align 4"));
            }
            (true, true) => {
                out.push(format!("  {id}.is = icmp ult i32 {number}, {}", self.locals));
                out.push(format!("  {id}.in = select i1 {id}.is, i32 {number}, i32 0"));
                let at = self.at(id, &format!("{id}.in"), out);
                out.push(format!("  {id}.of = load i32, ptr {at}, align 4"));
                out.push(format!("  {name} = select i1 {id}.is, i32 {id}.of, i32 {number}"));
            }
        }
    }

    fn step(&self, name: &str, id: &str, step: &Step<'a>, out: &mut Vec<String>) -> Option<()> {
        let mut sum = Some(self.operand(step.base)?);
        let mut constant = step.slots;
        if let Some(n) = sum.as_ref().and_then(|s| s.parse::<i64>().ok()) {
            constant += n;
            sum = None;
        }
        for (n, &(index, width, over)) in step.by.iter().enumerate() {
            let mut term = index.to_owned();
            if width != "i32" {
                let cast = if width == "i64" { "trunc" } else { "sext" };
                term = format!("{id}.index.{n}");
                out.push(format!("  {term} = {cast} {width} {index} to i32"));
            }
            if over != 1 {
                out.push(format!("  {id}.over.{n} = mul i32 {term}, {over}"));
                term = format!("{id}.over.{n}");
            }
            if let Some(before) = sum.replace(term.clone()) {
                out.push(format!("  {id}.sum.{n} = add i32 {before}, {term}"));
                sum = Some(format!("{id}.sum.{n}"));
            }
        }
        out.push(match sum {
            Some(sum) => format!("  {name} = add i32 {sum}, {constant}"),
            None => format!("  {name} = add i32 {constant}, 0"),
        });
        Some(())
    }

    /// The texture with the number `number`, chosen between the arguments that can reach it.
    fn texture(&self, value: &'a str, id: &str, out: &mut Vec<String>) -> Option<String> {
        let number = self.operand(value)?;
        let mut chosen: Option<String> = None;
        let roots = self.reaching(value);
        let ty = self.roots[*roots.first()?].ty;
        for (n, &r) in roots.iter().enumerate() {
            let root = &self.roots[r];
            if root.ty != ty || root.kind == Kind::Local { return None }
            let id = format!("{id}.{n}");
            let mut handle = root.name.to_owned();
            if root.kind == Kind::Array {
                out.push(format!("  {id}.n = sub i32 {number}, {}", self.first[r]));
                out.push(format!("  {id}.is = icmp ult i32 {id}.n, {}", root.slots));
                // an element that is not chosen must still exist
                out.push(format!("  {id}.in = select i1 {id}.is, i32 {id}.n, i32 0"));
                out.push(format!("  {id}.at = getelementptr inbounds [{} x {HANDLE}], ptr {}, i64 0, i32 {id}.in", root.slots, root.name));
                out.push(format!("  {id}.h = load {HANDLE}, ptr {id}.at, align 8"));
                handle = format!("{id}.h");
            } else if chosen.is_some() {
                out.push(format!("  {id}.is = icmp eq i32 {number}, {}", self.first[r]));
            }
            chosen = Some(match chosen {
                None => handle,
                Some(other) => {
                    out.push(format!("  {id}.or = select i1 {id}.is, {HANDLE} {handle}, {HANDLE} {other}"));
                    format!("{id}.or")
                }
            });
        }
        chosen
    }

    fn write(&self, line: &'a str, at: usize, out: &mut Vec<String>) -> Option<()> {
        let id = format!("{NEW}.{at}");
        let (name, op) = &self.ops[at];
        let mine = name.is_some_and(|n| self.web.contains(n));
        match op {
            // named by its base wherever it is used
            Op::Same(source) | Op::Wrap(source) if self.in_web(source) => {}
            Op::Select { cond, arms, .. } if mine => {
                let [a, b] = arms.map(|arm| self.operand(arm));
                out.push(format!("  {} = select {cond}, i32 {}, i32 {}", (*name)?, a?, b?));
            }
            Op::Phi { arms, .. } if mine => {
                let arms = arms.iter().map(|(v, block)| Some(format!("[ {}, {block} ]", self.operand(v)?))).collect::<Option<Vec<_>>>()?;
                out.push(format!("  {} = phi i32 {}", (*name)?, arms.join(", ")));
            }
            Op::Step(step) if mine => self.step((*name)?, &id, step, out)?,
            Op::Load(from) if mine => self.read((*name)?, &id, &self.operand(from)?, self.sides(from)?, out),
            Op::Store { value, to } if self.in_web(to) => {
                let (value, number) = (self.operand(value)?, self.operand(to)?);
                match self.sides(to)? {
                    (true, false) => {
                        let at = self.at(&id, &number, out);
                        out.push(format!("  store i32 {value}, ptr {at}, align 4"));
                    }
                    // the one store of a variable that is an argument
                    (false, true) if self.root.contains_key(self.base(to)) => {}
                    _ => return None,
                }
            }
            Op::Copy { to, from, slots } if self.in_web(to) || self.in_web(from) => {
                let (from, to, sides) = (self.operand(from)?, self.operand(to)?, (self.sides(from)?, self.sides(to)?));
                if sides.1 != (true, false) { return None }
                for n in 0..*slots {
                    out.push(format!("  {id}.{n}.from = add i32 {from}, {n}"));
                    self.read(&format!("{id}.{n}"), &format!("{id}.{n}.r"), &format!("{id}.{n}.from"), sides.0, out);
                }
                for n in 0..*slots {
                    out.push(format!("  {id}.{n}.to = add i32 {to}, {n}"));
                    let at = self.at(&format!("{id}.{n}.w"), &format!("{id}.{n}.to"), out);
                    out.push(format!("  store i32 {id}.{n}, ptr {at}, align 4"));
                }
            }
            Op::Lifetime(of) if self.in_web(of) => {}
            Op::Image(value) if self.in_web(value) => {
                if names(line).filter(|n| self.in_web(n)).count() != 1 { return None }
                let texture = self.texture(value, &id, out)?;
                out.push(replace_name(line, value, &texture));
            }
            _ => {
                let own = name.unwrap_or("");
                if mine && !self.root.contains_key(own) { return None }
                if self.root.contains_key(own) && mine { return Some(()) }
                if names(line).any(|n| n != own && self.in_web(n)) { return None }
                out.push(line.to_owned());
            }
        }
        Some(())
    }
}

/// The new body, or `Some(None)` when nothing in this function needs numbers.
fn function<'a>(header: &'a str, body: &[&'a str], types: &Types, textures: &HashMap<usize, &'a str>) -> Option<Option<String>> {
    let open = header.find('(')?;
    let mut roots = Vec::new();
    for (n, parameter) in split_top_level(&header[open + 1..matching_paren(header, open)?], ',').into_iter().enumerate() {
        let (Some(ty), Some(name)) = (textures.get(&n), names(parameter).last()) else { continue };
        if let Some((_, array)) = parameter.split_once(" byval([") {
            let Some(count) = array.split_once(" x ptr addrspace(1)])").and_then(|(n, _)| n.parse::<u64>().ok()) else { continue };
            let ty = ty.strip_prefix("array<").and_then(|ty| ty.rsplit_once(',')).map_or(*ty, |(ty, _)| ty);
            roots.push(Root { name, kind: Kind::Array, slots: count, ty });
        } else if parameter.trim().starts_with(HANDLE) {
            roots.push(Root { name, kind: Kind::Texture, slots: 1, ty });
        }
    }
    let code: Vec<&'a str> = body.iter().map(|line| instruction_without_attachments(line).trim()).collect();
    let mut ops = Vec::with_capacity(code.len());
    for line in &code {
        let name = line.split_once(" = ").map(|(name, _)| name).filter(|name| name.starts_with('%'));
        if let Some((name, ty)) = line.split_once(" = alloca ") {
            // one object, not a counted run of them
            let parts = split_instruction_operands(ty);
            let whole = parts[1..].iter().all(|p| p.starts_with("align "));
            if let Some(slots) = parse_type(parts[0]).ok().and_then(|ty| slots(types, &ty)).filter(|_| whole) {
                roots.push(Root { name, kind: Kind::Local, slots, ty: "" });
            }
        }
        ops.push((name, op(types, line).unwrap_or(Op::Other)));
    }
    let defs = ops.iter().enumerate().filter_map(|(at, (name, _))| Some(((*name)?, at))).collect();
    let root = roots.iter().enumerate().map(|(n, root)| (root.name, n)).collect();
    let first = vec![0; roots.len()];
    let mut this = Function { roots, root, ops, defs, web: HashSet::default(), reach: HashMap::default(), first, locals: 0 };
    this.connect();
    if this.web.is_empty() { return Some(None) }
    this.follow()?;
    let entry = code.iter().position(|l| ["br ", "switch ", "ret ", "unreachable"].iter().any(|t| l.starts_with(t)))?;
    this.number(entry);
    let mut out = Vec::with_capacity(body.len() * 2);
    for (at, line) in body.iter().enumerate() {
        this.write(line, at, &mut out)?;
    }
    if this.locals != 0 {
        let after = usize::from(code.first().is_some_and(|l| l.ends_with(':')));
        out.insert(after, format!("  {NEW}.locals = alloca [{} x i32], align 4", this.locals));
    }
    Some(Some(out.join("\n") + "\n"))
}

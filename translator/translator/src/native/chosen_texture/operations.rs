//! Carry an integer tag and the indices to the use, never a descriptor or its address.
mod bound_handles;

pub(super) use bound_handles::lower_bound_handles;

use super::{call_arguments, last_token, split_instruction_operands, split_top_level};
use crate::air_intrinsics::{air_image_intrinsic, is_texture_atomic};
use crate::native::byte_locals::{names, replace_name, Types};
use crate::native::chosen_sampler::{parse_choice, rewrite_call, Choice};
use crate::native::inline::block_label_id;
use crate::native::ir::LlType;
use crate::native::lex::{direct_call, split_top_level_whitespace, DirectCall};
use crate::native::parse::{parse_type, strip_native_gep_flags};
use std::collections::{HashMap, HashSet};
use std::ops::Range;

type Defs<'a> = HashMap<&'a str, (usize, &'a str)>;

#[derive(Default)]
pub(super) struct Rewrites<'a> {
    pub nodes: HashMap<&'a str, String>,
    pub splits: HashMap<String, String>,
    pub casts: std::collections::BTreeMap<usize, String>,
}

impl<'a> Rewrites<'a> {
    pub(super) fn lower(
        &mut self,
        lines: &[&'a str],
        body: Range<usize>,
        defs: &Defs<'a>,
        types: &Types,
        edits: &mut HashMap<usize, String>,
        required: &mut Option<u32>,
        device_words: bool,
    ) {
        let Some(args) = lines[body.start].split_once('@').and_then(|(_, s)| call_arguments(s)) else {
            return;
        };
        let params: HashMap<_, _> = split_top_level(args, ',')
            .into_iter()
            .map(|arg| (last_token(arg), arg))
            .collect();
        let mut block = params
            .keys()
            .filter_map(|p| p.strip_prefix('%')?.parse::<usize>().ok())
            .count()
            .to_string();
        let mut next = lines[body.clone()]
            .iter()
            .flat_map(|line| names(line))
            .filter_map(|s| s.strip_prefix("%xsmp.")?.parse::<usize>().ok())
            .max()
            .unwrap_or(0);
        let mut retained = HashSet::new();
        for i in body.skip(1) {
            let line = lines[i].trim_end();
            if let Some(label) = block_label_id(line) {
                block = label.to_owned();
            }
            if !line.contains(" @air.") {
                continue;
            }
            let Some(call) = direct_call(line) else {
                continue;
            };
            let callee = &call.callee[1..];
            if !air_image_intrinsic(callee) {
                continue;
            }
            let Some(arg) = split_top_level(call.args, ',')
                .into_iter()
                .find(|arg| arg.starts_with("ptr addrspace(1) "))
            else {
                continue;
            };
            let root = last_token(arg);
            let Some(mut plan) = Plan::trace(root, defs, lines, &params, i) else {
                continue;
            };
            // The emitter can merge all these slots before any image operation.
            if plan.heap.len() == plan.leaves.len() {
                continue;
            }
            let effects = callee.starts_with("air.write_")
                || is_texture_atomic(callee)
                || callee.starts_with("air.fence_texture");
            // Leave choices of ordinary bound arguments to the existing pointer path.
            if !effects
                && plan.leaves.iter().all(|leaf| params.contains_key(leaf))
                && defs[root].1.starts_with("inttoptr ")
            {
                continue;
            }
            // After a storage-class mismatch, preserve the device load on its own edge.
            // Share one inttoptr so a read after a write uses the same storage image.
            let device = device_words && plan.heap.len() == 1 && plan.leaves.iter().all(|leaf|
                params.contains_key(leaf) || defs[leaf].1.starts_with("load i64, ptr addrspace(1) "));
            let device = device.then(|| (plan.heap[0], format!("%xtex.op.device.{}", defs[root].0)));
            let branch = effects || device.is_some() && callee.starts_with("air.read_");
            let Some((code, join)) = plan.emit(line, call, &params, types, branch, &mut next, device.as_ref()) else {
                continue;
            };
            if let Some((k, handle)) = device {
                let leaf = plan.leaves[k];
                retained.insert(leaf);
                if let std::collections::btree_map::Entry::Vacant(cast) = self.casts.entry(defs[root].0) {
                    let mut words = vec!["0".to_owned(); plan.leaves.len()];
                    words[k] = leaf.to_owned();
                    let Some(word) = plan.project("word", "i64", &words) else { continue };
                    cast.insert(format!("  {handle} = inttoptr i64 {word} to ptr addrspace(1)\n"));
                }
            }
            // Only a mixed write or atomic needs storage for its argument-buffer arm.
            if !plan.heap.is_empty() && effects && !callee.starts_with("air.fence_texture") {
                let binding = if callee.contains("texture_buffer") {
                    crate::reflect::BINDLESS_STEXEL_BINDING
                } else {
                    crate::reflect::BINDLESS_STORAGE_BINDING
                };
                *required = Some(required.map_or(binding, |b| b.min(binding)));
            }
            if let Some(join) = join {
                self.splits.insert(block.clone(), join);
            }
            edits.insert(i, code + "\n");
            for (name, text) in plan.nodes {
                let previous = self.nodes.entry(name).or_default();
                if !text.is_empty() {
                    if !previous.is_empty() {
                        previous.push('\n');
                    }
                    previous.push_str(&text);
                }
            }
        }
        // A load may also belong to a different plan in this function.
        for leaf in retained { self.nodes.remove(leaf); }
    }
}

struct Load<'a> {
    base: &'a str,
    ptr: &'a str,
    align: &'a str,
    chain: Vec<(usize, Vec<&'a str>)>,
}

struct Plan<'a, 'd> {
    defs: &'d Defs<'a>,
    root: &'a str,
    prefix: String,
    choices: HashMap<&'a str, Choice<'a>>,
    leaves: Vec<&'a str>,
    heap: Vec<usize>,
    addresses: bool,
    nodes: HashMap<&'a str, String>,
}

impl<'a, 'd> Plan<'a, 'd> {
    fn trace(
        root: &'a str,
        defs: &'d Defs<'a>,
        lines: &[&'a str],
        params: &HashMap<&str, &str>,
        at: usize,
    ) -> Option<Self> {
        let mut choices = HashMap::new();
        let mut leaves = Vec::new();
        let mut heap = Vec::new();
        let mut nodes = HashMap::new();
        let mut seen = HashSet::new();
        let mut work = vec![root];
        let mut addresses = false;
        while let Some(name) = work.pop() {
            if !seen.insert(name) {
                continue;
            }
            if params.get(name).is_some_and(|arg| {
                if addresses { arg.contains("byval(") } else { arg.starts_with("ptr addrspace(1) ") }
            }) {
                leaves.push(name);
                continue;
            }
            let &(i, rhs) = defs.get(name)?;
            nodes.insert(name, String::new());
            // A phi may choose the element address before the single handle load.
            if addresses {
                if let Some(gep) = rhs.strip_prefix("getelementptr ") {
                    let parts = split_instruction_operands(strip_native_gep_flags(gep));
                    if parts.get(2..)?.iter().all(|p| last_token(p) == "0") {
                        let base = last_token(*parts.get(1)?);
                        choices.insert(name, Choice::Alias(base));
                        work.push(base);
                    } else {
                        leaves.push(name);
                    }
                    continue;
                }
                let choice = if let Some(cast) = rhs.strip_prefix("bitcast ptr ") {
                    Choice::Alias(cast.split_once(" to ptr")?.0)
                } else {
                    parse_choice(lines[i], "ptr ")?.1
                };
                work.extend(choice.values().into_iter().rev());
                choices.insert(name, choice);
                continue;
            }
            if rhs.starts_with("load i64, ") || rhs.starts_with("load ptr addrspace(1), ") {
                // The load address distinguishes device/constant buffers from byval texture arrays.
                let address = rhs.split_once(',')?.1.trim_start();
                if address.starts_with("ptr ") && choices.values().all(|c| matches!(c, Choice::Alias(_))) {
                    addresses = true;
                    let base = last_token(*split_instruction_operands(address).first()?);
                    choices.insert(name, Choice::Alias(base));
                    work.push(base);
                    continue;
                }
                if address.starts_with("ptr addrspace(1) ") || address.starts_with("ptr addrspace(2) ") {
                    heap.push(leaves.len());
                }
                leaves.push(name);
                continue;
            }
            let choice = if let Some((_, choice)) = parse_choice(lines[i], "i64 ")
                .or_else(|| parse_choice(lines[i], "ptr addrspace(1) "))
            {
                choice
            } else {
                let cast = rhs.strip_prefix("inttoptr i64 ")
                    .or_else(|| rhs.strip_prefix("ptrtoint ptr addrspace(1) "))
                    .or_else(|| rhs.strip_prefix("bitcast ptr addrspace(1) "))?;
                Choice::Alias(cast.split_once(" to ")?.0)
            };
            work.extend(choice.values().into_iter().rev());
            choices.insert(name, choice);
        }
        (leaves.len() > 1).then(|| Self {
            defs,
            root,
            prefix: format!("xtex.op.{at}"),
            choices,
            leaves,
            heap,
            addresses,
            nodes,
        })
    }

    // Mirror the original SSA graph. A phi reads a branch-local index only on its own edge.
    fn project(&mut self, suffix: &str, ty: &str, values: &[String]) -> Option<String> {
        let operand = |mut name: &'a str| {
            for _ in 0..=self.choices.len() {
                match self.choices.get(name) {
                    Some(Choice::Alias(source)) => name = *source,
                    Some(_) => return Some(format!("%{}.{suffix}.{}", self.prefix, self.defs[name].0)),
                    None => return Some(values[self.leaves.iter().position(|&v| v == name)?].clone()),
                }
            }
            None
        };
        for (&name, choice) in &self.choices {
            let rhs = match choice {
                Choice::Alias(_) => continue,
                Choice::Select { cond, arms } => format!(
                    "select i1 {cond}, {ty} {}, {ty} {}", operand(arms[0])?, operand(arms[1])?
                ),
                Choice::Phi(incoming) => {
                    let mut pairs = Vec::new();
                    for &(value, label) in incoming {
                        pairs.push(format!("[ {}, {label} ]", operand(value)?));
                    }
                    format!("phi {ty} {}", pairs.join(", "))
                }
            };
            let text = self.nodes.get_mut(name)?;
            if !text.is_empty() {
                text.push('\n');
            }
            text.push_str(&format!("  {} = {rhs}", operand(name)?));
        }
        operand(self.root)
    }

    fn load(&mut self, leaf: &'a str, params: &HashMap<&str, &str>) -> Option<Load<'a>> {
        let (ptr, mut base, align) = if self.addresses {
            ("ptr", leaf, "align 8")
        } else {
            let load = split_instruction_operands(self.defs[leaf].1);
            let (ptr, base) = load.get(1)?.rsplit_once(' ')?;
            let align = load.get(2).filter(|s| s.starts_with("align ")).copied().unwrap_or("align 1");
            (ptr, base, align)
        };
        let mut chain = Vec::new();
        let mut seen = HashSet::new();
        while !params.contains_key(base) {
            if !seen.insert(base) {
                return None;
            }
            let &(at, rhs) = self.defs.get(base)?;
            self.nodes.entry(base).or_default();
            if let Some(cast) = rhs.strip_prefix("bitcast ") {
                base = last_token(cast.split_once(" to ")?.0);
                continue;
            }
            let gep = strip_native_gep_flags(rhs.strip_prefix("getelementptr ")?);
            let parts = split_instruction_operands(gep);
            base = last_token(*parts.get(1)?);
            chain.push((at, parts));
        }
        let arg = params[base];
        if !arg.contains("byval(")
            && !arg.starts_with("ptr addrspace(2) ")
            && !(arg.starts_with("ptr addrspace(1) ") && !chain.is_empty())
        {
            return None;
        }
        Some(Load { base, ptr, align, chain })
    }

    // Project descriptor indices at the original choices, so branch-local values and
    // backedges stay on their own edges. Only the final load needs an image type.
    fn bound_array(
        &mut self,
        line: &str,
        loads: &[Option<Load<'a>>],
        param: &str,
        types: &Types,
    ) -> Option<String> {
        let array = parse_type(call_arguments(&param[param.find("byval(")?..])?).ok()?;
        let LlType::Array(element, count) = types.resolve(&array)? else { return None };
        if types.size_align(element)?.0 != 8 {
            return None;
        }
        let mut indices = Vec::new();
        for (k, load) in loads.iter().enumerate() {
            let mut index = None;
            for (_, parts) in &load.as_ref()?.chain {
                let source = parse_type(parts[0]).ok()?;
                let mut ty = &source;
                for (n, part) in parts[2..].iter().enumerate() {
                    let (width, value) = part.split_once(' ')?;
                    if n != 0 {
                        ty = match types.resolve(ty)? {
                            LlType::Array(elem, _) => elem,
                            LlType::Struct(fields) | LlType::PackedStruct(fields) if value == "0" => fields.first()?,
                            _ => return None,
                        };
                    }
                    if value == "0" {
                        continue;
                    }
                    if index.is_some() || types.size_align(ty)?.0 != 8 {
                        return None;
                    }
                    index = Some(if width == "i64" || !value.starts_with('%') {
                        value.to_owned()
                    } else {
                        let wide = format!("%{}.wide.{k}", self.prefix);
                        let text = self.nodes.get_mut(self.leaves[k])?;
                        *text = format!("  {wide} = sext {width} {value} to i64");
                        wide
                    });
                }
            }
            indices.push(index.unwrap_or_else(|| "0".to_owned()));
        }
        let selected = self.project("index", "i64", &indices)?;
        let base = loads.first()?.as_ref()?.base;
        let address = format!("%{}.addr", self.prefix);
        let handle = format!("%{}.tex", self.prefix);
        let op = replace_name(line, self.root, &handle);
        Some(format!(
            "  {address} = getelementptr [{count} x ptr addrspace(1)], ptr {base}, i64 0, i64 {selected}\n  {handle} = load ptr addrspace(1), ptr {address}, align 8\n{op}"
        ))
    }

    fn texture(
        &mut self,
        k: usize,
        load: Load<'a>,
        types: &Types,
        code: &mut Vec<String>,
    ) -> Option<String> {
        let Load { base, ptr, align, chain } = load;
        let mut address = base.to_owned();
        if ptr == "ptr" && !chain.is_empty() {
            address = format!("%{}.base.{k}", self.prefix);
            code.push(format!("  {address} = bitcast ptr {base} to ptr"));
        }
        for (step, (at, parts)) in chain.iter().enumerate().rev() {
            let source = parse_type(parts[0]).ok()?;
            let mut ty = &source;
            let mut gep = format!("getelementptr {}, {ptr} {address}", parts[0]);
            for (n, index) in parts[2..].iter().enumerate() {
                let (width, value) = index.split_once(' ')?;
                // A record member is a literal field number, never a descriptor index.
                if n != 0 {
                    match types.resolve(ty)? {
                        LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                            ty = fields.get(value.parse::<usize>().ok()?)?;
                            gep.push_str(&format!(", {index}"));
                            continue;
                        }
                        LlType::Array(element, _) => ty = element,
                        _ => return None,
                    }
                }
                if value == "0" {
                    gep.push_str(&format!(", {index}"));
                } else {
                    let mut values = vec!["0".to_owned(); self.leaves.len()];
                    values[k] = value.to_owned();
                    let safe = self.project(&format!("index.{k}.{at}.{n}"), width, &values)?;
                    gep.push_str(&format!(", {width} {safe}"));
                }
            }
            // A whole-object i64 copy omitted the field of the texture wrapper.
            if step == 0
                && matches!(types.resolve(ty),
                    Some(LlType::Struct(f) | LlType::PackedStruct(f)) if f.as_slice() == [LlType::Ptr(1)])
            {
                gep.push_str(", i32 0");
            }
            address = format!("%{}.addr.{k}.{at}", self.prefix);
            code.push(format!("  {address} = {gep}"));
        }
        let name = format!("%{}.tex.{k}", self.prefix);
        code.push(format!("  {name} = load ptr addrspace(1), {ptr} {address}, {align}"));
        Some(name)
    }

    fn emit(
        &mut self,
        line: &str,
        call: DirectCall<'_>,
        params: &HashMap<&str, &str>,
        types: &Types,
        effects: bool,
        next: &mut usize,
        device: Option<&(usize, String)>,
    ) -> Option<(String, Option<String>)> {
        let mut loads = Vec::new();
        for k in 0..self.leaves.len() {
            let leaf = self.leaves[k];
            let direct = device.is_some_and(|(index, _)| *index == k) || !self.addresses && params.contains_key(leaf);
            loads.push(if direct { None } else { Some(self.load(leaf, params)?) });
        }
        // Only collapse candidates that share the same descriptor array.
        if let [Some(first), rest @ ..] = loads.as_slice() {
            if params[first.base].contains("byval(")
                && rest.iter().all(|load| load.as_ref().is_some_and(|l| l.base == first.base))
            {
                // Plain selects of loaded image pointers are already folded by the SPIR-V pass.
                if self.choices.values().all(|c| matches!(c, Choice::Select { .. }))
                    && self.leaves.iter().all(|l| self.defs[l].1.starts_with("load ptr addrspace(1), "))
                    && loads.iter().flatten().all(|l| l.chain.iter().all(|(_, p)| p[0].ends_with(" x ptr addrspace(1)]")))
                {
                    return None;
                }
                return Some((self.bound_array(line, &loads, params[first.base], types)?, None));
            }
        }
        if self.addresses {
            return None;
        }
        let numbers: Vec<_> = (0..self.leaves.len()).map(|k| k.to_string()).collect();
        let tag = self.project("tag", "i32", &numbers)?;
        let mut code = Vec::new();
        let mut textures = Vec::new();
        for (k, load) in loads.into_iter().enumerate() {
            let texture = match load {
                Some(load) => self.texture(k, load, types, &mut code)?,
                None => device.filter(|(index, _)| *index == k)
                    .map_or_else(|| self.leaves[k].to_owned(), |(_, handle)| handle.clone()),
            };
            textures.push((k, texture));
        }
        if self.heap.len() > 1 {
            // Merge the masked handles at the use. The emitter selects their slot words.
            let first = self.heap[0];
            for &k in self.heap[1..].iter().rev() {
                let (_, handle) = textures.remove(k);
                let chosen = &mut textures[first].1;
                let test = format!("%{}.is.{k}", self.prefix);
                let slot = format!("%{}.heap.{k}", self.prefix);
                code.push(format!("  {test} = icmp eq i32 {tag}, {k}"));
                code.push(format!(
                    "  {slot} = select i1 {test}, ptr addrspace(1) {handle}, ptr addrspace(1) {chosen}"
                ));
                *chosen = slot;
            }
            // All heap tags fall through to the default. Bound cases keep their original tags.
            textures.swap(0, first);
        }
        if effects {
            let join = format!("{}.join", self.prefix);
            let case = |k| format!("{}.case.{k}", self.prefix);
            if textures.len() == 2 {
                let test = format!("%{}.second", self.prefix);
                code.push(format!("  {test} = icmp eq i32 {tag}, {}", textures[1].0));
                code.push(format!("  br i1 {test}, label %{}, label %{}", case(1), case(0)));
            } else {
                code.push(format!("  switch i32 {tag}, label %{} [", case(0)));
                for (k, (id, _)) in textures.iter().enumerate().skip(1) {
                    code.push(format!("    i32 {id}, label %{}", case(k)));
                }
                code.push("  ]".into());
            }
            let mut pairs = Vec::new();
            for (k, (_, texture)) in textures.iter().enumerate() {
                let label = case(k);
                code.push(format!("{label}:"));
                let mut op = replace_name(line, self.root, texture);
                if let Some(result) = call.result {
                    let name = format!("%{}.value.{k}", self.prefix);
                    op = replace_name(&op, result, &name);
                    pairs.push(format!("[ {name}, %{label} ]"));
                }
                code.push(op);
                code.push(format!("  br label %{join}"));
            }
            code.push(format!("{join}:"));
            if let Some(result) = call.result {
                let ty = split_top_level_whitespace(call.head).last().copied()?;
                code.push(format!("  {result} = phi {ty} {}", pairs.join(", ")));
            }
            return Some((code.join("\n"), Some(join)));
        }

        // The sampler helper matches a comma-terminated operand. A unary query ends in ')'.
        let unary = format!(" {})", self.root);
        let line = line.replacen(&unary, &format!(" {},)", self.root), 1);
        let leaves: Vec<_> = textures.iter().map(|(_, name)| name.as_str()).collect();
        let number = |value: &str| {
            if value == self.root {
                tag.clone()
            } else {
                textures.iter().find(|(_, name)| name == value).unwrap().0.to_string()
            }
        };
        for instruction in rewrite_call(&line, self.root, &leaves, &number, next)? {
            code.push(instruction.replace(",)", ")"));
        }
        Some((code.join("\n"), None))
    }
}

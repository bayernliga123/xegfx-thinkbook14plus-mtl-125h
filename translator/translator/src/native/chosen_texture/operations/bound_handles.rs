//! Recover typed descriptor loads from bitwise copies of bound-array elements.
use super::{names, parse_choice, parse_type, Choice, Defs, Plan, Types};
use crate::native::chosen_sampler::CALLS as SAMPLER_CALLS;
use crate::native::chosen_texture::{definition, replace_nodes};
use crate::native::ir::{LlType, LlValue};
use crate::native::lex::{direct_call, instruction_without_attachments, split_top_level};
use crate::native::parse::parse_typed_value;
use std::borrow::Cow;
use std::collections::{HashMap, HashSet};
use std::ops::Range;

const WORD: &str = "i64";
const LANES: &str = "<2 x i32>";
const PREFIX: &str = "%xtex.bits.";

pub(in crate::native::chosen_texture) fn lower_bound_handles(ll: &str) -> Cow<'_, str> {
    if !ll.contains(" = inttoptr i64 %") || !ll.contains("byval(") || ll.contains(PREFIX) {
        return Cow::Borrowed(ll);
    }
    let Some(types) = Types::new(ll, None) else { return Cow::Borrowed(ll) };
    let lines: Vec<_> = ll.split_inclusive('\n').collect();
    let mut edits = HashMap::new();
    let mut start = None;
    for (i, line) in lines.iter().enumerate() {
        if line.starts_with("define ") {
            start = Some(i);
        } else if line.trim_end() == "}" {
            if let Some(start) = start.take() {
                lower_function(&lines, start..i, &types, &mut edits);
            }
        }
    }
    if edits.is_empty() {
        Cow::Borrowed(ll)
    } else {
        Cow::Owned(lines.iter().enumerate().map(|(i, line)| edits.get(&i).map_or(*line, String::as_str)).collect())
    }
}

fn lower_function<'a>(
    lines: &[&'a str],
    body: Range<usize>,
    types: &Types,
    edits: &mut HashMap<usize, String>,
) {
    let Some(args) = super::call_arguments(lines[body.start]) else { return };
    let params: HashMap<_, _> = split_top_level(args, ',').into_iter()
        .map(|arg| (super::last_token(arg), arg)).collect();
    let defs: Defs<'a> = body.clone().filter_map(|i| {
        let (name, rhs) = definition(lines[i])?;
        Some((name, (i, rhs)))
    }).collect();
    let mut handles = HashSet::new();
    let mut users: HashMap<_, Vec<_>> = HashMap::new();
    for i in body.clone().skip(1) {
        let rhs = definition(lines[i]).map_or(lines[i], |(_, rhs)| rhs);
        for name in names(instruction_without_attachments(rhs)).filter(|name| defs.contains_key(name)) {
            users.entry(name).or_default().push(i);
        }
        let Some(call) = direct_call(lines[i]) else { continue };
        if !super::air_image_intrinsic(&call.callee[1..]) {
            continue;
        }
        for (arg, space) in split_top_level(call.args, ',').into_iter().zip([1, 2]) {
            if space == 2 && !SAMPLER_CALLS.iter().any(|stem| call.callee.starts_with(stem)) {
                break;
            }
            if arg.starts_with(if space == 1 { "ptr addrspace(1) " } else { "ptr addrspace(2) " }) {
                handles.insert((super::last_token(arg), space));
            }
        }
    }
    let mut plans: Vec<_> = handles.into_iter().filter_map(|(name, space)| {
        let &(at, rhs) = defs.get(name)?;
        let (root, ptr) = instruction_without_attachments(rhs).strip_prefix("inttoptr i64 ")?.split_once(" to ")?;
        if parse_type(ptr).ok()? != LlType::Ptr(space) {
            return None;
        }
        let prefix = format!("xtex.bits.{at}");
        let (mut plan, number_nodes) = trace(root, &defs, lines, prefix)?;
        let (base, count, index) = project_array(&mut plan, &params, types, space)?;
        let address = format!("%{}.addr", plan.prefix);
        let replacement = format!(
            "  {address} = getelementptr [{count} x {ptr}], ptr {base}, i64 0, i64 {index}\n  {name} = load {ptr}, ptr {address}, align 1\n"
        );
        Some((at, replacement, plan.nodes, number_nodes))
    }).collect();

    // Shared copies may feed several casts. Drop a plan if any use would still see a handle as bits.
    loop {
        let mut replaced = HashSet::new();
        for (at, _, _, numbers) in &plans {
            replaced.insert(*at);
            replaced.extend(numbers.iter().map(|name| defs[name].0));
        }
        let before = plans.len();
        plans.retain(|(_, _, _, numbers)| numbers.iter().all(|name| {
            users.get(name).into_iter().flatten().all(|at| replaced.contains(at))
        }));
        if plans.len() == before {
            break;
        }
    }
    plans.sort_unstable_by_key(|plan| plan.0);
    let mut nodes = HashMap::<_, String>::new();
    for (at, replacement, plan_nodes, _) in plans {
        edits.insert(at, replacement);
        for (name, code) in plan_nodes {
            let text = nodes.entry(name).or_default();
            if !text.is_empty() && !code.is_empty() {
                text.push('\n');
            }
            text.push_str(&code);
        }
    }
    replace_nodes(lines, body, &defs, edits, nodes);
}

fn trace<'a, 'd>(
    root: &'a str,
    defs: &'d Defs<'a>,
    lines: &[&'a str],
    prefix: String,
) -> Option<(Plan<'a, 'd>, HashSet<&'a str>)> {
    let mut plan = Plan {
        defs, root, prefix, choices: HashMap::new(), leaves: Vec::new(), heap: Vec::new(),
        addresses: false, nodes: HashMap::new(),
    };
    let mut work = vec![(root, WORD)];
    while let Some((name, ty)) = work.pop() {
        if plan.nodes.contains_key(name) {
            continue;
        }
        let &(at, rhs) = defs.get(name)?;
        plan.nodes.insert(name, String::new());
        if rhs.strip_prefix("load ").and_then(|r| r.split_once(',')).is_some_and(|(t, _)| t == ty) {
            plan.leaves.push(name);
        } else if let Some(cast) = instruction_without_attachments(rhs).strip_prefix("bitcast ") {
            let from_ty = if ty == WORD { LANES } else { WORD };
            let (from, to) = cast.rsplit_once(" to ")?;
            let value = from.strip_prefix(from_ty)?.strip_prefix(' ')?;
            if to != ty {
                return None;
            }
            plan.choices.insert(name, Choice::Alias(value));
            work.push((value, from_ty));
        } else {
            let (_, choice) = parse_choice(lines[at], if ty == WORD { "i64 " } else { "<2 x i32> " })?;
            work.extend(choice.values().into_iter().rev().map(|value| (value, ty)));
            plan.choices.insert(name, choice);
        }
    }
    let numbers = plan.nodes.keys().copied().collect();
    Some((plan, numbers))
}

fn project_array<'a>(
    plan: &mut Plan<'a, '_>,
    params: &HashMap<&str, &str>,
    types: &Types,
    space: u32,
) -> Option<(&'a str, u32, String)> {
    let mut indices = Vec::new();
    let mut base = None;
    let mut count = 0;
    for k in 0..plan.leaves.len() {
        let leaf = plan.leaves[k];
        let load = plan.load(leaf, params)?;
        if load.ptr != "ptr" || base.is_some_and(|base| base != load.base) {
            return None;
        }
        if base.is_none() {
            let arg = params[load.base];
            let ty = parse_type(super::call_arguments(&arg[arg.find("byval(")?..])?).ok()?;
            count = array_count(types, &ty, space)?;
            base = Some(load.base);
        }
        let (index, code) = flat_index(types, &load.chain, &format!("%{}.leaf.{k}", plan.prefix), count)?;
        plan.nodes.insert(leaf, code.join("\n"));
        indices.push(index);
    }
    Some((base?, count, plan.project("index", WORD, &indices)?))
}

fn array_count(types: &Types, ty: &LlType, space: u32) -> Option<u32> {
    let mut ty = ty;
    let mut count = None::<u32>;
    loop {
        ty = match types.resolve(ty)? {
            LlType::Array(item, n) => {
                count = Some(count.unwrap_or(1).checked_mul(*n)?);
                item
            }
            LlType::Struct(fields) | LlType::PackedStruct(fields) if fields.len() == 1 => &fields[0],
            LlType::Ptr(s) if *s == space && types.size_align(ty)?.0 == 8 => return count.filter(|n| *n != 0),
            _ => return None,
        };
    }
}

fn flat_index(
    types: &Types,
    chain: &[(usize, Vec<&str>)],
    prefix: &str,
    count: u32,
) -> Option<(String, Vec<String>)> {
    let mut fixed = 0i64;
    let mut dynamic = Vec::new();
    let mut code = Vec::new();
    for (_, parts) in chain.iter().rev() {
        let source = parse_type(parts[0]).ok()?;
        let mut ty = &source;
        for (i, part) in parts[2..].iter().enumerate() {
            let index = parse_typed_value(part).ok()?;
            if i != 0 {
                let actual = types.resolve(ty)?;
                ty = match actual {
                    LlType::Array(item, _) => item,
                    LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                        let LlValue::Int(member) = index.value else { return None };
                        let member = usize::try_from(member).ok()?;
                        let offset = *types.offsets(actual, fields)?.get(member)?;
                        if offset % 8 != 0 {
                            return None;
                        }
                        fixed = fixed.checked_add(i64::try_from(offset / 8).ok()?)?;
                        fields.get(member)?
                    }
                    _ => return None,
                };
                if matches!(actual, LlType::Struct(_) | LlType::PackedStruct(_)) {
                    continue;
                }
            }
            let bits = match index.ty {
                LlType::Int(bits @ 1..=64) => bits,
                LlType::Bool => 1,
                _ => return None,
            };
            let stride = types.size_align(ty)?.0;
            let literal = match index.value {
                LlValue::Int(value) | LlValue::Hex(value) => value as i64,
                LlValue::SignedInt(value) => value,
                LlValue::Zero | LlValue::Bool(false) => 0,
                LlValue::Bool(true) => -1,
                LlValue::Local(mut value) => {
                    if stride % 8 != 0 {
                        return None;
                    }
                    if bits < 64 {
                        value = arithmetic(&mut code, prefix, format!("sext i{bits} {value} to i64"));
                    }
                    if stride != 8 {
                        value = arithmetic(&mut code, prefix, format!("mul i64 {value}, {}", stride / 8));
                    }
                    dynamic.push(value);
                    continue;
                }
                _ => return None,
            };
            let signed = (literal << (64 - bits)) >> (64 - bits);
            let offset = signed.checked_mul(i64::try_from(stride).ok()?)?;
            if offset % 8 != 0 {
                return None;
            }
            fixed = fixed.checked_add(offset / 8)?;
        }
    }
    if dynamic.is_empty() && !(0..i64::from(count)).contains(&fixed) {
        return None;
    }
    if fixed != 0 || dynamic.is_empty() {
        dynamic.push(fixed.to_string());
    }
    let index = dynamic.into_iter().reduce(|a, b| arithmetic(&mut code, prefix, format!("add i64 {a}, {b}")))?;
    Some((index, code))
}

fn arithmetic(code: &mut Vec<String>, prefix: &str, rhs: String) -> String {
    let value = format!("{prefix}.{}", code.len());
    code.push(format!("  {value} = {rhs}"));
    value
}

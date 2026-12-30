//! Elements of a texture array argument that are chosen by value. The compiler merges (`select`, `phi`) pointers into the
//! array, or the handles loaded through them, and a merged handle does not show its texture. An index does: the array
//! may be indexed at run time. So the number of the element takes the place of its pointer and of its handle, and every
//! texture call loads the handle by that number. Only after a refusal; any other use of an element keeps the refusal.
use crate::fxhash::HashMap;
use crate::native::ir::parse_cache::rewrite_pass;
use crate::native::{local_names, matching_paren, split_instruction_operands, split_top_level, strip_comment};

const HANDLE: &str = "ptr addrspace(1)";
const ARRAY: &str = " x ptr addrspace(1)])";

pub(crate) fn rewrite(ll: &str) -> Option<String> {
    if !ll.contains(ARRAY) || !ll.contains("!\"air.texture\"") {
        return None;
    }
    rewrite_pass("array_elements", ll, |ll| {
        let inlined = crate::native::inline_all_internal_calls_ungated(ll);
        by_number(inlined.as_deref().unwrap_or(ll))
    })
}

/// What a name of the web stands for: element `number` of the argument `array`. A name whose number is another name's
/// is resolved when it is used, because a phi may come before the values it merges.
#[derive(Clone)]
struct Element<'a> {
    array: &'a str,
    handle: bool,
    number: Number<'a>,
}

#[derive(Clone)]
enum Number<'a> {
    Is(String),
    Of(&'a str),
}

fn by_number(ll: &str) -> Option<String> {
    let lines: Vec<&str> = ll.lines().collect();
    let mut out: Vec<String> = Vec::with_capacity(lines.len());
    let (mut at, mut merges) = (0, 0);
    while at < lines.len() {
        out.push(lines[at].to_owned());
        at += 1;
        if !lines[at - 1].starts_with("define ") || !lines[at - 1].contains(ARRAY) {
            continue;
        }
        let end = at + lines[at..].iter().position(|l| *l == "}")?;
        merges += function(lines[at - 1], &lines[at..end], &mut out)?;
        at = end;
    }
    (merges > 0).then(|| out.join("\n") + "\n")
}

/// The body with numbers in place of elements, and how many merges it had.
fn function<'a>(header: &'a str, body: &[&'a str], out: &mut Vec<String>) -> Option<usize> {
    let open = header.find('(')?;
    let mut types: HashMap<&str, &str> = HashMap::default();
    for parameter in split_top_level(&header[open + 1..matching_paren(header, open)?], ',') {
        // `[5 x ptr addrspace(1)` without its bracket
        if let Some((_, rest)) = parameter.split_once("byval(").filter(|(_, rest)| rest.contains(ARRAY)) {
            types.insert(local_names(parameter).last()?, rest.split_once("])")?.0);
        }
    }
    let mut web: HashMap<&str, Element> = types.keys()
        .map(|array| (*array, Element { array, handle: false, number: Number::Is("0".into()) })).collect();
    let code: Vec<&str> = body.iter().map(|&l| strip_comment(l).trim()).collect();
    let mut merges = 0;
    loop {
        let before = web.len();
        for line in &code {
            let Some((name, rhs)) = line.split_once(" = ").filter(|(name, _)| name.starts_with('%') && !web.contains_key(name)) else {
                continue;
            };
            if let Some(element) = defined(name, rhs, &web, &types)? {
                merges += (rhs.starts_with("phi ") || rhs.starts_with("select ")) as usize;
                web.insert(name, element);
            }
        }
        if web.len() == before {
            break;
        }
    }
    let number = |name: &'a str, array: &str| number_of(&web, name, array);
    let mut loads = 0;
    for (line, code) in body.iter().zip(&code) {
        let definition = code.split_once(" = ").filter(|(name, _)| web.contains_key(name));
        if let Some((name, rhs)) = definition {
            let array = web[name].array;
            if let Some(rest) = rhs.strip_prefix("phi ") {
                let arms = rest[rest.find('[')?..].split('[').skip(1).map(|arm| {
                    let (value, block) = arm.split_once(',')?;
                    Some(format!("[ {}, {} ]", number(value.trim(), array)?, block.split_once(']')?.0.trim()))
                }).collect::<Option<Vec<_>>>()?;
                out.push(format!("  {name} = phi i64 {}", arms.join(", ")));
            } else if let Some(rest) = rhs.strip_prefix("select ") {
                let parts = split_instruction_operands(rest);
                let [condition, yes, no] = parts.as_slice() else { return None };
                let [yes, no] = [yes, no].map(|arm| arm.split_whitespace().last().and_then(|v| number(v, array)));
                out.push(format!("  {name} = select {condition}, i64 {}, i64 {}", yes?, no?));
            } else if let Number::Is(text) = &web[name].number {
                if text == name {
                    // a narrow index: gep indices are signed
                    let index = split_top_level(rhs, ',').pop()?.trim();
                    out.push(format!("  {name} = sext {index} to i64"));
                }
            }
            continue;
        }
        let mut used: Vec<&str> = local_names(code).filter(|n| web.contains_key(n)).collect();
        if used.is_empty() {
            out.push((*line).to_owned());
            continue;
        }
        used.sort_unstable();
        used.dedup();
        if !code.contains("call ") || !code.contains(" @air.") || used.iter().any(|n| !web[n].handle) {
            return None;
        }
        let mut call = (*line).to_owned();
        for name in used {
            let array = web[name].array;
            let handle = format!("%nvmtl.element.{loads}");
            loads += 1;
            out.push(format!("  {handle}.at = getelementptr inbounds {}], ptr {array}, i64 0, i64 {}", types[array], number(name, array)?));
            out.push(format!("  {handle} = load {HANDLE}, ptr {handle}.at, align 8"));
            call = super::local_field_forward::replace_token(&call, name, &handle);
        }
        out.push(call);
    }
    Some(merges)
}

fn number_of<'a>(web: &HashMap<&'a str, Element<'a>>, mut name: &'a str, array: &str) -> Option<String> {
    if matches!(name, "undef" | "poison") {
        return Some("undef".into());
    }
    for _ in 0..=web.len() {
        let element = web.get(name).filter(|e| e.array == array)?;
        match &element.number {
            Number::Is(text) => return Some(text.clone()),
            Number::Of(other) => name = other,
        }
    }
    None
}

/// The element a new name stands for, if its operands belong to the web. `None` stops the rewrite.
fn defined<'a>(name: &'a str, rhs: &'a str, web: &HashMap<&'a str, Element<'a>>, types: &HashMap<&'a str, &'a str>) -> Option<Option<Element<'a>>> {
    let last = |text: &'a str| text.split_whitespace().last();
    if let Some(rest) = rhs.strip_prefix("getelementptr ") {
        let parts = split_top_level(rest.trim_start_matches("inbounds "), ',');
        let Some(pointer) = parts.get(1).and_then(|p| last(p)) else { return Some(None) };
        let Some(base) = web.get(pointer).filter(|b| !b.handle) else { return Some(None) };
        let indices = &parts[2..];
        if indices.iter().all(|i| last(i) == Some("0")) {
            return Some(Some(Element { number: Number::Of(pointer), ..base.clone() }));
        }
        // an element of the whole array, not a step from another element
        let whole = number_of(web, pointer, base.array).as_deref() == Some("0") && parts[0].trim().strip_suffix(']') == Some(types[base.array]);
        let [first, index] = indices else { return None };
        if !whole || last(first) != Some("0") {
            return None;
        }
        let index = index.trim();
        let number = match index.strip_prefix("i64 ") {
            Some(index) => index.to_owned(),
            None => match last(index)?.parse::<u32>() {
                Ok(index) => index.to_string(),
                Err(_) => name.to_owned(),
            },
        };
        return Some(Some(Element { number: Number::Is(number), ..base.clone() }));
    }
    let of = |value: &'a str, handle: bool| web.get(value).map(|e| Element { array: e.array, handle, number: Number::Of(value) });
    if let Some(rest) = rhs.strip_prefix("load ptr addrspace(1), ptr ") {
        let pointer = rest.split(',').next()?.trim();
        return Some(of(pointer, true).filter(|_| !web[pointer].handle));
    }
    if let Some(rest) = rhs.strip_prefix("bitcast ptr ") {
        return Some(rest.strip_suffix(" to ptr").and_then(|value| of(value, false)));
    }
    let (values, handle): (Vec<&str>, bool) = if let Some(rest) = rhs.strip_prefix("phi ptr ") {
        (rest.split('[').skip(1).filter_map(|arm| Some(arm.split_once(',')?.0.trim())).collect(), rest.starts_with("addrspace(1)"))
    } else if let Some(rest) = rhs.strip_prefix("select ") {
        let parts = split_instruction_operands(rest);
        let [_, yes, no] = parts.as_slice() else { return Some(None) };
        (vec![last(yes)?, last(no)?], yes.trim().starts_with(HANDLE))
    } else {
        return Some(None);
    };
    Some(values.iter().find_map(|v| web.get(v)).map(|e| Element { array: e.array, handle, number: Number::Is(name.to_owned()) }))
}

#[cfg(test)]
pub(super) mod tests {
    use super::rewrite;
    use crate::passes::Stage;
    use crate::spirv_module::{load_bytes, Module, Operand};
    use spirv::Op;

    /// The constants that the image of the only fetch is computed from: the table words of the textures it may read.
    pub(in crate::native) fn constants_behind_the_fetch(module: &Module) -> Vec<u32> {
        let fetches: Vec<_> = module.all_inst_iter().filter(|i| i.class.opcode == Op::ImageFetch).collect();
        assert_eq!(fetches.len(), 1);
        let (mut open, mut seen, mut constants) = (vec![fetches[0].operands[0].clone()], Vec::new(), Vec::new());
        while let Some(operand) = open.pop() {
            let Operand::IdRef(id) = operand else { continue };
            if seen.contains(&id) { continue }
            seen.push(id);
            let Some(def) = module.all_inst_iter().find(|i| i.result_id == Some(id)) else { continue };
            match (def.class.opcode, def.operands.first()) {
                (Op::Constant, Some(Operand::LiteralBit32(value))) => constants.push(*value),
                _ => open.extend(def.operands.iter().cloned()),
            }
        }
        constants
    }

    /// A kernel with five textures in an array, one more texture and one buffer; the body ends in block `last`.
    fn kernel(body: &str) -> String {
        format!(r#"
target triple = "spirv-unknown-vulkan1.2"
%struct.t = type {{ ptr addrspace(1) }}
define void @k(ptr nocapture readonly byval([5 x ptr addrspace(1)]) %ta, ptr addrspace(1) %single, ptr addrspace(1) %out, i32 %x) {{
entry:
  %c = icmp ugt i32 %x, 7
  %p1 = getelementptr inbounds [5 x ptr addrspace(1)], ptr %ta, i64 0, i64 1
  %p4 = getelementptr inbounds [5 x ptr addrspace(1)], ptr %ta, i64 0, i64 4
{body}
  %r = call {{ <4 x float>, i8 }} @air.read_texture_2d.v4f32(ptr addrspace(1) nocapture readonly %h, <2 x i32> zeroinitializer, i32 0)
  %v = extractvalue {{ <4 x float>, i8 }} %r, 0
  store <4 x float> %v, ptr addrspace(1) %out, align 16
  ret void
}}
declare {{ <4 x float>, i8 }} @air.read_texture_2d.v4f32(ptr addrspace(1), <2 x i32>, i32)
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4, !5, !6}}
!3 = !{{i32 0, !"air.texture", !"air.location_index", i32 0, i32 5, !"air.sample", !"air.arg_type_name", !"array<texture2d<float, sample>, 5>", !"air.arg_name", !"ta"}}
!4 = !{{i32 1, !"air.texture", !"air.location_index", i32 5, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"single"}}
!5 = !{{i32 2, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"float4", !"air.arg_name", !"out"}}
!6 = !{{i32 3, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"x"}}
"#)
    }

    const MERGED: &str = "  %p = select i1 %c, ptr %p4, ptr %p1
  %h0 = load ptr addrspace(1), ptr %p, align 8
  br i1 %c, label %then, label %last
then:
  %same = bitcast ptr %ta to ptr
  %q = getelementptr inbounds [5 x ptr addrspace(1)], ptr %same, i64 0, i32 %x
  %field = getelementptr inbounds %struct.t, ptr %q, i64 0, i32 0
  %h1 = load ptr addrspace(1), ptr %field, align 8, !noalias !2
  br label %last
last:
  %h = phi ptr addrspace(1) [ %h0, %entry ], [ %h1, %then ]";

    #[test]
    fn merged_elements_become_one_number_and_one_load() {
        let text = rewrite(&kernel(MERGED)).unwrap();
        for line in [
            "  %p = select i1 %c, i64 4, i64 1",
            "  %q = sext i32 %x to i64",
            "  %h = phi i64 [ %p, %entry ], [ %q, %then ]",
            "  %nvmtl.element.0.at = getelementptr inbounds [5 x ptr addrspace(1)], ptr %ta, i64 0, i64 %h",
        ] {
            assert!(text.lines().any(|l| l == line), "{line}\n{text}");
        }
        assert!(text.contains("nocapture readonly %nvmtl.element.0,"), "{text}");
    }

    #[test]
    fn a_chosen_element_is_read_once_through_the_heap() {
        let bytes = crate::translate_sanitized_native(&kernel(MERGED), Stage::Kernel, &std::env::temp_dir()).unwrap();
        let module = load_bytes(bytes).unwrap();
        assert!(crate::spirv_module::descriptor_bindings_in_set(&module, 2).contains(&0));
        // The bound textures stand from word 64 of the table on: the five elements, and 69 is the sixth texture.
        let words = constants_behind_the_fetch(&module);
        assert!(words.contains(&64) && !words.contains(&69), "{words:?}");
    }

    #[test]
    fn a_merge_with_another_texture_or_an_unknown_use_is_left_alone() {
        for body in [
            // one arm is no element
            "  %e = load ptr addrspace(1), ptr %p1, align 8\n  %h = select i1 %c, ptr addrspace(1) %e, ptr addrspace(1) %single",
            // the handle goes through memory
            "  %slot = alloca ptr addrspace(1), align 8\n  %p = select i1 %c, ptr %p4, ptr %p1\n  %e = load ptr addrspace(1), ptr %p, align 8\n  store ptr addrspace(1) %e, ptr %slot, align 8\n  %h = load ptr addrspace(1), ptr %slot, align 8",
            // a step from an element is no element number of the array
            "  %p = select i1 %c, ptr %p4, ptr %p1\n  %n = getelementptr inbounds [5 x ptr addrspace(1)], ptr %p, i64 0, i64 1\n  %h = load ptr addrspace(1), ptr %n, align 8",
            // nothing is chosen
            "  %h = load ptr addrspace(1), ptr %p4, align 8",
        ] {
            assert_eq!(rewrite(&kernel(body)), None, "{body}");
        }
    }
}

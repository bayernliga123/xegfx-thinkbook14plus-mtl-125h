//! Apple's OpenGL runs the vertex and the tessellation control stage as one kernel, and that kernel takes its vertices as a
//! `patch_control_point`: `call { T0, T1 } @f(i32 %i, ptr %p)` gives the attributes of vertex `%i`. When `%i` is the position
//! of the thread in the grid this is what `[[stage_in]]` gives, so the kernel is written that way. With another index the
//! module stays as it is and is refused.

use super::byte_locals::names;
use super::lex::{direct_call, matching_paren, split_top_level};

/// The text behind `!12 = !{`, without the brace at the end.
fn node<'a>(ll: &'a str, id: &str) -> Option<&'a str> {
    let head = format!("{id} = !{{");
    ll.lines().find_map(|line| line.strip_prefix(&head)?.trim_end().strip_suffix('}'))
}

/// The parameter whose role this is.
fn parameter(ll: &str, inputs: &[&str], role: &str) -> Option<usize> {
    inputs.iter().find_map(|id| {
        let parts = split_top_level(node(ll, id)?, ',');
        (parts.get(1)?.trim() == role).then(|| parts[0].trim().strip_prefix("i32 ")?.parse().ok())?
    })
}

pub(super) fn rewrite(ll: &str) -> Option<String> {
    if !ll.contains("!\"air.patch_control_point_input\"") {
        return None;
    }
    let entry = ll.lines().find_map(|line| line.strip_prefix("!air.kernel = !{")?.strip_suffix('}'))?;
    let entry: Vec<_> = split_top_level(node(ll, entry)?, ',').into_iter().map(str::trim).collect();
    let (kernel, inputs_id) = (entry.first()?.rsplit(' ').next()?, *entry.get(2)?);
    let inputs: Vec<_> = split_top_level(node(ll, inputs_id)?, ',').into_iter().map(str::trim).collect();
    let points_id = *inputs.iter().find(|id| node(ll, id).is_some_and(|n| n.contains("!\"air.patch_control_point_input\"")))?;
    let points: Vec<_> = split_top_level(node(ll, points_id)?, ',').into_iter().map(str::trim).collect();
    let index: usize = points.first()?.strip_prefix("i32 ")?.parse().ok()?;
    let function = node(ll, points.get(2)?)?.rsplit(' ').next()?;
    let fields = points[3..].iter().map(|id| node(ll, id)).collect::<Option<Vec<_>>>()?;

    let define = ll.lines().find(|line| line.starts_with("define ") && names(line).next() == Some(kernel))?;
    let open = define.find(kernel)? + kernel.len();
    let close = matching_paren(define, open)?;
    let params: Vec<_> = split_top_level(&define[open + 1..close], ',').into_iter().map(str::trim).collect();
    let name = |at: usize| names(params.get(at)?).last();
    let handle = name(index)?;
    let start = ll.find(define)?;
    let body = &ll[start + define.len()..];
    let body = &body[..body.find("\n}")?];

    // where the index comes from
    let made = |value: &str| body.lines().find_map(|line| line.trim_start().strip_prefix(value)?.strip_prefix(" = "));
    let x_of = |value: &str, role: &str| {
        let Some(vector) = parameter(ll, &inputs, role).and_then(name) else { return false };
        made(value).is_some_and(|rhs| rhs.starts_with("extractelement ") && names(rhs).eq([vector]) && rhs.ends_with(" 0"))
            || value == vector
    };
    let group = ll.lines().find_map(|line| line.split_once("!\"air.max_work_group_size\", i32 ")?.1.strip_suffix('}'));
    let operands = |value: &str, op: &str| {
        let rhs = made(value)?.strip_prefix(op)?;
        let (a, b) = rhs.rsplit_once(", ")?;
        Some([a.rsplit(' ').next()?.to_string(), b.to_string()])
    };
    let first_of_group = |value: &str| operands(value, "mul ").is_some_and(|[a, b]| {
        [(&a, &b), (&b, &a)].iter().any(|(n, at)| Some(n.as_str()) == group && x_of(at, "!\"air.threadgroup_position_in_grid\""))
    });
    let is_position = |value: &str| x_of(value, "!\"air.thread_position_in_grid\"")
        || operands(value, "add ").is_some_and(|[a, b]| {
            [(&a, &b), (&b, &a)].iter().any(|(at, first)| x_of(at, "!\"air.thread_position_in_threadgroup\"") && first_of_group(first))
        });

    let mut types: Option<Vec<&str>> = None;
    let mut new_body = String::with_capacity(body.len());
    let mut calls = 0;
    for line in body.split_inclusive('\n') {
        if !names(line).any(|n| n == handle || n == function) {
            new_body.push_str(line);
            continue;
        }
        let call = direct_call(line).filter(|call| call.callee == function)?;
        let (result, args) = (call.result?, split_top_level(call.args, ','));
        let [at, pointer] = args[..] else { return None };
        if names(pointer).last() != Some(handle) || !is_position(at.trim().rsplit(' ').next()?) {
            return None;
        }
        let head = call.head.trim();
        let whole = &head[head.find("{ ")?..];
        let members: Vec<_> = split_top_level(whole.strip_prefix('{')?.strip_suffix('}')?, ',').into_iter().map(str::trim).collect();
        if members.len() != fields.len() || types.as_ref().is_some_and(|types| *types != members) {
            return None;
        }
        let mut from = "undef".to_string();
        for (n, ty) in members.iter().enumerate() {
            let to = if n + 1 == members.len() { result.to_string() } else { format!("%nvmtl.point.{calls}.{n}") };
            let value = if n == 0 { handle.to_string() } else { format!("%nvmtl.attribute.{n}") };
            new_body.push_str(&format!("  {to} = insertvalue {whole} {from}, {ty} {value}, {n}\n"));
            from = to;
        }
        types = Some(members);
        calls += 1;
    }
    let types = types?;

    let mut signature: Vec<_> = params.iter().map(|p| p.to_string()).collect();
    signature[index] = format!("{} {handle}", types[0]);
    signature.extend((1..types.len()).map(|n| format!("{} %nvmtl.attribute.{n}", types[n])));
    let mut next = 1 + ll.lines().filter_map(|line| line.strip_prefix('!')?.split_once(" = ")?.0.parse::<u32>().ok()).max()?;
    let mut nodes = String::new();
    let mut list = inputs.join(", ");
    for (n, field) in fields.iter().enumerate().skip(1) {
        nodes.push_str(&format!("!{next} = !{{i32 {}, !\"air.stage_in\", {field}}}\n", params.len() + n - 1));
        list.push_str(&format!(", !{next}"));
        next += 1;
    }
    let mut out = String::with_capacity(ll.len() + 1024);
    out.push_str(&ll[..start]);
    out.push_str(&format!("{}({}{}", &define[..open], signature.join(", "), &define[close..]));
    out.push_str(&new_body);
    for line in ll[start + define.len() + body.len()..].split_inclusive('\n') {
        if line.starts_with(&format!("{points_id} = ")) {
            out.push_str(&format!("{points_id} = !{{i32 {index}, !\"air.stage_in\", {}}}\n{nodes}", fields[0]));
        } else if line.starts_with(&format!("{inputs_id} = ")) {
            out.push_str(&format!("{inputs_id} = !{{{list}}}\n"));
        } else if !(line.starts_with("declare ") && names(line).next() == Some(function)) {
            out.push_str(line);
        }
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    const KERNEL: &str = r#"declare { <4 x float>, <2 x float> } @point(i32, ptr)
define void @k(ptr %0, <2 x i32> %1, <2 x i32> %2, ptr addrspace(1) %3) {
entry:
  %4 = extractelement <2 x i32> %1, i64 0
  %5 = mul i32 30, %4
  %6 = extractelement <2 x i32> %2, i64 0
  %7 = add i32 %6, %5
  %8 = call { <4 x float>, <2 x float> } @point(i32 %7, ptr %0) #3
  %9 = extractvalue { <4 x float>, <2 x float> } %8, 0
  store <4 x float> %9, ptr addrspace(1) %3, align 16
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2, !9}
!1 = !{}
!2 = !{!3, !6, !7, !8}
!3 = !{i32 0, !"air.patch_control_point_input", !10, !4, !5}
!4 = !{!"air.location_index", i32 0, i32 1, !"attrib_0"}
!5 = !{!"air.location_index", i32 3, i32 1, !"attrib_3"}
!6 = !{i32 1, !"air.threadgroup_position_in_grid"}
!7 = !{i32 2, !"air.thread_position_in_threadgroup"}
!8 = !{i32 3, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write"}
!9 = !{!"air.max_work_group_size", i32 30}
!10 = !{!"air.patch_control_point_function", ptr @point}
"#;

    #[test]
    fn the_vertex_of_the_thread_is_its_stage_input() {
        let out = super::rewrite(KERNEL).expect("rewritten");
        for text in [
            "define void @k(<4 x float> %0, <2 x i32> %1, <2 x i32> %2, ptr addrspace(1) %3, <2 x float> %nvmtl.attribute.1) {",
            "  %nvmtl.point.0.0 = insertvalue { <4 x float>, <2 x float> } undef, <4 x float> %0, 0\n",
            "  %8 = insertvalue { <4 x float>, <2 x float> } %nvmtl.point.0.0, <2 x float> %nvmtl.attribute.1, 1\n",
            "!2 = !{!3, !6, !7, !8, !11}\n",
            "!3 = !{i32 0, !\"air.stage_in\", !\"air.location_index\", i32 0, i32 1, !\"attrib_0\"}\n",
            "!11 = !{i32 4, !\"air.stage_in\", !\"air.location_index\", i32 3, i32 1, !\"attrib_3\"}\n",
        ] {
            assert!(out.contains(text), "{text}\n{out}");
        }
        assert!(!out.contains("call "), "{out}");
    }

    #[test]
    fn another_vertex_is_not_the_stage_input_of_the_thread() {
        for (from, to) in [("mul i32 30", "mul i32 16"), ("%7 = add", "%7 = sub"), ("%2, i64 0", "%2, i64 1"), ("@point(i32 %7", "@point(i32 %6")] {
            assert!(KERNEL.contains(from));
            assert_eq!(super::rewrite(&KERNEL.replace(from, to)), None, "{to}");
        }
    }
}

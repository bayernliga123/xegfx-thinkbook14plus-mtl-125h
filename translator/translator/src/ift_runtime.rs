use crate::fxhash::HashSet;
use crate::meta::{AirIntersectionFamily, AirIntersectionInstancing};

pub const OPAQUE_TRIANGLE_ID: u64 = 0x8000_0000_0000_0001;
pub const TABLE_BUFFERS: u64 = 31;

#[derive(Debug, Clone)]
struct IsectFn {
    id: u64,
    symbol: String,
    bounding_box: bool,
    result_ty: String,
    params: Vec<(String, Role)>,
    // The function returns {accept_intersection, continue_search} rather than the bare accept flag.
    continue_search: bool,
}

#[derive(Debug, Clone, PartialEq)]
enum Role {
    Origin,
    Direction,
    MinDistance,
    MaxDistance,
    PrimitiveId,
    GeometryId,
    InstanceId,
    UserInstanceId,
    WorldOrigin,
    WorldDirection,
    Barycentric,
    FrontFacing,
    Distance,
    Buffer(u64),
    // The ray payload the caller handed air.intersect: a pointer into the calling kernel's own storage that
    // every intersection function in a real ray-tracing shader reads and writes. The shader converter declares
    // it in the ray-data address space, so the pointer is cast on the way in.
    Payload,
    // The instance transforms. A ray query reports both, so these are getters like the rest.
    ObjectToWorld,
    WorldToObject,
    // Where this instance's and this geometry's entries start in the intersection function table. We already
    // take both out of the shader-binding-table record to pick the function to call, so the arguments repeat
    // that arithmetic rather than introducing a second source for it.
    InstanceTableOffset,
    GeometryTableOffset,
}

fn metadata_nodes(module: &str) -> crate::fxhash::HashMap<String, String> {
    module
        .lines()
        .filter_map(|l| {
            let t = l.trim_start();
            if !t.starts_with('!') {
                return None;
            }
            let (k, v) = t.split_once(" = ")?;
            Some((k.trim().to_string(), v.trim().to_string()))
        })
        .collect()
}

fn node_refs(body: &str) -> Vec<String> {
    body.split(|c: char| c == ',' || c == '{' || c == '}' || c.is_whitespace())
        .filter(|t| t.starts_with('!') && t[1..].chars().all(|c| c.is_ascii_digit()) && t.len() > 1)
        .map(str::to_string)
        .collect()
}

fn role_of(node: &str) -> Result<(u32, Role), String> {
    let idx: u32 = node
        .split("i32 ")
        .nth(1)
        .and_then(|s| s.split(|c: char| !c.is_ascii_digit()).next())
        .and_then(|s| s.parse().ok())
        .ok_or_else(|| format!("intersection function argument node has no index: {node}"))?;
    let quoted: Vec<&str> = node
        .split("!\"")
        .skip(1)
        .map(|s| s.split('"').next().unwrap_or(""))
        .collect();
    let role = match quoted.first().copied().unwrap_or("") {
        "air.origin" => Role::Origin,
        "air.direction" => Role::Direction,
        "air.min_distance" => Role::MinDistance,
        "air.max_distance" => Role::MaxDistance,
        "air.primitive_id" => Role::PrimitiveId,
        "air.geometry_id" => Role::GeometryId,
        "air.instance_id" => Role::InstanceId,
        "air.user_instance_id" => Role::UserInstanceId,
        "air.world_space_origin" => Role::WorldOrigin,
        "air.world_space_direction" => Role::WorldDirection,
        "air.barycentric_coord" => Role::Barycentric,
        "air.front_facing" => Role::FrontFacing,
        "air.distance" => Role::Distance,
        "air.payload" => Role::Payload,
        "air.object_to_world_transform" => Role::ObjectToWorld,
        "air.world_to_object_transform" => Role::WorldToObject,
        "air.instance_intersection_function_table_offset" => Role::InstanceTableOffset,
        "air.geometry_intersection_function_table_offset" => Role::GeometryTableOffset,
        "air.buffer" => {
            let loc = node
                .split("!\"air.location_index\", i32 ")
                .nth(1)
                .and_then(|s| s.split(|c: char| !c.is_ascii_digit()).next())
                .and_then(|s| s.parse::<u64>().ok())
                .ok_or_else(|| {
                    format!("intersection function buffer argument has no location: {node}")
                })?;
            if loc >= TABLE_BUFFERS {
                return Err(format!("intersection function buffer(%{loc}) is past the table's {TABLE_BUFFERS} buffer slots"));
            }
            Role::Buffer(loc)
        }
        other => {
            return Err(format!(
                "intersection function argument role {other} is not carried yet"
            ))
        }
    };
    Ok((idx, role))
}

fn intersection_functions(
    candidates: &[(String, String)],
    tags: &str,
) -> Result<Vec<IsectFn>, String> {
    let mut out = Vec::new();
    for (k, (symbol, module)) in candidates.iter().enumerate() {
        let nodes = metadata_nodes(module);
        let Some(list) = nodes.get("!air.intersection") else {
            continue;
        };
        // a function in a namespace has a quoted name: @"ns::f"
        let global = crate::linked_functions::llvm_global(symbol)?;
        let at = format!("{global},");
        let entry = node_refs(list)
            .into_iter()
            .filter_map(|r| nodes.get(&r).cloned())
            .find(|n| n.contains(&at));
        let Some(entry) = entry else { continue };
        let bounding_box = entry.contains("!\"air.bounding_box\"");
        if !bounding_box && !entry.contains("!\"air.triangle\"") {
            return Err(format!("intersection function {symbol}: only bounding_box and triangle functions are carried"));
        }
        for want in tags.split('.').filter(|t| !t.is_empty()) {
            if !entry.contains(&format!("!\"air.{want}\"")) {
                return Err(format!(
                    "intersection function {symbol} does not declare the query's tag {want}"
                ));
            }
        }
        let def = module
            .lines()
            .find(|l| l.trim_start().starts_with("define ") && l.contains(&format!("{global}(")))
            .ok_or_else(|| {
                format!("intersection function {symbol}: no definition in its module")
            })?;
        let head = def.trim_start().trim_start_matches("define ");
        let at_sym = head.find(&format!("{global}(")).unwrap();
        let ret_part = &head[..at_sym];
        let result_ty = ret_part
            .split_whitespace()
            .filter(|w| {
                !matches!(
                    *w,
                    "internal"
                        | "noundef"
                        | "zeroext"
                        | "signext"
                        | "local_unnamed_addr"
                        | "dso_local"
                        | "fastcc"
                        | "hidden"
                )
            })
            .collect::<Vec<_>>()
            .join(" ");
        // The results the function declares, in order. A triangle function returns either the bare accept flag
        // or, as the shader converter's any-hit wrapper does, accept paired with continue_search: false there
        // means stop traversal and keep what is already committed.
        let results: Vec<String> = node_refs(&entry)
            .first()
            .and_then(|r| nodes.get(r))
            .map(|list| {
                node_refs(list)
                    .into_iter()
                    .filter_map(|r| nodes.get(&r))
                    .map(|n| {
                        n.split("!\"")
                            .nth(1)
                            .and_then(|s| s.split('"').next())
                            .unwrap_or("")
                            .to_string()
                    })
                    .collect()
            })
            .unwrap_or_default();
        let two_member = result_ty == "<{ i1, i1 }>" || result_ty == "{ i1, i1 }";
        let continue_search = !bounding_box
            && two_member
            && results == ["air.accept_intersection", "air.continue_search"];
        let ok_result = if bounding_box {
            result_ty == "<{ i1, float }>" || result_ty == "{ i1, float }"
        } else {
            result_ty == "i1" || continue_search
        };
        if !ok_result {
            return Err(format!(
                "intersection function {symbol}: result {result_ty} declaring {results:?} is not carried \
                 (bool, or {{accept, continue_search}}, for triangles; {{bool, float}} for boxes)"
            ));
        }
        let open = head.find('(').unwrap();
        let close = head
            .rfind(')')
            .ok_or("definition without a parameter list")?;
        let param_types: Vec<String> = split_top(&head[open + 1..close])
            .into_iter()
            .map(|p| {
                let toks: Vec<&str> = p.split_whitespace().collect();
                let mut ty = Vec::new();
                for t in toks {
                    if t.starts_with('%')
                        || t.starts_with('"')
                        || matches!(
                            t,
                            "noundef"
                                | "nocapture"
                                | "readonly"
                                | "writeonly"
                                | "nonnull"
                                | "captures(none)"
                        )
                    {
                        break;
                    }
                    ty.push(t);
                }
                ty.join(" ")
            })
            .collect();
        let args_node = node_refs(&entry)
            .get(1)
            .and_then(|r| nodes.get(r))
            .cloned()
            .ok_or_else(|| format!("{symbol}: no argument list node"))?;
        let mut roles = vec![None; param_types.len()];
        for r in node_refs(&args_node) {
            let n = nodes
                .get(&r)
                .ok_or_else(|| format!("{symbol}: argument node {r} missing"))?;
            let (i, role) = role_of(n)?;
            *roles.get_mut(i as usize).ok_or_else(|| {
                format!(
                    "{symbol}: argument {i} beyond its {} parameters",
                    param_types.len()
                )
            })? = Some(role);
        }
        let mut params = Vec::new();
        for (i, (ty, role)) in param_types.into_iter().zip(roles).enumerate() {
            params.push((
                ty,
                role.ok_or_else(|| format!("{symbol}: parameter {i} has no argument role"))?,
            ));
        }
        out.push(IsectFn {
            id: k as u64 + 1,
            symbol: global[1..].to_string(),
            bounding_box,
            result_ty,
            params,
            continue_search,
        });
    }
    Ok(out)
}

fn split_top(s: &str) -> Vec<String> {
    let (mut depth, mut cur, mut out) = (0i32, String::new(), Vec::new());
    for c in s.chars() {
        match c {
            '(' | '{' | '<' | '[' => depth += 1,
            ')' | '}' | '>' | ']' => depth -= 1,
            _ => {}
        }
        if c == ',' && depth == 0 {
            out.push(cur.trim().to_string());
            cur.clear();
        } else {
            cur.push(c);
        }
    }
    if !cur.trim().is_empty() {
        out.push(cur.trim().to_string());
    }
    out
}

fn arg_type(a: &str) -> Result<String, String> {
    let a = a.trim();
    let bytes: Vec<char> = a.chars().collect();
    let close_of = |open: char, close: char| -> Option<usize> {
        let mut d = 0i32;
        for (i, c) in bytes.iter().enumerate() {
            if *c == open {
                d += 1;
            }
            if *c == close {
                d -= 1;
                if d == 0 {
                    return Some(i);
                }
            }
        }
        None
    };
    let ty = if a.starts_with("<{") {
        close_of('<', '>').map(|e| a[..=e].to_string())
    } else if a.starts_with('<') {
        close_of('<', '>').map(|e| a[..=e].to_string())
    } else if a.starts_with('{') {
        close_of('{', '}').map(|e| a[..=e].to_string())
    } else if a.starts_with("ptr addrspace(") {
        a.find(')').map(|e| a[..=e].to_string())
    } else {
        a.split_whitespace().next().map(str::to_string)
    };
    ty.ok_or_else(|| format!("intersection tables: operand type of {a} did not parse"))
}

fn defining_line<'a>(entry_body: &'a str, value: &str) -> Option<&'a str> {
    let key = format!("{value} = ");
    entry_body
        .lines()
        .find(|l| l.trim_start().starts_with(&key))
}

/// The operand that holds the table: only a query with instancing has a mask in front of it.
fn table_operand(args: &[String]) -> Option<&str> {
    args.get(if args.len() == 20 { 6 } else { 5 })?.split_whitespace().last()
}

/// Whether a function other than the entry makes a query with a table.
fn helper_queries_a_table(ll: &str, entry: &str) -> bool {
    let mut helper = false;
    ll.lines().any(|line| {
        if line.starts_with("define ") {
            helper = !line.contains(&format!("{entry}("));
        }
        let Some(at) = line.find("@air.intersect.").or_else(|| line.find("@air.intersect(")) else { return false };
        let (Some(open), Some(close)) = (line[at..].find('('), line.rfind(')')) else { return false };
        helper && line.contains("call ") && at + open < close
            && table_operand(&split_top(&line[at + open + 1..close])).is_some_and(|table| table != "null")
    })
}

pub fn rewrite_runtime_intersection_tables(
    ll: &str,
    entry: &str,
    candidates: &[(String, String)],
) -> Result<String, String> {
    let entry = &crate::linked_functions::llvm_global(entry)?;
    // Without intersection functions a table holds opaque triangles at most, which a plain query accepts.
    let functions = candidates.iter().any(|(_, module)| module.contains("!air.intersection = "));
    // The query loop needs the table's address, which a helper has only as a parameter.
    let mut inlined = None;
    if functions && ll.contains("!\"air.intersection_function_table\"") && helper_queries_a_table(ll, entry) {
        inlined = crate::native::inline_all_internal_calls_ungated(ll);
        if inlined.as_deref().is_none_or(|ll| helper_queries_a_table(ll, entry)) {
            return Err("intersection tables: a ray query with a table in a helper function is not carried yet".into());
        }
    }
    let ll = inlined.as_deref().unwrap_or(ll);
    let def_at = ll
        .find(&format!("{entry}("))
        .and_then(|at| ll[..at].rfind("define "))
        .ok_or_else(|| format!("intersection tables: entry {entry} has no definition"))?;
    let body_end = ll[def_at..]
        .find("\n}\n")
        .map(|e| def_at + e + 3)
        .ok_or("intersection tables: entry body is unterminated")?;
    let mut lines: Vec<String> = ll[def_at..body_end].lines().map(str::to_string).collect();
    let mut declares: Vec<String> = Vec::new();
    let mut table_params: HashSet<u32> = HashSet::default();
    let mut n = 0usize;
    let mut i = 1usize;
    while i < lines.len() {
        let line = lines[i].clone();
        let Some(call_at) = line.find("@air.intersect.").or_else(|| line.find("@air.intersect(")) else {
            i += 1;
            continue;
        };
        if !line.contains("call ") {
            i += 1;
            continue;
        }
        let name_end = line[call_at..]
            .find('(')
            .map(|e| call_at + e)
            .ok_or("air.intersect call without arguments")?;
        let tags = line[call_at + "@air.intersect".len()..name_end].trim_start_matches('.').to_string();
        if tags.contains("motion") || tags.contains("curve") {
            return Err(format!(
                "intersection tables: air.intersect.{tags} (motion / curve) is not carried yet"
            ));
        }
        let close = line.rfind(')').ok_or("air.intersect call unterminated")?;
        let args = split_top(&line[name_end + 1..close]);
        let table_value = table_operand(&args).unwrap_or("").to_string();
        let body_text = lines.join("\n");
        let is_null = defining_line(&body_text, &table_value)
            .is_some_and(|d| d.contains("@air.get_null_intersection_function_table"));
        if is_null || table_value == "null" {
            i += 1;
            continue;
        }
        if args.len() != 20 && !functions {
            i += 1;
            continue;
        }
        let family = AirIntersectionFamily::parse(line[call_at + 1..name_end].trim_matches('"'))?
            .ok_or("air.intersect call without a family")?;
        if family.instancing == AirIntersectionInstancing::MultiLevel || family.intersection_function_buffer {
            return Err(format!("intersection tables: air.intersect.{tags} is not carried yet"));
        }
        if args.len() != family.argument_count() {
            return Err(format!(
                "intersection tables: air.intersect.{tags} has {} operands, expected {}",
                args.len(),
                family.argument_count()
            ));
        }
        let fns = intersection_functions(candidates, &tags)?;
        // The payload is the ray's own scratch: the caller allocates it, every intersection function reads and
        // writes it, and the shading afterwards reads what they left. A ray that passes none is legal only when
        // no function asks for one - carrying a null pointer into a function that writes through it would
        // corrupt whatever address zero resolves to on the device.
        if args[family.intersection_table_argument_index() + 1].split_whitespace().last() == Some("null")
            && fns
                .iter()
                .any(|f| f.params.iter().any(|(_, r)| *r == Role::Payload))
        {
            return Err(
                "intersection tables: an intersection function takes a payload but the ray passes none"
                    .to_string(),
            );
        }
        // Metadata counts parameters by position; compiled source names them, so the name is no number.
        let define = &lines[0];
        let entry_params = split_top(&define[define.find('(').map_or(0, |at| at + 1)..define.rfind(')').unwrap_or(define.len())])
            .iter()
            .filter_map(|p| p.split_whitespace().last().map(str::to_string))
            .collect::<Vec<String>>();
        if let Some(at) = entry_params.iter().position(|p| *p == table_value) {
            table_params.insert(at as u32);
        }
        let (res, _) = line
            .split_once(" = ")
            .ok_or("air.intersect result unnamed")?;
        let res = res.trim().to_string();
        let ret_ty = line[line.find("call ").unwrap() + 5..call_at]
            .trim()
            .to_string();
        let mut orig = None;
        for j in (1..i).rev() {
            let t = lines[j].trim();
            if let Some((lbl, _)) = t.split_once(':') {
                if !lbl.is_empty()
                    && !lbl.contains(' ')
                    && !t.starts_with(';')
                    && !lbl.starts_with('%')
                {
                    orig = Some(format!("%{lbl}"));
                    break;
                }
            }
        }
        let orig = match orig {
            Some(l) => l,
            None => {
                let head = &lines[0];
                let open = head.find('(').ok_or("entry define without parameters")?;
                let closep = head.rfind(')').ok_or("entry define unterminated")?;
                format!("%{}", split_top(&head[open + 1..closep]).len())
            }
        };
        let prefix = format!("ift{n}");
        n += 1;
        let members = result_members(ll, &ret_ty)?;
        let mut prologue = Vec::new();
        let inline = emit_inline(
            &prefix, &res, &ret_ty, &members, &tags, &family, &args, &entry_params, &fns, &mut declares, &mut prologue,
        )?;
        if !prologue.is_empty() {
            // After the define, and after a leading label if the body has one: an instruction placed BEFORE
            // that label would sit in an implicit first block with no terminator.
            let at = if lines
                .get(1)
                .is_some_and(|l| l.trim_end().ends_with(':') && !l.trim_start().starts_with(';'))
            {
                2
            } else {
                1
            };
            let n = prologue.len();
            lines.splice(at..at, prologue);
            i += n;
        }
        let mut succ = Vec::new();
        let mut k = i + 1;
        while k < lines.len() {
            let t = lines[k].trim_start();
            let is_term = t.starts_with("br ")
                || t.starts_with("switch ")
                || t.starts_with("ret ")
                || t.starts_with("ret\n")
                || t == "ret void"
                || t.starts_with("unreachable");
            if is_term {
                let mut term = lines[k].clone();
                if t.starts_with("switch ") {
                    let mut m = k + 1;
                    while m < lines.len() && !lines[m - 1].contains(']') {
                        term.push_str(&lines[m]);
                        m += 1;
                    }
                }
                for part in term.split("label ").skip(1) {
                    if let Some(l) = part.split([',', ' ', ']']).next() {
                        succ.push(l.trim().to_string());
                    }
                }
                break;
            }
            k += 1;
        }
        let cont = format!("%{prefix}.cont");
        for s in &succ {
            let want = format!("{}:", s.trim_start_matches('%'));
            if let Some(at) = lines.iter().position(|l| {
                l.trim_start().starts_with(&want)
                    && (l.trim_start().len() == want.len()
                        || l.trim_start()[want.len()..].starts_with(' '))
            }) {
                let mut m = at + 1;
                while m < lines.len() && lines[m].contains(" = phi ") {
                    lines[m] = lines[m].replace(&format!(", {orig} ]"), &format!(", {cont} ]"));
                    m += 1;
                }
            }
        }
        let mut repl: Vec<String> = vec![format!("  br label %{prefix}.entry")];
        repl.extend(inline.lines().map(str::to_string));
        repl.push(format!("{prefix}.cont:"));
        let rl = repl.len();
        lines.splice(i..=i, repl);
        i += rl;
    }
    if n == 0 {
        return Ok(ll.to_string());
    }
    let mut out = String::with_capacity(ll.len() + 16384);
    out.push_str(&ll[..def_at]);
    out.push_str(&lines.join("\n"));
    out.push('\n');
    out.push_str(&ll[body_end..]);
    out.push('\n');
    let mut have: HashSet<String> = out
        .lines()
        .filter(|l| l.trim_start().starts_with("declare ") || l.trim_start().starts_with("define "))
        .filter_map(|l| {
            l.find('@')
                .map(|a| l[a..].split('(').next().unwrap_or("").to_string())
        })
        .collect();
    for d in declares {
        let g = d
            .find('@')
            .map(|a| d[a..].split('(').next().unwrap_or("").to_string())
            .unwrap_or_default();
        if have.insert(g) {
            out.push_str(&d);
            out.push('\n');
        }
    }
    for (_, module) in candidates {
        append_module_dedupe(&mut out, module);
    }
    let mut result = String::with_capacity(out.len() + 256);
    for line in out.lines() {
        let mut l = line.to_string();
        if l.trim_start().starts_with('!') && l.contains("!\"air.intersection_function_table\"") {
            let idx = l
                .split("!{i32 ")
                .nth(1)
                .and_then(|r| r.split(',').next())
                .and_then(|v| v.trim().parse::<u32>().ok());
            if idx.is_some_and(|i| table_params.contains(&i)) {
                l = l.replacen("!\"air.intersection_function_table\"", "!\"air.buffer\"", 1);
                let at = l
                    .find("!\"air.arg_type_name\", !\"intersection_function_table")
                    .ok_or_else(|| {
                        format!("intersection table metadata has an unexpected shape: {line}")
                    })?;
                let tail_start = at + "!\"air.arg_type_name\", !\"".len();
                let close = l[tail_start..]
                    .find('"')
                    .ok_or("intersection table metadata type name unterminated")?
                    + tail_start
                    + 1;
                l.replace_range(at..close, "!\"air.address_space\", i32 1, !\"air.arg_type_size\", i32 8, !\"air.arg_type_align_size\", i32 8, !\"air.arg_type_name\", !\"ulong\"");
            }
        }
        result.push_str(&l);
        result.push('\n');
    }
    Ok(result)
}

fn append_module_dedupe(output: &mut String, module: &str) {
    // Two candidates can define different types under one name - see disambiguate_module().
    let module = &crate::linked_functions::disambiguate_module(output, module);
    let already: HashSet<String> = output
        .lines()
        .filter_map(|l| {
            let t = l.trim_start();
            if t.starts_with("define ") || t.starts_with("declare ") {
                t.find('@')
                    .map(|at| t[at..].split('(').next().unwrap_or("").to_string())
            } else if t.starts_with('@') {
                t.split(" = ").next().map(|g| g.trim().to_string())
            } else {
                None
            }
        })
        .collect();
    let mut skipping = false;
    for line in module.lines() {
        let t = line.trim_start();
        if skipping {
            if t == "}" {
                skipping = false;
            }
            continue;
        }
        if t.starts_with("define ") || t.starts_with("declare ") {
            let g = t
                .find('@')
                .map(|at| t[at..].split('(').next().unwrap_or("").to_string())
                .unwrap_or_default();
            if already.contains(&g) {
                skipping = t.starts_with("define ") && !t.ends_with('}');
                continue;
            }
        } else if t.starts_with('@') {
            if let Some(g) = t.split(" = ").next() {
                if already.contains(g.trim()) {
                    continue;
                }
            }
        }
        if t.starts_with("; ModuleID =")
            || t.starts_with("source_filename =")
            || t.starts_with("target datalayout =")
            || t.starts_with("target triple =")
            || t.starts_with("attributes #")
            || t.starts_with('!')
        {
            continue;
        }
        output.push_str(line);
        output.push('\n');
    }
}

// The members of air.intersect's result. The shader converter returns a NAMED struct (%struct.IntersectRet),
// so the literal text of the call's result type is no longer the member list and has to be resolved against the
// module's type definitions; the returned value keeps the named type, because the kernel's own extractvalue
// instructions name it.
fn result_members(ll: &str, ret_ty: &str) -> Result<Vec<String>, String> {
    let ty = ret_ty.trim();
    if !ty.starts_with('%') {
        return Ok(split_top(ty.trim_start_matches('{').trim_end_matches('}')));
    }
    let head = format!("{ty} = type ");
    let body = ll
        .lines()
        .find_map(|l| l.trim_start().strip_prefix(&head))
        .ok_or_else(|| format!("intersection tables: result type {ty} has no definition"))?;
    let open = body
        .find('{')
        .ok_or_else(|| format!("intersection tables: result type {ty} is not a struct"))?;
    let close = body
        .rfind('}')
        .ok_or_else(|| format!("intersection tables: result type {ty} is unterminated"))?;
    Ok(split_top(&body[open + 1..close]))
}

fn emit_inline(
    p: &str,
    res: &str,
    ret_ty: &str,
    members: &[String],
    tags: &str,
    family: &AirIntersectionFamily,
    args: &[String],
    entry_params: &[String],
    fns: &[IsectFn],
    declares: &mut Vec<String>,
    // Lines the caller puts at the top of the function's first block. A slot has to be declared there: an
    // alloca in a block the traversal loop re-enters is a new variable each time round, and the emitter puts
    // its OpVariable where it finds it, which is not where SPIR-V allows one.
    prologue: &mut Vec<String>,
) -> Result<String, String> {
    // `intersector<>` has no tags, and its query functions no suffix.
    let dot_tags = &if tags.is_empty() { String::new() } else { format!(".{tags}") };
    let q = |f: &str| format!("@air.{f}_intersection_query{dot_tags}");
    let get = |what: &str, ty: &str, committed: bool, decl: &mut Vec<String>| -> String {
        let g = format!(
            "@air.get_{}_{what}_intersection_query{dot_tags}",
            if committed { "committed" } else { "candidate" }
        );
        decl.push(format!("declare {ty} {g}(ptr)"));
        format!("call {ty} {g}(ptr %{p}.q)")
    };
    let mut names = Vec::new();
    for a in args.iter() {
        let ty = arg_type(a)?;
        let rest = a.trim()[ty.len()..].trim();
        let value = rest
            .split_whitespace()
            .skip_while(|w| {
                matches!(
                    *w,
                    "readonly" | "noundef" | "nocapture" | "captures(none)" | "nonnull"
                )
            })
            .collect::<Vec<_>>()
            .join(" ");
        names.push((ty, value));
    }
    let named = |i: usize| -> String { format!("{} {}", names[i].0, names[i].1) };
    declares.push(format!("declare ptr {}()", q("allocate")));
    // A structure that is a parameter of the entry goes in as that pointer, like in a call without a table.
    // The shader converter instead hands the shader an address out of the dispatch-rays arguments: that one
    // goes in as its 64-bit value, because passing the loaded pointer left a value the emitter models only as
    // a raw address, so the reset call referenced an id defined nowhere.
    let direct = entry_params.contains(&names[4].1);
    let structure = if direct { names[4].0.clone() } else { "i64".to_string() };
    // origin, direction, range, structure and, with instancing, the mask; then the table, the payload and its size, which
    // the query does not take; then the options, one flag more with instancing.
    let table = family.intersection_table_argument_index();
    let (masks, flags) = if family.instancing == AirIntersectionInstancing::None { ("", "") } else { ("i32, ", ", i1") };
    declares.push(format!(
        "declare void {}(ptr, <3 x float>, <3 x float>, float, float, {structure}, {masks}i32, i32, i32, i32, i32, i32, i32, i32, i32, i1{flags})",
        q("reset")
    ));
    declares.push(format!("declare i1 {}(ptr)", q("next")));
    declares.push(format!(
        "declare void @air.commit_triangle_intersection_intersection_query{dot_tags}(ptr)"
    ));
    declares.push(format!(
        "declare void @air.commit_bounding_box_intersection_intersection_query{dot_tags}(ptr, float)"
    ));
    let mut s = String::new();
    s.push_str(&format!(
        "{p}.entry:\n  %{p}.q = call ptr {}()\n",
        q("allocate")
    ));
    if !direct {
        s.push_str(&format!("  %{p}.asaddr = ptrtoint {} to i64\n", named(4)));
    }
    let reset_args: Vec<String> = (0..table)
        .chain(table + 3..args.len())
        .map(|i| {
            if i == 4 && !direct {
                format!("i64 %{p}.asaddr")
            } else {
                named(i)
            }
        })
        .collect();
    s.push_str(&format!(
        "  call void {}(ptr %{p}.q, {})\n  br label %{p}.loop\n",
        q("reset"),
        reset_args.join(", ")
    ));
    s.push_str(&format!("{p}.loop:\n  %{p}.more = call i1 {}(ptr %{p}.q)\n  br i1 %{p}.more, label %{p}.cand, label %{p}.done\n", q("next")));
    let x = |n: &str| format!("%{p}.{n}");
    s.push_str(&format!("{p}.cand:\n"));
    s.push_str(&format!(
        "  {} = {}\n",
        x("ty"),
        get("intersection_type", "i32", false, declares)
    ));
    s.push_str(&format!(
        "  {} = {}\n",
        x("sbt"),
        get("nvmtl_sbt_offset", "i32", false, declares)
    ));
    s.push_str(&format!(
        "  {} = {}\n",
        x("geo"),
        get("geometry_id", "i32", false, declares)
    ));
    s.push_str(&format!(
        "  {b} = and i32 {sbt}, 8388607\n  {f} = lshr i32 {sbt}, 23\n  {g} = mul i32 {f}, {geo}\n  {sl} = add i32 {b}, {g}\n",
        b = x("base"), sbt = x("sbt"), f = x("addg"), g = x("gadd"), geo = x("geo"), sl = x("slot")
    ));
    s.push_str(&format!(
        "  {} = add i32 {}, {TABLE_BUFFERS}\n  {} = zext i32 {} to i64\n",
        x("slotw"),
        x("slot"),
        x("slot64"),
        x("slotw")
    ));
    s.push_str(&format!(
        "  {} = getelementptr i64, ptr addrspace(1) {}, i64 {}\n  {} = load i64, ptr addrspace(1) {}, align 8\n",
        x("idp"), names[table].1, x("slot64"), x("fid"), x("idp")
    ));
    s.push_str(&format!(
        "  {} = icmp eq i32 {}, 2\n  br i1 {}, label %{p}.box, label %{p}.tri\n",
        x("isbox"),
        x("ty"),
        x("isbox")
    ));
    let boxes: Vec<&IsectFn> = fns.iter().filter(|f| f.bounding_box).collect();
    let tris: Vec<&IsectFn> = fns.iter().filter(|f| !f.bounding_box).collect();
    s.push_str(&format!(
        "{p}.box:\n  switch i64 {}, label %{p}.loop [",
        x("fid")
    ));
    for f in &boxes {
        s.push_str(&format!(" i64 {}, label %{p}.box{}", f.id, f.id));
    }
    s.push_str(" ]\n");
    s.push_str(&format!(
        "{p}.tri:\n  switch i64 {}, label %{p}.tri_commit [ i64 0, label %{p}.tri_commit i64 {OPAQUE_TRIANGLE_ID}, label %{p}.tri_commit",
        x("fid")
    ));
    for f in &tris {
        s.push_str(&format!(" i64 {}, label %{p}.tri{}", f.id, f.id));
    }
    s.push_str(" ]\n");
    s.push_str(&format!(
        "{p}.tri_commit:\n  call void @air.commit_triangle_intersection_intersection_query{dot_tags}(ptr %{p}.q)\n  br label %{p}.loop\n"
    ));
    for f in boxes.iter().chain(tris.iter()) {
        let lbl = format!("{p}.{}{}", if f.bounding_box { "box" } else { "tri" }, f.id);
        s.push_str(&format!("{lbl}:\n"));
        s.push_str(&format!(
            "  %{lbl}.cty = {}\n",
            get("intersection_type", "i32", true, declares)
        ));
        s.push_str(&format!(
            "  %{lbl}.cd = {}\n",
            get("distance", "float", true, declares)
        ));
        s.push_str(&format!("  %{lbl}.none = icmp eq i32 %{lbl}.cty, 0\n  %{lbl}.max = select i1 %{lbl}.none, float {}, float %{lbl}.cd\n", names[3].1));
        let mut call_args = Vec::new();
        for (k, (ty, role)) in f.params.iter().enumerate() {
            let mut v = format!("%{lbl}.p{k}");
            let line = match role {
                Role::Origin => format!("  {v} = {}\n", get("ray_origin", ty, false, declares)),
                Role::Direction => format!("  {v} = {}\n", get("ray_direction", ty, false, declares)),
                Role::MinDistance => format!("  {v} = fadd float {}, 0.0\n", names[2].1),
                Role::MaxDistance => format!("  {v} = fadd float %{lbl}.max, 0.0\n"),
                Role::PrimitiveId => format!("  {v} = {}\n", get("primitive_id", ty, false, declares)),
                Role::GeometryId => format!("  {v} = {}\n", get("geometry_id", ty, false, declares)),
                Role::InstanceId => format!("  {v} = {}\n", get("instance_id", ty, false, declares)),
                Role::UserInstanceId => format!("  {v} = {}\n", get("user_instance_id", ty, false, declares)),
                Role::WorldOrigin | Role::WorldDirection => {
                    let g = if *role == Role::WorldOrigin { "world_space_ray_origin" } else { "world_space_ray_direction" };
                    declares.push(format!("declare {ty} @air.get_{g}_intersection_query{dot_tags}(ptr)"));
                    format!("  {v} = call {ty} @air.get_{g}_intersection_query{dot_tags}(ptr %{p}.q)\n")
                }
                Role::Barycentric => format!("  {v} = {}\n", get("triangle_barycentric_coord", ty, false, declares)),
                Role::FrontFacing => format!("  {v} = {}\n", get("triangle_front_facing", ty, false, declares)),
                Role::Distance => format!("  {v} = {}\n", get("triangle_distance", ty, false, declares)),
                Role::Buffer(loc) => format!(
                    "  {v}.at = getelementptr ptr addrspace(1), ptr addrspace(1) {}, i64 {loc}\n  {v} = load {ty}, ptr addrspace(1) {v}.at, align 8\n",
                    names[table].1
                ),
                // The caller's payload pointer, passed straight through. The converter declares the parameter
                // in AIR's ray-data space while the caller holds the payload in its own, and both map to the
                // same storage, so the call names the callee's type and no cast is emitted: an address-space
                // cast here would be a no-op the emitter has no reason to carry.
                Role::Payload => {
                    v = names[table + 1].1.clone();
                    String::new()
                }
                // The instance transforms. The query reports a four-column matrix by value; the shader
                // converter declares the parameter as a POINTER to one, so the value is stored into a slot of
                // the ray query's own frame and the slot is what the function receives.
                Role::ObjectToWorld | Role::WorldToObject => {
                    let what = if *role == Role::ObjectToWorld {
                        "object_to_world_transform"
                    } else {
                        "world_to_object_transform"
                    };
                    let column = "<3 x float>";
                    let four = format!("{{ {column}, {column}, {column}, {column} }}");
                    if ty.starts_with("ptr") {
                        let call = get(what, &four, false, declares);
                        prologue.push(format!("  {v} = alloca {four}, align 16"));
                        format!("  {v}.m = {call}\n  store {four} {v}.m, {ty} {v}, align 16\n")
                    } else {
                        format!("  {v} = {}\n", get(what, ty, false, declares))
                    }
                }
                Role::InstanceTableOffset => format!("  {v} = add {ty} {}, 0\n", x("base")),
                Role::GeometryTableOffset => format!("  {v} = add {ty} {}, 0\n", x("gadd")),
            };
            s.push_str(&line);
            call_args.push(format!("{ty} {v}"));
        }
        if f.bounding_box {
            s.push_str(&format!(
                "  %{lbl}.r = call {} @{}({})\n",
                f.result_ty,
                f.symbol,
                call_args.join(", ")
            ));
            s.push_str(&format!("  %{lbl}.acc = extractvalue {} %{lbl}.r, 0\n  %{lbl}.t = extractvalue {} %{lbl}.r, 1\n", f.result_ty, f.result_ty));
            s.push_str(&format!(
                "  %{lbl}.ge = fcmp oge float %{lbl}.t, {}\n  %{lbl}.le = fcmp ole float %{lbl}.t, %{lbl}.max\n  %{lbl}.in = and i1 %{lbl}.ge, %{lbl}.le\n  %{lbl}.ok = and i1 %{lbl}.acc, %{lbl}.in\n",
                names[2].1
            ));
            s.push_str(&format!(
                "  br i1 %{lbl}.ok, label %{lbl}.commit, label %{p}.loop\n{lbl}.commit:\n"
            ));
            s.push_str(&format!(
                "  call void @air.commit_bounding_box_intersection_intersection_query{dot_tags}(ptr %{p}.q, float %{lbl}.t)\n  br label %{p}.loop\n"
            ));
        } else if f.continue_search {
            s.push_str(&format!(
                "  %{lbl}.r = call {} @{}({})\n",
                f.result_ty,
                f.symbol,
                call_args.join(", ")
            ));
            s.push_str(&format!(
                "  %{lbl}.acc = extractvalue {t} %{lbl}.r, 0\n  %{lbl}.go = extractvalue {t} %{lbl}.r, 1\n",
                t = f.result_ty
            ));
            // accept commits this hit; continue_search then decides whether traversal goes on. Leaving the
            // loop IS the termination - the committed intersection is what the query reports either way, so
            // this needs no separate terminate operation.
            s.push_str(&format!(
                "  br i1 %{lbl}.acc, label %{lbl}.commit, label %{lbl}.skip\n"
            ));
            s.push_str(&format!(
                "{lbl}.commit:\n  call void @air.commit_triangle_intersection_intersection_query{dot_tags}(ptr %{p}.q)\n  br label %{lbl}.skip\n"
            ));
            s.push_str(&format!(
                "{lbl}.skip:\n  br i1 %{lbl}.go, label %{p}.loop, label %{p}.done\n"
            ));
        } else {
            s.push_str(&format!(
                "  %{lbl}.acc = call i1 @{}({})\n",
                f.symbol,
                call_args.join(", ")
            ));
            s.push_str(&format!(
                "  br i1 %{lbl}.acc, label %{p}.tri_commit, label %{p}.loop\n"
            ));
        }
    }
    s.push_str(&format!("{p}.done:\n"));
    use crate::meta::AirIntersectionResultField as Field;
    let fields = family.result_fields();
    if fields.len() != members.len() || fields.iter().zip(members).any(|(f, m)| f.llvm_type() != m.trim()) {
        return Err(format!("intersection tables: result {ret_ty} is not the one of air.intersect.{tags}"));
    }
    let mut agg = "undef".to_string();
    // the columns of both instance transforms: world_to_object first
    const TRANSFORMS: [&str; 2] = ["world_to_object_transform", "object_to_world_transform"];
    let four = "{ <3 x float>, <3 x float>, <3 x float>, <3 x float> }";
    for (slot, field) in fields.iter().enumerate() {
        let what = match field {
            Field::IntersectionType => "intersection_type",
            Field::Distance => "distance",
            Field::PrimitiveId => "primitive_id",
            Field::GeometryId => "geometry_id",
            Field::OpaquePointer => continue, // set to null below
            Field::InstanceId => "instance_id",
            Field::UserInstanceId => "user_instance_id",
            Field::Barycentrics => "triangle_barycentric_coord",
            Field::FrontFacing => "triangle_front_facing",
            Field::WorldSpaceVector(k) => {
                let (t, c) = (k / 4, k % 4);
                if c == 0 {
                    s.push_str(&format!("  %{p}.m{t} = {}\n", get(TRANSFORMS[t as usize], four, true, declares)));
                }
                s.push_str(&format!("  %{p}.c{slot} = extractvalue {four} %{p}.m{t}, {c}\n"));
                ""
            }
            Field::InstanceLevel | Field::CurveParameter => {
                return Err(format!("intersection tables: air.intersect.{tags} is not carried yet"));
            }
        };
        if !what.is_empty() {
            s.push_str(&format!("  %{p}.c{slot} = {}\n", get(what, field.llvm_type(), true, declares)));
        }
        s.push_str(&format!(
            "  %{p}.agg{slot} = insertvalue {ret_ty} {agg}, {} %{p}.c{slot}, {slot}\n",
            field.llvm_type()
        ));
        agg = format!("%{p}.agg{slot}");
    }
    s.push_str(&format!(
        "  {res} = insertvalue {ret_ty} {agg}, {} null, 4\n  br label %{p}.cont\n",
        members[4]
    ));
    Ok(s)
}

#[cfg(test)]
mod tests {
    use super::*;

    const KERNEL: &str = r#"define void @k(ptr addrspace(1) %0, ptr addrspace(1) %1, ptr addrspace(1) %2) {
  %4 = tail call { i32, float, i32, i32, ptr addrspace(1), i32, i32, <2 x float>, i1 } @air.intersect.instancing.triangle_data(<3 x float> zeroinitializer, <3 x float> <float 0.000000e+00, float 0.000000e+00, float 1.000000e+00>, float 0.000000e+00, float 1.000000e+01, ptr addrspace(1) readonly %0, i32 255, ptr addrspace(1) readonly %2, ptr null, i64 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 3, i32 -1, i32 -1, i32 0, i1 false, i1 false) #1
  %5 = extractvalue { i32, float, i32, i32, ptr addrspace(1), i32, i32, <2 x float>, i1 } %4, 1
  store float %5, ptr addrspace(1) %1, align 4
  ret void
}
"#;
    const SPHERE: &str = r#"define <{ i1, float }> @sphereIntersection(<3 x float> noundef %0, <3 x float> noundef %1, float noundef %2, float noundef %3, i32 noundef %4, ptr addrspace(1) noundef readonly "air-buffer-no-alias" %5) local_unnamed_addr #3 {
  %7 = insertvalue <{ i1, float }> undef, i1 true, 0
  %8 = insertvalue <{ i1, float }> %7, float %2, 1
  ret <{ i1, float }> %8
}
!air.intersection = !{!35}
!35 = !{ptr @sphereIntersection, !36, !39, !"air.bounding_box", !"air.instancing", !"air.triangle_data"}
!36 = !{!37, !38}
!37 = !{!"air.accept_intersection", !"air.arg_type_name", !"bool", !"air.arg_name", !"accept"}
!38 = !{!"air.distance", !"air.arg_type_name", !"float", !"air.arg_name", !"distance"}
!39 = !{!40, !41, !42, !43, !44, !45}
!40 = !{i32 0, !"air.origin", !"air.arg_type_name", !"float3", !"air.arg_name", !"origin"}
!41 = !{i32 1, !"air.direction", !"air.arg_type_name", !"float3", !"air.arg_name", !"direction"}
!42 = !{i32 2, !"air.min_distance", !"air.arg_type_name", !"float", !"air.arg_name", !"minDistance"}
!43 = !{i32 3, !"air.max_distance", !"air.arg_type_name", !"float", !"air.arg_name", !"maxDistance"}
!44 = !{i32 4, !"air.primitive_id", !"air.arg_type_name", !"uint", !"air.arg_name", !"prim"}
!45 = !{i32 5, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"float4", !"air.arg_name", !"spheres"}
"#;
    const ALPHA: &str = r#"define i1 @alphaTest(i32 noundef %0, <2 x float> noundef %1) local_unnamed_addr #4 {
  %3 = and i32 %0, 1
  %4 = icmp eq i32 %3, 0
  ret i1 %4
}
!air.intersection = !{!46}
!46 = !{ptr @alphaTest, !47, !49, !"air.triangle", !"air.instancing", !"air.triangle_data"}
!47 = !{!48}
!48 = !{!"air.accept_intersection", !"air.arg_type_name", !"bool"}
!49 = !{!50, !51}
!50 = !{i32 0, !"air.primitive_id", !"air.arg_type_name", !"uint", !"air.arg_name", !"prim"}
!51 = !{i32 1, !"air.barycentric_coord", !"air.arg_type_name", !"float2", !"air.arg_name", !"bary", !"air.arg_unused"}
"#;

    #[test]
    fn a_table_bearing_intersect_becomes_a_query_loop_calling_both_linked_functions() {
        let cands = vec![
            ("sphereIntersection".to_string(), SPHERE.to_string()),
            ("alphaTest".to_string(), ALPHA.to_string()),
        ];
        let out = rewrite_runtime_intersection_tables(KERNEL, "k", &cands).unwrap();
        assert!(!out.contains("call { i32, float, i32, i32, ptr addrspace(1), i32, i32, <2 x float>, i1 } @air.intersect."), "{out}");
        assert!(out.contains("br label %ift0.entry"), "{out}");
        assert!(out.contains("ift0.cont:"), "{out}");
        assert!(out.contains("i64 1, label %ift0.box1"), "{out}");
        assert!(out.contains("i64 2, label %ift0.tri2"), "{out}");
        assert!(
            out.contains("call <{ i1, float }> @sphereIntersection("),
            "{out}"
        );
        assert!(out.contains("call i1 @alphaTest("), "{out}");
        assert!(
            out.contains(
                "@air.get_candidate_nvmtl_sbt_offset_intersection_query.instancing.triangle_data"
            ),
            "{out}"
        );
        assert!(
            out.contains("define <{ i1, float }> @sphereIntersection"),
            "the candidate body is appended: {out}"
        );
    }

    #[test]
    fn the_table_argument_becomes_a_u64_buffer_at_its_location() {
        let k = format!("{KERNEL}!0 = !{{i32 2, !\"air.intersection_function_table\", !\"air.location_index\", i32 3, i32 1, !\"air.read_write\", !\"air.arg_type_name\", !\"intersection_function_table<instancing, triangle_data>\", !\"air.arg_name\", !\"table\"}}\n");
        let cands = vec![("sphereIntersection".to_string(), SPHERE.to_string())];
        let out = rewrite_runtime_intersection_tables(&k, "k", &cands).unwrap();
        assert!(out.contains("!0 = !{i32 2, !\"air.buffer\", !\"air.location_index\", i32 3, i32 1, !\"air.read_write\", !\"air.address_space\", i32 1, !\"air.arg_type_size\", i32 8, !\"air.arg_type_align_size\", i32 8, !\"air.arg_type_name\", !\"ulong\", !\"air.arg_name\", !\"table\"}"), "{out}");
    }

    #[test]
    fn a_named_table_parameter_is_rebound_and_a_bound_structure_goes_in_as_a_pointer() {
        // Compiled source names its parameters; the metadata still counts them by position.
        let k = KERNEL
            .replace("%0", "%a.coerce")
            .replace("%1", "%o")
            .replace("%2", "%t.coerce");
        let k = format!("{k}!0 = !{{i32 2, !\"air.intersection_function_table\", !\"air.location_index\", i32 3, i32 1, !\"air.read_write\", !\"air.arg_type_name\", !\"intersection_function_table<instancing, triangle_data>\", !\"air.arg_name\", !\"t\"}}\n");
        let cands = vec![("sphereIntersection".to_string(), SPHERE.to_string())];
        let out = rewrite_runtime_intersection_tables(&k, "k", &cands).unwrap();
        assert!(out.contains("!0 = !{i32 2, !\"air.buffer\""), "{out}");
        assert!(out.contains("float 1.000000e+01, ptr addrspace(1) %a.coerce, i32 255"), "{out}");
        assert!(!out.contains("ptrtoint"), "{out}");
    }

    #[test]
    fn a_null_table_intersect_is_left_alone() {
        let k = KERNEL.replace(
            "ptr addrspace(1) readonly %2, ptr null",
            "ptr addrspace(1) readonly null, ptr null",
        );
        let out = rewrite_runtime_intersection_tables(&k, "k", &[]).unwrap();
        assert_eq!(out, k);
    }

    // A triangle function shaped like the shader converter's any-hit wrapper: it reads the ray payload and
    // returns {accept, continue_search} instead of the bare accept flag.
    const ANYHIT: &str = r#"define { i1, i1 } @anyHit(<3 x float> noundef %0, <3 x float> noundef %1, float noundef %2, float noundef %3, ptr addrspace(5) %4) local_unnamed_addr #3 {
  %6 = insertvalue { i1, i1 } undef, i1 true, 0
  %7 = insertvalue { i1, i1 } %6, i1 false, 1
  ret { i1, i1 } %7
}
!air.intersection = !{!50}
!50 = !{ptr @anyHit, !51, !54, !"air.triangle", !"air.instancing", !"air.triangle_data"}
!51 = !{!52, !53}
!52 = !{!"air.accept_intersection", !"air.arg_type_name", !"bool"}
!53 = !{!"air.continue_search", !"air.arg_type_name", !"bool"}
!54 = !{!55, !56, !57, !58, !59}
!55 = !{i32 0, !"air.origin", !"air.arg_type_name", !"float3"}
!56 = !{i32 1, !"air.direction", !"air.arg_type_name", !"float3"}
!57 = !{i32 2, !"air.min_distance", !"air.arg_type_name", !"float"}
!58 = !{i32 3, !"air.max_distance", !"air.arg_type_name", !"float"}
!59 = !{i32 4, !"air.payload", !"air.arg_type_size", i32 48, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"payload_t", !"air.arg_name", !"payload"}
"#;

    #[test]
    fn a_ray_that_carries_a_payload_is_no_longer_refused() {
        let k = KERNEL.replace("ptr null, i64 0", "ptr %1, i64 16");
        let out = rewrite_runtime_intersection_tables(&k, "k", &[]).unwrap();
        assert!(!out.contains("@air.intersect."), "{out}");
    }

    #[test]
    fn an_intersection_function_that_reads_a_payload_gets_the_rays_own() {
        let k = KERNEL.replace("ptr null, i64 0", "ptr %1, i64 16");
        let out = rewrite_runtime_intersection_tables(&k, "k", &[("anyHit".into(), ANYHIT.into())])
            .unwrap();
        assert!(out.contains("@anyHit("), "{out}");
        let call = out
            .lines()
            .find(|l| l.contains("call { i1, i1 } @anyHit("))
            .unwrap_or_else(|| panic!("{out}"));
        assert!(call.contains("ptr addrspace(5) %1"), "{call}");
    }

    #[test]
    fn a_function_that_reads_a_payload_is_refused_when_the_ray_passes_none() {
        let err = rewrite_runtime_intersection_tables(
            KERNEL,
            "k",
            &[("anyHit".into(), ANYHIT.into())],
        )
        .unwrap_err();
        assert!(err.contains("payload but the ray passes none"), "{err}");
    }

    #[test]
    fn an_intersection_function_in_a_namespace_is_called() {
        let sphere = SPHERE.replace("@sphereIntersection", "@\"ns::sphere\"");
        let out = rewrite_runtime_intersection_tables(KERNEL, "k", &[("ns::sphere".into(), sphere)]).unwrap();
        assert!(out.contains("i64 1, label %ift0.box1"), "{out}");
        assert!(out.contains("call <{ i1, float }> @\"ns::sphere\"("), "{out}");
    }

    // `intersector<>`: no tags, no mask operand
    const UNTAGGED: &str = r#"define void @k(ptr addrspace(1) %0, ptr addrspace(1) %1, ptr addrspace(1) %2) {
  %4 = tail call { i32, float, i32, i32, ptr addrspace(1) } @air.intersect(<3 x float> zeroinitializer, <3 x float> <float 0.000000e+00, float 0.000000e+00, float 1.000000e+00>, float 0.000000e+00, float 1.000000e+01, ptr addrspace(1) readonly %0, ptr addrspace(1) readonly %2, ptr null, i64 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 3, i32 -1, i32 -1, i32 0, i1 false)
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @k, !1, !1}
!1 = !{}
"#;

    #[test]
    fn a_query_without_tags_does_not_ignore_its_table() {
        let link = |ll: &str| {
            crate::specialize_runtime_table_module(ll, crate::passes::Stage::Kernel, vec![], &[("sphereIntersection".into(), SPHERE.into())])
        };
        let linked = link(UNTAGGED).unwrap();
        assert!(!linked.contains("@air.intersect("), "{linked}");
        assert!(linked.contains("@air.reset_intersection_query(ptr %ift0.q"), "{linked}");
        assert!(!linked.contains("instance_id_intersection_query"), "{linked}");
        assert!(linked.contains("call <{ i1, float }> @sphereIntersection("), "{linked}");
        let null = UNTAGGED.replace("ptr addrspace(1) readonly %2", "ptr addrspace(1) null");
        assert!(link(&null).unwrap().contains("@air.intersect("));
        let none = crate::specialize_runtime_table_module(UNTAGGED, crate::passes::Stage::Kernel, vec![], &[]).unwrap();
        assert!(none.contains("@air.intersect("), "a table of opaque triangles needs no function");
    }

    #[test]
    fn a_table_query_in_a_helper_is_inlined_first() {
        let helper = KERNEL.replace("define void @k(", "define internal void @trace(");
        let ll = format!(
            "{helper}define void @k(ptr addrspace(1) %a, ptr addrspace(1) %o, ptr addrspace(1) %t) {{\nentry:\n  \
             call void @trace(ptr addrspace(1) %a, ptr addrspace(1) %o, ptr addrspace(1) %t)\n  ret void\n}}\n\
             !0 = !{{i32 2, !\"air.intersection_function_table\", !\"air.location_index\", i32 3, i32 1, !\"air.read_write\", \
             !\"air.arg_type_name\", !\"intersection_function_table<instancing, triangle_data>\", !\"air.arg_name\", !\"t\"}}\n"
        );
        let cands = [("sphereIntersection".to_string(), SPHERE.to_string())];
        let out = rewrite_runtime_intersection_tables(&ll, "k", &cands).unwrap();
        assert!(out.contains("call <{ i1, float }> @sphereIntersection("), "{out}");
        assert!(out.contains("!0 = !{i32 2, !\"air.buffer\""), "{out}");
        let plain = rewrite_runtime_intersection_tables(&ll.replace("define internal void @trace(", "define void @trace("), "k", &cands);
        assert!(plain.unwrap().contains("call <{ i1, float }> @sphereIntersection("));
        let own = ll.replace("define internal void @trace(", "define weak void @trace(");
        assert!(rewrite_runtime_intersection_tables(&own, "k", &cands).unwrap_err().contains("helper function"));
    }
}

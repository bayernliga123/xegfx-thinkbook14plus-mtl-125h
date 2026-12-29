use crate::fxhash::{HashMap, HashSet};
use crate::native::{matching_paren, split_top_level, split_top_level_whitespace};

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LinkedFunctionLinkage {
    pub visible_references: Vec<LinkedFunctionReference>,
    pub visible_tables: Vec<LinkedFunctionTable>,
    pub intersection_tables: Vec<IntersectionFunctionTable>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LinkedFunctionReference {
    pub symbol: String,
    pub module_ll: String,
}

// Runtime tables share one set of function IDs. A lookup's first operand supplies its storage.
pub const TABLE_FROM_BODY: u32 = u32::MAX;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LinkedFunctionTable {
    pub parameter_index: u32,
    pub size: u32,
    pub entries: Vec<LinkedFunction>,
}

impl LinkedFunctionTable {
    fn from_body(&self) -> bool {
        self.parameter_index == TABLE_FROM_BODY
    }
    /// How a message names this table.
    fn label(&self) -> String {
        if self.from_body() {
            "read from shader storage".to_string()
        } else {
            format!("parameter {}", self.parameter_index)
        }
    }
    /// How a generated dispatcher symbol names it.
    fn tag(&self) -> String {
        if self.from_body() {
            "body".to_string()
        } else {
            format!("p{}", self.parameter_index)
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LinkedFunction {
    pub index: u32,
    pub symbol: String,
    pub module_ll: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct IntersectionFunctionTable {
    pub source: IntersectionFunctionTableSource,
    pub size: u32,
    pub entries: Vec<IntersectionFunctionEntry>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum IntersectionFunctionTableSource {
    Parameter {
        parameter_index: u32,
    },
    ArgumentBuffer {
        buffer_parameter_index: u32,
        field_ordinal: u32,
        field_offset: u32,
    },
}

impl IntersectionFunctionTableSource {
    fn parameter_index(self) -> u32 {
        match self {
            Self::Parameter { parameter_index } => parameter_index,
            Self::ArgumentBuffer {
                buffer_parameter_index,
                ..
            } => buffer_parameter_index,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum IntersectionFunctionEntry {
    Linked(LinkedFunction),
    OpaqueTriangle {
        index: u32,
        signature: Vec<IntersectionFunctionSignature>,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum IntersectionFunctionSignature {
    Instancing,
    TriangleData,
    WorldSpaceData,
    InstanceMotion,
    PrimitiveMotion,
    ExtendedLimits,
    MaxLevels,
    IntersectionFunctionBuffer,
    UserData,
}

#[derive(Clone)]
struct PointerTrace<'a> {
    table: &'a LinkedFunctionTable,
    index: String,
}

#[derive(Default)]
struct LinkedFlow<'a> {
    table_parameters: HashMap<(String, usize), &'a LinkedFunctionTable>,
    pointer_parameters: HashMap<(String, usize), &'a LinkedFunctionTable>,
    // (function, SSA value) for a table that has no parameter: the operand of every lookup intrinsic.
    table_values: HashMap<(String, String), &'a LinkedFunctionTable>,
}

const RUNTIME_LOOKUP: &str = "@air.get_function_pointer_visible_function_table(";
const RUNTIME_NULL: &str = "@air.is_null_visible_function_table(";
const RUNTIME_SIZE: &str = "@air.get_size_visible_function_table(";
const VISIBLE_READS: [&str; 3] = [RUNTIME_LOOKUP, RUNTIME_NULL, RUNTIME_SIZE];

/// Every (function, value) pair where a value is handed to a visible function-table intrinsic. That is what
/// identifies a table the kernel loaded rather than received: the intrinsics are the only thing that reads one.
fn visible_table_values(ll: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    let mut current = None::<String>;
    for line in ll.lines() {
        let trimmed = line.trim_start();
        if let Some(global) = definition_global(trimmed) {
            current = Some(global);
            continue;
        }
        if trimmed == "}" {
            current = None;
            continue;
        }
        let Some(function) = current.as_deref() else { continue };
        if !VISIBLE_READS.iter().any(|r| trimmed.contains(r)) {
            continue;
        }
        if let Ok(arguments) = call_arguments(trimmed) {
            if let Some(first) = arguments.first() {
                out.push((function.to_string(), value_operand(first).to_string()));
            }
        }
    }
    out
}

#[derive(Clone, Debug)]
struct FunctionSignature {
    parameters: Vec<String>,
}

impl LinkedFunctionLinkage {
    pub fn is_empty(&self) -> bool {
        self.visible_references.is_empty()
            && self.visible_tables.is_empty()
            && self.intersection_tables.is_empty()
    }
}

pub fn specialize_opaque_triangle_intersection_tables(
    entry_ll: &str,
    entry_name: &str,
    linkage: &LinkedFunctionLinkage,
) -> Result<String, String> {
    if linkage.intersection_tables.is_empty() {
        return Ok(entry_ll.to_string());
    }
    let signatures = function_signatures(entry_ll)?;
    let entry_global = llvm_global(entry_name)?;
    let entry_signature = signatures.get(&entry_global).ok_or_else(|| {
        format!("intersection-table entry function {entry_name:?} is not defined")
    })?;
    let mut flow = HashMap::<(String, usize), &IntersectionFunctionTable>::default();
    let mut embedded_roots = HashMap::<String, Vec<&IntersectionFunctionTable>>::default();
    for table in &linkage.intersection_tables {
        let parameter_index = table.source.parameter_index();
        if table.size == 0 {
            return Err(format!(
                "intersection function-table parameter {} has zero size",
                parameter_index
            ));
        }
        entry_signature
            .parameters
            .get(parameter_index as usize)
            .ok_or_else(|| {
                format!(
                    "intersection function-table parameter {} exceeds entry {:?} arity {}",
                    parameter_index,
                    entry_name,
                    entry_signature.parameters.len()
                )
            })?;
        match table.source {
            IntersectionFunctionTableSource::Parameter { parameter_index } => {
                if flow
                    .insert((entry_global.clone(), parameter_index as usize), table)
                    .is_some()
                {
                    return Err(format!(
                        "duplicate intersection function-table parameter {parameter_index}"
                    ));
                }
            }
            IntersectionFunctionTableSource::ArgumentBuffer { .. } => {
                embedded_roots
                    .entry(entry_signature.parameters[parameter_index as usize].clone())
                    .or_default()
                    .push(table);
            }
        }
    }
    propagate_intersection_table_flow(
        entry_ll,
        &entry_global,
        &signatures,
        &embedded_roots,
        &mut flow,
    )?;

    let mut output = String::with_capacity(entry_ll.len());
    let mut current = None::<String>;
    let mut tables = HashMap::<String, &IntersectionFunctionTable>::default();
    let mut embedded_pointers = HashMap::<String, &IntersectionFunctionTable>::default();
    for line in entry_ll.lines() {
        let trimmed = line.trim_start();
        if let Some(global) = definition_global(trimmed) {
            current = Some(global.clone());
            tables.clear();
            embedded_pointers.clear();
            let signature = signatures
                .get(&global)
                .ok_or_else(|| format!("missing parsed signature for {global}"))?;
            for (ordinal, parameter) in signature.parameters.iter().enumerate() {
                if let Some(table) = flow.get(&(global.clone(), ordinal)) {
                    tables.insert(parameter.clone(), *table);
                }
            }
            output.push_str(line);
            output.push('\n');
            continue;
        }
        if trimmed == "}" {
            current = None;
            tables.clear();
            embedded_pointers.clear();
            output.push_str(line);
            output.push('\n');
            continue;
        }
        if current.is_some() {
            if current.as_deref() == Some(entry_global.as_str()) {
                trace_embedded_intersection_table(
                    trimmed,
                    &embedded_roots,
                    &mut embedded_pointers,
                    &mut tables,
                );
            }
            if let Some((result, instruction)) = trimmed.split_once(" = ") {
                if instruction.starts_with("bitcast ") || instruction.starts_with("addrspacecast ")
                {
                    if let Some(source) = cast_source_value(instruction) {
                        if let Some(table) = tables.get(source) {
                            tables.insert(result.trim().to_string(), *table);
                        }
                    }
                }
            }
            if let Some((callee, open, close, arguments)) = named_call(trimmed) {
                let symbol = callee.trim_start_matches('@').trim_matches('"');
                if symbol.starts_with("air.set_buffer_intersection_function_table.") {
                    if arguments.len() != 3 {
                        return Err(format!(
                            "AIR intersection function-table setter {symbol} has {} operands, expected 3",
                            arguments.len()
                        ));
                    }
                    if tables.contains_key(value_operand(arguments[0])) {
                        continue;
                    }
                }
                if let Some(family) = crate::meta::AirIntersectionFamily::parse(symbol)? {
                    if family.intersection_function_buffer {
                        let table_ordinal = family.intersection_table_argument_index();
                        if let Some(table) = arguments
                            .get(table_ordinal)
                            .and_then(|argument| tables.get(value_operand(argument)))
                        {
                            if opaque_table_matches_family(table, &family) {
                                let removed_arguments = family
                                    .opaque_triangle_removed_argument_indices()
                                    .expect("callback family has callback operands");
                                let expected_arguments = family.argument_count();
                                if arguments.len() != expected_arguments {
                                    return Err(format!(
                                        "AIR intersection call {symbol} has {} operands, expected {expected_arguments}",
                                        arguments.len(),
                                    ));
                                }
                                let kept = arguments
                                    .iter()
                                    .enumerate()
                                    .filter(|(ordinal, _)| !removed_arguments.contains(ordinal))
                                    .map(|(_, argument)| *argument)
                                    .collect::<Vec<_>>();
                                let callback_free = symbol
                                    .split('.')
                                    .filter(|token| {
                                        !matches!(
                                            *token,
                                            "intersection_function_buffer" | "user_data"
                                        )
                                    })
                                    .collect::<Vec<_>>()
                                    .join(".");
                                let leading = line.len() - trimmed.len();
                                output.push_str(&line[..leading]);
                                output.push_str(&trimmed[..open - callee.len()]);
                                output.push('@');
                                output.push_str(&callback_free);
                                output.push('(');
                                output.push_str(&kept.join(", "));
                                output.push_str(&trimmed[close..]);
                                output.push('\n');
                                continue;
                            }
                        }
                    }
                }
            }
        }
        output.push_str(line);
        output.push('\n');
    }
    Ok(output)
}

fn opaque_table_matches_family(
    table: &IntersectionFunctionTable,
    family: &crate::meta::AirIntersectionFamily,
) -> bool {
    if table.entries.len() != table.size as usize {
        return false;
    }
    let expected = opaque_triangle_signature(family);
    let Some(expected) = expected else {
        return false;
    };
    table.entries.iter().enumerate().all(|(index, entry)| {
        let IntersectionFunctionEntry::OpaqueTriangle {
            index: entry_index,
            signature,
        } = entry
        else {
            return false;
        };
        let mut signature = signature.clone();
        signature.sort_unstable();
        *entry_index == index as u32 && signature == expected
    })
}

pub fn opaque_triangle_signature(
    family: &crate::meta::AirIntersectionFamily,
) -> Option<Vec<IntersectionFunctionSignature>> {
    if !family.intersection_function_buffer {
        return None;
    }
    let mut expected = Vec::new();
    use crate::meta::AirIntersectionInstancing;
    if family.instancing != AirIntersectionInstancing::None {
        expected.push(IntersectionFunctionSignature::Instancing);
    }
    if family.triangle_data {
        expected.push(IntersectionFunctionSignature::TriangleData);
    }
    if family.world_space_data {
        expected.push(IntersectionFunctionSignature::WorldSpaceData);
    }
    if family.instance_motion {
        expected.push(IntersectionFunctionSignature::InstanceMotion);
    }
    if family.primitive_motion {
        expected.push(IntersectionFunctionSignature::PrimitiveMotion);
    }
    if family.extended_limits {
        expected.push(IntersectionFunctionSignature::ExtendedLimits);
    }
    if family.instancing == AirIntersectionInstancing::MultiLevel {
        expected.push(IntersectionFunctionSignature::MaxLevels);
    }
    expected.push(IntersectionFunctionSignature::IntersectionFunctionBuffer);
    if family.user_data {
        expected.push(IntersectionFunctionSignature::UserData);
    }
    expected.sort_unstable();
    Some(expected)
}

fn trace_embedded_intersection_table<'a>(
    line: &str,
    roots: &HashMap<String, Vec<&'a IntersectionFunctionTable>>,
    pointers: &mut HashMap<String, &'a IntersectionFunctionTable>,
    tables: &mut HashMap<String, &'a IntersectionFunctionTable>,
) {
    let Some((result, instruction)) = line.split_once(" = ") else {
        return;
    };
    let result = result.trim();
    if instruction.starts_with("getelementptr ")
        || instruction.starts_with("getelementptr inbounds ")
    {
        let operands = split_top_level(instruction, ',');
        let Some(base) = operands.get(1).map(|operand| value_operand(operand)) else {
            return;
        };
        let Some(field_ordinal) = operands.last().and_then(|operand| integer_operand(operand))
        else {
            return;
        };
        if let Some(table) = roots.get(base).and_then(|tables| {
            tables.iter().copied().find(|table| {
                matches!(
                    table.source,
                    IntersectionFunctionTableSource::ArgumentBuffer {
                        field_ordinal: authored,
                        ..
                    } if authored == field_ordinal
                )
            })
        }) {
            pointers.insert(result.to_string(), table);
        }
        return;
    }
    if instruction.starts_with("load ") {
        let operands = split_top_level(instruction, ',');
        if let Some(pointer) = operands.get(1).map(|operand| value_operand(operand)) {
            if let Some(table) = pointers.get(pointer) {
                tables.insert(result.to_string(), *table);
            }
        }
    }
}

fn propagate_intersection_table_flow<'a>(
    ll: &str,
    entry_global: &str,
    signatures: &HashMap<String, FunctionSignature>,
    embedded_roots: &HashMap<String, Vec<&'a IntersectionFunctionTable>>,
    flow: &mut HashMap<(String, usize), &'a IntersectionFunctionTable>,
) -> Result<(), String> {
    loop {
        let mut changed = false;
        let mut current = None::<String>;
        let mut tables = HashMap::<String, &'a IntersectionFunctionTable>::default();
        let mut embedded_pointers = HashMap::<String, &'a IntersectionFunctionTable>::default();
        for line in ll.lines() {
            let trimmed = line.trim_start();
            if let Some(global) = definition_global(trimmed) {
                current = Some(global.clone());
                tables.clear();
                embedded_pointers.clear();
                let signature = signatures
                    .get(&global)
                    .ok_or_else(|| format!("missing parsed signature for {global}"))?;
                for (ordinal, parameter) in signature.parameters.iter().enumerate() {
                    if let Some(table) = flow.get(&(global.clone(), ordinal)) {
                        tables.insert(parameter.clone(), *table);
                    }
                }
                continue;
            }
            if trimmed == "}" {
                current = None;
                continue;
            }
            if current.is_none() {
                continue;
            }
            if current.as_deref() == Some(entry_global) {
                trace_embedded_intersection_table(
                    trimmed,
                    embedded_roots,
                    &mut embedded_pointers,
                    &mut tables,
                );
            }
            if let Some((result, instruction)) = trimmed.split_once(" = ") {
                if instruction.starts_with("bitcast ") || instruction.starts_with("addrspacecast ")
                {
                    if let Some(source) = cast_source_value(instruction) {
                        if let Some(table) = tables.get(source) {
                            tables.insert(result.trim().to_string(), *table);
                        }
                    }
                }
            }
            let Some((callee, _, _, arguments)) = named_call(trimmed) else {
                continue;
            };
            let Some(callee_signature) = signatures.get(callee) else {
                continue;
            };
            for (ordinal, argument) in arguments
                .iter()
                .take(callee_signature.parameters.len())
                .enumerate()
            {
                if let Some(table) = tables.get(value_operand(argument)) {
                    let key = (callee.to_string(), ordinal);
                    match flow.get(&key) {
                        Some(previous) if !std::ptr::eq(*previous, *table) => {
                            return Err(format!(
                                "function parameter {ordinal} of {callee} receives multiple intersection tables"
                            ));
                        }
                        Some(_) => {}
                        None => {
                            flow.insert(key, *table);
                            changed = true;
                        }
                    }
                }
            }
        }
        if !changed {
            return Ok(());
        }
    }
}

pub fn specialize_visible_function_references(
    entry_ll: &str,
    linkage: &LinkedFunctionLinkage,
) -> Result<String, String> {
    specialize_visible_function_references_cow(entry_ll, linkage).map(std::borrow::Cow::into_owned)
}

pub fn specialize_visible_function_references_cow<'a>(
    entry_ll: &'a str,
    linkage: &LinkedFunctionLinkage,
) -> Result<std::borrow::Cow<'a, str>, String> {
    use std::borrow::Cow;
    validate_linkage(linkage)?;
    // The stub writer also normalizes CRLF and terminates a final partial line.
    if (entry_ll.is_empty() || entry_ll.ends_with('\n'))
        && !entry_ll.split_inclusive('\n').any(|line| {
            line.ends_with("\r\n") || line.contains("air.visible_function_reference")
                || line.starts_with("@air.dyld_flat_table")
        })
    {
        return Ok(Cow::Borrowed(entry_ll));
    }
    let authored = linkage
        .visible_references
        .iter()
        .map(|reference| (reference.symbol.as_str(), reference))
        .collect::<HashMap<_, _>>();
    let mut used = HashSet::<&str>::default();
    let mut appended_modules = HashSet::<&str>::default();
    let mut pending = Vec::<&LinkedFunctionReference>::new();
    let mut output = rewrite_visible_reference_stubs(entry_ll, &authored, &mut used, &mut pending)?;

    while let Some(reference) = pending.pop() {
        if !appended_modules.insert(reference.module_ll.as_str()) {
            continue;
        }
        let rewritten = rewrite_visible_reference_stubs(
            &reference.module_ll,
            &authored,
            &mut used,
            &mut pending,
        )?;
        append_dependency_module(&mut output, &rewritten);
    }
    let direct_functions = used
        .into_iter()
        .map(llvm_global)
        .collect::<Result<HashSet<_>, _>>()?;
    if !direct_functions.is_empty() {
        output = crate::native::inline_direct_function_pointer_consumers(&output, &direct_functions);
    }
    Ok(Cow::Owned(output))
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct AirVisibleFunctionReference<'a> {
    stub_global: String,
    symbol: String,
    declaration: Option<&'a str>,
}

pub fn visible_function_reference_symbols(module: &str) -> Result<Vec<String>, String> {
    air_visible_function_references(module).map(|references| {
        references
            .into_iter()
            .map(|reference| reference.symbol)
            .collect()
    })
}

fn rewrite_visible_reference_stubs<'a>(
    module: &str,
    authored: &HashMap<&str, &'a LinkedFunctionReference>,
    used: &mut HashSet<&'a str>,
    pending: &mut Vec<&'a LinkedFunctionReference>,
) -> Result<String, String> {
    let references = air_visible_function_references(module)?;
    let mut replacements = HashMap::default();
    for reference in references {
        let exact = reference.stub_global[1..].trim_matches('"');
        let dependency = reference.declaration
            .and_then(|_| authored.get(exact))
            .or_else(|| authored.get(reference.symbol.as_str()));
        let Some(dependency) = dependency else {
            replacements.insert(
                reference.stub_global,
                llvm_global(&format!("{}{UNRESOLVED_VISIBLE_SUFFIX}", reference.symbol))?,
            );
            continue;
        };
        let target = llvm_global(&dependency.symbol)?;
        if let Some(declaration) = reference.declaration {
            if signature_types(declaration, &reference.stub_global)?
                != linked_function_type(&dependency.module_ll, &dependency.symbol)?
            {
                return Err(format!("linked function {target} does not match {declaration}"));
            }
        }
        used.insert(dependency.symbol.as_str());
        pending.push(dependency);
        replacements.insert(reference.stub_global, target);
    }
    let mut output = String::with_capacity(module.len());
    for line in module.lines() {
        if line
            .trim_start()
            .starts_with("!air.visible_function_references =")
        {
            continue;
        }
        // The nodes that list indexed have to go with it. Renaming the stub inside one leaves a
        //    metadata line still naming a global, and when the caller's function constants have already
        //    folded that global's `declare` away the emitter reports "unknown global value
        //    @X.MTL_UNRESOLVED_VISIBLE_FN" -- a message about our own rename, on a module that was going
        //    to be refused anyway. Measured in the icon service's log 10-17: 2 of 22 refusals. It needs
        //    supplied constants to appear at all, which is why a 667-module corpus run with none shows
        //    zero. Nothing else points at these nodes once the list is gone.
        if line
            .trim_start()
            .starts_with('!')
            && line.contains("= !{!\"air.visible_function_reference\"")
        {
            continue;
        }
        // every stub is an `@` name: most lines hold none, and searching each for each stub was most of this pass
        if !replacements.is_empty() && line.contains('@') {
            if line.trim_start().starts_with("declare ") {
                if let Some((name, _)) = line.find('@').and_then(|at| global_token(line, at)) {
                    if replacements.get(name).is_some_and(|target| !target.ends_with(UNRESOLVED_VISIBLE_SUFFIX)) {
                        continue;
                    }
                }
            }
            output.push_str(&rename_globals(line, &replacements));
        } else {
            output.push_str(line);
        }
        output.push('\n');
    }
    Ok(output)
}

fn air_visible_function_references(
    module: &str,
) -> Result<Vec<AirVisibleFunctionReference<'_>>, String> {
    const MARKER: &str = "!\"air.visible_function_reference\", ptr ";
    let mut references = Vec::new();
    let mut stubs = HashMap::<String, String>::default();
    for line in module.lines() {
        let Some(marker) = line.find(MARKER) else {
            continue;
        };
        let body = &line[marker + MARKER.len()..];
        let at = body
            .find('@')
            .ok_or_else(|| format!("AIR visible-function reference has no stub global: {line}"))?;
        let stub_end = llvm_metadata_global_end(body, at).ok_or_else(|| {
            format!("AIR visible-function reference has malformed stub global: {line}")
        })?;
        let stub_global = body[at..stub_end].to_string();
        let rest = &body[stub_end..];
        let name_start = rest.find(", !\"").ok_or_else(|| {
            format!("AIR visible-function reference has no logical symbol: {line}")
        })? + 4;
        let (encoded, _) = llvm_quoted_string(&rest[name_start..]).ok_or_else(|| {
            format!("AIR visible-function reference has malformed logical symbol: {line}")
        })?;
        let symbol = decode_llvm_string(encoded)?;
        if let Some(previous) = stubs.insert(stub_global.clone(), symbol.clone()) {
            if previous != symbol {
                return Err(format!(
                    "AIR visible-function stub {stub_global} maps to both {previous:?} and {symbol:?}"
                ));
            }
            continue;
        }
        references.push(AirVisibleFunctionReference {
            stub_global,
            symbol,
            declaration: None,
        });
    }
    if module.contains("@air.dyld_flat_table") {
        let imports: HashSet<_> = module.lines()
            .filter_map(crate::native::dyld_imports)
            .flatten()
            .collect();
        for line in module.lines().map(str::trim_start).filter(|l| l.starts_with("declare ")) {
            let Some((global, _)) = line.find('@').and_then(|at| global_token(line, at)) else {
                continue;
            };
            if !imports.contains(global) || stubs.contains_key(global)
                || global.ends_with(UNRESOLVED_VISIBLE_SUFFIX)
            {
                continue;
            }
            let name = global[1..].trim_matches('"');
            if module_defines(module, name) || name.starts_with("llvm.") || name.starts_with("air.") {
                continue;
            }
            // An unqualified C++ extern carries its byte-counted name, while [[visible]]
            // exports the Metal name. Explicit AIR references above take precedence.
            let symbol = name.strip_prefix("_Z").and_then(|s| {
                let n = s.find(|c: char| !c.is_ascii_digit())?;
                s[n..].get(..s[..n].parse::<usize>().ok()?)
            }).unwrap_or(name);
            references.push(AirVisibleFunctionReference {
                stub_global: global.to_string(),
                symbol: symbol.to_string(),
                declaration: Some(line),
            });
        }
    }
    Ok(references)
}

fn llvm_metadata_global_end(text: &str, at: usize) -> Option<usize> {
    if text.as_bytes().get(at) != Some(&b'@') {
        return None;
    }
    if text.as_bytes().get(at + 1) != Some(&b'\"') {
        return text[at..]
            .find(|character: char| character == ',' || character.is_ascii_whitespace())
            .map(|relative| at + relative);
    }
    let (_, consumed) = llvm_quoted_string(&text[at + 2..])?;
    Some(at + 2 + consumed)
}

fn llvm_quoted_string(text: &str) -> Option<(&str, usize)> {
    let mut escaped = false;
    for (index, byte) in text.bytes().enumerate() {
        if byte == b'\"' && !escaped {
            return Some((&text[..index], index + 1));
        }
        escaped = byte == b'\\' && !escaped;
        if byte != b'\\' {
            escaped = false;
        }
    }
    None
}

fn decode_llvm_string(encoded: &str) -> Result<String, String> {
    let bytes = encoded.as_bytes();
    let mut decoded = Vec::with_capacity(bytes.len());
    let mut index = 0usize;
    while index < bytes.len() {
        if bytes[index] == b'\\' {
            let pair = bytes
                .get(index + 1..index + 3)
                .ok_or_else(|| format!("unterminated LLVM string escape in {encoded:?}"))?;
            let hex = std::str::from_utf8(pair)
                .ok()
                .and_then(|pair| u8::from_str_radix(pair, 16).ok())
                .ok_or_else(|| format!("invalid LLVM string escape in {encoded:?}"))?;
            decoded.push(hex);
            index += 3;
        } else {
            decoded.push(bytes[index]);
            index += 1;
        }
    }
    String::from_utf8(decoded).map_err(|_| format!("non-UTF-8 LLVM symbol in {encoded:?}"))
}

pub fn trace_visible_function_table_parameters(
    entry_ll: &str,
    entry_name: &str,
    parameter_indices: &[u32],
) -> Result<HashMap<String, HashSet<String>>, String> {
    let tables = parameter_indices
        .iter()
        .map(|parameter_index| LinkedFunctionTable {
            parameter_index: *parameter_index,
            size: 1,
            entries: Vec::new(),
        })
        .collect::<Vec<_>>();
    let (signatures, flow) = visible_table_flow(entry_ll, entry_name, &tables)?;
    let mut values = HashMap::<String, HashSet<String>>::default();
    for ((function, value), _) in &flow.table_values {
        values
            .entry(function.clone())
            .or_default()
            .insert(value.clone());
    }
    for (function, ordinal) in flow.table_parameters.into_keys().collect::<std::collections::BTreeSet<_>>() {
        let parameter = signatures
            .get(&function)
            .and_then(|signature| signature.parameters.get(ordinal))
            .ok_or_else(|| format!("missing parameter {ordinal} of {function}"))?;
        values
            .entry(function)
            .or_default()
            .insert(parameter.clone());
    }
    Ok(values)
}

fn visible_table_flow<'a>(
    entry_ll: &str,
    entry_name: &str,
    tables: &'a [LinkedFunctionTable],
) -> Result<(HashMap<String, FunctionSignature>, LinkedFlow<'a>), String> {
    let signatures = function_signatures(entry_ll)?;
    let entry_global = llvm_global(entry_name)?;
    let entry_signature = signatures.get(&entry_global).ok_or_else(|| {
        format!("linked function-table entry function {entry_name:?} is not defined")
    })?;
    let mut flow = LinkedFlow::default();
    let body_values = visible_table_values(entry_ll);
    for table in tables {
        if table.from_body() {
            for (function, value) in &body_values {
                flow.table_values
                    .insert((function.clone(), value.clone()), table);
            }
            continue;
        }
        let parameter = entry_signature
            .parameters
            .get(table.parameter_index as usize)
            .ok_or_else(|| {
                format!(
                    "linked function table parameter {} exceeds entry {:?} arity {}",
                    table.parameter_index,
                    entry_name,
                    entry_signature.parameters.len()
                )
            })?
            .clone();
        if flow
            .table_parameters
            .insert(
                (entry_global.clone(), table.parameter_index as usize),
                table,
            )
            .is_some()
        {
            return Err(format!(
                "multiple linked function tables target entry parameter {} ({parameter})",
                table.parameter_index
            ));
        }
    }
    propagate_linked_flow(entry_ll, &signatures, &mut flow)?;
    Ok((signatures, flow))
}

pub fn specialize_visible_function_tables(
    entry_ll: &str,
    entry_name: &str,
    linkage: &LinkedFunctionLinkage,
) -> Result<String, String> {
    if linkage.visible_tables.is_empty() {
        return Ok(entry_ll.to_string());
    }
    validate_linkage(linkage)?;
    let (signatures, flow) = visible_table_flow(entry_ll, entry_name, &linkage.visible_tables)?;

    struct Dispatcher<'a> {
        name: String,
        entries: Vec<&'a LinkedFunction>,
        return_type: String,
        argument_types: Vec<String>,
    }

    let mut tables_by_value = HashMap::<String, &LinkedFunctionTable>::default();
    let mut pointers = HashMap::<String, PointerTrace<'_>>::default();
    let mut sentinel_integers = HashMap::<String, PointerTrace<'_>>::default();
    let mut output = String::with_capacity(entry_ll.len());
    let mut linked_modules = Vec::<&str>::new();
    let mut linked_module_set = HashSet::<&str>::default();
    let mut dispatchers = Vec::<Dispatcher<'_>>::new();
    let mut dispatcher_names = HashMap::<String, String>::default();
    let mut dispatcher_id = 0;
    let mut presence_counter = 0usize;
    let mut current_function = None::<String>;
    for line in entry_ll.lines() {
        let mut line = line.to_string();
        let mut trimmed = line.trim_start();
        if let Some(global) = definition_global(trimmed) {
            let closes_inline = trimmed.ends_with('}');
            current_function = Some(global.clone());
            tables_by_value.clear();
            pointers.clear();
            sentinel_integers.clear();
            seed_function_values(
                &global,
                &signatures,
                &flow,
                &mut tables_by_value,
                &mut pointers,
            )?;
            line = append_pointer_slot_parameters(&line, &global, &signatures, &flow)?;
            output.push_str(&line);
            output.push('\n');
            if closes_inline {
                current_function = None;
            }
            continue;
        }
        if trimmed == "}" {
            output.push_str(&line);
            output.push('\n');
            current_function = None;
            tables_by_value.clear();
            pointers.clear();
            sentinel_integers.clear();
            continue;
        }
        let Some(current_global) = current_function.as_deref() else {
            output.push_str(&line);
            output.push('\n');
            continue;
        };
        if let Some(rewritten) = append_pointer_slot_call_arguments(
            &line,
            current_global,
            &signatures,
            &flow,
            &pointers,
        )? {
            output.push_str(&rewritten);
            output.push('\n');
            continue;
        }
        trimmed = line.trim_start();
        let mut table_query_replacement = None;
        if let Some((result, instruction)) = trimmed.split_once(" = ") {
            let result = result.trim();
            if instruction.contains(RUNTIME_LOOKUP) {
                let arguments = call_arguments(instruction)?;
                if arguments.len() < 2 {
                    return Err(format!(
                        "visible function-table lookup has {} arguments: {trimmed}",
                        arguments.len()
                    ));
                }
                let table_value = value_operand(arguments[0]);
                if let Some(table) = tables_by_value.get(table_value) {
                    pointers.insert(
                        result.to_string(),
                        PointerTrace {
                            table,
                            index: arguments[1].to_string(),
                        },
                    );
                }
            } else if instruction.contains(RUNTIME_SIZE) {
                let arguments = call_arguments(instruction)?;
                if let Some(table) = arguments
                    .first()
                    .and_then(|argument| tables_by_value.get(value_operand(argument)))
                {
                    let size = table.size;
                    table_query_replacement = Some(format!("{result} = add i32 0, {size}"));
                }
            } else if instruction.contains(RUNTIME_NULL) {
                let arguments = call_arguments(instruction)?;
                if arguments
                    .first()
                    .is_some_and(|argument| tables_by_value.contains_key(value_operand(argument)))
                {
                    table_query_replacement = Some(format!("{result} = or i1 false, false"));
                }
            } else if let Some((pointer_value, equal_to_null)) =
                null_pointer_comparison(instruction)
            {
                if let Some(pointer) = pointers.get(pointer_value) {
                    table_query_replacement = Some(authored_null_comparison(
                        result,
                        pointer.table,
                        &pointer.index,
                        equal_to_null,
                        &mut presence_counter,
                        entry_ll,
                    )?);
                }
            } else if instruction.starts_with("ptrtoint ") {
                if let Some(source) = cast_source_value(instruction) {
                    if let Some(pointer) = pointers.get(source).cloned() {
                        sentinel_integers.insert(result.to_string(), pointer);
                    }
                }
            } else if instruction.starts_with("trunc ") {
                if let Some(source) = cast_source_value(instruction) {
                    if let Some(pointer) = sentinel_integers.get(source).cloned() {
                        sentinel_integers.insert(result.to_string(), pointer);
                    }
                }
            } else if let Some((integer, equal_to_sentinel)) =
                opaque_sentinel_comparison(instruction)
            {
                if sentinel_integers.contains_key(integer) {
                    table_query_replacement =
                        Some(format!("{result} = or i1 false, {}", !equal_to_sentinel));
                }
            } else if instruction.starts_with("bitcast ")
                || instruction.starts_with("addrspacecast ")
            {
                if let Some(source) = cast_source_value(instruction) {
                    if let Some(pointer) = pointers.get(source).cloned() {
                        pointers.insert(result.to_string(), pointer);
                    }
                }
            }
        }
        if let Some(replacement) = table_query_replacement {
            let leading = line.len() - trimmed.len();
            output.push_str(&line[..leading]);
            output.push_str(&replacement);
            output.push('\n');
            continue;
        }

        let Some((callee_start, callee_end, callee)) = indirect_call_callee(trimmed) else {
            output.push_str(&line);
            output.push('\n');
            continue;
        };
        let Some(pointer) = pointers.get(callee).cloned() else {
            output.push_str(&line);
            output.push('\n');
            continue;
        };
        let call = indirect_call_shape(trimmed, callee_start, callee_end)?;
        let (global, prepend_index) = if let Some(index) = integer_operand(&pointer.index) {
            let function = pointer
                .table
                .entries
                .iter()
                .find(|entry| entry.index == index)
                .ok_or_else(|| {
                    format!(
                        "linked visible function table {} has no entry at slot {index}",
                        pointer.table.label()
                    )
                })?;
            if !linked_function_matches_call(function, &call)? {
                return Err(format!(
                    "linked visible function {:?} at table {} slot {index} does not match indirect call type",
                    function.symbol, pointer.table.label()
                ));
            }
            if linked_module_set.insert(function.module_ll.as_str()) {
                linked_modules.push(&function.module_ll);
            }
            (llvm_global(&function.symbol)?, false)
        } else {
            if !pointer.index.trim_start().starts_with("i32 ") {
                return Err(format!(
                    "linked visible function table {} has a non-i32 slot operand {:?}",
                    pointer.table.label(), pointer.index
                ));
            }
            let key = format!(
                "{}|{}|{}",
                pointer.table.tag(),
                call.return_type,
                call.argument_types.join(",")
            );
            let name = if let Some(name) = dispatcher_names.get(&key) {
                name.clone()
            } else {
                let tag = pointer.table.tag();
                let name = loop {
                    let name = format!("metal2vulkan.linked.table.{tag}.dispatch.{dispatcher_id}");
                    dispatcher_id += 1;
                    if !signatures.contains_key(&format!("@{name}")) {
                        break name;
                    }
                };
                dispatcher_names.insert(key, name.clone());
                let mut entries = Vec::new();
                for function in &pointer.table.entries {
                    if linked_function_matches_call(function, &call)? {
                        entries.push(function);
                    }
                }
                if entries.is_empty() {
                    return Err(format!(
                        "linked visible function table {} has no function matching indirect call type",
                        pointer.table.label()
                    ));
                }
                dispatchers.push(Dispatcher {
                    name: name.clone(),
                    entries: entries.clone(),
                    return_type: call.return_type,
                    argument_types: call.argument_types,
                });
                for function in entries {
                    if linked_module_set.insert(function.module_ll.as_str()) {
                        linked_modules.push(&function.module_ll);
                    }
                }
                name
            };
            (llvm_global(&name)?, true)
        };
        let leading = line.len() - trimmed.len();
        output.push_str(&line[..leading + callee_start]);
        output.push_str(&global);
        output.push_str(&trimmed[callee_end..=callee_end]);
        if prepend_index {
            output.push_str(&pointer.index);
            if trimmed.as_bytes().get(callee_end + 1) != Some(&b')') {
                output.push_str(", ");
            }
        }
        output.push_str(&trimmed[callee_end + 1..]);
        output.push('\n');
    }
    for dispatcher in dispatchers {
        output.push('\n');
        output.push_str(&dispatcher_definition(
            &dispatcher.name,
            &dispatcher.entries,
            &dispatcher.return_type,
            &dispatcher.argument_types,
        )?);
    }
    let mut output = drop_dead_table_lookups(&output);
    if linkage.visible_tables.iter().any(LinkedFunctionTable::from_body)
        && has_runtime_lookup(&output)
    {
        return Err("could not link a visible function-table lookup: unsupported use of its function pointer".into());
    }
    for module in linked_modules {
        output.push('\n');
        let resolved = specialize_visible_function_references(module, linkage)?;
        append_dependency_module(&mut output, &resolved);
    }
    Ok(output)
}

/// Whether this line mentions an SSA value, as a whole name rather than as the prefix of a longer one:
/// `%42` is not a use of `%4`.
fn mentions_value(line: &str, value: &str) -> bool {
    let mut rest = line;
    while let Some(at) = rest.find(value) {
        let after = rest[at + value.len()..].chars().next();
        if !after.is_some_and(|c| c.is_ascii_alphanumeric() || c == '_' || c == '.') {
            return true;
        }
        rest = &rest[at + value.len()..];
    }
    false
}

/// Drops a table lookup whose result nothing reads any more, and the casts of it that then go dead too.
/// Specialization replaces the CALL through the looked-up pointer with a direct call or a dispatcher, which
/// leaves the lookup behind with no users - and the intrinsic has no lowering, so a dead one still refuses the
/// whole module at emission. The converter bitcasts the looked-up pointer before calling it, so removing the
/// lookup alone is not enough: the cast keeps it live. Only the lookup itself and pure casts DERIVED from it
/// are ever removed, so nothing else in the body can be disturbed.
fn drop_dead_table_lookups(module: &str) -> String {
    const CASTS: [&str; 5] = [
        "bitcast ",
        "addrspacecast ",
        "freeze ",
        "ptrtoint ",
        "inttoptr ",
    ];
    const DROPPED: &str = "\u{0}dead";
    if !module.contains(RUNTIME_LOOKUP) {
        return module.to_string();
    }
    let mut lines: Vec<String> = module.lines().map(str::to_string).collect();
    loop {
        let mut dropped = false;
        let mut start = 0usize;
        for i in 0..=lines.len() {
            if i != lines.len() && lines[i].trim_start() != "}" {
                continue;
            }
            // Values derived from a lookup in this function: the lookup results, then casts of those.
            let mut derived: Vec<String> = Vec::new();
            for pass in 0..2 {
                for k in start..i {
                    let trimmed = lines[k].trim_start();
                    let Some((result, instruction)) = trimmed.split_once(" = ") else {
                        continue;
                    };
                    let result = result.trim().to_string();
                    if !result.starts_with('%') || derived.contains(&result) {
                        continue;
                    }
                    let is_lookup = pass == 0 && instruction.contains(RUNTIME_LOOKUP);
                    let is_cast = pass == 1
                        && CASTS.iter().any(|c| instruction.starts_with(c))
                        && derived.iter().any(|d| mentions_value(instruction, d));
                    if is_lookup || is_cast {
                        derived.push(result);
                    }
                }
            }
            for value in &derived {
                let defined = (start..i).find(|&k| {
                    lines[k]
                        .trim_start()
                        .split_once(" = ")
                        .is_some_and(|(r, _)| r.trim() == value)
                });
                let Some(at) = defined else { continue };
                if (start..i).any(|m| m != at && mentions_value(&lines[m], value)) {
                    continue;
                }
                lines[at] = DROPPED.to_string();
                dropped = true;
            }
            start = i + 1;
        }
        if !dropped {
            break;
        }
        lines.retain(|l| l != DROPPED);
    }
    let mut out = String::with_capacity(module.len());
    for line in &lines {
        out.push_str(line);
        out.push('\n');
    }
    out
}

fn null_pointer_comparison(instruction: &str) -> Option<(&str, bool)> {
    let (equal_to_null, operands) = if let Some(operands) = instruction.strip_prefix("icmp eq ") {
        (true, operands)
    } else {
        (false, instruction.strip_prefix("icmp ne ")?)
    };
    let operands = split_top_level(operands, ',');
    if operands.len() != 2 {
        return None;
    }
    let left = value_operand(operands[0]);
    let right = value_operand(operands[1]);
    match (left, right) {
        (pointer, "null") if pointer.starts_with('%') => Some((pointer, equal_to_null)),
        ("null", pointer) if pointer.starts_with('%') => Some((pointer, equal_to_null)),
        _ => None,
    }
}

fn opaque_sentinel_comparison(instruction: &str) -> Option<(&str, bool)> {
    let (equal_to_sentinel, operands) = if let Some(operands) = instruction.strip_prefix("icmp eq ")
    {
        (true, operands)
    } else {
        (false, instruction.strip_prefix("icmp ne ")?)
    };
    let operands = split_top_level(operands, ',');
    if operands.len() != 2 {
        return None;
    }
    let left = value_operand(operands[0]);
    let right = value_operand(operands[1]);
    match (left, right) {
        (integer, "1") if integer.starts_with('%') => Some((integer, equal_to_sentinel)),
        ("1", integer) if integer.starts_with('%') => Some((integer, equal_to_sentinel)),
        _ => None,
    }
}

fn authored_null_comparison(
    result: &str,
    table: &LinkedFunctionTable,
    index: &str,
    equal_to_null: bool,
    counter: &mut usize,
    module: &str,
) -> Result<String, String> {
    if let Some(index) = integer_operand(index) {
        let populated = table.entries.iter().any(|entry| entry.index == index);
        return Ok(format!(
            "{result} = or i1 false, {}",
            populated != equal_to_null
        ));
    }
    if !index.trim_start().starts_with("i32 ") {
        return Err(format!(
            "linked visible function table parameter {} has a non-i32 slot operand {index:?}",
            table.parameter_index
        ));
    }
    let slot = value_operand(index);
    let mut lines = Vec::new();
    let mut present = None::<String>;
    for entry in &table.entries {
        let comparison = fresh_presence_value(module, counter);
        lines.push(format!(
            "{comparison} = icmp eq i32 {slot}, {}",
            entry.index
        ));
        present = Some(if let Some(previous) = present {
            let combined = fresh_presence_value(module, counter);
            lines.push(format!("{combined} = or i1 {previous}, {comparison}"));
            combined
        } else {
            comparison
        });
    }
    let present = present.unwrap_or_else(|| "false".into());
    if equal_to_null {
        lines.push(format!("{result} = xor i1 {present}, true"));
    } else {
        lines.push(format!("{result} = or i1 {present}, false"));
    }
    Ok(lines.join("\n"))
}

fn fresh_presence_value(module: &str, counter: &mut usize) -> String {
    loop {
        let value = format!("%metal2vulkan.table.present.{}", *counter);
        *counter += 1;
        if !contains_llvm_value(module, &value) {
            return value;
        }
    }
}

fn contains_llvm_value(text: &str, value: &str) -> bool {
    text.match_indices(value).any(|(start, _)| {
        let end = start + value.len();
        let is_boundary = |byte: Option<&u8>| {
            byte.is_none_or(|byte| {
                !byte.is_ascii_alphanumeric() && !matches!(byte, b'_' | b'.' | b'$' | b'-')
            })
        };
        is_boundary(
            start
                .checked_sub(1)
                .and_then(|index| text.as_bytes().get(index)),
        ) && is_boundary(text.as_bytes().get(end))
    })
}

thread_local! {
    static DEDUPE_DEPENDENCIES: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}
pub(crate) struct DedupeDependencies;
impl DedupeDependencies {
    pub(crate) fn on() -> Self {
        DEDUPE_DEPENDENCIES.with(|d| d.set(true));
        DedupeDependencies
    }
}
impl Drop for DedupeDependencies {
    fn drop(&mut self) {
        DEDUPE_DEPENDENCIES.with(|d| d.set(false));
    }
}

/// The named types a module defines, by name, in source order.
fn named_type_definitions(text: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    for line in text.lines() {
        let trimmed = line.trim_start();
        if !trimmed.starts_with('%') {
            continue;
        }
        if let Some((name, body)) = trimmed.split_once(" = type ") {
            out.push((name.trim().to_string(), body.trim().to_string()));
        }
    }
    out
}

/// Replaces a `%name` token, and only a whole one: `%struct.Payload` must not rewrite the start of
/// `%struct.Payload.0`, which is a different type.
fn replace_named_type(text: &str, from: &str, to: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find(from) {
        let after = rest[at + from.len()..].chars().next();
        out.push_str(&rest[..at]);
        if after.is_some_and(|c| c.is_ascii_alphanumeric() || c == '_' || c == '.') {
            out.push_str(from);
        } else {
            out.push_str(to);
        }
        rest = &rest[at + from.len()..];
    }
    out.push_str(rest);
    out
}

/// Renames a dependency module's named types that clash with a DIFFERENT type of the same name already in
/// the module being built. Every ray-tracing shader the shader converter emits declares its own
/// `%struct.Payload`, and they are not the same type: one linked kernel arrived with 32 definitions of that
/// name and three different layouts ({i32, i32, float, float}, {<3 x float>, float, i32}, {float}). LLVM text
/// has one namespace for them, so the emitter resolved every use to whichever definition it saw last and
/// indexed the wrong fields - a GEP into member 1 of a type that, under that name, had one member. Identical
/// definitions are left alone: those are the same type arriving twice, which costs nothing.
fn disambiguate_named_types(output: &str, module: &str) -> String {
    let have = named_type_definitions(output);
    let mine = named_type_definitions(module);
    if have.is_empty() || mine.is_empty() {
        return module.to_string();
    }
    let mut renames: Vec<(String, String)> = Vec::new();
    for (name, body) in &mine {
        let clashes = have
            .iter()
            .any(|(other, other_body)| other == name && other_body != body);
        if !clashes || renames.iter().any(|(from, _)| from == name) {
            continue;
        }
        let taken = |candidate: &str| {
            have.iter().any(|(other, _)| other == candidate)
                || mine.iter().any(|(other, _)| other == candidate)
                || renames.iter().any(|(_, to)| to == candidate)
                || output.contains(candidate)
                || module.contains(candidate)
        };
        let mut k = 0usize;
        let fresh = loop {
            let candidate = format!("{name}.linked{k}");
            if !taken(&candidate) {
                break candidate;
            }
            k += 1;
        };
        renames.push((name.clone(), fresh));
    }
    if renames.is_empty() {
        return module.to_string();
    }
    // Longest name first, so a shorter name that is a prefix of a longer one cannot claim it.
    renames.sort_by(|a, b| b.0.len().cmp(&a.0.len()).then_with(|| a.0.cmp(&b.0)));
    let mut text = module.to_string();
    for (from, to) in &renames {
        text = replace_named_type(&text, from, to);
    }
    text
}

/// The end of the global name that starts at `text[at] == '@'`, quotes included.
fn global_name_end(text: &str, at: usize) -> usize {
    let rest = &text[at + 1..];
    let len = match rest.strip_prefix('"') {
        Some(quoted) => quoted.find('"').map_or(rest.len(), |end| end + 2),
        None => rest
            .find(|c: char| !(c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '$' | '-')))
            .unwrap_or(rest.len()),
    };
    at + 1 + len
}

/// Every global a module defines or declares: its name (with the `@`), whether it is local to the module, and its text.
fn module_globals(text: &str) -> Vec<(&str, bool, &str)> {
    let mut out = Vec::new();
    let mut at = 0usize;
    while at < text.len() {
        let end = text[at..].find('\n').map_or(text.len(), |n| at + n);
        let line = &text[at..end];
        let trimmed = line.trim_start();
        let function = trimmed.starts_with("define ");
        let mut stop = end;
        if function || trimmed.starts_with("declare ") || trimmed.starts_with('@') {
            if let Some(name_at) = line.find('@') {
                let name_end = global_name_end(line, name_at);
                let linkage = if function { &line[..name_at] } else { line[name_end..].split('"').next().unwrap_or("") };
                let local = linkage.contains(" internal ") || linkage.contains(" private ");
                if function && !trimmed.trim_end().ends_with('}') {
                    stop = text[end..].find("\n}").map_or(text.len(), |n| end + n + 2);
                }
                out.push((&line[name_at..name_end], local, &text[at..stop]));
            }
        }
        at = text[stop..].find('\n').map_or(text.len(), |n| stop + n + 1);
    }
    out
}

/// `text` with every global in `renames` replaced, whole names only.
fn rename_globals(text: &str, renames: &HashMap<String, String>) -> String {
    let mut out = String::with_capacity(text.len());
    let mut at = 0usize;
    while let Some(found) = text[at..].find('@') {
        let start = at + found;
        let end = global_name_end(text, start);
        out.push_str(&text[at..start]);
        out.push_str(renames.get(&text[start..end]).map_or(&text[start..end], String::as_str));
        at = end;
    }
    out.push_str(&text[at..]);
    out
}

/// Renames a dependency module's own (internal or private) globals that clash with a global already in the module being
/// built, as a linker does. Two shaders from one source file both carry `@_ZL1A`, the variable a `constant` is copied
/// into by a static initializer; under one name every function read the value of whichever initializer ran last.
/// A clash that cannot matter keeps its name: the same function or defined constant, using nothing that was renamed. So
/// does a function constant's initializer: one index has one value in the linked module.
fn disambiguate_locals(output: &str, module: &str) -> String {
    let have: HashMap<&str, &str> = module_globals(output).into_iter().map(|(name, _, text)| (name, text)).collect();
    let clashes: Vec<(&str, &str, bool)> = module_globals(module)
        .into_iter()
        .filter(|(name, local, _)| *local && !name.contains(".MTL_FC_INIT_"))
        .filter_map(|(name, _, text)| {
            let other = have.get(name)?;
            let fixed = text.trim_start().starts_with("define ") || (text.contains(" constant ") && !text.contains(" undef"));
            Some((name, text, fixed && *other == text))
        })
        .collect();
    let mut renames: HashMap<String, String> = HashMap::default();
    loop {
        let before = renames.len();
        for (name, text, same) in &clashes {
            if renames.contains_key(*name) || (*same && rename_globals(text, &renames) == *text) {
                continue;
            }
            let (stem, quote) = name.strip_suffix('"').map_or((*name, ""), |stem| (stem, "\""));
            let fresh = (0usize..)
                .map(|k| format!("{stem}.linked{k}{quote}"))
                .find(|candidate| !output.contains(candidate.as_str()) && !module.contains(candidate.as_str()))
                .expect("a free name exists");
            renames.insert(name.to_string(), fresh);
        }
        if renames.len() == before {
            break;
        }
    }
    if renames.is_empty() { module.to_string() } else { rename_globals(module, &renames) }
}

/// A dependency module with the names that would clash with the module being built made its own.
pub(crate) fn disambiguate_module(output: &str, module: &str) -> String {
    disambiguate_locals(output, &disambiguate_named_types(output, module))
}

fn append_dependency_module(output: &mut String, module: &str) {
    let module = &disambiguate_module(output, module);
    if DEDUPE_DEPENDENCIES.with(|d| d.get()) {
        return append_dependency_module_dedupe(output, module);
    }
    for line in module.lines() {
        let trimmed = line.trim_start();
        if trimmed.starts_with("; ModuleID =")
            || trimmed.starts_with("source_filename =")
            || trimmed.starts_with("target datalayout =")
            || trimmed.starts_with("target triple =")
            || trimmed.starts_with("attributes #")
            || trimmed.starts_with('!')
        {
            continue;
        }
        output.push_str(line);
        output.push('\n');
    }
}

fn append_dependency_module_dedupe(output: &mut String, module: &str) {
    // A previous dependency may have declared this symbol without defining it.
    let defined: HashSet<_> = output.lines().filter_map(definition_global).collect();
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
    let named_types: HashSet<String> = output
        .lines()
        .map(str::trim_start)
        .filter(|l| l.starts_with('%') && l.contains(" = type "))
        .map(str::to_string)
        .collect();
    let mut skipping = false;
    for line in module.lines() {
        let trimmed = line.trim_start();
        if skipping {
            if trimmed == "}" {
                skipping = false;
            }
            continue;
        }
        if trimmed.starts_with("define ") || trimmed.starts_with("declare ") {
            let global = trimmed
                .find('@')
                .map(|at| trimmed[at..].split('(').next().unwrap_or("").to_string())
                .unwrap_or_default();
            if defined.contains(&global) || (trimmed.starts_with("declare ") && already.contains(&global)) {
                skipping = trimmed.starts_with("define ") && !trimmed.ends_with('}');
                continue;
            }
        } else if trimmed.starts_with('@') {
            if let Some(g) = trimmed.split(" = ").next() {
                if already.contains(g.trim()) {
                    continue;
                }
            }
        } else if trimmed.contains(" = type ") && trimmed.starts_with('%') {
            // The same named type arriving again, spelled identically. Any clash of DIFFERENT types under one
            // name has already been renamed by disambiguate_named_types(), so an exact match is a repeat.
            if named_types.contains(trimmed) {
                continue;
            }
        }
        if trimmed.starts_with("; ModuleID =")
            || trimmed.starts_with("source_filename =")
            || trimmed.starts_with("target datalayout =")
            || trimmed.starts_with("target triple =")
            || trimmed.starts_with("attributes #")
            || trimmed.starts_with('!')
        {
            continue;
        }
        output.push_str(line);
        output.push('\n');
    }
}

pub fn link_extern_definitions(entry_ll: &str, modules: &[String]) -> Result<String, String> {
    fn sym(line: &str) -> Option<String> {
        let t = line.trim_start();
        let at = t.find('@')?;
        let rest = &t[at + 1..];
        let end = rest.find('(')?;
        Some(rest[..end].trim_matches('"').to_string())
    }
    fn user(s: &str) -> bool {
        // a visible function reference is the linked functions' business, not a dynamic library's
        !s.starts_with("air.") && !s.starts_with("llvm.") && !s.ends_with(".MTL_VISIBLE_FN_REF")
    }
    fn defined(ll: &str) -> HashSet<String> {
        ll.lines()
            .filter(|l| l.trim_start().starts_with("define "))
            .filter_map(sym)
            .collect()
    }
    fn declared(ll: &str) -> HashSet<String> {
        ll.lines()
            .filter(|l| l.trim_start().starts_with("declare "))
            .filter_map(sym)
            .filter(|s| user(s))
            .collect()
    }
    let mut out = strip_dyld_tables(entry_ll)?;
    let mut appended = HashSet::<usize>::default();
    loop {
        let have = defined(&out);
        let mut pending: Vec<String> = declared(&out)
            .into_iter()
            .filter(|s| !have.contains(s))
            .collect();
        pending.sort();
        if pending.is_empty() {
            return Ok(out);
        }
        let mut progressed = false;
        for s in &pending {
            let Some(k) = modules.iter().position(|m| defined(m).contains(s)) else {
                continue;
            };
            if !appended.insert(k) {
                continue;
            }
            let module = &modules[k];
            let mdef = defined(module);
            out = out
                .lines()
                .filter(|l| {
                    !(l.trim_start().starts_with("declare ")
                        && sym(l).is_some_and(|x| mdef.contains(&x)))
                })
                .map(|l| format!("{l}\n"))
                .collect();
            let module = disambiguate_module(&out, module);
            append_dependency_module_dedupe(&mut out, &module);
            progressed = true;
        }
        if !progressed {
            return Err(format!("no dynamic library defines {}", pending.join(", ")));
        }
    }
}

pub fn strip_dyld_tables(ll: &str) -> Result<String, String> {
    fn gname(t: &str) -> Option<&str> {
        let r = t.strip_prefix('@')?;
        Some(&r[..r.find([' ', '=']).unwrap_or(r.len())])
    }
    let dropped: Vec<String> = ll
        .lines()
        .filter_map(|l| gname(l.trim_start()))
        .filter(|n| n.starts_with("air.dyld_"))
        .map(|n| format!("@{n}"))
        .collect();
    if dropped.is_empty() {
        return Ok(ll.to_string());
    }
    let names = |e: &str| {
        dropped.iter().any(|d| {
            e.contains(d.as_str())
                && !e[e.find(d.as_str()).unwrap() + d.len()..]
                    .starts_with(|c: char| c.is_alphanumeric() || c == '_' || c == '.')
        })
    };
    let mut out = String::with_capacity(ll.len());
    for line in ll.lines() {
        let t = line.trim_start();
        if gname(t).is_some_and(|n| n.starts_with("air.dyld_")) {
            continue;
        }
        if gname(t).is_some_and(|n| n == "llvm.used" || n == "llvm.compiler.used") {
            let open = t
                .find("] [")
                .ok_or_else(|| format!("@llvm.used has an unexpected shape: {t}"))?
                + 2;
            let mut depth = 0i32;
            let mut close = None;
            for (i, c) in t[open..].char_indices() {
                match c {
                    '[' | '(' => depth += 1,
                    ']' | ')' => {
                        depth -= 1;
                        if depth == 0 {
                            close = Some(open + i);
                            break;
                        }
                    }
                    _ => {}
                }
            }
            let close =
                close.ok_or_else(|| format!("@llvm.used initializer is not closed: {t}"))?;
            let (mut parts, mut cur, mut d) = (Vec::new(), String::new(), 0i32);
            for c in t[open + 1..close].chars() {
                match c {
                    '[' | '(' => d += 1,
                    ']' | ')' => d -= 1,
                    _ => {}
                }
                if c == ',' && d == 0 {
                    parts.push(cur.trim().to_string());
                    cur.clear();
                } else {
                    cur.push(c);
                }
            }
            if !cur.trim().is_empty() {
                parts.push(cur.trim().to_string());
            }
            let keep: Vec<String> = parts.into_iter().filter(|e| !names(e)).collect();
            if keep.is_empty() {
                continue;
            }
            let head = &t[..t.find(" [").unwrap()];
            let elem = t[head.len() + 2..]
                .split(" x ")
                .nth(1)
                .and_then(|r| r.split(']').next())
                .unwrap_or("ptr");
            out.push_str(&format!(
                "{head} [{} x {elem}] [{}]{}\n",
                keep.len(),
                keep.join(", "),
                &t[close + 1..]
            ));
            continue;
        }
        out.push_str(line);
        out.push('\n');
    }
    if let Some(l) = out.lines().find(|l| names(l)) {
        return Err(format!(
            "a dropped dynamic-loader table is still referenced: {l}"
        ));
    }
    Ok(out)
}

#[cfg(test)]
mod extern_link_tests {
    use super::{append_dependency_module, link_extern_definitions};
    const K: &str = "define void @k(float addrspace(1)* %0) #0 {\n  %2 = call float @_Z1ff(float 1.0)\n  ret void\n}\ndeclare float @_Z1ff(float) #1\ndeclare float @air.convert.f.f32.u.i32(i32) #2\n";
    const F: &str =
        "define float @_Z1ff(float %0) #0 {\n  %2 = fmul fast float %0, 3.0\n  ret float %2\n}\n";
    const G: &str = "define float @_Z1ff(float %0) #0 {\n  %2 = call float @_Z1gf(float %0)\n  ret float %2\n}\ndeclare float @_Z1gf(float)\n";
    const H: &str = "define float @_Z1gf(float %0) #0 {\n  ret float %0\n}\n";

    #[test]
    fn a_declared_extern_becomes_the_dylibs_body_and_its_declare_is_gone() {
        let out = link_extern_definitions(K, &[F.to_string()]).expect("links");
        assert!(out.contains("define float @_Z1ff(float %0)"), "{out}");
        assert!(!out.contains("declare float @_Z1ff"), "{out}");
        assert!(
            out.contains("declare float @air.convert.f.f32.u.i32"),
            "an intrinsic is not an extern: {out}"
        );
    }

    #[test]
    fn an_extern_no_dylib_defines_is_refused_by_name() {
        let e = link_extern_definitions(K, &[H.to_string()]).expect_err("must refuse");
        assert!(e.contains("_Z1ff"), "{e}");
    }

    #[test]
    fn a_visible_function_reference_is_not_a_dylib_extern() {
        let k = format!("{K}declare float @v.MTL_VISIBLE_FN_REF(float)\n");
        let out = link_extern_definitions(&k, &[F.to_string()]).expect("links");
        assert!(out.contains("declare float @v.MTL_VISIBLE_FN_REF(float)"), "{out}");
    }

    #[test]
    fn a_dylib_that_calls_another_dylib_links_both() {
        let out = link_extern_definitions(K, &[G.to_string(), H.to_string()]).expect("links");
        assert!(
            out.contains("define float @_Z1ff") && out.contains("define float @_Z1gf"),
            "{out}"
        );
        assert!(!out.contains("declare float @_Z1gf"), "{out}");
    }

    #[test]
    fn the_loaders_import_tables_are_gone_after_the_link_and_other_used_globals_stay() {
        let k = format!("@air.dyld_lib_table = internal constant [1 x ptr] [ptr @air.dyld_str_table], section \"air.dyld\"\n@air.dyld_str_table = internal constant [8 x i8] c\"dl.mlib\\00\"\n@air.dyld_flat_table = internal constant [1 x ptr] [ptr @_Z1ff]\n@keep = global i32 0\n@llvm.used = appending global [4 x ptr] [ptr @air.dyld_lib_table, ptr @air.dyld_str_table, ptr @air.dyld_flat_table, ptr @keep], section \"llvm.metadata\"\n{K}");
        let out = link_extern_definitions(&k, &[F.to_string()]).expect("links");
        assert!(!out.contains("air.dyld_"), "{out}");
        assert!(
            out.contains(
                "@llvm.used = appending global [1 x ptr] [ptr @keep], section \"llvm.metadata\""
            ),
            "{out}"
        );
        let only = k
            .replace(", ptr @keep]", "]")
            .replace("[4 x ptr]", "[3 x ptr]");
        let out = link_extern_definitions(&only, &[F.to_string()]).expect("links");
        assert!(
            !out.contains("@llvm.used"),
            "an emptied @llvm.used is dropped: {out}"
        );
    }

    #[test]
    fn a_reader_of_a_dropped_table_is_refused() {
        let k = format!("@air.dyld_flat_table = internal constant [1 x ptr] [ptr @_Z1ff]\n@x = global ptr @air.dyld_flat_table\n{K}");
        let e = link_extern_definitions(&k, &[F.to_string()]).expect_err("must refuse");
        assert!(e.contains("still referenced"), "{e}");
    }

    #[test]
    fn two_different_local_helpers_with_one_name_both_survive() {
        let k = format!("{K}define internal float @_ZL1hf(float %0) #0 {{\n  ret float 1.0\n}}\n");
        let f = "define float @_Z1ff(float %0) #0 {\n  %2 = call float @_ZL1hf(float %0)\n  ret float %2\n}\ndefine internal float @_ZL1hf(float %0) #0 {\n  ret float 2.0\n}\n";
        let out = link_extern_definitions(&k, &[f.to_string()]).expect("links");
        assert!(out.contains("define internal float @_ZL1hf(float %0) #0 {\n  ret float 1.0"), "{out}");
        assert!(out.contains("define internal float @_ZL1hf.linked0(float %0) #0 {\n  ret float 2.0"), "{out}");
        assert!(out.contains("%2 = call float @_ZL1hf.linked0(float %0)"), "{out}");
    }

    #[test]
    fn each_linked_function_keeps_its_own_static_constant() {
        let module = |f: &str, index: u32| format!("@_ZL1A = internal addrspace(2) global i32 undef, align 4\n@_Z1A.MTL_FC_INIT_{index}_i = internal addrspace(2) externally_initialized constant i32 undef\n@same = private constant i32 4\ndefine internal void @init() section \"air.static_init\" {{\n  %1 = load i32, ptr addrspace(2) @_Z1A.MTL_FC_INIT_{index}_i\n  store i32 %1, ptr addrspace(2) @_ZL1A\n  ret void\n}}\ndefine internal i32 @pure(i32 %x) {{\n  ret i32 %x\n}}\ndefine i32 @{f}() {{\n  %1 = load i32, ptr addrspace(2) @_ZL1A\n  ret i32 %1\n}}\n");
        let mut out = module("k", 0);
        append_dependency_module(&mut out, &module("g", 1));
        append_dependency_module(&mut out, &module("h", 2));
        for (n, suffix) in [(0, ""), (1, ".linked0"), (2, ".linked1")] {
            assert!(out.contains(&format!("@init{suffix}() section \"air.static_init\" {{\n  %1 = load i32, ptr addrspace(2) @_Z1A.MTL_FC_INIT_{n}_i\n  store i32 %1, ptr addrspace(2) @_ZL1A{suffix}\n")), "{out}");
        }
        assert!(out.contains("@h() {\n  %1 = load i32, ptr addrspace(2) @_ZL1A.linked1\n"), "{out}");
        assert!(!out.contains("@pure.linked") && !out.contains("@same.linked"), "unchanged locals keep their names: {out}");
    }
}

fn validate_linkage(linkage: &LinkedFunctionLinkage) -> Result<(), String> {
    let mut parameters = HashSet::default();
    let mut symbols = HashMap::<&str, &str>::default();
    for reference in &linkage.visible_references {
        if !module_defines(&reference.module_ll, &reference.symbol) {
            return Err(format!(
                "linked module does not define authored visible function reference {:?}",
                reference.symbol
            ));
        }
        if symbols
            .insert(&reference.symbol, &reference.module_ll)
            .is_some()
        {
            return Err(format!(
                "duplicate authored visible function reference {:?}",
                reference.symbol
            ));
        }
    }
    for table in &linkage.visible_tables {
        if !parameters.insert(table.parameter_index) {
            return Err(format!(
                "duplicate linked visible function table {}",
                table.label()
            ));
        }
        if table.size == 0 {
            return Err(format!(
                "linked visible function table {} has zero size",
                table.label()
            ));
        }
        let mut previous = None;
        for entry in &table.entries {
            if entry.index >= table.size {
                return Err(format!(
                    "linked visible function-table parameter {} entry {} exceeds size {}",
                    table.parameter_index, entry.index, table.size
                ));
            }
            if previous.is_some_and(|index| index >= entry.index) {
                return Err(format!(
                    "linked visible function-table parameter {} entries must be sorted and unique",
                    table.parameter_index
                ));
            }
            previous = Some(entry.index);
            if !module_defines(&entry.module_ll, &entry.symbol) {
                return Err(format!(
                    "linked module does not define authored function {:?}",
                    entry.symbol
                ));
            }
            if let Some(previous_module) = symbols.insert(&entry.symbol, &entry.module_ll) {
                if previous_module != entry.module_ll {
                    return Err(format!(
                        "linked function symbol {:?} is defined by multiple modules",
                        entry.symbol
                    ));
                }
            }
        }
    }
    Ok(())
}

fn function_signatures(ll: &str) -> Result<HashMap<String, FunctionSignature>, String> {
    let mut functions = HashMap::default();
    let mut signature = String::new();
    let mut collecting = false;
    for line in ll.lines() {
        let trimmed = line.trim_start();
        if !collecting && trimmed.starts_with("define ") {
            collecting = true;
            signature.clear();
        }
        if collecting {
            signature.push_str(trimmed);
            signature.push(' ');
            if trimmed.contains('{') {
                let global = definition_global(&signature).ok_or_else(|| {
                    format!("linked function definition has no global: {signature}")
                })?;
                let open = signature
                    .find(&format!("{global}("))
                    .map(|index| index + global.len())
                    .ok_or_else(|| format!("linked function {global} has no parameter list"))?;
                let close = matching_paren(&signature, open).ok_or_else(|| {
                    format!("linked function {global} has an unterminated parameter list")
                })?;
                let parameters = parameter_values(&signature[open + 1..close], &global)?;
                if functions
                    .insert(global.clone(), FunctionSignature { parameters })
                    .is_some()
                {
                    return Err("linked module contains duplicate function definitions".into());
                }
                collecting = false;
            }
        }
    }
    if collecting {
        return Err("linked module has an unterminated function definition header".into());
    }
    Ok(functions)
}

fn parameter_values(body: &str, global: &str) -> Result<Vec<String>, String> {
    let body = body.trim();
    if body.is_empty() {
        return Ok(Vec::new());
    }
    split_top_level(body, ',')
        .into_iter()
        .map(|parameter| {
            parameter
                .split_whitespace()
                .last()
                .filter(|value| value.starts_with('%'))
                .map(str::to_string)
                .ok_or_else(|| format!("function {global} parameter has no SSA name: {parameter}"))
        })
        .collect()
}

fn definition_global(line: &str) -> Option<String> {
    let line = line.trim_start();
    line.starts_with("define ")
        .then(|| line.find('@'))
        .flatten()
        .and_then(|at| global_token(line, at).map(|(global, _)| global.to_string()))
}

fn global_token(text: &str, at: usize) -> Option<(&str, usize)> {
    if text.as_bytes().get(at) != Some(&b'@') {
        return None;
    }
    if text.as_bytes().get(at + 1) == Some(&b'"') {
        let mut escaped = false;
        for (relative, byte) in text.as_bytes()[at + 2..].iter().enumerate() {
            if *byte == b'"' && !escaped {
                let end = at + 2 + relative + 1;
                let open = text[end..].find('(')? + end;
                return Some((&text[at..end], open));
            }
            escaped = *byte == b'\\' && !escaped;
            if *byte != b'\\' {
                escaped = false;
            }
        }
        None
    } else {
        let open = text[at..].find('(')? + at;
        Some((text[at..open].trim_end(), open))
    }
}

fn named_call(line: &str) -> Option<(&str, usize, usize, Vec<&str>)> {
    let call = line.find("call ")?;
    let at = line[call + 5..].find('@')? + call + 5;
    let (global, open) = global_token(line, at)?;
    let close = matching_paren(line, open)?;
    let arguments = split_top_level(&line[open + 1..close], ',');
    Some((global, open, close, arguments))
}

fn seed_function_values<'a>(
    global: &str,
    signatures: &HashMap<String, FunctionSignature>,
    flow: &LinkedFlow<'a>,
    tables: &mut HashMap<String, &'a LinkedFunctionTable>,
    pointers: &mut HashMap<String, PointerTrace<'a>>,
) -> Result<(), String> {
    let signature = signatures
        .get(global)
        .ok_or_else(|| format!("missing parsed signature for {global}"))?;
    for ((function, value), table) in &flow.table_values {
        if function == global {
            tables.insert(value.clone(), *table);
        }
    }
    for (ordinal, parameter) in signature.parameters.iter().enumerate() {
        if let Some(table) = flow.table_parameters.get(&(global.to_string(), ordinal)) {
            tables.insert(parameter.clone(), *table);
        }
        if let Some(table) = flow.pointer_parameters.get(&(global.to_string(), ordinal)) {
            pointers.insert(
                parameter.clone(),
                PointerTrace {
                    table,
                    index: format!("i32 {}", pointer_slot_parameter(global, ordinal, signature)),
                },
            );
        }
    }
    Ok(())
}

fn propagate_linked_flow<'a>(
    ll: &str,
    signatures: &HashMap<String, FunctionSignature>,
    flow: &mut LinkedFlow<'a>,
) -> Result<(), String> {
    loop {
        let mut changed = false;
        let mut current = None::<String>;
        let mut tables = HashMap::<String, &'a LinkedFunctionTable>::default();
        let mut pointers = HashMap::<String, &'a LinkedFunctionTable>::default();
        for line in ll.lines() {
            let trimmed = line.trim_start();
            if let Some(global) = definition_global(trimmed) {
                current = Some(global.clone());
                tables.clear();
                pointers.clear();
                let signature = signatures
                    .get(&global)
                    .ok_or_else(|| format!("missing parsed signature for {global}"))?;
                for ((function, value), table) in &flow.table_values {
                    if function == &global {
                        tables.insert(value.clone(), *table);
                    }
                }
                for (ordinal, parameter) in signature.parameters.iter().enumerate() {
                    if let Some(table) = flow.table_parameters.get(&(global.clone(), ordinal)) {
                        tables.insert(parameter.clone(), *table);
                    }
                    if let Some(table) = flow.pointer_parameters.get(&(global.clone(), ordinal)) {
                        pointers.insert(parameter.clone(), *table);
                    }
                }
                continue;
            }
            if trimmed == "}" {
                current = None;
                continue;
            }
            let Some(current_global) = current.as_deref() else {
                continue;
            };
            if let Some((result, instruction)) = trimmed.split_once(" = ") {
                let result = result.trim();
                if instruction.contains(RUNTIME_LOOKUP) {
                    let arguments = call_arguments(instruction)?;
                    if let Some(table) = arguments
                        .first()
                        .and_then(|argument| tables.get(value_operand(argument)))
                    {
                        pointers.insert(result.to_string(), *table);
                    }
                } else if instruction.starts_with("bitcast ")
                    || instruction.starts_with("addrspacecast ")
                {
                    if let Some(table) = audit_cast_pointer(instruction, &pointers) {
                        pointers.insert(result.to_string(), table);
                    }
                } else if instruction.starts_with("phi ") || instruction.starts_with("select ") {
                    let used = pointers
                        .iter()
                        .filter(|(value, _)| contains_llvm_value(instruction, value))
                        .map(|(_, table)| *table)
                        .collect::<Vec<_>>();
                    if let Some(table) = same_table(&used) {
                        pointers.insert(result.to_string(), table);
                    }
                }
            }
            let Some((callee, _, _, arguments)) = named_call(trimmed) else {
                continue;
            };
            let Some(callee_signature) = signatures.get(callee) else {
                continue;
            };
            for (ordinal, argument) in arguments
                .iter()
                .take(callee_signature.parameters.len())
                .enumerate()
            {
                let value = value_operand(argument);
                if let Some(table) = tables.get(value) {
                    changed |= insert_flow_parameter(
                        &mut flow.table_parameters,
                        (callee.to_string(), ordinal),
                        table,
                        "function table",
                    )?;
                }
                if let Some(table) = pointers.get(value) {
                    changed |= insert_flow_parameter(
                        &mut flow.pointer_parameters,
                        (callee.to_string(), ordinal),
                        table,
                        "function pointer",
                    )?;
                }
            }
            let _ = current_global;
        }
        if !changed {
            return Ok(());
        }
    }
}

fn audit_cast_pointer<'a>(
    instruction: &str,
    pointers: &HashMap<String, &'a LinkedFunctionTable>,
) -> Option<&'a LinkedFunctionTable> {
    cast_source_value(instruction).and_then(|source| pointers.get(source).copied())
}

fn same_table<'a>(tables: &[&'a LinkedFunctionTable]) -> Option<&'a LinkedFunctionTable> {
    let first = *tables.first()?;
    tables
        .iter()
        .all(|table| std::ptr::eq(*table, first))
        .then_some(first)
}

fn insert_flow_parameter<'a>(
    parameters: &mut HashMap<(String, usize), &'a LinkedFunctionTable>,
    key: (String, usize),
    table: &'a LinkedFunctionTable,
    kind: &str,
) -> Result<bool, String> {
    if let Some(previous) = parameters.get(&key) {
        if !std::ptr::eq(*previous, table) {
            return Err(format!(
                "linked {kind} parameter {} of {} receives multiple authored tables",
                key.1, key.0
            ));
        }
        Ok(false)
    } else {
        parameters.insert(key, table);
        Ok(true)
    }
}

fn pointer_slot_parameter(_global: &str, ordinal: usize, signature: &FunctionSignature) -> String {
    let base = format!("%metal2vulkan.table.param{ordinal}.slot");
    if !signature.parameters.contains(&base) {
        return base;
    }
    for suffix in 1usize.. {
        let candidate = format!("{base}.{suffix}");
        if !signature.parameters.contains(&candidate) {
            return candidate;
        }
    }
    unreachable!()
}

fn pointer_parameter_ordinals(flow: &LinkedFlow<'_>, global: &str) -> Vec<usize> {
    let mut ordinals = flow
        .pointer_parameters
        .keys()
        .filter_map(|(function, ordinal)| (function == global).then_some(*ordinal))
        .collect::<Vec<_>>();
    ordinals.sort_unstable();
    ordinals
}

fn append_pointer_slot_parameters(
    line: &str,
    global: &str,
    signatures: &HashMap<String, FunctionSignature>,
    flow: &LinkedFlow<'_>,
) -> Result<String, String> {
    let ordinals = pointer_parameter_ordinals(flow, global);
    if ordinals.is_empty() {
        return Ok(line.to_string());
    }
    let signature = signatures
        .get(global)
        .ok_or_else(|| format!("missing parsed signature for {global}"))?;
    let at = line
        .find(global)
        .ok_or_else(|| format!("definition line does not contain {global}"))?;
    let open = line[at + global.len()..]
        .find('(')
        .map(|offset| offset + at + global.len())
        .ok_or_else(|| format!("definition {global} has no parameter list"))?;
    let close = matching_paren(line, open)
        .ok_or_else(|| format!("multiline definition parameters for {global} are unsupported"))?;
    let additions = ordinals
        .into_iter()
        .map(|ordinal| format!("i32 {}", pointer_slot_parameter(global, ordinal, signature)))
        .collect::<Vec<_>>()
        .join(", ");
    let separator = if line[open + 1..close].trim().is_empty() {
        ""
    } else {
        ", "
    };
    Ok(format!(
        "{}{}{}{}",
        &line[..close],
        separator,
        additions,
        &line[close..]
    ))
}

fn append_pointer_slot_call_arguments(
    line: &str,
    caller: &str,
    signatures: &HashMap<String, FunctionSignature>,
    flow: &LinkedFlow<'_>,
    pointers: &HashMap<String, PointerTrace<'_>>,
) -> Result<Option<String>, String> {
    let Some((callee, open, close, arguments)) = named_call(line) else {
        return Ok(None);
    };
    let ordinals = pointer_parameter_ordinals(flow, callee);
    if ordinals.is_empty() || !signatures.contains_key(callee) {
        return Ok(None);
    }
    let mut additions = Vec::new();
    for ordinal in ordinals {
        let argument = arguments.get(ordinal).ok_or_else(|| {
            format!("call from {caller} to {callee} omits linked pointer parameter {ordinal}")
        })?;
        let value = value_operand(argument);
        let pointer = pointers.get(value).ok_or_else(|| {
            format!(
                "call from {caller} to {callee} passes untraced linked pointer parameter {ordinal}: {value}"
            )
        })?;
        additions.push(pointer.index.clone());
    }
    let separator = if line[open + 1..close].trim().is_empty() {
        ""
    } else {
        ", "
    };
    Ok(Some(format!(
        "{}{}{}{}",
        &line[..close],
        separator,
        additions.join(", "),
        &line[close..]
    )))
}

fn call_arguments(instruction: &str) -> Result<Vec<&str>, String> {
    named_call(instruction)
        .map(|(_, _, _, arguments)| arguments)
        .ok_or_else(|| format!("malformed function table call: {instruction}"))
}

fn value_operand(argument: &str) -> &str {
    split_top_level_whitespace(argument).last().copied().unwrap_or_default()
}

fn integer_operand(argument: &str) -> Option<u32> {
    value_operand(argument).parse().ok()
}

fn cast_source_value(instruction: &str) -> Option<&str> {
    let (_, source_and_destination) = instruction.split_once(' ')?;
    let (source, _) = source_and_destination.rsplit_once(" to ")?;
    source
        .split_whitespace()
        .last()
        .filter(|value| value.starts_with('%'))
}

fn indirect_call_callee(line: &str) -> Option<(usize, usize, &str)> {
    let call = line.find("call ")?;
    let after_call = &line[call + 5..];
    let open = after_call.find('(')? + call + 5;
    let head = &line[..open];
    let end = head.len();
    let start = head.rfind(char::is_whitespace).map_or(0, |index| index + 1);
    let callee = &line[start..end];
    callee.starts_with('%').then_some((start, end, callee))
}

struct IndirectCallShape {
    return_type: String,
    argument_types: Vec<String>,
}

fn indirect_call_shape(
    line: &str,
    callee_start: usize,
    callee_end: usize,
) -> Result<IndirectCallShape, String> {
    let call = line[..callee_start]
        .rfind("call ")
        .ok_or_else(|| format!("indirect call has no call opcode: {line}"))?;
    let mut return_type = line[call + 5..callee_start].trim();
    while let Some((first, rest)) = return_type.split_once(' ') {
        if matches!(
            first,
            "fast" | "nnan" | "ninf" | "nsz" | "arcp" | "contract" | "afn" | "reassoc"
        ) {
            return_type = rest.trim_start();
        } else {
            break;
        }
    }
    if return_type.is_empty() {
        return Err(format!("indirect call has no return type: {line}"));
    }
    let close = matching_paren(line, callee_end)
        .ok_or_else(|| format!("indirect call has an unterminated argument list: {line}"))?;
    let arguments = &line[callee_end + 1..close];
    let argument_types = if arguments.trim().is_empty() {
        Vec::new()
    } else {
        split_top_level(arguments, ',')
            .into_iter()
            .map(argument_type)
            .collect::<Result<Vec<_>, _>>()?
    };
    Ok(IndirectCallShape {
        return_type: return_type.to_string(),
        argument_types,
    })
}

fn argument_type(argument: &str) -> Result<String, String> {
    let value = value_operand(argument);
    argument.strip_suffix(value)
        .map(str::trim_end)
        .filter(|ty| !ty.is_empty() && !value.is_empty())
        .map(str::to_string)
        .ok_or_else(|| format!("linked indirect-call argument has no typed value: {argument}"))
}

fn linked_function_matches_call(
    function: &LinkedFunction,
    call: &IndirectCallShape,
) -> Result<bool, String> {
    let (return_type, argument_types) = linked_function_type(&function.module_ll, &function.symbol)?;
    let call_return = crate::native::parse_llvm_type_prefix(&call.return_type)?;
    let call_arguments = call
        .argument_types
        .iter()
        .map(|argument| crate::native::parse_llvm_type_prefix(argument))
        .collect::<Result<Vec<_>, _>>()?;
    Ok(return_type == call_return && argument_types == call_arguments)
}

fn linked_function_type(
    module: &str,
    symbol: &str,
) -> Result<(crate::native::ir::LlType, Vec<crate::native::ir::LlType>), String> {
    let global = llvm_global(symbol)?;
    let mut signature = String::new();
    let mut collecting = false;
    for line in module.lines() {
        let trimmed = line.trim_start();
        if !collecting && trimmed.starts_with("define ") && trimmed.contains(&format!("{global}("))
        {
            collecting = true;
        }
        if collecting {
            signature.push_str(trimmed);
            signature.push(' ');
            if trimmed.contains('{') {
                break;
            }
        }
    }
    if signature.is_empty() {
        return Err(format!(
            "linked module does not define authored function {:?}",
            symbol
        ));
    }
    signature_types(&signature, &global)
}

fn signature_types(
    signature: &str,
    global: &str,
) -> Result<(crate::native::ir::LlType, Vec<crate::native::ir::LlType>), String> {
    let at = signature.find(global).ok_or_else(|| format!("missing {global} in signature"))?;
    let open = signature[at + global.len()..]
        .find('(')
        .map(|offset| offset + at + global.len())
        .ok_or_else(|| format!("linked function {global} has no parameters"))?;
    let close = matching_paren(signature, open)
        .ok_or_else(|| format!("linked function {global} has unterminated parameters"))?;
    let return_type = crate::native::parse_llvm_return_type(&signature[..at])?;
    let argument_types = if signature[open + 1..close].trim().is_empty() {
        Vec::new()
    } else {
        split_top_level(&signature[open + 1..close], ',')
            .into_iter()
            .map(crate::native::parse_llvm_type_prefix)
            .collect::<Result<Vec<_>, _>>()?
    };
    Ok((return_type, argument_types))
}

fn dispatcher_definition(
    name: &str,
    entries: &[&LinkedFunction],
    return_type: &str,
    argument_types: &[String],
) -> Result<String, String> {
    let global = llvm_global(name)?;
    let parameters = argument_types
        .iter()
        .enumerate()
        .map(|(index, ty)| format!("{ty} %arg{index}"))
        .collect::<Vec<_>>();
    let forwarded = argument_types
        .iter()
        .enumerate()
        .map(|(index, ty)| format!("{ty} %arg{index}"))
        .collect::<Vec<_>>()
        .join(", ");
    let parameter_separator = if parameters.is_empty() { "" } else { ", " };
    let mut output = format!(
        "define internal {return_type} {global}(i32 %metal2vulkan_slot{}{}) {{\nentry:\n  switch i32 %metal2vulkan_slot, label %invalid [",
        parameter_separator,
        parameters.join(", ")
    );
    for entry in entries {
        output.push_str(&format!(
            " i32 {}, label %case_{}",
            entry.index, entry.index
        ));
    }
    output.push_str(" ]\n\n");
    let is_void = return_type == "void";
    for entry in entries {
        output.push_str(&format!("case_{}:\n", entry.index));
        let target = llvm_global(&entry.symbol)?;
        if is_void {
            output.push_str(&format!(
                "  call void {target}({forwarded})\n  ret void\n\n"
            ));
        } else {
            output.push_str(&format!(
                "  %result_{} = call {return_type} {target}({forwarded})\n  br label %exit\n\n",
                entry.index
            ));
        }
    }
    // AN UNBOUND SLOT MUST DO NOTHING, NOT FAULT. This default arm used to be
    //    `unreachable`, which is undefined behaviour - and the slot number is HOST DATA: the app fills
    //    the visible function table at run time, so a slot the shader dispatches may hold 0 or an index
    //    outside the table. MEASURED on the game: with the ray generation shader written into a slot as
    //    the reserved index 0, the RT benchmark took `channel FAULTED ... MMU fault addr 0x0 type NONE
    //    compute shader VA 0x0` after 64 s, while the same bundle with RT OFF completed and wrote its
    //    summary.json. A driver cannot assume the host wrote a valid index, so the unbound arm now
    //    returns a zero of the dispatcher's return type and the shader sees "this slot did nothing".
    output.push_str("invalid:\n");
    if is_void {
        output.push_str("  ret void\n");
    } else {
        output.push_str("  br label %exit\n");
    }
    if !is_void {
        output.push_str("\nexit:\n  %result = phi ");
        output.push_str(return_type);
        output.push(' ');
        for (ordinal, entry) in entries.iter().enumerate() {
            if ordinal != 0 {
                output.push_str(", ");
            }
            output.push_str(&format!(
                "[ %result_{}, %case_{} ]",
                entry.index, entry.index
            ));
        }
        // the unbound arm joins here with a zero, so an out-of-range slot yields a defined value
        output.push_str(&format!(", [ {}, %invalid ]", zero_of(return_type)));
        output.push_str(&format!("\n  ret {return_type} %result\n"));
    }
    output.push_str("}\n");
    Ok(output)
}

/// A zero of an LLVM return type, for the dispatcher's unbound arm. An aggregate, vector or pointer all
/// accept `zeroinitializer`; a float needs 0.0 and an integer 0, because LLVM rejects the wrong spelling.
fn zero_of(return_type: &str) -> String {
    let t = return_type.trim();
    if t.starts_with('i') && t[1..].chars().all(char::is_numeric) {
        "0".to_string()
    } else if matches!(t, "float" | "double" | "half" | "bfloat" | "fp128" | "x86_fp80") {
        "0.0".to_string()
    } else {
        "zeroinitializer".to_string()
    }
}

pub(crate) const UNRESOLVED_VISIBLE_SUFFIX: &str = ".MTL_UNRESOLVED_VISIBLE_FN";

pub(crate) fn no_function_for(symbol: &str) -> String {
    format!("native emitter: visible function {symbol:?} is called on a live path but no linked function supplies it")
}

pub(crate) fn llvm_global(symbol: &str) -> Result<String, String> {
    if symbol.is_empty() || symbol.contains(['\n', '\r', '\0']) {
        return Err(format!("invalid linked LLVM function symbol {symbol:?}"));
    }
    if symbol
        .bytes()
        .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'.' | b'$' | b'-'))
    {
        Ok(format!("@{symbol}"))
    } else {
        Ok(format!(
            "@\"{}\"",
            symbol.replace('\\', "\\5C").replace('"', "\\22")
        ))
    }
}

fn module_defines(module: &str, symbol: &str) -> bool {
    llvm_global(symbol).is_ok_and(|global| {
        module.lines().any(|line| {
            let line = line.trim_start();
            line.starts_with("define ") && line.contains(&format!("{global}("))
        })
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{passes::Stage, specialize_runtime_table_module};

    #[test]
    fn runtime_tables_load_each_address_in_all_stages() {
        let entry = r#"%Box = type { { [3 x ptr addrspace(1)] } }
define void @run(ptr addrspace(1) %direct, ptr addrspace(2) %box, i32 %i) {
entry:
  %field = getelementptr %Box, ptr addrspace(2) %box, i32 0, i32 0, i32 0, i32 %i
  %table = load ptr addrspace(1), ptr addrspace(2) %field, align 8
  %fp = tail call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) nocapture readonly %table, i32 noundef %i)
  %typed = bitcast ptr %fp to ptr
  %x = call i32 %typed(i32 7)
  %other = call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) %direct, i32 5)
  %y = call i32 %other(i32 %x)
  ret void
}
declare ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1), i32)
!air.kernel = !{!0}
!0 = !{ptr @run, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.visible_function_table", !"air.location_index", i32 4, i32 1, !"air.read", !"air.arg_type_name", !"visible_function_table"}
!4 = !{i32 1, !"air.indirect_buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !5}
!5 = !{!"air.struct_type_info", !6, i32 0, i32 24, i32 0, !"Inner", !"inner", !"air.indirect_argument", i32 2}
!6 = !{i32 0, i32 8, i32 3, !"visible_function_table", !"items", !"air.indirect_argument", !7}
!7 = !{i32 9, !"air.visible_function_table", !"air.location_index", i32 0, i32 3, !"air.read", !"air.arg_type_name", !"array<visible_function_table, 3>", !"air.arg_name", !"items"}
"#;
        let candidates = [("f".into(), "define i32 @f(i32 %x) {\n  ret i32 %x\n}\n".into())];
        for (stage, root) in [
            (Stage::Kernel, "kernel"),
            (Stage::Vertex, "vertex"),
            (Stage::Fragment, "fragment"),
        ] {
            let ll = entry.replace("!air.kernel", &format!("!air.{root}"));
            let out = specialize_runtime_table_module(&ll, stage, vec![], &candidates).unwrap();
            assert!(out.contains("getelementptr inbounds i64, ptr addrspace(1) %table, i64 1"), "{out}");
            assert!(out.contains("getelementptr inbounds i64, ptr addrspace(1) %direct, i64 1"), "{out}");
            assert_eq!(out.matches("load i64, ptr addrspace(1)").count(), 2);
            assert_eq!(out.matches("dispatch.0(i32 %m2v.vft.s").count(), 2);
            assert_eq!(out.matches("!\"air.arg_type_name\", !\"ulong\"").count(), 2);
            assert!(!out.contains("!\"air.visible_function_table\"") && !has_runtime_lookup(&out));
        }
        let out = specialize_runtime_table_module(entry, Stage::Kernel, vec![], &[]).unwrap();
        assert!(has_runtime_lookup(&out) && !out.contains("!\"air.visible_function_table\""), "{out}");
    }

    #[test]
    fn an_optional_table_without_linked_functions_needs_none() {
        let entry = include_str!("native/tests/fixtures/optional_function_table.ll");
        let linked = specialize_runtime_table_module(entry, Stage::Fragment, vec![], &[]).unwrap();
        for (state, runs) in [(0u32, true), (1 << 15, false)] {
            let value = [0, 0, state, 0].iter().flat_map(|word: &u32| word.to_le_bytes()).collect();
            let ll = crate::specialize_air_function_constants(&linked, &[(0, value)]).unwrap();
            let done = crate::translate_sanitized_native(&ll, Stage::Fragment, std::path::Path::new(""));
            assert_eq!(done.is_ok(), runs, "{done:?}");
        }
    }

    #[test]
    fn runtime_device_members_dispatch_from_distinct_loads() {
        let entry = r#"define void @run(ptr addrspace(1) %args) {
  %a = load ptr addrspace(1), ptr addrspace(1) %args, align 8
  %field = getelementptr ptr addrspace(1), ptr addrspace(1) %args, i32 1
  %b = load ptr addrspace(1), ptr addrspace(1) %field, align 8
  %p = call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) %a, i32 0)
  %q = call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) %b, i32 0)
  %x = call i32 %p(i32 3)
  %y = call i32 %q(i32 %x)
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @run, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.indirect_buffer", !"air.location_index", i32 0, i32 1, !"air.address_space", i32 1}
"#;
        let candidates = [("f".into(), "define i32 @f(i32 %n) {\n  ret i32 %n\n}\n".into())];
        let out = specialize_runtime_table_module(entry, Stage::Kernel, vec![], &candidates).unwrap();
        assert!(out.contains("getelementptr inbounds i64, ptr addrspace(1) %a, i64 1"));
        assert!(out.contains("getelementptr inbounds i64, ptr addrspace(1) %b, i64 1"));
        assert!(out.contains("dispatch.0(i32 %m2v.vft.s0, i32 3)"));
        assert!(out.contains("dispatch.0(i32 %m2v.vft.s1, i32 %x)"));
    }

    #[test]
    fn runtime_table_null_tests_compare_the_member_address() {
        let entry = r#"define void @run(ptr addrspace(1) %args, ptr addrspace(1) %bound) {
  %t = load ptr addrspace(1), ptr addrspace(1) %args, align 8
  %a = call i1 @air.is_null_visible_function_table(ptr addrspace(1) nocapture readonly %t)
  %b = call i1 @air.is_null_visible_function_table(ptr addrspace(1) %bound)
  %n = tail call i32 @air.get_size_visible_function_table(ptr addrspace(1) %t)
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @run, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.indirect_buffer", !"air.location_index", i32 0, i32 1, !"air.address_space", i32 1}
!4 = !{i32 1, !"air.visible_function_table", !"air.location_index", i32 3, i32 1, !"air.read", !"air.arg_type_name", !"visible_function_table"}
"#;
        let out = specialize_runtime_table_module(entry, Stage::Kernel, vec![], &[]).unwrap();
        assert!(out.contains("%m2v.vft.n0 = call i32 @m2v.vft.size(ptr addrspace(1) %t)\n  %a = icmp eq i32 %m2v.vft.n0, 0"), "{out}");
        assert!(out.contains("%m2v.vft.n1 = call i32 @m2v.vft.size(ptr addrspace(1) %bound)\n  %b = icmp eq i32 %m2v.vft.n1, 0"), "{out}");
        assert!(out.contains("%n = call i32 @m2v.vft.size(ptr addrspace(1) %t)"), "{out}");
        assert_eq!(out.matches("define internal i32 @m2v.vft.size(").count(), 1);
        assert!(!out.contains("air.get_size"), "{out}");
    }

    #[test]
    fn runtime_dispatch_keeps_vector_literals_out_of_the_signature() {
        let entry = r#"define void @run(ptr addrspace(1) %t, float %x, half %h) {
  %p = call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) %t, i32 1)
  %r = call fast float %p(<2 x float> noundef <float 1.500000e+00, float %x>, half noundef %h, <2 x i32> <i32 2, i32 4>)
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @run, !1, !1}
!1 = !{}
"#;
        let body = "define float @mix(<2 x float> %v, half %h, <2 x i32> %u) {\n  ret float 0.0\n}\n";
        let out = specialize_runtime_table_module(entry, Stage::Kernel, vec![], &[("mix".into(), body.into())]).unwrap();
        assert!(out.contains("<float 1.500000e+00, float %x>, half noundef %h"), "{out}");
        assert!(out.contains("@mix(<2 x float> noundef %arg0, half noundef %arg1, <2 x i32> %arg2)"), "{out}");
        let args = call_arguments(
            "call void @f([1 x {i32, <2 x float>}] [{i32, <2 x float>} {i32 1, <2 x float> zeroinitializer}], ptr getelementptr ([2 x i8], ptr @buf, i32 0, i32 1))",
        ).unwrap();
        assert_eq!(args.len(), 2);
    }

    #[test]
    fn runtime_direct_dependencies_do_not_get_slots() {
        let entry = r#"define void @run(ptr addrspace(1) %box) {
  %t = load ptr addrspace(1), ptr addrspace(1) %box, align 8
  %p = call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) %t, i32 0)
  %v = call i32 %p(i32 2)
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @run, !1, !1}
!1 = !{}
"#;
        let outer = r#"define i32 @caller(i32 %x) {
  %v = call i32 @helper.MTL_VISIBLE_FN_REF(i32 %x)
  ret i32 %v
}
declare i32 @helper.MTL_VISIBLE_FN_REF(i32)
!air.visible_function_references = !{!0}
!0 = !{!"air.visible_function_reference", ptr @helper.MTL_VISIBLE_FN_REF, !"helper"}
"#;
        let helper = LinkedFunctionReference {
            symbol: "helper".into(),
            module_ll: "define i32 @helper(i32 %x) {\n  ret i32 %x\n}\n".into(),
        };
        let candidates = [("caller".into(), outer.into())];
        let out = specialize_runtime_table_module(entry, Stage::Kernel, vec![helper], &candidates).unwrap();
        assert!(out.contains("define i32 @helper(") && out.contains("call i32 @helper("), "{out}");
        assert!(!out.contains("case_2") && !out.contains("MTL_VISIBLE_FN_REF"));
        let escape = entry.replace("%v = call i32 %p(i32 2)", "store ptr %p, ptr addrspace(1) %box");
        let err = specialize_runtime_table_module(&escape, Stage::Kernel, vec![], &candidates).unwrap_err();
        assert!(err.contains("could not link"), "{err}");
    }

    #[test]
    fn runtime_table_recursion_is_refused_before_inlining() {
        let entry = r#"define void @run(ptr addrspace(2) %args) {
  %t = load ptr addrspace(1), ptr addrspace(2) %args, align 8
  %p = call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) %t, i32 2)
  call void %p(ptr addrspace(2) %args)
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @run, !1, !1}
!1 = !{}
"#;
        let body = entry.split("!air.kernel").next().unwrap().replace("@run", "@again");
        let err = specialize_runtime_table_module(entry, Stage::Kernel, vec![], &[("again".into(), body)]).unwrap_err();
        assert!(err.contains("recursion") && err.contains("not supported"), "{err}");
    }

    #[test]
    fn unchanged_visible_references_still_normalize_lines() {
        let link = LinkedFunctionLinkage::default();
        let normalized = "a\nb\n";
        assert!(matches!(
            specialize_visible_function_references_cow(normalized, &link).unwrap(),
            std::borrow::Cow::Borrowed(_)
        ));
        for text in ["a\r\nb\n", "a\nb", "a\n!air.visible_function_references = !{}\nb\n"] {
            assert_eq!(specialize_visible_function_references(text, &link).unwrap(), normalized);
        }
    }

    #[test]
    fn direct_visible_references_close_the_authored_dependency_graph() {
        let entry = r#"define void @main() {
entry:
  %value = call i32 @leaf.MTL_VISIBLE_FN_REF(i32 7)
  ret void
}
declare i32 @leaf.MTL_VISIBLE_FN_REF(i32) section "air.externally_defined"
!air.visible_function_references = !{!0}
!0 = !{!"air.visible_function_reference", ptr @leaf.MTL_VISIBLE_FN_REF, !"leaf"}
"#;
        let leaf = r#"define i32 @leaf(i32 %value) {
entry:
  %result = call i32 @base.MTL_VISIBLE_FN_REF(i32 %value)
  ret i32 %result
}
declare i32 @base.MTL_VISIBLE_FN_REF(i32) section "air.externally_defined"
!air.visible_function_references = !{!7}
!7 = !{!"air.visible_function_reference", ptr @base.MTL_VISIBLE_FN_REF, !"base"}
"#;
        let base = "define i32 @base(i32 %value) {\nentry:\n  ret i32 %value\n}\n";
        let linkage = LinkedFunctionLinkage {
            visible_references: vec![
                LinkedFunctionReference {
                    symbol: "base".into(),
                    module_ll: base.into(),
                },
                LinkedFunctionReference {
                    symbol: "leaf".into(),
                    module_ll: leaf.into(),
                },
            ],
            visible_tables: vec![],
            intersection_tables: vec![],
        };

        let specialized = specialize_visible_function_references(entry, &linkage).unwrap();
        assert!(specialized.contains("call i32 @leaf(i32 7)"));
        assert!(specialized.contains("call i32 @base(i32 %value)"));
        assert!(specialized.contains("define i32 @leaf("));
        assert!(specialized.contains("define i32 @base("));
        assert!(!specialized.contains("MTL_VISIBLE_FN_REF"));
        assert!(!specialized.contains("!air.visible_function_references"));
    }

    #[test]
    fn direct_visible_reference_specializes_internal_function_pointer_consumer() {
        let entry = r#"define i32 @main(i32 %value) {
entry:
  %result = call i32 @apply(ptr @linked.MTL_VISIBLE_FN_REF, i32 %value)
  ret i32 %result
}
define internal i32 @apply(ptr %function, i32 %value) {
entry:
  %result = call i32 %function(i32 %value)
  ret i32 %result
}
declare i32 @linked.MTL_VISIBLE_FN_REF(i32) section "air.externally_defined"
!air.visible_function_references = !{!0}
!0 = !{!"air.visible_function_reference", ptr @linked.MTL_VISIBLE_FN_REF, !"linked"}
"#;
        let linkage = LinkedFunctionLinkage {
            visible_references: vec![LinkedFunctionReference {
                symbol: "linked".into(),
                module_ll: "define i32 @linked(i32 %value) { ret i32 %value }\n".into(),
            }],
            visible_tables: vec![],
            intersection_tables: vec![],
        };

        let specialized = specialize_visible_function_references(entry, &linkage).unwrap();
        assert!(specialized.contains("call i32 @linked(i32 %value)"));
        assert!(!specialized.contains("call i32 %function"));
        assert!(!specialized.contains("call i32 @apply(ptr @linked"));
    }

    #[test]
    fn an_unsupplied_visible_reference_is_left_unresolved_never_linked() {
        let entry = r#"define void @main() {
  call void @missing.MTL_VISIBLE_FN_REF()
  ret void
}
declare void @missing.MTL_VISIBLE_FN_REF() section "air.externally_defined"
!air.visible_function_references = !{!0}
!0 = !{!"air.visible_function_reference", ptr @missing.MTL_VISIBLE_FN_REF, !"missing"}
"#;
        let specialized = specialize_visible_function_references(
            entry,
            &LinkedFunctionLinkage {
                visible_references: vec![],
                visible_tables: vec![],
                intersection_tables: vec![],
            },
        )
        .unwrap();
        assert!(
            !specialized.contains(".MTL_VISIBLE_FN_REF"),
            "{specialized}"
        );
        assert!(
            specialized.contains("call void @missing.MTL_UNRESOLVED_VISIBLE_FN()"),
            "{specialized}"
        );
    }

    const ENTRY: &str = r#"
define void @main(ptr addrspace(1) %output, ptr addrspace(1) %table) {
entry:
  %fp = call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) %table, i32 0)
  %cast = bitcast ptr %fp to ptr
  %value = call i32 %cast(i32 41)
  store i32 %value, ptr addrspace(1) %output, align 4
  ret void
}
"#;

    #[test]
    fn linkage_retains_intersection_tables_even_without_visible_tables() {
        let linkage = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![],
            intersection_tables: vec![IntersectionFunctionTable {
                source: IntersectionFunctionTableSource::Parameter { parameter_index: 2 },
                size: 1,
                entries: vec![IntersectionFunctionEntry::Linked(LinkedFunction {
                    index: 0,
                    symbol: "intersection".into(),
                    module_ll: "define i1 @intersection() { ret i1 true }".into(),
                })],
            }],
        };
        assert!(!linkage.is_empty());
        assert_eq!(
            linkage.intersection_tables[0].source,
            IntersectionFunctionTableSource::Parameter { parameter_index: 2 }
        );
        assert_eq!(
            specialize_visible_function_tables(ENTRY, "main", &linkage).unwrap(),
            ENTRY
        );
    }

    #[test]
    fn authored_intersection_table_setter_is_consumed_only_for_traced_destination() {
        let entry = r#"
define void @main(ptr addrspace(1) %destination, ptr addrspace(1) %source, i32 %index) {
entry:
  call void @air.set_buffer_intersection_function_table.p1i8(ptr addrspace(1) %destination, ptr addrspace(1) %source, i32 %index)
  ret void
}
declare void @air.set_buffer_intersection_function_table.p1i8(ptr addrspace(1), ptr addrspace(1), i32)
"#;
        let table = |parameter_index| IntersectionFunctionTable {
            source: IntersectionFunctionTableSource::Parameter { parameter_index },
            size: 1,
            entries: vec![],
        };
        let linkage = |parameter_index| LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![],
            intersection_tables: vec![table(parameter_index)],
        };

        let specialized =
            specialize_opaque_triangle_intersection_tables(entry, "main", &linkage(0)).unwrap();
        assert_eq!(
            specialized
                .lines()
                .filter(|line| line.contains("air.set_buffer_intersection_function_table"))
                .count(),
            1,
            "only the declaration remains after authored destination specialization"
        );

        let untraced =
            specialize_opaque_triangle_intersection_tables(entry, "main", &linkage(1)).unwrap();
        assert!(untraced.lines().any(|line| {
            line.contains("call void @air.set_buffer_intersection_function_table")
        }));
    }

    #[test]
    fn fully_opaque_triangle_table_specializes_callback_query() {
        let entry = r#"
define void @main(ptr addrspace(1) %output, ptr addrspace(1) %table, ptr addrspace(1) %as) {
entry:
  %hit = call { i32, float, i32, i32, ptr addrspace(1), <2 x float>, i1 } @air.intersect.intersection_function_buffer.triangle_data(<3 x float> zeroinitializer, <3 x float> zeroinitializer, float 0.0, float 1.0, ptr addrspace(1) %as, ptr addrspace(1) %table, i64 0, i64 1, ptr null, i64 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 -1, i32 -1, i32 0, i1 false, i1 false)
  ret void
}
"#;
        let linkage = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![],
            intersection_tables: vec![IntersectionFunctionTable {
                source: IntersectionFunctionTableSource::Parameter { parameter_index: 1 },
                size: 1,
                entries: vec![IntersectionFunctionEntry::OpaqueTriangle {
                    index: 0,
                    signature: vec![
                        IntersectionFunctionSignature::TriangleData,
                        IntersectionFunctionSignature::IntersectionFunctionBuffer,
                    ],
                }],
            }],
        };
        let specialized =
            specialize_opaque_triangle_intersection_tables(entry, "main", &linkage).unwrap();
        assert!(specialized.contains("@air.intersect.triangle_data("));
        assert!(!specialized.contains("@air.intersect.intersection_function_buffer"));
        let call = specialized
            .lines()
            .find(|line| line.contains("%hit = call"))
            .unwrap();
        assert_eq!(named_call(call).unwrap().3.len(), 18);
    }

    #[test]
    fn null_or_signature_mismatched_slots_do_not_erase_callbacks() {
        let entry = r#"
define void @main(ptr addrspace(1) %table, ptr addrspace(1) %as) {
entry:
  %hit = call { i32, float, i32, i32, ptr addrspace(1), <2 x float>, i1 } @air.intersect.intersection_function_buffer.triangle_data(<3 x float> zeroinitializer, <3 x float> zeroinitializer, float 0.0, float 1.0, ptr addrspace(1) %as, ptr addrspace(1) %table, i64 0, i64 1, ptr null, i64 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 -1, i32 -1, i32 0, i1 false, i1 false)
  ret void
}
"#;
        for entries in [
            vec![],
            vec![IntersectionFunctionEntry::OpaqueTriangle {
                index: 0,
                signature: vec![IntersectionFunctionSignature::IntersectionFunctionBuffer],
            }],
        ] {
            let linkage = LinkedFunctionLinkage {
                visible_references: vec![],
                visible_tables: vec![],
                intersection_tables: vec![IntersectionFunctionTable {
                    source: IntersectionFunctionTableSource::Parameter { parameter_index: 0 },
                    size: 1,
                    entries,
                }],
            };
            assert_eq!(
                specialize_opaque_triangle_intersection_tables(entry, "main", &linkage).unwrap(),
                entry
            );
        }
    }

    #[test]
    fn opaque_triangle_user_data_family_removes_the_fifth_callback_operand() {
        let entry = r#"
define void @main(ptr addrspace(1) %table, ptr addrspace(1) %as) {
entry:
  %hit = call { i32, float, i32, i32, ptr addrspace(1), <2 x float>, i1 } @air.intersect.intersection_function_buffer.triangle_data.user_data(<3 x float> zeroinitializer, <3 x float> zeroinitializer, float 0.0, float 1.0, ptr addrspace(1) %as, ptr addrspace(1) %table, i64 1, i64 8, ptr addrspace(1) null, ptr null, i64 0, i32 10, i32 11, i32 12, i32 13, i32 14, i32 15, i32 16, i32 17, i32 18, i1 false, i32 91, i32 92)
  ret void
}
"#;
        let linkage = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![],
            intersection_tables: vec![IntersectionFunctionTable {
                source: IntersectionFunctionTableSource::Parameter { parameter_index: 0 },
                size: 1,
                entries: vec![IntersectionFunctionEntry::OpaqueTriangle {
                    index: 0,
                    signature: vec![
                        IntersectionFunctionSignature::TriangleData,
                        IntersectionFunctionSignature::IntersectionFunctionBuffer,
                        IntersectionFunctionSignature::UserData,
                    ],
                }],
            }],
        };
        let specialized =
            specialize_opaque_triangle_intersection_tables(entry, "main", &linkage).unwrap();
        let call = specialized
            .lines()
            .find(|line| line.contains("%hit = call"))
            .unwrap();
        assert!(call.contains("@air.intersect.triangle_data("));
        assert_eq!(named_call(call).unwrap().3.len(), 18);
        assert!(call.contains("ptr null, i64 0, i32 10"), "{call}");
        assert!(!call.contains("i32 91"), "{call}");
        assert!(!call.contains("i32 92"), "{call}");
    }

    #[test]
    fn opaque_table_loaded_from_authored_argument_buffer_field_is_specialized() {
        let entry = r#"
%struct.Args = type { ptr addrspace(1), i64 }
define void @main(ptr addrspace(1) %args, ptr addrspace(1) %as) {
entry:
  %slot = getelementptr inbounds %struct.Args, ptr addrspace(1) %args, i64 0, i32 0
  %table = load ptr addrspace(1), ptr addrspace(1) %slot, align 8
  %hit = call { i32, float, i32, i32, ptr addrspace(1), <2 x float>, i1 } @air.intersect.intersection_function_buffer.triangle_data(<3 x float> zeroinitializer, <3 x float> zeroinitializer, float 0.0, float 1.0, ptr addrspace(1) %as, ptr addrspace(1) %table, i64 1, i64 8, ptr null, i64 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 -1, i32 -1, i32 0, i1 false, i1 false)
  ret void
}
"#;
        let linkage = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![],
            intersection_tables: vec![IntersectionFunctionTable {
                source: IntersectionFunctionTableSource::ArgumentBuffer {
                    buffer_parameter_index: 0,
                    field_ordinal: 0,
                    field_offset: 0,
                },
                size: 1,
                entries: vec![IntersectionFunctionEntry::OpaqueTriangle {
                    index: 0,
                    signature: vec![
                        IntersectionFunctionSignature::TriangleData,
                        IntersectionFunctionSignature::IntersectionFunctionBuffer,
                    ],
                }],
            }],
        };
        let specialized =
            specialize_opaque_triangle_intersection_tables(entry, "main", &linkage).unwrap();
        assert!(specialized.contains("@air.intersect.triangle_data("));
        assert!(!specialized.contains("@air.intersect.intersection_function_buffer"));
    }

    #[test]
    fn constant_slot_becomes_a_direct_linked_call() {
        let linked = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![LinkedFunctionTable {
                parameter_index: 1,
                size: 1,
                entries: vec![LinkedFunction {
                    index: 0,
                    symbol: "add_one".into(),
                    module_ll: "define i32 @add_one(i32 %x) #0 {\nentry:\n  %y = add i32 %x, 1, !range !0\n  ret i32 %y\n}\nattributes #0 = { nounwind }\n!0 = !{i32 0, i32 2}\n".into(),
                }],
            }],
            intersection_tables: vec![],
        };
        let specialized = specialize_visible_function_tables(ENTRY, "main", &linked).unwrap();
        assert!(specialized.contains("%value = call i32 @add_one(i32 41)"));
        assert!(specialized.contains("define i32 @add_one"));
        assert!(!specialized.contains("attributes #0 ="));
        assert!(!specialized.contains("!0 = !{i32 0, i32 2}"));
    }

    #[test]
    fn dynamic_slot_gets_an_authored_switch_dispatcher() {
        let entry = ENTRY
            .replace(
                "ptr addrspace(1) %table)",
                "ptr addrspace(1) %table, i32 %slot)",
            )
            .replace("i32 0)", "i32 %slot)");
        let linked = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![LinkedFunctionTable {
                parameter_index: 1,
                size: 1,
                entries: vec![LinkedFunction {
                    index: 0,
                    symbol: "add_one".into(),
                    module_ll: "define i32 @add_one(i32 %x) { ret i32 %x }".into(),
                }],
            }],
            intersection_tables: vec![],
        };
        let specialized = specialize_visible_function_tables(&entry, "main", &linked).unwrap();
        assert!(specialized
            .contains("call i32 @metal2vulkan.linked.table.p1.dispatch.0(i32 %slot, i32 41)"));
        assert!(specialized.contains("switch i32 %metal2vulkan_slot"));
        assert!(specialized.contains("call i32 @add_one(i32 %arg0)"));
    }

    #[test]
    fn dynamic_dispatcher_contains_only_type_compatible_table_entries() {
        let entry = ENTRY
            .replace(
                "ptr addrspace(1) %table)",
                "ptr addrspace(1) %table, i32 %slot)",
            )
            .replace("i32 0)", "i32 %slot)");
        let linked = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![LinkedFunctionTable {
                parameter_index: 1,
                size: 2,
                entries: vec![
                    LinkedFunction {
                        index: 0,
                        symbol: "integer_function".into(),
                        module_ll: "define i32 @integer_function(i32 %x) { ret i32 %x }".into(),
                    },
                    LinkedFunction {
                        index: 1,
                        symbol: "float_function".into(),
                        module_ll: "define float @float_function(float %x) { ret float %x }".into(),
                    },
                ],
            }],
            intersection_tables: vec![],
        };
        let specialized = specialize_visible_function_tables(&entry, "main", &linked).unwrap();
        assert!(specialized.contains("i32 0, label %case_0"));
        assert!(!specialized.contains("label %case_1"));
        assert!(!specialized.contains("define float @float_function"));
    }

    #[test]
    fn authored_table_size_and_nullness_are_not_placeholders() {
        let entry = ENTRY.replace(
            "%fp = call ptr",
            "%size = call i32 @air.get_size_visible_function_table(ptr addrspace(1) %table)\n  %is_null = call i1 @air.is_null_visible_function_table(ptr addrspace(1) %table)\n  %fp = call ptr",
        );
        let linked = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![LinkedFunctionTable {
                parameter_index: 1,
                size: 4,
                entries: vec![LinkedFunction {
                    index: 3,
                    symbol: "add_one".into(),
                    module_ll: "define i32 @add_one(i32 %x) { ret i32 %x }".into(),
                }],
            }],
            intersection_tables: vec![],
        };
        let entry = entry.replace("i32 0)", "i32 3)");
        let specialized = specialize_visible_function_tables(&entry, "main", &linked).unwrap();
        assert!(specialized.contains("%size = add i32 0, 4"));
        assert!(specialized.contains("%is_null = or i1 false, false"));
    }

    #[test]
    fn all_null_table_preserves_authored_capacity_and_null_slots() {
        let entry = r#"
define void @main(ptr addrspace(1) %table, i32 %slot) {
entry:
  %size = call i32 @air.get_size_visible_function_table(ptr addrspace(1) %table)
  %fp = call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) %table, i32 %slot)
  %is_null = icmp eq ptr %fp, null
  ret void
}
"#;
        let linked = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![LinkedFunctionTable {
                parameter_index: 0,
                size: 6,
                entries: vec![],
            }],
            intersection_tables: vec![],
        };
        let specialized = specialize_visible_function_tables(entry, "main", &linked).unwrap();
        assert!(specialized.contains("%size = add i32 0, 6"));
        assert!(specialized.contains("%is_null = xor i1 false, true"));
    }

    #[test]
    fn dynamic_lookup_nullness_is_authored_slot_membership() {
        let entry = ENTRY
            .replace(
                "ptr addrspace(1) %table)",
                "ptr addrspace(1) %table, i32 %slot)",
            )
            .replace("i32 0)", "i32 %slot)")
            .replace(
                "%cast = bitcast ptr %fp to ptr",
                "%is_null = icmp eq ptr %fp, null\n  %cast = bitcast ptr %fp to ptr",
            );
        let linked = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![LinkedFunctionTable {
                parameter_index: 1,
                size: 8,
                entries: vec![
                    LinkedFunction {
                        index: 2,
                        symbol: "add_one".into(),
                        module_ll: "define i32 @add_one(i32 %x) { ret i32 %x }".into(),
                    },
                    LinkedFunction {
                        index: 7,
                        symbol: "add_two".into(),
                        module_ll: "define i32 @add_two(i32 %x) { ret i32 %x }".into(),
                    },
                ],
            }],
            intersection_tables: vec![],
        };
        let specialized = specialize_visible_function_tables(&entry, "main", &linked).unwrap();
        assert!(specialized.contains("icmp eq i32 %slot, 2"));
        assert!(specialized.contains("icmp eq i32 %slot, 7"));
        assert!(specialized.contains("%is_null = xor i1 %metal2vulkan.table.present."));
        assert!(!specialized.contains("%is_null = icmp eq ptr %fp, null"));
    }

    #[test]
    fn visible_function_pointer_opaque_sentinel_probe_is_folded() {
        let entry = ENTRY
            .replace(
                "ptr addrspace(1) %table)",
                "ptr addrspace(1) %table, i32 %slot)",
            )
            .replace("i32 0)", "i32 %slot)")
            .replace(
                "%cast = bitcast ptr %fp to ptr",
                "%wide = ptrtoint ptr %fp to i64\n  %low = trunc i64 %wide to i32\n  %is_opaque = icmp eq i32 %low, 1\n  %cast = bitcast ptr %fp to ptr",
            );
        let linked = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![LinkedFunctionTable {
                parameter_index: 1,
                size: 4,
                entries: vec![LinkedFunction {
                    index: 3,
                    symbol: "add_one".into(),
                    module_ll: "define i32 @add_one(i32 %x) { ret i32 %x }".into(),
                }],
            }],
            intersection_tables: vec![],
        };
        let specialized = specialize_visible_function_tables(&entry, "main", &linked).unwrap();
        assert!(specialized.contains("%is_opaque = or i1 false, false"));
        assert!(!specialized.contains("%is_opaque = icmp eq i32 %low, 1"));
        assert!(specialized.contains("@metal2vulkan.linked.table.p1.dispatch.0"));
    }

    #[test]
    fn dynamic_slot_is_threaded_through_an_internal_helper_parameter() {
        let entry = r#"
define void @main(ptr addrspace(1) %output, ptr addrspace(1) %table, i32 %slot) {
entry:
  %fp = call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) %table, i32 %slot)
  %typed = bitcast ptr %fp to ptr
  %value = call i32 @invoke(ptr %typed, i32 41)
  store i32 %value, ptr addrspace(1) %output, align 4
  ret void
}

define internal i32 @invoke(ptr %callback, i32 %value) {
entry:
  %result = call i32 %callback(i32 %value)
  ret i32 %result
}
"#;
        let linked = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![LinkedFunctionTable {
                parameter_index: 1,
                size: 4,
                entries: vec![LinkedFunction {
                    index: 3,
                    symbol: "add_one".into(),
                    module_ll: "define i32 @add_one(i32 %x) { ret i32 %x }".into(),
                }],
            }],
            intersection_tables: vec![],
        };
        let traced = trace_visible_function_table_parameters(entry, "main", &[1]).unwrap();
        assert_eq!(
            traced["@main"],
            crate::fxhash::set_from(["%table".to_string()])
        );
        let specialized = specialize_visible_function_tables(entry, "main", &linked).unwrap();
        assert!(specialized.contains("call i32 @invoke(ptr %typed, i32 41, i32 %slot)"));
        assert!(specialized.contains(
            "define internal i32 @invoke(ptr %callback, i32 %value, i32 %metal2vulkan.table.param0.slot)"
        ));
        assert!(specialized.contains(
            "@metal2vulkan.linked.table.p1.dispatch.0(i32 %metal2vulkan.table.param0.slot, i32 %value)"
        ));
        assert!(!specialized.contains("call i32 %callback("));
    }

    #[test]
    fn table_parameter_trace_uses_the_specializers_internal_call_flow() {
        let entry = r#"
define void @main(ptr addrspace(1) %table) {
entry:
  %value = call i32 @invoke(ptr addrspace(1) %table)
  ret void
}
define internal i32 @invoke(ptr addrspace(1) %functions) {
entry:
  %fp = call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) %functions, i32 0)
  %value = call i32 %fp()
  ret i32 %value
}
"#;
        let traced = trace_visible_function_table_parameters(entry, "main", &[0]).unwrap();
        assert_eq!(
            traced["@main"],
            crate::fxhash::set_from(["%table".to_string()])
        );
        assert_eq!(
            traced["@invoke"],
            crate::fxhash::set_from(["%functions".to_string()])
        );
    }

    #[test]
    fn linked_translation_emits_the_direct_function_and_no_table_descriptor() {
        let entry = format!(
            r#"{ENTRY}
declare ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1), i32)
!air.kernel = !{{!0}}
!0 = !{{ptr @main, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.arg_type_name", !"uint"}}
!4 = !{{i32 1, !"air.visible_function_table", !"air.location_index", i32 1, i32 1, !"air.read", !"air.arg_type_name", !"visible_function_table"}}
"#
        );
        let linked = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![LinkedFunctionTable {
                parameter_index: 1,
                size: 1,
                entries: vec![LinkedFunction {
                    index: 0,
                    symbol: "add_one".into(),
                    module_ll: "define i32 @add_one(i32 %x) {\nentry:\n  %y = add i32 %x, 1\n  ret i32 %y\n}\n".into(),
                }],
            }],
            intersection_tables: vec![],
        };
        struct Scratch(std::path::PathBuf);
        impl Drop for Scratch {
            fn drop(&mut self) {
                let _ = std::fs::remove_dir_all(&self.0);
            }
        }
        let scratch = Scratch(std::env::temp_dir().join(format!(
            "metal2vulkan-linked-function-{}",
            std::process::id()
        )));
        let _ = std::fs::remove_dir_all(&scratch.0);
        std::fs::create_dir(&scratch.0).unwrap();
        let spv = crate::translate_sanitized_native_linked_with_options(
            &entry,
            crate::passes::Stage::Kernel,
            &scratch.0,
            crate::passes::TransformOptions::default(),
            &linked,
        )
        .unwrap();
        let asm = crate::disassemble(&spv).unwrap();
        assert!(asm.contains("OpIAdd"), "{asm}");
        assert!(!asm.contains("visible_function_table"), "{asm}");
        assert!(!asm.contains("Binding 1"), "{asm}");
    }

    #[test]
    fn direct_reference_linked_translation_emits_the_authored_definition() {
        let entry = r#"
define void @main(ptr addrspace(1) %output) {
entry:
  %value = call i32 @add_one.MTL_VISIBLE_FN_REF(i32 41)
  store i32 %value, ptr addrspace(1) %output, align 4
  ret void
}
declare i32 @add_one.MTL_VISIBLE_FN_REF(i32) section "air.externally_defined"
!air.kernel = !{!0}
!air.visible_function_references = !{!4}
!0 = !{ptr @main, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.arg_type_name", !"uint"}
!4 = !{!"air.visible_function_reference", ptr @add_one.MTL_VISIBLE_FN_REF, !"add_one"}
"#;
        let linked = LinkedFunctionLinkage {
            visible_references: vec![LinkedFunctionReference {
                symbol: "add_one".into(),
                module_ll:
                    "define i32 @add_one(i32 %x) {\nentry:\n  %y = add i32 %x, 1\n  ret i32 %y\n}\n"
                        .into(),
            }],
            visible_tables: vec![],
            intersection_tables: vec![],
        };
        struct Scratch(std::path::PathBuf);
        impl Drop for Scratch {
            fn drop(&mut self) {
                let _ = std::fs::remove_dir_all(&self.0);
            }
        }
        let scratch = Scratch(std::env::temp_dir().join(format!(
            "metal2vulkan-direct-linked-function-{}",
            std::process::id()
        )));
        let _ = std::fs::remove_dir_all(&scratch.0);
        std::fs::create_dir(&scratch.0).unwrap();
        let spv = crate::translate_sanitized_native_linked_with_options(
            entry,
            crate::passes::Stage::Kernel,
            &scratch.0,
            crate::passes::TransformOptions::default(),
            &linked,
        )
        .unwrap();
        let asm = crate::disassemble(&spv).unwrap();
        assert!(asm.contains("OpIAdd"), "{asm}");
    }

    #[test]
    fn dynamic_linked_translation_emits_authored_slot_dispatch() {
        let entry = r#"
define void @main(ptr addrspace(1) %output, ptr addrspace(1) %table, ptr addrspace(2) %slot_buffer) {
entry:
  %slot = load i32, ptr addrspace(2) %slot_buffer, align 4
  %fp = call ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1) %table, i32 %slot)
  %value = call i32 %fp(i32 40)
  store i32 %value, ptr addrspace(1) %output, align 4
  ret void
}
declare ptr @air.get_function_pointer_visible_function_table(ptr addrspace(1), i32)
!air.kernel = !{!0}
!0 = !{ptr @main, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.arg_type_name", !"uint"}
!4 = !{i32 1, !"air.visible_function_table", !"air.location_index", i32 1, i32 1, !"air.read", !"air.arg_type_name", !"visible_function_table"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_name", !"uint"}
"#;
        let linked = LinkedFunctionLinkage {
            visible_references: vec![],
            visible_tables: vec![LinkedFunctionTable {
                parameter_index: 1,
                size: 2,
                entries: vec![
                    LinkedFunction {
                        index: 0,
                        symbol: "add_one".into(),
                        module_ll: "define i32 @add_one(i32 %x) {\nentry:\n  %y = add i32 %x, 1\n  ret i32 %y\n}\n".into(),
                    },
                    LinkedFunction {
                        index: 1,
                        symbol: "add_two".into(),
                        module_ll: "define i32 @add_two(i32 %x) {\nentry:\n  %y = add i32 %x, 2\n  ret i32 %y\n}\n".into(),
                    },
                ],
            }],
            intersection_tables: vec![],
        };
        struct Scratch(std::path::PathBuf);
        impl Drop for Scratch {
            fn drop(&mut self) {
                let _ = std::fs::remove_dir_all(&self.0);
            }
        }
        let scratch = Scratch(std::env::temp_dir().join(format!(
            "metal2vulkan-linked-function-dynamic-{}",
            std::process::id()
        )));
        let _ = std::fs::remove_dir_all(&scratch.0);
        std::fs::create_dir(&scratch.0).unwrap();
        let spv = crate::translate_sanitized_native_linked_with_options(
            entry,
            crate::passes::Stage::Kernel,
            &scratch.0,
            crate::passes::TransformOptions::default(),
            &linked,
        )
        .unwrap();
        let asm = crate::disassemble(&spv).unwrap();
        assert!(asm.contains("OpSwitch"), "{asm}");
        assert!(!asm.contains("Binding 1"), "{asm}");
    }
}

pub(crate) fn has_runtime_lookup(ll: &str) -> bool {
    ll.contains(RUNTIME_LOOKUP) && ll.lines().any(|line| {
        let code = crate::native::strip_comment(line);
        code.contains("call ") && code.contains(RUNTIME_LOOKUP)
    })
}

pub(crate) fn has_visible_table_read(ll: &str) -> bool {
    ll.contains("_visible_function_table(") && ll.lines().any(|line| {
        let code = crate::native::strip_comment(line);
        code.contains("call ") && VISIBLE_READS.iter().any(|name| code.contains(name))
    })
}

// A table's buffer holds its slot count and then one function ID per slot. A null table has size 0: loading the
// count there would fault the GPU.
const RUNTIME_SIZE_HELPER: &str = "define internal i32 @m2v.vft.size(ptr addrspace(1) %t) {
entry:
  %null = icmp eq ptr addrspace(1) %t, null
  br i1 %null, label %done, label %read
read:
  %n = load i64, ptr addrspace(1) %t, align 8
  %low = trunc i64 %n to i32
  br label %done
done:
  %size = phi i32 [ 0, %entry ], [ %low, %read ]
  ret i32 %size
}
";

pub fn rewrite_runtime_table_lookups(entry_ll: &str) -> Result<String, String> {
    if !entry_ll.contains("visible_function_table") {
        return Ok(entry_ll.to_string());
    }
    let mut output = String::with_capacity(entry_ll.len() + 256);
    let mut sized = false;
    let mut current = None;
    let mut counter = 0usize;
    for line in entry_ll.lines() {
        let trimmed = line.trim_start();
        if let Some(global) = definition_global(trimmed) {
            current = Some(global);
        } else if trimmed == "}" {
            current = None;
        }
        if trimmed.starts_with('!') && trimmed.contains("!\"air.visible_function_table\"") {
            // the type name of an array member is `array<visible_function_table, N>`
            const NAME: &str = "!\"air.arg_type_name\", !\"";
            let (head, name) = line.split_once(NAME)
                .ok_or_else(|| format!("runtime table metadata has an unexpected shape: {line}"))?;
            let tail = &name[name.find('"').unwrap_or(name.len())..];
            let head = head.replacen("!\"air.visible_function_table\"", "!\"air.buffer\"", 1);
            let node = format!(
                "{head}!\"air.address_space\", i32 1, !\"air.arg_type_size\", i32 8, !\"air.arg_type_align_size\", i32 8, {NAME}ulong{tail}"
            );
            output.push_str(&node);
            output.push('\n');
            continue;
        }
        let code = crate::native::strip_comment(trimmed);
        if current.is_none() || !(code.contains("call ") && VISIBLE_READS.iter().any(|r| code.contains(r))) {
            output.push_str(line);
            output.push('\n');
            continue;
        }
        let (result, instruction) = code.split_once(" = ")
            .ok_or_else(|| format!("runtime table call has no result: {trimmed}"))?;
        let arguments = call_arguments(instruction)?;
        let table = arguments.first().copied().unwrap_or_default();
        let address = value_operand(table);
        if !table.starts_with("ptr addrspace(1) ")
            || !(address.starts_with(['%', '@']) || address == "null")
        {
            return Err(format!("unsupported runtime table address: {table}"));
        }
        let indent = &line[..line.len() - trimmed.len()];
        if !instruction.contains(RUNTIME_LOOKUP) {
            if arguments.len() != 1 {
                return Err(format!("malformed runtime table query: {trimmed}"));
            }
            sized = true;
            let size = if instruction.contains(RUNTIME_NULL) {
                let size = format!("%m2v.vft.n{counter}");
                counter += 1;
                size
            } else {
                result.to_string()
            };
            output.push_str(&format!("{indent}{size} = call i32 @m2v.vft.size(ptr addrspace(1) {address})\n"));
            // a directly bound table that was never set is the driver's empty buffer, not a null address
            if instruction.contains(RUNTIME_NULL) {
                output.push_str(&format!("{indent}{result} = icmp eq i32 {size}, 0\n"));
            }
            continue;
        }
        if arguments.len() != 2 || !arguments[1].starts_with("i32 ") || address == "null" {
            return Err(format!("unsupported runtime table lookup: {trimmed}"));
        }
        let slot = value_operand(arguments[1]);
        if !slot.starts_with('%') && slot.parse::<i32>().is_err() && slot.parse::<u32>().is_err() {
            return Err(format!("unsupported runtime table slot: {}", arguments[1]));
        }
        let k = counter;
        counter += 1;
        output.push_str(&format!(
            "{indent}%m2v.vft.h{k} = getelementptr inbounds i64, ptr addrspace(1) {address}, i64 1\n\
             {indent}%m2v.vft.p{k} = getelementptr inbounds i64, ptr addrspace(1) %m2v.vft.h{k}, i32 {slot}\n\
             {indent}%m2v.vft.id{k} = load i64, ptr addrspace(1) %m2v.vft.p{k}, align 8\n\
             {indent}%m2v.vft.s{k} = trunc i64 %m2v.vft.id{k} to i32\n\
             {indent}{result} = call ptr {RUNTIME_LOOKUP}ptr addrspace(1) {address}, i32 %m2v.vft.s{k})\n"
        ));
    }
    if sized && !module_defines(entry_ll, "m2v.vft.size") {
        output.push_str(RUNTIME_SIZE_HELPER);
    }
    Ok(output)
}

pub(crate) fn reject_runtime_recursion(ll: &str, entry_name: &str) -> Result<(), String> {
    let entry = llvm_global(entry_name)?;
    let mut calls = HashMap::default();
    for (name, _, body) in module_globals(ll) {
        if body.trim_start().starts_with("define ") {
            let targets = body.lines()
                .filter_map(|line| named_call(crate::native::strip_comment(line)).map(|call| call.0))
                .collect::<Vec<_>>();
            calls.insert(name, targets);
        }
    }
    let mut pending = vec![(entry.as_str(), false)];
    let mut active = HashSet::default();
    let mut done = HashSet::default();
    while let Some((name, leaving)) = pending.pop() {
        if leaving {
            active.remove(name);
            done.insert(name);
        } else if !done.contains(name) {
            if !active.insert(name) {
                return Err(format!("recursion through a visible function table is not supported ({name})"));
            }
            pending.push((name, true));
            if let Some(targets) = calls.get(name) {
                pending.extend(targets.iter().map(|&target| (target, false)));
            }
        }
    }
    Ok(())
}

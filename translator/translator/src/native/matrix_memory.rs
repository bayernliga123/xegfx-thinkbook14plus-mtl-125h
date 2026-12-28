//! `air.simdgroup_matrix_8x8_load` and `_store` written as loads and stores of single elements.
//!
//! The lowering of the two calls needs a pointer to the element type. A pointer that was cast from memory of another
//! type has none; an ordinary load or store finds its way to such memory. Which elements a thread holds is known only
//! to the lowering of the calls (passes/air_calls/matrix.rs), so it gives the row and the column of each.

use super::air_text::call_arguments;
use super::ir::{LlType, LlValue, TypedValue};
use super::lex::{instruction_without_attachments, split_top_level};
use super::parse::parse_call;
use super::render::render_type;
use std::collections::BTreeSet;

const CALL: &str = "@air.simdgroup_matrix_8x8_";

/// A number that is known or has a name.
#[derive(Clone)]
enum Index {
    Known(i64),
    Name(String),
}

impl Index {
    fn text(&self) -> String {
        match self {
            Index::Known(n) => n.to_string(),
            Index::Name(name) => name.clone(),
        }
    }
}

struct Writer {
    out: Vec<String>,
    next: usize,
}

impl Writer {
    fn def(&mut self, rhs: String) -> String {
        self.next += 1;
        let name = format!("%nvmtl.matrix.{}", self.next);
        self.out.push(format!("  {name} = {rhs}"));
        name
    }

    fn lane(&mut self, vector: &TypedValue, lane: usize) -> Option<Index> {
        let number = |value: &TypedValue| match value.value {
            LlValue::Int(n) => i64::try_from(n).ok(),
            LlValue::SignedInt(n) => Some(n),
            LlValue::Zero => Some(0),
            _ => None,
        };
        if vector.ty != LlType::Vector(Box::new(LlType::Int(64)), 2) {
            return None;
        }
        Some(match &vector.value {
            LlValue::Zero => Index::Known(0),
            LlValue::Splat(value) if number(value).is_some() => Index::Known(number(value)?),
            LlValue::Vector(lanes) if number(lanes.get(lane)?).is_some() => Index::Known(number(&lanes[lane])?),
            LlValue::Vector(lanes) => match &lanes[lane].value {
                LlValue::Local(name) => Index::Name(name.clone()),
                _ => return None,
            },
            LlValue::Local(name) => Index::Name(self.def(format!("extractelement <2 x i64> {name}, i64 {lane}"))),
            _ => return None,
        })
    }

    fn add(&mut self, a: Index, b: Index) -> Index {
        match (&a, &b) {
            (Index::Known(0), _) => b,
            (_, Index::Known(0)) => a,
            _ => Index::Name(self.def(format!("add i64 {}, {}", a.text(), b.text()))),
        }
    }

    fn times(&mut self, a: Index, b: Index) -> Index {
        match (&a, &b) {
            (_, Index::Known(0)) => b,
            (_, Index::Known(1)) => a,
            _ => Index::Name(self.def(format!("mul i64 {}, {}", a.text(), b.text()))),
        }
    }

    fn choose(&mut self, condition: &LlValue, a: Index, b: Index) -> Option<Index> {
        Some(match condition {
            LlValue::Bool(true) | LlValue::Int(1) => a,
            LlValue::Bool(false) | LlValue::Zero | LlValue::Int(0) => b,
            LlValue::Local(name) => Index::Name(self.def(format!("select i1 {name}, i64 {}, i64 {}", a.text(), b.text()))),
            _ => return None,
        })
    }
}

/// The step and the origin along the rows and along the columns of the matrix.
fn axes(w: &mut Writer, trailing: &[TypedValue]) -> Option<[(Index, Index); 2]> {
    if let [size, strides, origin] = trailing {
        if matches!(size.ty, LlType::Vector(..)) {
            return Some([(w.lane(strides, 1)?, w.lane(origin, 1)?), (w.lane(strides, 0)?, w.lane(origin, 0)?)]);
        }
    }
    // elements per row, origin (column, row), transpose
    let [per_row, origin, transpose] = trailing else { return None };
    let per_row = match &per_row.value {
        LlValue::Int(n) => Index::Known(i64::try_from(*n).ok()?),
        LlValue::Local(name) if per_row.ty == LlType::Int(64) => Index::Name(name.clone()),
        _ => return None,
    };
    let down = (per_row, w.lane(origin, 1)?);
    let across = (Index::Known(1), w.lane(origin, 0)?);
    let mut either = |a: &(Index, Index), b: &(Index, Index)| {
        Some((w.choose(&transpose.value, a.0.clone(), b.0.clone())?, w.choose(&transpose.value, a.1.clone(), b.1.clone())?))
    };
    Some([either(&across, &down)?, either(&down, &across)?])
}

fn rewrite(w: &mut Writer, declares: &mut BTreeSet<String>, line: &str) -> Option<()> {
    let text = instruction_without_attachments(line).trim();
    let (result, rhs) = text.split_once(" = ").map_or((None, text), |(result, rhs)| (Some(result.trim()), rhs));
    let call = parse_call(rhs).ok()?;
    let load = call.callee.contains("_8x8_load.");
    let (matrix, rest) = if load { (None, &call.args[..]) } else { (call.args.first(), call.args.get(1..)?) };
    let LlType::Vector(elem, 64) = matrix.map_or(&call.ret, |m| &m.ty) else { return None };
    let elem = render_type(elem)?;
    let align = match elem.as_str() {
        "half" | "bfloat" => 2,
        "float" => 4,
        _ => return None,
    };
    let (LlType::Ptr(_), pointer) = (&rest.first()?.ty, split_top_level(call_arguments(rhs)?, ',')) else { return None };
    let pointer = pointer.get(usize::from(!load))?.trim();
    let name = match pointer.find("getelementptr") {
        Some(at) => &pointer[at..],
        None => pointer.rsplit(' ').next()?,
    };
    let pointer = format!("{} {name}", render_type(&rest[0].ty)?);
    let [rows, columns] = axes(w, &rest[1..])?;
    let suffix = match elem.as_str() { "half" => "v64f16", "bfloat" => "v64bf16", _ => "v64f32" };
    let matrix = matrix.map(|m| match &m.value {
        LlValue::Local(name) => Some(format!("<64 x {elem}> {name}")),
        LlValue::Zero => Some(format!("<64 x {elem}> zeroinitializer")),
        _ => None,
    });
    let matrix = match matrix { Some(None) => return None, Some(m) => m, None => None };
    // A half matrix is also loaded in the order of the product, see lower_simdgroup_matrix_8x8_cells.
    let cells = if load && elem == "half" { 6 } else { 2 };
    let mut values = Vec::new();
    for cell in 0..cells {
        let mut index = Index::Known(0);
        for (axis, (step, origin)) in [&rows, &columns].into_iter().enumerate() {
            let at = w.def(match &matrix {
                None => format!("call i32 {CALL}load_cell(i32 {cell}, i32 {axis})"),
                Some(m) => format!("call i32 {CALL}store_cell.{suffix}({m}, i32 {cell}, i32 {axis})"),
            });
            let at = Index::Name(w.def(format!("zext i32 {at} to i64")));
            let at = w.add(at, origin.clone());
            let at = w.times(at, step.clone());
            index = w.add(index, at);
        }
        let p = w.def(format!("getelementptr inbounds {elem}, {pointer}, i64 {}", index.text()));
        let space = render_type(&rest[0].ty)?;
        match &matrix {
            None => values.push(format!("{elem} {}", w.def(format!("load {elem}, {space} {p}, align {align}")))),
            Some(m) => {
                let value = w.def(format!("call {elem} {CALL}store_value.{suffix}({m}, i32 {cell})"));
                w.out.push(format!("  store {elem} {value}, {space} {p}, align {align}"));
            }
        }
    }
    if load {
        w.out.push(format!("  {} = call <64 x {elem}> {CALL}cells.{suffix}({})", result?, values.join(", ")));
        declares.insert(format!("declare i32 {CALL}load_cell(i32, i32)"));
        declares.insert(format!("declare <64 x {elem}> {CALL}cells.{suffix}({})", vec![elem.as_str(); cells].join(", ")));
    } else {
        declares.insert(format!("declare i32 {CALL}store_cell.{suffix}(<64 x {elem}>, i32, i32)"));
        declares.insert(format!("declare {elem} {CALL}store_value.{suffix}(<64 x {elem}>, i32)"));
    }
    Some(())
}

/// The module with its matrix loads and stores by element. `None` when it has none, or one of an unknown form.
pub(crate) fn matrix_memory_by_element(ll: &str) -> Option<String> {
    let calls = |line: &str| {
        [("load.", true), ("store.", false)].iter().any(|(name, value)| {
            line.contains(&format!("{CALL}{name}")) && line.contains(" = ") == *value
        }) && !line.starts_with("declare")
    };
    if !ll.contains(CALL) {
        return None;
    }
    let mut w = Writer { out: Vec::new(), next: 0 };
    let mut declares = BTreeSet::new();
    for line in ll.lines() {
        if calls(line) {
            rewrite(&mut w, &mut declares, line)?;
        } else {
            w.out.push(line.to_string());
        }
    }
    if declares.is_empty() {
        return None;
    }
    w.out.extend(declares);
    Some(w.out.join("\n") + "\n")
}

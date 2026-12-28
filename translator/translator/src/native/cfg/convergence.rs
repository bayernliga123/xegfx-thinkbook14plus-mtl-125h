//! Threads of a SIMD group act together in a barrier or a SIMD-group function, so a plan may neither copy
//! such a call nor run it in another turn of a loop than the source does.
use super::{loopforest, BodyBlock, LoopMergeInfo};
use crate::fxhash::{HashMap, HashSet};
use crate::native::ir::{LlModule, LlType, LlValue};
use crate::native::parse::LlCall;
use crate::native::tir::TirInst;
use std::cell::RefCell;
use std::rc::Rc;

/// What makes a call convergent in one module: its functions that lead to a convergent call, and its stage.
#[derive(Default)]
pub(in crate::native) struct ConvergentCalls {
    functions: HashSet<String>,
    fragment: bool,
}

thread_local! {
    static CALLS: RefCell<Rc<ConvergentCalls>> = RefCell::default();
}

/// Held while the functions of the module are planned.
pub(in crate::native) struct ConvergenceScope;

impl ConvergenceScope {
    pub(in crate::native) fn enter(calls: &Rc<ConvergentCalls>) -> Self {
        CALLS.with(|current| *current.borrow_mut() = Rc::clone(calls));
        Self
    }
}

impl Drop for ConvergenceScope {
    fn drop(&mut self) {
        CALLS.with(|current| *current.borrow_mut() = Rc::default());
    }
}

impl ConvergentCalls {
    pub(in crate::native) fn of(module: &LlModule) -> Self {
        let mut calls = Self {
            functions: HashSet::default(),
            fragment: module.fragment,
        };
        loop {
            let before = calls.functions.len();
            for function in &module.functions {
                if !calls.functions.contains(&function.name)
                    && function
                        .carrier_insts()
                        .any(|inst| calls.convergent_callee(inst).is_some())
                {
                    calls.functions.insert(function.name.clone());
                }
            }
            if calls.functions.len() == before {
                return calls;
            }
        }
    }

    fn convergent_callee<'a>(&self, inst: &'a TirInst) -> Option<&'a str> {
        let call = inst.call().as_deref()?;
        let callee = call.callee.as_str();
        let convergent = match callee.strip_prefix("air.") {
            Some(name) => {
                name == "wg.barrier"
                    || name == "simdgroup.barrier"
                    || name.starts_with("simd_")
                    || name.starts_with("quad_")
                    || self.fragment && reads_the_quad(name, call)
            }
            None => self.functions.contains(callee),
        };
        convergent.then_some(callee)
    }
}

/// Derivatives, and samples that take their level from the neighbours' coordinates.
fn reads_the_quad(name: &str, call: &LlCall) -> bool {
    let name = name.strip_prefix("fast_").unwrap_or(name);
    if ["dfdx", "dfdy", "fwidth", "calculate_clamped_lod", "calculate_unclamped_lod"]
        .iter()
        .any(|prefix| name.starts_with(prefix))
    {
        return true;
    }
    // The flag before the level says whether the level is explicit; the level is the first scalar after the coordinate.
    name.starts_with("sample_")
        && !name.contains("_grad")
        && call
            .args
            .iter()
            .skip(3)
            .position(|arg| matches!(arg.ty, LlType::Float | LlType::Half))
            .and_then(|level| call.args.get(level + 2))
            .is_some_and(|flag| {
                matches!(flag.ty, LlType::Bool | LlType::Int(1))
                    && !matches!(flag.value, LlValue::Bool(true) | LlValue::Int(1))
            })
}

fn convergent_blocks(blocks: &[BodyBlock]) -> Vec<(usize, Vec<&str>)> {
    let calls = CALLS.with(|calls| Rc::clone(&calls.borrow()));
    blocks
        .iter()
        .enumerate()
        .filter_map(|(index, block)| {
            let callees = block
                .typed
                .as_ref()?
                .insts
                .iter()
                .filter_map(|inst| calls.convergent_callee(inst))
                .collect::<Vec<_>>();
            (!callees.is_empty()).then_some((index, callees))
        })
        .collect()
}

/// The loop depth of every convergent call, sorted. A loop with a merge block holds everything its header reaches
/// before that block: a thread there waits for the others, which is not the case for the natural loop.
fn call_depths(
    blocks: &[BodyBlock],
    calls: Vec<(usize, Vec<&str>)>,
    loop_merges: &HashMap<String, LoopMergeInfo>,
) -> Vec<(String, usize)> {
    let index = blocks
        .iter()
        .enumerate()
        .map(|(index, block)| (block.name.as_str(), index))
        .collect::<HashMap<_, _>>();
    let mut depth = vec![0usize; blocks.len()];
    for natural in loopforest::analyze(blocks).loops {
        let Some(info) = loop_merges.get(&natural.header) else {
            for name in &natural.body {
                depth[index[name.as_str()]] += 1;
            }
            continue;
        };
        let mut seen = HashSet::default();
        let mut stack = vec![natural.header.clone()];
        while let Some(name) = stack.pop() {
            let Some(&at) = index.get(name.as_str()) else {
                continue;
            };
            if name == info.merge || !seen.insert(at) {
                continue;
            }
            depth[at] += 1;
            stack.extend(super::blocks::block_successors(&blocks[at]));
        }
    }
    let mut out = calls
        .into_iter()
        .flat_map(|(at, callees)| {
            let depth = depth[at];
            callees.into_iter().map(move |callee| (callee.to_string(), depth))
        })
        .collect::<Vec<_>>();
    out.sort_unstable();
    out
}

pub(in crate::native) fn has_convergent_call(blocks: &[BodyBlock]) -> bool {
    !convergent_blocks(blocks).is_empty()
}

pub(in crate::native) fn keeps_convergence(
    source: &[BodyBlock],
    plan: &[BodyBlock],
    loop_merges: &HashMap<String, LoopMergeInfo>,
) -> bool {
    let calls = convergent_blocks(source);
    calls.is_empty()
        || call_depths(source, calls, &HashMap::default())
            == call_depths(plan, convergent_blocks(plan), loop_merges)
}

#[cfg(test)]
mod tests {
    use super::super::renest_whole_cfg_dispatch;
    use super::*;

    fn convergent(stage: &str, call: &str) -> bool {
        let module = LlModule::parse(&format!(
            "define void @f(ptr addrspace(1) %t, ptr addrspace(2) %s, <2 x float> %c, float %l) {{\nentry:\n  {call}\n  ret void\n}}\n\
             !air.{stage} = !{{!0}}\n!0 = !{{ptr @f, !1, !1}}\n!1 = !{{}}\n"
        ))
        .expect("parse");
        !ConvergentCalls::of(&module).functions.is_empty()
    }

    #[test]
    fn a_sample_is_convergent_when_a_fragment_function_leaves_the_level_open() {
        let sample = |explicit: &str| {
            format!("%v = call {{ <4 x float>, i8 }} @air.sample_texture_2d.v4f32(ptr addrspace(1) %t, ptr addrspace(2) %s, <2 x float> %c, i1 true, <2 x i32> zeroinitializer, i1 {explicit}, float %l, float 0.000000e+00, i32 0)")
        };
        assert!(convergent("fragment", &sample("false")));
        assert!(!convergent("fragment", &sample("true")));
        assert!(!convergent("vertex", &sample("false")));
        let slope = "%v = call fast <2 x float> @air.dfdx.v2f32(<2 x float> %c)";
        assert!(convergent("fragment", slope));
        let sum = "%v = call i32 @air.simd_sum.u.i32(i32 1)";
        assert!(convergent("kernel", sum));
        assert!(!convergent("kernel", "%v = call float @air.fract.f32(float %l)"));
    }

    #[test]
    fn a_plan_may_neither_copy_a_convergent_call_nor_put_it_into_a_loop() {
        let block = |name: &str, lines: &[&str]| {
            let lines = lines.iter().map(|line| line.to_string()).collect::<Vec<_>>();
            BodyBlock {
                name: name.to_string(),
                role: super::super::BlockRole::Normal,
                typed: crate::native::tir::lower_block_carrier(name, &lines, &HashMap::default())
                    .map(Into::into),
            }
        };
        let sum = "%v = call i32 @air.simd_sum.u.i32(i32 1)";
        let source = [
            block("%entry", &["br i1 %c, label %a, label %b"]),
            block("%a", &["br label %b"]),
            block("%b", &[sum, "ret void"]),
        ];
        let copied = [
            block("%entry", &["br i1 %c, label %a, label %b"]),
            block("%a", &[sum, "ret void"]),
            block("%b", &[sum, "ret void"]),
        ];
        let turned = [
            block("%entry", &["br label %b"]),
            block("%b", &[sum, "br i1 %c, label %b, label %a"]),
            block("%a", &["ret void"]),
        ];
        let merges = HashMap::default();
        assert!(keeps_convergence(&source, &source, &merges));
        assert!(!keeps_convergence(&source, &copied, &merges));
        assert!(!keeps_convergence(&source, &turned, &merges));
        assert!(renest_whole_cfg_dispatch(&source).is_err());
    }
}

//! A GEP that steps a pointer to a struct member by elements leaves the member. Typed access chains cannot say
//! that (adding the step to the member index names a different address), so such a buffer is read by byte offset.

use super::*;
use crate::native::tir::{TirFunction, TirOpcode};

impl Emitter {
    pub(super) fn member_pointers(&self, tir: &TirFunction) -> HashMap<String, Vec<(Vec<LlType>, usize)>> {
        let mut members: HashMap<String, Vec<(Vec<LlType>, usize)>> = HashMap::default();
        loop {
            let mut changed = false;
            for inst in tir.blocks.iter().flat_map(|block| &block.insts) {
                let Some(result) = &inst.result else { continue };
                let mut found = Vec::new();
                match inst.opcode {
                    TirOpcode::GetElementPtr => {
                        let Some(gep) = inst.gep().as_deref() else { continue };
                        if let Some(member) = self.gep_member(gep) {
                            found.push(member);
                        } else if let LlValue::Local(base) = &gep.base.value {
                            // a step that stays on a neighbouring member names that member
                            if let (Some(step), [_]) = (const_index(gep.indices.first()), gep.indices.as_slice()) {
                                for (fields, at) in members.get(base).into_iter().flatten() {
                                    if at + (step as usize) < fields.len() {
                                        found.push((fields.clone(), at + step as usize));
                                    }
                                }
                            }
                        }
                    }
                    TirOpcode::Phi | TirOpcode::Select | TirOpcode::Bitcast | TirOpcode::AddrSpaceCast
                    | TirOpcode::Freeze => inst.visit_uses(|name| {
                        found.extend(members.get(name).into_iter().flatten().cloned());
                    }),
                    _ => continue,
                }
                for member in found {
                    let known = members.entry(result.clone()).or_default();
                    if !known.contains(&member) {
                        known.push(member);
                        changed = true;
                    }
                }
            }
            if !changed {
                return members;
            }
        }
    }

    /// The struct member a GEP's path ends on, for structs with more than one. The scalar of a wrapped member (`{i16}`) is
    /// that member.
    fn gep_member(&self, gep: &LlGep) -> Option<(Vec<LlType>, usize)> {
        let mut ty = self.resolve_type(&gep.source_ty).ok()?;
        let mut member = None;
        for index in gep.indices.iter().skip(1) {
            if !matches!(&ty, LlType::Struct(fields) | LlType::PackedStruct(fields) if fields.len() == 1) {
                member = None;
            }
            ty = match ty {
                LlType::Array(element, _) | LlType::Vector(element, _) => self.resolve_type(&element).ok()?,
                LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                    let at = const_index(Some(index))? as usize;
                    let next = self.resolve_type(fields.get(at)?).ok()?;
                    if fields.len() > 1 {
                        member = Some((fields, at));
                    }
                    next
                }
                _ => return None,
            };
        }
        member
    }

    /// Whether `gep <source>, base, step, ..` moves off the struct member `base` may point at. A constant step over
    /// members of the same type stays right as a member index, so typed chains keep that one.
    pub(super) fn steps_out_of_member(&self, base: &LlValue, source: &LlType, indices: &[TypedValue]) -> bool {
        let Some(step) = indices.first() else { return false };
        let step = const_index(Some(step)).map(|step| step as usize);
        if step == Some(0) {
            return false;
        }
        let Ok(source) = self.resolve_type(source) else { return false };
        let same = |field: &LlType| self.resolve_type(field).is_ok_and(|field| types_compatible(&field, &source));
        let wraps = |field: &LlType| {
            let mut field = field.clone();
            while let Ok(LlType::Struct(fields) | LlType::PackedStruct(fields)) = self.resolve_type(&field) {
                let [one] = fields.as_slice() else { return false };
                field = one.clone();
            }
            same(&field)
        };
        let constant = match base {
            LlValue::Gep(path) => self.gep_member(path),
            _ => None,
        };
        let named = match base {
            LlValue::Local(name) => self.tir_member_pointers.get(name),
            _ => None,
        };
        constant.iter().chain(named.into_iter().flatten()).any(|(fields, at)| {
            (same(&fields[*at]) || wraps(&fields[*at]))
                && !step.is_some_and(|step| {
                    fields.get(*at..=at + step).is_some_and(|run| run.iter().all(&same))
                })
        })
    }
}

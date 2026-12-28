use super::*;
use crate::native::tir::{TirFunction, TirOpcode};

// Keep the array root until the load. An element pointer alone loses the bound
// needed when a different arm of the select is the only one in range.
#[derive(Clone, Debug)]
pub(in crate::native::emitter) struct TableElement {
    tables: Vec<TableChoice>,
    selector: Word,
    pub(super) index: Word,
    members: Vec<TableMember>,
    pointee: LlType,
    // When the cursor counts bytes, keep the declared element for the eventual typed load.
    byte_element: Option<LlType>,
}

// The selector names one of these locations. Only the index moves during a walk.
#[derive(Clone, Copy, Debug, PartialEq)]
struct TableChoice {
    root: Word,
    field: Option<u32>,
    len: u32,
}

#[derive(Clone, Debug, PartialEq)]
enum TableMember {
    Field(u32),
    Index { id: Word, len: u32 },
}

impl TableElement {
    pub(super) fn same_path(&self, other: &Self) -> bool {
        self.selector == other.selector && self.same_layout(other)
    }

    fn same_layout(&self, other: &Self) -> bool {
        self.tables == other.tables && self.members == other.members
            && self.byte_element == other.byte_element && self.pointee == other.pointee
    }
}

#[derive(Default)]
pub(in crate::native::emitter) struct TableArrays {
    /// Load result -> the global in each slot and the index of the slot read.
    pub(in crate::native::emitter) loads: HashMap<String, (Vec<String>, TypedValue)>,
    /// The slot pointers that are stored through.
    pub(in crate::native::emitter) stores: HashSet<String>,
}

/// `T *tabs[N] = {a, b, ..}; tabs[i]` over constant tables. Taken only when nothing else can change or see the
/// array: every slot is stored once, in the first block and before any read, and the array has no other use.
pub(in crate::native::emitter) fn table_arrays(tir: &TirFunction) -> TableArrays {
    let mut found = TableArrays::default();
    let insts = || tir.blocks.iter().enumerate().flat_map(|(block, b)| b.insts.iter().map(move |i| (block, i)));
    'arrays: for (_, alloca) in insts() {
        let (Some(array), Some(ty @ LlType::Array(elem, len))) = (&alloca.result, alloca.alloca_ty()) else {
            continue;
        };
        let len = *len as usize;
        if **elem != LlType::Ptr(2) || !(2..=16).contains(&len) {
            continue;
        }
        // names that stand for the whole array (lifetime casts), and for one slot
        let mut slots: HashMap<&str, &TypedValue> = HashMap::default();
        let mut casts: HashSet<&str> = HashSet::default();
        let is_array = |value: &LlValue| matches!(value, LlValue::Local(name) if name == array);
        for (_, inst) in insts() {
            let Some(result) = inst.result.as_deref() else { continue };
            if inst.opcode == TirOpcode::Bitcast && inst.bitcast().is_some_and(|(src, _)| is_array(&src.value)) {
                casts.insert(result);
            }
            if let Some(gep) = inst.gep().as_deref() {
                if is_array(&gep.base.value) {
                    let [zero, at] = gep.indices.as_slice() else { continue 'arrays };
                    if gep.source_ty != *ty || const_index(Some(zero)) != Some(0) {
                        continue 'arrays;
                    }
                    slots.insert(result, at);
                }
            }
        }
        let mut stored: Vec<Option<String>> = vec![None; len];
        let mut stores = Vec::new();
        let mut loads = Vec::new();
        for (block, inst) in insts() {
            if inst.void_call_line().as_deref().is_some_and(|line| line.contains("@llvm.lifetime.")) {
                continue;
            }
            let mut allowed: Option<&str> = None;
            if let Some(load) = inst.load().as_deref() {
                if let LlValue::Local(ptr) = &load.ptr.value {
                    if let Some(&at) = slots.get(ptr.as_str()) {
                        let Some(result) = &inst.result else { continue 'arrays };
                        if inst.result_ty != Some(LlType::Ptr(2)) || (block == 0 && stores.len() < len) {
                            continue 'arrays;
                        }
                        allowed = Some(ptr);
                        loads.push((result.clone(), at.clone()));
                    }
                }
            }
            if let Some((object, ptr)) = inst.store().as_deref() {
                if let LlValue::Local(ptr) = &ptr.value {
                    if let Some(&at) = slots.get(ptr.as_str()) {
                        let slot = const_index(Some(at)).map(|k| k as usize).filter(|&k| k < len);
                        let (Some(k), LlValue::Global(table), 0) = (slot, &object.value, block) else {
                            continue 'arrays;
                        };
                        if stored[k].replace(table.clone()).is_some() {
                            continue 'arrays;
                        }
                        allowed = Some(ptr);
                        stores.push(ptr.clone());
                    }
                }
            }
            let defines = inst.result.as_deref().is_some_and(|r| slots.contains_key(r) || casts.contains(r));
            let mut escapes = false;
            inst.visit_uses(|name| {
                let tracked = name == array || slots.contains_key(name) || casts.contains(name);
                escapes |= tracked && allowed != Some(name) && !(defines && name == array);
            });
            if escapes {
                continue 'arrays;
            }
        }
        let Some(tables) = stored.into_iter().collect::<Option<Vec<_>>>() else { continue };
        found.loads.extend(loads.into_iter().map(|(result, at)| (result, (tables.clone(), at))));
        found.stores.extend(stores);
    }
    found
}

impl SelectedAccessTree {
    pub(in crate::native::emitter) fn is_table(&self) -> bool {
        [&self.true_arm, &self.false_arm].into_iter().all(|arm| match arm {
            SelectedAccessArm::Table(_) => true,
            SelectedAccessArm::Nested(tree) => tree.is_table(),
            _ => false,
        })
    }
}

impl Emitter {
    fn table_array(&mut self, name: &str, field: Option<u32>) -> Result<Option<TableElement>, String> {
        let Some(&(root, LlType::Ptr(2))) = self.global_values.get(name) else {
            return Ok(None);
        };
        let array = match (self.pointer_pointees.get(name), field) {
            (Some(LlType::Struct(fields) | LlType::PackedStruct(fields)), Some(i)) => fields.get(i as usize),
            (ty, None) => ty,
            _ => None,
        };
        let Some(LlType::Array(elem, len)) = array else { return Ok(None) };
        if !self.ir.globals.iter().any(|g| g.name == name && g.is_constant && g.initializer.is_some()) {
            return Ok(None);
        }
        if *len == 0 || self.ir.type_contains_pointer(elem) {
            return Err(format!("native emitter: unsupported constant table {name}"));
        }
        Ok(Some(TableElement {
            tables: vec![TableChoice { root, field, len: *len }],
            pointee: *elem.clone(),
            selector: self.const_uint(0)?,
            byte_element: None,
            index: self.const_int(64, 0)?,
            members: Vec::new(),
        }))
    }

    pub(super) fn table_element(
        &mut self,
        value: &LlValue,
        out: &mut Vec<Instruction>,
    ) -> Result<Option<TableElement>, String> {
        let gep = match value {
            LlValue::Global(name) => return self.table_array(name, None),
            LlValue::Local(name) => {
                if let Some(element) = self.table_elements.get(name) {
                    return Ok(Some(element.clone()));
                }
                let Some(gep) = self.forward_geps.get(name) else {
                    return Ok(None);
                };
                gep.clone()
            }
            LlValue::Gep(gep) => *gep.clone(),
            _ => return Ok(None),
        };
        let source = self.resolve_type(&gep.source_ty)?;
        if let (LlValue::Global(name), [zero, member, index], LlType::Struct(_) | LlType::PackedStruct(_)) =
            (&gep.base.value, gep.indices.as_slice(), &source)
        {
            if const_index(Some(zero)) != Some(0) || self.pointer_pointees.get(name) != Some(&source) {
                return Ok(None);
            }
            let Some(field) = const_index(Some(member)) else { return Ok(None) };
            let Some(mut element) = self.table_array(name, Some(field))? else { return Ok(None) };
            element.index = self.table_index(index, out)?;
            return Ok(Some(element));
        }
        let Some(base) = self.table_element(&gep.base.value, out)? else {
            return Ok(None);
        };
        self.step_table_element(base, &source, &gep.indices, out).map(Some)
    }

    pub(in crate::native::emitter) fn table_byte_base(
        &mut self,
        value: &LlValue,
        out: &mut Vec<Instruction>,
    ) -> Result<Option<TableElement>, String> {
        let base = match value {
            // AIR folds the address of field zero, element zero to the global itself.
            LlValue::Global(name) => self.table_array(name, Some(0))?,
            LlValue::Gep(gep) if matches!(gep.base.value, LlValue::Global(_))
                && gep.indices.len() == 3 && const_index(gep.indices.last()) == Some(0) => {
                self.table_element(value, out)?
            }
            _ => None,
        };
        let Some(mut base) = base else { return Ok(None) };
        if base.tables[0].field.is_none() || !base.members.is_empty() || base.index != self.const_int(64, 0)? {
            return Ok(None);
        }
        base.byte_element = Some(std::mem::replace(&mut base.pointee, LlType::Int(8)));
        Ok(Some(base))
    }

    fn table_index(&mut self, step: &TypedValue, out: &mut Vec<Instruction>) -> Result<Word, String> {
        if !matches!(step.ty, LlType::Int(8 | 16 | 32 | 64))
            || self.symbolic_buffer_address_for_value(&step.value).is_some()
        {
            return Err("native emitter: unsupported constant table index".into());
        }
        let id = self.phi_value_id(&step.value, &step.ty, out)?;
        if step.ty == LlType::Int(64) {
            return Ok(id);
        }
        let wide = self.fresh();
        out.push(Self::inst(Op::SConvert, Some(self.type_id(&LlType::Int(64))?), Some(wide), vec![Operand::IdRef(id)]));
        Ok(wide)
    }

    pub(in crate::native::emitter) fn emit_table_gep(
        &mut self,
        name: &str,
        element: TableElement,
        source: &LlType,
        indices: &[TypedValue],
        out: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let next = self.step_table_element(element, source, indices, out)?;
        if let Some(reserved) = self.table_elements.get(name) {
            // A walk over a member array moves its last index, which was reserved like the element's.
            let mut walked = reserved.clone();
            let mut moved = vec![(walked.index, next.index)];
            for (old, new) in walked.members.iter_mut().zip(&next.members) {
                if let (TableMember::Index { id, .. }, TableMember::Index { id: to, .. }) = (old, new) {
                    if id != to {
                        moved.push((*id, *to));
                        *id = *to;
                    }
                }
            }
            if !walked.same_path(&next) {
                return Err(format!("native emitter: table backedge {name} changes subobject"));
            }
            for (id, to) in moved {
                out.push(Self::inst(Op::CopyObject, Some(self.type_id(&LlType::Int(64))?), Some(id),
                    vec![Operand::IdRef(to)]));
            }
        } else {
            self.table_elements.insert(name.to_string(), next);
        }
        Ok(())
    }

    /// The base address cancels only for two cursors in the same array.
    pub(in crate::native::emitter) fn emit_table_difference(
        &mut self,
        name: String,
        lhs: &LlValue,
        rhs: &LlValue,
        out: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let element = match lhs {
            LlValue::Local(local) => self.table_ptrtoints.get(local).cloned(),
            _ => None,
        };
        let base = match rhs {
            LlValue::Local(local) => self.table_ptrtoints.get(local).cloned(),
            _ if element.as_ref().is_some_and(|e| e.byte_element.is_some()) => self.table_byte_base(rhs, out)?,
            LlValue::Global(global) if element.as_ref().is_some_and(|e| e.tables[0].field == Some(0)) => {
                self.table_array(global, Some(0))?
            }
            _ => self.table_element(rhs, out)?,
        };
        let (element, base) = match (element, base) {
            (Some(a), Some(b)) if a.same_path(&b) && a.members.is_empty() => (a, b),
            _ => return Err(format!("native emitter: {name} is not a difference within one constant table array")),
        };
        let ty = self.type_id(&LlType::Int(64))?;
        let mut index = element.index;
        if base.index != self.const_int(64, 0)? {
            index = self.fresh();
            out.push(Self::inst(Op::ISub, Some(ty), Some(index),
                vec![Operand::IdRef(element.index), Operand::IdRef(base.index)]));
        }
        if self.tir_result_types.get(&name) == Some(&LlType::Int(32)) {
            if element.byte_element.is_none() {
                return Err(format!("native emitter: {name} is not a byte cursor difference"));
            }
            let narrow = LlType::Int(32);
            out.push(Self::inst(Op::UConvert, Some(self.type_id(&narrow)?), Some(self.result_id(&name, &narrow)?),
                vec![Operand::IdRef(index)]));
            return Ok(());
        }
        let (size, align) = self.raw_type_size_align(&element.pointee)?;
        let stride = self.const_int(64, size.next_multiple_of(align.max(1)))?;
        let result = self.result_id(&name, &LlType::Int(64))?;
        out.push(Self::inst(Op::IMul, Some(ty), Some(result),
            vec![Operand::IdRef(index), Operand::IdRef(stride)]));
        Ok(())
    }

    pub(super) fn step_table_element(
        &mut self,
        mut element: TableElement,
        source: &LlType,
        indices: &[TypedValue],
        out: &mut Vec<Instruction>,
    ) -> Result<TableElement, String> {
        if element.byte_element.is_some() && (*source != LlType::Int(8) || indices.len() != 1) {
            return Err("native emitter: non-byte step from a constant table byte cursor".into());
        }
        // Both GEP [N x T], @table, 0, i and GEP T, p, i count T elements.
        // A constant first index other than zero steps whole tables: `@table, 1, 0` is one past the end.
        let whole = match source {
            LlType::Array(elem, len)
                if **elem == element.pointee && element.tables.iter().all(|t| t.len == *len)
                    && element.members.is_empty() && indices.len() > 1 =>
            {
                const_index(indices.first()).filter(|&k| k != 0)
            }
            _ => None,
        };
        if let Some(k) = whole {
            let offset = self.const_int(64, u64::from(k) * u64::from(element.tables[0].len))?;
            if element.index == self.const_int(64, 0)? {
                element.index = offset;
            } else {
                let sum = self.fresh();
                out.push(Self::inst(Op::IAdd, Some(self.type_id(&LlType::Int(64))?), Some(sum),
                    vec![Operand::IdRef(element.index), Operand::IdRef(offset)]));
                element.index = sum;
            }
        }
        let indices = match source {
            LlType::Array(elem, _) if **elem == element.pointee && (whole.is_some() || const_index(indices.first()) == Some(0)) => &indices[1..],
            _ if *source == element.pointee => indices,
            _ => return Err(format!("native emitter: constant table GEP type mismatch {source:?} vs {:?}", element.pointee)),
        };
        let Some((step, members)) = indices.split_first() else {
            return Ok(element);
        };
        if const_index(Some(step)) != Some(0) {
            // In a member the only step is along an array that is a struct member.
            let mut at = match element.members.as_slice() {
                [] => element.index,
                [.., TableMember::Field(_), TableMember::Index { id, .. }] if *source == element.pointee => *id,
                _ => return Err("native emitter: arithmetic on a constant table member pointer".into()),
            };
            let ty = self.type_id(&LlType::Int(64))?;
            let delta = self.table_index(step, out)?;
            if at == self.const_int(64, 0)? {
                at = delta;
            } else {
                let sum = self.fresh();
                out.push(Self::inst(Op::IAdd, Some(ty), Some(sum), vec![Operand::IdRef(at), Operand::IdRef(delta)]));
                at = sum;
            }
            match element.members.last_mut() {
                Some(TableMember::Index { id, .. }) => *id = at,
                _ => element.index = at,
            }
        }
        for member in members {
            let (ty, projection) = match &element.pointee {
                LlType::Struct(fields) | LlType::PackedStruct(fields) => {
                    let index = const_index(Some(member)).ok_or("native emitter: dynamic constant table field")?;
                    let field = fields.get(index as usize).ok_or("native emitter: invalid constant table field")?;
                    (field.clone(), TableMember::Field(index))
                }
                LlType::Vector(elem, len) | LlType::Array(elem, len) if *len > 0 => {
                    let id = self.table_index(member, out)?;
                    (*elem.clone(), TableMember::Index { id, len: *len })
                }
                _ => return Err("native emitter: invalid constant table projection".into()),
            };
            element.pointee = ty;
            element.members.push(projection);
        }
        Ok(element)
    }

    /// The variable a pointer starts from, if only GEPs lie between.
    fn table_root(&self, value: &LlValue) -> Option<Word> {
        match value {
            LlValue::Global(name) => self.global_values.get(name).map(|&(id, _)| id),
            LlValue::Local(name) => match self.table_elements.get(name) {
                Some(element) => (element.tables.len() == 1).then_some(element.tables[0].root),
                None => self.table_root(&self.forward_geps.get(name)?.base.value),
            },
            LlValue::Gep(gep) => self.table_root(&gep.base.value),
            _ => None,
        }
    }

    /// A form this module cannot express. When every value starts from one variable nothing is chosen between
    /// tables, and the form goes to the lowerings that handled it before; otherwise it is refused.
    fn one_table_or<'a>(&self, values: impl IntoIterator<Item = &'a LlValue>, error: String) -> Result<bool, String> {
        let mut roots = values.into_iter().map(|value| self.table_root(value));
        match roots.next() {
            Some(Some(first)) if roots.all(|root| root == Some(first)) => Ok(false),
            _ => Err(error),
        }
    }

    fn table_backedge(&self, step: &str, name: &str) -> bool {
        if self.tir_phi_incomings.contains_key(step) && self.table_elements.contains_key(step) {
            return false;
        }
        // Structured merges put phis between the header and its steps, any number deep.
        let mut open = vec![step];
        let mut seen = HashSet::default();
        while let Some(value) = open.pop() {
            if value == name && !seen.is_empty() {
                return true;
            }
            if !seen.insert(value) {
                continue;
            }
            let from: Vec<&LlValue> = if let Some(gep) = self.forward_geps.get(value) {
                vec![&gep.base.value]
            } else if self.table_elements.contains_key(value) {
                Vec::new()
            } else {
                self.tir_phi_incomings.get(value).into_iter().flatten().map(|(v, _)| v).collect()
            };
            open.extend(from.into_iter().filter_map(|v| if let LlValue::Local(v) = v { Some(v.as_str()) } else { None }));
        }
        false
    }

    /// Whether `value` is the cursor `name`, an element of the same table, or one of them moved by whole elements.
    fn walks_table(&self, value: &LlValue, name: &str, cursor: &TableElement, seen: &mut HashSet<String>) -> bool {
        let LlValue::Local(value) = value else { return matches!(value, LlValue::Undef) };
        if value == name || !seen.insert(value.clone()) {
            return true;
        }
        if let Some(element) = self.table_elements.get(value) {
            return element.same_path(cursor);
        }
        if let Some(gep) = self.forward_geps.get(value) {
            return gep.indices.len() == 1
                && self.resolve_type(&gep.source_ty).is_ok_and(|ty| ty == cursor.pointee)
                && self.walks_table(&gep.base.value, name, cursor, seen);
        }
        self.tir_phi_incomings.get(value)
            .is_some_and(|arms| arms.iter().all(|(arm, _)| self.walks_table(arm, name, cursor, seen)))
    }

    fn table_arm(
        &mut self,
        value: &LlValue,
        out: &mut Vec<Instruction>,
    ) -> Result<Option<(LlType, SelectedAccessArm)>, String> {
        if let LlValue::Local(name) = value {
            if let Some(tree) = self.selected_access_trees.get(name).filter(|tree| tree.is_table()) {
                return Ok(Some((tree.pointee.clone(), SelectedAccessArm::Nested(Box::new(tree.clone())))));
            }
        }
        Ok(self.table_element(value, out)?.map(|e| (e.pointee.clone(), SelectedAccessArm::Table(e))))
    }

    /// The read of a slot of a table array: the choice of its tables by the index.
    pub(in crate::native::emitter) fn emit_table_array_load(
        &mut self,
        name: &str,
        out: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        let Some((tables, at)) = self.table_arrays.loads.get(name).cloned() else {
            return Err(format!("native emitter: {name} is not a table array load"));
        };
        let index = self.table_index(&at, out)?;
        let mut chosen = LlValue::Global(tables[tables.len() - 1].clone());
        for k in (0..tables.len() - 1).rev() {
            let cond = self.fresh();
            let slot = self.const_int(64, k as u64)?;
            out.push(Self::inst(Op::IEqual, Some(self.type_id(&LlType::Bool)?), Some(cond),
                vec![Operand::IdRef(index), Operand::IdRef(slot)]));
            let step = if k == 0 { name.to_string() } else { format!("{name}.metal2vulkan.tables{k}") };
            if !self.emit_table_select(&step, cond, &LlValue::Global(tables[k].clone()), &chosen, out)? {
                return Err(format!("native emitter: unsupported table array {name}"));
            }
            chosen = LlValue::Local(step);
        }
        Ok(())
    }

    fn select_table_value(
        &mut self,
        selector: Word,
        values: &[Word],
        ty: &LlType,
        out: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        let (&last, rest) = values.split_last().ok_or("native emitter: empty table choice")?;
        let mut value = last;
        for (i, &arm) in rest.iter().enumerate().rev() {
            let number = self.const_uint(i as u32)?;
            let cond = self.local_op(Op::IEqual, &LlType::Bool,
                vec![Operand::IdRef(selector), Operand::IdRef(number)], out)?;
            value = self.local_op(Op::Select, ty,
                vec![Operand::IdRef(cond), Operand::IdRef(arm), Operand::IdRef(value)], out)?;
        }
        Ok(value)
    }

    // Independent choices can use the same number for different tables. Reconcile them on the incoming edge.
    fn table_number(
        &mut self,
        element: &TableElement,
        tables: &mut Vec<TableChoice>,
        out: &mut Vec<Instruction>,
    ) -> Result<Word, String> {
        if tables.starts_with(&element.tables) {
            return Ok(element.selector);
        }
        let mut numbers = Vec::new();
        for table in &element.tables {
            let number = match tables.iter().position(|t| t == table) {
                Some(i) => i,
                None if tables.len() == 8 => return Err("native emitter: more than 8 constant tables".into()),
                None => {
                    tables.push(*table);
                    tables.len() - 1
                }
            };
            numbers.push(self.const_uint(number as u32)?);
        }
        self.select_table_value(element.selector, &numbers, &LlType::Int(32), out)
    }

    pub(super) fn emit_table_select(
        &mut self,
        name: &str,
        cond: Word,
        a: &LlValue,
        b: &LlValue,
        out: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let arms = self.table_arm(a, out).and_then(|a| Ok((a, self.table_arm(b, out)?)));
        let mut arms = match arms {
            Ok(arms) => arms,
            Err(error) => return self.one_table_or([a, b], error),
        };
        if arms.0.is_none() && arms.1.is_none() {
            return Ok(false);
        }
        if matches!(a, LlValue::Undef) || matches!(b, LlValue::Undef) {
            let (empty, other) = if matches!(a, LlValue::Undef) { (&mut arms.0, &arms.1) } else { (&mut arms.1, &arms.0) };
            if let Some((ty, SelectedAccessArm::Table(element))) = other {
                let mut zero = element.clone();
                zero.tables.truncate(1);
                zero.selector = self.const_uint(0)?;
                zero.index = self.const_int(64, 0)?;
                *empty = Some((ty.clone(), SelectedAccessArm::Table(zero)));
            }
        }
        let feeds_phi = self.pointer_phi_incoming_values.iter().any(|value| {
            value == name || self.forward_gep_chain_rooted_at(value, name).is_some()
        });
        let (Some((pointee, left)), Some((other, right))) = arms else {
            if feeds_phi {
                return Err(format!("native emitter: constant table select {name} has a non-table arm"));
            }
            return Ok(false);
        };
        if pointee != other {
            return Err(format!("native emitter: constant table select {name} has incompatible elements {pointee:?} and {other:?}"));
        }
        if let (SelectedAccessArm::Table(x), SelectedAccessArm::Table(y)) = (&left, &right) {
            let same = x.same_path(y);
            if same || [x, y].iter().all(|e| e.members.is_empty() && e.byte_element.is_none()) {
                let mut selected = x.clone();
                if !same {
                    if x.tables.len() == 1 && y.tables.len() > 1 {
                        selected.tables.clone_from(&y.tables);
                    }
                    let left = self.table_number(x, &mut selected.tables, out)?;
                    let right = self.table_number(y, &mut selected.tables, out)?;
                    selected.selector = self.local_op(Op::Select, &LlType::Int(32),
                        vec![Operand::IdRef(cond), Operand::IdRef(left), Operand::IdRef(right)], out)?;
                }
                if x.index != y.index {
                    selected.index = self.local_op(Op::Select, &LlType::Int(64),
                        vec![Operand::IdRef(cond), Operand::IdRef(x.index), Operand::IdRef(y.index)], out)?;
                }
                self.table_elements.insert(name.to_string(), selected);
                return Ok(true);
            }
        }
        if feeds_phi {
            return Err(format!("native emitter: constant table select {name} changes member"));
        }
        self.record_table_tree(name, SelectedAccessTree { cond, true_arm: left, false_arm: right, pointee }.checked()?);
        Ok(true)
    }

    fn record_table_tree(&mut self, name: &str, tree: SelectedAccessTree) {
        self.pointer_pointees.insert(name.to_string(), tree.pointee.clone());
        self.pointer_storage.insert(name.to_string(), StorageClass::Private);
        self.selected_access_trees.insert(name.to_string(), tree);
    }

    pub(super) fn emit_table_phi(
        &mut self,
        name: &str,
        incoming: &[(LlValue, String)],
        out: &mut Vec<Instruction>,
    ) -> Result<bool, String> {
        let mut arms = Vec::new();
        let mut backedges = Vec::new();
        let mut entries = Vec::new();
        let mut undefined = Vec::new();
        let mut labels = HashSet::default();
        for (value, label) in incoming {
            match value {
                LlValue::Local(step) if self.table_backedge(step, name) => {
                    backedges.push((step, label));
                }
                LlValue::Undef => undefined.push(label),
                _ => entries.push((value, label)),
            }
        }
        let values = || entries.iter().map(|&(value, _)| value);
        for &(value, label) in &entries {
            let mut edge = Vec::new();
            let element = match self.table_element(value, &mut edge) {
                Ok(Some(element)) => element,
                Ok(None) if self.table_elements.contains_key(name) || values().any(|v| {
                    matches!(v, LlValue::Local(local) if self.table_elements.contains_key(local))
                }) => return Err(format!("native emitter: constant table phi {name} has a non-table arm")),
                Ok(None) => return Ok(false),
                Err(error) => return self.one_table_or(values(), error),
            };
            arms.push((element, self.label_id(label)?, edge));
        }
        let Some((first, _, _)) = arms.first() else { return Ok(false) };
        let mut cursor = first.clone();
        let reserved = self.table_elements.get(name);
        let mixed = arms.iter().any(|(e, _, _)| !first.same_path(e));
        // Arms that name the same members, whatever their run-time indices, can each be read through their own table.
        let shaped = arms.iter().all(|(e, _, _)| {
            e.members.len() == first.members.len() && e.members.iter().zip(&first.members).all(|pair| match pair {
                (TableMember::Field(a), TableMember::Field(b)) => a == b,
                (TableMember::Index { len: a, .. }, TableMember::Index { len: b, .. }) => a == b,
                _ => false,
            })
        });
        if reserved.is_some_and(|e| arms.iter().any(|(arm, _, _)| !arm.same_layout(e)))
            || mixed && arms.iter().any(|(e, _, _)| !shaped && !e.members.is_empty() || e.byte_element.is_some())
        {
            return Err(format!("native emitter: constant table phi {name} changes table or member"));
        }
        let reserved_number = reserved.filter(|e| e.tables.len() > 1).map(|e| e.selector);
        let reserved = reserved.map(|e| e.index);
        // Equal resolved element types give the same stride. A projected leaf alone cannot prove it.
        if arms.iter().any(|(e, _, _)| e.pointee != first.pointee) {
            return Err(format!("native emitter: incompatible elements in constant table phi {name}"));
        }
        let indexed = first.members.iter().any(|m| matches!(m, TableMember::Index { .. }));
        let mut walks_member = false;
        if (indexed && (!backedges.is_empty() || reserved.is_some()) || !shaped)
            && arms.iter().any(|(e, _, _)| e.members.iter().any(|m| matches!(m, TableMember::Index { .. })))
        {
            let error = format!("native emitter: indexed subobject in constant table phi {name}");
            // One table is left to the other paths; a chosen one can still walk a member array.
            walks_member = shaped && reserved.is_none() && !backedges.is_empty()
                && matches!(first.members.as_slice(), [.., TableMember::Field(_), TableMember::Index { .. }]);
            match self.one_table_or(values(), error) {
                Ok(one) => return Ok(one),
                Err(error) if !walks_member => return Err(error),
                Err(_) => {}
            }
        }
        // Keep an already numbered choice in place when the other arms add single tables.
        if let Some((chosen, _, _)) = arms.iter().find(|(e, _, _)| e.tables.len() > 1) {
            cursor.tables.clone_from(&chosen.tables);
        }
        let mut numbers = Vec::new();
        let mut indices = Vec::new();
        for (element, label, edge) in &mut arms {
            numbers.push((self.table_number(element, &mut cursor.tables, edge)?, *label));
            indices.push((element.index, *label));
        }
        for label in undefined {
            let label = self.label_id(label)?;
            numbers.push((self.const_uint(0)?, label));
            indices.push((self.const_int(64, 0)?, label));
        }
        // A backedge phi can include undef, so reserve its table number alongside the forward index.
        let number_phi = reserved_number.is_some() || numbers.iter().any(|&(id, _)| id != numbers[0].0)
            || cursor.tables.len() > 1 && backedges.iter().any(|(step, _)| self.tir_phi_incomings.contains_key(*step));
        cursor.selector = if number_phi { reserved_number.unwrap_or_else(|| self.fresh()) } else { numbers[0].0 };
        // A switch can feed the loop through a second phi. Every arm must walk this very cursor.
        for &(step, _) in &backedges {
            if (cursor.members.is_empty() || walks_member)
                && self.walks_table(&LlValue::Local(step.clone()), name, &cursor, &mut HashSet::default())
            {
                continue;
            }
            if self.tir_phi_incomings.contains_key(step) {
                return Err(format!("native emitter: constant table backedge {step} changes cursor"));
            }
            return self.one_table_or(values(), format!("native emitter: constant table loop phi {name} does not step by elements"));
        }
        let mut walked = Vec::new();
        for (step, label) in backedges {
            // The defining GEP or inner phi follows the loop header.
            let label = self.label_id(label)?;
            let mut next = cursor.clone();
            next.index = self.fresh();
            if cursor.tables.len() > 1 && self.tir_phi_incomings.contains_key(step) {
                next.selector = self.fresh();
            }
            if walks_member {
                if let Some(TableMember::Index { id, .. }) = next.members.last_mut() {
                    *id = self.fresh();
                    walked.push((*id, label));
                }
            }
            numbers.push((next.selector, label));
            indices.push((next.index, label));
            if step == name || self.table_elements.insert(step.clone(), next).is_some() {
                return Err(format!("native emitter: repeated constant table backedge {step}"));
            }
        }
        if indices.iter().any(|&(_, label)| !labels.insert(label)) {
            return Err(format!("native emitter: repeated predecessor in constant table phi {name}"));
        }
        for at in 0..cursor.members.len() {
            let mut ids: Vec<_> = arms.iter().filter_map(|(e, label, _)| match e.members.get(at) {
                Some(TableMember::Index { id, .. }) => Some((*id, *label)),
                _ => None,
            }).collect();
            if at + 1 == cursor.members.len() && !walked.is_empty() {
                // Undefined edges are the ones the table index takes as zero.
                for &(_, label) in &indices {
                    if !ids.iter().chain(&walked).any(|&(_, seen)| seen == label) {
                        ids.push((self.const_int(64, 0)?, label));
                    }
                }
                ids.append(&mut walked);
            }
            if ids.windows(2).any(|pair| pair[0].0 != pair[1].0) {
                let ty = self.type_id(&LlType::Int(64))?;
                let merged = self.merge_selected_phi_ids_with_type(ids.into_iter(), ty, None, out);
                if let Some(TableMember::Index { id, .. }) = cursor.members.get_mut(at) {
                    *id = merged;
                }
            }
        }
        for (_, label, edge) in arms {
            self.record_phi_edge_instructions(label, edge);
        }
        if number_phi {
            let ty = self.type_id(&LlType::Int(32))?;
            self.merge_selected_phi_ids_with_type(numbers.into_iter(), ty, Some(cursor.selector), out);
        }
        let ty = self.type_id(&LlType::Int(64))?;
        cursor.index = self.merge_selected_phi_ids_with_type(indices.into_iter(), ty, reserved, out);
        self.table_elements.insert(name.to_string(), cursor);
        Ok(true)
    }

    fn bounded_table_index(&mut self, index: Word, len: u32, out: &mut Vec<Instruction>) -> Result<Word, String> {
        if index == self.const_int(64, 0)? {
            return Ok(index);
        }
        // Unsigned min also maps negative displacements to a valid slot.
        let last = self.const_int(64, u64::from(len - 1))?;
        let in_range = self.fresh();
        out.push(Self::inst(Op::ULessThan, Some(self.type_id(&LlType::Bool)?), Some(in_range),
            vec![Operand::IdRef(index), Operand::IdRef(last)]));
        let safe = self.fresh();
        out.push(Self::inst(Op::Select, Some(self.type_id(&LlType::Int(64))?), Some(safe),
            vec![Operand::IdRef(in_range), Operand::IdRef(index), Operand::IdRef(last)]));
        Ok(safe)
    }

    pub(in crate::native::emitter) fn emit_table_load(
        &mut self,
        result: Word,
        ty: &LlType,
        element: &TableElement,
        out: &mut Vec<Instruction>,
    ) -> Result<(), String> {
        if let Some(storage) = &element.byte_element {
            if *ty != LlType::Int(8) || !element.members.is_empty() {
                return Err("native emitter: unsupported load through a constant table byte cursor".into());
            }
            let mut scalar = element.clone();
            scalar.byte_element = None;
            let (leaf, lanes) = match storage {
                LlType::Array(leaf, n) if *n > 0 => (leaf.as_ref(), Some(*n)),
                _ => (storage, None),
            };
            let bytes = match leaf {
                LlType::Int(16) => 2,
                LlType::Int(32) | LlType::Float => 4,
                _ => return Err(format!("native emitter: unsupported byte view of {storage:?}")),
            };
            let wide = LlType::Int(64);
            let width = self.const_int(64, u64::from(bytes))?;
            let offset = vec![Operand::IdRef(element.index), Operand::IdRef(width)];
            scalar.index = self.local_op(Op::UDiv, &wide, offset.clone(), out)?;
            let byte = self.local_op(Op::UMod, &wide, offset, out)?;
            if let Some(len) = lanes {
                // A packed row is an array of scalars, with no vector padding.
                let count = self.const_int(64, u64::from(len))?;
                let at = vec![Operand::IdRef(scalar.index), Operand::IdRef(count)];
                scalar.index = self.local_op(Op::UDiv, &wide, at.clone(), out)?;
                let id = self.local_op(Op::UMod, &wide, at, out)?;
                scalar.members.push(TableMember::Index { id, len });
            }
            scalar.pointee = leaf.clone();
            let word = self.fresh();
            self.emit_table_load(word, leaf, &scalar, out)?;
            let vector = LlType::Vector(Box::new(ty.clone()), bytes);
            let bits = self.local_op(Op::Bitcast, &vector, vec![Operand::IdRef(word)], out)?;
            out.push(Self::inst(Op::VectorExtractDynamic, Some(self.type_id(ty)?), Some(result),
                vec![Operand::IdRef(bits), Operand::IdRef(byte)]));
            return Ok(());
        }
        // Opaque pointers can omit the zero GEP to the first struct field.
        let first_field = matches!(&element.pointee, LlType::Struct(fields) | LlType::PackedStruct(fields)
            if fields.first() == Some(ty));
        if (*ty != element.pointee && !first_field) || contains_nonstandard_int(ty) {
            return Err(format!("native emitter: cannot load {ty:?} from constant table element {:?}", element.pointee));
        }
        let mut members = Vec::new();
        for member in &element.members {
            members.push(Operand::IdRef(match *member {
                TableMember::Field(field) => self.const_uint(field)?,
                TableMember::Index { id, len } => self.bounded_table_index(id, len, out)?,
            }));
        }
        if first_field {
            members.push(Operand::IdRef(self.const_uint(0)?));
        }
        let mut loads = Vec::new();
        for table in &element.tables {
            let mut operands = vec![Operand::IdRef(table.root)];
            if let Some(field) = table.field {
                operands.push(Operand::IdRef(self.const_uint(field)?));
            }
            operands.push(Operand::IdRef(self.bounded_table_index(element.index, table.len, out)?));
            operands.extend_from_slice(&members);
            let ptr = self.fresh();
            out.push(Self::inst(Op::InBoundsAccessChain, Some(self.ptr_type_id(StorageClass::Private, ty)?), Some(ptr), operands));
            if element.tables.len() == 1 {
                out.push(Self::inst(Op::Load, Some(self.type_id(ty)?), Some(result), vec![Operand::IdRef(ptr)]));
                return Ok(());
            }
            loads.push(self.local_op(Op::Load, ty, vec![Operand::IdRef(ptr)], out)?);
        }
        let value = self.select_table_value(element.selector, &loads, ty, out)?;
        out.push(Self::inst(Op::CopyObject, Some(self.type_id(ty)?), Some(result), vec![Operand::IdRef(value)]));
        Ok(())
    }
}

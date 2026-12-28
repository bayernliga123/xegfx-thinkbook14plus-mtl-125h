//! The values of the function being emitted, by name, and the names that stand for a given id.

use crate::fxhash::HashMap;
use crate::native::ir::LlType;
use spirv::Word;
use std::cell::RefCell;

/// Below this many values a walk over all of them is cheaper than keeping the second map.
const INDEX_FROM: usize = 48;

/// `HashMap<String, (Word, LlType)>` that can also answer which names have an id. Reads go to the map itself; every
/// change goes through the methods here, so the index cannot fall behind. The order of the map is that of a plain one.
#[derive(Default)]
pub(super) struct Values {
    map: HashMap<String, (Word, LlType)>,
    /// Built by the first question asked of a large map, then kept up to date.
    names: RefCell<Option<HashMap<Word, Vec<String>>>>,
}

impl Values {
    pub(super) fn insert(&mut self, name: String, value: (Word, LlType)) -> Option<(Word, LlType)> {
        let id = value.0;
        let old = self.map.get(&name).map(|(old, _)| *old);
        if let Some(names) = self.names.get_mut().as_mut().filter(|_| old != Some(id)) {
            forget(names, old, &name);
            names.entry(id).or_default().push(name.clone());
        }
        self.map.insert(name, value)
    }

    pub(super) fn set_id(&mut self, name: &str, id: Word) {
        let Some(entry) = self.map.get_mut(name) else { return };
        let old = std::mem::replace(&mut entry.0, id);
        if let Some(names) = self.names.get_mut().as_mut().filter(|_| old != id) {
            forget(names, Some(old), name);
            names.entry(id).or_default().push(name.to_string());
        }
    }

    pub(super) fn remove(&mut self, name: &str) -> Option<(Word, LlType)> {
        let old = self.map.remove(name)?;
        if let Some(names) = self.names.get_mut() {
            forget(names, Some(old.0), name);
        }
        Some(old)
    }

    pub(super) fn clear(&mut self) {
        self.map.clear();
        *self.names.get_mut() = None;
    }

    /// Whether `wanted` holds for a value with this id. The names are visited in no particular order.
    pub(super) fn any_named(&self, id: Word, mut wanted: impl FnMut(&str, &LlType) -> bool) -> bool {
        if self.map.len() < INDEX_FROM {
            return self.map.iter().any(|(name, (have, ty))| *have == id && wanted(name, ty));
        }
        let mut names = self.names.borrow_mut();
        let names = names.get_or_insert_with(|| {
            let mut names: HashMap<Word, Vec<String>> = HashMap::default();
            for (name, (id, _)) in &self.map {
                names.entry(*id).or_default().push(name.clone());
            }
            names
        });
        debug_assert_eq!(
            names.get(&id).map_or(0, Vec::len),
            self.map.values().filter(|(have, _)| *have == id).count(),
        );
        names.get(&id).is_some_and(|names| {
            names.iter().any(|name| {
                let (have, ty) = &self.map[name];
                debug_assert_eq!(*have, id);
                wanted(name, ty)
            })
        })
    }
}

fn forget(names: &mut HashMap<Word, Vec<String>>, id: Option<Word>, name: &str) {
    let Some(list) = id.and_then(|id| names.get_mut(&id)) else { return };
    if let Some(at) = list.iter().position(|have| have == name) {
        list.swap_remove(at);
    }
}

impl std::ops::Deref for Values {
    type Target = HashMap<String, (Word, LlType)>;
    #[inline]
    fn deref(&self) -> &Self::Target {
        &self.map
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_names_of_an_id_follow_every_change() {
        let mut values = Values::default();
        let mut seed = 7u32;
        let mut next = |below: u32| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 8) % below
        };
        for step in 0..6000 {
            let name = format!("v{}", next(120));
            match next(8) {
                0 => drop(values.remove(&name)),
                1 => values.set_id(&name, next(20)),
                2 if step % 1500 == 0 => values.clear(),
                _ => drop(values.insert(name, (next(20), LlType::Int(32)))),
            }
            let id = next(20);
            let mut found = Vec::new();
            values.any_named(id, |name, _| {
                found.push(name.to_string());
                false
            });
            let mut all: Vec<String> =
                values.iter().filter(|(_, (have, _))| *have == id).map(|(name, _)| name.clone()).collect();
            found.sort();
            all.sort();
            assert_eq!(found, all, "step {step}");
        }
    }
}

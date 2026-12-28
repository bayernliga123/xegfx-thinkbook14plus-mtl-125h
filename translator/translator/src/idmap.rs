//! A map from SPIR-V ids to values without hashing.
//!
//! Ids are small numbers given out in order, and the passes build maps over every instruction of the module many times
//! per translation: here an insertion is two stores and a question two loads. The map deliberately cannot be walked: the
//! output of a translation must not depend on the order of a map, and a map that offers no order cannot leak one.

use crate::spirv_module::Instruction;
use spirv::Word;

const PAGE: usize = 256;

/// The instructions that define ids.
pub(crate) type Defs = IdMap<Instruction>;

#[derive(Clone, Debug)]
pub(crate) struct IdMap<V> {
    /// For each run of `PAGE` ids, one more than the page that holds it; 0 for a run without an id.
    runs: Vec<u32>,
    /// For each id of a page, one more than its entry; 0 for none. In pages, so that a small map in a module of many ids
    /// stays small.
    places: Vec<u32>,
    entries: Vec<(Word, V)>,
}

impl<V> Default for IdMap<V> {
    fn default() -> Self {
        Self { runs: Vec::new(), places: Vec::new(), entries: Vec::new() }
    }
}

impl<V> IdMap<V> {
    #[inline]
    fn entry_at(&self, id: Word) -> Option<usize> {
        let page = (*self.runs.get(id as usize / PAGE)? as usize).checked_sub(1)?;
        (self.places[page * PAGE + id as usize % PAGE] as usize).checked_sub(1)
    }

    #[inline]
    fn place(&mut self, id: Word) -> &mut u32 {
        let run = id as usize / PAGE;
        if run >= self.runs.len() {
            self.runs.resize(run + 1, 0);
        }
        if self.runs[run] == 0 {
            self.places.resize(self.places.len() + PAGE, 0);
            self.runs[run] = (self.places.len() / PAGE) as u32;
        }
        &mut self.places[(self.runs[run] as usize - 1) * PAGE + id as usize % PAGE]
    }

    #[inline]
    pub(crate) fn get(&self, id: &Word) -> Option<&V> {
        self.entry_at(*id).map(|at| &self.entries[at].1)
    }

    #[inline]
    pub(crate) fn get_mut(&mut self, id: &Word) -> Option<&mut V> {
        self.entry_at(*id).map(|at| &mut self.entries[at].1)
    }

    #[inline]
    pub(crate) fn contains_key(&self, id: &Word) -> bool {
        self.entry_at(*id).is_some()
    }

    #[inline]
    pub(crate) fn insert(&mut self, id: Word, value: V) -> Option<V> {
        let next = self.entries.len() as u32 + 1;
        let place = self.place(id);
        if *place != 0 {
            let at = *place as usize - 1;
            return Some(std::mem::replace(&mut self.entries[at].1, value));
        }
        *place = next;
        self.entries.push((id, value));
        None
    }

    /// Inserts a value for an id that has none.
    #[inline]
    pub(crate) fn insert_new(&mut self, id: Word, value: impl FnOnce() -> V) {
        if !self.contains_key(&id) {
            self.insert(id, value());
        }
    }

    pub(crate) fn remove(&mut self, id: &Word) -> Option<V> {
        let at = self.entry_at(*id)?;
        *self.place(*id) = 0;
        let (_, value) = self.entries.swap_remove(at);
        if let Some((moved, _)) = self.entries.get(at) {
            let moved = *moved;
            *self.place(moved) = at as u32 + 1;
        }
        Some(value)
    }

    pub(crate) fn len(&self) -> usize {
        self.entries.len()
    }

    pub(crate) fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
}

impl<V> std::ops::Index<&Word> for IdMap<V> {
    type Output = V;
    #[inline]
    fn index(&self, id: &Word) -> &V {
        self.get(id).expect("no value for this id")
    }
}

impl<V> Extend<(Word, V)> for IdMap<V> {
    fn extend<I: IntoIterator<Item = (Word, V)>>(&mut self, items: I) {
        for (id, value) in items {
            self.insert(id, value);
        }
    }
}

impl<V> FromIterator<(Word, V)> for IdMap<V> {
    fn from_iter<I: IntoIterator<Item = (Word, V)>>(items: I) -> Self {
        let mut map = Self::default();
        map.extend(items);
        map
    }
}

impl<V: Clone> IdMap<V> {
    /// Takes over every value of `other`; its values replace those already here.
    pub(crate) fn extend_from(&mut self, other: &Self) {
        for (id, value) in &other.entries {
            self.insert(*id, value.clone());
        }
    }
}

/// Where each id of a list of types, constants and variables is defined.
#[derive(Default)]
pub(crate) struct GlobalSites {
    seen: usize,
    last: Option<Word>,
    sites: IdMap<usize>,
}

impl GlobalSites {
    /// The first instruction of `globals` with this result id. The list mostly grows at its end; when something was
    /// taken out of it or put into it, another instruction stands where the last one seen was, and the index starts
    /// again. What it says is checked against the list, and before it says that there is none it looks: a wrong answer
    /// is not possible, whatever happened to the list.
    pub(crate) fn find<'a>(&mut self, globals: &'a [Instruction], id: Word) -> Option<&'a Instruction> {
        if self.seen > globals.len() || self.seen > 0 && globals[self.seen - 1].result_id != self.last {
            *self = Self::default();
        }
        for (at, inst) in globals.iter().enumerate().skip(self.seen) {
            if let Some(id) = inst.result_id {
                self.sites.insert_new(id, || at);
            }
        }
        self.seen = globals.len();
        self.last = globals.last().and_then(|inst| inst.result_id);
        let known = self.sites.get(&id).and_then(|at| globals.get(*at)).filter(|inst| inst.result_id == Some(id));
        known.or_else(|| globals.iter().find(|inst| inst.result_id == Some(id)))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use spirv::Op;

    #[test]
    fn answers_like_a_hash_map() {
        let mut ids = IdMap::default();
        let mut hashed = std::collections::HashMap::new();
        let mut seed = 11u32;
        let mut next = |below: u32| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 7) % below
        };
        for step in 0..60_000u32 {
            let id = if step % 5 == 0 { next(90_000) } else { next(700) };
            match next(4) {
                0 => assert_eq!(ids.remove(&id), hashed.remove(&id)),
                1 => assert_eq!(ids.get(&id), hashed.get(&id)),
                _ => assert_eq!(ids.insert(id, step), hashed.insert(id, step)),
            }
            assert_eq!(ids.len(), hashed.len());
        }
        assert!((0..90_100).all(|id| ids.get(&id) == hashed.get(&id)));
        let mut more: IdMap<u32> = [(3, 1), (90_050, 2)].into_iter().collect();
        more.extend_from(&ids);
        assert!((0..90_100).all(|id| id == 90_050 || more.get(&id) == hashed.get(&id).or((id == 3).then_some(&1))));
    }

    #[test]
    fn a_global_is_found_after_others_were_taken_out() {
        let make = |id| Instruction::new(Op::Undef, Some(1), Some(id), vec![]);
        let mut globals: Vec<Instruction> = (1..50).map(make).collect();
        let mut sites = GlobalSites::default();
        assert_eq!(sites.find(&globals, 30).unwrap().result_id, Some(30));
        assert!(sites.find(&globals, 77).is_none());
        globals.retain(|inst| inst.result_id != Some(10));
        assert_eq!(sites.find(&globals, 30).unwrap().result_id, Some(30));
        globals.retain(|inst| inst.result_id != Some(11));
        globals.push(make(77));
        assert_eq!(sites.find(&globals, 77).unwrap().result_id, Some(77));
        assert!(sites.find(&globals, 11).is_none());
        assert_eq!(sites.find(&globals, 49).unwrap().result_id, Some(49));
    }
}

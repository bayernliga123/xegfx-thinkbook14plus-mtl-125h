//! Answers about a very large module that translating it and reflecting it both need, kept from one call to the next
//! (each call may run on its own thread). Reflecting an 18 MB kernel right after translating it parsed all of it again,
//! seconds for one flag. An entry keeps its whole key, the text included, so it is never served for other input. At most
//! `ENTRIES` of them, the oldest dropped first, each text under `MAX_TEXT` bytes; small modules are not kept at all.
//! The lock is only ever tried, so a busy (or fork-inherited) lock is a miss and never a wait.
use std::sync::Mutex;

/// Below this a parse costs milliseconds.
pub(crate) const MIN_TEXT: usize = 256 << 10;
const MAX_TEXT: usize = 32 << 20;
const ENTRIES: usize = 2;

pub(crate) struct LargeMemo<K, V>(Mutex<Vec<(String, K, V)>>);

impl<K: PartialEq, V: Clone> LargeMemo<K, V> {
    pub(crate) const fn new() -> Self {
        LargeMemo(Mutex::new(Vec::new()))
    }

    pub(crate) fn keeps(text: &str) -> bool {
        (MIN_TEXT..=MAX_TEXT).contains(&text.len())
    }

    pub(crate) fn get(&self, text: &str, key: &K) -> Option<V> {
        let entries = self.0.try_lock().ok()?;
        entries
            .iter()
            .find(|(t, k, _)| k == key && crate::native::ir::parse_cache::same_text(t, text))
            .map(|(_, _, v)| v.clone())
    }

    pub(crate) fn put(&self, text: &str, key: K, value: V) {
        if !Self::keeps(text) {
            return;
        }
        let Ok(mut entries) = self.0.try_lock() else {
            return;
        };
        if entries.iter().any(|(t, k, _)| *k == key && crate::native::ir::parse_cache::same_text(t, text)) {
            return;
        }
        if entries.len() == ENTRIES {
            entries.remove(0);
        }
        entries.push((text.to_owned(), key, value));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_large_memo_answers_only_for_the_same_text_and_key_and_stays_bounded() {
        let memo = LargeMemo::<u8, u32>::new();
        let text = |c: &str| c.repeat(MIN_TEXT);
        memo.put("small", 0, 1);
        assert_eq!(memo.get("small", &0), None, "a small text is not kept");
        memo.put(&text("a"), 0, 1);
        assert_eq!(memo.get(&text("a"), &0), Some(1));
        assert_eq!(memo.get(&text("a"), &1), None);
        assert_eq!(memo.get(&text("b"), &0), None);
        memo.put(&text("b"), 0, 2);
        memo.put(&text("c"), 0, 3);
        assert_eq!(memo.get(&text("a"), &0), None, "the oldest entry is dropped");
        assert_eq!(memo.get(&text("c"), &0), Some(3));
    }
}

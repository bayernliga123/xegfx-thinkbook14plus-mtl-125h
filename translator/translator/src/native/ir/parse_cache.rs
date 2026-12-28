//! Parsed modules that the tiers of one translation share (`LlModule::parse_inner`).
//!
//! The cache lives only while a `ParseScope` is held on this thread (`crate::with_parse_cache`, entered once per translation
//! by the C entry points); outside one it is off, and dropping the outermost scope empties it, so no module outlives the
//! translation that parsed it. A thread that says so (`keep_for_next`, the wrapper's workers) empties it later: when the
//! next scope stores its first text without having found one here, which is another shader. The reflection asked for
//! right after a translation then finds that translation's texts and modules. An entry keeps its whole key, the text included, so a lookup can never return a module parsed
//! from other input. Keep refusals and successful parses until the outer scope ends, including across splices.
use super::{LlModule, Rc};
use std::borrow::Cow;
use std::cell::RefCell;
use std::marker::PhantomData;

pub(crate) enum Text<'a> {
    Borrowed(&'a str),
    Shared(Rc<String>),
}

impl std::ops::Deref for Text<'_> {
    type Target = str;

    fn deref(&self) -> &str {
        match self {
            Self::Borrowed(text) => text,
            Self::Shared(text) => text,
        }
    }
}

impl AsRef<str> for Text<'_> {
    fn as_ref(&self) -> &str {
        self
    }
}

pub(crate) fn same_text(a: &str, b: &str) -> bool {
    a.len() == b.len() && (a.as_ptr() == b.as_ptr() || a == b)
}

struct Entry {
    ll: Rc<String>,
    primitive_phi_metadata: bool,
    kern: Option<String>,
    entry_name: Option<String>,
    module: Result<Rc<LlModule>, String>,
}

#[derive(Default)]
struct Cache {
    depth: usize,
    keep: bool,
    /// Left by an earlier scope, and nothing of it was asked for in this one.
    left_over: bool,
    entries: Vec<Entry>,
    texts: Vec<(&'static str, Rc<String>, Rc<String>)>,
}

/// More text than this is not kept for the next scope.
const KEPT_TEXT: usize = 2 << 20;

/// Whether this thread's cache stays until another shader comes.
pub(crate) fn keep_for_next(keep: bool) {
    CACHE.with(|cache| cache.borrow_mut().keep = keep);
}

impl Cache {
    fn empty(&mut self) {
        self.entries.clear();
        self.texts.clear();
        self.left_over = false;
        crate::STAGE_META.with(|cache| cache.borrow_mut().clear());
        crate::meta::forget_static_init_values();
        crate::REFUSED.with(|refused| refused.borrow_mut().clear());
    }

    /// Each text once, however many passes name it.
    fn text_bytes(&self) -> usize {
        let mut texts: Vec<_> = self.texts.iter().flat_map(|(_, input, output)| [input, output]).collect();
        texts.sort_unstable_by_key(|text| Rc::as_ptr(text));
        texts.dedup_by_key(|text| Rc::as_ptr(text));
        texts.iter().map(|text| text.len()).sum()
    }

    fn before_store(&mut self) {
        if self.left_over {
            self.empty();
        }
    }

    // Compare only against live owners. A caller can recycle a String allocation between attempts.
    fn key(&self, ll: &str) -> Rc<String> {
        self.texts.iter().rev().flat_map(|(_, input, output)| [output, input])
            .chain(self.entries.iter().map(|e| &e.ll))
            .find(|text| same_text(text, ll))
            .cloned()
            .unwrap_or_else(|| Rc::new(ll.to_owned()))
    }
}

thread_local! {
    static CACHE: RefCell<Cache> = RefCell::new(Cache::default());
}

/// Held for one translation; `!Send`, because the cache behind it is this thread's.
pub(crate) struct ParseScope {
    _not_send: PhantomData<*const ()>,
}

impl ParseScope {
    pub(crate) fn enter() -> ParseScope {
        CACHE.with(|cache| {
            let mut cache = cache.borrow_mut();
            cache.depth += 1;
            if cache.depth == 1 {
                cache.left_over = !cache.texts.is_empty() || !cache.entries.is_empty();
            }
        });
        ParseScope {
            _not_send: PhantomData,
        }
    }
}

impl Drop for ParseScope {
    fn drop(&mut self) {
        CACHE.with(|cache| {
            let mut cache = cache.borrow_mut();
            cache.depth -= 1;
            if cache.depth == 0 {
                if cache.keep && !std::thread::panicking() && cache.text_bytes() <= KEPT_TEXT {
                    crate::REFUSED.with(|refused| refused.borrow_mut().clear());
                } else {
                    cache.empty();
                }
            }
        });
    }
}

/// Whether a translation's caches are on (a `ParseScope` is held on this thread).
pub(crate) fn is_active() -> bool {
    CACHE.with(|cache| cache.borrow().depth > 0)
}

/// The text as the caches own it, or a copy.
pub(crate) fn kept_text(ll: &str) -> Rc<String> {
    CACHE.with(|cache| cache.borrow().key(ll))
}

pub(super) fn get(
    ll: &str,
    primitive_phi_metadata: bool,
    kern: Option<&str>,
    entry_name: Option<&str>,
) -> Option<Result<Rc<LlModule>, String>> {
    CACHE.with(|cache| {
        let mut cache = cache.borrow_mut();
        let hit = cache
            .entries
            .iter()
            .find(|e| {
                e.primitive_phi_metadata == primitive_phi_metadata
                    && e.kern.as_deref() == kern
                    && e.entry_name.as_deref() == entry_name
                    && same_text(&e.ll, ll)
            })
            .map(|e| e.module.clone());
        cache.left_over &= hit.is_none();
        hit
    })
}

pub(super) fn put(
    ll: &str,
    primitive_phi_metadata: bool,
    kern: Option<String>,
    entry_name: Option<&str>,
    module: &Result<Rc<LlModule>, String>,
) {
    CACHE.with(|cache| {
        let mut cache = cache.borrow_mut();
        if cache.depth == 0 {
            return;
        }
        cache.before_store();
        let ll = cache.key(ll);
        cache.entries.push(Entry {
            ll,
            primitive_phi_metadata,
            kern,
            entry_name: entry_name.map(str::to_owned),
            module: module.clone(),
        });
    });
}

/// `text_pass` for a rewrite of the retry chains, which say None for a text they do not change. Several chains ask for
/// the same rewrite of the same text.
pub(crate) fn rewrite_pass(
    pass: &'static str,
    input: &str,
    run: impl FnOnce(&str) -> Option<String>,
) -> Option<String> {
    let out = text_pass(pass, input, |ll| run(ll).filter(|out| out != ll).map_or(Cow::Borrowed(ll), Cow::Owned));
    (!same_text(&out, input)).then(|| out.to_string())
}

/// A borrowed result denotes the unchanged input. Keep the output allocation for subsequent tiers.
pub(crate) fn text_pass<'a>(
    pass: &'static str,
    input: &'a str,
    run: impl FnOnce(&'a str) -> Cow<'a, str>,
) -> Text<'a> {
    if !is_active() {
        return match run(input) {
            Cow::Borrowed(text) => Text::Borrowed(text),
            Cow::Owned(out) => Text::Shared(Rc::new(out)),
        };
    }
    let hit = CACHE.with(|cache| {
        let mut cache = cache.borrow_mut();
        let hit = cache.texts.iter()
            .find(|(p, key, _)| *p == pass && same_text(key, input))
            .map(|(_, _, out)| Rc::clone(out));
        cache.left_over &= hit.is_none();
        hit
    });
    if let Some(out) = hit {
        return Text::Shared(out);
    }
    let result = run(input);
    CACHE.with(|cache| {
        let mut cache = cache.borrow_mut();
        cache.before_store();
        let key = cache.key(input);
        let out = match result {
            Cow::Borrowed(_) => Rc::clone(&key),
            Cow::Owned(out) => Rc::new(out),
        };
        cache.texts.push((pass, key, Rc::clone(&out)));
        Text::Shared(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const A: &str = "define void @k() {\nentry:\n  ret void\n}\n";
    const B: &str = "define void @j() {\nentry:\n  ret void\n}\n";

    #[test]
    fn a_cached_parse_is_the_parse_of_the_same_text_and_never_of_another() {
        let _scope = ParseScope::enter();
        let a = LlModule::parse(A).unwrap();
        let again = LlModule::parse(A).unwrap();
        assert!(Rc::ptr_eq(&a, &again));
        let mut read_only = Rc::clone(&a);
        read_only.inline_simple_static_initializers();
        read_only.fold_static_initializer_constants();
        read_only.prune_unreachable_function_bodies();
        read_only.inline_ordinary_leaf_helpers();
        assert!(Rc::ptr_eq(&a, &read_only));
        let mut changed = again;
        Rc::make_mut(&mut changed).functions.clear();
        assert_eq!(LlModule::parse(A).unwrap().functions.len(), 1);
        let b = LlModule::parse(B).unwrap();
        assert_ne!(format!("{a:?}"), format!("{b:?}"), "a different text must not be served the cached module");
        assert_eq!(format!("{b:?}"), format!("{:?}", LlModule::parse_inner_uncached(
                B,
                false,
                crate::meta::parse_air_kernel_meta(B).as_ref(),
                crate::meta::entry_name(B, "kernel").as_deref()
            )
            .unwrap()));
    }

    #[test]
    fn retries_share_live_text_but_never_a_reused_address() {
        let _scope = ParseScope::enter();
        let text = text_pass("lower", "input", |_| Cow::Owned(A.to_owned()));
        let a = LlModule::parse(&text).unwrap();
        CACHE.with(|c| assert!(std::ptr::eq(c.borrow().entries[0].ll.as_str(), text.as_ref())));
        let mut reused = A.to_owned();
        {
            let _nested = ParseScope::enter();
            for i in 0..6 {
                LlModule::parse(&format!("{A}; {i}")).unwrap();
            }
        }
        assert!(Rc::ptr_eq(&a, &LlModule::parse(&reused).unwrap()));
        reused.replace_range(13..14, "j");
        assert_eq!(reused, B);
        assert!(!Rc::ptr_eq(&a, &LlModule::parse(&reused).unwrap()));
        let bad = "define void @k() {";
        let error = LlModule::parse(bad).unwrap_err();
        assert_eq!(get(bad, false, None, None).unwrap().unwrap_err(), error);
        assert!(get(bad, true, None, None).is_none());
        assert!(get(bad, false, Some("kernel"), None).is_none());
        assert!(get(bad, false, None, Some("k")).is_none());
    }

    #[test]
    fn nothing_is_cached_outside_a_scope_and_a_scope_leaves_nothing_behind() {
        assert!(!is_active());
        LlModule::parse(A).unwrap();
        assert!(get(A, false, None, None).is_none(), "outside a scope nothing is stored");
        {
            let _scope = ParseScope::enter();
            LlModule::parse(A).unwrap();
            assert!(CACHE.with(|c| !c.borrow().entries.is_empty()), "inside a scope the parse is stored");
        }
        assert!(CACHE.with(|c| c.borrow().entries.is_empty()), "the scope's end empties the cache");
        assert_eq!(
            text_pass("t", "x", |_| Cow::Owned("y".into())).as_ref(),
            "y",
            "outside a scope a text pass runs"
        );
    }

    #[test]
    fn a_kept_cache_serves_the_same_shader_again_and_is_emptied_by_another() {
        std::thread::spawn(|| {
            keep_for_next(true);
            let first = {
                let _scope = ParseScope::enter();
                text_pass("t", A, |_| Cow::Borrowed(A));
                LlModule::parse(A).unwrap()
            };
            {
                let _scope = ParseScope::enter();
                text_pass("t", &A.to_owned(), |_| panic!("kept"));
                assert!(Rc::ptr_eq(&first, &LlModule::parse(A).unwrap()));
                text_pass("u", A, |ll| Cow::Owned(format!("{ll};")));
            }
            assert_eq!(CACHE.with(|c| c.borrow().texts.len()), 2);
            {
                let _scope = ParseScope::enter();
                text_pass("t", B, |_| Cow::Borrowed(B));
                assert_eq!(CACHE.with(|c| (c.borrow().texts.len(), c.borrow().entries.len())), (1, 0));
            }
            assert_eq!(Rc::strong_count(&first), 1, "another shader's store empties the cache");
            {
                let _scope = ParseScope::enter();
                text_pass("large", "x", |_| Cow::Owned("x".repeat(KEPT_TEXT)));
            }
            assert!(CACHE.with(|c| c.borrow().texts.is_empty()), "a large text is not kept");
        })
        .join()
        .unwrap();
    }

    #[test]
    fn a_text_pass_runs_once_per_input_in_a_scope() {
        let _scope = ParseScope::enter();
        let mut runs = 0;
        for _ in 0..3 {
            text_pass("t", "x", |input| {
                runs += 1;
                Cow::Borrowed(input)
            });
        }
        assert_eq!(runs, 1, "the same input ran {runs} times");
        let out = text_pass("t", "z", |input| Cow::Owned(format!("{input}!")));
        assert_eq!(out.as_ref(), "z!", "another input is run, not served");
        let same = text_pass("t", "z", |_| panic!("repeated pass"));
        assert!(std::ptr::eq(out.as_ref(), same.as_ref()));
    }
}

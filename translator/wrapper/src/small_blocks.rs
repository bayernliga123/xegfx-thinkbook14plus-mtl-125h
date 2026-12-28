//! The allocator of this library. A translation makes and drops millions of small strings and vectors, and going to the
//! system for each was a fifth of its time. A translation worker therefore keeps the small blocks it frees and hands them
//! out again; every other thread, the application's own included, uses the system allocator as before. Each block comes from
//! `malloc` with the full size of its class, so any thread may free any block. The worker gives its blocks back when it
//! ends (after 30 idle seconds at the latest), and at the end of a job when it holds more than `KEPT_BYTES`.
use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;

const STEP: usize = 16;
const CLASSES: usize = 64;
const LARGEST: usize = STEP * CLASSES;
const KEPT_BYTES: usize = 8 << 20;

struct Lists {
    on: Cell<bool>,
    bytes: Cell<usize>,
    /// The first free block of each class; a free block's first word is the address of the next.
    first: [Cell<*mut u8>; CLASSES],
}

// Constant and without a destructor: usable at any time in a thread's life and never allocates itself.
thread_local! {
    static LISTS: Lists = const {
        Lists { on: Cell::new(false), bytes: Cell::new(0), first: [const { Cell::new(std::ptr::null_mut()) }; CLASSES] }
    };
}

pub(crate) struct SmallBlocks;

#[global_allocator]
static ALLOCATOR: SmallBlocks = SmallBlocks;

/// The class of a block, or None for one the system handles alone.
#[inline(always)]
fn class(layout: &Layout) -> Option<usize> {
    (layout.size() <= LARGEST && layout.align() <= STEP).then(|| layout.size().saturating_sub(1) / STEP)
}

#[inline(always)]
fn class_layout(class: usize) -> Layout {
    // Safety: a non-zero size below LARGEST and a power of two.
    unsafe { Layout::from_size_align_unchecked((class + 1) * STEP, STEP) }
}

unsafe impl GlobalAlloc for SmallBlocks {
    #[inline]
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let Some(class) = class(&layout) else { return System.alloc(layout) };
        LISTS.with(|lists| {
            let block = lists.first[class].get();
            if block.is_null() {
                return System.alloc(class_layout(class));
            }
            lists.first[class].set(block.cast::<*mut u8>().read());
            lists.bytes.set(lists.bytes.get() - (class + 1) * STEP);
            block
        })
    }

    #[inline]
    unsafe fn dealloc(&self, block: *mut u8, layout: Layout) {
        let Some(class) = class(&layout) else { return System.dealloc(block, layout) };
        LISTS.with(|lists| {
            if !lists.on.get() {
                return System.dealloc(block, class_layout(class));
            }
            block.cast::<*mut u8>().write(lists.first[class].get());
            lists.first[class].set(block);
            lists.bytes.set(lists.bytes.get() + (class + 1) * STEP);
        })
    }

    #[inline]
    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        if class(&layout).is_none() {
            return System.alloc_zeroed(layout);
        }
        let block = self.alloc(layout);
        if !block.is_null() {
            block.write_bytes(0, layout.size());
        }
        block
    }

    #[inline]
    unsafe fn realloc(&self, block: *mut u8, layout: Layout, size: usize) -> *mut u8 {
        // Safety: the caller promises that `size` fits the alignment.
        let wanted = Layout::from_size_align_unchecked(size, layout.align());
        match (class(&layout), class(&wanted)) {
            (None, None) => System.realloc(block, layout, size),
            (Some(old), Some(new)) if old == new => block,
            _ => {
                let moved = self.alloc(wanted);
                if !moved.is_null() {
                    std::ptr::copy_nonoverlapping(block, moved, layout.size().min(size));
                    self.dealloc(block, layout);
                }
                moved
            }
        }
    }
}

/// While it lives, this thread keeps the small blocks it frees.
pub(crate) struct Keeping;

impl Keeping {
    pub(crate) fn start() -> Self {
        LISTS.with(|lists| lists.on.set(true));
        Keeping
    }

    /// Between two jobs: a large translation's blocks are not held for the next small one.
    pub(crate) fn trim(&self) {
        if LISTS.with(|lists| lists.bytes.get()) > KEPT_BYTES {
            give_back();
        }
    }
}

impl Drop for Keeping {
    fn drop(&mut self) {
        LISTS.with(|lists| lists.on.set(false));
        give_back();
    }
}

fn give_back() {
    LISTS.with(|lists| {
        for (class, first) in lists.first.iter().enumerate() {
            let mut block = first.replace(std::ptr::null_mut());
            while !block.is_null() {
                // Safety: every block in the list came from `alloc` for this class, and its first word is the next block.
                unsafe {
                    let next = block.cast::<*mut u8>().read();
                    System.dealloc(block, class_layout(class));
                    block = next;
                }
            }
        }
        lists.bytes.set(0);
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn blocks_keep_their_contents_across_sizes_and_threads_and_a_worker_gives_all_back() {
        let made: Vec<Vec<u8>> = std::thread::spawn(|| {
            let keeping = Keeping::start();
            let mut kept = Vec::new();
            for round in 0..200usize {
                let mut grown = Vec::new();
                for i in 0..round * 13 {
                    grown.push((i * 7 + round) as u8);
                }
                grown.shrink_to_fit();
                assert!(grown.iter().enumerate().all(|(i, b)| *b == (i * 7 + round) as u8));
                assert!(vec![0u8; round * 9].iter().all(|b| *b == 0), "a reused block is cleared");
                if round % 3 == 0 {
                    kept.push(grown);
                }
            }
            assert!(LISTS.with(|l| l.bytes.get()) > 0);
            drop((0..KEPT_BYTES / 512).map(|_| Vec::<u8>::with_capacity(1000)).collect::<Vec<_>>());
            keeping.trim();
            assert_eq!(LISTS.with(|l| l.bytes.get()), 0, "too much is given back between jobs");
            drop(vec![1u8; 40]);
            drop(keeping);
            assert_eq!(LISTS.with(|l| (l.bytes.get(), l.first.iter().all(|f| f.get().is_null()))), (0, true));
            kept
        })
        .join()
        .unwrap();
        // freed here, on a thread that keeps nothing
        for (k, block) in made.iter().enumerate() {
            assert!(block.iter().enumerate().all(|(i, b)| *b == (i * 7 + k * 3) as u8));
        }
        drop(made);
        assert_eq!(LISTS.with(|l| l.bytes.get()), 0);
    }
}

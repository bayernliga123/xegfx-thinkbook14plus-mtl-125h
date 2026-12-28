//! A pointer the emitter cannot model is a private zero. Nothing may be read from it or written to it.
use super::packed_access::run_thread;
use super::*;
use crate::passes::Stage;

macro_rules! fixture {
    ($name:literal) => {
        include_str!(concat!("../../../tests/fixtures/pointers/placeholder-", $name, ".ll"))
    };
}

/// The driver's path, with the retry that puts the helpers back into their caller.
fn compile(ll: &str) -> Result<Vec<u8>, String> {
    crate::translate_native_no_retry_constructed_with_options(ll, Stage::Kernel, Default::default())
}

/// What the driver does with such a refusal: put the helpers back into their caller and translate again.
fn translate(ll: &str) -> Module {
    let spv = compile(ll).unwrap_or_else(|err| {
        assert!(err.contains("an unmodeled pointer placeholder"), "{err}");
        let inlined = crate::inline_and_forward_object_fields(ll).expect("helpers to inline");
        compile(&inlined).expect("translate inlined")
    });
    load_bytes(&spv).expect("load spv")
}

fn pattern(buffer: u32, byte: usize) -> u8 {
    (byte * 37 + 11 + buffer as usize * 101) as u8
}

#[test]
fn an_access_through_a_placeholder_is_refused() {
    for (name, ll) in [
        ("load from a two-return helper", fixture!("two-returns")),
        ("coherent store", fixture!("coherent-store")),
        ("coherent load", fixture!("coherent-load")),
        ("load through copies of a placeholder", fixture!("copied")),
    ] {
        let err = compile(ll).expect_err(name);
        assert!(err.contains("an unmodeled pointer placeholder"), "{name}: {err}");
    }
}

#[test]
fn a_helper_store_through_a_byte_pointer_reaches_the_array() {
    let buffers = run_thread(&translate(fixture!("byte-store")), 0, &pattern).0;
    assert_eq!(buffers[2][..4], 1234567u32.to_le_bytes());
}

#[test]
fn a_helper_reload_reads_the_pointer_stored_before_the_call() {
    let buffers = run_thread(&translate(fixture!("slot-reload")), 0, &pattern).0;
    let expected: Vec<u8> = (4..8).map(|byte| pattern(1, byte)).collect();
    assert_eq!(buffers[2][..4], expected[..]);
}

#[test]
fn a_store_through_a_swapped_slot_is_not_written_to_a_private_variable() {
    let m = translate(fixture!("swapped-slots"));
    let private: HashSet<Word> = m
        .types_global_values
        .iter()
        .filter(|i| i.class.opcode == Op::Variable)
        .filter(|i| i.operands.first() == Some(&Operand::StorageClass(StorageClass::Private)))
        .filter_map(|i| i.result_id)
        .collect();
    let stores: Vec<_> = m.all_inst_iter().filter(|i| i.class.opcode == Op::Store).collect();
    assert!(!stores.is_empty());
    for store in stores {
        let Operand::IdRef(pointer) = store.operands[0] else { panic!("store without a pointer") };
        assert!(!private.contains(&pointer), "a store into a placeholder");
    }
}

#[test]
fn a_load_that_only_feeds_unread_values_may_go() {
    compile(fixture!("dead-load")).expect("nothing reads the loaded value");
}

// what the driver does next with such a refusal: translate without the blocks that cannot run
#[test]
fn an_access_that_cannot_run_does_not_refuse_the_retry() {
    for (name, ll) in [
        ("undefined constant", fixture!("fc-undefined")),
        ("constant without a value", fixture!("fc-value")),
        ("null test in a helper", fixture!("null-helper")),
        ("null test", fixture!("null-load")),
    ] {
        compile(ll).expect_err(name);
        let inlined = crate::inline_and_forward_object_fields(ll);
        let ll = inlined.as_deref().unwrap_or(ll);
        crate::with_dead_branches_removed(true, || compile(ll)).unwrap_or_else(|err| panic!("{name}: {err}"));
    }
}

// the specialization-constant module keeps every branch on a constant, whose value comes later
#[test]
fn a_branch_on_a_constant_still_open_keeps_the_refusal() {
    for ll in [fixture!("fc-undefined"), fixture!("fc-value")] {
        crate::with_dead_branches_removed(false, || compile(ll)).expect_err("the block can run");
    }
}

// `select(c, p, null)` over a merge that stands on a placeholder took the placeholder's "never null"
#[test]
fn a_null_arm_of_a_merged_pointer_still_tests_as_null() {
    // %d is bit 1 of the thread, %c bit 0
    for (ll, is_null) in [
        (fixture!("null-arm"), (|i| i & 2 != 0) as fn(u64) -> bool),
        (fixture!("null-arm-phi"), |i| i & 1 != 0 && i & 2 == 0),
    ] {
        let m = translate(ll);
        for i in 0..4 {
            let buffers = run_thread(&m, i, &pattern).0;
            assert_eq!(buffers[2][..4], u32::from(!is_null(i)).to_le_bytes(), "thread {i}");
        }
    }
}

#[test]
fn a_pointer_phi_of_constant_elements_walks_with_the_same_index_width() {
    // the phi merges `&g[10]` and `&g[1]`; its element number meets a run-time one in a difference and a select
    translate(include_str!("../../../tests/fixtures/pointers/walk-phi-constants.ll"));
}

#[test]
fn a_kernel_that_writes_only_when_a_constant_is_defined_translates_without_it() {
    let ll = include_str!("../../../tests/fixtures/pointers/dead-only-write.ll");
    compile(ll).expect("Metal creates this pipeline and writes nothing");
    // a constant that is read and never asked about still has to be supplied
    let read = ll.replace(
        "%on = call i1 @air.is_function_constant_defined(ptr addrspace(2) @flag.MTL_FC_INIT_0_b)",
        "%v = load i8, ptr addrspace(2) @flag.MTL_FC_INIT_0_b\n  %on = icmp ne i8 %v, 0",
    );
    let err = compile(&read).expect_err("no value for a constant that is read");
    assert!(err.contains("no write survived folding"), "{err}");
}

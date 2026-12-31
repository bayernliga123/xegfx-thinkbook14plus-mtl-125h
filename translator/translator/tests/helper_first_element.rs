//! `f(records)` for `uint f(thread S1 *p, ...)`: the helper gets the address of the array, which is the address of its first
//! record. Newer LLVM hands over the array itself, without a step to `records[0]`. The helper's `p->m3` must then still be
//! member 3 of the first record: it became record 3 of the array.
//! The same step is missing in `g->m3` of a kernel's argument `threadgroup S1 *g`, which becomes an array of records: such
//! kernels were refused. `constant uint2 (*k)[4]` and `(*k)[3][4]` were refused too. In rows, `threadgroup uint (*g)[4]`, `g[1][0]` was read as `g[0][1]`.
use metal2vulkan::passes::Stage;
use metal2vulkan::{disassemble, numbered_pointer_retry, translate_sanitized_native};

mod support;
use support::Val;

/// `o[0..4]` of a kernel of tests/fixtures/helper_first_element with `b[i] = 100 + i` and `c = 7`.
fn results(kernel: &str, ll: &str) -> Vec<u64> {
    let dir = std::env::temp_dir().join(format!("m2v_helper_first_element_{kernel}_{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let translate = |ll: &str| translate_sanitized_native(ll, Stage::Kernel, &dir);
    let asm = disassemble(&numbered_pointer_retry(ll, translate(ll), translate).unwrap()).unwrap();
    let read = |_, binding, path: &[u64]| if binding == 2 { Val::Int(7) } else { Val::Int(100 + path.last().unwrap()) };
    let mut stores: Vec<_> = support::run(&asm, &|_| Val::List(vec![Val::Int(0); 3]), &read)
        .into_iter()
        .map(|(_, path, value)| (*path.last().unwrap(), value.int()))
        .collect();
    stores.sort_unstable();
    assert_eq!(stores.iter().map(|s| s.0).collect::<Vec<_>>(), [0, 1, 2, 3], "{asm}");
    stores.into_iter().map(|s| s.1).collect()
}

macro_rules! kernels {
    ($($name:ident $file:literal $want:expr;)*) => {$(
        #[test]
        fn $name() {
            assert_eq!(results($file, include_str!(concat!("fixtures/helper_first_element/", $file, ".ll"))), $want);
        }
    )*};
}

kernels! {
    a_helper_reads_and_writes_the_first_record "q1" [3417, 1804, 107, 104];
    the_first_and_the_second_record "q2" [3417, 3480, 1804, 2061];
    the_first_record_and_one_chosen_at_run_time "q3" [3417, 3480, 1804, 2061];
    a_record_that_is_the_first_member_of_the_array_s_records "q4" [3417, 1913, 107, 108];
    a_helper_whose_record_opens_with_an_array "q5" [304, 110, 107, 102];
    the_first_record_of_a_threadgroup_argument "t1" [103, 106, 7, 206];
    a_helper_that_gets_a_threadgroup_argument "t2" [410, 110, 410, 117];
    a_helper_that_gets_rows_of_a_threadgroup_argument "t3" [615, 18, 115, 206];
    threadgroup_records_as_bytes_that_a_private_helper_makes "t6" [7, 101, 105, 106];
    a_vector_of_bytes_in_a_threadgroup_record "t4" [104, 212, 109, 106];
    rows_of_records_whose_metadata_names_only_the_record "t5" [102, 103, 314, 108];
}

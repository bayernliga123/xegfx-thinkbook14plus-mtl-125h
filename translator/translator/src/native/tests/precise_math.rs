use crate::passes::{Stage, TransformOptions};
use crate::{disassemble, translate_native_no_retry_constructed_with_options};

fn kernel(body: &str) -> String {
    let source = format!(
        r#"target triple = "air64_v28-apple-macosx26.5.0"

define void @k(ptr addrspace(1) %p, ptr addrspace(1) %h) {{
entry:
  %x = load float, ptr addrspace(1) %p
  %hx = load half, ptr addrspace(1) %h
{body}
  ret void
}}

declare float @air.sqrt.f32(float)
declare float @air.exp.f32(float)
declare float @air.fast_exp.f32(float)
declare float @air.fract.f32(float)
declare half @air.asin.f16(half)
declare float @air.fmod.f32(float, float)
declare float @air.fast_fmod.f32(float, float)
declare half @air.ldexp.f16(half, i32)

!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !4}}
!3 = !{{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"float", !"air.arg_name", !"p"}}
!4 = !{{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 2, !"air.arg_type_align_size", i32 2, !"air.arg_type_name", !"half", !"air.arg_name", !"h"}}
"#
    );
    let spv = translate_native_no_retry_constructed_with_options(
        &source,
        Stage::Kernel,
        TransformOptions::default(),
    )
    .expect("a kernel calling math functions translates");
    disassemble(&spv).expect("disassemble")
}

/// Mesa folds an undecorated fma(x, y, -(x * y)) to zero, and the residual of sqrt and exp with it.
#[test]
fn residuals_of_precise_functions_are_not_contracted() {
    for name in ["sqrt", "exp"] {
        let asm = kernel(&format!(
            "  %v = call float @air.{name}.f32(float %x)\n  store float %v, ptr addrspace(1) %p"
        ));
        let fused: Vec<&str> = asm
            .lines()
            .filter(|line| line.contains(" Fma "))
            .map(|line| line.split_whitespace().next().unwrap())
            .collect();
        assert!(!fused.is_empty(), "no Fma:\n{asm}");
        for id in fused {
            let decoration = format!("OpDecorate {id} NoContraction");
            assert!(
                asm.lines().any(|line| line.trim() == decoration),
                "{name}: {id} may be contracted:\n{asm}"
            );
        }
    }
}

/// The GPU's FRC of x in [-1, 0) is not rounded to nearest, so x + 1 is taken there.
#[test]
fn precise_fract_adds_one_below_zero() {
    let asm = kernel(
        "  %v = call float @air.fract.f32(float %x)\n  store float %v, ptr addrspace(1) %p",
    );
    assert!(asm.contains("OpFAdd"), "{asm}");
}

/// The GPU's asin gives 0 for NaN.
#[test]
fn precise_half_asin_is_not_the_gpu_instruction() {
    let asm = kernel(
        "  %v = call half @air.asin.f16(half %hx)\n  store half %v, ptr addrspace(1) %h",
    );
    assert!(!asm.contains(" Asin "), "{asm}");
}

#[test]
fn fast_functions_stay_the_gpu_instructions() {
    let asm = kernel(
        "  %v = call float @air.fast_exp.f32(float %x)\n  store float %v, ptr addrspace(1) %p",
    );
    assert!(asm.contains(" Exp "), "{asm}");
    assert!(!asm.contains("NoContraction"), "{asm}");
}

/// Mesa's x - y*trunc(x/y) keeps the rounding errors of the quotient and of the product.
#[test]
fn precise_fmod_takes_the_remainder_with_fma() {
    let body = |name: &str| {
        format!(
            "  %v = call float @air.{name}.f32(float %x, float 3.000000e+00)\n  store float %v, ptr addrspace(1) %p"
        )
    };
    assert!(kernel(&body("fmod")).contains(" Fma "));
    assert!(!kernel(&body("fast_fmod")).contains(" Fma "));
}

/// ldexp(inf, -66) was NaN: the half power of two is 0.
#[test]
fn precise_half_ldexp_is_taken_in_float() {
    let asm = kernel(
        "  %v = call half @air.ldexp.f16(half %hx, i32 -66)\n  store half %v, ptr addrspace(1) %h",
    );
    let ldexp = asm.lines().find(|line| line.contains(" Ldexp ")).expect(&asm);
    let ty = ldexp.split_whitespace().nth(3).unwrap();
    assert!(asm.contains(&format!("{ty} = OpTypeFloat 32")), "{asm}");
}

/// Half math has no fast_ spelling: a `call fast` must translate as it did before.
#[test]
fn fast_half_calls_stay_the_gpu_instructions() {
    let asm = kernel(
        "  %v = call fast half @air.asin.f16(half %hx)\n  store half %v, ptr addrspace(1) %h",
    );
    assert!(asm.contains(" Asin "), "{asm}");
}

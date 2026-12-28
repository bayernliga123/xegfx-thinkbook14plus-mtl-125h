//! A compute pipeline's `[[stage_in]]` attributes are read from the buffer by the stride, offset and format of its stage-input
//! descriptor. The translator used to read each member as an array of its own type at its natural size, so a float3 attribute
//! in a 12-byte stride came out misaligned from the second element on (189 of 192 components wrong in a copy test), and a
//! struct with several attributes needed one buffer per member instead of the one the application bound.
use metal2vulkan::passes::{
    KernelStageIn, StageInAttribute, StageInFormat, StageInLayout, StageInStep, Stage, TransformOptions,
};
use metal2vulkan::{disassemble, translate_native_no_retry_constructed_with_options};

mod support;
use support::Val;

const KERNEL: &str = include_str!("fixtures/gl/kernel_stage_in_three_attributes.ll");

fn layout(stride: u32, offsets: [u32; 3]) -> KernelStageIn {
    let mut s = KernelStageIn::default();
    s.attributes[0] = Some(StageInAttribute { attribute: 0, buffer_index: 1, offset: offsets[0], format: StageInFormat::from_metal(30).unwrap() });
    s.attributes[1] = Some(StageInAttribute { attribute: 1, buffer_index: 1, offset: offsets[1], format: StageInFormat::from_metal(9).unwrap() });
    s.attributes[2] = Some(StageInAttribute { attribute: 2, buffer_index: 1, offset: offsets[2], format: StageInFormat::from_metal(29).unwrap() });
    s.layouts[0] = Some(StageInLayout { buffer_index: 1, stride, step: StageInStep::GridX, rate: 1 });
    s
}

fn translate(stage_in: KernelStageIn) -> Result<Vec<u8>, String> {
    translate_native_no_retry_constructed_with_options(
        KERNEL,
        Stage::Kernel,
        TransformOptions { kernel_stage_in: stage_in, ..TransformOptions::default() },
    )
}

fn spirv_val(spv: &[u8]) {
    let out = std::process::Command::new("spirv-val")
        .args(["--target-env", "vulkan1.2", "-"])
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped())
        .spawn()
        .and_then(|mut c| {
            use std::io::Write;
            c.stdin.take().unwrap().write_all(spv)?;
            c.wait_with_output()
        });
    if let Ok(out) = out {
        assert!(out.status.success(), "spirv-val: {}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
    }
}

/// Runs the kernel for every element of a buffer that ends with the last attribute byte and compares with the bytes put there.
/// The kernel stores p + c.xyz + (uv, 0); the three attributes have different magnitudes, so none can stand in for another.
fn reads_every_element(stride: u32, offsets: [u32; 3]) {
    let label = format!("stride {stride}, offsets {offsets:?}");
    let spv = translate(layout(stride, offsets)).unwrap_or_else(|e| panic!("{label}: {e}"));
    spirv_val(&spv);
    let asm = disassemble(&spv).expect("disassemble");
    // the kernel's own output array, and one runtime array of 32-bit words for all three attributes
    assert_eq!(asm.matches("OpTypeRuntimeArray").count(), 2, "{label}:\n{asm}");
    const ELEMENTS: usize = 6;
    let p = |i: usize, k: usize| (64 * (3 * i + k + 1)) as f32;
    let c = |i: usize, k: usize| (17 + 40 * i + 9 * k) as u8;
    let uv = |i: usize, k: usize| (2 * (2 * i + k + 1)) as f32;
    let end = (offsets[0] + 12).max(offsets[1] + 4).max(offsets[2] + 8) as usize;
    let mut bytes = vec![0xA5u8; (ELEMENTS - 1) * stride as usize + end];
    for i in 0..ELEMENTS {
        let at = |a: usize| i * stride as usize + offsets[a] as usize;
        for k in 0..3 { bytes[at(0) + 4 * k..][..4].copy_from_slice(&p(i, k).to_le_bytes()); }
        for k in 0..4 { bytes[at(1) + k] = c(i, k); }
        for k in 0..2 { bytes[at(2) + 4 * k..][..4].copy_from_slice(&uv(i, k).to_le_bytes()); }
    }
    for i in 0..ELEMENTS {
        let stores = support::run(
            &asm,
            &|name| {
                assert_eq!(name, "BuiltIn GlobalInvocationId");
                Val::List([i as u64, 0, 0].map(Val::Int).to_vec())
            },
            &|set, binding, path| {
                assert_eq!((set, binding, path[0]), (0, 1, 0), "all attributes come from buffer 1");
                // what lies behind the end of the buffer is garbage and must not reach the result
                let byte = |k: usize| bytes.get(path[1] as usize * 4 + k).copied().unwrap_or(0xEE);
                Val::Int(u32::from_le_bytes([byte(0), byte(1), byte(2), byte(3)]).into())
            },
        );
        assert_eq!(stores.len(), 3, "{label}");
        for (k, (binding, path, value)) in stores.iter().enumerate() {
            assert_eq!((*binding, path.as_slice()), (0, &[0, i as u64, k as u64][..]), "{label}");
            let want = p(i, k) + f32::from(c(i, k)) / 255.0 + if k < 2 { uv(i, k) } else { 0.0 };
            assert!((value.float() - want).abs() < 1e-3, "{label}: element {i} lane {k} is {}, not {want}\n{asm}", value.float());
        }
    }
}

#[test]
fn three_attributes_in_one_24_byte_stride_are_read_from_one_buffer_by_the_descriptor() {
    reads_every_element(24, [0, 12, 16]);
}

#[test]
fn a_12_byte_stride_changes_the_element_step_and_nothing_else() {
    let wide = translate(layout(24, [0, 12, 16])).unwrap();
    let narrow = translate(layout(12, [0, 0, 0])).unwrap_or_else(|e| panic!("{e}"));
    assert_ne!(wide, narrow, "the stride is part of the module");
    let asm = disassemble(&narrow).unwrap();
    assert!(asm.contains("  3\n") && asm.contains("OpIMul"), "a 12-byte stride steps three words per element:\n{asm}");
    spirv_val(&narrow);
}

#[test]
fn a_stride_or_offset_that_is_not_a_whole_number_of_words_is_read_from_the_right_bytes() {
    // packed: 12 bytes of float3, 4 of uchar4 and 8 of float2 that begin inside a word
    reads_every_element(26, [0, 12, 18]);
    reads_every_element(25, [0, 12, 17]);
    reads_every_element(27, [2, 14, 18]);
    reads_every_element(27, [1, 23, 13]);
}

#[test]
fn attributes_that_overlap_in_a_22_byte_stride_are_read_where_the_descriptor_puts_them() {
    // offset 16 + 8 bytes is more than the stride: uv runs into the next element, which the shared bytes must show
    let spv = translate(layout(22, [0, 12, 16])).unwrap_or_else(|e| panic!("{e}"));
    spirv_val(&spv);
    let asm = disassemble(&spv).expect("disassemble");
    let bytes: Vec<u8> = (0..160u32).map(|n| if n % 2 == 0 { 0x40 + (n / 2 % 8) as u8 } else { 0x41 }).collect();
    let float = |at: usize| f32::from_le_bytes(bytes[at..at + 4].try_into().unwrap());
    for i in 0..5usize {
        let stores = support::run(
            &asm,
            &|_| Val::List([i as u64, 0, 0].map(Val::Int).to_vec()),
            &|_, _, path| Val::Int(u32::from_le_bytes(bytes[path[1] as usize * 4..][..4].try_into().unwrap()).into()),
        );
        for (k, (_, _, value)) in stores.iter().enumerate() {
            let at = 22 * i;
            let sum = f32::from(bytes[at + 12 + k]) / 255.0 + float(at + 4 * k);
            let want = sum + if k < 2 { float(at + 16 + 4 * k) } else { 0.0 };
            assert_eq!(value.float(), want, "element {i} lane {k}\n{asm}");
        }
    }
}

#[test]
fn without_a_descriptor_the_old_layout_stays() {
    let spv = translate(KernelStageIn::default()).unwrap_or_else(|e| panic!("{e}"));
    let asm = disassemble(&spv).unwrap();
    assert!(asm.matches("OpTypeRuntimeArray").count() >= 4, "one array per member and the output as before:\n{asm}");
}

// The shape of a stage_in copy test over a packed float3 attribute (one attribute, no padding): the case that read 189 of
// 192 components wrong before the descriptor was honoured. The element step must follow the descriptor's stride, not the
// natural size of the attribute's type.
const ONE_FLOAT3: &str = include_str!("fixtures/gl/kernel_stage_in_one_float3.ll");

fn one_float3(stride: u32) -> Result<Vec<u8>, String> {
    let mut s = KernelStageIn::default();
    s.attributes[0] = Some(StageInAttribute { attribute: 0, buffer_index: 1, offset: 0, format: StageInFormat::from_metal(30).unwrap() });
    s.layouts[0] = Some(StageInLayout { buffer_index: 1, stride, step: StageInStep::GridX, rate: 1 });
    translate_native_no_retry_constructed_with_options(
        ONE_FLOAT3,
        Stage::Kernel,
        TransformOptions { kernel_stage_in: s, ..TransformOptions::default() },
    )
}

#[test]
fn one_float3_in_a_12_byte_stride_is_read_three_words_per_element_from_one_buffer() {
    let spv = one_float3(12).unwrap_or_else(|e| panic!("the layout must translate: {e}"));
    let asm = disassemble(&spv).expect("disassemble");
    // the kernel's output array plus one runtime array of words for the attribute buffer, and no unpack for a float attribute
    assert_eq!(asm.matches("OpTypeRuntimeArray").count(), 2, "{asm}");
    assert!(asm.contains("OpIMul") && asm.contains("  3\n"), "a 12-byte stride steps three words per element:\n{asm}");
    assert!(!asm.contains("UnpackUnorm4x8"), "{asm}");
    spirv_val(&spv);
}

#[test]
fn the_same_float3_in_a_16_byte_stride_steps_four_words_and_is_a_different_module() {
    let packed = one_float3(12).unwrap();
    let padded = one_float3(16).unwrap_or_else(|e| panic!("{e}"));
    assert_ne!(packed, padded, "the stride is part of the module");
    let asm = disassemble(&padded).unwrap();
    assert!(asm.contains("OpIMul") && asm.contains("  4\n"), "a 16-byte stride steps four words per element:\n{asm}");
    spirv_val(&padded);
}

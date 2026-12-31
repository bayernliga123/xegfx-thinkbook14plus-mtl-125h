use crate::float16::f32_to_f16_bits;
use crate::passes::access::*;
use crate::passes::air_calls::conversions::is_i1_type_token;
use crate::passes::resources::rewrites::{
    rewrite_private_pointer_atomics, rewrite_private_zero_root_loads,
};
use crate::passes::value_result_type;
use crate::spirv_module::Operand;
use crate::spirv_module::{Block, Function, Instruction, Module, ModuleHeader};
use spirv::{Decoration, FunctionControl, Op, StorageClass};

fn ctx_state(ctx: &crate::passes::Ctx) -> String {
    format!(
        "{:?}",
        (
            &ctx.module.functions,
            &ctx.module.types_global_values,
            &ctx.module.annotations,
            &ctx.new_globals,
        )
    )
}

fn run_idempotent(ctx: &mut crate::passes::Ctx, mut pass: impl FnMut(&mut crate::passes::Ctx)) {
    pass(ctx);
    let after_first = ctx_state(ctx);
    pass(ctx);
    assert_eq!(
        after_first,
        ctx_state(ctx),
        "pass is not idempotent: a second run mutated the module"
    );
}

#[test]
fn i1_token_detection() {
    assert!(is_i1_type_token("i1"));
    assert!(is_i1_type_token("v3i1"));
    assert!(!is_i1_type_token("v2i16"));
    assert!(!is_i1_type_token("i12"));
    assert!(!is_i1_type_token("f32"));
    assert!(!is_i1_type_token("i32"));
}

#[test]
fn f16_encoding() {
    assert_eq!(f32_to_f16_bits(0.0), 0x0000);
    assert_eq!(f32_to_f16_bits(1.0), 0x3c00);
}

#[test]
fn remap_word_index_to_struct_member_rewrites_oob_word_to_member() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let float = 2;
    let v4float = 3;
    let struct_inner = 4;
    let struct_outer = 5;
    let ptr_sb_outer = 6;
    let ptr_sb_uint = 7;
    let buf = 8;
    let uint_0 = 9;
    let uint_10 = 10;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeVector,
            None,
            Some(v4float),
            vec![Operand::IdRef(float), Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(struct_inner),
            vec![
                Operand::IdRef(v4float),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(struct_outer),
            vec![
                Operand::IdRef(struct_inner),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_outer),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(struct_outer),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_uint),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_sb_outer),
            Some(buf),
            vec![Operand::StorageClass(StorageClass::StorageBuffer)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_10),
            vec![Operand::LiteralBit32(10)],
        ),
    ];

    let offsets = [0u32, 16, 20, 24, 28, 32, 36, 40];
    for (m, off) in offsets.iter().enumerate() {
        module.annotations.push(Instruction::new(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(struct_inner),
                Operand::LiteralBit32(m as u32),
                Operand::Decoration(Decoration::Offset),
                Operand::LiteralBit32(*off),
            ],
        ));
    }

    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::InBoundsAccessChain,
                Some(ptr_sb_uint),
                Some(60),
                vec![
                    Operand::IdRef(buf),
                    Operand::IdRef(uint_0),
                    Operand::IdRef(uint_10),
                ],
            )],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| remap_word_index_to_struct_member(c, 0));

    let chain = &ctx.module.functions[0].blocks[0].instructions[0];
    let Some(Operand::IdRef(last)) = chain.operands.last() else {
        panic!("chain lost its trailing index");
    };
    let cval = ctx
        .new_globals
        .iter()
        .chain(ctx.module.types_global_values.iter())
        .find(|g| g.result_id == Some(*last) && g.class.opcode == Op::Constant)
        .and_then(|g| match g.operands.first() {
            Some(Operand::LiteralBit32(v)) => Some(*v),
            _ => None,
        });
    assert_eq!(
        cval,
        Some(7),
        "word index 10 should remap to member index 7"
    );
}

#[test]
fn remap_overflow_word_index_collapses_to_outer_sibling_member() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let float = 2;
    let v4float = 3;
    let struct_inner = 4;
    let struct_outer = 5;
    let ptr_sb_outer = 6;
    let ptr_sb_uint = 7;
    let buf = 8;
    let uint_0 = 9;
    let uint_14 = 10;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeVector,
            None,
            Some(v4float),
            vec![Operand::IdRef(float), Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(struct_inner),
            vec![
                Operand::IdRef(v4float),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(struct_outer),
            vec![
                Operand::IdRef(struct_inner),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_outer),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(struct_outer),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_uint),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_sb_outer),
            Some(buf),
            vec![Operand::StorageClass(StorageClass::StorageBuffer)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_14),
            vec![Operand::LiteralBit32(14)],
        ),
    ];

    let inner_offsets = [0u32, 16, 20, 24, 28, 32, 36, 40];
    for (m, off) in inner_offsets.iter().enumerate() {
        module.annotations.push(Instruction::new(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(struct_inner),
                Operand::LiteralBit32(m as u32),
                Operand::Decoration(Decoration::Offset),
                Operand::LiteralBit32(*off),
            ],
        ));
    }
    let outer_offsets = [0u32, 48, 52, 56];
    for (m, off) in outer_offsets.iter().enumerate() {
        module.annotations.push(Instruction::new(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(struct_outer),
                Operand::LiteralBit32(m as u32),
                Operand::Decoration(Decoration::Offset),
                Operand::LiteralBit32(*off),
            ],
        ));
    }

    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::InBoundsAccessChain,
                Some(ptr_sb_uint),
                Some(60),
                vec![
                    Operand::IdRef(buf),
                    Operand::IdRef(uint_0),
                    Operand::IdRef(uint_14),
                ],
            )],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| {
        remap_overflow_word_index_to_outer_member(c, 0)
    });

    let chain = &ctx.module.functions[0].blocks[0].instructions[0];
    assert_eq!(
        chain.operands.len(),
        2,
        "chain should collapse to base + single member index"
    );
    let Some(Operand::IdRef(last)) = chain.operands.last() else {
        panic!("chain lost its trailing index");
    };
    let cval = ctx
        .new_globals
        .iter()
        .chain(ctx.module.types_global_values.iter())
        .find(|g| g.result_id == Some(*last) && g.class.opcode == Op::Constant)
        .and_then(|g| match g.operands.first() {
            Some(Operand::LiteralBit32(v)) => Some(*v),
            _ => None,
        });
    assert_eq!(
        cval,
        Some(3),
        "byte 56 (word 14) should collapse to outer member index 3"
    );
}

#[test]
fn remodel_workgroup_flatword_aggregate_flattens_to_uint_array() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let elem = 2;
    let arr = 3;
    let ptr_wg_arr = 4;
    let ptr_wg_elem = 5;
    let wgvar = 6;
    let uint_1 = 7;
    let uint_2 = 8;
    let arr_len = 9;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(elem),
            vec![Operand::IdRef(uint), Operand::IdRef(uint)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(arr_len),
            vec![Operand::LiteralBit32(3)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(arr),
            vec![Operand::IdRef(elem), Operand::IdRef(arr_len)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_wg_arr),
            vec![
                Operand::StorageClass(StorageClass::Workgroup),
                Operand::IdRef(arr),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_wg_elem),
            vec![
                Operand::StorageClass(StorageClass::Workgroup),
                Operand::IdRef(elem),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_wg_arr),
            Some(wgvar),
            vec![Operand::StorageClass(StorageClass::Workgroup)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_1),
            vec![Operand::LiteralBit32(1)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_2),
            vec![Operand::LiteralBit32(2)],
        ),
    ];

    let param = 20;
    let mul = 21;
    let word = 22;
    let chain = 23;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![Instruction::new(
            Op::FunctionParameter,
            Some(uint),
            Some(param),
            vec![],
        )],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::IMul,
                    Some(uint),
                    Some(mul),
                    vec![Operand::IdRef(param), Operand::IdRef(uint_2)],
                ),
                Instruction::new(
                    Op::IAdd,
                    Some(uint),
                    Some(word),
                    vec![Operand::IdRef(uint_1), Operand::IdRef(mul)],
                ),
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_wg_elem),
                    Some(chain),
                    vec![Operand::IdRef(wgvar), Operand::IdRef(word)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(chain), Operand::IdRef(param)],
                ),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    remodel_workgroup_flatword_aggregate(&mut ctx, 0);

    let all_globals: Vec<&Instruction> = ctx
        .new_globals
        .iter()
        .chain(ctx.module.types_global_values.iter())
        .collect();
    let pointee_of = |ptr: u32| -> Option<u32> {
        all_globals.iter().find_map(|g| {
            if g.result_id == Some(ptr) && g.class.opcode == Op::TypePointer {
                match g.operands.get(1) {
                    Some(Operand::IdRef(p)) => Some(*p),
                    _ => None,
                }
            } else {
                None
            }
        })
    };
    let chain_inst = &ctx.module.functions[0].blocks[0].instructions[2];
    let chain_ptr = chain_inst.result_type.expect("chain has a result type");
    assert_eq!(
        pointee_of(chain_ptr),
        Some(uint),
        "chain result must point at uint after remodel"
    );
    let var_inst = all_globals
        .iter()
        .find(|g| g.class.opcode == Op::Variable && g.result_id == Some(wgvar))
        .expect("variable still present");
    let var_arr = pointee_of(var_inst.result_type.unwrap()).expect("var points at an array");
    let arr_def = all_globals
        .iter()
        .find(|g| g.result_id == Some(var_arr) && g.class.opcode == Op::TypeArray)
        .expect("variable pointee is an array");
    let Some(Operand::IdRef(arr_elem)) = arr_def.operands.first() else {
        panic!("array missing element type");
    };
    assert_eq!(*arr_elem, uint, "flat array element must be uint");
    let Some(Operand::IdRef(len_c)) = arr_def.operands.get(1) else {
        panic!("array missing length");
    };
    let len_val = all_globals
        .iter()
        .find(|g| g.result_id == Some(*len_c) && g.class.opcode == Op::Constant)
        .and_then(|g| match g.operands.first() {
            Some(Operand::LiteralBit32(v)) => Some(*v),
            _ => None,
        });
    assert_eq!(len_val, Some(6), "flat array length must be 3*2 = 6 words");
}

#[test]
fn remodel_workgroup_floatarray_atomic_as_uint_retypes_and_repoints() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let float = 2;
    let uint_ptr_wg = 3;
    let float_arr = 4;
    let ptr_wg_arr = 5;
    let ptr_wg_float = 6;
    let wgvar = 7;
    let arr_len = 8;
    let idx = 9;
    let scope = 10;
    let sem = 11;
    let val = 12;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(arr_len),
            vec![Operand::LiteralBit32(3)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(float_arr),
            vec![Operand::IdRef(float), Operand::IdRef(arr_len)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_wg_arr),
            vec![
                Operand::StorageClass(StorageClass::Workgroup),
                Operand::IdRef(float_arr),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_wg_float),
            vec![
                Operand::StorageClass(StorageClass::Workgroup),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(uint_ptr_wg),
            vec![
                Operand::StorageClass(StorageClass::Workgroup),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_wg_arr),
            Some(wgvar),
            vec![Operand::StorageClass(StorageClass::Workgroup)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(scope),
            vec![Operand::LiteralBit32(1)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(sem),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(val),
            vec![Operand::LiteralBit32(7)],
        ),
    ];

    let chain = 20;
    let cu = 21;
    let atomic = 22;
    let loaded = 23;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_wg_float),
                    Some(chain),
                    vec![Operand::IdRef(wgvar), Operand::IdRef(idx)],
                ),
                Instruction::new(
                    Op::Bitcast,
                    Some(uint_ptr_wg),
                    Some(cu),
                    vec![Operand::IdRef(chain)],
                ),
                Instruction::new(
                    Op::AtomicSMin,
                    Some(uint),
                    Some(atomic),
                    vec![
                        Operand::IdRef(cu),
                        Operand::IdRef(scope),
                        Operand::IdRef(sem),
                        Operand::IdRef(val),
                    ],
                ),
                Instruction::new(
                    Op::Load,
                    Some(float),
                    Some(loaded),
                    vec![Operand::IdRef(chain)],
                ),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    remodel_workgroup_floatarray_atomic_as_uint(&mut ctx, 0).unwrap();
    ctx.module.types_global_values.append(&mut ctx.new_globals);
    assert!(
        !crate::native::construct_workgroup_atomic_floats_module(&mut ctx.module),
        "the memory-phase owner must leave no flat Workgroup atomic graph for a later sweep"
    );

    let all_globals: Vec<&Instruction> = ctx
        .new_globals
        .iter()
        .chain(ctx.module.types_global_values.iter())
        .collect();
    let pointee_of = |ptr: u32| -> Option<u32> {
        all_globals.iter().find_map(|g| {
            if g.result_id == Some(ptr) && g.class.opcode == Op::TypePointer {
                match g.operands.get(1) {
                    Some(Operand::IdRef(p)) => Some(*p),
                    _ => None,
                }
            } else {
                None
            }
        })
    };
    let var_ptr = all_globals
        .iter()
        .find(|g| g.result_id == Some(wgvar))
        .and_then(|g| g.result_type)
        .expect("var has a result type");
    let new_arr = pointee_of(var_ptr).expect("var points at an array");
    let new_arr_def = all_globals
        .iter()
        .find(|g| g.result_id == Some(new_arr))
        .expect("array type def");
    assert_eq!(new_arr_def.class.opcode, Op::TypeArray);
    assert_eq!(
        new_arr_def.operands.first(),
        Some(&Operand::IdRef(uint)),
        "array element must be uint after retype"
    );

    let body = &ctx.module.functions[0].blocks[0].instructions;
    let chain_inst = body
        .iter()
        .find(|i| i.result_id == Some(chain))
        .expect("chain survives");
    assert_eq!(
        pointee_of(chain_inst.result_type.unwrap()),
        Some(uint),
        "chain must point at uint after retype"
    );
    assert!(
        !body.iter().any(|i| i.result_id == Some(cu)),
        "the pointer OpBitcast must be removed"
    );
    let atomic_inst = body
        .iter()
        .find(|i| i.result_id == Some(atomic))
        .expect("atomic survives");
    assert_eq!(
        atomic_inst.operands.first(),
        Some(&Operand::IdRef(chain)),
        "atomic must point at the uint chain, not the dropped bitcast"
    );
    let load_bitcast = body
        .iter()
        .find(|i| i.class.opcode == Op::Bitcast && i.result_id == Some(loaded))
        .expect("the float load became a value bitcast");
    assert_eq!(load_bitcast.result_type, Some(float));
    let uint_load_src = match load_bitcast.operands.first() {
        Some(Operand::IdRef(s)) => *s,
        _ => panic!("bitcast source"),
    };
    let uint_load = body
        .iter()
        .find(|i| i.class.opcode == Op::Load && i.result_id == Some(uint_load_src))
        .expect("a uint load feeds the value bitcast");
    assert_eq!(uint_load.result_type, Some(uint));
    assert_eq!(uint_load.operands.first(), Some(&Operand::IdRef(chain)));
}

#[test]
fn remodel_workgroup_floatarray_atomic_as_signed_int_add_retypes_and_repoints() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let float = 2;
    let int_ptr_wg = 3;
    let float_arr = 4;
    let ptr_wg_arr = 5;
    let ptr_wg_float = 6;
    let wgvar = 7;
    let arr_len = 8;
    let idx = 9;
    let scope = 10;
    let sem = 11;
    let val = 12;
    let int_s = 13;
    let f0 = 14;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(int_s),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(1)],
        ),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(arr_len),
            vec![Operand::LiteralBit32(3)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(float_arr),
            vec![Operand::IdRef(float), Operand::IdRef(arr_len)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_wg_arr),
            vec![
                Operand::StorageClass(StorageClass::Workgroup),
                Operand::IdRef(float_arr),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_wg_float),
            vec![
                Operand::StorageClass(StorageClass::Workgroup),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(int_ptr_wg),
            vec![
                Operand::StorageClass(StorageClass::Workgroup),
                Operand::IdRef(int_s),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_wg_arr),
            Some(wgvar),
            vec![Operand::StorageClass(StorageClass::Workgroup)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(scope),
            vec![Operand::LiteralBit32(1)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(sem),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(int_s),
            Some(val),
            vec![Operand::LiteralBit32(7)],
        ),
        Instruction::new(
            Op::Constant,
            Some(float),
            Some(f0),
            vec![Operand::LiteralBit32(0)],
        ),
    ];

    let chain = 20;
    let cu = 21;
    let atomic = 22;
    let histload = 23;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_wg_float),
                    Some(chain),
                    vec![Operand::IdRef(wgvar), Operand::IdRef(idx)],
                ),
                Instruction::new(
                    Op::Bitcast,
                    Some(int_ptr_wg),
                    Some(cu),
                    vec![Operand::IdRef(chain)],
                ),
                Instruction::new(
                    Op::AtomicIAdd,
                    Some(int_s),
                    Some(atomic),
                    vec![
                        Operand::IdRef(cu),
                        Operand::IdRef(scope),
                        Operand::IdRef(sem),
                        Operand::IdRef(val),
                    ],
                ),
                Instruction::new(
                    Op::Load,
                    Some(int_s),
                    Some(histload),
                    vec![Operand::IdRef(cu)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(chain), Operand::IdRef(f0)],
                ),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    remodel_workgroup_floatarray_atomic_as_uint(&mut ctx, 0).unwrap();

    let all_globals: Vec<&Instruction> = ctx
        .new_globals
        .iter()
        .chain(ctx.module.types_global_values.iter())
        .collect();
    let pointee_of = |ptr: u32| -> Option<u32> {
        all_globals.iter().find_map(|g| {
            if g.result_id == Some(ptr) && g.class.opcode == Op::TypePointer {
                match g.operands.get(1) {
                    Some(Operand::IdRef(p)) => Some(*p),
                    _ => None,
                }
            } else {
                None
            }
        })
    };
    let var_ptr = all_globals
        .iter()
        .find(|g| g.result_id == Some(wgvar))
        .and_then(|g| g.result_type)
        .expect("var has a result type");
    let new_arr = pointee_of(var_ptr).expect("var points at an array");
    let new_arr_def = all_globals
        .iter()
        .find(|g| g.result_id == Some(new_arr))
        .expect("array type def");
    assert_eq!(new_arr_def.class.opcode, Op::TypeArray);
    assert_eq!(
        new_arr_def.operands.first(),
        Some(&Operand::IdRef(int_s)),
        "array element must be the SIGNED int after retype"
    );

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert!(
        !body.iter().any(|i| i.result_id == Some(cu)),
        "the pointer OpBitcast must be removed"
    );
    let atomic_inst = body
        .iter()
        .find(|i| i.result_id == Some(atomic))
        .expect("atomic survives");
    assert_eq!(
        atomic_inst.operands.first(),
        Some(&Operand::IdRef(chain)),
        "atomic must point at the int chain"
    );
    let hist_inst = body
        .iter()
        .find(|i| i.result_id == Some(histload))
        .expect("histogram load survives");
    assert_eq!(hist_inst.class.opcode, Op::Load);
    assert_eq!(hist_inst.result_type, Some(int_s));
    assert_eq!(
        hist_inst.operands.first(),
        Some(&Operand::IdRef(chain)),
        "the plain int load must be repointed natively at the int chain"
    );
    let store = body
        .iter()
        .find(|i| i.class.opcode == Op::Store)
        .expect("the store survives");
    let stored = match store.operands.get(1) {
        Some(Operand::IdRef(s)) => *s,
        _ => panic!("store object"),
    };
    let store_bitcast = body
        .iter()
        .find(|i| i.class.opcode == Op::Bitcast && i.result_id == Some(stored))
        .expect("the float store object became an int value bitcast");
    assert_eq!(store_bitcast.result_type, Some(int_s));
    assert_eq!(store_bitcast.operands.first(), Some(&Operand::IdRef(f0)));
}

#[test]
fn rewrite_scalar_slot_array_overindex_lowers_union_element_load() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let float = 2;
    let ulong = 3;
    let ptr_func_ulong = 4;
    let ptr_func_float = 5;
    let uint_1 = 6;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(ulong),
            vec![Operand::LiteralBit32(64), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_func_ulong),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(ulong),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_func_float),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_1),
            vec![Operand::LiteralBit32(1)],
        ),
    ];

    let slot = 60;
    let chain = 61;
    let loaded = 62;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::Variable,
                    Some(ptr_func_ulong),
                    Some(slot),
                    vec![Operand::StorageClass(StorageClass::Function)],
                ),
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_func_float),
                    Some(chain),
                    vec![Operand::IdRef(slot), Operand::IdRef(uint_1)],
                ),
                Instruction::new(
                    Op::Load,
                    Some(float),
                    Some(loaded),
                    vec![Operand::IdRef(chain)],
                ),
            ],
        }],
    });

    for n in [u32::MAX, 1 << 27] {
        let mut invalid = module.clone();
        let index = invalid.types_global_values.iter_mut()
            .find(|i| i.result_id == Some(uint_1)).unwrap();
        index.operands[0] = Operand::LiteralBit32(n);
        let mut ctx = crate::passes::Ctx::new(invalid);
        rewrite_scalar_slot_array_overindex(&mut ctx, 0).unwrap();
        assert!(ctx.module.functions[0].blocks[0].instructions.iter()
            .any(|i| i.result_id == Some(chain)));
    }

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| {
        rewrite_scalar_slot_array_overindex(c, 0).unwrap();
    });

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert!(
        !body
            .iter()
            .any(|i| matches!(i.class.opcode, Op::InBoundsAccessChain | Op::AccessChain)),
        "the scalar over-index chain should be removed"
    );
    assert!(
        body.iter().any(|i| i.class.opcode == Op::ShiftRightLogical),
        "element 1 should be read via a right shift of the whole slot"
    );
    assert!(
        body.iter().any(|i| i.class.opcode == Op::UConvert),
        "the shifted slot should be truncated to 32 bits"
    );
    assert!(
        body.iter().any(|i| i.result_id == Some(loaded)),
        "the load result id should survive the rewrite"
    );
}

#[test]
fn rewrite_scalar_slot_array_overindex_scales_in_dynamic_index_type() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let float = 2;
    let ulong = 3;
    let ptr_func_ulong = 4;
    let ptr_func_float = 5;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(ulong),
            vec![Operand::LiteralBit32(64), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_func_ulong),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(ulong),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_func_float),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(float),
            ],
        ),
    ];

    let dynamic_ulong_index = 60;
    let slot = 61;
    let chain = 62;
    let loaded = 63;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![Instruction::new(
            Op::FunctionParameter,
            Some(ulong),
            Some(dynamic_ulong_index),
            vec![],
        )],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::Variable,
                    Some(ptr_func_ulong),
                    Some(slot),
                    vec![Operand::StorageClass(StorageClass::Function)],
                ),
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_func_float),
                    Some(chain),
                    vec![Operand::IdRef(slot), Operand::IdRef(dynamic_ulong_index)],
                ),
                Instruction::new(
                    Op::Load,
                    Some(float),
                    Some(loaded),
                    vec![Operand::IdRef(chain)],
                ),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| {
        rewrite_scalar_slot_array_overindex(c, 0).unwrap();
    });

    let body = &ctx.module.functions[0].blocks[0].instructions;
    let scale = body
        .iter()
        .find(|instruction| instruction.class.opcode == Op::IMul)
        .expect("dynamic packed-slot index is scaled");
    assert_eq!(
        scale.result_type,
        Some(ulong),
        "the scale must retain the dynamic access-chain index width"
    );
    assert_eq!(scale.operands[0], Operand::IdRef(dynamic_ulong_index));
    let factor = operand_id(scale, 1).expect("scale factor");
    assert_eq!(value_result_type(&ctx, factor), Some(ulong));
    assert_eq!(const_i64_value(&ctx, factor), Some(32));
}

#[test]
fn rewrite_scalar_pointer_arithmetic_promotes_self_typed_inbounds_to_ptr_access_chain() {
    let float = 1;
    let ptr_sb_float = 2;
    let uint = 3;
    let idx = 4;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_float),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx),
            vec![Operand::LiteralBit32(5)],
        ),
    ];

    let base = 50;
    let chain = 60;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![Instruction::new(
            Op::FunctionParameter,
            Some(ptr_sb_float),
            Some(base),
            vec![],
        )],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::InBoundsAccessChain,
                Some(ptr_sb_float),
                Some(chain),
                vec![Operand::IdRef(base), Operand::IdRef(idx)],
            )],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| {
        rewrite_scalar_pointer_arithmetic_access_chains(c, 0)
    });

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert!(
        !body
            .iter()
            .any(|i| i.class.opcode == Op::InBoundsAccessChain),
        "the self-typed scalar InBoundsAccessChain should be promoted"
    );
    let promoted = body
        .iter()
        .find(|i| i.result_id == Some(chain))
        .expect("the chain result id survives the rewrite");
    assert_eq!(
        promoted.class.opcode,
        Op::PtrAccessChain,
        "promoted to OpPtrAccessChain"
    );
    assert_eq!(
        promoted.result_type,
        Some(ptr_sb_float),
        "result pointer type is preserved"
    );
    assert_eq!(
        promoted.operands,
        vec![Operand::IdRef(base), Operand::IdRef(idx)],
        "base + index operands are preserved"
    );
}

#[test]
fn rewrite_scalar_pointer_arithmetic_leaves_genuine_aggregate_descent_alone() {
    let float = 1;
    let arr4 = 2;
    let ptr_sb_arr = 3;
    let ptr_sb_float = 4;
    let uint = 5;
    let idx = 6;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx),
            vec![Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(arr4),
            vec![Operand::IdRef(float), Operand::IdRef(idx)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_arr),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(arr4),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_float),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
    ];

    let base = 50;
    let chain = 60;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![Instruction::new(
            Op::FunctionParameter,
            Some(ptr_sb_arr),
            Some(base),
            vec![],
        )],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::InBoundsAccessChain,
                Some(ptr_sb_float),
                Some(chain),
                vec![Operand::IdRef(base), Operand::IdRef(idx)],
            )],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    rewrite_scalar_pointer_arithmetic_access_chains(&mut ctx, 0);

    let chain_inst = ctx.module.functions[0].blocks[0]
        .instructions
        .iter()
        .find(|i| i.result_id == Some(chain))
        .expect("the chain survives");
    assert_eq!(
        chain_inst.class.opcode,
        Op::InBoundsAccessChain,
        "genuine aggregate descent must NOT be promoted to OpPtrAccessChain"
    );
}

#[test]
fn rewrite_reinterpret_scalar_loads_same_width_splits_into_declared_load_plus_bitcast() {
    let float = 1;
    let uint = 2;
    let ptr_sb_float = 3;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_float),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
    ];

    let ptr = 50;
    let loaded = 60;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![Instruction::new(
            Op::FunctionParameter,
            Some(ptr_sb_float),
            Some(ptr),
            vec![],
        )],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::Load,
                Some(uint),
                Some(loaded),
                vec![Operand::IdRef(ptr)],
            )],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| rewrite_reinterpret_scalar_loads(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert!(
        !body
            .iter()
            .any(|i| i.class.opcode == Op::Load && i.result_type == Some(uint)),
        "the mistyped uint load should be gone"
    );
    let decl_load = body
        .iter()
        .find(|i| i.class.opcode == Op::Load && i.result_type == Some(float))
        .expect("a load in the declared float pointee type is emitted");
    assert_ne!(
        decl_load.result_id,
        Some(loaded),
        "the declared-type load gets a fresh id, not the original load id"
    );
    let bitcast = body
        .iter()
        .find(|i| i.result_id == Some(loaded))
        .expect("the original load result id survives");
    assert_eq!(
        bitcast.class.opcode,
        Op::Bitcast,
        "the result id now names the reinterpret bitcast"
    );
    assert_eq!(
        bitcast.result_type,
        Some(uint),
        "bitcast yields the uint value"
    );
    assert_eq!(
        bitcast.operands,
        vec![Operand::IdRef(decl_load.result_id.unwrap())],
        "the bitcast reinterprets the declared-type load"
    );
}

#[test]
fn rewrite_strided_descent_promotes_overindexed_array_chain_to_ptr_access_chain() {
    let float = 1;
    let uint = 2;
    let len4 = 3;
    let arr = 4;
    let ptr_sb_arr = 5;
    let ptr_sb_float = 6;
    let idx0 = 7;
    let idx1 = 8;
    let make_module = || {
        let mut module = Module::new();
        module.header = Some(ModuleHeader::new(100));
        module.types_global_values = vec![
            Instruction::new(
                Op::TypeFloat,
                None,
                Some(float),
                vec![Operand::LiteralBit32(32)],
            ),
            Instruction::new(
                Op::TypeInt,
                None,
                Some(uint),
                vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
            ),
            Instruction::new(
                Op::Constant,
                Some(uint),
                Some(len4),
                vec![Operand::LiteralBit32(4)],
            ),
            Instruction::new(
                Op::TypeArray,
                None,
                Some(arr),
                vec![Operand::IdRef(float), Operand::IdRef(len4)],
            ),
            Instruction::new(
                Op::TypePointer,
                None,
                Some(ptr_sb_arr),
                vec![
                    Operand::StorageClass(StorageClass::StorageBuffer),
                    Operand::IdRef(arr),
                ],
            ),
            Instruction::new(
                Op::TypePointer,
                None,
                Some(ptr_sb_float),
                vec![
                    Operand::StorageClass(StorageClass::StorageBuffer),
                    Operand::IdRef(float),
                ],
            ),
            Instruction::new(
                Op::Constant,
                Some(uint),
                Some(idx0),
                vec![Operand::LiteralBit32(0)],
            ),
            Instruction::new(
                Op::Constant,
                Some(uint),
                Some(idx1),
                vec![Operand::LiteralBit32(2)],
            ),
        ];
        module
    };

    let base = 50;
    let chain = 60;
    let mut module = make_module();
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![Instruction::new(
            Op::FunctionParameter,
            Some(ptr_sb_arr),
            Some(base),
            vec![],
        )],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::InBoundsAccessChain,
                Some(ptr_sb_float),
                Some(chain),
                vec![
                    Operand::IdRef(base),
                    Operand::IdRef(idx0),
                    Operand::IdRef(idx1),
                ],
            )],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });
    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| rewrite_strided_descent_access_chains(c, 0));
    let promoted = ctx.module.functions[0].blocks[0]
        .instructions
        .iter()
        .find(|i| i.result_id == Some(chain))
        .expect("chain survives");
    assert_eq!(
        promoted.class.opcode,
        Op::PtrAccessChain,
        "over-indexed array chain promoted to OpPtrAccessChain"
    );
    assert_eq!(
        promoted.operands,
        vec![
            Operand::IdRef(base),
            Operand::IdRef(idx0),
            Operand::IdRef(idx1),
        ],
        "base + stride + descent operands preserved"
    );

    let mut module = make_module();
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![Instruction::new(
            Op::FunctionParameter,
            Some(ptr_sb_arr),
            Some(base),
            vec![],
        )],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::InBoundsAccessChain,
                Some(ptr_sb_float),
                Some(chain),
                vec![Operand::IdRef(base), Operand::IdRef(idx1)],
            )],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });
    let mut ctx = crate::passes::Ctx::new(module);
    rewrite_strided_descent_access_chains(&mut ctx, 0);
    let valid = ctx.module.functions[0].blocks[0]
        .instructions
        .iter()
        .find(|i| i.result_id == Some(chain))
        .expect("chain survives");
    assert_eq!(
        valid.class.opcode,
        Op::InBoundsAccessChain,
        "a valid single-index descent must NOT be promoted"
    );
}

#[test]
fn compose_derived_access_chains_rebases_linear_stream_offsets() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(1),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeVector,
            None,
            Some(2),
            vec![Operand::IdRef(1), Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(3),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(2),
            ],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(4),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(4),
            Some(5),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(4),
            Some(6),
            vec![Operand::LiteralBit32(7)],
        ),
        Instruction::new(
            Op::Constant,
            Some(4),
            Some(7),
            vec![Operand::LiteralBit32(1)],
        ),
        Instruction::new(
            Op::Variable,
            Some(3),
            Some(30),
            vec![Operand::StorageClass(StorageClass::StorageBuffer)],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(1),
            Some(10),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(11),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(12), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(3),
                    Some(20),
                    vec![Operand::IdRef(30), Operand::IdRef(5), Operand::IdRef(6)],
                ),
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(3),
                    Some(21),
                    vec![Operand::IdRef(20), Operand::IdRef(7)],
                ),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| compose_derived_access_chains(c, 0));

    let inst = ctx.module.functions[0].blocks[0]
        .instructions
        .iter()
        .find(|inst| inst.result_id == Some(21))
        .expect("composed access chain");
    assert_eq!(inst.operands[0], Operand::IdRef(30));
    assert_eq!(inst.operands[1], Operand::IdRef(5));
    let Operand::IdRef(composed) = inst.operands[2] else {
        panic!("composed index should be an id");
    };
    assert_eq!(const_i64_value(&ctx, composed), Some(8));
}

#[test]
fn hoist_function_variables_moves_them_to_entry_front() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(1),
            Some(10),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(11),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(12), vec![])),
                instructions: vec![
                    Instruction::new(Op::Load, Some(1), Some(20), vec![Operand::IdRef(30)]),
                    Instruction::new(
                        Op::Variable,
                        Some(2),
                        Some(21),
                        vec![Operand::StorageClass(StorageClass::Function)],
                    ),
                ],
            },
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(13), vec![])),
                instructions: vec![Instruction::new(
                    Op::Variable,
                    Some(2),
                    Some(22),
                    vec![Operand::StorageClass(StorageClass::Function)],
                )],
            },
        ],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| hoist_function_variables(c, 0));

    let first = &ctx.module.functions[0].blocks[0].instructions;
    assert_eq!(first[0].class.opcode, Op::Variable);
    assert_eq!(first[1].class.opcode, Op::Variable);
    assert_eq!(first[2].class.opcode, Op::Load);
    assert!(ctx.module.functions[0].blocks[1].instructions.is_empty());
}

#[test]
fn lower_private_memory_atomics_uses_plain_load_store() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(1),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(2),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(1),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(1),
            Some(3),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Variable,
            Some(2),
            Some(4),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(3),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(1),
            Some(5),
            vec![Operand::LiteralBit32(1)],
        ),
        Instruction::new(
            Op::Constant,
            Some(1),
            Some(6),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(1),
            Some(7),
            vec![Operand::LiteralBit32(0xff)],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(1),
            Some(10),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(11),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(12), vec![])),
            instructions: vec![Instruction::new(
                Op::AtomicAnd,
                Some(1),
                Some(20),
                vec![
                    Operand::IdRef(4),
                    Operand::IdScope(5),
                    Operand::IdMemorySemantics(6),
                    Operand::IdRef(7),
                ],
            )],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| lower_private_memory_atomics(c, 0));

    let insts = &ctx.module.functions[0].blocks[0].instructions;
    assert_eq!(insts.len(), 3);
    assert_eq!(insts[0].class.opcode, Op::Load);
    assert_eq!(insts[0].result_id, Some(20));
    assert_eq!(insts[1].class.opcode, Op::BitwiseAnd);
    assert_eq!(insts[2].class.opcode, Op::Store);
    assert!(!insts.iter().any(|inst| inst.class.opcode == Op::AtomicAnd));
}

#[test]
fn lower_reinterpreted_private_atomic_bitcasts_values_not_pointer() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    let uint = 1;
    let float = 2;
    let bool_ty = 3;
    let ptr_private_float = 4;
    let ptr_private_uint = 5;
    let null_float = 6;
    let private_float = 7;
    let scope = 8;
    let semantics = 9;
    let value = 10;
    let private_uint = 11;
    let null_uint = 12;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(Op::TypeBool, None, Some(bool_ty), vec![]),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_private_float),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_private_uint),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(Op::ConstantNull, Some(float), Some(null_float), vec![]),
        Instruction::new(
            Op::Variable,
            Some(ptr_private_float),
            Some(private_float),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(null_float),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(scope),
            vec![Operand::LiteralBit32(1)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(semantics),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(value),
            vec![Operand::LiteralBit32(7)],
        ),
        Instruction::new(Op::ConstantNull, Some(uint), Some(null_uint), vec![]),
        Instruction::new(
            Op::Variable,
            Some(ptr_private_uint),
            Some(private_uint),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(null_uint),
            ],
        ),
    ];
    let pointer_bitcast = 20;
    let atomic_result = 21;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::Bitcast,
                    Some(ptr_private_uint),
                    Some(pointer_bitcast),
                    vec![Operand::IdRef(private_float)],
                ),
                Instruction::new(
                    Op::AtomicSMin,
                    Some(uint),
                    Some(atomic_result),
                    vec![
                        Operand::IdRef(pointer_bitcast),
                        Operand::IdScope(scope),
                        Operand::IdMemorySemantics(semantics),
                        Operand::IdRef(value),
                    ],
                ),
            ],
        }],
    });
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(60),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(61), vec![])),
            instructions: vec![Instruction::new(
                Op::AtomicLoad,
                Some(uint),
                Some(62),
                vec![
                    Operand::IdRef(private_uint),
                    Operand::IdScope(scope),
                    Operand::IdMemorySemantics(semantics),
                ],
            )],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, rewrite_private_pointer_atomics);

    let instructions = &ctx.module.functions[0].blocks[0].instructions;
    assert!(!instructions
        .iter()
        .any(|inst| inst.class.opcode == Op::AtomicSMin));
    assert!(!instructions.iter().any(|inst| {
        inst.class.opcode == Op::Bitcast && inst.result_type == Some(ptr_private_uint)
    }));
    assert_eq!(instructions[0].class.opcode, Op::Load);
    assert_eq!(instructions[0].result_type, Some(float));
    assert_eq!(instructions[1].class.opcode, Op::Bitcast);
    assert_eq!(instructions[1].result_type, Some(uint));
    assert_eq!(instructions[1].result_id, Some(atomic_result));
    let store = instructions.last().expect("lowered store");
    assert_eq!(store.class.opcode, Op::Store);
    assert_eq!(store.operands.first(), Some(&Operand::IdRef(private_float)));
    assert_eq!(
        ctx.module.functions[1].blocks[0].instructions[0]
            .class
            .opcode,
        Op::Load,
        "a helper function sharing the Private root must be lowered too"
    );
}

#[test]
fn absent_private_aggregate_root_load_through_helper_becomes_typed_zero() {
    let uint = 1;
    let length = 2;
    let array = 3;
    let pointer = 4;
    let initializer = 5;
    let root = 6;
    let alias = 7;
    let result = 8;
    let entry_function = 9;
    let helper_function = 10;
    let helper_parameter = 11;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(64));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(length),
            vec![Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(array),
            vec![Operand::IdRef(uint), Operand::IdRef(length)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(pointer),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(array),
            ],
        ),
        Instruction::new(Op::ConstantNull, Some(array), Some(initializer), vec![]),
        Instruction::new(
            Op::Variable,
            Some(pointer),
            Some(root),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(initializer),
            ],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(entry_function),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(60),
            ],
        )),
        end: None,
        parameters: vec![],
        blocks: vec![Block {
            label: None,
            instructions: vec![Instruction::new(
                Op::FunctionCall,
                Some(uint),
                Some(61),
                vec![Operand::IdRef(helper_function), Operand::IdRef(root)],
            )],
        }],
    });
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(helper_function),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(62),
            ],
        )),
        end: None,
        parameters: vec![Instruction::new(
            Op::FunctionParameter,
            Some(pointer),
            Some(helper_parameter),
            vec![],
        )],
        blocks: vec![Block {
            label: None,
            instructions: vec![
                Instruction::new(
                    Op::CopyObject,
                    Some(pointer),
                    Some(alias),
                    vec![Operand::IdRef(helper_parameter)],
                ),
                Instruction::new(
                    Op::Load,
                    Some(uint),
                    Some(result),
                    vec![Operand::IdRef(alias)],
                ),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |ctx| {
        rewrite_private_zero_root_loads(ctx, &[root])
    });

    let rewritten = &ctx.module.functions[1].blocks[0].instructions[1];
    assert_eq!(rewritten.class.opcode, Op::CopyObject);
    assert_eq!(rewritten.result_type, Some(uint));
    assert_eq!(rewritten.result_id, Some(result));
    let Operand::IdRef(zero) = rewritten.operands[0] else {
        panic!("rewritten load must copy a null constant")
    };
    assert!(ctx.new_globals.iter().any(|instruction| {
        instruction.class.opcode == Op::ConstantNull
            && instruction.result_type == Some(uint)
            && instruction.result_id == Some(zero)
    }));
}

#[test]
fn decorate_ptr_access_chain_base_strides_adds_stride_per_pointee() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(Op::TypeVoid, None, Some(1), vec![]),
        Instruction::new(Op::TypeFunction, None, Some(2), vec![Operand::IdRef(1)]),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(3),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(4),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(4),
            Some(5),
            vec![Operand::LiteralBit32(7)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(6),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(3),
            ],
        ),
        Instruction::new(
            Op::TypeVector,
            None,
            Some(7),
            vec![Operand::IdRef(3), Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(8),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(7),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(9),
            vec![
                Operand::StorageClass(StorageClass::Workgroup),
                Operand::IdRef(3),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(11),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(3),
            ],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(1),
            Some(10),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(2),
            ],
        )),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(20), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::PtrAccessChain,
                    Some(6),
                    Some(30),
                    vec![Operand::IdRef(40), Operand::IdRef(5)],
                ),
                Instruction::new(
                    Op::PtrAccessChain,
                    Some(8),
                    Some(31),
                    vec![Operand::IdRef(41), Operand::IdRef(5)],
                ),
                Instruction::new(
                    Op::PtrAccessChain,
                    Some(9),
                    Some(32),
                    vec![Operand::IdRef(42), Operand::IdRef(5)],
                ),
                Instruction::new(
                    Op::PtrAccessChain,
                    Some(11),
                    Some(33),
                    vec![Operand::IdRef(43), Operand::IdRef(5)],
                ),
                Instruction::new(Op::Return, None, None, vec![]),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    decorate_ptr_access_chain_base_strides(&mut ctx);

    let stride_of = |ctx: &crate::passes::Ctx, ty: u32| -> Vec<u32> {
        ctx.module
            .annotations
            .iter()
            .filter(|a| {
                a.class.opcode == Op::Decorate
                    && a.operands.first() == Some(&Operand::IdRef(ty))
                    && a.operands.get(1) == Some(&Operand::Decoration(Decoration::ArrayStride))
            })
            .filter_map(|a| match a.operands.get(2) {
                Some(Operand::LiteralBit32(s)) => Some(*s),
                _ => None,
            })
            .collect()
    };
    assert_eq!(stride_of(&ctx, 6), vec![4], "float pointer stride");
    assert_eq!(stride_of(&ctx, 8), vec![16], "<4 x float> pointer stride");
    assert!(
        stride_of(&ctx, 9).is_empty(),
        "Workgroup pointer types cannot carry explicit layout decorations"
    );
    assert!(
        stride_of(&ctx, 11).is_empty(),
        "Function pointer types cannot carry explicit layout decorations"
    );

    decorate_ptr_access_chain_base_strides(&mut ctx);
    assert_eq!(stride_of(&ctx, 6), vec![4], "no duplicate after re-run");
    assert_eq!(stride_of(&ctx, 8), vec![16], "no duplicate after re-run");
}

#[test]
fn lower_cross_member_subword_load_assembles_spanned_bytes() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uchar = 1;
    let ushort = 2;
    let uint = 3;
    let struct_inner = 4;
    let struct_outer = 5;
    let ptr_sb_outer = 6;
    let ptr_sb_uchar = 7;
    let buf = 8;
    let uint_0 = 9;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uchar),
            vec![Operand::LiteralBit32(8), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(ushort),
            vec![Operand::LiteralBit32(16), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(struct_inner),
            vec![Operand::IdRef(uchar), Operand::IdRef(uchar)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(struct_outer),
            vec![Operand::IdRef(struct_inner)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_outer),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(struct_outer),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_uchar),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uchar),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_sb_outer),
            Some(buf),
            vec![Operand::StorageClass(StorageClass::StorageBuffer)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_0),
            vec![Operand::LiteralBit32(0)],
        ),
    ];
    for (m, off) in [0u32, 1].iter().enumerate() {
        module.annotations.push(Instruction::new(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(struct_inner),
                Operand::LiteralBit32(m as u32),
                Operand::Decoration(Decoration::Offset),
                Operand::LiteralBit32(*off),
            ],
        ));
    }
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_sb_uchar),
                    Some(60),
                    vec![
                        Operand::IdRef(buf),
                        Operand::IdRef(uint_0),
                        Operand::IdRef(uint_0),
                    ],
                ),
                Instruction::new(Op::Load, Some(ushort), Some(61), vec![Operand::IdRef(60)]),
            ],
        }],
    });

    let mut edge = module.clone();
    edge.types_global_values[3].operands[1] = Operand::IdRef(ushort);
    edge.annotations[0].operands[3] = Operand::LiteralBit32(u32::MAX - 2);
    edge.annotations[1].operands[3] = Operand::LiteralBit32(u32::MAX - 1);
    let mut edge = crate::passes::Ctx::new(edge);
    lower_cross_member_subword_load(&mut edge, 0).unwrap();
    assert_eq!(edge.module.functions[0].blocks[0].instructions.len(), 2);

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| {
        lower_cross_member_subword_load(c, 0).unwrap();
    });

    let insts = &ctx.module.functions[0].blocks[0].instructions;
    assert!(
        !insts
            .iter()
            .any(|i| i.class.opcode == Op::Load && i.result_type == Some(ushort)),
        "the ushort load through the uchar pointer must be replaced"
    );
    assert!(
        insts.iter().any(|i| i.class.opcode == Op::ShiftLeftLogical),
        "high byte must be shifted into place"
    );
    assert!(
        insts.iter().any(|i| i.class.opcode == Op::BitwiseOr),
        "the two bytes must be ORed"
    );
    assert_eq!(
        insts
            .iter()
            .filter(|i| i.class.opcode == Op::Load && i.result_type == Some(uchar))
            .count(),
        2,
        "one load per spanned member"
    );
    assert!(
        insts.iter().any(|i| i.result_id == Some(61)),
        "the load result id must survive as the assembled value"
    );
}

#[test]
fn lower_cross_member_subword_store_splits_into_members() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let ulong = 2;
    let struct_inner = 3;
    let struct_outer = 4;
    let ptr_sb_outer = 5;
    let ptr_sb_uint = 6;
    let buf = 7;
    let uint_0 = 8;
    let obj = 9;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(ulong),
            vec![Operand::LiteralBit32(64), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(struct_inner),
            vec![Operand::IdRef(uint), Operand::IdRef(uint)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(struct_outer),
            vec![Operand::IdRef(struct_inner)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_outer),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(struct_outer),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_uint),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_sb_outer),
            Some(buf),
            vec![Operand::StorageClass(StorageClass::StorageBuffer)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(ulong),
            Some(obj),
            vec![Operand::LiteralBit32(7), Operand::LiteralBit32(0)],
        ),
    ];
    for (m, off) in [0u32, 4].iter().enumerate() {
        module.annotations.push(Instruction::new(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(struct_inner),
                Operand::LiteralBit32(m as u32),
                Operand::Decoration(Decoration::Offset),
                Operand::LiteralBit32(*off),
            ],
        ));
    }
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_sb_uint),
                    Some(60),
                    vec![
                        Operand::IdRef(buf),
                        Operand::IdRef(uint_0),
                        Operand::IdRef(uint_0),
                    ],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(60), Operand::IdRef(obj)],
                ),
            ],
        }],
    });

    let mut edge = module.clone();
    edge.types_global_values[2].operands[1] = Operand::IdRef(ulong);
    edge.annotations[0].operands[3] = Operand::LiteralBit32(u32::MAX - 8);
    edge.annotations[1].operands[3] = Operand::LiteralBit32(u32::MAX - 4);
    let mut edge = crate::passes::Ctx::new(edge);
    lower_cross_member_subword_store(&mut edge, 0);
    assert_eq!(edge.module.functions[0].blocks[0].instructions.len(), 2);

    // A second word at offset zero is not adjacent to the last word in u32 space.
    let mut wide = module.clone();
    wide.annotations[0].operands[3] = Operand::LiteralBit32(u32::MAX - 3);
    wide.annotations[1].operands[3] = Operand::LiteralBit32(0);
    wide.functions[0].blocks[0].instructions[1] =
        Instruction::new(Op::Load, Some(ulong), Some(61), vec![Operand::IdRef(60)]);
    let mut wide = crate::passes::Ctx::new(wide);
    rewrite_reinterpret_scalar_loads(&mut wide, 0);
    assert_eq!(wide.module.functions[0].blocks[0].instructions.len(), 2);

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| lower_cross_member_subword_store(c, 0));

    let insts = &ctx.module.functions[0].blocks[0].instructions;
    assert_eq!(
        insts.iter().filter(|i| i.class.opcode == Op::Store).count(),
        2,
        "the ulong store splits into two uint stores"
    );
    assert!(
        insts
            .iter()
            .any(|i| i.class.opcode == Op::ShiftRightLogical),
        "the high word must be shifted down"
    );
    assert!(
        insts.iter().any(|i| i.class.opcode == Op::UConvert),
        "each 32-bit word must be narrowed from the 64-bit object"
    );
    assert!(
        !insts.iter().any(|i| matches!(
            i.operands.get(1),
            Some(Operand::IdRef(id)) if *id == obj
        ) && i.class.opcode == Op::Store),
        "the original ulong object is no longer stored directly"
    );
}

#[test]
fn lower_private_byte_aggregate_reinterpret_splits_v2half_store() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let half = 1;
    let uint = 2;
    let uchar = 3;
    let v2half = 4;
    let arr2 = 5;
    let ptr_priv_arr = 6;
    let ptr_priv_half = 7;
    let ptr_priv_uchar = 8;
    let uint_0 = 9;
    let uint_2 = 10;
    let uint_4 = 11;
    let var = 12;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(half),
            vec![Operand::LiteralBit32(16)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uchar),
            vec![Operand::LiteralBit32(8), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeVector,
            None,
            Some(v2half),
            vec![Operand::IdRef(half), Operand::LiteralBit32(2)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(arr2),
            vec![Operand::IdRef(half), Operand::IdRef(uint_2)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_priv_arr),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(arr2),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_priv_half),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(half),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_priv_uchar),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(uchar),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_2),
            vec![Operand::LiteralBit32(2)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_4),
            vec![Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_priv_arr),
            Some(var),
            vec![Operand::StorageClass(StorageClass::Private)],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(Op::Undef, Some(v2half), Some(60), vec![]),
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_priv_half),
                    Some(61),
                    vec![Operand::IdRef(var), Operand::IdRef(uint_0)],
                ),
                Instruction::new(
                    Op::PtrAccessChain,
                    Some(ptr_priv_uchar),
                    Some(62),
                    vec![Operand::IdRef(61), Operand::IdRef(uint_4)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(62), Operand::IdRef(60)],
                ),
            ],
        }],
    });

    // Two 16-bit steps back from element one of a 32-bit array.
    let mut wider = module.clone();
    wider.types_global_values[0].operands[0] = Operand::LiteralBit32(32);
    wider.types_global_values[2].operands[0] = Operand::LiteralBit32(16);
    let mut backwards = crate::passes::Ctx::new(wider);
    let one = backwards.const_uint(1);
    let back = backwards.const_uint((-2i32) as u32);
    let body = &mut backwards.module.functions[0].blocks[0].instructions;
    body[1].operands[1] = Operand::IdRef(one);
    body[2].operands[1] = Operand::IdRef(back);
    lower_private_byte_aggregate_reinterpret(&mut backwards, 0).unwrap();
    let indices: Vec<_> = backwards.module.functions[0].blocks[0].instructions.iter()
        .filter(|i| i.class.opcode == Op::InBoundsAccessChain && i.result_id != Some(61))
        .map(|i| access_index_u32(&backwards, &i.operands[1]).unwrap()).collect();
    assert_eq!(indices, [0, 1]);

    let mut overflow = crate::passes::Ctx::new(module.clone());
    let ulong = overflow.ty_ulong();
    let last = overflow.const_int_of(ulong, i64::from(u32::MAX) - 2);
    overflow.module.functions[0].blocks[0].instructions[1].operands[1] = Operand::IdRef(last);
    let err = lower_private_byte_aggregate_reinterpret(&mut overflow, 0).unwrap_err();
    assert!(err.contains("element range"), "{err}");

    let mut ctx = crate::passes::Ctx::new(module);
    lower_private_byte_aggregate_reinterpret(&mut ctx, 0).unwrap();

    let insts = &ctx.module.functions[0].blocks[0].instructions;
    assert!(
        !insts.iter().any(|i| i.class.opcode == Op::PtrAccessChain),
        "the uchar byte PtrAccessChain must be removed"
    );
    let elem_store_indices: Vec<u32> = insts
        .iter()
        .filter(|i| {
            i.class.opcode == Op::InBoundsAccessChain
                && i.operands.first() == Some(&Operand::IdRef(var))
        })
        .filter_map(|i| match i.operands.get(1) {
            Some(Operand::IdRef(c)) => ctx
                .module
                .types_global_values
                .iter()
                .chain(ctx.new_globals.iter())
                .find(|g| g.result_id == Some(*c))
                .and_then(|g| match g.operands.first() {
                    Some(Operand::LiteralBit32(v)) => Some(*v),
                    _ => None,
                }),
            _ => None,
        })
        .collect();
    assert!(
        elem_store_indices.contains(&2) && elem_store_indices.contains(&3),
        "expected per-element accesses at indices 2 and 3, got {elem_store_indices:?}"
    );
    assert_eq!(
        insts.iter().filter(|i| i.class.opcode == Op::Store).count(),
        2,
        "the v2half store must split into two half stores"
    );

    let var_ptr = ctx
        .module
        .types_global_values
        .iter()
        .chain(ctx.new_globals.iter())
        .find(|g| g.result_id == Some(var))
        .and_then(|g| g.result_type)
        .expect("variable retyped");
    let new_arr = ctx
        .module
        .types_global_values
        .iter()
        .chain(ctx.new_globals.iter())
        .find(|g| g.result_id == Some(var_ptr))
        .and_then(|g| match g.operands.get(1) {
            Some(Operand::IdRef(p)) => Some(*p),
            _ => None,
        })
        .expect("pointer pointee");
    let arr_len_c = ctx
        .module
        .types_global_values
        .iter()
        .chain(ctx.new_globals.iter())
        .find(|g| g.result_id == Some(new_arr) && g.class.opcode == Op::TypeArray)
        .and_then(|g| match g.operands.get(1) {
            Some(Operand::IdRef(c)) => Some(*c),
            _ => None,
        })
        .expect("array length");
    let len_val = ctx
        .module
        .types_global_values
        .iter()
        .chain(ctx.new_globals.iter())
        .find(|g| g.result_id == Some(arr_len_c))
        .and_then(|g| match g.operands.first() {
            Some(Operand::LiteralBit32(v)) => Some(*v),
            _ => None,
        })
        .expect("length constant");
    assert_eq!(
        len_val, 4,
        "the array must be enlarged to hold element index 3"
    );
}

#[test]
fn retype_demoted_copymemory_placeholder_matches_source_struct() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uchar = 1;
    let float = 2;
    let v3float = 3;
    let inner = 4;
    let ptr_priv_uchar = 5;
    let ptr_func_inner = 6;
    let null_uchar = 7;
    let placeholder = 8;
    let src = 9;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uchar),
            vec![Operand::LiteralBit32(8), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeVector,
            None,
            Some(v3float),
            vec![Operand::IdRef(float), Operand::LiteralBit32(3)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(inner),
            vec![Operand::IdRef(v3float)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_priv_uchar),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(uchar),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_func_inner),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(inner),
            ],
        ),
        Instruction::new(Op::ConstantNull, Some(uchar), Some(null_uchar), vec![]),
        Instruction::new(
            Op::Variable,
            Some(ptr_priv_uchar),
            Some(placeholder),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(null_uchar),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_func_inner),
            Some(src),
            vec![Operand::StorageClass(StorageClass::Function)],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uchar),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::CopyMemory,
                None,
                None,
                vec![Operand::IdRef(placeholder), Operand::IdRef(src)],
            )],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    retype_demoted_copymemory_placeholder(&mut ctx, 0);

    let var = ctx
        .module
        .types_global_values
        .iter()
        .chain(ctx.new_globals.iter())
        .find(|g| g.result_id == Some(placeholder))
        .expect("placeholder var");
    let new_ptr = var.result_type.expect("retyped");
    let pointee = ctx
        .module
        .types_global_values
        .iter()
        .chain(ctx.new_globals.iter())
        .find(|g| g.result_id == Some(new_ptr) && g.class.opcode == Op::TypePointer)
        .and_then(|g| match g.operands.get(1) {
            Some(Operand::IdRef(p)) => Some(*p),
            _ => None,
        })
        .expect("pointer pointee");
    assert_eq!(
        pointee, inner,
        "the placeholder must point to the source struct type"
    );
    assert_eq!(
        var.operands.len(),
        1,
        "the mistyped scalar initializer must be dropped"
    );
}

#[test]
fn retype_private_direct_memory_placeholder_uses_complete_object_type() {
    let byte = 1;
    let float = 2;
    let vector = 3;
    let ptr_private_byte = 4;
    let null_byte = 5;
    let variable = 6;
    let loaded = 7;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(32));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(byte),
            vec![Operand::LiteralBit32(8), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeVector,
            None,
            Some(vector),
            vec![Operand::IdRef(float), Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_private_byte),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(byte),
            ],
        ),
        Instruction::new(Op::ConstantNull, Some(byte), Some(null_byte), vec![]),
        Instruction::new(
            Op::Variable,
            Some(ptr_private_byte),
            Some(variable),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(null_byte),
            ],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(Op::Function, None, Some(20), vec![])),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(21), vec![])),
            instructions: vec![Instruction::new(
                Op::Load,
                Some(vector),
                Some(loaded),
                vec![Operand::IdRef(variable)],
            )],
        }],
    });
    let mut ctx = crate::passes::Ctx::new(module);

    retype_private_direct_memory_placeholders(&mut ctx);

    let variable = ctx
        .module
        .types_global_values
        .iter()
        .find(|instruction| instruction.result_id == Some(variable))
        .expect("private variable");
    let pointer_ty = variable.result_type.expect("private pointer type");
    assert_eq!(
        ctx.module
            .types_global_values
            .iter()
            .find(|instruction| instruction.result_id == Some(pointer_ty))
            .and_then(|instruction| instruction.operands.get(1)),
        Some(&Operand::IdRef(vector))
    );
    let initializer = match variable.operands.get(1) {
        Some(Operand::IdRef(initializer)) => *initializer,
        _ => panic!("typed private initializer"),
    };
    assert!(ctx.module.types_global_values.iter().any(|instruction| {
        instruction.class.opcode == Op::ConstantNull
            && instruction.result_id == Some(initializer)
            && instruction.result_type == Some(vector)
    }));
    assert_eq!(
        ctx.module.functions[0].blocks[0].instructions[0].result_type,
        Some(vector)
    );
}

#[test]
fn reroot_demoted_array_element_overindex_direct() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let float = 1;
    let uint = 2;
    let uint_9 = 3;
    let arr9 = 4;
    let ptr_func_arr = 5;
    let ptr_func_float = 6;
    let arr_var = 7;
    let uint_0 = 8;
    let idx = 9;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_9),
            vec![Operand::LiteralBit32(9)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(arr9),
            vec![Operand::IdRef(float), Operand::IdRef(uint_9)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_func_arr),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(arr9),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_func_float),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx),
            vec![Operand::LiteralBit32(5)],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::Variable,
                    Some(ptr_func_arr),
                    Some(arr_var),
                    vec![Operand::StorageClass(StorageClass::Function)],
                ),
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_func_float),
                    Some(60),
                    vec![Operand::IdRef(arr_var), Operand::IdRef(uint_0)],
                ),
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_func_float),
                    Some(61),
                    vec![Operand::IdRef(60), Operand::IdRef(idx)],
                ),
                Instruction::new(Op::Load, Some(float), Some(62), vec![Operand::IdRef(61)]),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| reroot_demoted_array_element_overindex(c, 0));

    let r = ctx.module.functions[0].blocks[0]
        .instructions
        .iter()
        .find(|i| i.result_id == Some(61))
        .expect("the over-index chain must still exist");
    assert_eq!(
        r.operands,
        vec![Operand::IdRef(arr_var), Operand::IdRef(idx)],
        "the over-index must be re-rooted onto the array variable with the same index"
    );
}

#[test]
fn reroot_demoted_array_element_overindex_through_phi() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let float = 1;
    let uint = 2;
    let uint_4 = 3;
    let arr4 = 4;
    let ptr_func_arr = 5;
    let ptr_func_float = 6;
    let arr_var = 7;
    let uint_0 = 8;
    let idx = 9;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_4),
            vec![Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(arr4),
            vec![Operand::IdRef(float), Operand::IdRef(uint_4)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_func_arr),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(arr4),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_func_float),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx),
            vec![Operand::LiteralBit32(2)],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(70), vec![])),
                instructions: vec![
                    Instruction::new(
                        Op::Variable,
                        Some(ptr_func_arr),
                        Some(arr_var),
                        vec![Operand::StorageClass(StorageClass::Function)],
                    ),
                    Instruction::new(
                        Op::InBoundsAccessChain,
                        Some(ptr_func_float),
                        Some(80),
                        vec![Operand::IdRef(arr_var), Operand::IdRef(uint_0)],
                    ),
                    Instruction::new(Op::Branch, None, None, vec![Operand::IdRef(72)]),
                ],
            },
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(71), vec![])),
                instructions: vec![
                    Instruction::new(
                        Op::InBoundsAccessChain,
                        Some(ptr_func_float),
                        Some(81),
                        vec![Operand::IdRef(arr_var), Operand::IdRef(uint_0)],
                    ),
                    Instruction::new(Op::Branch, None, None, vec![Operand::IdRef(72)]),
                ],
            },
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(72), vec![])),
                instructions: vec![
                    Instruction::new(
                        Op::Phi,
                        Some(ptr_func_float),
                        Some(82),
                        vec![
                            Operand::IdRef(80),
                            Operand::IdRef(70),
                            Operand::IdRef(81),
                            Operand::IdRef(71),
                        ],
                    ),
                    Instruction::new(
                        Op::InBoundsAccessChain,
                        Some(ptr_func_float),
                        Some(83),
                        vec![Operand::IdRef(82), Operand::IdRef(idx)],
                    ),
                    Instruction::new(Op::Return, None, None, vec![]),
                ],
            },
        ],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| reroot_demoted_array_element_overindex(c, 0));

    let r = ctx.module.functions[0].blocks[2]
        .instructions
        .iter()
        .find(|i| i.result_id == Some(83))
        .expect("the over-index chain must still exist");
    assert_eq!(
        r.operands,
        vec![Operand::IdRef(arr_var), Operand::IdRef(idx)],
        "the phi-reached over-index must re-root onto the converged array variable"
    );
}

#[test]
fn remap_dynamic_word_index_collapses_to_array_member() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let inner = 2;
    let arr4 = 3;
    let outer = 4;
    let ptr_sb_outer = 5;
    let ptr_sb_uint = 6;
    let buf = 7;
    let uint_0 = 8;
    let uint_44 = 9;
    let uint_4 = 10;
    let dyn_id = 11;
    let iadd = 12;

    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(inner),
            vec![Operand::IdRef(uint)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_4),
            vec![Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(arr4),
            vec![Operand::IdRef(uint), Operand::IdRef(uint_4)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(outer),
            vec![Operand::IdRef(inner), Operand::IdRef(arr4)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_outer),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(outer),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_uint),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_sb_outer),
            Some(buf),
            vec![Operand::StorageClass(StorageClass::StorageBuffer)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_44),
            vec![Operand::LiteralBit32(44)],
        ),
    ];

    module.annotations = vec![
        Instruction::new(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(outer),
                Operand::LiteralBit32(0),
                Operand::Decoration(Decoration::Offset),
                Operand::LiteralBit32(0),
            ],
        ),
        Instruction::new(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(outer),
                Operand::LiteralBit32(1),
                Operand::Decoration(Decoration::Offset),
                Operand::LiteralBit32(176),
            ],
        ),
        Instruction::new(
            Op::Decorate,
            None,
            None,
            vec![
                Operand::IdRef(arr4),
                Operand::Decoration(Decoration::ArrayStride),
                Operand::LiteralBit32(4),
            ],
        ),
    ];

    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::Bitcast,
                    Some(uint),
                    Some(dyn_id),
                    vec![Operand::IdRef(uint_0)],
                ),
                Instruction::new(
                    Op::IAdd,
                    Some(uint),
                    Some(iadd),
                    vec![Operand::IdRef(uint_44), Operand::IdRef(dyn_id)],
                ),
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_sb_uint),
                    Some(60),
                    vec![
                        Operand::IdRef(buf),
                        Operand::IdRef(uint_0),
                        Operand::IdRef(iadd),
                    ],
                ),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| remap_dynamic_word_index_to_array_member(c, 0));

    let chain = &ctx.module.functions[0].blocks[0].instructions[2];
    assert_eq!(
        chain.operands,
        vec![
            Operand::IdRef(buf),
            chain.operands[1].clone(),
            Operand::IdRef(dyn_id),
        ],
        "chain should be %buf %uint_1 %dyn"
    );
    let Operand::IdRef(member_id) = chain.operands[1] else {
        panic!("member index not an id")
    };
    let mval = ctx
        .new_globals
        .iter()
        .chain(ctx.module.types_global_values.iter())
        .find(|g| g.result_id == Some(member_id) && g.class.opcode == Op::Constant)
        .and_then(|g| match g.operands.first() {
            Some(Operand::LiteralBit32(v)) => Some(*v),
            _ => None,
        });
    assert_eq!(mval, Some(1), "word 44 should map to array member index 1");
}

#[test]
fn remap_dynamic_word_index_to_array_struct_field_remaps_and_splits_load() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let float = 2;
    let inner = 3;
    let elem = 4;
    let arr = 5;
    let outer = 6;
    let ptr_sb_outer = 7;
    let ptr_sb_uint = 8;
    let buf = 9;
    let uint_0 = 10;
    let uint_12 = 11;
    let uint_2c = 12;
    let dyn_id = 13;
    let imul = 14;
    let iadd = 15;
    let chain = 16;
    let load = 17;

    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(inner),
            vec![Operand::IdRef(float)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(elem),
            vec![Operand::IdRef(float), Operand::IdRef(float)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_2c),
            vec![Operand::LiteralBit32(2)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(arr),
            vec![Operand::IdRef(elem), Operand::IdRef(uint_2c)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(outer),
            vec![Operand::IdRef(inner), Operand::IdRef(arr)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_outer),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(outer),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_uint),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_sb_outer),
            Some(buf),
            vec![Operand::StorageClass(StorageClass::StorageBuffer)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_12),
            vec![Operand::LiteralBit32(12)],
        ),
    ];

    module.annotations = vec![
        Instruction::new(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(outer),
                Operand::LiteralBit32(0),
                Operand::Decoration(Decoration::Offset),
                Operand::LiteralBit32(0),
            ],
        ),
        Instruction::new(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(outer),
                Operand::LiteralBit32(1),
                Operand::Decoration(Decoration::Offset),
                Operand::LiteralBit32(48),
            ],
        ),
        Instruction::new(
            Op::Decorate,
            None,
            None,
            vec![
                Operand::IdRef(arr),
                Operand::Decoration(Decoration::ArrayStride),
                Operand::LiteralBit32(8),
            ],
        ),
        Instruction::new(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(elem),
                Operand::LiteralBit32(0),
                Operand::Decoration(Decoration::Offset),
                Operand::LiteralBit32(0),
            ],
        ),
        Instruction::new(
            Op::MemberDecorate,
            None,
            None,
            vec![
                Operand::IdRef(elem),
                Operand::LiteralBit32(1),
                Operand::Decoration(Decoration::Offset),
                Operand::LiteralBit32(4),
            ],
        ),
    ];

    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::Bitcast,
                    Some(uint),
                    Some(dyn_id),
                    vec![Operand::IdRef(uint_0)],
                ),
                Instruction::new(
                    Op::IMul,
                    Some(uint),
                    Some(imul),
                    vec![Operand::IdRef(dyn_id), Operand::IdRef(uint_2c)],
                ),
                Instruction::new(
                    Op::IAdd,
                    Some(uint),
                    Some(iadd),
                    vec![Operand::IdRef(uint_12), Operand::IdRef(imul)],
                ),
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_sb_uint),
                    Some(chain),
                    vec![
                        Operand::IdRef(buf),
                        Operand::IdRef(uint_0),
                        Operand::IdRef(iadd),
                    ],
                ),
                Instruction::new(
                    Op::Load,
                    Some(uint),
                    Some(load),
                    vec![Operand::IdRef(chain)],
                ),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| {
        remap_dynamic_word_index_to_array_struct_field(c, 0)
    });

    let insts = &ctx.module.functions[0].blocks[0].instructions;
    let chain_inst = insts
        .iter()
        .find(|i| i.result_id == Some(chain))
        .expect("chain");
    let Some(rt) = chain_inst.result_type else {
        panic!("chain has no result type")
    };
    let pointee = ctx
        .new_globals
        .iter()
        .chain(ctx.module.types_global_values.iter())
        .find(|g| g.result_id == Some(rt) && g.class.opcode == Op::TypePointer)
        .and_then(|g| match g.operands.get(1) {
            Some(Operand::IdRef(p)) => Some(*p),
            _ => None,
        });
    assert_eq!(pointee, Some(float), "chain should be retyped to float*");
    assert_eq!(chain_inst.operands.len(), 4, "chain should be %buf M dyn F");
    assert_eq!(chain_inst.operands[0], Operand::IdRef(buf));
    assert_eq!(
        chain_inst.operands[2],
        Operand::IdRef(dyn_id),
        "element index is %dyn"
    );
    let const_val = |id: Operand| -> Option<u32> {
        let Operand::IdRef(cid) = id else { return None };
        ctx.new_globals
            .iter()
            .chain(ctx.module.types_global_values.iter())
            .find(|g| g.result_id == Some(cid) && g.class.opcode == Op::Constant)
            .and_then(|g| match g.operands.first() {
                Some(Operand::LiteralBit32(v)) => Some(*v),
                _ => None,
            })
    };
    assert_eq!(
        const_val(chain_inst.operands[1].clone()),
        Some(1),
        "member 1"
    );
    assert_eq!(
        const_val(chain_inst.operands[3].clone()),
        Some(0),
        "field 0"
    );

    let bc = insts
        .iter()
        .find(|i| i.result_id == Some(load))
        .expect("load id");
    assert_eq!(bc.class.opcode, Op::Bitcast, "uint load becomes a bitcast");
    assert_eq!(
        bc.result_type,
        Some(uint),
        "bitcast preserves uint result type"
    );
    let Operand::IdRef(src) = bc.operands[0] else {
        panic!("bitcast operand")
    };
    let fload = insts
        .iter()
        .find(|i| i.result_id == Some(src))
        .expect("float load");
    assert_eq!(fload.class.opcode, Op::Load, "inserted op is a load");
    assert_eq!(
        fload.result_type,
        Some(float),
        "inserted load reads the float field"
    );
    assert_eq!(
        fload.operands[0],
        Operand::IdRef(chain),
        "float load reads the chain"
    );
}

#[test]
fn drop_writeonly_dead_local_array_stores_removes_invalid_stores() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let ulong = 1;
    let uint = 2;
    let float = 3;
    let arr16 = 4;
    let ptr_fn_arr = 5;
    let ptr_fn_ulong = 6;
    let ptr_sb_float = 7;
    let arr_var = 8;
    let buf = 9;
    let uint_16 = 10;
    let idx0 = 11;
    let slot = 12;

    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(ulong),
            vec![Operand::LiteralBit32(64), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(uint_16),
            vec![Operand::LiteralBit32(16)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(arr16),
            vec![Operand::IdRef(ulong), Operand::IdRef(uint_16)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_fn_arr),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(arr16),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_fn_ulong),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(ulong),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_float),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_sb_float),
            Some(buf),
            vec![Operand::StorageClass(StorageClass::StorageBuffer)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx0),
            vec![Operand::LiteralBit32(0)],
        ),
    ];

    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            None,
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::Variable,
                    Some(ptr_fn_arr),
                    Some(arr_var),
                    vec![Operand::StorageClass(StorageClass::Function)],
                ),
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_fn_ulong),
                    Some(slot),
                    vec![Operand::IdRef(arr_var), Operand::IdRef(idx0)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(slot), Operand::IdRef(buf)],
                ),
                Instruction::new(Op::Return, None, None, vec![]),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| drop_writeonly_dead_local_array_stores(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert!(
        !body.iter().any(|i| i.class.opcode == Op::Store),
        "the dead invalid store should be removed"
    );
    assert!(
        !body.iter().any(|i| i.result_id == Some(slot)),
        "the now-dead access chain should be removed"
    );
    assert!(
        body.iter().any(|i| i.result_id == Some(arr_var)),
        "the (now unused) Function variable may remain"
    );
}

#[test]
fn guard_integer_division_by_zero_inserts_denominator_guard() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let numer = 10;
    let denom = 11;
    let div_res = 20;
    module.types_global_values = vec![Instruction::new(
        Op::TypeInt,
        None,
        Some(uint),
        vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
    )];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![
            Instruction::new(Op::FunctionParameter, Some(uint), Some(numer), vec![]),
            Instruction::new(Op::FunctionParameter, Some(uint), Some(denom), vec![]),
        ],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::UDiv,
                Some(uint),
                Some(div_res),
                vec![Operand::IdRef(numer), Operand::IdRef(denom)],
            )],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    guard_integer_division_by_zero(&mut ctx, 0);

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert_eq!(
        body.len(),
        3,
        "an IEqual + Select guard is inserted before the divide"
    );
    assert_eq!(body[0].class.opcode, Op::IEqual, "denominator == 0 test");
    assert_eq!(
        body[0].operands[0],
        Operand::IdRef(denom),
        "the zero test reads the original denominator"
    );
    assert_eq!(body[1].class.opcode, Op::Select, "select 1 when denom == 0");
    let safe = body[1].result_id.expect("select has a result id");
    let div = &body[2];
    assert_eq!(div.class.opcode, Op::UDiv, "the divide itself is preserved");
    assert_eq!(div.result_id, Some(div_res));
    assert_eq!(
        div.operands[0],
        Operand::IdRef(numer),
        "numerator unchanged"
    );
    assert_eq!(
        div.operands[1],
        Operand::IdRef(safe),
        "the divide denominator rebinds to the guarded (select) value"
    );
}

#[test]
fn guard_integer_division_by_zero_skips_a_constant_nonzero_denominator() {
    let uint = 1;
    let numer = 10;
    let four = 11;
    let nil = 12;
    let vec2 = 13;
    let mixed = 14;
    let all_four = 15;

    let divide = |result: u32, denom: u32, ty: u32| {
        Instruction::new(
            Op::UDiv,
            Some(ty),
            Some(result),
            vec![Operand::IdRef(numer), Operand::IdRef(denom)],
        )
    };
    let composite = |result: u32, parts: [u32; 2]| {
        Instruction::new(
            Op::ConstantComposite,
            Some(vec2),
            Some(result),
            parts.map(Operand::IdRef).to_vec(),
        )
    };

    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeVector,
            None,
            Some(vec2),
            vec![Operand::IdRef(uint), Operand::LiteralBit32(2)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(four),
            vec![Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(nil),
            vec![Operand::LiteralBit32(0)],
        ),
        composite(mixed, [four, nil]),
        composite(all_four, [four, four]),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![Instruction::new(
            Op::FunctionParameter,
            Some(uint),
            Some(numer),
            vec![],
        )],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                divide(20, four, uint),
                divide(21, all_four, vec2),
                divide(22, nil, uint),
                divide(23, mixed, vec2),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    guard_integer_division_by_zero(&mut ctx, 0);

    let body = &ctx.module.functions[0].blocks[0].instructions;
    let guards = body
        .iter()
        .filter(|inst| inst.class.opcode == Op::Select)
        .count();
    assert_eq!(
        guards, 2,
        "only the zero scalar and the mixed vector keep a guard"
    );

    let denom_of = |result: u32| {
        body.iter()
            .find(|inst| inst.result_id == Some(result))
            .and_then(|inst| match inst.operands.get(1) {
                Some(Operand::IdRef(denom)) => Some(*denom),
                _ => None,
            })
            .expect("the divide survives with an id denominator")
    };
    assert_eq!(
        denom_of(20),
        four,
        "a non-zero scalar constant divides directly"
    );
    assert_eq!(
        denom_of(21),
        all_four,
        "a composite with no zero lane divides directly"
    );
    assert_ne!(denom_of(22), nil, "a zero constant is still guarded");
    assert_ne!(
        denom_of(23),
        mixed,
        "a composite with one zero lane is still guarded"
    );
}

#[test]
fn integer_constant_is_never_zero_refuses_a_float_negative_zero() {
    use crate::passes::integer_constant_is_never_zero;

    let float = 1;
    let uint = 2;
    let neg_zero = 10;
    let four = 11;

    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(float),
            Some(neg_zero),
            vec![Operand::LiteralBit32(0x8000_0000)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(four),
            vec![Operand::LiteralBit32(4)],
        ),
    ];

    let ctx = crate::passes::Ctx::new(module);
    assert!(
        !integer_constant_is_never_zero(&ctx, neg_zero),
        "float -0.0 has non-zero bits but is zero"
    );
    assert!(
        integer_constant_is_never_zero(&ctx, four),
        "a non-zero integer constant is still proved"
    );
}

#[test]
fn narrow_access_chain_indices_narrows_constant_i64_index() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let ulong = 1;
    let uint = 2;
    let ptr = 3;
    let base = 10;
    let c64 = 11;
    let c32 = 12;
    let chain_a = 20;
    let chain_b = 21;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(ulong),
            vec![Operand::LiteralBit32(64), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr),
            Some(base),
            vec![Operand::StorageClass(StorageClass::StorageBuffer)],
        ),
        Instruction::new(
            Op::Constant,
            Some(ulong),
            Some(c64),
            vec![Operand::LiteralBit64(5)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(c32),
            vec![Operand::LiteralBit32(3)],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr),
                    Some(chain_a),
                    vec![Operand::IdRef(base), Operand::IdRef(c64)],
                ),
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr),
                    Some(chain_b),
                    vec![Operand::IdRef(base), Operand::IdRef(c32)],
                ),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| narrow_access_chain_indices(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    let Some(Operand::IdRef(new_idx)) = body[0].operands.get(1) else {
        panic!("chain A lost its index operand");
    };
    assert_ne!(*new_idx, c64, "the 64-bit constant index must be replaced");
    let narrowed = ctx
        .new_globals
        .iter()
        .chain(ctx.module.types_global_values.iter())
        .find(|g| g.result_id == Some(*new_idx))
        .expect("the narrowed index constant must exist");
    assert_eq!(narrowed.class.opcode, Op::Constant);
    assert_eq!(
        narrowed.result_type,
        Some(uint),
        "the narrowed index is a 32-bit uint constant"
    );
    assert_eq!(narrowed.operands, vec![Operand::LiteralBit32(5)]);
    assert_eq!(
        body[1].operands.get(1),
        Some(&Operand::IdRef(c32)),
        "an already-32-bit index must be left alone"
    );
}

#[test]
fn drop_overindexed_zero_tail_truncates_trailing_zero_overindex() {
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));

    let uint = 1;
    let struct_s = 2;
    let ptr_struct = 3;
    let ptr_uint = 4;
    let base = 10;
    let c0 = 11;
    let chain = 20;
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(struct_s),
            vec![Operand::IdRef(uint)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_struct),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(struct_s),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_uint),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_struct),
            Some(base),
            vec![Operand::StorageClass(StorageClass::StorageBuffer)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(c0),
            vec![Operand::LiteralBit32(0)],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(50),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(51),
            ],
        )),
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::InBoundsAccessChain,
                Some(ptr_uint),
                Some(chain),
                vec![Operand::IdRef(base), Operand::IdRef(c0), Operand::IdRef(c0)],
            )],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| drop_overindexed_zero_tail(c, 0));

    let chain_inst = &ctx.module.functions[0].blocks[0].instructions[0];
    assert_eq!(
        chain_inst.operands,
        vec![Operand::IdRef(base), Operand::IdRef(c0)],
        "the trailing zero over-index is dropped, leaving the valid single-index chain"
    );
}

#[test]
fn private_low_byte_word_load_reads_only_declared_byte() {
    let uchar = 1;
    let uint = 2;
    let uchar4 = 3;
    let ptr_uchar = 4;
    let ptr_uint = 5;
    let zero = 6;
    let base = 7;
    let chain = 8;
    let wide = 9;
    let bytes = 10;
    let low = 11;
    let sum = 12;
    let one = 13;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uchar),
            vec![Operand::LiteralBit32(8), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeVector,
            None,
            Some(uchar4),
            vec![Operand::IdRef(uchar), Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_uchar),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(uchar),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_uint),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(zero),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uchar),
            Some(one),
            vec![Operand::LiteralBit32(1)],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_uchar),
            Some(base),
            vec![Operand::StorageClass(StorageClass::Private)],
        ),
    ];
    module.functions.push(Function {
        def: None,
        end: None,
        parameters: vec![],
        blocks: vec![Block {
            label: None,
            instructions: vec![
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_uint),
                    Some(chain),
                    vec![Operand::IdRef(base), Operand::IdRef(zero)],
                ),
                Instruction::new(
                    Op::Load,
                    Some(uint),
                    Some(wide),
                    vec![Operand::IdRef(chain)],
                ),
                Instruction::new(
                    Op::Bitcast,
                    Some(uchar4),
                    Some(bytes),
                    vec![Operand::IdRef(wide)],
                ),
                Instruction::new(
                    Op::CompositeExtract,
                    Some(uchar),
                    Some(low),
                    vec![Operand::IdRef(bytes), Operand::LiteralBit32(0)],
                ),
                Instruction::new(
                    Op::IAdd,
                    Some(uchar),
                    Some(sum),
                    vec![Operand::IdRef(low), Operand::IdRef(one)],
                ),
            ],
        }],
    });

    let mut ctx = crate::passes::Ctx::new(module);
    lower_private_low_byte_word_load(&mut ctx, 0);

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert_eq!(body.len(), 2);
    assert_eq!(body[0].class.opcode, Op::Load);
    assert_eq!(body[0].result_type, Some(uchar));
    assert_eq!(body[0].operands, vec![Operand::IdRef(base)]);
    assert_eq!(body[1].class.opcode, Op::IAdd);
    assert_eq!(
        body[1].operands[0],
        Operand::IdRef(body[0].result_id.unwrap())
    );
}

#[test]
fn lower_scalar_i64_arithmetic_to_u32_halves_preserves_result_id() {
    let uint = 1;
    let ulong = 2;
    let lhs = 10;
    let rhs = 11;
    let product = 20;
    let difference = 21;
    let sum = 22;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(ulong),
            vec![Operand::LiteralBit32(64), Operand::LiteralBit32(0)],
        ),
    ];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(ulong),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![
            Instruction::new(Op::FunctionParameter, Some(ulong), Some(lhs), vec![]),
            Instruction::new(Op::FunctionParameter, Some(ulong), Some(rhs), vec![]),
        ],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::IMul,
                    Some(ulong),
                    Some(product),
                    vec![Operand::IdRef(lhs), Operand::IdRef(rhs)],
                ),
                Instruction::new(
                    Op::ISub,
                    Some(ulong),
                    Some(difference),
                    vec![Operand::IdRef(lhs), Operand::IdRef(rhs)],
                ),
                Instruction::new(
                    Op::IAdd,
                    Some(ulong),
                    Some(sum),
                    vec![Operand::IdRef(lhs), Operand::IdRef(rhs)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, lower_scalar_i64_arithmetic_to_u32_halves);

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert!(
        !body
            .iter()
            .any(|i| matches!(i.class.opcode, Op::IAdd | Op::ISub | Op::IMul)
                && i.result_type == Some(ulong)),
        "native 64-bit scalar arithmetic should be decomposed"
    );
    assert!(
        !body.iter().any(|i| i.class.opcode == Op::UMulExtended),
        "extended multiply is deliberately avoided"
    );
    assert!(
        body.iter()
            .filter(|i| i.class.opcode == Op::IMul && i.result_type == Some(uint))
            .count()
            >= 6,
        "16-bit pieces and 32-bit cross-products rebuild the low 64 bits"
    );
    for result in [product, difference, sum] {
        let final_inst = body
            .iter()
            .find(|i| i.result_id == Some(result))
            .expect("original result id is preserved");
        assert_eq!(final_inst.class.opcode, Op::BitwiseOr);
        assert_eq!(final_inst.result_type, Some(ulong));
    }
}

#[test]
fn lower_subword_scalar_store_splits_wide_store_into_per_element_little_endian_stores() {
    let uchar = 1;
    let uint = 2;
    let ptr_sb_uchar = 3;
    let idx0 = 4;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uchar),
            vec![Operand::LiteralBit32(8), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_uchar),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uchar),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx0),
            vec![Operand::LiteralBit32(0)],
        ),
    ];

    let base = 50;
    let obj = 51;
    let elem = 60;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_uchar),
                Some(base),
                vec![],
            ),
            Instruction::new(Op::FunctionParameter, Some(uint), Some(obj), vec![]),
        ],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::PtrAccessChain,
                    Some(ptr_sb_uchar),
                    Some(elem),
                    vec![Operand::IdRef(base), Operand::IdRef(idx0)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(elem), Operand::IdRef(obj)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| lower_subword_scalar_store(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    let stores: Vec<&Instruction> = body
        .iter()
        .filter(|i| i.class.opcode == Op::Store)
        .collect();
    assert_eq!(
        stores.len(),
        4,
        "one store per 8-bit slot of the 32-bit object"
    );
    assert!(
        !stores
            .iter()
            .any(|s| s.operands.get(1) == Some(&Operand::IdRef(obj))),
        "the wide object is never stored directly through the byte pointer"
    );
    let truncations = body
        .iter()
        .filter(|i| i.class.opcode == Op::UConvert && i.result_type == Some(uchar))
        .count();
    assert_eq!(
        truncations, 4,
        "each slot narrows to the uchar pointee width"
    );
    let shifts = body
        .iter()
        .filter(|i| i.class.opcode == Op::ShiftRightLogical)
        .count();
    assert_eq!(
        shifts, 3,
        "slots 1,2,3 shift the object right; slot 0 does not"
    );
    let chains = body
        .iter()
        .filter(|i| i.class.opcode == Op::PtrAccessChain)
        .count();
    assert_eq!(
        chains, 4,
        "three sibling element pointers plus the original base chain"
    );
}

#[test]
fn lower_subword_scalar_store_splits_wide_store_through_array_element_access_chain() {
    let uchar = 1;
    let uint = 2;
    let runtime_uchar = 3;
    let block_ty = 4;
    let ptr_sb_block = 5;
    let ptr_sb_uchar = 6;
    let member0 = 7;
    let dyn_idx = 8;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uchar),
            vec![Operand::LiteralBit32(8), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeRuntimeArray,
            None,
            Some(runtime_uchar),
            vec![Operand::IdRef(uchar)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(block_ty),
            vec![Operand::IdRef(runtime_uchar)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_block),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(block_ty),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_uchar),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uchar),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(member0),
            vec![Operand::LiteralBit32(0)],
        ),
    ];

    let base = 50;
    let obj = 51;
    let elem = 60;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_block),
                Some(base),
                vec![],
            ),
            Instruction::new(Op::FunctionParameter, Some(uint), Some(obj), vec![]),
            Instruction::new(Op::FunctionParameter, Some(uint), Some(dyn_idx), vec![]),
        ],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::InBoundsAccessChain,
                    Some(ptr_sb_uchar),
                    Some(elem),
                    vec![
                        Operand::IdRef(base),
                        Operand::IdRef(member0),
                        Operand::IdRef(dyn_idx),
                    ],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(elem), Operand::IdRef(obj)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| lower_subword_scalar_store(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert_eq!(
        body.iter().filter(|i| i.class.opcode == Op::Store).count(),
        4,
        "the wide store is split even when the element pointer is a composed access-chain"
    );
    assert!(
        !body.iter().any(|i| i.class.opcode == Op::Store
            && i.operands.get(1) == Some(&Operand::IdRef(obj))),
        "the original wide object is not stored directly through the uchar pointer"
    );
    assert_eq!(
        body.iter()
            .filter(|i| i.class.opcode == Op::PtrAccessChain)
            .count(),
        3,
        "slots 1..3 use sibling element pointers from the access-chain element"
    );
}

#[test]
fn lower_subword_scalar_store_splits_vector_into_scalar_element_stores() {
    let ushort = 1;
    let ulong = 2;
    let v4ushort = 3;
    let ptr_sb_ushort = 4;
    let idx0 = 5;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(ushort),
            vec![Operand::LiteralBit32(16), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(ulong),
            vec![Operand::LiteralBit32(64), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeVector,
            None,
            Some(v4ushort),
            vec![Operand::IdRef(ushort), Operand::LiteralBit32(4)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_ushort),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(ushort),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(ulong),
            Some(idx0),
            vec![Operand::LiteralBit64(0)],
        ),
    ];

    let base = 50;
    let object = 51;
    let element = 60;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(ulong),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_ushort),
                Some(base),
                vec![],
            ),
            Instruction::new(Op::FunctionParameter, Some(v4ushort), Some(object), vec![]),
        ],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::PtrAccessChain,
                    Some(ptr_sb_ushort),
                    Some(element),
                    vec![Operand::IdRef(base), Operand::IdRef(idx0)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(element), Operand::IdRef(object)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| lower_subword_scalar_store(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert_eq!(
        body.iter()
            .filter(|inst| inst.class.opcode == Op::Store)
            .count(),
        4,
        "one scalar store per vector lane"
    );
    assert!(
        !body.iter().any(|inst| inst.class.opcode == Op::Store
            && inst.operands.get(1) == Some(&Operand::IdRef(object))),
        "the mismatched vector store is removed"
    );
    assert!(
        body.iter()
            .any(|inst| inst.class.opcode == Op::Bitcast && inst.result_type == Some(ulong)),
        "the vector payload is reinterpreted once as its 64-bit bit pattern"
    );
}

#[test]
fn lower_subword_scalar_store_leaves_matched_and_non_element_stores_alone() {
    let uchar = 1;
    let uint = 2;
    let ptr_sb_uchar = 3;
    let ptr_sb_uint = 4;
    let idx0 = 5;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uchar),
            vec![Operand::LiteralBit32(8), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_uchar),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uchar),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_uint),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(uint),
            ],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx0),
            vec![Operand::LiteralBit32(0)],
        ),
    ];

    let base = 50;
    let byte_obj = 51;
    let wide_obj = 52;
    let wide_param_ptr = 53;
    let elem = 60;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(uint),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_uchar),
                Some(base),
                vec![],
            ),
            Instruction::new(Op::FunctionParameter, Some(uchar), Some(byte_obj), vec![]),
            Instruction::new(Op::FunctionParameter, Some(uint), Some(wide_obj), vec![]),
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_uint),
                Some(wide_param_ptr),
                vec![],
            ),
        ],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::PtrAccessChain,
                    Some(ptr_sb_uchar),
                    Some(elem),
                    vec![Operand::IdRef(base), Operand::IdRef(idx0)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(elem), Operand::IdRef(byte_obj)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(wide_param_ptr), Operand::IdRef(wide_obj)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| lower_subword_scalar_store(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert_eq!(
        body.iter().filter(|i| i.class.opcode == Op::Store).count(),
        2,
        "neither store is split"
    );
    assert!(
        body.iter().any(|i| i.class.opcode == Op::Store
            && i.operands == vec![Operand::IdRef(elem), Operand::IdRef(byte_obj)]),
        "the matched byte store is untouched"
    );
    assert!(
        body.iter().any(|i| i.class.opcode == Op::Store
            && i.operands == vec![Operand::IdRef(wide_param_ptr), Operand::IdRef(wide_obj)]),
        "the wide store through a non-element pointer is untouched"
    );
    assert!(
        !body.iter().any(|i| i.class.opcode == Op::ShiftRightLogical),
        "no slotting arithmetic is emitted"
    );
}

#[test]
fn neutralize_null_access_chains_poisons_null_derived_chain_load_and_store() {
    let float = 1;
    let ptr_sb_float = 2;
    let uint = 3;
    let idx0 = 4;
    let null_base = 5;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_float),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::ConstantNull,
            Some(ptr_sb_float),
            Some(null_base),
            vec![],
        ),
    ];

    let chain = 60;
    let val = 61;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::AccessChain,
                    Some(ptr_sb_float),
                    Some(chain),
                    vec![Operand::IdRef(null_base), Operand::IdRef(idx0)],
                ),
                Instruction::new(
                    Op::Load,
                    Some(float),
                    Some(val),
                    vec![Operand::IdRef(chain)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(null_base), Operand::IdRef(val)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| neutralize_null_access_chains(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert!(
        !body.iter().any(|i| matches!(
            i.class.opcode,
            Op::AccessChain | Op::InBoundsAccessChain | Op::PtrAccessChain
        )),
        "the null-rooted chain is removed"
    );
    assert!(
        !body.iter().any(|i| i.class.opcode == Op::Load),
        "the load through the null pointer is removed"
    );
    assert!(
        !body.iter().any(|i| i.class.opcode == Op::Store),
        "the store through the null pointer is dropped entirely"
    );
    let undef = body
        .iter()
        .find(|i| i.result_id == Some(chain))
        .expect("the chain result id survives as a poisoned value");
    assert_eq!(undef.class.opcode, Op::Undef);
    assert_eq!(undef.result_type, Some(ptr_sb_float));
    let copy = body
        .iter()
        .find(|i| i.result_id == Some(val))
        .expect("the load result id survives as a null copy");
    assert_eq!(copy.class.opcode, Op::CopyObject);
    assert_eq!(copy.result_type, Some(float));
    let Some(Operand::IdRef(zero)) = copy.operands.first() else {
        panic!("copy sources a value id");
    };
    let zero_def = ctx
        .new_globals
        .iter()
        .find(|i| i.result_id == Some(*zero))
        .expect("the null source is a synthesized global");
    assert_eq!(zero_def.class.opcode, Op::ConstantNull);
    assert_eq!(zero_def.result_type, Some(float));
}

#[test]
fn neutralize_null_access_chains_names_one_null_per_type() {
    let float = 1;
    let ptr_sb_float = 2;
    let null_base = 5;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_float),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::ConstantNull,
            Some(ptr_sb_float),
            Some(null_base),
            vec![],
        ),
    ];
    let first = 60;
    let second = 61;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::Load,
                    Some(float),
                    Some(first),
                    vec![Operand::IdRef(null_base)],
                ),
                Instruction::new(
                    Op::Load,
                    Some(float),
                    Some(second),
                    vec![Operand::IdRef(null_base)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| neutralize_null_access_chains(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    let source_of = |result| {
        let copy = body
            .iter()
            .find(|i| i.result_id == Some(result))
            .expect("the load result id survives as a null copy");
        assert_eq!(copy.class.opcode, Op::CopyObject);
        match copy.operands.first() {
            Some(Operand::IdRef(zero)) => *zero,
            _ => panic!("copy sources a value id"),
        }
    };
    assert_eq!(
        source_of(first),
        source_of(second),
        "both copies name the same null"
    );
    let nulls = ctx
        .new_globals
        .iter()
        .filter(|i| i.class.opcode == Op::ConstantNull && i.result_type == Some(float))
        .count();
    assert_eq!(nulls, 1, "one float null is synthesized, not two");
}

#[test]
fn neutralize_null_access_chains_leaves_live_pointer_access_alone() {
    let float = 1;
    let ptr_sb_float = 2;
    let uint = 3;
    let idx0 = 4;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_float),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx0),
            vec![Operand::LiteralBit32(0)],
        ),
    ];

    let base = 50;
    let chain = 60;
    let val = 61;
    let chain_ops = vec![Operand::IdRef(base), Operand::IdRef(idx0)];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![Instruction::new(
            Op::FunctionParameter,
            Some(ptr_sb_float),
            Some(base),
            vec![],
        )],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::AccessChain,
                    Some(ptr_sb_float),
                    Some(chain),
                    chain_ops.clone(),
                ),
                Instruction::new(
                    Op::Load,
                    Some(float),
                    Some(val),
                    vec![Operand::IdRef(chain)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(chain), Operand::IdRef(val)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| neutralize_null_access_chains(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert_eq!(body.len(), 3, "no instruction is added or removed");
    let chain_inst = body.iter().find(|i| i.result_id == Some(chain)).unwrap();
    assert_eq!(chain_inst.class.opcode, Op::AccessChain);
    assert_eq!(chain_inst.operands, chain_ops);
    assert!(
        body.iter()
            .any(|i| i.class.opcode == Op::Load && i.result_id == Some(val)),
        "the load over the live pointer survives"
    );
    assert!(
        body.iter().any(|i| i.class.opcode == Op::Store),
        "the store over the live pointer survives"
    );
}

#[test]
fn neutralize_private_placeholder_access_chains_replaces_unnamed_null_private_chain() {
    let float = 1;
    let uint = 2;
    let len2 = 3;
    let arr = 4;
    let ptr_priv_arr = 5;
    let ptr_priv_float = 6;
    let null_arr = 7;
    let idx0 = 8;
    let var = 9;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(len2),
            vec![Operand::LiteralBit32(2)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(arr),
            vec![Operand::IdRef(float), Operand::IdRef(len2)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_priv_arr),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(arr),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_priv_float),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(Op::ConstantNull, Some(arr), Some(null_arr), vec![]),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_priv_arr),
            Some(var),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(null_arr),
            ],
        ),
    ];

    let chain = 60;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::AccessChain,
                Some(ptr_priv_float),
                Some(chain),
                vec![Operand::IdRef(var), Operand::IdRef(idx0)],
            )],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| {
        neutralize_private_placeholder_access_chains(c, 0).unwrap()
    });

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert!(
        !body.iter().any(|i| i.class.opcode == Op::AccessChain),
        "the placeholder-rooted chain is removed"
    );
    let copy = body
        .iter()
        .find(|i| i.result_id == Some(chain))
        .expect("the chain result id survives as a copy");
    assert_eq!(copy.class.opcode, Op::CopyObject);
    assert_eq!(copy.result_type, Some(ptr_priv_float));
    let Some(Operand::IdRef(placeholder)) = copy.operands.first() else {
        panic!("copy sources a placeholder pointer id");
    };
    let ph_def = ctx
        .new_globals
        .iter()
        .find(|i| i.result_id == Some(*placeholder))
        .expect("placeholder pointer is a synthesized global");
    assert_eq!(ph_def.class.opcode, Op::Variable);
    assert_eq!(ph_def.result_type, Some(ptr_priv_float));
    assert_eq!(
        ph_def.operands.first(),
        Some(&Operand::StorageClass(StorageClass::Private))
    );
}

#[test]
fn neutralize_private_placeholder_component_replaces_loop_phi_and_backedge() {
    let float = 1;
    let uint = 2;
    let len2 = 3;
    let arr = 4;
    let ptr_priv_arr = 5;
    let ptr_priv_float = 6;
    let null_arr = 7;
    let idx0 = 8;
    let var = 9;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(len2),
            vec![Operand::LiteralBit32(2)],
        ),
        Instruction::new(
            Op::TypeArray,
            None,
            Some(arr),
            vec![Operand::IdRef(float), Operand::IdRef(len2)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_priv_arr),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(arr),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_priv_float),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(Op::ConstantNull, Some(arr), Some(null_arr), vec![]),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_priv_arr),
            Some(var),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(null_arr),
            ],
        ),
    ];

    let entry = 50;
    let header = 51;
    let latch = 52;
    let first = 60;
    let phi = 61;
    let backedge = 62;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![],
        blocks: vec![
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(entry), vec![])),
                instructions: vec![
                    Instruction::new(
                        Op::AccessChain,
                        Some(ptr_priv_float),
                        Some(first),
                        vec![Operand::IdRef(var), Operand::IdRef(idx0)],
                    ),
                    Instruction::new(Op::Branch, None, None, vec![Operand::IdRef(header)]),
                ],
            },
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(header), vec![])),
                instructions: vec![
                    Instruction::new(
                        Op::Phi,
                        Some(ptr_priv_float),
                        Some(phi),
                        vec![
                            Operand::IdRef(first),
                            Operand::IdRef(entry),
                            Operand::IdRef(backedge),
                            Operand::IdRef(latch),
                        ],
                    ),
                    Instruction::new(Op::Branch, None, None, vec![Operand::IdRef(latch)]),
                ],
            },
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(latch), vec![])),
                instructions: vec![
                    Instruction::new(
                        Op::AccessChain,
                        Some(ptr_priv_float),
                        Some(backedge),
                        vec![Operand::IdRef(var), Operand::IdRef(idx0)],
                    ),
                    Instruction::new(Op::Branch, None, None, vec![Operand::IdRef(header)]),
                ],
            },
        ],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| {
        neutralize_private_placeholder_access_chains(c, 0).unwrap()
    });

    for result in [first, phi, backedge] {
        let inst = ctx.module.functions[0]
            .blocks
            .iter()
            .flat_map(|block| block.instructions.iter())
            .find(|inst| inst.result_id == Some(result))
            .expect("placeholder-derived pointer result survives");
        assert_eq!(inst.class.opcode, Op::CopyObject);
        assert_eq!(inst.result_type, Some(ptr_priv_float));
    }
    assert!(!ctx.module.functions[0]
        .blocks
        .iter()
        .flat_map(|block| block.instructions.iter())
        .any(|inst| matches!(inst.class.opcode, Op::Phi | Op::AccessChain)));
}

#[test]
fn neutralize_private_placeholder_access_chains_spares_named_private_variable() {
    let float = 1;
    let uint = 2;
    let ptr_priv_float = 3;
    let null_float = 4;
    let idx0 = 5;
    let var = 6;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_priv_float),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(Op::ConstantNull, Some(float), Some(null_float), vec![]),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(idx0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_priv_float),
            Some(var),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(null_float),
            ],
        ),
    ];
    module.debug_names = vec![Instruction::new(
        Op::Name,
        None,
        None,
        vec![
            Operand::IdRef(var),
            Operand::LiteralString("g_state".into()),
        ],
    )];

    let chain = 60;
    let chain_ops = vec![Operand::IdRef(var), Operand::IdRef(idx0)];
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![Instruction::new(
                Op::AccessChain,
                Some(ptr_priv_float),
                Some(chain),
                chain_ops.clone(),
            )],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    run_idempotent(&mut ctx, |c| {
        neutralize_private_placeholder_access_chains(c, 0).unwrap()
    });

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert_eq!(body.len(), 1, "no instruction is added or removed");
    assert_eq!(body[0].class.opcode, Op::AccessChain);
    assert_eq!(body[0].operands, chain_ops, "the named chain is untouched");
}

#[test]
fn recover_inlined_local_pointer_fields_forwards_stored_source_to_matching_load() {
    let float = 1;
    let ptr_sb_float = 2;
    let uint = 3;
    let c1 = 4;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_float),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(c1),
            vec![Operand::LiteralBit32(1)],
        ),
    ];

    let root = 50;
    let source = 80;
    let stored_val = 70;
    let chain = 60;
    let load = 90;
    let dynamic_load = 95;
    let consumer = 100;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_float),
                Some(root),
                vec![],
            ),
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_float),
                Some(source),
                vec![],
            ),
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_float),
                Some(stored_val),
                vec![],
            ),
        ],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::AccessChain,
                    Some(ptr_sb_float),
                    Some(chain),
                    vec![Operand::IdRef(root), Operand::IdRef(c1)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(chain), Operand::IdRef(stored_val)],
                ),
                Instruction::new(
                    Op::Load,
                    Some(ptr_sb_float),
                    Some(load),
                    vec![Operand::IdRef(chain)],
                ),
                Instruction::new(
                    Op::CopyObject,
                    Some(ptr_sb_float),
                    Some(consumer),
                    vec![Operand::IdRef(load)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });
    let mut ctx = crate::passes::Ctx::new(module);
    ctx.emit_sidecar
        .local_pointer_field_stores
        .push(crate::emit_sidecar::LocalPointerFieldStore {
            id: stored_val,
            source,
            root,
            indices: vec![1],
        });
    ctx.emit_sidecar
        .local_pointer_field_loads
        .push(crate::emit_sidecar::LocalPointerFieldLoad {
            id: load,
            root,
            indices: vec![1],
        });
    ctx.emit_sidecar.local_pointer_dynamic_field_loads.push(
        crate::emit_sidecar::LocalPointerDynamicFieldLoad {
            id: dynamic_load,
            root: load,
            prefix: vec![],
            index: c1,
            suffix: vec![0],
        },
    );
    run_idempotent(&mut ctx, |c| recover_inlined_local_pointer_fields(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    let consumer_inst = body.iter().find(|i| i.result_id == Some(consumer)).unwrap();
    assert_eq!(
        consumer_inst.operands,
        vec![Operand::IdRef(source)],
        "the load use is repointed at the stored source pointer"
    );
    assert!(
        body.iter().any(|i| i.result_id == Some(load)),
        "the load def id is preserved; only its uses forward"
    );
    assert_eq!(
        ctx.emit_sidecar.local_pointer_dynamic_field_loads[0].root, source,
        "typed consumers observe the same forwarding as function operands"
    );
}

#[test]
fn recover_inlined_local_pointer_fields_leaves_key_mismatched_load_alone() {
    let float = 1;
    let ptr_sb_float = 2;
    let uint = 3;
    let c1 = 4;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_float),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(c1),
            vec![Operand::LiteralBit32(1)],
        ),
    ];

    let root = 50;
    let source = 80;
    let stored_val = 70;
    let chain = 60;
    let load = 90;
    let consumer = 100;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_float),
                Some(root),
                vec![],
            ),
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_float),
                Some(source),
                vec![],
            ),
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_float),
                Some(stored_val),
                vec![],
            ),
        ],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::AccessChain,
                    Some(ptr_sb_float),
                    Some(chain),
                    vec![Operand::IdRef(root), Operand::IdRef(c1)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(chain), Operand::IdRef(stored_val)],
                ),
                Instruction::new(
                    Op::Load,
                    Some(ptr_sb_float),
                    Some(load),
                    vec![Operand::IdRef(chain)],
                ),
                Instruction::new(
                    Op::CopyObject,
                    Some(ptr_sb_float),
                    Some(consumer),
                    vec![Operand::IdRef(load)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });
    let mut ctx = crate::passes::Ctx::new(module);
    ctx.emit_sidecar
        .local_pointer_field_stores
        .push(crate::emit_sidecar::LocalPointerFieldStore {
            id: stored_val,
            source,
            root,
            indices: vec![2],
        });
    ctx.emit_sidecar
        .local_pointer_field_loads
        .push(crate::emit_sidecar::LocalPointerFieldLoad {
            id: load,
            root,
            indices: vec![2],
        });
    run_idempotent(&mut ctx, |c| recover_inlined_local_pointer_fields(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    let consumer_inst = body.iter().find(|i| i.result_id == Some(consumer)).unwrap();
    assert_eq!(
        consumer_inst.operands,
        vec![Operand::IdRef(load)],
        "the key-mismatched load is not forwarded"
    );
}

#[test]
fn recover_inlined_local_pointer_fields_leaves_non_pointer_source_alone() {
    let float = 1;
    let ptr_sb_float = 2;
    let uint = 3;
    let c1 = 4;
    let ulong = 5;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_float),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(c1),
            vec![Operand::LiteralBit32(1)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(ulong),
            vec![Operand::LiteralBit32(64), Operand::LiteralBit32(0)],
        ),
    ];

    let root = 50;
    let source = 80;
    let stored_val = 70;
    let chain = 60;
    let load = 90;
    let consumer = 100;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_float),
                Some(root),
                vec![],
            ),
            Instruction::new(Op::FunctionParameter, Some(ulong), Some(source), vec![]),
            Instruction::new(Op::FunctionParameter, Some(ulong), Some(stored_val), vec![]),
        ],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::AccessChain,
                    Some(ptr_sb_float),
                    Some(chain),
                    vec![Operand::IdRef(root), Operand::IdRef(c1)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(chain), Operand::IdRef(stored_val)],
                ),
                Instruction::new(
                    Op::Load,
                    Some(ptr_sb_float),
                    Some(load),
                    vec![Operand::IdRef(chain)],
                ),
                Instruction::new(
                    Op::AccessChain,
                    Some(ptr_sb_float),
                    Some(consumer),
                    vec![Operand::IdRef(load), Operand::IdRef(c1)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });
    let mut ctx = crate::passes::Ctx::new(module);
    ctx.emit_sidecar
        .local_pointer_field_stores
        .push(crate::emit_sidecar::LocalPointerFieldStore {
            id: stored_val,
            source,
            root,
            indices: vec![1],
        });
    ctx.emit_sidecar
        .local_pointer_field_loads
        .push(crate::emit_sidecar::LocalPointerFieldLoad {
            id: load,
            root,
            indices: vec![1],
        });
    run_idempotent(&mut ctx, |c| recover_inlined_local_pointer_fields(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    let consumer_inst = body.iter().find(|i| i.result_id == Some(consumer)).unwrap();
    assert_eq!(
        consumer_inst.operands,
        vec![Operand::IdRef(load), Operand::IdRef(c1)],
        "the access chain still descends the pointer load, not the ulong source"
    );
}

#[test]
fn recover_inlined_local_pointer_fields_forwards_a_loaded_image_into_a_handle_load() {
    let float = 1;
    let image = 2;
    let ptr_uc_image = 3;
    let uint = 4;
    let c1 = 5;
    let ptr_sb_float = 6;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(100));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeImage,
            None,
            Some(image),
            vec![
                Operand::IdRef(float),
                Operand::Dim(spirv::Dim::Dim2D),
                Operand::LiteralBit32(0),
                Operand::LiteralBit32(0),
                Operand::LiteralBit32(0),
                Operand::LiteralBit32(1),
                Operand::ImageFormat(spirv::ImageFormat::Unknown),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_uc_image),
            vec![
                Operand::StorageClass(StorageClass::UniformConstant),
                Operand::IdRef(image),
            ],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(c1),
            vec![Operand::LiteralBit32(1)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_sb_float),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
    ];

    let root = 50;
    let source = 80;
    let stored_val = 70;
    let chain = 60;
    let load = 90;
    let consumer = 100;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_sb_float),
                Some(root),
                vec![],
            ),
            Instruction::new(Op::FunctionParameter, Some(image), Some(source), vec![]),
            Instruction::new(
                Op::FunctionParameter,
                Some(ptr_uc_image),
                Some(stored_val),
                vec![],
            ),
        ],
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(52), vec![])),
            instructions: vec![
                Instruction::new(
                    Op::AccessChain,
                    Some(ptr_sb_float),
                    Some(chain),
                    vec![Operand::IdRef(root), Operand::IdRef(c1)],
                ),
                Instruction::new(
                    Op::Store,
                    None,
                    None,
                    vec![Operand::IdRef(chain), Operand::IdRef(stored_val)],
                ),
                Instruction::new(
                    Op::Load,
                    Some(ptr_uc_image),
                    Some(load),
                    vec![Operand::IdRef(chain)],
                ),
                Instruction::new(
                    Op::CopyObject,
                    Some(ptr_uc_image),
                    Some(consumer),
                    vec![Operand::IdRef(load)],
                ),
            ],
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });
    let mut ctx = crate::passes::Ctx::new(module);
    ctx.emit_sidecar
        .local_pointer_field_stores
        .push(crate::emit_sidecar::LocalPointerFieldStore {
            id: stored_val,
            source,
            root,
            indices: vec![1],
        });
    ctx.emit_sidecar
        .local_pointer_field_loads
        .push(crate::emit_sidecar::LocalPointerFieldLoad {
            id: load,
            root,
            indices: vec![1],
        });
    run_idempotent(&mut ctx, |c| recover_inlined_local_pointer_fields(c, 0));

    let body = &ctx.module.functions[0].blocks[0].instructions;
    let consumer_inst = body.iter().find(|i| i.result_id == Some(consumer)).unwrap();
    assert_eq!(
        consumer_inst.operands,
        vec![Operand::IdRef(source)],
        "the loaded image reaches the consumer even though it is no longer pointer typed"
    );
}

#[test]
fn recover_inlined_dynamic_pointer_table_selects_exact_stored_sources() {
    let float = 1;
    let ptr = 2;
    let uint = 3;
    let c0 = 4;
    let c1 = 5;
    let c2 = 6;
    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(200));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr),
            vec![
                Operand::StorageClass(StorageClass::StorageBuffer),
                Operand::IdRef(float),
            ],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(c0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(c1),
            vec![Operand::LiteralBit32(1)],
        ),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(c2),
            vec![Operand::LiteralBit32(2)],
        ),
    ];

    let root = 20;
    let index = 21;
    let sources = [30, 31, 32];
    let markers = [40, 41, 42];
    let slots = [50, 51, 52];
    let base = 53;
    let dynamic_slot = 54;
    let load = 60;
    let consumer = 61;
    let mut instructions = Vec::new();
    for ((slot, marker), constant) in slots.into_iter().zip(markers).zip([c0, c1, c2]) {
        instructions.push(Instruction::new(
            Op::AccessChain,
            Some(ptr),
            Some(slot),
            vec![Operand::IdRef(root), Operand::IdRef(constant)],
        ));
        instructions.push(Instruction::new(
            Op::Store,
            None,
            None,
            vec![Operand::IdRef(slot), Operand::IdRef(marker)],
        ));
    }
    instructions.extend([
        Instruction::new(
            Op::AccessChain,
            Some(ptr),
            Some(base),
            vec![Operand::IdRef(root), Operand::IdRef(c0)],
        ),
        Instruction::new(
            Op::PtrAccessChain,
            Some(ptr),
            Some(dynamic_slot),
            vec![Operand::IdRef(base), Operand::IdRef(index)],
        ),
        Instruction::new(
            Op::Load,
            Some(ptr),
            Some(load),
            vec![Operand::IdRef(dynamic_slot)],
        ),
        Instruction::new(
            Op::CopyObject,
            Some(ptr),
            Some(consumer),
            vec![Operand::IdRef(load)],
        ),
    ]);
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(10),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(11),
            ],
        )),
        parameters: std::iter::once((root, ptr))
            .chain(std::iter::once((index, uint)))
            .chain(sources.into_iter().map(|source| (source, ptr)))
            .chain(markers.into_iter().map(|marker| (marker, ptr)))
            .map(|(id, ty)| Instruction::new(Op::FunctionParameter, Some(ty), Some(id), vec![]))
            .collect(),
        blocks: vec![Block {
            label: Some(Instruction::new(Op::Label, None, Some(12), vec![])),
            instructions,
        }],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });
    let mut ctx = crate::passes::Ctx::new(module);
    for (index, (id, source)) in markers.into_iter().zip(sources).enumerate() {
        ctx.emit_sidecar.local_pointer_field_stores.push(
            crate::emit_sidecar::LocalPointerFieldStore {
                id,
                source,
                root,
                indices: vec![index as u32],
            },
        );
    }
    recover_inlined_local_dynamic_pointer_fields(&mut ctx, 0).unwrap();

    let body = &ctx.module.functions[0].blocks[0].instructions;
    assert!(!body
        .iter()
        .any(|inst| inst.class.opcode == Op::Load && inst.result_id == Some(load)));
    let selected = body
        .iter()
        .find(|inst| inst.result_id == Some(load))
        .expect("final dynamic table selection");
    assert_eq!(selected.class.opcode, Op::Select);
    assert_eq!(selected.result_type, Some(ptr));
    assert_eq!(
        body.iter()
            .filter(|inst| inst.class.opcode == Op::Select)
            .count(),
        2
    );
}

#[test]
fn texture_handle_stored_on_one_path_queries_real_image_not_zero() {
    use crate::fxhash::{HashMap, HashSet};
    use spirv::Word;

    let ll = include_str!("../../tests/fixtures/local_pointer_fields/texture_handle_one_path.ll");
    let tmp = std::env::temp_dir().join(format!(
        "m2v_texture_handle_one_path_{}",
        std::process::id()
    ));
    let _ = std::fs::create_dir_all(&tmp);
    let result = crate::translate_sanitized_native_reflected(
        ll,
        crate::passes::Stage::Kernel,
        &tmp,
        crate::passes::TransformOptions::default(),
    );
    let _ = std::fs::remove_dir_all(&tmp);
    let (spv, _reflection) =
        result.expect("texture handle stored on one path must translate cleanly");
    let module = crate::spirv_module::load_bytes(&spv).expect("load translated SPIR-V");
    let asm = module.disassemble();

    // Every texture comes from one shared runtime array with a computed index, so there is no per-texture
    // variable: the check is that the two size queries read two different image loads.
    let mut defs: HashMap<Word, &Instruction> = HashMap::default();
    for func in &module.functions {
        for block in &func.blocks {
            for inst in &block.instructions {
                if let Some(id) = inst.result_id {
                    defs.insert(id, inst);
                }
            }
        }
    }
    let image_types: HashSet<Word> = module
        .types_global_values
        .iter()
        .filter(|inst| inst.class.opcode == Op::TypeImage)
        .filter_map(|inst| inst.result_id)
        .collect();
    let entry_id = module
        .entry_points
        .first()
        .and_then(|entry| match entry.operands.get(1) {
            Some(Operand::IdRef(id)) => Some(*id),
            _ => None,
        })
        .expect("module must have an entry point");
    let entry = module
        .functions
        .iter()
        .find(|func| func.def.as_ref().and_then(|def| def.result_id) == Some(entry_id))
        .expect("entry function must exist");
    let queries: Vec<&Instruction> = entry
        .blocks
        .iter()
        .flat_map(|block| block.instructions.iter())
        .filter(|inst| inst.class.opcode == Op::ImageQuerySizeLod)
        .collect();
    assert_eq!(
        queries.len(),
        2,
        "the fixture holds two size queries and both must be in the entry function:\n{asm}"
    );
    let mut loads: Vec<Word> = Vec::new();
    for query in &queries {
        let Some(Operand::IdRef(mut cur)) = query.operands.first().cloned() else {
            panic!("size query without an image operand: {query:?}\n{asm}");
        };
        let load = loop {
            let def = defs
                .get(&cur)
                .unwrap_or_else(|| panic!("query image id {cur} has no definition:\n{asm}"));
            match def.class.opcode {
                Op::CopyObject => match def.operands.first() {
                    Some(Operand::IdRef(src)) => cur = *src,
                    _ => panic!("malformed OpCopyObject {def:?}\n{asm}"),
                },
                Op::Load if def.result_type.is_some_and(|ty| image_types.contains(&ty)) => {
                    break cur;
                }
                _ => panic!("size query image {cur} is not an image OpLoad: {def:?}\n{asm}"),
            }
        };
        loads.push(load);
    }
    assert_ne!(
        loads[0], loads[1],
        "both size queries read the same image load, so one texture's width stands in for the other:\n{asm}"
    );
    let chain_index = |load: Word| match defs[&load].operands.first() {
        Some(Operand::IdRef(ptr)) => defs.get(ptr).and_then(|chain| match chain.operands.get(1) {
            Some(Operand::IdRef(index)) => Some(*index),
            _ => None,
        }),
        _ => None,
    };
    if let (Some(a), Some(b)) = (chain_index(loads[0]), chain_index(loads[1])) {
        assert_ne!(a, b, "both image loads use the same array index:\n{asm}");
    }

    let zero_consts: HashSet<Word> = module
        .types_global_values
        .iter()
        .filter(|inst| match inst.class.opcode {
            Op::ConstantNull => true,
            Op::Constant => matches!(
                inst.operands.first(),
                Some(Operand::LiteralBit32(0)) | Some(Operand::LiteralBit64(0))
            ),
            _ => false,
        })
        .filter_map(|inst| inst.result_id)
        .collect();

    let iadds: Vec<&Instruction> = module
        .functions
        .iter()
        .flat_map(|func| func.blocks.iter())
        .flat_map(|block| block.instructions.iter())
        .filter(|inst| inst.class.opcode == Op::IAdd)
        .collect();
    assert!(
        !iadds.is_empty(),
        "expected an OpIAdd for the sum of texture widths:\n{asm}"
    );
    for iadd in iadds {
        for op in &iadd.operands {
            let Operand::IdRef(arg) = op else {
                continue;
            };
            let mut cur = *arg;
            for _ in 0..8 {
                assert!(
                    !zero_consts.contains(&cur),
                    "constant 0 (or OpCopyObject of constant 0) feeds OpIAdd {iadd:?}:\n{asm}"
                );
                let Some(def) = defs.get(&cur) else {
                    break;
                };
                if matches!(def.class.opcode, Op::CopyObject | Op::Bitcast) {
                    if let Some(Operand::IdRef(src)) = def.operands.first() {
                        cur = *src;
                        continue;
                    }
                }
                break;
            }
        }
    }
}

#[path = "../../tests/support/mod.rs"]
mod support;

#[test]
fn texture_handle_queries_the_texture_stored_on_each_path() {
    use support::Val::{Int, List, Named};
    let ll = include_str!("../../tests/fixtures/local_pointer_fields/texture_handle_one_path.ll");
    let two_handles = ll.replace(
        "skip:\n  br label %join",
        "skip:\n  store ptr addrspace(1) %tex1, ptr %slot, align 8\n  br label %join",
    );
    assert_ne!(two_handles, ll);
    // The original second branch bypasses the query on skip. Also observe the slot after either store.
    let both = two_handles.replace("br i1 %cond, label %use, label %done", "br label %use");
    for (source, always) in [(&two_handles, false), (&both, true)] {
        let (module, _) = translate_texture_fixture(source, "texture_handle_two_paths");
        let asm = module.disassemble();
        for (i, texture) in [(0, 1), (1, 0)] {
            let stores = support::run(&asm, &|input| {
                assert_eq!(input, "BuiltIn GlobalInvocationId");
                List(vec![Int(i), Int(0), Int(0)])
            }, &|set, binding, path| match (set, binding) {
                (0, 640) => Int(1000 + path[1] - 64),
                (2, 0) => Named(format!("texture {}", path[0] - 1000)),
                other => panic!("unexpected descriptor {other:?}"),
            });
            if always || i != 0 {
                let [(0, _, value)] = &stores[..] else { panic!("{stores:?}\n{asm}") };
                assert_eq!(value, &Named(format!("texture {texture} width + texture 1 width")), "{asm}");
            } else {
                assert!(stores.is_empty(), "{asm}");
            }
        }
    }
}

#[test]
fn selected_texture_from_local_array_translates_with_real_size_queries() {
    let ll = include_str!("../../tests/fixtures/selected_texture/case.ll");
    let tmp = std::env::temp_dir().join(format!(
        "m2v_selected_texture_case_{}",
        std::process::id()
    ));
    let _ = std::fs::create_dir_all(&tmp);
    let result = crate::translate_sanitized_native_reflected(
        ll,
        crate::passes::Stage::Kernel,
        &tmp,
        crate::passes::TransformOptions::default(),
    );
    let _ = std::fs::remove_dir_all(&tmp);
    let (spv, _reflection) = result.expect("a selected texture handle must translate");
    let module = crate::spirv_module::load_bytes(&spv).expect("load translated SPIR-V");
    let asm = module.disassemble();

    // One query of the selected handle is enough: its descriptor index must come from an OpSelect, and the
    // stored value must come from the query.
    let defs: std::collections::HashMap<spirv::Word, _> = module
        .all_inst_iter()
        .filter_map(|inst| Some((inst.result_id?, inst)))
        .collect();
    let reaches = |from: spirv::Word, op: Op| {
        let mut seen = std::collections::HashSet::new();
        let mut work = vec![from];
        while let Some(id) = work.pop() {
            let Some(inst) = defs.get(&id).filter(|_| seen.insert(id)) else { continue };
            if inst.class.opcode == op {
                return true;
            }
            work.extend(inst.operands.iter().filter_map(|operand| match operand {
                Operand::IdRef(id) => Some(*id),
                _ => None,
            }));
        }
        false
    };
    let queries: Vec<_> = module
        .all_inst_iter()
        .filter(|inst| inst.class.opcode == Op::ImageQuerySizeLod)
        .filter_map(|inst| inst.result_id)
        .collect();
    assert!(!queries.is_empty() && queries.iter().all(|&q| reaches(q, Op::Select)), "{asm}");
    let last_store = module
        .all_inst_iter()
        .filter(|inst| inst.class.opcode == Op::Store)
        .last()
        .expect("the width is stored");
    let Operand::IdRef(width) = last_store.operands[1] else { panic!("{last_store:?}") };
    assert!(reaches(width, Op::ImageQuerySizeLod), "{asm}");
}

#[test]
fn recover_inlined_local_pointer_fields_reemits_non_dominating_unwritten_global_load() {
    let float = 1;
    let image = 2;
    let ptr_uc_image = 3;
    let ptr_fn_struct = 4;
    let ptr_fn_ulong = 5;
    let ulong = 6;
    let uint = 7;
    let bool_ty = 8;
    let struct_ty = 9;
    let c0 = 10;
    let zero_marker = 11;
    let global_tex = 12;
    let cond = 13;
    let ptr_priv_u8 = 14;
    let u8_ty = 15;
    let placeholder_var = 16;

    let mut module = Module::new();
    module.header = Some(ModuleHeader::new(200));
    module.types_global_values = vec![
        Instruction::new(
            Op::TypeFloat,
            None,
            Some(float),
            vec![Operand::LiteralBit32(32)],
        ),
        Instruction::new(
            Op::TypeImage,
            None,
            Some(image),
            vec![
                Operand::IdRef(float),
                Operand::Dim(spirv::Dim::Dim2D),
                Operand::LiteralBit32(0),
                Operand::LiteralBit32(0),
                Operand::LiteralBit32(0),
                Operand::LiteralBit32(1),
                Operand::ImageFormat(spirv::ImageFormat::Unknown),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_uc_image),
            vec![
                Operand::StorageClass(StorageClass::UniformConstant),
                Operand::IdRef(image),
            ],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(ulong),
            vec![Operand::LiteralBit32(64), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypeStruct,
            None,
            Some(struct_ty),
            vec![Operand::IdRef(ulong)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_fn_struct),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(struct_ty),
            ],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_fn_ulong),
            vec![
                Operand::StorageClass(StorageClass::Function),
                Operand::IdRef(ulong),
            ],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(uint),
            vec![Operand::LiteralBit32(32), Operand::LiteralBit32(0)],
        ),
        Instruction::new(Op::TypeBool, None, Some(bool_ty), vec![]),
        Instruction::new(
            Op::Constant,
            Some(uint),
            Some(c0),
            vec![Operand::LiteralBit32(0)],
        ),
        Instruction::new(Op::ConstantNull, Some(ulong), Some(zero_marker), vec![]),
        Instruction::new(
            Op::Variable,
            Some(ptr_uc_image),
            Some(global_tex),
            vec![Operand::StorageClass(StorageClass::UniformConstant)],
        ),
        Instruction::new(
            Op::TypeInt,
            None,
            Some(u8_ty),
            vec![Operand::LiteralBit32(8), Operand::LiteralBit32(0)],
        ),
        Instruction::new(
            Op::TypePointer,
            None,
            Some(ptr_priv_u8),
            vec![
                Operand::StorageClass(StorageClass::Private),
                Operand::IdRef(u8_ty),
            ],
        ),
        Instruction::new(
            Op::Variable,
            Some(ptr_priv_u8),
            Some(placeholder_var),
            vec![Operand::StorageClass(StorageClass::Private)],
        ),
    ];

    let local_ctx = 50;
    let slot = 51;
    let loaded_img_in_init = 52;
    let placeholder_load = 53;
    let consumer = 54;
    module.functions.push(Function {
        def: Some(Instruction::new(
            Op::Function,
            Some(float),
            Some(40),
            vec![
                Operand::FunctionControl(FunctionControl::NONE),
                Operand::IdRef(41),
            ],
        )),
        parameters: vec![Instruction::new(
            Op::FunctionParameter,
            Some(bool_ty),
            Some(cond),
            vec![],
        )],
        blocks: vec![
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(60), vec![])),
                instructions: vec![
                    Instruction::new(
                        Op::Variable,
                        Some(ptr_fn_struct),
                        Some(local_ctx),
                        vec![Operand::StorageClass(StorageClass::Function)],
                    ),
                    Instruction::new(
                        Op::AccessChain,
                        Some(ptr_fn_ulong),
                        Some(slot),
                        vec![Operand::IdRef(local_ctx), Operand::IdRef(c0)],
                    ),
                    Instruction::new(
                        Op::BranchConditional,
                        None,
                        None,
                        vec![
                            Operand::IdRef(cond),
                            Operand::IdRef(61),
                            Operand::IdRef(62),
                        ],
                    ),
                ],
            },
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(61), vec![])),
                instructions: vec![
                    Instruction::new(
                        Op::Load,
                        Some(image),
                        Some(loaded_img_in_init),
                        vec![Operand::IdRef(global_tex)],
                    ),
                    Instruction::new(
                        Op::Store,
                        None,
                        None,
                        vec![Operand::IdRef(slot), Operand::IdRef(zero_marker)],
                    ),
                    Instruction::new(Op::Branch, None, None, vec![Operand::IdRef(63)]),
                ],
            },
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(62), vec![])),
                instructions: vec![Instruction::new(
                    Op::Branch,
                    None,
                    None,
                    vec![Operand::IdRef(63)],
                )],
            },
            Block {
                label: Some(Instruction::new(Op::Label, None, Some(63), vec![])),
                instructions: vec![
                    Instruction::new(
                        Op::CopyObject,
                        Some(ptr_priv_u8),
                        Some(placeholder_load),
                        vec![Operand::IdRef(placeholder_var)],
                    ),
                    Instruction::new(
                        Op::CopyObject,
                        Some(image),
                        Some(consumer),
                        vec![Operand::IdRef(placeholder_load)],
                    ),
                    Instruction::new(Op::Return, None, None, vec![]),
                ],
            },
        ],
        end: Some(Instruction::new(Op::FunctionEnd, None, None, vec![])),
    });

    let mut ctx = crate::passes::Ctx::new(module);
    ctx.image_dims
        .insert(loaded_img_in_init, (spirv::Dim::Dim2D, false));
    ctx.emit_sidecar.local_pointer_field_stores.push(
        crate::emit_sidecar::LocalPointerFieldStore {
            id: zero_marker,
            source: loaded_img_in_init,
            root: local_ctx,
            indices: vec![0],
        },
    );
    ctx.emit_sidecar.local_pointer_field_loads.push(
        crate::emit_sidecar::LocalPointerFieldLoad {
            id: placeholder_load,
            root: local_ctx,
            indices: vec![0],
        },
    );

    run_idempotent(&mut ctx, |c| recover_inlined_local_pointer_fields(c, 0));

    let join = &ctx.module.functions[0].blocks[3].instructions;
    let consumer_inst = join
        .iter()
        .find(|inst| inst.result_id == Some(consumer))
        .expect("consumer instruction");
    let [Operand::IdRef(reloaded)] = consumer_inst.operands.as_slice() else {
        panic!("expected consumer to reference a re-emitted global load");
    };
    assert_ne!(
        *reloaded, loaded_img_in_init,
        "must not reference the non-dominating load from the init branch"
    );
    assert_ne!(*reloaded, placeholder_load);
    let reloaded_pos = join
        .iter()
        .position(|inst| {
            inst.result_id == Some(*reloaded)
                && inst.class.opcode == Op::Load
                && inst.result_type == Some(image)
                && inst.operands == vec![Operand::IdRef(global_tex)]
        })
        .expect("re-emitted OpLoad of global_tex in join block");
    let consumer_pos = join
        .iter()
        .position(|inst| inst.result_id == Some(consumer))
        .expect("consumer position");
    assert!(
        reloaded_pos < consumer_pos,
        "re-emitted load must precede its consumer"
    );
    assert_eq!(
        ctx.image_dims.get(reloaded),
        Some(&(spirv::Dim::Dim2D, false)),
        "re-emitted image load keeps image_dims metadata"
    );
}

#[test]
fn switched_off_texture_array_elements_are_null_with_width_zero() {
    let translate = |ll: &str, name: &str| {
        let tmp = std::env::temp_dir().join(format!("m2v_{name}_{}", std::process::id()));
        let _ = std::fs::create_dir_all(&tmp);
        let result = crate::translate_sanitized_native_reflected(
            ll,
            crate::passes::Stage::Kernel,
            &tmp,
            crate::passes::TransformOptions::default(),
        );
        let _ = std::fs::remove_dir_all(&tmp);
        let (spv, _reflection) = result.unwrap_or_else(|error| panic!("{name}: {error}"));
        crate::spirv_module::load_bytes(&spv).expect("load translated SPIR-V")
    };

    let module = translate(
        include_str!("../../tests/fixtures/absent_texture_array_queries.ll"),
        "absent_texture_array",
    );
    let asm = module.disassemble();
    let instructions: Vec<&Instruction> = module
        .types_global_values
        .iter()
        .chain(module.functions.iter().flat_map(|f| &f.blocks).flat_map(|b| &b.instructions))
        .collect();
    let constant_of = |mut id: spirv::Word| loop {
        let def = instructions
            .iter()
            .find(|inst| inst.result_id == Some(id))
            .unwrap_or_else(|| panic!("id {id} has no definition:\n{asm}"));
        match (def.class.opcode, def.operands.first()) {
            (Op::CopyObject, Some(Operand::IdRef(source))) => id = *source,
            (Op::Constant, Some(Operand::LiteralBit32(value))) => break *value,
            _ => panic!("stored value is not a constant: {def:?}\n{asm}"),
        }
    };
    let stored: Vec<u32> = instructions
        .iter()
        .filter(|inst| inst.class.opcode == Op::Store)
        .filter_map(|inst| match inst.operands.get(1) {
            Some(Operand::IdRef(value)) => Some(constant_of(*value)),
            _ => None,
        })
        .collect();
    // width, is_null of the first element, then of an indexed element
    assert_eq!(stored, [0, 1, 0, 1], "{asm}");

    // A texture lost on the way through a local field is still not answered with 0.
    let module = translate(
        include_str!("../../tests/fixtures/local_pointer_fields/texture_handle_one_path.ll"),
        "lost_local_texture",
    );
    let queries = module
        .functions
        .iter()
        .flat_map(|f| &f.blocks)
        .flat_map(|b| &b.instructions)
        .filter(|inst| inst.class.opcode == Op::ImageQuerySizeLod)
        .count();
    assert_eq!(queries, 2, "{}", module.disassemble());
}

fn translate_texture_fixture(ll: &str, name: &str) -> (crate::spirv_module::Module, crate::reflect::ShaderReflection) {
    translate_texture_stage(ll, name, crate::passes::Stage::Kernel)
}

fn translate_texture_stage(ll: &str, name: &str, stage: crate::passes::Stage) -> (Module, crate::reflect::ShaderReflection) {
    let tmp = std::env::temp_dir().join(format!("m2v_{name}_{}", std::process::id()));
    let _ = std::fs::create_dir_all(&tmp);
    let result = crate::translate_sanitized_native_reflected(
        ll,
        stage,
        &tmp,
        crate::passes::TransformOptions::default(),
    );
    let _ = std::fs::remove_dir_all(&tmp);
    let (spv, reflection) = result.unwrap_or_else(|error| panic!("{name}: {error}"));
    let module = crate::spirv_module::load_bytes(&spv).expect("load translated SPIR-V");
    (module, reflection)
}

#[test]
fn null_query_of_a_merged_texture_follows_each_choice() {
    let (module, _) = translate_texture_fixture(
        include_str!("../../tests/fixtures/merged_texture_null/case.ll"),
        "merged_texture_null",
    );
    let asm = module.disassemble();
    let instructions: Vec<&Instruction> = module
        .types_global_values
        .iter()
        .chain(module.functions.iter().flat_map(|f| &f.blocks).flat_map(|b| &b.instructions))
        .collect();
    let definition = |mut id: spirv::Word| loop {
        let def = *instructions
            .iter()
            .find(|inst| inst.result_id == Some(id))
            .unwrap_or_else(|| panic!("id {id} has no definition:\n{asm}"));
        match (def.class.opcode, def.operands.first()) {
            (Op::CopyObject, Some(Operand::IdRef(source))) => id = *source,
            _ => break def,
        }
    };
    let id = |operand: &Operand| match operand {
        Operand::IdRef(id) => *id,
        other => panic!("not an id: {other:?}\n{asm}"),
    };
    let stored: Vec<&Instruction> = instructions
        .iter()
        .filter(|inst| inst.class.opcode == Op::Store)
        .map(|inst| definition(id(&inst.operands[1])))
        .collect();
    assert_eq!(stored.len(), 2, "{asm}");
    // the null constant: its zext folds to 1
    assert_eq!(stored[1].class.opcode, Op::Constant, "{asm}");
    assert_eq!(stored[1].operands[0], Operand::LiteralBit32(1), "{asm}");
    // the other is `select answer, 1, 0`
    let answer = definition(id(&stored[0].operands[0]));
    // select second, (phi of the presence bits of a and b), true
    assert_eq!(answer.class.opcode, Op::Select, "{asm}");
    assert_eq!(definition(id(&answer.operands[2])).class.opcode, Op::ConstantTrue, "{asm}");
    let phi = definition(id(&answer.operands[1]));
    assert_eq!(phi.class.opcode, Op::Phi, "{asm}");
    let arms: Vec<&Instruction> = phi.operands.iter().step_by(2).map(|o| definition(id(o))).collect();
    assert!(arms.iter().all(|arm| arm.class.opcode == Op::IEqual), "{asm}");
    assert_ne!(arms[0].result_id, arms[1].result_id, "{asm}");
}

const LOAD_TEXTURE: &str = "  %tex = load ptr addrspace(1), ptr addrspace(2) %args, align 8";

fn argument_texture_air(texture: &str, body: &str, declarations: &str) -> String {
    let count = if texture.starts_with("array<") { 2 } else { 1 };
    let bytes = 8 * count;
    format!(r#"
define void @k(ptr addrspace(2) %args, ptr addrspace(1) %out) {{
entry:
{LOAD_TEXTURE}
{body}
  ret void
}}
{declarations}
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3, !6}}
!3 = !{{i32 0, !"air.indirect_buffer", !"air.buffer_size", i32 {bytes}, !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !4, !"air.arg_type_name", !"Args", !"air.arg_name", !"args"}}
!4 = !{{i32 0, i32 {bytes}, i32 0, !"{texture}", !"t", !"air.indirect_argument", !5}}
!5 = !{{i32 0, !"air.texture", !"air.location_index", i32 0, i32 {count}, !"air.read", !"air.arg_type_name", !"{texture}", !"air.arg_name", !"t"}}
!6 = !{{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"uint4", !"air.arg_name", !"out"}}
"#)
}

fn check_argument_fetch(module: &Module, arrayed: bool, ms: bool) -> &Instruction {
    let fetch = module.all_inst_iter().find(|i| i.class.opcode == Op::ImageFetch)
        .unwrap_or_else(|| panic!("missing fetch\n{}", module.disassemble()));
    let image = pointer_def(module, &fetch.operands[0]);
    assert_eq!(image.class.opcode, Op::Load);
    let ty = pointer_def(module, &Operand::IdRef(image.result_type.unwrap()));
    assert_eq!(ty.class.opcode, Op::TypeImage);
    assert_eq!(ty.operands[1], Operand::Dim(spirv::Dim::Dim2D));
    assert_eq!(ty.operands[3], Operand::LiteralBit32(arrayed as u32));
    assert_eq!(ty.operands[4], Operand::LiteralBit32(ms as u32));
    assert_eq!(ty.operands[5], Operand::LiteralBit32(1));
    let operand = if ms { spirv::ImageOperands::SAMPLE } else { spirv::ImageOperands::LOD };
    assert_eq!(fetch.operands[2], Operand::ImageOperands(operand));
    if ms {
        assert_eq!(pointer_literal(module, &fetch.operands[3]), 3);
    }
    ty
}

#[test]
fn argument_buffer_depth_read_without_sampling() {
    use crate::passes::Stage;
    for (shape, extra, types) in [
        ("2d", "<2 x i32> zeroinitializer, i32 0", "<2 x i32>, i32"),
        ("2d_array", "i32 1, <2 x i32> zeroinitializer, i32 0", "i32, <2 x i32>, i32"),
        ("cube", "i32 2, i32 0", "i32, i32"),
        ("cube_array", "i32 2, i32 1, i32 0", "i32, i32, i32"),
        ("2d_ms", "i32 3", "i32"),
        ("2d_ms_array", "i32 1, i32 3", "i32, i32"),
    ] {
        let ll = argument_texture_air(
            &format!("depth{shape}<float, read>"),
            &format!(r#"  %s = call ptr addrspace(2) @air.get_read_sampler()
  %r = call {{ float, i8 }} @air.read_depth_{shape}.f32(ptr addrspace(1) %tex, ptr addrspace(2) %s, i32 1, <2 x i32> zeroinitializer, {extra}, i32 1)
  %d = extractvalue {{ float, i8 }} %r, 0
  store float %d, ptr addrspace(1) %out, align 4"#),
            &format!(r#"declare ptr addrspace(2) @air.get_read_sampler()
declare {{ float, i8 }} @air.read_depth_{shape}.f32(ptr addrspace(1), ptr addrspace(2), i32, <2 x i32>, {types}, i32)"#),
        );
        for (stage, key) in [(Stage::Kernel, "kernel"), (Stage::Vertex, "vertex"), (Stage::Fragment, "fragment")] {
            let (module, reflection) = translate_texture_stage(
                &ll.replace("!air.kernel", &format!("!air.{key}")), &format!("depth_{shape}_{key}"), stage,
            );
            let binding = reflection.binding_at(crate::reflect::ResourceKind::EmbeddedArgBufferTexture, 0).unwrap();
            let arrayed = shape.ends_with("_array");
            let ms = shape.contains("_ms");
            assert_eq!(binding.texture_shape.unwrap().multisampled, ms);
            if shape.starts_with("cube") {
                assert!(module.all_inst_iter().any(|i| i.class.opcode == Op::ImageSampleExplicitLod));
                assert!(module.all_inst_iter().any(|i| i.class.opcode == Op::TypeImage
                    && i.operands[1] == Operand::Dim(spirv::Dim::DimCube)
                    && i.operands[3] == Operand::LiteralBit32(arrayed as u32)));
            } else {
                check_argument_fetch(&module, arrayed, ms);
            }
        }
    }
}

#[test]
fn argument_buffer_ms_read_uses_sample() {
    for (scalar, element, suffix) in [("float", "float", "v4f32"), ("uint", "i32", "u.v4i32"), ("int", "i32", "s.v4i32")] {
        for (shape, layer, layer_ty) in [("2d_ms", "", ""), ("2d_ms_array", "i32 1, ", "i32, ")] {
            let ll = argument_texture_air(
                &format!("texture{shape}<{scalar}, read>"),
                &format!(r#"  %s = call ptr addrspace(2) @air.get_read_sampler()
  %r = call {{ <4 x {element}>, i8 }} @air.read_texture_{shape}.{suffix}(ptr addrspace(1) %tex, ptr addrspace(2) %s, <2 x i32> zeroinitializer, {layer}i32 3, i32 1)
  %v = extractvalue {{ <4 x {element}>, i8 }} %r, 0
  store <4 x {element}> %v, ptr addrspace(1) %out, align 16"#),
                &format!(r#"declare ptr addrspace(2) @air.get_read_sampler()
declare {{ <4 x {element}>, i8 }} @air.read_texture_{shape}.{suffix}(ptr addrspace(1), ptr addrspace(2), <2 x i32>, {layer_ty}i32, i32)"#),
            );
            let (module, reflection) = translate_texture_fixture(&ll, &format!("ms_{scalar}_{shape}"));
            let ty = check_argument_fetch(&module, !layer.is_empty(), true);
            let component = pointer_def(&module, &ty.operands[0]);
            if scalar == "float" {
                assert_eq!(component.class.opcode, Op::TypeFloat);
            } else {
                assert_eq!(component.class.opcode, Op::TypeInt);
                assert_eq!(component.operands[1], Operand::LiteralBit32((scalar == "int") as u32));
            }
            let binding = reflection.binding_at(crate::reflect::ResourceKind::EmbeddedArgBufferTexture, 0).unwrap();
            assert!(binding.texture_shape.unwrap().multisampled);
        }
    }
}

#[test]
fn argument_buffer_ms_queries_without_reads() {
    for family in ["texture", "depth"] {
        let name = format!("{family}_2d_ms_array");
        let ll = argument_texture_air(
            &format!("array<{family}2d_ms_array<float, read>, 2>"),
            &format!(r#"  %w = call i32 @air.get_width_{name}(ptr addrspace(1) %tex)
  %h = call i32 @air.get_height_{name}(ptr addrspace(1) %tex)
  %n = call i32 @air.get_num_samples_{name}(ptr addrspace(1) %tex)
  %s = add i32 %w, %h
  %v = add i32 %s, %n
  store i32 %v, ptr addrspace(1) %out, align 4"#),
            &format!(r#"declare i32 @air.get_width_{name}(ptr addrspace(1))
declare i32 @air.get_height_{name}(ptr addrspace(1))
declare i32 @air.get_num_samples_{name}(ptr addrspace(1))"#),
        );
        for record in ["0", "1", "%index"] {
            let source = ll.replace(LOAD_TEXTURE, &format!(r#"  %field = getelementptr [2 x ptr addrspace(1)], ptr addrspace(2) %args, i32 {record}, i32 1
  %tex = load ptr addrspace(1), ptr addrspace(2) %field, align 8"#));
            let source = source.replace("%out) {", "%out, i32 %index) {")
                .replace("!2 = !{!3, !6}", "!2 = !{!3, !6, !7}")
                + r#"!7 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"index"}
"#;
            let (module, reflection) = translate_texture_fixture(&source, &format!("queries_{name}_{record}"));
            let shape = reflection.binding_at(crate::reflect::ResourceKind::EmbeddedArgBufferTexture, 0)
                .unwrap().texture_shape.unwrap();
            assert_eq!(shape.array_length, Some(2));
            assert!(shape.multisampled && shape.arrayed);
            let count = |op| module.all_inst_iter().filter(|i| i.class.opcode == op).count();
            assert_eq!(count(Op::ImageQuerySizeLod), 0);
            assert_eq!(count(Op::ImageQuerySize), 2);
            assert_eq!(count(Op::ImageQuerySamples), 1);
        }
    }
}

#[test]
fn argument_buffer_ms_query_before_typed_heap_read() {
    let ll = argument_texture_air(
        "texture2d_ms_array<int, read>",
        r#"  %w = call i32 @air.get_width_texture_2d_ms_array(ptr addrspace(1) %tex)
  %layer = and i32 %w, 1
  %r = call { <4 x i32>, i8 } @air.read_texture_2d_ms_array.s.v4i32(ptr addrspace(1) %tex, <2 x i32> zeroinitializer, i32 %layer, i32 3, i32 1)
  %v = extractvalue { <4 x i32>, i8 } %r, 0
  store <4 x i32> %v, ptr addrspace(1) %out, align 16"#,
        r#"declare i32 @air.get_width_texture_2d_ms_array(ptr addrspace(1))
declare { <4 x i32>, i8 } @air.read_texture_2d_ms_array.s.v4i32(ptr addrspace(1), <2 x i32>, i32, i32, i32)"#,
    ).replace(LOAD_TEXTURE, r#"  %word = load i64, ptr addrspace(2) %args, align 8
  %tex = inttoptr i64 %word to ptr addrspace(1)"#);
    let (module, _) = translate_texture_fixture(&ll, "ms_heap_query_first");
    let ty = check_argument_fetch(&module, true, true);
    let component = pointer_def(&module, &ty.operands[0]);
    assert_eq!(component.class.opcode, Op::TypeInt);
    assert_eq!(component.operands[1], Operand::LiteralBit32(1));
    assert!(module.all_inst_iter().any(|i| i.class.opcode == Op::ImageQuerySize));
}

#[test]
fn argument_buffer_textures_only_asked_for_their_size_are_bound() {
    let ll = include_str!("../../tests/fixtures/argument_texture_queries/case.ll");
    let (module, reflection) = translate_texture_fixture(ll, "argument_texture_queries");
    let asm = module.disassemble();
    let body: Vec<&Instruction> = module
        .functions
        .iter()
        .flat_map(|f| &f.blocks)
        .flat_map(|b| &b.instructions)
        .collect();
    let count = |op: Op| body.iter().filter(|inst| inst.class.opcode == op).count();
    assert_eq!(count(Op::ImageQuerySizeLod), 2, "{asm}");
    // the heap slot of the chosen texture, then the zext of its null query (slot 0)
    assert_eq!(count(Op::Select), 2, "{asm}");

    let with_read = ll.replace(
        "  ret void\n}",
        "  %v = call { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1) %h0, <2 x i32> zeroinitializer, i32 0, i32 0)\n  %e = extractvalue { <4 x float>, i8 } %v, 0\n  %f = extractelement <4 x float> %e, i32 0\n  %g3 = getelementptr inbounds float, ptr addrspace(1) %r, i64 3\n  store float %f, ptr addrspace(1) %g3, align 4\n  ret void\n}",
    ) + "\ndeclare { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1), <2 x i32>, i32, i32)\n";
    let (_, read_reflection) = translate_texture_fixture(&with_read, "argument_texture_read");
    // the buffers differ (the read variant stores one more word); the textures must not
    let textures = |reflection: &crate::reflect::ShaderReflection| {
        reflection
            .bindings
            .iter()
            .filter(|binding| binding.texture_shape.is_some())
            .cloned()
            .collect::<Vec<_>>()
    };
    assert_eq!(textures(&reflection).len(), 2);
    assert_eq!(textures(&reflection), textures(&read_reflection));
}

#[test]
fn argument_buffer_textures_merged_by_a_phi_follow_the_branch_taken() {
    let (module, _) = translate_texture_fixture(
        include_str!("../../tests/fixtures/argument_texture_phi/case.ll"),
        "argument_texture_phi",
    );
    let asm = module.disassemble();
    let blocks: Vec<_> = module.functions.iter().flat_map(|f| &f.blocks).collect();
    let body: Vec<&Instruction> = blocks.iter().flat_map(|b| &b.instructions).collect();
    let uint = module
        .types_global_values
        .iter()
        .find(|inst| {
            inst.class.opcode == Op::TypeInt && inst.operands.first() == Some(&Operand::LiteralBit32(32))
        })
        .and_then(|inst| inst.result_id);
    let phis: Vec<&&Instruction> = body
        .iter()
        .filter(|inst| inst.class.opcode == Op::Phi && inst.result_type == uint)
        .collect();
    assert_eq!(phis.len(), 1, "{asm}");
    assert_eq!(phis[0].operands.len(), 4, "{asm}");
    // each slot word is defined in the predecessor block the phi names for it
    for pair in phis[0].operands.chunks_exact(2) {
        let [Operand::IdRef(slot), Operand::IdRef(predecessor)] = pair else {
            panic!("malformed phi: {asm}");
        };
        let block = blocks
            .iter()
            .find(|b| b.label.as_ref().and_then(|l| l.result_id) == Some(*predecessor))
            .unwrap_or_else(|| panic!("no predecessor {predecessor}: {asm}"));
        assert!(block.instructions.iter().any(|i| i.result_id == Some(*slot)), "{asm}");
    }
    assert!(body.iter().any(|i| i.class.opcode == Op::ImageQuerySizeLod), "{asm}");
}

fn pointer_fixture(ll: &str) -> Module {
    crate::spirv_module::load_bytes(crate::native::emit_vulkan_spirv(ll).unwrap()).unwrap()
}

fn pointer_def<'a>(m: &'a Module, operand: &Operand) -> &'a Instruction {
    let Operand::IdRef(mut id) = *operand else { panic!("expected ID, got {operand:?}") };
    loop {
        let inst = m.all_inst_iter().find(|i| i.result_id == Some(id)).unwrap();
        match (inst.class.opcode, inst.operands.first()) {
            (Op::CopyObject, Some(Operand::IdRef(source))) => id = *source,
            _ => return inst,
        }
    }
}

fn pointer_literal(m: &Module, operand: &Operand) -> u64 {
    let inst = pointer_def(m, operand);
    assert_eq!(inst.class.opcode, Op::Constant);
    match inst.operands[0] {
        Operand::LiteralBit32(v) => u64::from(v),
        Operand::LiteralBit64(v) => v,
        _ => panic!("expected integer constant"),
    }
}

#[test]
fn nested_selected_words_keep_roots_and_indices() {
    let ll = include_str!("../../tests/fixtures/t1217.ll");
    for ty in ["float", "<2 x i16>", "<4 x i8>"] {
        let m = pointer_fixture(&ll.replace("float", ty));
        let def = |op| pointer_def(&m, op);
        let store = m.all_inst_iter().find(|i| i.class.opcode == Op::Store).unwrap();
        let outer = def(&def(&store.operands[1]).operands[0]);
        let middle = def(&outer.operands[0]);
        let inner = def(&middle.operands[0]);
        for phi in [outer, middle, inner] {
            assert_eq!(phi.class.opcode, Op::Phi);
        }
        // The three choices are ((a[z], b[2]), a[0]), b[2].
        for (arm, param, word) in [
            (&inner.operands[0], 0usize, None), (&inner.operands[2], 1, Some(2)),
            (&middle.operands[2], 0, Some(0)), (&outer.operands[2], 1, Some(2)),
        ] {
            let cast = def(arm);
            assert_eq!(cast.class.opcode, Op::Bitcast);
            let load = def(&cast.operands[0]);
            assert_eq!(load.class.opcode, Op::Load);
            let ptr = def(&load.operands[0]);
            assert_eq!(def(&ptr.operands[0]).result_id, m.functions[0].parameters[param].result_id);
            let index = ptr.operands.last().unwrap();
            if let Some(word) = word {
                assert_eq!(pointer_literal(&m, index), word);
            } else {
                let add = def(index);
                assert_eq!(add.class.opcode, Op::IAdd);
                assert_eq!(pointer_literal(&m, &add.operands[0]), 0);
                assert_eq!(def(&add.operands[1]).class.opcode, Op::UConvert);
            }
        }
    }
}

#[test]
fn selected_overwrite_returns_old_word() {
    let m = pointer_fixture(include_str!("../../tests/fixtures/t1402.ll"));
    let def = |op| pointer_def(&m, op);
    let stores: Vec<_> = m.all_inst_iter().filter(|i| i.class.opcode == Op::Store).collect();
    let old = def(&def(&stores.last().unwrap().operands[1]).operands[0]);
    assert_eq!(old.class.opcode, Op::Phi);
    for (arm, index) in old.operands.chunks_exact(2).zip([2, 6]) {
        let read = def(&def(&arm[0]).operands[0]);
        assert_eq!(read.class.opcode, Op::Load);
        let ptr = def(&read.operands[0]);
        assert_eq!(pointer_literal(&m, ptr.operands.last().unwrap()), index);
        assert!(stores.iter().any(|s| {
            let dst = def(&s.operands[0]);
            dst.operands == ptr.operands && def(&s.operands[1]).class.opcode == Op::Bitcast
        }));
    }
}

#[test]
fn selected_raw_access_rejects_pointer_reconstruction() {
    let ll = include_str!("../../tests/fixtures/t1217.ll").replace(
        "  ret void", "  %address = load ptr addrspace(1), ptr addrspace(1) %p2, align 8\n  ret void",
    );
    let error = crate::native::emit_vulkan_spirv(&ll).unwrap_err();
    assert!(error.contains("cannot reconstruct a pointer"), "{error}");
}

#[test]
fn selected_replay_rejects_missing_buffer_arm() {
    let ll = include_str!("../../tests/fixtures/t1217.ll")
        .replace("define void @k", "@private = internal addrspace(1) global i32 7, align 4\ndefine void @k")
        .replace("  ret void", "  %s = select i1 %cond, ptr addrspace(1) @private, ptr addrspace(1) %p2\n  %r = load float, ptr addrspace(1) %s, align 4\n  ret void");
    assert!(crate::native::emit_vulkan_spirv(&ll).is_err());
}

#[test]
fn selected_odd_width_load_assembles_only_requested_bytes() {
    let ll = include_str!("../../tests/fixtures/t1218.ll");
    for bytes in [3u32, 5, 7] {
        let shader = if bytes == 3 {
            ll.to_owned()
        } else {
            ll.replace("zext i24", "trunc i24").replace("i24", &format!("i{}", bytes * 8))
        };
        let m = pointer_fixture(&shader);
        let outer = m.all_inst_iter().filter(|i| i.class.opcode == Op::Phi).last().unwrap();
        // The false arm is b + 8. Walk the little-endian OR chain from high byte to low.
        let mut value = pointer_def(&m, &outer.operands[2]);
        for lane in (0..bytes).rev() {
            let term = if lane == 0 {
                value
            } else {
                assert_eq!(value.class.opcode, Op::BitwiseOr);
                let shift = pointer_def(&m, &value.operands[1]);
                assert_eq!(shift.class.opcode, Op::ShiftLeftLogical);
                assert_eq!(pointer_literal(&m, &shift.operands[1]), u64::from(8 * lane));
                value = pointer_def(&m, &value.operands[0]);
                pointer_def(&m, &shift.operands[0])
            };
            assert_eq!(term.class.opcode, Op::UConvert);
            let byte = pointer_def(&m, &term.operands[0]);
            let (load, index) = if byte.class.opcode == Op::CompositeExtract {
                assert_eq!(byte.operands[1], Operand::LiteralBit32(lane % 4));
                let cast = pointer_def(&m, &byte.operands[0]);
                (pointer_def(&m, &cast.operands[0]), 2 + lane / 4)
            } else {
                (byte, 8 + lane)
            };
            assert_eq!(load.class.opcode, Op::Load);
            let ptr = pointer_def(&m, &load.operands[0]);
            assert_eq!(pointer_literal(&m, ptr.operands.last().unwrap()), u64::from(index));
            assert_eq!(pointer_def(&m, &ptr.operands[0]).result_id, m.functions[0].parameters[1].result_id);
        }
    }
}

#[test]
fn selected_gep_scales_each_arm_without_moving_base() {
    // The guarded reads may be merged by phis or by slots, so only the byte step of each arm is checked:
    // %p + 6 is word 1, high half, of the dynamic arm and word 5 of the fixed one.
    let m = pointer_fixture(include_str!("../../tests/fixtures/t1230.ll"));
    let words: Vec<_> = m.all_inst_iter()
        .filter(|i| matches!(i.class.opcode, Op::AccessChain | Op::InBoundsAccessChain))
        .map(|i| pointer_def(&m, i.operands.last().unwrap()))
        .collect();
    let literal = |i: &&Instruction, n| i.class.opcode == Op::Constant && i.operands[0] == Operand::LiteralBit32(n);
    assert!([4, 5].iter().all(|n| words.iter().any(|w| literal(w, *n))), "{}", m.disassemble());
    assert!(words.iter().any(|w| w.class.opcode == Op::IAdd
        && w.operands.iter().any(|o| literal(&pointer_def(&m, o), 1))), "{}", m.disassemble());
}

#[test]
fn selected_nonbyte_width_and_conflicting_gep_stay_refused() {
    let bits = include_str!("../../tests/fixtures/t1218.ll").replace("i24", "i12");
    assert!(crate::native::emit_vulkan_spirv(&bits).is_err());
    let conflict = include_str!("../../tests/fixtures/t1230.ll")
        .replace("load i16", "load float").replace("zext i16", "bitcast float");
    let error = crate::native::emit_vulkan_spirv(&conflict).unwrap_err();
    assert!(error.contains("cannot apply Int(16) indices"), "{error}");
}

#[test]
fn selected_pointer_order_compares_bytes_to_base() {
    let ll = include_str!("../../tests/fixtures/t1233.ll");
    let nested = ll.replace("  %c6 = icmp sgt ptr addrspace(1) %lo, %a",
        "  %pick = select i1 %c2, ptr addrspace(1) %a, ptr addrspace(1) %lo\n  %c6 = icmp ugt ptr addrspace(1) %pick, %a");
    for (shader, extra_choice) in [(ll, false), (nested.as_str(), true)] {
        let m = pointer_fixture(shader);
        let def = |op| pointer_def(&m, op);
        let cmp = m.all_inst_iter().find(|i| i.class.opcode == Op::SGreaterThan).unwrap();
        assert_eq!(pointer_literal(&m, &cmp.operands[1]), 0);
        let mut choice = def(&cmp.operands[0]);
        if extra_choice {
            assert_eq!(choice.class.opcode, Op::Select);
            assert_eq!(pointer_literal(&m, &choice.operands[1]), 0);
            choice = def(&choice.operands[2]);
        }
        assert_eq!(choice.class.opcode, Op::Select);
    }
}

#[test]
fn reloaded_pointer_compares_at_the_stored_displacement() {
    let ll = include_str!("../../tests/fixtures/t2213.ll");
    for (rhs, expected) in [("%a2", 8), ("%a5", 20)] {
        let m = pointer_fixture(&ll.replace("%p0, %a2", &format!("%p0, {rhs}")));
        let cmp = m.all_inst_iter().filter(|i| i.class.opcode == Op::IEqual).last().unwrap();
        for (operand, bytes) in cmp.operands.iter().zip([8, expected]) {
            let offset = pointer_def(&m, operand);
            assert_eq!(offset.class.opcode, Op::IAdd);
            assert_eq!(pointer_literal(&m, &offset.operands[0]), 0);
            assert_eq!(pointer_literal(&m, &offset.operands[1]), bytes);
        }
    }
    // a place in another buffer: the offsets alone say nothing
    let m = pointer_fixture(&ll.replace("%p0, %a2", "%p0, %b2"));
    let cmp = m.all_inst_iter().filter(|i| i.class.opcode == Op::IEqual).last().unwrap();
    for (operand, bytes) in cmp.operands.iter().zip([8, 12]) {
        assert!(is_buffer_address(&m, operand), "{}", m.disassemble());
        assert_eq!(pointer_literal(&m, &pointer_def(&m, operand).operands[1]), bytes);
    }
}

/// The two words of an entry of the address table as one number, a step away or chosen.
fn is_buffer_address(m: &Module, operand: &Operand) -> bool {
    let value = pointer_def(m, operand);
    match value.class.opcode {
        Op::Select => value.operands[1..].iter().all(|arm| is_buffer_address(m, arm)),
        Op::IAdd => is_buffer_address(m, &value.operands[0]),
        opcode => opcode == Op::BitwiseOr,
    }
}

#[test]
fn pointers_chosen_between_buffers_compare_by_address_not_by_offset() {
    let ll = include_str!("../../tests/fixtures/m02.ll");
    for (pred, op) in [("eq", Op::IEqual), ("ne", Op::INotEqual), ("ult", Op::ULessThan), ("sge", Op::SGreaterThanEqual)] {
        let m = pointer_fixture(&ll.replace("icmp eq ptr", &format!("icmp {pred} ptr")));
        let cmp = m.all_inst_iter().filter(|i| i.class.opcode == op).last().unwrap();
        assert!(cmp.operands.iter().all(|operand| is_buffer_address(&m, operand)), "{pred}: {}", m.disassemble());
    }
}

fn check_argument_texture_address(ll: &str, name: &str, merge: Op, offsets: [u32; 2]) {
    let (module, reflection) = translate_texture_fixture(ll, name);
    let fields: Vec<_> = reflection.bindings.iter()
        .filter(|binding| binding.kind == crate::reflect::ResourceKind::EmbeddedArgBufferTexture)
        .map(|binding| {
            let source = binding.embedded_source.as_ref().unwrap();
            assert_eq!(source.buffer_param_index, 0);
            assert!(binding.descriptor.is_some());
            source.field_offset
        })
        .collect();
    assert_eq!(fields, offsets);

    let asm = module.disassemble();
    let def = |operand: &Operand| {
        let Operand::IdRef(id) = operand else { panic!("expected id: {asm}") };
        module.all_inst_iter().find(|i| i.result_id == Some(*id)).unwrap()
    };
    let query = module.all_inst_iter().find(|i| i.class.opcode == Op::ImageQuerySizeLod).unwrap();
    let image = def(&query.operands[0]);
    assert_eq!(image.class.opcode, Op::Load, "{asm}");
    let heap = def(&image.operands[0]);
    let slot = heap.operands.last().unwrap();
    let mask = def(slot);
    assert_eq!(mask.class.opcode, Op::BitwiseAnd, "{asm}");
    assert_eq!(def(&mask.operands[1]).operands, [Operand::LiteralBit32(crate::reflect::BINDLESS_HEAP_SLOTS - 1)]);
    assert!(module.all_inst_iter().any(|i| i.class.opcode == Op::IEqual
        && &i.operands[0] == slot && def(&i.operands[1]).operands == [Operand::LiteralBit32(0)]), "{asm}");

    // Follow the slot load back through the raw buffer's base + word index.
    let mut word = def(&mask.operands[0]);
    if word.class.opcode == Op::UConvert {
        // the handle was loaded as an i64: low word | high word << 32
        word = def(&def(&def(&word.operands[0]).operands[0]).operands[0]);
    }
    assert_eq!(word.class.opcode, Op::Load, "{asm}");
    let address = def(&word.operands[0]);
    let mut index = def(address.operands.last().unwrap());
    while matches!(index.class.opcode, Op::IAdd | Op::CopyObject) {
        index = def(index.operands.last().unwrap());
    }
    assert_eq!(index.class.opcode, merge, "{asm}");
    if merge == Op::Select {
        assert_eq!(def(&index.operands[1]).operands, [Operand::LiteralBit32(0)]);
        assert_eq!(def(&index.operands[2]).operands, [Operand::LiteralBit32(2)]);
    } else {
        assert_eq!(index.operands.len(), 4);
        assert_ne!(index.operands[0], index.operands[2]);
    }
}

#[test]
fn argument_buffer_texture_selected_by_field_address() {
    let ll = include_str!("../../tests/fixtures/argument_texture_address/absel.ll");
    check_argument_texture_address(ll, "absel", Op::Select, [0, 8]);
}

#[test]
fn argument_buffer_texture_loaded_through_a_phi_of_field_addresses() {
    let ll = include_str!("../../tests/fixtures/argument_texture_address/phi.ll");
    check_argument_texture_address(ll, "field_phi", Op::Phi, [8, 24]);
}

#[test]
fn argument_buffer_texture_addresses_are_followed_in_every_stage() {
    let loaded_as_pointer = |ll: &str| {
        let ll = ll.replace("load i64, ptr addrspace(2) %2", "load ptr addrspace(1), ptr addrspace(2) %2");
        ll.replace("  %4 = inttoptr i64 %3 to ptr addrspace(1)\n", "").replace("readonly %4", "readonly %3")
    };
    let integer = include_str!("../../tests/fixtures/argument_texture_address/absel.ll");
    for (form, ll) in [("integer", integer.to_string()), ("pointer", loaded_as_pointer(integer))] {
        for (stage, key) in [
            (crate::passes::Stage::Kernel, "!air.kernel"),
            (crate::passes::Stage::Fragment, "!air.fragment"),
            (crate::passes::Stage::Vertex, "!air.vertex"),
        ] {
            let tmp = std::env::temp_dir().join(format!("m2v_stage_{form}_{key}_{}", std::process::id()));
            let _ = std::fs::create_dir_all(&tmp);
            let result = crate::translate_sanitized_native_reflected(
                &ll.replace("!air.kernel", key),
                stage,
                &tmp,
                crate::passes::TransformOptions::default(),
            );
            let _ = std::fs::remove_dir_all(&tmp);
            let (spv, reflection) = result.unwrap_or_else(|error| panic!("{form} {key}: {error}"));
            let textures = reflection.bindings.iter().filter(|b| b.texture_shape.is_some()).count();
            assert_eq!(textures, 2, "{form} {key}");
            let module = crate::spirv_module::load_bytes(&spv).expect("load translated SPIR-V");
            // the queried image comes out of the heap, indexed by the slot word
            let asm = module.disassemble();
            let def = |operand: &Operand| {
                let Operand::IdRef(id) = operand else { panic!("expected id: {asm}") };
                module.all_inst_iter().find(|i| i.result_id == Some(*id)).unwrap()
            };
            let query = module.all_inst_iter().find(|i| i.class.opcode == Op::ImageQuerySizeLod).unwrap();
            assert_eq!(def(&def(&query.operands[0]).operands[0]).class.opcode, Op::AccessChain, "{form} {key}: {asm}");
        }
    }
}

const ROW_FILL: &str = include_str!("../../tests/fixtures/block-memory/t2601.ll");

fn memory_module(ll: &str) -> Module {
    crate::spirv_module::load_bytes(crate::native::emit_vulkan_spirv(ll).unwrap()).unwrap()
}

fn memory_defs(module: &Module) -> crate::fxhash::HashMap<u32, &Instruction> {
    module.all_inst_iter().filter_map(|i| Some((i.result_id?, i))).collect()
}

fn memory_id(op: &Operand) -> u32 {
    let Operand::IdRef(id) = op else { panic!("expected id, got {op:?}") };
    *id
}

fn memory_constant(i: &Instruction) -> u32 {
    assert_eq!(i.class.opcode, Op::Constant);
    match i.operands[0] {
        Operand::LiteralBit32(v) => v,
        Operand::LiteralBit64(v) => v.try_into().unwrap(),
        ref op => panic!("expected integer, got {op:?}"),
    }
}

fn null_store_paths(ll: &str, storage: StorageClass) -> Vec<Vec<u32>> {
    let m = memory_module(ll);
    let defs = memory_defs(&m);
    m.all_inst_iter().filter(|i| i.class.opcode == Op::Store).filter_map(|i| {
        let value = defs[&memory_id(&i.operands[1])];
        if value.class.opcode != Op::ConstantNull {
            return None;
        }
        let ptr = defs[&memory_id(&i.operands[0])];
        let ty = defs[&ptr.result_type.unwrap()];
        assert_eq!(ty.operands[0], Operand::StorageClass(storage));
        assert_eq!(memory_id(&ty.operands[1]), value.result_type.unwrap());
        if ptr.class.opcode == Op::Variable {
            return Some(vec![]);
        }
        assert_eq!(ptr.class.opcode, Op::InBoundsAccessChain);
        assert_eq!(defs[&memory_id(&ptr.operands[0])].class.opcode, Op::Variable);
        Some(ptr.operands[1..].iter().map(|op| memory_constant(defs[&memory_id(op)])).collect())
    }).collect()
}

#[test]
fn memset_spans_rows() {
    assert_eq!(null_store_paths(ROW_FILL, StorageClass::Function), [vec![1], vec![2]]);
    let full = ROW_FILL.replace("i64 1, i64 0\n  call", "i64 0, i64 0\n  call")
        .replace("i8 0, i64 32", "i8 0, i64 48");
    assert_eq!(null_store_paths(&full, StorageClass::Function), [Vec::<u32>::new()]);
}

#[test]
fn memset_crosses_workgroup_fields() {
    let ll = r#"
target triple = "spirv-unknown-vulkan1.2"
%R = type { [4 x i16], <2 x float>, i32 }
@tile = internal addrspace(3) global %R zeroinitializer, align 8
define void @main() {
entry:
  %p = getelementptr %R, ptr addrspace(3) @tile, i64 0, i32 0, i64 3
  call void @llvm.memset.p3.i64(ptr addrspace(3) %p, i8 0, i64 10, i1 false)
  ret void
}
declare void @llvm.memset.p3.i64(ptr addrspace(3), i8, i64, i1)
"#;
    assert_eq!(null_store_paths(ll, StorageClass::Workgroup), [vec![0, 3], vec![1]]);
    let gap = ll.replace("[4 x i16]", "[3 x i16]").replace("i64 3\n", "i64 2\n");
    assert!(crate::native::emit_vulkan_spirv(&gap).is_err());
}

#[test]
fn memset_refuses_uncovered_ranges() {
    for bytes in [36, 48] {
        let ll = ROW_FILL.replace("i8 0, i64 32", &format!("i8 0, i64 {bytes}"));
        assert!(crate::native::emit_vulkan_spirv(&ll).unwrap_err().contains("memset"));
    }
    // Three bytes of the last word: the thread's own memory, so the fourth one is read and written back.
    let m = memory_module(&ROW_FILL.replace("i8 0, i64 32", "i8 0, i64 31"));
    let defs = memory_defs(&m);
    let kept: Vec<u32> = m.all_inst_iter().filter(|i| i.class.opcode == Op::BitwiseAnd)
        .map(|i| memory_constant(defs[&memory_id(&i.operands[1])])).collect();
    assert_eq!(kept, [0xff00_0000]);
    for ll in [
        ROW_FILL.replace("i64 32, i1 false", "i64 32, i1 true"),
        ROW_FILL.replace("i64 1, i64 0\n  call", "i32 %i, i64 0\n  call"),
        ROW_FILL.replace("i8 0, i64 32", "i8 0, i32 %i").replace("memset.p0.i64", "memset.p0.i32")
            .replace("ptr, i8, i64, i1", "ptr, i8, i32, i1"),
    ] {
        assert!(crate::native::emit_vulkan_spirv(&ll).is_err());
    }
}

const LONG_COPY: &str = include_str!("../../tests/fixtures/block-memory/t2701.ll");

fn local_memory_stores(m: &Module) -> Vec<&Instruction> {
    memory_ops(m, Op::Store, StorageClass::Function)
}

fn memory_ops(m: &Module, op: Op, storage: StorageClass) -> Vec<&Instruction> {
    let defs = memory_defs(m);
    m.all_inst_iter().filter(|i| {
        if i.class.opcode != op {
            return false;
        }
        let ptr = defs[&memory_id(&i.operands[0])];
        let ty = defs[&ptr.result_type.unwrap()];
        ty.operands[0] == Operand::StorageClass(storage)
    }).collect()
}

fn check_subword_copy(ll: &str, count: u32, width: u32, offset: u32) {
    let m = memory_module(ll);
    let defs = memory_defs(&m);
    let stores = local_memory_stores(&m);
    assert_eq!(stores.len(), count as usize);
    for (i, store) in (0..count).zip(stores) {
        let ptr = defs[&memory_id(&store.operands[0])];
        assert_eq!(ptr.operands.len(), 2);
        assert_eq!(memory_constant(defs[&memory_id(&ptr.operands[1])]), i);
        let extract = defs[&memory_id(&store.operands[1])];
        let byte = offset + i * width;
        assert_eq!(extract.class.opcode, Op::CompositeExtract);
        assert_eq!(extract.operands[1], Operand::LiteralBit32((byte % 4) / width));
        let cast = defs[&memory_id(&extract.operands[0])];
        assert_eq!(cast.class.opcode, Op::Bitcast);
        let load = defs[&memory_id(&cast.operands[0])];
        assert_eq!(load.class.opcode, Op::Load);
        let src = defs[&memory_id(&load.operands[0])];
        assert_eq!(memory_constant(defs[&memory_id(src.operands.last().unwrap())]), byte / 4);
    }
}

#[test]
fn memcpy_over_256_elements() {
    check_subword_copy(LONG_COPY, 300, 1, 64);
}

#[test]
fn memcpy_large_halfwords_start_high() {
    let ll = LONG_COPY.replace("[300 x i8]", "[300 x i16]")
        .replace("i64 64\n", "i64 66\n").replace("i64 300,", "i64 600,")
        .replace("load i8,", "load i16,").replace("zext i8", "zext i16");
    check_subword_copy(&ll, 300, 2, 66);
}

#[test]
fn memcpy_large_range_guards() {
    for ll in [
        LONG_COPY.replace("i64 300,", "i64 301,"),
        LONG_COPY.replace("i64 64\n", "i32 %i\n"),
        LONG_COPY.replace("i64 300, i1 false", "i64 300, i1 true"),
    ] {
        assert!(crate::native::emit_vulkan_spirv(&ll).is_err());
    }
}

const SELECTED_SLOTS: &str = include_str!("../../tests/fixtures/block-memory/t2302.ll");

fn selected_word_pairs(ll: &str) -> Vec<(u32, u32)> {
    let module = crate::with_wider_memory(|| memory_module(ll));
    let defs = memory_defs(&module);
    let word = |op: &Operand| {
        let value = defs[&memory_id(op)];
        let index = match value.class.opcode {
            Op::Constant => value,
            Op::Load => {
                let ptr = defs[&memory_id(&value.operands[0])];
                let Operand::IdRef(index) = ptr.operands.last()? else { return None };
                defs[index]
            }
            _ => return None,
        };
        (index.class.opcode == Op::Constant).then(|| memory_constant(index))
    };
    module.all_inst_iter().filter(|i| i.class.opcode == Op::Select).filter_map(|i| {
        Some((word(&i.operands[1])?, word(&i.operands[2])?))
    }).collect()
}

#[test]
fn selected_slots_keep_arm_offsets() {
    assert!(selected_word_pairs(SELECTED_SLOTS).contains(&(2, 5)));
    let helper = include_str!("../../tests/fixtures/block-memory/t2307.ll");
    assert!(selected_word_pairs(helper).contains(&(2, 3)));
}

#[test]
fn selected_slots_read_each_snapshot() {
    let ll = SELECTED_SLOTS.replace("[3 x ptr", "[12 x ptr")
        .replace("i64 0, i64 2\n", "i64 0, i64 11\n")
        .replace("  ret void", "  store ptr addrspace(1) %b2, ptr %t0, align 8
  %next = load ptr addrspace(1), ptr %sp, align 8
  %again = load i32, ptr addrspace(1) %next, align 4
  store i32 %again, ptr addrspace(1) %out, align 4
  ret void");
    let pairs = selected_word_pairs(&ll);
    assert!(pairs.contains(&(2, 5)) && pairs.contains(&(3, 5)), "{pairs:?}");
}

#[test]
fn selected_slots_refuse_unproven_arms() {
    let store = "store ptr addrspace(1) %a5, ptr %t2, align 8";
    for replacement in ["", "store i64 0, ptr %t2, align 8",
        "store ptr addrspace(1) null, ptr %t2, align 8",
        "store ptr addrspace(2) null, ptr %t2, align 8"] {
        let ll = SELECTED_SLOTS.replace(store, replacement);
        assert!(crate::with_wider_memory(|| crate::native::emit_vulkan_spirv(&ll)).is_err(), "{replacement}");
    }
    let dynamic = SELECTED_SLOTS.replace("ptr %t0, ptr %t2",
        "ptr %t0, ptr %dynamic").replace("  %sp =", "  %dynamic = getelementptr [3 x ptr addrspace(1)], ptr %t, i64 0, i64 %one\n  %sp =");
    assert!(crate::with_wider_memory(|| crate::native::emit_vulkan_spirv(&dynamic)).is_err());
}

#[test]
fn a_store_of_another_width_than_the_step_to_its_place_uses_words() {
    // `((device char *)o)[4] = 31`: Metal's compiler steps with the type of the buffer and casts the pointer
    for (value, width) in [("i8 31", 1), ("half 0xH3C00", 2), ("<2 x i64> <i64 5, i64 6>", 16), ("<2 x i8> <i8 1, i8 2>", 2)] {
        let ll = format!("define void @k(ptr addrspace(1) %o) {{
  store i32 7, ptr addrspace(1) %o, align 4
  %p = getelementptr inbounds i32, ptr addrspace(1) %o, i64 4
  %q = bitcast ptr addrspace(1) %p to ptr addrspace(1)
  store {value}, ptr addrspace(1) %q, align {width}
  ret void
}}
!air.kernel = !{{!0}}
!0 = !{{ptr @k, !1, !2}}
!1 = !{{}}
!2 = !{{!3}}
!3 = !{{i32 0, !\"air.buffer\", !\"air.location_index\", i32 0, i32 1, !\"air.read_write\", !\"air.address_space\", i32 1, !\"air.arg_type_size\", i32 4, !\"air.arg_type_align_size\", i32 4, !\"air.arg_type_name\", !\"uint\", !\"air.arg_name\", !\"o\"}}
");
        let bytes = crate::translate_sanitized_native(&ll, crate::passes::Stage::Kernel, std::path::Path::new("")).unwrap();
        assert!(!bytes.is_empty(), "{value}");
    }
}

const TAIL_COPY: &str = include_str!("../../tests/fixtures/block-memory/t2801.ll");

fn copied_byte_source(defs: &crate::fxhash::HashMap<u32, &Instruction>, store: &Instruction) -> u32 {
    extracted_byte_offset(defs, defs[&memory_id(&store.operands[1])])
}

fn extracted_byte_offset(defs: &crate::fxhash::HashMap<u32, &Instruction>, extract: &Instruction) -> u32 {
    assert_eq!(extract.class.opcode, Op::CompositeExtract);
    let Operand::LiteralBit32(lane) = extract.operands[1] else { panic!("missing byte lane") };
    let cast = defs[&memory_id(&extract.operands[0])];
    assert_eq!(cast.class.opcode, Op::Bitcast);
    let load = defs[&memory_id(&cast.operands[0])];
    assert_eq!(load.class.opcode, Op::Load);
    let ptr = defs[&memory_id(&load.operands[0])];
    4 * memory_constant(defs[&memory_id(ptr.operands.last().unwrap())]) + lane
}

fn check_byte_run(ll: &str, initial: usize, dst: u32, src: u32, len: u32) {
    let m = memory_module(ll);
    let defs = memory_defs(&m);
    let stores = local_memory_stores(&m);
    assert_eq!(stores.len(), initial + len as usize);
    for (i, store) in (0..len).zip(&stores[initial..]) {
        let ptr = defs[&memory_id(&store.operands[0])];
        assert_eq!(ptr.operands.len(), 2);
        assert_eq!(memory_constant(defs[&memory_id(&ptr.operands[1])]), dst + i);
        assert_eq!(copied_byte_source(&defs, store), src + i);
    }
}

#[test]
fn memcpy_preserves_last_element_suffix() {
    for len in [3, 6, 14] {
        let ll = TAIL_COPY.replace("i64 6,", &format!("i64 {len},"));
        check_byte_run(&ll, 16, 0, 0, len);
    }
}

#[test]
fn memcpy_cuts_a_vector_lane() {
    let (head, body) = TAIL_COPY.split_once("entry:").unwrap();
    let (_, tail) = body.split_once("  ret void").unwrap();
    for elem in ["<2 x half>", "<3 x float>", "<4 x i16>", "i64"] {
        let ll = format!("{head}entry:
  %arr = alloca [4 x {elem}], align 16
  %src = getelementptr i8, ptr addrspace(1) %a, i64 3
  call void @llvm.memcpy.p0.p1.i64(ptr %arr, ptr addrspace(1) %src, i64 7, i1 false)
  ret void{tail}");
        check_byte_run(&ll, 0, 0, 3, 7);
    }
}

#[test]
fn memcpy_partial_range_guards() {
    let offset = |index: &str| TAIL_COPY.replace("  call void", &format!(
        "  %src = getelementptr i8, ptr addrspace(1) %a, {index}\n  call void"))
        .replace("%a, i64 6,", "%src, i64 6,");
    for ll in [
        TAIL_COPY.replace("i64 6,", "i64 17,"),
        TAIL_COPY.replace("i64 6, i1 false", "i64 6, i1 true"),
        offset("i32 %i"), offset("i64 -1"), offset("i64 4294967294"),
    ] {
        assert!(crate::native::emit_vulkan_spirv(&ll).is_err());
    }
}

const ROW_COPY: &str = include_str!("../../tests/fixtures/block-memory/t2607.ll");
const INDEX_COPY: &str = include_str!("../../tests/fixtures/block-memory/t337.ll");

#[test]
fn memcpy_crosses_inner_arrays() {
    check_byte_run(ROW_COPY, 48, 16, 0, 32);
    let middle = ROW_COPY.replace("i64 1, i64 0\n  call", "i64 0, i64 2\n  %src = getelementptr i32, ptr addrspace(1) %b, i64 1\n  call")
        .replace("%b, i64 32,", "%src, i64 16,");
    check_byte_run(&middle, 48, 8, 4, 16);
    let other = middle.replace("[3 x [4 x i32]]", "[3 x [5 x i32]]")
        .replace("i64 0, i64 2\n  %src", "i64 1, i64 2\n  %src");
    check_byte_run(&other, 48, 28, 4, 16);
}

#[test]
fn memcpy_scales_bounded_destination_index() {
    let m = memory_module(INDEX_COPY);
    let defs = memory_defs(&m);
    let stores = local_memory_stores(&m);
    assert_eq!(stores.len(), 32 + 16);
    for (i, store) in (0..16).zip(&stores[32..]) {
        assert_eq!(copied_byte_source(&defs, store), i);
        let ptr = defs[&memory_id(&store.operands[0])];
        let sum = defs[&memory_id(&ptr.operands[1])];
        assert_eq!(sum.class.opcode, Op::IAdd);
        assert_eq!(memory_constant(defs[&memory_id(&sum.operands[0])]), i);
        let scaled = defs[&memory_id(&sum.operands[1])];
        assert_eq!(scaled.class.opcode, Op::IMul);
        assert_eq!(memory_constant(defs[&memory_id(&scaled.operands[1])]), 4);
    }
}

#[test]
fn memcpy_rejects_overrunning_destinations_but_trusts_dynamic_indices() {
    let ll = ROW_COPY.replace("%b, i64 32,", "%b, i64 33,");
    assert!(crate::native::emit_vulkan_spirv(&ll).unwrap_err().contains("memcpy"));
    // As for any load or store, the program keeps a dynamic index in range.
    for ll in [
        INDEX_COPY.replace("and i32 %i, 3", "and i32 %i, 7"),
        INDEX_COPY.replace("zext i32 %m", "sext i32 %i"),
    ] {
        assert!(crate::native::emit_vulkan_spirv(&ll).is_ok());
    }
}

#[test]
fn memcpy_keeps_record_padding_and_member_offsets() {
    let sample = include_str!("../../tests/fixtures/block-memory/t1640.ll");
    let wider = sample.replace("{ i32, i16, i8 }",
        "{ i32, i16, i8, i8, i8, i8, i8, i8, i8, i8, i8, i8 }")
        .replace("%src, i64 32,", "%src, i64 64,");
    for (ll, stride) in [(sample, 8), (wider.as_str(), 16)] {
        check_byte_run(ll, 0, 0, 8, stride * 4);
        let m = memory_module(ll);
        let defs = memory_defs(&m);
        let mut offsets = Vec::new();
        for load in m.all_inst_iter().filter(|i| i.class.opcode == Op::Load) {
            let ptr = defs[&memory_id(&load.operands[0])];
            let ty = defs[&ptr.result_type.unwrap()];
            if ty.operands[0] != Operand::StorageClass(StorageClass::Function) { continue; }
            let sum = defs[&memory_id(&ptr.operands[1])];
            assert_eq!(sum.class.opcode, Op::IAdd);
            let mul = defs[&memory_id(&sum.operands[1])];
            assert_eq!(mul.class.opcode, Op::IMul);
            assert_eq!(memory_constant(defs[&memory_id(&mul.operands[1])]), stride);
            offsets.push(memory_constant(defs[&memory_id(&sum.operands[0])]));
        }
        assert_eq!(offsets, [0, 1, 2, 3, 4, 5, 6]);
    }
    let overrun = sample.replace("%src, i64 32,", "%src, i64 33,");
    assert!(crate::native::emit_vulkan_spirv(&overrun).is_err());
    let typed_source = sample.replace("define void @k", "declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)\ndefine void @k")
        .replace("  %m = and", "  %other = alloca [4 x { i32, i16, i8 }], align 4
  call void @llvm.memcpy.p0.p0.i64(ptr %s, ptr %other, i64 32, i1 false)
  %m = and");
    assert!(crate::native::emit_vulkan_spirv(&typed_source).is_err());
}

const BYTE_FILL: &str = include_str!("../../tests/fixtures/block-memory/t322.ll");

#[test]
fn memset_fills_only_the_requested_suffix() {
    check_byte_fill(BYTE_FILL, 32, 5..8, 7);
    check_byte_fill(&BYTE_FILL.replace("i8 7, i64 3,", "i8 7, i64 2,"), 32, 5..7, 7);
}

fn check_byte_fill(ll: &str, initial: usize, range: std::ops::Range<u32>, byte: u32) {
    let m = memory_module(ll);
    let defs = memory_defs(&m);
    let stores = local_memory_stores(&m);
    assert_eq!(stores.len(), initial + range.len());
    for (index, store) in range.zip(&stores[initial..]) {
        let ptr = defs[&memory_id(&store.operands[0])];
        assert_eq!(memory_constant(defs[&memory_id(&ptr.operands[1])]), index);
        assert_eq!(memory_constant(defs[&memory_id(&store.operands[1])]), byte);
    }
}

#[test]
fn memset_preserves_high_bytes_of_the_last_word() {
    let ll = include_str!("../../tests/fixtures/block-memory/c10.ll");
    check_byte_fill(ll, 16, 0..10, 0x3c);
    let middle = ll.replace("ptr %s, i8 60, i64 10", "ptr %pf1, i8 -91, i64 9");
    check_byte_fill(&middle, 16, 4..13, 0xa5);
    let zero = ll.replace("i8 60,", "i8 0,");
    assert_eq!(null_store_paths(&zero, StorageClass::Function), (0..10).map(|i| vec![i]).collect::<Vec<_>>());
    assert!(crate::native::emit_vulkan_spirv(&middle.replace("i64 9,", "i64 13,")).is_err());
}

#[test]
fn memset_repeats_bits_in_each_vector_lane() {
    let (head, body) = BYTE_FILL.split_once("entry:").unwrap();
    let (_, tail) = body.split_once("  ret void").unwrap();
    let ll = format!("{head}entry:
  %arr = alloca [4 x <4 x i16>], align 8
  %d = getelementptr [4 x <4 x i16>], ptr %arr, i64 0, i64 2
  call void @llvm.memset.p0.i64(ptr %d, i8 53, i64 8, i1 false)
  ret void{tail}");
    let m = memory_module(&ll);
    let defs = memory_defs(&m);
    let stores = local_memory_stores(&m);
    assert_eq!(stores.len(), 1);
    let ptr = defs[&memory_id(&stores[0].operands[0])];
    assert_eq!(memory_constant(defs[&memory_id(&ptr.operands[1])]), 2);
    let vector = defs[&memory_id(&stores[0].operands[1])];
    assert_eq!(vector.class.opcode, Op::ConstantComposite);
    assert_eq!(vector.operands.len(), 4);
    for lane in &vector.operands {
        assert_eq!(memory_constant(defs[&memory_id(lane)]), 0x3535);
    }
}

#[test]
fn memset_suffix_guards() {
    for ll in [
        BYTE_FILL.replace("i8 7, i64 3,", "i8 7, i64 28,"),
        BYTE_FILL.replace("ptr %arr, i64 5", "ptr %arr, i64 33"),
        BYTE_FILL.replace("i64 3, i1 false", "i64 3, i1 true"),
        BYTE_FILL.replace("  %d =", "  %x = trunc i32 %i to i8\n  %d =").replace("i8 7,", "i8 %x,"),
    ] {
        assert!(crate::native::emit_vulkan_spirv(&ll).is_err());
    }
    // A place that is known at run time only: three bytes, one after the other.
    let m = memory_module(&BYTE_FILL.replace("ptr %arr, i64 5", "ptr %arr, i32 %i"));
    let defs = memory_defs(&m);
    let stores = local_memory_stores(&m);
    assert_eq!(stores.len(), 32 + 3);
    assert!(stores[32..].iter().all(|s| memory_constant(defs[&memory_id(&s.operands[1])]) == 7));
}

const VECTOR_MOVE: &str = include_str!("../../tests/fixtures/block-memory/t338.ll");

#[test]
fn memmove_snapshots_whole_vectors() {
    let left = VECTOR_MOVE.replace("ptr %d, ptr %arr", "ptr %arr, ptr %d")
        .replace("<2 x i32>", "<4 x i16>")
        .replace("%v = load <4 x i16>, ptr %r, align 8",
            "%raw = load <4 x i16>, ptr %r, align 8\n  %v = bitcast <4 x i16> %raw to <2 x i32>")
        .replace("extractelement <4 x i16>", "extractelement <2 x i32>");
    for (ll, src, dst, lanes) in [(VECTOR_MOVE, 0, 1, 2), (left.as_str(), 1, 0, 4)] {
        let m = memory_module(ll);
        let defs = memory_defs(&m);
        let stores = local_memory_stores(&m);
        assert_eq!(stores.len(), 6);
        let index = |op: &Operand| {
            let ptr = defs[&memory_id(op)];
            memory_constant(defs[&memory_id(&ptr.operands[1])])
        };
        let mut loaded = Vec::new();
        for inst in m.all_inst_iter() {
            if std::ptr::eq(inst, stores[4]) { break; }
            if inst.class.opcode != Op::Load { continue; }
            let ptr = defs[&memory_id(&inst.operands[0])];
            if defs[&ptr.result_type.unwrap()].operands[0] != Operand::StorageClass(StorageClass::Function) {
                continue;
            }
            let ty = defs[&inst.result_type.unwrap()];
            if ty.class.opcode == Op::TypeVector {
                assert_eq!(ty.operands[1], Operand::LiteralBit32(lanes));
                loaded.push((index(&inst.operands[0]), inst.result_id.unwrap()));
            }
        }
        assert_eq!(loaded.len(), 2);
        for (i, store) in (0..2).zip(&stores[4..]) {
            assert_eq!(index(&store.operands[0]), dst + i);
            assert_eq!(loaded[i as usize], (src + i, memory_id(&store.operands[1])));
        }
    }
}

#[test]
fn memmove_vector_range_guards() {
    let uninitialized = VECTOR_MOVE.replace(
        "  call void @llvm.memcpy.p0.p1.i64(ptr %arr, ptr addrspace(1) %b, i64 32, i1 false)", "");
    for (ll, stores) in [
        (uninitialized.replace("<2 x i32>", "<3 x i32>").replace("i64 16,", "i64 32,"), 2),
        (uninitialized.replace("[4 x", "[130 x").replace("i64 16,", "i64 1032,"), 129),
        (VECTOR_MOVE.replace("i64 0, i64 1", "i64 0, i64 2"), 6),
        (VECTOR_MOVE.replace("  %d =", "  %other = alloca [4 x <2 x i32>], align 8\n  %d =")
            .replace("ptr %d, ptr %arr", "ptr %d, ptr %other"), 6),
    ] {
        assert_eq!(local_memory_stores(&memory_module(&ll)).len(), stores);
    }
    for ll in [
        VECTOR_MOVE.replace("i64 16, i1 false", "i64 15, i1 false"),
        VECTOR_MOVE.replace("i64 16, i1 false", "i64 32, i1 false"),
        VECTOR_MOVE.replace("i64 16, i1 false", "i64 16, i1 true"),
        VECTOR_MOVE.replace("i64 0, i64 1", "i64 0, i32 %i"),
    ] {
        assert!(crate::native::emit_vulkan_spirv(&ll).unwrap_err().contains("memmove"));
    }
}

fn block_copy_kernel(body: &str) -> String {
    let (head, rest) = TAIL_COPY.split_once("entry:").unwrap();
    let (_, tail) = rest.split_once("  ret void").unwrap();
    let head = head.replace("define void @k", "declare void @llvm.memcpy.p1.p1.i64(ptr addrspace(1), ptr addrspace(1), i64, i1)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1)
declare void @llvm.memset.p1.i64(ptr addrspace(1), i8, i64, i1)
@tg = internal addrspace(3) global [3 x <4 x i8>] undef, align 4
define void @k");
    format!("{head}entry:\n{body}\n  ret void{tail}")
}

fn buffer_byte_stores(m: &Module) -> Vec<bool> {
    let defs = memory_defs(m);
    m.all_inst_iter().filter(|i| i.class.opcode == Op::Store).filter_map(|i| {
        let ptr = defs[&memory_id(&i.operands[0])];
        let ty = defs[&ptr.result_type?];
        let pointee = defs[&memory_id(&ty.operands[1])];
        (ty.operands[0] == Operand::StorageClass(StorageClass::StorageBuffer)
            && pointee.class.opcode == Op::TypeInt && pointee.operands[0] == Operand::LiteralBit32(8))
            .then(|| defs[&memory_id(&i.operands[1])].class.opcode == Op::ConstantNull)
    }).collect()
}

#[test]
fn odd_length_buffer_copies_and_fills_write_exactly_their_bytes() {
    for (call, bytes) in [
        // Used to be dropped without an error: the source has no word-aligned byte offset.
        ("  %s = getelementptr [3 x half], ptr addrspace(1) %a, i64 17
  call void @llvm.memcpy.p1.p1.i64(ptr addrspace(1) %out, ptr addrspace(1) %s, i64 1, i1 false)", 1),
        // Used to copy whole words.
        ("  %s = getelementptr i8, ptr addrspace(1) %a, i64 4
  call void @llvm.memcpy.p1.p1.i64(ptr addrspace(1) %out, ptr addrspace(1) %s, i64 10, i1 false)", 10),
        // One word and two bytes.
        ("  call void @llvm.memset.p1.i64(ptr addrspace(1) %out, i8 -91, i64 6, i1 false)", 2),
    ] {
        let m = memory_module(&block_copy_kernel(call));
        // A byte goes out as a uchar store, or into a word buffer with an atomic and/or pair.
        let merged = m.all_inst_iter().filter(|i| i.class.opcode == Op::AtomicOr).count();
        assert_eq!(buffer_byte_stores(&m).len() + merged, bytes, "{call}");
    }
}

#[test]
fn memcpy_never_reads_the_placeholder_of_a_pointer() {
    // A byte pointer into a word array has no SPIR-V value of its own; the copy used to store its zero stand-in.
    let m = memory_module(&block_copy_kernel("  %l = alloca [3 x i32], align 4
  call void @llvm.memcpy.p0.p1.i64(ptr %l, ptr addrspace(1) %a, i64 12, i1 false)
  %p = getelementptr i8, ptr %l, i64 3
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %out, ptr %p, i64 1, i1 false)"));
    assert!(!buffer_byte_stores(&m).contains(&true));
}

#[test]
fn threadgroup_byte_step_names_the_element_and_lane_it_reaches() {
    let ll = block_copy_kernel("  %x = load i8, ptr addrspace(1) %a, align 1
  %p = getelementptr i8, ptr addrspace(3) @tg, i64 5
  store i8 %x, ptr addrspace(3) %p, align 1");
    let m = memory_module(&ll);
    let defs = memory_defs(&m);
    let stores = memory_ops(&m, Op::Store, StorageClass::Workgroup);
    assert_eq!(stores.len(), 1);
    let path = defs[&memory_id(&stores[0].operands[0])].operands[1..].iter()
        .map(|index| memory_constant(defs[&memory_id(index)])).collect::<Vec<_>>();
    assert_eq!(path, [1, 1]);
}

#[test]
fn memcpy_threadgroup_record_and_suffix_use_the_selected_element() {
    let fields = [vec![0], vec![1], vec![2], vec![3], vec![4, 0], vec![4, 1], vec![4, 2]];
    for (ll, reads) in [
        (include_str!("../../tests/fixtures/block-memory/q02.ll"), 7),
        (include_str!("../../tests/fixtures/block-memory/q09.ll"), 2),
        (include_str!("../../tests/fixtures/block-memory/q15.ll"), 0),
    ] {
        let m = memory_module(ll);
        assert!(!m.all_inst_iter().any(|i| i.class.opcode == Op::FunctionCall));
        let defs = memory_defs(&m);
        let loads = memory_ops(&m, Op::Load, StorageClass::Workgroup);
        let stores = memory_ops(&m, Op::Store, StorageClass::Workgroup);
        assert_eq!(loads.len(), reads);
        if reads == 0 {
            assert!(stores.is_empty());
            continue;
        }
        // The first element can be addressed directly from the array variable.
        let path = |inst: &Instruction| {
            let mut ptr = defs[&memory_id(&inst.operands[0])];
            let mut indices = Vec::new();
            while ptr.class.opcode == Op::InBoundsAccessChain {
                indices.extend(ptr.operands[1..].iter().rev().map(memory_id));
                ptr = defs[&memory_id(&ptr.operands[0])];
            }
            assert_eq!(ptr.class.opcode, Op::Variable);
            indices.reverse();
            indices
        };
        assert_eq!(stores.len(), 14);
        for (i, store) in stores.iter().enumerate() {
            let indices: Vec<_> = path(store).iter().map(|id| memory_constant(defs[id])).collect();
            assert_eq!(indices[0], (i / 7) as u32);
            assert_eq!(indices[1..], fields[i % 7][..]);
        }
        if reads == 7 {
            let index = path(loads[0])[0];
            assert_ne!(defs[&index].class.opcode, Op::Constant);
            for (load, field) in loads.iter().zip(fields.iter()) {
                let indices = path(load);
                assert_eq!(indices[0], index);
                let members: Vec<_> = indices[1..].iter().map(|id| memory_constant(defs[id])).collect();
                assert_eq!(&members, field);
            }
        }
    }
}

#[test]
fn memcpy_nested_records_and_whole_threadgroup_globals() {
    for (ll, loads, stores) in [
        (include_str!("../../tests/fixtures/block-memory/tg02.ll"), 7, 7),
        (include_str!("../../tests/fixtures/block-memory/tg03.ll"), 2, 14),
        (include_str!("../../tests/fixtures/block-memory/tg04.ll"), 7, 15),
        (include_str!("../../tests/fixtures/block-memory/tg07.ll"), 14, 3),
        (include_str!("../../tests/fixtures/block-memory/tg09.ll"), 2, 21),
        (include_str!("../../tests/fixtures/block-memory/tg12.ll"), 3, 7),
    ] {
        let m = memory_module(ll);
        assert!(!m.all_inst_iter().any(|i| i.class.opcode == Op::FunctionCall));
        assert_eq!(memory_ops(&m, Op::Load, StorageClass::Workgroup).len(), loads);
        assert_eq!(memory_ops(&m, Op::Store, StorageClass::Workgroup).len(), stores);
    }
}

#[test]
fn memcpy_from_first_byte_includes_sibling_array_and_local_edit() {
    // An unknown index of the first member would make the record words.
    let m = memory_module(&include_str!("../../tests/fixtures/block-memory/tg06.ll")
        .replace("%idxprom = zext i32 %mul to", "%lane = and i32 %mul, 7\n  %idxprom = zext i32 %lane to"));
    let defs = memory_defs(&m);
    let stores = local_memory_stores(&m);
    assert_eq!(stores.len(), 15);
    // Four copied words and two output scalars.
    assert_eq!(memory_ops(&m, Op::Store, StorageClass::UniformConstant).len(), 6);
    assert!(!m.all_inst_iter().any(|i| i.class.opcode == Op::AtomicOr));
    let edit = defs[&memory_id(&stores[14].operands[0])];
    assert_ne!(defs[&memory_id(edit.operands.last().unwrap())].class.opcode, Op::Constant);
    let loads = memory_ops(&m, Op::Load, StorageClass::Function);
    assert_eq!(loads.len(), 14);
    for (index, (store, load)) in stores.iter().zip(loads).enumerate() {
        for inst in [*store, load] {
            let ptr = defs[&memory_id(&inst.operands[0])];
            let path: Vec<_> = ptr.operands[1..].iter().map(|op| memory_constant(defs[&memory_id(op)])).collect();
            assert_eq!(path, [(index / 12) as u32, (index % 12) as u32]);
        }
    }
    assert!(!m.all_inst_iter().any(|i| i.class.opcode == Op::FunctionCall));
}

#[test]
fn memcpy_packs_mixed_words_in_both_directions() {
    let ll = block_copy_kernel("  %index = and i32 %i, 1
  %p = getelementptr [2 x %R], ptr addrspace(3) @tg, i64 0, i32 %index, i32 1
  call void @llvm.memcpy.p3.p1.i64(ptr addrspace(3) %p, ptr addrspace(1) %a, i64 12, i1 false)
  call void @llvm.memcpy.p1.p3.i64(ptr addrspace(1) %out, ptr addrspace(3) %p, i64 12, i1 false)")
        .replace("@tg = internal addrspace(3) global [3 x <4 x i8>]",
            "%R = type { i32, i16, i8, i8, half, half, [4 x i8] }
declare void @llvm.memcpy.p3.p1.i64(ptr addrspace(3), ptr addrspace(1), i64, i1)
declare void @llvm.memcpy.p1.p3.i64(ptr addrspace(1), ptr addrspace(3), i64, i1)
@tg = internal addrspace(3) global [2 x %R]");
    let m = memory_module(&ll);
    let defs = memory_defs(&m);
    for op in [Op::Load, Op::Store] {
        assert_eq!(memory_ops(&m, op, StorageClass::UniformConstant).len(), 3);
        assert_eq!(memory_ops(&m, op, StorageClass::Workgroup).len(), 9);
    }
    let ops: Vec<_> = m.all_inst_iter().map(|i| i.class.opcode)
        .filter(|op| matches!(op, Op::Load | Op::Store)).collect();
    assert_eq!(ops, [[Op::Load; 3].as_slice(), &[Op::Store; 9], &[Op::Load; 9], &[Op::Store; 3]].concat());
    // Two halves change representation in each direction without floating-point conversion.
    assert_eq!(m.all_inst_iter().filter(|i| i.class.opcode == Op::Bitcast).count(), 4);
    for op in [Op::ShiftRightLogical, Op::ShiftLeftLogical] {
        let shifts: Vec<_> = m.all_inst_iter().filter(|i| i.class.opcode == op)
            .map(|i| memory_constant(defs[&memory_id(&i.operands[1])])).collect();
        assert_eq!(shifts, [16, 24, 16, 8, 16, 24]);
    }
    assert!(!m.all_inst_iter().any(|i| matches!(i.class.opcode, Op::AtomicAnd | Op::AtomicOr | Op::FunctionCall)));
    let cut = ll.replace("i64 12, i1 false", "i64 5, i1 false");
    assert!(crate::native::emit_vulkan_spirv(&cut).unwrap_err().contains("threadgroup"));
}

#[test]
fn memcpy_packs_only_complete_aligned_words() {
    for (ty, len, offset, words, bytes) in [
        ("[12 x i8]", 12, 0, 3, 0),
        ("{ i8, i8, i16, i8 }", 5, 0, 1, 1),
        ("{ i8, i16 }", 4, 0, 0, 3),
        ("{ i16, i8, i8 }", 4, 1, 0, 4),
    ] {
        let ll = block_copy_kernel(&format!("  %t = alloca {ty}, align 4
  %dst = getelementptr i8, ptr addrspace(1) %out, i64 {offset}
  call void @llvm.memcpy.p0.p1.i64(ptr %t, ptr addrspace(1) %a, i64 {len}, i1 false)
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %t, i64 {len}, i1 false)"));
        let m = memory_module(&ll);
        assert_eq!(m.all_inst_iter().filter(|i| i.class.opcode == Op::AtomicOr).count(), bytes, "{ty}");
        if bytes == 0 {
            assert_eq!(memory_ops(&m, Op::Load, StorageClass::UniformConstant).len(), words);
        }
        // The padded record can also seed its padding from the input.
        if ty != "{ i8, i16 }" {
            assert_eq!(memory_ops(&m, Op::Store, StorageClass::UniformConstant).len(), words, "{ty}");
        }
    }
}

fn assert_memcpy_refused(ll: &str, expected: &str) {
    let Ok(bytes) = crate::native::emit_vulkan_spirv(ll) else { return };
    // Finalization rejects a called declaration. An unused name alone would hide a dropped copy.
    let m = crate::spirv_module::load_bytes(bytes).unwrap();
    let id = m.debug_names.iter().find_map(|i| match i.operands.as_slice() {
        [Operand::IdRef(id), Operand::LiteralString(name)]
            if i.class.opcode == Op::Name && name == expected => Some(*id),
        _ => None,
    }).unwrap_or_else(|| panic!("missing unresolved {expected}"));
    assert!(m.functions.iter().any(|f| {
        f.blocks.is_empty() && f.def.as_ref().and_then(|d| d.result_id) == Some(id)
    }));
    assert!(m.all_inst_iter().any(|i| {
        i.class.opcode == Op::FunctionCall && i.operands.first() == Some(&Operand::IdRef(id))
    }));
}

#[test]
fn memcpy_mixed_width_record_round_trip() {
    let ll = include_str!("../../tests/fixtures/block-memory/c04.ll");
    let m = memory_module(ll);
    let defs = memory_defs(&m);
    let stores = local_memory_stores(&m);
    let fields: Vec<_> = stores.iter().map(|store| {
        let ptr = defs[&memory_id(&store.operands[0])];
        memory_constant(defs[&memory_id(&ptr.operands[1])])
    }).collect();
    assert_eq!(fields, [0, 1, 2, 3]);
    assert_eq!(copied_byte_source(&defs, stores[1]), 16 + 4);
    assert_eq!(m.all_inst_iter().filter(|i| i.class.opcode == Op::AtomicOr).count(), 3);
    assert_memcpy_refused(&ll.replace("%src, i64 16,", "%src, i64 17,"), "llvm.memcpy.p0.p1.i64");
    assert_memcpy_refused(&ll.replace("%out, ptr %s, i64 16,", "%out, ptr %s, i64 13,"), "llvm.memcpy.p1.p0.i64");
    assert_memcpy_refused(&ll.replace("i64 16, i1 false", "i64 16, i1 true"), "llvm.memcpy.p0.p1.i64");
}

const PREFIX_COPY: &str = include_str!("../../tests/fixtures/block-memory/c08.ll");

fn device_word_indices(m: &Module, op: Op) -> Vec<u32> {
    let defs = memory_defs(m);
    // Before resource binding, the buffer is a UniformConstant block with its words in member zero.
    memory_ops(m, op, StorageClass::UniformConstant).into_iter().map(|inst| {
        let ptr = defs[&memory_id(&inst.operands[0])];
        assert_eq!(ptr.class.opcode, Op::InBoundsAccessChain);
        let [_, member, word] = ptr.operands.as_slice() else { panic!("unexpected chain {ptr:?}") };
        assert_eq!(memory_constant(defs[&memory_id(member)]), 0);
        memory_constant(defs[&memory_id(word)])
    }).collect()
}

#[test]
fn memcpy_array_prefix_reads_each_input_word_once() {
    let m = memory_module(PREFIX_COPY);
    assert_eq!(device_word_indices(&m, Op::Load), [8, 9, 10, 11, 12]);
    assert!(!m.all_inst_iter().any(|i| matches!(i.class.opcode, Op::AtomicOr | Op::AtomicAnd | Op::FunctionCall)));
}

#[test]
fn memcpy_array_prefix_through_two_locals() {
    let ll = PREFIX_COPY;
    for words in [1, 3, 5] {
        let m = memory_module(&ll.replace("i64 20,", &format!("i64 {},", words * 4))
            .replace("i64 0, i64 4", &format!("i64 0, i64 {}", words - 1)));
        let defs = memory_defs(&m);
        let stores = local_memory_stores(&m);
        assert_eq!(stores.len(), words * 2);
        for (i, store) in stores.iter().enumerate() {
            let ptr = defs[&memory_id(&store.operands[0])];
            assert_eq!(memory_constant(defs[&memory_id(&ptr.operands[1])]), (i % words) as u32);
        }
        let indices = device_word_indices(&m, Op::Store);
        assert_eq!(indices, (0..words as u32).chain([5]).collect::<Vec<_>>());
    }
    let partial = memory_module(&ll.replace("i64 20,", "i64 19,").replace("i64 0, i64 4", "i64 0, i64 3"));
    assert_eq!(local_memory_stores(&partial).len(), 38);
    assert_eq!(partial.all_inst_iter().filter(|i| i.class.opcode == Op::AtomicOr).count(), 19);
    assert_memcpy_refused(&ll.replace("%out, ptr %t, i64 20,", "%out, ptr %t, i64 25,"), "llvm.memcpy.p1.p0.i64");
}

fn check_device_move(ll: &str, src: u32, dst: u32, words: usize) {
    let m = memory_module(ll);
    let defs = memory_defs(&m);
    let mut ops = m.all_inst_iter().filter(|i| matches!(i.class.opcode, Op::Load | Op::Store));
    let index = |inst: &Instruction| {
        let ptr = defs[&memory_id(&inst.operands[0])];
        memory_constant(defs[&memory_id(ptr.operands.last().unwrap())])
    };
    let mut values = Vec::new();
    for i in 0..words {
        let load = ops.next().unwrap();
        assert_eq!(load.class.opcode, Op::Load);
        assert_eq!(index(load), src + i as u32);
        values.push(load.result_id.unwrap());
    }
    for (i, value) in values.into_iter().enumerate() {
        let store = ops.next().unwrap();
        assert_eq!(store.class.opcode, Op::Store);
        assert_eq!(index(store), dst + i as u32);
        assert_eq!(memory_id(&store.operands[1]), value);
    }
    assert_eq!(ops.next().unwrap().class.opcode, Op::Load);
}

#[test]
fn memmove_snapshots_device_words_even_with_overlap() {
    let ll = include_str!("../../tests/fixtures/block-memory/q01.ll");
    check_device_move(ll, 0, 0, 11);
    let overlap = ll.replace("entry:", "entry:\n  %d = getelementptr i8, ptr addrspace(1) %s, i64 4")
        .replace("(44) %s,", "(44) %d,").replace("(44) %a,", "(44) %s,");
    check_device_move(&overlap, 0, 1, 11);
    for invalid in [
        ll.replace("i64 44, i1 false", "i64 44, i1 true"),
        ll.replace("i64 44, i1 false", "i64 1028, i1 false"),
        overlap.replace("%s, i64 4\n", "%s, i64 -4\n"),
    ] {
        assert!(crate::native::emit_vulkan_spirv(&invalid).unwrap_err().contains("memmove"));
    }
}

#[test]
fn memmove_preserves_the_device_source_offset_before_indexed_reads() {
    let ll = include_str!("../../tests/fixtures/block-memory/q07.ll");
    check_device_move(ll, 15, 0, 5);
    let shifted = ll.replace("%a, i64 60", "%a, i64 16");
    check_device_move(&shifted, 4, 0, 5);
    let backwards = ll.replace("%a, i64 60", "%s, i64 4");
    check_device_move(&backwards, 1, 0, 5);
}

#[test]
fn memmove_packed_bytes_before_vector_and_halfword_reads() {
    let ll = include_str!("../../tests/fixtures/block-memory/q12.ll");
    check_device_move(ll, 3, 0, 3);
    let unaligned = ll.replace("%a, i64 12", "%s, i64 1")
        .replace("align 4 dereferenceable(12)", "align 1 dereferenceable(11)")
        .replace("i64 12, i1 false", "i64 11, i1 false");
    let m = memory_module(&unaligned);
    let defs = memory_defs(&m);
    let reads: Vec<_> = m.all_inst_iter().take_while(|i| i.class.opcode != Op::AtomicAnd)
        .filter(|i| i.class.opcode == Op::CompositeExtract)
        .map(|i| extracted_byte_offset(&defs, i)).collect();
    assert_eq!(reads, (1..12).collect::<Vec<_>>());
    assert_eq!(m.all_inst_iter().filter(|i| i.class.opcode == Op::AtomicOr).count(), 11);
}

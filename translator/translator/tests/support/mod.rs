//! Shared fixture discovery and CPU execution for integration tests.
#![allow(dead_code)] // Each integration test compiles its own subset of these helpers.

use std::collections::{BTreeSet, HashMap};
use std::path::{Path, PathBuf};

pub fn public_fixtures() -> Vec<PathBuf> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));
    let public = root.join("validation/fixtures/public");
    let mut dirs = vec![public.clone(), root.join("tests/fixtures"), root.join("src")];
    let mut paths = BTreeSet::new();
    while let Some(dir) = dirs.pop() {
        let in_fixtures = dir.strip_prefix(root).unwrap().iter().any(|part| part == "fixtures");
        let entries = std::fs::read_dir(&dir)
            .unwrap_or_else(|error| panic!("read {}: {error}", dir.display()));
        for entry in entries {
            let entry = entry.unwrap();
            let kind = entry.file_type().unwrap();
            let path = entry.path();
            if kind.is_dir() && dir != public {
                dirs.push(path);
            } else if in_fixtures && kind.is_file() && path.extension().is_some_and(|ext| ext == "ll") {
                paths.insert(path);
            }
        }
    }
    paths.into_iter().collect()
}

#[derive(Clone, Debug, PartialEq)]
pub enum Val {
    Int(u64),
    Float(f32),
    Bool(bool),
    List(Vec<Val>),
    /// A variable and the indices into it.
    Pointer(String, Vec<u64>),
    /// A resource, or a lane sampled from one, by name.
    Named(String),
    Undef,
}
use Val::*;

impl Val {
    pub fn int(&self) -> u64 {
        match self {
            Int(v) => *v,
            other => panic!("{other:?} is not an integer"),
        }
    }
    pub fn float(&self) -> f32 {
        match self {
            Float(v) => *v,
            other => panic!("{other:?} is not a float"),
        }
    }
    pub fn list(&self) -> &[Val] {
        match self {
            List(v) => v,
            other => panic!("{other:?} has no parts"),
        }
    }
    fn part(&self, path: &[u64]) -> Val {
        path.iter().fold(self.clone(), |v, &i| if v == Undef { Undef } else { v.list()[i as usize].clone() })
    }
}

thread_local! {
    /// The members of the push constant block, by number.
    pub static PUSH: std::cell::RefCell<Vec<u64>> = const { std::cell::RefCell::new(Vec::new()) };
}

/// `input` gives the value behind an input decoration ("Location 1", "BuiltIn GlobalInvocationId"), `read` the value behind a
/// descriptor (set, binding, indices). Push constants read as `PUSH` says, else as zero. Returned are the stores to descriptors and to outputs:
/// (binding or location, indices, value).
pub fn run(
    asm: &str,
    input: &dyn Fn(&str) -> Val,
    read: &dyn Fn(u32, u32, &[u64]) -> Val,
) -> Vec<(u32, Vec<u64>, Val)> {
    let mut deco: HashMap<(&str, &str), Vec<&str>> = HashMap::new();
    let mut global: HashMap<&str, Vec<&str>> = HashMap::new();
    let mut blocks: HashMap<&str, Vec<(Option<&str>, Vec<&str>)>> = HashMap::new();
    let mut block: Option<&str> = None;
    let mut entry = None;
    for line in asm.lines().filter(|l| !l.starts_with(';')) {
        let mut words: Vec<&str> = line.split_whitespace().collect();
        let result = (words.get(1) == Some(&"=")).then(|| {
            let r = words[0];
            words.drain(..2);
            r
        });
        match (words.first().copied(), result) {
            (Some("OpDecorate"), _) => {
                deco.insert((words[1], words[2]), words[3..].to_vec());
            }
            (Some("OpLabel"), Some(r)) => {
                entry.get_or_insert(r);
                block = Some(r);
                blocks.insert(r, vec![]);
            }
            (Some(_), _) if block.is_some() => blocks.get_mut(block.unwrap()).unwrap().push((result, words)),
            (Some(_), Some(r)) => {
                global.insert(r, words);
            }
            _ => {}
        }
    }
    let number = |var: &str, name: &str| deco.get(&(var, name)).map(|w| w[0].parse::<u32>().unwrap());
    let is_float = |ty: &str| global[ty][0] == "OpTypeFloat";
    // the bits an integer result keeps
    let mask = |ty: &str| if global[ty][..2] == ["OpTypeInt", "64"] { u64::MAX } else { u64::from(u32::MAX) };
    fn constant(global: &HashMap<&str, Vec<&str>>, id: &str) -> Val {
        let w = global.get(id).unwrap_or_else(|| panic!("{id} has no value"));
        match w[0] {
            "OpConstant" | "OpSpecConstant" if global[w[1]][0] == "OpTypeFloat" => Float(w[2].parse().unwrap()),
            "OpConstant" | "OpSpecConstant" => Int(w[2].parse().unwrap()),
            "OpConstantNull" if global[w[1]][0] == "OpTypeInt" => Int(0),
            "OpConstantTrue" => Bool(true),
            "OpConstantFalse" => Bool(false),
            "OpConstantComposite" => List(w[2..].iter().map(|c| constant(global, c)).collect()),
            "OpUndef" => undef(global, w[1]),
            "OpVariable" => Pointer(id.to_string(), vec![]),
            other => panic!("{id} = {other} is not a value this knows"),
        }
    }
    fn undef(global: &HashMap<&str, Vec<&str>>, ty: &str) -> Val {
        match global[ty][0] {
            "OpTypeVector" => List(vec![undef(global, global[ty][1]); global[ty][2].parse().unwrap()]),
            "OpTypeStruct" => List(global[ty][1..].iter().map(|m| undef(global, m)).collect()),
            "OpTypeArray" => List(vec![undef(global, global[ty][1]); constant(global, global[ty][2]).int() as usize]),
            _ => Undef,
        }
    }
    let mut values: HashMap<&str, Val> = HashMap::new();
    let mut memory: HashMap<String, Val> = global.iter()
        .filter(|(_, w)| w[0] == "OpVariable" && ["Workgroup", "Private"].contains(&w[2]))
        .map(|(id, w)| (id.to_string(), w.get(3).map_or_else(|| undef(&global, global[w[1]][2]), |init| constant(&global, init))))
        .collect();
    let mut stores = Vec::new();
    let (mut at, mut from) = (entry.expect("an entry block"), "");
    'block: loop {
        let get = |values: &HashMap<&str, Val>, id: &str| values.get(id).cloned().unwrap_or_else(|| constant(&global, id));
        let phis: Vec<_> = blocks[at].iter().filter(|(_, w)| w[0] == "OpPhi")
            .map(|(r, w)| (r.unwrap(), get(&values, w[2..].chunks(2).find(|c| c[1] == from).expect("an edge")[0])))
            .collect();
        values.extend(phis);
        for (result, w) in &blocks[at] {
            let v = |i: usize| get(&values, w[i]);
            let int = |i: usize| v(i).int();
            let lanes = |f: &dyn Fn(f32, f32) -> f32| match (v(2), v(3)) {
                (List(a), List(b)) => List(a.iter().zip(&b).map(|(a, b)| match (a, b) {
                    (Undef, _) | (_, Undef) => Undef,
                    _ => Float(f(a.float(), b.float())),
                }).collect()),
                (a, b) => Float(f(a.float(), b.float())),
            };
            let indices = |from: usize| w[from..].iter().map(|i| i.parse::<u64>().unwrap()).collect::<Vec<_>>();
            let value = match w[0] {
                "OpPhi" | "OpSelectionMerge" | "OpLoopMerge" => continue,
                "OpBranch" => {
                    (from, at) = (at, w[1]);
                    continue 'block;
                }
                "OpBranchConditional" => {
                    (from, at) = (at, if v(1) == Bool(true) { w[2] } else { w[3] });
                    continue 'block;
                }
                "OpReturn" => return stores,
                "OpVariable" => {
                    let var = result.unwrap().to_string();
                    memory.insert(var.clone(), undef(&global, global[w[1]][2]));
                    Pointer(var, vec![])
                }
                "OpAccessChain" | "OpInBoundsAccessChain" => {
                    let Pointer(var, mut path) = v(2) else { panic!("a chain on a value") };
                    path.extend((3..w.len()).map(int));
                    Pointer(var, path)
                }
                "OpLoad" => {
                    let Pointer(var, path) = v(2) else { panic!("a load from a value") };
                    match global.get(var.as_str()).map(|g| g[2]) {
                        Some("Input") => {
                            let kind = ["BuiltIn", "Location"].iter().find_map(|k| deco.get(&(var.as_str(), *k)).map(|d| format!("{k} {}", d[0])));
                            input(&kind.expect("a decorated input")).part(&path)
                        }
                        Some("PushConstant") => Int(PUSH.with(|p| p.borrow().get(path[0] as usize).copied().unwrap_or(0))),
                        Some("Workgroup" | "Private") => memory[&var].part(&path),
                        Some(_) => read(number(&var, "DescriptorSet").unwrap(), number(&var, "Binding").unwrap(), &path),
                        None => memory.get(&var).cloned().unwrap_or(Undef).part(&path),
                    }
                }
                "OpStore" => {
                    let Pointer(var, path) = v(1) else { panic!("a store to a value") };
                    match number(&var, "Binding").or_else(|| number(&var, "Location")) {
                        Some(place) => stores.push((place, path, v(2))),
                        None => {
                            let mut dest = memory.get_mut(&var).expect("a local variable");
                            for index in path {
                                let List(fields) = dest else { panic!("a store into a scalar") };
                                dest = &mut fields[index as usize];
                            }
                            *dest = v(2);
                        }
                    }
                    continue;
                }
                "OpUndef" => undef(&global, w[1]),
                "OpCompositeConstruct" => List((2..w.len()).flat_map(|i| match (global[w[1]][0], v(i)) {
                    ("OpTypeVector", List(parts)) => parts,
                    (_, one) => vec![one],
                }).collect()),
                "OpCompositeExtract" => v(2).part(&indices(3)),
                "OpCompositeInsert" => {
                    let List(mut parts) = v(3) else { panic!("an insert into a scalar") };
                    let [place] = indices(4)[..] else { panic!("an insert at depth") };
                    parts[place as usize] = v(2);
                    List(parts)
                }
                "OpVectorShuffle" => {
                    let all = [v(2).list(), v(3).list()].concat();
                    List(indices(4).iter().map(|&i| all.get(i as usize).cloned().unwrap_or(Undef)).collect())
                }
                "OpCopyObject" => v(2),
                "OpExtInst" if w[3] == "UMin" => Int(int(4).min(int(5))),
                "OpIAdd" => match (v(2), v(3)) {
                    (Named(a), Named(b)) => Named(format!("{a} + {b}")),
                    (a, b) => Int(a.int().wrapping_add(b.int()) & mask(w[1])),
                },
                "OpISub" => Int(int(2).wrapping_sub(int(3)) & mask(w[1])),
                "OpIMul" => Int(int(2).wrapping_mul(int(3)) & mask(w[1])),
                "OpBitwiseAnd" => Int(int(2) & int(3)),
                "OpBitwiseOr" => Int(int(2) | int(3)),
                "OpBitwiseXor" => Int(int(2) ^ int(3)),
                "OpShiftLeftLogical" | "OpShiftRightLogical" => {
                    assert!(int(3) < 32 && mask(w[1]) == u64::from(u32::MAX), "a shift by {} has no defined value", int(3));
                    Int(if w[0] == "OpShiftLeftLogical" { int(2) << int(3) & mask(w[1]) } else { int(2) >> int(3) })
                }
                "OpBitFieldUExtract" => Int(int(2) >> int(3) & ((1 << int(4)) - 1)),
                "OpUConvert" => Int(int(2) & mask(w[1])),
                "OpBitcast" if is_float(w[1]) => Float(f32::from_bits(int(2) as u32)),
                "OpBitcast" if global[w[1]][0] == "OpTypeInt" => v(2),
                "OpConvertUToF" => Float(int(2) as f32),
                "OpFAdd" => lanes(&|a, b| a + b),
                "OpFMul" => lanes(&|a, b| a * b),
                "OpFDiv" => lanes(&|a, b| a / b),
                "OpFOrdGreaterThanEqual" => Bool(v(2).float() >= v(3).float()),
                "OpINotEqual" => Bool(int(2) != int(3)),
                "OpIEqual" => Bool(int(2) == int(3)),
                "OpSelect" => if v(2) == Bool(true) { v(3) } else { v(4) },
                "OpImageQuerySizeLod" => {
                    let Named(image) = v(2) else { panic!("expected a named texture") };
                    assert_eq!(int(3), 0);
                    List(vec![Named(format!("{image} width")), Named(format!("{image} height"))])
                }
                "OpSampledImage" => List(vec![v(2), v(3)]),
                "OpImageSampleImplicitLod" => {
                    let (List(pair), at) = (v(2), v(3)) else { panic!("no image and sampler") };
                    let name = |v: &Val| if let Named(n) = v { n.clone() } else { panic!("{v:?} is no resource") };
                    let at: Vec<f32> = at.list().iter().map(Val::float).collect();
                    List((0..4).map(|lane| Named(format!("{} {} {at:?} lane {lane}", name(&pair[0]), name(&pair[1])))).collect())
                }
                other => panic!("this does not run {other}"),
            };
            values.insert(result.unwrap(), value);
        }
        panic!("block {at} has no end");
    }
}

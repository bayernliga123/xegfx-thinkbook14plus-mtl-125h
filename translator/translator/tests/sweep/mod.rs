//! Only integration tests can import the translator by its crate name.
#![allow(dead_code)] // The reflection helpers are used by a subset of the sweeps.

use metal2vulkan::passes::Stage;
use std::collections::HashMap;

// A library can retain other stages with multiple entries alongside the one under test.
pub fn stage_of(source: &str) -> Option<Stage> {
    let mut stages = source.lines().filter_map(|line| {
        let (key, value) = line.split(';').next()?.split_once('=')?;
        let entry = value.trim().strip_prefix("!{")?.strip_suffix('}')?;
        entry.trim().strip_prefix('!')?.parse::<u32>().ok()?;
        match key.trim() {
            "!air.vertex" => Some(Stage::Vertex),
            "!air.fragment" => Some(Stage::Fragment),
            "!air.kernel" => Some(Stage::Kernel),
            _ => None,
        }
    });
    let stage = stages.next()?;
    stages.next().is_none().then_some(stage)
}

pub fn descriptor_locations(text: &str) -> HashMap<String, (u32, u32)> {
    let mut sets = HashMap::new();
    let mut bindings = HashMap::new();
    for line in text.lines() {
        match line.split_whitespace().collect::<Vec<_>>().as_slice() {
            ["OpDecorate", id, "DescriptorSet", value] => {
                sets.insert(*id, value.parse::<u32>().unwrap());
            }
            ["OpDecorate", id, "Binding", value] => {
                bindings.insert(*id, value.parse::<u32>().unwrap());
            }
            _ => {}
        }
    }
    bindings
        .into_iter()
        .map(|(id, binding)| (id.to_string(), (sets[id], binding)))
        .collect()
}

// Read textures use the low word of address-table cell 64 + index. Samplers use the high word.
pub fn heap_texture_reads<'a>(
    text: &'a str,
    locations: &HashMap<String, (u32, u32)>,
) -> Vec<(&'a str, u32, Option<u32>)> {
    use metal2vulkan::reflect::{BINDLESS_HEAP_BINDING, BINDLESS_HEAP_SET, BINDLESS_UTEXEL_BINDING};

    let mut defs = HashMap::new();
    for line in text.lines() {
        let mut words = line.split_whitespace();
        if let (Some(id), Some("=")) = (words.next(), words.next()) {
            defs.insert(id, words.collect::<Vec<_>>());
        }
    }
    let def = |id: &str| defs.get(id).map(Vec::as_slice).unwrap_or_default();
    let constant = |id: &str| match def(id) {
        ["OpConstant", _, value] => value.parse::<u32>().ok(),
        _ => None,
    };
    defs.values()
        .filter_map(|words| {
            let &["OpAccessChain", pointer, heap, slot] = words.as_slice() else {
                return None;
            };
            match locations.get(heap).copied()? {
                (BINDLESS_HEAP_SET, BINDLESS_HEAP_BINDING | BINDLESS_UTEXEL_BINDING) => {}
                _ => return None,
            }
            let &["OpBitwiseAnd", _, word, _] = def(slot) else { return None };
            let load = match def(word) {
                ["OpUConvert", _, wide] => def(wide),
                other => other,
            };
            let &["OpLoad", _, address, ..] = load else { return None };
            let &["OpAccessChain", _, _, _, cell, ..] = def(address) else { return None };
            let (first, count) = match def(cell) {
                ["OpIAdd", _, base, index] => {
                    let &["OpExtInst", _, _, "UMin", _, last] = def(index) else { return None };
                    (constant(base)?, Some(constant(last)?.checked_add(1)?))
                }
                _ => (constant(cell)?, None),
            };
            Some((pointer, first.checked_sub(64)?, count))
        })
        .collect()
}

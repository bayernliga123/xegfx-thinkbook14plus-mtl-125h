# fz.py main.rs: (fuzz machine only) kernels go through the retry chain of wrapper/src/lib.rs translate_one_retrying_dead_code
import sys
p = sys.argv[1]; s = open(p).read()
old = 'repro.effective_stage = Some("kernel".to_string());\n            translate_maybe_reflect(&src, Stage::Kernel, &tmp, want_meta, options)'
assert old in s
s = s.replace(old, old.replace('translate_maybe_reflect(&src, Stage::Kernel, &tmp, want_meta, options)', 'fuzz_chain(&src, &tmp, want_meta, options)'))
s += r'''
fn fuzz_chain(
    src: &str,
    tmp: &Path,
    want_meta: bool,
    options: TransformOptions,
) -> Result<(Vec<u8>, Option<ShaderReflection>), String> {
    let Ok(text) = fs::read_to_string(src) else {
        return translate_maybe_reflect(src, Stage::Kernel, tmp, want_meta, options);
    };
    let path = tmp.join("chain.ll");
    let path = path.to_str().unwrap();
    metal2vulkan::with_parse_cache(|| {
        let written = |ll: &str| {
            fs::write(path, ll).map_err(|e| e.to_string())?;
            translate_maybe_reflect(path, Stage::Kernel, tmp, want_meta, options.clone())
        };
        let translate = |ll: &str| match written(ll) {
            Err(e) if ["pointer merge storage mismatch", "differing structural sources", "pointer placeholder", "missing pointer storage",
                "owned OpFunctionCall argument type disagrees", "owned IAdd operands do not match", "references undefined id"]
                .iter().any(|w| e.contains(w)) => match metal2vulkan::inline_and_forward_object_fields(ll) {
                    Some(inlined) => written(&inlined).map_err(|retry| format!("{e}; retry: {retry}")),
                    None => Err(e),
                },
            r => r,
        };
        let all = |ll: &str| metal2vulkan::chosen_pointer_bda_retry(ll, translate(ll), translate);
        let last = all(&text).or_else(|refusal| {
            if !["pointer placeholder", "from a pointer merge", "pointer nullness is not tracked", "no address was found for"]
                .iter().any(|w| refusal.contains(w)) { return Err(refusal) }
            let inlined = metal2vulkan::inline_and_forward_object_fields(&text);
            metal2vulkan::with_dead_branches_removed(true, || all(inlined.as_deref().unwrap_or(&text))).map_err(|_| refusal)
        });
        metal2vulkan::numbered_pointer_retry(&text, last, translate)
    })
}
'''
import os
if 'pub fn canonical_text' in open(os.path.join(os.path.dirname(p), 'lib.rs')).read():
    s = s.replace('    metal2vulkan::with_parse_cache(|| {\n        let written', '    let text = metal2vulkan::canonical_text(&text).into_owned();\n    metal2vulkan::with_parse_cache(|| {\n        let written')
    assert 'canonical_text(&text)' in s
open(p, 'w').write(s)

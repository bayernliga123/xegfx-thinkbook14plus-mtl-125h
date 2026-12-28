//! A pointer difference against a threadgroup array names the array's address as a constant expression
//! (`sub i64 %p, ptrtoint (ptr addrspace(3) @tg to i64)`), which the typed parse does not carry. It becomes an
//! instruction of its own before the subtraction.

use std::borrow::Cow;

pub(super) fn hoist_threadgroup_ptrtoint(ll: &str) -> Cow<'_, str> {
    const START: &str = "ptrtoint (ptr addrspace(3) ";
    const END: &str = " to i64)";
    if !ll.contains(START) {
        return Cow::Borrowed(ll);
    }
    let mut out = String::with_capacity(ll.len() + 256);
    let mut hoisted = 0usize;
    for line in ll.lines() {
        let mut line = Cow::Borrowed(line);
        while line.starts_with("  %") && line.contains(" = sub ") {
            let Some(at) = line.find(START) else { break };
            let Some(length) = line[at..].find(END) else { break };
            let pointer = &line[at + START.len()..at + length];
            let name = format!("%metal2vulkan.ptrtoint.{hoisted}");
            hoisted += 1;
            out.push_str(&format!("  {name} = ptrtoint ptr addrspace(3) {pointer} to i64\n"));
            line = Cow::Owned(format!("{}{name}{}", &line[..at], &line[at + length + END.len()..]));
        }
        out.push_str(&line);
        out.push('\n');
    }
    Cow::Owned(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_constant_threadgroup_address_in_a_difference_gets_its_own_instruction() {
        let ll = "  %d = sub i64 %a, ptrtoint (ptr addrspace(3) @tg to i64)\n";
        assert_eq!(
            hoist_threadgroup_ptrtoint(ll),
            "  %metal2vulkan.ptrtoint.0 = ptrtoint ptr addrspace(3) @tg to i64\n  %d = sub i64 %a, %metal2vulkan.ptrtoint.0\n"
        );
    }
}

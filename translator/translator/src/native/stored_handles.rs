//! Texture handles that the compiler keeps as numbers.
use crate::fxhash::HashMap;

/// `%n = ptrtoint ptr addrspace(1) %t to i64` and `store i64 %n, ptr %slot`: the compiler keeps a handle that it stores
/// twice as one number. The same bits stored as the pointer itself, which the passes for local memory follow.
pub(crate) fn store_numbers_as_pointers(san_ll: &str) -> Option<String> {
    let mut numbers = HashMap::<&str, &str>::default();
    let mut out = String::with_capacity(san_ll.len() + 256);
    let mut changed = false;
    for line in san_ll.split_inclusive('\n') {
        let code = line.trim_start();
        if line.starts_with("define ") {
            numbers.clear();
        } else if let Some((name, rest)) = code.split_once(" = ptrtoint ptr addrspace(1) ") {
            if let Some((pointer, _)) = rest.split_once(" to i64") {
                numbers.insert(name, pointer);
            }
        } else if let Some((number, slot)) = code.strip_prefix("store i64 ").and_then(|rest| rest.split_once(", ptr %")) {
            if let Some(pointer) = numbers.get(number) {
                changed = true;
                let indent = &line[..line.len() - code.len()];
                out.extend([indent, "store ptr addrspace(1) ", pointer, ", ptr %", slot]);
                continue;
            }
        }
        out.push_str(line);
    }
    changed.then_some(out)
}

#[cfg(test)]
mod tests {
    #[test]
    fn a_stored_number_that_is_a_pointer_is_stored_as_the_pointer() {
        let ll = "define void @k(ptr addrspace(1) %t, i64 %x) {\n  %n = ptrtoint ptr addrspace(1) %t to i64\n  store i64 %n, ptr %a, align 8\n  store i64 %n, ptr addrspace(1) %b, align 8\n  store i64 %x, ptr %a, align 8\n}\n";
        let want = ll.replace("store i64 %n, ptr %a", "store ptr addrspace(1) %t, ptr %a");
        assert_eq!(super::store_numbers_as_pointers(ll), Some(want.clone()));
        assert_eq!(super::store_numbers_as_pointers(&want), None);
    }
}

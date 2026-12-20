// Stateless kernels shared by Dart FFI and the browser Worker.
// UTF-16 matches Dart, JS, Flutter selections and re_editor offsets.
mod document;
mod json;

fn push(out: &mut Vec<u16>, value: usize) {
    out.push(value as u16);
    out.push((value >> 16) as u16);
}

fn chunks(text: &[u16]) -> Vec<u16> {
    let mut out = Vec::new();
    let mut start = 0;
    while start < text.len() {
        let mut end = (start + 4096).min(text.len());
        if end < text.len() {
            if let Some(last) = text[start..end].iter().rposition(|&c| c == 10) {
                end = start + last + 1;
            }
            if (0xd800..=0xdbff).contains(&text[end - 1])
                || (text[end - 1] == 13 && text[end] == 10)
            {
                end -= 1
            }
        }
        push(&mut out, end);
        start = end;
    }
    out
}

// Linear time even on an adversarial repeated prefix. Matches never overlap.
fn find(text: &[u16], q: &[u16]) -> Option<Vec<u16>> {
    if q.is_empty() || q.len() > text.len() {
        return Some(vec![]);
    }
    let mut prefix = vec![0; q.len()];
    let mut j = 0;
    for i in 1..q.len() {
        while j > 0 && q[i] != q[j] {
            j = prefix[j - 1]
        }
        if q[i] == q[j] {
            j += 1
        }
        prefix[i] = j;
    }
    let mut out = Vec::new();
    j = 0;
    for (i, &c) in text.iter().enumerate() {
        while j > 0 && c != q[j] {
            j = prefix[j - 1]
        }
        if c == q[j] {
            j += 1
        }
        if j == q.len() {
            push(&mut out, i + 1 - j);
            j = 0;
        }
    }
    Some(out)
}

fn rank(labels: &[u16], q: &[u16]) -> Vec<u16> {
    let mut buckets = std::collections::BTreeMap::<u64, Vec<usize>>::new();
    for (id, label) in labels.split(|&c| c == 0).enumerate() {
        let (mut j, mut score, mut streak) = (0, 0u64, 0);
        for (i, &c) in label.iter().enumerate() {
            if j == q.len() {
                break;
            }
            if c == q[j] {
                score += 1 + streak;
                if i == 0 || matches!(label[i - 1], 32 | 47 | 95 | 45 | 46) {
                    score += 2
                }
                streak += 1;
                j += 1;
            } else {
                streak = 0
            }
        }
        if j == q.len() {
            buckets.entry(score).or_default().push(id)
        }
    }
    let mut out = Vec::new();
    for id in buckets.into_values().rev().flatten() {
        push(&mut out, id)
    }
    out
}

fn lines(s: &[u16]) -> Vec<&[u16]> {
    if s.is_empty() {
        return vec![];
    }
    s.strip_suffix(&[10])
        .unwrap_or(s)
        .split(|&c| c == 10)
        .collect()
}

// Exact, deletion-first tie breaking matches LineDiff. Return just the edit
// instructions. The two original strings stay with the caller.
fn diff(a: &[u16], b: &[u16]) -> Option<Vec<u16>> {
    let (a, b) = (lines(a), lines(b));
    let same = a.iter().zip(&b).take_while(|(x, y)| x == y).count();
    let (a, b) = (&a[same..], &b[same..]);
    let (n, m) = (a.len(), b.len());
    let mut out = vec![0; same];
    if n != 0 && m != 0 {
        let w = m + 1;
        let cells = (n + 1).checked_mul(w)?;
        if cells > 1_000_000 {
            return None;
        }
        let mut table = vec![0u32; cells];
        for i in (0..n).rev() {
            for j in (0..m).rev() {
                let k = i * w + j;
                table[k] = if a[i] == b[j] {
                    table[k + w + 1] + 1
                } else {
                    table[k + w].max(table[k + 1])
                };
            }
        }
        let (mut i, mut j) = (0, 0);
        while i < n && j < m {
            let k = i * w + j;
            if a[i] == b[j] {
                out.push(0);
                i += 1;
                j += 1
            } else if table[k + w] >= table[k + 1] {
                out.push(2);
                i += 1
            } else {
                out.push(1);
                j += 1
            }
        }
        out.resize(out.len() + n - i, 2);
        out.resize(out.len() + m - j, 1);
    } else {
        out.resize(out.len() + n, 2);
        out.resize(out.len() + m, 1);
    }
    Some(out)
}

// Reduce repetitive request bodies before EnvironmentResolver runs. Preserve
// complete candidate tokens in wire order, including whitespace. Dart still
// decides which names resolve, including dynamic variables and header keys.
fn variable_tokens(input: &[u16]) -> Option<Vec<u16>> {
    let mut unique = std::collections::BTreeSet::new();
    let mut tokens = Vec::new();
    let mut i = 2;
    while i < input.len() {
        if input[i - 2] != 123 || input[i - 1] != 123 || matches!(input[i], 123 | 125) {
            i += 1;
            continue;
        }
        let start = i - 2;
        while i < input.len() && !matches!(input[i], 123 | 125) {
            i += 1;
        }
        if input.get(i..i + 2) == Some(&[125, 125]) {
            i += 2;
            let token = &input[start..i];
            if unique.insert(token) {
                // Bound the follow-up scan on the UI isolate. The reference
                // collector handles high-cardinality inputs on a worker.
                if tokens.len() + token.len() > 16 * 1024 {
                    return None;
                }
                tokens.extend_from_slice(token);
            }
        }
    }
    Some(tokens)
}

fn execute(op: u32, input: &[u16], split: usize) -> Option<Vec<u16>> {
    if split > input.len() {
        return None;
    }
    let (a, b) = input.split_at(split);
    match op {
        1 | 2 => json::format(input, op == 1),
        3 => Some(chunks(input)),
        4 => find(a, b),
        5 => Some(rank(a, b)),
        6 => diff(a, b),
        7 => document::index(input),
        12 => variable_tokens(input),
        // A positive result is sufficient. Invalid and template-bearing
        // documents go to Dart for localized diagnostics and exact offsets.
        11 => json::format(input, false).map(|_| vec![1, 0]),
        _ => None,
    }
}

#[no_mangle]
pub extern "C" fn gm_alloc(len: usize) -> *mut u16 {
    if len > 64 * 1024 * 1024 {
        return std::ptr::null_mut();
    }
    Box::into_raw(vec![0u16; len].into_boxed_slice()).cast()
}

/// # Safety
/// Pass a live allocation of exactly len units from gm_alloc or gm_process once.
#[no_mangle]
pub unsafe extern "C" fn gm_free(ptr: *mut u16, len: usize) {
    if !ptr.is_null() {
        drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, len)))
    }
}

/// # Safety
/// Input must reference len UTF-16 units until return. Release the returned
/// buffer (two length words plus payload) with gm_free. Null requests fallback.
#[no_mangle]
pub unsafe extern "C" fn gm_process(
    op: u32,
    ptr: *const u16,
    len: usize,
    split: usize,
) -> *mut u16 {
    if ptr.is_null() || len > 64 * 1024 * 1024 {
        return std::ptr::null_mut();
    }
    let input = std::slice::from_raw_parts(ptr, len);
    if let Some(mut payload) = execute(op, input, split) {
        let n = payload.len();
        payload.resize(n + 2, 0);
        payload.copy_within(0..n, 2);
        payload[0] = n as u16;
        payload[1] = (n >> 16) as u16;
        Box::into_raw(payload.into_boxed_slice()).cast()
    } else {
        std::ptr::null_mut()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn u(s: &str) -> Vec<u16> {
        s.encode_utf16().collect()
    }
    #[test]
    fn syntax() {
        let src = r#"{"é":[1e999,-0,9223372036854775809,"\uD83D\uDE00",null,false],"é":{}}"#;
        let pretty = json::format(&u(src), true).unwrap();
        assert_eq!(json::format(&pretty, false).unwrap(), u(src));
        for s in [
            "[01]",
            "[true,]",
            "[1.]",
            "[1e]",
            "{a:1}",
            r#"["\q"]"#,
            "{}[]",
            "[+1]",
            "[null false]",
        ] {
            assert_eq!(json::format(&u(s), true), None, "{s}");
        }
    }
    #[test]
    fn variable_reduction() {
        let text = "{{}}{{{x}}{{x}} {{ 🚀 }}{{broken{{y}} {{ }} {{x}} {{z}";
        assert_eq!(
            variable_tokens(&u(text)).unwrap(),
            u("{{x}}{{ 🚀 }}{{y}}{{ }}")
        );
        assert_eq!(
            variable_tokens(&u(&"{{x}}".repeat(40000))).unwrap(),
            u("{{x}}")
        );
        assert_eq!(
            variable_tokens(&u(&("{{".to_string() + &"x".repeat(20000) + "}}"))),
            None
        );
    }
    #[test]
    fn offsets() {
        assert_eq!(find(&u("🚀aaaaa"), &u("aa")).unwrap(), [2, 0, 4, 0]);
        assert_eq!(chunks(&u(&("x".repeat(4095) + "🚀"))), [4095, 0, 4097, 0]);
        assert_eq!(rank(&u("abc\0a_b\0ab"), &u("ab")), [1, 0, 0, 0, 2, 0]);
    }
    #[test]
    fn edits() {
        assert_eq!(diff(&u("a\nb\n"), &u("b\na")).unwrap(), [2, 0, 1]);
        assert_eq!(diff(&u(&"a\n".repeat(1000)), &u(&"b\n".repeat(1000))), None);
    }
}

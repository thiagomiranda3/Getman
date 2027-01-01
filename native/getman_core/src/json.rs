// Strict JSON grammar over UTF-16. Copy scalars from the original source so
// escaped strings, duplicate keys, exponent spelling and large integers survive.
struct Writer<'a, const WRITE: bool> {
    src: &'a [u16],
    pos: usize,
    out: Vec<u16>,
    pretty: bool,
    emit_limit: usize,
    unwritten: usize,
}
const MAX: usize = 64 * 1024 * 1024;
// Bound speculative output independently of the final result budget.
// Larger documents pay for measurement before any output is allocated.
const STAGING_UNITS: usize = 16 * 1024 * 1024;
impl<'a, const WRITE: bool> Writer<'a, WRITE> {
    fn peek(&self) -> u8 {
        self.src
            .get(self.pos)
            .and_then(|&c| u8::try_from(c).ok())
            .unwrap_or(255)
    }
    fn ws(&mut self) {
        // Whitespace is the same four ASCII units inside UTF-16.
        while matches!(self.src.get(self.pos), Some(9 | 10 | 13 | 32)) {
            self.pos += 1;
        }
    }
    fn next(&mut self, c: u8) -> bool {
        if self.peek() != c {
            return false;
        }
        self.pos += 1;
        true
    }
    fn units(&self) -> usize {
        self.out.len() + self.unwritten
    }

    // Keep validating after the first pass runs out of space. Only a
    // complete document may ask for a second pass with a larger buffer.
    fn advance(&mut self, units: usize) -> Option<bool> {
        if WRITE && self.out.len() + units <= self.emit_limit {
            return Some(true);
        }
        // Once a token does not fit, every subsequent token is counted
        // only. The retained output must remain one contiguous prefix.
        self.emit_limit = 0;
        self.unwritten += units;
        (self.units() <= MAX).then_some(false)
    }

    fn put(&mut self, c: u16) -> Option<()> {
        if self.advance(1)? {
            self.out.push(c);
        }
        Some(())
    }

    fn copy_scalar(&mut self, start: usize) -> Option<()> {
        if self.advance(self.pos - start)? {
            self.out.extend_from_slice(&self.src[start..self.pos]);
        }
        Some(())
    }

    fn indent(&mut self, depth: usize) -> Option<()> {
        if self.pretty && self.advance(1 + depth * 4)? {
            self.out.push(10);
            self.out.resize(self.out.len() + depth * 4, 32);
        }
        Some(())
    }

    fn quoted(&mut self) -> Option<()> {
        if !self.next(b'"') {
            return None;
        }
        loop {
            let c = *self.src.get(self.pos)?;
            self.pos += 1;
            match c {
                0..=31 => return None,
                34 => return Some(()),
                92 => {
                    if self.next(b'u') {
                        for _ in 0..4 {
                            if !self.peek().is_ascii_hexdigit() {
                                return None;
                            }
                            self.pos += 1;
                        }
                    } else {
                        if !b"\"\\/bfnrt".contains(&self.peek()) {
                            return None;
                        }
                        self.pos += 1;
                    }
                }
                _ => {}
            }
        }
    }
    fn digits(&mut self) -> Option<()> {
        let start = self.pos;
        while self.peek().is_ascii_digit() {
            self.pos += 1
        }
        (self.pos > start).then_some(())
    }
    fn number(&mut self) -> Option<()> {
        self.next(b'-');
        if !self.next(b'0') {
            self.digits()?
        }
        if self.next(b'.') {
            self.digits()?
        }
        if self.next(b'e') || self.next(b'E') {
            if !self.next(b'+') {
                self.next(b'-');
            }
            self.digits()?;
        }
        Some(())
    }
    fn value(&mut self, depth: usize) -> Option<()> {
        if depth > 256 {
            return None;
        }
        let start = self.pos;
        let c = self.peek();
        match c {
            b'{' | b'[' => {
                let close = if c == b'{' { b'}' } else { b']' };
                self.pos += 1;
                self.put(c as u16)?;
                self.ws();
                if !self.next(close) {
                    loop {
                        self.indent(depth + 1)?;
                        if c == b'{' {
                            let key = self.pos;
                            self.quoted()?;
                            self.copy_scalar(key)?;
                            self.ws();
                            if !self.next(b':') {
                                return None;
                            }
                            self.put(58)?;
                            if self.pretty {
                                self.put(32)?
                            }
                            self.ws();
                        }
                        self.value(depth + 1)?;
                        self.ws();
                        if self.next(close) {
                            break;
                        }
                        if !self.next(b',') {
                            return None;
                        }
                        self.put(44)?;
                        self.ws();
                    }
                    self.indent(depth)?;
                }
                self.put(close as u16)?;
                return Some(());
            }
            b'"' => self.quoted()?,
            b't' | b'f' | b'n' => {
                let word: &[u8] = match c {
                    b't' => b"true",
                    b'f' => b"false",
                    _ => b"null",
                };
                for &ch in word {
                    if !self.next(ch) {
                        return None;
                    }
                }
            }
            _ => self.number()?,
        }
        self.copy_scalar(start)?;
        Some(())
    }

    fn scan(&mut self, emit_limit: usize) -> Option<()> {
        if self.src.len() > MAX {
            return None;
        }
        self.pos = 0;
        self.unwritten = 0;
        self.emit_limit = emit_limit;
        self.out.clear();
        self.ws();
        self.value(0)?;
        self.ws();
        (self.pos == self.src.len()).then_some(())
    }

    fn new(src: &'a [u16], pretty: bool) -> Self {
        Writer {
            src,
            pos: 0,
            out: Vec::new(),
            pretty,
            emit_limit: 0,
            unwritten: 0,
        }
    }
}

pub fn validate(src: &[u16]) -> Option<()> {
    Writer::<false>::new(src, false).scan(0)
}

pub fn format(src: &[u16], pretty: bool) -> Option<Vec<u16>> {
    if src.len() > MAX {
        return None;
    }
    // A flat array of digits grows about 3.5x. Allow ordinary responses
    // to finish in one pass. Avoid speculative allocation on huge inputs.
    let limit = if src.len() > STAGING_UNITS {
        0
    } else {
        (src.len() * 4).clamp(4096, STAGING_UNITS)
    };
    let mut w = Writer::<true>::new(src, pretty);
    if limit != 0 {
        w.out.try_reserve_exact(src.len() + 32).ok()?;
    }
    w.scan(limit)?;

    if w.unwritten != 0 {
        // Indentation can expand a small input hundreds of times over.
        // Reserve exactly the known size plus the two length words written
        // by gm_process. A trailing error never reaches this allocation.
        let size = w.units();
        w.out.clear();
        w.out.try_reserve_exact(size + 2).ok()?;
        w.scan(size)?;
        debug_assert_eq!(w.out.len(), size);
    }
    Some(w.out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn nested(depth: usize, leaf: &str) -> Vec<u16> {
        ["[".repeat(depth), leaf.to_string(), "]".repeat(depth)]
            .concat()
            .encode_utf16()
            .collect()
    }

    #[test]
    fn a_late_small_token_cannot_extend_a_partial_prefix() {
        let src: Vec<_> = r#"[1,"longer than the remaining space",0]"#.encode_utf16().collect();
        let mut w = Writer::<true>::new(&src, false);
        w.scan(5).unwrap();
        assert_eq!(w.out, src[..3]);
        assert_eq!(w.units(), src.len());
        w.scan(0).unwrap();
        assert!(w.out.is_empty());
        assert_eq!(w.units(), src.len());
        w.scan(src.len()).unwrap();
        assert_eq!(w.out, src);
        assert_eq!(w.unwritten, 0);
    }

    #[test]
    fn closing_delimiter_counts_towards_the_limit() {
        // Match json_utils_test.dart. At depth 256 the first leaf adds
        // 4*256*257 units of structure. Each additional sibling adds 1027.
        let room = MAX - 4 * 256 * 257 - 4; // "🍐" occupies four UTF-16 units.
        for extra in [0, 1] {
            let leaf = format!(
                "\"🍐{}\"{}",
                "x".repeat(room % 1027 + extra),
                ",0".repeat(room / 1027)
            );
            let src = nested(256, &leaf);
            let mut probe = Writer::<false>::new(&src, true);
            assert_eq!(probe.scan(0).is_some(), extra == 0);
            assert_eq!(probe.units(), MAX + extra);
            assert_eq!(probe.out.capacity(), 0);
            if extra == 1 {
                assert_eq!(format(&src, true), None);
            }
        }
    }

    #[test]
    fn expansion_replays_only_complete_documents_and_keeps_spelling() {
        let leaf = r#"{"n":1e+999,"n":-0,"v":"\u00a0🍐"}"#;
        let mut src = nested(128, leaf);
        let limit = src.len() * 4;
        let mut counter = Writer::<true>::new(&src, true);
        assert!(counter.scan(limit).is_some());
        assert!(counter.units() > limit);
        assert!(counter.out.len() <= limit);
        let pretty = format(&src, true).unwrap();
        assert!(pretty.len() > limit);
        assert_eq!(format(&pretty, false).unwrap(), src);
        assert_eq!(validate(&src), Some(()));
        src.push(b'!' as u16);
        assert_eq!(format(&src, true), None);
        assert_eq!(validate(&src), None);
    }

    #[test]
    fn an_error_after_large_indentation_keeps_only_the_staged_prefix() {
        let mut src = nested(255, &format!("0{}", ",0".repeat(16000)));
        src.push(b'!' as u16);
        let limit = src.len() * 4;
        let mut counter = Writer::<true>::new(&src, true);
        assert!(counter.scan(limit).is_none());
        assert!(counter.units() > limit);
        assert!(counter.out.len() <= limit);
        assert_eq!(validate(&src), None);
    }
}

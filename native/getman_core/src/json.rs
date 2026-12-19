// Strict JSON grammar over UTF-16. Copy scalars from the original source so
// escaped strings, duplicate keys, exponent spelling and large integers survive.
struct Writer<'a> {
    src: &'a [u16],
    pos: usize,
    out: Vec<u16>,
    pretty: bool,
}
const MAX: usize = 64 * 1024 * 1024;
impl Writer<'_> {
    fn peek(&self) -> u8 {
        self.src
            .get(self.pos)
            .and_then(|&c| u8::try_from(c).ok())
            .unwrap_or(255)
    }
    fn ws(&mut self) {
        while matches!(self.peek(), b' ' | b'\t' | b'\r' | b'\n') {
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
    fn indent(&mut self, depth: usize) -> Option<()> {
        if self.pretty {
            let len = self.out.len() + 1 + depth * 4;
            if len > MAX {
                return None;
            }
            self.out.push(10);
            self.out.resize(len, 32);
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
        if depth > 256 || self.out.len() > MAX {
            return None;
        }
        let start = self.pos;
        let c = self.peek();
        match c {
            b'{' | b'[' => {
                let close = if c == b'{' { b'}' } else { b']' };
                self.pos += 1;
                self.out.push(c as u16);
                self.ws();
                if !self.next(close) {
                    loop {
                        self.indent(depth + 1)?;
                        if c == b'{' {
                            let key = self.pos;
                            self.quoted()?;
                            self.out.extend_from_slice(&self.src[key..self.pos]);
                            self.ws();
                            if !self.next(b':') {
                                return None;
                            }
                            self.out.push(58);
                            if self.pretty {
                                self.out.push(32)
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
                        self.out.push(44);
                        self.ws();
                    }
                    self.indent(depth)?;
                }
                self.out.push(close as u16);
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
        if self.out.len() + self.pos - start > MAX {
            return None;
        }
        self.out.extend_from_slice(&self.src[start..self.pos]);
        Some(())
    }
}
pub fn format(src: &[u16], pretty: bool) -> Option<Vec<u16>> {
    let mut w = Writer {
        src,
        pos: 0,
        out: Vec::with_capacity(src.len()),
        pretty,
    };
    w.ws();
    w.value(0)?;
    w.ws();
    (w.pos == src.len()).then_some(w.out)
}

// A compact, read-only starting document for the copy-on-write editor.
// [line count, start + token offset per line, terminal boundary, tokens].
// Tokens are relative UTF-16 end offsets shifted by three bits plus scope.
use super::push;

fn scan(line: &[u16], tokens: &mut Vec<u16>) -> Option<()> {
    if line.len() > 8192 || tokens.len() >= 4_000_000 {
        return None;
    }
    let mut i = 0;
    while i < line.len() {
        let kind = match line[i] {
            9 | 32 => {
                while matches!(line.get(i), Some(9 | 32)) {
                    i += 1
                }
                0
            }
            34 => {
                i += 1;
                loop {
                    let ch = *line.get(i)?;
                    i += 1;
                    if ch == 34 {
                        break;
                    }
                    if ch == 92 {
                        i += 1
                    }
                }
                if line[i..].iter().find(|&&c| c != 9 && c != 32) == Some(&58) {
                    1
                } else {
                    2
                }
            }
            45 | 48..=57 => {
                i += 1;
                while matches!(line.get(i), Some(48..=57 | 43 | 45 | 46 | 69 | 101)) {
                    i += 1
                }
                3
            }
            116 | 102 | 110 => {
                let literal: &[u8] = match line[i] {
                    116 => b"true",
                    102 => b"false",
                    _ => b"null",
                };
                for &ch in literal {
                    if *line.get(i)? != ch as u16 {
                        return None;
                    }
                    i += 1;
                }
                4
            }
            123 | 125 | 91 | 93 | 44 | 58 => {
                i += 1;
                5
            }
            _ => return None,
        };
        push(tokens, i << 3 | kind);
    }
    Some(())
}

pub fn index(input: &[u16]) -> Option<Vec<u16>> {
    let mut pages = vec![0, 0];
    let mut tokens = Vec::new();
    let mut start = 0;
    let mut i = 0;
    loop {
        if i == input.len() || matches!(input[i], 10 | 13) {
            push(&mut pages, start);
            let pos = tokens.len();
            push(&mut pages, pos / 2);
            if scan(&input[start..i], &mut tokens).is_none() {
                tokens.truncate(pos)
            }
            if i == input.len() {
                break;
            }
            if input[i] == 13 && input.get(i + 1) == Some(&10) {
                i += 1
            }
            start = i + 1;
            if pages.len() > 8_000_000 {
                return None;
            }
        }
        i += 1;
    }
    let count = (pages.len() - 2) / 4;
    pages[0] = count as u16;
    pages[1] = (count >> 16) as u16;
    push(&mut pages, input.len());
    push(&mut pages, tokens.len() / 2);
    pages.extend(tokens);
    Some(pages)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn scopes_and_mixed_endings() {
        let src: Vec<u16> = "\"k\": true\r\nx\r[]\n".encode_utf16().collect();
        let words = index(&src).unwrap();
        let values: Vec<usize> = words
            .as_chunks::<2>()
            .0
            .iter()
            .map(|w| w[0] as usize + ((w[1] as usize) << 16))
            .collect();
        assert_eq!(&values[..11], &[4, 0, 0, 11, 4, 13, 4, 16, 6, 16, 6]);
        assert_eq!(&values[11..], &[25, 37, 40, 76, 13, 21]);
    }
}

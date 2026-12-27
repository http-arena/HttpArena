//! Zero-dependency RFC 8259 JSON parser (for `/data/dataset.json` at startup)
//! and per-request serializer (for `GET /json/{count}?m={multiplier}`).
//!
//! Only typed domain values are retained in [`DatasetItem`]; JSON output is
//! always generated fresh per request directly into the worker's recycled
//! response buffer.

const MAX_SKIP_DEPTH: usize = 64;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DatasetItem {
    pub id: i64,
    pub name: String,
    pub category: String,
    pub price: i64,
    pub quantity: i64,
    pub active: bool,
    pub tags: Vec<String>,
    pub score: i64,
    pub rating_count: i64,
}

/// Parses `/data/dataset.json` (JSON array of dataset item objects) into typed
/// [`DatasetItem`] values. Rejects malformed JSON, missing required fields,
/// trailing bytes, or an empty dataset.
pub fn parse_dataset(input: &[u8]) -> Result<Vec<DatasetItem>, String> {
    let mut p = Parser::new(input);
    p.skip_ws();
    p.expect_byte(b'[')?;
    p.skip_ws();

    let mut items = Vec::new();
    if p.peek() == Some(b']') {
        return Err("dataset array is empty".to_owned());
    }

    loop {
        p.skip_ws();
        items.push(p.parse_item()?);
        p.skip_ws();
        match p.peek() {
            Some(b',') => {
                p.pos += 1;
            }
            Some(b']') => {
                p.pos += 1;
                break;
            }
            _ => return Err(p.err("expected ',' or ']' in dataset array")),
        }
    }

    p.skip_ws();
    if p.pos != p.input.len() {
        return Err(p.err("unexpected trailing bytes after dataset array"));
    }
    if items.is_empty() {
        return Err("dataset array is empty".to_owned());
    }
    Ok(items)
}

/// Serializes `{"items":[...],"count":N}` freshly per request into `out`,
/// computing `total = price * quantity * m` for each item.
pub fn serialize_items_response(items: &[DatasetItem], m: i64, out: &mut Vec<u8>) {
    out.clear();
    out.reserve(items.len().saturating_mul(224).saturating_add(32));
    out.extend_from_slice(br#"{"items":["#);
    for (idx, item) in items.iter().enumerate() {
        if idx > 0 {
            out.push(b',');
        }
        let total = item.price.wrapping_mul(item.quantity).wrapping_mul(m);
        out.extend_from_slice(br#"{"id":"#);
        write_i64(out, item.id);
        out.extend_from_slice(br#","name":"#);
        write_json_string(out, &item.name);
        out.extend_from_slice(br#","category":"#);
        write_json_string(out, &item.category);
        out.extend_from_slice(br#","price":"#);
        write_i64(out, item.price);
        out.extend_from_slice(br#","quantity":"#);
        write_i64(out, item.quantity);
        out.extend_from_slice(br#","active":"#);
        out.extend_from_slice(if item.active { b"true" } else { b"false" });
        out.extend_from_slice(br#","tags":["#);
        for (tag_idx, tag) in item.tags.iter().enumerate() {
            if tag_idx > 0 {
                out.push(b',');
            }
            write_json_string(out, tag);
        }
        out.extend_from_slice(br#"],"rating":{"score":"#);
        write_i64(out, item.score);
        out.extend_from_slice(br#","count":"#);
        write_i64(out, item.rating_count);
        out.extend_from_slice(br#"},"total":"#);
        write_i64(out, total);
        out.push(b'}');
    }
    out.extend_from_slice(br#"],"count":"#);
    write_u64(out, items.len() as u64);
    out.push(b'}');
}

/// Writes a JSON-quoted string with RFC 8259 escaping directly into `out`,
/// copying unescaped byte runs in bulk.
#[inline]
pub fn write_json_string(out: &mut Vec<u8>, s: &str) {
    out.push(b'"');
    let bytes = s.as_bytes();
    let mut start = 0;
    for (i, &b) in bytes.iter().enumerate() {
        let esc: &[u8] = match b {
            b'"' => br#"\""#,
            b'\\' => br#"\\"#,
            0x08 => br"\b",
            0x0c => br"\f",
            b'\n' => br"\n",
            b'\r' => br"\r",
            b'\t' => br"\t",
            0x00..=0x1f => {
                if start < i {
                    out.extend_from_slice(&bytes[start..i]);
                }
                const HEX: &[u8; 16] = b"0123456789abcdef";
                out.extend_from_slice(&[
                    b'\\',
                    b'u',
                    b'0',
                    b'0',
                    HEX[(b >> 4) as usize],
                    HEX[(b & 0x0f) as usize],
                ]);
                start = i + 1;
                continue;
            }
            _ => continue,
        };
        if start < i {
            out.extend_from_slice(&bytes[start..i]);
        }
        out.extend_from_slice(esc);
        start = i + 1;
    }
    if start < bytes.len() {
        out.extend_from_slice(&bytes[start..]);
    }
    out.push(b'"');
}

const DEC_DIGITS_LUT: &[u8; 200] = b"\
0001020304050607080910111213141516171819\
2021222324252627282930313233343536373839\
4041424344454647484950515253545556575859\
6061626364656667686970717273747576777879\
8081828384858687888990919293949596979899";

/// Formats `val` in base 10 directly into `out` with zero heap allocation.
#[inline]
pub fn write_u64(out: &mut Vec<u8>, mut val: u64) {
    let mut buf = [0u8; 20];
    let mut pos = buf.len();
    while val >= 100 {
        let rem = ((val % 100) as usize) * 2;
        val /= 100;
        pos -= 2;
        buf[pos] = DEC_DIGITS_LUT[rem];
        buf[pos + 1] = DEC_DIGITS_LUT[rem + 1];
    }
    if val >= 10 {
        let rem = (val as usize) * 2;
        pos -= 2;
        buf[pos] = DEC_DIGITS_LUT[rem];
        buf[pos + 1] = DEC_DIGITS_LUT[rem + 1];
    } else {
        pos -= 1;
        buf[pos] = b'0' + (val as u8);
    }
    out.extend_from_slice(&buf[pos..]);
}

/// Formats signed `val` in base 10 directly into `out` with zero heap allocation.
#[inline]
pub fn write_i64(out: &mut Vec<u8>, val: i64) {
    if val < 0 {
        out.push(b'-');
    }
    write_u64(out, val.unsigned_abs());
}

struct Parser<'a> {
    input: &'a [u8],
    pos: usize,
}

impl<'a> Parser<'a> {
    fn new(input: &'a [u8]) -> Self {
        Self { input, pos: 0 }
    }

    fn err(&self, msg: &str) -> String {
        format!("{msg} at byte {}", self.pos)
    }

    #[inline]
    fn peek(&self) -> Option<u8> {
        self.input.get(self.pos).copied()
    }

    #[inline]
    fn next_byte(&mut self) -> Result<u8, String> {
        let Some(&b) = self.input.get(self.pos) else {
            return Err(self.err("unexpected end of JSON input"));
        };
        self.pos += 1;
        Ok(b)
    }

    fn skip_ws(&mut self) {
        while let Some(&b) = self.input.get(self.pos) {
            if matches!(b, b' ' | b'\t' | b'\r' | b'\n') {
                self.pos += 1;
            } else {
                break;
            }
        }
    }

    fn expect_byte(&mut self, expected: u8) -> Result<(), String> {
        let b = self.next_byte()?;
        if b != expected {
            return Err(format!(
                "expected '{}' at byte {}",
                expected as char,
                self.pos.saturating_sub(1)
            ));
        }
        Ok(())
    }

    fn parse_item(&mut self) -> Result<DatasetItem, String> {
        self.expect_byte(b'{')?;
        self.skip_ws();
        if self.peek() == Some(b'}') {
            return Err(self.err("empty item object"));
        }

        let mut id: Option<i64> = None;
        let mut name: Option<String> = None;
        let mut category: Option<String> = None;
        let mut price: Option<i64> = None;
        let mut quantity: Option<i64> = None;
        let mut active: Option<bool> = None;
        let mut tags: Option<Vec<String>> = None;
        let mut rating: Option<(i64, i64)> = None;

        loop {
            self.skip_ws();
            let key = self.parse_string()?;
            self.skip_ws();
            self.expect_byte(b':')?;
            self.skip_ws();

            match key.as_str() {
                "id" => id = Some(self.parse_i64()?),
                "name" => name = Some(self.parse_string()?),
                "category" => category = Some(self.parse_string()?),
                "price" => price = Some(self.parse_i64()?),
                "quantity" => quantity = Some(self.parse_i64()?),
                "active" => active = Some(self.parse_bool()?),
                "tags" => tags = Some(self.parse_string_array()?),
                "rating" => rating = Some(self.parse_rating()?),
                _ => self.skip_value(0)?,
            }

            self.skip_ws();
            match self.peek() {
                Some(b',') => self.pos += 1,
                Some(b'}') => {
                    self.pos += 1;
                    break;
                }
                _ => return Err(self.err("expected ',' or '}' in item object")),
            }
        }

        let (score, rating_count) = rating.ok_or_else(|| self.err("missing 'rating' field"))?;
        Ok(DatasetItem {
            id: id.ok_or_else(|| self.err("missing 'id' field"))?,
            name: name.ok_or_else(|| self.err("missing 'name' field"))?,
            category: category.ok_or_else(|| self.err("missing 'category' field"))?,
            price: price.ok_or_else(|| self.err("missing 'price' field"))?,
            quantity: quantity.ok_or_else(|| self.err("missing 'quantity' field"))?,
            active: active.ok_or_else(|| self.err("missing 'active' field"))?,
            tags: tags.ok_or_else(|| self.err("missing 'tags' field"))?,
            score,
            rating_count,
        })
    }

    fn parse_rating(&mut self) -> Result<(i64, i64), String> {
        self.expect_byte(b'{')?;
        self.skip_ws();
        if self.peek() == Some(b'}') {
            return Err(self.err("empty rating object"));
        }

        let mut score: Option<i64> = None;
        let mut count: Option<i64> = None;

        loop {
            self.skip_ws();
            let key = self.parse_string()?;
            self.skip_ws();
            self.expect_byte(b':')?;
            self.skip_ws();

            match key.as_str() {
                "score" => score = Some(self.parse_i64()?),
                "count" => count = Some(self.parse_i64()?),
                _ => self.skip_value(0)?,
            }

            self.skip_ws();
            match self.peek() {
                Some(b',') => self.pos += 1,
                Some(b'}') => {
                    self.pos += 1;
                    break;
                }
                _ => return Err(self.err("expected ',' or '}' in rating object")),
            }
        }

        Ok((
            score.ok_or_else(|| self.err("missing 'rating.score' field"))?,
            count.ok_or_else(|| self.err("missing 'rating.count' field"))?,
        ))
    }

    fn parse_string_array(&mut self) -> Result<Vec<String>, String> {
        self.expect_byte(b'[')?;
        self.skip_ws();
        let mut out = Vec::new();
        if self.peek() == Some(b']') {
            self.pos += 1;
            return Ok(out);
        }
        loop {
            self.skip_ws();
            out.push(self.parse_string()?);
            self.skip_ws();
            match self.peek() {
                Some(b',') => self.pos += 1,
                Some(b']') => {
                    self.pos += 1;
                    break;
                }
                _ => return Err(self.err("expected ',' or ']' in string array")),
            }
        }
        Ok(out)
    }

    fn parse_bool(&mut self) -> Result<bool, String> {
        if self.input[self.pos..].starts_with(b"true") {
            self.pos += 4;
            Ok(true)
        } else if self.input[self.pos..].starts_with(b"false") {
            self.pos += 5;
            Ok(false)
        } else {
            Err(self.err("expected boolean"))
        }
    }

    fn parse_i64(&mut self) -> Result<i64, String> {
        let start = self.pos;
        let negative = if self.peek() == Some(b'-') {
            self.pos += 1;
            true
        } else {
            false
        };
        let first = self.next_byte()?;
        if !first.is_ascii_digit() {
            return Err(format!("expected integer digit at byte {start}"));
        }
        let mut mag: u64 = (first - b'0') as u64;
        if first == b'0' {
            if self.peek().is_some_and(|b| b.is_ascii_digit()) {
                return Err(format!("leading zero in JSON integer at byte {start}"));
            }
        } else {
            while let Some(b) = self.peek() {
                if !b.is_ascii_digit() {
                    break;
                }
                self.pos += 1;
                mag = mag
                    .checked_mul(10)
                    .and_then(|v| v.checked_add((b - b'0') as u64))
                    .ok_or_else(|| format!("integer overflow at byte {start}"))?;
            }
        }
        if matches!(self.peek(), Some(b'.' | b'e' | b'E')) {
            return Err(format!(
                "expected integer, found fractional/exponent number at byte {start}"
            ));
        }
        if negative {
            const MIN_ABS: u64 = (i64::MAX as u64) + 1;
            if mag > MIN_ABS {
                return Err(format!("integer underflow at byte {start}"));
            }
            if mag == MIN_ABS {
                Ok(i64::MIN)
            } else {
                Ok(-(mag as i64))
            }
        } else {
            i64::try_from(mag).map_err(|_| format!("integer overflow at byte {start}"))
        }
    }

    fn parse_string(&mut self) -> Result<String, String> {
        self.expect_byte(b'"')?;
        let mut buf: Vec<u8> = Vec::new();
        let mut chunk_start = self.pos;
        loop {
            let b = self.next_byte()?;
            match b {
                b'"' => {
                    let end = self.pos - 1;
                    if buf.is_empty() {
                        let s = std::str::from_utf8(&self.input[chunk_start..end])
                            .map_err(|_| self.err("invalid UTF-8 in JSON string"))?;
                        return Ok(s.to_owned());
                    }
                    buf.extend_from_slice(&self.input[chunk_start..end]);
                    return String::from_utf8(buf)
                        .map_err(|_| self.err("invalid UTF-8 in JSON string"));
                }
                b'\\' => {
                    let esc_start = self.pos - 1;
                    if chunk_start < esc_start {
                        buf.extend_from_slice(&self.input[chunk_start..esc_start]);
                    }
                    let esc = self.next_byte()?;
                    match esc {
                        b'"' => buf.push(b'"'),
                        b'\\' => buf.push(b'\\'),
                        b'/' => buf.push(b'/'),
                        b'b' => buf.push(0x08),
                        b'f' => buf.push(0x0c),
                        b'n' => buf.push(b'\n'),
                        b'r' => buf.push(b'\r'),
                        b't' => buf.push(b'\t'),
                        b'u' => {
                            let code = self.parse_hex4()?;
                            let ch = if (0xD800..=0xDBFF).contains(&code) {
                                if self.next_byte()? != b'\\' || self.next_byte()? != b'u' {
                                    return Err(self.err("expected low surrogate escape"));
                                }
                                let low = self.parse_hex4()?;
                                if !(0xDC00..=0xDFFF).contains(&low) {
                                    return Err(self.err("invalid low surrogate code unit"));
                                }
                                let cp = 0x10000
                                    + (((u32::from(code) - 0xD800) << 10)
                                        | (u32::from(low) - 0xDC00));
                                char::from_u32(cp)
                                    .ok_or_else(|| self.err("invalid unicode scalar"))?
                            } else if (0xDC00..=0xDFFF).contains(&code) {
                                return Err(self.err("unexpected lone low surrogate"));
                            } else {
                                char::from_u32(u32::from(code))
                                    .ok_or_else(|| self.err("invalid unicode scalar"))?
                            };
                            let mut utf8 = [0u8; 4];
                            buf.extend_from_slice(ch.encode_utf8(&mut utf8).as_bytes());
                        }
                        _ => return Err(self.err("invalid JSON string escape")),
                    }
                    chunk_start = self.pos;
                }
                0x00..=0x1f => return Err(self.err("unescaped control character in JSON string")),
                _ => {}
            }
        }
    }

    fn parse_hex4(&mut self) -> Result<u16, String> {
        let mut val: u16 = 0;
        for _ in 0..4 {
            let b = self.next_byte()?;
            let digit = match b {
                b'0'..=b'9' => (b - b'0') as u16,
                b'a'..=b'f' => (b - b'a' + 10) as u16,
                b'A'..=b'F' => (b - b'A' + 10) as u16,
                _ => return Err(self.err("invalid hex digit in \\u escape")),
            };
            val = (val << 4) | digit;
        }
        Ok(val)
    }

    fn skip_value(&mut self, depth: usize) -> Result<(), String> {
        if depth > MAX_SKIP_DEPTH {
            return Err(self.err("JSON nesting depth exceeded"));
        }
        self.skip_ws();
        match self.peek() {
            Some(b'"') => {
                let _ = self.parse_string()?;
                Ok(())
            }
            Some(b'{') => {
                self.pos += 1;
                self.skip_ws();
                if self.peek() == Some(b'}') {
                    self.pos += 1;
                    return Ok(());
                }
                loop {
                    self.skip_ws();
                    let _ = self.parse_string()?;
                    self.skip_ws();
                    self.expect_byte(b':')?;
                    self.skip_value(depth + 1)?;
                    self.skip_ws();
                    match self.peek() {
                        Some(b',') => self.pos += 1,
                        Some(b'}') => {
                            self.pos += 1;
                            return Ok(());
                        }
                        _ => return Err(self.err("expected ',' or '}' while skipping object")),
                    }
                }
            }
            Some(b'[') => {
                self.pos += 1;
                self.skip_ws();
                if self.peek() == Some(b']') {
                    self.pos += 1;
                    return Ok(());
                }
                loop {
                    self.skip_value(depth + 1)?;
                    self.skip_ws();
                    match self.peek() {
                        Some(b',') => self.pos += 1,
                        Some(b']') => {
                            self.pos += 1;
                            return Ok(());
                        }
                        _ => return Err(self.err("expected ',' or ']' while skipping array")),
                    }
                }
            }
            Some(b't') => {
                if self.input[self.pos..].starts_with(b"true") {
                    self.pos += 4;
                    Ok(())
                } else {
                    Err(self.err("invalid token"))
                }
            }
            Some(b'f') => {
                if self.input[self.pos..].starts_with(b"false") {
                    self.pos += 5;
                    Ok(())
                } else {
                    Err(self.err("invalid token"))
                }
            }
            Some(b'n') => {
                if self.input[self.pos..].starts_with(b"null") {
                    self.pos += 4;
                    Ok(())
                } else {
                    Err(self.err("invalid token"))
                }
            }
            Some(b'-' | b'0'..=b'9') => self.skip_number(),
            _ => Err(self.err("unexpected JSON value")),
        }
    }

    fn skip_number(&mut self) -> Result<(), String> {
        if self.peek() == Some(b'-') {
            self.pos += 1;
        }
        let first = self.next_byte()?;
        if !first.is_ascii_digit() {
            return Err(self.err("invalid JSON number"));
        }
        if first != b'0' {
            while self.peek().is_some_and(|b| b.is_ascii_digit()) {
                self.pos += 1;
            }
        }
        if self.peek() == Some(b'.') {
            self.pos += 1;
            if !self.next_byte()?.is_ascii_digit() {
                return Err(self.err("invalid JSON fraction"));
            }
            while self.peek().is_some_and(|b| b.is_ascii_digit()) {
                self.pos += 1;
            }
        }
        if matches!(self.peek(), Some(b'e' | b'E')) {
            self.pos += 1;
            if matches!(self.peek(), Some(b'+' | b'-')) {
                self.pos += 1;
            }
            if !self.next_byte()?.is_ascii_digit() {
                return Err(self.err("invalid JSON exponent"));
            }
            while self.peek().is_some_and(|b| b.is_ascii_digit()) {
                self.pos += 1;
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_dataset_with_escapes_surrogates_and_extra_fields() {
        let raw = br#"[
            {
                "rating": { "count": 53, "score": 48, "ignored": [1, 2.5, null, true] },
                "tags": ["sale", "heavy-duty", "a\"b\\c\n\u0041\uD83D\uDE00"],
                "active": true,
                "quantity": 15,
                "price": 328,
                "category": "electronics",
                "name": "Alpha Widget",
                "id": 1,
                "extra": {"nested": "ok"}
            },
            {
                "id": -9223372036854775808,
                "name": "Min",
                "category": "edge",
                "price": 0,
                "quantity": 0,
                "active": false,
                "tags": [],
                "rating": { "score": 0, "count": 0 }
            }
        ]"#;
        let items = parse_dataset(raw).expect("valid dataset");
        assert_eq!(items.len(), 2);
        assert_eq!(items[0].id, 1);
        assert_eq!(items[0].name, "Alpha Widget");
        assert_eq!(items[0].category, "electronics");
        assert_eq!(items[0].price, 328);
        assert_eq!(items[0].quantity, 15);
        assert!(items[0].active);
        assert_eq!(items[0].tags, vec!["sale", "heavy-duty", "a\"b\\c\nA\u{1F600}"]);
        assert_eq!(items[0].score, 48);
        assert_eq!(items[0].rating_count, 53);
        assert_eq!(items[1].id, i64::MIN);
        assert!(!items[1].active);
        assert!(items[1].tags.is_empty());
    }

    #[test]
    fn rejects_malformed_or_incomplete_datasets() {
        for bad in [
            b"" as &[u8],
            b"[]",
            b"{}",
            b"[{}]",
            br#"[{"id":1}]"#,
            br#"[{"id":1,"name":"a","category":"c","price":1,"quantity":1,"active":true,"tags":[],"rating":{"score":1,"count":1}}] trailing"#,
            br#"[{"id":01,"name":"a","category":"c","price":1,"quantity":1,"active":true,"tags":[],"rating":{"score":1,"count":1}}]"#,
            br#"[{"id":1,"name":"a\uD800","category":"c","price":1,"quantity":1,"active":true,"tags":[],"rating":{"score":1,"count":1}}]"#,
            br#"[{"id":1,"name":"a\uDC00","category":"c","price":1,"quantity":1,"active":true,"tags":[],"rating":{"score":1,"count":1}}]"#,
            br#"[{"id":1,"name":"a","category":"c","price":1.5,"quantity":1,"active":true,"tags":[],"rating":{"score":1,"count":1}}]"#,
        ] {
            assert!(
                parse_dataset(bad).is_err(),
                "expected error for {:?}",
                String::from_utf8_lossy(bad)
            );
        }
    }

    #[test]
    fn serializes_items_with_computed_totals_and_proper_escaping() {
        let items = vec![
            DatasetItem {
                id: 1,
                name: "Alpha \"Pro\"\\1".to_owned(),
                category: "line\nbreak\t\x08\x0c\r\x01".to_owned(),
                price: 328,
                quantity: 15,
                active: true,
                tags: vec!["sale".to_owned(), "eco".to_owned()],
                score: 48,
                rating_count: 53,
            },
            DatasetItem {
                id: 2,
                name: "Plain".to_owned(),
                category: "tools".to_owned(),
                price: 10,
                quantity: 3,
                active: false,
                tags: vec![],
                score: 5,
                rating_count: 9,
            },
        ];
        let mut out = Vec::new();
        serialize_items_response(&items, 4, &mut out);
        let text = std::str::from_utf8(&out).unwrap();
        assert_eq!(
            text,
            r#"{"items":[{"id":1,"name":"Alpha \"Pro\"\\1","category":"line\nbreak\t\b\f\r\u0001","price":328,"quantity":15,"active":true,"tags":["sale","eco"],"rating":{"score":48,"count":53},"total":19680},{"id":2,"name":"Plain","category":"tools","price":10,"quantity":3,"active":false,"tags":[],"rating":{"score":5,"count":9},"total":120}],"count":2}"#
        );

        // Multiplier 0 and negative multiplier recompute fresh totals into reused buffer.
        serialize_items_response(&items[..1], -2, &mut out);
        assert!(std::str::from_utf8(&out).unwrap().ends_with(r#""total":-9840}],"count":1}"#));
    }

    #[test]
    fn formats_integer_boundaries_without_overflow() {
        for n in [
            0i64,
            1,
            -1,
            9,
            10,
            99,
            100,
            -100,
            9999,
            i64::MAX,
            i64::MIN,
        ] {
            let mut out = Vec::new();
            write_i64(&mut out, n);
            assert_eq!(std::str::from_utf8(&out).unwrap(), n.to_string());
        }
    }
}

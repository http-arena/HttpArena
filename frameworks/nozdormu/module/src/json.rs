//! Zero-dependency RFC 8259 JSON parser (for `/data/dataset.json` at startup)
//! and per-request serializer (for `GET /json/{count}?m={multiplier}`).
//!
//! Only typed domain values are retained in [`DatasetItem`]; JSON output is
//! always generated fresh per request directly into the worker's reusable
//! [`BytesMut`] response buffer.

use std::io;
use std::path::Path;

use bytes::{BufMut as _, BytesMut};

const MAX_SKIP_DEPTH: usize = 64;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Rating {
    pub score: i64,
    pub count: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DatasetItem {
    pub id: i64,
    pub name: String,
    pub name_clean: bool,
    pub category: String,
    pub category_clean: bool,
    pub price: i64,
    pub quantity: i64,
    pub active: bool,
    pub tags: Vec<String>,
    pub tags_clean: Vec<bool>,
    pub rating: Rating,
}

#[inline]
pub fn is_json_clean(s: &str) -> bool {
    !s.as_bytes()
        .iter()
        .any(|&b| b < 0x20 || b == b'"' || b == b'\\')
}

pub fn load_dataset(path: &Path) -> Result<Vec<DatasetItem>, String> {
    match std::fs::read(path) {
        Ok(raw) => {
            parse_dataset(&raw).map_err(|e| format!("failed to parse {}: {e}", path.display()))
        }
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(Vec::new()),
        Err(e) => Err(format!("failed to read {}: {e}", path.display())),
    }
}

/// Parses `/data/dataset.json` (JSON array of dataset item objects) into typed
/// [`DatasetItem`] values.
pub fn parse_dataset(input: &[u8]) -> Result<Vec<DatasetItem>, String> {
    let mut p = Parser::new(input);
    p.skip_ws();
    p.expect_byte(b'[')?;
    p.skip_ws();

    let mut items = Vec::new();
    if p.peek() == Some(b']') {
        p.pos += 1;
        p.skip_ws();
        if p.pos != p.input.len() {
            return Err(p.err("unexpected trailing bytes after dataset array"));
        }
        return Ok(items);
    }

    loop {
        p.skip_ws();
        items.push(p.parse_item()?);
        p.skip_ws();
        match p.peek() {
            Some(b',') => p.pos += 1,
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
    Ok(items)
}

/// Computes an exact safe upper bound for the serialized JSON byte length of
/// `{"items":[...],"count":N}`.
#[cfg(test)]
#[inline]
pub fn max_serialized_bytes(items: &[DatasetItem]) -> usize {
    64 + items.iter().fold(0usize, |acc, it| {
        acc + 256
            + (it.name.len() + it.category.len()) * 6
            + it.tags.iter().fold(0usize, |ta, t| ta + t.len() * 6 + 4)
    })
}

/// Precomputes `prefix_max_bytes[count] == max_serialized_bytes(&items[..count])` once at startup
/// for `O(1)` lookup on every `/json/{count}` request.
pub fn build_prefix_max_bytes(items: &[DatasetItem]) -> Vec<usize> {
    let mut prefix = Vec::with_capacity(items.len() + 1);
    let mut acc = 64usize;
    prefix.push(acc);
    for it in items {
        acc += 256
            + (it.name.len() + it.category.len()) * 6
            + it.tags.iter().fold(0usize, |ta, t| ta + t.len() * 6 + 4);
        prefix.push(acc);
    }
    prefix
}

/// Serializes `{"items":[...],"count":N}` freshly per request directly into a
/// caller-owned pre-sized slice using a safe slice cursor (zero per-field
/// `Vec` capacity checks or length stores), returning the exact byte count written.
pub fn serialize_items_into_slice(items: &[DatasetItem], multiplier: i64, dst: &mut [u8]) -> usize {
    let total_cap = dst.len();
    let mut cur = dst;
    put_bytes(&mut cur, br#"{"items":["#);
    for (idx, item) in items.iter().enumerate() {
        let total = item
            .price
            .wrapping_mul(item.quantity)
            .wrapping_mul(multiplier);
        if idx == 0 {
            put_bytes(&mut cur, br#"{"id":"#);
        } else {
            put_bytes(&mut cur, br#",{"id":"#);
        }
        put_i64(&mut cur, item.id);
        put_bytes(&mut cur, br#","name":"#);
        put_json_string_and_lit(&mut cur, &item.name, item.name_clean, br#","category":"#);
        put_json_string_and_lit(
            &mut cur,
            &item.category,
            item.category_clean,
            br#","price":"#,
        );
        put_i64(&mut cur, item.price);
        put_bytes(&mut cur, br#","quantity":"#);
        put_i64(&mut cur, item.quantity);
        if item.active {
            put_bytes(&mut cur, br#","active":true,"tags":["#);
        } else {
            put_bytes(&mut cur, br#","active":false,"tags":["#);
        }
        for (tag_idx, (tag, &clean)) in item.tags.iter().zip(item.tags_clean.iter()).enumerate() {
            if tag_idx > 0 {
                put_byte(&mut cur, b',');
            }
            put_json_string(&mut cur, tag, clean);
        }
        put_bytes(&mut cur, br#"],"rating":{"score":"#);
        put_i64(&mut cur, item.rating.score);
        put_bytes(&mut cur, br#","count":"#);
        put_i64(&mut cur, item.rating.count);
        put_bytes(&mut cur, br#"},"total":"#);
        put_i64(&mut cur, total);
        put_byte(&mut cur, b'}');
    }
    put_bytes(&mut cur, br#"],"count":"#);
    put_u64(&mut cur, items.len() as u64);
    put_byte(&mut cur, b'}');
    total_cap - cur.len()
}

#[inline(always)]
fn put_byte(cur: &mut &mut [u8], b: u8) {
    let slice = std::mem::take(cur);
    let (head, tail) = slice.split_at_mut(1);
    head[0] = b;
    *cur = tail;
}

#[inline(always)]
fn put_bytes(cur: &mut &mut [u8], src: &[u8]) {
    let slice = std::mem::take(cur);
    let (head, tail) = slice.split_at_mut(src.len());
    head.copy_from_slice(src);
    *cur = tail;
}

#[inline(always)]
fn put_u64(cur: &mut &mut [u8], mut val: u64) {
    if val < 10 {
        put_byte(cur, b'0' + (val as u8));
        return;
    }
    if val < 100 {
        let rem = (val as usize) * 2;
        put_bytes(cur, &DEC_DIGITS_LUT[rem..rem + 2]);
        return;
    }
    if val < 1000 {
        let hi = (val / 100) as u8;
        let rem = ((val % 100) as usize) * 2;
        let slice = std::mem::take(cur);
        let (head, tail) = slice.split_at_mut(3);
        head[0] = b'0' + hi;
        head[1] = DEC_DIGITS_LUT[rem];
        head[2] = DEC_DIGITS_LUT[rem + 1];
        *cur = tail;
        return;
    }
    if val < 10_000 {
        let hi = ((val / 100) as usize) * 2;
        let lo = ((val % 100) as usize) * 2;
        let slice = std::mem::take(cur);
        let (head, tail) = slice.split_at_mut(4);
        head[0] = DEC_DIGITS_LUT[hi];
        head[1] = DEC_DIGITS_LUT[hi + 1];
        head[2] = DEC_DIGITS_LUT[lo];
        head[3] = DEC_DIGITS_LUT[lo + 1];
        *cur = tail;
        return;
    }
    if val < 100_000 {
        let d0 = (val / 10_000) as u8;
        let rem4 = val % 10_000;
        let hi = ((rem4 / 100) as usize) * 2;
        let lo = ((rem4 % 100) as usize) * 2;
        let slice = std::mem::take(cur);
        let (head, tail) = slice.split_at_mut(5);
        head[0] = b'0' + d0;
        head[1] = DEC_DIGITS_LUT[hi];
        head[2] = DEC_DIGITS_LUT[hi + 1];
        head[3] = DEC_DIGITS_LUT[lo];
        head[4] = DEC_DIGITS_LUT[lo + 1];
        *cur = tail;
        return;
    }
    if val < 1_000_000 {
        let d01 = ((val / 10_000) as usize) * 2;
        let rem4 = val % 10_000;
        let hi = ((rem4 / 100) as usize) * 2;
        let lo = ((rem4 % 100) as usize) * 2;
        let slice = std::mem::take(cur);
        let (head, tail) = slice.split_at_mut(6);
        head[0] = DEC_DIGITS_LUT[d01];
        head[1] = DEC_DIGITS_LUT[d01 + 1];
        head[2] = DEC_DIGITS_LUT[hi];
        head[3] = DEC_DIGITS_LUT[hi + 1];
        head[4] = DEC_DIGITS_LUT[lo];
        head[5] = DEC_DIGITS_LUT[lo + 1];
        *cur = tail;
        return;
    }
    let mut buf = [0u8; 20];
    let mut p = buf.len();
    while val >= 100 {
        let rem = ((val % 100) as usize) * 2;
        val /= 100;
        p -= 2;
        buf[p] = DEC_DIGITS_LUT[rem];
        buf[p + 1] = DEC_DIGITS_LUT[rem + 1];
    }
    if val >= 10 {
        let rem = (val as usize) * 2;
        p -= 2;
        buf[p] = DEC_DIGITS_LUT[rem];
        buf[p + 1] = DEC_DIGITS_LUT[rem + 1];
    } else {
        p -= 1;
        buf[p] = b'0' + (val as u8);
    }
    put_bytes(cur, &buf[p..]);
}

#[inline(always)]
fn put_i64(cur: &mut &mut [u8], val: i64) {
    if val < 0 {
        put_byte(cur, b'-');
    }
    put_u64(cur, val.unsigned_abs());
}

#[inline(always)]
fn put_json_string_and_lit(cur: &mut &mut [u8], s: &str, clean: bool, lit: &[u8]) {
    if clean {
        let bytes = s.as_bytes();
        let blen = bytes.len();
        let total = blen + 2 + lit.len();
        let slice = std::mem::take(cur);
        let (head, tail) = slice.split_at_mut(total);
        head[0] = b'"';
        head[1..1 + blen].copy_from_slice(bytes);
        head[1 + blen] = b'"';
        head[2 + blen..].copy_from_slice(lit);
        *cur = tail;
        return;
    }
    put_json_string(cur, s, false);
    put_bytes(cur, lit);
}

#[inline(always)]
fn put_json_string(cur: &mut &mut [u8], s: &str, clean: bool) {
    let bytes = s.as_bytes();
    if clean {
        let blen = bytes.len();
        let slice = std::mem::take(cur);
        let (head, tail) = slice.split_at_mut(blen + 2);
        head[0] = b'"';
        head[1..1 + blen].copy_from_slice(bytes);
        head[1 + blen] = b'"';
        *cur = tail;
        return;
    }
    put_byte(cur, b'"');
    let mut start = 0usize;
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
                    put_bytes(cur, &bytes[start..i]);
                }
                const HEX: &[u8; 16] = b"0123456789abcdef";
                put_bytes(
                    cur,
                    &[
                        b'\\',
                        b'u',
                        b'0',
                        b'0',
                        HEX[(b >> 4) as usize],
                        HEX[(b & 0x0f) as usize],
                    ],
                );
                start = i + 1;
                continue;
            }
            _ => continue,
        };
        if start < i {
            put_bytes(cur, &bytes[start..i]);
        }
        put_bytes(cur, esc);
        start = i + 1;
    }
    if start < bytes.len() {
        put_bytes(cur, &bytes[start..]);
    }
    put_byte(cur, b'"');
}

/// Serializes `{"items":[...],"count":N}` freshly per request into a `BytesMut`
/// buffer (kept for tests and callers expecting `BytesMut`).
#[cfg(test)]
pub fn serialize_items_into(items: &[DatasetItem], multiplier: i64, out: &mut BytesMut) {
    let mut buf = Vec::with_capacity(items.len().saturating_mul(224).saturating_add(32));
    serialize_items_vec(items, multiplier, &mut buf);
    out.clear();
    out.extend_from_slice(&buf);
}

#[cfg(test)]
fn serialize_items_vec(items: &[DatasetItem], multiplier: i64, out: &mut Vec<u8>) {
    out.clear();
    let est = items.len().saturating_mul(224).saturating_add(64);
    if out.capacity() < est {
        out.reserve(est - out.capacity());
    }

    out.extend_from_slice(br#"{"items":["#);
    for (idx, item) in items.iter().enumerate() {
        if idx > 0 {
            out.push(b',');
        }
        let total = item
            .price
            .wrapping_mul(item.quantity)
            .wrapping_mul(multiplier);
        out.extend_from_slice(br#"{"id":"#);
        write_i64_vec_fast(out, item.id);
        out.extend_from_slice(br#","name":"#);
        write_json_string_vec_fast(out, &item.name);
        out.extend_from_slice(br#","category":"#);
        write_json_string_vec_fast(out, &item.category);
        out.extend_from_slice(br#","price":"#);
        write_i64_vec_fast(out, item.price);
        out.extend_from_slice(br#","quantity":"#);
        write_i64_vec_fast(out, item.quantity);
        out.extend_from_slice(br#","active":"#);
        out.extend_from_slice(if item.active { b"true" } else { b"false" });
        out.extend_from_slice(br#","tags":["#);
        for (tag_idx, tag) in item.tags.iter().enumerate() {
            if tag_idx > 0 {
                out.push(b',');
            }
            write_json_string_vec_fast(out, tag);
        }
        out.extend_from_slice(br#"],"rating":{"score":"#);
        write_i64_vec_fast(out, item.rating.score);
        out.extend_from_slice(br#","count":"#);
        write_i64_vec_fast(out, item.rating.count);
        out.extend_from_slice(br#"},"total":"#);
        write_i64_vec_fast(out, total);
        out.push(b'}');
    }
    out.extend_from_slice(br#"],"count":"#);
    write_u64_vec_fast(out, items.len() as u64);
    out.push(b'}');
}

#[cfg(test)]
#[inline(always)]
fn write_u64_vec_fast(out: &mut Vec<u8>, mut val: u64) {
    if val < 10 {
        out.push(b'0' + (val as u8));
        return;
    }
    if val < 100 {
        let rem = (val as usize) * 2;
        out.extend_from_slice(&DEC_DIGITS_LUT[rem..rem + 2]);
        return;
    }
    let mut buf = [0u8; 20];
    let mut p = buf.len();
    while val >= 100 {
        let rem = ((val % 100) as usize) * 2;
        val /= 100;
        p -= 2;
        buf[p] = DEC_DIGITS_LUT[rem];
        buf[p + 1] = DEC_DIGITS_LUT[rem + 1];
    }
    if val >= 10 {
        let rem = (val as usize) * 2;
        p -= 2;
        buf[p] = DEC_DIGITS_LUT[rem];
        buf[p + 1] = DEC_DIGITS_LUT[rem + 1];
    } else {
        p -= 1;
        buf[p] = b'0' + (val as u8);
    }
    out.extend_from_slice(&buf[p..]);
}

#[cfg(test)]
#[inline(always)]
fn write_i64_vec_fast(out: &mut Vec<u8>, val: i64) {
    if val < 0 {
        out.push(b'-');
    }
    write_u64_vec_fast(out, val.unsigned_abs());
}

#[cfg(test)]
#[inline(always)]
fn write_json_string_vec_fast(out: &mut Vec<u8>, s: &str) {
    let bytes = s.as_bytes();
    if !bytes.iter().any(|&b| b < 0x20 || b == b'"' || b == b'\\') {
        out.reserve(bytes.len() + 2);
        out.push(b'"');
        out.extend_from_slice(bytes);
        out.push(b'"');
        return;
    }
    out.push(b'"');
    let mut start = 0usize;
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

pub const DEC_DIGITS_LUT: &[u8; 200] = b"\
0001020304050607080910111213141516171819\
2021222324252627282930313233343536373839\
4041424344454647484950515253545556575859\
6061626364656667686970717273747576777879\
8081828384858687888990919293949596979899";

#[inline]
pub fn write_u64(out: &mut BytesMut, mut val: u64) {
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
    out.put_slice(&buf[pos..]);
}

#[inline]
pub fn write_i64(out: &mut BytesMut, val: i64) {
    if val < 0 {
        out.put_u8(b'-');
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
        let mut rating: Option<Rating> = None;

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

        let name = name.ok_or_else(|| self.err("missing 'name' field"))?;
        let name_clean = is_json_clean(&name);
        let category = category.ok_or_else(|| self.err("missing 'category' field"))?;
        let category_clean = is_json_clean(&category);
        let tags = tags.ok_or_else(|| self.err("missing 'tags' field"))?;
        let tags_clean = tags.iter().map(|t| is_json_clean(t)).collect();
        Ok(DatasetItem {
            id: id.ok_or_else(|| self.err("missing 'id' field"))?,
            name,
            name_clean,
            category,
            category_clean,
            price: price.ok_or_else(|| self.err("missing 'price' field"))?,
            quantity: quantity.ok_or_else(|| self.err("missing 'quantity' field"))?,
            active: active.ok_or_else(|| self.err("missing 'active' field"))?,
            tags,
            tags_clean,
            rating: rating.ok_or_else(|| self.err("missing 'rating' field"))?,
        })
    }

    fn parse_rating(&mut self) -> Result<Rating, String> {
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

        Ok(Rating {
            score: score.ok_or_else(|| self.err("missing 'rating.score' field"))?,
            count: count.ok_or_else(|| self.err("missing 'rating.count' field"))?,
        })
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
        assert_eq!(
            items[0].tags,
            vec!["sale", "heavy-duty", "a\"b\\c\nA\u{1F600}"]
        );
        assert_eq!(items[0].rating.score, 48);
        assert_eq!(items[0].rating.count, 53);
        assert_eq!(items[1].id, i64::MIN);
        assert!(!items[1].active);
        assert!(items[1].tags.is_empty());
    }

    #[test]
    fn rejects_malformed_or_incomplete_datasets() {
        for bad in [
            b"" as &[u8],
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
                name_clean: false,
                category: "line\nbreak\t\x08\x0c\r\x01".to_owned(),
                category_clean: false,
                price: 328,
                quantity: 15,
                active: true,
                tags: vec!["sale".to_owned(), "eco".to_owned()],
                tags_clean: vec![true, true],
                rating: Rating {
                    score: 48,
                    count: 53,
                },
            },
            DatasetItem {
                id: 2,
                name: "Plain".to_owned(),
                name_clean: true,
                category: "tools".to_owned(),
                category_clean: true,
                price: 10,
                quantity: 3,
                active: false,
                tags: vec![],
                tags_clean: vec![],
                rating: Rating { score: 5, count: 9 },
            },
        ];
        let mut out = BytesMut::new();
        serialize_items_into(&items, 4, &mut out);
        let text = std::str::from_utf8(&out).unwrap();
        assert_eq!(
            text,
            r#"{"items":[{"id":1,"name":"Alpha \"Pro\"\\1","category":"line\nbreak\t\b\f\r\u0001","price":328,"quantity":15,"active":true,"tags":["sale","eco"],"rating":{"score":48,"count":53},"total":19680},{"id":2,"name":"Plain","category":"tools","price":10,"quantity":3,"active":false,"tags":[],"rating":{"score":5,"count":9},"total":120}],"count":2}"#
        );

        serialize_items_into(&items[..1], -2, &mut out);
        assert!(
            std::str::from_utf8(&out)
                .unwrap()
                .ends_with(r#""total":-9840}],"count":1}"#)
        );
    }

    #[test]
    fn formats_integer_boundaries_without_overflow() {
        for n in [0i64, 1, -1, 9, 10, 99, 100, -100, 9999, i64::MAX, i64::MIN] {
            let mut out = BytesMut::new();
            write_i64(&mut out, n);
            assert_eq!(std::str::from_utf8(&out).unwrap(), n.to_string());
        }
    }
}

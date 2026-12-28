//! Caph entrypoint wired with HttpArena in-process Rust modules (`httparena`
//! and `httparena_json`).
//!
//! Every request (including `/spec` and `/spec/headers`) traverses Caph's
//! normal HTTP/1.1, HTTP/2, and HTTP/3 parsers, framing checks, slow-attack
//! defenses, TLS stack, and routing behind the same module as `/baseline11`
//! and `/baseline2`.

mod json;

use std::{
    io,
    path::Path,
    process::ExitCode,
    sync::Arc,
};

use caph_proxy::{Module, ModuleRegistry, ModuleRequest, ModuleResponse};
use json::{DatasetItem, parse_dataset, serialize_items_response, write_i64};

const DATASET_PATH: &str = "/data/dataset.json";

/// Parses an ASCII base-10 signed 64-bit integer without allocating.
#[inline]
fn parse_i64_bytes(bytes: &[u8]) -> Option<i64> {
    if bytes.is_empty() {
        return None;
    }
    let (neg, digits) = match bytes[0] {
        b'-' => (true, &bytes[1..]),
        b'+' => (false, &bytes[1..]),
        _ => (false, bytes),
    };
    if digits.is_empty() {
        return None;
    }
    let mut mag: u64 = 0;
    for &b in digits {
        if !b.is_ascii_digit() {
            return None;
        }
        mag = mag.checked_mul(10)?.checked_add((b - b'0') as u64)?;
    }
    if neg {
        const MIN_ABS: u64 = (i64::MAX as u64) + 1;
        if mag > MIN_ABS {
            return None;
        }
        if mag == MIN_ABS {
            Some(i64::MIN)
        } else {
            Some(-(mag as i64))
        }
    } else {
        i64::try_from(mag).ok()
    }
}

/// Sums every integer query parameter value (`key=val&...`), skipping
/// unparseable entries and using wrapping 64-bit arithmetic.
#[inline]
fn sum_query_ints(query: &[u8]) -> i64 {
    if query.is_empty() {
        return 0;
    }
    let mut sum: i64 = 0;
    for part in query.split(|&b| b == b'&') {
        if let Some(eq) = part.iter().position(|&b| b == b'=')
            && let Some(n) = parse_i64_bytes(&part[eq + 1..])
        {
            sum = sum.wrapping_add(n);
        }
    }
    sum
}

/// Extracts the first `m=<int>` query parameter, defaulting to `1` when absent
/// or unparseable.
#[inline]
fn parse_multiplier(query: &[u8]) -> i64 {
    if query.is_empty() {
        return 1;
    }
    for part in query.split(|&b| b == b'&') {
        if let Some(val) = part.strip_prefix(b"m=") {
            return parse_i64_bytes(val).unwrap_or(1);
        }
    }
    1
}

/// Parses `{count}` from `/json/{count}` within `1..=max_len`.
#[inline]
fn parse_json_count(path: &[u8], max_len: usize) -> Option<usize> {
    if path.len() <= 6 || !path[..6].eq_ignore_ascii_case(b"/json/") {
        return None;
    }
    let digits = &path[6..];
    if digits.is_empty() {
        return None;
    }
    let mut val: usize = 0;
    for &b in digits {
        if !b.is_ascii_digit() {
            return None;
        }
        val = val.checked_mul(10)?.checked_add((b - b'0') as usize)?;
    }
    (1..=max_len).contains(&val).then_some(val)
}

/// Handles `/baseline11`, `/baseline2`, `/pipeline`, and `/spec` behind the
/// exact same Caph parser, listener, and module pipeline.
struct HttpArenaBaseline;

impl Module for HttpArenaBaseline {
    #[inline]
    fn needs_headers(&self) -> bool {
        false
    }

    #[inline]
    fn accepts_empty_headers(&self) -> bool {
        true
    }

    #[inline]
    fn accepts_body(&self) -> bool {
        true
    }

    #[inline]
    fn max_body_bytes(&self) -> usize {
        25 * 1024 * 1024
    }

    fn handle(&self, req: &ModuleRequest<'_>, resp: &mut ModuleResponse) {
        if req.path.eq_ignore_ascii_case(b"/baseline11")
            || req.path.eq_ignore_ascii_case(b"/baseline2")
        {
            match req.method {
                b"GET" | b"HEAD" | b"POST" => {
                    let mut sum = sum_query_ints(req.query);
                    if req.method == b"POST" && !req.body.is_empty() {
                        let trimmed = req.body.trim_ascii();
                        if let Some(n) = parse_i64_bytes(trimmed) {
                            sum = sum.wrapping_add(n);
                        }
                    }
                    resp.set_status(200);
                    resp.set_content_type(b"text/plain");
                    resp.body_mut().clear();
                    write_i64(resp.body_mut(), sum);
                }
                _ => {
                    resp.set_status(405);
                    resp.set_content_type(b"text/plain");
                    resp.push_header(b"Allow", b"GET, HEAD, POST");
                    resp.set_body(b"Method Not Allowed");
                }
            }
            return;
        }

        if req.path.eq_ignore_ascii_case(b"/pipeline") {
            match req.method {
                b"GET" | b"HEAD" => {
                    resp.set_status(200);
                    resp.set_content_type(b"text/plain");
                    resp.set_body(b"ok");
                }
                _ => {
                    resp.set_status(405);
                    resp.set_content_type(b"text/plain");
                    resp.push_header(b"Allow", b"GET, HEAD");
                    resp.set_body(b"Method Not Allowed");
                }
            }
            return;
        }

        if req.path.eq_ignore_ascii_case(b"/spec") {
            match req.method {
                b"GET" | b"HEAD" => {
                    resp.set_status(200);
                    resp.set_content_type(b"text/plain");
                    resp.set_body(b"spec ok");
                }
                b"OPTIONS" => {
                    resp.set_status(200);
                    resp.set_content_type(b"text/plain");
                    resp.push_header(b"Allow", b"GET, HEAD, POST, OPTIONS");
                    resp.body_mut().clear();
                }
                b"POST" => {
                    resp.set_status(200);
                    resp.set_content_type(b"application/octet-stream");
                    resp.set_body(req.body);
                }
                _ => {
                    resp.set_status(405);
                    resp.set_content_type(b"text/plain");
                    resp.push_header(b"Allow", b"GET, HEAD, POST, OPTIONS");
                    resp.set_body(b"Method Not Allowed");
                }
            }
            return;
        }

        resp.set_status(404);
        resp.set_content_type(b"text/plain");
        resp.set_body(b"Not Found");
    }
}

/// Handles `/spec/headers` by echoing incoming request headers verbatim.
struct HttpArenaHeaders;

impl Module for HttpArenaHeaders {
    #[inline]
    fn needs_headers(&self) -> bool {
        true
    }

    #[inline]
    fn accepts_body(&self) -> bool {
        true
    }

    #[inline]
    fn max_body_bytes(&self) -> usize {
        25 * 1024 * 1024
    }

    fn handle(&self, req: &ModuleRequest<'_>, resp: &mut ModuleResponse) {
        if !req.path.eq_ignore_ascii_case(b"/spec/headers") {
            resp.set_status(404);
            resp.set_content_type(b"text/plain");
            resp.set_body(b"Not Found");
            return;
        }
        match req.method {
            b"GET" | b"POST" => {
                resp.set_status(200);
                resp.set_content_type(b"text/plain");
                let body = resp.body_mut();
                body.clear();
                for (name, value) in req.headers.iter() {
                    body.extend_from_slice(name);
                    body.extend_from_slice(b": ");
                    body.extend_from_slice(value);
                    body.push(b'\n');
                }
            }
            _ => {
                resp.set_status(405);
                resp.set_content_type(b"text/plain");
                resp.push_header(b"Allow", b"GET, POST");
                resp.set_body(b"Method Not Allowed");
            }
        }
    }
}

/// Handles `/json/{count}?m={multiplier}` by serializing parsed startup values
/// freshly on every request.
struct HttpArenaJson {
    dataset: Vec<DatasetItem>,
}

impl HttpArenaJson {
    fn load_from_path(path: &Path) -> Result<Self, String> {
        match std::fs::read(path) {
            Ok(raw) => {
                let dataset = parse_dataset(&raw)
                    .map_err(|e| format!("httparena_json: malformed {}: {e}", path.display()))?;
                Ok(Self { dataset })
            }
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(Self {
                dataset: Vec::new(),
            }),
            Err(e) => Err(format!(
                "httparena_json: failed to read {}: {e}",
                path.display()
            )),
        }
    }
}

impl Module for HttpArenaJson {
    #[inline]
    fn needs_headers(&self) -> bool {
        false
    }

    #[inline]
    fn accepts_empty_headers(&self) -> bool {
        true
    }

    #[inline]
    fn accepts_body(&self) -> bool {
        false
    }

    fn handle(&self, req: &ModuleRequest<'_>, resp: &mut ModuleResponse) {
        if !matches!(req.method, b"GET" | b"HEAD") {
            resp.set_status(405);
            resp.set_content_type(b"text/plain");
            resp.push_header(b"Allow", b"GET, HEAD");
            resp.set_body(b"Method Not Allowed");
            return;
        }
        if self.dataset.is_empty() {
            resp.set_status(503);
            resp.set_content_type(b"text/plain");
            resp.set_body(b"Dataset Unavailable");
            return;
        }
        let Some(count) = parse_json_count(req.path, self.dataset.len()) else {
            resp.set_status(400);
            resp.set_content_type(b"text/plain");
            resp.set_body(b"Bad Request");
            return;
        };
        let m = parse_multiplier(req.query);
        resp.set_status(200);
        resp.set_content_type(b"application/json");
        serialize_items_response(&self.dataset[..count], m, resp.body_mut());
    }
}

fn main() -> ExitCode {
    let json_mod = match HttpArenaJson::load_from_path(Path::new(DATASET_PATH)) {
        Ok(m) => m,
        Err(err) => {
            eprintln!("{err}");
            return ExitCode::FAILURE;
        }
    };

    let mut registry = ModuleRegistry::new();
    registry.register("httparena", Arc::new(HttpArenaBaseline));
    registry.register("httparena_headers", Arc::new(HttpArenaHeaders));
    registry.register("httparena_json", Arc::new(json_mod));
    caph::main_with_modules(registry)
}

#[cfg(test)]
mod tests {
    use std::net::IpAddr;

    use caph_proxy::ModuleHeaders;

    use super::*;

    fn mk_req<'a>(
        method: &'a [u8],
        path: &'a [u8],
        query: &'a [u8],
        headers: ModuleHeaders<'a>,
        body: &'a [u8],
    ) -> ModuleRequest<'a> {
        ModuleRequest {
            method,
            path,
            query,
            headers,
            body,
            scheme: "http",
            port: 8080,
            remote: "127.0.0.1".parse::<IpAddr>().unwrap(),
        }
    }

    #[test]
    fn parses_integers_and_queries() {
        assert_eq!(parse_i64_bytes(b"0"), Some(0));
        assert_eq!(parse_i64_bytes(b"42"), Some(42));
        assert_eq!(parse_i64_bytes(b"+42"), Some(42));
        assert_eq!(parse_i64_bytes(b"-42"), Some(-42));
        assert_eq!(parse_i64_bytes(b"9223372036854775807"), Some(i64::MAX));
        assert_eq!(parse_i64_bytes(b"-9223372036854775808"), Some(i64::MIN));
        assert_eq!(parse_i64_bytes(b"9223372036854775808"), None);
        assert_eq!(parse_i64_bytes(b"-9223372036854775809"), None);
        assert_eq!(parse_i64_bytes(b""), None);
        assert_eq!(parse_i64_bytes(b"-"), None);
        assert_eq!(parse_i64_bytes(b"+"), None);
        assert_eq!(parse_i64_bytes(b"12a"), None);

        assert_eq!(sum_query_ints(b""), 0);
        assert_eq!(sum_query_ints(b"a=13&b=42"), 55);
        assert_eq!(sum_query_ints(b"a=10&bad=xyz&c=-3&noval"), 7);
        assert_eq!(sum_query_ints(b"a=9223372036854775807&b=1"), i64::MIN);

        assert_eq!(parse_multiplier(b""), 1);
        assert_eq!(parse_multiplier(b"a=2&m=7&m=9"), 7);
        assert_eq!(parse_multiplier(b"m=invalid"), 1);
        assert_eq!(parse_multiplier(b"m=-3"), -3);
        assert_eq!(parse_multiplier(b"mm=5"), 1);

        assert_eq!(parse_json_count(b"/json/1", 50), Some(1));
        assert_eq!(parse_json_count(b"/json/50", 50), Some(50));
        assert_eq!(parse_json_count(b"/json/0", 50), None);
        assert_eq!(parse_json_count(b"/json/51", 50), None);
        assert_eq!(parse_json_count(b"/json/+5", 50), None);
        assert_eq!(parse_json_count(b"/json/5/extra", 50), None);
    }

    #[test]
    fn baseline_module_handles_get_post_pipeline_and_405() {
        let m = HttpArenaBaseline;
        let mut resp = ModuleResponse::new();

        m.handle(&mk_req(b"GET", b"/baseline11", b"a=13&b=42", ModuleHeaders::Empty, b""), &mut resp);
        assert_eq!(resp.status, 200);
        assert_eq!(resp.content_type, Some(b"text/plain".as_slice()));
        assert_eq!(resp.body, b"55");

        resp.reset();
        m.handle(&mk_req(b"POST", b"/baseline11", b"a=13&b=42", ModuleHeaders::Empty, b" 20\r\n"), &mut resp);
        assert_eq!(resp.status, 200);
        assert_eq!(resp.body, b"75");

        resp.reset();
        m.handle(&mk_req(b"GET", b"/baseline2", b"x=-5&y=12", ModuleHeaders::Empty, b""), &mut resp);
        assert_eq!(resp.status, 200);
        assert_eq!(resp.body, b"7");

        resp.reset();
        m.handle(&mk_req(b"GET", b"/pipeline", b"", ModuleHeaders::Empty, b""), &mut resp);
        assert_eq!(resp.status, 200);
        assert_eq!(resp.body, b"ok");

        resp.reset();
        m.handle(&mk_req(b"DELETE", b"/baseline11", b"", ModuleHeaders::Empty, b""), &mut resp);
        assert_eq!(resp.status, 405);
    }

    #[test]
    fn json_module_handles_valid_bad_request_and_unavailable() {
        let empty = HttpArenaJson { dataset: Vec::new() };
        let mut resp = ModuleResponse::new();
        empty.handle(&mk_req(b"GET", b"/json/1", b"m=2", ModuleHeaders::Empty, b""), &mut resp);
        assert_eq!(resp.status, 503);

        let loaded = HttpArenaJson {
            dataset: vec![DatasetItem {
                id: 1,
                name: "Widget".to_owned(),
                category: "tools".to_owned(),
                price: 10,
                quantity: 5,
                active: true,
                tags: vec!["fast".to_owned()],
                score: 99,
                rating_count: 12,
            }],
        };

        resp.reset();
        loaded.handle(&mk_req(b"GET", b"/json/1", b"m=3", ModuleHeaders::Empty, b""), &mut resp);
        assert_eq!(resp.status, 200);
        assert_eq!(resp.content_type, Some(b"application/json".as_slice()));
        assert_eq!(
            std::str::from_utf8(&resp.body).unwrap(),
            r#"{"items":[{"id":1,"name":"Widget","category":"tools","price":10,"quantity":5,"active":true,"tags":["fast"],"rating":{"score":99,"count":12},"total":150}],"count":1}"#
        );

        resp.reset();
        loaded.handle(&mk_req(b"GET", b"/json/2", b"", ModuleHeaders::Empty, b""), &mut resp);
        assert_eq!(resp.status, 400);

        resp.reset();
        loaded.handle(&mk_req(b"POST", b"/json/1", b"", ModuleHeaders::Empty, b""), &mut resp);
        assert_eq!(resp.status, 405);
    }

    #[test]
    fn spec_module_handles_all_contract_methods_and_headers() {
        let m = HttpArenaBaseline;
        let mut resp = ModuleResponse::new();

        m.handle(&mk_req(b"GET", b"/spec", b"", ModuleHeaders::Empty, b""), &mut resp);
        assert_eq!(resp.status, 200);
        assert_eq!(resp.content_type, Some(b"text/plain".as_slice()));
        assert_eq!(resp.body, b"spec ok");

        resp.reset();
        m.handle(&mk_req(b"OPTIONS", b"/spec", b"", ModuleHeaders::Empty, b"discarded"), &mut resp);
        assert_eq!(resp.status, 200);
        assert!(resp.body.is_empty());
        assert!(resp.extra_headers.iter().any(|(k, v)| k == b"Allow" && v == b"GET, HEAD, POST, OPTIONS"));

        resp.reset();
        let bin = [0u8, 1, 2, 255, 10, 13];
        m.handle(&mk_req(b"POST", b"/spec", b"", ModuleHeaders::Empty, &bin), &mut resp);
        assert_eq!(resp.status, 200);
        assert_eq!(resp.content_type, Some(b"application/octet-stream".as_slice()));
        assert_eq!(resp.body, bin);

        resp.reset();
        let h = HttpArenaHeaders;
        assert!(HttpArenaBaseline.accepts_empty_headers());
        assert!(!HttpArenaBaseline.needs_headers());
        assert!(!h.accepts_empty_headers());
        assert!(h.needs_headers());
        assert!(HttpArenaJson { dataset: Vec::new() }.accepts_empty_headers());
        let hdrs: [(&[u8], &[u8]); 2] = [(b"Host", b"localhost"), (b"X-Spec-Probe", b"abc123")];
        h.handle(&mk_req(b"POST", b"/spec/headers", b"", ModuleHeaders::Slice(&hdrs), b"ignored"), &mut resp);
        assert_eq!(resp.status, 200);
        assert_eq!(resp.content_type, Some(b"text/plain".as_slice()));
        assert_eq!(resp.body, b"Host: localhost\nX-Spec-Probe: abc123\n");

        resp.reset();
        m.handle(&mk_req(b"PUT", b"/spec", b"", ModuleHeaders::Empty, b""), &mut resp);
        assert_eq!(resp.status, 405);
    }
}

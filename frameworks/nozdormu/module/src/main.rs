mod json;

use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::sync::Arc;

use bytes::BytesMut;
use clap::Parser;
use json::{DatasetItem, load_dataset};
use mimalloc::MiMalloc;
use nozdormu_edge::{
    EdgeConfig, EdgeModule, EdgeRuntime, ModuleCapabilities, ModuleRegistry, ModuleRequest,
    ModuleResponse,
};

#[global_allocator]
static GLOBAL: MiMalloc = MiMalloc;

const DATASET_PATH: &str = "/data/dataset.json";
const MAX_SPEC_BODY_BYTES: usize = 25 * 1024 * 1024;

#[derive(Debug, Parser)]
struct Cli {
    #[arg(long)]
    config: PathBuf,
}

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
    if digits.len() <= 18 {
        let mut acc: i64 = 0;
        for &b in digits {
            let d = b.wrapping_sub(b'0');
            if d > 9 {
                return None;
            }
            acc = acc * 10 + i64::from(d);
        }
        return Some(if neg { -acc } else { acc });
    }
    let mut acc: u64 = 0;
    for &b in digits {
        let d = b.wrapping_sub(b'0');
        if d > 9 {
            return None;
        }
        acc = acc.checked_mul(10)?.checked_add(u64::from(d))?;
    }
    if neg {
        if acc == (i64::MAX as u64) + 1 {
            Some(i64::MIN)
        } else {
            i64::try_from(acc).ok().map(|v| -v)
        }
    } else {
        i64::try_from(acc).ok()
    }
}

#[inline]
fn write_i64_into(val: i64, out: &mut BytesMut) {
    out.clear();
    if (0..10).contains(&val) {
        out.extend_from_slice(&[b'0' + (val as u8)]);
        return;
    }
    if (10..100).contains(&val) {
        let v = val as u8;
        out.extend_from_slice(&[b'0' + (v / 10), b'0' + (v % 10)]);
        return;
    }
    json::write_i64(out, val);
}

/// Fast single-pass ASCII query parameter integer summer (zero iterator overhead).
#[inline]
fn sum_query_ints(query: &[u8]) -> i64 {
    let len = query.len();
    if len == 0 {
        return 0;
    }
    let mut sum: i64 = 0;
    let mut i = 0usize;
    while i < len {
        while i < len && query[i] != b'=' && query[i] != b'&' {
            i += 1;
        }
        if i >= len {
            break;
        }
        if query[i] == b'&' {
            i += 1;
            continue;
        }
        let val_start = i + 1;
        let mut val_end = val_start;
        while val_end < len && query[val_end] != b'&' {
            val_end += 1;
        }
        if let Some(n) = parse_i64_bytes(&query[val_start..val_end]) {
            sum = sum.wrapping_add(n);
        }
        i = val_end + 1;
    }
    sum
}

#[inline]
fn parse_multiplier(query: &[u8]) -> i64 {
    if let Some(rest) = query.strip_prefix(b"m=") {
        if rest.len() == 1 {
            let d = rest[0].wrapping_sub(b'0');
            if d <= 9 {
                return i64::from(d);
            }
        }
        if !rest.contains(&b'&') {
            return parse_i64_bytes(rest).unwrap_or(1);
        }
    }
    for part in query.split(|&b| b == b'&') {
        if let Some(val) = part.strip_prefix(b"m=") {
            return parse_i64_bytes(val).unwrap_or(1);
        }
    }
    1
}

#[inline]
fn parse_json_count(path: &[u8], max_len: usize) -> Option<usize> {
    let rest = path.strip_prefix(b"/json/")?;
    let val = match rest {
        [] => return None,
        &[d] => {
            let v = d.wrapping_sub(b'0');
            if v > 9 {
                return None;
            }
            usize::from(v)
        }
        &[d1, d2] => {
            let v1 = d1.wrapping_sub(b'0');
            let v2 = d2.wrapping_sub(b'0');
            if v1 > 9 || v2 > 9 {
                return None;
            }
            usize::from(v1) * 10 + usize::from(v2)
        }
        _ => {
            let mut val: usize = 0;
            for &b in rest {
                let d = b.wrapping_sub(b'0');
                if d > 9 {
                    return None;
                }
                val = val.checked_mul(10)?.checked_add(usize::from(d))?;
            }
            val
        }
    };
    (1..=max_len).contains(&val).then_some(val)
}

struct HttpArenaBaseline;

impl EdgeModule for HttpArenaBaseline {
    fn capabilities(&self) -> ModuleCapabilities {
        ModuleCapabilities {
            needs_headers: false,
            accepts_body: true,
            max_body_bytes: MAX_SPEC_BODY_BYTES,
        }
    }

    fn handle(&self, req: &ModuleRequest<'_>, resp: &mut ModuleResponse) {
        if req.path == b"/baseline11" || req.path == b"/baseline2" {
            match req.method {
                b"GET" | b"HEAD" | b"POST" => {
                    let mut sum = sum_query_ints(req.query);
                    if req.method == b"POST" && !req.body.is_empty() {
                        if let Some(n) = parse_i64_bytes(req.body.trim_ascii()) {
                            sum = sum.wrapping_add(n);
                        }
                    }
                    resp.set_status(200);
                    resp.set_content_type("text/plain");
                    write_i64_into(sum, resp.body_mut());
                }
                _ => {
                    resp.set_status(405);
                    resp.set_content_type("text/plain");
                    resp.insert_header("allow", "GET, HEAD, POST");
                    resp.set_body(b"Method Not Allowed");
                }
            }
            return;
        }
        if req.path.eq_ignore_ascii_case(b"/baseline11")
            || req.path.eq_ignore_ascii_case(b"/baseline2")
        {
            match req.method {
                b"GET" | b"HEAD" | b"POST" => {
                    let mut sum = sum_query_ints(req.query);
                    if req.method == b"POST" && !req.body.is_empty() {
                        if let Some(n) = parse_i64_bytes(req.body.trim_ascii()) {
                            sum = sum.wrapping_add(n);
                        }
                    }
                    resp.set_status(200);
                    resp.set_content_type("text/plain");
                    write_i64_into(sum, resp.body_mut());
                }
                _ => {
                    resp.set_status(405);
                    resp.set_content_type("text/plain");
                    resp.insert_header("allow", "GET, HEAD, POST");
                    resp.set_body(b"Method Not Allowed");
                }
            }
            return;
        }
        if req.path == b"/pipeline" || req.path.eq_ignore_ascii_case(b"/pipeline") {
            match req.method {
                b"GET" | b"HEAD" => {
                    resp.set_status(200);
                    resp.set_content_type("text/plain");
                    resp.set_body(b"ok");
                }
                _ => {
                    resp.set_status(405);
                    resp.set_content_type("text/plain");
                    resp.insert_header("allow", "GET, HEAD");
                    resp.set_body(b"Method Not Allowed");
                }
            }
            return;
        }
        if req.path == b"/spec" || req.path.eq_ignore_ascii_case(b"/spec") {
            match req.method {
                b"GET" | b"HEAD" => {
                    resp.set_status(200);
                    resp.set_content_type("text/plain");
                    resp.set_body(b"spec ok");
                }
                b"OPTIONS" => {
                    resp.set_status(200);
                    resp.set_content_type("text/plain");
                    resp.insert_header("allow", "GET, HEAD, POST, OPTIONS");
                    resp.body_mut().clear();
                }
                b"POST" => {
                    resp.set_status(200);
                    resp.set_content_type("application/octet-stream");
                    resp.set_body(req.body);
                }
                _ => {
                    resp.set_status(405);
                    resp.set_content_type("text/plain");
                    resp.insert_header("allow", "GET, HEAD, POST, OPTIONS");
                    resp.set_body(b"Method Not Allowed");
                }
            }
            return;
        }
        resp.set_status(404);
        resp.set_content_type("text/plain");
        resp.set_body(b"Not Found");
    }
}

struct HttpArenaHeaders;

impl EdgeModule for HttpArenaHeaders {
    fn capabilities(&self) -> ModuleCapabilities {
        ModuleCapabilities {
            needs_headers: true,
            accepts_body: true,
            max_body_bytes: MAX_SPEC_BODY_BYTES,
        }
    }

    fn handle(&self, req: &ModuleRequest<'_>, resp: &mut ModuleResponse) {
        if !req.path.eq_ignore_ascii_case(b"/spec/headers") {
            resp.set_status(404);
            resp.set_content_type("text/plain");
            resp.set_body(b"Not Found");
            return;
        }
        match req.method {
            b"GET" | b"POST" => {
                resp.set_status(200);
                resp.set_content_type("text/plain");
                let body = resp.body_mut();
                body.clear();
                for (name, value) in req.headers {
                    body.extend_from_slice(name);
                    body.extend_from_slice(b": ");
                    body.extend_from_slice(value);
                    body.extend_from_slice(b"\n");
                }
            }
            _ => {
                resp.set_status(405);
                resp.set_content_type("text/plain");
                resp.insert_header("allow", "GET, POST");
                resp.set_body(b"Method Not Allowed");
            }
        }
    }
}

struct HttpArenaJson {
    dataset: Vec<DatasetItem>,
    prefix_max_bytes: Vec<usize>,
}

impl EdgeModule for HttpArenaJson {
    fn capabilities(&self) -> ModuleCapabilities {
        ModuleCapabilities {
            needs_headers: false,
            accepts_body: false,
            max_body_bytes: 0,
        }
    }

    fn handle(&self, req: &ModuleRequest<'_>, resp: &mut ModuleResponse) {
        if req.method != b"GET" && req.method != b"HEAD" {
            resp.set_status(405);
            resp.set_content_type("text/plain");
            resp.insert_header("allow", "GET, HEAD");
            resp.set_body(b"Method Not Allowed");
            return;
        }
        let Some(count) = parse_json_count(req.path, self.dataset.len()) else {
            resp.set_status(404);
            resp.set_content_type("text/plain");
            resp.set_body(b"Not Found");
            return;
        };
        let mult = parse_multiplier(req.query);
        resp.set_status(200);
        resp.set_content_type("application/json");
        let items = &self.dataset[..count];
        let max_len = self.prefix_max_bytes[count];
        let written =
            json::serialize_items_into_slice(items, mult, resp.framed_body_slice_mut(max_len));
        resp.commit_framed_body(written);
    }
}

async fn wait_for_shutdown_signal() {
    #[cfg(unix)]
    {
        use tokio::signal::unix::{SignalKind, signal};
        let mut term = signal(SignalKind::terminate()).ok();
        tokio::select! {
            _ = tokio::signal::ctrl_c() => {}
            _ = async {
                if let Some(ref mut s) = term {
                    s.recv().await;
                } else {
                    std::future::pending::<()>().await;
                }
            } => {}
        }
    }
    #[cfg(not(unix))]
    {
        let _ = tokio::signal::ctrl_c().await;
    }
}

fn main() -> ExitCode {
    let cli = Cli::parse();
    let cfg = match EdgeConfig::from_toml_file(&cli.config) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("nozdormu-httparena config error: {e}");
            return ExitCode::FAILURE;
        }
    };
    let dataset = match load_dataset(Path::new(DATASET_PATH)) {
        Ok(d) => d,
        Err(e) => {
            eprintln!("nozdormu-httparena dataset error: {e}");
            return ExitCode::FAILURE;
        }
    };
    let prefix_max_bytes = json::build_prefix_max_bytes(&dataset);
    let mut registry = ModuleRegistry::new();
    registry.register("httparena", HttpArenaBaseline);
    registry.register("httparena_headers", HttpArenaHeaders);
    registry.register(
        "httparena_json",
        HttpArenaJson {
            dataset,
            prefix_max_bytes,
        },
    );
    let modules = Arc::new(registry);

    let workers = cfg.workers.unwrap_or_else(|| {
        std::thread::available_parallelism().map_or(2, std::num::NonZeroUsize::get)
    });
    let dedicated_io = cfg.reuse_port && cfg.effective_listeners_per_addr() > 1;
    let ctrl_threads = if dedicated_io { 1 } else { workers.max(1) };

    let rt = match tokio::runtime::Builder::new_multi_thread()
        .worker_threads(ctrl_threads)
        .max_blocking_threads(workers.clamp(4, 16))
        .thread_name("nozdormu-ctrl")
        .enable_all()
        .build()
    {
        Ok(rt) => rt,
        Err(e) => {
            eprintln!("nozdormu-httparena runtime error: {e}");
            return ExitCode::FAILURE;
        }
    };

    rt.block_on(async move {
        let handle = match EdgeRuntime::start_async_with_modules(&cfg, modules).await {
            Ok(h) => h,
            Err(e) => {
                eprintln!("nozdormu-httparena start error: {e}");
                return ExitCode::FAILURE;
            }
        };
        wait_for_shutdown_signal().await;
        handle.shutdown().await;
        ExitCode::SUCCESS
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_and_formats_integers_exact() {
        assert_eq!(parse_i64_bytes(b"0"), Some(0));
        assert_eq!(parse_i64_bytes(b"-42"), Some(-42));
        assert_eq!(parse_i64_bytes(b"9223372036854775807"), Some(i64::MAX));
        assert_eq!(parse_i64_bytes(b"-9223372036854775808"), Some(i64::MIN));
        assert_eq!(parse_i64_bytes(b"abc"), None);

        let mut buf = BytesMut::new();
        for v in [0, 1, -1, 55, -123456, i64::MAX, i64::MIN] {
            write_i64_into(v, &mut buf);
            assert_eq!(std::str::from_utf8(&buf).unwrap(), v.to_string());
        }
    }

    #[test]
    fn streams_json_items_accurately() {
        let items = vec![DatasetItem {
            id: 1,
            name: "Widget".to_owned(),
            name_clean: true,
            category: "tools".to_owned(),
            category_clean: true,
            price: 15,
            quantity: 3,
            active: true,
            tags: vec!["fast".to_owned()],
            tags_clean: vec![true],
            rating: json::Rating {
                score: 5,
                count: 10,
            },
        }];
        let mut buf = BytesMut::new();
        json::serialize_items_into(&items, 2, &mut buf);
        let text = std::str::from_utf8(&buf).unwrap();
        assert_eq!(
            text,
            r#"{"items":[{"id":1,"name":"Widget","category":"tools","price":15,"quantity":3,"active":true,"tags":["fast"],"rating":{"score":5,"count":10},"total":90}],"count":1}"#
        );
    }

    #[test]
    fn slice_serializer_matches_vec_serializer_byte_for_byte() {
        let items = vec![
            DatasetItem {
                id: i64::MIN,
                name: "A\"B\\C\nD\t\u{0007}".to_owned(),
                name_clean: false,
                category: "cat\r\u{0008}\u{000c}".to_owned(),
                category_clean: false,
                price: -42,
                quantity: 100,
                active: false,
                tags: vec!["x".to_owned(), "y\"z".to_owned(), "plain".to_owned()],
                tags_clean: vec![true, false, true],
                rating: json::Rating {
                    score: 0,
                    count: i64::MAX,
                },
            },
            DatasetItem {
                id: 7,
                name: "Simple".to_owned(),
                name_clean: true,
                category: "books".to_owned(),
                category_clean: true,
                price: 9,
                quantity: 99,
                active: true,
                tags: vec![],
                tags_clean: vec![],
                rating: json::Rating {
                    score: 5,
                    count: 1,
                },
            },
        ];
        for mult in [-3, 0, 1, 8] {
            let mut expected = BytesMut::new();
            json::serialize_items_into(&items, mult, &mut expected);
            let mut buf = vec![0u8; json::max_serialized_bytes(&items)];
            let written = json::serialize_items_into_slice(&items, mult, &mut buf);
            assert_eq!(&buf[..written], expected.as_ref());

            let mut mod_resp = ModuleResponse::new();
            mod_resp.set_status(200);
            mod_resp.set_content_type("application/json");
            let w2 = json::serialize_items_into_slice(
                &items,
                mult,
                mod_resp.framed_body_slice_mut(json::max_serialized_bytes(&items)),
            );
            mod_resp.commit_framed_body(w2);
            assert_eq!(mod_resp.body_bytes(), expected.as_ref());
        }
    }
}

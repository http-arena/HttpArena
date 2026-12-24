//! HttpArena entry for akio (https://github.com/lesismal/akio).
//!
//! Two runtime modes controlled by `AKIO_MODE`:
//! * `epoll-workstealing` (default, `akio`): `Backend::Epoll` + `Scheduling::WorkStealing`.
//! * `uring-eventloops` (`akio-tuned`): `Backend::IoUring` + `Scheduling::EventLoops`.
//!
//! Listeners in standalone mode:
//! * 8080/tcp: HTTP/1.1 + HTTP/2 prior knowledge, WebSocket echo (`/ws`), gRPC h2c.
//! * 8082/tcp: HTTP/2 cleartext prior knowledge (h2c).
//! * 8081/tcp: HTTP/1.1 over TLS (ALPN `http/1.1`).
//! * 8443/tcp: HTTP/2 over TLS (ALPN `h2`, `http/1.1`), gRPC over TLS.
//! * 8443/udp: HTTP/3 over akio's own QUIC.
//! * 9000/tcp: opt-in TLS hardening listener (`/certs-tls`, live certificate reload via `CertStore`).
//!
//! Edge (`AKIO_EDGE=1`) and backend (`AKIO_BACKEND=1`) roles serve `gateway-64`, `gateway-h3`,
//! and `production-stack`.

use std::{
    net::SocketAddr,
    sync::{Arc, OnceLock},
    time::Duration,
};

use akio::{
    Backend, Engine, Listener, Scheduling, UringConfig, WorkStealingConfig,
    tls::{CertStore, Certificate, CertifiedKey, PrivateKey, ServerConfig, Tls},
};
use akio_http::{
    Context, HttpConfig, Router, Streaming, WsOptions,
    client::{Client, ClientOptions},
    files::Files,
    json, json_key, json_object,
    message::Response,
    middleware::{Compress, compress},
    serve_with,
    ws::{MessageRef, WsHandler, WsSender},
};
use serde::Deserialize;
use serde_json::Value;

mod db;
mod gateway;
mod grpc;
mod parse;

#[global_allocator]
static GLOBAL: mimalloc::MiMalloc = mimalloc::MiMalloc;

#[derive(Deserialize, Clone)]
struct Rating {
    score: i64,
    count: i64,
}
json_object!(Rating { score, count });

#[derive(Deserialize, Clone)]
struct Item {
    id: i64,
    name: String,
    category: String,
    price: i64,
    quantity: i64,
    active: bool,
    tags: Vec<String>,
    rating: Rating,
}

static DATASET: OnceLock<Vec<Item>> = OnceLock::new();

fn load_dataset() -> Vec<Item> {
    let path = std::env::var("DATASET_PATH").unwrap_or_else(|_| "/data/dataset.json".into());
    std::fs::read(path)
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default()
}

fn query_i64(ctx: &Context, name: &str) -> Option<i64> {
    ctx.req().query_param(name)?.trim().parse().ok()
}

fn baseline(ctx: &mut Context) {
    let mut sum = query_i64(ctx, "a").unwrap_or(0) + query_i64(ctx, "b").unwrap_or(0);
    if !ctx.body().is_empty() {
        if let Some(n) = std::str::from_utf8(ctx.body())
            .ok()
            .and_then(|s| s.trim().parse::<i64>().ok())
        {
            sum += n;
        }
    }
    let mut buf = itoa::Buffer::new();
    ctx.text(200, buf.format(sum));
}

fn pipeline(ctx: &mut Context) {
    ctx.text(200, "ok");
}

fn json_items(ctx: &mut Context) {
    let Some(count) = ctx.param("count").and_then(|c| c.parse::<usize>().ok()) else {
        ctx.respond(Response::new(400));
        return;
    };
    let m = query_i64(ctx, "m").unwrap_or(1);
    let data = DATASET.get().map(Vec::as_slice).unwrap_or(&[]);
    let count = count.min(data.len());
    let mut out = Vec::with_capacity(64 + count * 256);
    json::object(&mut out, |o| {
        o.field_with(json_key!("items"), |out| {
            json::array(out, |a| {
                for d in &data[..count] {
                    a.push_with(|out| {
                        json::object(out, |o| {
                            o.field(json_key!("id"), &d.id);
                            o.field(json_key!("name"), d.name.as_str());
                            o.field(json_key!("category"), d.category.as_str());
                            o.field(json_key!("price"), &d.price);
                            o.field(json_key!("quantity"), &d.quantity);
                            o.field(json_key!("active"), &d.active);
                            o.field(json_key!("tags"), &d.tags[..]);
                            o.field(json_key!("rating"), &d.rating);
                            o.field(json_key!("total"), &(d.price * d.quantity * m));
                        });
                    });
                }
            });
        });
        o.field(json_key!("count"), &count);
    });
    ctx.bytes(200, "application/json", out);
}

fn reorder_json(value: &mut Value, k: usize) {
    match value {
        Value::Array(values) => {
            let n = values.len();
            if n > 1 {
                values.reverse();
                values.rotate_right(k % n);
            }
            for v in values {
                reorder_json(v, k);
            }
        }
        Value::Object(map) => {
            for v in map.values_mut() {
                reorder_json(v, k);
            }
        }
        _ => {}
    }
}

fn json_round_trip(ctx: &mut Context) {
    let Some(k) = ctx
        .req()
        .query_param("k")
        .and_then(|s| s.trim().parse::<usize>().ok())
    else {
        ctx.respond(Response::new(400));
        return;
    };
    let Ok(mut doc) = serde_json::from_slice::<Value>(ctx.body()) else {
        ctx.respond(Response::new(400));
        return;
    };
    if !matches!(doc, Value::Object(_) | Value::Array(_)) {
        ctx.respond(Response::new(400));
        return;
    }
    reorder_json(&mut doc, k);
    match serde_json::to_vec(&doc) {
        Ok(out) => ctx.bytes(200, "application/json", out),
        Err(_) => ctx.respond(Response::new(500)),
    }
}

fn echo(ctx: &mut Context) {
    let body = ctx.body().to_vec();
    ctx.bytes(200, "application/octet-stream", body);
}

fn delay(ctx: &mut Context) {
    let Some(ms) = ctx.param("ms").and_then(|m| m.parse::<u64>().ok()) else {
        ctx.respond(Response::new(400));
        return;
    };
    let mut buf = itoa::Buffer::new();
    let body = buf.format(ms).to_owned();
    if ms == 0 {
        ctx.text(200, body);
        return;
    }
    ctx.after(Duration::from_millis(ms), move |d| {
        d.respond(Response::text(200, body));
    });
}

fn spec_get(ctx: &mut Context) {
    ctx.text(200, "spec ok");
}

fn spec_options(ctx: &mut Context) {
    ctx.respond(Response::new(200).header("Allow", "GET, HEAD, POST, OPTIONS"));
}

fn spec_headers(ctx: &mut Context) {
    let mut out = String::new();
    for (k, v) in ctx.req().headers.iter() {
        out.push_str(k);
        out.push_str(": ");
        out.push_str(v);
        out.push('\n');
    }
    ctx.text(200, out);
}

struct EchoWs;

impl WsHandler for EchoWs {
    fn on_message_ref(&mut self, ws: &WsSender, msg: MessageRef<'_>) {
        let _ = match msg {
            MessageRef::Text(t) => ws.send_text(t),
            MessageRef::Binary(b) => ws.send_binary(b),
        };
    }
}

fn build_app_router(db: Option<Arc<db::Db>>, tuned: bool) -> Router {
    let ws = WsOptions::default();
    let mut comp = Compress::default();
    comp.min_bytes = 200;
    if tuned {
        comp.level = 1;
    }

    let db_range = db.clone();
    let db_fortunes = db.clone();
    let has_redis = db.as_ref().is_some_and(|d| d.has_redis());

    let mut r = Router::new()
        .get("/json/:count", json_items)
        .get("/public/json/:count", json_items)
        .get("/async-db", move |ctx: &mut Context| {
            db::range(ctx, &db_range);
        })
        .layer(compress(comp))
        .get("/baseline11", baseline)
        .post("/baseline11", baseline)
        .get("/baseline2", baseline)
        .get("/public/baseline", baseline)
        .get("/pipeline", pipeline)
        .post("/json", json_round_trip)
        .post("/echo", echo)
        .post("/parse", Streaming(parse::parse))
        .get("/delay/:ms", delay)
        .get("/fortunes", move |ctx: &mut Context| {
            db::fortunes(ctx, &db_fortunes);
        })
        .get("/ws", move |ctx: &mut Context| {
            ctx.upgrade_websocket(EchoWs, &ws);
        })
        .get(
            "/static/*path",
            Files::new("/data/static").max_cached_bytes(1 << 20).watch(true),
        )
        .get("/spec", spec_get)
        .post("/spec", echo)
        .options("/spec", spec_options)
        .get("/spec/headers", spec_headers)
        .post("/spec/headers", spec_headers)
        .post("/benchmark.BenchmarkService/GetSum", grpc::server());

    if has_redis {
        let db_item = db.clone();
        let db_upd = db.clone();
        let db_me = db;
        r = r
            .get("/api/items/:id", move |ctx: &mut Context| {
                db::item(ctx, &db_item);
            })
            .post("/api/items/:id", move |ctx: &mut Context| {
                db::update_item(ctx, &db_upd);
            })
            .get("/api/me", move |ctx: &mut Context| {
                db::me(ctx, &db_me);
            });
    }
    r
}

fn build_edge_router(client_cell: Arc<OnceLock<Client>>) -> Router {
    Router::new()
        .get(
            "/static/*path",
            Files::new("/data/static").max_cached_bytes(1 << 20).watch(true),
        )
        .fallback(move |ctx: &mut Context| {
            gateway::proxy(ctx, &client_cell);
        })
}

fn load_tls_pair(cert_path: &str, key_path: &str) -> Option<(Vec<Certificate>, PrivateKey)> {
    let cert = std::fs::read(cert_path).ok()?;
    let key = std::fs::read(key_path).ok()?;
    Some((
        Certificate::from_pem(&cert).ok()?,
        PrivateKey::from_pem(&key).ok()?,
    ))
}

fn start_tls_check_reloader(cert_path: &str, key_path: &str) -> Option<CertStore> {
    let cert = std::fs::read(cert_path).ok()?;
    let key = std::fs::read(key_path).ok()?;
    let ck = CertifiedKey::from_pem(&cert, &key).ok()?;
    let store = CertStore::new();
    store.set_default(Some(ck));

    let store_bg = store.clone();
    let cert_p = cert_path.to_owned();
    let key_p = key_path.to_owned();
    std::thread::spawn(move || {
        let mut last_cert = cert;
        let mut last_key = key;
        loop {
            std::thread::sleep(Duration::from_millis(200));
            let Ok(c) = std::fs::read(&cert_p) else {
                continue;
            };
            let Ok(k) = std::fs::read(&key_p) else {
                continue;
            };
            if c == last_cert && k == last_key {
                continue;
            }
            if let Ok(ck) = CertifiedKey::from_pem(&c, &k) {
                store_bg.set_default(Some(ck));
                last_cert = c;
                last_key = k;
            }
        }
    });

    Some(store)
}

fn main() -> std::io::Result<()> {
    let _ = DATASET.set(load_dataset());

    let mode = std::env::var("AKIO_MODE").unwrap_or_else(|_| "epoll-workstealing".into());
    let tuned = mode == "uring-eventloops";
    let is_edge = std::env::var("AKIO_EDGE").as_deref() == Ok("1");
    let is_backend = std::env::var("AKIO_BACKEND").as_deref() == Ok("1");

    let threads = std::env::var("AKIO_THREADS")
        .ok()
        .and_then(|t| t.parse().ok())
        .unwrap_or_else(|| std::thread::available_parallelism().map_or(1, |n| n.get()));

    let configure_tcp = |l: Listener| -> Listener {
        if tuned {
            l.backend(Backend::IoUring(UringConfig::default()))
                .scheduling(Scheduling::EventLoops)
        } else {
            l.backend(Backend::Epoll)
                .scheduling(Scheduling::WorkStealing(WorkStealingConfig::default()))
        }
    };

    let mut cfg = HttpConfig::default();
    cfg.max_body_bytes = 32 << 20;
    cfg.encode_into_send_queue = true;

    let mut cfg_h1 = cfg.clone();
    cfg_h1.h2 = None;

    let any = |port: u16| SocketAddr::from(([0, 0, 0, 0], port));

    let mut b = Engine::builder().io_threads(threads);

    if is_edge {
        let client_cell: Arc<OnceLock<Client>> = Arc::new(OnceLock::new());
        b = b.client_threads(threads);
        if let Some((certs, key)) = load_tls_pair("/certs/server.crt", "/certs/server.key") {
            let h2 = ServerConfig::builder(certs.clone(), key.clone())
                .alpn(["h2", "http/1.1"])
                .build()?;
            b = b.listen(configure_tcp(Listener::tcp(any(8443))).serve(Tls::server(
                h2,
                serve_with(cfg.clone(), build_edge_router(client_cell.clone())),
            )));
            let quic = akio_h3::server_config(certs, key)
                .map_err(|e| std::io::Error::other(e.to_string()))?;
            b = b.listen(
                Listener::udp(any(8443))
                    .threads(threads)
                    .serve(akio_h3::serve(quic, build_edge_router(client_cell.clone()))),
            );
        }
        let engine = Arc::new(b.build()?);
        let mut opts = ClientOptions::default();
        opts.max_idle_per_host = 512;
        opts.max_idle = 1024;
        let client = Client::new(engine.clone()).with_options(opts);
        let _ = client_cell.set(client);
        return engine.run();
    }

    let db = db::Db::from_env();

    if is_backend {
        b = b.listen(
            configure_tcp(Listener::tcp(any(8080)))
                .serve(serve_with(cfg, build_app_router(db, tuned))),
        );
        let engine = b.build()?;
        return engine.run();
    }

    // Standalone mode: all ports in one process.
    for port in [8080, 8082] {
        b = b.listen(
            configure_tcp(Listener::tcp(any(port)))
                .serve(serve_with(cfg.clone(), build_app_router(db.clone(), tuned))),
        );
    }

    if let Some((certs, key)) = load_tls_pair("/certs/server.crt", "/certs/server.key") {
        let h1 = ServerConfig::builder(certs.clone(), key.clone())
            .alpn(["http/1.1"])
            .build()?;
        b = b.listen(
            configure_tcp(Listener::tcp(any(8081))).serve(Tls::server(
                h1,
                serve_with(cfg_h1.clone(), build_app_router(db.clone(), tuned)),
            )),
        );

        let h2 = ServerConfig::builder(certs.clone(), key.clone())
            .alpn(["h2", "http/1.1"])
            .build()?;
        b = b.listen(
            configure_tcp(Listener::tcp(any(8443))).serve(Tls::server(
                h2,
                serve_with(cfg.clone(), build_app_router(db.clone(), tuned)),
            )),
        );

        let quic = akio_h3::server_config(certs, key)
            .map_err(|e| std::io::Error::other(e.to_string()))?;
        b = b.listen(
            Listener::udp(any(8443))
                .threads(threads)
                .serve(akio_h3::serve(quic, build_app_router(db.clone(), tuned))),
        );
    }

    // Opt-in TLS hardening listener on port 9000 (/certs-tls with live rotation).
    if let Some(store) = start_tls_check_reloader("/certs-tls/server.crt", "/certs-tls/server.key")
    {
        let tls_check_cfg = ServerConfig::builder_with_resolver(Arc::new(store))
            .alpn(["http/1.1"])
            .build()?;
        b = b.listen(
            configure_tcp(Listener::tcp(any(9000))).serve(Tls::server(
                tls_check_cfg,
                serve_with(cfg_h1, build_app_router(db, tuned)),
            )),
        );
    }

    let engine = b.build()?;
    engine.run()
}

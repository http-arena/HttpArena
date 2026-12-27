mod db;

use std::time::Duration;

use serde::{Deserialize, Serialize};
use tako::extractors::json::Json;
use tako::extractors::path::Path;
use tako::extractors::query::Query;
use tako::extractors::state::State;
use tako::plugins::compression::CompressionBuilder;
use tako::responder::Responder;
use tako::router::Router;
use tako::r#static::{PrecompressedPolicy, ServeDir};
use tako::types::{BoxError, Request};
use tako::ws::WebSocketUpgrade;
use tako::{Bytes, PerThreadConfig, Server, TlsCert};

const CERT: &str = "/certs/server.crt";
const KEY: &str = "/certs/server.key";

type AppRef = &'static App;

struct App {
    dataset: Vec<Item>,
    db: db::Db,
}

#[derive(Deserialize)]
struct Rating {
    score: i64,
    count: i64,
}

#[derive(Deserialize)]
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

#[derive(Serialize)]
struct RatingOut {
    score: i64,
    count: i64,
}

#[derive(Serialize)]
struct ItemOut {
    id: i64,
    name: &'static str,
    category: &'static str,
    price: i64,
    quantity: i64,
    active: bool,
    tags: &'static [String],
    rating: RatingOut,
    total: i64,
}

#[derive(Serialize)]
struct Items {
    items: Vec<ItemOut>,
    count: usize,
}

#[derive(Deserialize)]
struct Operands {
    a: i64,
    b: i64,
}

#[derive(Deserialize)]
struct Multiplier {
    m: Option<i64>,
}

async fn pipeline() -> &'static str {
    "ok"
}

async fn sum(Query(q): Query<Operands>) -> String {
    (q.a + q.b).to_string()
}

async fn sum_with_body(Query(q): Query<Operands>, body: Bytes) -> String {
    let n: i64 = std::str::from_utf8(&body)
        .ok()
        .and_then(|s| s.trim().parse().ok())
        .unwrap_or(0);
    (q.a + q.b + n).to_string()
}

async fn delay(Path(ms): Path<u64>) -> String {
    tokio::time::sleep(Duration::from_millis(ms)).await;
    ms.to_string()
}

async fn json(
    State(app): State<AppRef>,
    Path(count): Path<usize>,
    Query(Multiplier { m }): Query<Multiplier>,
) -> Json<Items> {
    let app: AppRef = *app;
    let m = m.unwrap_or(1);
    let items: Vec<ItemOut> = app
        .dataset
        .iter()
        .take(count)
        .map(|item| ItemOut {
            id: item.id,
            name: &item.name,
            category: &item.category,
            price: item.price,
            quantity: item.quantity,
            active: item.active,
            tags: &item.tags,
            rating: RatingOut {
                score: item.rating.score,
                count: item.rating.count,
            },
            total: item.price * item.quantity * m,
        })
        .collect();
    Json(Items {
        count: items.len(),
        items,
    })
}

#[derive(Deserialize)]
struct Rotation {
    k: u64,
}

/// Reverses every array at every depth, then rotates it right by `k`.
fn reorder(value: &mut serde_json::Value, k: u64) {
    match value {
        serde_json::Value::Array(items) => {
            items.iter_mut().for_each(|item| reorder(item, k));
            items.reverse();
            let len = items.len() as u64;
            if len > 1 {
                items.rotate_right((k % len) as usize);
            }
        }
        serde_json::Value::Object(members) => {
            members.values_mut().for_each(|item| reorder(item, k))
        }
        // serde_json reads the integer -0 as the double -0.0.
        serde_json::Value::Number(number)
            if number
                .as_f64()
                .is_some_and(|f| f == 0.0 && f.is_sign_negative()) =>
        {
            *number = 0.into()
        }
        _ => {}
    }
}

async fn json_roundtrip(
    Query(Rotation { k }): Query<Rotation>,
    Json(mut document): Json<serde_json::Value>,
) -> Json<serde_json::Value> {
    reorder(&mut document, k);
    Json(document)
}

async fn echo(body: Bytes) -> Bytes {
    body
}

async fn ws_echo(req: Request) -> impl Responder {
    WebSocketUpgrade::new(req, |mut ws| async move {
        while let Some(Ok(message)) = ws.recv().await {
            if (message.is_text() || message.is_binary()) && ws.send(message).await.is_err() {
                break;
            }
        }
    })
}

fn router(app: AppRef) -> Router {
    let files = ServeDir::builder("/data")
        .precompressed(PrecompressedPolicy::both())
        .build();
    let mut router = Router::new();
    router.with_state(app);
    router.get("/pipeline", pipeline);
    router.get("/baseline11", sum);
    router.post("/baseline11", sum_with_body);
    router.get("/baseline2", sum);
    router.get("/delay/{ms}", delay);
    router
        .get("/json/{count}", json)
        .plugin(CompressionBuilder::new().build());
    router.post("/echo", echo);
    router.post("/json", json_roundtrip);
    router.get("/static/{*path}", move |req: Request| async move {
        files.handle(req).await
    });
    router.get("/ws", ws_echo);
    router.get("/async-db", db::price_range);
    router.get("/public/baseline", sum);
    router
        .get("/public/json/{count}", json)
        .plugin(CompressionBuilder::new().build());
    router.get("/api/items/{id}", db::read_item);
    router.post("/api/items/{id}", db::write_item);
    router.get("/api/me", db::me);
    router
}

#[tokio::main]
async fn serve_h3(app: AppRef) -> Result<(), BoxError> {
    let server = Server::builder().tls(TlsCert::pem_paths(CERT, KEY)).build();
    let workers = std::thread::available_parallelism().map_or(1, |n| n.get());
    server
        .try_spawn_h3_per_thread("0.0.0.0:8443", router(app), workers)?
        .result()
        .await?;
    Ok(())
}

fn main() -> std::io::Result<()> {
    let dataset = serde_json::from_slice(&std::fs::read("/data/dataset.json")?)?;
    let app: AppRef = Box::leak(Box::new(App {
        dataset,
        db: db::Db::from_env(),
    }));
    let mut handles = vec![tako::spawn_per_thread_h2c_supervised(
        "0.0.0.0:8082",
        router(app),
        PerThreadConfig::default(),
    )?];
    if std::path::Path::new(CERT).exists() && std::path::Path::new(KEY).exists() {
        let cert = TlsCert::pem_paths(CERT, KEY);
        let h1 = tako::build_rustls_server_config(&cert, vec![b"http/1.1".to_vec()])
            .map_err(std::io::Error::other)?;
        let h2 =
            tako::build_rustls_server_config(&cert, vec![b"h2".to_vec(), b"http/1.1".to_vec()])
                .map_err(std::io::Error::other)?;
        handles.push(tako::spawn_per_thread_tls_supervised(
            "0.0.0.0:8081",
            router(app),
            h1,
            PerThreadConfig::default(),
        )?);
        handles.push(tako::spawn_per_thread_tls_supervised(
            "0.0.0.0:8443",
            router(app),
            h2,
            PerThreadConfig::default(),
        )?);
        std::thread::spawn(move || {
            if let Err(error) = serve_h3(app) {
                eprintln!("h3 listener failed: {error}");
                std::process::exit(1);
            }
        });
    }
    let result = tako::serve_per_thread("0.0.0.0:8080", router(app), PerThreadConfig::default());
    drop(handles);
    result
}

#[global_allocator]
static GLOBAL: tako::Jemalloc = tako::Jemalloc;

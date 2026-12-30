//! `/async-db` and `/fortunes`: tokio-postgres behind a fixed pool.
//!
//! One pool per worker, see `Db`.
//! Nothing here is clever: the profile is dominated by Postgres, and an
//! entry that queues on its own pool measures the queue instead.

use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use toxi_core::worker::PerWorker;
use tokio_postgres::{Client, NoTls, Row, Statement};
use toxi_core::*;

const QUERY: &str = "SELECT id, name, category, price, quantity, active, tags, rating_score, \
                     rating_count FROM items WHERE price BETWEEN $1 AND $2 LIMIT $3";
const FORTUNES: &str = "SELECT id, message FROM fortune";
const ITEM: &str = "SELECT id, name, category, price, quantity, active, tags, rating_score, \
                    rating_count FROM items WHERE id = $1";
const USER: &str = "SELECT id, name, email, plan FROM users WHERE id = $1";
const UPDATE: &str = "UPDATE items SET name = COALESCE($1, name), price = COALESCE($2, price), \
                      quantity = COALESCE($3, quantity) WHERE id = $4";

pub struct Conn {
    pub client: Client,
    query: Statement,
    fortunes: Statement,
    // production-stack only; prepared on every connection either way, which
    // costs one round trip each at startup and nothing after.
    pub item: Statement,
    pub user: Statement,
    pub update: Statement,
}

pub struct Pool {
    idle: std::sync::Mutex<Vec<Conn>>,
    ready: tokio::sync::Semaphore,
}

impl Pool {
    pub async fn get(&self) -> Option<Conn> {
        self.ready.acquire().await.ok()?.forget();
        self.idle.lock().ok()?.pop()
    }
    pub fn put(&self, c: Conn) {
        if let Ok(mut idle) = self.idle.lock() {
            idle.push(c);
        }
        self.ready.add_permits(1);
    }
}

/// A pool per worker, opened on that worker the first time it is asked
/// for, so each connection's task runs where its queries come from.
pub type Db = PerWorker<Arc<Pool>>;

pub async fn pool(db: &Db) -> Result<Arc<Pool>> {
    db.get().await.ok_or_else(|| Error::InternalServerError("no pool".into()))
}

/// `DATABASE_MAX_CONN` shared out between the workers, or None when
/// `DATABASE_URL` is unset.
pub async fn init() -> Option<Db> {
    let url = std::env::var("DATABASE_URL").ok()?;
    let max: usize = std::env::var("DATABASE_MAX_CONN")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(56);
    // the database has to be there at startup, as before
    drop(open(&url, 1).await?);
    let each = max.div_ceil(toxi_core::worker::default_count());
    // never more than max in all, whichever threads ask
    let left = Arc::new(AtomicUsize::new(max));
    Some(PerWorker::new(move || {
        let (url, left) = (url.clone(), left.clone());
        async move {
            let n = left
                .fetch_update(Ordering::Relaxed, Ordering::Relaxed, |l| (l > 0).then(|| l - l.min(each)))
                .ok()?
                .min(each);
            open(&url, n).await.map(Arc::new)
        }
    }))
}

async fn open(url: &str, n: usize) -> Option<Pool> {
    let mut conns = Vec::with_capacity(n);
    for _ in 0..n {
        let (client, connection) = tokio_postgres::connect(url, NoTls).await.ok()?;
        tokio::spawn(async move {
            let _ = connection.await;
        });
        let query = client.prepare(QUERY).await.ok()?;
        let fortunes = client.prepare(FORTUNES).await.ok()?;
        let item = client.prepare(ITEM).await.ok()?;
        let user = client.prepare(USER).await.ok()?;
        let update = client.prepare(UPDATE).await.ok()?;
        conns.push(Conn { client, query, fortunes, item, user, update });
    }
    let ready = tokio::sync::Semaphore::new(conns.len());
    Some(Pool { idle: std::sync::Mutex::new(conns), ready })
}

#[derive(serde::Serialize)]
struct DbRating {
    score: i32,
    count: i32,
}

#[derive(serde::Serialize)]
struct DbItem<'a> {
    id: i32,
    name: &'a str,
    category: &'a str,
    price: i32,
    quantity: i32,
    active: bool,
    tags: serde_json::Value,
    rating: DbRating,
}

#[derive(serde::Serialize)]
struct DbList<'a> {
    count: usize,
    items: Vec<DbItem<'a>>,
}

#[derive(serde::Deserialize)]
pub struct DbQuery {
    min: Option<i64>,
    max: Option<i64>,
    limit: Option<i64>,
}

/// Defaults of 10, 50 and 50, with `limit` clamped to 1..=50, the same as
/// the reference entries.
fn params(q: &DbQuery) -> (i32, i32, i64) {
    let int = |v: Option<i64>, d: i32| v.and_then(|v| i32::try_from(v).ok()).unwrap_or(d);
    (
        int(q.min, 10),
        int(q.max, 50),
        q.limit.unwrap_or(50).clamp(1, 50),
    )
}

fn item(row: &Row) -> DbItem<'_> {
    DbItem {
        id: row.get(0),
        name: row.get(1),
        category: row.get(2),
        price: row.get(3),
        quantity: row.get(4),
        active: row.get(5),
        tags: row.get(6),
        rating: DbRating { score: row.get(7), count: row.get(8) },
    }
}

pub async fn async_db(
    Query(q): Query<DbQuery>,
    State(db): State<Db>,
) -> Result<Response> {
    let (min, max, limit) = params(&q);
    let pool = pool(&db).await?;
    let conn = pool
        .get()
        .await
        .ok_or_else(|| Error::InternalServerError("no pool".into()))?;
    let rows = conn.client.query(&conn.query, &[&min, &max, &limit]).await;
    pool.put(conn);
    let rows = rows.map_err(|e| Error::InternalServerError(e.to_string()))?;
    let items: Vec<_> = rows.iter().map(item).collect();
    let body = serde_json::to_vec(&DbList { count: items.len(), items })
        .map_err(|e| Error::InternalServerError(e.to_string()))?;
    let res = http::Response::builder()
        .header(http::header::CONTENT_TYPE, "application/json")
        .body(toxi_core::types::Body::from(bytes::Bytes::from(body)))
        .map_err(|e| Error::InternalServerError(e.to_string()))?;
    Ok(Response::new(res))
}

/// The fortune rows, read fresh on every call.
pub async fn fortune_rows(db: &Db) -> Result<Vec<Row>> {
    let pool = pool(db).await?;
    let conn = pool
        .get()
        .await
        .ok_or_else(|| Error::InternalServerError("no pool".into()))?;
    let rows = conn.client.query(&conn.fortunes, &[]).await;
    pool.put(conn);
    rows.map_err(|e| Error::InternalServerError(e.to_string()))
}

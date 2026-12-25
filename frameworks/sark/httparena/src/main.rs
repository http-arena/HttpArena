pub mod benchmark;
mod database;
mod dataset;

use benchmark::{BenchmarkService, SumReply, SumRequest};
use fiber::{Cache, run, time, ws};
use sark::{files, http, request};
use std::{num, path, process, time::Duration};

const LISTEN: [&str; 5] = [
    "http://0.0.0.0:8080",
    "h1-tls://0.0.0.0:8081",
    "h2c://0.0.0.0:8082",
    "h2://0.0.0.0:8443",
    "h3://0.0.0.0:8443",
];
const DATABASE: &str = "postgres://bench:bench@localhost:5432/benchmark";
const REDIS: &str = "redis://127.0.0.1:6379";
const OVERFLOW: sark::Error = sark::error!(400, "integer overflow");
const METHODS: sark::Allow = sark::Allow::only(sark::Verb::Get)
    .with(sark::Verb::Head)
    .with(sark::Verb::Post)
    .with(sark::Verb::Options);

#[derive(clap::Parser)]
struct Inputs {
    #[arg(long, env = "LISTEN", value_delimiter = ',', default_values = LISTEN)]
    listen: Vec<sark::Listener>,
    #[arg(long, default_value = "/certs/server.crt")]
    cert: path::PathBuf,
    #[arg(long, default_value = "/certs/server.key")]
    key: path::PathBuf,
    #[arg(long, default_value = "/data/dataset.json")]
    dataset: path::PathBuf,
    #[arg(long, default_value = "/data/static")]
    root: path::PathBuf,
    #[arg(long, env = "DATABASE_URL", default_value = DATABASE)]
    database: pg::Config,
    #[arg(long, env = "DATABASE_MAX_CONN")]
    connections: Option<num::NonZeroU32>,
    #[arg(long, env = "REDIS_URL", default_value = REDIS)]
    redis: redis::Config,
    #[arg(long)]
    ready_file: Option<path::PathBuf>,
    #[arg(long)]
    workers: Option<num::NonZeroUsize>,
}

#[derive(sark::Server)]
#[server(
    inputs = Inputs,
    policy = run::Public,
    listen = inputs.listen,
    tls = dope_tls::Rustls,
    cert = inputs.cert,
    key = inputs.key,
    ready = inputs.ready_file,
    workers = inputs.workers,
    peers = 1 << 17,
)]
struct Arena {
    #[state(value = dataset::Dataset::open(&inputs.dataset)?)]
    dataset: dataset::Dataset,
    #[resource(from = inputs.database)]
    db: pg::Database<database::Catalog>,
    #[resource(from = inputs.root)]
    assets: fiber::Folder,
    #[resource(from = inputs.redis)]
    redis: redis::Database,
    #[state(value = Cache::on(redis, "item", 8 << 20, Duration::from_secs(1)))]
    items: Cache<i32, database::Item, redis::Database>,
    #[state(value = Cache::on(redis, "user", 1 << 20, Duration::from_secs(30)))]
    users: Cache<i32, database::User, redis::Database>,
}

#[derive(sark::Headers)]
struct Seen {
    x_cache: &'static str,
}

impl From<&fiber::Entry> for Seen {
    fn from(entry: &fiber::Entry) -> Self {
        let x_cache = if entry.is_fresh() { "MISS" } else { "HIT" };
        Self { x_cache }
    }
}

#[derive(sark::Query)]
#[query(default = 0)]
struct Sum {
    a: i64,
    b: i64,
}

impl Sum {
    fn add(&self, more: i64) -> sark::Result<sark::Text<i64>> {
        let sum = self.a.checked_add(self.b).ok_or(OVERFLOW)?;
        sum.checked_add(more).map(sark::Text).ok_or(OVERFLOW)
    }
}

#[sark::routes]
impl Arena {
    #[get("/baseline11", "/baseline2", "/public/baseline")]
    fn sum(&self, q: Sum) -> sark::Result<sark::Text<i64>> {
        q.add(0)
    }

    #[post("/baseline11", "/baseline2")]
    fn post(&self, q: Sum, #[body] more: i64) -> sark::Result<sark::Text<i64>> {
        q.add(more)
    }

    #[get("/delay/:millis")]
    async fn delay(&self, millis: u64) -> sark::Text<u64> {
        time::sleep(Duration::from_millis(millis)).await;
        sark::Text(millis)
    }

    #[get("/spec")]
    #[options("/spec")]
    const SPEC: (sark::Allow, &str) = (METHODS, "spec ok");

    #[post("/echo", "/spec")]
    fn echo(body: request::Body<'_>) -> request::Body<'_> {
        body
    }

    #[route("/spec/headers", methods = [GET, POST])]
    fn headers(lines: sark::head::Lines<'_>) -> String {
        lines
            .map(|(name, value)| format!("{name}: {value}\n"))
            .collect()
    }

    #[get("/json/:count", "/public/json/:count")]
    fn page(&self, count: usize, #[query(default = 1)] m: u32) -> dataset::Page<impl sark::Encode> {
        self.dataset.page(count, m)
    }

    #[post("/json")]
    fn reorder(
        &self,
        #[query] k: usize,
        #[json] mut document: sark::json::Document,
    ) -> sark::json::Document {
        for mut array in document.arrays() {
            array.reverse();
            array.rotate_right(k);
        }
        document
    }

    #[get("/ws")]
    async fn talk(ws: ws::Upgrade) -> sark::Result<()> {
        let (peer, mut inbox) = ws.open().await?;
        while let Some(message) = inbox.receive().await? {
            peer.send(message).await?;
        }
        Ok(())
    }

    #[get("/async-db")]
    async fn search(&self, filter: database::Filter) -> sark::Result<database::Found<'_>> {
        use pg::{Error, Fault};
        match filter.query().run(self.db).await {
            Ok(rows) => Ok(rows.into()),
            Err(Error::Fault(Fault::Miss(_) | Fault::Name(_) | Fault::Late)) => {
                use pg::Rows;
                Ok(Rows::default().into())
            }
            Err(error) => Err(error.into()),
        }
    }

    #[get("/api/items/:id")]
    async fn item(&self, id: i32) -> sark::Result<(Seen, fiber::Entry)> {
        let item = self.items.try_get_with(id, self.load(id)).await?;
        Ok((Seen::from(&item), item))
    }

    async fn load(&self, id: i32) -> sark::Result<database::Item> {
        let item = database::Item::find(id).run(self.db).await?;
        Ok(item.ok_or(sark::Status::NOT_FOUND)?)
    }

    #[post("/api/items/:id")]
    async fn change(&self, id: i32, change: database::Change) -> sark::Result<()> {
        let update = database::Item::update(id, &change.name, change.price, change.quantity);
        self.items.invalidate(&id, update.run(self.db)).await
    }

    #[get("/api/me")]
    async fn me(&self, #[header("x-user-id")] id: i32) -> sark::Result<(Seen, fiber::Entry)> {
        let user = self.users.try_get_with(id, self.user(id)).await?;
        Ok((Seen::from(&user), user))
    }

    async fn user(&self, id: i32) -> sark::Result<database::User> {
        let user = database::User::find(id).run(self.db).await?;
        Ok(user.ok_or(sark::Status::NOT_FOUND)?)
    }

    #[get("/fortunes")]
    async fn fortunes(&self) -> sark::Result<http::Html<database::Fortunes<'_>>> {
        let rows = database::Fortune::all().run(self.db).await?;
        Ok(http::Html(database::Fortunes::sorted(rows)?))
    }

    #[rpc(BenchmarkService::GET_SUM)]
    fn get_sum(request: SumRequest) -> SumReply {
        let result = request.a.wrapping_add(request.b);
        SumReply { result }
    }

    #[get("/static/*name")]
    async fn asset(&self, name: files::Name) -> sark::Result<fiber::File> {
        self.assets.open(&name).await
    }
}

fn main() -> impl process::Termination {
    let mut inputs: Inputs = clap::Parser::parse();
    inputs.database.max_connections = inputs.connections;
    Arena::run(inputs)
}

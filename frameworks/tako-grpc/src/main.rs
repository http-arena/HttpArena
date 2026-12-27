use prost::Message;
use tako::TlsCert;
use tako::grpc::{GrpcRequest, GrpcResponse};
use tako::router::Router;

const CERT: &str = "/certs/server.crt";
const KEY: &str = "/certs/server.key";

#[derive(Clone, PartialEq, Message)]
struct SumRequest {
    #[prost(int32, tag = "1")]
    a: i32,
    #[prost(int32, tag = "2")]
    b: i32,
}

#[derive(Clone, PartialEq, Message)]
struct SumReply {
    #[prost(int32, tag = "1")]
    result: i32,
}

async fn get_sum(req: GrpcRequest<SumRequest>) -> GrpcResponse<SumReply> {
    GrpcResponse::ok(SumReply {
        result: req.message.a.wrapping_add(req.message.b),
    })
}

fn router() -> Router {
    let mut router = Router::new();
    router.post("/benchmark.BenchmarkService/GetSum", get_sum);
    router
}

fn main() -> std::io::Result<()> {
    let mut handles = Vec::new();
    if std::path::Path::new(CERT).exists() && std::path::Path::new(KEY).exists() {
        let tls =
            tako::build_rustls_server_config(&TlsCert::pem_paths(CERT, KEY), vec![b"h2".to_vec()])
                .map_err(std::io::Error::other)?;
        handles.push(tako::spawn_per_thread_tls_supervised(
            "0.0.0.0:8443",
            router(),
            tls,
            tako::PerThreadConfig::default(),
        )?);
    }
    let result =
        tako::serve_per_thread_h2c("0.0.0.0:8080", router(), tako::PerThreadConfig::default());
    drop(handles);
    result
}

#[global_allocator]
static GLOBAL: tako::Jemalloc = tako::Jemalloc;

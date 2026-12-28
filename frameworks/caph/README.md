# Caph

[Caph](https://caphserver.com) ([Nexaaly/Caph](https://github.com/Nexaaly/Caph)) is a reverse proxy, load balancer, and static file server for Linux written in Rust on three pinned runtime crates (`tokio`, `rustls`, and `aws-lc-rs`). Every protocol (HTTP/1.1, HTTP/2, HPACK, QUIC, HTTP/3, QPACK, ACME, DNS, caching, and compression) is implemented directly in the workspace.

## Architecture and fast paths

* Thread per core `SO_REUSEPORT` TCP workers with admission time one hop TCP connection balancing and two stage per worker TLS admission control, a dedicated per worker active plain HTTP/1.1 epoll slab reactor (`PlainH1Reactor`) with quiet handoff to `idle.rs`, and per worker `SO_REUSEPORT` QUIC UDP reactors on one `current_thread` Tokio runtime per available CPU (no runtime OS CPU pinning).
* Zero copy borrowed HTTP/1.1 head parsing and transactional synchronous turn execution (`run_sync_h1_turn`) with preformatted `200 OK` heads, bounded buffered chunked decoding, worker owned scratch buffers, and inline vectored fast module writes, alongside inline HTTP/2 (dynamic HPACK with precomputed wire upper bounds, work conserving multi round `DATA` scheduling, inline first stream body queues, warm front cache inline static responses up to 4 KiB without body `Arc::clone`, record aligned 128 KiB userspace TLS staging, 64 slice / 256 KiB kTLS flush with 16 KiB non final prefix trimming and 128 KiB `TCP_NOTSENT_LOWAT`, lazy 16x4 route and static plan caches with idle trimming, and cooperative per drive budgeting) and HTTP/3 (static QPACK with inline storage) fast paths that serve both cached `serveFiles` assets and in process `Module` handlers directly on worker pooled scratch buffers without per request task spawns.
* Server side TLS 1.3 cipher preference (`TLS_AES_128_GCM_SHA256` ahead of 256 bit and ChaCha20 via `ignore_client_order`), ALPN gated Linux kernel TLS (`SOL_TLS` kTLS) offload enabled strictly for negotiated HTTP/2 (`h2`) with zero fill free RX reads and full RFC 8446 control plane handling (`close_notify`, alerts, `KeyUpdate`, and graceful rekey limit drain), and direct concrete buffered `ServerTls<TcpStream>` (96 KiB send buffer limit, thread local 16 KiB scalar record coalescing, and skipped drained flushes) for HTTP/1.1 TLS plus automatic userspace fallback whenever the kernel lacks `tls.ko` or declines offload.
* The QUIC UDP reactor batches reads with `recvmmsg`, transmits paced bursts with `sendmmsg` and `UDP_SEGMENT` GSO, streams cached `Arc<[u8]>` bodies with zero copy via `Connection::write_shared`, and runs RFC 8899 DPLPMTUD with automatic fallback on `EMSGSIZE` or unsupported offload.

## In process Rust modules

`module/` is a zero external dependency wrapper crate (`caph-httparena`) that depends only on Caph's local `caph` and `caph-proxy` crates, registers three `caph_proxy::Module` implementations via `ModuleRegistry`, and hands off to `caph::main_with_modules`:

* `httparena`: answers `/pipeline` (`GET`/`HEAD` `"ok"`), `/baseline11`, `/baseline2` (`GET`/`HEAD`/`POST`, summing integer query parameters and optional `POST` body integers into the worker's recycled response buffer), and `/spec` (`GET`, `HEAD`, `OPTIONS`, `POST` byte exact echo) behind the exact same parsers, listeners, and inline fast paths, opting in to `accepts_empty_headers()` since none of these handlers inspect request headers.
* `httparena_headers`: answers `/spec/headers` (`GET`, `POST` header echo) with full `ModuleHeaders` inspection enabled.
* `httparena_json`: parses `/data/dataset.json` once at startup into typed Rust fields (never pre serialized JSON text) and serializes `{"items":[...],"count":N}` freshly per request for `GET`/`HEAD` `/json/{count}?m={multiplier}` with computed `total = price * quantity * m`.

Static assets under `/static/*` remain served by Caph's native `serveFiles` handler with ready packed `.zst`, `.br`, and `.gz` sidecars and a bounded per worker file cache that revalidates `(dev, ino, len, mtime, ctime)` on demand after one second.

## Configuration

* `accessLog off`: disables per request JSON access logs during benchmarks.
* `httpPort 8080` and `httpsPort 8443`: binds only the arena ports (`:8080` plaintext HTTP/1.1, `:8081` HTTP/1.1 over TLS, `:8443` HTTP/2 over TCP and HTTP/3 over QUIC, and `:9000` live reloading TLS when `/certs-tls` is mounted) without opening port 80.
* `maxConnectionsPerClient off`: disables the default 512 per IP connection cap so all load generator connections from `localhost` are admitted while `maxConnections auto` still guards open file descriptors.
* `http2 { altSvc off; contentLength minimal; }`: opts into RFC 9113 stream framed HTTP/2 responses without repeating `Alt-Svc` headers on port 8443 while keeping `Content-Length` on `HEAD`, `205`, `206`, and empty bodies and keeping `Date` and `Content-Type` on every response.
* `tls ... fallback`: serves the mounted certificate for both SNI and no SNI TLS handshakes, and `start.sh` switches to `Caphfile.tls` automatically whenever `/certs-tls/server.crt` and `/certs-tls/server.key` are mounted for the opt in `tls_check` rotation probes on `:9000`.

## Build

* Pinned upstream commit (`CAPH_REF`) built on `rust:1.98-trixie` with locked upstream dependency fetching (`cargo fetch --locked` from `/src/Cargo.toml`, copying `/src/Cargo.lock` into `/module` before running `cargo test --offline` and both `cargo build --release --locked --offline` PGO passes with zero external crate downloads), packaged into `debian:trixie-slim` containing only the stripped `caph` binary, `Caphfile`, `Caphfile.tls`, and `start.sh`.
* Compiled with `RUSTFLAGS="-C target-cpu=native"` and `CFLAGS="-O3 -march=native"` for the benchmark host CPU, so the image must be built on a CPU compatible with the execution host.
* Two stage Rust PGO (`-C profile-generate` and `-C profile-use` with explicit `--target`, matching fat LTO, and `llvm-tools` `llvm-profdata`): `pgo-train.sh` pins the instrumented training server to at most two CPUs via `taskset` during the build stage and exercises all eight scored profiles against temporary self signed certificates, synthetic static assets under `/tmp`, and a temporary synthetic dataset removed on exit. No training assets, certificates, or build tools are copied into the runtime image.

## Profiles and verification tracks

* `baseline` and `limited-conn` (port 8080, HTTP/1.1)
* `json-tls` and `static-tls` (port 8081, HTTP/1.1 over TLS 1.3)
* `baseline-h2` and `static-h2` (port 8443, HTTP/2 over TLS 1.3)
* `baseline-h3` and `static-h3` (port 8443/udp, HTTP/3 over QUIC)
* `spec`: `h1`, `h2`, and `h3` protocol compliance suites
* `resilience`: adversarial slow, parser, TLS, and descriptor exhaustion attacks
* `tls_check`: live certificate rotation, SNI, session resumption, `close_notify`, and vulnerability scan on port 9000

## Running locally

```bash
./scripts/validate.sh caph
./scripts/spec.sh caph
./scripts/benchmark.sh caph baseline,limited-conn,json-tls,static-tls,baseline-h2,static-h2,baseline-h3,static-h3
./scripts/resilience.sh caph
```

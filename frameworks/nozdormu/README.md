# Nozdormu

[Nozdormu](https://github.com/NozdormuCDN/nozdormu) is a pure-Rust (`#![forbid(unsafe_code)]`) edge gateway and reverse proxy built on `tokio`, `h2`, `hyper`, `rustls`, `aws-lc-rs`, `quinn`, and `h3`.

## Architecture

* **Thread-per-core `SO_REUSEPORT` workers**: `listeners_per_addr = 0` auto-sizes one `current_thread` Tokio I/O runtime per available CPU (no runtime OS CPU pinning), with cache-line-padded sharded counters, least-inflight HTTPS shard admission balancing across workers, and active-to-idle keep-alive parking.
* **Direct HTTP/1.1 ingress (`direct_ingress_h1`)**: single-pass strict RFC 9112 request head parser, 4-slot connection-local route cache, zero-copy in-buffer `Module` execution (GET, HEAD, `Content-Length` POST, and single-chunk `Transfer-Encoding: chunked` POST), 16 KiB header+body response coalescing, pipelined write batching, and lossless Hyper fallback when non-passthrough features are needed.
* **Direct HTTP/2 ingress (`h2_fast_engine` + `direct_ingress_h2`)**: when all routes are pure local `Static`/`Module` handlers, uses a zero-`HeaderMap`, zero-alloc RFC 9113 frame and HPACK engine (`h2_hpack`) with a bounded 32-slot dynamic response table, indexed static-header memoization, zero-double-copy static framing (`H2_LARGE_DATA_REF_MIN_BYTES = 256`), and batched 64 KiB TLS-record-aligned write coalescing; otherwise falls back to the `h2` engine with batched stream-accept coalescing and lossless `ProxyPipeline` forwarding for upstream/streaming routes.
* **HTTP/3 over QUIC (`nozdormu-edge-h3`)**: uses a direct `#![forbid(unsafe_code)]` `quinn-proto` + `quinn-udp` fast reactor (`fast_reactor` + `qpack_fast`) with full kernel UDP GSO/GRO, auto-detected loopback MTU (disabling redundant MTUD on loopback), QPACK static-header memoization, strict RFC 9001 v1 transport-parameter validation, and cross-shard connected-UDP load balancing for pure local `Static`/`Module` routes; otherwise falls back to `quinn` + `h3`.
* **Edge TLS policy**: public ingress keeps hybrid ML-KEM key-exchange groups prioritized with classical `X25519` -> `SECP256R1` fallback (omitting `SECP384R1` to prevent `rustls` from preferring P-384 and forcing `HelloRetryRequest` on `X25519` clients), server-side `TLS_AES_128_GCM_SHA256` preference (`ignore_client_order = true`), and `send_tls13_tickets = 2`.

## In-process Rust modules

`module/` is a thin wrapper crate (`nozdormu-httparena`) depending only on `nozdormu-edge`, `bytes`, `clap`, `mimalloc`, and `tokio`, registering three `EdgeModule` implementations through `ModuleRegistry` and starting `EdgeRuntime::start_async_with_modules`:

* `httparena`: answers `/pipeline` (`GET`/`HEAD` `"ok"`), `/baseline11`, `/baseline2` (`GET`/`HEAD`/`POST` summing query and optional POST body integers), and `/spec` (`GET`, `HEAD`, `OPTIONS`, `POST` byte-exact echo) through the server's standard HTTP/1.1, HTTP/2, and HTTP/3 request handling with `needs_headers = false`.
* `httparena_headers`: answers `/spec/headers` (`GET`, `POST` header echo) with `needs_headers = true`.
* `httparena_json`: parses `/data/dataset.json` once at startup into typed `DatasetItem` values (no pre-serialized JSON text) using a zero-dependency RFC 8259 parser, and serializes `{"items":[...],"count":N}` freshly per request for `GET`/`HEAD` `/json/{count}?m={multiplier}` with computed `total = price * quantity * m`.

Static assets under `/static/*` are served by Nozdormu's native `static_dir` handler with pre-compressed `.br`/`.gz` sidecar negotiation, path-traversal defense, and an on-demand bounded revalidating cache.

## Non-default configuration and build settings

Each departure from defaults is documented below with a one-sentence justification:

* `mode = "file-watch"` (`edge.toml`, `edge.tls.toml`): selects the `ListenerManager` runtime path that loads listener, route, and certificate definitions from `gateway.toml` / `gateway.tls.toml` instead of the default standalone control-plane mode.
* `[cache] enabled = false` (`edge.toml`, `edge.tls.toml`): disables the default HTTP response cache because all benchmark endpoints are either dynamic in-process modules or served directly by `static_dir`'s bounded revalidating cache.
* `[features]` overrides (`waf = "off"`, `cache_l1 = "off"`, `cache_l2_nvme = "off"`, `origin_shield = "off"`, `auto_tls = "off"` in `edge.toml`, `edge.tls.toml`): explicitly disables optional edge subsystems that are unused by the arena profiles.
* `log_level = "warn"` (`edge.toml`, `edge.tls.toml`): suppresses per-request/debug logging overhead during high-throughput benchmarks while preserving warnings and errors.
* `h3_congestion = "new-reno"` (`edge.toml`, `edge.tls.toml`): selects QUIC NewReno congestion control matching standard RFC 9002 behavior on local loopback and WAN paths.
* `tcp_notsent_lowat_bytes = 32768` (`edge.toml`, `edge.tls.toml`): keeps Linux `TCP_NOTSENT_LOWAT` at `32 KiB` to balance epoll wakeup batching and ACK pacing on high-throughput HTTP/2 paths.
* `revalidate_interval_ms = 1000` (`gateway.toml`, `gateway.tls.toml`): enables Nozdormu's native bounded 1-second metadata revalidation interval on `/static/*`, tracking disk replacements well within the 30-second infrastructure rule.
* `RUSTFLAGS="-C target-cpu=native"` and `CFLAGS="-O3 -march=native"` (`Dockerfile`): compiles for the benchmark host CPU instruction set (AES-NI, SIMD) since the image is built and run on the same architecture.
* Two-stage Rust PGO (`-C profile-generate` / `-C profile-use`, `Dockerfile` + `pgo-train.sh`): trains the instrumented binary on synthetic temporary certificates, assets, and dataset covering all 8 scored profiles before merging with `llvm-profdata` and rebuilding; no training artifacts are copied into the runtime image.
* `rm -f /src/rust-toolchain.toml` (`Dockerfile`): lets the pinned `rust:1.99-trixie` base image toolchain provide matching `rustc` and `llvm-profdata` versions instead of attempting to download an older patch toolchain during the build.
* `opt-level = 0` overrides on dormant subsystems and unused transitive crates (`dredge-ng`, `nozdormu-edge-rules`, `redb`, `nozdormu-edge-cache`, `nozdormu-gateway-k8s`, `nozdormu-k8s-client`, `nozdormu-edge-acme`, `lers-acme`, `nozdormu-mesh-te`, `brotli`, `reqwest`, `hickory-*`, `icu_*`, `rcgen`, `instant-acme`, `x509-parser`, `der-parser`, `yasna`, `h3`, `h3-quinn`) and `codegen-units = 1` on the hot data-plane crates (`nozdormu-httparena`, `nozdormu-edge-proxy`, `nozdormu-edge-static`, `nozdormu-edge-h3`, `nozdormu-gateway-l4`, `quinn-proto`, `nozdormu-edge-tls`, `nozdormu-edge-upstream`, `tokio`, `tokio-rustls`, `rustls`, `quinn-udp`, `bytes`, `memchr`) in `module/Cargo.toml`: disables optimization only on unused crates while keeping full single-CGU ThinLTO+PGO optimization on the active data plane well inside the CI validation timeout.
* `gateway.tls.toml` (`start.sh`): automatically selected when `/certs-tls/server.crt` and `/certs-tls/server.key` are mounted so the opt-in `tls_check` rotation listener runs on port `9000` using the same server and TLS stack.

## Profiles and verification

* Scored profiles: `baseline`, `limited-conn`, `json-tls`, `static-tls`, `baseline-h2`, `static-h2`, `baseline-h3`, `static-h3`
* Verification tracks: `spec` (`h1`, `h2`, `h3`), `resilience`, `tls_check`

```bash
./scripts/validate.sh nozdormu
./scripts/spec.sh nozdormu
./scripts/benchmark.sh nozdormu baseline,limited-conn,json-tls,static-tls,baseline-h2,static-h2,baseline-h3,static-h3
./scripts/resilience.sh nozdormu
```

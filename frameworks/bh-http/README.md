# bh-http

Entry for [bh-http](https://github.com/myinter/bh-http), a C++20 coroutine
HTTP framework. The benchmark service is the small application in `main.cpp`;
the framework source and its vcpkg overlay ports are fetched from a pinned
release and overlay commit. The Dockerfile builds it in Release mode with LTO,
without benchmark-trained PGO.

## Stack

- **Language:** C++20
- **Framework:** bh-http 0.1.62 (`295279b3a7ab12d4fbb624033ba39df78d0a40fd`)
- **Engine:** trantor, bundled inside bh-http as its transport; both epoll and io_uring compiled, with epoll selected for this control run. TLS remains on epoll.
- **Build:** vcpkg installs dependencies (`openssl`, `isal`, `yyjson`,
  `zlib`, `bhcpphptoolkit`, `liburing` (2.15), `mimalloc[override]`) using the pinned overlay for BHCppHPToolKit; the
  published bh-http source is built directly from its released commit.
  `vcpkg.json` records the framework features and allocator.
- **Allocator:** mimalloc 3.5.3 from the pinned vcpkg release, with standard
  malloc/free and C++ new/delete overrides, using default production options.
  The Docker build checks that those symbols alias the mimalloc implementations.
- **Memory pools:** the published bh-http 0.1.62 and BHCppHPToolKit 0.2.54
  register pinned threads with a topology-aware shard context for BlockMemPool
  and SegmentedObjectPool. The benchmark application does not patch either library.

## Configuration and build settings

This is the Standard entry. A separate Tuned entry may be submitted later.
- `BH_TRANTOR_ENABLE_IO_URING=ON` builds both backends against pinned vcpkg liburing; `BH_HTTP_IO_BACKEND=epoll` selects the production default for this run. The application checks ring creation at startup to reject an unintended backend fallback. The same binary can select `io_uring` for a subsequent comparison (plaintext only; TLS uses epoll). Framework v0.1.62 no longer uses CPU-modulo reuseport CBPF selection.
- `CompressionConfig::level = 5` (the addon default; ISA-L level 1) for the
  `json-comp` middleware.
- Framework and application use Release LTO/IPO, without PGO or the framework's
  optional tuned ISA feature. The application sets `initialReadBufferBytes = 512`
  and `coroutinesPerWorker = 2048` as deployment sizing for the workload.
  Both are explicit non-default settings, retained for operational viability;
  Standard classification of these settings is for maintainers to confirm.
- One HTTP I/O thread per allowed logical CPU (`CpuPinPlan` in `main.cpp`),
  all HTTP/1.1 routes on `Dispatch::Inline`,
  JSON `Layout::Http` header-reserved responses and `/echo` via
  `Response::setOwnedBody(req.shareBody())`.

## Updating bh-http

The Dockerfile pins the published bh-http release with `BH_HTTP_REF`
(`295279b3a7ab12d4fbb624033ba39df78d0a40fd`, v0.1.62) and its corresponding
vcpkg overlay with `BH_HTTP_OVERLAY_REF`
(`1ed3fac84350f4ea91ecc32cdaebc4df7539858f`), which pins BHCppHPToolKit
0.2.54 (`88004e1469af2a480b5c4949343e2350a3525544`).
To upgrade, update both pins to the next released source and its matching overlay.
Vcpkg itself is pinned to release tag `2026.10.16` via `VCPKG_REF`.

## Endpoints

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/baseline11?a=&b=` | GET | Sum of query parameter values, `text/plain` |
| `/baseline11?a=&b=` | POST | Sum of query parameters + request body, `text/plain`; handles `Content-Length` and chunked bodies |
| `/delay/{ms}` | GET | Waits `ms` ms without blocking a worker, echoes the number as `text/plain` |
| `/json/{count}?m=N` | GET | First `count` dataset items with `total = price * quantity * m`, `application/json` |
| `/json?k=N` | POST | Parses an arbitrary JSON document, reverses every array at every depth, rotates each right by `k`, returns it (400 on invalid JSON) |
| `/ws` | Upgrade | Inline WebSocket echo preserving text and binary message types |
| `/echo` | POST | Echoes the request body verbatim, `application/octet-stream` |
| `/static/{filename}` | GET | Serves files from the mounted `/data/static` through bh-http-web-ext |

## Subscribed profiles

`baseline`, `limited-conn`, `async`, `latency-1m`, `latency-10k`,
`connections-1m`, `json-comp`, `json-tls`, `8gbit`, `echo-ws`, `echo-ws-pipeline`, `echo-ws-limited`.

## Implementation notes and departures from defaults

- `ServerConfig.host` is `"0.0.0.0"` (the harness requirement; the framework
  default is `127.0.0.1`).
- **TLS listener:** when `/certs/server.crt` and `/certs/server.key` are
  mounted, an extra listener on `:8081` is added to the same `Server` with
  `Server::listen(HttpListenerConfig)`, sharing the runtime's I/O, worker
  and blocking thread pools. This entry builds with `BH_NET_ENABLE_PICOTLS=OFF`
  and explicitly sets `tlsBackend = bh_net::TlsBackend::OpenSSL` for TLS 1.2
  and 1.3. The framework defaults for session tickets and adaptive kTLS remain.
- **Compression:** `json-comp` is gzip-compressed by bh-http-web-ext's
  `makeCompressionMiddleware` on the GET and POST JSON route group, shipped in the same bh-http repository and
  enabled with the `web-ext` vcpkg feature. The `gzip-isal` feature selects
  Intel ISA-L as the backend (only ISA-L is installed, so it is chosen; the
  build stage installs `nasm`, `yasm`, `autoconf`, `automake` and `libtool`
  for the ISA-L port); level and minimum size are the addon defaults, and the
  middleware reuses a thread-local backend state and moves the compressed
  PooledString into the response.
- **Static files:** served by bh-http-web-ext's `makeStaticFilesHandler` from
  the mounted `/data/static` directory (read at request time, not baked into
  the image).
- **`/delay/{ms}`** is an async route registered with `Dispatch::Inline` (new
  in 0.1.27): the coroutine runs on its I/O loop and suspends with
  `co_await bh_http::sleepFor` on the per-I/O-loop coroutine timer, then sends
  the response unless the stream was cancelled. No worker thread is occupied
  while waiting. The coroutine keeps only the delay and stream after parsing.
  0.1.31 coalesces coroutine timer deadlines to a 200µs tick
  (never earlier than requested) and uses an intrusive task list instead of a
  per-request hash node.
- **JSON:** parsing and serialization use the bundled yyjson through
  `bh_net::json` (v0.1.52 adds SIMD string validation and in-source yyjson);
  `/data/dataset.json` is read and parsed once at startup (`DATASET_PATH`
  overrides the path), and every response is serialized per request. On
  0.1.30 the encoded body is written directly into a PooledString and moved
  into the response with `Response::setJsonBody`, so there is no intermediate
  serialization buffer copy before the compression middleware. Each I/O thread
  reuses a private parsed tree for GET, updates only changed prefix links,
  recomputes every total and serializes the requested prefix each time. No
  encoded bytes are cached. POST parses and constructs the transformed tree
  in final array order in a request-local monotonic arena backed by a reusable
  64 KiB thread-local slab; larger allocations spill into blocks released at
  request completion. The serialized response owns independent storage with
  HTTP header space. Neither the input nor the output is cached.
  `/echo` uses `Response::setOwnedBody(req.shareBody())`: a detached parser
  body owner is transferred to the response without copying, while small or
  chunked bodies fall back to a pooled snapshot.
- **Coroutine capacity:** `ServerConfig::coroutinesPerWorker = 2048` (framework
  default: 4) provides capacity for concurrent work rather than rejecting
  requests when worker-dispatched routes are busy.
- **All-inline dispatch:** every H1 route is registered with the documented
  `Dispatch::Inline` option — `/baseline11` GET/POST, `/json/{count}`
  (including the compression middleware), `POST /json`, `/echo`, and the async
  `/delay/{ms}` (`getAsync(..., Dispatch::Inline)` with the per-I/O-loop
  coroutine timer). Handlers and compression therefore run on the I/O thread
  with no cross-thread round trip through the worker pool. Only `/static/*`
  keeps the default `Dispatch::Worker` (not subscribed yet).
- **CPU pinning plan (Threadripper host; 8-CCX server cpuset):** `main.cpp`
  builds a `CpuPinPlan` from `bh_net::availableCpus()` and installs a
  `ServerConfig::threadAffinitySelector`. The CPU is a Threadripper PRO
  3995WX: **16 CCXs total (4 physical cores / 8 threads per CCX, 64 physical
  cores / 128 threads in the machine; sibling of CPU N is N+64)**.
  HttpArena's standard profile cpuset given to the server is
  `0-31,64-95` = CCX 0–7 (**32 physical cores / 64 logical threads**); the
  other 32 physical cores (CCX 8–15, `32-63,96-127`) run the load generator.
  Within that server cpuset:
  - **one HTTP I/O thread on every logical CPU** (`ioThreads` = 2 x physical
    cores = 64: the 32 primary logical CPUs plus their 32 SMT siblings), so
    inline routes — light or heavy — can use every physical core and its SMT
    sibling;
  - **Worker** threads (one per physical core, on the SMT siblings) remain to
    satisfy the per-CCX pool and BlockingIo validation and are parked for the
    subscribed routes; `BlockingIo` gets one helper per CCX, sharing the
    physical core of that CCX's first Worker; `MainAccept` shares the first
    I/O core;
  - all counts (`ioThreads`, `workers`, `blockingIoThreads`) are derived from
    the container's allowed CPUs at startup, never hard-coded, and the plan
    degrades to one I/O + one Worker on the same CPU on non-SMT hosts.
  - On the 12-thread dev VM (isolated cpusets, 3 physical cores per side)
    this beat the previous "I/O primary + Worker SMT sibling" mirror plan on
    both profiles: `baseline` 470K vs 301–351K req/s (+34–56%) and `json-comp`
    47–54K vs 37.5–39.9K req/s (+25–44%).
- Body limits and socket options use framework defaults. The initial read buffer
  is explicitly set to 512 bytes (framework default: 1024 bytes including the
  reserved prefix) for memory sizing under high connection counts. Thread counts
  follow the CPU plan above when topology information is available.

## Not subscribed yet

- **HTTP/2 / HTTP/3 families:** bh-http 0.1.52 rejects `enableHttp2` without
  TLS (`HTTP/2 requires TLS`), so the cleartext h2c profiles on `:8082`
  (`baseline-h2c`, `json-h2c`) cannot be served yet. H2/H3 TLS on `:8443`
  also needs nghttp2 / OpenSSL 3.5 / ngtcp2 / nghttp3.
- **`json` (POST /json?k):** implemented above, not listed in `tests` while
  the profile carries weight 0.
- **Compliance (`spec`), TLS hardening (`tls_check`),
  resilience (`resilience`), database profiles.**

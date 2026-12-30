# bh-http

Entry for [bh-http](https://github.com/myinter/bh-http), a C++20 coroutine
HTTP framework. The benchmark service is the small application in `main.cpp`;
the framework source and its vcpkg overlay ports are fetched from a pinned
commit and built in the Dockerfile with two-stage PGO + LTO.

## Stack

- **Language:** C++20
- **Framework:** bh-http 0.1.52 (`ebf073cf9eb2d771097ae3b641cac5eaf9b7c332`)
- **Engine:** trantor, bundled inside bh-http as its transport
- **Build:** vcpkg installs the pinned overlay dependencies (`openssl`,
  `isal`, `yyjson`, `zlib`, `bhcpphptoolkit`); bh-http is built from the pinned
  source in two passes: an instrumented `-fprofile-generate` build trained by
  `pgo_train.py`, then a final `-fprofile-use` + LTO release build with
  `-march=x86-64-v3`. `vcpkg.json` records the entry manifest.

## Configuration and build settings

This is the single merged entry: the tuned-style configuration is used as the
default profile for the application, because the general framework default
thread plan targets mixed Internet services while this entry is all-inline.
- `CompressionConfig::level = 5` (the addon default; ISA-L level 1) for the
  `json-comp` middleware.
- Framework release build uses `-march=x86-64-v3`, LTO and PGO
  (`BH_HTTP_ENABLE_PGO=ON`, `BH_HTTP_PGO_PROFILE=/pgo`); the application
  target also uses `-march=x86-64-v3`, LTO/IPO and `-fprofile-use=/pgo` when
  the profile directory is present (`CMakeLists.txt`). `pgo_train.py` trains
  plain HTTP, TLS, JSON/gzip, echo and WebSocket routes during the Docker build.
- One HTTP I/O thread per allowed logical CPU (`CpuPinPlan` in `main.cpp`),
  all HTTP/1.1 routes on `Dispatch::Inline`, `initialReadBufferBytes = 512`,
  JSON `Layout::Http` header-reserved responses and `/echo` via
  `Response::setOwnedBody(req.shareBody())`.

## Updating bh-http

The version is pinned in one place: `ARG BH_HTTP_REF` in the `Dockerfile`,
which is the bh-http repo commit whose `ports/` directory supplies vcpkg's
overlay ports. It currently points at `1cb2a0666b3566fb91e877f9b2ac53fccc5fca8e`
("Update vcpkg overlay for bh-http 0.1.52"), whose
`ports/bh-http/portfile.cmake` pins the framework commit
`ebf073cf9eb2d771097ae3b641cac5eaf9b7c332` (tag `v0.1.52`); its
`ports/bhcpphptoolkit` pins BHCppHPToolKit 0.2.45
(`169c3de492e65927ad05934b814adaeca00409df`).

To upgrade bh-http, bump `BH_HTTP_REF` to the newer "Update vcpkg overlay"
commit on the bh-http repo (each release is followed by one such commit). The
framework source and overlay ports are fetched at that exact commit during the
Docker build and are not copied into the entry. vcpkg itself is pinned to
release tag `2026.10.16` via `VCPKG_REF`.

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
  and blocking thread pools. v0.1.52 defaults are kept: `tlsBackend =
  bh_net::TlsBackend::Auto` prefers picotls TLS 1.3 (libcrypto) on static POSIX
  listeners with OpenSSL TLS 1.2 fallback, and `tlsEnableKtls = true` requests
  kTLS only after the accepted flow confirms NIC TLS offload in both directions
  (otherwise userspace TLS is used; local OrbStack has no TLS ULP).
  `tlsEnableSessionTickets = true`.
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
- **Coroutine queue sizing:** `ServerConfig::coroutinesPerWorker` is raised
  from the default 4 to 2048 so a burst on held connections is queued instead
  of rejected with `503 Server busy` if a route does go through the pool
  (e.g. `/static/*`).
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
- Body limits and socket options use framework defaults. Both entries set
  `initialReadBufferBytes = 512` to reduce idle connection memory. Thread
  counts follow the CPU plan above when topology information is available.

## Not subscribed yet

- **HTTP/2 / HTTP/3 families:** bh-http 0.1.52 rejects `enableHttp2` without
  TLS (`HTTP/2 requires TLS`), so the cleartext h2c profiles on `:8082`
  (`baseline-h2c`, `json-h2c`) cannot be served yet. H2/H3 TLS on `:8443`
  also needs nghttp2 / OpenSSL 3.5 / ngtcp2 / nghttp3.
- **`json` (POST /json?k):** implemented above, not listed in `tests` while
  the profile carries weight 0.
- **Compliance (`spec`), TLS hardening (`tls_check`),
  resilience (`resilience`), database profiles.**

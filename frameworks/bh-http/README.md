# bh-http

Entry for [bh-http](https://github.com/myinter/bh-http), a C++20 coroutine
HTTP framework. The benchmark service is the small application in `main.cpp`;
bh-http itself is fetched and built by vcpkg from a pinned commit.

## Stack

- **Language:** C++20
- **Framework:** bh-http 0.1.45 (`8c5c1561fc6a5487d462147fae2c270685529a73`)
- **Engine:** trantor, bundled inside bh-http as its transport
- **Build:** vcpkg manifest (`vcpkg.json`) with bh-http's in-repo overlay
  ports (`ports/`), features `json` (yyjson), `web-ext` (gzip middleware and
  static-file handler), `gzip-isal` (Intel ISA-L gzip backend), `tuned`
  (`-march=x86-64-v3` for the framework release build) and the default
  `lto` feature

## Configuration and build settings

This is the single merged entry: the tuned-style configuration is used as the
default profile for the application, because the general framework default
thread plan targets mixed Internet services while this entry is all-inline.
- `CompressionConfig::level = 5` (the addon default; ISA-L level 1) for the
  `json-comp` middleware.
- `tuned` vcpkg feature (`BH_HTTP_ENABLE_X86_64_V3=ON`, `-march=x86-64-v3`)
  for the framework release build; the application target also uses
  `-march=x86-64-v3` on x86-64 GNU/Clang Release builds and enables
  IPO/LTO when supported by CMake (`CMakeLists.txt`).
- One HTTP I/O thread per allowed logical CPU (`CpuPinPlan` in `main.cpp`),
  all HTTP/1.1 routes on `Dispatch::Inline`, `initialReadBufferBytes = 512`,
  JSON `Layout::Http` header-reserved responses and `/echo` via
  `Response::setOwnedBody(req.shareBody())`.

## Updating bh-http

The version is pinned in one place: `ARG BH_HTTP_REF` in the `Dockerfile`,
which is the bh-http repo commit whose `ports/` directory supplies vcpkg's
overlay ports. It currently points at `b33e45aa0a6b9485e5517bd705d3b0f86c57e0de`
("Update vcpkg overlay for bh-http 0.1.45"), whose
`ports/bh-http/portfile.cmake` pins the framework commit
`8c5c1561fc6a5487d462147fae2c270685529a73` (tag `v0.1.45`); its
`ports/bhcpphptoolkit` pins BHCppHPToolKit 0.2.38
(`476592cecc230cc3f5d435e0ca65684e9cb50f36`).

To upgrade bh-http, bump `BH_HTTP_REF` to the newer "Update vcpkg overlay"
commit on the bh-http repo (each release is followed by one such commit). The
framework itself is never checked out or copied into the entry; vcpkg fetches
it from the exact commit named in the overlay portfile. vcpkg itself is pinned
to release tag `2026.10.16` via `VCPKG_REF`.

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
  and blocking thread pools. TLS version, cipher order and ALPN are left at
  the framework/OpenSSL defaults. v0.1.42 defaults are kept: `tlsEnableKtls =
  false` (Socket BIO userspace TLS is still used; request kTLS with
  `config.tlsEnableKtls = true` only if a kernel supports it) and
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
- **JSON:** parsing and serialization use yyjson through `bh_net::json`;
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

- **HTTP/2 / HTTP/3 families:** bh-http 0.1.45 rejects `enableHttp2` without
  TLS (`HTTP/2 requires TLS`), so the cleartext h2c profiles on `:8082`
  (`baseline-h2c`, `json-h2c`) cannot be served yet. H2/H3 TLS on `:8443`
  also needs nghttp2 / OpenSSL 3.5 / ngtcp2 / nghttp3.
- **`json` (POST /json?k):** implemented above, not listed in `tests` while
  the profile carries weight 0.
- **Compliance (`spec`), TLS hardening (`tls_check`),
  resilience (`resilience`), database profiles.**

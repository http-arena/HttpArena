# httplib HttpArena entry

Standard-mode HTTP/1.1, HTTP/2, HTTP/3 + WebSocket entry for [httplib](https://github.com/yansong1221/httplib),
using the library's public server, routing, static-file, WebSocket, TLS, and response-compression
APIs.

## Implementation

- Plain HTTP/1.1 listener on `0.0.0.0:8080`, TLS HTTP/1.1 listener on `0.0.0.0:8081`.
- Plaintext h2c prior-knowledge listener on `0.0.0.0:8082`; TLS listener on `0.0.0.0:8443`
  offering HTTP/2 via ALPN `h2` on TCP and HTTP/3 over QUIC on UDP (`http1 | http2 | http3`).
- `GET/POST /baseline11` and `GET/POST /baseline2` (same handler; query parameters plus raw
  request body, including chunked bodies) served on all listeners.
- `GET /delay/:ms` using an asynchronous timer (`httplib::util::sleep`).
- `POST /json?k=N` parses the request into `boost::json::value`, recursively reverses/rotates all
  arrays, and serializes the result with `boost::json`.
- `GET /json/:count?m=N` builds `{items, count}` per request from the dataset loaded at startup
  (via `HTTPLIB_DTO` types and `httplib::json::try_value_to`) and serializes it through
  Boost.JSON / the framework response API; plaintext responses are compressed via the
  framework's built-in response negotiation.
- `POST /echo` over TLS echoes the body verbatim for Content-Length, chunked, and empty bodies.
- `GET /static/*` over TLS uses `set_static_mount_point` against the mounted `/data/static` directory
  and follows disk changes.
- `WS /ws` echoes text/binary frames with their original opcode.

The framework is pinned in the `Dockerfile` to commit
`aa6e8f7d3f5b038d665ac62db39424809bcaefea`, fetched at image build time. It includes a
Beast-free HTTP/WebSocket stack: llhttp-based client and server parsing with a private
message/serializer and zero-copy server request bodies, a self-written RFC 6455 WebSocket
implementation with batched outbound writes, tagged-union body/compressor dispatch, and an
accept topology unified across platforms as one listener per worker core with each core
accepting on its own thread (Linux uses `SO_REUSEPORT` with per-core CPU pinning).
Request/response objects are reused
per connection, header values stream directly into arena-backed field entries with static
standard header names, the read buffer is borrowed on demand and released while idle, and the
timeout wheel is single-threaded per core with lock-free session lists. The pinned tree also
includes runtime-config snapshots, vector-backed query parameters, and lazy decoded path
segments, plus compile-time table lookup for standard header/status/method names, in-place
header overwrite, zero-allocation routing misses with reused path-parameter containers, and
removal of Boost string-algorithm dependencies from the hot path. `boost-beast` is not
installed by the `Dockerfile`, verifying that the pinned
framework builds without Boost.Beast. Dependencies are pinned through vcpkg commit
`84bab45d415d22042bd0b9081aea57f362da3f35`.

## Standard-mode note

The public upstream repository currently has no published release tags. The `Dockerfile` therefore
pins the full commit described above; if a release tag is published later, replace
`HTTPLIB_COMMIT` with that tag. This is the main Standard-mode policy item to review before
submission.

The `Dockerfile` also builds the entry with `-march=native -mtune=native` (C and C++ flags) and
`-DCMAKE_INTERPROCEDURAL_OPTIMIZATION=ON` (LTO). This benchmark branch additionally enables
`-DHTTPLIB_ENABLED_IO_URING=ON -DHTTPLIB_ENABLED_IO_URING_SOCKETS=ON` so Boost.Asio sockets and timers
use the io_uring backend (`liburing-dev` at build time, `liburing2` at runtime), and enables
`HTTPLIB_ENABLED_HTTP2` / `HTTPLIB_ENABLED_HTTP3` (vcpkg: `nghttp2`, `ngtcp2[openssl]`, `nghttp3`)
so HTTP/2 and HTTP/3 share the same router, handlers and static mount point.

## Build and validation

The entry is built and validated by the HttpArena tooling (Linux/WSL2 with Docker):

```bash
./scripts/validate.sh httplib
./scripts/benchmark-lite.sh httplib baseline
```

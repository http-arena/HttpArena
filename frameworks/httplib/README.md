# httplib HttpArena entry

Standard-mode HTTP/1.1, HTTP/2, HTTP/3, and WebSocket entry for
[httplib](https://github.com/yansong1221/httplib), using the library's public server, routing,
static-file, WebSocket, TLS, HTTP/2, HTTP/3 (QUIC), and response-compression APIs.

## Implementation

- Plain HTTP/1.1 listener on `0.0.0.0:8080`, HTTP/1.1 over TLS on `0.0.0.0:8081`, h2c
  prior-knowledge on `0.0.0.0:8082`, and HTTP/2 over TLS (ALPN `h2`, TCP) plus HTTP/3 over QUIC
  (ALPN `h3`, UDP) on `0.0.0.0:8443`.
- `GET/POST /baseline11` and `GET /baseline2` (query parameters plus raw request body, including
  chunked bodies).
- `GET /delay/:ms` using an asynchronous timer (`httplib::util::sleep`).
- `POST /json?k=N` parses the request into `boost::json::value`, recursively reverses/rotates all
  arrays, and serializes the result with `boost::json`.
- `GET /json/:count?m=N` builds `{items, count}` per request from the dataset loaded at startup
  (via `HTTPLIB_DTO` types and `httplib::json::try_value_to`) and serializes it through
  Boost.JSON / the framework response API; plaintext responses are compressed via the
  framework's built-in response negotiation.
- `POST /echo` over TLS echoes the body verbatim for Content-Length, chunked, and empty bodies.
- `GET /static/*` over TLS (`:8081` and `:8443`) uses `set_static_mount_point` against the mounted
  `/data/static` directory and follows disk changes.
- `WS /ws` echoes text/binary frames with their original opcode (HTTP/1.1 only).

| Listener | Endpoints | Subscribed profiles |
| --- | --- | --- |
| HTTP/1.1 `:8080` | `/baseline11`, `/delay/:ms`, `/json`, `/json/{count}`, `/ws` | `baseline`, `limited-conn`, `async`, `latency-10k`, `latency-1m`, `connections-1m`, `json`, `json-comp`, `echo-ws`, `echo-ws-pipeline`, `echo-ws-limited` |
| HTTP/1.1 TLS `:8081` | `/baseline11`, `/json/{count}`, `/echo`, `/static/*` | `json-tls`, `static-tls`, `8gbit` |
| h2c `:8082` | `/baseline2`, `/json/{count}` | `baseline-h2c`, `json-h2c` |
| HTTP/2 TLS `:8443/tcp` | `/baseline2`, `/static/*` | `baseline-h2`, `static-h2` |
| HTTP/3 QUIC `:8443/udp` | `/baseline2`, `/static/*` | `baseline-h3`, `static-h3` |

The framework is pinned in the `Dockerfile` to commit
`d324f32c688bfb525cdf9ffdc6c890fdb36b0f6e`, fetched at image build time. HTTP/2 is enabled with
`HTTPLIB_ENABLED_HTTP2=ON` and the `nghttp2` static dependency; HTTP/3 is enabled with
`HTTPLIB_ENABLED_HTTP3=ON`, `ngtcp2[openssl]`, and `nghttp3`. It includes a
Beast-free HTTP/WebSocket stack: picohttpparser-based client and server head parsing with a
private chunked decoder, message/serializer and zero-copy server request bodies, a self-written
RFC 6455 WebSocket implementation with batched outbound writes, tagged-union body/compressor
dispatch, and an accept topology unified across platforms as one listener per worker core with
each core accepting on its own thread (Linux uses `SO_REUSEPORT` with per-core CPU pinning).
Request/response objects are reused per connection, headers are stored as owned arena-backed
field entries with static standard header names (header values no longer borrow from the read
buffer), the read buffer is released while idle, and the timeout wheel is single-threaded per
core with lock-free session lists. The pinned tree also includes runtime-config snapshots,
vector-backed query parameters, and lazy decoded path segments, plus compile-time table lookup
for standard header/status/method names, in-place header overwrite, zero-allocation routing
misses with reused path-parameter containers, and removal of Boost string-algorithm
dependencies from the hot path. This revision also includes the protocol-exchange layer refactor
separating HTTP/1 protocol handling from the protocol-agnostic server and client layers, with
parallel HTTP/2 and HTTP/3 server and client frontends supporting h2c prior-knowledge, TLS ALPN
`h2`, and QUIC ALPN `h3`, and explicit per-listener protocol selection (`http1`, `http2`, `h2c`,
`http3`).
`boost-beast` is not installed by the `Dockerfile`, verifying that the pinned framework builds
without Boost.Beast. Dependencies are pinned through vcpkg commit
`84bab45d415d22042bd0b9081aea57f362da3f35`; because that commit predates the
`ngtcp2`/`nghttp3` releases required by the HTTP/3 frontend, `ports/` overlays only `ngtcp2`
1.27.1, `nghttp3` 1.20.0, and their `sfparse` dependency from a newer vcpkg tree.

## Standard-mode note

The public upstream repository currently has no published release tags. The `Dockerfile` therefore
pins the full commit described above; if a release tag is published later, replace
`HTTPLIB_COMMIT` with that tag. This is the main Standard-mode policy item to review before
submission.

The `Dockerfile` also builds the entry with `-march=native -mtune=native` (C and C++ flags) and
`-DCMAKE_INTERPROCEDURAL_OPTIMIZATION=ON` (LTO).

## Build and validation

The entry is built and validated by the HttpArena tooling (Linux/WSL2 with Docker):

```bash
./scripts/validate.sh httplib
./scripts/benchmark-lite.sh httplib baseline
```

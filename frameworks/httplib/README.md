# httplib HttpArena entry

Standard-mode HTTP/1.1 + WebSocket entry for [httplib](https://github.com/yansong1221/httplib),
using the library's public server, routing, static-file, WebSocket, TLS, and response-compression
APIs.

## Implementation

- Plain HTTP/1.1 listener on `0.0.0.0:8080`, TLS listener on `0.0.0.0:8081`.
- `GET/POST /baseline11` (query parameters plus raw request body, including chunked bodies).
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
`35d7350274c2233f8549c289aecaa096e24c65eb`, fetched at image build time. It includes a
Beast-free HTTP/WebSocket stack: picohttpparser-based client and server head parsing with a
private chunked decoder, message/serializer and zero-copy server request bodies, a self-written
RFC 6455 WebSocket implementation with batched outbound writes, tagged-union body/compressor
dispatch, and an accept topology unified across platforms as one listener per worker core with
each core accepting on its own thread (Linux uses `SO_REUSEPORT` with per-core CPU pinning).
Request/response objects are reused per connection; server request heads are copied once into a
per-request block with read-only field views (materialized only on mutation), standard header names
use static literals, the read buffer is released while idle, and the timeout wheel is single-threaded per
core with lock-free session lists. The pinned tree also includes runtime-config snapshots,
vector-backed query parameters, and lazy decoded path segments, plus compile-time table lookup
for standard header/status/method names, in-place header overwrite, zero-allocation routing
misses with reused path-parameter containers, and removal of Boost string-algorithm
dependencies from the hot path. This revision also includes the protocol-exchange layer refactor
separating HTTP/1 protocol handling from the protocol-agnostic server and client layers.
`boost-beast` is not installed by the `Dockerfile`, verifying that the pinned framework builds
without Boost.Beast. Dependencies are pinned through vcpkg commit
`84bab45d415d22042bd0b9081aea57f362da3f35`.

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

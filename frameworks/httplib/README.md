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
`a1829fcc84cde0f3b791fe7f212c56a98ef90774`, which includes the upstream GCC/Clang build
fixes, response-compression / request-body read-path optimizations, request/response DTO
reflection helpers, and the server high-concurrency request-path optimizations (immutable
runtime-config snapshot, vector-backed query parameters, zero-allocation routing path segments,
lazy decoded path segments, thread-local request arena pool, empty-body fast path, inline
connection read buffer, smaller connection state, a dedicated accept reactor handing connections
round-robin to per-core single-threaded workers with lock-free session lists, a sharded hash
timing wheel for connection timeouts with same-tick refresh coalescing and single-threaded
lock-free mode, coalesced small-response writes, a single `prepare_payload()` call site, and
lazy allocation of the async mutex wait queue, a dedicated TLS listener that skips protocol
detection, SSL session reuse with release-buffers mode, llhttp-based client and server HTTP
parsing with a private message/serializer and zero-copy server request bodies, and a Beast-free
RFC 6455 WebSocket implementation, tagged unions replacing body/compressor virtual dispatch,
connection-level request/response reuse, and header values streamed directly into arena-backed
field entries with static standard header names), fetched at image build time. `boost-beast` is no longer
installed by the `Dockerfile`, verifying that the pinned framework builds without Boost.Beast.
Dependencies are pinned through vcpkg commit
`84bab45d415d22042bd0b9081aea57f362da3f35`.

## Standard-mode note

The public upstream repository currently has no published release tags. The `Dockerfile` therefore
pins the full commit described above; if a release tag is published later, replace
`HTTPLIB_COMMIT` with that tag. This is the main Standard-mode policy item to review before
submission.

## Build and validation

The entry is built and validated by the HttpArena tooling (Linux/WSL2 with Docker):

```bash
./scripts/validate.sh httplib
./scripts/benchmark-lite.sh httplib baseline
```

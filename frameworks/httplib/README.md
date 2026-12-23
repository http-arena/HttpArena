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
- `GET /json/:count?m=N` builds `{items, count}` per request from the dataset loaded at startup;
  plaintext responses are compressed via the framework's built-in response negotiation.
- `POST /echo` over TLS echoes the body verbatim for Content-Length, chunked, and empty bodies.
- `GET /static/*` over TLS uses `set_static_mount_point` against the mounted `/data/static` directory
  and follows disk changes; the `.js` MIME type is normalized through the route's `after` aspect.
- `WS /ws` echoes text/binary frames with their original opcode.

The framework is pinned in the `Dockerfile` to commit
`26b1a86ac3bc9837da64f538ef660965190b887d`, which includes the upstream GCC/Clang build
fixes and response-compression / request-body read-path optimizations, fetched at image
build time. Dependencies are pinned through vcpkg commit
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

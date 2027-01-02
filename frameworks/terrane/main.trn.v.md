# httparena/main

Multi-core `SO_REUSEPORT` HTTP/1.1, WebSocket, cleartext HTTP/2 (`h2c`), gRPC, and TLS 1.3
(`:8081` HTTP/1.1+TLS, `:8443` HTTP/2+TLS) server entrypoint for `http-arena/HttpArena`
(configurable via `--port` / `$PORT`, `--h2c-port` / `$H2C_PORT`, `--tls-port` / `$TLS_PORT`,
`--h2-tls-port` / `$H2_TLS_PORT`, `--cert` / `$TLS_CERT`, `--key` / `$TLS_KEY`, `--workers`,
`--uring`, `--dataset` / `$DATASET_PATH`, `--static-dir` / `$STATIC_DIR`, and `$DATABASE_URL`).

## Permissions
- Only: `alloc, io, clock, fs, net, async, rng`

## Dependencies
- `std/core` (allow: `pure`)
- `std/alloc` (allow: `alloc`)
- `std/cli` (allow: `alloc`)
- `std/io` (allow: `alloc, io`)
- `std/time` (allow: `clock`)
- `std/async` (allow: `alloc, async`)
- `std/fs` (allow: `alloc, fs`)
- `std/http` (allow: `alloc, net`)
- `std/compress` (allow: `alloc`)
- `std/json` (allow: `alloc`)
- `std/crypto` (allow: `alloc, rng`)
- `std/net` (allow: `alloc, net`)
- `ext/http` (allow: `alloc, io, clock, fs, net, rng`)
- `ext/brotli` (allow: `alloc`)
- `ext/postgres` (allow: `alloc, clock, fs, net, rng`)
- `ext/tls` (allow: `alloc`)
- `ext/quic` (allow: `alloc, clock, fs, io, net, rng`)

## Limits
- Wasm size: <= 1024 KB
- Max fn params: <= 12
- Max fn branches: <= 65
- Max loop depth: <= 4
- Max fn lines: <= 150
- Max file lines: <= 500
- Overflow: checked

## Behavior

### `main(argv: bytes) -> int`
Starts the multi-core HttpArena HTTP/1.1, WebSocket, `h2c`, and gRPC benchmark server on
`0.0.0.0:8080` and `0.0.0.0:8082` until signaled.
- Unchecked: `long-running multi-core HttpArena benchmark server entrypoint`

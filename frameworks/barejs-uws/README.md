# barejs-uws

[BareJS](https://github.com/xarhang/bareJS) `0.3.10` running on Node.js via its built-in `uWebSockets.js` driver (`engine: "uws"`), with one cluster worker per available CPU core.

- **HTTP/1.1 + WebSocket**: `:8080` via `app.listen(8080, "0.0.0.0", true, { engine: "uws", maxRequestBodySize: 128 * 1024 * 1024 })`
- **HTTP/1.1 over TLS**: `:8081` via `uWebSockets.js` `SSLApp` when `/certs/server.crt` and `/certs/server.key` are mounted (without `compress()` on `/json/:count`, matching `json-tls`)
- **Tier-1 Request/Response Helpers**: `ctx.rawText()`, `ctx.rawBytes()`, `ctx.bytes()`, and `ctx.getHeader()` for zero-stream body and binary responses
- **Compression & Static**: built-in BareJS `compress()` middleware (scoped to `/json/:count` on `:8080`) and `staticFile()` handler with pre-compressed `.br`/`.gz` variant selection off `Accept-Encoding`
- **Database**: lazy `pg` connection pool sized per worker from `DATABASE_MAX_CONN` with named prepared statements

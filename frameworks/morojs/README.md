# morojs

MoroJS on its native HTTP engine, clustered by the framework itself.

## Stack

- **Language:** JavaScript
- **Runtime:** Node.js 26
- **Framework:** [MoroJS 1.9](https://github.com/Moro-JS/moro) on `@morojs/engine` 1.4, its own native HTTP engine
- **Build:** Multi-stage on `node:26.13-trixie-slim`; the engine ships prebuilt binaries, so no toolchain

## Endpoints

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/baseline11` | GET/POST | Sums query parameter values, plus the body for POST |
| `/baseline2` | GET | Sums query parameter values |
| `/delay/:ms` | GET | Answers `ms` milliseconds later |
| `/json/:count` | GET | Serializes a slice of the dataset, brotli or gzip when the client accepts one |
| `/json?k=` | POST | Parses any JSON document, reorders its arrays by `k` and sends it back |
| `/echo` | POST | Returns the request body back verbatim |
| `/ws` | WebSocket | Echoes every text and binary frame |
| `/async-db` | GET | Reads from PostgreSQL through a `postgres` pool |
| `/fortunes` | GET | Reads the fortune rows, appends the runtime row, sorts and renders a Pug template |
| `/static/:filename` | GET | Serves a file through the framework's `staticFiles` middleware |
| `/benchmark.BenchmarkService/GetSum` | gRPC | Adds the two numbers of its request |
| `/public/*`, `/api/items/:id`, `/api/me` | GET/POST | The production-stack routes, with a cache-aside on the framework's cache adapters |
| `/spec`, `/spec/headers` | GET/HEAD/OPTIONS/POST | The compliance routes |
| `/parse` | POST | The body parsed by its media type (resilience suite) |

## Notes

- Standard mode: `createApp()` with its defaults on the native engine. Request logging is off, as it
  is by default in production, and the log level is `warn`.
- Clustering is Moro's own (`performance.clustering`): one worker thread per core, each binding the
  port through `SO_REUSEPORT`. The count is read when the server starts, from the container's CPU
  quota or, without one, from the CPUs it is pinned to; the Postgres pool is divided by it.
- One process serves every listener, an app per listener on the same worker threads: `8080`
  HTTP/1.1 and cleartext gRPC, `8081` HTTP/1.1 over TLS, `8443` HTTP/2 and gRPC over TLS and
  HTTP/3 (UDP), `8082` cleartext HTTP/2, and `9000` for `tls_check` (`server.ssl.watch: true`).
  The TLS listeners start only when their certificates are mounted. HTTP/3 is the framework's
  (`server.http3: true`), with its defaults, on IPv4 and IPv6: a QUIC client of `localhost` that
  finds nobody on `::1` does not go on to `127.0.0.1` as a TCP client does.
- gRPC is the framework's own (`app.grpcInit({ adapter: 'engine' })`), served on the port of the HTTP
  routes by every worker, with its defaults. `@grpc/proto-loader` makes the message code from
  `benchmark.proto`; the handler sees plain objects.
- `json-comp` is the framework's `compression()` middleware on the `/json` route alone, at the
  levels its guide recommends for replies built per request: brotli at quality 3 preferred, gzip at
  level 3 otherwise. At these the engine's own compressor encodes the reply.
- Static files are `staticFiles({ root: '/data/static', precompressed: true, cache: true })`.
- `server.backlog: 16384`, for the connection churn of the gateway and production-stack edges, and
  `UV_THREADPOOL_SIZE=64` in the Dockerfile, since Node reads it only at process start.
- PostgreSQL goes through the `postgres` driver (postgres.js) with its defaults: queries written as
  SQL, prepared once per connection, and sent without waiting for the answer to the one before. Its
  pool takes a quarter of `DATABASE_MAX_CONN`, divided among the workers. `/async-db` answers an
  empty list only when the database cannot be reached; a query that fails is a 500. Moro ships no
  view layer, so the fortunes template (`views/fortunes.pug`) is compiled once per worker with
  `pug.compile`.
- The gateway and production-stack edges are stock nginx (`nginx:1.27-alpine`), with a QUIC listen
  for `gateway-h3`. They keep connections open for the whole run: `keepalive_requests 1000000` on
  both sides and up to 2048 idle connections per worker to the server. The compose files pin every
  service to CPUs of its own (`cpuset`). The cache-aside uses `RedisCacheAdapter` on `REDIS_URL` and
  `MemoryCacheAdapter` without it.
- The connection, compliance and resilience suites run on the framework's defaults; nothing is set
  for them here.

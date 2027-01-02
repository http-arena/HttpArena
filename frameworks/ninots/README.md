# ninots

ninots (`srdproject`) is a Bun-native TypeScript web framework built on `Bun.serve({ routes })`.
This entry implements the **HTTP/1.1 family** of the [HttpArena](https://http-arena.com/docs/)
contract and the `h1` compliance route.

## Stack

- **Language:** TypeScript
- **Runtime:** Bun 1.5.0 (`oven/bun:1.5.0`)
- **Framework:** [ninots](https://github.com/joaovjo/srdproject), published on npm as
  [`srdproject` 0.2.1](https://www.npmjs.com/package/srdproject) (MIT), pinned by the exact
  version in `package.json` and by `bun.lock`
- **Mode / type:** `standard` / `experimental`
- **Source:** `server.ts` in this directory (`package.json` and `bun.lock` only pin the dependency)

## Listeners

| Port | Transport | Protocol | Profiles |
|---|---|---|---|
| 8080 | TCP | HTTP/1.1 | `baseline`, `limited-conn`, `uneven-con`, `async`, `latency-1m`, `latency-10k`, `connections-1m`, `json`, `json-comp` and `/spec` |
| 8081 | TLS | HTTP/1.1 | `json-tls`, `static-tls`, `8gbit` |

Both listeners share the same route table (`createHttpState()` + `defineRoutes()` + `serve()`).
The TLS listener starts only when `/certs/server.crt` and `/certs/server.key` exist.

## Endpoints

| Endpoint | Method | Profiles | Description |
|---|---|---|---|
| `/baseline11` | GET, POST | `baseline`, `limited-conn`, `uneven-con`, `latency-1m`, `latency-10k`, `connections-1m` | Sums the integer values of the query parameters; POST also adds the integer body |
| `/delay/{ms}` | GET | `async` | Waits `ms` milliseconds with `Bun.sleep` (a per-request asynchronous timer) and answers `ms` as text |
| `/json/{count}?m={multiplier}` | GET | `json-comp`, `json-tls` | Reads `/data/dataset.json` at startup, returns `{items, count}` with `total = price * quantity * m`; compressed by the framework's `jsonResponse` |
| `/json?k={k}` | POST | `json` | Parses the body with `request.json()`, reorders every array in place (reverse, then rotate right by `k`) and answers with the framework's `jsonResponse(request, document)`; invalid JSON or non-object/array root gets 400 |
| `/echo` | POST | `8gbit` | Echoes the request body byte for byte by returning the decoded request body stream (`request.body`) as the response body; works with `Content-Length` and chunked framing, including an empty body. Bun answers a streamed body with `Transfer-Encoding: chunked` |
| `/static/{name}` | GET | `static-tls` | Serves a file from `/data/static` read from disk on each request; picks the precompressed `.br`/`.gz` sibling on disk when the client accepts it; rejects names outside `[A-Za-z0-9._-]+` and `..` |
| `/spec` | GET, HEAD, OPTIONS, POST | compliance `h1` | GET/HEAD `spec ok` (text/plain); OPTIONS with `Allow: GET, HEAD, POST, OPTIONS`; POST echoes the body (application/octet-stream) |
| `/spec/headers` | GET, POST | compliance `h1` | One `Name: Value` line per received request header; POST reads and discards the body |

## Settings and departures from the framework defaults

No patches to the framework or runtime, and no CPU pinning. The settings that differ from the
`srdproject` defaults are:

- `hostname: "0.0.0.0"` instead of the default `127.0.0.1`: required by `connections-1m`, which
  spreads its connections over 127.0.0.1-127.0.0.32; `serve()` documents `0.0.0.0` for containers.
- `idleTimeout: 120` instead of the default 10: keeps idle keep-alive connections open for the
  held-connection profile (the documented requirement is at least 5 seconds); same value used by
  other Bun entries.
- `reusePort: true` and one worker process per CPU: worker count comes at start from
  `os.availableParallelism()` (which follows the container's cpuset) capped by the cgroup v2
  `cpu.max` quota; every worker binds 8080/8081 with `SO_REUSEPORT`.
- `createLogger({ level: "error", sink: () => {} })`: request and error logging off.

## Framework-level notes

- **Request body limit:** `maxRequestBodySize` is not overridden; `serve()` keeps its documented
  1 MiB default, which covers the largest contract body (`/json`, up to 1 MiB).
- **Completeness:** routing uses `defineRoutes()` with path parameters; the request comes from the
  framework's `BunRequest` (params, headers, body); responses are declared with status, headers and
  body (`Response`, `jsonResponse()`). The `middleware` axis is the framework's documented
  `defineMiddleware()` pipeline; this entry registers only the route module through `.use(defineRoutes(routes))`
  and does not call `defineMiddleware`.
- **Query parameters** are read with the standard `URL` API (`new URL(request.url).searchParams`);
  `srdproject/http` exposes no query helper, and its own web-frameworks benchmark uses the same
  standard API. Path parameters come from Bun's native route parameters through `defineRoutes`
  (`request.params`).
- **JSON compression (`json-comp`, `json-tls`, `json`)** is the framework's
  `jsonResponse(request, body)`, which negotiates `Accept-Encoding: gzip` and compresses the
  serialized string directly with `Bun.gzipSync`; the entry itself does not compress JSON and
  does not inspect `Accept-Encoding`.
- **Static files (`static-tls`)**: `srdproject/http` 0.2.1 has no static file handler
  (`fileSystemRoutes` is page routing), so `/static/:name` reads from `/data/static` on each
  request and keeps nothing in memory. `Accept-Encoding` is read only there, to select a
  precompressed `.br`/`.gz` file that already exists on disk (allowed by the static file rules).
- **JSON (`json`)** is parsed with Bun's `request.json()`, every array is reordered in place
  (no copy), and the response goes through the framework's `jsonResponse(request, document)`;
  every response is computed from the request's own bytes.
- **Families not entered:** HTTP/2, HTTP/3, WebSocket, gRPC, Gateway and Database. `srdproject`
  0.2.1 serves HTTP/1.1 through `Bun.serve({ routes })` and exposes no HTTP/2, HTTP/3, WebSocket,
  gRPC, template-engine or raw-SQL server API; the HTTP/1.1 family it enters is covered in full
  (every scored profile plus the reference-only `uneven-con` and `static-tls`, and `spec: ["h1"]`).

## Build and validate

```bash
# from a checkout of http-arena/HttpArena
mkdir -p frameworks/ninots
cp <this directory>/* frameworks/ninots/
./scripts/validate.sh ninots
```

Validation run on 2027-01-02 (UTC) against HttpArena `04cf9b090f6e607ea2223d8c4aa1720701488d67`
with Docker `29.10.2` / API `28.0.0`, Bun `1.5.0` and `openssl 3.5.10`:

```
=== Results: 106 passed, 0 failed ===
```

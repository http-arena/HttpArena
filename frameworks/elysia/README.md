# elysia

Ergonomic Bun-native TypeScript framework running a multi-process cluster behind Bun's HTTP server.

## Stack

- **Language:** TypeScript
- **Framework:** [Elysia](https://elysiajs.com) 1.4.34 + `@elysiajs/static`
- **Templates:** Handlebars (`views/fortunes.hbs`, embedded into the binary at build time)
- **Engine:** Bun 1.5.0 (JavaScriptCore)
- **Build:** `bun build --compile --minify`, distroless runtime

## Endpoints

| Endpoint | Method | Description |
|---|---|---|
| `/pipeline` | GET | Returns `ok` (plain text) |
| `/baseline11` | GET | Sums query parameter values |
| `/baseline11` | POST | Sums query parameters + request body |
| `/baseline2` | GET | Sums query parameter values |
| `/json/{count}` | GET | Builds a fresh array from the dataset and calculates each total using the query multiplier |
| `/delay/{ms}` | GET | Waits asynchronously using `Bun.sleep` and returns the delay |
| `/async-db` | GET | Postgres range query: `SELECT ... WHERE price BETWEEN $min AND $max LIMIT $limit` |
| `/echo` | POST | Returns the request body back verbatim |
| `/static/*` | GET | Served by `@elysiajs/static` from `/data/static` with precompressed variants when available |
| `/crud/items` | GET | Paginated list by `category`, `page`, `limit` |
| `/crud/items` | POST | Upsert via `INSERT ... ON CONFLICT DO UPDATE`, returns 201 |
| `/crud/items/{id}` | GET | Cache-aside read through Redis, `X-Cache: HIT`/`MISS` |
| `/crud/items/{id}` | PUT | Update, then invalidate the cached entry |
| `/fortunes` | GET | 200 rows plus one runtime row, sorted, rendered through Handlebars |

The TLS listener on port **8081** serves JSON, static files and echo requests for
`json-tls`, `static-tls` and `8gbit`. It starts when the harness mounts `/certs`.

## Response headers and hook scope

Both listeners send `Server: Elysia`. The baseline, pipeline and delay routes
set `Content-Type: text/plain` explicitly. The pipeline handler computes the
same ETag as Bun's static response from the bytes of its `ok` body.

Both listeners use a plugin-local `onBeforeHandle` hook for precompressed assets.
Only a matched static route checks for the original file and a requested
`.br` or `.gz` variant.
The static plugin handles uncompressed files and missing assets.

On port 8080, the small plaintext routes are registered before the
[compression hook](https://elysiajs.com/essential/life-cycle).
Elysia parses queries and request bodies. Both listeners use the same
`mapResponse` hook for `/json/:count`. It negotiates gzip or Brotli on every
request, including small lists, and leaves the body uncompressed when the
client requests neither. Other eligible responses retain the 1,024-character
threshold. Each compressed response uses `Bun.gzipSync` or `node:zlib` at
default settings.

## Notes

- HTTP/1.1 on port 8080 with one cluster worker per CPU reported by `availableParallelism()`
- Each worker loads `/data/dataset.json` at startup
- Postgres through `Bun.SQL` and Redis through `Bun.RedisClient`, both shipped with the runtime, so the database profiles add no dependency. Workers divide a pool budget of `min(DATABASE_MAX_CONN, 240)`
- `fortunes` renders through Handlebars, which escapes `{{ }}` by default - the profile's load-bearing check. Standard mode requires a real template engine whose template is its own artifact, so `views/fortunes.hbs` is imported as text and embedded into the compiled binary rather than built as a string in the handler
- The `/async-db` handler returns an empty list when Postgres is unavailable

## Type check

After installing the locked dependencies including development types, run
`tsc --noEmit --target esnext --module preserve --moduleResolution bundler --types bun --skipLibCheck server.ts assets.d.ts`.
The declaration in `assets.d.ts` describes the text import of the Fortunes template.

# akhal

[Akhal](https://github.com/atomsprout/akhal) is an Express-style framework for Blood.

| Profile | Route | What answers |
|---|---|---|
| baseline, limited-conn, connections-1m, latency-1m, latency-10k | `/baseline11` | `c.query_i64`, `c.body`, `c.number` |
| async | `/delay/{ms}` | `c.after` |
| json | `POST /json?k=` | `c.json` into a `std.json.Value`, reordered, and `c.send` |
| json-comp, json-tls | `/json/{count}?m=` | typed values through `c.send`, with the `akhal.compress` middleware |
| 8gbit | `POST /echo` | `c.body`, `c.bytes` |
| resilience (parser attacks) | `POST /parse` | `akhal.form_fields`, `akhal.multipart_count`, `akhal.json_shape_ok`, `Options.inflate_body` |
| echo-ws, echo-ws-pipeline, echo-ws-limited | `/ws` | `c.echo_message`, behind `Routes.ws` |
| baseline-h2, baseline-h2c | `/baseline2` | the baseline handler, over HTTP/2 |
| json-h2c | `/json/{count}?m=` | the json-comp handler, over HTTP/2 |
| static-h2 | `/static/*` | `Routes.files`, which sends the `.br` or `.gz` beside a file |
| unary-grpc | `/benchmark.BenchmarkService/GetSum` | `Routes.rpc`, over h2c on 8080 |
| unary-grpc-tls | `/benchmark.BenchmarkService/GetSum` | the same, over TLS on 8443 |
| baseline-h3 | `/baseline2` | the baseline handler, over HTTP/3 |
| static-h3 | `/static/*` | the static-h2 route, over HTTP/3 |
| spec (h1, h2, h3, ws) | `/spec`, `/spec/headers`, `/ws` | the compliance suites' route, on the same listeners |

## Declarations

- **Type `experimental`**: Akhal has no production use to point to.
- **Mode `tuned`**: Blood 0.0.26 is pre-alpha, and Akhal is pinned to a commit because it has no
  stable release.
- **Settings that are not the defaults**: the build flags `--opt 3 --lto full`, where `blood build`
  has neither; the listeners the profiles name, the allocator below,
  and `inflate_body`, 4 MiB instead of 0, so that `POST /parse` can read a compressed body; no
  measured profile sends one. `max_held` is at its default, 384 MiB for each worker, unless the
  environment sets `MAX_HELD`, which the image does not.
- **CPU affinity**: Akhal starts one worker per CPU it may use and pins each to its own.
- **TLS** is OpenSSL, over QUIC as well, where **ngtcp2** has the transport and **nghttp3** the HTTP/3.
- **JSON** is `std.json`, from Blood's standard library, for types and for documents of any shape.
- **Compression** is gzip by libdeflate at level 1, Akhal's default.
- **Allocator**: the image preloads mimalloc in place of the C library's.

## Files

`Dockerfile` builds the image from this directory with `image/package.blood`, which takes Akhal from
its repository like any application would. The `package.blood` beside this file builds the same
source against the working tree.

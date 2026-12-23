# Roxygen

[Roxygen](https://github.com/facebookincubator/roxygen) is Meta's HTTP library
for Rust. This entry uses the `ferroxygen_*` 0.2.0 crates from crates.io.
Roxygen's HTTP/3 support uses [mvfstr](https://github.com/meta/mvfst) for QUIC.

| Protocol | Port | Endpoints | Profiles |
| --- | --- | --- | --- |
| h2c | TCP 8082 | `/baseline2`, `/json/{count}` | `baseline-h2c`, `json-h2c` |
| HTTP/2 over TLS | TCP 8443 | `/baseline2`, `/static/*` | `baseline-h2`, `static-h2` |
| HTTP/3 | UDP 8443 | `/baseline2`, `/static/*` | `baseline-h3`, `static-h3` |

All three protocols use the same request handler. For requests without a
body, `HttpHandler::respond_now` returns a `FixedResponse` directly. Requests
with a body use the asynchronous handler and the same routing logic. For
example, `POST /spec` reads and echoes the request body.

## Configuration

- One `HttpServer` serves HTTP/2 over TLS and HTTP/3 on the same workers.
  A second server handles h2c. Each server starts one worker per CPU in the
  process's affinity mask so it respects the harness's CPU allocation.
- Both secure listeners use the certificate and key mounted under `/certs`.
  HTTP/2 uses rustls with ring, TLS 1.3 and session tickets. It prefers
  AES-128-GCM to use hardware acceleration on the benchmark host. HTTP/3
  uses Roxygen's default QUIC settings with the mounted credentials.
- HTTP/2 allows 1,024 concurrent streams, a 1 MiB stream window and a 10 MiB
  connection window to keep the multiplexed transfers moving. The header
  list limit is 32 KiB. Response header values are sent verbatim.
- The HTTP session read, idle and write timeouts are disabled for these
  bounded runs. Workers clone constant response headers and omit `Date`
  to avoid reading the clock on each request. The allocator is mimalloc.

## Static files

`/static/*` is served by
[`StaticFiles`](https://github.com/facebookincubator/roxygen/blob/main/server/src/experimental/static_files.rs)
from `roxygen_server::experimental`. Each worker checks the file with `stat`
on every request. It caches a file after two seconds without changes and
reuses it only while the inode, size and timestamps match. When
`Accept-Encoding` allows, it serves the precompressed `.br` or `.gz` sibling.

## Running locally

From the repository root on Linux with Docker Engine installed, run

```bash
./scripts/validate.sh roxygen
./scripts/benchmark-lite.sh roxygen baseline-h3,static-h3
./scripts/benchmark-lite.sh roxygen baseline-h2,static-h2
```

The lite host skips h2c. On a host configured for the full benchmark, run

```bash
./scripts/benchmark.sh roxygen baseline-h2c,json-h2c
```

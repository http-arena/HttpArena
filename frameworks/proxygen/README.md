# Proxygen

[Meta's Proxygen](https://github.com/facebook/proxygen) serving every protocol
HttpArena exercises, using Proxygen's callback server APIs:

- `proxygen::HTTPServer` on TCP 8080 for HTTP/1.1 and RFC 6455 WebSocket
  upgrades, TCP 8081 for HTTP/1.1 over TLS (ALPN `http/1.1` only), TCP 8082 for
  prior-knowledge h2c, and TCP 8443 with TLS/ALPN `h2`.
- Proxygen's mvfst-backed `HQServer` with ALPN `h3` on UDP 8443.

Both server APIs run in one process, each with its own affinity-aware I/O pool,
so whichever transport is being benchmarked can use the full CPU set while the
other pool sleeps. Size them independently with `PROXYGEN_THREADS` and
`PROXYGEN_H3_THREADS` (`0` = available CPUs).

| Listener | Endpoints | Subscribed profiles |
| --- | --- | --- |
| HTTP/1.1 `:8080` | `/baseline11`, `/pipeline`, `/json/{count}`, `/delay/{ms}`, `/upload`, `/static/*`, `/ws` | `baseline`, `pipelined`, `limited-conn`, `latency-1m`, `latency-10k`, `connections-1m`, `async`, `json-comp`, `echo-ws`, `echo-ws-pipeline`, `echo-ws-limited` |
| HTTP/1.1 TLS `:8081` | `/baseline11`, `/json/{count}`, `/echo`, `/static/*` | `json-tls`, `8gbit`, `connections-1m-tls`, `static-tls` |
| h2c `:8082` | `/baseline2`, `/json/{count}` | `baseline-h2c`, `json-h2c` |
| HTTP/2 TLS `:8443` | `/baseline2`, `/static/*` | `baseline-h2`, `static-h2` |
| HTTP/3 QUIC `:8443` | `/baseline2`, `/static/*` | `baseline-h3`, `static-h3` |

The JSON routes parse the dataset once into typed records, then serialize each
requested slice and its derived `total` fields per request, writing straight
into the response buffer (strings are escaped with `folly::json::escapeString`).
This replaced deep-copying a `folly::dynamic` per item and walking the copy with
`folly::toJson` - about 20 allocations an item - and measured roughly 3x on
json-h2c. Uploads count bytes delivered through the body callbacks rather than
trusting `Content-Length`.

`/delay/{ms}` answers after `ms` milliseconds from a `folly::AsyncTimeout` on the
connection's EventBase, not the EventBase's `HHWheelTimer`, whose 10 ms tick
would round the profile's 10 ms delay up toward 20 ms. `/echo` collects the
request body as an IOBuf chain, without coalescing it, and sends it back.

## Static assets

Files are read from the mounted directory on every request — one `open`, one
`fstat`, one `readFull` straight into the response buffer, no intermediate
`std::string`. There is no cache: the arena's static rules require the served
bytes to follow the disk, and explicitly exclude a cache assembled in the entry
("no reading the directory into a map at startup"). `validate.sh` enforces this
with a staleness probe that swaps the file underneath a running server.

The precompressed `.br`/`.gz` siblings are served when the client accepts them,
which the rules allow "by selecting the variant in the entry off
`Accept-Encoding`" — those bytes already exist on disk, so choosing one is a
file read rather than compression. Selection is a delimited token match that
honours `q=0`, preferring brotli, then gzip, then the byte-exact original,
which is what a client sending no `Accept-Encoding` always gets.

That removes the on-the-fly gzip of every CSS/JS/HTML response, which was the
dominant cost in the static profiles.

Response compression via Proxygen's `CompressionFilter` is therefore scoped to
`application/json`, the only content type still compressed at request time and
the one `json-comp` is scored on. The gzip level is Proxygen's default
(`Z_DEFAULT_COMPRESSION`); level 9 measured as a net loss, trading 2.3% of
throughput for 0.35% smaller bodies under the `(minBpr/myBpr)²` scoring.

The WebSocket handler uses Proxygen's upgrade handshake (including its
per-connection `Sec-WebSocket-Accept` calculation) and implements incremental
RFC 6455 frame parsing: client frames are unmasked before text or binary data is
echoed, and fragmented messages, multiple frames per read, ping/pong and close
frames are all handled. This entry claims WebSocket support over HTTP/1.1 only,
which is the protocol HttpArena's WebSocket profiles exercise.

## Shared source tree

`frameworks/proxygen` is the build context for **both** Proxygen entries. The
`TARGET` build arg picks the server, the same way `sark-h3` reuses `sark`:

| Entry | Build | Server API |
| --- | --- | --- |
| `proxygen` | `docker build frameworks/proxygen` | `src/ClassicServer.cpp` + `src/ArenaHQServer.cpp` |
| `proxygen-coro` | `frameworks/proxygen-coro/build.sh` (`--build-arg TARGET=coro`) | `src/CoroServer.cpp` |

`src/ArenaCommon.h` holds the routing, parsing, static-asset and validation
helpers both servers share, so a fix lands in both entries at once.

## Allocator

Both images `LD_PRELOAD` mimalloc (pinned by tag in the Dockerfile). glibc malloc
is the binding constraint on the allocation-heavy profiles - Proxygen allocates
per request and per event, and the coroutine server allocates a frame per event.
Measured here it is worth roughly +41%/+82% (classic/coro) on `json-comp`.
`MIMALLOC_PURGE_DELAY=1` is set because the default (10 ms) retains ~17% more
memory on `json-comp` at 16384 connections for no throughput gain; going to 0
would cut memory 4x further but costs 44% of that profile, so it is not used.

## Image

Proxygen and its dependency tree (folly, fizz, wangle, mvfst) are built in the
`deps` stage from a pinned upstream commit (`ARG PROXYGEN_COMMIT`), rather than
taken from `ghcr.io/facebook/proxygen/base`. That image is built by getdeps'
default `RelWithDebInfo` (`-O2 -g`) with GCC and no LTO; production Proxygen
ships clang with ThinLTO and `-march`. Here every getdeps project, and the Arena
binary, is built with clang, `CMAKE_BUILD_TYPE=Release`, ThinLTO and
`-march=x86-64-v3`. Over a plain clang opt build that measured +14% (classic) /
+10% (coro) on h2c baseline and +5% / +1% on HTTP/1.1 baseline. getdeps pins each
dependency's revision under `build/deps/github_hashes`, so the commit alone makes
a round reproducible - bump it deliberately.

The final stage contains only the Arena binary and the shared libraries `ldd`
resolves for it, on a digest-pinned Ubuntu 24.04, running as the unprivileged
`httparena` user (UID/GID 10001).

HttpArena mounts `/certs/server.crt`, `/certs/server.key`, `/data/dataset.json`
and `/data/static` at runtime; no benchmark data is baked into the image.

## Local validation

From the repository root, on a host where the standard ports are free:

```bash
./scripts/validate.sh proxygen
./scripts/benchmark.sh proxygen baseline
```

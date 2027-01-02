# neton

The Kotlin/Native entry uses Neton's default HTTP adapter. Handlers start
on the connection reactor with DIRECT execution. The sum handler reads
integer parameters and a decimal request body through the public HTTP
helpers and writes the result as plain text.

The HTTP/1.1 baseline uses the synchronous decimal route API with borrowed request bodies and unboxed integer defaults. The Dockerfile pins the Neton 179 candidate and its four source dependencies by commit and verifies each archive before building. The runtime enables multishot receive with 2,048 provided buffers of 4 KiB per reactor.

The server configuration sets `timeout = 0` and `maxConnections = 524288`.

The entry selects parallel marking (PMCS) at link time. At startup,
the executable sets a 1 GiB minimum heap and a 2 GiB target heap with
`pauseOnTargetHeapOverflow=false`. The target is not a hard memory cap. Measure both throughput and tail latency when
comparing collectors, as marking may pause the application.

The database routes opt into the internal `SqlxDatabase` API for lazy
initialization. Baseline and protocol checks do not require a database.

The shared HTTP/1.1 and HTTP/2 route table handles GET, HEAD, POST and
OPTIONS on `/spec` and echoes request headers on `/spec/headers`.

## Ports

| Port | Protocol |
|---|---|
| 8080 | HTTP/1.1 |
| 8082 | HTTP/2 cleartext (prior knowledge) |
| 8081 | HTTP/1.1 TLS |
| 8443 | HTTP/2 TLS (ALPN) |

All listeners serve one route table. TLS starts when the harness mounts certificates.

## Running it outside the container

The harness mounts the dataset at `/data/dataset.json`. For local builds, copy
this entry to a separate directory named `arena`. Extract the five pinned
archives from the Dockerfile alongside it in sibling directories named
`neton`, `io`, `http`, `tls` and `websocket`. From `arena`, run

```bash
./gradlew -Pnetonstream.local=true linkReleaseExecutableMacosArm64
ARENA_DATASET=/path/to/HttpArena/data/dataset.json ./build/bin/macosArm64/releaseExecutable/neton-httparena.kexe
```

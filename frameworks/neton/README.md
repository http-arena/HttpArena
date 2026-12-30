# neton

The Kotlin/Native entry uses Neton's default HTTP adapter. Handlers start
on the connection reactor with DIRECT execution. The sum handler reads
integer parameters and a decimal request body through the public HTTP
helpers and writes the result as plain text.

The entry selects parallel marking (PMCS) at link time. The heap settings
are local to this executable. Measure both throughput and tail latency when
comparing collectors, as marking may pause the application.

## Ports

| Port | Protocol |
|---|---|
| 8080 | HTTP/1.1 |
| 8082 | HTTP/2 cleartext (prior knowledge) |
| 8081 | HTTP/1.1 TLS |
| 8443 | HTTP/2 TLS (ALPN) |

All listeners serve one route table. TLS starts when the harness mounts certificates.

## Running it outside the container

The harness mounts the dataset at `/data/dataset.json`. To run on a developer
machine, point `ARENA_DATASET` somewhere writable:

```bash
./gradlew linkReleaseExecutableMacosArm64
ARENA_DATASET=../../data/dataset.json ./build/bin/macosArm64/releaseExecutable/neton-httparena.kexe
```

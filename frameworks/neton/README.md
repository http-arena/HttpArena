# neton

This pre-release measurement uses Tuned mode. The Dockerfile pins the Neton
1.2.0-beta.2 and HTTP 0.5.0 release branches by commit. The Gradle composite
uses these sources unchanged. All other libraries resolve from Maven Central.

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

Check out the two revisions specified in Dockerfile as sibling directories
`../neton` and `../http` before invoking Gradle. The harness mounts the dataset at `/data/dataset.json`. To run on a developer
machine, point `ARENA_DATASET` somewhere writable:

```bash
./gradlew -Pnetonstream.local=false linkReleaseExecutableMacosArm64
ARENA_DATASET=../../data/dataset.json ./build/bin/macosArm64/releaseExecutable/neton-httparena.kexe
```

# quarkus-tuned

Same application as `quarkus-production`, with the server and the JVM tuned. Tuned mode. gRPC is served by `quarkus-tuned-grpc`, the same display name, with the same tuning.

## Differences from `quarkus-production`

| Setting | Where | Effect |
|---------|-------|--------|
| `-XX:+UseParallelGC`, `-XX:+UseNUMA` | `Dockerfile` | Throughput-oriented collector, NUMA-aware allocation |
| `--sun-misc-unsafe-memory-access=allow` | `Dockerfile` | Lets Netty keep using `sun.misc.Unsafe` on JDK 25 |
| `-Dio.netty.buffer.checkBounds=false`, `-Dio.netty.buffer.checkAccessible=false` | `Dockerfile` | Netty buffer safety checks off |
| `-Dvertx.disableURIValidation=true`, `-Dvertx.disableHttpHeadersValidation=true` | `Dockerfile` | Request URI and header validation off |
| `-Dvertx.disableMetrics=true`, `-Dvertx.disableWebsockets=true`, `-Dvertx.threadChecks=false`, `-Dvertx.disableContextTimings=true` | `Dockerfile` | Vert.x bookkeeping off |
| `quarkus.vertx.native-transport=if-available` | `application.properties` | epoll or io_uring instead of NIO |
| `quarkus.http.idle-timeout=30s` | `application.properties` | Idle connections closed after 30s rather than 30 minutes |
| `quarkus.http.compression-level=1` | `application.properties` | Fastest gzip level |
| `quarkus.http.accept-backlog=-1` | `application.properties` | The kernel's backlog |

The routes, listeners and handlers are the same as `quarkus-production`'s: see its README.

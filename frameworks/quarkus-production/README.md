# quarkus-production

Quarkus 4 with Quarkus REST (RESTEasy Reactive) on Vert.x/Netty, on the JVM, default configuration. Standard mode.

## Stack

- **Language:** Java 25
- **Framework:** Quarkus 4.0 (`quarkus-rest`, `quarkus-rest-jackson`, `quarkus-grpc`)
- **Engine:** Vert.x / Netty
- **Build:** `maven:3.9-eclipse-temurin-25` → `eclipse-temurin:25-jre` runtime, started with `java -jar quarkus-run.jar` and no JVM flags

The application settings are the ports, the certificates, compression and a 25 MB request body limit. Nothing else is changed from Quarkus's defaults.

## Listeners

| Port | Protocol | Served by |
|------|----------|-----------|
| 8080 | HTTP/1.1, and gRPC over h2c | Quarkus |
| 8443 | HTTP/2 and HTTP/1.1 over TLS, gRPC included | Quarkus (`quarkus.http.ssl-port`) |
| 8081 | HTTP/1.1 over TLS, no ALPN | `TlsListener`: a Vert.x server handed the application's Router |
| 8082 | h2c (prior knowledge) | `H2cListener`: a Vert.x server handed the application's Router |

Quarkus binds one plain and one TLS port, so the other two are opened on the Vert.x instance Quarkus runs, with the same routes and JAX-RS resources, one server instance per core.

## Endpoints

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/pipeline` | GET | Returns `ok` (plain text) |
| `/baseline11` | GET | Sums the `a` and `b` query parameters |
| `/baseline11` | POST | Sums the query parameters and the request body |
| `/baseline2` | GET | Sums the query parameters, used by the HTTP/2 profiles |
| `/json/{count}?m=N` | GET | First `count` dataset items with `total = price * quantity * m` |
| `/echo` | POST | Returns the request body verbatim |
| `/delay/{ms}` | GET | Answers after `ms` milliseconds without holding a worker |
| `/async-db?min=&max=&limit=` | GET | PostgreSQL range query through HikariCP |
| `/fortunes` | GET | Fortunes page |
| `/static/{name}` | GET | Files from `/data/static`, read from disk on every request; a `.br` or `.gz` twin is sent when the client accepts it |
| `benchmark.BenchmarkService/GetSum` | gRPC | `a + b`, served by `quarkus-grpc` on the main HTTP server (`src/main/proto/benchmark.proto`) |

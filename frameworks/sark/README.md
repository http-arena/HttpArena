# Sark

A Rust web framework on Dope, an `io_uring` runtime with one thread per core.
TLS is rustls. PostgreSQL, Redis and HTML use cartel-pg, cartel-redis and tent, by the same author.

## Settings that are not defaults

| Setting | Reason |
|---|---|
| `lto = "fat"`, `codegen-units = 1` | optimization across crates |
| `panic = "abort"` | Dope ends the process on a panic |
| `peers = 1 << 17` | above the connections per worker in `connections-1m` |
| `DATABASE_MAX_CONN` split across workers | one connection budget for the entry |

## Gateway and Production Stack

| Setting | Reason |
|---|---|
| gateway: 48 CPUs for nginx, 16 for Sark | SMT siblings stay together |
| Production Stack: 44 CPUs for nginx, 2 for Redis, 12 for authsvc, 6 for Sark | separate cores for each service |
| host networking | loopback between services |
| `seccomp=unconfined`, `memlock=-1` | `io_uring` setup |
| `nofile=1048576` | sockets |
| Sark runs as `101:101` | shares its Unix socket with nginx |
| `max_fails=0` | there is only one upstream |
| nginx on loopback port 8080 | the readiness check |
| `access_log off` | no log write per request |
| `reuseport`, `backlog=65535` | one accept queue per nginx worker |
| `multi_accept on`, `worker_connections 65535` | connection bursts |
| `sendfile`, `tcp_nopush` | static files |
| `gzip_static`, `gzip_vary` | precompressed static files |
| `keepalive_requests 1000000`, upstream `keepalive 2048`, `keepalive_timeout 300s` | connection reuse |
| `quic_gso on` | fewer system calls for HTTP/3 |
| `proxy_next_upstream off` for `/api/` | no request is sent twice |

## Cache

Items and users are cached in each worker, with Redis behind them. A write invalidates the entry in every worker through Redis.

- items: 8 MiB per worker, 1 s TTL
- users: 1 MiB per worker, 30 s TTL

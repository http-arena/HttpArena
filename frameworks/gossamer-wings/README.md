# gossamer-wings

[Gossamer Wings](https://github.com/gossamer-lang/gossamer-wings) 0.2.1 on the
[Gossamer](https://github.com/gossamer-lang/gossamer) `std::http` server,
compiled to a native binary with `gos build --release`.

## Stack

- **Language:** Gossamer 0.94.4
- **Framework:** Gossamer Wings 0.2.1
- **Build:** Multi-stage, `debian:bookworm-slim` runtime

## Endpoints

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/delay/{ms}` | GET | Waits `ms` milliseconds, then returns `ms` |
| `/baseline11` | GET | Sums query parameter values |
| `/baseline11` | POST | Sums query parameters + request body |
| `/json/{count}?m=N` | GET | First `count` dataset items with `total = price * quantity * m` |
| `/echo` | POST | Returns the request body back verbatim |

## Notes

- Wings routes requests and reads path and query values into typed structs
- The server loads the dataset once at startup, and exits with an error if it is missing or malformed
- std serde writes the JSON; the std `compress_gzip` middleware compresses it at level 1, from the `[server] gzip_level` setting
- One process serves HTTP on 8080 and HTTPS on 8081 across every core

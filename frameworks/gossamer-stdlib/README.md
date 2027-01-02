# gossamer-stdlib

Gossamer's built-in HTTP server, `std::http`, with no framework.

## Stack

- **Language:** [Gossamer](https://github.com/gossamer-lang/gossamer) 0.94.13
- **Framework:** none
- **Build:** Multi-stage, `debian:bookworm-slim` runtime

## Endpoints

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/baseline11` | GET, POST | Adds the query values, plus the body for POST |
| `/delay/{ms}` | GET | Waits `ms` milliseconds, then returns `ms` |
| `/json/{count}?m=N` | GET | Returns the first `count` items with their totals |
| `/json?k=N` | POST | Returns the posted JSON document with every array reversed and rotated right by `k` |
| `/echo` | POST | Returns the request body |

HTTP is on port 8080 and HTTPS on 8081.

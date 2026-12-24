# plug-muro

Plug on the MuroPlug adapter, without Phoenix.

## Stack

- **Language:** Elixir 1.20 on OTP 29
- **Framework:** Plug with muro_plug 0.3.1
- **Build:** `mix release`, `elixir:1.20-otp-29-slim` runtime

## Endpoints

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/pipeline` | GET | Returns `ok` (plain text) |
| `/baseline11` | GET | Sums query parameter values |
| `/baseline11` | POST | Sums query parameters + request body |
| `/baseline2` | GET | Same sum as `GET /baseline11` |
| `/delay/{ms}` | GET | Waits `ms` milliseconds, then returns that number |
| `/json/{count}?m=N` | GET | First `count` dataset items with `total = price * quantity * m` |
| `/json?k=N` | POST | Parses a JSON document, reorders every array by `k`, and returns it |
| `/echo` | POST | Returns the request body back verbatim |
| `/static/*` | GET | Files from `/data/static`, including pre-compressed siblings |
| `/ws` | GET | WebSocket echo |

## Ports

| Port | Protocol |
|------|----------|
| 8080 | HTTP/1.1 and WebSocket. h2c with prior knowledge is also accepted on this port |
| 8081 | HTTP/1.1 over TLS (ALPN `http/1.1`, and `h2` when the client offers it) |
| 8082 | Cleartext HTTP/2 with prior knowledge |
| 8443 | HTTPS with HTTP/2 (ALPN `h2`) |

The TLS listeners start only when `/certs/server.crt` and `/certs/server.key` are present.

## Notes

- Routing and path/query params through `Plug.Router`
- JSON through Jason, encoded per request
- The dataset is parsed once at startup from `DATASET_PATH` or `/data/dataset.json` and kept in `:persistent_term`
- Static files through `Plug.Static` (`gzip: true`, `brotli: true`) from `DATA_DIR` (default `/data`) `/static`
- Response compression through MuroPlug `compress: true` (the adapter default is off)
- WebSocket echo through `Plug.Conn.upgrade_adapter/3` and the `WebSock` behaviour
- Listen address `{0, 0, 0, 0}` (every IPv4 interface)
- Thousand Island `num_connections` set to `:infinity`. The default is 16384 per acceptor, and the held-connection profile opens a million. Idle timeout stays at the 60 second default

# enzy

An HTTP/1.1 server for HttpArena written in [Rul](https://github.com/rul-lang/rul) 1.3.4 on
[Enzy](https://github.com/creditbird/enzy) 0.2.1.

- **Type:** engine. Enzy is a web framework, but a new one, and it has no TLS and no response
  compression yet, so it cannot run every scored profile of the HTTP/1.1 family.
- **Loop:** Enzy serves from one thread. `entrypoint.sh` starts one process for each CPU the
  container may use, and each opens its own `SO_REUSEPORT` listener on 8080. The loop runs on
  io_uring, and on epoll where io_uring is not available. The processes share nothing.
- **Per request:** `app.rul` compares the path, reads `a` and `b` from the query and, for a `POST`,
  the number in the body, adds them and writes the sum. Between requests the server keeps only the
  `Date` line, for one second, and constant header bytes.
- **Invalid requests:** a missing, repeated or non-integer operand is answered with `400`, another
  path with `404` and another method with `405`.

## Departures from stock Enzy

1. **One patch**, `patches/01-parse-every-request.patch`. Stock Enzy remembers the last short
   request of a request slot and keeps its parsed fields when the next one there repeats it byte
   for byte. The patch takes that shortcut out, so that every request is parsed from its own bytes.
   The shortcut never covered a request with a query string, so `/baseline11` was parsed in full
   before the patch as well.
2. **`SO_REUSEPORT` is on**, `enzy_reactor::config(7, 1)`. It is off by default. Without it only
   one process could listen on the port.

The Dockerfile fetches the compiler as a release, checked by SHA-256, and Enzy at the commit of
its v0.2.1 tag, and applies the patch.

## Profiles it leaves out

One process holds up to 448 connections and works on up to 126 requests at a time, and a request
body can be up to 507,904 bytes.

- `connections-1m`, `uneven-con` and `async` need more connections or open requests than that.
- `json` sends bodies of up to 1 MiB.
- `json-tls`, `8gbit` and `static-tls` need TLS.

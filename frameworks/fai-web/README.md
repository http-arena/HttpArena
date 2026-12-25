# Fai Web

[Web 0.2.1](https://github.com/Krzysztof-Cieslak/fai/tree/packages/web/v0.2.1/packages/web)
is a functional web framework for [Fai 0.2.0](https://github.com/Krzysztof-Cieslak/fai/releases/tag/v0.2.0).
The Docker build compiles [the application](src/Main.fai) ahead of time with
`fai build --locked --release`. The runtime image contains one native executable.
It uses the default worker count, socket settings, and HTTP and TLS configuration.

One `Router` handles HTTP/1.1 on port 8080 and HTTPS on 8081. `Web.serve` and
`Web.serveTls` bind all IPv4 interfaces. TLS uses rustls with the certificate and
key mounted at `/certs/server.crt` and `/certs/server.key`.

| Route | Handler |
| --- | --- |
| `GET` and `POST /baseline11?a=…&b=…` | Read the query parameters with `Web.query`, add the integer POST body when present, and return the sum with `Web.text`. |
| `GET /delay/{ms}` | Read the path parameter with `Web.intParam`, wait with `Clock.sleep`, and return the duration. |
| `POST /json?k=…` | `Web.bindJson` decodes a dynamic document. Reverse and rotate every array, then serialize the result with `Web.json`. |
| `GET /json/{count}?m=…` | Select the first `count` items, compute `price × quantity × m` per item, and return the full document with `Web.json`. The framework's `Web.gzip` middleware negotiates compression per request. |
| `POST /echo` | Return the received bytes through `Web.byteStream`, using the server's normal HTTP framing. |

The server reads `/data/dataset.json` once at startup as decoded values. Every
response is built for its request. The application uses Web's default
[JSON library](https://github.com/Krzysztof-Cieslak/fai/tree/packages/json/v0.1.1/packages/json).
`fai.lock` records the released sources for the Linux builds.

From the HttpArena repository root on Linux with Docker:

```sh
./scripts/validate.sh fai-web
./scripts/benchmark-lite.sh fai-web baseline
```

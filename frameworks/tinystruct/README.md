# tinystruct

[tinystruct](https://github.com/tinystruct/tinystruct) served by its Netty module,
[tinystruct-netty-http-server](https://github.com/tinystruct/tinystruct-netty-http-server), on the native
epoll transport.

The endpoints are `@Action` methods in `httparena.Benchmark`; the framework injects the `Request` and
`Response`. `default.url_rewrite=enabled` in `application.properties` turns on clean URLs, so `/baseline11`
routes the same way as `/?q=baseline11`.

| Endpoint | Profile |
|---|---|
| `GET/POST /baseline11` | baseline, limited-conn, latency-1m, latency-10k |
| `GET /pipeline` | pipelined |

The entry does not take part in the async profile. tinystruct actions are synchronous and the Netty module
runs them on the event loop, so waiting inside an action would stall every connection on that loop.

The server is started the way tinystruct's `bin/dispatcher` starts it:

```
java -cp target/classes:lib/* org.tinystruct.system.Dispatcher start \
     --import org.tinystruct.system.NettyHttpServer --import httparena.Benchmark --server-port 8080
```

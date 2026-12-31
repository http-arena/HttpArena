# paura

[paura](https://github.com/nigrosimone/paura) is an HTTP/1.1 framework written in [Blood](https://github.com/anomalyco/blood). The endpoints are in `src/`: routes and handlers only, all the rest is in the framework.

## How it works

- One worker thread for each CPU the container has. Each one has its own epoll loop, its own `SO_REUSEPORT` listeners and its own descriptor table. The threads are not pinned.
- The ready sockets are served in the order of the CPU their client sends from (`SO_INCOMING_CPU`), and the answers go out in batches of 16 at most. A batch of 3 or more uses one `io_uring` call, if the kernel allows it.
- When the load is low, the workers move their connections to a few of them. When a worker is full, it gives a part to another one. It looks only at the CPU time of the worker.
- TLS is OpenSSL 3.5, with kernel TLS for sending when the `tls` module is loaded.
- JSON is parsed and written, and responses are compressed, by the framework, for every request. Nothing is kept from one request to another.

## Completeness

All four are in the framework, and its README shows them:

- Routing: method and path, with parameters, as in `/json/{count}`.
- Middleware: `use_before` and `use_after`, in order. The first can stop a request with its own answer. Here `paura.compress` is one.
- Request: parameters of the path and of the query, headers, and the whole body, as bytes, JSON or a form.
- Response: status, headers and body in one call with `respond`, JSON written from a struct, and a file as a body.

## Tuned settings

All the settings of the framework stay at the default. What makes it tuned is the build:

- Blood 0.0.28 is a pre-release, and the framework is pinned to a commit of its main branch.
- LTO, code for the CPU of the machine that builds it, and PGO. `train/` runs the requests of the profiles, with data made by `train/data.py`.

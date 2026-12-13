# crocket

[crocket](https://github.com/sean3z/crocket) is a C++26 web framework on h2o.
Routes are annotated functions that crocket discovers with static reflection,
so this entry has no registration code: `reflect_routes<^^arena>()` mounts every
handler in the `arena` namespace.

- `/baseline11` binds `a` and `b` with `Query<Operands>`; the POST adds the
  request body, with chunked framing already removed by the server.
- `/pipeline` returns a plain string.
- `/json/{count}` reads the dataset once at startup into `State<Dataset>` and
  returns the first `count` items as `Json<Items>` with `total` computed from the
  `m` query value.
- `/delay/{ms}` captures `ms` as a typed path parameter and waits with
  `co_await sleep_for(...)`, so the request is suspended rather than holding a
  thread.

The server runs crocket's release defaults through `Config::from_env()`, with
the port set to 8080 and `CROCKET_MAX_CONNECTIONS` and `CROCKET_MAX_IN_FLIGHT`
raised to 65536 so the 4096- and 32000-connection profiles are not capped by
the default limits. crocket is pinned to the 0.5.3 release.
It builds with GCC 16.2 in crocket's toolchain image and runs on a slim Ubuntu
image.

# cobrew

An HTCPCP ([RFC 2324](https://www.rfc-editor.org/rfc/rfc2324)) coffee pot in COBOL for the
HttpArena December Hackathon. One source file, `cobrew.cob`, built with GnuCOBOL 3.2 from
Ubuntu 26.04's packages.

## How it works

- **Processes.** One worker process per CPU in the container's affinity mask
  (`sched_getaffinity`). The first process forks the others, and each pins itself to its
  own CPU with `sched_setaffinity`.
- **Networking.** Each worker opens its own listener on port 8080 with `SO_REUSEPORT`, so the
  kernel spreads connections over the workers, and runs a level-triggered epoll loop over
  non-blocking sockets. `TCP_NODELAY` is set once on the listener; accepted sockets inherit it.
  Every system call is a `CALL` into the C library, compiled by `cobc -fstatic-call` to a plain
  C call. The three that run for every request (`recvfrom`, `sendto`, `epoll_wait`) go through
  `syscall()`.
- **HTTP/1.1.** Each read is scanned for whole requests, left to right, with an LF sentinel
  after the last byte. Header names are matched by length and exact case first, then
  case-insensitively. The body is `Content-Length` bytes. Every whole request in a read is
  answered in order (pipelining works) and the answers go out in one send. A request that is
  not all there yet is kept for the next read; an answer the socket can't take yet is kept and
  sent on `EPOLLOUT`. Connections stay open unless the client sends `Connection: close` or
  speaks HTTP/1.0 without keep-alive.
- **HTCPCP.** The pot comes from the target: `/pot-N`, or one of the RFC's 23 coffee schemes,
  byte for byte. `pot-0` answers 418 before anything else is looked at. Additions are found by
  length, weights are kept as billionths, and an insertion sort puts the heaviest first while
  keeping equal weights in request order. Every answer is built for its own request.

## Notes on GnuCOBOL

The per-request code avoids what compiles to calls into libcob: `MOVE` of a numeric or
alphanumeric literal (the program moves from constant items instead), `ADD`/`SUBTRACT ...
GIVING` (a `MOVE` and an `ADD` instead), `MULTIPLY`, and `CALL ... RETURNING` a binary item
(the calls return into a `POINTER`, whose low half is read through a `REDEFINES`). `cobc -C`
shows the C; what is left in the request path is plain C.

## Departures from the defaults

- **CPU pinning:** each worker pins itself to one CPU of the container's cpuset, so the
  workers never migrate and each keeps its sockets' state in its own cache.

## Limits

- A request that is not all there after one read is kept up to 1 KiB; a longer one gets 431.
  A body over 1 KiB gets 413. No chunked bodies: a `Transfer-Encoding` gets 501.
- IPv4 only, on `0.0.0.0:8080`. File descriptors above 8191 are closed on accept.

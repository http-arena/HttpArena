# pot-cobgl

An HTCPCP pot in COBOL, compiled with cobgl's C target and gcc.
Source: https://github.com/cobolverse/http-arena-cobasm (`pot.cbl`) and https://github.com/cobolverse/cobgl.
The Dockerfile pulls the image built from that source, pinned by digest.

Settings other than the defaults:

- One process per CPU of the affinity mask, each pinned to one of those CPUs with `sched_setaffinity`, so workers stay on one core.
- Each worker has its own `0.0.0.0:8080` listener with `SO_REUSEADDR`, `SO_REUSEPORT`, `TCP_NODELAY` and `TCP_DEFER_ACCEPT` (1 second), backlog 65535, and a level-triggered epoll loop. It accepts up to four connections per listener event, reads and answers each one's the first request at once, then adds the connection to epoll.
- Every response is built for its request from its own bytes; nothing is cached.

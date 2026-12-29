# pot-cobgl

An HTCPCP pot in COBOL, compiled with cobgl's C target and gcc.
Source: https://github.com/cobolverse/http-arena-cobgl (`pot.cbl`) and https://github.com/cobolverse/cobgl.
The Dockerfile pulls the image built from that source, pinned by digest.

Settings other than the defaults:

- One process per CPU of the affinity mask.
- Each worker has its own `0.0.0.0:8080` listener with `SO_REUSEADDR`, `SO_REUSEPORT` and `TCP_NODELAY`, backlog 65535, and a level-triggered epoll loop. It accepts up to four connections per listener event and adds them to epoll.
- Every response is built for its request from its own bytes, the 406 menu included; nothing is cached. A socket epoll reports as errored or hung up is closed without a read.

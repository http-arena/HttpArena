# pot-cobasm

An HTCPCP pot in COBOL, compiled with cobasm (COBOL to x86-64 assembly, then `as` and `ld`).
Source: https://github.com/cobolverse/http-arena-cobasm (`pot.cbl`) and https://github.com/cobolverse/cobasm.
The Dockerfile pulls the image built from that source, pinned by digest.

Settings other than the defaults:

- One process per CPU of the affinity mask.
- Each worker has its own `0.0.0.0:8080` listener with `SO_REUSEADDR`, `SO_REUSEPORT` and `TCP_NODELAY`, backlog 65535, and a level-triggered epoll loop. It accepts one connection per listener event and adds it to epoll.
- Every response is built for its request from its own bytes, the 406 menu included; nothing is cached. A socket epoll reports as errored or hung up is closed without a read.

# GnuCOBOL 3.2 from Debian trixie. The compiler stays in the build stage.
FROM debian:trixie-20261123-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS build
RUN apt-get update \
 && apt-get install -y --no-install-recommends gnucobol3=3.2-3 python3 \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY core/htcpcp.cob core/htcpcp.cob
COPY host/server.cob host/server.cob
COPY scripts/splice.py scripts/splice.py
# -D LINUX selects Linux socket and epoll constants; -D ARM64 selects the
# 16-byte aarch64 struct epoll_event layout and arm64 syscall numbers.
# -fstatic-call turns CALL "socket" into a direct libc call.
# Linux uses SOCK_NONBLOCK and accept4 directly, so no C shim is compiled.
# splice.py copies REPLY-AT into the host. The core it passes to cobc keeps
# REPLY and ANSWER-LINE and drops the second copy of REPLY-AT.
RUN python3 scripts/splice.py host/server.cob core/htcpcp.cob build/server.cob build/core.cob \
 && ARCH_FLAG=""; \
    case "$(uname -m)" in aarch64|arm64) ARCH_FLAG="-D ARM64" ;; esac; \
    cobc -x -free -O2 -fstatic-call -D LINUX $ARCH_FLAG \
    -o server build/server.cob build/core.cob

FROM debian:trixie-20261123-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0
RUN apt-get update \
 && apt-get install -y --no-install-recommends libcob4t64=3.2-3 \
 && rm -rf /var/lib/apt/lists/*
COPY --from=build /src/server /server
EXPOSE 8080
CMD ["/server"]

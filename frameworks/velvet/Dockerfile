# syntax=docker/dockerfile:1.7
#
# velvet — Bare-metal formally proved Velvet (.vlv) Linux io_uring HTTP/1.1 engine.
# NO_SQARRAY + Multishot RECV + IOU_PBUF_RING_MMAP + 1-SQE EOF close + per-slot IORING_OP_TIMEOUT + CON-1M (6 B/conn).
# Compiled directly to a ~31 KB static zero-libc x86_64 ELF64 binary on `scratch`.

FROM debian:12-slim AS build
ARG VELVET_VERSION=0.4.0
ARG VELVET_SHA256=064eeb0e81b63bdb80954ec65b339726da199bd4feda9c788198bff1f6555f4e

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/velvet
RUN set -eu; \
    curl -fsSL -o /tmp/velvet.tar.gz \
        "https://github.com/velvet-lang/velvet-releases/releases/download/v${VELVET_VERSION}/velvet-v${VELVET_VERSION}-linux-x86_64.tar.gz"; \
    echo "${VELVET_SHA256}  /tmp/velvet.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/velvet.tar.gz -C /opt/velvet --strip-components=1; \
    rm -f /tmp/velvet.tar.gz

WORKDIR /src
COPY server.vlv ./

RUN cd /opt/velvet && ./velvetc 1 < /src/server.vlv > /velvet_http && chmod +x /velvet_http

FROM scratch
COPY --from=build /velvet_http /velvet_http
EXPOSE 8080
ENTRYPOINT ["/velvet_http"]

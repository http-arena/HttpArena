# syntax=docker/dockerfile:1.7
#
# velvet — Bare-metal formally proved Velvet (.vlv) Linux io_uring HTTP/1.1 + pure-Velvet .secret TLS 1.3 kTLS engine.
# Plaintext :8080: NO_SQARRAY + Multishot RECV + IOU_PBUF_RING_MMAP + 1-SQE EOF close + per-slot IORING_OP_TIMEOUT + CON-1M (6 B/conn).
# HTTPS :8081: 100% pure-Velvet constant-time .secret RFC 8446 TLS 1.3 (X25519 + RSA-2048-PSS CRT + AES-128-GCM) + Linux kTLS + io_uring + zero-copy POST /echo prepend.
# Compiled directly to an ~89 KB static zero-libc, zero-OpenSSL x86_64 ELF64 binary on `scratch`.

FROM debian:12-slim AS build
ARG VELVET_VERSION=0.5.1
ARG VELVET_SHA256=7c80ab3f197bbaaf0dd82d393f0df452cee85cfdcf243b0ecd8a5173af2c2b3c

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

RUN cd /opt/velvet && ./velvetc 1 /src/server.vlv /velvet_http

FROM scratch
COPY --from=build /velvet_http /velvet_http
EXPOSE 8080 8081
ENTRYPOINT ["/velvet_http"]

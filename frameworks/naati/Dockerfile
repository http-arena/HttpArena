# HttpArena entry for naati (https://github.com/malotho/naati)
# Builds pinned naati v0.1.0 with its compiled-in Goose HttpArena handler module
# using Clang + ThinLTO + -O3 -march=native.
ARG NAATI_REF=v0.1.0

FROM debian:trixie AS build

RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential \
      ca-certificates \
      clang \
      cmake \
      git \
      libcrypt-dev \
      libpcre2-dev \
      libssl-dev \
      lld \
      ninja-build \
      perl \
      zlib1g-dev \
    && rm -rf /var/lib/apt/lists/*

ARG NAATI_REF
WORKDIR /src
RUN git clone --depth 1 --branch "${NAATI_REF}" https://github.com/malotho/naati.git . \
    && tools/build-goose.sh

COPY harena.goose src/http/harena.goose
COPY wire-module.pl /tmp/wire-module.pl
RUN perl /tmp/wire-module.pl \
    && rm -f src/core/build_conf.goose \
    && make release \
      PREFIX=/etc/naati \
      CONF_PATH=/etc/naati/naati.conf \
      ERROR_LOG_PATH=/dev/stderr \
      PID_PATH=/run/naati.pid

FROM debian:trixie-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates \
      libcrypt1 \
      libpcre2-8-0 \
      libssl3t64 \
      zlib1g \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /etc/naati /run

COPY --from=build /src/build/sbin/nginx-release /usr/sbin/naati
COPY naati.conf /etc/naati/naati.conf

EXPOSE 8080 8081 8082 8443/tcp 8443/udp

CMD ["/usr/sbin/naati", "-c", "/etc/naati/naati.conf"]

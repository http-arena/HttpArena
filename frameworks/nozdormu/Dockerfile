ARG RUST_VERSION=1.99-trixie
ARG NOZDORMU_REF=65bfd04096862cfbb822307e24b3495e24d0772c

FROM rust:${RUST_VERSION} AS build
ARG NOZDORMU_REF

RUN apt-get update && apt-get install -y --no-install-recommends \
      brotli ca-certificates cmake curl git gzip nghttp2-client openssl util-linux && \
    rm -rf /var/lib/apt/lists/* && \
    rustup component add llvm-tools

WORKDIR /src
COPY module /module
COPY pgo-train.sh /tmp/pgo-train.sh

RUN git init && \
    git remote add origin https://github.com/NozdormuCDN/nozdormu.git && \
    git fetch --depth 1 origin "${NOZDORMU_REF}" && \
    git checkout --detach FETCH_HEAD && \
    rm -f /src/rust-toolchain.toml && \
    HOST_TRIPLE="$(rustc -vV | sed -n 's/^host: //p')" && \
    LLVM_PROFDATA="$(rustc --print sysroot)/lib/rustlib/${HOST_TRIPLE}/bin/llvm-profdata" && \
    test -x "${LLVM_PROFDATA}" && \
    rustc -V && curl --version | head -n 2 && h2load --version && brotli --version && \
    cargo fetch --locked --manifest-path /src/Cargo.toml && \
    cp /src/Cargo.lock /module/Cargo.lock && \
    cargo metadata --offline --format-version=1 --manifest-path /module/Cargo.toml >/dev/null && \
    CARGO_PROFILE_RELEASE_OPT_LEVEL=2 CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16 \
    CFLAGS="-O3 -march=native" \
    RUSTFLAGS="-C target-cpu=native -C profile-generate=/tmp/pgo-data" \
      cargo build --release --locked --offline --manifest-path /module/Cargo.toml --target "${HOST_TRIPLE}" --bin nozdormu-httparena && \
    sh /tmp/pgo-train.sh "/module/target/${HOST_TRIPLE}/release/nozdormu-httparena" /tmp/pgo-data && \
    "${LLVM_PROFDATA}" merge -o /tmp/pgo.profdata /tmp/pgo-data/nozdormu-pgo-*.profraw && \
    "${LLVM_PROFDATA}" show --topn=20 /tmp/pgo.profdata && \
    CFLAGS="-O3 -march=native" \
    RUSTFLAGS="-C target-cpu=native -C profile-use=/tmp/pgo.profdata" \
      cargo build --release --locked --offline --manifest-path /module/Cargo.toml --target "${HOST_TRIPLE}" --bin nozdormu-httparena && \
    cp "/module/target/${HOST_TRIPLE}/release/nozdormu-httparena" /src/nozdormu-httparena && \
    strip /src/nozdormu-httparena && \
    rm -rf /tmp/pgo-data /tmp/pgo.profdata /tmp/pgo-train.sh

FROM debian:trixie-slim

COPY --from=build /src/nozdormu-httparena /usr/local/bin/nozdormu-httparena
COPY edge.toml /etc/nozdormu/edge.toml
COPY edge.tls.toml /etc/nozdormu/edge.tls.toml
COPY gateway.toml /etc/nozdormu/gateway.toml
COPY gateway.tls.toml /etc/nozdormu/gateway.tls.toml
COPY start.sh /usr/local/bin/start.sh
RUN chmod 0755 /usr/local/bin/start.sh

EXPOSE 8080 8081 8443/tcp 8443/udp 9000

CMD ["/usr/local/bin/start.sh"]

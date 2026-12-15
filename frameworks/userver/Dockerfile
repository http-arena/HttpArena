FROM ghcr.io/userver-framework/ubuntu-24.04-userver-base@sha256:1a5246c53334307395f74be9d0b2cf2f9bd42ccf93b98d5e6253b26e5cd5e37c AS base
FROM base AS builder

WORKDIR /src
# Pin the parent of userver-framework/userver#1437 for comparison with HttpArena #2024.
ARG USERVER_COMMIT=b8f07ed14bf500403d5797acc289ae5da642a694
RUN git init -q third_party/userver && \
    git -C third_party/userver fetch --depth=1 --no-tags https://github.com/userver-framework/userver.git "$USERVER_COMMIT" && \
    git -C third_party/userver checkout --detach FETCH_HEAD && \
    test "$(git -C third_party/userver rev-parse HEAD)" = "$USERVER_COMMIT"

COPY userver_benchmark/ ./
ENV CMAKE_BUILD_PARALLEL_LEVEL=4 MAKEFLAGS=-j4
RUN cmake -S . -B build -G Ninja \
          -DCMAKE_BUILD_TYPE=Release \
          -DCMAKE_DISABLE_FIND_PACKAGE_userver=ON \
          -DUSERVER_FEATURE_POSTGRESQL=ON \
          -DUSERVER_FEATURE_UTEST=OFF \
          -DUSERVER_FEATURE_CHAOTIC_OPENAPI=OFF \
          -DCMAKE_CXX_FLAGS="-march=native" \
          -DCMAKE_C_FLAGS="-march=native" && \
    cmake --build build --target userver_httparena --parallel 4

FROM base AS runner
WORKDIR /app
COPY --from=builder /src/configs/config-vars.httparena.yaml ./configs/config_vars.yaml
COPY --from=builder /src/configs/static_config.yaml ./configs/
COPY --from=builder /src/build/userver_httparena ./

EXPOSE 8080 8443 8081
CMD ["./userver_httparena", "-c", "./configs/static_config.yaml"]

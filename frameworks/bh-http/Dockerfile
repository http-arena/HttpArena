# HttpArena Standard entry: published bh-http source and pinned vcpkg overlays.
# The framework is not patched for this entry.

FROM ubuntu:24.04 AS build
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        autoconf automake build-essential ca-certificates cmake curl git \
        libtool nasm ninja-build openssl perl python3 yasm \
        pkg-config tar unzip zip \
    && rm -rf /var/lib/apt/lists/*

# vcpkg itself is pinned to a release tag.
ARG VCPKG_REF=2026.10.16
RUN git init /opt/vcpkg \
    && cd /opt/vcpkg \
    && git remote add origin https://github.com/microsoft/vcpkg.git \
    && git fetch --depth 1 origin refs/tags/${VCPKG_REF} \
    && git checkout --detach FETCH_HEAD \
    && ./bootstrap-vcpkg.sh -disableMetrics
ENV VCPKG_ROOT=/opt/vcpkg \
    VCPKG_DISABLE_METRICS=1

# Pin the released framework source separately from its dependency overlay.
ARG BH_HTTP_OVERLAY_REF=1ed3fac84350f4ea91ecc32cdaebc4df7539858f
ARG BH_HTTP_REF=295279b3a7ab12d4fbb624033ba39df78d0a40fd
RUN git init /src/bh-http \
    && cd /src/bh-http \
    && git remote add origin https://github.com/myinter/bh-http.git \
    && git fetch --depth 1 origin ${BH_HTTP_OVERLAY_REF} \
    && git checkout --detach FETCH_HEAD \
    && cp -a ports /opt/bh-http-ports \
    && git fetch --depth 1 origin ${BH_HTTP_REF} \
    && git checkout --detach FETCH_HEAD

WORKDIR /app

# Install the released dependencies through the pinned overlay.
RUN VCPKG_OVERLAY_PORTS=/opt/bh-http-ports \
    ${VCPKG_ROOT}/vcpkg install --triplet x64-linux \
        --x-install-root=/app/vcpkg_deps \
        openssl isal yyjson zlib bhcpphptoolkit liburing 'mimalloc[override]'

ENV PKG_CONFIG_PATH=/app/vcpkg_deps/x64-linux/lib/pkgconfig

COPY vcpkg.json CMakeLists.txt main.cpp ./

# Single production Release build; no PGO instrumentation or training.
RUN cmake -S /src/bh-http -B /app/fw-build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE=${VCPKG_ROOT}/scripts/buildsystems/vcpkg.cmake \
        -DVCPKG_INSTALLED_DIR=/app/vcpkg_deps \
        -DVCPKG_TARGET_TRIPLET=x64-linux \
        -DVCPKG_MANIFEST_INSTALL=OFF \
        -DVCPKG_MANIFEST_MODE=OFF \
        -DBH_HTTP_ENABLE_JSON=ON \
        -DBH_HTTP_ENABLE_WEB_EXT=ON \
        -DBH_WEB_EXT_GZIP_BACKEND=isal \
        -DBH_HTTP_ENABLE_X86_64_V3=OFF \
        -DBH_HTTP_ENABLE_LTO=ON \
        -DBH_HTTP_ENABLE_PGO=OFF \
        -DBH_HTTP_PGO_GENERATE=OFF \
        -DBH_NET_ENABLE_PICOTLS=OFF \
        -DBH_TRANTOR_ENABLE_IO_URING=ON \
        -DCMAKE_INSTALL_PREFIX=/app/fw-install \
    && cmake --build /app/fw-build \
    && cmake --install /app/fw-build \
    && cmake -S . -B /app/build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE=${VCPKG_ROOT}/scripts/buildsystems/vcpkg.cmake \
        -DVCPKG_INSTALLED_DIR=/app/vcpkg_deps \
        -DVCPKG_TARGET_TRIPLET=x64-linux \
        -DVCPKG_MANIFEST_INSTALL=OFF \
        -DVCPKG_MANIFEST_MODE=OFF \
        -Dbh-http_DIR=/app/fw-install/share/bh-http \
        -DCMAKE_EXE_LINKER_FLAGS=-L/app/vcpkg_deps/x64-linux/lib \
    && cmake --build /app/build

# Fail the build if the allocation overrides were not linked into the executable.
# The pinned GNU/Linux mimalloc Release build aliases these symbols directly.
RUN nm --defined-only build/server > /tmp/server-symbols \
    && for pair in malloc:mi_malloc free:mi_free calloc:mi_calloc realloc:mi_realloc _Znwm:mi_new _ZdlPv:mi_free; do \
        name=${pair%:*}; impl=${pair#*:}; \
        addr=$(awk -v name="$name" '$3 == name {print $1}' /tmp/server-symbols); \
        target=$(awk -v name="$impl" '$3 == name {print $1}' /tmp/server-symbols); \
        test -n "$addr" && test "$addr" = "$target" || exit 1; \
    done \
    && echo 'mimalloc malloc/free and C++ new/delete overrides verified'

# Collect the binary and any shared libraries vcpkg built for it.
RUN mkdir -p /out/lib \
    && cp build/server /out/server \
    && ldd build/server | awk '/=>/ && /vcpkg_deps/ {print $3}' \
        | xargs -r -I{} cp -L {} /out/lib/

# The base image already ships libstdc++ and libgcc_s, so the runtime stage
# needs no apt and no network.
FROM ubuntu:24.04

COPY --from=build /out/server /server
COPY --from=build /out/lib/ /usr/local/lib/
RUN ldconfig

ENV BH_HTTP_IO_BACKEND=epoll
EXPOSE 8080 8081
CMD ["/server"]

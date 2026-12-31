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
ARG BH_HTTP_OVERLAY_REF=1cb2a0666b3566fb91e877f9b2ac53fccc5fca8e
ARG BH_HTTP_REF=ebf073cf9eb2d771097ae3b641cac5eaf9b7c332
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
        openssl isal yyjson zlib bhcpphptoolkit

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
    && cmake --build /app/build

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

EXPOSE 8080 8081
CMD ["/server"]

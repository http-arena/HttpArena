# HttpArena entry for bh-http, built through a vcpkg manifest.
#
# bh-http is pulled from the pinned repository commit below; its own overlay
# ports (ports/ in the bh-http repo) pin BHCppHPToolKit and all dependencies to
# exact commits, so this entry never copies or patches framework source.
#
# To move bh-http to a newer release, point BH_HTTP_REF at the repo commit
# whose ports/portfile.cmake pins that release (bh-http tags the release
# commit first and bumps the overlay port in the commit right after it).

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

# Pinned bh-http checkout: framework source plus vcpkg overlay ports.
# 1cb2a06 "Update vcpkg overlay for bh-http 0.1.52" pins bh-http
# ebf073cf9eb2d771097ae3b641cac5eaf9b7c332 (tag v0.1.52) in ports/bh-http
# and BHCppHPToolKit 169c3de492e65927ad05934b814adaeca00409df (0.2.45).
ARG BH_HTTP_REF=1cb2a0666b3566fb91e877f9b2ac53fccc5fca8e
RUN git init /src/bh-http \
    && cd /src/bh-http \
    && git remote add origin https://github.com/myinter/bh-http.git \
    && git fetch --depth 1 origin ${BH_HTTP_REF} \
    && git checkout --detach FETCH_HEAD

WORKDIR /app

# Install the runtime libraries and headers first. bh-http itself is built
# below in two PGO passes (instrumented training build, then LTO + profile-use
# release build) from the same pinned source tree.
RUN VCPKG_OVERLAY_PORTS=/src/bh-http/ports \
    ${VCPKG_ROOT}/vcpkg install --triplet x64-linux \
        --x-install-root=/app/vcpkg_deps \
        openssl isal yyjson zlib bhcpphptoolkit

COPY vcpkg.json CMakeLists.txt main.cpp pgo_train.py ./

# Stage 1: instrumented bh-http + application for PGO profile collection.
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
        -DBH_HTTP_ENABLE_X86_64_V3=ON \
        -DBH_HTTP_PGO_GENERATE=ON \
        -DBH_HTTP_PGO_PROFILE_DIR=/pgo \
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
        -DBH_ENTRY_PGO_GENERATE=ON \
        -DBH_ENTRY_PGO_PROFILE_DIR=/pgo \
    && cmake --build /app/build

# Collect profiles using representative HTTP, TLS, JSON/gzip, echo and WS traffic.
RUN python3 pgo_train.py /app/build/server \
    && find /pgo -name '*.gcda' | wc -l

# Stage 2: final LTO + profile-use release build.
RUN cmake -S /src/bh-http -B /app/fw-build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE=${VCPKG_ROOT}/scripts/buildsystems/vcpkg.cmake \
        -DVCPKG_INSTALLED_DIR=/app/vcpkg_deps \
        -DVCPKG_TARGET_TRIPLET=x64-linux \
        -DVCPKG_MANIFEST_INSTALL=OFF \
        -DVCPKG_MANIFEST_MODE=OFF \
        -DCMAKE_CXX_FLAGS="-Wno-missing-profile -Wno-error=missing-profile" \
        -DBH_HTTP_ENABLE_JSON=ON \
        -DBH_HTTP_ENABLE_WEB_EXT=ON \
        -DBH_WEB_EXT_GZIP_BACKEND=isal \
        -DBH_HTTP_ENABLE_X86_64_V3=ON \
        -DBH_HTTP_ENABLE_LTO=ON \
        -DBH_HTTP_ENABLE_PGO=ON \
        -DBH_HTTP_PGO_GENERATE=OFF \
        -DBH_HTTP_PGO_PROFILE=/pgo \
        -DCMAKE_INSTALL_PREFIX=/app/fw-install \
    && cmake --build /app/fw-build --clean-first \
    && cmake --install /app/fw-build \
    && cmake -S . -B /app/build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE=${VCPKG_ROOT}/scripts/buildsystems/vcpkg.cmake \
        -DVCPKG_INSTALLED_DIR=/app/vcpkg_deps \
        -DVCPKG_TARGET_TRIPLET=x64-linux \
        -DVCPKG_MANIFEST_INSTALL=OFF \
        -DVCPKG_MANIFEST_MODE=OFF \
        -Dbh-http_DIR=/app/fw-install/share/bh-http \
        -DBH_ENTRY_PGO_GENERATE=OFF \
        -DBH_ENTRY_PGO_PROFILE_DIR=/pgo \
    && cmake --build /app/build --clean-first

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

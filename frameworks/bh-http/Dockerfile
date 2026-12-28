# HttpArena entry for bh-http, built through a vcpkg manifest.
#
# bh-http is pulled in by vcpkg. Its own overlay ports (ports/ in the bh-http
# repo) pin bh-http and BHCppHPToolKit to exact git commits, so this entry
# never copies or patches framework source.
#
# To move bh-http to a newer release, point BH_HTTP_REF at the repo commit
# whose ports/portfile.cmake pins that release (bh-http tags the release
# commit first and bumps the overlay port in the commit right after it).

FROM ubuntu:24.04 AS build
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        autoconf automake build-essential ca-certificates cmake curl git \
        libtool nasm ninja-build perl yasm \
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

# Pinned bh-http checkout: supplies the vcpkg overlay ports.
# b33e45a "Update vcpkg overlay for bh-http 0.1.45" pins bh-http
# 8c5c1561fc6a5487d462147fae2c270685529a73 (tag v0.1.45) in ports/bh-http
# and BHCppHPToolKit 476592cecc230cc3f5d435e0ca65684e9cb50f36 (0.2.38).
ARG BH_HTTP_REF=b33e45aa0a6b9485e5517bd705d3b0f86c57e0de
RUN git init /src/bh-http \
    && cd /src/bh-http \
    && git remote add origin https://github.com/myinter/bh-http.git \
    && git fetch --depth 1 origin ${BH_HTTP_REF} \
    && git checkout --detach FETCH_HEAD

WORKDIR /app
COPY vcpkg.json ./
RUN VCPKG_OVERLAY_PORTS=/src/bh-http/ports \
    ${VCPKG_ROOT}/vcpkg install --triplet x64-linux --x-install-root=/app/vcpkg_installed

COPY CMakeLists.txt main.cpp ./

RUN cmake -S . -B build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE=${VCPKG_ROOT}/scripts/buildsystems/vcpkg.cmake \
        -DVCPKG_INSTALLED_DIR=/app/vcpkg_installed \
        -DVCPKG_TARGET_TRIPLET=x64-linux \
        -DVCPKG_MANIFEST_INSTALL=OFF \
    && cmake --build build

# Collect the binary and any shared libraries vcpkg built for it.
RUN mkdir -p /out/lib \
    && cp build/server /out/server \
    && ldd build/server | awk '/=>/ && /vcpkg_installed/ {print $3}' \
        | xargs -r -I{} cp -L {} /out/lib/

# The base image already ships libstdc++ and libgcc_s, so the runtime stage
# needs no apt and no network.
FROM ubuntu:24.04

COPY --from=build /out/server /server
COPY --from=build /out/lib/ /usr/local/lib/
RUN ldconfig

EXPOSE 8080 8081
CMD ["/server"]

FROM ubuntu:24.04 AS build

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential gcc-14 g++-14 ca-certificates cmake curl git ninja-build pkg-config \
        zip unzip tar bison flex autoconf automake libtool perl file \
    && rm -rf /var/lib/apt/lists/*
ENV CC=gcc-14 CXX=g++-14

# Pin the dependency manager and every C++ dependency through one vcpkg commit.
ARG VCPKG_COMMIT=84bab45d415d22042bd0b9081aea57f362da3f35
RUN mkdir -p /opt/vcpkg \
    && curl -fsSL --retry 5 --retry-all-errors \
        "https://github.com/microsoft/vcpkg/archive/${VCPKG_COMMIT}.tar.gz" \
        | tar -xz --strip-components=1 -C /opt/vcpkg \
    && /opt/vcpkg/bootstrap-vcpkg.sh -disableMetrics
ENV VCPKG_ROOT=/opt/vcpkg
ARG CMAKE_VERSION=3.31.10
RUN curl -fsSL --retry 20 --retry-all-errors --retry-delay 3 \
        -o /tmp/cmake.tar.gz \
        "https://github.com/Kitware/CMake/releases/download/v${CMAKE_VERSION}/cmake-${CMAKE_VERSION}-linux-x86_64.tar.gz" \
    && mkdir -p /opt/cmake \
    && tar -xzf /tmp/cmake.tar.gz --strip-components=1 -C /opt/cmake \
    && rm /tmp/cmake.tar.gz
ENV PATH=/opt/cmake/bin:${PATH}
ENV VCPKG_FORCE_SYSTEM_BINARIES=1

# Link every dependency statically so the runtime image only needs the server binary.
RUN mkdir -p /opt/triplets \
    && printf '%s\n' \
        'set(VCPKG_TARGET_ARCHITECTURE x64)' \
        'set(VCPKG_CRT_LINKAGE dynamic)' \
        'set(VCPKG_LIBRARY_LINKAGE static)' \
        'set(VCPKG_CMAKE_SYSTEM_NAME Linux)' \
        'set(VCPKG_BUILD_TYPE release)' \
        > /opt/triplets/x64-linux-static.cmake
ENV VCPKG_OVERLAY_TRIPLETS=/opt/triplets

# The pinned vcpkg commit predates the ngtcp2/nghttp3 releases required by the
# HTTP/3 frontend, so overlay just those ports (plus their sfparse dependency)
# from a newer vcpkg tree without moving the rest of the dependency set.
COPY ports /opt/overlay-ports
RUN ok=0; \
    for i in 1 2 3 4 5 6 7 8; do \
        if /opt/vcpkg/vcpkg install --triplet x64-linux-static \
            --overlay-triplets=/opt/triplets \
            --overlay-ports=/opt/overlay-ports \
            boost-asio boost-json boost-url boost-uuid boost-iostreams \
            spdlog fmt openssl brotli nghttp2 nghttp3 'ngtcp2[openssl]'; then ok=1; break; fi; \
        echo "vcpkg install attempt $i failed, retrying"; sleep 5; \
    done; \
    [ "$ok" = 1 ]

# The framework is fetched from a full commit, never from a moving branch.
ARG HTTPLIB_COMMIT=d324f32c688bfb525cdf9ffdc6c890fdb36b0f6e
RUN mkdir -p /src/httplib \
    && curl -fsSL --retry 5 --retry-all-errors \
        "https://github.com/yansong1221/httplib/archive/${HTTPLIB_COMMIT}.tar.gz" \
        | tar -xz --strip-components=1 -C /src/httplib

WORKDIR /app
COPY CMakeLists.txt main.cxx ./

RUN cmake -S . -B build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_COMPILER=gcc-14 \
        -DCMAKE_CXX_COMPILER=g++-14 \
        -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=ON \
        -DCMAKE_C_FLAGS="-march=native -mtune=native" \
        -DCMAKE_CXX_FLAGS="-march=native -mtune=native" \
        -DCMAKE_TOOLCHAIN_FILE=/opt/vcpkg/scripts/buildsystems/vcpkg.cmake \
        -DVCPKG_TARGET_TRIPLET=x64-linux-static \
        -DVCPKG_OVERLAY_TRIPLETS=/opt/triplets \
        -DHTTPLIB_SOURCE_DIR=/src/httplib \
    && cmake --build build -j"$(nproc)"

FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends libstdc++6 ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY --from=build /app/build/server /server

EXPOSE 8080/tcp 8081/tcp 8082/tcp 8443/tcp 8443/udp
ENTRYPOINT ["/server"]

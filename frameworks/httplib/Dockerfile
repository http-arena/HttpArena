FROM ubuntu:24.04 AS build

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential gcc-14 g++-14 ca-certificates cmake curl git ninja-build pkg-config \
        liburing-dev zip unzip tar bison flex autoconf automake libtool perl file \
    && rm -rf /var/lib/apt/lists/*
ENV CC=gcc-14 CXX=g++-14

# Pin the dependency manager and every C++ dependency through one vcpkg commit.
ARG VCPKG_COMMIT=38e04f954b3e219e389691b5e02791fd94a6efdd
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

RUN ok=0; \
    for i in 1 2 3 4 5 6 7 8; do \
        if /opt/vcpkg/vcpkg install --triplet x64-linux-static \
            --overlay-triplets=/opt/triplets \
            boost-asio boost-json boost-url boost-uuid boost-iostreams \
            spdlog fmt openssl brotli llhttp nghttp2 "ngtcp2[openssl]" nghttp3; then ok=1; break; fi; \
        echo "vcpkg install attempt $i failed, retrying"; sleep 5; \
    done; \
    [ "$ok" = 1 ]

# The framework is fetched from a full commit, never from a moving branch.
ARG HTTPLIB_COMMIT=4807e592e65de50e22b89901a98774d9b44d4a61
RUN mkdir -p /src/httplib \
    && curl -fsSL --retry 5 --retry-all-errors \
        "https://github.com/yansong1221/httplib/archive/${HTTPLIB_COMMIT}.tar.gz" \
        | tar -xz --strip-components=1 -C /src/httplib

# Asio hardcodes ring_size=16384 per io_context (SQ 16384x64B + CQ 2x = ~1.5MB).
# With one io_context per core per server this dominates idle memory; 2048 entries
# still covers ~4K connections per core with large headroom.
RUN sed -i "s/enum { ring_size = 16384 };/enum { ring_size = 2048 };/" \
    /opt/vcpkg/installed/x64-linux/include/boost/asio/detail/io_uring_service.hpp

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
        -DHTTPLIB_ENABLED_IO_URING=ON \
        -DHTTPLIB_ENABLED_IO_URING_SOCKETS=ON \
    && cmake --build build -j"$(nproc)"

FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends libstdc++6 liburing2 ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY --from=build /app/build/server /server

EXPOSE 8080 8081 8082 8443 8443/udp
ENTRYPOINT ["/server"]

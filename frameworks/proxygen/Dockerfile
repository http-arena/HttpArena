# Shared image for both HttpArena Proxygen entries.
#
#   TARGET=classic -> proxygen::HTTPServer + mvfst HQServer   (`proxygen`)
#   TARGET=coro    -> proxygen::coro::HTTPServer              (`proxygen-coro`)
#
# `frameworks/proxygen-coro/build.sh` builds this same context with
# `--build-arg TARGET=coro`, so every fix to src/ lands in both entries at once.
#
# Proxygen and its dependency tree (folly, fizz, wangle, mvfst) are built here
# from a pinned commit rather than taken from ghcr.io/facebook/proxygen/base:
# that image is built RelWithDebInfo (-O2) with GCC and no LTO, while
# production Proxygen ships clang ThinLTO with -march. getdeps pins every
# dependency's revision under build/deps/github_hashes, so the commit alone
# makes a round reproducible; bump it deliberately.
#
# Measured on h2c baseline, ThinLTO + -march over a plain clang opt build is
# worth +14% classic / +10% coro. x86-64-v3 (AVX2) matches the bench host.
ARG PROXYGEN_COMMIT=0c25f86295b8082301be711691dd1da492cde956
ARG MIMALLOC_TAG=v2.1.7
ARG UBUNTU=ubuntu:24.04@sha256:019e8eb29a85e74d64925745884f2ec79aa27e3feab36353d24656f4d6b89467

FROM ${UBUNTU} AS deps
ARG PROXYGEN_COMMIT
ENV DEBIAN_FRONTEND=noninteractive \
    PIP_BREAK_SYSTEM_PACKAGES=1
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential cmake git make libssl-dev m4 clang lld llvm \
      python3 python3-pip pkg-config sudo ca-certificates \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /proxygen
RUN git init -q . \
    && git fetch -q --depth 1 https://github.com/facebook/proxygen.git "${PROXYGEN_COMMIT}" \
    && git checkout -q FETCH_HEAD
RUN apt-get update \
    && ./build/fbcode_builder/getdeps.py install-system-deps --recursive proxygen \
    && rm -rf /var/lib/apt/lists/*
ENV CC=clang CXX=clang++
RUN ./build/fbcode_builder/getdeps.py build --allow-system-packages \
      --build-type Release --no-tests \
      --extra-cmake-defines '{"CMAKE_C_COMPILER":"clang","CMAKE_CXX_COMPILER":"clang++","CMAKE_AR":"/usr/bin/llvm-ar","CMAKE_RANLIB":"/usr/bin/llvm-ranlib","CMAKE_C_FLAGS":"-march=x86-64-v3 -flto=thin","CMAKE_CXX_FLAGS":"-march=x86-64-v3 -flto=thin","CMAKE_EXE_LINKER_FLAGS":"-fuse-ld=lld -flto=thin","CMAKE_SHARED_LINKER_FLAGS":"-fuse-ld=lld -flto=thin"}' \
      proxygen \
    && SCRATCH="$(./build/fbcode_builder/getdeps.py show-scratch-dir)" \
    && mkdir -p /opt/proxygen \
    && for d in "$SCRATCH"/installed/*/; do cp -a "$d". /opt/proxygen/; done
ENV CMAKE_PREFIX_PATH=/opt/proxygen \
    LD_LIBRARY_PATH=/opt/proxygen/lib

# glibc malloc is the bottleneck on the allocation-heavy profiles: proxygen
# allocates per request and per event, and the coroutine server allocates a
# frame per event. Measured on this workload, mimalloc is worth +35% on `json`
# and +39%/+88% (classic/coro) on `json-comp`, against roughly -5% on
# `static`, where the large per-file IOBuf hits mimalloc's large-object path.
FROM deps AS mimalloc
ARG MIMALLOC_TAG
RUN git clone --depth 1 -b "${MIMALLOC_TAG}" https://github.com/microsoft/mimalloc.git /src/mimalloc \
    && cmake -S /src/mimalloc -B /src/build -DCMAKE_BUILD_TYPE=Release -DMI_BUILD_TESTS=OFF \
    && cmake --build /src/build --parallel "$(nproc)" \
    && cp "$(readlink -f /src/build/libmimalloc.so)" /src/libmimalloc.so

FROM deps AS build
ARG TARGET=classic

WORKDIR /arena
COPY CMakeLists.txt ./
COPY src ./src
RUN cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DSERVER_TARGET="${TARGET}" \
      -DCMAKE_CXX_COMPILER=clang++ \
      -DCMAKE_CXX_FLAGS="-march=x86-64-v3 -flto=thin" \
      -DCMAKE_EXE_LINKER_FLAGS="-fuse-ld=lld -flto=thin" \
    && cmake --build build --parallel "$(nproc)" \
    && strip build/arena-server

# Follow Proxygen's quic-interop image pattern: preserve the resolved shared
# library paths, then copy only those libraries and the server binary to
# a same-distro runtime image.
RUN set -eux; \
    ldd build/arena-server \
      | awk '/=> \// { print $3 } /^\// { print $1 }' | sort -u > /tmp/runtime-libs.txt; \
    tar -chf /tmp/runtime-libs.tar --files-from=/tmp/runtime-libs.txt

FROM ${UBUNTU}

ENV LD_LIBRARY_PATH=/opt/proxygen/lib \
    LD_PRELOAD=/usr/local/lib/libmimalloc.so \
    MIMALLOC_PURGE_DELAY=1

COPY --from=build /tmp/runtime-libs.tar /tmp/runtime-libs.tar
RUN tar -xf /tmp/runtime-libs.tar -C / \
    && rm /tmp/runtime-libs.tar

COPY --from=mimalloc /src/libmimalloc.so /usr/local/lib/libmimalloc.so
COPY --from=build /arena/build/arena-server /usr/local/bin/arena-server
COPY entrypoint.sh /usr/local/bin/arena-entrypoint
RUN chmod +x /usr/local/bin/arena-entrypoint \
    && groupadd --system --gid 10001 httparena \
    && useradd --system --uid 10001 --gid httparena --no-create-home \
        --home-dir /nonexistent --shell /usr/sbin/nologin httparena

EXPOSE 8080/tcp 8081/tcp 8082/tcp 8443/tcp 8443/udp

USER httparena
ENTRYPOINT ["/usr/local/bin/arena-entrypoint"]

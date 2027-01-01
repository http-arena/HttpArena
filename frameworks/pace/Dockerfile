FROM debian:13-slim AS provider
ARG JOBS=4
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates cmake curl g++ make perl \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src
RUN curl -fsSL --retry 3 https://github.com/aws/aws-lc/archive/refs/tags/v5.12.0.tar.gz -o aws-lc.tar.gz \
    && echo "52c7f98ffd296d267cc015ad4653d1ffae399db65b14421da4f5f7efc44becd2  aws-lc.tar.gz" | sha256sum -c - \
    && tar -xf aws-lc.tar.gz --strip-components=1 \
    && cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
        -DBUILD_TOOL=OFF -DBUILD_TESTING=OFF -DBUILD_LIBSSL=OFF -DDISABLE_GO=ON \
        -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_INSTALL_INCLUDEDIR=include -DCMAKE_INSTALL_PREFIX=/opt/aws \
    && cmake --build build --parallel "$JOBS" \
    && cmake --install build \
    && test -s /opt/aws/lib/libcrypto.a \
    && grep -q OPENSSL_IS_AWSLC /opt/aws/include/openssl/base.h \
    && rm -rf /src/*

FROM debian:13-slim AS tools
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates clang-19 curl g++ libclang-rt-19-dev libisal-dev libmimalloc-dev \
        libprotobuf-dev liburing-dev lld-19 llvm-19 openssl protobuf-compiler \
        python3-aioquic python3-h2 python3-websockets xmake \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
RUN curl -fsSL --retry 3 https://github.com/ibireme/yyjson/archive/refs/tags/0.12.0.tar.gz -o yyjson.tar.gz \
    && echo "b16246f617b2a136c78d73e5e2647c6f1de1313e46678062985bdcf1f40bb75d  yyjson.tar.gz" | sha256sum -c - \
    && tar -xf yyjson.tar.gz --strip-components=2 yyjson-0.12.0/src/yyjson.c yyjson-0.12.0/src/yyjson.h

COPY --from=provider /opt/aws/ /opt/aws/
RUN curl -fsSL --retry 3 https://github.com/TabNahida/PACE/archive/5e2255342dcc5d121af2c1af5cb8332acb2932c8.tar.gz -o pace.tar.gz \
    && echo "0ecf72bfca97a53ba98a4a8e3eb6861ac792db803cc8bddb067403ea1b86f4bd  pace.tar.gz" | sha256sum -c - \
    && mkdir pace && tar -xf pace.tar.gz --strip-components=1 -C pace

FROM tools AS build
ENV XMAKE_ROOT=y XMAKE_STATS=false PATH="/usr/lib/llvm-19/bin:${PATH}"
ARG JOBS=4
ARG PGO=1
COPY xmake.lua *.cpp *.hpp benchmark.proto build-in-image.sh train.py ./
RUN --network=none sh build-in-image.sh

FROM debian:13-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
        libisal2 libmimalloc3 libprotobuf-lite32t64 libstdc++6 liburing2 \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /server /server
ENV PACE_IO_BACKEND=io_uring
ENTRYPOINT ["/server"]

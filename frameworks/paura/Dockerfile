FROM debian:trixie-20261123-slim AS build
ARG LLVM=22
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates clang-$LLVM curl gcc git libc6-dev libclang-rt-$LLVM-dev libssl-dev lld-$LLVM llvm-$LLVM openssl python3 wrk \
    && rm -rf /var/lib/apt/lists/*

ARG BLOOD=0.0.28
ARG BLOOD_SHA256=6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b
RUN curl -fsSL -o /tmp/blood.tar.gz "https://github.com/anomalyco/blood/releases/download/v$BLOOD/blood-$BLOOD-linux-x86_64.tar.gz" \
    && echo "$BLOOD_SHA256  /tmp/blood.tar.gz" | sha256sum -c - \
    && mkdir /opt/blood && tar -xzf /tmp/blood.tar.gz -C /opt/blood && rm /tmp/blood.tar.gz
ENV PATH=/opt/blood:/usr/lib/llvm-$LLVM/bin:$PATH BLOOD_CPU=native

WORKDIR /src
# package.blood names the commit of the framework, and package.lock its contents.
COPY package.blood package.lock ./
RUN blood pkg fetch
COPY src src
COPY train train
RUN sh train/build.sh /server

FROM debian:trixie-20261123-slim
RUN apt-get update && apt-get install -y --no-install-recommends libssl3t64 && rm -rf /var/lib/apt/lists/*
COPY --from=build /server /server
EXPOSE 8080 8081
ENTRYPOINT ["/server"]

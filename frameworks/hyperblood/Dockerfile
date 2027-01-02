# hyperblood: direct-to-kernel Linux io_uring HTTP/1.1 engine in Blood v0.0.28.
# See README.md for declared departures and optional future profiles (TLS :8081, POST /json?k=).
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 AS build

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates clang-18 curl lld-18 \
    && rm -rf /var/lib/apt/lists/* \
    && ln -sf /usr/bin/clang-18 /usr/bin/clang \
    && ln -sf /usr/bin/ld.lld-18 /usr/bin/ld.lld

# Pinned Blood v0.0.28 compiler and std-store (SHA-256 verified against upstream release SHA256SUMS.txt).
ARG BLOOD_VERSION=0.0.28
ARG BLOOD_SHA256=6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b
RUN curl -fsSL -o /tmp/blood.tar.gz \
        "https://github.com/anomalyco/blood/releases/download/v${BLOOD_VERSION}/blood-${BLOOD_VERSION}-linux-x86_64.tar.gz" \
    && echo "${BLOOD_SHA256}  /tmp/blood.tar.gz" | sha256sum -c - \
    && mkdir -p /opt/blood && tar -xzf /tmp/blood.tar.gz -C /opt/blood \
    && rm /tmp/blood.tar.gz

WORKDIR /src
COPY package.blood ./
COPY native ./native
COPY src ./src
RUN PATH="$(dirname "$(find /opt/blood -type f -name blood | head -1)"):$PATH" \
    && blood check . \
    && blood build src/main.blood -o /server --lto full --opt 3

FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09
COPY --from=build /server /server
EXPOSE 8080
ENTRYPOINT ["/server", "--port", "8080"]

FROM ubuntu:26.04 AS build
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates clang curl git lld \
        libdeflate-dev libnghttp3-dev libngtcp2-crypto-ossl-dev libngtcp2-dev libssl-dev liburing-dev \
    && rm -rf /var/lib/apt/lists/*
ARG BLOOD=0.0.26
RUN case "$(uname -m)" in \
        x86_64) arch=x86_64; sum=48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6 ;; \
        aarch64) arch=arm64; sum=5dfb7513c951b806aa32caf6c2bfedefd07e509571634624f5f27062ad219870 ;; \
        *) echo "no Blood release for $(uname -m)" >&2; exit 1 ;; \
    esac \
    && curl -fsSL -o /tmp/blood.tar.gz "https://github.com/anomalyco/blood/releases/download/v$BLOOD/blood-$BLOOD-linux-$arch.tar.gz" \
    && echo "$sum  /tmp/blood.tar.gz" | sha256sum -c - \
    && mkdir -p /opt/blood && tar xzf /tmp/blood.tar.gz -C /opt/blood
ENV PATH=/opt/blood:$PATH
WORKDIR /src
# Akhal comes from its repository at the commit package.blood names and package.lock pins.
COPY image/package.blood image/package.lock ./
COPY src src
RUN blood build arena.main --opt 3 --lto full -o /arena

FROM ubuntu:26.04
RUN apt-get update \
    && apt-get install -y --no-install-recommends libdeflate0 libmimalloc3 libnghttp3-9 libngtcp2-16 \
        libngtcp2-crypto-ossl0 libssl3t64 liburing2 \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /arena /arena
ENV LD_PRELOAD=libmimalloc.so.3
EXPOSE 8080 8081 8082 8443 8443/udp 9000
ENTRYPOINT ["/arena"]

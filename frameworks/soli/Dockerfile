FROM debian:trixie-slim AS soli
ARG SOLI_VERSION=3.12.1
ARG SOLI_SHA256=13a81310a4d1889327159c0c365343af90b110f30cf58cbadedd616be9b2a9fa
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl && rm -rf /var/lib/apt/lists/*
RUN curl -fsSLo /tmp/soli.tar.gz "https://github.com/solisoft/soli_lang/releases/download/v${SOLI_VERSION}/soli-linux-amd64.tar.gz" \
    && echo "${SOLI_SHA256}  /tmp/soli.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/soli.tar.gz -C /usr/local/bin soli

FROM debian:trixie-slim
COPY --from=soli /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=soli /usr/local/bin/soli /usr/local/bin/soli
WORKDIR /app
COPY soli.toml start.sh ./
COPY config config
COPY app app
ENV APP_ENV=production \
    SOLI_APP_HOSTS=localhost \
    SOLI_COMPRESS=gzip \
    SOLI_COMPRESS_CACHE_MB=0 \
    SOLI_WS_WORKERS=0 \
    SOLI_WORKER_CONCURRENCY=256 \
    SOLI_MAX_CONNECTIONS=0 \
    SOLI_BODY_BUDGET_PER_IP_BYTES=0 \
    SOLI_WS_MAX_CONNECTIONS=0 \
    SOLI_WS_MAX_CONNECTIONS_PER_IP=0 \
    SOLI_WS_MAX_MESSAGES_PER_SEC=0
EXPOSE 8080 8081 8082 8443
CMD ["/app/start.sh"]

FROM debian:trixie-slim AS jdk
ENV JAVA_HOME=/usr/local/openjdk-28
ENV PATH=$JAVA_HOME/bin:$PATH
RUN apt-get update && apt-get install -y --no-install-recommends wget ca-certificates && \
    wget -q -O /tmp/openjdk.tgz https://download.java.net/java/early_access/jdk28/26/GPL/openjdk-28-ea+26_linux-x64_bin.tar.gz && \
    echo "6f8e6ab917f233ae3a880a6b6cb8a68489fcbce4778f322682b590871304147d /tmp/openjdk.tgz" | sha256sum --strict --check && \
    mkdir -p "$JAVA_HOME" && \
    tar -xzf /tmp/openjdk.tgz --strip-components=1 -C "$JAVA_HOME" && \
    rm /tmp/openjdk.tgz && \
    rm -rf /var/lib/apt/lists/*

FROM jdk AS builder
ENV LEIN_VERSION=2.11.2
ENV LEIN_INSTALL=/usr/local/bin
ENV LEIN_ROOT=1
RUN apt-get update && apt-get install -y --no-install-recommends curl bash && \
    mkdir -p /usr/local/bin /root/.lein/self-installs && \
    curl -fsSL https://raw.githubusercontent.com/technomancy/leiningen/$LEIN_VERSION/bin/lein -o /usr/local/bin/lein && \
    chmod +x /usr/local/bin/lein && \
    curl -fsSL https://github.com/technomancy/leiningen/releases/download/$LEIN_VERSION/leiningen-$LEIN_VERSION-standalone.jar -o /root/.lein/self-installs/leiningen-$LEIN_VERSION-standalone.jar && \
    lein version && \
    rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY project.clj ./
COPY resources ./resources
RUN lein deps
COPY src ./src
RUN LEIN_SNAPSHOTS_IN_RELEASE=1 lein with-profile uberjar uberjar

FROM jdk
RUN mkdir -p /data/static
WORKDIR /app
COPY --from=builder /app/target/ring-0.1.0-standalone.jar /app/app.jar

EXPOSE 8080 8081

ENTRYPOINT ["java", "--enable-preview", "--add-modules", "jdk.incubator.vector", "-jar", "app.jar"]

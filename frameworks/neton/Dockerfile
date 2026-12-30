# Kotlin/Native compiles to a native executable, so the runtime image carries no
# JDK — only the binary and its libc. The JDK below is Gradle's, not the app's.
#
# The build runs ./gradlew, not the image's own gradle: the wrapper pins the
# exact Gradle the entry is verified against, so the container cannot silently
# build with a different one.
FROM eclipse-temurin:21-jdk AS build
WORKDIR /app

# Pre-release measurement: build both unmodified release branches at exact commits.
RUN apt-get update && apt-get install -y --no-install-recommends clang binutils curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*
ARG NETON_REF=a3a2b6ffb0e91fce80b3898616ea2815e9053e8f
ARG HTTP_REF=20dd17eb01fc6d947d142895f41342e47365bfa9
RUN mkdir /neton /http \
    && curl -fsSL --retry 3 "https://codeload.github.com/netonframework/neton/tar.gz/${NETON_REF}" -o /tmp/neton.tgz \
    && tar -xzf /tmp/neton.tgz --strip-components=1 -C /neton \
    && curl -fsSL --retry 3 "https://codeload.github.com/netonframework/http/tar.gz/${HTTP_REF}" -o /tmp/http.tgz \
    && tar -xzf /tmp/http.tgz --strip-components=1 -C /http \
    && rm /tmp/neton.tgz /tmp/http.tgz

COPY gradlew ./
COPY gradle ./gradle
COPY build.gradle.kts settings.gradle.kts gradle.properties ./
COPY src ./src
RUN ./gradlew --no-daemon --max-workers=3 -Pnetonstream.local=false -q linkReleaseExecutableLinuxX64

FROM debian:bookworm-slim
WORKDIR /app
COPY --from=build /app/build/bin/linuxX64/releaseExecutable/neton-httparena.kexe /app/server
# Read at startup from the working directory; it sets the arena's port map and
# connection ceiling and outranks the DSL.
COPY config ./config
# 8080 HTTP/1.1, 8082 HTTP/2 cleartext (prior knowledge).
EXPOSE 8080 8082
CMD ["/app/server"]

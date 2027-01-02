# Kotlin/Native compiles to a native executable, so the runtime image carries no
# JDK — only the binary and its libc. The JDK below is Gradle's, not the app's.
#
# The build runs ./gradlew, not the image's own gradle: the wrapper pins the
# exact Gradle the entry is verified against, so the container cannot silently
# build with a different one.
FROM eclipse-temurin:21-jdk AS build
WORKDIR /app
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates clang llvm build-essential && rm -rf /var/lib/apt/lists/*

# Neton 161 uses the same pinned composite build as the Linux benchmark.
RUN curl -fsSL --retry 3 https://codeload.github.com/netonframework/http/tar.gz/380880b93bf2b206fdc1ed88a6d51b95933575e2 -o /tmp/src.tar.gz \
 && echo "fb130b39f6bcac5dc05c2d15d36282e4bd06ad0e6737958aafeb0a5e18e88d21  /tmp/src.tar.gz" | sha256sum -c - \
 && mkdir /http && tar -xzf /tmp/src.tar.gz -C /http --strip-components=1 && rm /tmp/src.tar.gz
RUN curl -fsSL --retry 3 https://codeload.github.com/netonframework/io/tar.gz/06a8dfb0c8fa2eb96dd10eb4f88bdfb0643befed -o /tmp/src.tar.gz \
 && echo "da12ce00acf600f18496cf9af855ddf32d8ac988fc3007d8efb695f50ffcae39  /tmp/src.tar.gz" | sha256sum -c - \
 && mkdir /io && tar -xzf /tmp/src.tar.gz -C /io --strip-components=1 && rm /tmp/src.tar.gz
RUN curl -fsSL --retry 3 https://codeload.github.com/netonframework/neton/tar.gz/d77e81ef5cddf49f1280f066d83127da62a37b03 -o /tmp/src.tar.gz \
 && echo "1bc48d0c2a3b72842bd842253179ca0b599950cbbaa28a80ad3ec23998c6a8fa  /tmp/src.tar.gz" | sha256sum -c - \
 && mkdir /neton && tar -xzf /tmp/src.tar.gz -C /neton --strip-components=1 && rm /tmp/src.tar.gz
RUN curl -fsSL --retry 3 https://codeload.github.com/netonframework/tls/tar.gz/d518c79e7374f76d3dbe95c457db0de570f648c4 -o /tmp/src.tar.gz \
 && echo "e5945a091a485d29147609fffd07e53621fd9e82156dd1fb198e52a6a94f7784  /tmp/src.tar.gz" | sha256sum -c - \
 && mkdir /tls && tar -xzf /tmp/src.tar.gz -C /tls --strip-components=1 && rm /tmp/src.tar.gz
RUN curl -fsSL --retry 3 https://codeload.github.com/netonframework/websocket/tar.gz/92b8d56a4ae3d2033c79eb07be3d878c2ba76d3f -o /tmp/src.tar.gz \
 && echo "049f5c2e13ad0f65d466f469bba8d955f8e1e650d29dadd56a690dd314eb3981  /tmp/src.tar.gz" | sha256sum -c - \
 && mkdir /websocket && tar -xzf /tmp/src.tar.gz -C /websocket --strip-components=1 && rm /tmp/src.tar.gz
COPY gradlew ./
COPY gradle ./gradle
COPY build.gradle.kts settings.gradle.kts gradle.properties ./
COPY src ./src
RUN ./gradlew --no-daemon --max-workers=4 -Pnetonstream.local=true linkReleaseExecutableLinuxX64

FROM debian:bookworm-slim
WORKDIR /app
COPY --from=build /app/build/bin/linuxX64/releaseExecutable/neton-httparena.kexe /app/server
# Read at startup from the working directory; it sets the arena's port map and
# connection ceiling and outranks the DSL.
COPY config ./config
# 8080 HTTP/1.1, 8082 HTTP/2 cleartext (prior knowledge).
EXPOSE 8080 8082
ENV NETON_IO_URING_MULTISHOT=1 NETON_IO_URING_PBUF=1 NETON_IO_URING_BUFS=2048 NETON_IO_URING_BUFSZ=4096
CMD ["/app/server"]

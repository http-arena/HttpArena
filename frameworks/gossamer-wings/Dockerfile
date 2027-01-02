FROM rust:1.95-bookworm AS build
ARG GOSSAMER_VERSION=v0.94.13
ARG LLVM_VERSION=22
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl gnupg git \
    && curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key | gpg --dearmor -o /usr/share/keyrings/llvm.gpg \
    && echo "deb [signed-by=/usr/share/keyrings/llvm.gpg] http://apt.llvm.org/bookworm/ llvm-toolchain-bookworm-${LLVM_VERSION} main" > /etc/apt/sources.list.d/llvm.list \
    && apt-get update && apt-get install -y --no-install-recommends llvm-${LLVM_VERSION} clang-${LLVM_VERSION} \
    && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL https://raw.githubusercontent.com/gossamer-lang/gossamer/main/scripts/install.sh \
    | GOSSAMER_VERSION=${GOSSAMER_VERSION} sh -s -- --system
WORKDIR /app
COPY project.toml .
COPY src ./src
RUN gos fetch && gos build --release --dynamic

FROM debian:bookworm-slim
WORKDIR /app
COPY --from=build /app/target/release/gossamer-wings /server
COPY settings.toml .
EXPOSE 8080 8081
CMD ["/server"]

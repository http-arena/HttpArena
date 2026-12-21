FROM rust:1.99-bookworm AS build
# For the isal feature: ISA-L is C and assembly
RUN apt-get update && apt-get install -y --no-install-recommends nasm autoconf automake libtool && rm -rf /var/lib/apt/lists/*
WORKDIR /app
ENV RUSTFLAGS="-C target-cpu=native"
COPY Cargo.toml Cargo.lock ./
COPY src ./src
RUN cargo build --release

FROM debian:bookworm-slim
COPY --from=build /app/target/release/httparena-cpeak /server
CMD ["/server"]

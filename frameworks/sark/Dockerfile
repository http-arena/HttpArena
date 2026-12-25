FROM rust:1.100.1-bookworm@sha256:e8e9a26557403bec5a37ba8b0c3f57ec0992f984ade7dee820071ab418a86b85 AS build
RUN apt-get update && apt-get install -y --no-install-recommends protobuf-compiler
WORKDIR /build
COPY Cargo.toml Cargo.lock ./
COPY httparena ./httparena
RUN cargo build --locked --release

FROM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e
COPY --from=build /build/target/release/httparena-sark /server
RUN install -d -m 700 -o 101 -g 101 /run/origin /run/ready
ENTRYPOINT ["/server"]

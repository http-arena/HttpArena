FROM docker.io/library/alpine:3.25@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc AS build
RUN apk add --no-cache clang23=23.1.6-r0 musl-dev=1.2.6-r7 lld23=23.1.6-r0 compiler-rt=23.1.6-r0
WORKDIR /src
COPY server.ll train.profdata ./
RUN clang-23 -fuse-ld=lld --rtlib=compiler-rt -O2 -fprofile-use=train.profdata -Werror=profile-instr-out-of-date -Werror=profile-instr-unprofiled -static -o /server server.ll

FROM scratch
COPY --from=build /server /server
EXPOSE 8080
ENTRYPOINT ["/server"]

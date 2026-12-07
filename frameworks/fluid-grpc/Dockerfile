FROM docker.io/library/alpine:3.22@sha256:49340b346798875b5592e5d420241f2f9cfba5f47e62ebb1446a1b34734e898f AS build
RUN apk add --no-cache clang20=20.1.8-r0 musl-dev=1.2.5-r13 gcc
WORKDIR /src
COPY server.ll .
RUN clang-20 -O2 -static -o /server server.ll

FROM scratch
COPY --from=build /server /server
EXPOSE 8080
ENTRYPOINT ["/server"]

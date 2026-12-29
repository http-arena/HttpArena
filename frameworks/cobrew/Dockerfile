# GnuCOBOL 3.2 from Ubuntu 26.04: the base image pinned by tag and digest, the
# compiler and its runtime library by package version.
FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd AS build
RUN apt-get update \
 && apt-get install -y --no-install-recommends gnucobol3=3.2-4build1 \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY cobrew.cob .
# -fstatic-call: CALL "recvfrom" and friends compile to plain C calls into the C library
RUN cobc -x -O3 -A "-march=x86-64-v3" -fstatic-call -o cobrew cobrew.cob

FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd
RUN apt-get update \
 && apt-get install -y --no-install-recommends libcob4t64=3.2-4build1 \
 && rm -rf /var/lib/apt/lists/*
COPY --from=build /src/cobrew /cobrew
EXPOSE 8080
CMD ["/cobrew"]

FROM debian:bookworm-slim AS build

RUN apt-get -qq update && \
    apt-get -qy install --no-install-recommends \
        ca-certificates curl git make gcc libc6-dev libpq-dev pkg-config && \
    rm -rf /var/lib/apt/lists/*

ARG V_COMMIT=7cc19909c5160e07fbf051df81a58bea12cb2ba5
ARG VC_COMMIT=855973094fc33a1e916f154f2b42275f4396827e
RUN git init -q /opt/v && cd /opt/v && \
    git remote add origin https://github.com/vlang/v && \
    git fetch --depth 1 origin ${V_COMMIT} && \
    git checkout -q FETCH_HEAD && \
    git init -q /opt/v/vc && cd /opt/v/vc && \
    git remote add origin https://github.com/vlang/vc && \
    git fetch --depth 1 origin ${VC_COMMIT} && \
    git checkout -q FETCH_HEAD && \
    cd /opt/v && \
    make local=1
ENV PATH=/opt/v:$PATH

ARG VIX_REF=ca5c73c4b430d369c4d05317ec0d6debf2da2d1d
RUN mkdir -p /var/lib/v/vmodules && \
    git init -q /var/lib/v/vmodules/vix && cd /var/lib/v/vmodules/vix && \
    git remote add origin https://github.com/nunsez/vix && \
    git fetch --depth 1 origin ${VIX_REF} && \
    git checkout -q FETCH_HEAD

WORKDIR /app
COPY app.v db.v json_doc.v delay.v ./
RUN v -cc gcc -prod -o server .

FROM debian:bookworm-slim
RUN apt-get -qq update && \
    apt-get -qy install --no-install-recommends libpq5 && \
    rm -rf /var/lib/apt/lists/*
COPY --from=build /app/server /server
ENV ADDR=0.0.0.0:8080 \
    DATASET=/data/dataset.json \
    MAX_CONNS=1100000 \
    READ_BUFFER=512
EXPOSE 8080
CMD ["/server"]

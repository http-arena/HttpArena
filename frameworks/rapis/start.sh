#!/usr/bin/env bash
set -eu

workers=$(nproc)
server=(granian --interface rsgi --host 0.0.0.0 --workers "$workers")
tls=(
    --ssl-certificate /certs/server.crt --ssl-keyfile /certs/server.key
    --static-path-route /static --static-path-mount /data/static
)

# Granian counts idle keep-alive sockets against each worker's connection cap.
"${server[@]}" --port 8080 --backpressure 32768 app:app &
http=$!
"${server[@]}" --port 8081 --backpressure 2048 "${tls[@]}" app:app &
https=$!
"${server[@]}" --port 8082 --http 2 --backpressure 2048 app:app &
h2c=$!
"${server[@]}" --port 8443 --http 2 --backpressure 2048 "${tls[@]}" app:app &
h2=$!

trap 'kill "$http" "$https" "$h2c" "$h2" 2>/dev/null || true; wait' EXIT
trap 'exit 0' TERM INT
wait -n

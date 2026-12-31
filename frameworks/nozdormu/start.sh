#!/bin/sh
set -eu

if [ -d /certs-tls ]; then
    if [ ! -r /certs-tls/server.crt ] || [ ! -r /certs-tls/server.key ]; then
        echo "nozdormu start.sh: /certs-tls is mounted but server.crt or server.key is missing or unreadable" >&2
        exit 1
    fi
    exec /usr/local/bin/nozdormu-httparena --config /etc/nozdormu/edge.tls.toml
fi

exec /usr/local/bin/nozdormu-httparena --config /etc/nozdormu/edge.toml

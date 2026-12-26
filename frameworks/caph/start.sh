#!/bin/sh
set -eu

if [ -d /certs-tls ]; then
    if [ ! -r /certs-tls/server.crt ] || [ ! -r /certs-tls/server.key ]; then
        echo "caph start.sh: /certs-tls is mounted but server.crt or server.key is missing or unreadable" >&2
        exit 1
    fi
    exec /usr/local/bin/caph run --config /etc/caph/Caphfile.tls
fi

exec /usr/local/bin/caph run --config /etc/caph/Caphfile

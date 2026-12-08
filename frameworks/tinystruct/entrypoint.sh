#!/bin/sh
set -eu

JVM_OPTS="-XX:+UseZGC --enable-native-access=ALL-UNNAMED"
CP="target/classes:lib/*"
MAIN="org.tinystruct.system.Dispatcher"

PIDS=""

cleanup() {
    for pid in $PIDS; do
        kill -TERM "$pid" 2>/dev/null || true
    done
    wait 2>/dev/null || true
}
trap cleanup TERM INT

java $JVM_OPTS -cp "$CP" "$MAIN" \
    start --import org.tinystruct.system.NettyHttpServer --import httparena.Benchmark \
    --server-port 8080 &
HTTP_PID=$!
PIDS="$HTTP_PID"

if [ -f /certs/server.crt ] && [ -f /certs/server.key ]; then
    java $JVM_OPTS -Dssl=true -cp "$CP" "$MAIN" \
        start --import org.tinystruct.system.NettyHttpServer --import httparena.Benchmark \
        --server-port 8081 &
    HTTPS_PID=$!
    PIDS="$PIDS $HTTPS_PID"
fi

wait "$HTTP_PID"
STATUS=$?
cleanup
exit "$STATUS"

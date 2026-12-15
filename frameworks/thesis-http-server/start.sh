#!/bin/bash
set -eu
workers=${THESIS_WORKERS:-$(nproc)}
case "$workers" in ''|*[!0-9]*|0) exit 2 ;; esac
# The container's CPU IDs can have gaps, for example 0-31,64-95.
read -ra cpus <<< "$(php -r 'echo implode(" ", pcntl_getcpuaffinity());')"
pids=''
shutdown() {
    trap - TERM INT
    kill -TERM $pids 2>/dev/null || true
    wait
}
trap 'shutdown; exit 0' TERM INT
for ((i=0; i<workers; ++i)); do
    pin=()
    if (( workers == ${#cpus[@]} )); then
        pin=(taskset -c "${cpus[i]}")
    fi
    "${pin[@]}" php -d zend.enable_gc=1 -d memory_limit=1G -d opcache.enable_cli=1 -d opcache.jit=tracing -d opcache.jit_buffer_size=128M server.php &
    pids="$pids $!"
done
wait -n || true
shutdown
exit 1

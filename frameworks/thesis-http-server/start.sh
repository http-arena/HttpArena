#!/bin/bash
set -eu
workers=${THESIS_WORKERS:-$(nproc)}
case "$workers" in ''|*[!0-9]*|0) exit 2 ;; esac
if [[ -n ${THESIS_WORKERS:-} || $workers -lt 4 ]] || ! php -r 'exit(count(pcntl_getcpuaffinity()) === (int) $argv[1] ? 0 : 1);' "$workers"; then
    exec php cluster.php "$workers"
fi

parents=()
stop_clusters() {
    trap - TERM INT
    kill -TERM "${parents[@]}" 2>/dev/null || true
    wait
}
trap 'stop_clusters; exit 0' TERM INT
for group in 0 1; do
    php cluster.php "$workers" "$group" &
    parents+=("$!")
done

# If either cluster exits unexpectedly, fail the whole server.
wait -n || true
stop_clusters
exit 1

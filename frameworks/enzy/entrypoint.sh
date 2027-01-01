#!/bin/bash
# Enzy serves from one thread, so this starts one process for each CPU the container may use.
# Each opens its own SO_REUSEPORT listener on 8080 and the kernel spreads connections over them.
# If one of them ends, the container ends too instead of going on with fewer.
set -u

pids=()
stop() {
  trap - TERM INT
  kill -TERM "${pids[@]}" 2>/dev/null
  wait
  exit "$1"
}
trap 'stop 0' TERM INT

workers=$(nproc)
for ((i = 0; i < workers; i++)); do
  /usr/local/bin/server >/dev/null &
  pids+=("$!")
done

wait -n
echo "a server process ended, stopping the others" >&2
stop 1

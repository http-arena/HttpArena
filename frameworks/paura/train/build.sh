#!/bin/sh
# LTO, and PGO from a run of the profiles' requests. Usage: build.sh OUTPUT
set -e
T=$(dirname "$0"); W=/tmp/train; mkdir -p $W/prof
build() { blood build arena.main --release --opt 3 --lto full "$@"; }
build --pgo generate=$W/prof -o $W/server

gcc -O2 -pthread $T/load.c -lssl -lcrypto -o $W/load
python3 $T/data.py $W
mkdir -p /certs /data && cp $W/dataset.json /data/
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost -keyout /certs/server.key -out /certs/server.crt 2>/dev/null

# The server on one CPU, so it is full, and the load on the others.
N=$(nproc); if [ "$N" -gt 1 ]; then L="taskset -c 1-$((N - 1))"; else L=; fi
taskset -c 0 $W/server & P=$!
sleep 1
export BODIES=$W/bodies.bin
U="http://127.0.0.1:8080/baseline11?a=13&b=42"
$L wrk -t2 -c64 -d3s -s $T/mix.lua "$U"
$L wrk -t2 -c64 -d1s -H "Connection: close" "$U"
for g in 0 1; do GZ=$g $L wrk -t2 -c64 -d3s -s $T/json.lua http://127.0.0.1:8080/; done
$L wrk -t2 -c64 -d3s -s $T/post.lua http://127.0.0.1:8080/
$L wrk -t2 -c64 -d3s -s $T/json.lua https://127.0.0.1:8081/
$L $W/load 8080 "/baseline11?a=1&b=2" -c 16 -i 1 -t 2 -d 2
$L $W/load 8080 "/baseline11?a=1&b=2" -c 64 -r 10 -d 2
$L $W/load 8080 /delay/10 -c 500 -d 2
$L $W/load 8081 /echo -s 1 -b 10240 -c 16 -d 2
kill $P; wait $P || true

llvm-profdata merge -o $W/profile $W/prof/*.profraw
build --pgo use=$W/profile -o "$1"
rm -rf $W /certs /data

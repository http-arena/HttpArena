#!/bin/sh
set -eu

build() {
    export ARENA_PROFILE_FLAG="$1"
    xmake f -c -y -m release -o "$2" --toolchain=clang --ar=llvm-ar \
        --crypto=aws-lc --http_request_cache=n --tls=y --http2=y --http3=y --uring=y --http_client=n --webtransport=n \
        --resource_profile=balanced
    xmake build -j "$JOBS" arena
}

protoc --cpp_out=. benchmark.proto
case "$PGO" in
    1)
        build -fprofile-instr-generate instrumented
        mkdir profiles
        # Only the server contributes counters, never a compiler feature probe.
        PACE_IO_BACKEND=epoll LLVM_PROFILE_FILE="$PWD/profiles/%p-%m.profraw" \
            timeout 120 python3 train.py instrumented/linux/*/release/arena
        llvm-profdata merge -o arena.profdata profiles/*.profraw
        llvm-profdata show arena.profdata
        build "-fprofile-instr-use=$PWD/arena.profdata" optimized
        ;;
    0) build "" optimized ;;
    *) echo "PGO must be 0 or 1" >&2; exit 1 ;;
esac
cp optimized/linux/*/release/arena /server
strip /server

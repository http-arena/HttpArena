#!/bin/sh
# Two stage Rust PGO training workload for Caph (HttpArena).
# Exercises all 8 scored Infrastructure profiles (baseline, limited-conn,
# json-tls, static-tls, baseline-h2, static-h2, baseline-h3, static-h3) plus
# /spec compliance routes using temporary certificates, synthetic static assets,
# and a temporary synthetic /data/dataset.json removed on exit.
set -eu

if [ "$#" -lt 2 ]; then
    echo "usage: $0 <caph-bin> <profraw-dir>" >&2
    exit 2
fi

BIN="$1"
PROF_DIR="$2"
DIR="$(mktemp -d /tmp/caph-pgo.XXXXXX)"
PORT_H1=19080
PORT_TLS=19081
PORT_H23=19443
CAPH_PID=""
CHILD_PIDS=""
CREATED_DATA_DIR=0
CREATED_DATA_FILE=0

# Isolate loopback training from inherited proxy settings or user curl config.
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy CURL_HOME

cleanup() {
    for cp in $CHILD_PIDS; do
        kill -TERM "$cp" 2>/dev/null || true
    done
    if [ -n "$CAPH_PID" ] && kill -0 "$CAPH_PID" 2>/dev/null; then
        kill -TERM "$CAPH_PID" 2>/dev/null || true
        i=0
        while kill -0 "$CAPH_PID" 2>/dev/null && [ "$i" -lt 50 ]; do
            sleep 0.1
            i=$((i + 1))
        done
        kill -KILL "$CAPH_PID" 2>/dev/null || true
        wait "$CAPH_PID" 2>/dev/null || true
    fi
    for cp in $CHILD_PIDS; do
        wait "$cp" 2>/dev/null || true
    done
    if [ "$CREATED_DATA_FILE" -eq 1 ]; then
        rm -f /data/dataset.json
    fi
    if [ "$CREATED_DATA_DIR" -eq 1 ]; then
        rmdir /data 2>/dev/null || true
    fi
    rm -rf "$DIR"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Verify required protocol support in build stage curl before starting.
CURL_VER="$(curl -q -V)"
case "$CURL_VER" in
    *HTTP2*) ;;
    *) echo "pgo-train: build stage curl lacks HTTP/2 support" >&2; exit 1 ;;
esac
case "$CURL_VER" in
    *HTTP3*) ;;
    *) echo "pgo-train: build stage curl lacks HTTP/3 support" >&2; exit 1 ;;
esac

mkdir -p "$DIR/data/static" "$DIR/state" "$PROF_DIR"
rm -f "$PROF_DIR"/caph-pgo-*.profraw

# Create a temporary synthetic 50-item dataset for build-stage training only.
if [ ! -e /data/dataset.json ]; then
    if [ ! -d /data ]; then
        mkdir -p /data
        CREATED_DATA_DIR=1
    fi
    CREATED_DATA_FILE=1
    {
        printf '['
        i=1
        while [ "$i" -le 50 ]; do
            [ "$i" -gt 1 ] && printf ','
            if [ $((i % 2)) -eq 0 ]; then
                act="true"
            else
                act="false"
            fi
            printf '{"id":%d,"name":"Item %d","category":"cat%d","price":%d,"quantity":%d,"active":%s,"tags":["fast","web","v%d"],"rating":{"score":%d,"count":%d}}' \
                "$i" "$i" "$((i % 5))" "$((i * 17 + 50))" "$((i % 9 + 1))" "$act" "$i" "$((i % 50 + 1))" "$((i * 7 + 10))"
            i=$((i + 1))
        done
        printf ']\n'
    } > /data/dataset.json
fi

# Generate temporary RSA 2048 self signed end entity certificate matching HttpArena's handshake shape.
openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$DIR/server.key" -out "$DIR/server.crt" \
    -days 60 -subj "/CN=localhost" \
    -addext "basicConstraints=CA:FALSE" \
    -addext "keyUsage=critical,digitalSignature,keyEncipherment" \
    -addext "extendedKeyUsage=serverAuth" \
    -addext "subjectAltName=DNS:localhost,IP:127.0.0.1,IP:::1" >/dev/null 2>&1

# Representative synthetic static assets:
# * small.css (~2 KiB compressible CSS -> small single packet response)
# * app.js    (~8 KiB mixed entropy -> ~3 to 4 KiB .br/.gz)
# * mid.bin   (~16 KiB mixed entropy -> ~12 KiB .br/.gz, multi packet QUIC / H2 frames)
# * big.bin   (~64 KiB mixed entropy -> ~49 KiB .br/.gz, multi record TLS + QUIC GSO bursts)
# * font.woff2 (~24 KiB incompressible without sidecars -> sidecar miss + base cache fast path)
{
    i=0
    while [ "$i" -lt 40 ]; do
        printf '.caph-rule-%02d{display:flex;gap:8px;padding:4px 8px;color:#111;background:#fff}\n' "$i"
        i=$((i + 1))
    done
} > "$DIR/data/static/small.css"

{
    printf '/* synthetic app bundle */\nconst payload = "'
    openssl rand -base64 3072 | tr -d '\n'
    printf '";\n'
    i=0
    while [ "$i" -lt 60 ]; do
        printf 'export function fn_%02d(x){return x + payload.length + %d;}\n' "$i" "$i"
        i=$((i + 1))
    done
} > "$DIR/data/static/app.js"

{
    openssl rand 12288
    dd if=/dev/zero bs=1024 count=4 2>/dev/null | tr '\0' 'm'
} > "$DIR/data/static/mid.bin"

{
    openssl rand 49152
    dd if=/dev/zero bs=1024 count=16 2>/dev/null | tr '\0' 'b'
} > "$DIR/data/static/big.bin"

openssl rand 24576 > "$DIR/data/static/font.woff2"

for asset in small.css app.js mid.bin big.bin; do
    gzip -k -6 -f "$DIR/data/static/$asset"
    brotli -k -q 5 -f "$DIR/data/static/$asset"
done

printf '20' > "$DIR/post20.txt"

cat > "$DIR/Caphfile" <<EOF
{
    admin $DIR/admin.sock
    storage $DIR/state
    accessLog off
    httpPort $PORT_H1
    httpsPort $PORT_H23
    maxConnectionsPerClient off
    http2 {
        altSvc off
        contentLength minimal
    }
    timeouts {
        grace 2s
    }
}

http://localhost:$PORT_H1, http://127.0.0.1:$PORT_H1, :$PORT_H1 {
    module /baseline11 /baseline2 /pipeline /spec httparena
    module /spec/headers httparena_headers
    module /json/* httparena_json
    serveFiles /static/* $DIR/data
}

https://localhost:$PORT_TLS, https://127.0.0.1:$PORT_TLS {
    tls $DIR/server.crt $DIR/server.key fallback
    module /baseline11 /baseline2 /pipeline /spec httparena
    module /spec/headers httparena_headers
    module /json/* httparena_json
    serveFiles /static/* $DIR/data
}

https://localhost:$PORT_H23, https://127.0.0.1:$PORT_H23 {
    tls $DIR/server.crt $DIR/server.key fallback
    module /baseline11 /baseline2 /pipeline /spec httparena
    module /spec/headers httparena_headers
    module /json/* httparena_json
    serveFiles /static/* $DIR/data
}
EOF

# Determine effective CPU count (respecting cgroup v2 quota when present).
effective_cpus() {
    avail="$(nproc 2>/dev/null || echo 2)"
    if [ -r /sys/fs/cgroup/cpu.max ]; then
        read -r quota period < /sys/fs/cgroup/cpu.max || true
        case "$quota:$period" in
            [0-9]*:[0-9]*)
                if [ "$period" -gt 0 ]; then
                    qcpus=$(( (quota + period - 1) / period ))
                    if [ "$qcpus" -ge 1 ] && [ "$qcpus" -lt "$avail" ]; then
                        avail="$qcpus"
                    fi
                fi
                ;;
        esac
    fi
    printf '%s\n' "$avail"
}

# Pin instrumented Caph to at most 2 allowed CPUs so multi worker SO_REUSEPORT
# paths are exercised while every worker cache warms immediately even on 64 core
# build hosts.
pick_cpus() {
    command -v taskset >/dev/null 2>&1 || return 1
    raw="$(taskset -pc $$ 2>/dev/null | sed 's/.*: *//')" || return 1
    cpus="$(printf '%s\n' "$raw" | awk -F',' '
        {
            n = 0
            for (i = 1; i <= NF && n < 2; i++) {
                if (index($i, "-") > 0) {
                    split($i, r, "-")
                    for (c = r[1] + 0; c <= r[2] + 0 && n < 2; c++) {
                        out = (n ? out "," : "") c
                        n++
                    }
                } else if ($i ~ /^[0-9]+$/) {
                    out = (n ? out "," : "") ($i + 0)
                    n++
                }
            }
            if (n > 0) print out
        }
    ')"
    [ -n "$cpus" ] || return 1
    taskset -c "$cpus" true 2>/dev/null || return 1
    printf '%s\n' "$cpus"
}

EFF_CPUS="$(effective_cpus)"
if [ "$EFF_CPUS" -le 2 ]; then
    H2LOAD_THREADS=1
    H1_CHUNKED_REPS=4000
    H3_WORKERS=2
    H3_PAR_MAX=32
    H3_BR_REPS=400
    H3_PLAIN_REPS=120
    H3_BASE_REPS=400
else
    H2LOAD_THREADS=2
    H1_CHUNKED_REPS=6000
    H3_WORKERS=4
    H3_PAR_MAX=64
    H3_BR_REPS=750
    H3_PLAIN_REPS=200
    H3_BASE_REPS=750
fi

PIN_CPUS="$(pick_cpus || true)"
if [ -n "$PIN_CPUS" ]; then
    echo "pgo-train: effective_cpus=$EFF_CPUS pinned_server_cpus=$PIN_CPUS h2load_t=$H2LOAD_THREADS h3_workers=$H3_WORKERS"
    LLVM_PROFILE_FILE="$PROF_DIR/caph-pgo-%p-%m.profraw" CAPH_LOG=warn \
        taskset -c "$PIN_CPUS" "$BIN" run --config "$DIR/Caphfile" &
else
    echo "pgo-train: effective_cpus=$EFF_CPUS pinned_server_cpus=none (taskset fallback) h2load_t=$H2LOAD_THREADS h3_workers=$H3_WORKERS"
    LLVM_PROFILE_FILE="$PROF_DIR/caph-pgo-%p-%m.profraw" CAPH_LOG=warn \
        "$BIN" run --config "$DIR/Caphfile" &
fi
CAPH_PID=$!

# Real elapsed time readiness deadline (15s).
DEADLINE=$(( $(date +%s) + 15 ))
ready=0
while [ "$(date +%s)" -le "$DEADLINE" ]; do
    if ! kill -0 "$CAPH_PID" 2>/dev/null; then
        echo "pgo-train: caph exited prematurely during startup" >&2
        exit 1
    fi
    if curl -q --noproxy '*' -sf --connect-timeout 1 --max-time 2 "http://localhost:$PORT_H1/baseline11?a=1&b=1" >/dev/null 2>&1 \
        && curl -q --noproxy '*' -sfk --http1.1 --connect-timeout 1 --max-time 2 "https://localhost:$PORT_TLS/static/small.css" >/dev/null 2>&1 \
        && curl -q --noproxy '*' -sfk --http2 --connect-timeout 1 --max-time 2 "https://localhost:$PORT_H23/baseline2?a=1&b=1" >/dev/null 2>&1 \
        && curl -q --noproxy '*' -sfk --http3-only --connect-timeout 1 --max-time 2 "https://localhost:$PORT_H23/static/small.css" >/dev/null 2>&1; then
        ready=1
        break
    fi
    sleep 0.1
done

if [ "$ready" -ne 1 ]; then
    echo "pgo-train: caph did not become ready on H1/TLS/H2/H3 within 15s" >&2
    exit 1
fi

# Assert negotiated protocols, precompressed Content-Encoding, portable ETag capture, and module contracts.
H2_VER="$(curl -q --noproxy '*' -sfk --http2 --connect-timeout 3 --max-time 5 -o /dev/null -w '%{http_version}' "https://localhost:$PORT_H23/static/small.css")"
[ "$H2_VER" = "2" ] || { echo "pgo-train: expected HTTP/2 negotiation, got $H2_VER" >&2; exit 1; }

H3_VER="$(curl -q --noproxy '*' -sfk --http3-only --connect-timeout 3 --max-time 5 -o /dev/null -w '%{http_version}' "https://localhost:$PORT_H23/static/small.css")"
[ "$H3_VER" = "3" ] || { echo "pgo-train: expected HTTP/3 negotiation, got $H3_VER" >&2; exit 1; }

BASE_GET="$(curl -q --noproxy '*' -sf --connect-timeout 3 --max-time 5 "http://localhost:$PORT_H1/baseline11?a=13&b=42")"
[ "$BASE_GET" = "55" ] || { echo "pgo-train: expected /baseline11 GET=55, got '$BASE_GET'" >&2; exit 1; }

BASE_POST_CL="$(curl -q --noproxy '*' -sf --connect-timeout 3 --max-time 5 -X POST -H 'Content-Type: text/plain' -d '20' "http://localhost:$PORT_H1/baseline11?a=13&b=42")"
[ "$BASE_POST_CL" = "75" ] || { echo "pgo-train: expected /baseline11 POST CL=75, got '$BASE_POST_CL'" >&2; exit 1; }

BASE_POST_CH="$(curl -q --noproxy '*' -sf --connect-timeout 3 --max-time 5 -X POST -H 'Content-Type: text/plain' -H 'Transfer-Encoding: chunked' -d '20' "http://localhost:$PORT_H1/baseline11?a=13&b=42")"
[ "$BASE_POST_CH" = "75" ] || { echo "pgo-train: expected /baseline11 POST chunked=75, got '$BASE_POST_CH'" >&2; exit 1; }

PIPE_GET="$(curl -q --noproxy '*' -sf --connect-timeout 3 --max-time 5 "http://localhost:$PORT_H1/pipeline")"
[ "$PIPE_GET" = "ok" ] || { echo "pgo-train: expected /pipeline=ok, got '$PIPE_GET'" >&2; exit 1; }

JSON_SANITY="$(curl -q --noproxy '*' -sfk --http1.1 --connect-timeout 3 --max-time 5 "https://localhost:$PORT_TLS/json/10?m=2")"
case "$JSON_SANITY" in
    *'],"count":10}') ;;
    *) echo "pgo-train: unexpected /json/10?m=2 payload" >&2; exit 1 ;;
esac

SPEC_GET="$(curl -q --noproxy '*' -sf --connect-timeout 3 --max-time 5 "http://localhost:$PORT_H1/spec")"
[ "$SPEC_GET" = "spec ok" ] || { echo "pgo-train: expected /spec='spec ok', got '$SPEC_GET'" >&2; exit 1; }

SPEC_POST="$(curl -q --noproxy '*' -sf --connect-timeout 3 --max-time 5 -X POST -H 'Content-Type:' --data-binary 'pgo-echo-test' "http://localhost:$PORT_H1/spec")"
[ "$SPEC_POST" = "pgo-echo-test" ] || { echo "pgo-train: expected /spec POST echo, got '$SPEC_POST'" >&2; exit 1; }

SPEC_OPT="$(curl -q --noproxy '*' -sf --connect-timeout 3 --max-time 5 -X OPTIONS -o /dev/null -w '%{http_code}' "http://localhost:$PORT_H1/spec")"
[ "$SPEC_OPT" = "200" ] || { echo "pgo-train: expected /spec OPTIONS=200, got '$SPEC_OPT'" >&2; exit 1; }

SPEC_HDRS="$(curl -q --noproxy '*' -sf --connect-timeout 3 --max-time 5 -H 'X-Pgo-Probe: ok' "http://localhost:$PORT_H1/spec/headers")"
case "$SPEC_HDRS" in
    *"X-Pgo-Probe: ok"*|*"x-pgo-probe: ok"*) ;;
    *) echo "pgo-train: /spec/headers did not echo X-Pgo-Probe" >&2; exit 1 ;;
esac

SPEC_H2_VER="$(curl -q --noproxy '*' -sfk --http2 --connect-timeout 3 --max-time 5 -X POST -H 'Content-Type:' --data-binary 'h2-spec-echo' -o "$DIR/h2-spec-post.out" -w '%{http_version}' "https://localhost:$PORT_H23/spec")"
SPEC_H2_POST="$(cat "$DIR/h2-spec-post.out")"
[ "$SPEC_H2_VER" = "2" ] || { echo "pgo-train: expected H2 /spec POST over HTTP/2, got $SPEC_H2_VER" >&2; exit 1; }
[ "$SPEC_H2_POST" = "h2-spec-echo" ] || { echo "pgo-train: expected H2 /spec POST echo, got '$SPEC_H2_POST'" >&2; exit 1; }

SPEC_H2_IP="$(curl -q --noproxy '*' -sfk --http2 --connect-timeout 3 --max-time 5 "https://127.0.0.1:$PORT_H23/spec")"
[ "$SPEC_H2_IP" = "spec ok" ] || { echo "pgo-train: expected H2 127.0.0.1 /spec='spec ok', got '$SPEC_H2_IP'" >&2; exit 1; }

curl -q --noproxy '*' -sfk --http1.1 --connect-timeout 3 --max-time 5 -D "$DIR/head-br.txt" -o /dev/null \
    -H 'Accept-Encoding: br;q=1, gzip;q=0.8' "https://localhost:$PORT_TLS/static/app.js"
curl -q --noproxy '*' -sfk --http1.1 --connect-timeout 3 --max-time 5 -D "$DIR/head-gz.txt" -o /dev/null \
    -H 'Accept-Encoding: gzip' "https://localhost:$PORT_TLS/static/app.js"
curl -q --noproxy '*' -sfk --http1.1 --connect-timeout 3 --max-time 5 -D "$DIR/head-plain.txt" -o /dev/null \
    "https://localhost:$PORT_TLS/static/small.css"

CE_BR="$(awk '{ sub(/\r$/, ""); if (tolower($1) == "content-encoding:") { print tolower($2); exit } }' "$DIR/head-br.txt")"
CE_GZ="$(awk '{ sub(/\r$/, ""); if (tolower($1) == "content-encoding:") { print tolower($2); exit } }' "$DIR/head-gz.txt")"
[ "$CE_BR" = "br" ] || { echo "pgo-train: expected Content-Encoding: br, got '$CE_BR'" >&2; exit 1; }
[ "$CE_GZ" = "gzip" ] || { echo "pgo-train: expected Content-Encoding: gzip, got '$CE_GZ'" >&2; exit 1; }

ETAG_BR="$(awk '{ sub(/\r$/, ""); if (tolower($1) == "etag:") { sub(/^[^:]+:[[:space:]]*/, ""); print; exit } }' "$DIR/head-br.txt")"
ETAG_PLAIN="$(awk '{ sub(/\r$/, ""); if (tolower($1) == "etag:") { sub(/^[^:]+:[[:space:]]*/, ""); print; exit } }' "$DIR/head-plain.txt")"
[ -n "$ETAG_BR" ] || { echo "pgo-train: failed to capture Brotli ETag" >&2; exit 1; }
[ -n "$ETAG_PLAIN" ] || { echo "pgo-train: failed to capture plain ETag" >&2; exit 1; }

# Verify conditional 304 actually returns HTTP 304 (not 200).
CODE_304="$(curl -q --noproxy '*' -sk --http1.1 --connect-timeout 3 --max-time 5 -o /dev/null -w '%{http_code}' \
    -H 'Accept-Encoding: br;q=1, gzip;q=0.8' -H "If-None-Match: $ETAG_BR" \
    "https://localhost:$PORT_TLS/static/app.js")"
[ "$CODE_304" = "304" ] || { echo "pgo-train: expected HTTP 304 for matching ETag, got $CODE_304" >&2; exit 1; }

run_h2load() {
    label="$1"
    shift
    out="$DIR/h2load.out"
    if ! timeout 30 h2load "$@" >"$out" 2>&1; then
        echo "pgo-train: h2load failed on $label:" >&2
        cat "$out" >&2
        exit 1
    fi
    req_line="$(grep '^requests:' "$out" | head -n 1 || true)"
    status_line="$(grep '^status codes:' "$out" | head -n 1 || true)"
    case "$req_line" in
        *", 0 failed, 0 errored, 0 timeout"*) ;;
        *)
            echo "pgo-train: h2load had errors on $label: $req_line" >&2
            cat "$out" >&2
            exit 1
            ;;
    esac
    ok_2xx="$(printf '%s\n' "$status_line" | awk '{ print $3 + 0 }')"
    if [ "${ok_2xx:-0}" -le 0 ]; then
        echo "pgo-train: h2load recorded 0 2xx responses on $label" >&2
        cat "$out" >&2
        exit 1
    fi
    echo "pgo-train: $label -> $status_line"
}

write_url_cfg() {
    out="$1"
    base="$2"
    reps="$3"
    : > "$out"
    r=0
    while [ "$r" -lt "$reps" ]; do
        printf 'url = "%s/static/small.css"\n' "$base"
        printf 'url = "%s/static/app.js"\n' "$base"
        printf 'url = "%s/static/mid.bin"\n' "$base"
        printf 'url = "%s/static/big.bin"\n' "$base"
        printf 'url = "%s/static/font.woff2"\n' "$base"
        r=$((r + 1))
    done >> "$out"
}

write_single_url_cfg() {
    out="$1"
    url="$2"
    reps="$3"
    : > "$out"
    r=0
    while [ "$r" -lt "$reps" ]; do
        printf 'url = "%s"\n' "$url"
        r=$((r + 1))
    done >> "$out"
}

# 1. Baseline & limited-conn (HTTP/1.1 plaintext on :PORT_H1)
run_h2load "h1-baseline-get" --h1 -t"$H2LOAD_THREADS" -c32 -D1 \
    "http://localhost:$PORT_H1/baseline11?a=13&b=42" \
    "http://localhost:$PORT_H1/baseline11?a=100&b=200"

run_h2load "h1-baseline-post-cl" --h1 -t"$H2LOAD_THREADS" -c32 -D1 \
    -d "$DIR/post20.txt" -H "Content-Type: text/plain" \
    "http://localhost:$PORT_H1/baseline11?a=13&b=42"

write_single_url_cfg "$DIR/h1-post-chunked.cfg" "http://localhost:$PORT_H1/baseline11?a=13&b=42" "$H1_CHUNKED_REPS"
CHILD_PIDS=""
w=0
while [ "$w" -lt "$H3_WORKERS" ]; do
    timeout 45 curl -q --noproxy '*' -sf --http1.1 --connect-timeout 5 --max-time 30 \
        -Z --parallel-max 32 -X POST -H "Content-Type: text/plain" -H "Transfer-Encoding: chunked" \
        -d "20" -K "$DIR/h1-post-chunked.cfg" >/dev/null &
    CHILD_PIDS="$CHILD_PIDS $!"
    w=$((w + 1))
done
for p in $CHILD_PIDS; do
    wait "$p"
done
CHILD_PIDS=""
echo "pgo-train: h1-baseline-post-chunked -> $((H3_WORKERS * H1_CHUNKED_REPS)) requests completed"

run_h2load "h1-pipeline" --h1 -t"$H2LOAD_THREADS" -c16 -D1 \
    "http://localhost:$PORT_H1/pipeline"

write_single_url_cfg "$DIR/h1-limited-conn.cfg" "http://localhost:$PORT_H1/baseline11?a=13&b=42" 256
timeout 30 curl -q --noproxy '*' -sf --http1.1 --connect-timeout 5 --max-time 20 \
    -Z --parallel-max 32 -H "Connection: close" -K "$DIR/h1-limited-conn.cfg" >/dev/null
echo "pgo-train: h1-limited-conn -> 256 Connection: close requests completed"

# Plaintext HTTP/1.1 static warmup
run_h2load "h1-plain-static" --h1 -t"$H2LOAD_THREADS" -c16 -D1 -H "Accept-Encoding: br;q=1, gzip;q=0.8" \
    "http://localhost:$PORT_H1/static/small.css" \
    "http://localhost:$PORT_H1/static/app.js"

# 2. HTTP/1.1 TLS (json-tls and static-tls on :PORT_TLS)
run_h2load "h1-tls-json" --h1 -t"$H2LOAD_THREADS" -c32 -D2 \
    "https://localhost:$PORT_TLS/json/1?m=3" \
    "https://localhost:$PORT_TLS/json/10?m=2" \
    "https://localhost:$PORT_TLS/json/25?m=4" \
    "https://localhost:$PORT_TLS/json/50?m=6"

run_h2load "h1-tls-br" --h1 -t"$H2LOAD_THREADS" -c32 -D2 -H "Accept-Encoding: br;q=1, gzip;q=0.8" \
    "https://localhost:$PORT_TLS/static/small.css" \
    "https://localhost:$PORT_TLS/static/app.js" \
    "https://localhost:$PORT_TLS/static/mid.bin" \
    "https://localhost:$PORT_TLS/static/big.bin" \
    "https://localhost:$PORT_TLS/static/font.woff2"

run_h2load "h1-tls-identity" --h1 -t"$H2LOAD_THREADS" -c16 -D1 \
    "https://localhost:$PORT_TLS/static/small.css" \
    "https://localhost:$PORT_TLS/static/app.js" \
    "https://localhost:$PORT_TLS/static/mid.bin" \
    "https://localhost:$PORT_TLS/static/big.bin"

run_h2load "h1-tls-gzip" --h1 -t"$H2LOAD_THREADS" -c16 -D1 -H "Accept-Encoding: gzip" \
    "https://localhost:$PORT_TLS/static/small.css" \
    "https://localhost:$PORT_TLS/static/app.js" \
    "https://localhost:$PORT_TLS/static/big.bin"

write_url_cfg "$DIR/h1-head.cfg" "https://localhost:$PORT_TLS" 20
timeout 30 curl -q --noproxy '*' -sfk --http1.1 -I --connect-timeout 5 --max-time 20 \
    -Z --parallel-max 32 -H "Accept-Encoding: br;q=1, gzip;q=0.8" -K "$DIR/h1-head.cfg" >/dev/null

write_single_url_cfg "$DIR/h1-304-br.cfg" "https://localhost:$PORT_TLS/static/app.js" 64
timeout 30 curl -q --noproxy '*' -sfk --http1.1 --connect-timeout 5 --max-time 20 \
    -Z --parallel-max 32 -H "Accept-Encoding: br;q=1, gzip;q=0.8" -H "If-None-Match: $ETAG_BR" \
    -K "$DIR/h1-304-br.cfg" >/dev/null

write_single_url_cfg "$DIR/h1-304-plain.cfg" "https://localhost:$PORT_TLS/static/small.css" 64
timeout 30 curl -q --noproxy '*' -sfk --http1.1 --connect-timeout 5 --max-time 20 \
    -Z --parallel-max 32 -H "If-None-Match: $ETAG_PLAIN" \
    -K "$DIR/h1-304-plain.cfg" >/dev/null

# 3. HTTP/2 (baseline-h2 and static-h2 on :PORT_H23)
run_h2load "h2-baseline" -t"$H2LOAD_THREADS" -c16 -m100 -D2 \
    "https://localhost:$PORT_H23/baseline2?a=1&b=1" \
    "https://localhost:$PORT_H23/baseline2?a=13&b=42"

run_h2load "h2-br" -t"$H2LOAD_THREADS" -c16 -m32 -D2 -H "Accept-Encoding: br;q=1, gzip;q=0.8" \
    "https://localhost:$PORT_H23/static/small.css" \
    "https://localhost:$PORT_H23/static/app.js" \
    "https://localhost:$PORT_H23/static/mid.bin" \
    "https://localhost:$PORT_H23/static/big.bin" \
    "https://localhost:$PORT_H23/static/font.woff2"

run_h2load "h2-identity" -t"$H2LOAD_THREADS" -c8 -m32 -D1 \
    "https://localhost:$PORT_H23/static/small.css" \
    "https://localhost:$PORT_H23/static/app.js" \
    "https://localhost:$PORT_H23/static/mid.bin" \
    "https://localhost:$PORT_H23/static/big.bin"

run_h2load "h2-gzip" -t"$H2LOAD_THREADS" -c8 -m32 -D1 -H "Accept-Encoding: gzip" \
    "https://localhost:$PORT_H23/static/small.css" \
    "https://localhost:$PORT_H23/static/app.js" \
    "https://localhost:$PORT_H23/static/big.bin"

write_url_cfg "$DIR/h2-head.cfg" "https://localhost:$PORT_H23" 40
timeout 30 curl -q --noproxy '*' -sfk --http2 -I --connect-timeout 5 --max-time 20 \
    -Z --parallel-max 32 -H "Accept-Encoding: br;q=1, gzip;q=0.8" -K "$DIR/h2-head.cfg" >/dev/null

write_single_url_cfg "$DIR/h2-304-br.cfg" "https://localhost:$PORT_H23/static/app.js" 64
timeout 30 curl -q --noproxy '*' -sfk --http2 --connect-timeout 5 --max-time 20 \
    -Z --parallel-max 32 -H "Accept-Encoding: br;q=1, gzip;q=0.8" -H "If-None-Match: $ETAG_BR" \
    -K "$DIR/h2-304-br.cfg" >/dev/null

# 4. HTTP/3 over QUIC (baseline-h3 and static-h3 on :PORT_H23)
write_single_url_cfg "$DIR/h3-base.cfg" "https://localhost:$PORT_H23/baseline2?a=1&b=1" "$H3_BASE_REPS"
write_url_cfg "$DIR/h3-br.cfg" "https://localhost:$PORT_H23" "$H3_BR_REPS"
write_url_cfg "$DIR/h3-plain.cfg" "https://localhost:$PORT_H23" "$H3_PLAIN_REPS"
write_url_cfg "$DIR/h3-gz.cfg" "https://localhost:$PORT_H23" 150
write_url_cfg "$DIR/h3-head.cfg" "https://localhost:$PORT_H23" 60
write_single_url_cfg "$DIR/h3-304-br.cfg" "https://localhost:$PORT_H23/static/app.js" 64

CHILD_PIDS=""
w=0
while [ "$w" -lt "$H3_WORKERS" ]; do
    timeout 60 curl -q --noproxy '*' -sfk --http3-only --connect-timeout 5 --max-time 20 \
        -Z --parallel-max "$H3_PAR_MAX" -K "$DIR/h3-base.cfg" >/dev/null &
    CHILD_PIDS="$CHILD_PIDS $!"
    w=$((w + 1))
done
for p in $CHILD_PIDS; do
    wait "$p"
done
CHILD_PIDS=""
echo "pgo-train: h3-baseline -> $((H3_WORKERS * H3_BASE_REPS)) requests completed"

CHILD_PIDS=""
w=0
while [ "$w" -lt "$H3_WORKERS" ]; do
    timeout 60 curl -q --noproxy '*' -sfk --http3-only --connect-timeout 5 --max-time 20 \
        -Z --parallel-max "$H3_PAR_MAX" -H "Accept-Encoding: br;q=1, gzip;q=0.8" \
        -K "$DIR/h3-br.cfg" >/dev/null &
    CHILD_PIDS="$CHILD_PIDS $!"
    w=$((w + 1))
done
for p in $CHILD_PIDS; do
    wait "$p"
done
CHILD_PIDS=""
echo "pgo-train: h3-br -> $((H3_WORKERS * H3_BR_REPS * 5)) requests completed"

timeout 60 curl -q --noproxy '*' -sfk --http3-only --connect-timeout 5 --max-time 20 \
    -Z --parallel-max "$H3_PAR_MAX" -K "$DIR/h3-plain.cfg" >/dev/null &
CHILD_PIDS="$CHILD_PIDS $!"
timeout 60 curl -q --noproxy '*' -sfk --http3-only --connect-timeout 5 --max-time 20 \
    -Z --parallel-max "$H3_PAR_MAX" -H "Accept-Encoding: gzip" -K "$DIR/h3-gz.cfg" >/dev/null &
CHILD_PIDS="$CHILD_PIDS $!"
timeout 60 curl -q --noproxy '*' -sfk --http3-only -I --connect-timeout 5 --max-time 20 \
    -Z --parallel-max 32 -H "Accept-Encoding: br;q=1, gzip;q=0.8" -K "$DIR/h3-head.cfg" >/dev/null &
CHILD_PIDS="$CHILD_PIDS $!"
timeout 60 curl -q --noproxy '*' -sfk --http3-only --connect-timeout 5 --max-time 20 \
    -Z --parallel-max 32 -H "Accept-Encoding: br;q=1, gzip;q=0.8" -H "If-None-Match: $ETAG_BR" \
    -K "$DIR/h3-304-br.cfg" >/dev/null &
CHILD_PIDS="$CHILD_PIDS $!"
for p in $CHILD_PIDS; do
    wait "$p"
done
CHILD_PIDS=""
echo "pgo-train: h3-mixed -> $(( (H3_PLAIN_REPS + 150 + 60) * 5 + 64 )) requests completed"

# Graceful SIGTERM so LLVM flushes every .profraw counter cleanly on process exit.
kill -TERM "$CAPH_PID"
i=0
while kill -0 "$CAPH_PID" 2>/dev/null && [ "$i" -lt 100 ]; do
    sleep 0.1
    i=$((i + 1))
done
if kill -0 "$CAPH_PID" 2>/dev/null; then
    echo "pgo-train: caph did not exit cleanly after SIGTERM" >&2
    exit 1
fi
wait "$CAPH_PID"
CAPH_PID=""

found=0
for f in "$PROF_DIR"/caph-pgo-*.profraw; do
    if [ -s "$f" ]; then
        found=$((found + 1))
    fi
done
if [ "$found" -eq 0 ]; then
    echo "pgo-train: no non-empty caph-pgo-*.profraw files produced in $PROF_DIR" >&2
    exit 1
fi
echo "pgo-train: collected $found profile file(s) in $PROF_DIR"

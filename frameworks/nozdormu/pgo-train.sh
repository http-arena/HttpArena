#!/bin/sh
# Two-stage Rust PGO training workload for Nozdormu (HttpArena).
# Exercises all 8 scored Infrastructure profiles (baseline, limited-conn,
# json-tls, static-tls, baseline-h2, static-h2, baseline-h3, static-h3) plus
# /spec compliance routes using temporary certificates, synthetic static assets,
# and a temporary synthetic /data/dataset.json removed on exit.
set -eu

if [ "$#" -lt 2 ]; then
    echo "usage: $0 <nozdormu-bin> <profraw-dir>" >&2
    exit 2
fi

BIN="$1"
PROF_DIR="$2"
DIR="$(mktemp -d /tmp/nozdormu-pgo.XXXXXX)"
PORT_H1=19080
PORT_TLS=19081
PORT_H23=19443
SRV_PID=""
CHILD_PIDS=""
CREATED_DATA_DIR=0
CREATED_DATA_FILE=0

unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy CURL_HOME

cleanup() {
    for cp in $CHILD_PIDS; do
        kill -TERM "$cp" 2>/dev/null || true
    done
    if [ -n "$SRV_PID" ] && kill -0 "$SRV_PID" 2>/dev/null; then
        kill -TERM "$SRV_PID" 2>/dev/null || true
        i=0
        while kill -0 "$SRV_PID" 2>/dev/null && [ "$i" -lt 50 ]; do
            sleep 0.1
            i=$((i + 1))
        done
        kill -KILL "$SRV_PID" 2>/dev/null || true
        wait "$SRV_PID" 2>/dev/null || true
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

mkdir -p "$DIR/data/static" "$PROF_DIR"
rm -f "$PROF_DIR"/nozdormu-pgo-*.profraw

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

openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$DIR/server.key" -out "$DIR/server.crt" \
    -days 60 -subj "/CN=localhost" \
    -addext "basicConstraints=CA:FALSE" \
    -addext "keyUsage=critical,digitalSignature,keyEncipherment" \
    -addext "extendedKeyUsage=serverAuth" \
    -addext "subjectAltName=DNS:localhost,IP:127.0.0.1,IP:::1" >/dev/null 2>&1

{
    i=0
    while [ "$i" -lt 40 ]; do
        printf '.nozdormu-rule-%02d{display:flex;gap:8px;padding:4px 8px;color:#111;background:#fff}\n' "$i"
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

cat > "$DIR/gateway.toml" <<EOF
[features]
waf = "off"
cache_l1 = "off"
cache_l2_nvme = "off"
origin_shield = "off"
auto_tls = "off"

[[certificates]]
id = "main"
subjects = ["*"]
cert_path = "$DIR/server.crt"
key_path = "$DIR/server.key"

[[listeners]]
id = "http"
bind_addr = "0.0.0.0"
port = $PORT_H1
protocol = "http"

[[listeners]]
id = "h1-tls"
bind_addr = "0.0.0.0"
port = $PORT_TLS
protocol = "https"
cert_ids = ["main"]
alpn_protocols = ["http/1.1"]

[[listeners]]
id = "h2-tls"
bind_addr = "0.0.0.0"
port = $PORT_H23
protocol = "https"
cert_ids = ["main"]
alpn_protocols = ["h2", "http/1.1"]

[[listeners]]
id = "h3"
bind_addr = "::"
port = $PORT_H23
protocol = "h3"
cert_ids = ["main"]
alpn_protocols = ["h3"]

[[http_routes]]
id = "baseline11"
site_id = "httparena"
module = "httparena"
[[http_routes.matches]]
path = { type = "Exact", value = "/baseline11" }

[[http_routes]]
id = "baseline2"
site_id = "httparena"
module = "httparena"
[[http_routes.matches]]
path = { type = "Exact", value = "/baseline2" }

[[http_routes]]
id = "pipeline"
site_id = "httparena"
module = "httparena"
[[http_routes.matches]]
path = { type = "Exact", value = "/pipeline" }

[[http_routes]]
id = "spec"
site_id = "httparena"
module = "httparena"
[[http_routes.matches]]
path = { type = "Exact", value = "/spec" }

[[http_routes]]
id = "spec-headers"
site_id = "httparena"
module = "httparena_headers"
[[http_routes.matches]]
path = { type = "Exact", value = "/spec/headers" }

[[http_routes]]
id = "json"
site_id = "httparena"
module = "httparena_json"
[[http_routes.matches]]
path = { type = "PathPrefix", value = "/json" }

[[http_routes]]
id = "static"
site_id = "httparena"
[http_routes.static_dir]
root = "$DIR/data/static"
strip_prefix = "/static"
precompressed = true
revalidate_interval_ms = 1000
[[http_routes.matches]]
path = { type = "PathPrefix", value = "/static" }
EOF

cat > "$DIR/edge.toml" <<EOF
mode = "file-watch"
reuse_port = true
listeners_per_addr = 2
gateway_file = "$DIR/gateway.toml"
log_level = "warn"
h3_congestion = "new-reno"
tcp_notsent_lowat_bytes = 32768

[features]
waf = "off"
cache_l1 = "off"
cache_l2_nvme = "off"
origin_shield = "off"
auto_tls = "off"

[cache]
enabled = false
EOF

LLVM_PROFILE_FILE="$PROF_DIR/nozdormu-pgo-%p-%m.profraw" \
    "$BIN" --config "$DIR/edge.toml" &
SRV_PID=$!

DEADLINE=$(( $(date +%s) + 15 ))
ready=0
while [ "$(date +%s)" -le "$DEADLINE" ]; do
    if ! kill -0 "$SRV_PID" 2>/dev/null; then
        echo "pgo-train: nozdormu exited prematurely during startup" >&2
        exit 1
    fi
    if curl -q --noproxy '*' -sf --connect-timeout 1 --max-time 2 "http://127.0.0.1:$PORT_H1/baseline11?a=1&b=1" >/dev/null 2>&1 \
        && curl -q --noproxy '*' -sfk --http1.1 --connect-timeout 1 --max-time 2 "https://127.0.0.1:$PORT_TLS/static/small.css" >/dev/null 2>&1 \
        && curl -q --noproxy '*' -sfk --http2 --connect-timeout 1 --max-time 2 "https://127.0.0.1:$PORT_H23/baseline2?a=1&b=1" >/dev/null 2>&1; then
        ready=1
        break
    fi
    sleep 0.1
done

if [ "$ready" -ne 1 ]; then
    echo "pgo-train: nozdormu did not become ready within 15s" >&2
    exit 1
fi

# Verify HTTP/3 if curl supports it.
HAS_H3=0
case "$(curl -q -V)" in
    *HTTP3*) HAS_H3=1 ;;
esac
if [ "$HAS_H3" -eq 1 ]; then
    H3_VER="$(curl -q --noproxy '*' -sfk --http3-only --connect-timeout 3 --max-time 5 -o /dev/null -w '%{http_version}' "https://localhost:$PORT_H23/static/small.css")"
    [ "$H3_VER" = "3" ] || { echo "pgo-train: expected HTTP/3 negotiation, got $H3_VER" >&2; exit 1; }
fi

# Sanity contract checks.
BASE_GET="$(curl -q --noproxy '*' -sf --connect-timeout 3 --max-time 5 "http://127.0.0.1:$PORT_H1/baseline11?a=13&b=42")"
[ "$BASE_GET" = "55" ] || { echo "pgo-train: expected /baseline11=55, got '$BASE_GET'" >&2; exit 1; }
BASE_POST="$(curl -q --noproxy '*' -sf --connect-timeout 3 --max-time 5 -X POST -H 'Content-Type: text/plain' -d '20' "http://127.0.0.1:$PORT_H1/baseline11?a=13&b=42")"
[ "$BASE_POST" = "75" ] || { echo "pgo-train: expected /baseline11 POST=75, got '$BASE_POST'" >&2; exit 1; }
JSON_OUT="$(curl -q --noproxy '*' -sfk --http1.1 --connect-timeout 3 --max-time 5 "https://127.0.0.1:$PORT_TLS/json/10?m=2")"
case "$JSON_OUT" in
    *'],"count":10}') ;;
    *) echo "pgo-train: unexpected /json/10?m=2 payload" >&2; exit 1 ;;
esac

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

# 1. H1 plaintext (baseline, POST, limited-conn, static)
run_h2load "h1-baseline-get" --h1 -t2 -c32 -D2 \
    "http://127.0.0.1:$PORT_H1/baseline11?a=13&b=42" \
    "http://127.0.0.1:$PORT_H1/baseline11?a=100&b=200"

run_h2load "h1-baseline-post" --h1 -t2 -c32 -D1 \
    -d "$DIR/post20.txt" -H "Content-Type: text/plain" \
    "http://127.0.0.1:$PORT_H1/baseline11?a=13&b=42"

# Chunked POST training burst (exercises in-buffer synchronous chunked decoder).
if command -v python3 >/dev/null 2>&1; then
    python3 -c '
import socket
req = (
    b"POST /baseline11?a=13&b=42 HTTP/1.1\r\n"
    b"Host: 127.0.0.1:'"$PORT_H1"'\r\n"
    b"Transfer-Encoding: chunked\r\n\r\n"
    b"2\r\n20\r\n0\r\n\r\n"
)
s = socket.create_connection(("127.0.0.1", '"$PORT_H1"'), timeout=5)
for _ in range(2000):
    s.sendall(req)
    s.recv(4096)
s.close()
'
    echo "pgo-train: h1-baseline-chunked -> 2000 requests completed"
fi

run_h2load "h1-static" --h1 -t2 -c16 -D1 -H "Accept-Encoding: br;q=1, gzip;q=0.8" \
    "http://127.0.0.1:$PORT_H1/static/small.css" \
    "http://127.0.0.1:$PORT_H1/static/app.js"

# 2. H1+TLS (json-tls, static-tls)
run_h2load "h1-tls-json" --h1 -t2 -c32 -D2 \
    "https://127.0.0.1:$PORT_TLS/json/1?m=3" \
    "https://127.0.0.1:$PORT_TLS/json/10?m=2" \
    "https://127.0.0.1:$PORT_TLS/json/25?m=4" \
    "https://127.0.0.1:$PORT_TLS/json/50?m=6"

run_h2load "h1-tls-static-br" --h1 -t2 -c32 -D2 -H "Accept-Encoding: br;q=1, gzip;q=0.8" \
    "https://127.0.0.1:$PORT_TLS/static/small.css" \
    "https://127.0.0.1:$PORT_TLS/static/app.js" \
    "https://127.0.0.1:$PORT_TLS/static/mid.bin" \
    "https://127.0.0.1:$PORT_TLS/static/big.bin" \
    "https://127.0.0.1:$PORT_TLS/static/font.woff2"

run_h2load "h1-tls-static-gz" --h1 -t2 -c16 -D1 -H "Accept-Encoding: gzip" \
    "https://127.0.0.1:$PORT_TLS/static/small.css" \
    "https://127.0.0.1:$PORT_TLS/static/app.js"

# 3. HTTP/2 (baseline-h2, static-h2)
run_h2load "h2-baseline" -t2 -c16 -m100 -D2 \
    "https://127.0.0.1:$PORT_H23/baseline2?a=1&b=1" \
    "https://127.0.0.1:$PORT_H23/baseline2?a=13&b=42"

run_h2load "h2-static-br" -t2 -c16 -m32 -D2 -H "Accept-Encoding: br;q=1, gzip;q=0.8" \
    "https://127.0.0.1:$PORT_H23/static/small.css" \
    "https://127.0.0.1:$PORT_H23/static/app.js" \
    "https://127.0.0.1:$PORT_H23/static/mid.bin" \
    "https://127.0.0.1:$PORT_H23/static/big.bin" \
    "https://127.0.0.1:$PORT_H23/static/font.woff2"

run_h2load "h2-static-plain" -t2 -c8 -m32 -D1 \
    "https://127.0.0.1:$PORT_H23/static/small.css" \
    "https://127.0.0.1:$PORT_H23/static/app.js"

# 4. HTTP/3 over QUIC (baseline-h3, static-h3)
if [ "$HAS_H3" -eq 1 ]; then
    write_single_url_cfg "$DIR/h3-base.cfg" "https://localhost:$PORT_H23/baseline2?a=1&b=1" 500
    write_url_cfg "$DIR/h3-br.cfg" "https://localhost:$PORT_H23" 350
    write_url_cfg "$DIR/h3-plain.cfg" "https://localhost:$PORT_H23" 100

    CHILD_PIDS=""
    for w in 1 2 3 4; do
        timeout 60 curl -q --noproxy '*' -sfk --http3-only --connect-timeout 5 --max-time 20 \
            -Z --parallel-max 48 -K "$DIR/h3-base.cfg" >/dev/null &
        CHILD_PIDS="$CHILD_PIDS $!"
    done
    for p in $CHILD_PIDS; do wait "$p"; done
    CHILD_PIDS=""
    echo "pgo-train: h3-baseline -> 2000 requests completed"

    CHILD_PIDS=""
    for w in 1 2 3 4; do
        timeout 60 curl -q --noproxy '*' -sfk --http3-only --connect-timeout 5 --max-time 20 \
            -Z --parallel-max 48 -H "Accept-Encoding: br;q=1, gzip;q=0.8" \
            -K "$DIR/h3-br.cfg" >/dev/null &
        CHILD_PIDS="$CHILD_PIDS $!"
    done
    for p in $CHILD_PIDS; do wait "$p"; done
    CHILD_PIDS=""
    echo "pgo-train: h3-static-br -> 7000 requests completed"

    timeout 60 curl -q --noproxy '*' -sfk --http3-only --connect-timeout 5 --max-time 20 \
        -Z --parallel-max 32 -K "$DIR/h3-plain.cfg" >/dev/null
    echo "pgo-train: h3-static-plain -> 500 requests completed"
fi

# Graceful SIGTERM so LLVM flushes all .profraw counters cleanly.
kill -TERM "$SRV_PID"
i=0
while kill -0 "$SRV_PID" 2>/dev/null && [ "$i" -lt 100 ]; do
    sleep 0.1
    i=$((i + 1))
done
if kill -0 "$SRV_PID" 2>/dev/null; then
    echo "pgo-train: nozdormu did not exit cleanly after SIGTERM" >&2
    exit 1
fi
wait "$SRV_PID"
SRV_PID=""

found=0
for f in "$PROF_DIR"/nozdormu-pgo-*.profraw; do
    if [ -s "$f" ]; then
        found=$((found + 1))
    fi
done
if [ "$found" -eq 0 ]; then
    echo "pgo-train: no non-empty profraw files produced in $PROF_DIR" >&2
    exit 1
fi
echo "pgo-train: collected $found profile file(s) in $PROF_DIR"

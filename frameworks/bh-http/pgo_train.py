#!/usr/bin/env python3
"""Generate a small but representative training workload for bh-http PGO.

Runs inside the Docker build stage against the instrumented server binary.
Covers plain HTTP, TLS, JSON (gzip), echo and a WebSocket echo, then asks the
server to exit cleanly so GCC flushes its .gcda profiles into /pgo.
"""
import base64
import http.client
import json
import os
import signal
import socket
import ssl
import struct
import subprocess
import sys
import threading
import time

SERVER = sys.argv[1] if len(sys.argv) > 1 else "/app/build/server"
PROFILE_DIR = "/pgo"


def prepare_assets():
    os.makedirs("/data/static", exist_ok=True)
    os.makedirs("/certs", exist_ok=True)
    os.makedirs(PROFILE_DIR, exist_ok=True)
    dataset = [
        {
            "id": i,
            "name": "training-item-%02d" % i,
            "price": 100 + i,
            "quantity": 2 + (i % 7),
            "active": bool(i % 2),
            "tags": ["alpha", "beta", "gamma"],
        }
        for i in range(64)
    ]
    with open("/data/dataset.json", "w", encoding="utf-8") as f:
        json.dump(dataset, f)
    with open("/data/static/hello.txt", "w", encoding="utf-8") as f:
        f.write("hello from pgo training\n")
    if not (os.path.exists("/certs/server.crt") and os.path.exists("/certs/server.key")):
        subprocess.run(
            [
                "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                "-keyout", "/certs/server.key", "-out", "/certs/server.crt",
                "-days", "1", "-subj", "/CN=localhost",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )


def wait_port(host, port, timeout=15.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with socket.create_connection((host, port), timeout=0.5):
                return
        except OSError:
            time.sleep(0.05)
    raise RuntimeError("server did not open %s:%d" % (host, port))


def http_request(conn, method, path, body=None, headers=None):
    h = {"Connection": "keep-alive"}
    if headers:
        h.update(headers)
    conn.request(method, path, body=body, headers=h)
    resp = conn.getresponse()
    resp.read()
    if resp.status >= 400:
        raise RuntimeError("%s %s -> %d" % (method, path, resp.status))


def worker(count):
    conn = http.client.HTTPConnection("127.0.0.1", 8080, timeout=5)
    tls_conn = http.client.HTTPSConnection(
        "127.0.0.1", 8081, timeout=5, context=ssl._create_unverified_context()
    )
    echo_body = b"x" * 10240
    post_json = json.dumps(
        {"items": [{"v": i, "s": "abc"} for i in range(12)], "meta": {"k": 2}}
    ).encode()
    for _ in range(count):
        http_request(conn, "GET", "/baseline11?a=7&b=5")
        http_request(conn, "POST", "/baseline11?a=7&b=5", body=b"3",
                     headers={"Content-Type": "application/json"})
        http_request(conn, "POST", "/echo", body=echo_body,
                     headers={"Content-Type": "application/octet-stream"})
        http_request(conn, "GET", "/json/24?m=2",
                     headers={"Accept-Encoding": "gzip"})
        http_request(conn, "POST", "/json?k=1", body=post_json,
                     headers={"Accept-Encoding": "gzip",
                              "Content-Type": "application/json"})
        http_request(tls_conn, "GET", "/baseline11?a=7&b=5")
        http_request(tls_conn, "GET", "/json/24?m=2",
                     headers={"Accept-Encoding": "gzip"})
        http_request(tls_conn, "POST", "/echo", body=b"t" * 1024,
                     headers={"Content-Type": "application/octet-stream"})
    conn.close()
    tls_conn.close()


def websocket_once():
    sock = socket.create_connection(("127.0.0.1", 8080), timeout=5)
    key = base64.b64encode(os.urandom(16)).decode()
    req = (
        "GET /ws HTTP/1.1\r\n"
        "Host: 127.0.0.1:8080\r\n"
        "Upgrade: websocket\r\n"
        "Connection: Upgrade\r\n"
        "Sec-WebSocket-Key: %s\r\n"
        "Sec-WebSocket-Version: 13\r\n\r\n" % key
    )
    sock.sendall(req.encode())
    buf = b""
    while b"\r\n\r\n" not in buf:
        chunk = sock.recv(4096)
        if not chunk:
            raise RuntimeError("websocket handshake closed")
        buf += chunk
    payload = b"pgo-ws-training"
    mask = os.urandom(4)
    frame = bytearray([0x81, 0x80 | len(payload)])
    frame.extend(mask)
    frame.extend(bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))
    sock.sendall(frame)
    sock.settimeout(3)
    header = sock.recv(2)
    if len(header) < 2:
        raise RuntimeError("websocket echo closed")
    length = header[1] & 0x7F
    if length == 126:
        length = struct.unpack("!H", sock.recv(2))[0]
    elif length == 127:
        length = struct.unpack("!Q", sock.recv(8))[0]
    got = b""
    while len(got) < length:
        got += sock.recv(length - len(got))
    if got != payload:
        raise RuntimeError("websocket echo mismatch")
    sock.close()


def main():
    prepare_assets()
    log = open("/tmp/pgo-server.log", "wb")
    proc = subprocess.Popen([SERVER], stdout=log, stderr=log)
    try:
        wait_port("127.0.0.1", 8080)
        wait_port("127.0.0.1", 8081)
        for _ in range(4):
            websocket_once()
        threads = [threading.Thread(target=worker, args=(120,)) for _ in range(4)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        proc.send_signal(signal.SIGINT)
        proc.wait(timeout=15)
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        log.close()
    gcda = []
    for root, _, files in os.walk(PROFILE_DIR):
        gcda.extend(os.path.join(root, f) for f in files if f.endswith(".gcda"))
    if not gcda:
        sys.stderr.write(open("/tmp/pgo-server.log", "rb").read()[-2000:].decode(errors="replace"))
        raise SystemExit("PGO training produced no .gcda files")
    print("pgo training completed: %d profile files" % len(gcda))


if __name__ == "__main__":
    main()

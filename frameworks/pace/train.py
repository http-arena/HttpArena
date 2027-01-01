"""Exercise the instrumented server in an isolated Docker build step."""

import asyncio
import gzip
import http.client
import json
import os
import socket
import ssl
import subprocess
import sys
import time
from pathlib import Path

import h2.connection
import h2.events
from aioquic.asyncio import QuicConnectionProtocol, connect
from aioquic.h3.connection import H3_ALPN, H3Connection
from aioquic.h3.events import DataReceived, HeadersReceived
from aioquic.quic.configuration import QuicConfiguration
from websockets.sync.client import connect as websocket

HOST = "127.0.0.1"
CERT = "/certs/server.crt"
FILES = {f"/static/file{i}.js": b"var flag=true;\n" * n
         for i, n in enumerate((50, 333, 1111, 4369, 20000))}


def setup():
    # Only run in the empty build image. Never use mounted benchmark fixtures.
    Path("/data/static").mkdir(parents=True)
    Path("/certs").mkdir()
    rows = [{"price": i + 1, "quantity": 9, "label": f"item {i}"} for i in range(256)]
    Path("/data/dataset.json").write_text(json.dumps(rows))
    for path, content in FILES.items():
        Path("/data" + path).write_bytes(content)
        Path("/data" + path + ".gz").write_bytes(gzip.compress(content))
    subprocess.run(["openssl", "req", "-x509", "-newkey", "ec",
                    "-pkeyopt", "ec_paramgen_curve:prime256v1", "-noenc",
                    "-keyout", "/certs/server.key", "-out", CERT, "-days", "1",
                    "-subj", "/CN=localhost", "-addext", "subjectAltName=IP:" + HOST],
                   check=True)


def workloads():
    for i in range(48):
        yield f"/baseline2?a={i}&b=37", str(i + 37).encode()
    yield from FILES.items()


def check_encodings(conn):
    path = "/static/file1.js"

    def get(status, *encodings, method="GET", target=path, **fields):
        conn.putrequest(method, target, skip_accept_encoding=True)
        for value in encodings:
            conn.putheader("Accept-Encoding", value)
        for key, value in fields.items():
            conn.putheader(key.replace("_", "-"), value)
        conn.endheaders()
        response = conn.getresponse()
        body = response.read()
        assert response.status == status and response.getheader("Date")
        assert "accept-encoding" in response.getheader("Vary", "").lower()
        return response, body

    identity, body = get(200, "gzip;q=0.2, identity;q=0.9")
    assert not identity.getheader("Content-Encoding") and body == FILES[path]
    _, body = get(200, "")
    assert body == FILES[path]
    # No .br fixture. Try the next permitted coding, including repeated fields.
    response, encoded = get(200, "br, identity;q=0", "GZip; Q=0.8")
    assert response.getheader("Content-Encoding") == "gzip"
    assert gzip.decompress(encoded) == body
    # A missing preferred sibling must preserve the full query when falling back.
    response, data = get(200, "br, gzip;q=0.8", target=path + "?v=2&ext=.css")
    assert response.getheader("Content-Encoding") == "gzip" and data == encoded
    assert response.getheader("Content-Type").split(";")[0] == "text/javascript"
    fallback, plain = get(200, "br", target=path + "?v=3&ext=.gz")
    assert not fallback.getheader("Content-Encoding") and plain == body
    tag = response.getheader("ETag")
    assert tag and tag != identity.getheader("ETag")
    _, data = get(304, "gzip", If_None_Match=tag)
    assert data == b""
    response, data = get(206, "gzip, *;q=0", Range="bytes=2-8", If_Range=tag)
    assert response.getheader("Content-Range") == f"bytes 2-8/{len(encoded)}"
    assert response.getheader("Content-Encoding") == "gzip" and data == encoded[2:9]
    response, data = get(200, "gzip", method="HEAD", Range="bytes=1-5")
    assert not data and int(response.getheader("Content-Length")) == len(encoded)
    get(406, "br, *;q=0")
    get(406, "identity;q=0, gzip;q=0, br;q=0")
    response, body = get(200, "gzip;q=0.1, identity", target="/json/2?m=5")
    assert not response.getheader("Content-Encoding") and json.loads(body)["items"]
    get(406, "*;q=0", target="/json/2?m=5")


def http1():
    with socket.create_connection((HOST, 8080), timeout=10) as sock, sock.makefile("rb") as reader:
        for i in range(160):
            requests = [f"GET /baseline11?a={i}&b={j} HTTP/1.1\r\nHost: localhost\r\n\r\n"
                        for j in range(16)]
            sock.sendall("".join(requests).encode())
            for j in range(len(requests)):
                assert reader.readline().startswith(b"HTTP/1.1 200 ")
                fields = http.client.parse_headers(reader)
                assert reader.read(int(fields["Content-Length"])) == str(i + j).encode()
    for conn in (http.client.HTTPConnection(HOST, 8080, timeout=10),
                 http.client.HTTPSConnection(HOST, 8081, timeout=10, context=ssl.create_default_context(cafile=CERT))):
        for i in range(24):
            for method, path, body in [
                ("POST", f"/baseline11?a={i}&b=9", b"10"),
                ("POST", "/echo", b"x" * (32 << (i % 12))),
                ("GET", "/json/32?m=5", None),
                ("POST", "/json?k=3", b'{"values":[2,4,6]}'),
                ("GET", "/delay/1", None),
                ("HEAD", "/static/file1.js", None),
                *(("GET", path, None) for path in FILES),
            ]:
                conn.request(method, path, body, {"Accept-Encoding": "gzip" if i % 2 else "identity"})
                response = conn.getresponse()
                assert response.status == 200
                response.read()
        check_encodings(conn)
        for query, status, value in (
            ("b=10&x=0&a=-4", 200, b"6"),
            ("a=42&a=5&b=0", 200, b"42"),
            ("a=&a=1&b=2", 400, b"Invalid summand"),
            ("a=2147483648&b=1", 400, b"Invalid summand"),
            ("b=2", 400, b"Invalid summand"),
        ):
            conn.request("GET", "/baseline11?" + query)
            reply = conn.getresponse()
            assert reply.status == status and reply.read() == value
        conn.close()
    with websocket(f"ws://{HOST}:8080/ws", proxy=None) as ws:
        for _ in range(48):
            for i in range(16):
                ws.send(bytes(32 + i))
            for i in range(16):
                assert ws.recv(timeout=10) == bytes(32 + i)


def http2(tls):
    sock = socket.create_connection((HOST, 8081 if tls else 8082), timeout=10)
    if tls:
        context = ssl.create_default_context(cafile=CERT)
        context.set_alpn_protocols(["h2"])
        sock = context.wrap_socket(sock, server_hostname=HOST)
        assert sock.selected_alpn_protocol() == "h2"
    conn = h2.connection.H2Connection()
    conn.initiate_connection()
    with sock:
        for _ in range(32):
            expected, received = {}, {}
            for path, body in [*workloads(), ("/benchmark.BenchmarkService/GetSum", bytes.fromhex("00 00000002 08 07"))]:
                stream = conn.get_next_available_stream_id()
                post = path.startswith("/benchmark.")
                fields = [(":method", "POST" if post else "GET"), (":scheme", "https" if tls else "http"),
                          (":authority", "localhost"), (":path", path)]
                if post:
                    fields.extend([("content-type", "application/grpc"), ("te", "trailers")])
                conn.send_headers(stream, fields, end_stream=not post)
                if post:
                    conn.send_data(stream, bytes.fromhex("00 00000004 08 03 10 04"), end_stream=True)
                expected[stream], received[stream] = body, bytearray()
            sock.sendall(conn.data_to_send())
            while expected:
                data = sock.recv(65536)
                if not data:
                    raise EOFError("HTTP/2 connection closed")
                for event in conn.receive_data(data):
                    if isinstance(event, h2.events.DataReceived):
                        received[event.stream_id].extend(event.data)
                        conn.acknowledge_received_data(event.flow_controlled_length, event.stream_id)
                    elif isinstance(event, h2.events.StreamEnded):
                        assert received[event.stream_id] == expected.pop(event.stream_id)
                sock.sendall(conn.data_to_send())


class HTTP3(QuicConnectionProtocol):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.http = H3Connection(self._quic)
        self.responses = {}

    def quic_event_received(self, event):
        for item in self.http.handle_event(event):
            if isinstance(item, (HeadersReceived, DataReceived)):
                data, done = self.responses[item.stream_id]
                if isinstance(item, DataReceived):
                    data.extend(item.data)
                if item.stream_ended:
                    done.set_result(data)

    async def get(self, path, body):
        stream = self._quic.get_next_available_stream_id()
        done = asyncio.get_running_loop().create_future()
        self.responses[stream] = bytearray(), done
        self.http.send_headers(stream, [(b":method", b"GET"), (b":scheme", b"https"),
                                        (b":authority", b"localhost"), (b":path", path.encode())],
                               end_stream=True)
        self.transmit()
        assert await done == body
        del self.responses[stream]


async def http3():
    config = QuicConfiguration(is_client=True, alpn_protocols=H3_ALPN, cafile=CERT)
    async with connect(HOST, 8443, configuration=config, create_protocol=HTTP3) as client:
        for _ in range(24):
            await asyncio.gather(*(client.get(*pair) for pair in workloads()))


def run():
    if not __debug__:
        raise RuntimeError("training needs Python assertions")
    setup()
    os.sched_setaffinity(0, {min(os.sched_getaffinity(0))})
    with subprocess.Popen([sys.argv[1]]) as server:
        try:
            for _ in range(200):
                if server.poll() is not None:
                    raise RuntimeError("training server exited")
                try:
                    with socket.create_connection((HOST, 8080), timeout=1):
                        break
                except OSError:
                    time.sleep(0.05)
            http1()
            http2(False)
            http2(True)
            asyncio.run(asyncio.wait_for(http3(), 30))
        finally:
            server.terminate()
            try:
                server.wait(15)
            except subprocess.TimeoutExpired:
                server.kill()
                raise
        if server.returncode:
            raise RuntimeError("training server failed to shut down cleanly")


if __name__ == "__main__":
    run()

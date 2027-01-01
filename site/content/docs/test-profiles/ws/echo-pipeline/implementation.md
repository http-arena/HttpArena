---
title: Implementation Guidelines
seo_title: "Pipelined WebSocket Echo Benchmark: Implementation Guide"
description: "Endpoint contract, request and response shapes, and the anti-cheat constraints a framework must satisfy for the pipelined WebSocket echo benchmark."
---
{{< type-rules standard="Must use the framework standard WebSocket API with default buffer sizes. The handler may read every message that has already arrived and send the replies in one write, through calls the framework documents. It does not parse or build frames itself, keep a write buffer of its own or write to the socket, and it holds no reply back to wait for more messages. Each message is echoed as one frame with the opcode and payload it arrived with, and the server sends no other frames but Pongs to Pings, automatic keep-alive Pings on idle connections, and the close reply." tuned="The implementation is Standard's: the framework's WebSocket API, with batching in the handler only through calls the framework documents, no frames, write buffer or socket writes of the entry's own, and no reply held back to wait for more messages. May tune buffer sizes and the framework's WebSocket settings. Each message is echoed as one frame with the opcode and payload it arrived with, and the server sends no other frames but Pongs to Pings, automatic keep-alive Pings on idle connections, and the close reply." engine="Each message is echoed as one frame with the opcode and payload it arrived with, and the server sends no other frames but Pongs to Pings, automatic keep-alive Pings on idle connections, and the close reply. Otherwise no specific rules. Ranked separately from frameworks." >}}


Measures WebSocket echo throughput with pipelining. Each connection upgrades via HTTP/1.1, then sends 16 text messages back-to-back before waiting for the echoes. Each echo counts as one completed response.

**Connections:** 512, 4,096, 16,384
**Pipeline:** 16 (16 messages in flight per connection - send batch, drain echoes, repeat)

## Workload

1. Open TCP connection to port 8080
2. Send HTTP/1.1 upgrade request to `/ws`
3. After receiving `101 Switching Protocols`, switch to WebSocket framing
4. Send 16 text frames containing `"hello"` back-to-back, then read 16 echo frames
5. Measure messages per second

## What it measures

- WebSocket frame parsing efficiency under burst load
- Frameworks that drain multiple frames from a single read buffer gain a major advantage
- Frameworks processing one frame at a time per connection see minimal improvement over the non-pipelined echo
- Write coalescing and syscall reduction on the send path

## Expected upgrade request/response

```
GET /ws HTTP/1.1
Host: localhost:8080
Upgrade: websocket
Connection: Upgrade
Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==
Sec-WebSocket-Version: 13
```

```
HTTP/1.1 101 Switching Protocols
Upgrade: websocket
Connection: Upgrade
Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=
```

## Parameters

| Parameter | Value |
|-----------|-------|
| Endpoint | `/ws` (WebSocket upgrade) |
| Connections | 512, 4,096, 16,384 |
| Pipeline | 16 (16 messages in flight per connection) |
| Message | `"hello"` (5 bytes, text frame) |
| Duration | 5s |
| Runs | 3 (best taken) |
| Load generator | gcannon `--ws -p 16` |

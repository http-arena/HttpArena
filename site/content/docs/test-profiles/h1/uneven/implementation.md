---
title: Implementation Guidelines
seo_title: "Uneven Load Benchmark: Implementation Guide"
description: "How the uneven load profile runs: two windows of baseline's requests, the connections of half the server's CPUs quiet in the second, and how the load generator finds which CPU serves a connection."
---

The profile asks nothing of its own from an entry. It sends [baseline](/docs/test-profiles/h1/baseline/implementation/)'s requests to the same `/baseline11` handler; what changes is how the load is spread over the server.

## How it works

1. [gcannon](/docs/load-generators/h1/gcannon/) opens 8,192 keep-alive connections and keeps every one of them busy in a closed loop: a connection sends its next request as soon as its response arrives.
2. After 5 s it measures a 10 s window, the **even** window.
3. It reads which CPU answers each connection (below), and the connections of half the server's CPUs go **quiet**: they send nothing more, and stay open.
4. 10 s later it measures a second 10 s window on the connections still busy, the **skewed** window. Its rps is the row's.

The row also keeps the even window's rps (`even_rps`) and the skewed window's over it (`skew_ratio`).

## What it shows

A server with one event loop per CPU, each keeping the connections it accepted, is left with half its loops busy and the other half idle, and the idle ones can't take any of the work. A server whose threads take requests from any connection, through work stealing or a shared queue, still keeps every CPU busy, and runs its skewed window about as fast as its even one.

How much a server with fixed loops loses depends on the machine too. The bench host gives the server 32 cores with two hardware threads each, and the CPUs that keep their load are spread over as many cores as there are. Half the loops then still have a core each, and lose what a core's second hardware thread adds, not half the throughput.

Whatever an entry does about it counts: moving connections between its loops, a shared queue, or closing connections so that clients reconnect and land somewhere else. It has the 10 s before the second window to do it.

## Which CPU answers a connection

Over loopback the kernel takes a packet in on the CPU that sent it, so `SO_INCOMING_CPU` on gcannon's socket names the CPU the server's thread was on when it wrote the connection's last response. gcannon reads it 16 times for each connection, a couple of response times apart, and places the connection on the CPU named most often. A connection stays with one thread, so the connections of one thread end up together as long as the thread mostly stays on one CPU, which a busy one does. A server that hands requests to whichever thread is free scatters its connections at random, and for it the choice changes nothing.

Half the CPUs found then go quiet, whole ones, with every connection placed on them. The CPUs that keep their load are picked one per core first. A connection with no reading, and those placed on a CPU with under a quarter of the median CPU's connections (a stray reading rather than one of the server's CPUs), keep sending.

## The quiet connections

A quiet connection sends nothing more, and gcannon never reopens it, since a new connection could land on any of the server's threads. The server may close quiet connections, with a keep-alive timeout for instance: that changes nothing in the second window, and the run counts them. A busy connection the server closes is reopened, as on any run.

## Parameters

| Parameter | Value |
|-----------|-------|
| Requests | baseline's: `GET`, `POST` with `Content-Length` and `POST` chunked to `/baseline11` |
| Connections | 8,192 |
| Pipeline | 1 |
| Requests per connection | unlimited |
| Load before the first window | 5 s |
| Windows | 10 s each: even, then skewed |
| Quiet | the connections of half the server's CPUs |
| Wait before the second window | 10 s |
| CPU pinning | `0-31,64-95` |
| Load generator | gcannon 0.13.0 or later (`--skew 50%`) |
| Runs | 3 (best taken) |
| Scored | no (reference) |

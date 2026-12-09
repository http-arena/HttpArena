---
title: Implementation Guidelines
seo_title: "Uneven Load Benchmark: Implementation Guide"
description: "How the uneven load profile runs: two windows of the baseline GET, the connections of all but one of the server's CPUs quiet in the second, and how the load generator finds which CPU serves a connection."
---

The profile asks nothing of its own from an entry: what changes is how the load is spread over the server. Every connection sends the same request, the [baseline](/docs/test-profiles/h1/baseline/implementation/) GET `GET /baseline11?a=1&b=2`. Only one, because a connection keeps its request for life: with baseline's three, the connections left busy after the skew could carry another mix than the first window's.

## How it works

1. [gcannon](/docs/load-generators/h1/gcannon/) opens 64,000 keep-alive connections, at most 64 first connects in flight per thread, and keeps every one of them busy in a closed loop: a connection sends its next request as soon as its response arrives.
2. After 5 s it measures a 10 s window, the **even** window.
3. It reads which CPU answers each connection (below), and the connections of all but one of the server's CPUs go **quiet**: they send nothing more, and stay open.
4. 10 s later it measures a second 10 s window on the connections still busy, the **skewed** window. Its rps is the row's.

The row also keeps the even window's rps (`even_rps`) and the skewed window's over it (`skew_ratio`).

The server's CPU is read from its cgroup at gcannon's marks on both windows, so each window has its own: the row's CPU, and its CPU per request, are the skewed window's, the one its rps is from, and `even_cpu` is the even window's. A server with fixed loops shows how little of the machine it uses once the load is uneven.

## What it shows

A server with one event loop per CPU, each keeping the connections it accepted, is left with one loop busy, 1 of 64 on the bench host, and the idle ones can't take any of the work. A server whose threads take requests from any connection, through work stealing or a shared queue, still keeps every CPU busy, and runs its skewed window about as fast as its even one, or faster: it has fewer connections to look after.

The connections left busy are about 1,000 of 64,000, those placed on the CPU that keeps its load. That CPU is one of a core's two hardware threads, and the core's other one is quiet, so the busy loop has a core to itself.

Whatever an entry does about it counts: moving connections between its loops, a shared queue, or closing connections so that clients reconnect and land somewhere else. It has the 10 s before the second window to do it.

## Which CPU answers a connection

Over loopback the kernel takes a packet in on the CPU that sent it, so `SO_INCOMING_CPU` on gcannon's socket names the CPU the server's thread was on when it wrote the connection's last response. A reading that names one of gcannon's own CPUs, a response the kernel sent while it handled one of gcannon's packets there, is left out: gcannon is given the server's CPUs (`--skew-cpus 0-31,64-95`). gcannon reads it 16 times for each connection, a couple of response times apart, and places the connection on the CPU named most often. A connection stays with one thread, so the connections of one thread end up together as long as the thread mostly stays on one CPU, which a busy one does. A server that hands requests to whichever thread is free scatters its connections at random, and for it the choice changes nothing.

Then all but one of the CPUs found go quiet (`--skew 99%`, rounded down: 63 of 64), whole ones, with every connection placed on them. Only the connections placed on the CPU that keeps its load stay busy: a connection with no reading, one reopened during the readings, and those placed on a CPU with under a quarter of the median CPU's connections (a stray reading rather than one of the server's CPUs) go quiet too, so every server keeps the same share busy.

## The quiet connections

A quiet connection sends nothing more, and gcannon never reopens it, since a new connection could land on any of the server's threads. The server may close quiet connections, with a keep-alive timeout for instance: that changes nothing in the second window, and the run counts them. A busy connection the server closes is reopened, as on any run.

## Parameters

| Parameter | Value |
|-----------|-------|
| Request | `GET /baseline11?a=1&b=2`, the same on every connection |
| Connections | 64,000, the most one source address holds to one port here; at most 64 first connects in flight per thread, and up to 60 s for all of them to open |
| Pipeline | 1 |
| Requests per connection | unlimited |
| Load before the first window | 5 s |
| Windows | 10 s each: even, then skewed |
| Quiet | the connections of all but one of the server's CPUs (63 of 64 on the bench host) |
| Wait before the second window | 10 s |
| CPU pinning | `0-31,64-95` |
| Load generator | gcannon 0.13.2 or later (`--skew 99% --skew-cpus 0-31,64-95`) |
| Runs | 3 (best taken) |
| Scored | no (reference) |

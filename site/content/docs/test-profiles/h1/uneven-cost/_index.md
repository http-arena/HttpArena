---
title: Uneven Cost (UNEVEN-COST)
seo_title: "Uneven Cost Benchmark"
description: "64,000 connections at a fixed rate, 1,024 of them sending a request that costs a millisecond of CPU: spread over the server's CPUs, then all on two of them. Whether a server moves work by what it costs rather than by how many requests it counts."
---

[UNEVEN-CON](/docs/test-profiles/h1/uneven-con/) takes the load off most of the server's CPUs. A thread left with nothing to do shows up in any count, so a server that balances its threads on requests per second passes it. Real requests don't all cost the same. This profile keeps every connection sending at the same fixed rate and moves the costly requests instead: every thread is still offered the same number of requests a second, but two of them get all the costly ones, twice what a thread can do. A server that balances on the time its threads spend working moves connections off those two; one that counts requests sees nothing to move, and the two fall behind.

{{< cards >}}
  {{< card link="implementation" title="Implementation Guidelines" subtitle="The /spin endpoint, what is sent, and what the result means." icon="code" >}}
  {{< card link="validation" title="Validation" subtitle="The checks validate.sh runs for this profile." icon="check-circle" >}}
{{< /cards >}}

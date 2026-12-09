---
title: Uneven Load
seo_title: "Uneven Load Benchmark"
description: "Baseline's requests on 8,192 connections, measured with every connection busy and again with the connections of 90% of the server's CPUs quiet: how much of its CPU a server still uses when the load is not spread evenly."
---

Many servers run one event loop per CPU and keep each connection on the loop that accepted it. Spread evenly, a load keeps every loop busy. This profile takes the evenness away: the connections of 90% of the server's CPUs go quiet, and the rest carry on. A server that moves work between its threads still uses every CPU; one that can't is left with a tenth of its loops busy.

{{< cards >}}
  {{< card link="implementation" title="Implementation Guidelines" subtitle="What is sent, how the quiet connections are chosen, and what the result means." icon="code" >}}
  {{< card link="validation" title="Validation" subtitle="The checks validate.sh runs for this profile." icon="check-circle" >}}
{{< /cards >}}

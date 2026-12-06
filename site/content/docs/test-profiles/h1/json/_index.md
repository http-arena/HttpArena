---
title: JSON
seo_title: "JSON Round-Trip Benchmark"
description: "A JSON document posted over HTTP/1.1 + TLS, parsed, changed by a query parameter and sent back: deserialization and serialization in one request."
---

The client POSTs a JSON document of items, 2 to 82 KiB, over **HTTP/1.1 + TLS** on port 8081. The server parses it, adds a field computed from a query parameter to every item, and sends the whole document back. Both halves of a JSON API are measured: reading and binding a request body, and writing the response. The other JSON profiles only serialize a dataset loaded at startup.

Reference-only for now: on the board, not in the composite.

{{< cards >}}
  {{< card link="implementation" title="Implementation Guidelines" subtitle="Endpoint, request and response, what an entry may not assume, and the run plan." icon="code" >}}
  {{< card link="validation" title="Validation" subtitle="All checks executed by the validation script for this test profile." icon="check-circle" >}}
{{< /cards >}}

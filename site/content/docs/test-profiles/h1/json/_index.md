---
title: JSON
seo_title: "JSON Round-Trip Benchmark"
description: "A JSON document of unknown structure posted over HTTP/1.1, parsed into a dynamic tree, its integers multiplied by a query parameter and sent back: deserialization and serialization in one request."
---

The client POSTs a JSON document of 2 to 24 KiB over **HTTP/1.1** on port 8080, with a structure the server does not know in advance: every body has a shape of its own. The server parses it into its dynamic JSON type, multiplies every integer in it by a query parameter, and sends the whole document back. Both halves of a JSON API are measured, reading a body and writing a response, with no class to bind either to. The other JSON profiles only serialize a dataset loaded at startup.

Reference-only for now: on the board, not in the composite.

{{< cards >}}
  {{< card link="implementation" title="Implementation Guidelines" subtitle="Endpoint, request and response, what a document may hold, and the run plan." icon="code" >}}
  {{< card link="validation" title="Validation" subtitle="All checks executed by the validation script for this test profile." icon="check-circle" >}}
{{< /cards >}}

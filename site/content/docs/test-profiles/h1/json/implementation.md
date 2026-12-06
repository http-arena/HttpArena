---
title: Implementation Guidelines
seo_title: "JSON Round-Trip Benchmark: Implementation Guide"
description: "Endpoint contract, request and response shapes, the limits an entry must accept, and the run plan of the JSON round-trip benchmark."
---
{{< type-rules standard="Must read the body with the framework's own request binding or its standard JSON library, into the entry's own types or the library's document model, and write the response with the framework's standard JSON serializer. The body is parsed and the response serialized on every request: no caches of parsed bodies or of responses, and no part of the response copied from the request's bytes." tuned="May use any JSON library and framework-specific optimizations. The body must still be parsed into a data structure and the response serialized from it on every request: no caches of parsed bodies or of responses, and no part of the response copied or spliced from the request's bytes." engine="No specific rules." >}}

The client POSTs a JSON document of items over HTTP/1.1 + TLS on port 8081. The server parses it, sets `total = price × quantity × m` on every item, where `m` comes from the query string, and sends the document back with `count`, the number of items.

## How it works

1. The server listens on **port 8081** with TLS, serving HTTP/1.1 (ALPN `http/1.1`), with the certificate mounted at `/certs/server.crt` and `/certs/server.key`
2. On each `POST /json?m={m}` with `Content-Type: application/json`, the server:
   - parses the body, `{"items": [...]}`
   - sets `total = price × quantity × m` on every item (integer arithmetic, 64-bit)
   - responds `200` with `Content-Type: application/json` and `{"items": [...], "count": N}`: the same items in the same order, each with its `total`, and `N` the number of items
3. A body that is not valid JSON gets a `4xx`

Nothing is read from disk: everything the server needs is in the request.

## Request

```
POST /json?m=3 HTTP/1.1
Content-Type: application/json
Content-Length: 2048

{"items":[{"id":482913077,"name":"Café Panel","category":"books","price":32767,"quantity":316,"active":true,"tags":["premium","eco"],"rating":{"score":37,"count":269}}, ...]}
```

Each item:

| Field | Type |
|-------|------|
| `id` | integer |
| `name` | string |
| `category` | string |
| `price` | integer |
| `quantity` | integer |
| `active` | boolean |
| `tags` | array of strings |
| `rating` | object: `score` (integer), `count` (integer) |

## Response

```json
{
  "items": [
    {
      "id": 482913077,
      "name": "Café Panel",
      "category": "books",
      "price": 32767,
      "quantity": 316,
      "active": true,
      "tags": ["premium", "eco"],
      "rating": { "score": 37, "count": 269 },
      "total": 31063116
    }
  ],
  "count": 12
}
```

Every field comes back with the value it was sent with, `total` is added, and nothing else is. Key order and whitespace are free, and non-ASCII may come back as UTF-8 or as `\u` escapes.

## What an entry may not assume

The bodies the benchmark sends will change: more items, larger objects, other values. The field list above is the contract; everything else may change without notice, and validation sends bodies well outside what the benchmark uses today, so an entry that depends on the current bodies fails now rather than later. An entry has to accept:

- **any number of items**, including none
- **strings of any length and content**: quotes, backslashes, control characters, non-ASCII and emoji, sent as UTF-8 or as `\u` escapes, and sent back as the same strings
- **every integer up to 2^53**, ids and counts included: use 64-bit integers (or JavaScript's numbers), not 32-bit ones. `total` is past 2^32 in validation
- **zero, `false`, `""` and `[]`**, sent back as they came: a serializer set to leave out defaults (`omitempty`, ignoring nulls or default values) drops them
- **keys in any order, and any whitespace** in the body
- **bodies up to 1 MiB**. Some parsers stop well short of that by default (Express's `express.json()` at 100 KB, Spring WebFlux at 256 KB); raise the limit.

## Parameters

| Parameter | Value |
|-----------|-------|
| Endpoint | `POST /json?m={m}` on port 8081, HTTP/1.1 + TLS |
| Bodies | 8, from 2 KiB to 82 KiB (12 to 499 items), each with its own `m` from 2 to 9, in `requests/json/` |
| Requests per connection | 25, then the connection closes and a new one, with a new TLS handshake, moves on to the next body |
| Connections | 4096 |
| Warm-up | 1 round of 15 s, not measured |
| Runs | 3 of 15 s, the best kept |
| Load generator | gcannon over TLS |

No two requests carry the same bytes: gcannon writes a random 9-digit `id` into the first item of every request.

`scripts/json_bodies.py` writes the bodies. Changing them means changing `SIZES` or `MULTIPLIERS` there, or the item it makes, and running it again: the profile sends every file in `requests/json/`, and validation builds its own bodies from the same items.

## Scoring

Reference-only for now: the profile is on the board but not in the composite score.

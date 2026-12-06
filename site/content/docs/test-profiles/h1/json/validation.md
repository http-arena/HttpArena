---
title: Validation
seo_title: "JSON Round-Trip Benchmark: Validation Checks"
description: "The correctness checks validate.sh runs against the JSON round-trip benchmark before a framework's results are accepted."
---

The validation script (`scripts/validate.sh`) runs these checks for the `json` test profile, through `scripts/validate-json.py`. All must pass for a framework to be considered valid for this benchmark.

Every body is made at random on every run, so no response can be prepared in advance. The expected answer is always the body that was sent, with `total = price × quantity × m` added to each item and `count` set to the number of items. Every field is compared, with its type: `1.0` is not `1`, and `true` is not `1`. The output prints the seed the bodies came from; `VALIDATE_JSON_SEED=<seed>` sends the same ones again.

The checks deliberately go past the benchmark's current bodies, so an entry that depends on them fails here rather than when they change. See [what an entry may not assume](../implementation/#what-an-entry-may-not-assume).

## Checks

### Round trip

Four documents of 1, up to 40, up to 200 and up to 900 items, each with a random `m` from 2 to 97 and the keys of every object in a random order. Non-ASCII text is sent as UTF-8 in some and as `\u` escapes in others.

### Content-Type is application/json

The response must carry a `Content-Type` header containing `application/json`.

### No items

`{"items":[]}` must be answered with `{"items":[],"count":0}`.

### Zero, false and empty values

An item whose integers are `0`, strings `""`, booleans `false` and arrays `[]` must come back with every field. A serializer set to leave out default values drops them.

### Formatting

An indented body with line breaks around it must be read like a compact one.

### Strings

Strings with quotes, backslashes, slashes, tabs, line breaks, control characters, non-ASCII text and emoji, and one string of 100,000 characters, sent once as UTF-8 and once as `\u` escapes, must come back as the same strings.

### Strings are decoded

Every string of one item is sent with letters written as escapes, such as `Arena` for `Arena`. A serializer writes them back as plain letters. A response that still has the escapes was copied from the request, not serialized, and fails.

### 64-bit integers

An item whose integers are all past 2^40, with a `total` of 21,000,000,007,000. Everything stays under 2^53, so JavaScript's numbers hold it exactly. An entry with 32-bit fields or 32-bit arithmetic fails.

### 1 MiB body

A body of exactly 1,048,576 bytes, about 6,000 items, must be answered in full.

### Malformed body

A body cut off halfway must be answered with a `4xx` status, not a `200`.

## TLS checks

The [shared TLS checks](../../json-tls/validation/#tls-checks) run on port 8081: the mounted certificate, TLS 1.3 with an AEAD cipher, ALPN `http/1.1`, and no obsolete protocol or weak cipher accepted.

## Running locally

```bash
./scripts/validate.sh <framework>
```

This runs the checks for every profile listed in the framework's `meta.json`. To run only these checks against a server already listening on 8081:

```bash
python3 scripts/validate-json.py localhost 8081
```

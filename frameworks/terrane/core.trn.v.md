# httparena/core

Pure/alloc Z3-verified dataset JSON processor, query/body integer parser, traversal-safe static
path sanitizer, MIME classifier, `Accept-Encoding` negotiator, `DATABASE_URL` parser, and
named-entity HTML fortune renderer for `http-arena/HttpArena`. Zero network, filesystem, or I/O
capabilities.

## Permissions
- Only: `alloc`

## Dependencies
- `std/core` (allow: `pure`)
- `std/alloc` (allow: `alloc`)
- `std/json` (allow: `alloc`)

## Limits
- Wasm size: <= 96 KB
- Max fn params: <= 10
- Max fn branches: <= 60
- Max loop depth: <= 4
- Max fn lines: <= 150
- Max file lines: <= 480
- Overflow: checked

## Behavior

### `parse_query_i64(query: bytes, key: bytes, fallback: int) -> int`
Extracts signed decimal integer parameter `key` from HTTP query string `query`, returning
`fallback` if missing or non-numeric.

| query | key | fallback | returns |
| --- | --- | --- | --- |
| "a=13&b=42" | "a" | 0 | 13 |
| "a=13&b=42" | "b" | 0 | 42 |
| "m=3" | "m" | 1 | 3 |
| "min=10&max=50&limit=50" | "max" | 100 | 50 |
| "a=abc" | "a" | 7 | 7 |

### `parse_query_i64_slice(src: bytes, q_off: int, q_len: int, key: bytes, fallback: int) -> int`
Zero-allocation variant of `parse_query_i64` parsing `src[q_off..q_off + q_len)` in place.

- Given `0 <= q_off and 0 <= q_len and q_off <= len(src) and q_len <= len(src) - q_off`

| src | q_off | q_len | key | fallback | returns |
| --- | --- | --- | --- | --- | --- |
| "GET /b?a=13&b=42 HTTP/1.1" | 7 | 9 | "a" | 0 | 13 |
| "GET /b?a=13&b=42 HTTP/1.1" | 7 | 9 | "b" | 0 | 42 |
| "GET /b?a=13&b=42 HTTP/1.1" | 7 | 9 | "m" | 1 | 1 |

### `parse_body_i64(body: bytes) -> int`
Trims ASCII whitespace from `body` and parses a signed decimal integer (returning `0` on empty or
non-numeric input).

| body | returns |
| --- | --- |
| "20" | 20 |
| "  -15\r\n" | -15 |
| "" | 0 |
| "abc" | 0 |

### `parse_body_i64_slice(src: bytes, b_off: int, b_len: int) -> int`
Zero-allocation variant of `parse_body_i64` parsing `src[b_off..b_off + b_len)` in place.

- Given `0 <= b_off and 0 <= b_len and b_off <= len(src) and b_len <= len(src) - b_off`

| src | b_off | b_len | returns |
| --- | --- | --- | --- |
| "hdr\r\n\r\n  -15\r\n" | 7 | 7 | -15 |
| "hdr\r\n\r\n20" | 7 | 2 | 20 |
| "hdr\r\n\r\nabc" | 7 | 3 | 0 |

### `index_dataset_json(dataset_raw: bytes) -> DatasetIndex`
Parses the JSON array `dataset_raw` once at startup into typed in-memory values (`id`, decoded
`name`, decoded `category`, `price`, `quantity`, `active`, decoded `tags`, `rating.score`,
`rating.count`) up to 10,000 items, storing no pre-serialized JSON text.

- Returns `0 <= result.count <= 10000`

### `render_indexed_dataset(idx: DatasetIndex, count: int, mult: int) -> bytes`
Dynamically computes `total = price * quantity * mult` and serializes `{"items":[...],"count":N}`
fresh on every call via `std/json/builder` from the parsed values in `idx`.

- Given `0 <= count <= 10000 and -1000000 <= mult <= 1000000`
- Returns `len(result) >= 21`

### `render_indexed_dataset_jb(idx: DatasetIndex, count: int, mult: int, b: std/json/builder::JsonBuilder) -> int`
Zero-allocation variant of `render_indexed_dataset` resetting and serializing
`{"items":[...],"count":N}` directly into a reusable worker-owned `JsonBuilder`, returning bytes
written (`>= 21`) or `-1` on error.

- Given `0 <= count <= 10000 and -1000000 <= mult <= 1000000`
- Returns `result == -1 or result >= 21`

### `render_indexed_dataset_into(idx: DatasetIndex, count: int, mult: int, dst: bytes) -> int`
Reusable-buffer variant of `render_indexed_dataset` serializing `{"items":[...],"count":N}` via
`std/json/builder` directly into caller buffer `dst` (zero heap allocation when `dst` fits),
returning bytes written (`>= 21`) or `-1` if `dst` lacks capacity.

- Given `0 <= count <= 10000 and -1000000 <= mult <= 1000000`
- Returns `result == -1 or (21 <= result and result <= len(dst))`

### `process_dataset_json(dataset_raw: bytes, count: int, mult: int) -> bytes`
Parses up to `count` item objects from JSON array `dataset_raw` (`id`, `name`, `category`,
`price`, `quantity`, `active`, `tags`, `rating: {score, count}`), computes
`total = price * quantity * mult`, and serializes `{"items":[...],"count":N}` fresh on every call.

- Given `0 <= count <= 10000 and -1000000 <= mult <= 1000000`
- Returns `len(result) >= 21`

| dataset_raw | count | mult | returns |
| --- | --- | --- | --- |
| "[]" | 5 | 2 | "{\"items\":[],\"count\":0}" |
| "[{\"id\":1,\"name\":\"A\",\"category\":\"C\",\"price\":10,\"quantity\":3,\"active\":true,\"tags\":[\"t\"],\"rating\":{\"score\":5,\"count\":2}}]" | 1 | 2 | "{\"items\":[{\"id\":1,\"name\":\"A\",\"category\":\"C\",\"price\":10,\"quantity\":3,\"active\":true,\"tags\":[\"t\"],\"rating\":{\"score\":5,\"count\":2},\"total\":60}],\"count\":1}" |

### `sanitize_static_path(raw_rel: bytes) -> bytes`
Percent-decodes `raw_rel` and rejects empty paths, leading slashes, NUL bytes, backslashes, or
`..` traversal segments. Returns the safe relative path or empty bytes if unsafe.

- Returns `len(result) <= len(raw_rel)`

| raw_rel | returns |
| --- | --- |
| "index.html" | "index.html" |
| "assets/app.js" | "assets/app.js" |
| "../etc/passwd" | "" |
| "%2e%2e/secret" | "" |
| "/etc/passwd" | "" |
| "" | "" |

### `mime_for_path(path: bytes) -> bytes`
Returns the canonical HTTP `Content-Type` for static asset `path` based on its file extension.

- Returns `len(result) >= 8`

| path | returns |
| --- | --- |
| "index.html" | "text/html; charset=utf-8" |
| "style.css" | "text/css; charset=utf-8" |
| "app.js" | "application/javascript" |
| "data.json" | "application/json" |
| "font.woff2" | "font/woff2" |
| "file.bin" | "application/octet-stream" |

### `accepts_encoding(hdr: bytes, enc: bytes) -> bool`
Returns `true` iff HTTP `Accept-Encoding` header `hdr` lists token `enc` (case-insensitive)
without an explicit `q=0` rejection.

| hdr | enc | returns |
| --- | --- | --- |
| "gzip, deflate, br" | "gzip" | true |
| "gzip, deflate, br" | "br" | true |
| "gzip;q=0, br;q=1.0" | "gzip" | false |
| "identity" | "gzip" | false |
| "" | "gzip" | false |

### `format_fortunes_html(rows_tlv: bytes) -> bytes`
Decodes `[i64_le id][u32_le msg_len][msg]` rows from `rows_tlv`, appends the mandatory runtime
fortune `(0, "Additional fortune added at request time.")`, sorts by `message` in ascending byte
order, and renders the HttpArena/TFB HTML table with named HTML entity escaping (`&lt;`, `&gt;`,
`&amp;`, `&quot;`, `&#39;`).

- Returns `len(result) >= 160`

| rows_tlv | returns |
| --- | --- |
| "" | "<!DOCTYPE html><html><head><title>Fortunes</title></head><body><table><tr><th>id</th><th>message</th></tr><tr><td>0</td><td>Additional fortune added at request time.</td></tr></table></body></html>" |

### `parse_database_url(url: bytes) -> bytes`
Parses `postgres://user:pass@host:port/db` (or `postgresql://...`) into a 5-field length-prefixed
buffer `[u32 host][u32 port_str][u32 user][u32 pass][u32 db]`, or empty bytes if invalid.

- Returns `len(result) == 0 or len(result) >= 20`

| url | returns |
| --- | --- |
| "postgres://bench:pass@127.0.0.1:5432/arena" | "\u0009\u0000\u0000\u0000127.0.0.1\u0004\u0000\u0000\u00005432\u0005\u0000\u0000\u0000bench\u0004\u0000\u0000\u0000pass\u0005\u0000\u0000\u0000arena" |
| "http://invalid" | "" |
| "" | "" |

### `parse_delay_ms_slice(src: bytes, p_off: int, p_len: int) -> int`
Parses a non-negative decimal millisecond delay from path slice `src[p_off..p_off + p_len)` of the
form `"/delay/{ms}"`, returning `0..=60000` on success or `-1` if invalid.

- Given `0 <= p_off and 0 <= p_len and p_off <= len(src) and p_len <= len(src) - p_off`
- Returns `result >= -1 and result <= 60000`

| src | p_off | p_len | returns |
| --- | --- | --- | --- |
| "/delay/10" | 0 | 9 | 10 |
| "/delay/0" | 0 | 8 | 0 |
| "/delay/500" | 0 | 10 | 500 |
| "/delay/-5" | 0 | 9 | -1 |
| "/delay/abc" | 0 | 10 | -1 |
| "/delay/" | 0 | 7 | -1 |

### `transform_json_doc(raw: bytes, k: int) -> bytes`
Strictly parses an arbitrary JSON object or array `raw` (nesting up to 64 levels), reverses every
array at every depth and rotates it right by `k mod len`, and re-serializes valid JSON preserving
exact number tokens, string contents, booleans, and nulls. Returns empty bytes on invalid JSON or
non-object/non-array root.

| raw | k | returns |
| --- | --- | --- |
| "[1,2,3,4]" | 1 | "[1,4,3,2]" |
| "{\"a\":[10,20,30],\"b\":{\"c\":[1,2]}}" | 0 | "{\"a\":[30,20,10],\"b\":{\"c\":[2,1]}}" |
| "{\"x\":true,\"y\":null,\"z\":-3.14}" | 5 | "{\"x\":true,\"y\":null,\"z\":-3.14}" |
| "{\"\\u0043ity\":\"\\u0041rena\"}" | 0 | "{\"City\":\"Arena\"}" |
| "[]" | 7 | "[]" |
| "{}" | 3 | "{}" |
| "not json" | 1 | "" |
| "123" | 1 | "" |
| "[1,2" | 1 | "" |

### `json_rt_scratch_new() -> JsonRtScratch`
Allocates a reusable worker-owned `JsonRtScratch` (lazily-grown AST arrays, traversal stacks, and
output `StrBuf`) so `transform_json_doc_into` handles repeated `POST /json` requests with zero
per-request heap allocations.

- Returns `result.ast.cap == 0 and len(result.p_stk_id) == 0`

### `transform_json_doc_into(raw: bytes, base_off: int, slen: int, k: int, jsc: JsonRtScratch) -> int`
Zero-allocation reusable-scratch variant of `transform_json_doc` operating directly on slice
`raw[base_off..base_off+slen)` and writing canonical JSON into `jsc.out.data[0..result)`. Returns
bytes written (`>= 2`) on success or `-1` on invalid JSON.

- Given `0 <= base_off and 0 <= slen and base_off <= len(raw) and slen <= len(raw) - base_off`
- When `slen < 2`, returns `result == -1`
- Returns `result == -1 or (2 <= result and result <= len(jsc.out.data))`

### `grpc_sum_handle(frame: bytes) -> bytes`
Decodes a 5-byte length-prefixed gRPC frame carrying Protobuf `benchmark.SumRequest { int32 a = 1; int32 b = 2; }`,
computes `result = a + b`, and returns the 5-byte length-prefixed gRPC frame carrying Protobuf
`benchmark.SumReply { int32 result = 1; }`, or empty bytes if `frame` is invalid.

| frame | returns |
| --- | --- |
| "\u0000\u0000\u0000\u0000\u0004\u0008\u0001\u0010\u0002" | "\u0000\u0000\u0000\u0000\u0002\u0008\u0003" |
| "\u0000\u0000\u0000\u0000\u0000" | "\u0000\u0000\u0000\u0000\u0000" |
| "\u0000\u0000\u0000" | "" |

### `grpc_sum_handle_into(src: bytes, poff: int, plen: int, vout: buf, out: bytes) -> int`
Zero-allocation variant of `grpc_sum_handle` over `src[poff..poff+plen)`, writing the 5..16-byte
length-prefixed gRPC `SumReply` frame into `out[0..result)` and returning the encoded length (`5..16`),
or `-1` if invalid.

- Given `poff >= 0 and plen >= 0 and poff <= len(src) and plen <= len(src) - poff and len(vout) >= 2 and len(out) >= 20`
- When `plen < 5`, returns `result == -1`
- Returns `result == -1 or (5 <= result and result <= 16)`

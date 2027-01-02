# hyperblood

A zero-allocation, direct-to-kernel Linux `io_uring` HTTP/1.1 engine written in [Blood](https://blood-lang.org) `v0.0.28` with a minimal C11 syscall shim (`native/hb_uring.{h,c}`, **no `liburing`**, **no HTTP parsing/routing/response logic in C**).

## Architecture

- **Process-per-CPU shared-nothing workers**: queries `sched_getaffinity(0, ...)` (`hb_nproc()` / `hb_cpu_at()`) to discover the container's exact allowed CPU set (including non-contiguous sets such as `0-31,64-95`), forks one worker per allowed CPU, and pins each 1:1 with `sched_setaffinity`. Each worker owns its `SO_REUSEPORT` listener on `0.0.0.0:8080`, its own `io_uring` ring, and a flat O(1) connection slab indexed directly by fixed-file slot index.
- **Direct Linux 6.18 `io_uring` primitives (`native/hb_uring.c`)**:
  - Default flags: `0x2F5` (`HB_FLAG_DEFER_TASKRUN | HB_FLAG_FIXED_FILES | HB_FLAG_BATCH_PBUF | HB_FLAG_SUBMIT_ALL | HB_FLAG_NO_SQARRAY | HB_FLAG_REG_RING_FD | HB_FLAG_NO_IOWAIT`). When `HB_FLAG_DEFER_TASKRUN` is set (and `SQPOLL` is off), `hb_uring.c` enables `IORING_SETUP_SINGLE_ISSUER | IORING_SETUP_COOP_TASKRUN | IORING_SETUP_DEFER_TASKRUN`. Every Linux 6.6–6.18 flag falls back gracefully on older kernels.
  - Sparse registered fixed-file table (`IORING_REGISTER_FILES2` + `IORING_REGISTER_FILE_ALLOC_RANGE`) with multishot accept into allocated direct slots (`IORING_ACCEPT_MULTISHOT` + `IORING_FILE_INDEX_ALLOC`, omitting `SOCK_CLOEXEC` for non-fdtable direct descriptors).
  - L2-hot provided buffer ring (`IORING_REGISTER_PBUF_RING`, default `64 x 2048 B` = 128 KiB/worker, 8 MiB across 64 workers) with deferred single-release-store tail flushing (`HB_FLAG_BATCH_PBUF`) once per CQE drain batch.
  - Strict zero-loss recovery: SQ full flush-and-retry with deferred SQE queue, `ENOBUFS` starved-slot FIFO re-arm queue, `!IORING_CQE_F_MORE` accept/recv re-arm, generation-tagged `user_data` `(op:4 | gen:28 | slot:32)`, short-send offset continuation, per-connection carry buffer for fragmented TCP reads, pipelined coalesced single-SQE TX, and graceful `shutdown(SHUT_WR)` -> `cancel_slot` (if recv armed) -> `close_slot` ordering so TCP FIN is always delivered cleanly without leaking multishot recv file refs.
- **Pure Blood HTTP/1.1 layer (`src/`)**:
  - `src/http_core.blood`: zero-allocation single-pass parser (`GET`/`HEAD`/`POST`, case-insensitive headers, `Content-Length`, strict RFC 9112 `Transfer-Encoding: chunked` with extensions/trailers/smuggling rejection, `Connection: keep-alive|close`, pipelining batch loop, malformed `400`).
  - `src/router.blood`: static route table + double-buffered response template bank (safe rollback across 1-second `Date:` rollovers without mutating in-flight sends), division-free fast-path integer parsing (`<= 18` signed / `<= 19` unsigned digits with exact overflow-checked fallback), pre-baked constant header + 1x/sec `Date:` prefix (`text_ka_hdr` / `text_close_hdr`, **zero response-body caching**), zero-loop decimal formatting for values `< 10000`, and chunked body decoding for `POST /baseline11` and `POST /echo`.
  - `src/date_cache.blood`: pure integer epoch-to-RFC-7231 `Date:` formatter refreshed at most 1x/second from `CLOCK_REALTIME_COARSE`.
  - `src/main.blood`: worker loop with single-parse `serve_conn_buf` fast path (no double `parse_request`/`match_route` on `/baseline11`, `/echo`, `/delay`, or pipelined batches), CLI flags, async `/delay/{ms}` via `IORING_OP_TIMEOUT`, graceful `SIGTERM` forwarding from supervisor to workers (`hb_waitpid` exits on `EINTR` when stop flag is set).
  - `src/tests_http.blood`: 13 unit tests covering parsing, 1-byte fragmentation, 16-req pipelining, `Connection: close`, `POST /echo`, `400`, `baseline11`, `delay`, RFC-7231 date rollover, multi-chunk `Transfer-Encoding: chunked` (incl. extensions, trailers, 1-byte fragmentation), smuggling rejections (`TE+CL`, `CL+TE`, duplicate/compound `TE`), and integer parse/format edge cases (`i64::MIN`/`MAX`, overflow, leading zeros, 1–5 digit positive/negative boundaries).

## Departures to Declare (HttpArena `departures-named`)

- **Native C syscall shim**: `native/hb_uring.{h,c}` (linked via Blood `Ffi.linux.c_sources` in `package.blood`) performs raw Linux `io_uring_setup`, `io_uring_enter`, `io_uring_register`, `mmap`, socket setup, `sched_getaffinity`, `sched_setaffinity`, `fork`, `waitpid`, and coarse clock syscalls directly (no `liburing`). Zero HTTP parsing, routing, or response generation lives in C.
- **CPU pinning**: each worker pins itself 1:1 to its allowed CPU from `sched_getaffinity` (disable with `--no-pin`).
- **Socket options**: listener sets `SO_REUSEADDR`, `SO_REUSEPORT`, `SO_INCOMING_CPU`, `TCP_NODELAY` (inherited by accepted sockets on Linux), `TCP_FASTOPEN=128`, and `listen` backlog `65535`.
- **Build flags**: `--lto full --opt 3` using Blood `v0.0.28` with default target `x86-64-v3` (not `BLOOD_CPU=native`). C shim compiled with `-O3 -std=c11 -Wall -Wextra -Werror`.
- **Resource defaults**: `--conns 2048`, `--pbuf-entries 64`, `--pbuf-size 2048`, `--ring-entries 1024`, `--flags 0x2f5` (pass higher `--conns` in containers with raised `RLIMIT_NOFILE`).
- **Zero cross-request response caching (`no-kept-answers`)**: `--json-cache` defaults to **`off`**. Only the 29-byte RFC-7231 `Date:` header line is refreshed 1x/second, plus constant HTTP header prefixes/static templates (`text_ka_hdr` / `text_close_hdr` contain headers + `Date:` only; response bodies for `/baseline11` and `/delay/{ms}` are computed per request).
- **Request logging**: disabled.
- **No `User-Agent` / benchmark recognition**: zero branching on headers, ports, or environment.

## Endpoints Implemented

| Method & Path | Response |
|---|---|
| `GET /baseline`, `GET /plaintext` | `200`, `text/plain`, `Hello, World!` |
| `GET /baseline11?a=<i64>&b=<i64>` | `200`, `text/plain`, `a + b` |
| `POST /baseline11?a=<i64>&b=<i64>` (`Content-Length` or `Transfer-Encoding: chunked` body `<i64>`) | `200`, `text/plain`, `a + b + body` |
| `GET /delay/{ms}` | `200`, `text/plain`, `{ms}` after `IORING_OP_TIMEOUT` |
| `GET /json` | `200`, `application/json`, `{"message":"Hello, World!","ts":<epoch>}` (computed per request when `--json-cache off`) |
| `POST /echo` (`Content-Length` or `Transfer-Encoding: chunked`) | `200`, `application/octet-stream`, exact body echo |
| `GET /health` | `200`, `text/plain`, `ok` |
| Unmatched / malformed / smuggling (`TE+CL`, duplicate/compound `TE`) | `404 Not Found` / `400 Bad Request` |

## Official HttpArena v1 Results (PR #2256, Pre-v2 Commit `6250340`)

Measured on HttpArena's `Threadripper PRO 3995WX` (`gcannon v0.17.0`, `--cpuset-cpus=0-31,64-95`, before the `sched_getaffinity` worker-count fix, `pbuf 64 x 2048 B`, and single-parse/fast-format v2 improvements):
- `limited-conn` (4096c, 10 req/conn): **2,877,194 req/s** (`221 MiB`, avg `1.27 ms`, p99 `2.25 ms`, 0 err — #1 of 242)
- `baseline` (4096c): **4,215,927 req/s** (`202 MiB`, avg `971 µs`, p99 `2.08 ms`, 0 err — #14 of 242)
- `async` (32000c, 10 ms delay): **2,860,651 req/s** (`310 MiB`, avg `11.19 ms`, p99 `13.20 ms`, 0 err — #13 of 207)

## Local v2 Verification & A/B Benchmarks (Devbox VM, Not HttpArena Hardware)

Measured on `Intel Xeon Platinum 8581C` (**2 physical cores SMT2 / 4 logical CPUs**), Linux `6.18.65`, `CapEff=0`, loopback TCP, `--flags 0x2f5`, `--json-cache off`:
- `blood check .`: `ok: check`
- `blood test`: **13/13 passed**
- `bench/verify_zero_loss.sh` (`--conns 1024`): **11/11 PASS** (`loss=0`, `err=0`; `p=16`: **4.59M rps**, `p=64`: **8.26M rps**, tiny ring: **4.82M rps**)
- Non-contiguous cpuset `taskset -c 0,2 --workers 0`: spawned **2 workers** pinned to CPUs `['0', '2']`; `SIGTERM` exited in **0.001s**
- HttpArena `scripts/validate-frag.py`: **9/9 shapes passed (all 1,047 byte offsets, incl. both chunked shapes)**
- Chunked `POST /echo` (0B, 10B, 20,000B), smuggling `400` checks, 32 concurrent `/delay/500` (**0.519s** wall), and `127.0.0.2 /health`: all PASS

Apples-to-apples 2-worker A/B (`--workers 2`, `srv=cpu0,1`, `cli=cpu2,3`, `v1` = `256 x 4096 B` vs `v2` = `64 x 2048 B`, 2 interleaved rounds mean; RSS after `b11_c512_p1` dropped **-29.4%**: `5.47 MiB -> 3.86 MiB` for supervisor + 2 workers):

| Profile | `v1` RPS | `v2` RPS | Delta | p99 (`v1 -> v2`, µs) |
|---|---:|---:|---:|---:|
| `b11_c512_p1` (`GET /baseline11`, 512c) | 445,822 | **459,934** | **+3.2%** | 1,951 -> 2,015 |
| `b11_get_close` (`GET /baseline11`, close) | 71,636 | **73,812** | **+3.0%** | **1,343 -> 904** |
| `base_get_p1` (`GET /baseline`, 64c) | 444,777 | **458,789** | **+3.2%** | **264 -> 244** |
| `base_get_p16` (`GET /baseline`, p=16) | 5,048,493 | **5,142,355** | **+1.9%** | 384 -> 380 |
| `b11_get_p16` (`GET /baseline11`, p=16)* | 4,590,861 | **5,069,433** | **+10.4%** | **400 -> 315** |
| `b11_post_p64` (`POST /baseline11`, p=64)* | 6,363,267 | **7,286,897** | **+14.5%** | **1,391 -> 945** |
| `b11_get_p64` (`GET /baseline11`, p=64)* | 7,951,606 | **8,307,066** | **+4.5%** | 622 -> 913 |
| `delay10_c512` (`GET /delay/10`, 512c) | 48,883 | 48,867 | 0.0% | 11,311 -> 11,215 |

*(\*From the single-pass user/sys CPU run showing -10% to -14% user CPU time per request on `/baseline11`; on 64-conn `p=1`, `b11_get_p1` measured 419K vs 457K and `b11_post_p1` 442K vs 457K in the 2-round mean. `delay10_c512` is Little's-Law capped at ~49K rps on 512 conns.)*

## Ready Profiles & Optional Future Additions

Currently subscribed in `meta.json`: `["baseline", "limited-conn", "async"]`.

Optional future additions (not currently subscribed in `meta.json`):
1. **`POST /json?k=` dynamic JSON array reversal/rotation** (for `json`, passing `validate-json.py` / JSONTestSuite).
2. **Port `8081` TLS 1.3 listener** loading `/certs/server.{crt,key}` and `/data/dataset.json` (for `json-tls`, `static-tls`, and `8gbit`).
3. **`connections-1m` slim 16B hot-slot slab** with raised `RLIMIT_NOFILE`.
4. **Live `docker build` + `./scripts/validate.sh hyperblood`** run on a Docker-enabled host (no Docker daemon was used inside this VM).

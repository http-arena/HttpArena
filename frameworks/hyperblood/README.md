# hyperblood

A zero-allocation, direct-to-kernel Linux `io_uring` HTTP/1.1 engine written in [Blood](https://blood-lang.org) `v0.0.28` with a minimal C11 syscall shim (`native/hb_uring.{h,c}`, **no `liburing`**, **no HTTP parsing/routing/response logic in C**).

## Architecture

- **Process-per-CPU shared-nothing workers**: `fork()` one worker per CPU, each with its own `SO_REUSEPORT` listener on `0.0.0.0:8080`, its own `io_uring` ring, and its own flat O(1) connection slab indexed directly by fixed-file slot index.
- **Direct Linux 6.18 `io_uring` primitives (`native/hb_uring.c`)**:
  - Default flags: `0x2F5` (`DEFER_TASKRUN | SINGLE_ISSUER | COOP_TASKRUN | FIXED_FILES | BATCH_PBUF | SUBMIT_ALL | NO_SQARRAY | REG_RING_FD | ENTER_NO_IOWAIT`). Every Linux 6.6–6.18 flag falls back gracefully on older kernels.
  - Sparse registered fixed-file table (`IORING_REGISTER_FILES2` + `IORING_REGISTER_FILE_ALLOC_RANGE`) with multishot direct accept (`IORING_ACCEPT_DIRECT`, omitting `SOCK_CLOEXEC` for non-fdtable direct descriptors).
  - L2-hot provided buffer ring (`IORING_REGISTER_PBUF_RING`, default `256 x 4096 B` = 1 MiB) with deferred single-release-store tail flushing (`HB_FLAG_BATCH_PBUF`) once per CQE drain batch.
  - Strict zero-loss recovery: SQ full flush-and-retry with deferred SQE queue, `ENOBUFS` starved-slot FIFO re-arm queue, `!IORING_CQE_F_MORE` accept/recv re-arm, generation-tagged `user_data` `(op:4 | gen:28 | slot:32)`, short-send offset continuation, per-connection carry buffer for fragmented TCP reads, pipelined coalesced single-SQE TX, and graceful `shutdown(SHUT_WR)` -> `cancel_slot` (if recv armed) -> `close_slot` ordering so TCP FIN is always delivered cleanly without leaking multishot recv file refs.
- **Pure Blood HTTP/1.1 layer (`src/`)**:
  - `src/http_core.blood`: zero-allocation single-pass parser (`GET`/`HEAD`/`POST`, case-insensitive headers, `Content-Length`, strict RFC 9112 `Transfer-Encoding: chunked` with extensions/trailers/smuggling rejection, `Connection: keep-alive|close`, pipelining batch loop, malformed `400`).
  - `src/router.blood`: static route table + double-buffered response template bank (safe rollback across 1-second `Date:` rollovers without mutating in-flight sends) + chunked body decoding for `POST /baseline11` and `POST /echo`.
  - `src/date_cache.blood`: pure integer epoch-to-RFC-7231 `Date:` formatter refreshed at most 1x/second from `CLOCK_REALTIME_COARSE`.
  - `src/main.blood`: worker loop, CLI flags, async `/delay/{ms}` via `IORING_OP_TIMEOUT`, graceful `SIGTERM` forwarding from supervisor to workers (`hb_waitpid` exits on `EINTR` when stop flag is set).
  - `src/tests_http.blood`: 12 unit tests covering parsing, 1-byte fragmentation, 16-req pipelining, `Connection: close`, `POST /echo`, `400`, `baseline11`, `delay`, RFC-7231 date rollover, multi-chunk `Transfer-Encoding: chunked` (incl. extensions, trailers, 1-byte fragmentation), and smuggling rejections (`TE+CL`, `CL+TE`, duplicate/compound `TE`).

## Departures to Declare (HttpArena `departures-named`)

- **Native C syscall shim**: `native/hb_uring.{h,c}` (linked via Blood `Ffi.linux.c_sources` in `package.blood`) performs raw Linux `io_uring_setup`, `io_uring_enter`, `io_uring_register`, `mmap`, socket setup, `sched_setaffinity`, `fork`, `waitpid`, and coarse clock syscalls directly (no `liburing`). Zero HTTP parsing, routing, or response generation lives in C.
- **CPU pinning**: each worker pins itself to its CPU index via `sched_setaffinity` (disable with `--no-pin`).
- **Socket options**: listener sets `SO_REUSEADDR`, `SO_REUSEPORT`, `SO_INCOMING_CPU`, `TCP_NODELAY` (inherited by accepted sockets on Linux), `TCP_FASTOPEN=128`, and `listen` backlog `65535`.
- **Build flags**: `--lto full --opt 3` using Blood `v0.0.28` with default target `x86-64-v3` (not `BLOOD_CPU=native`). C shim compiled with `-O3 -std=c11 -Wall -Wextra -Werror`.
- **Resource defaults**: `--conns 2048`, `--pbuf-entries 256`, `--pbuf-size 4096`, `--ring-entries 1024`, `--flags 0x2f5` (pass higher `--conns` in containers with raised `RLIMIT_NOFILE`).
- **Zero cross-request response caching (`no-kept-answers`)**: `--json-cache` defaults to **`off`**. Only the 29-byte RFC-7231 `Date:` header line is refreshed 1x/second, plus constant static HTTP header templates.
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

## Local Verification & Benchmarks (Devbox VM, Not HttpArena Hardware)

Measured on `Intel Xeon Platinum 8581C` (**2 physical cores SMT2 / 4 logical CPUs**), Linux `6.18.65`, `CapEff=0`, loopback TCP, `--flags 0x2f5`, `--json-cache off` (initial baseline matrix prior to the `chunked` TE and graceful close fixes; unit/zero-loss/fragmentation gates re-run on the final binary):
- `blood check .`: `ok: check`
- `blood test`: **12/12 passed**
- `bench/verify_zero_loss.sh`: **11/11 PASS** (`loss=0`, `err=0`)
- HttpArena `scripts/validate-frag.py`: **9/9 shapes passed (all 1,047 byte offsets, incl. chunked)**
- Live `baseline` / `async` / chunked `POST /echo` / smuggling / `0.0.0.0` parity suite: **18/18 PASS** (`32 concurrent distinct /delay/{ms}` in `0.56s` wall)

| Split | Profile | `x86-64-v3` RPS | `BLOOD_CPU=native` RPS | p50 / p99 (`v3`, µs) | Loss / Err | RSS |
|---|---|---:|---:|---:|---:|---:|
| Isolated (`srv=0,1`, `cli=2,3`) | `h1_baseline_p1` | 416,900 | 428,749 | 279 / 594 | 0 / 0 | 5.0 MiB |
| Isolated (`srv=0,1`, `cli=2,3`) | `h1_baseline_p16` | 4,738,466 | 5,099,485 | 358 / 873 | 0 / 0 | 5.3 MiB |
| Isolated (`srv=0,1`, `cli=2,3`) | `h1_baseline_p64` | 8,204,944 | 7,778,789 | 707 / 1,551 | 0 / 0 | 6.2 MiB |
| Isolated (`srv=0,1`, `cli=2,3`) | `h1_json_p16` (uncached) | 4,673,308 | 4,854,986 | 393 / 856 | 0 / 0 | 5.4 MiB |
| Peak (`srv=0-3`, `cli=0-3`) | `h1_baseline_p1` | 1,076,504 | 1,101,965 | 124 / 211 | 0 / 0 | 9.1 MiB |
| Peak (`srv=0-3`, `cli=0-3`) | `h1_baseline_p16` | 8,716,563 | 8,827,095 | 241 / 427 | 0 / 0 | 9.4 MiB |
| Peak (`srv=0-3`, `cli=0-3`) | `h1_baseline_p64` | 11,993,405 | 11,903,397 | 656 / 1,199 | 0 / 0 | 10.2 MiB |

*(Note: `DEFER_TASKRUN` alone gave +50.4% at isolated `p=16` over plain `io_uring`, while `SEND_ZC` dropped throughput -39% due to loopback `ZC_COPIED`. See sibling `REPORT.md` for full ablations and caveats.)*

## Ready Profiles & Optional Future Additions

Currently subscribed in `meta.json`: `["baseline", "limited-conn", "async"]`.

Optional future additions (not currently subscribed in `meta.json`):
1. **`POST /json?k=` dynamic JSON array reversal/rotation** (for `json`, passing `validate-json.py` / JSONTestSuite).
2. **Port `8081` TLS 1.3 listener** loading `/certs/server.{crt,key}` and `/data/dataset.json` (for `json-tls`, `static-tls`, and `8gbit`).
3. **`connections-1m` slim 16B hot-slot slab** (`experiments/ootb_shortlived/con1m_layout.h`) with raised `RLIMIT_NOFILE`.
4. **Live `docker build` + `./scripts/validate.sh hyperblood`** run on a Docker-enabled host (no Docker daemon was used inside this VM).

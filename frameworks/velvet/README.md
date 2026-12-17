# velvet

Bare-metal formally proved Velvet (`.vlv`) HTTP/1.1 engine for [HttpArena](https://http-arena.com/).

## Architecture
- **Engine:** Raw Linux `io_uring` (`IORING_SETUP_COOP_TASKRUN | IORING_SETUP_SINGLE_ISSUER | IORING_SETUP_DEFER_TASKRUN`) with sparse direct fixed file table (`IORING_REGISTER_FILES2 | IORING_RSRC_REGISTER_SPARSE`, 1,024 direct slots/worker = 65,536 across 64 cores), registered ring FD (`IORING_REGISTER_RING_FDS` / `IORING_ENTER_REGISTERED_RING`), multishot direct `ACCEPT` (`IORING_FILE_INDEX_ALLOC`), kernel-mapped provided buffer ring (`IORING_REGISTER_PBUF_RING | IOU_PBUF_RING_MMAP`, 256 × 2 KB shared buffers/worker) + `IORING_RECV_MULTISHOT` (**1 SQE per keep-alive request**), `IOSQE_CQE_SKIP_SUCCESS` fixed-file `SEND`, ring-native `IORING_OP_TIMEOUT` for `GET /delay/{ms}`, and hardlinked `SHUT_WR` + direct `CLOSE`.
- **Memory & Cache Layout:** Single L1-hot per-worker parse scratch (`4 KB`), L2-resident per-slot TX slabs (`1,024 × 128 B = 128 KB/worker`, demand-paged so only active slots fault in), and demand-paged fragment/pipeline pools.
- **Concurrency & CPU Pinning:** Raises `RLIMIT_NOFILE` to `1,048,576`, queries `sched_getaffinity(0, 16, &mask)` at startup to read the container's exact allowed CPU set (including non-contiguous sets such as `0-31,64-95`), forks one shared-nothing `SO_REUSEPORT` worker per allowed CPU, and pins each worker 1:1 with `sched_setaffinity`.
- **Sockets:** `SO_REUSEADDR`, `SO_REUSEPORT`, `TCP_NODELAY`, `listen(..., 4096)` on `0.0.0.0:8080`.
- **Parser:** Hand-written incremental HTTP/1.1 parser supporting arbitrary TCP byte fragmentation, case-insensitive headers (`Content-Length`, `Transfer-Encoding: chunked`, `Connection: close`), multi-chunk hex decoding, arbitrary signed `i64` query parameters, keep-alive, and pipelining — zero inner calls and zero hardware `div` instructions on the hot path.
- **Runtime:** ~29 KB static zero-libc `x86_64` ELF64 binary running directly on `FROM scratch` (compiled from `server.vlv` using the pinned self-hosted Stage 7 Velvet `v0.3.0` toolchain).

## Supported Profiles
- `baseline` — `GET` / `POST` (`Content-Length` & `Transfer-Encoding: chunked`) `/baseline11`
- `limited-conn` — same `/baseline11` endpoint under 10 req/conn churn
- `async` — non-blocking ring-native `GET /delay/{ms}` via `IORING_OP_TIMEOUT`
- `latency-1m` — fixed 1M req/s `/baseline11`
- `latency-10k` — fixed 10K req/s `/baseline11`

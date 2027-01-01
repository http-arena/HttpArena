# PACE

This entry uses the public C++20 APIs of [PACE 1.5.0 development snapshot (5e225534)](https://github.com/TabNahida/PACE/commit/5e2255342dcc5d121af2c1af5cb8332acb2932c8). PACE implements HTTP, the TLS handshake and record layer, and QUIC. AWS-LC 5.12.0 supplies cryptographic primitives through its static libcrypto. The Dockerfile verifies the PACE, AWS-LC and yyjson archives and builds the server without modifying the library.

## Build and runtime settings

- The build disables cross-request parsing caches (`--http_request_cache=n`) and uses the balanced resource profile to limit per-connection memory at high concurrency. Clang uses native code generation, ThinLTO and profile-guided optimization for the server and PACE. Pass `--build-arg PGO=0` for the same build without profiling.
- The default build runs an instrumented server on a private loopback interface with one CPU and epoll, so training works without io_uring in a container builder. The client generates its own files, dataset and temporary certificate. It checks HTTP/1.1 pipelines, HTTP/2 with and without TLS, HTTP/3, gRPC and WebSockets. Only the stripped, optimized server is copied from the build stage.
- One worker runs on each CPU in the process affinity mask. The worker startup callback pins each thread to its assigned CPU to keep its I/O context and dataset local. Linux prefers io_uring and can fall back to epoll.
- Set `PACE_ARENA_RECLAIM=1` to ask mimalloc to return unused pages after a worker drains its caches. This is opt-in because the next burst may incur page faults. It is off in the submitted configuration.
- TCP listeners use an 8192-entry backlog to absorb connection bursts. The plaintext listeners enable the library's idle HTTP/1 connection redistribution so long-lived connections can move away from a busy worker.
- The server sets the per-connection request limit to the largest representable value to keep busy connections open for the full run. The HTTP/3 listener enables initial QUIC connection balancing across workers when supported by the kernel. The HTTP/3 concurrent stream and handler limits follow the transport's initial bidirectional stream allowance. Clients select the dedicated QUIC port directly, so the server omits Alt-Svc.
- WebSocket echo uses batches of up to 16 complete messages. It replies as soon as a batch is available and preserves message boundaries.

## Request handling

The server loads the mounted dataset as values on each worker. For every items request it recomputes the totals and selection, serializes them with yyjson and uses ISA-L level 2 when the client negotiates gzip. POST requests transform the supplied JSON. Unary gRPC uses generated Protobuf Lite messages and HTTP/2 trailers.

Static requests use PACE's `gateway::static_files` with revalidation and shared immutable bodies. The library fills the cache on demand, up to 256 entries and 32 MiB, to avoid repeatedly allocating and copying the same files. The handler uses synchronous file lookups. Every cache hit checks the file metadata. A new request can immediately observe a replacement or deletion. The handler combines all Accept-Encoding field lines, respects explicit identity weights and tries acceptable precompressed siblings in preference order. Byte ranges and validators apply to the selected representation. Request identity for offsets into the original file. Static files and the JSON items endpoint return 406 when no available coding is acceptable. No file contents are preloaded by the entry.

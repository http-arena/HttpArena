# wastnet — HttpArena entry

wastnet on its own zero-dependency Java NIO engine: four listeners (8080 / 8081 TLS / 8082 h2c /
8443 TLS) share one `AnnotationRouterHandler`. The framework's own source stays exactly as
released — everything below is entry-side configuration.

## Non-default settings

Everything that departs from the framework or JDK defaults, per listener:

- **SO_REUSEPORT** (`NioConfig.soReusePort(true)`) on all four listeners — see below.
- **GZIP** (`HttpOptions.GZIP`) on :8080 only — the json-comp profile needs response compression.
- **`watchEnabled(true)`** on the `/static` resource route — static files are served via
  `HttpResourceRoute` with a WatchService instead of per-request stat calls.
- **Conscrypt TLS provider** — see below.

The execution model needs no configuration: handlers run inline on the worker thread and deferred
tasks are dispatched on the worker by the framework's defaults (the same IO-thread model as Netty,
Vert.x and Undertow core, where blocking work must go through the async API).

## SO_REUSEPORT

Every listener enables `SO_REUSEPORT` (`NioConfig.soReusePort(true)`): each worker thread owns its
own listening socket and accepts inline (`ChannelWorker.registerAcceptedInline`), so the kernel
spreads incoming connections across workers and there is no cross-thread accept handoff. This is
the standard multi-acceptor production pattern (nginx `reuseport`, Vert.x's per-core listeners),
applied identically to every port and every request — there is no benchmark-specific path.

## TLS through Conscrypt (BoringSSL)

TLS profiles run on Conscrypt — a BoringSSL-backed JSSE provider, the same native crypto other
Java entries reach via netty-tcnative (Vert.x, Armeria, tinystruct). `Main` registers it at the
top of the Security-provider order at startup, so the framework's own
`SSLContext.getInstance("TLS")` call inside `PEMSSLContextFactory` resolves to it; the framework's
source and dependency list are untouched, the provider lives only in this entry's classpath
(`conscrypt-openjdk-uber` in `pom.xml`). If the platform cannot load the native library (unusual
architecture or libc), the entry logs a warning and continues on the JDK TLS provider instead of
refusing to start.

Motivation: on low-core arm64 hardware the JDK record layer costs several times more CPU per byte
than BoringSSL. The json-tls Standard rules list BoringSSL among the expected stacks, and other
standard Java entries ship the same class of native TLS via netty-tcnative; certificates still
come from the `/certs` mount in every mode.

## Running

    java -jar app.jar    # BoringSSL-backed records and handshake, all four listeners

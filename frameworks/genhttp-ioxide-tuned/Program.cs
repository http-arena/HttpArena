using System.Net;
using System.Security.Authentication;

using genhttp;
using genhttp.Infrastructure;

using GenHTTP.Api.Infrastructure;

using GenHTTP.Engine.Ioxide;

using ioxide;
using Microsoft.Extensions.Logging.Abstractions;

// Reactor count follows the available CPUs (api-4 / api-16 control this via cpuset pinning);
// override with IOXIDE_REACTORS.
var reactors = int.TryParse(Environment.GetEnvironmentVariable("IOXIDE_REACTORS"), out var rc) ? rc : Environment.ProcessorCount;

// Postgres (async-db) is per-reactor: its pool is opened on each reactor's own thread.
Postgres.Configure(reactors);

Action<Reactor>? onReactorStart = Postgres.Enabled ? Postgres.Start : null;

// The engine buffers a whole response in one write slab; static assets can exceed the 16 KB default.
// Size the slab above the largest asset (plus GenHTTP's 64 KB file-copy buffer) - only when static is
// mounted, so the high-connection profiles keep the small per-connection buffer.
int? writeSlab = null;
var staticRoot = Environment.GetEnvironmentVariable("IOXIDE_STATIC") ?? "/data/static";
if (Directory.Exists(staticRoot))
{
    long largest = 0;
    foreach (var file in Directory.EnumerateFiles(staticRoot, "*", SearchOption.AllDirectories))
    {
        largest = Math.Max(largest, new FileInfo(file).Length);
    }
    writeSlab = (int)largest + 128 * 1024;
}

// The harness mounts a certificate pair; without it only the plaintext listeners come up.
// kTLS is TLS 1.3 only, so the floor is 1.3 - with or without it, to serve the same protocol everywhere.
var tlsFloor = SslProtocols.Tls13;

var certPath = Environment.GetEnvironmentVariable("TLS_CERT") ?? "/certs/server.crt";
var keyPath = Environment.GetEnvironmentVariable("TLS_KEY") ?? "/certs/server.key";
var hasCert = File.Exists(certPath) && File.Exists(keyPath);

// Kernel TLS for sending needs the kernel's tls module, which a container cannot load itself, and the
// engine does not start without it. Where it is missing, BoringSSL encrypts in userspace.
const string ulpFile = "/proc/sys/net/ipv4/tcp_available_ulp";
var kernelTls = File.Exists(ulpFile) && File.ReadAllText(ulpFile).Split((char[]?)null).Contains("tls");

if (hasCert)
{
    Console.WriteLine(kernelTls ? "TLS: kernel (kTLS TX)" : "TLS: userspace, as the kernel's tls module is not loaded");
}

var options = new EngineOptions
{
    Reactor = new ReactorOptions
    {
        ReactorCount = reactors,
    },
    Tcp = new TcpTransportOptions
    {
        WriteSlabSize = writeSlab ?? new TcpTransportOptions().WriteSlabSize,

        TxKernelTls = kernelTls,

        // A client that sends nothing for 10 s, between requests or within one, is let go, and so is one that
        // stops reading once a flush has waited 10 s. The held-connection profiles send every 4 s.
        ReadTimeoutMs = 10_000,
        SendTimeoutMs = 10_000,

        // A busy reactor hands connections to an idle one. Loads are compared every 750 ms, as a profile's
        // load settles within seconds rather than the minute ioxide's default waits.
        Rebalance = true,
        RebalanceIntervalMs = 750,
    },
};

// Compression is attached per route in Project.cs, not to the host.
var host = Host.Create(onReactorStart: onReactorStart, options: options)
               .Logging(NullLoggerFactory.Instance, false)
               .Handler(Project.Create());

//   :8080  HTTP/1.1 plaintext          baseline, limited-conn, async, json-comp, async-db, ws
//   :8082  HTTP/1.1 + HTTP/2 cleartext baseline-h2c, json-h2c - the preface decides which
host.Bind(IPAddress.Any, 8080, HttpProtocols.Http1);
host.Bind(IPAddress.Any, 8082, HttpProtocols.Http1AndHttp2);

if (hasCert)
{
    // The engine terminates TLS itself, so the certificate is named as files -
    // which is also the only form HTTP/3 takes, ngtcp2 loading PEM by path.
    var certificate = new FileCertificateProvider(certPath, keyPath);

    //   :8081  HTTP/1.1 over TLS                 json-tls, static-tls, 8gbit
    //   :8443  HTTP/1.1 + HTTP/2 over TCP,       baseline-h2, static-h2 (ALPN picks h2)
    //          and HTTP/3 over QUIC on the       baseline-h3, static-h3
    //          same port number
    host.Bind(IPAddress.Any, 8081, certificate, sslProtocols: tlsFloor, httpProtocols: HttpProtocols.Http1);
    host.Bind(IPAddress.Any, 8443, certificate, sslProtocols: tlsFloor, httpProtocols: HttpProtocols.All);
}

// Not zero if the server failed to start
return await host.RunAsync();

using System.Buffers.Text;
using System.Net;
using System.Net.Sockets;
using GenHTTP.Api.Ioxide;
using GenHTTP.Engine.Ioxide;

using ioxide;
using ioxide.pg;

namespace genhttp.Infrastructure;

/// <summary>
/// Postgres wiring for the async-db profile. The pool is per-reactor and ring-native —
/// started in each reactor's OnStart (via the engine's onReactorStart hook) and resolved from a
/// handler with <see cref="Pool" />. Rows arrive as UTF-8 text fields and are mapped into the shared
/// model types, so GenHTTP's serializer renders the JSON rather than a hand-rolled writer.
/// </summary>
public static class Postgres
{
    public const string Columns = "id, name, category, price, quantity, active, tags, rating_score, rating_count";

    public static PgOptions? Options { get; private set; }

    public static bool Enabled => Options is not null;

    public static PgPool Pool => IoxideReactor.Current.GetService<PgPool>();

    public static void Configure(int reactors)
    {
        var url = Environment.GetEnvironmentVariable("DATABASE_URL");
        if (string.IsNullOrEmpty(url))
        {
            Options = null;
            return;
        }

        var uri = new Uri(url);
        var userInfo = uri.UserInfo.Split(':', 2);
        var maxConn = int.TryParse(Environment.GetEnvironmentVariable("DATABASE_MAX_CONN"), out var mc) ? mc : 256;

        Options = new PgOptions
        {
            Host = ResolveIPv4(uri.Host),
            Port = (ushort)(uri.Port > 0 ? uri.Port : 5432),
            User = userInfo[0],
            Password = userInfo.Length > 1 ? userInfo[1] : null,
            Database = uri.AbsolutePath.TrimStart('/'),
            PoolSize = Math.Clamp(maxConn / Math.Max(reactors, 1), 1, 8),
        };
    }

    // onReactorStart: start the ring-native pool on this reactor.
    public static void Start(Reactor reactor) => PgPool.Start(reactor, Options!);

    public static int ParseInt(ReadOnlySpan<byte> s) => Utf8Parser.TryParse(s, out int v, out _) ? v : 0;

    private static string ResolveIPv4(string host)
    {
        if (IPAddress.TryParse(host, out _))
        {
            return host;
        }

        foreach (var addr in Dns.GetHostAddresses(host))
        {
            if (addr.AddressFamily == AddressFamily.InterNetwork)
            {
                return addr.ToString();
            }
        }

        return host;
    }
}

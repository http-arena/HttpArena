using GenHTTP.Api.Content;
using GenHTTP.Api.Infrastructure;
using GenHTTP.Api.Protocol;

namespace genhttp.Infrastructure;

/// <summary>
/// Runs every request's handler chain on the .NET thread pool, whose threads steal work from
/// each other, instead of inline on the reactor that owns the connection. The engine switches
/// back to that reactor to write the response (Http1Driver awaits a ReactorSwitch after the
/// handler), so only the handlers move: a long one holds a pool thread, not the reactor and
/// every other connection on it.
/// </summary>
/// <remarks>
/// An experiment for uneven-cost. Handlers that take a reactor's own resources
/// (<c>IoxideReactor.Current</c>: the Postgres pool, the delay timers) find none on a pool thread.
/// </remarks>
public sealed class ThreadPoolDispatch(IHandler content) : IConcern
{
    public IHandler Content { get; } = content;

    public ValueTask PrepareAsync(IServer server) => Content.PrepareAsync(server);

    public ValueTask<IResponse?> HandleAsync(IRequest request)
        => new(Task.Run(() => Content.HandleAsync(request).AsTask()));
}

public sealed class ThreadPoolDispatchBuilder : IConcernBuilder
{
    public IConcern Build(IHandler content) => new ThreadPoolDispatch(content);
}

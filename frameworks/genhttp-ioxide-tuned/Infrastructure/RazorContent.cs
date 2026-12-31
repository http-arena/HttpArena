using System.IO.Pipelines;

using GenHTTP.Api.Protocol;

using RazorSlices;

namespace genhttp.Infrastructure;

/// <summary>
/// Renders a Razor template straight into the response, without holding the page in memory first.
/// </summary>
public sealed class RazorContent(RazorSlice template) : IResponseContent
{

    // Not known before the template is rendered
    public ulong? Length => null;

    public ContentType? Type => ContentType.TextHtml;

    public ReadOnlyMemory<byte>? Encoding => null;

    public ValueTask<ulong?> CalculateChecksumAsync() => new((ulong?)null);

    public async ValueTask WriteAsync(IResponseSink sink)
    {
        using (template)
        {
            await template.RenderAsync(new SinkWriter(sink));
        }
    }

    // RazorSlices writes to a PipeWriter, GenHTTP provides a buffer writer: this passes one on to the other
    private sealed class SinkWriter(IResponseSink sink) : PipeWriter
    {

        public override Memory<byte> GetMemory(int sizeHint = 0) => sink.Writer.GetMemory(sizeHint);

        public override Span<byte> GetSpan(int sizeHint = 0) => sink.Writer.GetSpan(sizeHint);

        public override void Advance(int bytes) => sink.Writer.Advance(bytes);

        public override async ValueTask<FlushResult> FlushAsync(CancellationToken cancellationToken = default)
        {
            await sink.FlushAsync(cancellationToken);
            return new FlushResult(false, false);
        }

        public override void CancelPendingFlush() { }

        // The engine ends the response
        public override void Complete(Exception? exception = null) { }

    }

}

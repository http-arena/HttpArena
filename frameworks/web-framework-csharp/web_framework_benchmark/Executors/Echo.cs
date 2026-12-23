namespace Executors;

using Framework;
using Framework.Utility;

public class Echo : StatefulExecutor
{
	private const int THRESHOLD_SIZE = 102400;

	private List<byte> data = [];

	// POST /echo returns the request body back verbatim.
	//
	// GetHttpBody() is the whole body regardless of framing, so a chunked
	// request works without a Content-Length to size it from.
	public override void DoPost(HttpRequest request, HttpResponse response)
	{
		IDictionary<string, string> headers = request.GetHeaders();

		if (headers.ContainsKey("Transfer-Encoding"))
		{
			List<byte> chunkData = [];

			foreach (var chunk in request.GetChunks())
			{
				chunkData.AddRange(chunk);
			}

			if (chunkData.Count != 0)
			{
				response.SetBody([.. chunkData]);
			}
			else
			{
				response.AddHeader("Content-Length", "0");
				response.SetResponseCode(ResponseCodes.Ok);
			}
		}
		else if (headers.TryGetValue("Content-Length", out string? contentLengthHeader))
		{
			int contentLength = int.Parse(contentLengthHeader);

			if (contentLength >= THRESHOLD_SIZE)
			{
				var (data, isLast) = request.GetLargeData();

				this.data.AddRange(data);

				if (isLast)
				{
					response.SetBody([.. this.data]);

					this.data = [];
				}
			}
			else if (request.GetHttpBody().Length != 0)
			{
				response.SetBody(request.GetHttpBody<byte[]>());
			}
			else
			{
				response.AddHeader("Content-Length", "0");
				response.SetResponseCode(ResponseCodes.Ok);
			}
		}
		else
		{
			response.AddHeader("Content-Length", "0");
			response.SetResponseCode(ResponseCodes.Ok);
		}

		response.AddHeader("Content-Type", "application/octet-stream");
	}
}

namespace Executors;

using Framework;

public class Async : StatefulExecutor
{
	private DateTime start;
	private TimeSpan duration;
	private bool initialized;

	public Async()
	{
		initialized = false;
	}

	public override void DoGet(HttpRequest request, HttpResponse response)
	{
		if (!initialized)
		{
			start = DateTime.Now;
			duration = TimeSpan.FromMilliseconds(request.GetRouteParameter<int>("ms"));

			initialized = true;
		}

		if (DateTime.Now - start >= duration)
		{
			request.SetRequestState(RequestState.Complete);

			response.AddHeader("Content-Type", "text/plain");
			response.SetBody($"{duration.Milliseconds}");
		}
		else
		{
			request.SetRequestState(RequestState.inProgress);
		}
	}
}

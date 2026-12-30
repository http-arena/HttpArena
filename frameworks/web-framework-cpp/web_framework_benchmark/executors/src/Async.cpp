#include "Async.hpp"

namespace executors
{
	Async::Async() :
		initialized(false)
	{

	}

	void Async::doGet(framework::HttpRequest& request, framework::HttpResponse& response)
	{
		if (!initialized)
		{
			start = std::chrono::steady_clock::now();
			duration = std::chrono::milliseconds(request.getRouteParameter<int64_t>("ms"));

			initialized = true;
		}

		if (std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - start) >= duration)
		{
			request.setRequestState(framework::RequestState::complete);

			response.addHeader("Content-Type", "text/plain");
			response.setBody(std::to_string(duration.count()));
		}
		else
		{
			request.setRequestState(framework::RequestState::inProgress);
		}
	}

	DEFINE_EXECUTOR(Async);
}

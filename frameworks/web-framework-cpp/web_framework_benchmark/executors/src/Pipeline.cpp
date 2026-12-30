#include "Pipeline.hpp"

namespace executors
{
	void Pipeline::doGet(framework::HttpRequest& request, framework::HttpResponse& response)
	{
		response.setBody("ok");
	}

	DEFINE_EXECUTOR(Pipeline);
}

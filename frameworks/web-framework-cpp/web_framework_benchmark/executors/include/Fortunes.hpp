#pragma once

#include <Executors/HeavyOperationStatelessExecutor.hpp>

namespace executors
{
	class Fortunes : public framework::HeavyOperationStatelessExecutor
	{
	private:
		void init(const framework::utility::ExecutorSettings& settings) override;

		void doGet(framework::HttpRequest& request, framework::HttpResponse& response) override;
	};
}

#pragma once

#include <Executors/HeavyOperationStatelessExecutor.hpp>

namespace executors
{
	class AsyncDb : public framework::HeavyOperationStatelessExecutor
	{
	private:
		bool constructDatabase;

	public:
		void init(const framework::utility::ExecutorSettings& settings) override;

		void doGet(framework::HttpRequest& request, framework::HttpResponse& response) override;
	};
}

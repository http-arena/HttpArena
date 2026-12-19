#pragma once

#include <Executors/StatefulExecutor.hpp>

#include <chrono>

namespace executors
{
	class Async : public framework::StatefulExecutor
	{
	private:
		std::chrono::steady_clock::time_point start;
		std::chrono::milliseconds duration;
		bool initialized;

	public:
		Async();

		void doGet(framework::HttpRequest& request, framework::HttpResponse& response) override;
	};
}

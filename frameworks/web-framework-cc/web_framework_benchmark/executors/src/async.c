#include <executors/executor.h>

#include <http_request.h>

#include <time.h>

#ifdef __LINUX__
typedef struct async
{
	struct timespec start;
	int64_t duration;
	bool initialized;
} async_t;
#else
typedef struct async
{
	int64_t duration;
	clock_t start;
	bool initialized;
} async_t;
#endif

DEFINE_EXECUTOR(async_t, STATEFUL_EXECUTOR)

DEFINE_EXECUTOR_INIT(async_t)
{
	async_t* self = (async_t*)executor;

	self->initialized = false;
}

DEFINE_EXECUTOR_METHOD(async_t, GET_METHOD, request, response)
{
	async_t* self = (async_t*)executor;
	bool finish = false;

	if (!self->initialized)
	{
		wf_get_route_integer_parameter(request, "ms", &self->duration);

#ifdef __LINUX__
		clock_gettime(CLOCK_MONOTONIC, &self->start);
#else
		self->start = clock();
#endif

		self->initialized = true;
	}
	else
	{
#ifdef __LINUX__
		struct timespec now;

		clock_gettime(CLOCK_MONOTONIC, &now);

		finish = ((now.tv_sec - self->start.tv_sec) * 1000L + (now.tv_nsec - self->start.tv_nsec) / 1000000L) >= self->duration;
#else
		clock_t now = clock();

		finish = (((double)(now - self->start) / CLOCKS_PER_SEC) * 1000.0) >= self->duration;
#endif
	}

	if (finish)
	{
		char buffer[128];

		memset(buffer, 0, sizeof(buffer));

		int size = snprintf(buffer, sizeof(buffer), "%d", (int)self->duration);

		wf_set_request_state(request, complete);

		wf_set_body(response, buffer, size);
	}
	else
	{
		wf_set_request_state(request, in_progress);
	}
}

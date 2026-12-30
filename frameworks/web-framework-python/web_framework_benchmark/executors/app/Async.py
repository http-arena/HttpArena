import time

from web_framework_api import *


class Async(StatefulExecutor):
    def __init__(self):
        super().__init__()

        self._start: float = 0.0
        self._duration: int = 0
        self._initialized = False

    def do_get(self, request: HttpRequest, response: HttpResponse) -> None:
        if not self._initialized:
            self._start = time.monotonic_ns()
            self._duration = request.get_int_route_parameter("ms")

            self._initialized = True

        if (time.monotonic_ns() - self._start) // 1_000_000 >= self._duration:
            request.set_request_state(RequestState.COMPLETE)

            response.add_header("Content-Type", "text/plain")
            response.set_body(f"{self._duration}")
        else:
            request.set_request_state(RequestState.IN_PROGRESS)

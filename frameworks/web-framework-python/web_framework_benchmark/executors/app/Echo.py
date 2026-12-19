from web_framework_api import *


class Echo(StatefulExecutor):
    """POST /echo returns the request body back verbatim."""

    _THRESHOLD_SIZE = 102_400

    def __init__(self):
        super().__init__()

        self._buffer = bytes()

    def do_post(self, request, response):
        # get_body_as_bytes() is the whole body regardless of framing, so a
        # chunked request works without a Content-Length to size it from.

        headers = request.get_headers()

        if "Transfer-Encoding" in headers:
            data = bytes()

            for chunk in request.get_chunks_as_bytes():
                data += chunk

            if len(data) != 0:
                response.set_body(data)
            else:
                response.add_header("Content-Length", "0")
                response.set_response_code(ResponseCodes.OK)
        elif "Content-Length" in headers:
            content_length = int(request.get_headers()["Content-Length"])

            if content_length >= Echo._THRESHOLD_SIZE:
                data, last = request.get_large_data()

                self._buffer += data

                if last:
                    response.set_body(self._buffer)

                    self._buffer = bytes()
            elif len(request.get_body_as_bytes()) != 0:
                response.set_body(request.get_body_as_bytes())
            else:
                response.add_header("Content-Length", "0")
                response.set_response_code(ResponseCodes.OK)
        else:
            response.add_header("Content-Length", "0")
            response.set_response_code(ResponseCodes.OK)

        response.add_header("Content-Type", "application/octet-stream")

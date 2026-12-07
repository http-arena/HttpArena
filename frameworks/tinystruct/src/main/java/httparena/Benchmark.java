package httparena;

import org.tinystruct.AbstractApplication;
import org.tinystruct.http.Header;
import org.tinystruct.http.Request;
import org.tinystruct.http.Response;
import org.tinystruct.system.annotation.Action;

/**
 * HttpArena endpoints, served by tinystruct's Netty module (tinystruct-netty-http-server).
 * <p>
 * Every route is a plain {@code @Action}; the framework injects the {@link Request} and
 * {@link Response}. The actions have no {@code mode}, so the same code also runs from the CLI:
 * {@code bin/dispatcher pipeline}.
 * <p>
 * There is no {@code /delay} endpoint: tinystruct actions are synchronous and the Netty module runs
 * them on the event loop, where a sleep would stall every connection on that loop.
 */
public class Benchmark extends AbstractApplication {

    private static final String TEXT_PLAIN = "text/plain; charset=UTF-8";

    @Override
    public void init() {
        this.setTemplateRequired(false);
    }

    @Override
    public String version() {
        return "1.0.0";
    }

    /**
     * Sum of every query parameter that parses as an integer, plus the request body when it is
     * one. Handles GET and POST, with a Content-Length or a chunked body.
     */
    @Action(value = "baseline11", description = "Sum of the integer query parameters and the body")
    public String baseline(Request<?, ?> request, Response<?, ?> response) {
        long total = 0;
        for (String name : request.parameterNames()) {
            total += parseOrZero(request.getParameter(name));
        }
        total += parseOrZero(request.body());

        response.addHeader(Header.CONTENT_TYPE.name(), TEXT_PLAIN);
        return Long.toString(total);
    }

    @Action(value = "pipeline", description = "Fixed response for the pipelining profile")
    public String pipeline(Response<?, ?> response) {
        if (response != null) { // null when run from the CLI
            response.addHeader(Header.CONTENT_TYPE.name(), TEXT_PLAIN);
        }
        return "ok";
    }

    private static long parseOrZero(String value) {
        if (value == null || value.isEmpty()) {
            return 0;
        }
        try {
            return Long.parseLong(value.trim());
        } catch (NumberFormatException e) {
            return 0;
        }
    }
}

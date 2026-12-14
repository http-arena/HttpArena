package httparena;

import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.InvalidPathException;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import org.tinystruct.AbstractApplication;
import org.tinystruct.ApplicationException;
import org.tinystruct.data.component.Builder;
import org.tinystruct.data.component.Builders;
import org.tinystruct.http.Header;
import org.tinystruct.http.Request;
import org.tinystruct.http.RequestBuilder;
import org.tinystruct.http.Response;
import org.tinystruct.http.ResponseBuilder;
import org.tinystruct.system.annotation.Action;

/**
 * HttpArena endpoints, served by tinystruct's Netty module (tinystruct-netty-http-server).
 * <p>
 * Every route is a plain {@code @Action}; the framework injects the {@link Request} and
 * {@link Response}. The actions have no {@code mode}, so the same code also runs from the CLI:
 * {@code bin/dispatcher pipeline}, {@code bin/dispatcher baseline11}, {@code bin/dispatcher json/5}.
 * <p>
 * Endpoints:
 * <ul>
 *   <li>{@code /baseline11} - sum of integer query parameters and body (GET/POST, Content-Length or chunked)</li>
 *   <li>{@code /pipeline} - fixed {@code ok} response for HTTP/1.1 pipelining</li>
 *   <li>{@code /json/{count}?m=N} - first {@code count} items from {@code dataset.json} with computed totals (compressed by the server with br or gzip when {@code Accept-Encoding} allows it)</li>
 *   <li>{@code /echo} - byte-exact echo of the POST request body (Content-Length or chunked)</li>
 *   <li>{@code /delay/{ms}} - waits {@code ms} milliseconds non-blockingly on the Netty event loop and echoes {@code ms}</li>
 *   <li>{@code /static/{name}} - serves files from {@code /data/static} directly from disk with optional pre-compressed {@code .gz}/{@code .br} twins</li>
 * </ul>
 * <p>
 * {@code /delay/{ms}} schedules completion on the channel's Netty {@code EventLoop} via
 * {@link ResponseBuilder#executor()} and returns a {@link CompletableFuture}, avoiding per-request
 * thread allocation and cross-thread wakeups.
 */
public class Benchmark extends AbstractApplication {

    private static final String TEXT_PLAIN = "text/plain; charset=UTF-8";
    private static final String TEXT_HTML = "text/html; charset=UTF-8";
    private static final String APPLICATION_JSON = "application/json; charset=UTF-8";
    private static final String APPLICATION_OCTET_STREAM = "application/octet-stream";
    private static final String DEFAULT_DATASET_PATH = "/data/dataset.json";
    private static final String DEFAULT_STATIC_DIR = "/data/static";

    private record Item(
            int id,
            String name,
            String category,
            int price,
            int quantity,
            boolean active,
            String[] tags,
            int ratingScore,
            int ratingCount) {}

    private volatile List<Item> dataset = Collections.emptyList();
    private volatile Path staticDir = Path.of(DEFAULT_STATIC_DIR).toAbsolutePath().normalize();

    @Override
    public void init() {
        this.setTemplateRequired(false);
        // Stateless: no per-request or per-user state in fields (dataset is read-only after init),
        // so every request can run on this instance instead of a per-session clone. With
        // StatelessSessionRepository each request has a new session id, so cloning would
        // otherwise create and cache a new instance per request.
        this.setSharedInstance(true);
        this.dataset = loadDataset();
        this.staticDir = resolveStaticDir();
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
        if (request != null) {
            String[] names = request.parameterNames();
            if (names != null) {
                for (String name : names) {
                    total += parseOrDefault(request.getParameter(name), 0L);
                }
            }
            total += parseOrDefault(request.body(), 0L);
        }

        if (response != null) { // null when run from the CLI
            response.addHeader(Header.CONTENT_TYPE.name(), TEXT_PLAIN);
        }
        return Long.toString(total);
    }

    @Action(value = "pipeline", description = "Fixed response for the pipelining profile")
    public String pipeline(Response<?, ?> response) {
        if (response != null) { // null when run from the CLI
            response.addHeader(Header.CONTENT_TYPE.name(), TEXT_PLAIN);
        }
        return "ok";
    }

    /**
     * Return the first {@code count} items from {@code dataset.json} with
     * {@code total = price * quantity * m} serialized per request via {@link Builder}/{@link Builders}.
     * The server's response compression ({@code server.compression.enabled}) encodes it with br,
     * or gzip, according to the request's {@code Accept-Encoding}.
     */
    @Action(value = "json", description = "Return the first count items from dataset.json with computed totals")
    public String json(int count, Request<?, ?> request, Response<?, ?> response) {
        long m = parseOrDefault(request != null ? request.getParameter("m") : null, 1L);
        List<Item> items = this.dataset;
        int n = Math.max(0, Math.min(count, items.size()));

        Builders outItems = new Builders();
        for (int i = 0; i < n; i++) {
            Item item = items.get(i);
            Builder rating = new Builder();
            rating.put("score", item.ratingScore());
            rating.put("count", item.ratingCount());

            Builder entry = new Builder();
            entry.put("id", item.id());
            entry.put("name", item.name());
            entry.put("category", item.category());
            entry.put("price", item.price());
            entry.put("quantity", item.quantity());
            entry.put("active", item.active());
            entry.put("tags", item.tags());
            entry.put("rating", rating);
            entry.put("total", (long) item.price() * item.quantity() * m);
            outItems.add(entry);
        }

        Builder out = new Builder();
        out.put("items", outItems);
        out.put("count", n);

        if (response != null) { // null when run from the CLI
            response.addHeader(Header.CONTENT_TYPE.name(), APPLICATION_JSON);
        }
        return out.toString();
    }

    /**
     * Echo the raw request body byte-for-byte (Content-Length or chunked, including empty bodies).
     */
    @Action(value = "echo", description = "Echo the raw request body byte-for-byte")
    public byte[] echo(Request<?, ?> request, Response<?, ?> response) throws ApplicationException {
        byte[] body = new byte[0];
        // Request.stream() is tinystruct's body stream on every server; null when run from the CLI.
        if (request != null && request.stream() instanceof InputStream in) {
            try (in) {
                body = in.readAllBytes();
            } catch (IOException e) {
                ApplicationException badRequest = new ApplicationException("Cannot read the request body", 400);
                badRequest.initCause(e);
                throw badRequest;
            }
        }
        if (response != null) { // null when run from the CLI
            response.addHeader(Header.CONTENT_TYPE.name(), APPLICATION_OCTET_STREAM);
        }
        return body;
    }

    /**
     * Wait for {@code ms} milliseconds non-blockingly on the Netty event loop and return {@code ms}
     * as plain text. Falls back to {@link Thread#sleep(long)} when invoked from the CLI.
     */
    @Action(value = "delay", description = "Wait for ms milliseconds and echo ms")
    public Object delay(int ms, Response<?, ?> response) throws ApplicationException {
        if (response != null) { // null when run from the CLI
            response.addHeader(Header.CONTENT_TYPE.name(), TEXT_PLAIN);
        }
        String body = Integer.toString(ms);
        if (ms <= 0) {
            return body;
        }
        if (response instanceof ResponseBuilder rb && rb.executor() != null) {
            CompletableFuture<String> future = new CompletableFuture<>();
            rb.executor().schedule(() -> future.complete(body), ms, TimeUnit.MILLISECONDS);
            return future;
        }
        try {
            Thread.sleep(ms);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new ApplicationException("Delay interrupted", e);
        }
        return body;
    }

    /**
     * Serve a static file from {@code /data/static} (or {@code STATIC_DIR}) directly from disk on
     * every request so replaced files are immediately reflected. Uses pre-compressed {@code .gz} or
     * {@code .br} twins when present on disk and accepted by the client (preferring {@code .gz}).
     */
    @Action(value = "static", description = "Serve a file from /data/static with optional pre-compressed twin")
    public byte[] staticFile(String name, Request<?, ?> request, Response<?, ?> response) throws ApplicationException {
        // A NUL (from %00) would make Path.resolve throw and turn into a 500.
        if (name == null || name.isEmpty() || name.indexOf('/') >= 0 || name.indexOf('\\') >= 0
                || name.indexOf('\0') >= 0 || name.contains("..")) {
            throw new ApplicationException("Not found", 404);
        }
        Path base = this.staticDir;
        Path file;
        try {
            file = base.resolve(name).normalize();
        } catch (InvalidPathException e) {
            throw new ApplicationException("Not found", 404);
        }
        if (!file.startsWith(base) || !Files.isRegularFile(file)) {
            throw new ApplicationException("Not found", 404);
        }

        // gzip first, then br, whichever the client accepts and has a twin on disk.
        Path send = file;
        String encoding = null;
        String acceptEncoding = request instanceof RequestBuilder rb ? rb.header("Accept-Encoding") : null;
        if (acceptEncoding != null && !acceptEncoding.isEmpty()) {
            Path twin;
            if (acceptsEncoding(acceptEncoding, "gzip") && Files.isRegularFile(twin = base.resolve(name + ".gz"))) {
                send = twin;
                encoding = "gzip";
            } else if (acceptsEncoding(acceptEncoding, "br") && Files.isRegularFile(twin = base.resolve(name + ".br"))) {
                send = twin;
                encoding = "br";
            }
        }

        byte[] content;
        try {
            content = Files.readAllBytes(send);
        } catch (IOException e) {
            throw new ApplicationException("Not found", 404);
        }

        if (response != null) { // null when run from the CLI
            response.addHeader(Header.CONTENT_TYPE.name(), contentTypeFor(name));
            if (encoding != null) {
                response.addHeader("Content-Encoding", encoding);
            }
            // The body depends on Accept-Encoding, so caches must key on it.
            response.addHeader("Vary", "Accept-Encoding");
        }
        return content;
    }

    /**
     * Whether {@code ae} (an {@code Accept-Encoding} value) accepts {@code coding} or {@code *}
     * with a q-value above 0 (RFC 9110 section 12.5.3): {@code gzip;q=0} refuses gzip, and an
     * explicit entry wins over {@code *}. One index scan, no allocation: it runs per request.
     */
    private static boolean acceptsEncoding(String ae, String coding) {
        int len = ae.length();
        int clen = coding.length();
        boolean wildcard = false;
        int i = 0;
        while (i < len) {
            while (i < len && (ae.charAt(i) == ' ' || ae.charAt(i) == '\t' || ae.charAt(i) == ',')) i++;
            int tokStart = i;
            while (i < len && ae.charAt(i) != ',' && ae.charAt(i) != ';'
                    && ae.charAt(i) != ' ' && ae.charAt(i) != '\t') i++;
            int tokEnd = i;
            boolean zero = false;
            // parameters up to the next ',': only q matters
            while (i < len && ae.charAt(i) != ',') {
                char c = ae.charAt(i);
                if ((c == 'q' || c == 'Q') && i > 0 && (ae.charAt(i - 1) == ';' || ae.charAt(i - 1) == ' ')) {
                    int j = i + 1;
                    while (j < len && ae.charAt(j) == ' ') j++;
                    if (j < len && ae.charAt(j) == '=') {
                        j++;
                        while (j < len && ae.charAt(j) == ' ') j++;
                        zero = isZeroQ(ae, j, len);
                    }
                }
                i++;
            }
            int tlen = tokEnd - tokStart;
            if (tlen == clen && ae.regionMatches(true, tokStart, coding, 0, clen)) {
                return !zero;
            }
            if (tlen == 1 && ae.charAt(tokStart) == '*') {
                wildcard = !zero;
            }
        }
        return wildcard;
    }

    /** Whether the q-value starting at {@code j} is 0 ({@code 0}, {@code 0.}, {@code 0.000}). */
    private static boolean isZeroQ(String s, int j, int len) {
        if (j >= len || s.charAt(j) != '0') {
            return false;
        }
        j++;
        if (j < len && s.charAt(j) == '.') {
            j++;
            while (j < len && s.charAt(j) == '0') j++;
        }
        return j >= len || s.charAt(j) == ',' || s.charAt(j) == ';' || s.charAt(j) == ' ' || s.charAt(j) == '\t';
    }

    private static Path resolveStaticDir() {
        String configured = System.getProperty("static.dir");
        if (configured == null || configured.isEmpty()) {
            configured = System.getenv("STATIC_DIR");
        }
        return Path.of((configured != null && !configured.isEmpty()) ? configured : DEFAULT_STATIC_DIR)
                .toAbsolutePath()
                .normalize();
    }

    private static String contentTypeFor(String name) {
        int dot = name.lastIndexOf('.');
        if (dot < 0) {
            return APPLICATION_OCTET_STREAM;
        }
        return switch (name.substring(dot + 1).toLowerCase()) {
            case "css" -> "text/css";
            case "js" -> "application/javascript";
            case "html", "htm" -> TEXT_HTML;
            case "json" -> "application/json";
            case "svg" -> "image/svg+xml";
            case "webp" -> "image/webp";
            case "woff2" -> "font/woff2";
            case "txt" -> TEXT_PLAIN;
            default -> APPLICATION_OCTET_STREAM;
        };
    }

    private static List<Item> loadDataset() {
        String configured = System.getProperty("dataset.path");
        if (configured == null || configured.isEmpty()) {
            configured = System.getenv("DATASET_PATH");
        }
        Path path = Path.of((configured != null && !configured.isEmpty()) ? configured : DEFAULT_DATASET_PATH);
        if (!Files.isRegularFile(path)) {
            return Collections.emptyList();
        }
        try {
            String content = Files.readString(path, StandardCharsets.UTF_8);
            Builders raw = new Builders();
            raw.parse(content);
            List<Item> loaded = new ArrayList<>(raw.size());
            for (Builder b : raw) {
                String[] tags = extractTags(b.get("tags"));
                Builder rating = (Builder) b.get("rating");
                int ratingScore = rating != null ? toInt(rating.get("score")) : 0;
                int ratingCount = rating != null ? toInt(rating.get("count")) : 0;
                loaded.add(new Item(
                        toInt(b.get("id")),
                        String.valueOf(b.get("name")),
                        String.valueOf(b.get("category")),
                        toInt(b.get("price")),
                        toInt(b.get("quantity")),
                        Boolean.TRUE.equals(b.get("active")),
                        tags,
                        ratingScore,
                        ratingCount));
            }
            return Collections.unmodifiableList(loaded);
        } catch (IOException | ApplicationException e) {
            throw new IllegalStateException("Failed to load dataset from " + path, e);
        }
    }

    private static String[] extractTags(Object rawTags) {
        if (!(rawTags instanceof Builders tagBuilders)) {
            return new String[0];
        }
        String[] tags = new String[tagBuilders.size()];
        for (int i = 0; i < tagBuilders.size(); i++) {
            Builder t = tagBuilders.get(i);
            tags[i] = t.isSingleValue() ? String.valueOf(t.getValue()) : String.valueOf(t);
        }
        return tags;
    }

    private static int toInt(Object value) {
        if (value instanceof Number n) {
            return n.intValue();
        }
        if (value == null) {
            return 0;
        }
        return Integer.parseInt(String.valueOf(value).trim());
    }

    private static long parseOrDefault(String value, long defaultValue) {
        if (value == null || value.isEmpty()) {
            return defaultValue;
        }
        try {
            return Long.parseLong(value.trim());
        } catch (NumberFormatException e) {
            return defaultValue;
        }
    }
}

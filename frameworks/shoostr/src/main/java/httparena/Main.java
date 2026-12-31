package httparena;

import io.github.suppierk.shoostr.Options;
import io.github.suppierk.shoostr.Shoostr;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

/** Starts one Shoostr application per port, all of them serving the same endpoints. */
public final class Main {
  private static final Path DATASET = Path.of("/data/dataset.json");

  // POST /json takes documents of up to 1 MiB, Shoostr's default limit both ways. Jackson may
  // write a fraction in more characters than it arrived in, so the answer needs some headroom.
  private static final int MAX_RESPONSE_BYTES = 2 * 1024 * 1024;

  private Main() {}

  public static void main(String[] args) throws Exception {
    var codec = new JsonCodec();
    var dataset = List.of(codec.read(Files.readAllBytes(DATASET), Item[].class));
    var endpoints = new Endpoints(codec, dataset);

    endpoints.register(application(options(8080, false))).start();
    endpoints.register(application(options(8082, true))).start();

    if (Certificate.isMounted()) {
      endpoints.register(application(options(8081, false)).tls(Certificate::configure)).start();
      endpoints.register(application(options(8443, true)).tls(Certificate::configure)).start();
    }
  }

  private static Shoostr application(Options options) {
    return new Shoostr(options).modifyServer(JobQueue::useRing);
  }

  private static Options options(int port, boolean http2) {
    var options = new Options();
    options.setPort(port);
    options.setHttp2(http2);
    options.setCompression(true);
    options.setMaxResponseBytes(MAX_RESPONSE_BYTES);
    return options;
  }
}

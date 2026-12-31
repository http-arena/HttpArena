package httparena;

import io.github.suppierk.concurrent.RingBlockingQueue;
import org.eclipse.jetty.server.ConnectionFactory;
import org.eclipse.jetty.server.Server;
import org.eclipse.jetty.server.ServerConnector;
import org.eclipse.jetty.util.thread.QueuedThreadPool;

/** Runs an application on a Jetty pool that queues its jobs in a {@link RingBlockingQueue}. */
final class JobQueue {
  private JobQueue() {}

  /**
   * Jetty takes the queue only in the pool's constructor, and the server already has its pool when
   * Shoostr calls {@code modifyServer}. A second connector can still have a pool of its own, so it
   * takes over the port, with the same protocols and pool sizes.
   */
  static void useRing(Server server) {
    var original = (ServerConnector) server.getConnectors()[0];
    var serverPool = (QueuedThreadPool) server.getThreadPool();
    var ringPool = new QueuedThreadPool(
        serverPool.getMaxThreads(),
        serverPool.getMinThreads(),
        serverPool.getIdleTimeout(),
        new RingBlockingQueue<>());

    var connector = new ServerConnector(
        server,
        ringPool,
        null,
        null,
        -1,
        -1,
        original.getConnectionFactories().toArray(ConnectionFactory[]::new));
    connector.setHost(original.getHost());
    connector.setPort(original.getPort());
    connector.setIdleTimeout(original.getIdleTimeout());
    server.addConnector(connector);

    // Shoostr requires its own connector to stay, so it idles on a free loopback port.
    original.setHost("127.0.0.1");
    original.setPort(0);

    // Managed WebSocket callbacks go through the server's pool, which hands them to this executor.
    // These are still platform threads, despite the name of the setter.
    serverPool.setVirtualThreadsExecutor(ringPool);
  }
}

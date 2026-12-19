package com.httparena;

import io.quarkus.runtime.StartupEvent;
import io.vertx.core.AbstractVerticle;
import io.vertx.core.DeploymentOptions;
import io.vertx.core.Promise;
import io.vertx.core.Vertx;
import io.vertx.core.http.HttpServerOptions;
import io.vertx.ext.web.Router;

import jakarta.enterprise.context.ApplicationScoped;
import jakarta.enterprise.event.Observes;
import jakarta.inject.Inject;

/**
 * baseline-h2c and json-h2c: cleartext HTTP/2 on 8082, prior knowledge.
 *
 * Quarkus binds 8080 and 8443 itself, so this port is opened on Vert.x and
 * handed the application's own Router, the way TlsListener opens 8081: the
 * h2c profiles run the same JAX-RS resources as every other port, not a
 * second copy of them. A Vert.x HTTP server takes a connection that opens
 * with the HTTP/2 preface as h2c, and HTTP/1.1 otherwise, which the profile
 * allows.
 *
 * One instance per core, so the connections are spread over every event
 * loop rather than all landing on the one that created the server.
 */
@ApplicationScoped
public class H2cListener {
    private static final int PORT = 8082;

    @Inject
    Vertx vertx;

    @Inject
    Router router;

    void onStart(@Observes StartupEvent event) {
        var deployment = new DeploymentOptions()
            .setInstances(Runtime.getRuntime().availableProcessors());
        vertx.deployVerticle(() -> new H2cServer(router), deployment)
            .toCompletionStage().toCompletableFuture().join();
    }

    private static final class H2cServer extends AbstractVerticle {
        private final Router router;

        private H2cServer(Router router) {
            this.router = router;
        }

        @Override
        public void start(Promise<Void> started) {
            var options = new HttpServerOptions()
                .setPort(PORT)
                .setHost("0.0.0.0");
            vertx.createHttpServer(options)
                .requestHandler(router)
                .listen()
                .<Void>mapEmpty()
                .onComplete(started);
        }
    }
}

import neton.core.http.adapter.HttpAdapter
import neton.core.http.adapter.HttpServerConfig
import neton.http.engine.default.DefaultHttpAdapter
import neton.http.engine.default.DefaultHttpOptions

fun createEngine(config: HttpServerConfig): HttpAdapter = DefaultHttpAdapter(
    config,
    DefaultHttpOptions(maxOpenConnections = config.maxConnections).apply {
        h2cOnly = config.tls == null && config.port == H2C_PORT
    },
)

import neton.core.http.adapter.HttpAdapter
import neton.core.http.adapter.HttpServerConfig
import neton.http.engine.default.DefaultHttpAdapter
import neton.http.engine.default.DefaultHttpOptions

fun createEngine(config: HttpServerConfig): HttpAdapter = DefaultHttpAdapter(
    config,
    DefaultHttpOptions(maxOpenConnections = config.maxConnections),
)

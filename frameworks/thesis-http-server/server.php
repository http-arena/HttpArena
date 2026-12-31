<?php

declare(strict_types=1);

namespace HttpArena;

use Thesis\Async\Group;
use Thesis\Http\ContentCoding\Gzip;
use Thesis\Http\Method;
use Thesis\Http\Server;
use Thesis\Http\Server\Config;
use Thesis\Http\Server\Config\TcpEndpoint;
use Thesis\Http\Server\Middleware\EncodeResponse;
use Thesis\Http\Server\Middleware\Pipeline;
use Thesis\Http\Server\Request;
use Thesis\Http\Server\Response;
use Thesis\Http\Server\Router;
use Thesis\Http\Server\Router\Route;
use Thesis\Http\Server\StaticFiles;
use Thesis\Net\Certificate;
use Thesis\Net\InetAddress;
use Thesis\Net\ServerTls;
use function Thesis\Async\async;
use function Thesis\Async\awaitShutdownSignal;

require __DIR__ . '/vendor/autoload.php';

const MAX_BODY_BYTES = 16 * 1024 * 1024;

$baseline = new Baseline();
$json = new Json('/data/dataset.json');
$spec = new Spec(MAX_BODY_BYTES);

$server = new Server(
    config: new Config(
        maxConnections: 32_000,
        maxBodyBytes: MAX_BODY_BYTES,
        endpoints: [
            new TcpEndpoint(
                address: new InetAddress('0.0.0.0', 8080),
                backlog: 4096,
                reusePort: true,
            ),
            new TcpEndpoint(
                address: new InetAddress('0.0.0.0', 8081),
                backlog: 4096,
                reusePort: true,
                tls: new ServerTls(
                    certificate: new Certificate(
                        certFile: '/certs/server.crt',
                        keyFile: '/certs/server.key',
                    ),
                    alpnProtocols: ['http/1.1'],
                ),
            ),
            // Only the TLS validator mounts a private certificate pair for rotation.
            ...(is_file('/certs-tls/server.crt') && is_file('/certs-tls/server.key') ? [
                new TcpEndpoint(
                    address: new InetAddress('0.0.0.0', 9000),
                    backlog: 4096,
                    reusePort: true,
                    tls: new ServerTls(
                        certificate: new Certificate(
                            certFile: '/certs-tls/server.crt',
                            keyFile: '/certs-tls/server.key',
                        ),
                        alpnProtocols: ['http/1.1'],
                    ),
                ),
            ] : []),
        ],
    ),
    handler: new Router([
        new Route([Method::GET, Method::POST], '/baseline11', $baseline->sum(...)),
        Route::get('/delay/{ms}', $baseline->delay(...)),
        Route::get('/pipeline', static fn() => Response::text('ok')),
        Route::post('/json', $json->transform(...)),
        Route::get('/json/{count}', Pipeline::wrap(
            handler: $json->items(...),
            middleware: [new EncodeResponse([new Gzip()])],
        )),
        Route::post('/echo', static fn(Request $request) => $request
            ->echo()
            ->withHeader('Content-Type', 'application/octet-stream')),
        Route::get('/spec', static fn() => Response::text('spec ok')),
        Route::post('/spec', $spec->body(...)),
        new Route([Method::GET, Method::POST], '/spec/headers', $spec->headers(...)),
        new StaticFiles('/data/static')->mount(prefix: '/static'),
    ]),
);

async(static function (Group $group) use ($server) {
    $server->start($group);

    try {
        awaitShutdownSignal();
    } finally {
        $server->stop();
    }
});

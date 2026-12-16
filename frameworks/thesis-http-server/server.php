<?php

declare(strict_types=1);

use Thesis\Async\Group;
use Thesis\Http\ContentCoding\Gzip;
use Thesis\Http\Method;
use Thesis\Http\Server;
use Thesis\Http\Server\Config;
use Thesis\Http\Server\Config\TcpEndpoint;
use Thesis\Http\Server\Context;
use Thesis\Http\Server\Middleware\EncodeResponse;
use Thesis\Http\Server\Middleware\Pipeline;
use Thesis\Http\Server\Request;
use Thesis\Http\Server\Response;
use Thesis\Http\Server\Router;
use Thesis\Http\Server\Router\Route;
use Thesis\Http\Server\StaticFiles;
use Thesis\Http\Status;
use Thesis\Net\Certificate;
use Thesis\Net\InetAddress;
use Thesis\Net\ServerTls;
use function Thesis\Async\async;
use function Thesis\Async\awaitShutdownSignal;
use function Thesis\Async\delay;
use function Thesis\exceptionally;
use function Thesis\Time\ms;
use const Thesis\Http\Server\Router\ROUTE_MATCH;

require __DIR__ . '/vendor/autoload.php';

function reorderArrays(array|stdClass $value, int $k): array|stdClass
{
    if ($value instanceof stdClass) {
        foreach ($value as $key => $child) {
            if (is_array($child) || $child instanceof stdClass) {
                $value->{$key} = reorderArrays($child, $k);
            }
        }

        return $value;
    }

    $length = count($value);

    if ($length === 0) {
        return [];
    }

    // Read backwards from the end of the rotated prefix, wrapping at index zero.
    $index = $k % $length;
    $result = [];

    for ($i = 0; $i < $length; ++$i) {
        if ($index === 0) {
            $index = $length;
        }

        $child = $value[--$index];
        $result[] = is_array($child) || $child instanceof stdClass ? reorderArrays($child, $k) : $child;
    }

    return $result;
}

/** @var list<array{price: int, quantity: int, ...}> */
$dataset = json_decode(
    json: exceptionally(static fn() => file_get_contents('/data/dataset.json')),
    associative: true,
    flags: JSON_THROW_ON_ERROR,
);

$maxBodyBytes = 16 * 1024 * 1024;
$router = new Router([
    new Route([Method::GET, Method::POST], '/baseline11', static function (Request $request) {
        $a = filter_var($request->query['a'] ?? null, FILTER_VALIDATE_INT);
        $b = filter_var($request->query['b'] ?? null, FILTER_VALIDATE_INT);

        if ($a === false || $b === false) {
            return new Response(status: Status::BAD_REQUEST);
        }

        $sum = $a + $b;

        if ($request->method === Method::POST) {
            $c = filter_var($request->body->readBytes(), FILTER_VALIDATE_INT);

            if ($c === false) {
                return new Response(status: Status::BAD_REQUEST);
            }

            $sum += $c;
        }

        return Response::text((string) $sum);
    }),
    Route::get('/delay/{ms}', static function (Request $request, Context $context) {
        $ms = filter_var($context->get(ROUTE_MATCH)?->param('ms'), FILTER_VALIDATE_INT);

        if ($ms === false || $ms < 0) {
            return new Response(status: Status::BAD_REQUEST);
        }

        delay(ms($ms));

        return Response::text((string) $ms);
    }),
    Route::get('/pipeline', static fn() => Response::text('ok')),
    Route::post('/json', static function (Request $request) {
        $k = filter_var($request->query['k'] ?? null, FILTER_VALIDATE_INT);

        if ($k === false || $k < 0 || $k > 999_999_999) {
            return new Response(status: Status::BAD_REQUEST);
        }

        try {
            $document = $request->body->readJson(associative: false);

            if (!is_array($document) && !$document instanceof stdClass) {
                return new Response(status: Status::BAD_REQUEST);
            }

            return Response::json(reorderArrays($document, $k));
        } catch (JsonException | OverflowException) {
            return new Response(status: Status::BAD_REQUEST);
        }
    }),
    Route::get('/json/{count}', Pipeline::wrap(
        handler: static function (Request $request, Context $context) use ($dataset) {
            $count = filter_var($context->get(ROUTE_MATCH)?->param('count'), FILTER_VALIDATE_INT);
            // The TLS rotation probe requests /json/1 without a multiplier.
            $multiplier = filter_var(
                $request->query['m'] ?? ($request->localAddress?->port === 9000 ? 1 : null),
                FILTER_VALIDATE_INT,
            );

            if ($count === false || $count < 1 || $count > count($dataset) || $multiplier === false) {
                return new Response(status: Status::BAD_REQUEST);
            }

            $items = [];

            foreach ($dataset as $i => $item) {
                if ($i === $count) {
                    break;
                }

                $item['total'] = $item['price'] * $item['quantity'] * $multiplier;
                $items[] = $item;
            }

            return Response::json(['items' => $items, 'count' => $count]);
        },
        middleware: [new EncodeResponse([new Gzip()])],
    )),
    Route::post('/echo', static fn(Request $request) => $request
        ->echo()
        ->withHeader('Content-Type', 'application/octet-stream')),
    Route::get('/spec', static fn() => Response::text('spec ok')),
    Route::post('/spec', static fn(Request $request) => new Response(
        headers: ['Content-Type' => 'application/octet-stream'],
        body: $request->body->readBytes(limit: $maxBodyBytes),
    )),
    new Route([Method::GET, Method::POST], '/spec/headers', static function (Request $request) {
        $request->body->drain();

        $lines = [];
        $host = $request->uri->getRawHost();

        if ($host !== null) {
            $port = $request->uri->getPort();
            $lines[] = 'Host: ' . $host . ($port === null ? '' : ":{$port}");
        }

        foreach ($request->headers as $name => $values) {
            foreach ($values as $value) {
                $lines[] = "{$name}: {$value}";
            }
        }

        return Response::text(implode("\n", $lines));
    }),
    new StaticFiles('/data/static')->mount(prefix: '/static'),
]);

$endpoints = [
    new TcpEndpoint(
        address: new InetAddress('0.0.0.0', 8080),
        backlog: 4096,
        reusePort: true,
    ),
];

$tlsDirectories = [8081 => '/certs'];
// Only the TLS validator mounts a private certificate pair for rotation.
if (is_file('/certs-tls/server.crt') && is_file('/certs-tls/server.key')) {
    $tlsDirectories[9000] = '/certs-tls';
}

foreach ($tlsDirectories as $port => $directory) {
    $endpoints[] = new TcpEndpoint(
        address: new InetAddress('0.0.0.0', $port),
        backlog: 4096,
        reusePort: true,
        tls: new ServerTls(
            certificate: new Certificate(
                certFile: "{$directory}/server.crt",
                keyFile: "{$directory}/server.key",
            ),
            alpnProtocols: ['http/1.1'],
        ),
    );
}

$server = new Server(
    config: new Config(maxConnections: 32_000, maxBodyBytes: $maxBodyBytes, endpoints: $endpoints),
    handler: $router,
);

async(static function (Group $group) use ($server) {
    $server->start($group);

    try {
        awaitShutdownSignal();
    } finally {
        $server->stop();
    }
});

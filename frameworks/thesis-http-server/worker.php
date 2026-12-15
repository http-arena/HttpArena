<?php

declare(strict_types=1);

use Thesis\Async\Cancelled;
use Thesis\Async\Group;
use Thesis\Async\LocalSemaphore;
use Thesis\Async\Pacer;
use Thesis\Async\StreamWatcher;
use Thesis\Dispatcher;
use Thesis\Http\ContentCoding\Deflate;
use Thesis\Http\ContentCoding\Gzip;
use Thesis\Http\ContentCoding\Internal\Codings;
use Thesis\Http\Server\Config;
use Thesis\Http\Server\Context;
use Thesis\Http\Server\ErrorHandler\HtmlErrorHandler;
use Thesis\Http\Server\Internal\Connection;
use Thesis\Http\Server\Internal\SocketDeadlines;
use Thesis\Http\Server\RequestIdGenerator\FromHeader;
use Thesis\Http\Server\Router;
use Thesis\Io\IoException;
use Thesis\Net\Socket as Client;
use Thesis\Time\WallClock;
use function Thesis\exceptionally;

function servePlaintext(Group $group, Config $config, Router $router): void
{
    $stream = exceptionally(static fn() => fopen('php://fd/3', 'r+'));
    $channel = exceptionally(static fn() => socket_import_stream($stream));
    $watcher = new StreamWatcher($stream, unbuffered: true);
    $pacer = new Pacer(16);
    $slots = new LocalSemaphore($config->maxConnections);
    $context = new Context(new HtmlErrorHandler(), new Dispatcher());
    $decoders = new Codings([new Gzip(), new Deflate()]);
    $ids = new FromHeader();
    $clock = new WallClock();
    $idle = new SocketDeadlines($group, $config->idleTimeout);
    $writes = $config->writeTimeout == $config->idleTimeout
        ? $idle
        : new SocketDeadlines($group, $config->writeTimeout);

    try {
        exceptionally(static fn() => fwrite($stream, 'R'));
        while (true) {
            $pacer->pace();
            $slot = $slots->acquire();
            $message = ['controllen' => socket_cmsg_space(SOL_SOCKET, SCM_RIGHTS, 1), 'buffer_size' => 1];
            $length = @socket_recvmsg($channel, $message, MSG_DONTWAIT);
            if ($length === false) {
                $watcher->readable();
                $length = exceptionally(static function () use ($channel, &$message) {
                    return socket_recvmsg($channel, $message, MSG_DONTWAIT);
                });
            }

            // proc_close() may close the channel before the loop dispatches SIGTERM.
            if ($length === 0) {
                return;
            }
            $socket = $message['control'][0]['data'][0] ?? null;
            if ($length !== 1 || !$socket instanceof Socket || ($message['flags'] & MSG_CTRUNC)) {
                throw new RuntimeException('Invalid TCP socket handoff.');
            }
            $client = Client::create(exceptionally(static fn() => socket_export_stream($socket)), unix: false);
            unset($message, $socket);

            // Use the same HTTP/1 connection loop, deadlines and router as the built-in TCP listener.
            $connection = new Connection(
                input: $client,
                output: $client,
                config: $config,
                idle: $idle,
                writes: $writes,
                dispatcher: $context->dispatcher,
                clock: $clock,
            );
            $connection->task = $group->daemon(static function () use (
                $connection, $context, $router, $decoders, $ids, $slot,
            ) {
                try {
                    $connection->run(
                        context: $context,
                        handler: $router,
                        decoders: $decoders,
                        requestIdGenerator: $ids,
                    );
                } catch (Cancelled $cancelled) {
                    throw $cancelled;
                } catch (IoException) {
                    // A disconnected client only ends its own task.
                } catch (Throwable $error) {
                    error_log((string) $error);
                } finally {
                    $connection->close();
                    $slot->release();
                }
            }, label: 'HTTP connection');
            unset($client, $connection, $slot);
        }
    } finally {
        $watcher->close();
        fclose($stream);
    }
}

<?php

declare(strict_types=1);

use function Thesis\exceptionally;

require __DIR__ . '/vendor/autoload.php';

$count = (int) $argv[1];
$cpus = pcntl_getcpuaffinity();
$workers = $channels = [];
$signal = null;
pcntl_async_signals(true);
foreach ([SIGTERM, SIGINT, SIGCHLD] as $event) {
    pcntl_signal($event, static function (int $event) use (&$signal) {
        $signal ??= $event;
    }, restart_syscalls: false);
}

try {
    for ($i = 0; $i < $count && $signal === null; ++$i) {
        // Arena gives the container a sparse CPU set. Keep the whole set for custom worker counts.
        $pin = count($cpus) === $count ? ['taskset', '-c', (string) $cpus[$i]] : [];
        $command = [
            ...$pin, PHP_BINARY, '-d', 'zend.enable_gc=1', '-d', 'memory_limit=1G',
            '-d', 'opcache.enable_cli=1', '-d', 'opcache.jit=tracing', '-d', 'opcache.jit_buffer_size=128M',
            __DIR__ . '/server.php',
        ];
        $workers[] = exceptionally(static function () use ($command, &$pipes) {
            return proc_open($command, [3 => ['socket']], $pipes);
        });
        $channels[] = $pipes[3];
    }

    // Do not advertise the TCP listener until every worker can receive sockets.
    $targets = [];
    foreach ($channels as $channel) {
        stream_set_timeout($channel, 15);
        if (fread($channel, 1) !== 'R') {
            throw new RuntimeException('Worker failed to start.');
        }
        $targets[] = exceptionally(static fn() => socket_import_stream($channel));
    }

    $listener = exceptionally(static fn() => socket_create(AF_INET, SOCK_STREAM, SOL_TCP));
    exceptionally(static fn() => socket_set_option($listener, SOL_SOCKET, SO_REUSEADDR, 1));
    exceptionally(static fn() => socket_set_option($listener, SOL_TCP, TCP_NODELAY, 1));
    exceptionally(static fn() => socket_bind($listener, '0.0.0.0', 8080));
    exceptionally(static fn() => socket_listen($listener, 4096));

    $next = 0;
    while ($signal === null) {
        $client = @socket_accept($listener);
        if ($client === false) {
            $error = socket_last_error($listener);
            if ($signal !== null || in_array($error, [SOCKET_EINTR, SOCKET_ECONNABORTED], true)) {
                continue;
            }
            throw new RuntimeException(socket_strerror($error));
        }

        // A blocking Unix socket applies backpressure when a worker's queue is full.
        try {
            $sent = @socket_sendmsg($targets[$next], [
                'iov' => ['F'],
                'control' => [['level' => SOL_SOCKET, 'type' => SCM_RIGHTS, 'data' => [$client]]],
            ], MSG_NOSIGNAL);
            if ($sent !== 1 && $signal === null) {
                throw new RuntimeException("Failed to hand off a socket to worker $next.");
            }
            $next = ($next + 1) % $count;
        } finally {
            socket_close($client);
        }
    }
} finally {
    if (isset($listener)) {
        socket_close($listener);
    }
    foreach ($workers as $worker) {
        proc_terminate($worker);
    }
    foreach ($workers as $worker) {
        proc_close($worker);
    }
}
exit($signal === SIGCHLD ? 1 : 0);

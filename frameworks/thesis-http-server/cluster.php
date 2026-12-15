<?php

declare(strict_types=1);

use Thesis\Async\Group;
use Thesis\Cluster;
use Thesis\Cluster\Distribution;
use Thesis\Net\InetAddress;
use function Thesis\Async\async;
use function Thesis\Async\awaitShutdownSignal;
use function Thesis\Async\timeout;
use function Thesis\Time\sec;

require __DIR__ . '/vendor/autoload.php';

$workers = (int) $argv[1];
$cluster = new Cluster(
    bind: [
        new InetAddress('0.0.0.0', 8080),
        new InetAddress('0.0.0.0', 8081),
    ],
    command: [
        PHP_BINARY, '-d', 'memory_limit=1G',
        '-d', 'opcache.enable_cli=1', '-d', 'opcache.jit=tracing', '-d', 'opcache.jit_buffer_size=128M',
        __DIR__ . '/server.php',
    ],
    workers: $workers,
    distribution: Distribution::RoundRobin,
    backlog: 4096,
    // Keep the full CPU set when the worker count differs from the number of available CPUs.
    pinWorkers: $workers === count(pcntl_getcpuaffinity()),
);

try {
    async(static function (Group $group) use ($cluster) {
        $shutdown = $group->task(awaitShutdownSignal(...));
        timeout(sec(15), static fn() => $cluster->start($group));
        $shutdown->await();
        $cluster->stop();
    });
} catch (Throwable $error) {
    fwrite(STDERR, $error->getMessage() . "\n");
    exit(1);
}

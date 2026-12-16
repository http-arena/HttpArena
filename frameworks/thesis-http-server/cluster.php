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
$cpus = pcntl_getcpuaffinity();
if (isset($argv[2])) {
    // Each supervisor shares its CPU set with its pinned workers.
    $cpus = array_column(array_chunk($cpus, 2), (int) $argv[2]);
    if (!pcntl_setcpuaffinity(getmypid(), $cpus)) {
        throw new RuntimeException('Cannot set the cluster CPU mask.');
    }
    $workers = count($cpus);
}
$pinWorkers = $workers === count($cpus);
$parentCpu = null;
if (!isset($argv[2]) && $pinWorkers && $workers > 1 && (getenv('THESIS_WORKERS') ?: '') === '') {
    $parentCpu = $cpus[--$workers];
}
$tlsDirectories = [8081 => '/certs'];

// Only the TLS validator mounts a private certificate pair for rotation.
if (is_file('/certs-tls/server.crt') && is_file('/certs-tls/server.key')) {
    $tlsDirectories[9000] = '/certs-tls';
}

$bind = [new InetAddress('0.0.0.0', 8080)];
foreach (array_keys($tlsDirectories) as $port) {
    $bind[] = new InetAddress('0.0.0.0', $port);
}

$cluster = new Cluster(
    bind: $bind,
    command: [
        PHP_BINARY, '-d', 'memory_limit=1G',
        '-d', 'opcache.enable_cli=1', '-d', 'opcache.jit=tracing', '-d', 'opcache.jit_buffer_size=128M',
        __DIR__ . '/server.php', ...array_values($tlsDirectories),
    ],
    workers: $workers,
    distribution: Distribution::RoundRobin,
    backlog: 4096,
    pinWorkers: $pinWorkers,
);

try {
    async(static function (Group $group) use ($cluster, $parentCpu) {
        $shutdown = $group->task(awaitShutdownSignal(...));
        timeout(sec(15), static fn() => $cluster->start($group));
        // Cluster pins workers to the first CPUs in the allowed set before we narrow the parent's mask.
        if ($parentCpu !== null && !pcntl_setcpuaffinity(getmypid(), [$parentCpu])) {
            throw new RuntimeException('Cannot pin the cluster supervisor.');
        }
        $shutdown->await();
        $cluster->stop();
    });
} catch (Throwable $error) {
    fwrite(STDERR, $error->getMessage() . "\n");
    exit(1);
}

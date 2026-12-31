<?php

declare(strict_types=1);

namespace HttpArena;

use Thesis\Http\Server\Request;
use Thesis\Http\Server\Response;

final readonly class Spec
{
    public function __construct(private int $maxBodyBytes) {}

    public function body(Request $request): Response
    {
        return new Response(
            headers: ['Content-Type' => 'application/octet-stream'],
            body: $request->body->readBytes(limit: $this->maxBodyBytes),
        );
    }

    public function headers(Request $request): Response
    {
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
    }
}

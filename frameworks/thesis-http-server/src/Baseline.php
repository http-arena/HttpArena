<?php

declare(strict_types=1);

namespace HttpArena;

use Thesis\Http\Method;
use Thesis\Http\Server\Context;
use Thesis\Http\Server\Request;
use Thesis\Http\Server\Response;
use Thesis\Http\Status;
use function Thesis\Async\delay;
use function Thesis\Time\ms;
use const Thesis\Http\Server\Router\ROUTE_MATCH;

final readonly class Baseline
{
    public function sum(Request $request): Response
    {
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
    }

    public function delay(Request $request, Context $context): Response
    {
        $ms = filter_var($context->get(ROUTE_MATCH)?->param('ms'), FILTER_VALIDATE_INT);

        if ($ms === false || $ms < 0) {
            return new Response(status: Status::BAD_REQUEST);
        }

        delay(ms($ms));

        return Response::text((string) $ms);
    }
}

<?php

declare(strict_types=1);

namespace HttpArena;

use JsonException;
use OverflowException;
use stdClass;
use Thesis\Http\Server\Context;
use Thesis\Http\Server\Request;
use Thesis\Http\Server\Response;
use Thesis\Http\Status;
use function Thesis\exceptionally;
use const Thesis\Http\Server\Router\ROUTE_MATCH;

final readonly class Json
{
    /** @var list<array{price: int, quantity: int, ...}> */
    private array $dataset;

    public function __construct(string $datasetPath)
    {
        $this->dataset = json_decode(
            json: exceptionally(static fn() => file_get_contents($datasetPath)),
            associative: true,
            flags: JSON_THROW_ON_ERROR,
        );
    }

    public function transform(Request $request): Response
    {
        $k = filter_var($request->query['k'] ?? null, FILTER_VALIDATE_INT);

        if ($k === false || $k < 0 || $k > 999_999_999) {
            return new Response(status: Status::BAD_REQUEST);
        }

        try {
            $document = $request->body->readJson(associative: false);

            if (!is_array($document) && !$document instanceof stdClass) {
                return new Response(status: Status::BAD_REQUEST);
            }

            return Response::json(self::reorderArrays($document, $k));
        } catch (JsonException | OverflowException) {
            return new Response(status: Status::BAD_REQUEST);
        }
    }

    public function items(Request $request, Context $context): Response
    {
        $count = filter_var($context->get(ROUTE_MATCH)?->param('count'), FILTER_VALIDATE_INT);
        // The TLS rotation probe requests /json/1 without a multiplier.
        $multiplier = filter_var(
            $request->query['m'] ?? ($request->localAddress?->port === 9000 ? 1 : null),
            FILTER_VALIDATE_INT,
        );

        if ($count === false || $count < 1 || $count > count($this->dataset) || $multiplier === false) {
            return new Response(status: Status::BAD_REQUEST);
        }

        $items = [];

        foreach ($this->dataset as $i => $item) {
            if ($i === $count) {
                break;
            }

            $item['total'] = $item['price'] * $item['quantity'] * $multiplier;
            $items[] = $item;
        }

        return Response::json(['items' => $items, 'count' => $count]);
    }

    private static function reorderArrays(array|stdClass $value, int $k): array|stdClass
    {
        if ($value instanceof stdClass) {
            foreach ($value as $key => $child) {
                if (is_array($child) || $child instanceof stdClass) {
                    $value->{$key} = self::reorderArrays($child, $k);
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
            $result[] = is_array($child) || $child instanceof stdClass ? self::reorderArrays($child, $k) : $child;
        }

        return $result;
    }
}

import asyncio
from collections.abc import Iterable

import msgspec
from rapis import App, HTTPError, MsgSpecParser, Request, Response, Router

router = Router()
router.parser = MsgSpecParser()
decode_document = msgspec.json.Decoder(dict | list).decode


def plain(value: int) -> Response:
    return Response(200, [("content-type", "text/plain")], str(value).encode())


@router.get("/baseline11")
async def baseline(a: int, b: int) -> Response:
    return plain(a + b)


@router.post("/baseline11")
async def baseline_post(request: Request, a: int, b: int) -> Response:
    try:
        value = int(await request.proto())
    except ValueError as exc:
        raise HTTPError(400, "Expected an integer") from exc
    return plain(a + b + value)


@router.get("/delay/{ms}")
async def delay(ms: int) -> Response:
    if ms < 0:
        raise HTTPError(400, "Expected a non-negative delay")
    await asyncio.sleep(ms / 1000)
    return plain(ms)


def reorder(document: dict | list, k: int) -> None:
    children: Iterable[object]
    if isinstance(document, list):
        document.reverse()
        if document and (shift := k % len(document)):
            document[:] = document[-shift:] + document[:-shift]
        children = document
    else:
        children = document.values()
    for child in children:
        if isinstance(child, (dict, list)):
            reorder(child, k)


@router.post("/json")
async def json_round_trip(request: Request, k: int) -> dict | list:
    if not 0 <= k <= 999_999_999:
        raise HTTPError(400, "Invalid rotation")
    try:
        document = decode_document(await request.proto())
        reorder(document, k)
    except RecursionError as exc:
        raise HTTPError(400, "JSON nesting too deep") from exc
    return document


app = App(router)

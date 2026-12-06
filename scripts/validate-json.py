#!/usr/bin/env python3
"""Validation for the json profile: POST /json?m=N over HTTP/1.1 + TLS.

The server parses the posted {"items": [...]} document, sets
total = price * quantity * m on every item and sends the document back with
"count", the number of items. Every body here is made on the spot, with fresh
values on every run, and the expected answer is worked out from what was sent,
so nothing in this file depends on the benchmark's bodies, their sizes or their
item counts. The items themselves come from scripts/json_bodies.py, which also
writes the benchmark's bodies, so a field added there is checked here too.

What is held fixed is what lets the benchmark's bodies change later without an
entry changing with them: any number of items, strings of any length and
content, every integer up to 2^53, and bodies up to 1 MiB.

Usage: python3 validate-json.py [host] [port]
  Defaults: localhost 8081. VALIDATE_JSON_SEED=<n> replays a run's bodies.
  Exit code 0 = all passed, 1 = failures
"""
import http.client
import importlib.util
import json
import os
import random
import ssl
import sys
from pathlib import Path

HOST = sys.argv[1] if len(sys.argv) > 1 else "localhost"
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 8081

_spec = importlib.util.spec_from_file_location("json_bodies", Path(__file__).with_name("json_bodies.py"))
bodies = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(bodies)

# The largest body an entry has to take (docs: test-profiles/h1/json/implementation).
CEILING = 1024 * 1024

# Strings a serializer has to escape, or carry through as UTF-8.
HARD_STRINGS = [
    'say "hi"', "back\\slash", "a/b", "tab\there", "line\nbreak", "ctrl \x01 \x1f",
    "Ünïcödé", "价格表", "🚀 rocket", 'all "of" \\ them\r\n é 🚀',
]

PASS = 0
FAIL = 0


def result(label, ok, detail=""):
    global PASS, FAIL
    if ok:
        PASS += 1
        print(f"  PASS [{label}]{' (' + detail + ')' if detail else ''}")
    else:
        FAIL += 1
        print(f"  FAIL [{label}]{': ' + detail if detail else ''}")


def post(body: bytes, m):
    """POST /json?m=<m> over a fresh HTTP/1.1 TLS connection: (status, content type, body)."""
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    ctx.set_alpn_protocols(["http/1.1"])
    conn = http.client.HTTPSConnection(HOST, PORT, context=ctx, timeout=30)
    try:
        conn.request("POST", f"/json?m={m}", body=body, headers={"Content-Type": "application/json"})
        response = conn.getresponse()
        return response.status, response.getheader("Content-Type") or "", response.read()
    finally:
        conn.close()


def kind(v):
    if isinstance(v, dict):
        return "an object"
    if isinstance(v, list):
        return "an array"
    if isinstance(v, str):
        return "a string"
    if isinstance(v, bool):
        return "a boolean"
    if v is None:
        return "null"
    return "a number"


def differs(got, want, path="$"):
    """Where `got` stops being the JSON value `want`, or None. Types count: 1.0 is not 1, true is not 1."""
    if isinstance(want, dict):
        if not isinstance(got, dict):
            return f"{path} is {kind(got)}, expected an object"
        if set(got) != set(want):
            missing, extra = sorted(set(want) - set(got)), sorted(set(got) - set(want))
            parts = ([f"missing {missing}"] if missing else []) + ([f"unexpected {extra}"] if extra else [])
            return f"{path}: " + ", ".join(parts)
        for key in want:
            d = differs(got[key], want[key], f"{path}.{key}")
            if d:
                return d
        return None
    if isinstance(want, list):
        if not isinstance(got, list):
            return f"{path} is {kind(got)}, expected an array"
        if len(got) != len(want):
            return f"{path} has {len(got)} elements, expected {len(want)}"
        for i, (g, w) in enumerate(zip(got, want)):
            d = differs(g, w, f"{path}[{i}]")
            if d:
                return d
        return None
    if type(got) is not type(want) or got != want:
        return f"{path} is {json.dumps(got, ensure_ascii=False)[:80]}, expected {json.dumps(want, ensure_ascii=False)[:80]}"
    return None


def round_trip(items, m, text=None):
    """Send `items` (or the JSON `text` given for them) and compare the answer. None, or what was wrong."""
    body = text if text is not None else bodies.encode({"items": items})
    status, ctype, raw = post(body, m)
    if status != 200:
        return f"status {status} for a {len(body)}-byte body: {raw[:120]!r}"
    try:
        got = json.loads(raw)
    except ValueError as e:
        return f"the response is not JSON ({e}): {raw[:120]!r}"
    d = differs(got, bodies.expected(items, m))
    return f"{d} ({len(items)} items, m={m})" if d else None


def walk(v):
    yield v
    if isinstance(v, dict):
        for x in v.values():
            yield from walk(x)
    elif isinstance(v, list):
        for x in v:
            yield from walk(x)


def shuffled(v, rng):
    """The same value with every object's keys in a random order."""
    if isinstance(v, dict):
        keys = list(v)
        rng.shuffle(keys)
        return {k: shuffled(v[k], rng) for k in keys}
    if isinstance(v, list):
        return [shuffled(x, rng) for x in v]
    return v


def replaced(v, ints=None, strings=None, empty=False):
    """The same value with every integer, every string, or every array swapped out."""
    if isinstance(v, dict):
        return {k: replaced(x, ints, strings, empty) for k, x in v.items()}
    if isinstance(v, list):
        return [] if empty else [replaced(x, ints, strings, empty) for x in v]
    if isinstance(v, bool):
        return False if empty else v
    if isinstance(v, int) and ints:
        return ints()
    if isinstance(v, str) and strings:
        return strings()
    return v


def full_item(rng):
    """An item with something in every array, so a replacement reaches every kind of field."""
    while True:
        it = bodies.item(rng, rng.randint(1, 10**6))
        if all(not isinstance(v, list) or v for v in walk(it)):
            return it


def checked(label, fn):
    """Run one check; a connection or TLS error is that check's failure, not the script's."""
    try:
        fn()
    except Exception as e:  # noqa: BLE001
        result(label, False, f"{type(e).__name__}: {e}")


def main():
    seed = int(os.environ.get("VALIDATE_JSON_SEED") or random.SystemRandom().randrange(1 << 32))
    rng = random.Random(seed)
    print(f"  [info] bodies from seed {seed} (VALIDATE_JSON_SEED={seed} replays them)")

    def documents():
        # 1 item up to several hundred, keys in a random order, non-ASCII sent
        # as UTF-8 in some and as \u escapes in others.
        sizes = [1, rng.randint(2, 40), rng.randint(41, 200), rng.randint(201, 900)]
        for n, count in enumerate(sizes):
            items = [shuffled(bodies.item(rng, rng.randint(1, 10**6)), rng) for _ in range(count)]
            m = rng.randint(2, 97)
            text = json.dumps({"items": items}, ensure_ascii=(n % 2 == 1), separators=(",", ":")).encode()
            problem = round_trip(items, m, text)
            if problem:
                return result("json round trip", False, problem)
        result("json round trip", True, f"{len(sizes)} documents of {min(sizes)} to {max(sizes)} items, every field compared")

    def content_type():
        items = [bodies.item(rng, 1)]
        status, ctype, _ = post(bodies.encode({"items": items}), 3)
        result("json Content-Type", status == 200 and "application/json" in ctype.lower(),
               f"status {status}, Content-Type '{ctype}'")

    def empty():
        problem = round_trip([], rng.randint(2, 97))
        result("json no items", not problem, problem or '{"items":[]} answered with {"items":[],"count":0}')

    def zeros():
        # A serializer told to leave out defaults (omitempty, ignore-null and the
        # like) drops these; the answer has to carry every field.
        items = [replaced(full_item(rng), ints=lambda: 0, strings=lambda: "", empty=True), bodies.item(rng, 2)]
        problem = round_trip(items, rng.randint(2, 97))
        result("json zero, false and empty values", not problem, problem or "0, \"\", false and [] sent back as such")

    def formatting():
        items = [shuffled(bodies.item(rng, i), rng) for i in range(1, 6)]
        text = ("\n" + json.dumps({"items": items}, ensure_ascii=False, indent=2) + "\n").encode()
        problem = round_trip(items, rng.randint(2, 97), text)
        result("json formatting", not problem, problem or "an indented body with line breaks around it")

    def strings():
        pick = iter(HARD_STRINGS * 10)
        items = [replaced(full_item(rng), strings=lambda: next(pick)) for _ in range(4)]
        items[0]["name"] = "x" * 100_000      # one long string
        for ensure_ascii in (False, True):
            text = json.dumps({"items": items}, ensure_ascii=ensure_ascii, separators=(",", ":")).encode()
            problem = round_trip(items, rng.randint(2, 97), text)
            if problem:
                how = "as \\u escapes" if ensure_ascii else "as UTF-8"
                return result("json strings", False, f"{problem}, non-ASCII sent {how}")
        result("json strings", True, "quotes, backslashes, control characters, non-ASCII, emoji and a 100,000-character string")

    def decoded():
        # Every string of one item written with its first letters escaped: a
        # serializer writes them back as letters; copying the request's bytes
        # into the response keeps the escapes.
        marker = "ArenaCopyCheck"
        items = [replaced(full_item(rng), strings=lambda: marker)]
        text = bodies.encode({"items": items}).replace(
            f'"{marker}"'.encode(), b'"\\u0041rena \\u0043opy \\u0043heck"')
        sent = [replaced(items[0], strings=lambda: "Arena Copy Check")]
        status, _, raw = post(text, 4)
        problem = None
        if status != 200:
            problem = f"status {status}"
        else:
            try:
                problem = differs(json.loads(raw), bodies.expected(sent, 4))
            except ValueError as e:
                problem = f"the response is not JSON ({e})"
        if not problem and (b"\\u0041" in raw or b"\\u0043" in raw):
            problem = "the escapes came back as they were sent: the response was copied, not serialized"
        result("json strings are decoded", not problem, problem or "\\u0041rena was read as Arena and written as such")

    def integers():
        # Every integer past 2^31, and a total past 2^32 - all under 2^53, so
        # JavaScript's numbers hold them exactly.
        big = iter(range(2**40 + 1, 2**40 + 1000))
        item = replaced(full_item(rng), ints=lambda: next(big))
        item["price"], item["quantity"] = 3_000_000_001, 1_000
        items = [item, bodies.item(rng, 2)]
        problem = round_trip(items, 7)
        result("json 64-bit integers", not problem, problem or "ids and counts past 2^40, a total of 21,000,000,007,000")

    def ceiling():
        items = bodies.fill(rng, CEILING)
        problem = round_trip(items, rng.randint(2, 97))
        result("json 1 MiB body", not problem, problem or f"{len(items)} items, {CEILING} bytes, every field compared")

    def malformed():
        text = bodies.encode({"items": [bodies.item(rng, 1), bodies.item(rng, 2)]})
        status, _, _ = post(text[: len(text) // 2], 3)
        result("json malformed body", 400 <= status < 500, f"a body cut in half answered with {status}, expected 4xx")

    for label, fn in [("json round trip", documents), ("json Content-Type", content_type),
                      ("json no items", empty), ("json zero, false and empty values", zeros),
                      ("json formatting", formatting), ("json strings", strings),
                      ("json strings are decoded", decoded), ("json 64-bit integers", integers),
                      ("json 1 MiB body", ceiling), ("json malformed body", malformed)]:
        checked(label, fn)

    print(f"  json: {PASS} passed, {FAIL} failed")
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())

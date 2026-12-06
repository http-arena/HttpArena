#!/usr/bin/env python3
"""The json profile's request bodies, and the script that writes them.

POST /json?m=N carries {"items": [...]}. The server parses it, sets
total = price * quantity * m on every item and sends the document back with
"count", the number of items (site/content/docs/test-profiles/h1/json/).

This file is the one place those items are made:

  - Run it to write the premade requests the benchmark sends, one file per size
    in SIZES, into requests/json/. The profile sends every *.raw file there
    (scripts/lib/tools/gcannon.sh), so changing the workload is changing SIZES,
    MULTIPLIERS or item() and running this again:

        python3 scripts/json_bodies.py

  - scripts/validate-json.py builds its bodies with item(), so validation always
    sends the fields the benchmark sends, at sizes of its own.

The bodies are compact JSON, UTF-8, and land on their size exactly. The first
item's id is a gcannon placeholder, so no two requests carry the same bytes.
Deterministic: the same script writes the same files.
"""
import json
import random
import sys
from pathlib import Path

# Body sizes in KiB: 2 to 82, each about 1.7 times the one before.
SIZES = [2, 3, 6, 10, 17, 28, 48, 82]
# One multiplier per size, in the same order.
MULTIPLIERS = [3, 7, 2, 5, 4, 8, 6, 9]

# gcannon replaces this with a random 9-digit number on every request
# (zero-padded to the width of the maximum, so Content-Length holds).
ID_PLACEHOLDER = "{RAND:100000000:999999999}"
ID_WIDTH_SENTINEL = 100000000

CATEGORIES = ["electronics", "tools", "clothing", "home", "garden", "sports",
              "books", "toys", "office", "auto"]
ADJECTIVES = ["Alpha", "Pro", "Ultra", "Nano", "Prime", "Core", "Flex", "Edge",
              "Swift", "Nova", "Café", "Über", "Smart", "Quiet", "Rapid"]
NOUNS = ["Widget", "Gadget", "Module", "Sensor", "Driver", "Relay", "Switch",
         "Valve", "Gear", "Link", "Panel", "Router", "Lamp", "Kettle", "Drill"]
MODELS = ["Mk II", "X", "Plus", "Max", "Mini", "2000", "S", '12"', "Lite", "Pro+"]
TAGS = ["fast", "new", "popular", "sale", "limited", "premium", "eco",
        "compact", "heavy-duty", "wireless", "refurbished", "bundle"]


def item(rng: random.Random, item_id: int) -> dict:
    """One item, in the shape every request carries (total is the server's to add)."""
    name = f"{rng.choice(ADJECTIVES)} {rng.choice(NOUNS)}"
    if rng.random() < 0.5:
        name += " " + rng.choice(MODELS)
    return {
        "id": item_id,
        "name": name,
        "category": rng.choice(CATEGORIES),
        "price": rng.randint(100, 99999),
        "quantity": rng.randint(0, 500),
        "active": rng.random() < 0.7,
        "tags": rng.sample(TAGS, rng.randint(0, 6)),
        "rating": {"score": rng.randint(10, 50), "count": rng.randint(0, 5000)},
    }


def encode(doc) -> bytes:
    return json.dumps(doc, ensure_ascii=False, separators=(",", ":")).encode()


def expected(items: list, m: int) -> dict:
    """The answer to a request carrying `items` with multiplier m."""
    return {"items": [dict(it, total=it["price"] * it["quantity"] * m) for it in items],
            "count": len(items)}


def fill(rng: random.Random, size: int, first_id: int = 1) -> list:
    """Items whose encoded {"items": [...]} document is exactly `size` bytes.

    Ids count up from 2 after the first, which is `first_id`.
    """
    items, used = [], len(encode({"items": []}))
    while True:
        nxt = item(rng, first_id if not items else len(items) + 1)
        grow = len(encode(nxt)) + (1 if items else 0)   # the item, and its comma
        if used + grow > size:
            break
        items.append(nxt)
        used += grow
    short = size - used
    if short:
        if not items:
            raise ValueError(f"{size} bytes is smaller than one item")
        # ASCII, so the name grows by exactly `short` bytes.
        items[-1]["name"] += (" Edition" * (short // 8 + 1))[:short]
    return items


def request(size_kib: int, m: int) -> bytes:
    rng = random.Random(f"json-{size_kib}k")
    items = fill(rng, size_kib * 1024, first_id=ID_WIDTH_SENTINEL)
    body = encode({"items": items})
    assert len(body) == size_kib * 1024
    marker = b'"id":%d' % ID_WIDTH_SENTINEL
    assert body.count(marker) == 1
    template = body.replace(marker, b'"id":' + ID_PLACEHOLDER.encode(), 1)
    head = (f"POST /json?m={m} HTTP/1.1\r\n"
            "Host: localhost:8081\r\n"
            "Content-Type: application/json\r\n"
            f"Content-Length: {len(body)}\r\n"
            "\r\n").encode()
    return head + template


def main() -> int:
    out = Path(__file__).resolve().parent.parent / "requests" / "json"
    out.mkdir(parents=True, exist_ok=True)
    if len(MULTIPLIERS) != len(SIZES):
        sys.exit("SIZES and MULTIPLIERS must be the same length")
    written = set()
    for size, m in zip(SIZES, MULTIPLIERS):
        path = out / f"{size:02d}k.raw"
        path.write_bytes(request(size, m))
        written.add(path.name)
        print(f"{path.relative_to(out.parent.parent)}  {size * 1024:>6} bytes  m={m}")
    # A size taken out of SIZES must not keep being sent.
    for stale in out.glob("*.raw"):
        if stale.name not in written:
            stale.unlink()
            print(f"removed {stale.relative_to(out.parent.parent)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

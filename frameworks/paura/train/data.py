"""Data to train with: rows like those of /json/{count}, and documents of many shapes to post. Usage: data.py FOLDER"""
import json, random, sys

r = random.Random(1); out = sys.argv[1]
words = "alpha Rapid gadget Valve sensor Straße Café naïve 東京 עברית Ελλάδα 🚀 👍🏽 a/b/c core \"quoted\" back\\slash line\nend tab\t".split(" ")
plain = ["Alpha", "Rapid", "Core", "Widget", "Valve", "Sensor", "Relay", "Pro"]
text = lambda n: " ".join(r.choice(words) for _ in range(n))
rows = [{"id": i + 1, "name": r.choice(plain) + " " + r.choice(plain), "category": r.choice(["tools", "electronics", "home"]), "price": r.randrange(1, 500), "quantity": r.randrange(1, 100), "active": r.random() < 0.7,
         "tags": r.sample(["sale", "heavy-duty", "popular", "fast", "new", "wireless"], r.randrange(1, 5)), "rating": {"score": r.randrange(50), "count": r.randrange(500)}} for i in range(50)]
json.dump(rows, open(out + "/dataset.json", "w"), indent=2, ensure_ascii=False)

def value(depth):
    k = r.randrange(12 if depth else 8)
    if k < 3: return text(r.randrange(1, 9))
    if k == 3: return r.randrange(-10**r.randrange(1, 15), 10**r.randrange(1, 15))
    if k == 4: return round(r.uniform(-1000, 1000), r.randrange(1, 12))
    if k == 5: return r.choice([True, False, None])
    if k == 6: return "2026-%02d-%02dT%02d:13:19Z" % (r.randrange(1, 13), r.randrange(1, 29), r.randrange(24))
    if k == 7: return "https://example.com/%s/%d?ref=x" % (r.choice(words[:5]), r.randrange(9999))
    if k < 10: return [value(depth - 1) for _ in range(r.randrange(7))]
    return {text(1) + str(j): value(depth - 1) for j in range(r.randrange(6))}

with open(out + "/bodies.bin", "wb") as f:
    for i in range(256):
        size = r.choice([1, 2, 4, 8, 16, 24]) * 1024; list_ = []; n = 0
        while n < size:
            list_.append({"id": r.randrange(10**8, 10**9), "name": text(3), **{"f%d" % j: value(3) for j in range(r.randrange(3, 9))}})
            n += len(json.dumps(list_[-1]))
        doc = r.choice([list_, {"version": 5, "rows": list_}, {"data": {"users": list_, "next": None}}])
        b = json.dumps(doc, ensure_ascii=bool(i % 2), separators=(",", ":")).encode()
        b = b"Content-Length: %d\r\n\r\n" % len(b) + b
        f.write(b"%08d\n" % len(b) + b)

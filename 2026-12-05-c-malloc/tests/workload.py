"""Allocation-heavy Python workload. Run with PYTHONMALLOC=malloc so every
Python object (not just big buffers) goes through the C allocator."""
import hashlib, json, re, threading, random, collections

h = hashlib.sha256()
rnd = random.Random(42)

# dict/list/str churn
d = {}
for i in range(300_000):
    k = "key%d" % rnd.randrange(50_000)
    d[k] = d.get(k, []) + [i] if rnd.random() < 0.3 else [i, str(i) * (i % 7)]
    if i % 3 == 0:
        d.pop("key%d" % rnd.randrange(50_000), None)
h.update(json.dumps(sorted(d.items())[:2000]).encode())

# json round trip of a big nested document
doc = [{"id": i, "tags": [str(j) for j in range(i % 13)], "v": i * 0.5} for i in range(120_000)]
s = json.dumps(doc)
h.update(hashlib.sha256(json.dumps(json.loads(s), sort_keys=True).encode()).digest())

# regex over a large text
text = " ".join(rnd.choice(["alpha", "beta42", "gamma_7", "delta-x", "eps"]) for _ in range(300_000))
h.update(str(collections.Counter(re.findall(r"[a-z]+\d*", text)).most_common()).encode())

# bignums
x = 1
for i in range(1, 3000):
    x *= i
h.update(str(x % (10**50 + 151)).encode())

# threads allocating and freeing objects that cross threads
results = []
def worker(seed):
    r = random.Random(seed)
    acc = [bytes(r.randrange(256) for _ in range(r.randrange(1, 64))) for _ in range(40_000)]
    results.append(hashlib.sha256(b"".join(sorted(acc))).hexdigest())
ts = [threading.Thread(target=worker, args=(s,)) for s in range(4)]
[t.start() for t in ts]
[t.join() for t in ts]
h.update("".join(sorted(results)).encode())

print(h.hexdigest())

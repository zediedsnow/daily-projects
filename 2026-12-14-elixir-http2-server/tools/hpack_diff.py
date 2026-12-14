#!/usr/bin/env python3
"""Differential HPACK fuzzer: Ember (Elixir) vs python-hpack.

1. byte-identical encoding: random header lists over long-lived connections
   (dynamic table hits, evictions, table size updates) are encoded by both
   with huffman=always and must produce identical bytes;
2. Ember's default encoder (Huffman only when shorter, never-indexed
   sensitive fields) must decode in python-hpack to the original headers;
3. python-hpack's blocks must decode in Ember to the original headers;
4. mutated blocks: Ember and python-hpack must agree on accept/reject, and
   on the decoded headers whenever both accept.
"""
import os, random, subprocess, sys
from hpack import Encoder, Decoder, NeverIndexedHeaderTuple, HeaderTuple
from hpack.table import HeaderTable

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "out")
os.makedirs(OUT, exist_ok=True)
seed = int(sys.argv[1]) if len(sys.argv) > 1 else 1
conns = int(sys.argv[2]) if len(sys.argv) > 2 else 400
rng = random.Random(seed)

STATIC_NAMES = sorted({n for n, _ in HeaderTable.STATIC_TABLE})
STATIC_PAIRS = [(n, v) for n, v in HeaderTable.STATIC_TABLE if v]
COMMON = [b"x-request-id", b"x-trace", b"grpc-status", b"te", b"x-a", b"x-b", b"x-long-header-name-" * 3]

def rand_bytes(n, alphabet=None):
    if alphabet == "any":
        return bytes(rng.randrange(256) for _ in range(n))
    if alphabet == "upper":
        return bytes(rng.choice(b"ABCDEFGHIJKLMNOPQRSTUVWXYZ{}~|\\^") for _ in range(n))
    return bytes(rng.choice(b"abcdefghijklmnopqrstuvwxyz0123456789-_/.=;, ") for _ in range(n))

def rand_header(pool):
    r = rng.random()
    if r < 0.25 and pool:
        return rng.choice(pool)                       # repeat -> dynamic hit
    if r < 0.35:
        return rng.choice(STATIC_PAIRS)               # static full match
    if r < 0.55:
        name = rng.choice(STATIC_NAMES)
    elif r < 0.7:
        name = rng.choice(COMMON)
    else:
        name = rand_bytes(rng.randrange(1, 40))
    kind = rng.choice([None, None, None, "any", "upper"])
    size = rng.choice([0, 1, 5, 20, 60, 200, 1500]) if rng.random() < 0.9 else rng.randrange(0, 5000)
    value = rand_bytes(size, kind)
    h = (name, value)
    pool.append(h)
    return h

def hx(b): return b.hex()

def run_elixir(case_path, out_path):
    subprocess.run(["mix", "run", "--no-start", os.path.join(HERE, "hpack_fuzz.exs"), case_path, out_path],
                   cwd=os.path.dirname(HERE), check=True)
    return open(out_path).read().splitlines()

def parse_ok(line):
    if not line.startswith("OK"):
        return None
    rest = line[3:]
    if not rest:
        return []
    return [tuple(bytes.fromhex(x) for x in f.split(":")) for f in rest.split(" ")]

# ---------------------------------------------------------------- phase 1+2+3
cases, expect = [], []          # expect: ("bytes", hex) | ("decode-py", headers, state-key) | ("headers", list)
py_checks = []                   # deferred python decodes of Ember output (per connection)
n_blocks = 0
for c in range(conns):
    size = rng.choice([4096, 4096, 4096, 256, 0, 64, 1000, 2048])
    pool = []
    # (a) byte-identical, huffman always
    pe = Encoder()
    if size != 4096:
        pe.header_table_size = size
    cases.append(f"C {size} always")
    blocks = rng.randrange(1, 25)
    for b in range(blocks):
        # (python emits every intermediate size update while Ember emits the
        # RFC 7541 §4.2 minimum (smallest, final), so resizes only happen
        # between blocks here)
        if b > 0 and rng.random() < 0.05:
            new = rng.choice([0, 128, 512, 4096, 3000])
            if new != pe.header_table_size:
                pe.header_table_size = new
                cases.append(f"R {new}")
        hs = [rand_header(pool) for _ in range(rng.randrange(0, 14))]
        cases.append("E " + " ".join(f"{hx(n)}:{hx(v)}" for n, v in hs) if hs else "E")
        expect.append(("bytes", pe.encode(hs, huffman=True).hex(), c))
        n_blocks += 1
    # (b) Ember default encoder (shortest huffman, sensitive) -> python decode
    cases.append(f"C 4096 shortest")
    hlist = []
    for b in range(rng.randrange(1, 25)):
        hs = []
        for _ in range(rng.randrange(0, 14)):
            n, v = rand_header(pool)
            hs.append((n, v, rng.random() < 0.15))
        hlist.append(hs)
        cases.append("E " + " ".join(f"{hx(n)}:{hx(v)}" + (":s" if s else "") for n, v, s in hs) if hs else "E")
        expect.append(("pydecode", hs, c))
        n_blocks += 1
    # (c) python encodes -> Ember decodes
    pe2 = Encoder()
    cases.append(f"C 4096 always")
    for b in range(rng.randrange(1, 25)):
        hs = [rand_header(pool) for _ in range(rng.randrange(0, 14))]
        tuples = [NeverIndexedHeaderTuple(n, v) if rng.random() < 0.1 else HeaderTuple(n, v) for n, v in hs]
        blk = pe2.encode(tuples, huffman=rng.random() < 0.7)
        cases.append("D " + blk.hex())
        expect.append(("headers", hs, c))
        n_blocks += 1

# ---------------------------------------------------------------- phase 4
mut_expect = []
for m in range(conns * 25):
    pool = []
    pe = Encoder()
    prime_hs = [rand_header(pool) for _ in range(rng.randrange(0, 6))]
    prime = pe.encode(prime_hs, huffman=True)
    hs = [rand_header(pool) for _ in range(rng.randrange(1, 6))]
    blk = bytearray(pe.encode(hs, huffman=rng.random() < 0.8))
    for _ in range(rng.randrange(1, 4)):
        op = rng.random()
        if op < 0.5 and blk:
            i = rng.randrange(len(blk)); blk[i] ^= 1 << rng.randrange(8)
        elif op < 0.7 and blk:
            del blk[rng.randrange(len(blk)):]
        elif op < 0.85:
            blk.insert(rng.randrange(len(blk) + 1), rng.randrange(256))
        elif blk:
            i = rng.randrange(len(blk)); blk[i] = rng.choice([0x80, 0xff, 0x3f, 0x20, 0x40, 0x10, 0x00, 0x7f])
    cases.append(f"M {prime.hex()} {bytes(blk).hex()}")
    d = Decoder()
    d.max_header_list_size = 1 << 30
    d.decode(prime, raw=True)
    try:
        res = [tuple(h) for h in d.decode(bytes(blk), raw=True)]
    except Exception as e:
        res = None
    mut_expect.append(res)

case_path = os.path.join(OUT, f"cases-{seed}.txt")
out_path = os.path.join(OUT, f"out-{seed}.txt")
open(case_path, "w").write("\n".join(cases) + "\n")
lines = run_elixir(case_path, out_path)
assert len(lines) == len(expect) + len(mut_expect), (len(lines), len(expect), len(mut_expect))

fails = {"bytes": 0, "pydecode": 0, "headers": 0}
counts = {"bytes": 0, "pydecode": 0, "headers": 0}
decoders = {}
for (kind, *rest), line in zip(expect, lines[:len(expect)]):
    counts[kind] += 1
    if kind == "bytes":
        if line != rest[0]:
            fails[kind] += 1
            if fails[kind] < 4: print("BYTES MISMATCH\n ember", line, "\n python", rest[0])
    elif kind == "pydecode":
        hs, c = rest
        d = decoders.setdefault(("s", c), Decoder())
        d.max_header_list_size = 1 << 30
        raw = d.decode(bytes.fromhex(line), raw=True)
        got = [tuple(h) for h in raw]
        flags = [isinstance(h, NeverIndexedHeaderTuple) for h in raw]
        if got != [(n, v) for n, v, _ in hs] or flags != [s for _, _, s in hs]:
            fails[kind] += 1
            if fails[kind] < 4: print("PYDECODE MISMATCH", got[:3], hs[:3])
    else:
        hs, c = rest
        if parse_ok(line) != [tuple(h) for h in hs]:
            fails[kind] += 1
            if fails[kind] < 4: print("EMBER DECODE MISMATCH", line[:200])

agree_acc = agree_rej = disagree = 0
for res, line in zip(mut_expect, lines[len(expect):]):
    mine = parse_ok(line)
    if res is None and mine is None:
        agree_rej += 1
    elif res is not None and mine is not None and res == mine:
        agree_acc += 1
    else:
        disagree += 1
        if disagree <= 5:
            print("MUTATION DISAGREEMENT: python", "reject" if res is None else res[:2], "| ember", line[:160])

print(f"seed {seed}: {n_blocks} blocks over {conns * 3} connections")
print(f"  byte-identical to python-hpack (huffman=always): {counts['bytes'] - fails['bytes']}/{counts['bytes']}")
print(f"  ember default encoder -> python-hpack decode (incl. never-indexed flags): {counts['pydecode'] - fails['pydecode']}/{counts['pydecode']}")
print(f"  python-hpack encoder -> ember decode:            {counts['headers'] - fails['headers']}/{counts['headers']}")
print(f"  mutated blocks: {agree_acc} both accept (same headers), {agree_rej} both reject, {disagree} disagree")
sys.exit(1 if any(fails.values()) or disagree else 0)

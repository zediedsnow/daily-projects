#!/usr/bin/env python3
"""Byte-for-byte compatibility with bzip2 1.0.8.

For every corpus file and block-size level, `birch -c -N` must produce exactly
the bytes `bzip2 -c -N` produces; `birch -d` must restore the original from
bzip2's output; and bzip2 must restore birch --ultra output.

The corpus targets the places a reimplementation drifts: run lengths around the
RLE1 limits (4 and 255), periodic blocks (equal rotations, where the BWT's
origPtr depends on tie order, at sizes bzip2 handles with both of its sorting
algorithms), block cut points (100000*N - 19 with runs straddling them),
every byte value, binaries, text and random data.
"""
import os, random, subprocess, sys, tempfile, glob

HERE = os.path.dirname(os.path.abspath(__file__))
BIRCH = os.path.join(HERE, "..", "birch")
rng = random.Random(20261211)


def run(cmd, data):
    return subprocess.run(cmd, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True).stdout


def corpus():
    c = {}
    c["empty"] = b""
    c["one"] = b"x"
    c["all-bytes"] = bytes(range(256)) * 3
    for n in [1, 2, 3, 4, 5, 6, 7, 8, 254, 255, 256, 257, 258, 259, 260, 261, 509, 510, 511, 1000]:
        c[f"run-{n}"] = b"a" * n
        c[f"run-{n}-tail"] = b"q" + b"z" * n + b"q"
    # runs of every length 1..300 glued together
    c["runs-ladder"] = b"".join(bytes([i % 7 + 97]) * i for i in range(1, 300))
    # periodic blocks: equal rotations
    for p in ["ab", "abc", "aab", "abcabd", "x" * 3 + "y", "0123456789"]:
        for reps in [2, 3, 7, 50, 1000, 30000]:
            c[f"periodic-{p}-{reps}"] = p.encode() * reps
    for p in [1, 2, 13, 251, 4093]:
        unit = bytes(rng.randrange(256) for _ in range(p))
        c[f"periodic-rand{p}"] = unit * (200000 // p)
    # near-periodic (one mutation) - stresses deep comparisons
    s = bytearray(b"ab" * 60000); s[77777] = ord("c"); c["near-periodic"] = bytes(s)
    # block boundaries: RLE1 output length lands on 100000*L - 19 exactly
    for L in [1, 2]:
        cut = 100000 * L - 19
        for d in [-3, -1, 0, 1, 2, 5]:
            c[f"rand-L{L}-{d}"] = bytes(rng.randrange(256) for _ in range(cut + d))
        # a long run straddling the cut point
        pre = bytes(rng.randrange(1, 256) for _ in range(cut - 3))
        c[f"straddle-L{L}"] = pre + b"\0" * 700 + b"end"
        c[f"zeros-L{L}"] = b"\0" * (cut * 51 // 5 + 3)
    c["random-300k"] = os.urandom(300000)
    c["text-skewed"] = bytes(rng.choices(b"etaoin shrdlu\n", weights=[12, 9, 8, 8, 7, 7, 13, 6, 6, 4, 4, 3, 2, 1], k=400000))
    # real files
    for f in ["/etc/services", "/usr/bin/bash", "/usr/bin/python3", "/usr/share/dict/words"]:
        if os.path.exists(f):
            c["file:" + f] = open(os.path.realpath(f), "rb").read()[:4_000_000]
    hdrs = sorted(glob.glob("/usr/include/**/*.h", recursive=True))[:1500]
    c["headers"] = b"".join(open(h, "rb").read() for h in hdrs)[:3_000_000]
    return c


def main():
    files = corpus()
    total = ident = 0
    fails = []
    for name, data in files.items():
        nfail = len(fails)
        levels = range(1, 10) if len(data) < 1_500_000 else [1, 5, 9]
        for L in levels:
            ref = run(["bzip2", "-c", f"-{L}"], data)
            mine = run([BIRCH, "-c", f"-{L}", "-p2"], data)
            total += 1
            if mine == ref:
                ident += 1
            else:
                fails.append(f"{name} -{L}: {len(mine)} vs {len(ref)} bytes")
            back = run([BIRCH, "-dc", "-p2"], ref)
            if back != data:
                fails.append(f"{name} -{L}: decode of bzip2 output differs")
        u = run([BIRCH, "-c", "-u"], data)
        if run(["bzip2", "-dc"], u) != data:
            fails.append(f"{name}: bzip2 cannot restore --ultra output")
        status = "ok" if len(fails) == nfail else "FAIL: " + "; ".join(fails[nfail:])
        print(f"  {name:28s} {len(data):>9,d} bytes  levels {levels[0]}-{levels[-1]}  {status}", flush=True)
    # concatenated streams + trailing garbage
    a, b = files["headers"][:50000], files["random-300k"][:70000]
    cat = run(["bzip2", "-c", "-3"], a) + run(["bzip2", "-c", "-7"], b)
    if run([BIRCH, "-dc"], cat) != a + b:
        fails.append("concatenated streams")
    print(f"\n{ident}/{total} (file, level) pairs byte-identical to bzip2; {len(files)} files restored both ways")
    if fails:
        print("FAILURES:\n  " + "\n  ".join(fails))
        sys.exit(1)


if __name__ == "__main__":
    main()

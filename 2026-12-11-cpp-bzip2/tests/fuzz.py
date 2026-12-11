#!/usr/bin/env python3
"""Differential fuzzing against bzip2 1.0.8 on random structured inputs.

Each case is built from random segments (small-alphabet noise, runs biased
towards the RLE1 limits, copies of earlier material, periodic stretches,
plain random bytes) so that it exercises RLE1, both of bzip2's sorting paths
and the Huffman table logic.  For every case:
  * birch -N output must equal bzip2 -N output byte for byte,
  * birch -d must restore bzip2's output,
  * bzip2 -d must restore birch --ultra output.
"""
import os, random, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
BIRCH = os.path.join(HERE, "..", "birch")
N = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
rng = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 1211)


def run(cmd, data):
    return subprocess.run(cmd, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True).stdout


def gen():
    target = rng.choice([rng.randrange(0, 64), rng.randrange(0, 4000), rng.randrange(0, 40000),
                         rng.randrange(0, 260000)])
    alpha = rng.choice([2, 3, 4, 16, 64, 256])
    base = rng.randrange(0, 256 - alpha + 1)
    out = bytearray()
    while len(out) < target:
        kind = rng.randrange(6)
        if kind == 0:
            out += bytes(base + rng.randrange(alpha) for _ in range(rng.randrange(1, 200)))
        elif kind == 1:
            n = rng.choice([rng.randrange(1, 8), rng.randrange(250, 262), rng.randrange(1, 2000)])
            out += bytes([base + rng.randrange(alpha)]) * n
        elif kind == 2 and out:
            a = rng.randrange(len(out)); b = min(len(out), a + rng.randrange(1, 3000))
            out += out[a:b]
        elif kind == 3:
            unit = bytes(base + rng.randrange(alpha) for _ in range(rng.randrange(1, 12)))
            out += unit * rng.randrange(1, 500)
        elif kind == 4:
            out += os.urandom(rng.randrange(1, 300))
        else:
            out += bytes(rng.randrange(256) for _ in range(rng.randrange(1, 50)))
    out = out[:target]
    if rng.random() < 0.05 and out:                 # whole-block periodic
        unit = bytes(out[:rng.randrange(1, min(len(out), 40) + 1)])
        out = bytearray(unit * max(1, target // len(unit)))
    return bytes(out)


def main():
    bad = 0
    sizes = 0
    for i in range(N):
        data = gen()
        sizes += len(data)
        L = rng.choice([1, 1, 2, 9]) if len(data) > 100000 else rng.randrange(1, 10)
        ref = run(["bzip2", "-c", f"-{L}"], data)
        mine = run([BIRCH, "-c", f"-{L}", "-p2"], data)
        problems = []
        if mine != ref:
            problems.append("output differs")
        if run([BIRCH, "-dc", "-p2"], ref) != data:
            problems.append("decode differs")
        if run(["bzip2", "-dc"], run([BIRCH, "-c", "-u", f"-{L}"], data)) != data:
            problems.append("ultra not restorable")
        if problems:
            bad += 1
            path = os.path.join(HERE, f"fail-{i}.bin")
            open(path, "wb").write(data)
            print(f"case {i}: {len(data)} bytes -L{L}: {', '.join(problems)} (saved {path})")
        if (i + 1) % 500 == 0:
            print(f"  {i + 1}/{N} cases, {bad} failures", flush=True)
    print(f"\nfuzz: {N - bad}/{N} random inputs ({sizes / 1e6:.1f} MB) byte-identical to bzip2 and restored both ways")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()

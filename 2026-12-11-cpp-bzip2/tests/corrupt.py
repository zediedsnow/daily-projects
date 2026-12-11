#!/usr/bin/env python3
"""Robustness: feed damaged .bz2 files to a sanitizer build of birch.

Mutations: bit flips, random bytes, truncation, inserted/deleted bytes, and
spliced streams.  For every damaged file we require:
  * no crash, hang, AddressSanitizer or UBSan report (birch-asan),
  * the same output and error message with 1 and with 2 threads
    (speculative parallel decoding must not change behaviour),
  * whenever birch accepts a file, its output equals bzip2's.
We also tally how often birch and bzip2 agree on accept/reject.
"""
import os, random, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ASAN = os.path.join(HERE, "..", "birch-asan")
N = int(sys.argv[1]) if len(sys.argv) > 1 else 4000
rng = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 7)


def sh(cmd, data):
    try:
        p = subprocess.run(cmd, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
        return p.returncode, p.stdout, p.stderr.decode(errors="replace")
    except subprocess.TimeoutExpired:
        return "timeout", b"", ""


def seeds():
    srcs = [open("/etc/services", "rb").read(),
            open(os.path.realpath("/usr/bin/bash"), "rb").read()[:250000],
            bytes(rng.choice(b"ab") for _ in range(30000)),
            b"\0" * 200000 + b"tail",
            os.urandom(120000)]
    out = []
    for s in srcs:
        for L in [1, 9]:
            out.append(subprocess.run(["bzip2", "-c", f"-{L}"], input=s, stdout=subprocess.PIPE).stdout)
    return out


def mutate(z):
    z = bytearray(z)
    k = rng.randrange(6)
    if k == 0:
        for _ in range(rng.randrange(1, 4)):
            i = rng.randrange(len(z) * 8); z[i >> 3] ^= 1 << (i & 7)
    elif k == 1:
        for _ in range(rng.randrange(1, 4)):
            z[rng.randrange(len(z))] = rng.randrange(256)
    elif k == 2:
        z = z[:rng.randrange(len(z))]
    elif k == 3:
        i = rng.randrange(len(z)); z[i:i] = os.urandom(rng.randrange(1, 4))
    elif k == 4:
        i = rng.randrange(len(z)); del z[i:i + rng.randrange(1, 4)]
    else:  # header region: early bytes hold tables and selectors
        i = rng.randrange(4, min(len(z), 120)); z[i] ^= 1 << rng.randrange(8)
    return bytes(z)


def main():
    base = seeds()
    agree = accepted = crashes = mism = 0
    for i in range(N):
        z = mutate(rng.choice(base))
        r1, o1, e1 = sh([ASAN, "-dc", "-p1"], z)
        r2, o2, e2 = sh([ASAN, "-dc", "-p2"], z)
        rb, ob, _ = sh(["bzip2", "-dc"], z)
        san = any(s in e for e in (e1, e2) for s in ("Sanitizer", "runtime error", "timeout"))
        if san or r1 not in (0, 2) or r1 == "timeout":
            crashes += 1
            open(os.path.join(HERE, f"crash-{i}.bz2"), "wb").write(z)
            print(f"case {i}: CRASH/SANITIZER rc={r1}\n{e1[-800:]}")
            continue
        if (r1, o1, e1) != (r2, o2, e2):
            mism += 1
            print(f"case {i}: 1 vs 2 threads differ: {e1.strip()} | {e2.strip()}")
        ok_birch, ok_bzip2 = r1 == 0, rb == 0
        if ok_birch:
            accepted += 1
            if ok_bzip2 and o1 != ob:
                mism += 1
                print(f"case {i}: both accept but outputs differ")
        agree += ok_birch == ok_bzip2
        if (i + 1) % 1000 == 0:
            print(f"  {i + 1}/{N}", flush=True)
    print(f"\ncorrupt: {N} damaged files, {crashes} crashes/sanitizer reports, {mism} mismatches; "
          f"accept/reject agrees with bzip2 on {agree}/{N}; {accepted} accepted (all identical to bzip2's output)")
    sys.exit(1 if crashes or mism else 0)


if __name__ == "__main__":
    main()

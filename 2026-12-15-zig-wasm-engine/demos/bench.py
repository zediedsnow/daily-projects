#!/usr/bin/env python3
"""Run every demo under tide and reference engines; check outputs agree and
report best-of-3 wall time. Engines that are not installed are skipped."""
import hashlib
import os
import shutil
import subprocess
import time

HERE = os.path.dirname(os.path.abspath(__file__))
TIDE = os.path.join(HERE, "..", "zig-out", "bin", "tide")
DEMOS = [("mandelbrot", "4"), ("nbody", "1000000"), ("sha256", "16"), ("fannkuch", "10"), ("spectral", "1000")]

ENGINES = {"tide": lambda w, a: [TIDE, "run", w, a]}
if shutil.which("wasmi"):  # cargo install wasmi_cli
    ENGINES["wasmi"] = lambda w, a: ["wasmi", w, a]
ENGINES["node (V8 JIT)"] = lambda w, a: ["node", "--no-warnings", os.path.join(HERE, "node-run.mjs"), w, a]


def run(cmd):
    t = time.perf_counter()
    out = subprocess.run(cmd, capture_output=True, check=True).stdout
    return time.perf_counter() - t, out


rows = []
for name, arg in DEMOS:
    wasm = os.path.join(HERE, name + ".wasm")
    times, outs = {}, {}
    for eng, mk in ENGINES.items():
        best = None
        for _ in range(3):
            dt, out = run(mk(wasm, arg))
            best = dt if best is None else min(best, dt)
        times[eng], outs[eng] = best, out
    same = len({hashlib.sha256(o).hexdigest() for o in outs.values()}) == 1
    rows.append((f"{name} {arg}", times, same, outs["tide"].decode().strip().splitlines()[-1]))

engs = list(ENGINES)
print("| program | " + " | ".join(engs) + " | outputs identical | last line of output |")
print("|---|" + "---:|" * len(engs) + "---|---|")
for prog, times, same, last in rows:
    print(f"| {prog} | " + " | ".join(f"{times[e]:.2f} s" for e in engs) + f" | {'yes' if same else 'NO'} | `{last}` |")

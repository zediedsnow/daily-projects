#!/usr/bin/env python3
"""Solve every .mps/.lp in the given directories with HiGHS and with pivot; compare status and objective.
usage: compare_highs.py [--pivot-args "..."] DIR_OR_FILE..."""
import json, subprocess, sys, os, time, argparse
import highspy

ap = argparse.ArgumentParser()
ap.add_argument("paths", nargs="+")
ap.add_argument("--pivot-args", default="")
ap.add_argument("--time", type=float, default=600)
ap.add_argument("--pivot", default=os.path.join(os.path.dirname(__file__), "..", "bin", "pivot"))
a = ap.parse_args()

files = []
for p in a.paths:
    if os.path.isdir(p):
        files += sorted(os.path.join(p, f) for f in os.listdir(p) if f.endswith((".mps", ".lp")))
    else:
        files.append(p)

def highs(path):
    h = highspy.Highs(); h.setOptionValue("output_flag", False)
    h.setOptionValue("time_limit", a.time)
    h.readModel(path)
    t = time.time(); h.run(); t = time.time() - t
    st = h.modelStatusToString(h.getModelStatus()).lower()
    obj = h.getInfo().objective_function_value
    st = {"optimal": "optimal", "infeasible": "infeasible", "unbounded": "unbounded",
          "primal infeasible or unbounded": "inf_or_unb"}.get(st, st)
    return st, obj, t

out = subprocess.run([a.pivot, "batch", *files, *a.pivot_args.split(), "--time", str(a.time)],
                     capture_output=True, text=True).stdout.strip().splitlines()
res = {}
for line in out:
    d = json.loads(line); res[d["name"]] = d
agree = disagree = certified = 0
tp = th = 0
print(f"{'model':12} {'status':10} {'pivot objective':>22} {'HiGHS objective':>22} {'rel.diff':>9} {'cert':>5} {'pivot s':>8} {'HiGHS s':>8}")
for f in files:
    name = os.path.splitext(os.path.basename(f))[0]
    hs, ho, ht = highs(f)
    d = res.get(name) or next((v for k, v in res.items() if k.lower() == name.lower()), None)
    if d is None:
        # pivot uses the NAME record; fall back to order
        d = res.get(list(res)[files.index(f)])
    ps, po = d["status"], d.get("objective")
    ok = ps == hs or (hs == "inf_or_unb" and ps in ("infeasible", "unbounded"))
    rel = 0.0
    if ok and ps == "optimal":
        rel = abs(po - ho) / max(1.0, abs(ho))
        ok = rel <= 1e-6
    agree += ok; disagree += not ok
    certified += bool(d.get("cert_ok"))
    tp += d["seconds"]; th += ht
    print(f"{name:12} {ps:10} {po if po is not None else float('nan'):22.12g} {ho:22.12g} {rel:9.1e} {('yes' if d.get('cert_ok') else 'NO'):>5} {d['seconds']:8.3f} {ht:8.3f} {'' if ok else '<-- MISMATCH ' + hs}")
print(f"\n{agree}/{len(files)} agree with HiGHS, {certified}/{len(files)} exact certificates verified, total time pivot {tp:.1f}s, HiGHS {th:.1f}s")

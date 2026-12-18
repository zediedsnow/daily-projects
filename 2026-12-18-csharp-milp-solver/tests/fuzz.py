#!/usr/bin/env python3
"""Differential fuzzer: random LPs and MIPs (every row and bound type, infeasible and unbounded
cases included) solved by pivot and by HiGHS. Statuses and objectives must agree, and pivot's
returned point is re-checked here for bounds, rows, integrality and objective.

usage: fuzz.py [--count N] [--seed S] [--mip-fraction F] [--keep]"""
import argparse, json, os, random, subprocess, sys, tempfile, time
from fractions import Fraction
import highspy

ap = argparse.ArgumentParser()
ap.add_argument("--count", type=int, default=1000)
ap.add_argument("--seed", type=int, default=1)
ap.add_argument("--mip-fraction", type=float, default=0.5)
ap.add_argument("--max-size", type=int, default=30)
ap.add_argument("--keep", action="store_true")
ap.add_argument("--pivot", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "bin", "pivot"))
a = ap.parse_args()
rng = random.Random(a.seed)

def num():
    r = rng.random()
    if r < 0.7: return str(rng.randint(-9, 9))
    if r < 0.9: return f"{rng.randint(-99, 99) / 10:.1f}"
    return f"{rng.randint(-999, 999) / 100:.2f}"

def instance(k, mip):
    n = rng.randint(1, a.max_size); m = rng.randint(1, a.max_size)
    dens = rng.uniform(0.15, 0.9)
    style = rng.random()
    cols = []
    for j in range(n):
        r = rng.random()
        if r < 0.45: lb, ub = "0", None
        elif r < 0.75: l = rng.randint(-5, 3); lb, ub = str(l), str(l + rng.randint(0, 8))
        elif r < 0.85: lb, ub = None, None
        elif r < 0.93: lb, ub = None, str(rng.randint(-3, 6))
        else: v = num(); lb, ub = v, v
        isint = mip and rng.random() < 0.7
        if isint and lb is not None and lb == ub and rng.random() < 0.9: lb = ub = str(rng.randint(-5, 5))
        cols.append(dict(lb=lb, ub=ub, int=isint, c=num() if rng.random() < 0.85 else "0"))
    def inside(c):
        import math
        lo = Fraction(c["lb"]) if c["lb"] is not None else None
        hi = Fraction(c["ub"]) if c["ub"] is not None else None
        if lo is not None and hi is not None:
            if c["int"]:
                a_, b_ = math.ceil(lo), math.floor(hi)
                return Fraction(rng.randint(a_, b_)) if a_ <= b_ else lo
            return lo + (hi - lo) * Fraction(rng.randint(0, 4), 4)
        if lo is not None: return (math.ceil(lo) if c["int"] else lo) + rng.randint(0, 3)
        if hi is not None: return (math.floor(hi) if c["int"] else hi) - rng.randint(0, 3)
        return Fraction(rng.randint(-3, 3))
    pt = [inside(c) for c in cols]
    rows = []
    for i in range(m):
        coefs = {j: num() for j in range(n) if rng.random() < dens}
        coefs = {j: v for j, v in coefs.items() if Fraction(v) != 0}
        if not coefs: continue
        # anchor the rhs around a point inside the bounds so that most instances are feasible
        act = sum(Fraction(v) * pt[j] for j, v in coefs.items())
        r = rng.random()
        slack = Fraction(rng.randint(0, 6))
        if style < 0.08: slack = -slack - 1  # often infeasible
        if r < 0.4: t, rhs, rng_ = "L", act + slack, None
        elif r < 0.75: t, rhs, rng_ = "G", act - slack, None
        elif r < 0.9: t, rhs, rng_ = "E", act, None
        else: t, rhs, rng_ = "L", act + slack, str(rng.randint(0, 6))
        rows.append(dict(t=t, coefs=coefs, rhs=rhs, range=rng_))
    sense = "MAX" if rng.random() < 0.4 else "MIN"
    return dict(name=f"f{k:05d}", n=n, cols=cols, rows=rows, sense=sense)

def fmt(fr):
    """exact decimal text (all generated data has denominators 2^a 5^b)"""
    fr = Fraction(fr)
    if fr.denominator == 1: return str(fr.numerator)
    from decimal import Decimal, getcontext
    getcontext().prec = 60
    d = Decimal(fr.numerator) / Decimal(fr.denominator)
    assert Fraction(d) == fr
    return format(d, "f")

def write_mps(inst, path):
    L = [f"NAME {inst['name']}", "OBJSENSE", f"    {inst['sense']}", "ROWS", " N obj"]
    for i, r in enumerate(inst["rows"]): L.append(f" {r['t']} r{i}")
    L.append("COLUMNS")
    inint = False
    for j, c in enumerate(inst["cols"]):
        if c["int"] and not inint: L.append(" M1 'MARKER' 'INTORG'"); inint = True
        if not c["int"] and inint: L.append(" M2 'MARKER' 'INTEND'"); inint = False
        ents = [("obj", c["c"])] + [(f"r{i}", r["coefs"][j]) for i, r in enumerate(inst["rows"]) if j in r["coefs"]]
        for rn, v in ents: L.append(f" x{j} {rn} {v}")
    if inint: L.append(" M3 'MARKER' 'INTEND'")
    L.append("RHS")
    for i, r in enumerate(inst["rows"]): L.append(f" rhs r{i} {fmt(r['rhs'])}")
    if any(r["range"] for r in inst["rows"]):
        L.append("RANGES")
        for i, r in enumerate(inst["rows"]):
            if r["range"]: L.append(f" rng r{i} {r['range']}")
    L.append("BOUNDS")
    for j, c in enumerate(inst["cols"]):
        lb, ub = c["lb"], c["ub"]
        if lb is None and ub is None: L.append(f" FR bnd x{j}"); continue
        if lb is not None and ub is not None and Fraction(lb) == Fraction(ub): L.append(f" FX bnd x{j} {lb}"); continue
        if lb is None: L.append(f" MI bnd x{j}")
        elif lb != "0": L.append(f" LO bnd x{j} {lb}")
        if ub is not None: L.append(f" UP bnd x{j} {ub}")
        elif c["int"]: L.append(f" PL bnd x{j}")
    L.append("ENDATA")
    open(path, "w").write("\n".join(L) + "\n")

def highs(path):
    h = highspy.Highs(); h.setOptionValue("output_flag", False)
    h.setOptionValue("mip_rel_gap", 0.0); h.setOptionValue("mip_abs_gap", 0.0)
    h.setOptionValue("time_limit", 30.0)
    h.readModel(path); h.run()
    st = h.modelStatusToString(h.getModelStatus()).lower()
    st = {"primal infeasible or unbounded": "inf_or_unb"}.get(st, st)
    return st, h.getInfo().objective_function_value

def check_point(inst, x):
    """independent feasibility check of pivot's point (floating tolerance)"""
    for j, c in enumerate(inst["cols"]):
        if c["lb"] is not None and x[j] < float(c["lb"]) - 1e-6: return f"x{j} below lb"
        if c["ub"] is not None and x[j] > float(c["ub"]) + 1e-6: return f"x{j} above ub"
        if c["int"] and abs(x[j] - round(x[j])) > 1e-6: return f"x{j} fractional"
    for i, r in enumerate(inst["rows"]):
        s = sum(float(v) * x[j] for j, v in r["coefs"].items())
        b = float(r["rhs"]); tol = 1e-6 * (1 + abs(b))
        lo, hi = {"L": (-1e300, b), "G": (b, 1e300), "E": (b, b)}[r["t"]]
        if r["range"]: lo, hi = b - abs(float(r["range"])), b
        if s < lo - tol or s > hi + tol: return f"row r{i} violated ({s} not in [{lo},{hi}])"
    return None

tmp = tempfile.mkdtemp(prefix="pivot-fuzz-")
insts = []
for k in range(a.count):
    inst = instance(k, rng.random() < a.mip_fraction)
    if not inst["rows"]: continue
    p = os.path.join(tmp, inst["name"] + ".mps"); write_mps(inst, p)
    insts.append((inst, p))
t0 = time.time()
out = subprocess.run([a.pivot, "batch", tmp, "--time", "60"], capture_output=True, text=True).stdout.splitlines()
tp = time.time() - t0
res = {json.loads(l)["name"]: json.loads(l) for l in out}
stats = dict(skipped=0, search_infeasible=0, total=0, agree=0, lp=0, mip=0, optimal=0, infeasible=0, unbounded=0, certified=0, cert_attempted=0)
bad = []
t0 = time.time()
for inst, p in insts:
    hs, ho = highs(p)
    d = res[inst["name"]]
    if hs == "time limit reached": stats["skipped"] += 1; continue
    ps, po = d["status"], d.get("objective")
    mip = any(c["int"] for c in inst["cols"])
    stats["total"] += 1; stats["mip" if mip else "lp"] += 1
    ok = ps == hs or (hs == "inf_or_unb" and ps in ("infeasible", "unbounded"))
    why = None if ok else f"status pivot={ps} highs={hs}"
    if ok and ps == "optimal":
        if abs(po - ho) > 1e-6 * max(1, abs(ho)): ok, why = False, f"objective pivot={po} highs={ho}"
        elif d.get("x") is None: ok, why = False, "no solution"
        else:
            err = check_point(inst, d["x"])
            if err: ok, why = False, "point: " + err
            else:
                obj = sum(float(c["c"]) * d["x"][j] for j, c in enumerate(inst["cols"]))
                if abs(obj - po) > 1e-6 * max(1, abs(po)): ok, why = False, f"reported objective {po} but point gives {obj}"
    if ps in ("optimal", "infeasible", "unbounded"): stats[ps] += 1
    if "cert_ok" in d:
        if d.get("cert_detail", "").startswith("infeasibility found by search"): stats["search_infeasible"] += 1
        else: stats["cert_attempted"] += 1; stats["certified"] += d["cert_ok"]
    if ok: stats["agree"] += 1
    else: bad.append((inst["name"], why, p))
th = time.time() - t0
print(f"{stats['agree']}/{stats['total']} agree with HiGHS ({stats['lp']} LPs, {stats['mip']} MIPs; "
      f"{stats['optimal']} optimal, {stats['infeasible']} infeasible, {stats['unbounded']} unbounded)")
if stats["skipped"]: print(f"({stats['skipped']} instances skipped: HiGHS hit its 30 s limit)")
print(f"exact certificates: {stats['certified']}/{stats['cert_attempted']} verified"
      f" (+{stats['search_infeasible']} MIPs proven infeasible by exhausting the search tree, which has no compact certificate)   time: pivot {tp:.1f}s, HiGHS {th:.1f}s")
for name, why, p in bad[:20]: print("  MISMATCH", name, why, p)
if not a.keep and not bad:
    for _, p in insts: os.remove(p)
    os.rmdir(tmp)
sys.exit(1 if bad else 0)

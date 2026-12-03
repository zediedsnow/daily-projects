#!/usr/bin/env python3
"""Differential tests for tessera against two independent implementations:

  * scipy.spatial.Delaunay (Qhull)              - plain Delaunay triangulations
  * Jonathan Shewchuk's Triangle (pip `triangle`) - Delaunay, constrained
    Delaunay, and quality-mesh reference numbers

Requires: go, numpy, scipy, triangle   (pip install numpy scipy triangle)
"""
import os, random, subprocess, sys, tempfile, time
import numpy as np
from scipy.spatial import Delaunay
import triangle as tr

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(HERE, "tessera")
subprocess.run(["go", "build", "-o", BIN, "."], cwd=HERE, check=True)


def canon(tris):
    out = set()
    for a, b, c in tris:
        a, b, c = int(a), int(b), int(c)
        m = min(a, b, c)
        while a != m:
            a, b, c = b, c, a
        out.add((a, b, c))
    return out


def orient(a, b, c):
    return (a[0] - c[0]) * (b[1] - c[1]) - (a[1] - c[1]) * (b[0] - c[0])


def ccw(tris, pts):
    out = []
    for a, b, c in tris:
        if orient(pts[a], pts[b], pts[c]) < 0:
            b, c = c, b
        out.append((a, b, c))
    return out


def run_delaunay(pts):
    inp = "\n".join(f"{x!r} {y!r}" for x, y in pts)
    r = subprocess.run([BIN, "delaunay"], input=inp, capture_output=True, text=True, check=True)
    return [tuple(map(int, l.split())) for l in r.stdout.splitlines()]


def run_cdt(pts, segs):
    with tempfile.NamedTemporaryFile("w", suffix=".poly", delete=False) as f:
        f.write(f"{len(pts)} 2 0 0\n")
        for i, (x, y) in enumerate(pts):
            f.write(f"{i} {x!r} {y!r}\n")
        f.write(f"{len(segs)} 0\n")
        for i, (a, b) in enumerate(segs):
            f.write(f"{i} {a} {b}\n")
        f.write("0\n")
        name = f.name
    r = subprocess.run([BIN, "cdt", name], capture_output=True, text=True, check=True)
    os.unlink(name)
    return [tuple(map(int, l.split())) for l in r.stdout.splitlines()]


def distributions(rng, n):
    yield "uniform", [(rng.random(), rng.random()) for _ in range(n)]
    yield "gaussian", [(rng.gauss(0, 1), rng.gauss(0, 1)) for _ in range(n)]
    yield "clustered", [(rng.gauss(cx, 1e-3), rng.gauss(cy, 1e-3))
                        for cx, cy in [(rng.random(), rng.random()) for _ in range(max(1, n // 50))]
                        for _ in range(50)][:n]
    yield "offset 1e9", [(1e9 + rng.random(), 1e9 + rng.random()) for _ in range(n)]


def test_delaunay():
    rng = random.Random(7)
    sizes = [3, 4, 5, 8, 13, 50, 200, 1000, 5000, 20000]
    total = agree_q = agree_t = 0
    qmiss = {}
    for rep in range(6):
        for n in sizes:
            for name, pts in distributions(rng, n):
                pts = list(dict.fromkeys(pts))
                if len(pts) < 3:
                    continue
                ours = canon(run_delaunay(pts))
                arr = np.array(pts)
                q = canon(ccw(Delaunay(arr).simplices, pts))
                t = canon(ccw(tr.triangulate({"vertices": arr})["triangles"], pts))
                total += 1
                agree_q += ours == q
                if ours != q:
                    qmiss[name] = qmiss.get(name, 0) + 1
                agree_t += ours == t
                if ours != t:
                    print(f"  mismatch vs Triangle: {name} n={n}: {len(ours ^ t)} triangles differ")
    print(f"Delaunay: identical to Triangle on {agree_t}/{total} point sets, to Qhull on {agree_q}/{total}")
    if qmiss:
        print("  Qhull (inexact arithmetic) disagrees on: " + ", ".join(f"{k} x{v}" for k, v in sorted(qmiss.items())))
    return agree_t == total


def segs_intersect(p1, p2, p3, p4):
    d1, d2 = orient(p3, p4, p1), orient(p3, p4, p2)
    d3, d4 = orient(p1, p2, p3), orient(p1, p2, p4)
    return (d1 > 0) != (d2 > 0) and (d3 > 0) != (d4 > 0)


def random_pslg(rng, n, m):
    pts = [(rng.random(), rng.random()) for _ in range(n)]
    segs, used = [], set()
    tries = 0
    while len(segs) < m and tries < 40 * m:
        tries += 1
        a, b = rng.sample(range(n), 2)
        if (min(a, b), max(a, b)) in used:
            continue
        # prefer short-ish segments so the constraints are interesting
        if (pts[a][0] - pts[b][0]) ** 2 + (pts[a][1] - pts[b][1]) ** 2 > 0.15:
            continue
        ok = True
        for c, d in segs:
            if len({a, b, c, d}) == 4 and segs_intersect(pts[a], pts[b], pts[c], pts[d]):
                ok = False
                break
        if ok:
            segs.append((a, b))
            used.add((min(a, b), max(a, b)))
    return pts, segs


def test_cdt():
    rng = random.Random(11)
    total = agree = constrained_differs = 0
    t0 = time.time()
    for rep in range(300):
        n = rng.choice([10, 30, 100, 400, 1500])
        pts, segs = random_pslg(rng, n, n // 2)
        ours = canon(run_cdt(pts, segs))
        out = tr.triangulate({"vertices": np.array(pts), "segments": np.array(segs).reshape(-1, 2)}, "pc")
        if len(out["vertices"]) != len(pts):
            continue  # Triangle added Steiner points; not a pure CDT comparison
        theirs = canon(ccw(out["triangles"], pts))
        plain = canon(ccw(Delaunay(np.array(pts)).simplices, pts))
        total += 1
        agree += ours == theirs
        constrained_differs += plain != theirs
        if ours != theirs:
            print(f"  CDT mismatch n={n} segs={len(segs)}: {len(ours ^ theirs)} triangles differ")
    print(f"CDT: identical to Triangle on {agree}/{total} random PSLGs "
          f"({constrained_differs} of which differ from the unconstrained Delaunay) in {time.time() - t0:.1f}s")
    return agree == total


def test_mesh():
    print("Quality meshing (tessera vs Triangle, same .poly, same angle bound):")
    print(f"  {'shape':6} {'q':>3} | {'tessera verts':>13} {'min angle':>9} {'area':>17} | {'Triangle verts':>14} {'min angle':>9} {'area':>17}")
    ok = True
    for shape in ["lake", "gear", "star"]:
        poly = subprocess.run([BIN, "demo", shape], capture_output=True, text=True, check=True).stdout
        with tempfile.NamedTemporaryFile("w", suffix=".poly", delete=False) as f:
            f.write(poly)
            name = f.name
        lines = [l.split() for l in poly.splitlines()]
        nv = int(lines[0][0])
        V = np.array([[float(l[1]), float(l[2])] for l in lines[1:1 + nv]])
        ns = int(lines[1 + nv][0])
        S = np.array([[int(l[1]), int(l[2])] for l in lines[2 + nv:2 + nv + ns]])
        nh = int(lines[2 + nv + ns][0])
        H = np.array([[float(l[1]), float(l[2])] for l in lines[3 + nv + ns:3 + nv + ns + nh]])
        for q in [20, 30, 33]:
            r = subprocess.run([BIN, "mesh", name, "-q", str(q)], capture_output=True, text=True, check=True).stdout
            info = {l[:12].strip(): l[12:].strip() for l in r.splitlines()}
            verts = int(info["output"].split()[0])
            mina = float(info["min angle"].split()[0])
            area = float(info["area"])
            valid = "valid" in info
            T = tr.triangulate({"vertices": V, "segments": S, "holes": H}, f"pq{q}")
            P, Tri = T["vertices"], T["triangles"]
            a, b, c = P[Tri[:, 0]], P[Tri[:, 1]], P[Tri[:, 2]]
            tarea = float(np.sum(np.abs((b - a)[:, 0] * (c - a)[:, 1] - (b - a)[:, 1] * (c - a)[:, 0])) / 2)
            def angs(a, b, c):
                la, lb, lc = np.linalg.norm(b - c, axis=1), np.linalg.norm(c - a, axis=1), np.linalg.norm(a - b, axis=1)
                A = np.degrees(np.arccos(np.clip((lb**2 + lc**2 - la**2) / (2 * lb * lc), -1, 1)))
                B = np.degrees(np.arccos(np.clip((la**2 + lc**2 - lb**2) / (2 * la * lc), -1, 1)))
                return np.minimum(A, np.minimum(B, 180 - A - B))
            tmin = float(angs(a, b, c).min())
            print(f"  {shape:6} {q:>3} | {verts:>13} {mina:>8.2f}° {area:>17.10f} | {len(P):>14} {tmin:>8.2f}° {tarea:>17.10f}")
            if not valid or abs(area - tarea) > 1e-9 * tarea:
                ok = False
        os.unlink(name)
    return ok


if __name__ == "__main__":
    ok = test_delaunay() if "--mesh-only" not in sys.argv else True
    ok &= test_cdt() if "--mesh-only" not in sys.argv else True
    ok &= test_mesh()
    print("ALL PASS" if ok else "FAILURES")
    sys.exit(0 if ok else 1)

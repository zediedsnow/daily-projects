# tessera: robust Delaunay triangulation and quality meshing in Go

Tessera is a triangle mesh generator written from scratch in Go, using only the standard library. It does three jobs:

- **Delaunay triangulation** of point sets: about 0.5 M points/s.
- **Constrained Delaunay triangulation (CDT)** of planar straight-line graphs, which are points plus segments that must appear as edges.
- **Ruppert-style quality meshing.** It fills a domain with holes, cracks and interior points using triangles whose angles are all at least *q* degrees, and can also cap triangle area.

All geometric decisions go through **exact** `orient2d` and `incircle` predicates. A fast floating-point filter handles almost every call. When the filter can't be sure, the predicate falls back to Shewchuk-style floating-point expansion arithmetic, which is exact. So the output stays correct on integer grids, cocircular points, near-collinear input and points spaced one ulp apart.

![three meshes and the robustness plot](screenshot.png)

## Why it's interesting

Delaunay code looks easy until it meets real input. With plain `double` arithmetic, "is this point left of that line?" gives wrong answers near the line. The bottom-left panel above reproduces the classic experiment by Kettner, Mehlhorn, Pion, Schirra and Yap: naive arithmetic gets 17.5% of the grid wrong. A wrong answer during point location or flipping can make the walk loop forever, produce crossing edges or crash. Tessera uses adaptive exact predicates, so on the bottom-right panel the line comes out clean.

Every output is checked against independent implementations:

| check | result |
|---|---|
| `orient2d` vs exact `big.Rat` (generic, near-collinear, ulp grids, exact Pythagorean cocircles) | **0 / 200,000 wrong** (naive floats: 21,530 wrong) |
| `incircle` vs exact `big.Rat` | **0 / 200,000 wrong** (naive floats: 37,903 wrong) |
| Delaunay vs Shewchuk's **Triangle**, 240 point sets (uniform, Gaussian, tight clusters, points offset by 1e9), 3 to 20,000 points each | **240 / 240 identical** |
| same sets vs **Qhull** (`scipy.spatial.Delaunay`) | 188 / 240. Qhull's inexact arithmetic disagrees on all 52 "offset 1e9" sets. |
| CDT vs **Triangle** `-pc`, 300 random PSLGs (268 of them differ from the plain Delaunay triangulation) | **300 / 300 identical** |
| degenerate stress cases: 60×60 integer grid, 2,000 points on a circle, near-collinear runs, heavy duplication, a 40×40 grid at 2⁻⁵⁰ spacing | exact local-Delaunay check on every edge, Euler count `T = 2n − 2 − h` |
| quality meshes | every triangle meets the angle bound; area matches Triangle to 1e-12; no encroached subsegment remains |

Quality meshing uses the same `.poly` input and the same minimum angle as Triangle (`-pq`). Vertex counts are compared below:

```
  shape    q | tessera verts min angle              area | Triangle verts min angle              area
  lake    20 |           578    20.03°    307.0680554560 |            560    20.04°    307.0680554556
  lake    30 |          1003    30.06°    307.0680554560 |            945    30.03°    307.0680554556
  lake    33 |          1407    33.01°    307.0680554560 |           1147    33.04°    307.0680554556
  gear    20 |           431    20.07°    213.6739520480 |            430    20.29°    213.6739520483
  gear    30 |           636    30.14°    213.6739520480 |            634    30.17°    213.6739520483
  gear    33 |           821    33.06°    213.6739520480 |            790    33.17°    213.6739520483
  star    20 |            94    19.39°     96.6564558308 |            125    19.39°     96.6564558308
  star    30 |           172    19.39°     96.6564558308 |            206    19.39°     96.6564558308
  star    33 |           285    19.39°     96.6564558308 |            271    19.39°     96.6564558308
```

The star's tips are 19.39° in the input itself, so no mesher can do better than that there.

Speed for 1 M uniform random points on the build machine: tessera **2.0 s**, Triangle 1.5 s, Qhull 8.1 s. None of the 18 M predicate calls in that run needed exact arithmetic. Quality-meshing the lake down to 980,212 triangles with `-q 30 -a 0.0005` takes 2.4 s.

## Build & run

Requires Go ≥ 1.24. There are no dependencies.

```sh
go build -o tessera .

./tessera selftest                              # exact-arithmetic + degenerate-input checks
./tessera bench 1000000                         # random points, timed and validated

./tessera demo lake > lake.poly                 # demos: lake, gear, star
./tessera mesh lake.poly -q 30 -svg lake.svg    # quality mesh, drawn as SVG
./tessera mesh lake.poly -q 30 -a 0.01 -o lake  # also writes lake.node / lake.ele
./tessera cdt lake.poly                         # pure CDT, no Steiner points
printf '0 0\n1 0\n0 1\n1 1\n0.5 0.5\n' | ./tessera delaunay
./tessera robust robust.png                     # the naive-vs-robust plot
```

Input uses [Triangle's `.poly` format](https://www.cs.cmu.edu/~quake/triangle.poly.html): vertices, segments and hole seed points. Output is `.node` and `.ele` files, or an SVG with triangles coloured by their smallest angle.

To rerun the differential tests and the screenshot, install `numpy`, `scipy`, `triangle` and `playwright`, then run:

```sh
python3 verify.py         # Delaunay vs Triangle & Qhull, CDT vs Triangle, mesh quality vs Triangle
python3 screenshot.py
```

Sample output:

```
$ ./tessera mesh lake.poly -q 30
input        325 vertices, 321 segments, 2 holes
output       1003 vertices, 1688 triangles (678 Steiner points, 4 segment splits)
min angle    30.06 deg   (target 30.0; 0 triangles below target, 0 skipped at sharp input corners)
max angle    119.29 deg
area         307.068055456
histogram    [30-40) 633  [40-50) 587  [50-60) 468
time         CDT 820µs, refinement 3.016ms
valid        constrained-Delaunay, all segments present, no encroached subsegments
```

## How it works

| file | what it contains |
|---|---|
| `predicates.go` | `Orient` and `InCircle`. A forward error-bound filter handles most calls. Otherwise the predicate evaluates the determinant exactly as a floating-point *expansion*, built from TwoSum, FMA-based TwoProduct, Grow-Expansion and Scale-Expansion with zero elimination. Explicit `float64()` conversions stop Go from fusing operations behind the error bound's back. |
| `mesh.go` | Triangle-based data structure: three vertices and three neighbours per triangle. **Ghost triangles** `(a, b, ∞)` cover the outside of the hull, so there is no super-triangle and no boundary special case. Points are inserted with **Bowyer–Watson**: a remembering stochastic walk finds the point, a depth-first search collects the cavity of triangles whose circumcircle contains it, then a fan replaces the cavity. A ghost's "circumcircle" is the open half-plane outside its edge plus the open edge itself, so points outside the hull take the same code path. Insertion order is **BRIO**: geometrically growing random rounds, each sorted along a Hilbert curve. |
| `cdt.go` | **Segment recovery.** It walks along the segment, deletes the triangles it crosses, and retriangulates the two pseudo-polygons with **Anglada's** recursive algorithm, which yields exactly the CDT. A vertex lying exactly on a segment splits it. **Carving** flood-fills from the hull and from the hole seeds without crossing constrained edges. |
| `refine.go` | **Ruppert / Shewchuk refinement** on the CDT, in two rules. (1) A subsegment whose diametral circle contains a visible vertex is split, at its midpoint or on power-of-two **concentric shells** around a sharp input corner. (2) The worst-quality triangle (kept in a priority heap) gets its **Üngör off-center**, or its circumcenter, inserted. If that point would encroach a subsegment, the subsegment is split instead. Encroachment is found by a dry-run cavity search. During refinement the cavity search is *constrained* (it never crosses a segment), so the mesh stays a CDT throughout. Triangles at very sharp input corners, which no algorithm can fix, are recognised by the shell rule and skipped. |
| `io.go`, `demo.go`, `selftest.go` | `.poly`, `.node` and `.ele` I/O, SVG output, demo domains, exact `big.Rat` reference predicates, and the robustness plot. |

Limitations: input segments must not cross each other, as in Triangle's `-p` without automatic intersection handling. Coordinates must stay far enough from overflow and underflow that the expansion products remain exact (roughly 1e-140 to 1e140).

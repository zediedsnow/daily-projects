# tumble: 2D rigid-body physics in Dart

A Box2D-style rigid-body physics engine written from scratch in Dart, with no packages. The same code runs natively on the Dart VM (tests, benchmark) and in the browser through `dart compile js` (interactive demo).

![Pyramid, bridge, dominoes and motor car scenes](screenshot.png)

## Why it's interesting

Stacking boxes looks trivial, but a 20-row pyramid that stands still is a demanding stress test for a physics engine. Each contact is an inequality constraint (bodies may push, never pull), friction is bounded by the normal force, and support has to travel through 20 layers in a handful of solver iterations per frame. tumble implements the techniques that make this work and measures what each one contributes:

* **Narrow phase:** separating-axis tests plus reference-face clipping produce 1–2-point contact manifolds. Each point carries a **feature id** (which edge/vertex pair created it), so impulses from the last frame can be carried over.
* **Sequential impulses** (Catto): accumulated-impulse clamping, Coulomb friction cones, restitution with a velocity threshold.
* **Warm starting:** each solve starts from last frame's impulses (100% of points match in a resting stack).
* **2×2 block LCP solver:** two-point manifolds are solved exactly by enumerating the four complementarity cases.
* **Non-linear Gauss-Seidel position correction:** penetration is fixed on positions without feeding energy into velocities.
* **Dynamic AABB tree** broad phase: surface-area-heuristic insertion, tree rotations to stay balanced, and fat AABBs with motion prediction.
* **Joints:** revolute (pin) joint with a torque-limited motor, plus a soft mouse joint for dragging.

### The ablation

Each solver feature is switched off in turn on the same 20-row pyramid (each row from `dart run bin/verify.dart`):

```
full solver       stands | x-creep    0.48 mm | max tilt   0.215 deg | deepest   6.60 mm | top y 19.397
no block solver   stands | x-creep    0.59 mm | max tilt   0.218 deg | deepest   6.64 mm | top y 19.397
no warm starting  FALLS  | x-creep 2879.23 mm | max tilt 353.461 deg | deepest 308.92 mm | top y  5.356
no position NGS   stands | x-creep    0.05 mm | max tilt   0.373 deg | deepest  49.58 mm | top y 19.122
```

Without warm starting the pyramid collapses. Without position correction it stands but sinks 5 cm into itself. With everything on, it rests at exactly the height the solver targets: 19.5 m minus 20 contacts × 5 mm slop = 19.40 m.

## Build and run

You need the Dart SDK (3.5 or newer). No packages are downloaded.

```sh
dart run bin/verify.dart          # 26 checks against independent oracles (~20 s)
dart compile exe bin/bench.dart -o bench && ./bench

# Browser demo (main.dart.js is prebuilt and committed; rebuild with:)
dart compile js -O2 web/main.dart -o web/main.dart.js
open web/index.html               # or any static file server
```

In the demo, click empty space to spawn shapes and drag bodies with the mouse. Five scenes are available: pyramid, dominoes, a rope bridge with cargo, a ball pit, and a motor car. The *contacts* checkbox draws every contact point with its normal impulse.

## Verification

Every check compares the engine against something independent of it: closed-form physics, a different geometric algorithm, or brute force.

```
PASS  box mass & inertia vs closed form            1000 boxes, worst rel err 2.8e-15
PASS  polygon mass/centroid/inertia vs Green       5000 random hulls, worst err 4.1e-14
PASS  convex hull (CCW, convex, contains input)    20000 random point sets, 0 violations
PASS  circle-circle: detection & depth             100000 pairs, 0 wrong
PASS  polygon-circle: detection, depth, normal     200000 pairs vs exact distance (34249 overlapping), 0 wrong
PASS  polygon-polygon: overlap detection           199995 pairs vs clip-area oracle (43708 overlapping), 0 wrong
PASS  polygon-polygon: normal is min translation   vs Minkowski-difference depth: 43492/43708 exact, rest within 0.1*slop hysteresis
PASS  polygon-polygon: contact points in overlap   0 points off
PASS  dynamic AABB tree vs brute force             10800000 pair checks over 300 frames, 139849 re-inserts, 0 mismatches
PASS  dynamic AABB tree stays balanced             600 leaves, max height 11 (log2 n = 9.2, bound 21)
PASS  head-on collisions vs Newton restitution law 300 random mass/speed/e, worst rel err 1.7e-15
PASS  linear momentum conserved in a melee         120 bodies, up to 138 touching pairs, worst drift 1.1e-16 (relative)
PASS  physical pendulum period (L=2.0 m, 4 deg)    measured 2.82596 s vs theory 2.82597 s (0.000%)
PASS  physical pendulum period (L=5.0 m, 3 deg)    measured 4.44749 s vs theory 4.44749 s (0.000%)
PASS  static friction holds on 15 deg incline      tan = 0.268 < mu: moved 0.0000 mm in 1 s
PASS  static friction holds on 22 deg incline      tan = 0.404 < mu: moved 0.0000 mm in 1 s
PASS  kinetic friction on 35 deg incline           a = -1.6400 vs g(sin - mu cos) = -1.6400 m/s^2 (0.00%)
PASS  kinetic friction on 45 deg incline           a = -3.5355 vs g(sin - mu cos) = -3.5355 m/s^2 (0.00%)
PASS  bounce height ratio = e^2                    e = 0.8: h2/h1 = 0.6450 vs 0.6400 (first peaks 6.441, 4.154, 2.682 m)
PASS  motor: torque-limited spin-up then speed lock w(0.5 s) = 0.6366 rad/s exact, then 5.000000 (target 5)
PASS  hanging 30-link chain + 20x heavier weight   max joint gap 3.070 mm < slop 5.0 mm (8 vel / 3 pos iterations)
PASS  whipping chain: joint error shrinks with iterations max gap 73.97 -> 49.21 -> 36.59 mm at 8/3 -> 16/8 -> 40/20 iterations
PASS  inelastic pile never gains energy            150 bodies: max E - E0 = 0.00e+0 J, final KE 0.0000 J
PASS  bit-for-bit deterministic replay             220-body ball pit, 400 steps, 12280 chars of state compared
PASS  20-row pyramid (210 boxes) stands still      horizontal creep over 10 s: 0.48 mm
PASS  pyramid rests at NGS equilibrium height      top box y = 19.397 vs 19.5 - 20*slop = 19.400

26/26 checks passed in 20.6 s
```

Notes on the oracles:

* **Polygon overlap:** checked against the area of the Sutherland–Hodgman intersection polygon.
* **Contact normal:** checked against the penetration depth from the Minkowski difference A − B. Pushing B along the reported normal by exactly that depth must separate the shapes. In 216 of 43,708 cases the engine deliberately keeps face A even though face B is up to 0.1·slop shallower. Box2D does the same thing so that manifolds don't flip back and forth between frames.
* **Mass properties:** checked with Green's-theorem second-moment formulas, which differ from the engine's triangle-fan integration.
* **Pendulum period:** compared with the physical-pendulum formula plus its finite-amplitude series correction.

## Benchmark

Native AOT build, one core, 600 steps after a 2 s warm-up:

```
scene        bodies  contacts  points   ms/step
pyramid         211       511     953     1.511
dominoes         63       134     222     0.304
bridge           45        27      34     0.094
ball pit        223       395     464     0.990
motor car       56        55      76     0.140
```

## How it works

| file | what's in it |
|---|---|
| `lib/math.dart` | `Vec2`, `Rot`, `Xf` (rigid transform), `Mat22`, `AABB` |
| `lib/shapes.dart` | circles and convex polygons (monotone-chain hull with vertex welding); mass, centroid and inertia by triangle fan |
| `lib/collision.dart` | circle/circle, polygon/circle and polygon/polygon manifolds in local coordinates, with feature ids |
| `lib/broadphase.dart` | dynamic AABB tree: SAH insertion, rotations, fat boxes, a `validate()` invariant checker |
| `lib/world.dart` | bodies, contact lifetime (created when fat AABBs overlap, destroyed when they stop), the step loop |
| `lib/contact_solver.dart` | velocity constraints, warm starting, friction, block solver, NGS position solver |
| `lib/joints.dart` | revolute joint with motor; soft mouse joint |
| `lib/scenes.dart` | the demo and benchmark scenes |
| `web/` | canvas renderer and UI compiled with dart2js |

Each step works like this:

1. **Broad phase.** Every proxy whose fat AABB moved queries the tree, and new overlapping pairs become `Contact`s. Static/static pairs and pairs joined by a joint are skipped.
2. **Narrow phase.** Each contact recomputes its manifold. New points whose feature id matches an old point inherit that point's normal and tangent impulses.
3. **Velocities.** Gravity and damping are integrated, then the constraints are built: effective masses, the restitution bias, and the block-solver matrix *K* (dropped if its condition number exceeds 1000). Warm-start impulses are applied. Then come 8 Gauss-Seidel sweeps over the joints and contacts. Friction is solved before the normal constraint, so non-penetration is the last thing each sweep enforces.
4. **Positions.** Positions are integrated (with per-step translation and rotation clamps), then up to 3 NGS sweeps. Each sweep re-evaluates penetration from the *local* manifold at the bodies' current poses and corrects 20% of the error beyond `linearSlop`.
5. **Sync.** Transforms are rebuilt and the broad-phase proxies moved, with the fat box stretched along the displacement.

Polygons carry a 1 cm skin (`polygonRadius`). Contacts form slightly before the cores touch, which keeps resting contacts from popping in and out.

Out of scope: continuous collision detection (fast bullets can tunnel), islands and sleeping (every body is solved every step), and concave shapes (use several bodies).

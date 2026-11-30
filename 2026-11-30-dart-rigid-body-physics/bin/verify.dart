// Verification suite: every check compares the engine against an independent
// oracle (closed-form physics, a different geometric algorithm, or brute force).
//
//   dart run bin/verify.dart
import 'dart:io';
import 'dart:math' as m;
import 'package:tumble/tumble.dart';
import 'package:tumble/scenes.dart';

var _failures = 0;
var _checks = 0;

void check(String name, bool ok, String detail) {
  _checks++;
  if (!ok) _failures++;
  stdout.writeln('${ok ? "PASS" : "FAIL"}  ${name.padRight(44)} $detail');
}

// ---------------------------------------------------------------- oracles --

/// Area of the intersection of two convex CCW polygons (Sutherland-Hodgman).
double intersectionArea(List<Vec2> subject, List<Vec2> clip) {
  var out = subject;
  for (var i = 0; i < clip.length && out.isNotEmpty; i++) {
    final a = clip[i], b = clip[(i + 1) % clip.length];
    final inp = out;
    out = [];
    bool inside(Vec2 p) => (b - a).cross(p - a) >= 0;
    for (var j = 0; j < inp.length; j++) {
      final p = inp[j], q = inp[(j + 1) % inp.length];
      final pin = inside(p), qin = inside(q);
      if (pin) out.add(p);
      if (pin != qin) {
        final d1 = (b - a).cross(p - a), d2 = (b - a).cross(q - a);
        out.add(p + (q - p) * (d1 / (d1 - d2)));
      }
    }
  }
  var area = 0.0;
  for (var i = 0; i < out.length; i++) {
    area += out[i].cross(out[(i + 1) % out.length]);
  }
  return area / 2;
}

/// Penetration depth via the Minkowski difference A - B (0 if disjoint).
double minkowskiDepth(List<Vec2> a, List<Vec2> b) {
  final diff = convexHullExact([
    for (final p in a)
      for (final q in b) p - q
  ]);
  var depth = double.infinity;
  for (var i = 0; i < diff.length; i++) {
    final p = diff[i], q = diff[(i + 1) % diff.length];
    final e = q - p;
    // signed distance of origin inside the edge (positive = inside)
    final d = e.cross(Vec2.zero - p) / e.length;
    if (d < depth) depth = d;
  }
  return depth < 0 ? 0 : depth;
}

/// Plain monotone chain without welding (oracle side).
List<Vec2> convexHullExact(List<Vec2> pts) {
  final s = [...pts]
    ..sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  double t(Vec2 o, Vec2 a, Vec2 b) => (a - o).cross(b - o);
  final lo = <Vec2>[], up = <Vec2>[];
  for (final p in s) {
    while (lo.length >= 2 && t(lo[lo.length - 2], lo.last, p) <= 0)
      lo.removeLast();
    lo.add(p);
  }
  for (final p in s.reversed) {
    while (up.length >= 2 && t(up[up.length - 2], up.last, p) <= 0)
      up.removeLast();
    up.add(p);
  }
  return [...lo..removeLast(), ...up..removeLast()];
}

double distToPolygon(Vec2 p, List<Vec2> poly) {
  var inside = true;
  var best = double.infinity;
  for (var i = 0; i < poly.length; i++) {
    final a = poly[i], b = poly[(i + 1) % poly.length];
    if ((b - a).cross(p - a) < 0) inside = false;
    final t = clampD((p - a).dot(b - a) / (b - a).lengthSquared, 0, 1);
    best = m.min(best, (a + (b - a) * t - p).length);
  }
  return inside ? 0 : best;
}

List<Vec2> worldVerts(Polygon p, Xf xf) =>
    [for (final v in p.vertices) xf.apply(v)];

Polygon randomPolygon(m.Random r, {double radius = 0}) {
  while (true) {
    final n = 3 + r.nextInt(6);
    final s = 0.3 + r.nextDouble() * 1.5;
    final pts = [
      for (var i = 0; i < n; i++)
        Vec2((r.nextDouble() - 0.5) * s * (0.4 + r.nextDouble()),
            (r.nextDouble() - 0.5) * s)
    ];
    try {
      final p = Polygon(pts, radius: radius);
      if (p.computeMass(1).mass > 0.01) return p;
    } catch (_) {}
  }
}

Xf randomXf(m.Random r, double spread) => Xf(
    Vec2((r.nextDouble() - 0.5) * spread, (r.nextDouble() - 0.5) * spread),
    Rot(r.nextDouble() * 2 * m.pi));

// ------------------------------------------------------------------ tests --

void testMass() {
  final r = m.Random(1);
  var worst = 0.0;
  // Boxes vs closed form.
  for (var i = 0; i < 1000; i++) {
    final hx = 0.1 + r.nextDouble() * 3, hy = 0.1 + r.nextDouble() * 3;
    final rho = 0.5 + r.nextDouble() * 5;
    final md = Polygon.box(hx, hy).computeMass(rho);
    final mass = rho * 4 * hx * hy;
    final inertia = mass * (4 * hx * hx + 4 * hy * hy) / 12;
    worst = m.max(worst, ((md.mass - mass) / mass).abs());
    worst = m.max(worst, ((md.inertia - inertia) / inertia).abs());
  }
  check('box mass & inertia vs closed form', worst < 1e-12,
      '1000 boxes, worst rel err ${worst.toStringAsExponential(1)}');

  // Random polygons vs Green's-theorem second moments (different formula).
  worst = 0;
  for (var i = 0; i < 5000; i++) {
    final p = randomPolygon(r);
    final off = Vec2(r.nextDouble() * 4 - 2, r.nextDouble() * 4 - 2);
    final vs = [for (final v in p.vertices) v + off];
    final poly = Polygon(vs, radius: 0);
    var a = 0.0, cx = 0.0, cy = 0.0, ixx = 0.0, iyy = 0.0;
    for (var k = 0; k < vs.length; k++) {
      final p0 = vs[k], p1 = vs[(k + 1) % vs.length];
      final cr = p0.x * p1.y - p1.x * p0.y;
      a += cr / 2;
      cx += (p0.x + p1.x) * cr / 6;
      cy += (p0.y + p1.y) * cr / 6;
      ixx += (p0.y * p0.y + p0.y * p1.y + p1.y * p1.y) * cr / 12;
      iyy += (p0.x * p0.x + p0.x * p1.x + p1.x * p1.x) * cr / 12;
    }
    final md = poly.computeMass(2.0);
    final c = Vec2(cx / a, cy / a);
    final iOrigin = 2.0 * (ixx + iyy);
    worst = m.max(worst, (md.center - c).length);
    worst = m.max(worst, ((md.inertia - iOrigin) / iOrigin).abs());
    worst = m.max(worst, ((md.mass - 2 * a) / (2 * a)).abs());
  }
  check('polygon mass/centroid/inertia vs Green', worst < 1e-9,
      '5000 random hulls, worst err ${worst.toStringAsExponential(1)}');
}

void testHull() {
  final r = m.Random(2);
  var bad = 0;
  for (var i = 0; i < 20000; i++) {
    final n = 3 + r.nextInt(6);
    final pts = [
      for (var k = 0; k < n; k++) Vec2(r.nextDouble() * 4, r.nextDouble() * 4)
    ];
    List<Vec2> h;
    try {
      h = Polygon(pts, radius: 0).vertices;
    } on ArgumentError {
      continue;
    }
    // CCW & strictly convex
    for (var k = 0; k < h.length; k++) {
      final a = h[k], b = h[(k + 1) % h.length], c = h[(k + 2) % h.length];
      if ((b - a).cross(c - b) <= 0) bad++;
    }
    // Every input point is inside (welded ones within the weld tolerance).
    for (final p in pts) {
      if (distToPolygon(p, h) > linearSlop) bad++;
    }
    // Hull vertices come from the input.
    for (final v in h) {
      if (!pts.any((p) => p.distanceSquared(v) == 0)) bad++;
    }
  }
  check('convex hull (CCW, convex, contains input)', bad == 0,
      '20000 random point sets, $bad violations');
}

void testPolygonPolygon() {
  final r = m.Random(3);
  var detectWrong = 0,
      normalWrong = 0,
      pointWrong = 0,
      cases = 0,
      hits = 0,
      exact = 0;
  for (var i = 0; i < 200000; i++) {
    final pa = randomPolygon(r), pb = randomPolygon(r);
    final xa = randomXf(r, 0.5), xb = randomXf(r, 2.5);
    final va = worldVerts(pa, xa), vb = worldVerts(pb, xb);
    final area = intersectionArea(va, vb);
    final depth = minkowskiDepth(va, vb);
    // Skip grazing contacts where the two oracles can't agree on "touching".
    if ((area > 0 && area < 1e-9) ||
        (area <= 1e-9 && depth > 0) ||
        (depth > 0 && depth < 1e-9)) continue;
    cases++;
    final mf = collidePolygons(pa, xa, pb, xb);
    final overlap = area > 1e-9;
    if ((mf.pointCount > 0) != overlap) {
      detectWrong++;
      continue;
    }
    if (!overlap) continue;
    hits++;
    final wm = WorldManifold.of(mf, xa, 0, xb, 0);
    // Pushing B out along the reported normal by the oracle depth must
    // separate them, and pushing slightly less must not: the normal is the
    // minimum-translation direction.
    Xf shifted(double d) => Xf(xb.p + wm.normal * d, xb.q);
    // Box2D-style hysteresis: face A is kept unless face B is better by more
    // than 0.1 * linearSlop, so allow exactly that much slack.
    const hysteresis = 0.1 * linearSlop;
    final after = intersectionArea(
        va, worldVerts(pb, shifted(depth + hysteresis + 1e-7)));
    if (intersectionArea(va, worldVerts(pb, shifted(depth + 1e-7))) <= 1e-12)
      exact++;
    final before = depth > 1e-4
        ? intersectionArea(va, worldVerts(pb, shifted(depth - 1e-5)))
        : 1.0;
    if (after > 1e-12 || before <= 0) normalWrong++;
    for (final p in wm.points) {
      if (distToPolygon(p, va) > depth + 1e-9 ||
          distToPolygon(p, vb) > depth + 1e-9) {
        pointWrong++;
      }
    }
  }
  check('polygon-polygon: overlap detection', detectWrong == 0,
      '$cases pairs vs clip-area oracle ($hits overlapping), $detectWrong wrong');
  check('polygon-polygon: normal is min translation', normalWrong == 0,
      'vs Minkowski-difference depth: $exact/$hits exact, rest within 0.1*slop hysteresis');
  check('polygon-polygon: contact points in overlap', pointWrong == 0,
      '$pointWrong points off');
}

void testPolygonCircle() {
  final r = m.Random(4);
  var wrong = 0, cases = 0, hits = 0;
  for (var i = 0; i < 200000; i++) {
    final pa = randomPolygon(r);
    final xa = randomXf(r, 0.5);
    final rad = 0.05 + r.nextDouble();
    final cpos = Vec2((r.nextDouble() - 0.5) * 4, (r.nextDouble() - 0.5) * 4);
    final circle = Circle(rad);
    final xb = Xf(cpos, Rot.identity);
    final va = worldVerts(pa, xa);
    final d = distToPolygon(cpos, va);
    var inner = double.infinity; // depth of center inside polygon
    for (var k = 0; k < va.length; k++) {
      final a = va[k], b = va[(k + 1) % va.length];
      inner = m.min(inner, (b - a).cross(cpos - a) / (b - a).length);
    }
    final depth = d > 0 ? rad - d : rad + inner;
    if (depth.abs() < 1e-9) continue;
    cases++;
    final mf = collidePolygonCircle(pa, xa, circle, xb);
    if ((mf.pointCount > 0) != (depth > 0)) {
      wrong++;
      continue;
    }
    if (depth <= 0) continue;
    hits++;
    final wm = WorldManifold.of(mf, xa, 0, xb, rad);
    if ((wm.separations[0] + depth).abs() > 1e-9) wrong++;
    final moved = cpos + wm.normal * (depth + 1e-9);
    if (distToPolygon(moved, va) < rad - 1e-8) wrong++;
  }
  check('polygon-circle: detection, depth, normal', wrong == 0,
      '$cases pairs vs exact distance ($hits overlapping), $wrong wrong');
}

void testCircleCircle() {
  final r = m.Random(5);
  var wrong = 0;
  for (var i = 0; i < 100000; i++) {
    final a = Circle(0.1 + r.nextDouble()), b = Circle(0.1 + r.nextDouble());
    final pa = Vec2(r.nextDouble() * 3, r.nextDouble() * 3);
    final pb = Vec2(r.nextDouble() * 3, r.nextDouble() * 3);
    final d = (pb - pa).length;
    final depth = a.radius + b.radius - d;
    if (depth.abs() < 1e-12) continue;
    final mf = collideCircles(a, Xf(pa, Rot.identity), b, Xf(pb, Rot.identity));
    if ((mf.pointCount > 0) != (depth > 0)) wrong++;
    if (mf.pointCount > 0) {
      final wm = WorldManifold.of(
          mf, Xf(pa, Rot.identity), a.radius, Xf(pb, Rot.identity), b.radius);
      if ((wm.separations[0] + depth).abs() > 1e-12) wrong++;
    }
  }
  check('circle-circle: detection & depth', wrong == 0,
      '100000 pairs, $wrong wrong');
}

void testBroadphase() {
  final r = m.Random(6);
  final tree = DynamicTree();
  const n = 600;
  final boxes = <AABB>[];
  final proxies = <int>[];
  final pos = <Vec2>[];
  final vel = <Vec2>[];
  for (var i = 0; i < n; i++) {
    final p = Vec2(r.nextDouble() * 100, r.nextDouble() * 100);
    final s = 0.2 + r.nextDouble() * 2;
    final b = AABB(p.x, p.y, p.x + s, p.y + s);
    boxes.add(b);
    pos.add(p);
    vel.add(Vec2(r.nextDouble() - 0.5, r.nextDouble() - 0.5) * 0.6);
    proxies.add(tree.createProxy(b, i));
  }
  var mismatches = 0, maxHeight = 0, pairsChecked = 0, reinserts = 0;
  for (var frame = 0; frame < 300; frame++) {
    for (var i = 0; i < n; i++) {
      final d = vel[i] * (r.nextDouble() * 2);
      final b = boxes[i];
      boxes[i] = AABB(b.minX + d.x, b.minY + d.y, b.maxX + d.x, b.maxY + d.y);
      if (tree.moveProxy(proxies[i], boxes[i], d)) reinserts++;
    }
    if (tree.validate() != n) mismatches++;
    maxHeight = m.max(maxHeight, tree.height);
    if (frame % 10 != 0) continue;
    for (var i = 0; i < n; i++) {
      final got = <int>{};
      tree.query(boxes[i], (p) {
        got.add(tree.userData(p) as int);
        return true;
      });
      // Brute force: every fat box overlapping the query box.
      for (var j = 0; j < n; j++) {
        final want = tree.fatAABB(proxies[j]).overlaps(boxes[i]);
        if (want != got.contains(j)) mismatches++;
        // and fat boxes always contain the tight box
        if (!tree.fatAABB(proxies[j]).contains(boxes[j])) mismatches++;
        pairsChecked++;
      }
    }
  }
  final bound = (2.0 * m.log(n) / m.ln2).ceil() + 2;
  check('dynamic AABB tree vs brute force', mismatches == 0,
      '$pairsChecked pair checks over 300 frames, $reinserts re-inserts, $mismatches mismatches');
  check('dynamic AABB tree stays balanced', maxHeight <= bound,
      '$n leaves, max height $maxHeight (log2 n = ${(m.log(n) / m.ln2).toStringAsFixed(1)}, bound $bound)');
}

void testCollisions1D() {
  final r = m.Random(7);
  var worst = 0.0;
  for (var i = 0; i < 300; i++) {
    final w = World(gravity: Vec2.zero);
    final r1 = 0.2 + r.nextDouble(), r2 = 0.2 + r.nextDouble();
    final rho1 = 0.5 + r.nextDouble() * 4, rho2 = 0.5 + r.nextDouble() * 4;
    final e = r.nextDouble();
    final v1 = 2 + r.nextDouble() * 10, v2 = -(2 + r.nextDouble() * 10);
    final a = w.createBody(Circle(r1),
        position: Vec2(-r1 - 0.5, 0),
        density: rho1,
        restitution: e,
        friction: 0,
        velocity: Vec2(v1, 0));
    final b = w.createBody(Circle(r2),
        position: Vec2(r2 + 0.5, 0),
        density: rho2,
        restitution: e,
        friction: 0,
        velocity: Vec2(v2, 0));
    for (var s = 0; s < 120; s++) {
      w.step(1 / 120);
    }
    final m1 = a.mass, m2 = b.mass;
    final p = m1 * v1 + m2 * v2;
    final e1 = (p + m2 * e * (v2 - v1)) / (m1 + m2);
    final e2 = (p + m1 * e * (v1 - v2)) / (m1 + m2);
    worst = m.max(worst, (a.v.x - e1).abs() / v1.abs());
    worst = m.max(worst, (b.v.x - e2).abs() / v1.abs());
    worst = m.max(worst, a.v.y.abs() + b.v.y.abs() + a.w.abs() + b.w.abs());
  }
  check('head-on collisions vs Newton restitution law', worst < 1e-12,
      '300 random mass/speed/e, worst rel err ${worst.toStringAsExponential(1)}');
}

void testMomentum() {
  final r = m.Random(8);
  final w = World(gravity: Vec2.zero);
  for (var i = 0; i < 120; i++) {
    final ang = r.nextDouble() * 2 * m.pi, dist = 6 + r.nextDouble() * 10;
    final p = Vec2(m.cos(ang), m.sin(ang)) * dist;
    final Shape s = i.isEven
        ? randomPolygon(r, radius: polygonRadius)
        : Circle(0.3 + r.nextDouble() * 0.5);
    w.createBody(s,
        position: p,
        angle: r.nextDouble() * 6,
        velocity: -p * (0.3 + r.nextDouble() * 0.4) +
            Vec2(r.nextDouble(), r.nextDouble()),
        angularVelocity: r.nextDouble() * 4 - 2,
        restitution: r.nextDouble() * 0.5,
        density: 0.5 + r.nextDouble() * 3);
  }
  final p0 = w.linearMomentum;
  final scale = w.bodies.fold(0.0, (s, b) => s + b.mass * b.v.length);
  var worst = 0.0, maxContacts = 0;
  for (var s = 0; s < 600; s++) {
    w.step(1 / 60);
    maxContacts = m.max(maxContacts, w.stats.touching);
    worst = m.max(worst, (w.linearMomentum - p0).length / scale);
  }
  check(
      'linear momentum conserved in a melee',
      worst < 1e-12 && maxContacts > 100,
      '120 bodies, up to $maxContacts touching pairs, worst drift ${worst.toStringAsExponential(1)} (relative)');
}

double _measurePeriod(World w, Body bob, Vec2 pivot, double dt, int steps) {
  final crossings = <double>[];
  var prev = (bob.c - pivot).x;
  for (var s = 1; s <= steps; s++) {
    w.step(dt, velocityIterations: 10, positionIterations: 5);
    final x = (bob.c - pivot).x;
    if (prev < 0 && x >= 0) {
      crossings.add((s - 1 + prev / (prev - x)) * dt);
    }
    prev = x;
  }
  return (crossings.last - crossings.first) / (crossings.length - 1);
}

void testPendulum() {
  for (final (len, amp) in [(2.0, 4.0), (5.0, 3.0)]) {
    final w = World();
    final g = w.createBody(Polygon.box(1, 1),
        type: BodyType.static, position: const Vec2(0, 50));
    final pivot = const Vec2(0, 40);
    final a = amp * m.pi / 180;
    final bobPos = pivot + Vec2(m.sin(a), -m.cos(a)) * len;
    final bob = w.createBody(Polygon.box(0.3, 0.2),
        position: bobPos, angle: a, density: 3);
    w.addJoint(RevoluteJoint(g, bob, pivot));
    final period = _measurePeriod(w, bob, pivot, 1 / 600, 600 * 40);
    final ip = bob.inertia + bob.mass * len * len;
    final t0 = 2 * m.pi * m.sqrt(ip / (bob.mass * 10 * len));
    // Finite-amplitude correction (series in theta0).
    final t = t0 * (1 + a * a / 16 + 11 * m.pow(a, 4) / 3072);
    final err = (period - t).abs() / t;
    check('physical pendulum period (L=$len m, ${amp.toInt()} deg)', err < 2e-3,
        'measured ${period.toStringAsFixed(5)} s vs theory ${t.toStringAsFixed(5)} s (${(err * 100).toStringAsFixed(3)}%)');
  }
}

void testIncline() {
  for (final deg in [15.0, 22.0, 35.0, 45.0]) {
    const mu = 0.5;
    final th = deg * m.pi / 180;
    final w = World();
    final slope = w.createBody(Polygon.box(40, 1),
        type: BodyType.static, angle: th, friction: mu);
    final n = Vec2(-m.sin(th), m.cos(th)), t = Vec2(m.cos(th), m.sin(th));
    final box = w.createBody(Polygon.box(0.5, 0.25),
        position: slope.position + n * (1 + 0.25 + polygonRadius * 2) - t * 10,
        angle: th,
        friction: mu);
    for (var s = 0; s < 60; s++) {
      w.step(1 / 60);
    }
    final s0 = box.c.dot(t), v0 = box.v.dot(t);
    for (var s = 0; s < 60; s++) {
      w.step(1 / 60);
    }
    final s1 = box.c.dot(t), v1 = box.v.dot(t);
    final sticks = m.tan(th) < mu;
    if (sticks) {
      check(
          'static friction holds on ${deg.toInt()} deg incline',
          (s1 - s0).abs() < 1e-3,
          'tan = ${m.tan(th).toStringAsFixed(3)} < mu: moved ${((s1 - s0) * 1000).toStringAsFixed(4)} mm in 1 s');
    } else {
      final aExp = -10 * (m.sin(th) - mu * m.cos(th));
      final aGot = v1 - v0;
      final err = ((aGot - aExp) / aExp).abs();
      check('kinetic friction on ${deg.toInt()} deg incline', err < 0.01,
          'a = ${aGot.toStringAsFixed(4)} vs g(sin - mu cos) = ${aExp.toStringAsFixed(4)} m/s^2 (${(err * 100).toStringAsFixed(2)}%)');
    }
  }
}

void testBounce() {
  final w = World();
  ground(w);
  const e = 0.8;
  final ball =
      w.createBody(Circle(0.5), position: const Vec2(0, 10.5), restitution: e);
  final peaks = <double>[];
  var prevV = 0.0;
  for (var s = 0; s < 240 * 12; s++) {
    w.step(1 / 240);
    if (prevV > 0 && ball.v.y <= 0) peaks.add(ball.c.y - 0.5);
    prevV = ball.v.y;
  }
  final ratio = peaks[1] / peaks[0];
  check('bounce height ratio = e^2', (ratio - e * e).abs() < 0.03,
      'e = $e: h2/h1 = ${ratio.toStringAsFixed(4)} vs ${(e * e).toStringAsFixed(4)} (first peaks ${peaks.take(3).map((p) => p.toStringAsFixed(3)).join(", ")} m)');
}

String pyramidRun(
    {bool warm = true,
    bool block = true,
    bool pos = true,
    int rows = 20,
    int velIters = 8}) {
  final w = World()
    ..warmStarting = warm
    ..blockSolver = block
    ..positionCorrection = pos;
  ground(w);
  final boxes = pyramid(w, rows: rows);
  for (var s = 0; s < 600; s++) {
    w.step(1 / 60, velocityIterations: velIters);
  }
  final settled = [for (final b in boxes) b.position];
  final top0 = boxes.last.position;
  var minY = double.infinity;
  for (var s = 0; s < 600; s++) {
    w.step(1 / 60, velocityIterations: velIters);
  }
  var drift = 0.0, maxV = 0.0, pen = 0.0, rot = 0.0;
  for (var i = 0; i < boxes.length; i++) {
    // Horizontal creep and rotation are what topple a stack; vertical motion
    // is just the slow approach to the resting height.
    drift = m.max(drift, (boxes[i].position.x - settled[i].x).abs());
    rot = m.max(rot, boxes[i].angle.abs());
    maxV = m.max(maxV, boxes[i].v.length);
  }
  for (final c in w.contacts) {
    for (final s in c.worldManifold.separations) {
      pen = m.min(pen, s);
    }
  }
  minY = boxes.last.position.y;
  final x0 = 0.0; // the top box starts centred
  final standing = (boxes.last.position.x - x0).abs() < 0.05 &&
      minY > rows - 1 &&
      (boxes.last.position - top0).length < 0.05;
  final matched = w.stats.manifoldPoints == 0
      ? 0
      : 100 * w.stats.matchedPoints / w.stats.manifoldPoints;
  return '${standing ? "stands " : "FALLS  "}|x-creep ${(drift * 1000).toStringAsFixed(2).padLeft(8)} mm |max tilt ${(rot * 180 / m.pi).toStringAsFixed(3).padLeft(7)} deg |max v ${maxV.toStringAsFixed(4).padLeft(8)} m/s |deepest ${(-pen * 1000).toStringAsFixed(2).padLeft(7)} mm |top y ${minY.toStringAsFixed(3)} |warm-matched ${matched.toStringAsFixed(1)}%';
}

void testPyramid() {
  final r = pyramidRun();
  final creep = double.parse(r.split('x-creep')[1].split('mm')[0]);
  final topY = double.parse(r.split('top y')[1].split('|')[0]);
  const rest = 20 - 0.5 - 20 * linearSlop; // each contact rests at -linearSlop
  check(
      '20-row pyramid (210 boxes) stands still',
      r.startsWith('stands') && creep < 1,
      'horizontal creep over 10 s: $creep mm');
  check('pyramid rests at NGS equilibrium height', (topY - rest).abs() < 0.01,
      'top box y = $topY vs 19.5 - 20*slop = ${rest.toStringAsFixed(3)}');
  stdout.writeln(
      '\n  Ablation (20-row pyramid, 10 s settle + 10 s watch, 8 velocity iterations; resting top y = 19.4):');
  for (final (name, w, b, p) in [
    ('full solver          ', true, true, true),
    ('no block solver      ', true, false, true),
    ('no warm starting     ', false, true, true),
    ('no position NGS      ', true, true, false),
  ]) {
    stdout.writeln('    $name ${pyramidRun(warm: w, block: b, pos: p)}');
  }
  stdout.writeln();
}

/// Chain of 30 links + a heavy weight. Returns the worst joint gap seen
/// between t = 10 s and t = 20 s.
double chainGap(
    {required bool hanging, double rho = 5, int vi = 8, int pi = 3}) {
  final w = World();
  final anchor = w.createBody(Polygon.box(0.5, 0.5),
      type: BodyType.static, position: const Vec2(0, 40));
  Body prev = anchor;
  Vec2 at(double d) => hanging ? Vec2(0, 40 - d) : Vec2(d, 40);
  final angle = hanging ? m.pi / 2 : 0.0;
  for (var i = 0; i < 30; i++) {
    final l = w.createBody(Polygon.box(0.5, 0.1),
        position: at(0.5 + i), angle: angle, density: 2);
    w.addJoint(RevoluteJoint(prev, l, at(i.toDouble())));
    prev = l;
  }
  final weight =
      w.createBody(Polygon.box(1, 1), position: at(31), density: rho);
  w.addJoint(RevoluteJoint(prev, weight, at(30)));
  var worst = 0.0;
  for (var s = 0; s < 60 * 20; s++) {
    w.step(1 / 60, velocityIterations: vi, positionIterations: pi);
    if (s > 60 * 10) {
      for (final j in w.joints.cast<RevoluteJoint>()) {
        worst = m.max(worst, (j.anchorA - j.anchorB).length);
      }
    }
  }
  return worst;
}

void testJointChain() {
  final hang = chainGap(hanging: true, rho: 2);
  check('hanging 30-link chain + 20x heavier weight', hang < linearSlop,
      'max joint gap ${(hang * 1000).toStringAsFixed(3)} mm < slop ${linearSlop * 1000} mm (8 vel / 3 pos iterations)');
  final gaps = [
    for (final (v, p) in [(8, 3), (16, 8), (40, 20)])
      chainGap(hanging: false, rho: 2, vi: v, pi: p)
  ];
  final mm = gaps.map((g) => (g * 1000).toStringAsFixed(2)).join(' -> ');
  check(
      'whipping chain: joint error shrinks with iterations',
      gaps[0] > gaps[1] && gaps[1] > gaps[2],
      'max gap $mm mm at 8/3 -> 16/8 -> 40/20 iterations');
}

void testMotor() {
  final w = World(gravity: Vec2.zero);
  final base = w.createBody(Polygon.box(0.2, 0.2), type: BodyType.static);
  final wheel = w.createBody(Circle(1), density: 1);
  final j = w.addJoint(RevoluteJoint(base, wheel, Vec2.zero,
      enableMotor: true, motorSpeed: 5, maxMotorTorque: 2));
  final inertia = wheel.inertia;
  // Torque-limited spin-up: w(t) = (T/I) t until it reaches the target.
  for (var s = 0; s < 30; s++) {
    w.step(1 / 60);
  }
  final expected = 2 / inertia * 0.5;
  final err = (wheel.w - expected).abs() / expected;
  for (var s = 0; s < 600; s++) {
    w.step(1 / 60);
  }
  check(
      'motor: torque-limited spin-up then speed lock',
      err < 1e-9 && (wheel.w - 5).abs() < 1e-9,
      'w(0.5 s) = ${expected.toStringAsFixed(4)} rad/s exact, then ${wheel.w.toStringAsFixed(6)} (target 5)');
  j.enableMotor = false;
}

void testEnergy() {
  final r = m.Random(9);
  final w = World();
  ground(w);
  w.createBody(Polygon.box(0.5, 12),
      type: BodyType.static, position: const Vec2(-10, 12));
  w.createBody(Polygon.box(0.5, 12),
      type: BodyType.static, position: const Vec2(10, 12));
  for (var i = 0; i < 150; i++) {
    final Shape s = i % 3 == 0
        ? Circle(0.3 + r.nextDouble() * 0.3)
        : randomPolygon(r, radius: polygonRadius);
    w.createBody(s,
        position: Vec2(-8 + r.nextDouble() * 16, 2 + i * 0.25),
        angle: r.nextDouble() * 6);
  }
  final e0 = w.kineticEnergy + w.potentialEnergy;
  var worst = 0.0;
  var prev = e0;
  var worstStep = 0.0;
  for (var s = 0; s < 60 * 15; s++) {
    w.step(1 / 60);
    final e = w.kineticEnergy + w.potentialEnergy;
    worst = m.max(worst, e - e0);
    worstStep = m.max(worstStep, e - prev);
    prev = e;
  }
  final ke = w.kineticEnergy;
  check(
      'inelastic pile never gains energy',
      worst <= 1e-9 * e0.abs() && ke < 0.05,
      '150 bodies: max E - E0 = ${worst.toStringAsExponential(2)} J, final KE ${ke.toStringAsFixed(4)} J (worst single-step rise ${worstStep.toStringAsExponential(1)} J)');
}

void testDeterminism() {
  String run() {
    final w = World();
    sceneBallPit(w, m.Random(42));
    for (var s = 0; s < 400; s++) {
      w.step(1 / 60);
    }
    final sb = StringBuffer();
    for (final b in w.bodies) {
      sb.write('${b.c.x},${b.c.y},${b.a};');
    }
    return sb.toString();
  }

  final a = run(), b = run();
  check('bit-for-bit deterministic replay', a == b,
      '220-body ball pit, 400 steps, ${a.length} chars of state compared');
}

void main() {
  final sw = Stopwatch()..start();
  stdout.writeln('tumble verification suite\n');
  testMass();
  testHull();
  testCircleCircle();
  testPolygonCircle();
  testPolygonPolygon();
  testBroadphase();
  testCollisions1D();
  testMomentum();
  testPendulum();
  testIncline();
  testBounce();
  testMotor();
  testJointChain();
  testEnergy();
  testDeterminism();
  testPyramid();
  stdout.writeln(
      '${_checks - _failures}/$_checks checks passed in ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s');
  if (_failures > 0) exitCode = 1;
}

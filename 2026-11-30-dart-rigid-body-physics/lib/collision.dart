/// Narrow phase: contact manifolds for circle/polygon pairs.
///
/// Manifolds are stored in *local* coordinates of the reference shape so the
/// position solver can re-evaluate penetration after bodies move, and every
/// contact point carries a feature id (which edge/vertex pair produced it) so
/// accumulated impulses can be carried across frames (warm starting).
library;

import 'math.dart';
import 'settings.dart';
import 'shapes.dart';

enum ManifoldType { circles, faceA, faceB }

const int _vertex = 0, _face = 1;

int makeId(int indexA, int indexB, int typeA, int typeB) =>
    indexA | (indexB << 8) | (typeA << 16) | (typeB << 24);
int _idIndexB(int id) => (id >> 8) & 0xff;
int _flipId(int id) {
  final ia = id & 0xff, ib = (id >> 8) & 0xff;
  final ta = (id >> 16) & 0xff, tb = (id >> 24) & 0xff;
  return makeId(ib, ia, tb, ta);
}

class ManifoldPoint {
  /// circles: center of circle B; faceA: clip point in B; faceB: clip point in A.
  final Vec2 localPoint;
  final int id;
  double normalImpulse = 0, tangentImpulse = 0;
  ManifoldPoint(this.localPoint, this.id);
}

class Manifold {
  final ManifoldType type;
  final Vec2 localNormal;
  final Vec2 localPoint;
  final List<ManifoldPoint> points;
  const Manifold(this.type, this.localNormal, this.localPoint, this.points);
  static const empty = Manifold(ManifoldType.circles, Vec2.zero, Vec2.zero, []);
  int get pointCount => points.length;
}

/// World-space view of a manifold.
class WorldManifold {
  final Vec2 normal; // from A to B
  final List<Vec2> points; // midpoints between the two surfaces
  final List<double> separations; // negative = penetration
  WorldManifold(this.normal, this.points, this.separations);

  factory WorldManifold.of(Manifold mf, Xf xfA, double rA, Xf xfB, double rB) {
    if (mf.pointCount == 0) return WorldManifold(Vec2.zero, [], []);
    switch (mf.type) {
      case ManifoldType.circles:
        final pA = xfA.apply(mf.localPoint);
        final pB = xfB.apply(mf.points[0].localPoint);
        var n = const Vec2(1, 0);
        if (pA.distanceSquared(pB) > 1e-24) n = (pB - pA).normalized;
        final cA = pA + n * rA, cB = pB - n * rB;
        return WorldManifold(n, [(cA + cB) * 0.5], [(cB - cA).dot(n)]);
      case ManifoldType.faceA:
        final n = xfA.q.apply(mf.localNormal);
        final plane = xfA.apply(mf.localPoint);
        final pts = <Vec2>[], seps = <double>[];
        for (final mp in mf.points) {
          final clip = xfB.apply(mp.localPoint);
          final cA = clip + n * (rA - (clip - plane).dot(n));
          final cB = clip - n * rB;
          pts.add((cA + cB) * 0.5);
          seps.add((cB - cA).dot(n));
        }
        return WorldManifold(n, pts, seps);
      case ManifoldType.faceB:
        final n = xfB.q.apply(mf.localNormal);
        final plane = xfB.apply(mf.localPoint);
        final pts = <Vec2>[], seps = <double>[];
        for (final mp in mf.points) {
          final clip = xfA.apply(mp.localPoint);
          final cB = clip + n * (rB - (clip - plane).dot(n));
          final cA = clip - n * rA;
          pts.add((cA + cB) * 0.5);
          seps.add((cA - cB).dot(n));
        }
        return WorldManifold(-n, pts, seps);
    }
  }
}

Manifold collide(Shape a, Xf xfA, Shape b, Xf xfB) {
  return switch ((a, b)) {
    (Circle a, Circle b) => collideCircles(a, xfA, b, xfB),
    (Polygon a, Circle b) => collidePolygonCircle(a, xfA, b, xfB),
    (Polygon a, Polygon b) => collidePolygons(a, xfA, b, xfB),
    (Circle a, Polygon b) => throw StateError(
        'circle-vs-polygon must be ordered polygon first (got $a, $b)'),
  };
}

Manifold collideCircles(Circle a, Xf xfA, Circle b, Xf xfB) {
  final pA = xfA.apply(a.center), pB = xfB.apply(b.center);
  final r = a.radius + b.radius;
  if (pA.distanceSquared(pB) > r * r) return Manifold.empty;
  return Manifold(
      ManifoldType.circles, Vec2.zero, a.center, [ManifoldPoint(b.center, 0)]);
}

Manifold collidePolygonCircle(Polygon poly, Xf xfA, Circle circle, Xf xfB) {
  final c = xfB.apply(circle.center);
  final cl = xfA.applyT(c);
  final r = poly.radius + circle.radius;
  final vs = poly.vertices, ns = poly.normals, n = vs.length;

  var normalIndex = 0;
  var separation = -double.maxFinite;
  for (var i = 0; i < n; i++) {
    final s = ns[i].dot(cl - vs[i]);
    if (s > r) return Manifold.empty;
    if (s > separation) {
      separation = s;
      normalIndex = i;
    }
  }
  final v1 = vs[normalIndex], v2 = vs[(normalIndex + 1) % n];
  final pt = [ManifoldPoint(circle.center, 0)];

  if (separation < 1e-12) {
    // Center inside the polygon.
    return Manifold(ManifoldType.faceA, ns[normalIndex], (v1 + v2) * 0.5, pt);
  }
  final u1 = (cl - v1).dot(v2 - v1);
  final u2 = (cl - v2).dot(v1 - v2);
  if (u1 <= 0) {
    if (cl.distanceSquared(v1) > r * r) return Manifold.empty;
    return Manifold(ManifoldType.faceA, (cl - v1).normalized, v1, pt);
  } else if (u2 <= 0) {
    if (cl.distanceSquared(v2) > r * r) return Manifold.empty;
    return Manifold(ManifoldType.faceA, (cl - v2).normalized, v2, pt);
  } else {
    final fc = (v1 + v2) * 0.5;
    if ((cl - fc).dot(ns[normalIndex]) > r) return Manifold.empty;
    return Manifold(ManifoldType.faceA, ns[normalIndex], fc, pt);
  }
}

/// Max over edges of [p1] of min separation of [p2] along that edge normal.
(int, double) _findMaxSeparation(Polygon p1, Xf xf1, Polygon p2, Xf xf2) {
  final xf = xf2.mulT(xf1); // frame 1 -> frame 2
  var best = 0;
  var maxSep = -double.maxFinite;
  for (var i = 0; i < p1.vertices.length; i++) {
    final n = xf.q.apply(p1.normals[i]);
    final v1 = xf.apply(p1.vertices[i]);
    var si = double.maxFinite;
    for (final v2 in p2.vertices) {
      final s = n.dot(v2 - v1);
      if (s < si) si = s;
    }
    if (si > maxSep) {
      maxSep = si;
      best = i;
    }
  }
  return (best, maxSep);
}

class _ClipVertex {
  final Vec2 v;
  final int id;
  const _ClipVertex(this.v, this.id);
}

List<_ClipVertex> _incidentEdge(
    Polygon p1, Xf xf1, int edge1, Polygon p2, Xf xf2) {
  // Reference normal in frame 2.
  final normal1 = xf2.q.applyT(xf1.q.apply(p1.normals[edge1]));
  var index = 0;
  var minDot = double.maxFinite;
  for (var i = 0; i < p2.normals.length; i++) {
    final d = normal1.dot(p2.normals[i]);
    if (d < minDot) {
      minDot = d;
      index = i;
    }
  }
  final i1 = index, i2 = (index + 1) % p2.vertices.length;
  return [
    _ClipVertex(xf2.apply(p2.vertices[i1]), makeId(edge1, i1, _face, _vertex)),
    _ClipVertex(xf2.apply(p2.vertices[i2]), makeId(edge1, i2, _face, _vertex)),
  ];
}

/// Sutherland-Hodgman clip of a segment against the half-plane n.v <= offset.
List<_ClipVertex> _clipSegment(
    List<_ClipVertex> vin, Vec2 normal, double offset, int vertexIndexA) {
  final out = <_ClipVertex>[];
  final d0 = normal.dot(vin[0].v) - offset;
  final d1 = normal.dot(vin[1].v) - offset;
  if (d0 <= 0) out.add(vin[0]);
  if (d1 <= 0) out.add(vin[1]);
  if (d0 * d1 < 0) {
    final t = d0 / (d0 - d1);
    out.add(_ClipVertex(vin[0].v + (vin[1].v - vin[0].v) * t,
        makeId(vertexIndexA, _idIndexB(vin[0].id), _vertex, _face)));
  }
  return out;
}

Manifold collidePolygons(Polygon pA, Xf xfA, Polygon pB, Xf xfB) {
  final totalRadius = pA.radius + pB.radius;
  final (edgeA, sepA) = _findMaxSeparation(pA, xfA, pB, xfB);
  if (sepA > totalRadius) return Manifold.empty;
  final (edgeB, sepB) = _findMaxSeparation(pB, xfB, pA, xfA);
  if (sepB > totalRadius) return Manifold.empty;

  Polygon p1, p2;
  Xf xf1, xf2;
  int edge1;
  bool flip;
  const tol = 0.1 * linearSlop;
  if (sepB > sepA + tol) {
    (p1, p2, xf1, xf2, edge1, flip) = (pB, pA, xfB, xfA, edgeB, true);
  } else {
    (p1, p2, xf1, xf2, edge1, flip) = (pA, pB, xfA, xfB, edgeA, false);
  }

  final incident = _incidentEdge(p1, xf1, edge1, p2, xf2);
  final n1 = p1.vertices.length;
  final iv1 = edge1, iv2 = (edge1 + 1) % n1;
  var v11 = p1.vertices[iv1], v12 = p1.vertices[iv2];
  final localTangent = (v12 - v11).normalized;
  final localNormal = localTangent.crossS(1.0);
  final planePoint = (v11 + v12) * 0.5;

  final tangent = xf1.q.apply(localTangent);
  final normal = tangent.crossS(1.0);
  v11 = xf1.apply(v11);
  v12 = xf1.apply(v12);

  final frontOffset = normal.dot(v11);
  final side1 = -tangent.dot(v11) + totalRadius;
  final side2 = tangent.dot(v12) + totalRadius;

  final c1 = _clipSegment(incident, -tangent, side1, iv1);
  if (c1.length < 2) return Manifold.empty;
  final c2 = _clipSegment(c1, tangent, side2, iv2);
  if (c2.length < 2) return Manifold.empty;

  final pts = <ManifoldPoint>[];
  for (final cv in c2) {
    final sep = normal.dot(cv.v) - frontOffset;
    if (sep <= totalRadius) {
      pts.add(ManifoldPoint(xf2.applyT(cv.v), flip ? _flipId(cv.id) : cv.id));
    }
  }
  return Manifold(flip ? ManifoldType.faceB : ManifoldType.faceA, localNormal,
      planePoint, pts);
}

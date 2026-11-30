/// Collision shapes and their mass properties.
library;

import 'dart:math' as m;
import 'math.dart';
import 'settings.dart';

class MassData {
  final double mass;
  final Vec2 center;

  /// Rotational inertia about the shape origin (not the centroid).
  final double inertia;
  const MassData(this.mass, this.center, this.inertia);
}

sealed class Shape {
  /// Collision skin radius.
  double get radius;
  MassData computeMass(double density);
  AABB computeAABB(Xf xf);
  bool testPoint(Xf xf, Vec2 p);
}

class Circle extends Shape {
  @override
  final double radius;
  final Vec2 center;
  Circle(this.radius, {this.center = Vec2.zero});

  @override
  MassData computeMass(double density) {
    final mass = density * m.pi * radius * radius;
    // I about origin = I_c + m*|c|^2
    final inertia = mass * (0.5 * radius * radius + center.lengthSquared);
    return MassData(mass, center, inertia);
  }

  @override
  AABB computeAABB(Xf xf) {
    final p = xf.apply(center);
    return AABB(p.x - radius, p.y - radius, p.x + radius, p.y + radius);
  }

  @override
  bool testPoint(Xf xf, Vec2 p) =>
      xf.apply(center).distanceSquared(p) <= radius * radius;
}

/// Convex polygon, counter-clockwise, at most [maxPolygonVertices] vertices.
class Polygon extends Shape {
  final List<Vec2> vertices;
  final List<Vec2> normals;
  final Vec2 centroid;
  @override
  final double radius;

  Polygon._(this.vertices, this.normals, this.centroid, this.radius);

  /// Builds the convex hull of [points] (Andrew's monotone chain) and welds
  /// near-duplicate points. Throws if the hull is degenerate.
  factory Polygon(List<Vec2> points, {double radius = polygonRadius}) {
    final hull = convexHull(points);
    if (hull.length < 3) {
      throw ArgumentError(
          'degenerate polygon (hull has ${hull.length} points)');
    }
    if (hull.length > maxPolygonVertices) {
      throw ArgumentError('too many vertices (${hull.length})');
    }
    final normals = <Vec2>[];
    for (var i = 0; i < hull.length; i++) {
      final e = hull[(i + 1) % hull.length] - hull[i];
      normals.add(Vec2(e.y, -e.x).normalized);
    }
    return Polygon._(hull, normals, _centroid(hull), radius);
  }

  factory Polygon.box(double hx, double hy,
      {Vec2 center = Vec2.zero,
      double angle = 0,
      double radius = polygonRadius}) {
    final q = Rot(angle);
    final pts = [Vec2(-hx, -hy), Vec2(hx, -hy), Vec2(hx, hy), Vec2(-hx, hy)]
        .map((v) => q.apply(v) + center)
        .toList();
    return Polygon(pts, radius: radius);
  }

  factory Polygon.regular(int n, double r, {double radius = polygonRadius}) =>
      Polygon([
        for (var i = 0; i < n; i++)
          Vec2(r * m.cos(2 * m.pi * i / n), r * m.sin(2 * m.pi * i / n))
      ], radius: radius);

  static Vec2 _centroid(List<Vec2> vs) {
    var c = Vec2.zero;
    var area = 0.0;
    final o = vs[0];
    for (var i = 1; i < vs.length - 1; i++) {
      final e1 = vs[i] - o, e2 = vs[i + 1] - o;
      final a = 0.5 * e1.cross(e2);
      area += a;
      c = c + (e1 + e2) * (a / 3);
    }
    return o + c * (1 / area);
  }

  @override
  MassData computeMass(double density) {
    // Triangle fan about vertex 0 for numerical robustness.
    final o = vertices[0];
    var area = 0.0, inertia = 0.0;
    var center = Vec2.zero;
    for (var i = 1; i < vertices.length - 1; i++) {
      final e1 = vertices[i] - o, e2 = vertices[i + 1] - o;
      final d = e1.cross(e2);
      final a = 0.5 * d;
      area += a;
      center = center + (e1 + e2) * (a / 3);
      final intx2 = e1.x * e1.x + e2.x * e1.x + e2.x * e2.x;
      final inty2 = e1.y * e1.y + e2.y * e1.y + e2.y * e2.y;
      inertia += 0.25 / 3 * d * (intx2 + inty2);
    }
    final mass = density * area;
    center = center * (1 / area);
    final c = o + center;
    // inertia is about o; shift to centroid, then to body origin.
    var i = density * inertia;
    i += mass * (c.lengthSquared - center.lengthSquared);
    return MassData(mass, c, i);
  }

  @override
  AABB computeAABB(Xf xf) {
    var lo = xf.apply(vertices[0]), hi = lo;
    var minX = lo.x, minY = lo.y, maxX = hi.x, maxY = hi.y;
    for (var i = 1; i < vertices.length; i++) {
      final v = xf.apply(vertices[i]);
      minX = m.min(minX, v.x);
      minY = m.min(minY, v.y);
      maxX = m.max(maxX, v.x);
      maxY = m.max(maxY, v.y);
    }
    return AABB(minX - radius, minY - radius, maxX + radius, maxY + radius);
  }

  @override
  bool testPoint(Xf xf, Vec2 p) {
    final pl = xf.applyT(p);
    for (var i = 0; i < vertices.length; i++) {
      if (normals[i].dot(pl - vertices[i]) > 0) return false;
    }
    return true;
  }
}

/// Andrew's monotone chain; returns CCW hull without collinear points.
List<Vec2> convexHull(List<Vec2> input) {
  // Weld points closer than linearSlop/2.
  final pts = <Vec2>[];
  const weld = 0.5 * linearSlop;
  for (final p in input) {
    if (pts.every((q) => q.distanceSquared(p) > weld * weld)) pts.add(p);
  }
  if (pts.length < 3) return pts;
  pts.sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  double turn(Vec2 o, Vec2 a, Vec2 b) => (a - o).cross(b - o);
  final lower = <Vec2>[], upper = <Vec2>[];
  for (final p in pts) {
    while (lower.length >= 2 &&
        turn(lower[lower.length - 2], lower.last, p) <= 1e-12) {
      lower.removeLast();
    }
    lower.add(p);
  }
  for (final p in pts.reversed) {
    while (upper.length >= 2 &&
        turn(upper[upper.length - 2], upper.last, p) <= 1e-12) {
      upper.removeLast();
    }
    upper.add(p);
  }
  lower.removeLast();
  upper.removeLast();
  return [...lower, ...upper];
}

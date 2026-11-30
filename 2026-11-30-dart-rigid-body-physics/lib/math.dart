/// Small, allocation-friendly 2D math kernel used by the whole engine.
library;

import 'dart:math' as m;

/// Immutable 2D vector.
class Vec2 {
  final double x, y;
  const Vec2(this.x, this.y);
  static const zero = Vec2(0, 0);

  Vec2 operator +(Vec2 o) => Vec2(x + o.x, y + o.y);
  Vec2 operator -(Vec2 o) => Vec2(x - o.x, y - o.y);
  Vec2 operator -() => Vec2(-x, -y);
  Vec2 operator *(double s) => Vec2(x * s, y * s);

  double dot(Vec2 o) => x * o.x + y * o.y;

  /// 2D cross product (z component of the 3D cross product).
  double cross(Vec2 o) => x * o.y - y * o.x;

  /// v x s  (vector cross scalar) = ( s*y, -s*x )
  Vec2 crossS(double s) => Vec2(s * y, -s * x);

  double get length => m.sqrt(x * x + y * y);
  double get lengthSquared => x * x + y * y;

  Vec2 get normalized {
    final l = length;
    if (l < 1e-300) return Vec2.zero;
    return Vec2(x / l, y / l);
  }

  /// Perpendicular (counter-clockwise).
  Vec2 get skew => Vec2(-y, x);

  double distanceSquared(Vec2 o) {
    final dx = x - o.x, dy = y - o.y;
    return dx * dx + dy * dy;
  }

  @override
  String toString() => '(${x.toStringAsFixed(4)}, ${y.toStringAsFixed(4)})';
}

/// s x v (scalar cross vector) = ( -s*v.y, s*v.x )
Vec2 crossSV(double s, Vec2 v) => Vec2(-s * v.y, s * v.x);

/// Rotation stored as sine/cosine.
class Rot {
  final double s, c;
  const Rot._(this.s, this.c);
  factory Rot(double angle) => Rot._(m.sin(angle), m.cos(angle));
  static const identity = Rot._(0, 1);

  Vec2 apply(Vec2 v) => Vec2(c * v.x - s * v.y, s * v.x + c * v.y);
  Vec2 applyT(Vec2 v) => Vec2(c * v.x + s * v.y, -s * v.x + c * v.y);

  /// this * other
  Rot mul(Rot o) => Rot._(s * o.c + c * o.s, c * o.c - s * o.s);

  /// transpose(this) * other
  Rot mulT(Rot o) => Rot._(c * o.s - s * o.c, c * o.c + s * o.s);
  double get angle => m.atan2(s, c);
}

/// Rigid transform: rotation followed by translation.
class Xf {
  final Vec2 p;
  final Rot q;
  const Xf(this.p, this.q);
  static const identity = Xf(Vec2.zero, Rot.identity);

  Vec2 apply(Vec2 v) => q.apply(v) + p;
  Vec2 applyT(Vec2 v) => q.applyT(v - p);

  /// transpose(this) * other : maps frame `other` into frame `this`.
  Xf mulT(Xf o) => Xf(q.applyT(o.p - p), q.mulT(o.q));
}

/// Symmetric-or-not 2x2 matrix, columns ex/ey.
class Mat22 {
  final double a11, a12, a21, a22;
  const Mat22(this.a11, this.a12, this.a21, this.a22);

  /// Solve A x = b.
  Vec2 solve(Vec2 b) {
    var det = a11 * a22 - a12 * a21;
    if (det != 0) det = 1 / det;
    return Vec2(det * (a22 * b.x - a12 * b.y), det * (a11 * b.y - a21 * b.x));
  }

  Mat22 get inverse {
    var det = a11 * a22 - a12 * a21;
    if (det != 0) det = 1 / det;
    return Mat22(det * a22, -det * a12, -det * a21, det * a11);
  }

  Vec2 mul(Vec2 v) => Vec2(a11 * v.x + a12 * v.y, a21 * v.x + a22 * v.y);
}

/// Axis-aligned bounding box.
class AABB {
  final double minX, minY, maxX, maxY;
  const AABB(this.minX, this.minY, this.maxX, this.maxY);

  bool overlaps(AABB o) =>
      !(o.minX > maxX || o.minY > maxY || minX > o.maxX || minY > o.maxY);
  bool contains(AABB o) =>
      minX <= o.minX && minY <= o.minY && o.maxX <= maxX && o.maxY <= maxY;
  AABB union(AABB o) => AABB(m.min(minX, o.minX), m.min(minY, o.minY),
      m.max(maxX, o.maxX), m.max(maxY, o.maxY));
  double get perimeter => 2 * ((maxX - minX) + (maxY - minY));
  AABB inflate(double r) => AABB(minX - r, minY - r, maxX + r, maxY + r);
}

double clampD(double v, double lo, double hi) =>
    v < lo ? lo : (v > hi ? hi : v);

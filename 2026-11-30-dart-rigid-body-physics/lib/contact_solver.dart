part of 'world.dart';

/// Per-point solver data.
class _VCP {
  Vec2 rA = Vec2.zero, rB = Vec2.zero;
  double normalImpulse = 0, tangentImpulse = 0;
  double normalMass = 0, tangentMass = 0, velocityBias = 0;
}

class _VC {
  final Contact contact;
  final Body a, b;
  final List<_VCP> points;
  Vec2 normal = Vec2.zero;
  Mat22 k = const Mat22(0, 0, 0, 0);
  Mat22 normalMass = const Mat22(0, 0, 0, 0);
  int pointCount;
  _VC(this.contact)
      : a = contact.a,
        b = contact.b,
        points = [for (final _ in contact.manifold.points) _VCP()],
        pointCount = contact.manifold.pointCount;
}

/// Sequential-impulse contact solver (Catto, GDC 2006/2009):
/// accumulated-impulse clamping, warm starting, Coulomb friction, restitution
/// with a velocity threshold, a 2x2 block LCP solver for two-point manifolds
/// and non-linear Gauss-Seidel position correction.
class _ContactSolver {
  final List<_VC> vcs;
  final double h;
  final bool warm, block;
  _ContactSolver(List<Contact> contacts, this.h, this.warm, this.block)
      : vcs = [for (final c in contacts) _VC(c)];

  int get pointCount => vcs.fold(0, (s, vc) => s + vc.pointCount);

  void initializeVelocityConstraints() {
    for (final vc in vcs) {
      final c = vc.contact, a = vc.a, b = vc.b;
      final mA = a.invMass, mB = b.invMass, iA = a.invI, iB = b.invI;
      final wm = c.worldManifold;
      vc.normal = wm.normal;
      final n = wm.normal;
      final t = n.crossS(1.0);
      for (var j = 0; j < vc.pointCount; j++) {
        final mp = c.manifold.points[j];
        final p = vc.points[j];
        p.normalImpulse = warm ? mp.normalImpulse : 0;
        p.tangentImpulse = warm ? mp.tangentImpulse : 0;
        p.rA = wm.points[j] - a.c;
        p.rB = wm.points[j] - b.c;
        final rnA = p.rA.cross(n), rnB = p.rB.cross(n);
        final kN = mA + mB + iA * rnA * rnA + iB * rnB * rnB;
        p.normalMass = kN > 0 ? 1 / kN : 0;
        final rtA = p.rA.cross(t), rtB = p.rB.cross(t);
        final kT = mA + mB + iA * rtA * rtA + iB * rtB * rtB;
        p.tangentMass = kT > 0 ? 1 / kT : 0;
        p.velocityBias = 0;
        final vRel = n.dot(b.v + crossSV(b.w, p.rB) - a.v - crossSV(a.w, p.rA));
        if (vRel < -velocityThreshold) p.velocityBias = -c.restitution * vRel;
      }
      if (vc.pointCount == 2 && block) {
        final p1 = vc.points[0], p2 = vc.points[1];
        final rn1A = p1.rA.cross(n), rn1B = p1.rB.cross(n);
        final rn2A = p2.rA.cross(n), rn2B = p2.rB.cross(n);
        final k11 = mA + mB + iA * rn1A * rn1A + iB * rn1B * rn1B;
        final k22 = mA + mB + iA * rn2A * rn2A + iB * rn2B * rn2B;
        final k12 = mA + mB + iA * rn1A * rn2A + iB * rn1B * rn2B;
        if (k11 * k11 < maxConditionNumber * (k11 * k22 - k12 * k12)) {
          vc.k = Mat22(k11, k12, k12, k22);
          vc.normalMass = vc.k.inverse;
        } else {
          // Redundant constraints: solve only one point.
          vc.pointCount = 1;
        }
      }
    }
  }

  void warmStart() {
    for (final vc in vcs) {
      final a = vc.a, b = vc.b;
      final n = vc.normal, t = n.crossS(1.0);
      for (var j = 0; j < vc.pointCount; j++) {
        final p = vc.points[j];
        final P = n * p.normalImpulse + t * p.tangentImpulse;
        a.w -= a.invI * p.rA.cross(P);
        a.v = a.v - P * a.invMass;
        b.w += b.invI * p.rB.cross(P);
        b.v = b.v + P * b.invMass;
      }
    }
  }

  void _apply(Body a, Body b, Vec2 rA, Vec2 rB, Vec2 P) {
    a.v = a.v - P * a.invMass;
    a.w -= a.invI * rA.cross(P);
    b.v = b.v + P * b.invMass;
    b.w += b.invI * rB.cross(P);
  }

  void solveVelocityConstraints() {
    for (final vc in vcs) {
      final a = vc.a, b = vc.b;
      final n = vc.normal, t = n.crossS(1.0);
      final friction = vc.contact.friction;

      // Friction first: normal impulses are what friction is bounded by,
      // and non-penetration is the more important constraint to end on.
      for (var j = 0; j < vc.pointCount; j++) {
        final p = vc.points[j];
        final dv = b.v + crossSV(b.w, p.rB) - a.v - crossSV(a.w, p.rA);
        var lambda = -p.tangentMass * dv.dot(t);
        final maxF = friction * p.normalImpulse;
        final newImpulse = clampD(p.tangentImpulse + lambda, -maxF, maxF);
        lambda = newImpulse - p.tangentImpulse;
        p.tangentImpulse = newImpulse;
        _apply(a, b, p.rA, p.rB, t * lambda);
      }

      if (vc.pointCount == 1 || !block) {
        for (var j = 0; j < vc.pointCount; j++) {
          final p = vc.points[j];
          final dv = b.v + crossSV(b.w, p.rB) - a.v - crossSV(a.w, p.rA);
          var lambda = -p.normalMass * (dv.dot(n) - p.velocityBias);
          final newImpulse = m.max(p.normalImpulse + lambda, 0.0);
          lambda = newImpulse - p.normalImpulse;
          p.normalImpulse = newImpulse;
          _apply(a, b, p.rA, p.rB, n * lambda);
        }
        continue;
      }

      // Block solver: solve the 2-point mixed LCP
      //   vn = K x + b,  x >= 0,  vn >= 0,  x_i * vn_i = 0
      // by enumerating the four complementarity cases.
      final c1 = vc.points[0], c2 = vc.points[1];
      final ax = c1.normalImpulse, ay = c2.normalImpulse;
      final dv1 = b.v + crossSV(b.w, c1.rB) - a.v - crossSV(a.w, c1.rA);
      final dv2 = b.v + crossSV(b.w, c2.rB) - a.v - crossSV(a.w, c2.rA);
      var bx = dv1.dot(n) - c1.velocityBias;
      var by = dv2.dot(n) - c2.velocityBias;
      final k = vc.k;
      bx -= k.a11 * ax + k.a12 * ay;
      by -= k.a21 * ax + k.a22 * ay;

      void commit(double xx, double xy) {
        final d1 = xx - ax, d2 = xy - ay;
        final P1 = n * d1, P2 = n * d2;
        a.v = a.v - (P1 + P2) * a.invMass;
        a.w -= a.invI * (c1.rA.cross(P1) + c2.rA.cross(P2));
        b.v = b.v + (P1 + P2) * b.invMass;
        b.w += b.invI * (c1.rB.cross(P1) + c2.rB.cross(P2));
        c1.normalImpulse = xx;
        c2.normalImpulse = xy;
      }

      // Case 1: both points active (vn = 0).
      final x = vc.normalMass.mul(Vec2(-bx, -by));
      if (x.x >= 0 && x.y >= 0) {
        commit(x.x, x.y);
        continue;
      }
      // Case 2: point 1 active, point 2 separating.
      var x1 = -c1.normalMass * bx;
      var vn2 = k.a21 * x1 + by;
      if (x1 >= 0 && vn2 >= 0) {
        commit(x1, 0);
        continue;
      }
      // Case 3: point 2 active, point 1 separating.
      final x2 = -c2.normalMass * by;
      final vn1 = k.a12 * x2 + bx;
      if (x2 >= 0 && vn1 >= 0) {
        commit(0, x2);
        continue;
      }
      // Case 4: both separating.
      if (bx >= 0 && by >= 0) {
        commit(0, 0);
        continue;
      }
      // No solution (degenerate): keep previous impulses.
    }
  }

  void storeImpulses() {
    for (final vc in vcs) {
      final mps = vc.contact.manifold.points;
      for (var j = 0; j < vc.points.length; j++) {
        mps[j].normalImpulse = vc.points[j].normalImpulse;
        mps[j].tangentImpulse = vc.points[j].tangentImpulse;
      }
    }
  }

  /// One NGS pass over all contacts. Returns true once the worst
  /// penetration is within tolerance.
  bool solvePositionConstraints() {
    var minSeparation = 0.0;
    for (final vc in vcs) {
      final a = vc.a, b = vc.b, c = vc.contact;
      final mA = a.invMass, iA = a.invI, mB = b.invMass, iB = b.invI;
      for (var j = 0; j < c.manifold.pointCount; j++) {
        final xfA = Xf(a.c - Rot(a.a).apply(a.localCenter), Rot(a.a));
        final xfB = Xf(b.c - Rot(b.a).apply(b.localCenter), Rot(b.a));
        final (normal, point, separation) = _positionManifold(
            c.manifold, j, xfA, a.shape.radius, xfB, b.shape.radius);
        final rA = point - a.c, rB = point - b.c;
        if (separation < minSeparation) minSeparation = separation;
        final C = clampD(
            baumgarte * (separation + linearSlop), -maxLinearCorrection, 0.0);
        final rnA = rA.cross(normal), rnB = rB.cross(normal);
        final K = mA + mB + iA * rnA * rnA + iB * rnB * rnB;
        final impulse = K > 0 ? -C / K : 0.0;
        final P = normal * impulse;
        a.c = a.c - P * mA;
        a.a -= iA * rA.cross(P);
        b.c = b.c + P * mB;
        b.a += iB * rB.cross(P);
      }
    }
    return minSeparation >= -3.0 * linearSlop;
  }

  static (Vec2, Vec2, double) _positionManifold(
      Manifold mf, int index, Xf xfA, double rA, Xf xfB, double rB) {
    switch (mf.type) {
      case ManifoldType.circles:
        final pA = xfA.apply(mf.localPoint);
        final pB = xfB.apply(mf.points[0].localPoint);
        var n = (pB - pA).normalized;
        if (n.lengthSquared == 0) n = const Vec2(1, 0);
        return (n, (pA + pB) * 0.5, (pB - pA).dot(n) - rA - rB);
      case ManifoldType.faceA:
        final n = xfA.q.apply(mf.localNormal);
        final plane = xfA.apply(mf.localPoint);
        final clip = xfB.apply(mf.points[index].localPoint);
        return (n, clip, (clip - plane).dot(n) - rA - rB);
      case ManifoldType.faceB:
        final n = xfB.q.apply(mf.localNormal);
        final plane = xfB.apply(mf.localPoint);
        final clip = xfA.apply(mf.points[index].localPoint);
        return (-n, clip, (clip - plane).dot(n) - rA - rB);
    }
  }
}

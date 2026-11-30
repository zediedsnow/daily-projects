part of 'world.dart';

abstract class Joint {
  final Body bodyA, bodyB;
  final bool collideConnected;
  Joint(this.bodyA, this.bodyB, {this.collideConnected = false});
  void _initVelocity(double h, bool warm);
  void _solveVelocity(double h);
  bool _solvePosition();
}

/// Pin joint: two bodies share an anchor point and rotate freely about it.
/// Optional motor drives the relative angular velocity.
class RevoluteJoint extends Joint {
  final Vec2 localAnchorA, localAnchorB;
  bool enableMotor;
  double motorSpeed, maxMotorTorque;
  Vec2 _impulse = Vec2.zero;
  double _motorImpulse = 0;
  Vec2 _rA = Vec2.zero, _rB = Vec2.zero;
  Mat22 _k = const Mat22(0, 0, 0, 0);
  double _motorMass = 0;

  RevoluteJoint(Body a, Body b, Vec2 worldAnchor,
      {this.enableMotor = false,
      this.motorSpeed = 0,
      this.maxMotorTorque = 0,
      super.collideConnected})
      : localAnchorA = a.localPoint(worldAnchor),
        localAnchorB = b.localPoint(worldAnchor),
        super(a, b);

  Vec2 get anchorA => bodyA.worldPoint(localAnchorA);
  Vec2 get anchorB => bodyB.worldPoint(localAnchorB);
  double get motorTorque => _motorImpulse;

  @override
  void _initVelocity(double h, bool warm) {
    final a = bodyA, b = bodyB;
    _rA = Rot(a.a).apply(localAnchorA - a.localCenter);
    _rB = Rot(b.a).apply(localAnchorB - b.localCenter);
    final mA = a.invMass, mB = b.invMass, iA = a.invI, iB = b.invI;
    final k11 = mA + mB + _rA.y * _rA.y * iA + _rB.y * _rB.y * iB;
    final k12 = -_rA.y * _rA.x * iA - _rB.y * _rB.x * iB;
    final k22 = mA + mB + _rA.x * _rA.x * iA + _rB.x * _rB.x * iB;
    _k = Mat22(k11, k12, k12, k22);
    _motorMass = iA + iB > 0 ? 1 / (iA + iB) : 0;
    if (!enableMotor) _motorImpulse = 0;
    if (warm) {
      final P = _impulse;
      a.v = a.v - P * mA;
      a.w -= iA * (_rA.cross(P) + _motorImpulse);
      b.v = b.v + P * mB;
      b.w += iB * (_rB.cross(P) + _motorImpulse);
    } else {
      _impulse = Vec2.zero;
      _motorImpulse = 0;
    }
  }

  @override
  void _solveVelocity(double h) {
    final a = bodyA, b = bodyB;
    final mA = a.invMass, mB = b.invMass, iA = a.invI, iB = b.invI;
    if (enableMotor) {
      final cdot = b.w - a.w - motorSpeed;
      var imp = -_motorMass * cdot;
      final old = _motorImpulse, maxImp = h * maxMotorTorque;
      _motorImpulse = clampD(old + imp, -maxImp, maxImp);
      imp = _motorImpulse - old;
      a.w -= iA * imp;
      b.w += iB * imp;
    }
    final cdot = b.v + crossSV(b.w, _rB) - a.v - crossSV(a.w, _rA);
    final imp = -_k.solve(cdot);
    _impulse = _impulse + imp;
    a.v = a.v - imp * mA;
    a.w -= iA * _rA.cross(imp);
    b.v = b.v + imp * mB;
    b.w += iB * _rB.cross(imp);
  }

  @override
  bool _solvePosition() {
    final a = bodyA, b = bodyB;
    final rA = Rot(a.a).apply(localAnchorA - a.localCenter);
    final rB = Rot(b.a).apply(localAnchorB - b.localCenter);
    final C = b.c + rB - a.c - rA;
    final err = C.length;
    final mA = a.invMass, mB = b.invMass, iA = a.invI, iB = b.invI;
    final k11 = mA + mB + iA * rA.y * rA.y + iB * rB.y * rB.y;
    final k12 = -iA * rA.x * rA.y - iB * rB.x * rB.y;
    final k22 = mA + mB + iA * rA.x * rA.x + iB * rB.x * rB.x;
    final imp = -Mat22(k11, k12, k12, k22).solve(C);
    a.c = a.c - imp * mA;
    a.a -= iA * rA.cross(imp);
    b.c = b.c + imp * mB;
    b.a += iB * rB.cross(imp);
    return err <= linearSlop;
  }
}

/// Soft spring that drags a point on a body toward a target (mouse dragging).
class MouseJoint extends Joint {
  final Vec2 localAnchor;
  Vec2 target;
  double maxForce, frequency, dampingRatio;
  Vec2 _impulse = Vec2.zero, _rB = Vec2.zero, _C = Vec2.zero;
  Mat22 _mass = const Mat22(0, 0, 0, 0);
  double _gamma = 0;

  MouseJoint(Body ground, Body body, this.target,
      {required this.maxForce, this.frequency = 5, this.dampingRatio = 0.7})
      : localAnchor = body.localPoint(target),
        super(ground, body);

  @override
  void _initVelocity(double h, bool warm) {
    final b = bodyB;
    final omega = 2 * m.pi * frequency;
    final d = 2 * b.mass * dampingRatio * omega;
    final k = b.mass * omega * omega;
    _gamma = h * (d + h * k);
    if (_gamma != 0) _gamma = 1 / _gamma;
    final beta = h * k * _gamma;
    _rB = Rot(b.a).apply(localAnchor - b.localCenter);
    final mB = b.invMass, iB = b.invI;
    _mass = Mat22(
      mB + iB * _rB.y * _rB.y + _gamma,
      -iB * _rB.x * _rB.y,
      -iB * _rB.x * _rB.y,
      mB + iB * _rB.x * _rB.x + _gamma,
    ).inverse;
    _C = (b.c + _rB - target) * beta;
    b.w *= 0.98;
    if (warm) {
      b.v = b.v + _impulse * mB;
      b.w += iB * _rB.cross(_impulse);
    } else {
      _impulse = Vec2.zero;
    }
  }

  @override
  void _solveVelocity(double h) {
    final b = bodyB;
    final cdot = b.v + crossSV(b.w, _rB);
    var imp = _mass.mul(-(cdot + _C + _impulse * _gamma));
    final old = _impulse;
    _impulse = _impulse + imp;
    final maxImp = h * maxForce;
    if (_impulse.lengthSquared > maxImp * maxImp) {
      _impulse = _impulse * (maxImp / _impulse.length);
    }
    imp = _impulse - old;
    b.v = b.v + imp * b.invMass;
    b.w += b.invI * _rB.cross(imp);
  }

  @override
  bool _solvePosition() => true;
}

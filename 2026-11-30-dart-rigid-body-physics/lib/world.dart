/// Bodies, contacts and the time-stepping loop.
library;

import 'dart:math' as m;
import 'broadphase.dart';
import 'collision.dart';
import 'math.dart';
import 'settings.dart';
import 'shapes.dart';

part 'contact_solver.dart';
part 'joints.dart';

enum BodyType { static, kinematic, dynamic }

class Body {
  final World world;
  final int id;
  final BodyType type;
  final Shape shape;
  final double friction, restitution, density;
  double linearDamping, angularDamping, gravityScale;
  Object? userData;

  // Mass properties.
  late final double mass, invMass, inertia, invI;
  late final Vec2 localCenter;

  // State: center of mass position/angle + velocities.
  Vec2 c;
  double a;
  Vec2 v;
  double w;
  Xf xf = Xf.identity;
  Vec2 force = Vec2.zero;
  double torque = 0;

  int _proxy = -1;
  final List<Joint> _joints = [];

  Body._(this.world, this.id, this.type, this.shape, Vec2 position,
      double angle, this.density, this.friction, this.restitution,
      {Vec2 velocity = Vec2.zero,
      double angularVelocity = 0,
      this.linearDamping = 0,
      this.angularDamping = 0,
      this.gravityScale = 1,
      this.userData})
      : c = position,
        a = angle,
        v = velocity,
        w = angularVelocity {
    if (type == BodyType.dynamic) {
      final md = shape.computeMass(density);
      mass = md.mass;
      invMass = mass > 0 ? 1 / mass : 0;
      localCenter = md.center;
      inertia = md.inertia - mass * md.center.lengthSquared;
      invI = inertia > 0 ? 1 / inertia : 0;
    } else {
      mass = 0;
      invMass = 0;
      inertia = 0;
      invI = 0;
      localCenter = Vec2.zero;
      if (type == BodyType.static) {
        v = Vec2.zero;
        w = 0;
      }
    }
    final q = Rot(angle);
    xf = Xf(position, q);
    c = q.apply(localCenter) + position;
  }

  Vec2 get position => xf.p;
  double get angle => a;
  bool get isDynamic => type == BodyType.dynamic;

  void _synchronize() {
    final q = Rot(a);
    xf = Xf(c - q.apply(localCenter), q);
  }

  Vec2 worldPoint(Vec2 local) => xf.apply(local);
  Vec2 localPoint(Vec2 world) => xf.applyT(world);
  Vec2 velocityAt(Vec2 p) => v + crossSV(w, p - c);

  void applyLinearImpulse(Vec2 j, Vec2 point) {
    if (!isDynamic) return;
    v = v + j * invMass;
    w += invI * (point - c).cross(j);
  }

  double get kineticEnergy =>
      0.5 * mass * v.lengthSquared + 0.5 * inertia * w * w;
}

class Contact {
  final Body a, b;
  Manifold manifold = Manifold.empty;
  final double friction, restitution;
  Contact(this.a, this.b)
      : friction = m.sqrt(a.friction * b.friction),
        restitution = m.max(a.restitution, b.restitution);
  bool get touching => manifold.pointCount > 0;

  /// Number of points in the last update whose feature id matched a point
  /// from the previous frame (and therefore inherited its impulses).
  int matched = 0;

  void update() {
    final old = manifold;
    matched = 0;
    final next = collide(a.shape, a.xf, b.shape, b.xf);
    for (final np in next.points) {
      for (final op in old.points) {
        if (op.id == np.id) {
          np.normalImpulse = op.normalImpulse;
          np.tangentImpulse = op.tangentImpulse;
          matched++;
          break;
        }
      }
    }
    manifold = next;
  }

  WorldManifold get worldManifold =>
      WorldManifold.of(manifold, a.xf, a.shape.radius, b.xf, b.shape.radius);
}

class StepStats {
  int contacts = 0, touching = 0, points = 0, treeHeight = 0;
  int manifoldPoints = 0, matchedPoints = 0;
  int positionIterationsUsed = 0;
}

class World {
  Vec2 gravity;
  final List<Body> bodies = [];
  final List<Joint> joints = [];
  final Map<int, Contact> _contacts = {};
  final DynamicTree tree = DynamicTree();
  int _nextId = 0;

  // Solver switches (exposed for the ablation study).
  bool warmStarting = true;
  bool blockSolver = true;
  bool positionCorrection = true;
  final StepStats stats = StepStats();

  World({this.gravity = const Vec2(0, -10)});

  Iterable<Contact> get contacts => _contacts.values;

  Body createBody(
    Shape shape, {
    BodyType type = BodyType.dynamic,
    Vec2 position = Vec2.zero,
    double angle = 0,
    double density = 1,
    double friction = 0.6,
    double restitution = 0,
    Vec2 velocity = Vec2.zero,
    double angularVelocity = 0,
    double linearDamping = 0,
    double angularDamping = 0,
    double gravityScale = 1,
    Object? userData,
  }) {
    final b = Body._(this, _nextId++, type, shape, position, angle, density,
        friction, restitution,
        velocity: velocity,
        angularVelocity: angularVelocity,
        linearDamping: linearDamping,
        angularDamping: angularDamping,
        gravityScale: gravityScale,
        userData: userData);
    b._proxy = tree.createProxy(shape.computeAABB(b.xf), b);
    bodies.add(b);
    return b;
  }

  void destroyBody(Body b) {
    for (final j in [...b._joints]) {
      destroyJoint(j);
    }
    _contacts.removeWhere((_, c) => c.a == b || c.b == b);
    tree.destroyProxy(b._proxy);
    bodies.remove(b);
  }

  T addJoint<T extends Joint>(T j) {
    joints.add(j);
    j.bodyA._joints.add(j);
    j.bodyB._joints.add(j);
    if (!j.collideConnected) {
      _contacts.remove(_key(j.bodyA, j.bodyB));
    }
    return j;
  }

  void destroyJoint(Joint j) {
    joints.remove(j);
    j.bodyA._joints.remove(j);
    j.bodyB._joints.remove(j);
  }

  static int _key(Body a, Body b) =>
      a.id < b.id ? a.id * 0x100000 + b.id : b.id * 0x100000 + a.id;

  bool _shouldCollide(Body a, Body b) {
    if (!a.isDynamic && !b.isDynamic) return false;
    for (final j in a._joints) {
      if (!j.collideConnected && (j.bodyA == b || j.bodyB == b)) return false;
    }
    return true;
  }

  void _findNewContacts() {
    for (final body in bodies) {
      final p = body._proxy;
      if (!tree.wasMoved(p)) continue;
      tree.query(tree.fatAABB(p), (other) {
        if (other == p) return true;
        final ob = tree.userData(other) as Body;
        final key = _key(body, ob);
        if (_contacts.containsKey(key)) return true;
        if (!_shouldCollide(body, ob)) return true;
        // Polygon must be shape A for polygon-circle pairs.
        final bool bodyFirst;
        if (body.shape.runtimeType != ob.shape.runtimeType) {
          bodyFirst = body.shape is Polygon;
        } else {
          bodyFirst = body.id < ob.id;
        }
        _contacts[key] = bodyFirst ? Contact(body, ob) : Contact(ob, body);
        return true;
      });
    }
    for (final body in bodies) {
      tree.clearMoved(body._proxy);
    }
  }

  void _collide() {
    final dead = <int>[];
    stats
      ..manifoldPoints = 0
      ..matchedPoints = 0;
    _contacts.forEach((key, c) {
      if (!tree.fatAABB(c.a._proxy).overlaps(tree.fatAABB(c.b._proxy))) {
        dead.add(key);
        return;
      }
      c.update();
      stats.manifoldPoints += c.manifold.pointCount;
      stats.matchedPoints += c.matched;
    });
    dead.forEach(_contacts.remove);
  }

  /// Advance the simulation by [dt] seconds.
  void step(double dt,
      {int velocityIterations = 8, int positionIterations = 3}) {
    _findNewContacts();
    _collide();
    _solve(dt, velocityIterations, positionIterations);
    stats
      ..contacts = _contacts.length
      ..treeHeight = tree.height;
  }

  void _solve(double h, int velIters, int posIters) {
    // Integrate velocities.
    for (final b in bodies) {
      if (!b.isDynamic) continue;
      var v = b.v + (gravity * b.gravityScale + b.force * b.invMass) * h;
      var w = b.w + h * b.invI * b.torque;
      v = v * (1.0 / (1.0 + h * b.linearDamping));
      w *= 1.0 / (1.0 + h * b.angularDamping);
      b.v = v;
      b.w = w;
      b.force = Vec2.zero;
      b.torque = 0;
    }

    final touching = [
      for (final c in _contacts.values)
        if (c.touching) c
    ];
    final solver = _ContactSolver(touching, h, warmStarting, blockSolver);
    stats
      ..touching = touching.length
      ..points = solver.pointCount;
    solver.initializeVelocityConstraints();
    if (warmStarting) solver.warmStart();
    for (final j in joints) {
      j._initVelocity(h, warmStarting);
    }

    for (var i = 0; i < velIters; i++) {
      for (final j in joints) {
        j._solveVelocity(h);
      }
      solver.solveVelocityConstraints();
    }
    solver.storeImpulses();

    // Integrate positions (with motion clamps).
    for (final b in bodies) {
      if (b.type == BodyType.static) continue;
      var v = b.v;
      var w = b.w;
      final t = v * h;
      if (t.lengthSquared > maxTranslation * maxTranslation) {
        v = v * (maxTranslation / t.length);
      }
      final r = h * w;
      if (r * r > maxRotation * maxRotation) w *= maxRotation / r.abs();
      b.v = v;
      b.w = w;
      b.c = b.c + v * h;
      b.a += h * w;
    }

    stats.positionIterationsUsed = 0;
    if (positionCorrection) {
      for (var i = 0; i < posIters; i++) {
        final contactsOk = solver.solvePositionConstraints();
        var jointsOk = true;
        for (final j in joints) {
          jointsOk = j._solvePosition() && jointsOk;
        }
        stats.positionIterationsUsed = i + 1;
        if (contactsOk && jointsOk) break;
      }
    }

    // Synchronize transforms and the broad phase.
    for (final b in bodies) {
      if (b.type == BodyType.static) continue;
      final oldP = b.xf.p;
      b._synchronize();
      tree.moveProxy(b._proxy, b.shape.computeAABB(b.xf), b.xf.p - oldP);
    }
  }

  /// Bodies whose shape contains [p].
  List<Body> queryPoint(Vec2 p) {
    final out = <Body>[];
    tree.query(AABB(p.x, p.y, p.x, p.y), (proxy) {
      final b = tree.userData(proxy) as Body;
      if (b.shape.testPoint(b.xf, p)) out.add(b);
      return true;
    });
    return out;
  }

  Vec2 get linearMomentum {
    var p = Vec2.zero;
    for (final b in bodies) {
      p = p + b.v * b.mass;
    }
    return p;
  }

  double get kineticEnergy => bodies.fold(0.0, (s, b) => s + b.kineticEnergy);

  double get potentialEnergy => bodies.fold(
      0.0, (s, b) => s - b.mass * b.gravityScale * gravity.dot(b.c));
}

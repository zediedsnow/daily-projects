/// Demo / benchmark scenes shared by the CLI tools and the browser demo.
library;

import 'dart:math' as m;
import 'tumble.dart';

typedef SceneBuilder = void Function(World w, m.Random rng);

Body ground(World w, {double halfWidth = 40}) =>
    w.createBody(Polygon.box(halfWidth, 1),
        type: BodyType.static, position: const Vec2(0, -1));

/// Classic box pyramid. Returns the boxes, bottom row first.
List<Body> pyramid(World w, {int rows = 20, double size = 1.0, double x0 = 0}) {
  final h = size / 2;
  final boxes = <Body>[];
  for (var i = 0; i < rows; i++) {
    for (var j = i; j < rows; j++) {
      final x = x0 + (j - (rows - 1) / 2) * size - i * size / 2;
      // Shrink the core by the skin so skins touch exactly at the grid spacing.
      boxes.add(w.createBody(Polygon.box(h - polygonRadius, h - polygonRadius),
          position: Vec2(x, h + i * size), friction: 0.6));
    }
  }
  return boxes;
}

void scenePyramid(World w, m.Random rng) {
  ground(w);
  pyramid(w, rows: 20, size: 0.9);
}

void sceneDominoes(World w, m.Random rng) {
  ground(w);
  // Staircase of dominoes falling into a pyramid.
  for (var i = 0; i < 26; i++) {
    final y = 0.0 + (i < 13 ? 0.0 : 0.0);
    final b = w.createBody(Polygon.box(0.1, 1.0),
        position: Vec2(-15 + i * 1.0, 1.0 + y), friction: 0.3, density: 2);
    if (i == 0) b.w = -1.4;
  }
  pyramid(w, rows: 8, size: 0.8, x0: 15);
}

void sceneBridge(World w, m.Random rng) {
  final g = ground(w);
  const n = 30;
  const linkW = 1.0;
  final x0 = -n * linkW / 2;
  // Two pillars.
  w.createBody(Polygon.box(0.6, 3),
      type: BodyType.static, position: Vec2(x0 - 0.6, 3));
  w.createBody(Polygon.box(0.6, 3),
      type: BodyType.static, position: Vec2(-x0 + 0.6, 3));
  Body prev = g;
  for (var i = 0; i < n; i++) {
    final plank = w.createBody(Polygon.box(linkW / 2, 0.125),
        position: Vec2(x0 + linkW / 2 + i * linkW, 6),
        density: 20,
        friction: 0.6);
    w.addJoint(RevoluteJoint(prev, plank, Vec2(x0 + i * linkW, 6)));
    prev = plank;
  }
  w.addJoint(RevoluteJoint(prev, g, Vec2(-x0, 6)));
  // Drop some cargo on it.
  for (var i = 0; i < 12; i++) {
    final x = -10 + rng.nextDouble() * 20;
    final shape = i.isEven
        ? Polygon.regular(3 + rng.nextInt(5), 0.4 + rng.nextDouble() * 0.4)
        : Circle(0.3 + rng.nextDouble() * 0.4);
    w.createBody(shape,
        position: Vec2(x, 9 + i * 1.2), angle: rng.nextDouble() * 6);
  }
}

void sceneBallPit(World w, m.Random rng) {
  ground(w);
  // Funnel walls.
  w.createBody(Polygon.box(0.3, 9, angle: 0.35),
      type: BodyType.static, position: const Vec2(-12, 8));
  w.createBody(Polygon.box(0.3, 9, angle: -0.35),
      type: BodyType.static, position: const Vec2(12, 8));
  for (var i = 0; i < 220; i++) {
    final x = -12 + rng.nextDouble() * 24;
    final y = 4 + rng.nextDouble() * 30;
    final kind = rng.nextInt(3);
    final Shape s = switch (kind) {
      0 => Circle(0.25 + rng.nextDouble() * 0.35),
      1 =>
        Polygon.box(0.2 + rng.nextDouble() * 0.4, 0.2 + rng.nextDouble() * 0.4),
      _ => Polygon.regular(3 + rng.nextInt(6), 0.3 + rng.nextDouble() * 0.35),
    };
    w.createBody(s,
        position: Vec2(x, y),
        angle: rng.nextDouble() * 6.28,
        restitution: kind == 0 ? 0.3 : 0,
        friction: 0.5);
  }
}

void sceneCar(World w, m.Random rng) {
  final g = ground(w, halfWidth: 60);
  // Bumpy terrain made of static ramps.
  for (var i = 0; i < 6; i++) {
    final x = -27 + i * 5.5;
    w.createBody(
        Polygon([
          const Vec2(-2.5, 0),
          const Vec2(2.5, 0),
          Vec2(0, 0.4 + (i % 3) * 0.35)
        ]),
        type: BodyType.static,
        position: Vec2(x, 0));
  }
  final chassis = w.createBody(
      Polygon([
        const Vec2(-1.6, -0.3),
        const Vec2(1.6, -0.3),
        const Vec2(1.4, 0.3),
        const Vec2(-0.2, 0.7),
        const Vec2(-1.5, 0.4)
      ]),
      position: const Vec2(-34, 2),
      density: 1.5,
      userData: 'chassis');
  for (final dx in [-1.0, 1.0]) {
    final wheel = w.createBody(Circle(0.55),
        position: Vec2(-34 + dx, 1.3), friction: 0.95, density: 1);
    w.addJoint(RevoluteJoint(chassis, wheel, wheel.c,
        enableMotor: true, motorSpeed: -14, maxMotorTorque: 60));
  }
  // Something to plough through.
  pyramid(w, rows: 6, size: 0.7, x0: 6);
  for (var i = 0; i < 25; i++) {
    w.createBody(Circle(0.25),
        position: Vec2(14 + (i % 5) * 0.55, 0.3 + (i ~/ 5) * 0.55));
  }
  g.userData = 'ground';
}

final Map<String, SceneBuilder> scenes = {
  'pyramid': scenePyramid,
  'dominoes': sceneDominoes,
  'bridge': sceneBridge,
  'ball pit': sceneBallPit,
  'motor car': sceneCar,
};

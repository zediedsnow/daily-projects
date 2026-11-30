import 'dart:math' as m;
import 'package:tumble/tumble.dart';
import 'package:tumble/scenes.dart';

void main() {
  for (final rho in [0.1, 2.0, 5.0])
    for (final it in [
      [8, 3],
      [40, 20],
      [200, 100]
    ]) {
      final w = World();
      final anchor = w.createBody(Polygon.box(0.5, 0.5),
          type: BodyType.static, position: const Vec2(0, 40));
      Body prev = anchor;
      Vec2 at(double d) => Vec2(0, 40 - d);
      for (var i = 0; i < 30; i++) {
        final l = w.createBody(Polygon.box(0.5, 0.1),
            position: at(0.5 + i), angle: m.pi / 2, density: 2);
        w.addJoint(RevoluteJoint(prev, l, at(i.toDouble())));
        prev = l;
      }
      final weight =
          w.createBody(Polygon.box(1, 1), position: at(31), density: rho);
      w.addJoint(RevoluteJoint(prev, weight, at(30)));
      final gaps = <String>[];
      for (var s = 0; s < 600; s++) {
        w.step(1 / 60, velocityIterations: it[0], positionIterations: it[1]);
        if (s % 120 == 119) {
          var g = 0.0;
          for (final j in w.joints.cast<RevoluteJoint>())
            g = m.max(g, (j.anchorA - j.anchorB).length);
          gaps.add((g * 1000).toStringAsFixed(2));
        }
      }
      print(
          'hang rho=$rho it=$it gaps(mm) every 2s: $gaps  weight x=${weight.c.x.toStringAsFixed(4)} maxw=${w.bodies.map((b) => b.w.abs()).reduce(m.max).toStringAsFixed(4)}');
    }
  final w = World();
  ground(w);
  final boxes = pyramid(w, rows: 20);
  final ys = <String>[];
  for (var s = 0; s < 60 * 40; s++) {
    w.step(1 / 60);
    if (s % 300 == 299) ys.add(boxes.last.position.y.toStringAsFixed(4));
  }
  print('pyramid top y every 5s: $ys (ideal 19.5)');
}

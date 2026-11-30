// Throughput benchmark: dart compile exe bin/bench.dart && ./bin/bench.exe
import 'dart:math' as m;
import 'package:tumble/tumble.dart';
import 'package:tumble/scenes.dart';

void main() {
  print(
      'scene        bodies  contacts  points   ms/step  (600 steps @ 60 Hz, 8 vel + 3 pos iterations)');
  for (final name in scenes.keys) {
    final w = World();
    scenes[name]!(w, m.Random(1));
    for (var i = 0; i < 120; i++) {
      w.step(1 / 60);
    }
    final sw = Stopwatch()..start();
    for (var i = 0; i < 600; i++) {
      w.step(1 / 60);
    }
    final ms = sw.elapsedMicroseconds / 1000 / 600;
    print(
        '${name.padRight(12)} ${w.bodies.length.toString().padLeft(6)}  ${w.stats.touching.toString().padLeft(8)}  ${w.stats.points.toString().padLeft(6)}  ${ms.toStringAsFixed(3).padLeft(8)}');
  }
}

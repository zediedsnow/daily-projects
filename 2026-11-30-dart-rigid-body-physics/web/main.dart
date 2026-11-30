// Browser demo: compiled to JavaScript with `dart compile js`.
import 'dart:html';
import 'dart:math' as m;
import 'package:tumble/tumble.dart';
import 'package:tumble/scenes.dart';

late CanvasElement canvas;
late CanvasRenderingContext2D ctx;
late World world;
late Body mouseGround;
MouseJoint? drag;
var sceneName = 'pyramid';
var paused = false;
var showContacts = false;
var stepMs = 0.0;
final rng = m.Random(7);

// Camera: world metres -> pixels.
var scale = 20.0;
var camX = 0.0, camY = 9.0;

Vec2 toWorld(num px, num py) => Vec2((px - canvas.width! / 2) / scale + camX,
    (canvas.height! / 2 - py) / scale + camY);

const palette = [
  '#e4572e',
  '#29335c',
  '#f3a712',
  '#669bbc',
  '#a8c686',
  '#8f5c9c',
  '#2a9d8f'
];

void load(String name) {
  sceneName = name;
  world = World();
  scenes[name]!(world, m.Random(1));
  mouseGround = world.createBody(Circle(0.01),
      type: BodyType.static, position: const Vec2(0, -100));
  drag = null;
  final sel = querySelector('#scene') as SelectElement;
  sel.value = name;
  final (sc, cx, cy) = switch (name) {
    'motor car' => (40.0, 0.0, 3.5),
    'ball pit' => (22.0, 0.0, 7.5),
    'bridge' => (30.0, 0.0, 4.0),
    'dominoes' => (30.0, 0.0, 4.5),
    _ => (22.0, 0.0, 9.0),
  };
  scale = sc * canvas.width! / 1280;
  camX = cx;
  camY = cy;
}

void resize() {
  final dpr = window.devicePixelRatio;
  final w = window.innerWidth!, h = window.innerHeight! - 56;
  canvas.width = (w * dpr).round();
  canvas.height = (h * dpr).round();
  canvas.style.width = '${w}px';
  canvas.style.height = '${h}px';
  load(sceneName);
}

String colorFor(Body b) {
  if (b.type == BodyType.static) return '#3d405b';
  return palette[b.id % palette.length];
}

void draw() {
  final w = canvas.width!, h = canvas.height!;
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  final g = ctx.createLinearGradient(0, 0, 0, h);
  g.addColorStop(0, '#fdf6e3');
  g.addColorStop(1, '#efe6cf');
  ctx.fillStyle = g;
  ctx.fillRect(0, 0, w, h);
  ctx.setTransform(
      scale, 0, 0, -scale, w / 2 - camX * scale, h / 2 + camY * scale);
  ctx.lineWidth = 1.5 / scale;
  ctx.lineJoin = 'round';

  for (final b in world.bodies) {
    if (b == mouseGround) continue;
    final xf = b.xf;
    ctx.beginPath();
    final shape = b.shape;
    switch (shape) {
      case Polygon():
        final vs = shape.vertices;
        final p0 = xf.apply(vs[0]);
        ctx.moveTo(p0.x, p0.y);
        for (var i = 1; i < vs.length; i++) {
          final p = xf.apply(vs[i]);
          ctx.lineTo(p.x, p.y);
        }
        ctx.closePath();
      case Circle():
        final c = xf.apply(shape.center);
        ctx.arc(c.x, c.y, shape.radius, 0, 2 * m.pi);
    }
    ctx.fillStyle = colorFor(b);
    ctx.globalAlpha = b.type == BodyType.static ? 1 : 0.88;
    ctx.fill();
    ctx.globalAlpha = 1;
    ctx.strokeStyle = '#1d1d1d';
    ctx.stroke();
    if (shape is Circle) {
      // Spoke so rotation is visible.
      final c = xf.apply(shape.center);
      final e = xf.apply(shape.center + Vec2(shape.radius, 0));
      ctx.beginPath();
      ctx.moveTo(c.x, c.y);
      ctx.lineTo(e.x, e.y);
      ctx.stroke();
    }
  }

  for (final j in world.joints) {
    if (j is RevoluteJoint) {
      final p = j.anchorA;
      ctx.beginPath();
      ctx.arc(p.x, p.y, 4 / scale, 0, 2 * m.pi);
      ctx.fillStyle = '#fdf6e3';
      ctx.fill();
      ctx.stroke();
    } else if (j is MouseJoint) {
      final a = j.bodyB.worldPoint(j.localAnchor);
      ctx.beginPath();
      ctx.moveTo(a.x, a.y);
      ctx.lineTo(j.target.x, j.target.y);
      ctx.strokeStyle = '#e4572e';
      ctx.lineWidth = 3 / scale;
      ctx.stroke();
      ctx.lineWidth = 1.5 / scale;
    }
  }

  if (showContacts) {
    for (final c in world.contacts) {
      if (!c.touching) continue;
      final wm = c.worldManifold;
      for (var i = 0; i < wm.points.length; i++) {
        final p = wm.points[i];
        final imp = c.manifold.points[i].normalImpulse;
        final len = m.min(0.05 + imp * 0.5, 1.5);
        ctx.beginPath();
        ctx.moveTo(p.x, p.y);
        final q = p + wm.normal * len;
        ctx.lineTo(q.x, q.y);
        ctx.strokeStyle = '#d00000';
        ctx.lineWidth = 2 / scale;
        ctx.stroke();
        ctx.lineWidth = 1.5 / scale;
        ctx.fillStyle = '#d00000';
        ctx.fillRect(
            p.x - 2.5 / scale, p.y - 2.5 / scale, 5 / scale, 5 / scale);
      }
    }
  }

  ctx.setTransform(1, 0, 0, 1, 0, 0);
  final s = world.stats;
  (querySelector('#stats') as Element).text =
      '${world.bodies.length - 1} bodies · ${s.touching} contacts · ${s.points} points · '
      'tree height ${s.treeHeight} · ${stepMs.toStringAsFixed(2)} ms/step';
}

void follow() {
  for (final b in world.bodies) {
    if (b.userData == 'chassis') camX = camX + (b.c.x + 4 - camX) * 0.08;
  }
}

void tick(num _) {
  follow();
  if (!paused) {
    final sw = Stopwatch()..start();
    world.step(1 / 60);
    stepMs = stepMs * 0.9 + sw.elapsedMicroseconds / 1000 * 0.1;
  }
  draw();
  window.requestAnimationFrame(tick);
}

Vec2 eventPos(MouseEvent e) {
  final dpr = window.devicePixelRatio;
  final r = canvas.getBoundingClientRect();
  return toWorld((e.client.x - r.left) * dpr, (e.client.y - r.top) * dpr);
}

void spawn(Vec2 p) {
  final k = rng.nextInt(3);
  final Shape s = switch (k) {
    0 => Circle(0.3 + rng.nextDouble() * 0.5),
    1 =>
      Polygon.box(0.3 + rng.nextDouble() * 0.6, 0.3 + rng.nextDouble() * 0.6),
    _ => Polygon.regular(3 + rng.nextInt(6), 0.4 + rng.nextDouble() * 0.5),
  };
  world.createBody(s,
      position: p,
      angle: rng.nextDouble() * 6,
      density: 1 + rng.nextDouble() * 2);
}

void main() {
  canvas = querySelector('#view') as CanvasElement;
  ctx = canvas.context2D;
  final sel = querySelector('#scene') as SelectElement;
  for (final name in scenes.keys) {
    sel.append(OptionElement(data: name, value: name));
  }
  final params = Uri.parse(window.location.href).queryParameters;
  sceneName = params['scene'] ?? 'pyramid';
  showContacts = params.containsKey('contacts');
  (querySelector('#contacts') as CheckboxInputElement).checked = showContacts;
  sel.onChange.listen((_) => load(sel.value!));
  querySelector('#reset')!.onClick.listen((_) => load(sceneName));
  querySelector('#pause')!.onClick.listen((e) {
    paused = !paused;
    (e.target as Element).text = paused ? 'play' : 'pause';
  });
  querySelector('#contacts')!.onChange.listen(
      (e) => showContacts = (e.target as CheckboxInputElement).checked!);

  canvas.onMouseDown.listen((e) {
    final p = eventPos(e);
    final hit = world.queryPoint(p).where((b) => b.isDynamic).toList();
    if (hit.isEmpty) {
      spawn(p);
      return;
    }
    drag = world.addJoint(
        MouseJoint(mouseGround, hit.first, p, maxForce: 1000 * hit.first.mass));
  });
  canvas.onMouseMove.listen((e) => drag?.target = eventPos(e));
  void release(_) {
    if (drag != null) world.destroyJoint(drag!);
    drag = null;
  }

  canvas.onMouseUp.listen(release);
  canvas.onMouseLeave.listen(release);
  window.onResize.listen((_) => resize());
  resize();

  // ?warm=N pre-simulates N steps (used for screenshots).
  final warm = int.tryParse(params['warm'] ?? '') ?? 0;
  for (var i = 0; i < warm; i++) {
    world.step(1 / 60);
    follow();
  }
  window.requestAnimationFrame(tick);
}

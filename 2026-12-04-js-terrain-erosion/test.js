// test.js - verification suite. Run: node test.js
'use strict';
const T = require('./terrain.js');
const GOLDEN = '97eef3e3';
let failed = 0, passed = 0;
function check(name, ok, detail) {
  if (ok) passed++; else failed++;
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? '  -  ' + detail : ''}`);
}

// 1. Bilinear gradient is the exact derivative of the bilinear surface.
{
  const n = 64, h = T.generate(n, 1), r = T.rng(9), o = {}, a = {}, b = {};
  let worst = 0;
  for (let k = 0; k < 20000; k++) {
    const x = 1 + r() * (n - 3), y = 1 + r() * (n - 3), e = 1e-6;
    // Stay inside one cell so the finite difference sees a single bilinear patch.
    if (x % 1 < 2e-6 || x % 1 > 1 - 2e-6 || y % 1 < 2e-6 || y % 1 > 1 - 2e-6) continue;
    T.heightGrad(h, n, x, y, o);
    const gx = (T.heightGrad(h, n, x + e, y, a).h - T.heightGrad(h, n, x - e, y, b).h) / (2 * e);
    const gy = (T.heightGrad(h, n, x, y + e, a).h - T.heightGrad(h, n, x, y - e, b).h) / (2 * e);
    worst = Math.max(worst, Math.abs(gx - o.gx), Math.abs(gy - o.gy));
  }
  check('bilinear gradient matches finite differences (20k points)', worst < 1e-7, `max abs err ${worst.toExponential(2)}`);
}

// 2. Hydraulic erosion conserves mass: every unit removed is deposited or leaves the map.
for (const seed of [1, 2, 3]) {
  const n = 128, h = T.generate(n, seed), before = T.sum(h);
  const e = new T.HydraulicEroder(h, n, seed, { capacity: 1 }).run(60000);
  const err = Math.abs(T.sum(h) - before + e.lost);
  let neg = 0; for (const v of h) if (v < -1e-12) neg++;
  check(`droplet erosion conserves mass (seed ${seed}, 60k droplets)`, err < 1e-9 && neg === 0,
    `eroded ${e.eroded.toFixed(2)}, deposited ${e.deposited.toFixed(2)}, lost ${e.lost.toFixed(3)}, imbalance ${err.toExponential(2)}`);
}

// 3. Thermal erosion conserves mass exactly and relaxes slopes toward the talus angle.
{
  const n = 64, h = T.generate(n, 5), before = T.sum(h), talus = 0.01;
  const steep = g => { let s = 0; for (let y = 0; y < n; y++) for (let x = 0; x < n - 1; x++) s = Math.max(s, Math.abs(g[y * n + x] - g[y * n + x + 1])); return s; };
  const s0 = steep(h);
  T.thermal(h, n, 3000, talus, 0.5);
  const err = Math.abs(T.sum(h) - before), s1 = steep(h);
  check('thermal erosion conserves mass', err < 1e-10, `imbalance ${err.toExponential(2)}`);
  check('thermal erosion relaxes slopes to the talus angle', s1 < talus * (1 + 1e-6), `max step ${s0.toFixed(4)} -> ${s1.toFixed(4)} (talus ${talus}) after 3000 iterations`);
}

// 4. Priority-Flood equals the brute-force "spill elevation" fixed point, and routes every cell to the edge.
{
  let worst = 0, cyc = 0, unrouted = 0, trials = 0;
  for (let t = 0; t < 300; t++) {
    const n = 5 + (t % 12), r = T.rng(100 + t), h = new Float64Array(n * n);
    for (let i = 0; i < h.length; i++) h[i] = Math.floor(r() * 8) / 8; // many ties and flats
    const { z, recv } = T.fillAndRoute(h, n);
    // Brute force: w = max(h, min over 8-neighbours of w), boundary w = h, iterate to fixed point.
    const w = new Float64Array(n * n).fill(Infinity);
    for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) if (!x || !y || x === n - 1 || y === n - 1) w[y * n + x] = h[y * n + x];
    for (let changed = true; changed;) {
      changed = false;
      for (let y = 1; y < n - 1; y++) for (let x = 1; x < n - 1; x++) {
        let m = Infinity;
        for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) if (dx || dy) m = Math.min(m, w[(y + dy) * n + x + dx]);
        const v = Math.max(h[y * n + x], m);
        if (v < w[y * n + x]) { w[y * n + x] = v; changed = true; }
      }
    }
    for (let i = 0; i < h.length; i++) worst = Math.max(worst, Math.abs(z[i] - w[i]));
    for (let i = 0; i < h.length; i++) {
      const x = i % n, y = (i / n) | 0, edge = !x || !y || x === n - 1 || y === n - 1;
      if (!edge && recv[i] < 0) unrouted++;
      let j = i, steps = 0; while (recv[j] >= 0 && steps <= n * n) { if (!(z[recv[j]] < z[j])) { cyc++; break; } j = recv[j]; steps++; }
      if (steps > n * n) cyc++;
    }
    trials++;
  }
  check(`priority-flood matches brute-force spill elevations (${trials} random grids with flats)`, worst < 1e-6, `max |z - w| ${worst.toExponential(2)} (epsilon gradients)`);
  check('every cell drains strictly downhill to the map edge', cyc === 0 && unrouted === 0, `${cyc} non-descending links, ${unrouted} unrouted cells`);
}

// 5. Stream-power steady state: S = (U/K) A^-m exactly, so the fitted concavity is m.
for (const m of [0.5, 0.4]) {
  const n = 96, h = Float64Array.from(T.generate(n, 3), v => v * 2);
  const U = 5e-4, K = 2e-4;
  const sp = new T.StreamPower(h, n, { K, m, D: 0, dt: 5000, U0: U });
  let steps = 0;
  while (steps < 20000) { sp.step(1); steps++; if (sp.maxChange < 1e-13) break; }
  sp.step(1); // area/receivers of the final surface
  const { recv } = T.fillAndRoute(h, n);
  let worst = 0;
  for (let i = 0; i < h.length; i++) {
    const r = recv[i]; if (r < 0) continue;
    const dx = (r % n) - (i % n), dy = ((r / n) | 0) - ((i / n) | 0);
    const S = (h[i] - h[r]) / Math.hypot(dx, dy), pred = (U / K) * Math.pow(sp.area[i], -m);
    worst = Math.max(worst, Math.abs(S / pred - 1));
  }
  const a = T.analyse(h, n, 1);
  check(`stream power reaches the analytic steady state (m = ${m}, ${steps} implicit steps)`, worst < 1e-6, `max relative slope error ${worst.toExponential(2)}`);
  check(`slope-area fit recovers concavity theta = ${m}`, Math.abs(a.concavity - m) < 0.01 && Math.abs(a.ksn / (U / K) - 1) < 0.02,
    `theta ${a.concavity.toFixed(4)}, ks ${a.ksn.toFixed(3)} (expected ${(U / K).toFixed(3)}), R^2 ${a.flintR2.toFixed(5)}`);
}

// 6. Drainage areas add up: the outlets collect exactly every cell.
{
  const n = 128, h = T.generate(n, 11), a = T.analyse(h, n);
  let out = 0;
  for (let i = 0; i < h.length; i++) if (a.recv[i] < 0) out += a.area[i];
  check('drainage areas sum to the map size at the outlets', out === n * n, `${out} of ${n * n}`);
}

// 7. Determinism: the pipeline is a pure function of the seed.
{
  const run = seed => { let last; for (const s of T.pipeline(96, seed, { spSteps: 60, droplets: 20000 })) last = s; return T.hash(last.h); };
  const a = run(7), b = run(7), c = run(8);
  check('pipeline is deterministic for a seed', a === b && a !== c, `seed 7 -> ${a}, again -> ${b}, seed 8 -> ${c}`);
  // Golden value: the same hash is produced by Chromium (see README, shoot.js).
  check('pipeline matches the cross-engine golden hash', a === GOLDEN, `expected ${GOLDEN}`);
}

console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);

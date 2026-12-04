/*
 * terrain.js - procedural terrain, particle hydraulic erosion, thermal erosion
 * and drainage-network analysis. Zero dependencies. Works as a classic browser
 * <script> (exposes globalThis.Terrain) and as a CommonJS module in Node.
 *
 * Heights live in a Float64Array, row-major, index = y * size + x.
 */
(function (root) {
  'use strict';

  // ---------------------------------------------------------------- PRNG
  // mulberry32: tiny, fast, fully deterministic 32-bit generator.
  function rng(seed) {
    let a = seed >>> 0;
    return function () {
      a = (a + 0x6D2B79F5) >>> 0;
      let t = a;
      t = Math.imul(t ^ (t >>> 15), t | 1);
      t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }

  // ---------------------------------------------------------------- noise
  // 2D gradient noise (Perlin-style, quintic fade) with a seeded permutation.
  function makeNoise(seed) {
    const r = rng(seed);
    const p = new Uint8Array(512);
    const perm = new Uint8Array(256);
    for (let i = 0; i < 256; i++) perm[i] = i;
    for (let i = 255; i > 0; i--) {
      const j = Math.floor(r() * (i + 1));
      const t = perm[i]; perm[i] = perm[j]; perm[j] = t;
    }
    for (let i = 0; i < 512; i++) p[i] = perm[i & 255];
    const gx = new Float64Array(256), gy = new Float64Array(256);
    // Unit gradients by rejection sampling + sqrt rather than cos/sin: the
    // simulation only uses IEEE-exact operations (+ - * / sqrt), so it is
    // bit-identical across JS engines, whose transcendental functions differ.
    for (let i = 0; i < 256; i++) {
      let u, v, l;
      do { u = r() * 2 - 1; v = r() * 2 - 1; l = u * u + v * v; } while (l > 1 || l < 1e-4);
      l = Math.sqrt(l); gx[i] = u / l; gy[i] = v / l;
    }
    const fade = t => t * t * t * (t * (t * 6 - 15) + 10);
    return function noise(x, y) {
      const xi = Math.floor(x), yi = Math.floor(y);
      const xf = x - xi, yf = y - yi;
      const X = xi & 255, Y = yi & 255;
      const h00 = p[p[X] + Y], h10 = p[p[X + 1] + Y];
      const h01 = p[p[X] + Y + 1], h11 = p[p[X + 1] + Y + 1];
      const n00 = gx[h00] * xf + gy[h00] * yf;
      const n10 = gx[h10] * (xf - 1) + gy[h10] * yf;
      const n01 = gx[h01] * xf + gy[h01] * (yf - 1);
      const n11 = gx[h11] * (xf - 1) + gy[h11] * (yf - 1);
      const u = fade(xf), v = fade(yf);
      const a = n00 + u * (n10 - n00), b = n01 + u * (n11 - n01);
      return (a + v * (b - a)) * 1.414; // roughly [-1, 1]
    };
  }

  /**
   * Base heightmap: domain-warped fBm blended with ridged multifractal,
   * shaped by a radial falloff so the map reads as a mountain massif.
   * Returns heights normalised to [0, 1].
   */
  function generate(size, seed, opts) {
    const o = Object.assign({ scale: 3.2, octaves: 8, warp: 0.55, ridge: 0.55, island: 0.35 }, opts || {});
    const n1 = makeNoise(seed), n2 = makeNoise(seed + 101), n3 = makeNoise(seed + 202);
    const h = new Float64Array(size * size);
    const fbm = (nz, x, y, oct) => {
      let s = 0, a = 0.5, f = 1, norm = 0;
      for (let i = 0; i < oct; i++) { s += a * nz(x * f, y * f); norm += a; a *= 0.5; f *= 2.02; }
      return s / norm;
    };
    const ridged = (x, y) => {
      let s = 0, a = 0.5, f = 1, w = 1, norm = 0;
      for (let i = 0; i < o.octaves; i++) {
        let v = 1 - Math.abs(n3(x * f + 17.3, y * f - 9.1));
        v *= v; v *= w; w = Math.min(1, v * 2);
        s += v * a; norm += a; a *= 0.5; f *= 2.03;
      }
      return s / norm;
    };
    for (let y = 0; y < size; y++) {
      for (let x = 0; x < size; x++) {
        const u = (x / size) * o.scale, v = (y / size) * o.scale;
        const wx = fbm(n2, u + 5.2, v + 1.3, 4), wy = fbm(n2, u - 3.7, v + 8.1, 4);
        const uu = u + o.warp * wx * 2, vv = v + o.warp * wy * 2;
        const base = fbm(n1, uu, vv, o.octaves) * 0.5 + 0.5;
        const rid = ridged(uu * 0.8, vv * 0.8);
        let e = base * (1 - o.ridge) + rid * o.ridge;
        const dx = x / (size - 1) - 0.5, dy = y / (size - 1) - 0.5;
        const d = Math.sqrt(dx * dx + dy * dy) * 2;
        e = e * (1 - o.island) + e * o.island * Math.max(0, 1 - d * d);
        h[y * size + x] = e;
      }
    }
    normalise(h);
    return h;
  }

  function normalise(h) {
    let lo = Infinity, hi = -Infinity;
    for (let i = 0; i < h.length; i++) { if (h[i] < lo) lo = h[i]; if (h[i] > hi) hi = h[i]; }
    const s = 1 / (hi - lo || 1);
    for (let i = 0; i < h.length; i++) h[i] = (h[i] - lo) * s;
  }

  // ---------------------------------------------------------------- sampling
  /** Bilinear height and its exact gradient at (x, y). Requires 0<=x,y<size-1. */
  function heightGrad(h, size, x, y, out) {
    const ix = x | 0, iy = y | 0;
    const u = x - ix, v = y - iy;
    const i = iy * size + ix;
    const a = h[i], b = h[i + 1], c = h[i + size], d = h[i + size + 1];
    out.h = a * (1 - u) * (1 - v) + b * u * (1 - v) + c * (1 - u) * v + d * u * v;
    out.gx = (b - a) * (1 - v) + (d - c) * v;
    out.gy = (c - a) * (1 - u) + (d - b) * u;
    return out;
  }

  // ---------------------------------------------------------------- hydraulic erosion
  /**
   * Particle ("droplet") hydraulic erosion after Beyer (2015), with exact
   * mass bookkeeping. Each droplet rolls downhill with inertia, picks up
   * sediment up to a capacity proportional to slope * speed * water, and
   * drops it when it slows or climbs. Erosion uses a radial brush so channels
   * have width; deposition is bilinear onto the 4 surrounding cells.
   *
   * The simulator object is incremental so the browser can animate it.
   */
  function HydraulicEroder(h, size, seed, params) {
    const P = Object.assign({
      inertia: 0.05, capacity: 4, minSlope: 0.01, minCapacity: 0.0005,
      erode: 0.3, deposit: 0.3, evaporate: 0.015, gravity: 4,
      maxSteps: 64, radius: 3, initWater: 1, initSpeed: 1, heightScale: 64,
    }, params || {});
    this.h = h; this.size = size; this.P = P; this.rand = rng(seed);
    this.flow = new Float64Array(size * size); // droplet visit density (water flux)
    this.eroded = 0; this.deposited = 0; this.lost = 0; this.droplets = 0;
    // Precompute erosion brush: for each cell, neighbours within radius + weights.
    const R = P.radius, offs = [], wts = [];
    let wsum = 0;
    for (let dy = -R; dy <= R; dy++) for (let dx = -R; dx <= R; dx++) {
      const d = Math.sqrt(dx * dx + dy * dy);
      if (d < R) { offs.push(dx, dy); const w = 1 - d / R; wts.push(w); wsum += w; }
    }
    this.brushOff = Int32Array.from(offs);
    this.brushW = Float64Array.from(wts.map(w => w / wsum));
    this.tmp = { h: 0, gx: 0, gy: 0 };
  }

  HydraulicEroder.prototype.run = function (n) {
    const { h, size, P, rand, flow, brushOff, brushW, tmp } = this;
    const S = P.heightScale; // heights are in [0,1]; S converts to cell units for slope
    const lim = size - 1;
    for (let k = 0; k < n; k++) {
      let x = rand() * (size - 2), y = rand() * (size - 2);
      let dx = 0, dy = 0, speed = P.initSpeed, water = P.initWater, sed = 0;
      for (let step = 0; step < P.maxSteps; step++) {
        const ix = x | 0, iy = y | 0, u = x - ix, v = y - iy;
        heightGrad(h, size, x, y, tmp);
        const hOld = tmp.h;
        flow[iy * size + ix] += water;
        // Update direction with inertia, normalise.
        dx = dx * P.inertia - tmp.gx * (1 - P.inertia);
        dy = dy * P.inertia - tmp.gy * (1 - P.inertia);
        let len = Math.sqrt(dx * dx + dy * dy);
        if (len < 1e-12) { dx = rand() - 0.5; dy = rand() - 0.5; len = Math.sqrt(dx * dx + dy * dy) || 1; }
        dx /= len; dy /= len;
        const nx = x + dx, ny = y + dy;
        // Left the map: sediment it carries is lost (counted for conservation).
        if (nx < 0 || ny < 0 || nx >= lim || ny >= lim) { this.lost += sed; sed = 0; break; }
        const hNew = heightGrad(h, size, nx, ny, tmp).h;
        const dh = hNew - hOld;
        const cap = Math.max(-dh * S, P.minSlope) * speed * water * P.capacity / S;
        if (sed > cap || dh > 0) {
          // Deposit: if climbing, fill the pit up to the new height (but no more
          // than we carry); otherwise drop a fraction of the surplus.
          const amt = dh > 0 ? Math.min(dh, sed) : (sed - cap) * P.deposit;
          sed -= amt;
          const i = iy * size + ix;
          h[i] += amt * (1 - u) * (1 - v);
          h[i + 1] += amt * u * (1 - v);
          h[i + size] += amt * (1 - u) * v;
          h[i + size + 1] += amt * u * v;
          this.deposited += amt;
        } else {
          // Erode with the brush, never digging deeper than dh (no new pits).
          const want = Math.min((cap - sed) * P.erode, -dh);
          let taken = 0;
          for (let b = 0; b < brushW.length; b++) {
            const bx = ix + brushOff[2 * b], by = iy + brushOff[2 * b + 1];
            if (bx < 0 || by < 0 || bx >= size || by >= size) continue;
            const j = by * size + bx;
            const d = Math.min(h[j], want * brushW[b]);
            h[j] -= d; taken += d;
          }
          sed += taken; this.eroded += taken;
        }
        speed = Math.sqrt(Math.max(0, speed * speed - dh * S * P.gravity));
        water *= 1 - P.evaporate;
        x = nx; y = ny;
        if (water < 0.01) break;
      }
      // Droplet died inside the map: drop what it still carries where it stands.
      if (sed > 0) {
        const ix = x | 0, iy = y | 0, u = x - ix, v = y - iy, i = iy * size + ix;
        h[i] += sed * (1 - u) * (1 - v); h[i + 1] += sed * u * (1 - v);
        h[i + size] += sed * (1 - u) * v; h[i + size + 1] += sed * u * v;
        this.deposited += sed;
      }
      this.droplets++;
    }
    return this;
  };

  // ---------------------------------------------------------------- thermal erosion
  /**
   * Thermal weathering: material slides from a cell to lower 8-neighbours
   * whenever the slope exceeds the talus angle. Uses a double buffer of
   * deltas, so it is order-independent and conserves mass exactly (up to
   * float rounding).
   */
  function thermal(h, size, iterations, talus, rate) {
    const T = talus === undefined ? 0.008 : talus, c = rate === undefined ? 0.5 : rate;
    const delta = new Float64Array(size * size);
    const N = [[1, 0, 1], [-1, 0, 1], [0, 1, 1], [0, -1, 1], [1, 1, Math.SQRT2], [-1, 1, Math.SQRT2], [1, -1, Math.SQRT2], [-1, -1, Math.SQRT2]];
    for (let it = 0; it < iterations; it++) {
      delta.fill(0);
      for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
        const i = y * size + x, hi = h[i];
        let dmax = 0, dtot = 0;
        const d = [0, 0, 0, 0, 0, 0, 0, 0];
        for (let k = 0; k < 8; k++) {
          const xx = x + N[k][0], yy = y + N[k][1];
          if (xx < 0 || yy < 0 || xx >= size || yy >= size) continue;
          const diff = hi - h[yy * size + xx];
          const lim = T * N[k][2];
          if (diff > lim) { d[k] = diff - lim; dtot += d[k]; if (diff > dmax) dmax = diff; }
        }
        if (dtot <= 0) continue;
        // Move half the excess of the steepest drop, split proportionally.
        let maxExcess = 0;
        for (let k = 0; k < 8; k++) if (d[k] > maxExcess) maxExcess = d[k];
        const move = c * maxExcess * 0.5;
        for (let k = 0; k < 8; k++) if (d[k] > 0) {
          const amt = move * d[k] / dtot;
          delta[i] -= amt;
          delta[(y + N[k][1]) * size + x + N[k][0]] += amt;
        }
      }
      for (let i = 0; i < h.length; i++) h[i] += delta[i];
    }
  }

  // ---------------------------------------------------------------- drainage analysis
  /** Binary min-heap keyed by Float64 priority (used by priority-flood). */
  function Heap(cap) { this.k = new Float64Array(cap); this.v = new Int32Array(cap); this.n = 0; }
  Heap.prototype.push = function (key, val) {
    let i = this.n++; const k = this.k, v = this.v;
    while (i > 0) { const p = (i - 1) >> 1; if (k[p] <= key) break; k[i] = k[p]; v[i] = v[p]; i = p; }
    k[i] = key; v[i] = val;
  };
  Heap.prototype.pop = function () {
    const k = this.k, v = this.v, top = v[0], key = k[--this.n], val = v[this.n];
    let i = 0;
    for (;;) {
      let c = 2 * i + 1; if (c >= this.n) break;
      if (c + 1 < this.n && k[c + 1] < k[c]) c++;
      if (k[c] >= key) break;
      k[i] = k[c]; v[i] = v[c]; i = c;
    }
    k[i] = key; v[i] = val; return top;
  };

  const D8 = [[1, 0], [1, 1], [0, 1], [-1, 1], [-1, 0], [-1, -1], [0, -1], [1, -1]];

  /**
   * Priority-Flood (Barnes, Lehman & Mulla 2014) with epsilon gradients:
   * returns a copy of h where every pit is raised just enough that every
   * cell drains to the map edge, and a D8 receiver for each cell.
   */
  function fillAndRoute(h, size) {
    const n = size * size, z = Float64Array.from(h);
    const closed = new Uint8Array(n), recv = new Int32Array(n).fill(-1);
    const heap = new Heap(n);
    for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
      if (x === 0 || y === 0 || x === size - 1 || y === size - 1) {
        const i = y * size + x; closed[i] = 1; heap.push(z[i], i);
      }
    }
    const order = new Int32Array(n); let oc = 0;
    while (heap.n) {
      const i = heap.pop(); order[oc++] = i;
      const x = i % size, y = (i / size) | 0;
      for (let k = 0; k < 8; k++) {
        const xx = x + D8[k][0], yy = y + D8[k][1];
        if (xx < 0 || yy < 0 || xx >= size || yy >= size) continue;
        const j = yy * size + xx;
        if (closed[j]) continue;
        closed[j] = 1;
        const floor = z[i] + 1e-9;           // epsilon: guarantees strict descent
        if (z[j] < floor) z[j] = floor;
        recv[j] = i;                          // j drains into the cell that reached it
        heap.push(z[j], j);
      }
    }
    // Re-route each interior cell to its steepest strictly-lower neighbour.
    for (let y = 1; y < size - 1; y++) for (let x = 1; x < size - 1; x++) {
      const i = y * size + x; let best = -1, bs = 0;
      for (let k = 0; k < 8; k++) {
        const j = (y + D8[k][1]) * size + x + D8[k][0];
        const s = (z[i] - z[j]) / (k & 1 ? Math.SQRT2 : 1);
        if (s > bs) { bs = s; best = j; }
      }
      if (best >= 0) recv[i] = best;
    }
    return { z, recv, order };
  }

  /**
   * Tectonic uplift + stream-power river incision + hillslope diffusion,
   * solved with the implicit O(n) scheme of Braun & Willett (2013, "FastScape"):
   *
   *     dh/dt = U - K A^m |grad h|^n + D lap(h)      (here n = 1)
   *
   * Each step: (1) fill depressions with Priority-Flood so every cell has a
   * downhill receiver (lakes fill instantly with sediment), (2) accumulate
   * drainage area A in donor-before-receiver order, (3) update heights
   * receiver-first with the unconditionally stable implicit formula
   *     h_i' = (h_i + dt U_i + F h_r') / (1 + F),   F = K dt A_i^m / dist,
   * then (4) one explicit diffusion step. Edges are fixed base level (0).
   *
   * At steady state this gives S = (U/K) A^-m exactly, i.e. a river profile
   * with concavity theta = m/n - the relation tested in test.js.
   */
  function StreamPower(h, size, params) {
    this.P = Object.assign({ K: 2e-4, m: 0.5, D: 0.02, dt: 1000, U: null, U0: 5e-4 }, params || {});
    this.h = h; this.size = size; this.t = 0; this.steps = 0;
    this.U = this.P.U || new Float64Array(size * size).fill(this.P.U0);
    this.area = new Float64Array(size * size);
    this.lap = new Float64Array(size * size);
    this.maxChange = Infinity;
  }
  StreamPower.prototype.step = function (count) {
    const { h, size, P, U, area, lap } = this;
    const n = size * size;
    for (let c = 0; c < (count || 1); c++) {
      const { z, recv, order } = fillAndRoute(h, size);
      for (let i = 0; i < n; i++) h[i] = z[i];
      area.fill(1);
      for (let k = n - 1; k >= 0; k--) { const i = order[k], r = recv[i]; if (r >= 0) area[r] += area[i]; }
      let maxChange = 0;
      for (let k = 0; k < n; k++) {
        const i = order[k], r = recv[i];
        if (r < 0) { h[i] = 0; continue; } // boundary: base level
        const dx = (r % size) - (i % size), dy = ((r / size) | 0) - ((i / size) | 0);
        const dist = Math.sqrt(dx * dx + dy * dy);
        const F = P.K * P.dt * (P.m === 0.5 ? Math.sqrt(area[i]) : Math.pow(area[i], P.m)) / dist;
        const old = h[i];
        h[i] = (h[i] + P.dt * U[i] + F * h[r]) / (1 + F);
        const ch = Math.abs(h[i] - old); if (ch > maxChange) maxChange = ch;
      }
      if (P.D > 0) {
        const a = Math.min(0.2, P.D * P.dt);
        for (let y = 1; y < size - 1; y++) for (let x = 1; x < size - 1; x++) {
          const i = y * size + x;
          lap[i] = h[i - 1] + h[i + 1] + h[i - size] + h[i + size] - 4 * h[i];
        }
        for (let y = 1; y < size - 1; y++) for (let x = 1; x < size - 1; x++) { const i = y * size + x; h[i] += a * lap[i]; }
      }
      this.maxChange = maxChange / P.dt; // rate of change, for steady-state detection
      this.t += P.dt; this.steps++;
    }
    return this;
  };

  /**
   * Full drainage analysis: D8 accumulation (drainage area in cells),
   * longest upstream flow length, Hack's law exponent (L ~ A^h) and the
   * slope-area (Flint's law) concavity S ~ A^-theta, fitted by least squares
   * in log space over channel cells.
   */
  function analyse(h, size, heightScale) {
    const HS = heightScale || 64;
    const { z, recv, order } = fillAndRoute(h, size);
    const n = size * size, area = new Float64Array(n).fill(1), len = new Float64Array(n);
    // `order` is from low to high (priority-flood pop order), so visiting it in
    // reverse processes every donor before its receiver.
    let pits = 0;
    for (let y = 1; y < size - 1; y++) for (let x = 1; x < size - 1; x++) {
      const i = y * size + x; let isPit = true;
      for (let k = 0; k < 8 && isPit; k++) if (h[(y + D8[k][1]) * size + x + D8[k][0]] <= h[i]) isPit = false;
      if (isPit) pits++;
    }
    for (let k = n - 1; k >= 0; k--) {
      const i = order[k], r = recv[i]; if (r < 0) continue;
      area[r] += area[i];
      const dx = (r % size) - (i % size), dy = ((r / size) | 0) - ((i / size) | 0);
      const L = len[i] + Math.sqrt(dx * dx + dy * dy);
      if (L > len[r]) len[r] = L;
    }
    const fit = (xs, ys) => {
      const m = xs.length; let sx = 0, sy = 0, sxx = 0, sxy = 0, syy = 0;
      for (let i = 0; i < m; i++) { sx += xs[i]; sy += ys[i]; sxx += xs[i] * xs[i]; sxy += xs[i] * ys[i]; syy += ys[i] * ys[i]; }
      const b = (m * sxy - sx * sy) / (m * sxx - sx * sx);
      const r = (m * sxy - sx * sy) / Math.sqrt((m * sxx - sx * sx) * (m * syy - sy * sy));
      return { slope: b, icept: (sy - b * sx) / m, r2: r * r, n: m };
    };
    const minA = 30;
    const la = [], ll = [], bins = new Map();
    for (let i = 0; i < n; i++) {
      const r = recv[i]; if (r < 0 || area[i] < minA) continue;
      la.push(Math.log(area[i])); ll.push(Math.log(len[i] + 1));
      // Channel slope to the D8 receiver on the original (unfilled) surface.
      // Per-cell slopes are noisy, so the fit below uses binned medians.
      const dx = (r % size) - (i % size), dy = ((r / size) | 0) - ((i / size) | 0);
      const slope = (h[i] - h[r]) * HS / Math.sqrt(dx * dx + dy * dy);
      if (!(slope > 1e-9)) continue;
      const b = Math.floor(Math.log10(area[i]) * 4); // 4 bins per decade
      if (!bins.has(b)) bins.set(b, []);
      bins.get(b).push(slope, area[i]);
    }
    // Slope-area (Flint's law): fit log median slope vs log bin-centre area.
    const sa = [], ss = [];
    // Median slope is paired with median area: for a monotone S(A) this is exact.
    for (const [, v] of [...bins].sort((p, q) => p[0] - q[0])) {
      if (v.length < 20) continue;
      const S = [], A = [];
      for (let k = 0; k < v.length; k += 2) { S.push(v[k]); A.push(v[k + 1]); }
      S.sort((p, q) => p - q); A.sort((p, q) => p - q);
      sa.push(Math.log(A[A.length >> 1])); ss.push(Math.log(S[S.length >> 1]));
    }
    let maxA = 0; for (let i = 0; i < n; i++) if (area[i] > maxA) maxA = area[i];
    const hack = fit(la, ll), flint = fit(sa, ss);
    return { area, recv, pits, maxArea: maxA, hack: hack.slope, hackR2: hack.r2, concavity: -flint.slope, flintR2: flint.r2, ksn: Math.exp(flint.icept), channels: la.length };
  }

  /**
   * The full landscape pipeline as a generator, so a browser can animate it
   * and Node can just drain it. Yields { stage, progress, h } as it goes.
   *   1. noise: domain-warped fBm + ridges -> initial topography and an uplift map
   *   2. tectonics: uplift vs stream-power incision + diffusion (FastScape)
   *   3. rain: particle hydraulic erosion carves gullies and drops sediment
   *   4. weathering: thermal erosion relaxes slopes past the talus angle
   */
  function* pipeline(size, seed, opts) {
    const o = Object.assign({ spSteps: 220, droplets: size * size * 2.5, thermalIters: 6, upliftContrast: 0.85 }, opts || {});
    const base = generate(size, seed);
    const h = Float64Array.from(base, v => v * 4);
    const U = new Float64Array(size * size);
    for (let i = 0; i < U.length; i++) U[i] = 5e-4 * ((1 - o.upliftContrast) + o.upliftContrast * base[i] * Math.sqrt(base[i]));
    yield { stage: 'noise', progress: 1, h };
    const sp = new StreamPower(h, size, { U, dt: 1500, D: 0.004 });
    const chunk = 5;
    for (let s = 0; s < o.spSteps; s += chunk) {
      sp.step(Math.min(chunk, o.spSteps - s));
      yield { stage: 'tectonics', progress: Math.min(1, (s + chunk) / o.spSteps), h, sp };
    }
    normalise(h);
    const er = new HydraulicEroder(h, size, seed ^ 0x5eed, { capacity: 0.5, erode: 0.25, deposit: 0.25 });
    const per = Math.ceil(o.droplets / 40);
    for (let d = 0; d < o.droplets; d += per) {
      er.run(Math.min(per, o.droplets - d));
      yield { stage: 'rain', progress: Math.min(1, (d + per) / o.droplets), h, er };
    }
    thermal(h, size, o.thermalIters, 0.012, 0.4);
    normalise(h);
    yield { stage: 'done', progress: 1, h, er, sp };
  }

  /** FNV-1a over the float bytes: used to check cross-runtime determinism. */
  function hash(h) {
    const b = new Uint8Array(h.buffer, h.byteOffset, h.byteLength);
    let x = 0x811c9dc5;
    for (let i = 0; i < b.length; i++) { x ^= b[i]; x = Math.imul(x, 0x01000193); }
    return (x >>> 0).toString(16).padStart(8, '0');
  }

  function sum(h) { let s = 0, c = 0; for (let i = 0; i < h.length; i++) { const y = h[i] - c, t = s + y; c = (t - s) - y; s = t; } return s; }

  const api = { rng, makeNoise, generate, normalise, heightGrad, HydraulicEroder, thermal, StreamPower, pipeline, fillAndRoute, analyse, hash, sum };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.Terrain = api;
})(typeof globalThis !== 'undefined' ? globalThis : this);

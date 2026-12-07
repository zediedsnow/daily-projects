// Cost-based optimal parsing ("Zopfli-style") for the highest qualities.
// A shortest-path DP over byte positions whose edge weights come from the
// entropy statistics of the previous parse: per-position literal costs under
// the chosen context model, command and distance symbol costs, extra bits.
// Every DP node carries the distance ring of its best path, so cheap
// ring-buffer distance codes are priced exactly.
import type { Command } from "./writer.js";
import { commandSymbol, copyCode, distanceCode, insertCode } from "./writer.js";
import { COPY_EXTRA, CONTEXT_LUT } from "./tables.js";
import { dictKey, getDictIndex, hash4, HASH_SIZE } from "./lz77.js";

export interface CostModel {
  lit: Float32Array; // cost of coding data[i] as a literal
  cmd: Float32Array; // 704 command symbol costs
  dist: Float32Array; // distance symbol costs (npostfix = ndirect = 0 alphabet: 64)
}

export interface ZopfliOptions {
  window: number;
  chainDepth: number;
  niceLen: number;
  dictionary: boolean;
}

function costsFrom(hist: Float64Array, smoothing: number): Float32Array {
  let total = 0;
  for (let i = 0; i < hist.length; i++) total += hist[i] + smoothing;
  const c = new Float32Array(hist.length);
  for (let i = 0; i < hist.length; i++) c[i] = Math.log2(total / (hist[i] + smoothing));
  return c;
}

/**
 * Build a cost model from a previous parse, with literal costs taken from the
 * context-clustered literal statistics (mode + context map) it would be coded with.
 */
export function buildCostModel(data: Uint8Array, cmds: Command[], mode: number, cmap: Uint8Array, ntrees: number, window: number): CostModel {
  const n = data.length;
  const litH: Float64Array[] = [];
  for (let t = 0; t < ntrees; t++) litH.push(new Float64Array(256));
  const cmdH = new Float64Array(704);
  const distH = new Float64Array(64);
  const lb = mode << 9;
  const ctxOf = (p: number) => CONTEXT_LUT[lb + (p > 0 ? data[p - 1] : 0)] | CONTEXT_LUT[lb + 256 + (p > 1 ? data[p - 2] : 0)];
  let pos = 0;
  const ring = [16, 15, 11, 4];
  for (const c of cmds) {
    for (let q = 0; q < c.ins; q++, pos++) litH[cmap[ctxOf(pos)]][data[pos]]++;
    if (c.copy === 0) break;
    const maxd = Math.min(window, pos);
    const ic = insertCode(c.ins), cc = copyCode(c.copy);
    if (c.dist === ring[0] && c.dist <= maxd) {
      cmdH[commandSymbol(ic, cc, ic < 8 && cc < 16)]++;
      if (!(ic < 8 && cc < 16)) distH[0]++;
    } else {
      cmdH[commandSymbol(ic, cc, false)]++;
      const k = c.dist <= maxd ? ring.indexOf(c.dist) : -1;
      distH[k > 0 ? k : distanceCode(c.dist, 0, 0)[0]]++;
      if (c.dist <= maxd) ring.unshift(c.dist), ring.pop();
    }
    pos += c.out ?? c.copy;
  }
  const litC = litH.map((h) => costsFrom(h, 0.5));
  const lit = new Float32Array(n);
  for (let p = 0; p < n; p++) lit[p] = litC[cmap[ctxOf(p)]][data[p]];
  return { lit, cmd: costsFrom(cmdH, 0.3), dist: costsFrom(distH, 0.3) };
}

/** Average cost of a command symbol carrying copy code `cc` (insert code unknown in the DP). */
function copyCodeCosts(m: CostModel): { explicit: Float32Array; implicit: Float32Array } {
  const ex = new Float32Array(24).fill(Infinity);
  const im = new Float32Array(24).fill(Infinity);
  // use the cheapest insert-code row actually seen for short inserts (codes 0..7)
  for (let cc = 0; cc < 24; cc++) {
    for (let ic = 0; ic < 8; ic++) {
      ex[cc] = Math.min(ex[cc], m.cmd[commandSymbol(ic, cc, false)]);
      if (cc < 16) im[cc] = Math.min(im[cc], m.cmd[commandSymbol(ic, cc, true)]);
    }
  }
  return { explicit: ex, implicit: im };
}

const CHUNK = 1 << 20;

export function optimalParse(data: Uint8Array, opt: ZopfliOptions, m: CostModel): Command[] {
  const n = data.length;
  const head = new Int32Array(HASH_SIZE).fill(-1);
  const prev = new Int32Array(Math.max(n, 1));
  const dict = opt.dictionary ? getDictIndex() : null;
  const cc = copyCodeCosts(m);
  // precomputed price tables
  const TAB = 4096;
  const ccEx = new Float32Array(TAB), ccIm = new Float32Array(TAB);
  for (let len = 2; len < TAB; len++) {
    const c = copyCode(len);
    ccEx[len] = cc.explicit[c] + COPY_EXTRA[c];
    ccIm[len] = cc.implicit[c] + COPY_EXTRA[c];
  }
  const copyCost = (len: number, implicit: boolean): number => {
    if (len < TAB) return implicit ? ccIm[len] : ccEx[len];
    const c = copyCode(len);
    return (implicit ? cc.implicit[c] : cc.explicit[c]) + COPY_EXTRA[c];
  };
  const distBucket = new Float32Array(48);
  for (let h = 0; h < 48; h++) distBucket[h] = m.dist[16 + h] + 1 + (h >> 1);
  const explicitDist = (d: number): number => {
    const u = d + 3;
    const nb = 30 - Math.clz32(u);
    return distBucket[2 * (nb - 1) + ((u >>> nb) & 1)];
  };
  const mLen: number[] = [], mDist: number[] = [];
  const cmds: Command[] = [];
  let ring = [4, 11, 15, 16]; // most recent first, carried across chunks
  let pendingIns = 0;
  let inserted = 0;
  const size = Math.min(n, CHUNK) + 1;
  const cost = new Float64Array(size);
  const fromLen = new Int32Array(size);
  const fromCopy = new Int32Array(size);
  const fromDist = new Int32Array(size);
  const rings = new Int32Array(4 * size);

  for (let cs = 0; cs < n; cs += CHUNK) {
    const ce = Math.min(n, cs + CHUNK);
    const N = ce - cs;
    cost.fill(Infinity, 0, N + 1);
    cost[0] = 0;
    rings.set(ring, 0);
    for (let x = 0; x < N; x++) {
      const i = cs + x;
      const base = cost[x];
      const lc = base + m.lit[i];
      if (lc < cost[x + 1]) {
        cost[x + 1] = lc;
        fromLen[x + 1] = 1;
        fromCopy[x + 1] = 0;
        rings.copyWithin(4 * (x + 1), 4 * x, 4 * x + 4);
      }
      const maxLen = ce - i;
      if (maxLen < 2) continue;
      const maxDist = Math.min(opt.window, i);
      const r0 = 4 * x;
      const relax = (len: number, copy: number, dist: number, c: number, pushRing: boolean) => {
        const j = x + len;
        if (c < cost[j]) {
          cost[j] = c;
          fromLen[j] = len;
          fromCopy[j] = copy;
          fromDist[j] = dist;
          const o = 4 * j;
          if (pushRing) {
            rings[o] = dist;
            rings[o + 1] = rings[r0];
            rings[o + 2] = rings[r0 + 1];
            rings[o + 3] = rings[r0 + 2];
          } else rings.copyWithin(o, r0, r0 + 4);
        }
      };
      let longest = 0;
      for (let k = 0; k < 4; k++) {
        const d = rings[r0 + k];
        if (d > maxDist || d < 1) continue;
        let l = 0;
        const s0 = i - d;
        while (l < maxLen && data[s0 + l] === data[i + l]) l++;
        if (l < 2) continue;
        if (l > longest) longest = l;
        const dc = k === 0 ? 0 : m.dist[k];
        const top = Math.min(l, 64);
        for (let len = 2; len <= top; len++) {
          const c = k === 0 ? Math.min(copyCost(len, true), copyCost(len, false) + m.dist[0]) : copyCost(len, false) + dc;
          relax(len, len, d, base + c, k !== 0);
        }
        if (l > top) relax(l, l, d, base + copyCost(l, false) + dc, k !== 0);
      }
      if (maxLen >= 4) {
        for (; inserted < i && inserted < n - 3; inserted++) {
          const h = hash4(data, inserted);
          prev[inserted] = head[h];
          head[h] = inserted;
        }
        mLen.length = 0;
        mDist.length = 0;
        let j = head[hash4(data, i)];
        let depth = opt.chainDepth;
        let best = 3;
        while (j >= 0 && depth-- > 0) {
          const d = i - j;
          if (d > maxDist) break;
          if (data[j + best] === data[i + best]) {
            let l = 0;
            while (l < maxLen && data[j + l] === data[i + l]) l++;
            if (l > best) {
              best = l;
              mLen.push(l);
              mDist.push(d);
              if (l >= opt.niceLen) break;
            }
          }
          j = prev[j];
        }
        let lo = 4;
        for (let k = 0; k < mLen.length; k++) {
          const d = mDist[k];
          const dcost = explicitDist(d);
          const hi = mLen[k];
          for (let len = lo; len <= hi; len++) {
            if (len > 48 && len !== hi) {
              len = hi - 1;
              continue;
            }
            relax(len, len, d, base + copyCost(len, false) + dcost, d !== rings[r0]);
          }
          lo = hi + 1;
        }
        if (best > longest) longest = best;
      }
      if (dict && maxLen >= 5) {
        for (const long of [true, false]) {
          if (long && maxLen < 8) continue;
          const b = dict.buckets.get(dictKey(data, i, long));
          if (!b) continue;
          for (let e = b[0], tries = 0; e < b[1] && tries < 512; e++, tries++) {
            const ol = dict.olen[e];
            if (ol > maxLen) continue;
            const o = dict.off[e];
            let k = 0;
            while (k < ol && dict.bytes[o + k] === data[i + k]) k++;
            if (k !== ol) continue;
            const dd = maxDist + 1 + dict.code[e];
            const wl = dict.wlen[e];
            relax(ol, wl, dd, base + copyCost(wl, false) + explicitDist(dd), false);
          }
        }
      }
      if (longest >= opt.niceLen && fromLen[x + longest] === longest) {
        for (let k = x + 1; k < x + longest; k++) cost[k] = Infinity;
        x += longest - 1;
      }
    }
    // backtrack this chunk
    const steps: number[] = [];
    for (let p = N; p > 0; p -= fromLen[p]) steps.push(p);
    steps.reverse();
    for (const p of steps) {
      if (fromCopy[p] === 0) {
        pendingIns++;
        continue;
      }
      const len = fromLen[p];
      const at = cs + p - len;
      const c: Command = { ins: pendingIns, copy: fromCopy[p], dist: fromDist[p] };
      if (fromDist[p] > Math.min(opt.window, at)) c.out = len;
      cmds.push(c);
      pendingIns = 0;
    }
    ring = Array.from(rings.subarray(4 * N, 4 * N + 4));
  }
  if (pendingIns > 0 || cmds.length === 0) cmds.push({ ins: pendingIns, copy: 0, dist: 0 });
  return cmds;
}

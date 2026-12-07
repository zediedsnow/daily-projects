// Block splitting and histogram clustering.
//
// A symbol stream is cut into blocks, each tagged with one of up to N "block
// types" (each type gets its own prefix code). Assignment is found by
// alternating a Viterbi pass (symbol costs under each type's current
// histogram + a fixed penalty per switch) with histogram re-estimation,
// then similar types are merged when that does not cost bits.
import type { BlockSplit } from "./writer.js";

/** Estimated bits to code a histogram's symbols with its own Huffman code, plus the code's header. */
export function histogramCost(h: Float64Array): number {
  let total = 0, used = 0, bits = 0;
  for (let i = 0; i < h.length; i++) total += h[i];
  if (total === 0) return 0;
  for (let i = 0; i < h.length; i++) {
    const c = h[i];
    if (c > 0) {
      bits -= c * Math.log2(c / total);
      used++;
    }
  }
  return bits + (used <= 4 ? 12 : 20 + 3.5 * used);
}

export interface Clustering {
  assign: Int32Array; // input histogram -> cluster id (empty inputs -> 0)
  count: number;
  cost: number;
  hists: Float64Array[]; // cluster histograms
}

/**
 * Greedy agglomerative clustering: repeatedly merge the pair whose union
 * costs the fewest extra bits, while that is negative or while there are more
 * than `maxOut` clusters.
 */
export function clusterHistograms(input: Float64Array[], maxOut: number): Clustering {
  const alpha = input.length ? input[0].length : 0;
  const idx: number[] = [];
  const hs: Float64Array[] = [];
  const cost: number[] = [];
  const members: number[][] = [];
  for (let i = 0; i < input.length; i++) {
    let t = 0;
    for (let s = 0; s < alpha; s++) t += input[i][s];
    if (t > 0) {
      idx.push(i);
      hs.push(input[i].slice());
      cost.push(histogramCost(input[i]));
      members.push([i]);
    }
  }
  const assign = new Int32Array(input.length);
  if (hs.length === 0) return { assign, count: 1, cost: 0, hists: [new Float64Array(alpha)] };
  const k = hs.length;
  const tmp = new Float64Array(alpha);
  const pairDelta = (a: number, b: number) => {
    for (let s = 0; s < alpha; s++) tmp[s] = hs[a][s] + hs[b][s];
    return histogramCost(tmp) - cost[a] - cost[b];
  };
  const delta = new Float64Array(k * k);
  for (let a = 0; a < k; a++) for (let b = a + 1; b < k; b++) delta[a * k + b] = pairDelta(a, b);
  const alive = new Uint8Array(k).fill(1);
  let count = k;
  while (count > 1) {
    let ba = -1, bb = -1, bd = Infinity;
    for (let a = 0; a < k; a++) {
      if (!alive[a]) continue;
      for (let b = a + 1; b < k; b++) if (alive[b] && delta[a * k + b] < bd) { bd = delta[a * k + b]; ba = a; bb = b; }
    }
    if (count <= maxOut && bd > 0) break;
    for (let s = 0; s < alpha; s++) hs[ba][s] += hs[bb][s];
    cost[ba] = histogramCost(hs[ba]);
    members[ba] = members[ba].concat(members[bb]);
    alive[bb] = 0;
    count--;
    for (let c = 0; c < k; c++) {
      if (!alive[c] || c === ba) continue;
      const [x, y] = c < ba ? [c, ba] : [ba, c];
      delta[x * k + y] = pairDelta(x, y);
    }
  }
  const order: number[] = [];
  for (let a = 0; a < k; a++) if (alive[a]) order.push(a);
  order.sort((a, b) => Math.min(...members[a]) - Math.min(...members[b]));
  let total = 0;
  const hists: Float64Array[] = [];
  order.forEach((a, id) => {
    for (const m of members[a]) assign[m] = id;
    total += cost[a];
    hists.push(hs[a]);
  });
  return { assign, count: order.length, cost: total, hists };
}

/**
 * Split `syms` (alphabet `alpha`) into typed blocks. Returns one type per
 * symbol, types numbered by first appearance (so the first block is type 0).
 */
export function splitSymbols(
  syms: ArrayLike<number>, alpha: number, switchCost: number, minBlock: number, maxTypes: number, iters = 5,
): { types: Uint8Array; numTypes: number } {
  const n = syms.length;
  const single = { types: new Uint8Array(n), numTypes: 1 };
  let K = Math.min(maxTypes, Math.floor(n / minBlock));
  if (K < 2) return single;
  // seed histograms from evenly spaced samples
  let hists: Float64Array[] = [];
  const sample = Math.min(Math.max(64, minBlock >> 2), Math.floor(n / K));
  for (let k = 0; k < K; k++) {
    const h = new Float64Array(alpha);
    const st = Math.floor(((k + 0.5) * n) / K - sample / 2);
    for (let i = Math.max(0, st); i < Math.min(n, st + sample); i++) h[syms[i]]++;
    hists.push(h);
  }
  let types = new Uint8Array(n);
  const switched = new Uint8Array(n * K);
  const prevBest = new Uint8Array(n);
  const costTab = new Float32Array(K * alpha);
  const cur = new Float64Array(K);
  for (let it = 0; it < iters; it++) {
    K = hists.length;
    for (let k = 0; k < K; k++) {
      let tot = 0;
      for (let s = 0; s < alpha; s++) tot += hists[k][s];
      const lt = Math.log2(Math.max(tot, 1));
      for (let s = 0; s < alpha; s++) costTab[k * alpha + s] = hists[k][s] > 0 ? lt - Math.log2(hists[k][s]) : lt + 2;
    }
    cur.fill(0);
    for (let t = 0; t < n; t++) {
      let mb = 0;
      for (let k = 1; k < K; k++) if (cur[k] < cur[mb]) mb = k;
      prevBest[t] = mb;
      const lim = cur[mb] + switchCost;
      const s = syms[t];
      for (let k = 0; k < K; k++) {
        let c = cur[k];
        if (t > 0 && c > lim) {
          c = lim;
          switched[t * K + k] = 1;
        } else switched[t * K + k] = 0;
        cur[k] = c + costTab[k * alpha + s];
      }
    }
    let k = 0;
    for (let j = 1; j < K; j++) if (cur[j] < cur[k]) k = j;
    for (let t = n - 1; t >= 0; t--) {
      types[t] = k;
      if (switched[t * K + k]) k = prevBest[t];
    }
    // re-estimate histograms, dropping unused types
    const nh: Float64Array[] = [];
    const remap = new Int32Array(K).fill(-1);
    for (let t = 0; t < n; t++) {
      let r = remap[types[t]];
      if (r < 0) {
        r = remap[types[t]] = nh.length;
        nh.push(new Float64Array(alpha));
      }
      types[t] = r;
      nh[r][syms[t]]++;
    }
    hists = nh;
    if (hists.length < 2) return single;
  }
  // merge types that are not worth keeping apart
  const cl = clusterHistograms(hists, maxTypes);
  if (cl.count < 2) return single;
  const out = new Uint8Array(n);
  const first = new Int32Array(cl.count).fill(-1);
  let next = 0;
  for (let t = 0; t < n; t++) {
    const c = cl.assign[types[t]];
    if (first[c] < 0) first[c] = next++;
    out[t] = first[c];
  }
  types = out;
  return { types, numTypes: next };
}

/** Convert per-symbol types into a BlockSplit (runs). */
export function toBlockSplit(types: Uint8Array, numTypes: number): BlockSplit {
  const n = types.length;
  if (numTypes < 2 || n === 0) return { numTypes: 1, types: [0], lens: [n] };
  const t: number[] = [], l: number[] = [];
  for (let i = 0; i < n; ) {
    let j = i + 1;
    while (j < n && types[j] === types[i]) j++;
    t.push(types[i]);
    l.push(j - i);
    i = j;
  }
  return { numTypes, types: t, lens: l };
}
